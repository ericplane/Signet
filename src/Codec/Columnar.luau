--!native
--!optimize 2
--!strict
-- Fixed structs keep their fields in row order on the wire. All Bools and small enums
-- come first in one row of bits, element by element, low bit first.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)
local Quant = require(script.Parent.Quant)
local PUT = require(script.Parent.Put)

export type Layout = {
	Size: number, -- bytes per element without the header
	Bits: number, -- bits per element including the header
	RowBits: number, -- header bits of an element
	Cols: { any }, -- key, operation, byte offset in the element and field plan
	Flags: { string }?, -- up to eight Bools without enums, flag j in bit j - 1
	Mixed: Mixed?, -- all other headers
	Wide: boolean, -- requires a table for each element
	Vectors: { string }?, -- fields whose component getters may depend on element order
	Template: { [string]: any }, -- table to clone for each decoded element
	Retained: number, -- retained bytes of one decoded element table
	Masks: { number }, -- 2^(j - 1) per flag
	FlagLimit: number, -- 2^#Flags
	Write: any, -- array encoder cached on first use
	-- With at most four flags, template x + 1 already has the flags for x set. Cloning
	-- it saves a write per flag per element.
	Templates: { { [string]: any } }?,
}

-- Headers with enums or more than eight Bools use a mask for the first bit of each
-- field.
type Mixed = {
	BoolKeys: { string },
	BoolMasks: { number },
	EnumKeys: { string },
	EnumMasks: { number },
	EnumLimits: { number }, -- 2^bits
	Index: { { [any]: number } }, -- index by enum member
	Values: { { any } }, -- enum member by index
}

local Status = Const.Status
local FAIL = Status.EncodeFail
local F32_MAX = 3.4028234663852886e38

local U8, U16, F32, VEC3, VEC3A = Ops.U8, Ops.U16, Ops.F32, Ops.VEC3, Ops.VEC3A
local U32, I8, I16, I32, F64, ANGLE = Ops.U32, Ops.I8, Ops.I16, Ops.I32, Ops.F64, Ops.ANGLE

local ELIGIBLE: { [number]: boolean } = {
	[U8] = true,
	[U16] = true,
	[U32] = true,
	[I8] = true,
	[I16] = true,
	[I32] = true,
	[F32] = true,
	[F64] = true,
	[VEC3] = true,
	[VEC3A] = true,
	[ANGLE] = true,
}
-- Each of these fields takes one call to Codec/Put or Reader.Get. None runs game code
-- or charges memory.
local GENERAL: { [number]: boolean } = {
	[Ops.INT] = true,
	[Ops.QFLOAT] = true,
	[Ops.FLOAT] = true,
	[Ops.F16] = true,
	[Ops.F24] = true,
	[Ops.U24] = true,
	[Ops.I24] = true,
	[Ops.RAWF32] = true,
	[Ops.RAWF64] = true,
	[Ops.TIMESTAMP] = true,
	[Ops.VEC3C] = true,
	[Ops.ENUM8] = true,
	[Ops.ENUM16] = true,
	[Ops.LIT1] = true,
}
local ENUMH = Ops.ENUMH
-- As in Codec/Items, the accumulator can lose bits above this limit.
local MAX_ROW_BITS = 24

local readu8, readu16, readu32 = buffer.readu8, buffer.readu16, buffer.readu32
local readi8, readi16, readi32 = buffer.readi8, buffer.readi16, buffer.readi32
local readf32, readf64 = buffer.readf32, buffer.readf64
local writeu8, writeu16, writeu32 = buffer.writeu8, buffer.writeu16, buffer.writeu32
local writei8, writei16, writei32 = buffer.writei8, buffer.writei16, buffer.writei32
local writef32, writef64 = buffer.writef32, buffer.writef64
local readvectorf32x3, writevectorf32x3 = buffer.readvectorf32x3, buffer.writevectorf32x3
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local TWO_PI = Quant.TwoPi
local ANGLE_STEPS = Quant.AngleSteps
local floor = math.floor
local ANGLE_SCALE = 2 * math.pi / 65536
-- Adding this constant rounds a small number to an integer below 2^53. The added whole
-- turns disappear when the angle wraps.
local WHOLE = 1.5 * 2 ^ 52
local band, btest = bit32.band, bit32.btest
local POW2 = Ops.Pow2
local CHARGE_TABLE, CHARGE_SLOT = Ops.ChargeTable, Ops.ChargeSlot

local Columnar = {}

local function flagTemplates(template: { [string]: any }, flags: { string }, masks: { number }): { { [string]: any } }
	local limit = 2 ^ #flags
	local list = table.create(limit) :: { { [string]: any } }
	for x = 0, limit - 1 do
		local t = table.clone(template)
		for j, key in flags do
			t[key] = btest(x, masks[j])
		end
		list[x + 1] = table.freeze(t)
	end
	return list
end

function Columnar.Layout(P: any, _direction: Shapes.Direction): Layout?
	if P.Op ~= Ops.STRUCT or P.Template == nil or P.Size == nil or P.HeaderBits > MAX_ROW_BITS then
		return nil
	end
	local flags, masks = P.BoolKeys, P.BoolMasks
	local plainFlags = P.NFlags == P.NBools and #flags <= 8
	local mixed: Mixed? = nil
	if not plainFlags then
		mixed = {
			BoolKeys = flags,
			BoolMasks = masks,
			EnumKeys = {},
			EnumMasks = {},
			EnumLimits = {},
			Index = {},
			Values = {},
		}
		for j = 1, P.NFlags do
			if P.FlagKind[j] == 1 then
				continue
			end
			local plan = P.FlagPlan[j]
			if plan.Op ~= ENUMH then
				return nil
			end
			table.insert(mixed.EnumKeys, P.FlagKeys[j])
			table.insert(mixed.EnumMasks, P.FlagMask[j])
			table.insert(mixed.EnumLimits, POW2[plan.Bits])
			table.insert(mixed.Index, plan.Index)
			table.insert(mixed.Values, plan.Values)
		end
	end
	local cols = {}
	local off, wide = 0, not plainFlags
	for i = 1, P.N do
		local op, sub = P.Ops[i], P.Subs[i]
		if GENERAL[op] then
			wide = true
		elseif not ELIGIBLE[op] and op ~= ENUMH then
			return nil
		end
		if op ~= ENUMH then
			table.insert(cols, { P.Keys[i], op, off, sub })
			off += sub.Size
		end
	end
	if off == 0 and P.HeaderBits == 0 then
		return nil
	end
	local vectors: { string }? = nil
	if wide then
		for _, col in cols do
			local op = col[2]
			if op == VEC3 or op == VEC3A or op == Ops.VEC3C then
				vectors = vectors or {}
				table.insert(vectors :: { string }, col[1])
			end
		end
	end
	-- Only readers need flag templates, so wide layouts wait until the first read to
	-- build them.
	local templates = if not wide and #flags > 0 and #flags <= 4 then flagTemplates(P.Template, flags, masks) else nil
	return {
		Size = off,
		Bits = off * 8 + P.HeaderBits,
		RowBits = P.HeaderBits,
		Cols = cols,
		Flags = if plainFlags and #flags > 0 then flags else nil,
		Mixed = mixed,
		Wide = wide,
		Vectors = vectors,
		Template = P.Template,
		Retained = P.Retained,
		Masks = masks,
		FlagLimit = 2 ^ #flags,
		Write = nil,
		Templates = templates,
	}
end

-- Field writers ---------------------------------------------------------------
-- An unsigned value equals its low bits only if it is an integer in range. For signed
-- values, read the number back to check it.
local WK: { [number]: (buffer, { any }, number, number, number, string, any) -> number? } = {}
WK[U8] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: number = a[i][k]
		if band(v, 255) ~= v then
			return FAIL
		end
		writeu8(b, p, v)
		p += st
	end
	return nil
end
WK[U16] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: number = a[i][k]
		if band(v, 65535) ~= v then
			return FAIL
		end
		writeu16(b, p, v)
		p += st
	end
	return nil
end
WK[U32] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: number = a[i][k]
		if band(v, 4294967295) ~= v then
			return FAIL
		end
		writeu32(b, p, v)
		p += st
	end
	return nil
end
WK[I8] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: number = a[i][k]
		writei8(b, p, v)
		if readi8(b, p) ~= v then
			return FAIL
		end
		p += st
	end
	return nil
end
WK[I16] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: number = a[i][k]
		writei16(b, p, v)
		if readi16(b, p) ~= v then
			return FAIL
		end
		p += st
	end
	return nil
end
WK[I32] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: number = a[i][k]
		writei32(b, p, v)
		if readi32(b, p) ~= v then
			return FAIL
		end
		p += st
	end
	return nil
end
WK[F32] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: number = a[i][k]
		if not (v >= -F32_MAX and v <= F32_MAX) then
			return FAIL
		end
		writef32(b, p, v)
		p += st
	end
	return nil
end
WK[F64] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: number = a[i][k]
		if v - v ~= 0 then
			return FAIL
		end
		writef64(b, p, v)
		p += st
	end
	return nil
end
WK[VEC3] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: vector = a[i][k] -- native code reads typed vector components in place
		if VECTOR_IO and type(v) == "vector" then
			if v - v ~= ZERO then
				return FAIL
			end
			writevectorf32x3(b, p, v :: any)
		else
			local x, y, z = (v :: any).X, (v :: any).Y, (v :: any).Z
			if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
				return FAIL
			end
			writef32(b, p, x)
			writef32(b, p + 4, y)
			writef32(b, p + 8, z)
		end
		p += st
	end
	return nil
end
-- Angles can span any number of turns. Returns true if any angle is non-finite.
local function putAngles(b: buffer, p: number, x: number, y: number, z: number): boolean
	local qx = floor((x % TWO_PI) * ANGLE_STEPS + 0.5)
	local qy = floor((y % TWO_PI) * ANGLE_STEPS + 0.5)
	local qz = floor((z % TWO_PI) * ANGLE_STEPS + 0.5)
	if qx - qx ~= 0 or qy - qy ~= 0 or qz - qz ~= 0 then
		return true
	end
	writeu16(b, p, qx % 65536)
	writeu16(b, p + 2, qy % 65536)
	writeu16(b, p + 4, qz % 65536)
	return false
end
WK[VEC3A] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: vector = a[i][k] -- native code reads typed vector components in place
		local x, y, z = (v :: any).X, (v :: any).Y, (v :: any).Z
		if type(v) == "vector" and x * x + y * y + z * z < 1e4 then
			writeu16(b, p, x * ANGLE_STEPS + WHOLE)
			writeu16(b, p + 2, y * ANGLE_STEPS + WHOLE)
			writeu16(b, p + 4, z * ANGLE_STEPS + WHOLE)
		elseif putAngles(b, p, x, y, z) then
			return FAIL
		end
		p += st
	end
	return nil
end
WK[ANGLE] = function(b: buffer, a: { any }, n: number, p: number, st: number, k: string): number?
	for i = 1, n do
		local v: number = a[i][k]
		local q = floor((v % TWO_PI) * ANGLE_STEPS + 0.5)
		if not (q * q < 2 ^ 106) then
			if q - q ~= 0 then
				return FAIL
			end
			q %= 65536
		end
		writeu16(b, p, q)
		p += st
	end
	return nil
end

local function writeGeneral(b: buffer, a: { any }, n: number, p: number, st: number, k: string, sub: any): number?
	local put = PUT[sub.Op]
	for i = 1, n do
		if put(sub, b, p, a[i][k]) then
			return FAIL
		end
		p += st
	end
	return nil
end
for op in GENERAL do
	WK[op] = writeGeneral
end

-- Header writers --------------------------------------------------------------
-- Four flags per element fit two elements in each byte, low nibble first. The row
-- starts at p. A missing or non-boolean flag returns true.
local function writeNibbles(flags: { string }, b: buffer, p: number, array: { any }, n: number): boolean
	local k1, k2, k3, k4 = flags[1], flags[2], flags[3], flags[4]
	for i = 1, n, 2 do
		local e, bits = array[i], 0
		local x1, x2, x3, x4 = e[k1], e[k2], e[k3], e[k4]
		if x1 == true then
			bits = 1
		elseif x1 ~= false then
			return true
		end
		if x2 == true then
			bits += 2
		elseif x2 ~= false then
			return true
		end
		if x3 == true then
			bits += 4
		elseif x3 ~= false then
			return true
		end
		if x4 == true then
			bits += 8
		elseif x4 ~= false then
			return true
		end
		if i < n then
			e = array[i + 1]
			x1, x2, x3, x4 = e[k1], e[k2], e[k3], e[k4]
			if x1 == true then
				bits += 16
			elseif x1 ~= false then
				return true
			end
			if x2 == true then
				bits += 32
			elseif x2 ~= false then
				return true
			end
			if x3 == true then
				bits += 64
			elseif x3 ~= false then
				return true
			end
			if x4 == true then
				bits += 128
			elseif x4 ~= false then
				return true
			end
		end
		writeu8(b, p, bits)
		p += 1
	end
	return false
end

local function writeFlags(flags: { string }, b: buffer, p: number, array: { any }, n: number): boolean
	local nflags = #flags
	local k1, k2, k3 = flags[1], flags[2], flags[3]
	local acc, at = 0, 1 -- the unwritten bits, and the next flag's place value
	if nflags == 1 then
		for i = 1, n do
			local x1 = array[i][k1]
			if x1 == true then
				acc += at
			elseif x1 ~= false then
				return true
			end
			if at == 128 then
				writeu8(b, p, acc)
				p += 1
				acc, at = 0, 1
			else
				at *= 2
			end
		end
	elseif nflags == 2 then
		for i = 1, n do
			local e = array[i]
			local x1, x2 = e[k1], e[k2]
			if x1 == true then
				acc += at
			elseif x1 ~= false then
				return true
			end
			if x2 == true then
				acc += at * 2
			elseif x2 ~= false then
				return true
			end
			if at == 64 then
				writeu8(b, p, acc)
				p += 1
				acc, at = 0, 1
			else
				at *= 4
			end
		end
	else
		for i = 1, n do
			local e = array[i]
			if nflags == 3 then
				local x1, x2, x3 = e[k1], e[k2], e[k3]
				if x1 == true then
					acc += at
				elseif x1 ~= false then
					return true
				end
				if x2 == true then
					acc += at * 2
				elseif x2 ~= false then
					return true
				end
				if x3 == true then
					acc += at * 4
				elseif x3 ~= false then
					return true
				end
				at *= 8
			else
				for _, key in flags do
					local x = e[key]
					if x == true then
						acc += at
					elseif x ~= false then
						return true
					end
					at *= 2
				end
			end
			if at >= 256 then
				writeu8(b, p, acc) -- low byte
				p += 1
				acc //= 256
				at //= 256
			end
		end
	end
	if at > 1 then
		writeu8(b, p, acc)
	end
	return false
end

-- Returns true if a Bool or enum in the header has an invalid value.
local function writeMixed(mixed: Mixed, bits: number, b: buffer, p: number, array: { any }, n: number): boolean
	local boolKeys, boolMasks = mixed.BoolKeys, mixed.BoolMasks
	local enumKeys, enumMasks, indexes = mixed.EnumKeys, mixed.EnumMasks, mixed.Index
	local nb, ne, width = #boolKeys, #enumKeys, POW2[bits]
	local acc, at = 0, 1 -- the unwritten bits, and the next element's place value
	for i = 1, n do
		local e = array[i]
		local h = 0
		for j = 1, ne do
			local index = indexes[j][e[enumKeys[j]]]
			if index == nil then
				return true
			end
			h += index * enumMasks[j]
		end
		for j = 1, nb do
			local x = e[boolKeys[j]]
			if x == true then
				h += boolMasks[j]
			elseif x ~= false then
				return true
			end
		end
		acc += h * at
		at *= width
		while at >= 256 do
			writeu8(b, p, acc % 256)
			p += 1
			acc //= 256
			at //= 256
		end
	end
	if at > 1 then
		writeu8(b, p, acc)
	end
	return false
end

--- Using the returned function directly as the array encoder keeps the stack shallow
--- under each column loop. See target in Sched/Stream. It writes the length and flags,
--- then fills the fields by column. Only complete arrays count towards the heap charge.
function Columnar.Writer(
	p: any,
	grow: (s: Shapes.Stream, need: number, used: number, held: buffer?) -> buffer,
	writeLength: (b: buffer, c: number, n: number) -> number,
	writeItems: (any, Shapes.Stream, buffer, number, { any }, number) -> (buffer, number, number?)
): (s: Shapes.Stream, b: buffer, c: number, v: any) -> (buffer, number, number?)
	local layout: Layout = p.Layout
	local writeRow: typeof(writeFlags) = if #layout.Masks == 4 then writeNibbles else writeFlags
	return function(s: Shapes.Stream, b: buffer, c: number, v: any): (buffer, number, number?)
		if type(v) ~= "table" then
			return b, c, FAIL
		end
		local n = #v
		-- A custom __len can return anything. MinLength is always at least zero.
		if n > p.MaxLength or n < p.MinLength or n % 1 ~= 0 then
			return b, c, FAIL
		end
		if c + 4 + (n * layout.Bits + 7) // 8 > s.Cap then
			b = grow(s, c + 4 + (n * layout.Bits + 7) // 8, c, b)
		end
		c = writeLength(b, c, n)
		if n == 0 then
			s.Heap += CHARGE_TABLE
			return b, c, nil
		end
		if layout.Wide then
			-- Metatables and component getters can observe field lookups. Write those
			-- arrays in element order.
			if getmetatable(v) ~= nil then
				return writeItems(p, s, b, c, v, n)
			end
			local vectors = layout.Vectors
			for j = 1, n do
				local e = v[j]
				if type(e) ~= "table" then
					return b, c, FAIL
				elseif getmetatable(e) ~= nil then
					return writeItems(p, s, b, c, v, n)
				elseif vectors then
					for _, key in vectors do
						if type(e[key]) ~= "vector" then
							return writeItems(p, s, b, c, v, n)
						end
					end
				end
			end
		end
		if layout.Flags then
			if writeRow(layout.Flags, b, c, v, n) then
				return b, c, FAIL
			end
		elseif layout.Mixed and writeMixed(layout.Mixed, layout.RowBits, b, c, v, n) then
			return b, c, FAIL
		end
		c += (n * layout.RowBits + 7) // 8
		for _, col in layout.Cols do
			if WK[col[2]](b, v, n, c + col[3], layout.Size, col[1], col[4]) then
				return b, c, FAIL
			end
		end
		s.Heap += CHARGE_TABLE + n * (CHARGE_SLOT + layout.Retained)
		return b, c + n * layout.Size, nil
	end
end

-- Field readers ---------------------------------------------------------------
-- Each reader returns the first invalid element index or zero on success. A nil output
-- checks the column without allocating element tables.

local RK: { [number]: (buffer, { any }?, number, number, number, string) -> number } = {}
RK[U8] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	if t then
		for i = 1, n do
			(t :: { any })[i][k] = readu8(b, p)
			p += st
		end
	end
	return 0
end
RK[U16] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	if t then
		for i = 1, n do
			(t :: { any })[i][k] = readu16(b, p)
			p += st
		end
	end
	return 0
end
RK[U32] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	if t then
		for i = 1, n do
			(t :: { any })[i][k] = readu32(b, p)
			p += st
		end
	end
	return 0
end
RK[I8] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	if t then
		for i = 1, n do
			(t :: { any })[i][k] = readi8(b, p)
			p += st
		end
	end
	return 0
end
RK[I16] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	if t then
		for i = 1, n do
			(t :: { any })[i][k] = readi16(b, p)
			p += st
		end
	end
	return 0
end
RK[I32] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	if t then
		for i = 1, n do
			(t :: { any })[i][k] = readi32(b, p)
			p += st
		end
	end
	return 0
end
RK[F32] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	local bad = 0
	for i = 1, n do
		local x = readf32(b, p)
		if x - x ~= 0 and bad == 0 then
			bad = i
		end
		if t then
			(t :: { any })[i][k] = x
		end
		p += st
	end
	return bad
end
RK[F64] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	local bad = 0
	for i = 1, n do
		local x = readf64(b, p)
		if x - x ~= 0 and bad == 0 then
			bad = i
		end
		if t then
			(t :: { any })[i][k] = x
		end
		p += st
	end
	return bad
end
RK[VEC3] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	local bad = 0
	if VECTOR_IO then
		for i = 1, n do
			local v: vector = readvectorf32x3(b, p) :: any
			if v - v ~= ZERO and bad == 0 then
				bad = i
			end
			if t then
				(t :: { any })[i][k] = v
			end
			p += st
		end
		return bad
	end
	for i = 1, n do
		local x, y, z = readf32(b, p), readf32(b, p + 4), readf32(b, p + 8)
		if (x - x ~= 0 or y - y ~= 0 or z - z ~= 0) and bad == 0 then
			bad = i
		end
		if t then
			(t :: { any })[i][k] = vector.create(x, y, z)
		end
		p += st
	end
	return bad
end
RK[VEC3A] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	if t then
		for i = 1, n do
			(t :: { any })[i][k] = vector.create(
				readu16(b, p) * ANGLE_SCALE,
				readu16(b, p + 2) * ANGLE_SCALE,
				readu16(b, p + 4) * ANGLE_SCALE
			)
			p += st
		end
	end
	return 0
end
RK[ANGLE] = function(b: buffer, t: { any }?, n: number, p: number, st: number, k: string): number
	if t then
		for i = 1, n do
			(t :: { any })[i][k] = readu16(b, p) * ANGLE_SCALE
			p += st
		end
	end
	return 0
end

local function readGeneral(
	get: any,
	sub: any,
	r: Shapes.Reader,
	t: { any }?,
	n: number,
	p: number,
	st: number,
	k: string
): number
	local b, before, bad = r.Buf, r.FailStatus, 0
	for i = 1, n do
		local x = get(sub, r, b, p, 0, 0)
		if r.FailStatus ~= 0 and bad == 0 then
			bad = i
		end
		if t then
			(t :: { any })[i][k] = x
		end
		p += st
	end
	if bad ~= 0 and before == 0 then
		r.FailStatus, r.FailPath = 0, nil
		return bad
	end
	return 0
end

local function readMixed(layout: Layout, mixed: Mixed, b: buffer, p: number, n: number, out: { any }?): number
	local bad = 0
	local boolKeys, boolMasks = mixed.BoolKeys, mixed.BoolMasks
	local enumKeys, enumMasks, enumLimits, values = mixed.EnumKeys, mixed.EnumMasks, mixed.EnumLimits, mixed.Values
	local nb, ne, bits = #boolKeys, #enumKeys, layout.RowBits
	local template, clone = layout.Template, table.clone
	local width = POW2[bits]
	local acc, have = 0, 1 -- the unread bits, and the place value of the next byte
	for i = 1, n do
		while have < width do
			acc += readu8(b, p) * have
			p += 1
			have *= 256
		end
		local h = acc % width
		acc //= width
		have //= width
		local e: any = if out then clone(template) else nil
		for j = 1, ne do
			local x = values[j][h // enumMasks[j] % enumLimits[j] + 1]
			if x == nil and bad == 0 then
				bad = i
			end
			if e then
				e[enumKeys[j]] = x
			end
		end
		if e then
			for j = 1, nb do
				e[boolKeys[j]] = btest(h, boolMasks[j])
			end
			(out :: { any })[i] = e
		end
	end
	return bad
end

-- Array decoding --------------------------------------------------------------
--- The caller checks bounds and padding first. Find the earliest invalid element across
--- all columns so the caller can reread just that element in field order and report its
--- first error.
function Columnar.Read(layout: Layout, r: Shapes.Reader, c: number, n: number, out: { any }?, get: any): number
	local bad = 0
	local b = r.Buf
	local size = layout.Size
	local flags = layout.Flags
	local clone = table.clone
	if flags then
		local nflags = #flags
		if out then
			local limit = layout.FlagLimit
			local templates = layout.Templates
			if not templates and nflags <= 4 then
				templates = flagTemplates(layout.Template, flags, layout.Masks)
				layout.Templates = templates
			end
			local acc, pos, p = 0, 0, c
			if templates and nflags == 4 then
				-- Two elements share each byte, low nibble first.
				for i = 1, n - 1, 2 do
					local x = readu8(b, p)
					p += 1
					out[i] = clone(templates[x % 16 + 1])
					out[i + 1] = clone(templates[x // 16 + 1])
				end
				if n % 2 == 1 then
					local x = readu8(b, p) % 16 -- readArray checks the high nibble for padding
					out[n] = clone(templates[x + 1])
				end
			elseif templates and nflags == 2 then
				local full = n // 4
				for k = 0, full - 1 do
					local x = readu8(b, p)
					p += 1
					local i = 4 * k
					out[i + 1] = clone(templates[x % 4 + 1])
					out[i + 2] = clone(templates[x // 4 % 4 + 1])
					out[i + 3] = clone(templates[x // 16 % 4 + 1])
					out[i + 4] = clone(templates[x // 64 + 1])
				end
				if 4 * full < n then
					local x = readu8(b, p)
					for i = 4 * full + 1, n do
						local v = x % 4
						x //= 4
						out[i] = clone(templates[v + 1])
					end
				end
			elseif templates and nflags == 1 then
				local i = 0
				while i < n do
					local x = readu8(b, p)
					p += 1
					for _ = 1, math.min(8, n - i) do
						local v = x % 2
						x //= 2
						i += 1
						out[i] = clone(templates[v + 1])
					end
				end
			elseif templates then
				-- Eight three-bit elements fill three bytes. The accumulator handles
				-- the remaining elements.
				local full = n // 8
				for k = 0, full - 1 do
					local x = readu16(b, p) + readu8(b, p + 2) * 65536
					p += 3
					local i = 8 * k
					for j = 1, 8 do
						local v = x % 8
						x //= 8
						out[i + j] = clone(templates[v + 1])
					end
				end
				for i = 8 * full + 1, n do
					if pos < nflags then
						acc += readu8(b, p) * POW2[pos]
						p += 1
						pos += 8
					end
					local x = acc % limit
					acc //= limit
					pos -= nflags
					out[i] = clone(templates[x + 1])
				end
			else
				local template = layout.Template
				local masks = layout.Masks
				for i = 1, n do
					if pos < nflags then
						acc += readu8(b, p) * POW2[pos]
						p += 1
						pos += 8
					end
					local x = acc % limit
					acc //= limit
					pos -= nflags
					local e = clone(template)
					for j = 1, nflags do
						e[flags[j]] = btest(x, masks[j])
					end
					out[i] = e
				end
			end
		end
	elseif layout.Mixed then
		bad = readMixed(layout, layout.Mixed, b, c, n, out)
	elseif out then
		local template = layout.Template
		for i = 1, n do
			out[i] = clone(template)
		end
	end
	c += (n * layout.RowBits + 7) // 8
	for _, col in layout.Cols do
		local op = col[2]
		local read = RK[op]
		local first = if read
			then read(b, out, n, c + col[3], size, col[1])
			else readGeneral(get[op], col[4], r, out, n, c + col[3], size, col[1])
		if first ~= 0 and (bad == 0 or first < bad) then
			bad = first
		end
	end
	return bad
end

return Columnar
