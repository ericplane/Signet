--!native
--!optimize 2
--!strict
-- Tuple arguments share one wire scope. A nested encode borrows its own argument table
-- so it cannot overwrite the outer tuple.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)
local PUT = require(script.Parent.Put)
local Writer = require(script.Parent.Writer)
local Reader = require(script.Parent.Reader)
local Flat = require(script.Parent.Flat)

local writeScope = Writer.WriteScope
local readScope = Reader.ReadScope
local grow = Writer.Grow
local SINK = Reader.Sink
local FAIL = Const.Status.EncodeFail
local F32_MAX = 3.4028234663852886e38
local U8, U16, F32 = Ops.U8, Ops.U16, Ops.F32
local U32, VEC3, NONE, SCOPE1, BOOLH, ENUMH, ENUM8 =
	Ops.U32, Ops.VEC3, Ops.NONE, Ops.SCOPE1, Ops.BOOLH, Ops.ENUMH, Ops.ENUM8
local SCALAR = Ops.Scalar
local writeu8, writeu16, writeu32, writef32 = buffer.writeu8, buffer.writeu16, buffer.writeu32, buffer.writef32
local writevectorf32x3 = buffer.writevectorf32x3
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local readu8, readu16, readf32 = buffer.readu8, buffer.readu16, buffer.readf32
local note = Reader.Note
local TRUNC = Const.Status.Truncated
local NONFINITE = Const.Status.NonFinite

local Arity = {}

function Arity.Plain(fields: { any }): boolean
	local P: any = fields
	if P.HeaderBytes ~= 0 or P.N > 4 or P.N < 1 then
		return false
	end
	return Flat.PlainFields(P)
end

-- The caller must protect the write because an invalid value can raise or return -1.
local put = Flat.PutPlain

local SINGLE: { [number]: Shapes.EncodeFn } = {}
local PAIR: { [number]: Shapes.EncodeFn } = {}
SINGLE[U8] = function(s: Shapes.Stream, b: buffer, c: number, a1: any): (buffer, number, number?)
	if c + 1 > s.Cap then
		b = grow(s, c + 1, c, b)
	end
	if a1 ~= a1 // 1 or a1 < 0 or a1 > 255 then
		return b, c, FAIL
	end
	writeu8(b, c, a1)
	return b, c + 1, nil
end
SINGLE[U16] = function(s: Shapes.Stream, b: buffer, c: number, a1: any): (buffer, number, number?)
	if c + 2 > s.Cap then
		b = grow(s, c + 2, c, b)
	end
	if a1 ~= a1 // 1 or a1 < 0 or a1 > 65535 then
		return b, c, FAIL
	end
	writeu16(b, c, a1)
	return b, c + 2, nil
end
SINGLE[F32] = function(s: Shapes.Stream, b: buffer, c: number, a1: any): (buffer, number, number?)
	if c + 4 > s.Cap then
		b = grow(s, c + 4, c, b)
	end
	if not (a1 >= -F32_MAX and a1 <= F32_MAX) then
		return b, c, FAIL
	end
	writef32(b, c, a1)
	return b, c + 4, nil
end
PAIR[U8 * 64 + U8] = function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
	if c + 2 > s.Cap then
		b = grow(s, c + 2, c, b)
	end
	if a1 ~= a1 // 1 or a1 < 0 or a1 > 255 or a2 ~= a2 // 1 or a2 < 0 or a2 > 255 then
		return b, c, FAIL
	end
	writeu8(b, c, a1)
	writeu8(b, c + 1, a2)
	return b, c + 2, nil
end
PAIR[U8 * 64 + U16] = function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
	if c + 3 > s.Cap then
		b = grow(s, c + 3, c, b)
	end
	if a1 ~= a1 // 1 or a1 < 0 or a1 > 255 or a2 ~= a2 // 1 or a2 < 0 or a2 > 65535 then
		return b, c, FAIL
	end
	writeu8(b, c, a1)
	writeu16(b, c + 1, a2)
	return b, c + 3, nil
end
PAIR[U8 * 64 + F32] = function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
	if c + 5 > s.Cap then
		b = grow(s, c + 5, c, b)
	end
	if a1 ~= a1 // 1 or a1 < 0 or a1 > 255 or not (a2 >= -F32_MAX and a2 <= F32_MAX) then
		return b, c, FAIL
	end
	writeu8(b, c, a1)
	writef32(b, c + 1, a2)
	return b, c + 5, nil
end
PAIR[U16 * 64 + U8] = function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
	if c + 3 > s.Cap then
		b = grow(s, c + 3, c, b)
	end
	if a1 ~= a1 // 1 or a1 < 0 or a1 > 65535 or a2 ~= a2 // 1 or a2 < 0 or a2 > 255 then
		return b, c, FAIL
	end
	writeu16(b, c, a1)
	writeu8(b, c + 2, a2)
	return b, c + 3, nil
end
PAIR[U16 * 64 + U16] = function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
	if c + 4 > s.Cap then
		b = grow(s, c + 4, c, b)
	end
	if a1 ~= a1 // 1 or a1 < 0 or a1 > 65535 or a2 ~= a2 // 1 or a2 < 0 or a2 > 65535 then
		return b, c, FAIL
	end
	writeu16(b, c, a1)
	writeu16(b, c + 2, a2)
	return b, c + 4, nil
end
PAIR[U16 * 64 + F32] = function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
	if c + 6 > s.Cap then
		b = grow(s, c + 6, c, b)
	end
	if a1 ~= a1 // 1 or a1 < 0 or a1 > 65535 or not (a2 >= -F32_MAX and a2 <= F32_MAX) then
		return b, c, FAIL
	end
	writeu16(b, c, a1)
	writef32(b, c + 2, a2)
	return b, c + 6, nil
end
PAIR[F32 * 64 + U8] = function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
	if c + 5 > s.Cap then
		b = grow(s, c + 5, c, b)
	end
	if not (a1 >= -F32_MAX and a1 <= F32_MAX) or a2 ~= a2 // 1 or a2 < 0 or a2 > 255 then
		return b, c, FAIL
	end
	writef32(b, c, a1)
	writeu8(b, c + 4, a2)
	return b, c + 5, nil
end
PAIR[F32 * 64 + U16] = function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
	if c + 6 > s.Cap then
		b = grow(s, c + 6, c, b)
	end
	if not (a1 >= -F32_MAX and a1 <= F32_MAX) or a2 ~= a2 // 1 or a2 < 0 or a2 > 65535 then
		return b, c, FAIL
	end
	writef32(b, c, a1)
	writeu16(b, c + 4, a2)
	return b, c + 6, nil
end
PAIR[F32 * 64 + F32] = function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
	if c + 8 > s.Cap then
		b = grow(s, c + 8, c, b)
	end
	if not (a1 >= -F32_MAX and a1 <= F32_MAX) or not (a2 >= -F32_MAX and a2 <= F32_MAX) then
		return b, c, FAIL
	end
	writef32(b, c, a1)
	writef32(b, c + 4, a2)
	return b, c + 8, nil
end

local function plainEncoder(n: number, P: any): Shapes.EncodeFn
	local block = P.Block
	local ops, subs = P.Ops, P.Subs
	local o1, p1 = ops[1], subs[1]
	local z1 = p1.Size
	if n == 1 and SINGLE[o1] then
		return SINGLE[o1]
	elseif n == 2 and PAIR[o1 * 64 + ops[2]] then
		return PAIR[o1 * 64 + ops[2]]
	end
	if n == 1 then
		return function(s: Shapes.Stream, b: buffer, c: number, a1: any): (buffer, number, number?)
			if c + block > s.Cap then
				b = grow(s, c + block, c, b)
			end
			local c1 = put(o1, p1, z1, b, c, a1)
			if c1 < 0 then
				return b, c, FAIL
			end
			return b, c1, nil
		end
	end
	local o2, p2 = ops[2], subs[2]
	local z2 = p2.Size
	if n == 2 then
		return function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
			if c + block > s.Cap then
				b = grow(s, c + block, c, b)
			end
			local c1
			if o1 == U8 then
				if a1 ~= a1 // 1 or a1 < 0 or a1 > 255 then
					return b, c, FAIL
				end
				writeu8(b, c, a1)
				c1 = c + 1
			elseif o1 == U16 then
				if a1 ~= a1 // 1 or a1 < 0 or a1 > 65535 then
					return b, c, FAIL
				end
				writeu16(b, c, a1)
				c1 = c + 2
			elseif o1 == F32 then
				if not (a1 >= -F32_MAX and a1 <= F32_MAX) then
					return b, c, FAIL
				end
				writef32(b, c, a1)
				c1 = c + 4
			else
				c1 = put(o1, p1, z1, b, c, a1)
				if c1 < 0 then
					return b, c, FAIL
				end
			end
			if o2 == F32 then
				if not (a2 >= -F32_MAX and a2 <= F32_MAX) then
					return b, c, FAIL
				end
				writef32(b, c1, a2)
				return b, c1 + 4, nil
			elseif o2 == U8 then
				if a2 ~= a2 // 1 or a2 < 0 or a2 > 255 then
					return b, c, FAIL
				end
				writeu8(b, c1, a2)
				return b, c1 + 1, nil
			end
			local c2 = put(o2, p2, z2, b, c1, a2)
			if c2 < 0 then
				return b, c, FAIL
			end
			return b, c2, nil
		end
	end
	local o3, p3 = ops[3], subs[3]
	local z3 = p3.Size
	if n == 3 then
		return function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any, a3: any): (buffer, number, number?)
			if c + block > s.Cap then
				b = grow(s, c + block, c, b)
			end
			local c1 = put(o1, p1, z1, b, c, a1)
			local c2 = if c1 < 0 then -1 else put(o2, p2, z2, b, c1, a2)
			local c3 = if c2 < 0 then -1 else put(o3, p3, z3, b, c2, a3)
			if c3 < 0 then
				return b, c, FAIL
			end
			return b, c3, nil
		end
	end
	local o4, p4 = ops[4], subs[4]
	local z4 = p4.Size
	return function(
		s: Shapes.Stream,
		b: buffer,
		c: number,
		a1: any,
		a2: any,
		a3: any,
		a4: any
	): (buffer, number, number?)
		if c + block > s.Cap then
			b = grow(s, c + block, c, b)
		end
		local c1 = put(o1, p1, z1, b, c, a1)
		local c2 = if c1 < 0 then -1 else put(o2, p2, z2, b, c1, a2)
		local c3 = if c2 < 0 then -1 else put(o3, p3, z3, b, c2, a3)
		local c4 = if c3 < 0 then -1 else put(o4, p4, z4, b, c3, a4)
		if c4 < 0 then
			return b, c, FAIL
		end
		return b, c4, nil
	end
end

local FLAG = { [true] = 1, [false] = 0 }

--- An event handler starts with only 40 stack slots. When one fixed-size value fills
--- the payload, this encoder checks the type itself to save calls. The caller checks
--- the space first.
function Arity.Atom(P: any): Shapes.EncodeFn?
	local op, size = P.Op, P.Size
	if op == VEC3 then
		return function(_s: Shapes.Stream, b: buffer, c: number, v: any): (buffer, number, number?)
			if type(v) ~= "vector" or v - v ~= ZERO then
				return b, c, FAIL
			elseif VECTOR_IO then
				writevectorf32x3(b, c, v)
			else
				writef32(b, c, v.X)
				writef32(b, c + 4, v.Y)
				writef32(b, c + 8, v.Z)
			end
			return b, c + 12, nil
		end
	elseif op == U32 then
		return function(_s: Shapes.Stream, b: buffer, c: number, v: any): (buffer, number, number?)
			if type(v) ~= "number" or v ~= v // 1 or v < 0 or v > 4294967295 then
				return b, c, FAIL
			end
			writeu32(b, c, v)
			return b, c + 4, nil
		end
	elseif SCALAR[op] then
		local write = PUT[op]
		return function(_s: Shapes.Stream, b: buffer, c: number, v: any): (buffer, number, number?)
			return b, c + size, if type(v) == "number" then write(P, b, c, v) else FAIL
		end
	elseif op == NONE then
		return function(_s: Shapes.Stream, b: buffer, c: number): (buffer, number, number?)
			return b, c, nil
		end
	end
	local field = if op == SCOPE1 then P.Field else P
	local index: { [any]: number }? = if field.Op == BOOLH
		then FLAG
		elseif field.Op == ENUMH or op == ENUM8 then field.Index
		else nil
	if index == nil then
		return nil
	end
	return function(_s: Shapes.Stream, b: buffer, c: number, v: any): (buffer, number, number?)
		local h = index[v]
		if h == nil then
			return b, c, FAIL
		end
		writeu8(b, c, h)
		return b, c + 1, nil
	end
end

function Arity.Encoder(n: number, fields: { any }): Shapes.EncodeFn
	local P: any = fields
	if n == 0 then
		return function(_s: Shapes.Stream, b: buffer, c: number): (buffer, number, number?)
			return b, c, nil
		end
	end
	if Arity.Plain(P) then
		return plainEncoder(n, P)
	end
	local scratch: { any }? = table.create(n)
	if n == 1 then
		return function(s: Shapes.Stream, b: buffer, c: number, a1: any): (buffer, number, number?)
			local t = scratch or table.create(1)
			scratch = nil
			t[1] = a1
			local b2, c2, st = writeScope(P, s, b, c, t)
			t[1] = nil
			scratch = t
			return b2, c2, st
		end
	elseif n == 2 then
		return function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any): (buffer, number, number?)
			local t = scratch or table.create(2)
			scratch = nil
			t[1], t[2] = a1, a2
			local b2, c2, st = writeScope(P, s, b, c, t)
			t[1], t[2] = nil, nil
			scratch = t
			return b2, c2, st
		end
	elseif n == 3 then
		return function(s: Shapes.Stream, b: buffer, c: number, a1: any, a2: any, a3: any): (buffer, number, number?)
			local t = scratch or table.create(3)
			scratch = nil
			t[1], t[2], t[3] = a1, a2, a3
			local b2, c2, st = writeScope(P, s, b, c, t)
			t[1], t[2], t[3] = nil, nil, nil
			scratch = t
			return b2, c2, st
		end
	elseif n == 4 then
		return function(
			s: Shapes.Stream,
			b: buffer,
			c: number,
			a1: any,
			a2: any,
			a3: any,
			a4: any
		): (buffer, number, number?)
			local t = scratch or table.create(4)
			scratch = nil
			t[1], t[2], t[3], t[4] = a1, a2, a3, a4
			local b2, c2, st = writeScope(P, s, b, c, t)
			t[1], t[2], t[3], t[4] = nil, nil, nil, nil
			scratch = t
			return b2, c2, st
		end
	end

	return function(s: Shapes.Stream, b: buffer, c: number, ...: any): (buffer, number, number?)
		local t = scratch or table.create(n)
		scratch = nil
		for i = 1, n do
			t[i] = (select(i, ...))
		end
		local b2, c2, st = writeScope(P, s, b, c, t)
		table.clear(t)
		scratch = t
		return b2, c2, st
	end
end

function Arity.Decoder(n: number, fields: { any }): Shapes.DecodeFn
	local P: any = fields
	if n == 0 then
		return function(r: Shapes.Reader, c: number, _out: { any }, _at: number): (number, number)
			r.FailStatus = 0
			r.FailPath = nil
			return 0, c
		end
	end
	local ops, subs = P.Ops, P.Subs
	local o1, o2 = ops[1], ops[2] or U8
	if n <= 2 and P.HeaderBytes == 0 and o1 <= F32 and o2 <= F32 then
		-- Fast readers follow ReadScope's check order so the first reported error is
		-- the same.
		local block, p1, p2 = P.MinBlock, subs[1], subs[2]
		return function(r: Shapes.Reader, c: number, out: { any }, at: number): (number, number)
			r.FailStatus = 0
			r.FailPath = nil
			if c + block > r.Limit then
				return TRUNC, c
			end
			local b = r.Buf
			local t = if r.Skip then SINK else out
			if o1 == U8 then
				t[at] = readu8(b, c)
				c += 1
			elseif o1 == U16 then
				t[at] = readu16(b, c)
				c += 2
			else
				local x = readf32(b, c)
				if x - x ~= 0 then
					note(r, NONFINITE, p1)
				end
				t[at] = x
				c += 4
			end
			if n == 2 then
				if o2 == F32 then
					local x = readf32(b, c)
					if x - x ~= 0 then
						note(r, NONFINITE, p2)
					end
					t[at + 1] = x
					c += 4
				elseif o2 == U8 then
					t[at + 1] = readu8(b, c)
					c += 1
				else
					t[at + 1] = readu16(b, c)
					c += 2
				end
			end
			return r.FailStatus, c
		end
	end
	return function(r: Shapes.Reader, c: number, out: { any }, at: number): (number, number)
		r.FailStatus = 0
		r.FailPath = nil
		local st, c2
		if r.Skip then
			st, c2 = readScope(P, r, c, SINK, at - 1)
		else
			st, c2 = readScope(P, r, c, out, at - 1)
		end
		if st ~= 0 then
			return st, c2
		end
		return r.FailStatus, c2
	end
end

return Arity
