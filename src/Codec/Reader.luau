--!native
--!optimize 2
--!strict
-- The decoder validates skipped values and charges them against the same budgets.

local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Signal = require(script.Parent.Parent.Core.Signal)
local Ops = require(script.Parent.Ops)
local Heap = require(script.Parent.Heap)
local Quant = require(script.Parent.Quant)
local Refs = require(script.Parent.Refs)
local Generic = require(script.Parent.Generic)
local Columnar = require(script.Parent.Columnar)
local Validate = require(script.Parent.Validate)
local Utf8 = require(script.Parent.Utf8)
local FlatRead = require(script.Parent.FlatRead)

type Reader = Shapes.Reader

local Status = Const.Status
local TRUNC = Status.Truncated
local NONFINITE = Status.NonFinite
local RANGE = Status.Range
local PADDING = Status.Padding

-- The compiler can fold literal opcodes into comparisons. Keep these numbers in sync
-- with Codec/Ops.
local U8, U16, F32, VEC3, VEC3A, INST, U32, I8, I16, I32, F64, ANGLE = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12
local INT, QFLOAT, FLOAT, F16, F24, U24, I24, RAWF32, RAWF64, VEC3C = 13, 14, 15, 16, 17, 18, 19, 20, 21, 22
local VEC2, VEC2C, ENUM8, ENUM16, ENUMITEM, VARUINT, VARINT, STRING, BUFFER = 23, 24, 26, 27, 28, 29, 30, 31, 32
local STRUCT, ARRAY, MAP, SET, OPT, EITHER, RESULT, VARIANT, ENUMH = 33, 34, 35, 36, 37, 38, 39, 40, 41
local BOOLH, LIT1, SCOPE1, CFRAME, COLOR3, COLOR3HDR, UDIM, UDIM2 = 42, 43, 44, 45, 46, 47, 48, 49
local BRICKCOLOR, NUMRANGE, NUMSEQ, DATETIME, HANDLE, UNKNOWN, CUSTOM, WRAP = 50, 51, 52, 54, 55, 56, 57, 58
local NONE, TICKET, COMPACT, TIMESTAMP = 59, 60, 61, 25

local POW2 = Ops.Pow2
local CHARGE_SLOT = Ops.ChargeSlot
local CHARGE_TABLE = Ops.ChargeTable
local CHARGE_STRING = Ops.ChargeString
local CHARGE_USERDATA = Ops.ChargeUserdata
local CHARGE_WRAPPER = Ops.ChargeWrapper
local tableRetained = Heap.TableRetained
local GENERIC_CEILING = math.max(Const.Wire.GenericCeilingMin, 16 * Const.Wire.MaxRelFrame)
local TIMESTAMP_FUTURE = Defaults.Caps.TimestampFuture

local readu8, readu16, readu32 = buffer.readu8, buffer.readu16, buffer.readu32
local readi8, readi16, readi32 = buffer.readi8, buffer.readi16, buffer.readi32
local readf32, readf64 = buffer.readf32, buffer.readf64
local readvectorf32x3 = buffer.readvectorf32x3
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local clone = table.clone
local move = table.move
local ANGLE_SCALE = 2 * math.pi / 65536
local f16Value = Quant.F16Value
local F16_UNIT, F16_BASE, F24_UNIT, F24_BASE = Quant.F16Unit, Quant.F16Base, Quant.F24Unit, Quant.F24Base
local utf8Buffer = Utf8.Buffer

local SINK: { [any]: any } = {}

local Reader = {}

function Reader.New(interpreted: boolean?): Reader
	return {
		Interpreted = interpreted == true,
		Buf = buffer.create(0),
		Limit = 0,
		Refs = {},
		RefCount = 0,
		RefCursor = 0,
		Direction = "C2S",
		Skip = false,
		HeapUsed = 0,
		GenericLeft = GENERIC_CEILING,
		ServerTime = 0,
		MaxRewind = 1,
		Sender = nil,
		Host = nil,
		FailStatus = 0,
		FailPath = nil,
		TicketN = 0,
		Tickets = {},
		TicketScopes = {},
	}
end

function Reader.Reset(
	r: Reader,
	buf: buffer,
	start: number,
	limit: number,
	refs: { any },
	refCount: number,
	direction: Shapes.Direction
): number
	r.Buf = buf
	r.Limit = limit
	r.Refs = refs
	r.RefCount = refCount
	r.RefCursor = 0
	r.Direction = direction
	r.Skip = false
	r.HeapUsed = 0
	r.FailStatus = 0
	r.FailPath = nil
	r.TicketN = 0
	return start
end

--- Keep the first value error or race for the event. A module field keeps -O2 from
--- copying a local function into 60 callers. Array loops check for the first error
--- themselves because a frame can contain thousands of invalid items.
function Reader.Note(r: Reader, st: number, p: any)
	if r.FailStatus == 0 then
		r.FailStatus = st
		r.FailPath = if p.Node and not r.DeferPath then Validate.Describe(p.Node) else nil
	end
end

-- The server gate redeems the tickets in Security/Tickets only after the record
-- decodes.
local function noteTicket(r: Reader, token: string, scope: string)
	if r.Direction == "C2S" then
		local n = r.TicketN + 1
		r.TicketN = n
		r.Tickets[n] = token
		r.TicketScopes[n] = scope
	end
end

-- Accept only minimal LEB128 within the group cap.
local function rvar(b: buffer, c: number, limit: number, groups: number): (number, number, number)
	if c >= limit then
		return TRUNC, 0, c
	end
	local x = readu8(b, c)
	if x < 128 then
		return 0, x, c + 1
	end
	local result, mul = x - 128, 128
	c += 1
	for _ = 2, groups do
		if c >= limit then
			return TRUNC, 0, c
		end
		x = readu8(b, c)
		c += 1
		if x < 128 then
			if x == 0 then
				return Status.VarIntTooLong, 0, c
			end
			return 0, result + x * mul, c
		end
		result += (x - 128) * mul
		mul *= 128
	end
	return Status.VarIntTooLong, 0, c
end
Reader.Var = rvar

local function readHeader(b: buffer, c: number, bytes: number): number
	if bytes == 1 then
		return readu8(b, c)
	elseif bytes == 2 then
		return readu16(b, c)
	elseif bytes == 3 then
		return readu16(b, c) + readu8(b, c + 2) * 65536
	elseif bytes == 4 then
		return readu32(b, c)
	end
	local hi = 0
	for i = bytes - 1, 4, -1 do
		hi = hi * 256 + readu8(b, c + i)
	end
	return readu32(b, c) + hi * 4294967296
end
Reader.Header = readHeader

local function readWidth(b: buffer, c: number, width: number): number
	if width == 1 then
		return readu8(b, c)
	elseif width == 2 then
		return readu16(b, c)
	elseif width == 3 then
		return readu16(b, c) + readu8(b, c + 2) * 65536
	elseif width == 4 then
		return readu32(b, c)
	end
	return readu32(b, c) + (readu16(b, c + 4) + readu8(b, c + 6) * 65536) * 4294967296
end

local function readLE(b: buffer, c: number, bytes: number): number
	local v = 0
	for i = bytes - 1, 0, -1 do
		v = v * 256 + readu8(b, c + i)
	end
	return v
end

-- Fixed-size fields -----------------------------------------------------------
-- Each fixed-size opcode has a reader. The caller checks the available bytes first. The
-- header h and shift locate the field's bits in its scope.
type Get = (p: any, r: Reader, b: buffer, c: number, h: number, shift: number) -> any
local GET: { [number]: Get } = table.create(COMPACT, false) :: any

GET[U8] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readu8(b, c)
end
GET[U16] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readu16(b, c)
end
GET[F32] = function(p: any, r: Reader, b: buffer, c: number): any
	local x = readf32(b, c)
	if x - x ~= 0 then
		Reader.Note(r, NONFINITE, p)
	end
	return x
end
GET[QFLOAT] = function(p: any, r: Reader, b: buffer, c: number): any
	local width, steps = p.Width, p.Steps
	local q = if width == 2 then readu16(b, c) elseif width == 1 then readu8(b, c) else readWidth(b, c, width)
	if q < steps then
		return p.Min + q * p.Step
	elseif q > steps then
		Reader.Note(r, RANGE, p)
	end
	-- A step need not divide the range, and 3 * 0.1 exceeds 0.3. The last index always
	-- means Max.
	return p.Max
end
GET[ANGLE] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readu16(b, c) * ANGLE_SCALE
end
GET[U32] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readu32(b, c)
end
GET[I8] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readi8(b, c)
end
GET[I16] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readi16(b, c)
end
GET[I32] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readi32(b, c)
end
GET[F64] = function(p: any, r: Reader, b: buffer, c: number): any
	local x = readf64(b, c)
	if x - x ~= 0 then
		Reader.Note(r, NONFINITE, p)
	end
	return x
end
GET[INT] = function(p: any, r: Reader, b: buffer, c: number): any
	local width = p.Width
	local d = if width == 1 then readu8(b, c) else readWidth(b, c, width)
	if d > p.Range then
		Reader.Note(r, RANGE, p)
	end
	return p.Min + d
end
GET[FLOAT] = function(p: any, r: Reader, b: buffer, c: number): any
	local x = readf32(b, c)
	if x >= p.Min and x <= p.Max then
		return x
	elseif x - x ~= 0 then
		Reader.Note(r, NONFINITE, p)
	elseif not (x >= p.Lo and x <= p.Hi) then
		Reader.Note(r, RANGE, p)
	end
	return if x < p.Min then p.Min else p.Max
end
GET[F16] = function(p: any, r: Reader, b: buffer, c: number): any
	local top = readu8(b, c + 1) + 1
	local x = readu8(b, c) * F16_UNIT[top] + F16_BASE[top]
	if x ~= x then
		Reader.Note(r, NONFINITE, p)
		return 0
	end
	return x
end
GET[F24] = function(p: any, r: Reader, b: buffer, c: number): any
	local top = readu8(b, c + 2) + 1
	local x = readu16(b, c) * F24_UNIT[top] + F24_BASE[top]
	if x ~= x then
		Reader.Note(r, NONFINITE, p)
		return 0
	end
	return x
end
GET[U24] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readu16(b, c) + readu8(b, c + 2) * 65536
end
GET[I24] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readu16(b, c) + readi8(b, c + 2) * 65536
end
GET[RAWF32] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readf32(b, c)
end
GET[RAWF64] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return readf64(b, c)
end
GET[TIMESTAMP] = function(_p: any, r: Reader, b: buffer, c: number): any
	-- Decode the time nearest arrival. Client timestamps are limited to the interval
	-- from MaxRewind before arrival to 50 ms after it.
	local low = readu16(b, c) + readu8(b, c + 2) * 65536
	if r.Direction == "C2S" then
		return Quant.TimestampDecode(low, r.ServerTime, r.MaxRewind, TIMESTAMP_FUTURE)
	end
	return Quant.TimestampDecode(low, r.ServerTime, nil, nil)
end
GET[VEC3] = function(p: any, r: Reader, b: buffer, c: number): any
	if VECTOR_IO then
		local v: vector = readvectorf32x3(b, c) :: any
		if v - v ~= ZERO then
			Reader.Note(r, NONFINITE, p)
		end
		return v
	end
	local x, y, z = readf32(b, c), readf32(b, c + 4), readf32(b, c + 8)
	if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
		Reader.Note(r, NONFINITE, p)
	end
	return vector.create(x, y, z)
end
GET[VEC3A] = function(_p: any, _r: Reader, b: buffer, c: number): any
	return vector.create(readu16(b, c) * ANGLE_SCALE, readu16(b, c + 2) * ANGLE_SCALE, readu16(b, c + 4) * ANGLE_SCALE)
end
GET[VEC3C] = function(p: any, r: Reader, b: buffer, c: number): any
	local comp = p.Comp
	local op = comp.Op
	if op == F24 then
		local i, j, k = readu8(b, c + 2) + 1, readu8(b, c + 5) + 1, readu8(b, c + 8) + 1
		local v = vector.create(
			readu16(b, c) * F24_UNIT[i] + F24_BASE[i],
			readu16(b, c + 3) * F24_UNIT[j] + F24_BASE[j],
			readu16(b, c + 6) * F24_UNIT[k] + F24_BASE[k]
		)
		if v == v then
			return v
		end
	end
	local get, size = GET[op], comp.Size
	return vector.create(get(comp, r, b, c, 0, 0), get(comp, r, b, c + size, 0, 0), get(comp, r, b, c + 2 * size, 0, 0))
end
local function getVec2(p: any, r: Reader, b: buffer, c: number): any
	local comp = p.Comp
	local x: number = if comp then GET[comp.Op](comp, r, b, c, 0, 0) else readf32(b, c)
	local y: number = if comp then GET[comp.Op](comp, r, b, c + comp.Size, 0, 0) else readf32(b, c + 4)
	if comp == nil and (x - x ~= 0 or y - y ~= 0) then
		Reader.Note(r, NONFINITE, p)
	end
	if r.Skip then
		return nil
	end
	r.HeapUsed += CHARGE_USERDATA
	return Vector2.new(x, y)
end
GET[VEC2], GET[VEC2C] = getVec2, getVec2
GET[BOOLH] = function(_p: any, _r: Reader, _b: buffer, _c: number, h: number, shift: number): any
	return (h // POW2[shift]) % 2 == 1
end
local function member(p: any, r: Reader, index: number): any
	if index >= p.Count then
		Reader.Note(r, Status.BadEnum, p)
		return nil
	end
	return p.Values[index + 1]
end
GET[ENUMH] = function(p: any, r: Reader, _b: buffer, _c: number, h: number, shift: number): any
	return member(p, r, (h // POW2[shift]) % POW2[p.Bits])
end
GET[ENUM8] = function(p: any, r: Reader, b: buffer, c: number): any
	return member(p, r, readu8(b, c))
end
GET[ENUM16] = function(p: any, r: Reader, b: buffer, c: number): any
	return member(p, r, readu16(b, c))
end
GET[LIT1] = function(p: any): any
	return p.Values[1]
end
GET[NONE] = function(): any
	return nil
end
Reader.Get = GET

local readField: (p: any, r: Reader, c: number, h: number, shift: number) -> (number, number, any)
local readSized: (p: any, op: number, r: Reader, c: number, h: number, shift: number) -> (number, number, any)

-- Each Instance takes the next argument and, from a client, a binding tag. A present
-- optional reference can still be nil if the Instance disappears in transit.
local function readInst(p: any, r: Reader, c: number, optional: boolean): (number, number, any)
	local idx = r.RefCursor + 1
	if idx > r.RefCount then
		return Status.RefsShort, c, nil
	end
	r.RefCursor = idx
	local v = r.Refs[idx]
	local tag: number? = nil
	if p.Bind then
		if c + 2 > r.Limit then
			return TRUNC, c, nil
		end
		tag = readu16(r.Buf, c)
		c += 2
	end
	if v == nil and optional then
		return 0, c, nil
	end
	local st = Refs.CheckInbound(r, v, p.ClassName, p.Bind, tag, p.Policy)
	if st == Status.InstanceGone and optional then
		return 0, c, nil
	elseif st ~= 0 then
		Reader.Note(r, st, p)
		return 0, c, nil
	end
	return 0, c, v
end
Reader.Inst = readInst

local function readString(p: any, r: Reader, c: number): (number, number, any)
	local b, limit = r.Buf, r.Limit
	local st, n
	st, n, c = rvar(b, c, limit, 4)
	if st ~= 0 then
		return st, c, nil
	end
	if n > p.MaxLength then
		return Status.CountOverMax, c, nil
	end
	if c + n > limit then
		return TRUNC, c, nil
	end
	if n < p.MinLength then
		Reader.Note(r, RANGE, p)
		return 0, c + n, nil
	end
	if p.Policy and not utf8Buffer(b, c, n, p.AllowControl, p.NoRichText) then
		Reader.Note(r, Status.String, p)
		return 0, c + n, nil
	end
	if r.Skip then
		return 0, c + n, nil
	end
	r.HeapUsed += CHARGE_STRING + n
	return 0, c + n, buffer.readstring(b, c, n)
end

-- Structs and tuples ----------------------------------------------------------
-- Inline scopes receive header bits from the enclosing header or array row and consume
-- no header bytes.
local function readScope(P: any, r: Reader, c: number, t: any, base: number?, hdr: number?): (number, number)
	local b = r.Buf
	local limit = r.Limit
	if c + P.MinBlock > limit then
		return TRUNC, c
	end
	-- Bools occupy header bits only.
	local h = 0
	local hbytes = P.HeaderBytes
	if hbytes > 0 then
		if hbytes == 1 then
			h = readu8(b, c)
		else
			h = readHeader(b, c, hbytes)
		end
		c += hbytes
		if h >= P.HeaderLimit then
			Reader.Note(r, PADDING, P)
		end
		local nb = P.NBools
		if nb > 0 then
			local bk, bm = P.BoolKeys, P.BoolMasks
			for j = 1, nb do
				local k = bk[j]
				if base then
					k += base
				end
				t[k] = (h // bm[j]) % 2 == 1
			end
		end
	elseif hdr then
		h = hdr
		local nb = P.NBools
		if nb > 0 then
			local bk, bm = P.BoolKeys, P.BoolMasks
			for j = 1, nb do
				local k = bk[j]
				if base then
					k += base
				end
				t[k] = (h // bm[j]) % 2 == 1
			end
		end
	end
	local ops, keys, subs, shifts, rest = P.Ops, P.Keys, P.Subs, P.Shifts, P.RestMin
	for i = 1, P.N do
		local op = ops[i]
		local k = keys[i]
		if base then
			k += base
		end
		if op == U8 then
			t[k] = readu8(b, c)
			c += 1
		elseif op == U16 then
			t[k] = readu16(b, c)
			c += 2
		elseif op == F32 then
			local x = readf32(b, c)
			if x - x ~= 0 then
				Reader.Note(r, NONFINITE, subs[i])
			end
			t[k] = x
			c += 4
		elseif op == VEC3 then
			if VECTOR_IO then
				local v: vector = readvectorf32x3(b, c) :: any
				if v - v ~= ZERO then
					Reader.Note(r, NONFINITE, subs[i])
				end
				t[k] = v
			else
				local x, y, z = readf32(b, c), readf32(b, c + 4), readf32(b, c + 8)
				if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
					Reader.Note(r, NONFINITE, subs[i])
				end
				t[k] = vector.create(x, y, z)
			end
			c += 12
		elseif op == VEC3A then
			t[k] = vector.create(
				readu16(b, c) * ANGLE_SCALE,
				readu16(b, c + 2) * ANGLE_SCALE,
				readu16(b, c + 4) * ANGLE_SCALE
			)
			c += 6
		elseif op == INST then
			local st, v
			st, c, v = readInst(subs[i], r, c, false)
			if st ~= 0 then
				return st, c
			end
			t[k] = v
		else
			local p = subs[i]
			local get = GET[op]
			if get then
				t[k] = get(p, r, b, c, h, shifts[i])
				c += p.Size
				continue
			end
			local st, v
			if op == STRING then
				st, c, v = readString(p, r, c)
			else
				st, c, v = readSized(p, op, r, c, h, shifts[i])
			end
			if st ~= 0 then
				return st, c
			end
			t[k] = v
			if c + rest[i] > limit then
				return TRUNC, c
			end
		end
	end
	return 0, c
end
Reader.ReadScope = readScope

local function readStruct(p: any, r: Reader, c: number, h: number, shift: number): (number, number, any)
	local hdr: number? = nil
	if p.Inline then
		hdr = (h // POW2[shift]) % POW2[p.Bits]
	end
	if r.Skip then
		local st, c2 = readScope(p, r, c, SINK, nil, hdr)
		return st, c2, nil
	end
	local t = clone(p.Template)
	r.HeapUsed += p.Retained
	local st, c2 = readScope(p, r, c, t, nil, hdr)
	return st, c2, t
end

local function getRow(b: buffer, at: number, k: number, bits: number): number
	local p = at + k // 8
	local o = k % 8
	local first = 8 - o
	if bits <= first then
		return (readu8(b, p) // POW2[o]) % POW2[bits]
	end
	local v = readu8(b, p) // POW2[o]
	local got = first
	while bits - got >= 8 do
		p += 1
		v += readu8(b, p) * POW2[got]
		got += 8
	end
	if got < bits then
		v += readu8(b, p + 1) % POW2[bits - got] * POW2[got]
	end
	return v
end

type ItemsReader = (r: Reader, c: number, n: number, out: { any }?) -> (number, number)
local items: any = nil
local function itemsReader(p: any): ItemsReader?
	local rd = p.ItemsReader
	if rd == nil then
		if items == nil then
			items = require(script.Parent.Items) :: any
		end
		rd = items.Reader(p) or false
		p.ItemsReader = rd
	end
	return if rd then rd else nil
end

local BOOL_ROWS: { boolean }? = nil
local function boolRows(): { boolean }
	local rows = table.create(2048, false)
	for x = 0, 255 do
		for k = 1, 8 do
			rows[x * 8 + k] = x // POW2[k - 1] % 2 == 1
		end
	end
	BOOL_ROWS = rows
	return rows
end

-- Arrays ----------------------------------------------------------------------
local function readArray(p: any, r: Reader, c: number): (number, number, any)
	local b = r.Buf
	local limit = r.Limit
	local st, n
	st, n, c = rvar(b, c, limit, 4)
	if st ~= 0 then
		return st, c, nil
	end
	if n > p.MaxLength then
		return Status.CountOverMax, c, nil
	elseif n < p.MinLength then
		-- Read every item after a range error to keep the cursor aligned.
		Reader.Note(r, RANGE, p)
	end
	if n * p.MinElemBits > 8 * (limit - c) then
		return Status.CountOverRemaining, c, nil
	end
	local elemRefs = p.MinElemRefs
	if elemRefs ~= nil and n * elemRefs > r.RefCount - r.RefCursor then
		-- The frame's references bound the count even for zero-byte elements.
		return Status.CountOverRemaining, c, nil
	end
	local skip = r.Skip
	local out: { any }? = nil
	if not skip then
		out = table.create(n)
		r.HeapUsed += CHARGE_TABLE + CHARGE_SLOT * n
	end
	local item = p.Item
	if p.Bools then
		local nbytes = (n + 7) // 8
		local full = n // 8
		if out and full > 0 then
			local rows = BOOL_ROWS or boolRows()
			if r.Interpreted then
				for k = 0, full - 1 do
					local at = readu8(b, c + k) * 8
					move(rows, at + 1, at + 8, k * 8 + 1, out)
				end
			else
				for k = 0, full - 1 do
					local at = readu8(b, c + k) * 8
					local j = k * 8
					out[j + 1] = rows[at + 1]
					out[j + 2] = rows[at + 2]
					out[j + 3] = rows[at + 3]
					out[j + 4] = rows[at + 4]
					out[j + 5] = rows[at + 5]
					out[j + 6] = rows[at + 6]
					out[j + 7] = rows[at + 7]
					out[j + 8] = rows[at + 8]
				end
			end
		end
		if full < nbytes then
			local x = readu8(b, c + full)
			local count = n - full * 8
			if x >= POW2[count] then
				Reader.Note(r, PADDING, p)
			end
			if out then
				local bit = 1
				for j = full * 8 + 1, n do
					out[j] = (x // bit) % 2 == 1
					bit *= 2
				end
			end
		end
		return 0, c + nbytes, out
	elseif p.Optional then
		local nbytes = (n + 7) // 8
		local bitmap = c
		local tail = n % 8
		if tail > 0 and readu8(b, c + nbytes - 1) >= POW2[tail] then
			Reader.Note(r, PADDING, p)
		end
		c += nbytes
		local v
		local refs = item.Op == INST
		for j = 1, n do
			local x = readu8(b, bitmap + (j - 1) // 8)
			if (x // POW2[(j - 1) % 8]) % 2 == 1 then
				if refs then
					st, c, v = readInst(item, r, c, true) -- optional ref lost in transit
				else
					st, c, v = readField(item, r, c, 0, 0)
				end
				if st ~= 0 then
					return st, c, nil
				end
				if out then
					out[j] = v
				end
			end
		end
		return 0, c, out
	end
	local rowBits, layout = p.RowBits, p.Layout
	-- MinElemBits covers the body and row. Unused bits in the last row byte must be
	-- zero.
	local rowBytes = if rowBits then (n * rowBits + 7) // 8 else 0
	if rowBytes > 0 then
		local tail = n * rowBits % 8
		if tail > 0 and readu8(b, c + rowBytes - 1) >= POW2[tail] then
			Reader.Note(r, PADDING, p)
		end
	end
	if layout then
		if n == 0 then
			return 0, c, out
		end
		r.DeferPath = true
		local bad = Columnar.Read(layout, r, c, n, out, GET)
		r.DeferPath = nil
		if bad ~= 0 and r.FailStatus == 0 then
			if layout.Wide then
				local h = if rowBits then getRow(b, c, (bad - 1) * rowBits, rowBits) else nil
				local body = c + rowBytes + (bad - 1) * layout.Size
				readScope(p.Row or item, r, body, if out then out[bad] else SINK, nil, h)
			else
				Reader.Note(r, NONFINITE, p)
			end
		end
		if out then
			r.HeapUsed += n * layout.Retained
		end
		return 0, c + rowBytes + n * layout.Size, out
	end
	if rowBits then
		local rd = itemsReader(p)
		if rd then
			st, c = rd(r, c, n, out)
			return st, c, if st == 0 then out else nil
		end
		local row, at = p.Row, c
		c += rowBytes
		for j = 1, n do
			local h = getRow(b, at, (j - 1) * rowBits, rowBits)
			if out then
				local e = clone(row.Template)
				r.HeapUsed += row.Retained
				st, c = readScope(row, r, c, e, nil, h)
				out[j] = e
			else
				st, c = readScope(row, r, c, SINK, nil, h)
			end
			if st ~= 0 then
				return st, c, nil
			end
		end
		return 0, c, out
	end
	local iop = item.Op
	if iop == U8 and c + n <= limit then
		if out then
			for j = 1, n do
				out[j] = readu8(b, c)
				c += 1
			end
			return 0, c, out
		end
		return 0, c + n, out
	elseif iop == U16 and c + n * 2 <= limit then
		if out then
			for j = 1, n do
				out[j] = readu16(b, c)
				c += 2
			end
			return 0, c, out
		end
		return 0, c + n * 2, out
	elseif iop == U32 and c + n * 4 <= limit then
		if out then
			for j = 1, n do
				out[j] = readu32(b, c)
				c += 4
			end
			return 0, c, out
		end
		return 0, c + n * 4, out
	elseif iop == F32 and c + n * 4 <= limit then
		if out then
			for j = 1, n do
				local x = readf32(b, c)
				if x - x ~= 0 and r.FailStatus == 0 then
					Reader.Note(r, NONFINITE, item)
				end
				out[j] = x
				c += 4
			end
		else
			for _ = 1, n do
				local x = readf32(b, c)
				if x - x ~= 0 and r.FailStatus == 0 then
					Reader.Note(r, NONFINITE, item)
				end
				c += 4
			end
		end
		return 0, c, out
	elseif iop == I16 and c + n * 2 <= limit then
		if out then
			for j = 1, n do
				out[j] = readi16(b, c)
				c += 2
			end
			return 0, c, out
		end
		return 0, c + n * 2, out
	elseif iop == I32 and c + n * 4 <= limit then
		if out then
			for j = 1, n do
				out[j] = readi32(b, c)
				c += 4
			end
			return 0, c, out
		end
		return 0, c + n * 4, out
	elseif iop == VEC3 and c + n * 12 <= limit then
		if VECTOR_IO then
			if out then
				for j = 1, n do
					local v: vector = readvectorf32x3(b, c) :: any
					if v - v ~= ZERO and r.FailStatus == 0 then
						Reader.Note(r, NONFINITE, item)
					end
					out[j] = v
					c += 12
				end
			else
				for _ = 1, n do
					local v: vector = readvectorf32x3(b, c) :: any
					if v - v ~= ZERO and r.FailStatus == 0 then
						Reader.Note(r, NONFINITE, item)
					end
					c += 12
				end
			end
		else
			for j = 1, n do
				local x, y, z = readf32(b, c), readf32(b, c + 4), readf32(b, c + 8)
				if (x - x ~= 0 or y - y ~= 0 or z - z ~= 0) and r.FailStatus == 0 then
					Reader.Note(r, NONFINITE, item)
				end
				if out then
					out[j] = vector.create(x, y, z)
				end
				c += 12
			end
		end
		return 0, c, out
	end
	local get = GET[iop]
	if get then
		local size = item.Size
		if c + n * size <= limit then
			for j = 1, n do
				local v = get(item, r, b, c, 0, 0)
				if out then
					out[j] = v
				end
				c += size
			end
			return 0, c, out
		end
	end
	if iop == STRUCT then
		local rd = itemsReader(p)
		if rd then
			st, c = rd(r, c, n, out)
			return st, c, if st == 0 then out else nil
		end
	end
	if iop == SCOPE1 and item.Size == 1 and item.Field.Op == ENUMH and r.FailStatus == 0 then
		local values, at = item.Field.Values, c
		for j = 1, n do
			local x = values[readu8(b, at) + 1]
			if x == nil then
				break
			elseif out then
				out[j] = x
			end
			at += 1
		end
		if at == c + n then
			return 0, at, out
		end
	end
	local v
	local text = iop == STRING
	for j = 1, n do
		if text then
			st, c, v = readString(item, r, c)
		else
			st, c, v = readField(item, r, c, 0, 0)
		end
		if st ~= 0 then
			return st, c, nil
		end
		if out then
			out[j] = v
		end
	end
	return 0, c, out
end

-- Maps and sets ---------------------------------------------------------------
-- Report a duplicate key or a key Luau cannot store, including nil, NaN and raw vectors
-- containing NaN.
local function badKey(r: Reader, p: any, k: any)
	if k == nil or k ~= k then
		Reader.Note(r, if p.KeysMerge then Status.WrapRaised else RANGE, p)
		r.WrapError = "a t.Wrap FromWire or t.Custom Read returned nil or NaN for a key of a map or set"
	else
		Reader.Note(r, if p.KeysMerge then Status.KeysMerged else Status.DuplicateKey, p)
	end
end

local function readMap(p: any, r: Reader, c: number): (number, number, any)
	local b = r.Buf
	local limit = r.Limit
	local st, n
	st, n, c = rvar(b, c, limit, 4)
	if st ~= 0 then
		return st, c, nil
	end
	if n > p.MaxLength then
		return Status.CountOverMax, c, nil
	elseif n < p.MinLength then
		-- Read every entry after a range error to keep the cursor aligned.
		Reader.Note(r, RANGE, p)
	end
	if n * p.MinEntryBits > 8 * (limit - c) then
		return Status.CountOverRemaining, c, nil
	end
	local entryRefs = p.MinEntryRefs
	if entryRefs ~= nil and n * entryRefs > r.RefCount - r.RefCursor then
		-- The frame's references bound the count even for zero-byte entries.
		return Status.CountOverRemaining, c, nil
	end
	local skip = r.Skip
	local out: { [any]: any }? = nil
	if not skip then
		out = {}
		r.HeapUsed += tableRetained(n, 0)
	end
	local key, value = p.Key, p.Value
	local text = key.Op == STRING
	local get = if value then GET[value.Op] else nil
	local size = if get then value.Size else 0
	local k, v
	for _ = 1, n do
		if text then
			st, c, k = readString(key, r, c)
		else
			st, c, k = readField(key, r, c, 0, 0)
		end
		if st ~= 0 then
			return st, c, nil
		end
		if get then
			if c + size > limit then
				return TRUNC, c, nil
			end
			v = get(value, r, b, c, 0, 0)
			c += size
		elseif value then
			st, c, v = readField(value, r, c, 0, 0)
			if st ~= 0 then
				return st, c, nil
			end
		else
			v = true
		end
		if out and r.FailStatus == 0 then
			if k == nil or k ~= k or out[k] ~= nil then
				badKey(r, p, k)
			else
				out[k] = v
			end
		end
	end
	return 0, c, out
end

-- Roblox datatypes ------------------------------------------------------------
local function readPosition(p: any, r: Reader, b: buffer, c: number): (number, number, number, number)
	local comp = p.Pos
	if comp == nil then
		local x, y, z = readf32(b, c), readf32(b, c + 4), readf32(b, c + 8)
		if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
			Reader.Note(r, NONFINITE, p)
		end
		return c + 12, x, y, z
	end
	local get, size = GET[comp.Op], comp.Size
	local x = get(comp, r, b, c, 0, 0)
	local y = get(comp, r, b, c + size, 0, 0)
	local z = get(comp, r, b, c + 2 * size, 0, 0)
	return c + 3 * size, x, y, z
end

local function readCFrame(p: any, r: Reader, c: number): (number, number, any)
	local b = r.Buf
	local limit = r.Limit
	if c + p.MinBytes > limit then
		return TRUNC, c, nil
	end
	local mode = p.Rotation
	local skip = r.Skip
	if mode == "Exact" then
		local x, y, z = readf32(b, c), readf32(b, c + 4), readf32(b, c + 8)
		local r00, r01, r02 = readf32(b, c + 12), readf32(b, c + 16), readf32(b, c + 20)
		local r10, r11, r12 = readf32(b, c + 24), readf32(b, c + 28), readf32(b, c + 32)
		local r20, r21, r22 = readf32(b, c + 36), readf32(b, c + 40), readf32(b, c + 44)
		-- NaN and infinity propagate, so one sum checks all components for non-finite
		-- values.
		local sum = x + y + z + r00 + r01 + r02 + r10 + r11 + r12 + r20 + r21 + r22
		if sum - sum ~= 0 then
			Reader.Note(r, NONFINITE, p)
		elseif not Quant.IsRotation(r00, r01, r02, r10, r11, r12, r20, r21, r22) then
			Reader.Note(r, RANGE, p)
		end
		if skip or r.FailStatus ~= 0 then
			return 0, c + 48, nil
		end
		r.HeapUsed += CHARGE_USERDATA
		return 0, c + 48, CFrame.new(x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22)
	end
	local orientation: { number }? = nil
	local qx, qy, qz, qw = 0, 0, 0, 0
	local quat = false
	if mode == "Quat" then
		local bits = p.QuatBits
		local packed = readLE(b, c, p.QuatBytes)
		c += p.QuatBytes
		local top = POW2[bits]
		local index = packed % 4
		packed //= 4
		local qa = packed % top
		packed //= top
		local qb = packed % top
		local qc = packed // top
		if qc >= top then
			Reader.Note(r, PADDING, p)
		else
			local x, y, z, w = Quant.QuatComponents(index, qa, qb, qc, bits)
			if x == nil then
				Reader.Note(r, RANGE, p)
			else
				qx, qy, qz, qw, quat = x, y, z, w, true
			end
		end
	else
		local tag = readu8(b, c)
		c += 1
		if tag < 24 then
			orientation = Quant.Orientations[tag + 1]
		elseif mode == "Aligned" or tag >= 28 then
			return Status.BadTag, c, nil
		else
			if c + 6 + p.PosBytes > limit then
				return TRUNC, c, nil
			end
			local x, y, z, w = Quant.QuatComponents(tag - 24, readu16(b, c), readu16(b, c + 2), readu16(b, c + 4), 16)
			c += 6
			if x == nil then
				Reader.Note(r, RANGE, p)
			else
				qx, qy, qz, qw, quat = x, y, z, w, true
			end
		end
	end
	local px, py, pz
	c, px, py, pz = readPosition(p, r, b, c)
	if skip or r.FailStatus ~= 0 then
		return 0, c, nil
	end
	r.HeapUsed += CHARGE_USERDATA
	if orientation then
		local m = orientation
		return 0, c, CFrame.new(px, py, pz, m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9])
	elseif quat then
		return 0, c, CFrame.new(px, py, pz, qx, qy, qz, qw)
	end
	return 0, c, nil
end

local function finiteF32(r: Reader, p: any, b: buffer, c: number): number
	local x = readf32(b, c)
	if x - x ~= 0 then
		Reader.Note(r, NONFINITE, p)
	end
	return x
end

local function readDatatype(p: any, op: number, r: Reader, c: number): (number, number, any)
	local b = r.Buf
	local limit = r.Limit
	local size = p.Size
	if size and c + size > limit then
		return TRUNC, c, nil
	end
	local skip = r.Skip
	local v: any = nil
	if op == COLOR3 then
		if not skip then
			v = Color3.fromRGB(readu8(b, c), readu8(b, c + 1), readu8(b, c + 2))
		end
	elseif op == COLOR3HDR then
		local x, y, z = f16Value(readu16(b, c)), f16Value(readu16(b, c + 2)), f16Value(readu16(b, c + 4))
		if x == nil or y == nil or z == nil then
			Reader.Note(r, NONFINITE, p)
		elseif not skip then
			v = Color3.new(x, y, z)
		end
	elseif op == UDIM then
		local scale = finiteF32(r, p, b, c)
		if not skip then
			v = UDim.new(scale, readi32(b, c + 4))
		end
	elseif op == UDIM2 then
		local sx, sy = finiteF32(r, p, b, c), finiteF32(r, p, b, c + 8)
		if not skip then
			v = UDim2.new(sx, readi32(b, c + 4), sy, readi32(b, c + 12))
		end
	elseif op == BRICKCOLOR then
		local number = readu16(b, c)
		if not skip then
			local ok, color = pcall(BrickColor.new, number)
			if ok and color.Number == number then
				v = color
			else
				Reader.Note(r, RANGE, p)
			end
		end
	elseif op == NUMRANGE then
		local lo, hi = finiteF32(r, p, b, c), finiteF32(r, p, b, c + 4)
		if not (lo <= hi) then
			Reader.Note(r, RANGE, p)
		elseif not skip and r.FailStatus == 0 then
			v = NumberRange.new(lo, hi)
		end
	elseif op == DATETIME then
		local ms = readu32(b, c) + readu16(b, c + 4) * 4294967296
		if not skip then
			-- A u48 timestamp can exceed the engine's last supported year, 9999.
			local ok, time = pcall(DateTime.fromUnixTimestampMillis, ms)
			if ok then
				v = time
			else
				Reader.Note(r, RANGE, p)
			end
		end
	elseif op == TICKET then
		if not skip then
			v = buffer.readstring(b, c, 8)
			noteTicket(r, v, p.Scope)
		end
	else -- u8 count followed by number or colour keypoints
		local isNumber = op == NUMSEQ
		if c + 1 > limit then
			return TRUNC, c, nil
		end
		local n = readu8(b, c)
		c += 1
		if n > p.MaxLength then
			return Status.CountOverMax, c, nil
		end
		local each = if isNumber then 12 else 7
		if c + n * each > limit then
			return TRUNC, c, nil
		end
		local bad = n < 2
		local last = -1
		local kps: { { number } }? = if skip then nil else table.create(n) :: { { number } }
		for i = 1, n do
			local time = readf32(b, c)
			-- Roblox requires non-decreasing times starting at 0 and ending at 1.
			if not (time >= last and time <= 1) or (i == 1 and time ~= 0) or (i == n and time ~= 1) then
				bad = true
			end
			last = time
			if isNumber then
				local value, envelope = readf32(b, c + 4), readf32(b, c + 8)
				if value - value ~= 0 or not (envelope >= 0 and envelope - envelope == 0) then
					bad = true
				end
				if kps then
					kps[i] = { time, value, envelope }
				end
			elseif kps then
				kps[i] = { time, readu8(b, c + 4), readu8(b, c + 5), readu8(b, c + 6) }
			end
			c += each
		end
		if bad then
			Reader.Note(r, RANGE, p)
			return 0, c, nil
		end
		if kps == nil or r.FailStatus ~= 0 then
			return 0, c, nil
		end
		local list = kps :: { { number } }
		local ok, seq = pcall(function(): any
			local points: { any } = table.create(n)
			for i, kp in list do
				points[i] = if isNumber
					then NumberSequenceKeypoint.new(kp[1], kp[2], kp[3])
					else ColorSequenceKeypoint.new(kp[1], Color3.fromRGB(kp[2], kp[3], kp[4]))
			end
			local ctor: any = if isNumber then NumberSequence else ColorSequence
			return ctor.new(points)
		end)
		if not ok then
			Reader.Note(r, RANGE, p)
			return 0, c, nil
		end
		r.HeapUsed += CHARGE_USERDATA
		return 0, c, seq
	end
	if v ~= nil then
		r.HeapUsed += CHARGE_USERDATA
	end
	return 0, c + size, v
end

function readField(p: any, r: Reader, c: number, h: number, shift: number): (number, number, any)
	local op = p.Op
	local get = GET[op]
	if get then
		local stop = c + p.Size
		if stop > r.Limit then
			return TRUNC, c, nil
		end
		return 0, stop, get(p, r, r.Buf, c, h, shift)
	end
	return readSized(p, op, r, c, h, shift)
end
Reader.ReadField = readField

-- Variable-size fields --------------------------------------------------------
-- The field's bytes, header or decoded value determine how much to read.
function readSized(p: any, op: number, r: Reader, c: number, h: number, shift: number): (number, number, any)
	if op == STRUCT then
		return readStruct(p, r, c, h, shift)
	elseif op == ARRAY then
		return readArray(p, r, c)
	elseif op == STRING then
		return readString(p, r, c)
	elseif op == BUFFER then
		local b = r.Buf
		local st, n
		st, n, c = rvar(b, c, r.Limit, 4)
		if st ~= 0 then
			return st, c, nil
		end
		if n > p.MaxLength then
			return Status.CountOverMax, c, nil
		end
		if c + n > r.Limit then
			return TRUNC, c, nil
		end
		if n < p.MinLength then
			Reader.Note(r, RANGE, p)
			return 0, c + n, nil
		end
		if r.Skip then
			return 0, c + n, nil
		end
		r.HeapUsed += CHARGE_STRING + n
		local out = buffer.create(n)
		buffer.copy(out, 0, b, c, n)
		return 0, c + n, out
	elseif op == OPT then
		if (h // POW2[shift]) % 2 == 1 then
			local inner = p.Inner
			local kind = inner.Op
			if kind == INST then
				return readInst(inner, r, c, true)
			elseif kind == STRING then
				return readString(inner, r, c)
			elseif kind == COMPACT then
				return inner.Read(inner, r, c)
			end
			return readField(inner, r, c, h, shift + 1)
		end
		local ib = p.InnerBits
		if ib > 0 and (h // POW2[shift + 1]) % POW2[ib] ~= 0 then
			Reader.Note(r, PADDING, p)
		end
		return 0, c, nil
	elseif op == COMPACT then
		return p.Read(p, r, c)
	elseif op == INST then
		return readInst(p, r, c, false)
	elseif op == VARINT then
		local b = r.Buf
		if c >= r.Limit then
			return TRUNC, c, nil
		end
		local first = readu8(b, c)
		c += 1
		local s = first % 2
		local m = (first % 128) // 2
		if first >= 128 then
			local st, hi
			st, hi, c = rvar(b, c, r.Limit, 7)
			if st ~= 0 then
				return st, c, nil
			end
			if hi == 0 then
				return Status.VarIntTooLong, c, nil
			end
			m += hi * 64
		end
		-- At m = 2^53, -(m + 1) rounds to a second encoding of -2^53.
		if m > 9007199254740992 - s then
			Reader.Note(r, RANGE, p)
		end
		return 0, c, if s == 1 then -(m + 1) else m
	elseif op == SCOPE1 then
		local hb = p.HeaderBytes
		if c + hb > r.Limit then
			return TRUNC, c, nil
		end
		local h2 = readHeader(r.Buf, c, hb)
		if h2 >= p.HeaderLimit then
			Reader.Note(r, PADDING, p)
		end
		return readField(p.Field, r, c + hb, h2, 0)
	elseif op == EITHER then
		local wa, wb = p.WA, p.WB
		if (h // POW2[shift]) % 2 == 0 then
			if wb > 0 and (h // POW2[shift + 1 + wa]) % POW2[wb] ~= 0 then
				Reader.Note(r, PADDING, p)
			end
			return readField(p.A, r, c, h, shift + 1)
		end
		if wa > 0 and (h // POW2[shift + 1]) % POW2[wa] ~= 0 then
			Reader.Note(r, PADDING, p)
		end
		return readField(p.B, r, c, h, shift + 1 + wa)
	elseif op == RESULT then
		local wo, we = p.WO, p.WE
		local ok = (h // POW2[shift]) % 2 == 1
		local st, v
		if ok then
			if we > 0 and (h // POW2[shift + 1 + wo]) % POW2[we] ~= 0 then
				Reader.Note(r, PADDING, p)
			end
			st, c, v = readField(p.OkPlan, r, c, h, shift + 1)
		else
			if wo > 0 and (h // POW2[shift + 1]) % POW2[wo] ~= 0 then
				Reader.Note(r, PADDING, p)
			end
			st, c, v = readField(p.ErrPlan, r, c, h, shift + 1 + wo)
		end
		if st ~= 0 or r.Skip then
			return st, c, nil
		end
		r.HeapUsed += CHARGE_WRAPPER
		if ok then
			return 0, c, { Ok = true, Value = v }
		end
		return 0, c, { Ok = false, Error = v }
	elseif op == VARIANT then
		local tag = 0 -- no tag for a single case
		local tagBits = p.TagBits
		if tagBits > 0 then
			tag = (h // POW2[shift]) % POW2[tagBits]
		elseif p.Count > 16 then
			if c + 1 > r.Limit then
				return TRUNC, c, nil
			end
			tag = readu8(r.Buf, c)
			c += 1
		end
		if tag >= p.Count then
			return Status.BadTag, c, nil -- the case body cannot be parsed
		end
		local st, v
		st, c, v = readField(p.Cases[tag + 1], r, c, 0, 0)
		if st ~= 0 or r.Skip then
			return st, c, nil
		end
		r.HeapUsed += CHARGE_WRAPPER
		return 0, c, { Type = p.Names[tag + 1], Value = v }
	elseif op == MAP or op == SET then
		return readMap(p, r, c)
	elseif op == ENUMITEM then
		local st, value
		st, value, c = rvar(r.Buf, c, r.Limit, p.Groups)
		if st ~= 0 then
			return st, c, nil
		end
		local tab = p.Tab or p.Resolve(p.EnumName)
		p.Tab = tab
		local item = tab.ByValue[value]
		if item == nil then
			-- A newer client may know enum items the server lacks.
			Reader.Note(r, Status.EnumSkew, p)
		end
		return 0, c, item
	elseif op == VARUINT then
		local st, value
		st, value, c = rvar(r.Buf, c, r.Limit, 8)
		if st ~= 0 then
			return st, c, nil
		end
		if value > 9007199254740992 then
			Reader.Note(r, RANGE, p)
		end
		return 0, c, value
	elseif op == CFRAME then
		return readCFrame(p, r, c)
	elseif op == HANDLE then
		local idx = r.RefCursor + 1
		if idx > r.RefCount then
			return Status.RefsShort, c, nil
		end
		r.RefCursor = idx
		local v = r.Refs[idx]
		if v == nil then
			Reader.Note(r, Status.InstanceMissing, p)
			return 0, c, nil
		elseif typeof(v) ~= "InstanceHandle" then
			Reader.Note(r, Status.InstanceType, p)
			return 0, c, nil
		end
		if r.Skip then
			return 0, c, nil
		end
		r.HeapUsed += CHARGE_WRAPPER
		return 0, c, Refs.NewHandle(v, p.ClassName)
	elseif op == UNKNOWN or op == CUSTOM then
		local st, c2, v
		if op == UNKNOWN then
			st, c2, v = Generic.Decode(r, c, p.MaxLength)
		else
			st, c2, v = Generic.DecodeCustom(p.Spec, r, c)
		end
		if st ~= 0 then
			if st < 30 then
				return st, c2, nil
			end
			Reader.Note(r, st, p)
			return 0, c2, nil
		end
		return 0, c2, v
	elseif op == WRAP then
		local before = r.FailStatus
		local st, c2, w = readField(p.Inner, r, c, 0, 0)
		if st ~= 0 or r.Skip or before ~= 0 or r.FailStatus ~= 0 then
			return st, c2, nil
		end
		-- A callback that raises or yields drops the event. Only a t.Refine refusal can
		-- strike the sender, and only if both sides check the same value.
		local ok, v = Signal.Sealed1(p.FromWire, w)
		if not ok then
			if v == Signal.Yield then
				Reader.Note(r, Status.CustomYielded, p)
			elseif p.Node.Name then
				Reader.Note(r, RANGE, p) -- no Signet peer writes such a value
			elseif p.Encode and not p.Unsure then
				Reader.Note(r, Status.CustomInvalid, p)
			else
				Reader.Note(r, Status.WrapRaised, p)
				local why = Signal.Brief(Signal.Text(v))
				r.WrapError = if p.Encode
					then `its t.Refine refused the value that arrived: {why}. The sender may have had another: a t.Timestamp is clamped, a t.Wrap converts and an Instance can change on the way`
					else `its t.Wrap FromWire raised: {why}`
			end
			return 0, c2, nil
		end
		return 0, c2, v
	end
	return readDatatype(p, op, r, c)
end

Reader.Sink = SINK

-- Decoder selection -----------------------------------------------------------
function Reader.Decoder(P: any): (r: Reader, c: number, out: { any }, at: number) -> (number, number)
	local flat = FlatRead.Decoder(P, Reader.Note, GET, SINK)
	if flat ~= nil then
		return flat
	elseif P.Op == STRUCT then
		local template, retained = P.Template, P.Retained
		return function(r: Reader, c: number, out: { any }, at: number): (number, number)
			r.FailStatus = 0
			r.FailPath = nil
			local st
			if r.Skip then
				st, c = readScope(P, r, c, SINK)
				return if st ~= 0 then st else r.FailStatus, c
			end
			local t = clone(template)
			r.HeapUsed += retained
			st, c = readScope(P, r, c, t)
			if st ~= 0 then
				return st, c
			end
			st = r.FailStatus
			if st == 0 then
				out[at] = t
			end
			return st, c
		end
	end
	local text = P.Op == STRING
	return function(r: Reader, c: number, out: { any }, at: number): (number, number)
		r.FailStatus = 0
		r.FailPath = nil
		local st, c2, v
		if text then
			st, c2, v = readString(P, r, c)
		else
			st, c2, v = readField(P, r, c, 0, 0)
		end
		if st ~= 0 then
			return st, c2
		end
		st = r.FailStatus
		if st == 0 and not r.Skip then
			out[at] = v
		end
		return st, c2
	end
end

return Reader
