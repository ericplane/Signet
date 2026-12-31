--!native
--!optimize 2
--!strict
-- Reader.Decoder reads each field inline for flat structs with up to four scalar or
-- Vector3 fields and four Bools.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)

type Reader = Shapes.Reader
type Note = (r: Reader, st: number, p: any) -> ()
type Get = (p: any, r: Reader, b: buffer, c: number, h: number, shift: number) -> any

local Status = Const.Status
local TRUNC, NONFINITE, PADDING = Status.Truncated, Status.NonFinite, Status.Padding
local U8, U16, U32, F32, VEC3, ANGLE, STRUCT = Ops.U8, Ops.U16, Ops.U32, Ops.F32, Ops.VEC3, Ops.ANGLE, Ops.STRUCT
local SCALAR = Ops.Scalar
local readu8, readu16, readu32, readf32 = buffer.readu8, buffer.readu16, buffer.readu32, buffer.readf32
local readvectorf32x3 = buffer.readvectorf32x3
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local clone = table.clone
local ANGLE_SCALE = 2 * math.pi / 65536

local FlatRead = {}

--- Decoders preserve the scope reader's field and error order.
function FlatRead.Decoder(
	P: any,
	note: Note,
	GET: { [number]: Get },
	SINK: { [any]: any }
): ((r: Reader, c: number, out: { any }, at: number) -> (number, number))?
	local n, nb = P.N, P.NBools
	if P.Op ~= STRUCT or nb > 4 or n < 1 or n > 4 then
		return nil
	end
	local ops, keys, subs = P.Ops, P.Keys, P.Subs
	for i = 1, n do
		if not (SCALAR[ops[i]] or ops[i] == VEC3) then
			return nil
		end
	end
	local template, retained, minBlock, hlimit = P.Template, P.Retained, P.MinBlock, P.HeaderLimit
	local bk, bm = P.BoolKeys, P.BoolMasks
	local b1, b2, b3, b4 = bk[1], bk[2], bk[3], bk[4]
	local m1, m2, m3, m4 = bm[1], bm[2], bm[3], bm[4]
	local o1, o2, o3, o4 = ops[1], ops[2], ops[3], ops[4]
	local k1, k2, k3, k4 = keys[1], keys[2], keys[3], keys[4]
	local p1, p2, p3, p4 = subs[1], subs[2], subs[3], subs[4]
	local g1, g2, g3, g4 = GET[o1], GET[o2], GET[o3], GET[o4]
	local a2 = p1.Size -- byte offset of the second field
	local a3 = a2 + (if p2 then p2.Size else 0)
	local a4 = a3 + (if p3 then p3.Size else 0)
	local body = a4 + (if p4 then p4.Size else 0)
	return function(r: Reader, c: number, out: { any }, at: number): (number, number)
		r.FailStatus = 0
		r.FailPath = nil
		local skip = r.Skip
		local t: any = SINK
		if not skip then
			t = clone(template)
			r.HeapUsed += retained
		end
		local b = r.Buf
		if c + minBlock > r.Limit then
			return TRUNC, c
		end
		if nb > 0 then
			local h = readu8(b, c)
			c += 1
			if h >= hlimit then
				note(r, PADDING, P)
			end
			t[b1] = (h // m1) % 2 == 1
			if nb > 1 then
				t[b2] = (h // m2) % 2 == 1
				if nb > 2 then
					t[b3] = (h // m3) % 2 == 1
					if nb > 3 then
						t[b4] = (h // m4) % 2 == 1
					end
				end
			end
		end
		if o1 == U16 then
			t[k1] = readu16(b, c)
		elseif o1 == U8 then
			t[k1] = readu8(b, c)
		elseif o1 == F32 then
			local x = readf32(b, c)
			if x - x ~= 0 then
				note(r, NONFINITE, p1)
			end
			t[k1] = x
		elseif o1 == VEC3 then
			if VECTOR_IO then
				local v: vector = readvectorf32x3(b, c) :: any
				if v - v ~= ZERO then
					note(r, NONFINITE, p1)
				end
				t[k1] = v
			else
				local x, y, z = readf32(b, c), readf32(b, c + 4), readf32(b, c + 8)
				if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
					note(r, NONFINITE, p1)
				end
				t[k1] = vector.create(x, y, z)
			end
		elseif o1 == ANGLE then
			t[k1] = readu16(b, c) * ANGLE_SCALE
		elseif o1 == U32 then
			t[k1] = readu32(b, c)
		else
			t[k1] = g1(p1, r, b, c, 0, 0)
		end
		if n > 1 then
			local c2 = c + a2
			if o2 == U16 then
				t[k2] = readu16(b, c2)
			elseif o2 == U8 then
				t[k2] = readu8(b, c2)
			elseif o2 == F32 then
				local x = readf32(b, c2)
				if x - x ~= 0 then
					note(r, NONFINITE, p2)
				end
				t[k2] = x
			elseif o2 == VEC3 then
				if VECTOR_IO then
					local v: vector = readvectorf32x3(b, c2) :: any
					if v - v ~= ZERO then
						note(r, NONFINITE, p2)
					end
					t[k2] = v
				else
					local x, y, z = readf32(b, c2), readf32(b, c2 + 4), readf32(b, c2 + 8)
					if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
						note(r, NONFINITE, p2)
					end
					t[k2] = vector.create(x, y, z)
				end
			elseif o2 == ANGLE then
				t[k2] = readu16(b, c2) * ANGLE_SCALE
			elseif o2 == U32 then
				t[k2] = readu32(b, c2)
			else
				t[k2] = g2(p2, r, b, c2, 0, 0)
			end
			if n > 2 then
				local c3 = c + a3
				if o3 == U16 then
					t[k3] = readu16(b, c3)
				elseif o3 == U8 then
					t[k3] = readu8(b, c3)
				elseif o3 == F32 then
					local x = readf32(b, c3)
					if x - x ~= 0 then
						note(r, NONFINITE, p3)
					end
					t[k3] = x
				elseif o3 == VEC3 then
					if VECTOR_IO then
						local v: vector = readvectorf32x3(b, c3) :: any
						if v - v ~= ZERO then
							note(r, NONFINITE, p3)
						end
						t[k3] = v
					else
						local x, y, z = readf32(b, c3), readf32(b, c3 + 4), readf32(b, c3 + 8)
						if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
							note(r, NONFINITE, p3)
						end
						t[k3] = vector.create(x, y, z)
					end
				elseif o3 == ANGLE then
					t[k3] = readu16(b, c3) * ANGLE_SCALE
				elseif o3 == U32 then
					t[k3] = readu32(b, c3)
				else
					t[k3] = g3(p3, r, b, c3, 0, 0)
				end
				if n > 3 then
					local c4 = c + a4
					if o4 == U16 then
						t[k4] = readu16(b, c4)
					elseif o4 == U8 then
						t[k4] = readu8(b, c4)
					elseif o4 == F32 then
						local x = readf32(b, c4)
						if x - x ~= 0 then
							note(r, NONFINITE, p4)
						end
						t[k4] = x
					elseif o4 == VEC3 then
						if VECTOR_IO then
							local v: vector = readvectorf32x3(b, c4) :: any
							if v - v ~= ZERO then
								note(r, NONFINITE, p4)
							end
							t[k4] = v
						else
							local x, y, z = readf32(b, c4), readf32(b, c4 + 4), readf32(b, c4 + 8)
							if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
								note(r, NONFINITE, p4)
							end
							t[k4] = vector.create(x, y, z)
						end
					elseif o4 == ANGLE then
						t[k4] = readu16(b, c4) * ANGLE_SCALE
					elseif o4 == U32 then
						t[k4] = readu32(b, c4)
					else
						t[k4] = g4(p4, r, b, c4, 0, 0)
					end
				end
			end
		end
		local st = r.FailStatus
		if st == 0 and not skip then
			out[at] = t
		end
		return st, c + body
	end
end

return FlatRead
