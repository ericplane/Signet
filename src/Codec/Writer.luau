--!native
--!optimize 2
--!strict
-- Scope encoders keep the cursor explicit and use the buffer returned by Grow.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)
local Heap = require(script.Parent.Heap)
local Quant = require(script.Parent.Quant)
local PUT = require(script.Parent.Put)
local Refs = require(script.Parent.Refs)
local Generic = require(script.Parent.Generic)
local Columnar = require(script.Parent.Columnar)
local Utf8 = require(script.Parent.Utf8)

type Stream = Shapes.Stream

local FAIL = Const.Status.EncodeFail
-- Out-of-range doubles can become infinity in writef32. Every receiver rejects
-- infinity, so t.F32 checks the range before writing.
local F32_MAX = 3.4028234663852886e38
local GENERIC_CEILING = math.max(Const.Wire.GenericCeilingMin, 16 * Const.Wire.MaxRelFrame)

-- The compiler can fold literal opcodes into comparisons. Keep these numbers in sync
-- with Codec/Ops.
local U8, U16, F32, VEC3, VEC3A, INST, U32, I16, I32 = 1, 2, 3, 4, 5, 6, 7, 9, 10
local VEC3C, VEC2, VEC2C, ENUMITEM, VARUINT, VARINT, STRING, BUFFER, STRUCT = 22, 23, 24, 28, 29, 30, 31, 32, 33
local ARRAY, MAP, SET, OPT, EITHER, RESULT, VARIANT, ENUMH, BOOLH = 34, 35, 36, 37, 38, 39, 40, 41, 42
local SCOPE1, CFRAME, COLOR3, COLOR3HDR, UDIM, UDIM2, BRICKCOLOR, NUMRANGE, NUMSEQ = 44, 45, 46, 47, 48, 49, 50, 51, 52
local COLSEQ, DATETIME, HANDLE, UNKNOWN, CUSTOM, WRAP, TICKET, COMPACT = 53, 54, 55, 56, 57, 58, 60, 61

local POW2 = Ops.Pow2
local CHARGE_SLOT = Ops.ChargeSlot
local CHARGE_TABLE = Ops.ChargeTable
local CHARGE_STRING = Ops.ChargeString
local CHARGE_USERDATA = Ops.ChargeUserdata
local CHARGE_WRAPPER = Ops.ChargeWrapper
local tableRetained = Heap.TableRetained

local writeu8, writeu16, writeu32 = buffer.writeu8, buffer.writeu16, buffer.writeu32
local writei16, writei32 = buffer.writei16, buffer.writei32
local writef32 = buffer.writef32
local writevectorf32x3 = buffer.writevectorf32x3
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local floor = math.floor
local band = bit32.band

local checkClass = Refs.CheckClass
local bindTag = Refs.BindTag
local f16Bits = Quant.F16Bits
local TWO_PI, ANGLE_STEPS = Quant.TwoPi, Quant.AngleSteps
local utf8Buffer = Utf8.Buffer

local Writer = {}

local ZERO_BUF = buffer.create(0)
local EMPTY_ARR: { any } = Refs.None

function Writer.NewStream(cap: number?): Stream
	if cap == 0 then
		return {
			Buf = ZERO_BUF,
			Cap = 0,
			N = 0,
			Refs = EMPTY_ARR,
			RefN = 0,
			RefCommitted = 0,
			Count = 0,
			Ends = EMPTY_ARR :: any,
			RefEnds = EMPTY_ARR :: any,
			Prio = EMPTY_ARR :: any,
			Born = EMPTY_ARR :: any,
			Member = EMPTY_ARR,
			Head = 1,
			HeadOff = 0,
			HeadRef = 0,
			Gen = EMPTY_ARR :: any,
			GenericLeft = GENERIC_CEILING,
			Heap = 0,
			Hwm = 0,
			HwmAt = 0,
		}
	end
	local size = cap or 256
	return {
		Buf = buffer.create(size),
		Cap = size,
		N = 0,
		Refs = {},
		RefN = 0,
		RefCommitted = 0,
		Count = 0,
		Ends = {},
		RefEnds = {},
		Prio = {},
		Born = {},
		Member = {},
		Head = 1,
		HeadOff = 0,
		HeadRef = 0,
		Gen = {},
		GenericLeft = GENERIC_CEILING,
		Heap = 0,
		Hwm = 0,
		HwmAt = 0,
	}
end

Writer.GenericCeiling = GENERIC_CEILING

-- A resumed abandoned encode must grow its held buffer privately, preserving the
-- stream's committed bytes.
local function grow(s: Stream, need: number, used: number, held: buffer?): buffer
	local oldCap = s.Cap
	local cap = if oldCap == 0 then 256 elseif oldCap < 16 then 16 else oldCap
	while cap < need do
		cap *= 2
	end
	local nb = buffer.create(cap)
	if held ~= nil and held ~= s.Buf then
		buffer.copy(nb, 0, held, 0, used)
		return nb
	end
	buffer.copy(nb, 0, s.Buf, 0, used)
	if oldCap == 0 and s.Ends == EMPTY_ARR then
		Refs.Of(s)
		s.Ends, s.RefEnds, s.Prio = {}, {}, {}
		s.Born, s.Member, s.Gen = {}, {}, {}
	end
	s.Buf = nb
	s.Cap = cap
	return nb
end
Writer.Grow = grow

local function wvar(b: buffer, c: number, n: number): number
	if n < 128 then
		writeu8(b, c, n)
		return c + 1
	end
	while n >= 128 do
		writeu8(b, c, n % 128 + 128)
		n = n // 128
		c += 1
	end
	writeu8(b, c, n)
	return c + 1
end
Writer.VarUInt = wvar

-- Split m before doubling to stay within 2^53. Zigzag stores 2m + s, where s is 1 for
-- negatives and 0 otherwise, and m is |n| - s.
local function wzig(b: buffer, c: number, n: number): number
	local s = if n < 0 then 1 else 0
	local m = (if n < 0 then -n else n) - s
	local hi = m // 64
	local first = 2 * (m % 64) + s
	if hi == 0 then
		writeu8(b, c, first)
		return c + 1
	end
	writeu8(b, c, first + 128)
	return wvar(b, c + 1, hi)
end
Writer.VarInt = wzig

local function writeHeader(b: buffer, c: number, bytes: number, bits: number): number
	if bytes == 1 then
		writeu8(b, c, bits)
	elseif bytes == 2 then
		writeu16(b, c, bits)
	elseif bytes == 3 then
		writeu16(b, c, bits % 65536)
		writeu8(b, c + 2, bits // 65536)
	elseif bytes == 4 then
		writeu32(b, c, bits)
	elseif bytes > 4 then
		writeu32(b, c, bits % 4294967296)
		local hi = bits // 4294967296
		for i = 4, bytes - 1 do
			writeu8(b, c + i, hi % 256)
			hi //= 256
		end
	end
	return c + bytes
end
Writer.Header = writeHeader

local function writeLE(b: buffer, c: number, bytes: number, v: number)
	for i = 0, bytes - 1 do
		writeu8(b, c + i, v % 256)
		v //= 256
	end
end

-- Header bits -----------------------------------------------------------------
-- Returns the header bits relative to the field's first bit, or nil for an invalid
-- value.

local scopeBits: (P: any, t: any) -> number?

local function headerOf(p: any, x: any): number?
	local op = p.Op
	if op == BOOLH then
		if x == true then
			return 1
		elseif x == false then
			return 0
		end
		return nil
	elseif op == OPT then
		if x == nil then
			return 0
		end
		if p.InnerBits == 0 then
			return 1
		end
		local h = headerOf(p.Inner, x)
		return if h == nil then nil else 1 + h * 2
	elseif op == ENUMH then
		return p.Index[x]
	elseif op == VARIANT then
		if type(x) ~= "table" then
			return nil
		end
		if p.TagBits == 0 then
			return 0
		end
		return p.Index[x.Type]
	elseif op == EITHER then
		local cls = typeof(x)
		if p.ClassA[cls] then
			if p.WA == 0 then
				return 0
			end
			local h = headerOf(p.A, x)
			return if h == nil then nil else h * 2
		elseif p.ClassB[cls] then
			if p.WB == 0 then
				return 1
			end
			local h = headerOf(p.B, x)
			return if h == nil then nil else 1 + h * POW2[1 + p.WA]
		end
		return nil
	elseif op == RESULT then
		if type(x) ~= "table" then
			return nil
		end
		local ok = x.Ok
		if ok == true then
			if p.WO == 0 then
				return 1
			end
			local h = headerOf(p.OkPlan, x.Value)
			return if h == nil then nil else 1 + h * 2
		elseif ok == false then
			if p.WE == 0 then
				return 0
			end
			local h = headerOf(p.ErrPlan, x.Error)
			return if h == nil then nil else h * POW2[1 + p.WO]
		end
		return nil
	elseif op == STRUCT and p.Inline then
		if type(x) ~= "table" then
			return nil
		end
		return scopeBits(p, x)
	end
	return 0
end

function scopeBits(P: any, t: any): number?
	local bits = 0
	local fk, fmask, fkind, fplan = P.FlagKeys, P.FlagMask, P.FlagKind, P.FlagPlan
	for j = 1, P.NFlags do
		local x = t[fk[j]]
		local kind = fkind[j]
		if kind == 1 then
			if x == true then
				bits += fmask[j]
			elseif x ~= false then
				return nil
			end
		elseif kind == 2 then
			if x ~= nil then
				bits += fmask[j]
			end
		else
			local h = headerOf(fplan[j], x)
			if h == nil then
				return nil
			end
			bits += h * fmask[j]
		end
	end
	return bits
end

-- The low bits can share a byte with the previous element. Add h at bit k in a zeroed
-- row, with h below 2^bits.
local function putRow(b: buffer, at: number, k: number, bits: number, h: number)
	local p = at + k // 8
	local o = k % 8
	local first = 8 - o
	if bits <= first then
		writeu8(b, p, buffer.readu8(b, p) + h * POW2[o])
		return
	end
	writeu8(b, p, buffer.readu8(b, p) + h % POW2[first] * POW2[o])
	h //= POW2[first]
	local left = bits - first
	while left > 0 do
		p += 1
		writeu8(b, p, h % 256)
		h //= 256
		left -= 8
	end
end

local writeField: (p: any, s: Stream, b: buffer, c: number, v: any) -> (buffer, number, number?)
local writeSized: (p: any, op: number, s: Stream, b: buffer, c: number, v: any) -> (buffer, number, number?)

type ItemsWriter = (s: Stream, b: buffer, c: number, v: { any }, n: number) -> (buffer, number, number?)
local items: any = nil
local function itemsWriter(p: any): ItemsWriter?
	local w = p.ItemsWriter
	if w == nil then
		if items == nil then
			items = require(script.Parent.Items) :: any
		end
		w = items.Writer(p) or false
		p.ItemsWriter = w
	end
	return if w then w else nil
end

--- Preload before Actor sends enter a context where require can fail.
function Writer.LinkItems()
	items = items or require(script.Parent.Items) :: any
end

-- Structs and tuples ----------------------------------------------------------
-- Writer.Checked supplies the required type for each number or vector field in kinds.
local function writeScope(
	P: any,
	s: Stream,
	b: buffer,
	c: number,
	t: any,
	kinds: { string | false }?
): (buffer, number, number?)
	local block = c + P.Block
	if block > s.Cap then
		b = grow(s, block, c, b)
	end
	local hbytes = P.HeaderBytes
	if hbytes > 0 then
		local bits = 0
		local fk, fmask = P.FlagKeys, P.FlagMask
		if P.AllBools then
			for j = 1, P.NFlags do
				local x = t[fk[j]]
				if x == true then
					bits += fmask[j]
				elseif x ~= false then
					return b, c, FAIL
				end
			end
		else
			local fkind, fplan = P.FlagKind, P.FlagPlan
			for j = 1, P.NFlags do
				local x = t[fk[j]]
				local kind = fkind[j]
				if kind == 1 then -- Bool
					if x == true then
						bits += fmask[j]
					elseif x ~= false then
						return b, c, FAIL
					end
				elseif kind == 2 then -- plain presence bit
					if x ~= nil then
						bits += fmask[j]
					end
				else
					local p = fplan[j]
					local h = if p.Op == ENUMH then p.Index[x] else headerOf(p, x)
					if h == nil then
						return b, c, FAIL
					end
					bits += h * fmask[j]
				end
			end
		end
		if hbytes == 1 then
			writeu8(b, c, bits)
			c += 1
		else
			c = writeHeader(b, c, hbytes, bits)
		end
	end
	local ops, keys, subs, rest = P.Ops, P.Keys, P.Subs, P.Rest
	for i = 1, P.N do
		local op = ops[i]
		local v = t[keys[i]]
		if kinds then
			local kind = kinds[i]
			if kind and type(v) ~= kind and (v ~= nil or op ~= OPT) then
				return b, c, FAIL
			end
		end
		if op == U8 then
			if v ~= v // 1 or v < 0 or v > 255 then
				return b, c, FAIL
			end
			writeu8(b, c, v)
			c += 1
		elseif op == U16 then
			if v ~= v // 1 or v < 0 or v > 65535 then
				return b, c, FAIL
			end
			writeu16(b, c, v)
			c += 2
		elseif op == F32 then
			if not (v >= -F32_MAX and v <= F32_MAX) then
				return b, c, FAIL
			end
			writef32(b, c, v)
			c += 4
		elseif op == STRING or (op == OPT and subs[i].Inner.Op == STRING) then
			local p = subs[i]
			if op == OPT then
				if v == nil then
					continue
				end
				p = p.Inner
			end
			if type(v) ~= "string" or #v > p.MaxLength or #v < p.MinLength then
				return b, c, FAIL
			end
			local n = #v
			-- Later fixed fields have no capacity check, so reserve their space too. A
			-- short string needs one length byte. This keeps bodies under 64 bytes
			-- within the maximum that Datagram.WriteStructB reserves.
			local need = c + (if n < 128 then 1 else 4) + n + rest[i]
			if need > s.Cap then
				b = grow(s, need, c, b)
			end
			if n < 128 then
				writeu8(b, c, n)
				c += 1
			else
				c = wvar(b, c, n)
			end
			buffer.writestring(b, c, v, n)
			if p.Policy and not utf8Buffer(b, c, n, p.AllowControl, p.NoRichText) then
				return b, c, FAIL
			end
			s.Heap += CHARGE_STRING + n
			c += n
		elseif op == VEC3 then
			if VECTOR_IO and type(v) == "vector" then
				if v - v ~= ZERO then
					return b, c, FAIL
				end
				writevectorf32x3(b, c, v)
				c += 12
				continue
			end
			local x, y, z = v.X, v.Y, v.Z
			if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
				return b, c, FAIL
			end
			writef32(b, c, x)
			writef32(b, c + 4, y)
			writef32(b, c + 8, z)
			c += 12
		elseif op == VEC3A then
			local x, y, z = v.X, v.Y, v.Z
			local qx = floor((x % TWO_PI) * ANGLE_STEPS + 0.5)
			local qy = floor((y % TWO_PI) * ANGLE_STEPS + 0.5)
			local qz = floor((z % TWO_PI) * ANGLE_STEPS + 0.5)
			-- The u16 write wraps finite steps exactly below 2^53. Larger steps need an
			-- explicit reduction.
			if not (qx * qx + qy * qy + qz * qz < 2 ^ 106) then
				if qx - qx ~= 0 or qy - qy ~= 0 or qz - qz ~= 0 then
					return b, c, FAIL
				end
				qx, qy, qz = qx % 65536, qy % 65536, qz % 65536
			end
			writeu16(b, c, qx)
			writeu16(b, c + 2, qy)
			writeu16(b, c + 4, qz)
			c += 6
		elseif op == INST then
			local p = subs[i]
			if not checkClass(v, p.ClassName, p.C2S) then
				return b, c, FAIL
			end
			local n = s.RefN + 1
			local refs = if s.Refs == EMPTY_ARR then Refs.Of(s) else s.Refs
			refs[n] = v
			s.RefN = n
			if p.Bind then
				writeu16(b, c, bindTag(v))
				c += 2
			end
		else
			local p = subs[i]
			local put = PUT[op]
			if put then
				if put(p, b, c, v) then
					return b, c, FAIL
				end
				c += p.Size
				continue
			end
			local st
			b, c, st = writeSized(p, op, s, b, c, v)
			if st then
				return b, c, st
			end
			local need = c + rest[i]
			if need > s.Cap then
				b = grow(s, need, c, b)
			end
		end
	end
	s.Heap += P.Retained
	return b, c, nil
end
Writer.WriteScope = writeScope

-- Array writers ---------------------------------------------------------------
-- Every column layout also fits Items. Its writer charges the rows and the caller
-- charges the array.
local function writeItems(p: any, s: Stream, b: buffer, c: number, v: { any }, n: number): (buffer, number, number?)
	local write = itemsWriter(p) :: ItemsWriter
	local b2, c2, st = write(s, b, c, v, n)
	if not st then
		s.Heap += CHARGE_TABLE + CHARGE_SLOT * n
	end
	return b2, c2, st
end

local function columnsOf(p: any): (s: Stream, b: buffer, c: number, value: any) -> (buffer, number, number?)
	local layout = p.Layout
	layout.Write = layout.Write or Columnar.Writer(p, grow, wvar, writeItems)
	return layout.Write
end

-- A broadcast from an event handler can use all eight calls a new thread has room for.
-- The Bool array writer charges at the end so Writer.Encoder can use it without a
-- wrapper.
local function boolsOf(p: any): (s: Stream, b: buffer, c: number, value: any) -> (buffer, number, number?)
	if p.WriteBools == nil then
		local least, most = p.MinLength, p.MaxLength
		p.WriteBools = function(s: Stream, b: buffer, c: number, v: any): (buffer, number, number?)
			if type(v) ~= "table" then
				return b, c, FAIL
			end
			local n = #v
			-- A custom __len can return anything. MinLength is non-negative.
			if n > most or n < least or n % 1 ~= 0 then
				return b, c, FAIL
			end
			local nbytes = (n + 7) // 8
			local need = c + 4 + nbytes
			if need > s.Cap then
				b = grow(s, need, c, b)
			end
			c = wvar(b, c, n)
			local at, tail = c, n % 8
			for j = 1, n - tail, 8 do -- most flags are false
				local e1, e2, e3, e4 = v[j], v[j + 1], v[j + 2], v[j + 3]
				local e5, e6, e7, e8 = v[j + 4], v[j + 5], v[j + 6], v[j + 7]
				local x = 0
				if e1 ~= false then
					if e1 ~= true then
						return b, c, FAIL
					end
					x = 1
				end
				if e2 ~= false then
					if e2 ~= true then
						return b, c, FAIL
					end
					x += 2
				end
				if e3 ~= false then
					if e3 ~= true then
						return b, c, FAIL
					end
					x += 4
				end
				if e4 ~= false then
					if e4 ~= true then
						return b, c, FAIL
					end
					x += 8
				end
				if e5 ~= false then
					if e5 ~= true then
						return b, c, FAIL
					end
					x += 16
				end
				if e6 ~= false then
					if e6 ~= true then
						return b, c, FAIL
					end
					x += 32
				end
				if e7 ~= false then
					if e7 ~= true then
						return b, c, FAIL
					end
					x += 64
				end
				if e8 ~= false then
					if e8 ~= true then
						return b, c, FAIL
					end
					x += 128
				end
				writeu8(b, at, x)
				at += 1
			end
			if tail > 0 then
				local x, bit = 0, 1
				for j = n - tail + 1, n do
					local e = v[j]
					if e == true then
						x += bit
					elseif e ~= false then
						return b, c, FAIL
					end
					bit *= 2
				end
				writeu8(b, at, x)
			end
			s.Heap += CHARGE_TABLE + CHARGE_SLOT * n
			return b, c + nbytes, nil
		end
	end
	return p.WriteBools
end

local function writeString(p: any, s: Stream, b: buffer, c: number, v: any): (buffer, number, number?)
	if type(v) ~= "string" then
		return b, c, FAIL
	end
	local n = #v
	if n > p.MaxLength or n < p.MinLength then
		return b, c, FAIL
	end
	local need = c + 4 + n
	if need > s.Cap then
		b = grow(s, need, c, b)
	end
	if n < 128 then
		writeu8(b, c, n)
		c += 1
	else
		c = wvar(b, c, n)
	end
	buffer.writestring(b, c, v, n)
	if p.Policy and not utf8Buffer(b, c, n, p.AllowControl, p.NoRichText) then
		return b, c, FAIL
	end
	s.Heap += CHARGE_STRING + n
	return b, c + n, nil
end

local function writeArray(p: any, s: Stream, b: buffer, c: number, v: any): (buffer, number, number?)
	if p.Layout then
		return columnsOf(p)(s, b, c, v)
	elseif p.Bools then
		return boolsOf(p)(s, b, c, v)
	elseif type(v) ~= "table" then
		return b, c, FAIL
	end
	local n = #v
	-- A custom __len can return anything. MinLength is non-negative.
	if n > p.MaxLength or n < p.MinLength or n % 1 ~= 0 then
		return b, c, FAIL
	end
	s.Heap += CHARGE_TABLE + CHARGE_SLOT * n
	local item = p.Item
	if p.Optional then
		local nbytes = (n + 7) // 8
		local need = c + 4 + nbytes
		if need > s.Cap then
			b = grow(s, need, c, b)
		end
		c = wvar(b, c, n)
		for k = 0, nbytes - 1 do
			local x, bit = 0, 1
			for j = k * 8 + 1, math.min(k * 8 + 8, n) do
				if v[j] ~= nil then
					x += bit
				end
				bit *= 2
			end
			writeu8(b, c + k, x)
		end
		c += nbytes
		local st
		for j = 1, n do
			local e = v[j]
			if e ~= nil then
				b, c, st = writeField(item, s, b, c, e)
				if st then
					return b, c, st
				end
			end
		end
		return b, c, nil
	end
	local size = p.ItemSize
	local rowBits = p.RowBits
	if rowBits then
		-- A single zeroed row holds every element's header bits before the field
		-- bodies.
		local rowBytes = (n * rowBits + 7) // 8
		local need = c + 4 + rowBytes + (if size then n * size else 0)
		if need > s.Cap then
			b = grow(s, need, c, b)
		end
		c = wvar(b, c, n)
		local w = itemsWriter(p)
		if w then
			return w(s, b, c, v, n)
		end
		local at = c
		buffer.fill(b, at, 0, rowBytes)
		c += rowBytes
		local row = p.Row
		local st
		for j = 1, n do
			local e = v[j]
			if type(e) ~= "table" then
				return b, c, FAIL
			end
			local h = scopeBits(item, e)
			if h == nil then
				return b, c, FAIL
			end
			if h ~= 0 then
				putRow(b, at, (j - 1) * rowBits, rowBits, h)
			end
			b, c, st = writeScope(row, s, b, c, e)
			if st then
				return b, c, st
			end
		end
		return b, c, nil
	elseif size then
		local need = c + 4 + n * size
		if need > s.Cap then
			b = grow(s, need, c, b)
		end
		c = wvar(b, c, n)
		local iop = item.Op
		local put = PUT[iop]
		-- Metamethods can observe the call stack. Only plain numbers and engine Vector3
		-- values are written inline. Other elements go through PUT as they do when
		-- written alone.
		if iop == U8 then
			for j = 1, n do
				local x: number = v[j]
				if type(x) ~= "number" or band(x, 255) ~= x then
					if put(item, b, c, x) then
						return b, c, FAIL
					end
				else
					writeu8(b, c, x)
				end
				c += 1
			end
			return b, c, nil
		elseif iop == U16 then
			for j = 1, n do
				local x: number = v[j]
				if type(x) ~= "number" or band(x, 65535) ~= x then
					if put(item, b, c, x) then
						return b, c, FAIL
					end
				else
					writeu16(b, c, x)
				end
				c += 2
			end
			return b, c, nil
		elseif iop == U32 then
			for j = 1, n do
				local x: number = v[j]
				if type(x) ~= "number" or band(x, 4294967295) ~= x then
					if put(item, b, c, x) then
						return b, c, FAIL
					end
				else
					writeu32(b, c, x)
				end
				c += 4
			end
			return b, c, nil
		elseif iop == F32 then
			for j = 1, n do
				local x: number = v[j]
				if type(x) ~= "number" or not (x >= -F32_MAX and x <= F32_MAX) then
					if put(item, b, c, x) then
						return b, c, FAIL
					end
				else
					writef32(b, c, x)
				end
				c += 4
			end
			return b, c, nil
		elseif iop == I16 then
			for j = 1, n do
				local x: number = v[j]
				if type(x) ~= "number" or x ~= x // 1 or x < -32768 or x > 32767 then
					if put(item, b, c, x) then
						return b, c, FAIL
					end
				else
					writei16(b, c, x)
				end
				c += 2
			end
			return b, c, nil
		elseif iop == I32 then
			for j = 1, n do
				local x: number = v[j]
				if type(x) ~= "number" or x ~= x // 1 or x < -2147483648 or x > 2147483647 then
					if put(item, b, c, x) then
						return b, c, FAIL
					end
				else
					writei32(b, c, x)
				end
				c += 4
			end
			return b, c, nil
		elseif iop == VEC3 then
			for j = 1, n do
				local x: any = v[j]
				if VECTOR_IO and type(x) == "vector" then
					if x - x ~= ZERO then
						return b, c, FAIL
					end
					writevectorf32x3(b, c, x)
					c += 12
				elseif type(x) == "vector" or typeof(x) == "Vector3" then
					local vx, vy, vz = x.X, x.Y, x.Z
					if vx - vx ~= 0 or vy - vy ~= 0 or vz - vz ~= 0 then
						return b, c, FAIL
					end
					writef32(b, c, vx)
					writef32(b, c + 4, vy)
					writef32(b, c + 8, vz)
					c += 12
				else
					if put(item, b, c, x) then
						return b, c, FAIL
					end
					c += 12
				end
			end
			return b, c, nil
		elseif put and item.Size == size then
			-- The reserve covers all elements, so these writes need no per-element
			-- growth.
			for j = 1, n do
				local st = put(item, b, c, v[j])
				if st then
					return b, c, st
				end
				c += size
			end
			return b, c, nil
		elseif iop == SCOPE1 and size == 1 and item.Field.Op == ENUMH then
			local index = item.Field.Index
			for j = 1, n do
				local x = index[v[j]]
				if x == nil then
					return b, c, FAIL
				end
				writeu8(b, c, x)
				c += 1
			end
			return b, c, nil
		end
	else
		if c + 4 > s.Cap then
			b = grow(s, c + 4, c, b)
		end
		c = wvar(b, c, n)
		if item.Op == STRING then
			local st
			for j = 1, n do
				b, c, st = writeString(item, s, b, c, v[j])
				if st then
					return b, c, st
				end
			end
			return b, c, nil
		end
	end
	if item.Op == STRUCT then
		local w = itemsWriter(p)
		if w then
			return w(s, b, c, v, n)
		end
	end
	local st
	for j = 1, n do
		b, c, st = writeField(item, s, b, c, v[j])
		if st then
			return b, c, st
		end
	end
	return b, c, nil
end

-- Roblox datatypes ------------------------------------------------------------
local function writePosition(p: any, b: buffer, c: number, x: number, y: number, z: number): (number, number?)
	local comp = p.Pos
	if comp == nil then
		if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
			return c, FAIL
		end
		writef32(b, c, x)
		writef32(b, c + 4, y)
		writef32(b, c + 8, z)
		return c + 12, nil
	end
	local put, size = PUT[comp.Op], comp.Size
	local st = put(comp, b, c, x) or put(comp, b, c + size, y) or put(comp, b, c + 2 * size, z)
	return c + 3 * size, st
end

local function writeCFrame(p: any, s: Stream, b: buffer, c: number, v: any): (buffer, number, number?)
	if typeof(v) ~= "CFrame" then
		return b, c, FAIL
	end
	local need = c + p.MaxBytes
	if need > s.Cap then
		b = grow(s, need, c, b)
	end
	local cf: any = v
	local x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22 = cf:GetComponents()
	if
		r00 - r00 ~= 0
		or r01 - r01 ~= 0
		or r02 - r02 ~= 0
		or r10 - r10 ~= 0
		or r11 - r11 ~= 0
		or r12 - r12 ~= 0
		or r20 - r20 ~= 0
		or r21 - r21 ~= 0
		or r22 - r22 ~= 0
	then
		return b, c, FAIL
	end
	s.Heap += CHARGE_USERDATA
	local mode = p.Rotation
	local st
	if mode == "Exact" then
		if
			x - x ~= 0
			or y - y ~= 0
			or z - z ~= 0
			or not Quant.IsRotation(r00, r01, r02, r10, r11, r12, r20, r21, r22)
		then
			return b, c, FAIL
		end
		writef32(b, c, x)
		writef32(b, c + 4, y)
		writef32(b, c + 8, z)
		writef32(b, c + 12, r00)
		writef32(b, c + 16, r01)
		writef32(b, c + 20, r02)
		writef32(b, c + 24, r10)
		writef32(b, c + 28, r11)
		writef32(b, c + 32, r12)
		writef32(b, c + 36, r20)
		writef32(b, c + 40, r21)
		writef32(b, c + 44, r22)
		return b, c + 48, nil
	end
	local tag = if mode == "Quat" then nil else Quant.AlignedTagM(r00, r01, r02, r10, r11, r12, r20, r21, r22)
	if tag ~= nil then
		writeu8(b, c, tag)
		c += 1
	elseif mode == "Aligned" then
		return b, c, FAIL
	elseif mode == "Auto" then
		local index, qa, qb, qc = Quant.QuatEncodeM(r00, r01, r02, r10, r11, r12, r20, r21, r22, 16)
		writeu8(b, c, 24 + index)
		writeu16(b, c + 1, qa)
		writeu16(b, c + 3, qb)
		writeu16(b, c + 5, qc)
		c += 7
	-- A quaternion stores a two-bit index and three components of Bits bits each. The
	-- little-endian result takes ceil((2 + 3 * Bits) / 8) bytes.
	else
		local bits = p.QuatBits
		local index, qa, qb, qc = Quant.QuatEncodeM(r00, r01, r02, r10, r11, r12, r20, r21, r22, bits)
		local packed = index + 4 * (qa + POW2[bits] * (qb + POW2[bits] * qc))
		writeLE(b, c, p.QuatBytes, packed)
		c += p.QuatBytes
	end
	c, st = writePosition(p, b, c, x, y, z)
	return b, c, st
end

local function channel(x: number): number?
	if x - x ~= 0 or x < 0 or x > 1 then
		return nil
	end
	return floor(x * 255 + 0.5)
end

local function writeDatatype(p: any, op: number, s: Stream, b: buffer, c: number, v: any): (buffer, number, number?)
	local size = p.Size
	if size and c + size > s.Cap then
		b = grow(s, c + size, c, b)
	end
	if op == COLOR3 then
		if typeof(v) ~= "Color3" then
			return b, c, FAIL
		end
		local r, g, bl = channel(v.R), channel(v.G), channel(v.B)
		if r == nil or g == nil or bl == nil then
			return b, c, FAIL
		end
		writeu8(b, c, r)
		writeu8(b, c + 1, g)
		writeu8(b, c + 2, bl)
	elseif op == COLOR3HDR then
		if typeof(v) ~= "Color3" then
			return b, c, FAIL
		end
		local r, g, bl = v.R, v.G, v.B
		if r - r ~= 0 or g - g ~= 0 or bl - bl ~= 0 then
			return b, c, FAIL
		elseif math.abs(r) > 65504 or math.abs(g) > 65504 or math.abs(bl) > 65504 then
			return b, c, FAIL
		end
		writeu16(b, c, f16Bits(r))
		writeu16(b, c + 2, f16Bits(g))
		writeu16(b, c + 4, f16Bits(bl))
	elseif op == UDIM then
		if typeof(v) ~= "UDim" then
			return b, c, FAIL
		end
		local scale, offset = v.Scale, v.Offset
		if scale - scale ~= 0 or offset ~= offset // 1 or offset < -2147483648 or offset > 2147483647 then
			return b, c, FAIL
		end
		writef32(b, c, scale)
		writei32(b, c + 4, offset)
	elseif op == UDIM2 then
		if typeof(v) ~= "UDim2" then
			return b, c, FAIL
		end
		-- A rejected Y must leave X in the destination, just as when the components are
		-- written separately.
		local ux, uy = v.X, v.Y
		local sx, ox = ux.Scale, ux.Offset
		if sx - sx ~= 0 or ox ~= ox // 1 or ox < -2147483648 or ox > 2147483647 then
			return b, c, FAIL
		end
		writef32(b, c, sx)
		writei32(b, c + 4, ox)
		local sy, oy = uy.Scale, uy.Offset
		if sy - sy ~= 0 or oy ~= oy // 1 or oy < -2147483648 or oy > 2147483647 then
			return b, c, FAIL
		end
		writef32(b, c + 8, sy)
		writei32(b, c + 12, oy)
	elseif op == BRICKCOLOR then
		if typeof(v) ~= "BrickColor" then
			return b, c, FAIL
		end
		local n = v.Number
		if n ~= n // 1 or n < 0 or n > 65535 then
			return b, c, FAIL
		end
		writeu16(b, c, n)
	elseif op == NUMRANGE then
		if typeof(v) ~= "NumberRange" then
			return b, c, FAIL
		end
		local lo, hi = v.Min, v.Max
		if lo - lo ~= 0 or hi - hi ~= 0 or lo > hi then
			return b, c, FAIL
		end
		writef32(b, c, lo)
		writef32(b, c + 4, hi)
	elseif op == DATETIME then
		if typeof(v) ~= "DateTime" then
			return b, c, FAIL
		end
		local ms = v.UnixTimestampMillis
		if ms ~= ms // 1 or ms < 0 or ms >= 281474976710656 then
			return b, c, FAIL
		end
		writeu32(b, c, ms % 4294967296)
		writeu16(b, c + 4, ms // 4294967296)
	elseif op == NUMSEQ or op == COLSEQ then
		local isNumber = op == NUMSEQ
		if typeof(v) ~= (if isNumber then "NumberSequence" else "ColorSequence") then
			return b, c, FAIL
		end
		local kps = v.Keypoints
		local n = #kps
		if n > p.MaxLength or n < 2 then
			return b, c, FAIL
		end
		local each = if isNumber then 12 else 7
		local need = c + 1 + n * each
		if need > s.Cap then
			b = grow(s, need, c, b)
		end
		writeu8(b, c, n)
		c += 1
		for i = 1, n do
			local kp = kps[i]
			local time = kp.Time
			if time - time ~= 0 then
				return b, c, FAIL
			end
			writef32(b, c, time)
			if isNumber then
				local value, envelope = kp.Value, kp.Envelope
				if value - value ~= 0 or envelope - envelope ~= 0 then
					return b, c, FAIL
				end
				writef32(b, c + 4, value)
				writef32(b, c + 8, envelope)
			else
				local col = kp.Value
				local r, g, bl = channel(col.R), channel(col.G), channel(col.B)
				if r == nil or g == nil or bl == nil then
					return b, c, FAIL
				end
				writeu8(b, c + 4, r)
				writeu8(b, c + 5, g)
				writeu8(b, c + 6, bl)
			end
			c += each
		end
		s.Heap += CHARGE_USERDATA
		return b, c, nil
	elseif op == TICKET and type(v) == "string" and #v == 8 then
		buffer.writestring(b, c, v, 8)
	else
		return b, c, FAIL
	end
	s.Heap += CHARGE_USERDATA
	return b, c + size, nil
end

function writeField(p: any, s: Stream, b: buffer, c: number, v: any): (buffer, number, number?)
	local op = p.Op
	local put = PUT[op]
	if put then
		local stop = c + p.Size
		if stop > s.Cap then
			b = grow(s, stop, c, b)
		end
		if put(p, b, c, v) then
			return b, c, FAIL
		end
		return b, stop, nil
	end
	return writeSized(p, op, s, b, c, v)
end
Writer.WriteValue = writeField

-- Variable-size fields --------------------------------------------------------
-- These fields have variable size or charge for the values they contain.
function writeSized(p: any, op: number, s: Stream, b: buffer, c: number, v: any): (buffer, number, number?)
	if op == STRUCT then
		if type(v) ~= "table" then
			return b, c, FAIL
		end
		return writeScope(p, s, b, c, v)
	elseif op == ARRAY then
		return writeArray(p, s, b, c, v)
	elseif op == STRING then
		return writeString(p, s, b, c, v)
	elseif op == OPT then
		if v == nil then
			return b, c, nil
		end
		local inner = p.Inner
		if inner.Op == STRING then
			return writeString(inner, s, b, c, v)
		elseif inner.Op == COMPACT then
			return inner.Write(inner, s, b, c, v)
		end
		return writeField(inner, s, b, c, v)
	elseif op == COMPACT then
		return p.Write(p, s, b, c, v)
	elseif op == INST then
		if not checkClass(v, p.ClassName, p.C2S) then
			return b, c, FAIL
		end
		local n = s.RefN + 1
		local refs = if s.Refs == EMPTY_ARR then Refs.Of(s) else s.Refs
		refs[n] = v
		s.RefN = n
		if p.Bind then
			if c + 2 > s.Cap then
				b = grow(s, c + 2, c, b)
			end
			writeu16(b, c, bindTag(v))
			c += 2
		end
		return b, c, nil
	elseif op == VARINT then
		if v ~= v // 1 or v < -9007199254740992 or v > 9007199254740992 then
			return b, c, FAIL
		end
		if c + 8 > s.Cap then
			b = grow(s, c + 8, c, b)
		end
		return b, wzig(b, c, v), nil
	elseif op == SCOPE1 then
		local field = p.Field
		local h = headerOf(field, v)
		if h == nil then
			return b, c, FAIL
		end
		local hb = p.HeaderBytes
		if c + hb > s.Cap then
			b = grow(s, c + hb, c, b)
		end
		c = writeHeader(b, c, hb, h)
		return writeField(field, s, b, c, v)
	elseif op == EITHER then
		local cls = typeof(v)
		if p.ClassA[cls] then
			return writeField(p.A, s, b, c, v)
		elseif p.ClassB[cls] then
			return writeField(p.B, s, b, c, v)
		end
		return b, c, FAIL
	elseif op == RESULT then
		if type(v) ~= "table" then
			return b, c, FAIL
		end
		s.Heap += CHARGE_WRAPPER
		local ok = v.Ok
		if ok == true then
			return writeField(p.OkPlan, s, b, c, v.Value)
		elseif ok == false then
			return writeField(p.ErrPlan, s, b, c, v.Error)
		end
		return b, c, FAIL
	elseif op == VARIANT then
		if type(v) ~= "table" then
			return b, c, FAIL
		end
		local index = p.Index[v.Type]
		if index == nil then
			return b, c, FAIL
		end
		if p.Count > 16 then
			if c + 1 > s.Cap then
				b = grow(s, c + 1, c, b)
			end
			writeu8(b, c, index)
			c += 1
		end
		s.Heap += CHARGE_WRAPPER
		return writeField(p.Cases[index + 1], s, b, c, v.Value)
	elseif op == MAP or op == SET then
		if type(v) ~= "table" then
			return b, c, FAIL
		end
		-- A custom __iter can run forever or change its result. Bound both passes and
		-- require their counts to agree.
		local n = 0
		for _ in v do
			n += 1
			if n > p.MaxLength then
				return b, c, FAIL
			end
		end
		if n < p.MinLength then
			return b, c, FAIL
		end
		s.Heap += tableRetained(n, 0)
		if c + 4 > s.Cap then
			b = grow(s, c + 4, c, b)
		end
		c = wvar(b, c, n)
		local key, value = p.Key, p.Value
		local seen = if p.RoundedKey and n > 1 then {} else nil
		-- Write strings and fixed-size values here to avoid selecting a writer on each
		-- iteration.
		local text, textValue = key.Op == STRING, value and value.Op == STRING
		local put = if value then PUT[value.Op] else nil
		local size = if put then value.Size else 0
		local st
		for k, x in v do
			n -= 1 -- entries the count still promises
			local from = c
			if text then
				b, c, st = writeString(key, s, b, c, k)
			else
				b, c, st = writeField(key, s, b, c, k)
			end
			if st or n < 0 or (seen and Quant.KeySeen(seen, b, from, c, p.RoundedKey, k)) then
				return b, c, st or FAIL
			end
			if put then
				if c + size > s.Cap then
					b = grow(s, c + size, c, b)
				end
				if put(value, b, c, x) then
					return b, c, FAIL
				end
				c += size
			elseif value then
				if textValue then
					b, c, st = writeString(value, s, b, c, x)
				else
					b, c, st = writeField(value, s, b, c, x)
				end
				if st then
					return b, c, st
				end
			elseif x ~= true then
				return b, c, FAIL
			end
		end
		return b, c, if n == 0 then nil else FAIL
	elseif op == BUFFER then
		if type(v) ~= "buffer" then
			return b, c, FAIL
		end
		local n = buffer.len(v)
		if n > p.MaxLength or n < p.MinLength then
			return b, c, FAIL
		end
		local need = c + (if n < 128 then 1 else 4) + n -- same reservation as writeScope
		if need > s.Cap then
			b = grow(s, need, c, b)
		end
		c = wvar(b, c, n)
		buffer.copy(b, c, v, 0, n)
		s.Heap += CHARGE_STRING + n
		return b, c + n, nil
	elseif op == ENUMITEM then
		if typeof(v) ~= "EnumItem" then
			return b, c, FAIL
		end
		local tab = p.Tab or p.Resolve(p.EnumName)
		p.Tab = tab
		local value = v.Value
		-- Values below 128 take one byte. Larger values take two or, for Wide enums, up
		-- to three. Reject values beyond the declared group count.
		if v.EnumType ~= tab.Enum or value >= p.ValueLimit then
			return b, c, FAIL
		end
		if c + 3 > s.Cap then
			b = grow(s, c + 3, c, b)
		end
		return b, wvar(b, c, value), nil
	elseif op == VARUINT then
		if v ~= v // 1 or v < 0 or v > 9007199254740992 then
			return b, c, FAIL
		end
		if c + 8 > s.Cap then
			b = grow(s, c + 8, c, b)
		end
		return b, wvar(b, c, v), nil
	elseif op == CFRAME then
		return writeCFrame(p, s, b, c, v)
	elseif op == HANDLE then
		local h = Refs.ToHandle(v, p.ClassName)
		if h == nil then
			return b, c, FAIL
		end
		local n = s.RefN + 1
		local refs = if s.Refs == EMPTY_ARR then Refs.Of(s) else s.Refs
		refs[n] = h
		s.RefN = n
		s.Heap += CHARGE_WRAPPER
		return b, c, nil
	elseif op == UNKNOWN then
		return Generic.Encode(s, b, c, v, p.MaxLength)
	elseif op == CUSTOM then
		return Generic.EncodeCustom(p.Spec, s, b, c, v, p.C2S)
	elseif op == WRAP then
		return ((p.Encode or writeField) :: any)(p.Inner, s, b, c, p.ToWire(v))
	elseif op == VEC2 or op == VEC2C then
		local size = p.Size
		if c + size > s.Cap then
			b = grow(s, c + size, c, b)
		end
		local x, y = v.X, v.Y
		if op == VEC2 then
			if typeof(v) ~= "Vector2" or x - x ~= 0 or y - y ~= 0 then
				return b, c, FAIL
			end
			writef32(b, c, x)
			writef32(b, c + 4, y)
		else
			local comp = p.Comp
			local put = PUT[comp.Op]
			if put(comp, b, c, x) or put(comp, b, c + comp.Size, y) or typeof(v) ~= "Vector2" then
				return b, c, FAIL
			end
		end
		s.Heap += CHARGE_USERDATA
		return b, c + size, nil
	end
	return writeDatatype(p, op, s, b, c, v)
end

-- Encoder selection -----------------------------------------------------------
-- Load Flat on demand because it requires Writer.
local flat: any = nil
function Writer.FlatStruct(
	P: any,
	checked: boolean?
): ((s: Stream, b: buffer, c: number, t: any) -> (buffer, number, number?))?
	if flat == nil then
		flat = require(script.Parent.Flat) :: any
	end
	return flat.FlatStruct(P, checked)
end

--- Compile uses Struct mode for plain tables whose fields run no game code. The encoder
--- checks each number and vector as it reads it.
function Writer.Checked(P: any): (s: Stream, b: buffer, c: number, t: any) -> (buffer, number, number?)
	local kinds: { string | false } = table.create(P.N, false)
	for i = 1, P.N do
		local p = P.Subs[i]
		local op = if p.Op == OPT then p.Inner.Op else p.Op
		if Ops.Scalar[op] or op == VARINT or op == VARUINT then
			kinds[i] = "number"
		elseif op == VEC3 or op == VEC3A or op == VEC3C then
			kinds[i] = "vector"
		end
	end
	return function(s: Stream, b: buffer, c: number, t: any): (buffer, number, number?)
		local heap = s.Heap
		local b2, c2, st = writeScope(P, s, b, c, t, kinds)
		if st then
			s.Heap = heap
		end
		return b2, c2, st
	end
end

--- Failed encodes leave no heap or generic charge behind.
function Writer.Encoder(P: any): (s: Stream, b: buffer, c: number, value: any) -> (buffer, number, number?)
	if P.Op == Ops.STRUCT and P.Flat then
		local small = Writer.FlatStruct(P)
		if small then
			return small
		end
		return function(s: Stream, b: buffer, c: number, value: any): (buffer, number, number?)
			return writeScope(P, s, b, c, value)
		end
	elseif P.Op == Ops.STRUCT then
		return function(s: Stream, b: buffer, c: number, value: any): (buffer, number, number?)
			if type(value) ~= "table" then
				return b, c, FAIL
			end
			local heap, generic = s.Heap, s.GenericLeft
			local b2, c2, st = writeScope(P, s, b, c, value)
			if st then
				s.Heap = heap
				s.GenericLeft = generic
			end
			return b2, c2, st
		end
	end
	if P.Op == ARRAY and P.Layout then
		return columnsOf(P)
	elseif P.Op == ARRAY and P.Bools then
		return boolsOf(P)
	end
	local write = if P.Op == ARRAY then writeArray elseif P.Op == STRING then writeString else writeField
	return function(s: Stream, b: buffer, c: number, value: any): (buffer, number, number?)
		local heap, generic = s.Heap, s.GenericLeft
		local b2, c2, st = write(P, s, b, c, value)
		if st then
			s.Heap = heap
			s.GenericLeft = generic
		end
		return b2, c2, st
	end
end

return Writer
