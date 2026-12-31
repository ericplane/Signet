--!strict
-- Tests need to reach the receiver's checks with values the sender would refuse. Forge
-- encodes simulated client payloads without validating them first.

type Node = { [string]: any }

-- Each Forge.Encode call has its own writer.
type W = {
	B: buffer,
	Cap: number,
	C: number,
	Refs: { any },
	RefN: number,
	Quant: any,
	RefsCodec: any,
	Writer: any,
	C2S: boolean,
	Fakes: { [any]: true }?,
}

type Member = { Node: Node, Value: any, Path: string, Hoisted: boolean? }

local Forge = {}

local FAIL_PREFIX = "SignetTest: Forge: "

local function fail(path: string, message: string): never
	error(FAIL_PREFIX .. path .. ": " .. message, 0)
end

local function show(v: any): string
	if type(v) == "string" then
		return string.format("%q", v)
	end
	return tostring(v)
end

local function kindName(node: Node): string
	return "t." .. tostring(node.Kind)
end

local function reserve(w: W, n: number)
	local need = w.C + n
	if need <= w.Cap then
		return
	end
	local cap = w.Cap
	while cap < need do
		cap *= 2
	end
	local nb = buffer.create(cap)
	buffer.copy(nb, 0, w.B, 0, w.C)
	w.B, w.Cap = nb, cap
end

local function isInteger(v: any): boolean
	return type(v) == "number" and v == v // 1 and v - v == 0
end

local SYMBOLS = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _"

-- Compact text packs six bits per character, starting at the low end. A nil result
-- means the text travels unchanged.
local function sixBits(text: string): string?
	if #text < 4 then
		return nil
	end
	local out, bits, have = {}, 0, 0
	for i = 1, #text do
		local at = string.find(SYMBOLS, string.sub(text, i, i), 1, true)
		if at == nil then
			return nil
		end
		bits += (at - 1) * 2 ^ have
		have += 6
		if have >= 8 then
			table.insert(out, string.char(bits % 256))
			bits //= 256
			have -= 8
		end
	end
	return table.concat(out) .. (if have > 0 then string.char(bits) else "")
end

-- Writes an unsigned integer in little-endian order using 1, 2, 3, 4, 6 or 7 bytes.
local function writeUInt(w: W, v: number, width: number)
	reserve(w, width)
	local b, c = w.B, w.C
	if width == 1 then
		buffer.writeu8(b, c, v)
	elseif width == 2 then
		buffer.writeu16(b, c, v)
	elseif width == 3 then
		buffer.writeu16(b, c, v % 65536)
		buffer.writeu8(b, c + 2, v // 65536)
	elseif width == 4 then
		buffer.writeu32(b, c, v)
	else
		buffer.writeu32(b, c, v % 4294967296)
		local high = v // 4294967296
		for i = 0, width - 5 do
			buffer.writeu8(b, c + 4 + i, high % 256)
			high //= 256
		end
	end
	w.C = c + width
end

local function checkedUInt(w: W, v: any, width: number, path: string, node: Node)
	if not isInteger(v) or v < 0 or v >= 2 ^ (8 * width) then
		fail(path, `{show(v)} does not fit {kindName(node)} ({width} byte{if width == 1 then "" else "s"})`)
	end
	writeUInt(w, v, width)
end

local function writeF32(w: W, v: number)
	reserve(w, 4)
	buffer.writef32(w.B, w.C, v)
	w.C += 4
end

local function writeF64(w: W, v: number)
	reserve(w, 8)
	buffer.writef64(w.B, w.C, v)
	w.C += 8
end

local function writeVarUInt(w: W, v: number)
	reserve(w, 10)
	w.C = w.Writer.VarUInt(w.B, w.C, v)
end

local function writeVarInt(w: W, v: number)
	reserve(w, 10)
	w.C = w.Writer.VarInt(w.B, w.C, v)
end

local function number(v: any, path: string, node: Node): number
	if type(v) ~= "number" then
		fail(path, `{show(v)} does not fit {kindName(node)} (expected a number)`)
	end
	return v
end

local function finite(v: any, path: string, node: Node): number
	local x = number(v, path, node)
	if x - x ~= 0 then
		fail(path, `{show(v)} has no encoding in {kindName(node)}`)
	end
	return x
end

-- Returns the fewest bytes that can hold every unsigned index through `max`.
local function widthFor(max: number): number
	return if max < 256 then 1 elseif max < 65536 then 2 elseif max < 16777216 then 3 else 4
end

local function f16Bits(w: W, x: number): number
	if x ~= x then
		return 0x7E00
	end
	local sign = if x < 0 or (x == 0 and 1 / x < 0) then 0x8000 else 0
	if math.abs(x) > 65504 then
		return sign + 0x7C00
	end
	return w.Quant.F16Bits(x)
end

local function f24Bits(w: W, x: number): number
	-- F24 has one sign bit, six exponent bits and 17 mantissa bits. Exponent 63 marks
	-- infinity or NaN.
	if x ~= x then
		return 0x7F0000
	elseif x == math.huge then
		return 0x7E0000
	elseif x == -math.huge then
		return 0xFE0000
	end
	return w.Quant.F24Bits(x)
end

-- Wrappers and tags -----------------------------------------------------------

-- Only the inner codec writes bytes for t.Wrap and t.Clamp. Apply the wrapper's
-- conversion before passing the value on.
local function unwrap(node: Node, v: any): (Node, any)
	while true do
		local kind = node.Kind
		if kind == "Wrap" then
			-- For t.Refine, ToWire is the check that Forge must skip.
			if node.Refine == nil then
				v = node.ToWire(v)
			end
			node = node.Inner
		elseif kind == "Clamp" then
			node = node.Inner
		else
			return node, v
		end
	end
end

local function tagBits(n: number): number
	local bits = 0
	while 2 ^ bits < n do
		bits += 1
	end
	return bits
end

-- Tags index case names for Variant and values for Enum and Literal.
local function tagMembers(node: Node): { any }
	return if node.Kind == "Variant" then node.CaseOrder else node.Values
end

local function isTagged(kind: string): boolean
	return kind == "Enum" or kind == "Literal" or kind == "Variant"
end

-- Returns the zero-based tag or, for a non-member, the first tag out of range.
local function tagOf(node: Node, v: any): number
	local members = tagMembers(node)
	local key = if node.Kind == "Variant" then (if type(v) == "table" then v.Type else nil) else v
	local index = table.find(members, key)
	return if index then index - 1 else #members
end

-- Only sets of 2 to 16 members need header bits. A single member needs no tag and
-- larger sets carry the tag in the body.
local function headerTagBits(node: Node): number
	local n = #tagMembers(node)
	return if n >= 2 and n <= 16 then tagBits(n) else 0
end

local NUMBER_KINDS = {
	U8 = true,
	U16 = true,
	U24 = true,
	U32 = true,
	I8 = true,
	I16 = true,
	I24 = true,
	I32 = true,
	VarUInt = true,
	VarInt = true,
	F16 = true,
	F24 = true,
	F32 = true,
	F64 = true,
	RawF32 = true,
	RawF64 = true,
	Int = true,
	Float = true,
	Angle = true,
	Timestamp = true,
}

local TABLE_KINDS = { Struct = true, Array = true, Map = true, Set = true, Variant = true, Result = true }

local DATATYPE_KINDS = {
	Vector3 = "Vector3",
	Vector2 = "Vector2",
	CFrame = "CFrame",
	Color3 = "Color3",
	Color3Hdr = "Color3",
	UDim = "UDim",
	UDim2 = "UDim2",
	BrickColor = "BrickColor",
	NumberRange = "NumberRange",
	NumberSequence = "NumberSequence",
	ColorSequence = "ColorSequence",
	DateTime = "DateTime",
	EnumItem = "EnumItem",
	String = "string",
	Buffer = "buffer",
	Bool = "boolean",
	None = "nil",
	Ticket = "string",
}

local INSTANCE_KINDS = { Instance = true, Player = true, AnyInstance = true, Ref = true }

-- These kinds put flags in the scope header. None takes the same path but uses no bits
-- or bytes.
local FLAG_KINDS = {
	Bool = true,
	Optional = true,
	Either = true,
	Result = true,
	Enum = true,
	Literal = true,
	Variant = true,
	None = true,
}

-- The two branches of t.Either must accept disjoint sets of types, so typeof can choose
-- the branch.
local function matches(w: W, node: Node, v: any): boolean
	local kind = node.Kind
	local t = typeof(v)
	if w.Fakes ~= nil and w.Fakes[v] then
		t = "Instance"
	end
	if NUMBER_KINDS[kind] or kind == "Clamp" then
		return t == "number"
	elseif TABLE_KINDS[kind] then
		return t == "table"
	elseif INSTANCE_KINDS[kind] then
		return t == "Instance"
	elseif kind == "Handle" then
		return t == "InstanceHandle"
	elseif kind == "Optional" then
		return v == nil or matches(w, node.Inner, v)
	elseif kind == "Enum" or kind == "Literal" then
		for _, member in node.Values do
			if typeof(member) == t then
				return true
			end
		end
		return false
	end
	local class = DATATYPE_KINDS[kind]
	if class ~= nil then
		return t == class
	end
	-- There is no type to compare for t.Wrap, t.Custom or t.Unknown.
	return true
end

local encodeValue: (w: W, node: Node, v: any, path: string) -> ()

-- Scope headers ---------------------------------------------------------------

local function headerBits(node: Node): number
	local kind = node.Kind
	if kind == "Bool" then
		return 1
	elseif kind == "Optional" then
		return 1 + headerBits(node.Inner)
	elseif kind == "Either" then
		return 1 + headerBits(node.A) + headerBits(node.B)
	elseif kind == "Result" then
		return 1 + headerBits(node.Ok) + headerBits(node.Err)
	elseif isTagged(kind) then
		return headerTagBits(node)
	end
	return 0
end

local analysisOf: (node: Node) -> any = function(_node: Node): any
	return nil
end
local tupleHoist: (nodes: { Node }) -> { boolean }? = function(_nodes: { Node }): { boolean }?
	return nil
end

local structBitsMemo: { [Node]: number } = setmetatable({}, { __mode = "k" }) :: any
local sizes: { [Node]: any } = setmetatable({}, { __mode = "k" }) :: any

-- Counts the struct's header bits, including those of nested structs that share its
-- header.
local function structBits(node: Node): number
	local hit = structBitsMemo[node]
	if hit then
		return hit
	end
	local info = analysisOf(node)
	local hoist = if info then info.Hoist else nil
	local total = 0
	for i, key in node.FieldOrder do
		local field = node.Fields[key]
		total += headerBits(field)
		if hoist and hoist[i] then
			total += structBits(if field.Kind == "Optional" then field.Inner else field)
		end
	end
	structBitsMemo[node] = total
	return total
end

local function markHoisted(members: { Member }, hoist: { boolean }?)
	for i, m in members do
		m.Hoisted = hoist ~= nil and hoist[i] == true
	end
end

-- Marks the members whose flags belong in the containing struct's header.
local function structMembers(node: Node, v: any, path: string): { Member }
	if type(v) ~= "table" then
		fail(path, `{show(v)} does not fit t.Struct (expected a table)`)
	end
	local members: { Member } = {}
	for i, key in node.FieldOrder do
		members[i] = { Node = node.Fields[key], Value = v[key], Path = path .. "." .. key }
	end
	local info = analysisOf(node)
	markHoisted(members, if info then info.Hoist else nil)
	return members
end

-- The decoder checks for zero padding where an optional is absent or a branch is
-- unused.
local function zeroBits(bits: { { number } }, width: number)
	if width > 0 then
		table.insert(bits, { 0, width })
	end
end

-- Appends each flag as a { value, width } pair in the order Size.Bits expects.
local function collectFlags(w: W, node: Node, v: any, path: string, bits: { { number } }, hoisted: boolean?)
	local kind = node.Kind
	if hoisted and kind == "Struct" then
		for _, m in structMembers(node, v, path) do
			collectFlags(w, m.Node, m.Value, m.Path, bits, m.Hoisted)
		end
	elseif hoisted then -- a t.Optional struct
		table.insert(bits, { if v ~= nil then 1 else 0, 1 })
		if v ~= nil then
			collectFlags(w, node.Inner, v, path, bits, true)
		else
			zeroBits(bits, structBits(node.Inner))
		end
	elseif kind == "Bool" then
		if type(v) ~= "boolean" then
			fail(path, `{show(v)} does not fit t.Bool (expected a boolean)`)
		end
		table.insert(bits, { if v then 1 else 0, 1 })
	elseif kind == "Optional" then
		local inner: Node = node.Inner
		table.insert(bits, { if v ~= nil then 1 else 0, 1 })
		if v ~= nil then
			collectFlags(w, inner, v, path, bits)
		else
			zeroBits(bits, headerBits(inner))
		end
	elseif kind == "Either" then
		local takeA = matches(w, node.A, v)
		table.insert(bits, { if takeA then 0 else 1, 1 })
		if takeA then
			collectFlags(w, node.A, v, path, bits)
			zeroBits(bits, headerBits(node.B))
		else
			zeroBits(bits, headerBits(node.A))
			collectFlags(w, node.B, v, path, bits)
		end
	elseif kind == "Result" then
		if type(v) ~= "table" then
			fail(path, `{show(v)} does not fit t.Result (expected \{ Ok, Value } or \{ Ok, Error })`)
		end
		local ok = v.Ok == true
		table.insert(bits, { if ok then 1 else 0, 1 })
		if ok then
			collectFlags(w, node.Ok, v.Value, path .. ".Value", bits)
			zeroBits(bits, headerBits(node.Err))
		else
			zeroBits(bits, headerBits(node.Ok))
			collectFlags(w, node.Err, v.Error, path .. ".Error", bits)
		end
	elseif isTagged(kind) then
		local width = headerTagBits(node)
		if width > 0 then
			local tag = tagOf(node, v)
			if tag >= 2 ^ width then
				fail(path, `{show(v)} is not a member of {kindName(node)}, and its {width}-bit tag has no spare value`)
			end
			table.insert(bits, { tag, width })
		end
	end
end

local function writeHeader(w: W, bits: { { number } })
	local total = 0
	for _, entry in bits do
		total += entry[2]
	end
	if total == 0 then
		return
	end
	local bytes = (total + 7) // 8
	local chunks = table.create((bytes + 3) // 4, 0)
	local pos = 0
	for _, entry in bits do
		local value, width = entry[1], entry[2]
		for j = 0, width - 1 do
			if (value // 2 ^ j) % 2 == 1 then
				local p = pos + j
				local k = p // 32 + 1
				chunks[k] += 2 ^ (p % 32)
			end
		end
		pos += width
	end
	reserve(w, bytes)
	local left = bytes
	for _, chunk in chunks do
		local n = math.min(4, left)
		w.C = w.Writer.Header(w.B, w.C, n, chunk)
		left -= n
	end
end

-- Member bodies ---------------------------------------------------------------

local function encodeBody(w: W, node: Node, v: any, path: string, hoisted: boolean?)
	local kind = node.Kind
	if hoisted and kind == "Struct" then
		for _, m in structMembers(node, v, path) do
			encodeBody(w, m.Node, m.Value, m.Path, m.Hoisted)
		end
	elseif hoisted then -- a t.Optional struct
		if v ~= nil then
			encodeBody(w, node.Inner, v, path, true)
		end
	elseif kind == "Bool" or kind == "None" then
		return
	elseif kind == "Optional" then
		if v ~= nil then
			encodeBody(w, node.Inner, v, path)
		end
	elseif kind == "Either" then
		encodeBody(w, if matches(w, node.A, v) then node.A else node.B, v, path)
	elseif kind == "Result" then
		if v.Ok == true then
			encodeBody(w, node.Ok, v.Value, path .. ".Value")
		else
			encodeBody(w, node.Err, v.Error, path .. ".Error")
		end
	elseif isTagged(kind) then
		local members = tagMembers(node)
		local n = #members
		if n > 16 then
			-- A body tag fits in one byte through 256 members. Larger t.Enum catalogues
			-- need two.
			local width = if n <= 256 then 1 else 2
			local tag = tagOf(node, v)
			if tag >= 2 ^ (8 * width) then
				fail(path, `{show(v)} is not a member of {kindName(node)}, and its {width}-byte tag has no spare value`)
			end
			writeUInt(w, tag, width)
		elseif n == 1 and tagOf(node, v) ~= 0 then
			fail(path, `{show(v)} is not the only member of {kindName(node)}, which has no tag on the wire`)
		end
		if kind == "Variant" then
			local tag = tagOf(node, v)
			if tag < n then
				local case = members[tag + 1]
				encodeValue(w, node.Cases[case], v.Value, path .. ".Value")
			end
		end
	else
		encodeValue(w, node, v, path)
	end
end

local function encodeScope(w: W, members: { Member }, tuple: { Node }?)
	if tuple then
		markHoisted(members, tupleHoist(tuple))
	end
	local bits: { { number } } = {}
	for _, m in members do
		collectFlags(w, m.Node, m.Value, m.Path, bits, m.Hoisted)
	end
	writeHeader(w, bits)
	for _, m in members do
		encodeBody(w, m.Node, m.Value, m.Path, m.Hoisted)
	end
end

-- A nested value outside a member slot needs a scope of its own. A struct already has
-- one.
local function encodeNested(w: W, node: Node, v: any, path: string)
	encodeScope(w, { { Node = node, Value = v, Path = path } })
end

local INT_WIDTH = { U8 = 1, U16 = 2, U24 = 3, U32 = 4, I8 = 1, I16 = 2, I24 = 3, I32 = 4 }

local function encodeArray(w: W, node: Node, v: any, path: string)
	if type(v) ~= "table" then
		fail(path, `{show(v)} does not fit t.Array (expected a table)`)
	end
	local item: Node = node.Item
	local itemKind = item.Kind
	if itemKind == "Optional" then
		-- Holes count as absent elements. The presence bitmap comes before the elements
		-- that are present.
		local n = 0
		for k in v do
			if type(k) == "number" and k > n then
				n = k
			end
		end
		writeVarUInt(w, n)
		local bytes = (n + 7) // 8
		reserve(w, bytes)
		for i = 0, bytes - 1 do
			local byte = 0
			for j = 0, 7 do
				if v[i * 8 + j + 1] ~= nil then
					byte += 2 ^ j
				end
			end
			buffer.writeu8(w.B, w.C + i, byte)
		end
		w.C += bytes
		for i = 1, n do
			if v[i] ~= nil then
				encodeValue(w, item.Inner, v[i], `{path}[{i}]`)
			end
		end
		return
	end
	local n = #v
	writeVarUInt(w, n)
	if itemKind == "Bool" then
		local bytes = (n + 7) // 8
		reserve(w, bytes)
		for i = 0, bytes - 1 do
			local byte = 0
			for j = 0, 7 do
				local k = i * 8 + j + 1
				if k <= n then
					local bit = v[k]
					if type(bit) ~= "boolean" then
						fail(`{path}[{k}]`, `{show(bit)} does not fit t.Bool (expected a boolean)`)
					end
					if bit then
						byte += 2 ^ j
					end
				end
			end
			buffer.writeu8(w.B, w.C + i, byte)
		end
		w.C += bytes
		return
	end
	local info = analysisOf(node)
	if info and (info.RowBits or 0) > 0 then
		-- All the elements share one row of header bits before their bodies.
		local bits: { { number } } = {}
		local all = table.create(n)
		for i = 1, n do
			local members = structMembers(item, v[i], `{path}[{i}]`)
			all[i] = members
			for _, m in members do
				collectFlags(w, m.Node, m.Value, m.Path, bits, m.Hoisted)
			end
		end
		writeHeader(w, bits)
		for _, members in all do
			for _, m in members do
				encodeBody(w, m.Node, m.Value, m.Path, m.Hoisted)
			end
		end
		return
	end
	for i = 1, n do
		encodeNested(w, item, v[i], `{path}[{i}]`)
	end
end

-- CFrames and instance references ---------------------------------------------

local function encodeCFrame(w: W, node: Node, v: any, path: string)
	if typeof(v) ~= "CFrame" then
		fail(path, `{show(v)} does not fit t.CFrame (expected a CFrame)`)
	end
	local rotation = node.Rotation or "Auto"
	local position: Node? = node.Position
	local function writePosition()
		local p = v.Position
		for _, axis in { "X", "Y", "Z" } do
			local x = (p :: any)[axis]
			if position == nil then
				writeF32(w, x)
			else
				encodeNested(w, position :: Node, x, `{path}.Position.{axis}`)
			end
		end
	end
	if rotation == "Exact" then
		writePosition()
		local components = { v:GetComponents() }
		for i = 4, 12 do
			writeF32(w, components[i])
		end
		return
	end
	local aligned = w.Quant.AlignedTag(v)
	if aligned ~= nil and rotation ~= "Quat" then
		writeUInt(w, aligned, 1)
		writePosition()
		return
	end
	if rotation == "Aligned" then
		fail(path, "a rotated CFrame has no encoding in an aligned t.CFrame")
	end
	if rotation == "Quat" then
		-- The low two bits identify the omitted quaternion component. The three smaller
		-- components follow in little-endian order, each taking `bits` bits.
		local bits = node.Bits or 15
		local index, a, b, c = w.Quant.QuatEncode(v, bits)
		local scale = 2 ^ bits
		local packed = index + 4 * (a + scale * (b + scale * c))
		writeUInt(w, packed, (2 + 3 * bits + 7) // 8)
	else
		local index, a, b, c = w.Quant.QuatEncode(v, 16)
		writeUInt(w, 24 + index, 1)
		writeUInt(w, a, 2)
		writeUInt(w, b, 2)
		writeUInt(w, c, 2)
	end
	writePosition()
end

local function encodeInstanceRef(w: W, node: Node, v: any, path: string)
	if v == nil then
		fail(path, "a required Instance cannot be nil (use sim.Inject to forge ref-count attacks)")
	end
	w.RefN += 1
	w.Refs[w.RefN] = v
	local kind = node.Kind
	if kind == "Handle" then
		return
	end
	local bind = true
	local policy: any = node.Policy
	if kind == "Ref" and policy ~= nil and policy.Bind == false then
		bind = false
	end
	if w.C2S and bind then
		-- The tag needs the names on the instance.
		if type(v) ~= "table" and type(v) ~= "userdata" then
			fail(
				path,
				`{show(v)} does not fit {kindName(node)} (expected an Instance or a player of the sim, of any class; `
					.. "sim.Inject sends anything else as a ref)"
			)
		end
		writeUInt(w, w.RefsCodec.BindTag(v), 2)
	end
end

function encodeValue(w: W, node: Node, v: any, path: string)
	node, v = unwrap(node, v)
	local kind = node.Kind
	local width = INT_WIDTH[kind]
	if width ~= nil then
		if not isInteger(v) then
			fail(path, `{show(v)} does not fit {kindName(node)} ({width} byte{if width == 1 then "" else "s"})`)
		end
		if string.sub(kind, 1, 1) == "I" then
			local half = 2 ^ (8 * width - 1)
			if v < -half or v >= half then
				fail(path, `{show(v)} does not fit {kindName(node)} ({width} byte{if width == 1 then "" else "s"})`)
			end
			writeUInt(w, if v < 0 then v + 2 * half else v, width)
		else
			checkedUInt(w, v, width, path, node)
		end
	elseif kind == "F32" or kind == "RawF32" then
		writeF32(w, number(v, path, node))
	elseif kind == "F64" or kind == "RawF64" then
		writeF64(w, number(v, path, node))
	elseif kind == "F16" then
		writeUInt(w, f16Bits(w, number(v, path, node)), 2)
	elseif kind == "F24" then
		writeUInt(w, f24Bits(w, number(v, path, node)), 3)
	elseif kind == "Int" then
		local span = node.Max - node.Min
		local intWidth = if span < 2 ^ 8
			then 1
			elseif span < 2 ^ 16 then 2
			elseif span < 2 ^ 24 then 3
			elseif span < 2 ^ 32 then 4
			else 7
		-- The wire holds v - Min, so the error reports the range those bytes can hold
		-- after adding Min back.
		local top = node.Min + 2 ^ (8 * intWidth) - 1
		if not isInteger(v) or v < node.Min or v > top then
			fail(path, `{show(v)} does not fit {kindName(node)} (its {intWidth} B hold {node.Min} to {top})`)
		end
		writeUInt(w, v - node.Min, intWidth)
	elseif kind == "Float" then
		local x = number(v, path, node)
		if node.Step == nil then
			writeF32(w, x)
		else
			if x - x ~= 0 then
				fail(path, `{show(v)} has no index in {kindName(node)}`)
			end
			local steps = w.Quant.FloatSteps(node.Min, node.Max, node.Step)
			local q = w.Quant.FloatIndex(x, node.Min, node.Step)
			if q == steps - 1 and x - (node.Min + q * node.Step) > node.Max - x then
				q = steps
			end
			checkedUInt(w, q, widthFor(steps), path, node)
		end
	elseif kind == "VarUInt" then
		if not isInteger(v) or v < 0 or v > 2 ^ 53 then
			fail(path, `{show(v)} does not fit t.VarUInt`)
		end
		writeVarUInt(w, v)
	elseif kind == "VarInt" then
		if not isInteger(v) or math.abs(v) > 2 ^ 53 then
			fail(path, `{show(v)} does not fit t.VarInt`)
		end
		writeVarInt(w, v)
	elseif kind == "Angle" then
		writeUInt(w, w.Quant.AngleIndex(finite(v, path, node)), 2)
	elseif kind == "Timestamp" then
		writeUInt(w, w.Quant.TimestampEncode(finite(v, path, node)), 3)
	elseif kind == "String" or kind == "Buffer" then
		local isString = type(v) == "string"
		if not isString and typeof(v) ~= "buffer" then
			fail(path, `{show(v)} does not fit {kindName(node)}`)
		end
		local len = if isString then #v else buffer.len(v)
		if node.Compact and isString then
			if len > 383 then
				fail(path, `{len} bytes do not fit a Compact text`)
			end
			local body = sixBits(v)
			local head = if body then 1 else 0
			if len < 128 then
				writeUInt(w, len + 128 * head, 1)
			else
				writeUInt(w, 128 + head + 256 * (len - 128), 2)
			end
			v = body or v
			len = #v
		else
			writeVarUInt(w, len)
		end
		reserve(w, len)
		if isString then
			buffer.writestring(w.B, w.C, v)
		else
			buffer.copy(w.B, w.C, v, 0, len)
		end
		w.C += len
	elseif kind == "Ticket" then
		-- The server checks tickets on redemption. Any eight bytes must reach it,
		-- including forged, foreign and replayed tickets.
		if type(v) ~= "string" or #v ~= 8 then
			fail(path, `{show(v)} does not fit t.Ticket (8 bytes)`)
		end
		reserve(w, 8)
		buffer.writestring(w.B, w.C, v)
		w.C += 8
	elseif kind == "EnumItem" then
		local value = if type(v) == "number" then v elseif typeof(v) == "EnumItem" then (v :: any).Value else nil
		if not isInteger(value) or value < 0 then
			fail(path, `{show(v)} does not fit t.EnumItem`)
		end
		writeVarUInt(w, value)
	elseif kind == "Vector3" or kind == "Vector2" then
		local class = kind
		if typeof(v) ~= class then
			fail(path, `{show(v)} does not fit {kindName(node)} (expected a {class})`)
		end
		local component: Node? = node.Component
		local axes = if kind == "Vector3" then { "X", "Y", "Z" } else { "X", "Y" }
		for _, axis in axes do
			local x = (v :: any)[axis]
			if component == nil then
				writeF32(w, x)
			else
				encodeNested(w, component, x, `{path}.{axis}`)
			end
		end
	elseif kind == "CFrame" then
		encodeCFrame(w, node, v, path)
	elseif kind == "Color3" then
		if typeof(v) ~= "Color3" then
			fail(path, `{show(v)} does not fit t.Color3`)
		end
		for _, channel in { "R", "G", "B" } do
			checkedUInt(w, math.floor((v :: any)[channel] * 255 + 0.5), 1, `{path}.{channel}`, node)
		end
	elseif kind == "Color3Hdr" then
		if typeof(v) ~= "Color3" then
			fail(path, `{show(v)} does not fit t.Color3Hdr`)
		end
		for _, channel in { "R", "G", "B" } do
			writeUInt(w, f16Bits(w, (v :: any)[channel]), 2)
		end
	elseif kind == "UDim" or kind == "UDim2" then
		if typeof(v) ~= kind then
			fail(path, `{show(v)} does not fit {kindName(node)}`)
		end
		local parts = if kind == "UDim" then { v } else { (v :: any).X, (v :: any).Y }
		for _, part in parts do
			writeF32(w, part.Scale)
			local offset = part.Offset
			writeUInt(w, if offset < 0 then offset + 4294967296 else offset, 4)
		end
	elseif kind == "BrickColor" then
		if typeof(v) ~= "BrickColor" then
			fail(path, `{show(v)} does not fit t.BrickColor`)
		end
		writeUInt(w, (v :: any).Number, 2)
	elseif kind == "NumberRange" then
		if typeof(v) ~= "NumberRange" then
			fail(path, `{show(v)} does not fit t.NumberRange`)
		end
		writeF32(w, (v :: any).Min)
		writeF32(w, (v :: any).Max)
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		if typeof(v) ~= kind then
			fail(path, `{show(v)} does not fit {kindName(node)}`)
		end
		local keypoints = (v :: any).Keypoints
		checkedUInt(w, #keypoints, 1, path, node)
		for _, k in keypoints do
			writeF32(w, k.Time)
			if kind == "NumberSequence" then
				writeF32(w, k.Value)
				writeF32(w, k.Envelope)
			else
				for _, channel in { "R", "G", "B" } do
					checkedUInt(w, math.floor(k.Value[channel] * 255 + 0.5), 1, path, node)
				end
			end
		end
	elseif kind == "DateTime" then
		if typeof(v) ~= "DateTime" then
			fail(path, `{show(v)} does not fit t.DateTime`)
		end
		checkedUInt(w, (v :: any).UnixTimestampMillis, 6, path, node)
	elseif INSTANCE_KINDS[kind] or kind == "Handle" then
		encodeInstanceRef(w, node, v, path)
	elseif kind == "Array" then
		encodeArray(w, node, v, path)
	elseif kind == "Map" or kind == "Set" then
		if type(v) ~= "table" then
			fail(path, `{show(v)} does not fit {kindName(node)} (expected a table)`)
		end
		local n = 0
		for _ in v do
			n += 1
		end
		writeVarUInt(w, n)
		for key, value in v do
			local at = `{path}[{show(key)}]`
			encodeNested(w, node.Key, key, at)
			if kind == "Map" then
				encodeNested(w, node.Value, value, at)
			end
		end
	elseif kind == "Struct" then
		encodeScope(w, structMembers(node, v, path))
	elseif kind == "Custom" then
		local spec = node.Custom
		reserve(w, spec.MaxSize)
		local written = spec.Write(w.B, w.C, v)
		if not isInteger(written) or written < 0 or written > spec.MaxSize then
			fail(path, `t.Custom '{spec.Id}' Write returned {show(written)} (expected 0..{spec.MaxSize})`)
		end
		w.C += written
	elseif kind == "Unknown" then
		fail(path, "t.Unknown is not supported by Forge; craft the frame with sim.Inject")
	elseif FLAG_KINDS[kind] then
		-- Outside a member slot, the value needs its own flag header.
		encodeNested(w, node, v, path)
	else
		fail(path, `Forge does not know the schema kind {show(kind)}`)
	end
end

-- Event payloads --------------------------------------------------------------

function Forge.Encode(
	net: any,
	schema: any,
	tuple: boolean,
	direction: "C2S" | "S2C",
	...: any
): (buffer, number, { any })
	local internal = type(net) == "table" and net._Internal or nil
	local codec = type(internal) == "table" and internal.Codec or nil
	if type(codec) ~= "table" or codec.Writer == nil or codec.Quant == nil or codec.Refs == nil then
		error("SignetTest: Forge: this Signet copy does not expose _Internal.Codec (Quant, Refs, Writer)", 2)
	end
	if direction ~= "C2S" and direction ~= "S2C" then
		error(`SignetTest: Forge: direction must be "C2S" or "S2C", got {show(direction)}`, 2)
	end
	if type(schema) ~= "table" then
		error(`SignetTest: Forge: expected a schema node, got {typeof(schema)}`, 2)
	end
	local w: W = {
		B = buffer.create(64),
		Cap = 64,
		C = 0,
		Refs = {},
		RefN = 0,
		Quant = codec.Quant,
		RefsCodec = codec.Refs,
		Writer = codec.Writer,
		C2S = direction == "C2S",
		Fakes = internal.FakePlayers,
	}
	local compile = internal.Compile
	analysisOf = function(node: Node): any
		if compile == nil then
			return nil
		end
		local size = sizes[node]
		if size == nil then
			size = compile.Payload(node, { Direction = "S2C", Path = "SignetTest.Forge" }).Size
			sizes[node] = size
		end
		return size
	end
	tupleHoist = function(nodes: { Node }): { boolean }?
		if compile == nil then
			return nil
		end
		return (compile.Args(nodes, { Direction = "S2C", Path = "SignetTest.Forge" }).Size :: any).Hoist
	end
	local members: { Member } = {}
	local nodes: { Node }? = nil
	if tuple then
		nodes = schema :: { Node }
		for i, node in schema do
			members[i] = { Node = node :: Node, Value = (select(i, ...)), Path = `argument {i}` }
		end
	else
		members[1] = { Node = schema :: Node, Value = (...), Path = "data" }
	end
	local ok, err = pcall(encodeScope, w, members, nodes)
	if not ok then
		error(err, if type(err) == "string" and string.sub(err, 1, #FAIL_PREFIX) == FAIL_PREFIX then 2 else 0)
	end
	return w.B, w.C, w.Refs
end

return Forge
