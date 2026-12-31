--!optimize 1
--!strict
-- Schema checks, sizes and digests share one memoized traversal per frozen node.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Parent.Codec.Ops)
local Validate = require(script.Parent.Parent.Codec.Validate)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Node = require(script.Parent.Node)

type SchemaNode = Shapes.SchemaNode

local Analysis = {}

local PREFIX = Const.Prefix
local WIRE = Const.Wire
local MAX_HEADER_BITS = 52
local MAX_LENGTH = 268435455 -- four varint groups
local CHARGE_TABLE = Ops.ChargeTable
local CHARGE_SLOT = Ops.ChargeSlot
local CHARGE_STRING = Ops.ChargeString
local CHARGE_USERDATA = Ops.ChargeUserdata
local CHARGE_WRAPPER = Ops.ChargeWrapper
local GENERIC_CEILING = math.max(Const.Wire.GenericCeilingMin, 16 * Const.Wire.MaxRelFrame)
local BIND_TAG = WIRE.BindTagBytes
local describe = Validate.Describe
local bxor, rshift = bit32.bxor, bit32.rshift

-- Only errors need a complete path. Store literals as 0, dotted fields as 1, escaped
-- variant fields as 2 and tuple indices as 3.
local rootPath = "schema"
local depth = 0
local segKind: { number } = {}
local segText: { any } = {}

local function here(): string
	return Node.JoinPath(rootPath, depth, segKind, segText)
end

local function fail(message: string): never
	error(`{PREFIX}{here()}: {message}`, 0)
end

-- With a below P, M below 2^20 - 1 and tokens below 2^32, a * M + token stays below
-- 2^52. The remainder is exact for either modulus.
local P0, M0 = 4294967291, 1048573
local P1, M1 = 4294967279, 1046527
local TOKEN_LIMIT = 4294967291 -- small non-negative integers below this are one token
-- MARK follows a small integer in mixReal and precedes the two words of a large or
-- negative integer in mixInt.
local MARK = 4294967290

local function finish0(x: number): number
	x = bxor(x, rshift(x, 16))
	x = (x * M0) % P0
	return bxor(x, rshift(x, 13))
end
local function finish1(x: number): number
	x = bxor(x, rshift(x, 15))
	x = (x * M1) % P1
	return bxor(x, rshift(x, 12))
end

local scratch = buffer.create(256)

local STRING_CACHE = 8192
local strings0: { [string]: number } = {}
local strings1: { [string]: number } = {}
local stringCount = 0

local function stringDigest(s: string): (number, number)
	local d0 = strings0[s]
	if d0 ~= nil then
		return d0, strings1[s]
	end
	local len = #s
	if len + 4 > buffer.len(scratch) then
		scratch = buffer.create(len + 4)
	end
	buffer.writestring(scratch, 0, s, len)
	buffer.writeu32(scratch, len, 0) -- the last partial word reads its bytes, then zeros
	local a, b = 9, 9
	local c = 0
	while c < len do
		local w = buffer.readu32(scratch, c)
		a = (a * M0 + w) % P0
		b = (b * M1 + w) % P1
		c += 4
	end
	a = finish0((a * M0 + len) % P0)
	b = finish1((b * M1 + len) % P1)
	if stringCount >= STRING_CACHE then
		table.clear(strings0)
		table.clear(strings1)
		stringCount = 0
	end
	stringCount += 1
	strings0[s], strings1[s] = a, b
	return a, b
end
Analysis.StringDigest = stringDigest

local A, B = 0, 0

local function mix(t: number)
	A = (A * M0 + t) % P0
	B = (B * M1 + t) % P1
end

local function mixInt(v: number)
	if v >= 0 and v < TOKEN_LIMIT and v == v // 1 then
		A = (A * M0 + v) % P0
		B = (B * M1 + v) % P1
	else
		buffer.writef64(scratch, 0, v)
		local lo, hi = buffer.readu32(scratch, 0), buffer.readu32(scratch, 4)
		A = (((A * M0 + MARK) % P0 * M0 + lo) % P0 * M0 + hi) % P0
		B = (((B * M1 + MARK) % P1 * M1 + lo) % P1 * M1 + hi) % P1
	end
end

-- A finite f64 never has MARK as its high word. Integers in [0, 2^31) can therefore use
-- (v, MARK) in place of the low and high f64 words.
local function mixReal(v: number)
	local lo, hi
	if v >= 0 and v < 2147483648 and v == v // 1 then
		lo, hi = v, MARK
	else
		buffer.writef64(scratch, 0, v)
		lo, hi = buffer.readu32(scratch, 0), buffer.readu32(scratch, 4)
	end
	A = ((A * M0 + lo) % P0 * M0 + hi) % P0
	B = ((B * M1 + lo) % P1 * M1 + hi) % P1
end

function Analysis.RealWords(v: number): (number, number)
	if v >= 0 and v < 2147483648 and v == v // 1 then
		return v, MARK
	end
	buffer.writef64(scratch, 0, v)
	return buffer.readu32(scratch, 0), buffer.readu32(scratch, 4)
end

local function mixText(s: string)
	local s0, s1 = stringDigest(s)
	A = (A * M0 + s0) % P0
	B = (B * M1 + s1) % P1
end

local function mixInfo(info: any)
	A = (A * M0 + info.D0) % P0
	B = (B * M1 + info.D1) % P1
end

local function isInteger(x: any): boolean
	return type(x) == "number" and x == x // 1 and x - x == 0
end

local function commas(n: number): string
	local s = string.format("%d", n)
	local out = string.reverse((string.gsub(string.reverse(s), "(%d%d%d)", "%1,")))
	if string.sub(out, 1, 1) == "," then
		out = string.sub(out, 2)
	end
	return out
end

local function checkLength(node: any, max: number)
	local length = node.MaxLength
	if not isInteger(length) or length < 0 or length > max then
		fail(`{describe(node)} needs a whole-number max in 0..{max}`)
	end
end

local CLASS_WORDS: { [string]: string } = {
	number = "numbers",
	string = "strings",
	boolean = "booleans",
	table = "tables",
	Instance = "Instances",
	buffer = "buffers",
	["nil"] = "nil",
}

-- Remaining frame references bound zero-byte elements sent by the server.
local function minRefs(node: any): number
	local kind = node.Kind
	if kind == "Instance" or kind == "Player" or kind == "AnyInstance" or kind == "Ref" or kind == "Handle" then
		return 1
	elseif kind == "Struct" then
		local refs = 0
		for _, key in node.FieldOrder do
			refs += minRefs(node.Fields[key])
		end
		return refs
	elseif kind == "Wrap" then
		return minRefs(node.Inner)
	end
	return 0
end
Analysis.MinRefs = minRefs

local function tagBits(count: number): number
	if count <= 1 or count > 16 then
		return 0
	end
	local bits = 0
	while 2 ^ bits < count do
		bits += 1
	end
	return bits
end
Analysis.TagBits = tagBits

-- The key is the only link to the node. Weak keys let the record go with its schema.
local infos: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

local FIXED: { [string]: number } = {
	U8 = 1,
	I8 = 1,
	U16 = 2,
	I16 = 2,
	F16 = 2,
	Angle = 2,
	U24 = 3,
	I24 = 3,
	F24 = 3,
	Timestamp = 3,
	U32 = 4,
	I32 = 4,
	F32 = 4,
	RawF32 = 4,
	F64 = 8,
	RawF64 = 8,
}

local DATATYPE: { [string]: number } =
	{ Color3 = 3, Color3Hdr = 6, UDim = 8, NumberRange = 8, UDim2 = 16, BrickColor = 2, DateTime = 6, Ticket = 8 }
local REF_KINDS: { [string]: boolean } = { Instance = true, Player = true, AnyInstance = true, Ref = true }
local KIND_CODE: { [string]: number } = {}
for i, kind in
	{
		"U8",
		"U16",
		"U24",
		"U32",
		"I8",
		"I16",
		"I24",
		"I32",
		"VarUInt",
		"VarInt",
		"F16",
		"F24",
		"F32",
		"F64",
		"RawF32",
		"RawF64",
		"Int",
		"Float",
		"Clamp",
		"Angle",
		"Timestamp",
		"Bool",
		"None",
		"String",
		"Buffer",
		"Literal",
		"Enum",
		"EnumItem",
		"Vector3",
		"Vector2",
		"CFrame",
		"Color3",
		"Color3Hdr",
		"UDim",
		"UDim2",
		"BrickColor",
		"NumberRange",
		"NumberSequence",
		"ColorSequence",
		"DateTime",
		"Instance",
		"Player",
		"AnyInstance",
		"Ref",
		"Handle",
		"Optional",
		"Array",
		"Map",
		"Set",
		"Struct",
		"Variant",
		"Either",
		"Result",
		"Unknown",
		"Custom",
		"Wrap",
		"Ticket",
	}
do
	KIND_CODE[kind] = i
end
local ROTATION: { [string]: number } = { Auto = 0, Aligned = 1, Quat = 2, Exact = 3 }
local CFRAME_ROTATIONS = { Auto = true, Aligned = true, Quat = true, Exact = true }

local analyze: (node: SchemaNode) -> any

-- Shared header bits ----------------------------------------------------------
-- Hoisting may raise retained bytes per wire byte up to half the definition-time limit.
local INLINE_AMP = WIRE.AmpError / 2

-- A nested struct's header bits can use spare bits in the enclosing header's last byte.
-- Fields fill that space in declaration order.
local function hoist(base: number, own: { number }, count: number): ({ boolean }?, number)
	local room = math.min(MAX_HEADER_BITS, 8 * ((base + 7) // 8))
	local total = base
	local flags: { boolean }? = nil
	for i = 1, count do
		local c = own[i]
		if c > 0 and total + c <= room then
			if flags == nil then
				flags = table.create(count, false)
			end
			(flags :: { boolean })[i] = true
			total += c
		end
	end
	return flags, total
end

-- A struct with a zero-byte server-to-client body keeps its own header.
local function hoistBits(node: SchemaNode): number
	local kind = node.Kind
	if kind == "Struct" then
		return infos[node].InlineBits
	elseif kind == "Optional" and (node :: any).Inner.Kind == "Struct" then
		return infos[(node :: any).Inner].InlineBits
	end
	return 0
end

local function child(node: SchemaNode, segment: number, text: any): any
	local hit = infos[node]
	if hit then
		return hit
	end
	depth += 1
	segKind[depth], segText[depth] = segment, text
	local info = analyze(node)
	depth -= 1
	return info
end

local function checkScalar(node: SchemaNode): boolean
	local kind = node.Kind
	local n = node :: any
	if FIXED[kind] then
		return true
	elseif kind == "Int" then
		local min, max = n.Min, n.Max
		if not (isInteger(min) and isInteger(max)) or min > max or math.abs(min) > 2 ^ 53 or math.abs(max) > 2 ^ 53 then
			fail(`{describe(node)} needs whole-number bounds with min <= max and |bound| <= 2^53`)
		end
		-- `max - min` would round a span of 2^53 + 1 down to 2^53.
		if min < 0 and max > 2 ^ 53 + min then
			fail(`{describe(node)} spans more than 2^53 values`)
		end
		return true
	elseif kind == "Float" then
		local min, max, step = n.Min, n.Max, n.Step
		if min - min ~= 0 or max - max ~= 0 or min > max or math.abs(min) > 2 ^ 53 or math.abs(max) > 2 ^ 53 then
			fail(`{describe(node)} needs finite bounds with min <= max and |bound| <= 2^53`)
		end
		if step ~= nil then
			if not (step > 0 and step - step == 0) then
				fail(`{describe(node)} needs a positive finite step`)
			end
			local steps = Ops.FloatSteps(min, max, step)
			if steps > 4294967295 then
				local power = math.floor(math.log(steps, 2) + 0.5)
				fail(`{describe(node)} needs 2^{power} steps (max 2^32 - 1)`)
			end
		end
		return true
	elseif kind == "Clamp" then
		local inner = n.Inner
		local ik = inner.Kind
		if ik ~= "F16" and ik ~= "F24" and ik ~= "Float" then
			fail(`t.Clamp needs t.F16, t.F24 or t.Float, got {describe(inner)}`)
		end
		checkScalar(inner)
		return true
	end
	return false
end

local function scalarSize(node: SchemaNode): number
	local kind = node.Kind
	local n = node :: any
	local fixed = FIXED[kind]
	if fixed then
		return fixed
	elseif kind == "Int" then
		local range = n.Max - n.Min
		return if range < 256
			then 1
			elseif range < 65536 then 2
			elseif range < 16777216 then 3
			elseif range < 4294967296 then 4
			else 7
	elseif kind == "Float" then
		if n.Step then
			return Ops.Width(Ops.FloatSteps(n.Min, n.Max, n.Step))
		end
		return 4
	elseif kind == "Clamp" then
		return scalarSize(n.Inner)
	end
	return 4
end
Analysis.ScalarSize = function(node: SchemaNode): number?
	local kind = node.Kind
	if FIXED[kind] or kind == "Int" or kind == "Float" or kind == "Clamp" then
		return scalarSize(node)
	end
	return nil
end

local function varIntLength(n: number): number
	local groups = 1
	while n >= 128 and groups < 8 do
		n //= 128
		groups += 1
	end
	return groups
end

-- Encoded sizes ---------------------------------------------------------------
-- NestAmp bounds retained bytes per wire byte. Amp includes the record's wire ID.
local function leaf(
	min: number,
	max: number,
	retained: number,
	var: boolean
): (number, number, number, number, number, number, boolean, boolean)
	local nest = if retained > 0 then retained / math.max(min, 1) else 0
	local rec = if retained > 0 then retained / (min + 1) else 0
	return min, max, 0, retained, nest, rec, false, var
end

local rowBitsOf: (node: SchemaNode) -> number

local function nodeBody(
	node: SchemaNode,
	kind: string,
	c2s: boolean
): (number, number, number, number, number, number, boolean, boolean)
	local n = node :: any
	if FIXED[kind] or kind == "Int" or kind == "Float" or kind == "Clamp" then
		local size = scalarSize(node)
		return leaf(size, size, 0, false)
	elseif kind == "Bool" or kind == "None" then
		return leaf(0, 0, 0, false)
	elseif kind == "String" or kind == "Buffer" then
		local max = n.MaxLength
		local retained = CHARGE_STRING + max
		-- The empty string costs the most per wire byte. One byte retains 24 bytes.
		return 1, varIntLength(max) + max, 0, retained, CHARGE_STRING, CHARGE_STRING / 2, false, true
	elseif kind == "Vector3" or kind == "Vector2" then
		local dims = if kind == "Vector3" then 3 else 2
		local comp = if n.Component then scalarSize(n.Component) else 4
		return leaf(dims * comp, dims * comp, if kind == "Vector2" then CHARGE_USERDATA else 0, false)
	elseif REF_KINDS[kind] then
		local bind = c2s and not (kind == "Ref" and n.Policy and n.Policy.Bind == false)
		local size = if bind then BIND_TAG else 0
		return size, size, 1, 0, 0, 0, false, false
	elseif kind == "Optional" then
		local ii = infos[n.Inner]
		local inner = if c2s then ii.C else ii
		return 0, inner.MaxSize, inner.Refs, inner.MaxRetained, inner.NestAmp, inner.NestAmp, inner.Generic, true
	elseif kind == "Enum" or kind == "Literal" then
		local count = #n.Values
		local size = if count <= 16 then 0 elseif count <= 256 then 1 else 2
		return leaf(size, size, 0, false)
	elseif kind == "Array" then
		local item = n.Item
		local max = n.MaxLength
		local prefix = varIntLength(max)
		if item.Kind == "Bool" then
			return 1,
				prefix + (max + 7) // 8,
				0,
				CHARGE_TABLE + CHARGE_SLOT * max,
				math.max(CHARGE_TABLE, CHARGE_SLOT * 8),
				math.max(CHARGE_TABLE / 2, CHARGE_SLOT * 8),
				false,
				true
		end
		local optional = item.Kind == "Optional"
		local ei = infos[if optional then item.Inner else item]
		local e = if c2s then ei.C else ei
		local rowBits = rowBitsOf(node)
		if rowBits > 0 then
			-- A shared bit row backs each element's table charge along with at least
			-- one body byte.
			local hb = (rowBits + 7) // 8
			local amp = math.max((CHARGE_SLOT + e.AFlat) / (e.Body + rowBits / 8), e.QAmp) + e.IAmp
			return 1,
				prefix + (max * rowBits + 7) // 8 + max * (e.MaxSize - hb),
				max * e.Refs,
				CHARGE_TABLE + max * (CHARGE_SLOT + e.MaxRetained),
				math.max(CHARGE_TABLE, amp),
				math.max(CHARGE_TABLE / 2, amp),
				e.Generic,
				true
		end
		local eMax = e.MaxSize + ei.Header
		local bitmap = if optional then (max + 7) // 8 else 0
		local minElemWire = if optional then 1 / 8 else math.max(e.MinSize + ei.Header, 1)
		return 1,
			prefix + bitmap + max * eMax,
			max * e.Refs,
			CHARGE_TABLE + max * (CHARGE_SLOT + e.MaxRetained),
			math.max(CHARGE_TABLE, CHARGE_SLOT / minElemWire + e.NestAmp),
			math.max(CHARGE_TABLE / 2, CHARGE_SLOT / minElemWire + e.NestAmp),
			e.Generic,
			true
	elseif kind == "VarUInt" or kind == "VarInt" then
		return leaf(1, 8, 0, true)
	elseif kind == "EnumItem" then
		-- The enum item value uses a variable-length unsigned integer.
		return leaf(1, (Lazy.Loaded.Enums or Lazy.Load("Enums")).Groups(n.EnumName), 0, true)
	elseif kind == "CFrame" then
		local pos = 3 * (if n.Position then scalarSize(n.Position) else 4)
		local rotation = n.Rotation
		if rotation == "Exact" then
			return leaf(48, 48, CHARGE_USERDATA, false)
		elseif rotation == "Aligned" then
			return leaf(1 + pos, 1 + pos, CHARGE_USERDATA, false)
		elseif rotation == "Quat" then
			local q = (2 + 3 * (n.Bits or 15) + 7) // 8
			return leaf(q + pos, q + pos, CHARGE_USERDATA, false)
		end
		return leaf(1 + pos, 7 + pos, CHARGE_USERDATA, true)
	elseif DATATYPE[kind] then
		local size = DATATYPE[kind]
		return leaf(size, size, CHARGE_USERDATA, false)
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		local each = if kind == "NumberSequence" then 12 else 7
		-- Only valid sequences allocate, and they have at least two keypoints.
		local amp = CHARGE_USERDATA / (1 + 2 * each)
		return 1, 1 + each * n.MaxLength, 0, CHARGE_USERDATA, amp, amp, false, true
	elseif kind == "Handle" then
		return 0, 0, 1, CHARGE_WRAPPER, 0, 0, false, false
	elseif kind == "Map" or kind == "Set" then
		local max = n.MaxLength
		local ki = infos[n.Key]
		local k = if c2s then ki.C else ki
		local kMin, kMax = k.MinSize + ki.Header, k.MaxSize + ki.Header
		local vMin, vMax, vRefs, vRetained, vAmp, vGeneric = 0, 0, 0, 0, 0, false
		if kind == "Map" then
			local vi = infos[n.Value]
			local v = if c2s then vi.C else vi
			vMin, vMax, vRefs, vRetained, vAmp, vGeneric =
				v.MinSize + vi.Header, v.MaxSize + vi.Header, v.Refs, v.MaxRetained, v.NestAmp, v.Generic
		end
		local entryMin = math.max(kMin + vMin, 1)
		local perEntry = 2 * Ops.ChargeNode / entryMin + k.NestAmp + vAmp
		return 1,
			varIntLength(max) + max * (kMax + vMax),
			max * (k.Refs + vRefs),
			Ops.TableRetained(max, 0) + max * (k.MaxRetained + vRetained),
			math.max(CHARGE_TABLE, perEntry),
			math.max(CHARGE_TABLE / 2, perEntry),
			k.Generic or vGeneric,
			true
	elseif kind == "Variant" or kind == "Either" or kind == "Result" then
		local min, max, refs, retained, amp = math.huge, 0, 0, 0, 0
		local generic = false
		local function member(mi: any, header: number)
			local m = if c2s then mi.C else mi
			min = math.min(min, m.MinSize + header)
			max = math.max(max, m.MaxSize + header)
			refs = math.max(refs, m.Refs)
			retained = math.max(retained, m.MaxRetained)
			amp = math.max(amp, m.NestAmp)
			generic = generic or m.Generic
		end
		local tag = 0
		if kind == "Variant" then
			local order = n.CaseOrder
			for _, name in order do
				local ci = infos[n.Cases[name]]
				member(ci, ci.Header)
			end
			tag = if #order > 16 then 1 else 0
		elseif kind == "Either" then
			member(infos[n.A], 0)
			member(infos[n.B], 0)
		else
			member(infos[n.Ok], 0)
			member(infos[n.Err], 0)
		end
		local wrapper = if kind == "Either" then 0 else CHARGE_WRAPPER
		return tag + min,
			tag + max,
			refs,
			wrapper + retained,
			wrapper / math.max(tag + min, 1) + amp,
			wrapper / (tag + min + 1) + amp,
			generic,
			true
	elseif kind == "Unknown" then
		local max = n.MaxLength
		return 1, max, 0, math.min(GENERIC_CEILING, max * 32), 0, 0, true, true
	elseif kind == "Custom" then
		local spec = n.Custom
		return spec.MinSize,
			spec.MaxSize,
			0,
			Ops.GenericTable + 2 * spec.MaxSize,
			0,
			0,
			true,
			spec.MinSize ~= spec.MaxSize
	elseif kind == "Wrap" then
		local ii = infos[n.Inner]
		local inner = if c2s then ii.C else ii
		return inner.MinSize + ii.Header,
			inner.MaxSize + ii.Header,
			inner.Refs,
			inner.MaxRetained,
			inner.NestAmp,
			inner.Amp,
			inner.Generic,
			inner.VarInts
	end
	return leaf(0, 0, 0, false)
end

local function record(
	bits: number,
	header: number,
	d0: number,
	d1: number,
	elemBit: boolean,
	min: number,
	max: number,
	refs: number,
	retained: number,
	nest: number,
	amp: number,
	generic: boolean,
	var: boolean
): any
	local embeddedMin = min + header
	return {
		Bits = bits,
		Header = header,
		D0 = d0,
		D1 = d1,
		C = false,
		MinSize = min,
		MaxSize = max,
		Fixed = if min == max and refs == 0 and not var and not generic then embeddedMin else nil,
		MinElemBits = if elemBit then 1 else math.max(8, 8 * embeddedMin),
		Refs = refs,
		MaxRetained = retained,
		Amp = amp,
		NestAmp = nest,
		Generic = generic,
		VarInts = var,
		RefAmp = 0,
	}
end

-- Memory per reference --------------------------------------------------------
-- Byte counts cannot bound containers of zero-byte elements. RefAmp measures their
-- retained bytes per frame reference.
local function scopeRefAmp(list: { any }, count: number, c2s: boolean): number
	local amp = 0
	for i = 1, count do
		local fi = list[i]
		local r = (if c2s then fi.C else fi).RefAmp
		if r > amp then
			amp = r
		end
	end
	return amp
end

local function nodeRefAmp(node: SchemaNode, kind: string, c2s: boolean): number
	local n = node :: any
	if kind == "Array" then
		local item = n.Item
		local ik = item.Kind
		if ik == "Bool" then
			return 0
		end
		local ei = infos[if ik == "Optional" then item.Inner else item]
		local e = if c2s then ei.C else ei
		local amp = e.RefAmp
		if ik ~= "Optional" and e.MinSize + ei.Header == 0 then
			local refs = minRefs(item)
			if refs > 0 then
				amp = math.max(amp, (CHARGE_SLOT + e.MaxRetained) / refs)
			end
		end
		return amp
	elseif kind == "Map" or kind == "Set" then
		local ki = infos[n.Key]
		local k = if c2s then ki.C else ki
		local amp = k.RefAmp
		local min = k.MinSize + ki.Header
		local retained = k.MaxRetained
		local refs = minRefs(n.Key)
		if kind == "Map" then
			local vi = infos[n.Value]
			local v = if c2s then vi.C else vi
			amp = math.max(amp, v.RefAmp)
			min += v.MinSize + vi.Header
			retained += v.MaxRetained
			refs += minRefs(n.Value)
		end
		if min == 0 and refs > 0 then
			amp = math.max(amp, (2 * Ops.ChargeNode + retained) / refs)
		end
		return amp
	elseif kind == "Optional" or kind == "Wrap" then
		local ii = infos[n.Inner]
		return (if c2s then ii.C else ii).RefAmp
	elseif kind == "Variant" or kind == "Either" or kind == "Result" then
		local members: { SchemaNode }
		if kind == "Variant" then
			members = {}
			for _, name in n.CaseOrder do
				table.insert(members, n.Cases[name])
			end
		elseif kind == "Either" then
			members = { n.A, n.B }
		else
			members = { n.Ok, n.Err }
		end
		local amp = 0
		for _, m in members do
			local mi = infos[m]
			amp = math.max(amp, (if c2s then mi.C else mi).RefAmp)
		end
		return amp
	end
	return 0
end

local function link(info: any, c2s: any?): any
	if c2s then
		c2s.C = c2s
		info.C = table.freeze(c2s)
	else
		info.C = info
	end
	return table.freeze(info)
end

-- Schema checks ---------------------------------------------------------------
local function checkNode(node: SchemaNode, kind: string): (number, boolean)
	local n = node :: any
	if checkScalar(node) then
		return 0, false
	elseif kind == "Bool" then
		return 1, false
	elseif REF_KINDS[kind] then
		return 0, not (kind == "Ref" and n.Policy and n.Policy.Bind == false)
	elseif
		kind == "None"
		or kind == "VarUInt"
		or kind == "VarInt"
		or kind == "EnumItem"
		or kind == "Handle"
		or DATATYPE[kind]
	then
		return 0, false
	elseif kind == "Vector3" or kind == "Vector2" then
		local comp = n.Component
		if comp ~= nil and comp.Kind ~= "F32" and not checkScalar(comp) then
			fail(`{describe(node)}: the component must be a number codec (t.F32, t.F16, t.Int, t.Float, t.Angle, ...)`)
		end
		return 0, false
	elseif kind == "CFrame" then
		local rotation = n.Rotation
		if not CFRAME_ROTATIONS[rotation] then
			fail(`t.CFrame Rotation must be "Auto", "Aligned", "Quat" or "Exact", got {tostring(rotation)}`)
		end
		if n.Position ~= nil then
			if rotation == "Exact" then
				fail(`t.CFrame Rotation "Exact" keeps a full f32 position; remove Position`)
			end
			if not checkScalar(n.Position) then
				fail(
					`t.CFrame Position must be a number codec (t.F32, t.F16, t.Float, ...), got {describe(n.Position)}`
				)
			end
		end
		if rotation == "Quat" then
			local bits = n.Bits
			if not isInteger(bits) or bits < 8 or bits > 16 then
				fail(`t.CFrame Rotation "Quat" needs Bits in 8..16, got {tostring(bits)}`)
			end
		end
		return 0, false
	elseif kind == "Enum" or kind == "Literal" then
		if n.Hole then
			fail(`t.{kind}() member {n.Hole} is nil`)
		end
		local values = n.Values
		local count = #values
		if count == 0 then
			fail(`t.{kind}() needs at least one member`)
		end
		local limit = if kind == "Enum" then WIRE.EnumMax else WIRE.LiteralMax
		if count > limit then
			fail(`t.{kind}() has {commas(count)} members (max {commas(limit)})`)
		end
		local seen: { [any]: boolean } = {}
		for i, v in values do
			if v ~= v then
				fail(`t.{kind}() member {i} is NaN`)
			end
			if seen[v] then
				fail(`t.{kind}() lists {Validate.FormatValue(v)} twice`)
			end
			seen[v] = true
		end
		return tagBits(count), false
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		local max = n.MaxLength
		if not isInteger(max) or max < 2 or max > 20 then
			fail(`t.{kind}(max) needs a whole-number max in 2..20, got {Validate.FormatValue(max)}`)
		end
		return 0, false
	elseif kind == "String" or kind == "Buffer" then
		checkLength(n, MAX_LENGTH)
		return 0, false
	elseif kind == "Optional" then
		local ik = n.Inner.Kind
		if ik == "None" or ik == "Optional" then
			fail(`{describe(node)} is redundant; use {describe(n.Inner)}`)
		end
		local inner = infos[n.Inner] or analyze(n.Inner)
		return 1 + inner.Bits, inner.C ~= inner
	elseif kind == "Array" then
		checkLength(n, MAX_LENGTH)
		local item = n.Item
		local ik = item.Kind
		if ik == "None" then
			fail("t.Array(t.None) has no wire size; use a count (t.U16) instead.")
		end
		local itemNode = if ik == "Optional" then item.Inner else item
		if ik == "Optional" and (itemNode.Kind == "None" or itemNode.Kind == "Optional") then
			fail(`{describe(item)} is redundant inside t.Array`)
		end
		local ii = child(itemNode, 0, "[]")
		if ik ~= "Bool" and ik ~= "Optional" and ii.MinSize + ii.Header == 0 and minRefs(item) == 0 then
			fail(`t.Array({describe(item)}) has no wire size; use a count (t.U16) instead.`)
		end
		if ik == "Optional" then
			child(item, 0, "[]") -- include the optional node in the digest
		end
		return 0, ii.C ~= ii
	elseif kind == "Map" or kind == "Set" then
		checkLength(n, MAX_LENGTH)
		local kk = n.Key.Kind
		if kk == "None" or kk == "Optional" then
			fail(`{describe(node)}: keys cannot be {describe(n.Key)}`)
		end
		local ki = child(n.Key, 0, "[key]")
		local minEntry = ki.MinSize + ki.Header
		local bind = ki.C ~= ki
		if kind == "Map" then
			if n.Value.Kind == "None" then
				fail(`{describe(node)} values have no wire size; use t.Set({describe(n.Key)})`)
			end
			local vi = child(n.Value, 0, "[value]")
			minEntry += vi.MinSize + vi.Header
			bind = bind or vi.C ~= vi
		end
		if minEntry == 0 and minRefs(n.Key) + (if kind == "Map" then minRefs(n.Value) else 0) == 0 then
			fail(`{describe(node)} entries have no wire size`)
		end
		return 0, bind
	elseif kind == "Variant" then
		local order = n.CaseOrder
		local count = #order
		if count == 0 then
			fail("t.Variant({}) needs at least one case")
		elseif count > WIRE.VariantMax then
			fail(`t.Variant has {count} cases (max {WIRE.VariantMax})`)
		end
		local bind = false
		for _, name in order do
			local ci = child(n.Cases[name], 2, name)
			bind = bind or ci.C ~= ci
		end
		return tagBits(count), bind
	elseif kind == "Either" then
		local a, b = Validate.TypeClasses(n.A), Validate.TypeClasses(n.B)
		if a == nil or b == nil then
			fail(`{describe(node)}: t.Unknown, t.Custom and t.Wrap members cannot be told apart by type; use t.Variant`)
		end
		for cls in a :: { [string]: boolean } do
			if (b :: { [string]: boolean })[cls] then
				local word = CLASS_WORDS[cls] or `{cls} values`
				fail(`{describe(node)} members are both {word}; use t.Variant`)
			end
		end
		local ai = child(n.A, 0, ".A")
		local bi = child(n.B, 0, ".B")
		return 1 + ai.Bits + bi.Bits, ai.C ~= ai or bi.C ~= bi
	elseif kind == "Result" then
		local oi = child(n.Ok, 0, ".Value")
		local ei = child(n.Err, 0, ".Error")
		return 1 + oi.Bits + ei.Bits, oi.C ~= oi or ei.C ~= ei
	elseif kind == "Unknown" then
		local max = n.MaxLength
		if not isInteger(max) or max < 1 or max > WIRE.C2SMaxSize * 64 then
			fail(`{describe(node)} needs a whole-number max of at least 1 byte`)
		end
		return 0, false
	elseif kind == "Custom" then
		local spec = n.Custom
		local min, max = spec.MinSize, spec.MaxSize
		if not (isInteger(min) and isInteger(max)) or min < 0 or max < 1 or min > max or max > WIRE.C2SMaxSize then
			fail(`{describe(node)} needs whole-number sizes with 0 <= MinSize <= MaxSize, 1 <= MaxSize <= 65536`)
		end
		return 0, false
	elseif kind == "Wrap" then
		local inner = infos[n.Inner] or analyze(n.Inner)
		return 0, inner.C ~= inner
	end
	fail(`unsupported codec {describe(node)}`)
	return 0, false
end

-- Schema digests --------------------------------------------------------------
-- Only a declared minimum contributes a digest token, so omitting it preserves the
-- schema hash.
local function mixLength(n: any)
	mixInt(n.MaxLength)
	local min = n.MinLength
	if min then
		mix(MARK)
		mixInt(min)
	end
end

local function nodeDigest(node: SchemaNode, kind: string)
	local n = node :: any
	if kind == "Int" then
		mixReal(n.Min)
		mixReal(n.Max)
	elseif kind == "Float" then
		mixReal(n.Min)
		mixReal(n.Max)
		if n.Step then
			mix(1)
			mixReal(n.Step)
			local steps = Ops.FloatSteps(n.Min, n.Max, n.Step)
			mixInt(steps)
			mix(Ops.Width(steps))
		else
			mix(0)
		end
	elseif kind == "String" then
		mixLength(n)
		mix((if n.AllowControl then 1 else 0) + (if n.NoRichText then 2 else 0) + (if n.Compact then 4 else 0))
	elseif kind == "Buffer" or kind == "Unknown" or kind == "NumberSequence" or kind == "ColorSequence" then
		mixLength(n)
	elseif kind == "Literal" or kind == "Enum" then
		mixInt(#n.Values)
		for _, v in n.Values do
			local t = type(v)
			if t == "string" then
				mix(1)
				mixText(v)
			elseif t == "number" then
				mix(2)
				mixReal(v)
			else
				mix(if v == true then 3 else 4)
			end
		end
	elseif kind == "EnumItem" or kind == "Ticket" then
		mixText(n.EnumName or n.Scope)
	elseif kind == "Vector3" or kind == "Vector2" then
		if n.Component then
			mix(1)
			mixInfo(analyze(n.Component))
		else
			mix(0)
		end
	elseif kind == "CFrame" then
		mix(ROTATION[n.Rotation])
		mixInt(n.Bits or 0)
		if n.Position then
			mix(1)
			mixInfo(analyze(n.Position))
		else
			mix(0)
		end
	elseif kind == "Instance" or kind == "Player" or kind == "AnyInstance" or kind == "Handle" then
		mixText(n.ClassName)
	elseif kind == "Ref" then
		mixText(n.ClassName)
		mix(if n.Policy and n.Policy.Bind == false then 0 else 1)
	elseif kind == "Optional" or kind == "Wrap" then
		mixInfo(infos[n.Inner])
	elseif kind == "Array" then
		mixLength(n)
		mixInfo(infos[n.Item])
	elseif kind == "Map" then
		mixLength(n)
		mixInfo(infos[n.Key])
		mixInfo(infos[n.Value])
	elseif kind == "Set" then
		mixLength(n)
		mixInfo(infos[n.Key])
	elseif kind == "Variant" then
		mixInt(#n.CaseOrder)
		for _, name in n.CaseOrder do
			mixText(name)
			mixInfo(infos[n.Cases[name]])
		end
	elseif kind == "Either" then
		mixInfo(infos[n.A])
		mixInfo(infos[n.B])
	elseif kind == "Result" then
		mixInfo(infos[n.Ok])
		mixInfo(infos[n.Err])
	elseif kind == "Custom" then
		mixText(n.Custom.Id)
		mixInt(n.Custom.MinSize)
		mixInt(n.Custom.MaxSize)
	end
end

-- Struct layout ---------------------------------------------------------------
local function scopeCandidates(nodes: { SchemaNode }, list: { any }, count: number): { boolean }?
	local base = 0
	local own = table.create(count, 0)
	for i = 1, count do
		base += list[i].Bits
		own[i] = hoistBits(nodes[i])
	end
	return (hoist(base, own, count))
end

-- AFlat counts tables always decoded with the scope, including hoisted structs.
-- Optional hoisted tables need a separate bound because their bodies may be absent.
local function scopeInfo(
	nodes: { SchemaNode },
	list: { any },
	count: number,
	c2s: boolean,
	own: number,
	d0: number,
	d1: number,
	hoisted: { boolean }?
): any
	local bits = 0
	local min, max, refs, retained = 0, 0, 0, 0
	local flat, q, inner = own, 0, 0
	local generic, var = false, false
	for i = 1, count do
		local fi = list[i]
		local f = if c2s then fi.C else fi
		local fmin, fmax = f.MinSize, f.MaxSize
		refs += f.Refs
		retained += f.MaxRetained
		if f.Generic then
			generic = true
		end
		if f.VarInts or fmin ~= fmax then
			var = true
		end
		bits += fi.Bits
		if hoisted and hoisted[i] then
			local node = nodes[i]
			bits += hoistBits(node)
			fmax -= 1 -- one header byte for up to seven bits
			if node.Kind == "Struct" then
				fmin -= 1
				flat += f.AFlat
				q = math.max(q, f.QAmp)
				inner = math.max(inner, f.IAmp)
			else
				local si = infos[(node :: any).Inner]
				local sf = if c2s then si.C else si
				q = math.max(q, sf.AFlat / sf.Body, sf.QAmp)
				inner = math.max(inner, sf.IAmp)
			end
		else
			inner = math.max(inner, f.NestAmp)
		end
		min += fmin
		max += fmax
	end
	local header = (bits + 7) // 8
	min += header
	max += header
	local info = record(
		0,
		0,
		d0,
		d1,
		false,
		min,
		max,
		refs,
		retained + own,
		math.max(flat / math.max(min, 1), q) + inner,
		math.max(flat / (min + 1), q) + inner,
		generic,
		var
	)
	info.HeaderBits, info.Body, info.AFlat, info.QAmp, info.IAmp = bits, min - header, flat, q, inner
	info.Hoist = hoisted
	return info
end

-- Both peers use the server-to-client heap bound to decide whether to hoist. Hoisting
-- must stay within the larger of the original bound and INLINE_AMP.
local function scopeDecide(nodes: { SchemaNode }, list: { any }, count: number, own: number): { boolean }?
	local candidates = scopeCandidates(nodes, list, count)
	if candidates == nil then
		return nil
	end
	local without = scopeInfo(nodes, list, count, false, own, 0, 0, nil).NestAmp
	local with = scopeInfo(nodes, list, count, false, own, 0, 0, candidates).NestAmp
	return if with <= math.max(without, INLINE_AMP) then candidates else nil
end

-- A shared bit row must satisfy the same heap amplification limit as hoisted fields.
function rowBitsOf(node: SchemaNode): number
	local item = (node :: any).Item
	if item.Kind ~= "Struct" then
		return 0
	end
	local e = infos[item]
	local bits = e.InlineBits
	if bits == 0 then
		return 0
	end
	local plain = math.max(CHARGE_TABLE, CHARGE_SLOT / math.max(e.MinSize, 1) + e.NestAmp)
	local row = math.max(CHARGE_TABLE, math.max((CHARGE_SLOT + e.AFlat) / (e.Body + bits / 8), e.QAmp) + e.IAmp)
	return if row <= math.max(plain, INLINE_AMP) then bits else 0
end

-- Only structs with at least one server-to-client body byte can share a header.
local function inlineBits(info: any, s2c: any)
	local bits = info.HeaderBits
	info.InlineBits = if bits > 0 and s2c.Body >= 1 then bits else 0
end

local CODE_STRUCT = KIND_CODE.Struct

local function analyzeStruct(node: SchemaNode): any
	local n = node :: any
	local order = n.FieldOrder
	local count = #order
	if count == 0 then
		fail("t.Struct({}) needs at least one field (use t.None for an empty payload)")
	end
	local fields = n.Fields
	local bits, min, max, refs, retained, amp, refAmp = 0, 0, 0, 0, 0, 0, 0
	local generic, var, bind, nested = false, false, false, false
	local a = (CODE_STRUCT * M0 + count) % P0
	local b = (CODE_STRUCT * M1 + count) % P1
	for i = 1, count do
		local key = order[i]
		local field = fields[key]
		local fi = infos[field]
		if fi == nil then
			depth += 1
			segKind[depth], segText[depth] = 1, key
			fi = analyze(field)
			depth -= 1
		end
		bits += fi.Bits
		if fi.C ~= fi then
			bind = true
		end
		local fmin, fmax = fi.MinSize, fi.MaxSize
		min += fmin
		max += fmax
		refs += fi.Refs
		retained += fi.MaxRetained
		local fa = fi.NestAmp
		if fa > amp then
			amp = fa
		end
		if fi.Generic then
			generic = true
		end
		if fi.VarInts or fmin ~= fmax then
			var = true
		end
		local fr = fi.RefAmp
		if fr > refAmp then
			refAmp = fr
		end
		if not nested and hoistBits(field) > 0 then
			nested = true
		end
		local s0, s1 = strings0[key], nil
		if s0 then
			s1 = strings1[key]
		else
			s0, s1 = stringDigest(key)
		end
		a = ((a * M0 + s0) % P0 * M0 + fi.D0) % P0
		b = ((b * M1 + s1) % P1 * M1 + fi.D1) % P1
	end
	if bits > MAX_HEADER_BITS then
		fail(
			`needs {bits} header bits (one per Bool or Optional, plus enum tags); a struct holds at most {MAX_HEADER_BITS}: move some fields into a nested struct`
		)
	end
	local header = (bits + 7) // 8
	min += header
	max += header
	local own = Ops.TableRetained(count, 0)
	local d0, d1 = finish0(a), finish1(b)
	local nodes: { SchemaNode }, list: { any } = nil :: any, nil :: any
	if nested or bind then
		nodes, list = table.create(count) :: { SchemaNode }, table.create(count) :: { any }
		for i = 1, count do
			local field = fields[order[i]]
			nodes[i], list[i] = field, infos[field]
		end
	end
	local info
	local hoisted = if nested and bits > 0 then scopeDecide(nodes, list, count, own) else nil
	if hoisted then
		info = scopeInfo(nodes, list, count, false, own, d0, d1, hoisted)
	else
		info = record(
			0,
			0,
			d0,
			d1,
			false,
			min,
			max,
			refs,
			retained + own,
			own / math.max(min, 1) + amp,
			own / (min + 1) + amp,
			generic,
			var
		)
		info.HeaderBits, info.Body, info.AFlat, info.QAmp, info.IAmp = bits, min - header, own, 0, amp
	end
	inlineBits(info, info)
	local c2s = nil
	if bind then
		c2s = scopeInfo(nodes, list, count, true, own, d0, d1, hoisted)
		c2s.RefAmp = scopeRefAmp(list, count, true)
		inlineBits(c2s, info)
	end
	info.RefAmp = refAmp
	info = link(info, c2s)
	infos[node] = info
	return info
end

function analyze(node: SchemaNode): any
	local hit = infos[node]
	if hit then
		return hit
	end
	local kind = node.Kind
	if kind == "Struct" then
		return analyzeStruct(node)
	end
	local bits, bind = checkNode(node, kind)
	if bits > MAX_HEADER_BITS then
		fail(
			`needs {bits} header bits (one per Bool, Optional, Either or Result, plus enum tags); a value holds at most {MAX_HEADER_BITS}: move a branch into a nested struct`
		)
	end
	local d0, d1
	if kind == "Clamp" then
		-- Clamp affects only the sender. The receiver accepts the same values as the
		-- inner codec, so both have the same digest.
		local inner = analyze((node :: any).Inner)
		d0, d1 = inner.D0, inner.D1
	else
		local savedA, savedB = A, B
		local code = KIND_CODE[kind]
		A, B = code, code
		nodeDigest(node, kind)
		d0, d1 = finish0(A), finish1(B)
		A, B = savedA, savedB
	end
	local header = (bits + 7) // 8
	local elemBit = kind == "Bool" or kind == "Optional"
	local info = record(bits, header, d0, d1, elemBit, nodeBody(node, kind, false))
	if kind == "Array" then
		info.RowBits = rowBitsOf(node)
	end
	info.RefAmp = nodeRefAmp(node, kind, false)
	local c2s = nil
	if bind then
		c2s = record(bits, header, d0, d1, elemBit, nodeBody(node, kind, true))
		c2s.RefAmp = nodeRefAmp(node, kind, true)
		c2s.RowBits = info.RowBits
	end
	info = link(info, c2s)
	infos[node] = info
	return info
end

-- Public queries --------------------------------------------------------------
--- A define error can interrupt a traversal. Reset the path on every entry.
function Analysis.Of(node: SchemaNode): any
	local hit = infos[node]
	if hit then
		return hit
	end
	rootPath = "schema"
	depth = 0
	return analyze(node)
end

function Analysis.Check(node: SchemaNode, path: string, index: number?): any
	local hit = infos[node]
	if hit then
		return hit
	end
	rootPath = path
	if index then
		depth = 1
		segKind[1], segText[1] = 3, index
	else
		depth = 0
	end
	local info = analyze(node)
	depth = 0
	return info
end

function Analysis.Tuple(nodes: { SchemaNode }, c2s: boolean): any
	local count = #nodes
	local list = table.create(count)
	for i, node in nodes do
		list[i] = Analysis.Of(node)
	end
	local info = scopeInfo(nodes, list, count, c2s, 0, 0, 0, scopeDecide(nodes, list, count, 0))
	info.RefAmp = scopeRefAmp(list, count, c2s)
	return link(info, nil)
end

return Analysis
