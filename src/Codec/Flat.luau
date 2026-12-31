--!native
--!optimize 2
--!strict
-- These encoders handle small flat structs and fixed-arity tuples.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)
local Quant = require(script.Parent.Quant)
local PUT = require(script.Parent.Put)
local Writer = require(script.Parent.Writer)

type Stream = Shapes.Stream

local FAIL = Const.Status.EncodeFail
local F32_MAX = 3.4028234663852886e38
local U8, U16, F32, VEC3, U32, STRUCT, ANGLE = Ops.U8, Ops.U16, Ops.F32, Ops.VEC3, Ops.U32, Ops.STRUCT, Ops.ANGLE
local SCALAR = Ops.Scalar
local writeu8, writeu16, writeu32 = buffer.writeu8, buffer.writeu16, buffer.writeu32
local writef32 = buffer.writef32
local writevectorf32x3 = buffer.writevectorf32x3
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local grow = Writer.Grow
-- Numbers use the inline AngleIndex path. Other values may implement __mod.
local TWO_PI, ANGLE_STEPS = Quant.TwoPi, Quant.AngleSteps
local floor = math.floor

local Flat = {}

-- The caller checks capacity first. Returns the new cursor or -1 for an invalid value.
-- Invalid arithmetic can raise an error.
local function putPlain(op: number, p: any, size: number, b: buffer, c: number, v: any): number
	if op == U8 then
		if v ~= v // 1 or v < 0 or v > 255 then
			return -1
		end
		writeu8(b, c, v)
		return c + 1
	elseif op == F32 then
		if not (v >= -F32_MAX and v <= F32_MAX) then
			return -1
		end
		writef32(b, c, v)
		return c + 4
	elseif op == U16 then
		if v ~= v // 1 or v < 0 or v > 65535 then
			return -1
		end
		writeu16(b, c, v)
		return c + 2
	elseif op == VEC3 then
		if VECTOR_IO and type(v) == "vector" then
			if v - v ~= ZERO then
				return -1
			end
			writevectorf32x3(b, c, v)
			return c + 12
		end
		local x, y, z = v.X, v.Y, v.Z
		if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
			return -1
		end
		writef32(b, c, x)
		writef32(b, c + 4, y)
		writef32(b, c + 8, z)
		return c + 12
	elseif op == U32 then
		if v ~= v // 1 or v < 0 or v > 4294967295 then
			return -1
		end
		writeu32(b, c, v)
		return c + 4
	elseif op == ANGLE and type(v) == "number" then
		if v - v ~= 0 then
			return -1
		end
		writeu16(b, c, floor((v % TWO_PI) * ANGLE_STEPS + 0.5) % 65536)
		return c + 2
	end
	if PUT[op](p, b, c, v) then
		return -1
	end
	return c + size
end
Flat.PutPlain = putPlain

local function plainFields(P: any): boolean
	for i = 1, P.N do
		local op = P.Ops[i]
		if not (SCALAR[op] or op == VEC3) then
			return false
		end
	end
	return true
end
Flat.PlainFields = plainFields

--- Handles up to four flags and four plain fields. Checked encoders validate each field
--- as they read it.
function Flat.FlatStruct(
	P: any,
	checked: boolean?
): ((s: Stream, b: buffer, c: number, t: any) -> (buffer, number, number?))?
	if P.Op ~= STRUCT or not P.AllBools or P.NFlags > 4 or P.N < 1 or P.N > 4 or not plainFields(P) then
		return nil
	end
	local block, retained, nflags, n = P.Block, P.Retained, P.NFlags, P.N
	local fk, fm = P.FlagKeys, P.FlagMask
	local f1, f2, f3, f4 = fk[1], fk[2], fk[3], fk[4]
	local m1, m2, m3, m4 = fm[1], fm[2], fm[3], fm[4]
	local ops, keys, subs = P.Ops, P.Keys, P.Subs
	local o1, o2, o3, o4 = ops[1], ops[2], ops[3], ops[4]
	local k1, k2, k3, k4 = keys[1], keys[2], keys[3], keys[4]
	local p1, p2, p3, p4 = subs[1], subs[2], subs[3], subs[4]
	local z1 = p1.Size
	local z2 = if p2 then p2.Size else 0
	local z3 = if p3 then p3.Size else 0
	local z4 = if p4 then p4.Size else 0
	local y1 = if o1 == VEC3 then "vector" else "number"
	local y2 = if o2 == VEC3 then "vector" else "number"
	local y3 = if o3 == VEC3 then "vector" else "number"
	local y4 = if o4 == VEC3 then "vector" else "number"
	return function(s: Stream, b: buffer, c: number, t: any): (buffer, number, number?)
		if c + block > s.Cap then
			b = grow(s, c + block, c, b)
		end
		if nflags > 0 then
			local x = t[f1]
			local bits = if x == true then m1 elseif x == false then 0 else -64
			if nflags > 1 then
				local x2 = t[f2]
				bits += if x2 == true then m2 elseif x2 == false then 0 else -64
				if nflags > 2 then
					local x3 = t[f3]
					bits += if x3 == true then m3 elseif x3 == false then 0 else -64
					if nflags > 3 then
						local x4 = t[f4]
						bits += if x4 == true then m4 elseif x4 == false then 0 else -64
					end
				end
			end
			if bits < 0 then
				return b, c, FAIL
			end
			writeu8(b, c, bits)
			c += 1
		end
		local v1 = t[k1]
		if checked and type(v1) ~= y1 then
			return b, c, FAIL
		elseif o1 == U8 then
			if v1 ~= v1 // 1 or v1 < 0 or v1 > 255 then
				return b, c, FAIL
			end
			writeu8(b, c, v1)
			c += 1
		elseif o1 == U16 then
			if v1 ~= v1 // 1 or v1 < 0 or v1 > 65535 then
				return b, c, FAIL
			end
			writeu16(b, c, v1)
			c += 2
		elseif o1 == F32 then
			if not (v1 >= -F32_MAX and v1 <= F32_MAX) then
				return b, c, FAIL
			end
			writef32(b, c, v1)
			c += 4
		elseif o1 == VEC3 and type(v1) == "vector" then
			if VECTOR_IO then
				if v1 - v1 ~= ZERO then
					return b, c, FAIL
				end
				writevectorf32x3(b, c, v1)
			else
				local x, y, z = v1.X, v1.Y, v1.Z
				if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
					return b, c, FAIL
				end
				writef32(b, c, x)
				writef32(b, c + 4, y)
				writef32(b, c + 8, z)
			end
			c += 12
		elseif o1 == ANGLE and type(v1) == "number" then
			if v1 - v1 ~= 0 then
				return b, c, FAIL
			end
			writeu16(b, c, floor((v1 % TWO_PI) * ANGLE_STEPS + 0.5) % 65536)
			c += 2
		elseif o1 == U32 and type(v1) == "number" then
			if v1 ~= v1 // 1 or v1 < 0 or v1 > 4294967295 then
				return b, c, FAIL
			end
			writeu32(b, c, v1)
			c += 4
		else
			local next = putPlain(o1, p1, z1, b, c, v1)
			if next < 0 then
				return b, c, FAIL
			end
			c = next
		end
		if n > 1 then
			local v2 = t[k2]
			if checked and type(v2) ~= y2 then
				return b, c, FAIL
			elseif o2 == U8 then
				if v2 ~= v2 // 1 or v2 < 0 or v2 > 255 then
					return b, c, FAIL
				end
				writeu8(b, c, v2)
				c += 1
			elseif o2 == U16 then
				if v2 ~= v2 // 1 or v2 < 0 or v2 > 65535 then
					return b, c, FAIL
				end
				writeu16(b, c, v2)
				c += 2
			elseif o2 == F32 then
				if not (v2 >= -F32_MAX and v2 <= F32_MAX) then
					return b, c, FAIL
				end
				writef32(b, c, v2)
				c += 4
			elseif o2 == VEC3 and type(v2) == "vector" then
				if VECTOR_IO then
					if v2 - v2 ~= ZERO then
						return b, c, FAIL
					end
					writevectorf32x3(b, c, v2)
				else
					local x, y, z = v2.X, v2.Y, v2.Z
					if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
						return b, c, FAIL
					end
					writef32(b, c, x)
					writef32(b, c + 4, y)
					writef32(b, c + 8, z)
				end
				c += 12
			elseif o2 == ANGLE and type(v2) == "number" then
				if v2 - v2 ~= 0 then
					return b, c, FAIL
				end
				writeu16(b, c, floor((v2 % TWO_PI) * ANGLE_STEPS + 0.5) % 65536)
				c += 2
			elseif o2 == U32 and type(v2) == "number" then
				if v2 ~= v2 // 1 or v2 < 0 or v2 > 4294967295 then
					return b, c, FAIL
				end
				writeu32(b, c, v2)
				c += 4
			else
				local next = putPlain(o2, p2, z2, b, c, v2)
				if next < 0 then
					return b, c, FAIL
				end
				c = next
			end
			if n > 2 then
				local v3 = t[k3]
				if checked and type(v3) ~= y3 then
					return b, c, FAIL
				elseif o3 == U8 then
					if v3 ~= v3 // 1 or v3 < 0 or v3 > 255 then
						return b, c, FAIL
					end
					writeu8(b, c, v3)
					c += 1
				elseif o3 == U16 then
					if v3 ~= v3 // 1 or v3 < 0 or v3 > 65535 then
						return b, c, FAIL
					end
					writeu16(b, c, v3)
					c += 2
				elseif o3 == F32 then
					if not (v3 >= -F32_MAX and v3 <= F32_MAX) then
						return b, c, FAIL
					end
					writef32(b, c, v3)
					c += 4
				elseif o3 == VEC3 and type(v3) == "vector" then
					if VECTOR_IO then
						if v3 - v3 ~= ZERO then
							return b, c, FAIL
						end
						writevectorf32x3(b, c, v3)
					else
						local x, y, z = v3.X, v3.Y, v3.Z
						if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
							return b, c, FAIL
						end
						writef32(b, c, x)
						writef32(b, c + 4, y)
						writef32(b, c + 8, z)
					end
					c += 12
				elseif o3 == ANGLE and type(v3) == "number" then
					if v3 - v3 ~= 0 then
						return b, c, FAIL
					end
					writeu16(b, c, floor((v3 % TWO_PI) * ANGLE_STEPS + 0.5) % 65536)
					c += 2
				elseif o3 == U32 and type(v3) == "number" then
					if v3 ~= v3 // 1 or v3 < 0 or v3 > 4294967295 then
						return b, c, FAIL
					end
					writeu32(b, c, v3)
					c += 4
				else
					local next = putPlain(o3, p3, z3, b, c, v3)
					if next < 0 then
						return b, c, FAIL
					end
					c = next
				end
				if n > 3 then
					local v4 = t[k4]
					if checked and type(v4) ~= y4 then
						return b, c, FAIL
					elseif o4 == U8 then
						if v4 ~= v4 // 1 or v4 < 0 or v4 > 255 then
							return b, c, FAIL
						end
						writeu8(b, c, v4)
						c += 1
					elseif o4 == U16 then
						if v4 ~= v4 // 1 or v4 < 0 or v4 > 65535 then
							return b, c, FAIL
						end
						writeu16(b, c, v4)
						c += 2
					elseif o4 == F32 then
						if not (v4 >= -F32_MAX and v4 <= F32_MAX) then
							return b, c, FAIL
						end
						writef32(b, c, v4)
						c += 4
					elseif o4 == VEC3 and type(v4) == "vector" then
						if VECTOR_IO then
							if v4 - v4 ~= ZERO then
								return b, c, FAIL
							end
							writevectorf32x3(b, c, v4)
						else
							local x, y, z = v4.X, v4.Y, v4.Z
							if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
								return b, c, FAIL
							end
							writef32(b, c, x)
							writef32(b, c + 4, y)
							writef32(b, c + 8, z)
						end
						c += 12
					elseif o4 == ANGLE and type(v4) == "number" then
						if v4 - v4 ~= 0 then
							return b, c, FAIL
						end
						writeu16(b, c, floor((v4 % TWO_PI) * ANGLE_STEPS + 0.5) % 65536)
						c += 2
					elseif o4 == U32 and type(v4) == "number" then
						if v4 ~= v4 // 1 or v4 < 0 or v4 > 4294967295 then
							return b, c, FAIL
						end
						writeu32(b, c, v4)
						c += 4
					else
						local next = putPlain(o4, p4, z4, b, c, v4)
						if next < 0 then
							return b, c, FAIL
						end
						c = next
					end
				end
			end
		end
		s.Heap += retained
		return b, c, nil
	end
end

return Flat
