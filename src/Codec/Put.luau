--!native
--!optimize 2
--!strict
-- The caller reserves space before calling a fixed-size writer by opcode. Each writer
-- returns nil on success or FAIL for an invalid value. Arithmetic on a non-number may
-- raise an error.

local Const = require(script.Parent.Parent.Core.Const)
local Ops = require(script.Parent.Ops)
local Quant = require(script.Parent.Quant)

local FAIL = Const.Status.EncodeFail
local F32_MAX = 3.4028234663852886e38 -- same limit as Codec/Writer
local F24 = Ops.F24

local writeu8, writeu16, writeu32 = buffer.writeu8, buffer.writeu16, buffer.writeu32
local writei8, writei16, writei32 = buffer.writei8, buffer.writei16, buffer.writei32
local writef32, writef64 = buffer.writef32, buffer.writef64
local writevectorf32x3 = buffer.writevectorf32x3
local readu32 = buffer.readu32
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local floor = math.floor

local f16Bits, f24Bits = Quant.F16Bits, Quant.F24Bits
local angleIndex, F24_MAX = Quant.AngleIndex, Quant.F24Max
local TWO_PI = Quant.TwoPi
local ANGLE_STEPS = Quant.AngleSteps

-- Writes an unsigned integer in 1, 2, 3, 4 or 7 bytes, least significant byte first.
local function writeWidth(b: buffer, c: number, width: number, v: number)
	if width == 1 then
		writeu8(b, c, v)
	elseif width == 2 then
		writeu16(b, c, v)
	elseif width == 3 then
		writeu16(b, c, v % 65536)
		writeu8(b, c + 2, v // 65536)
	elseif width == 4 then
		writeu32(b, c, v)
	else
		writeu32(b, c, v % 4294967296)
		local hi = v // 4294967296
		writeu16(b, c + 4, hi % 65536)
		writeu8(b, c + 6, hi // 65536)
	end
end

type Put = (p: any, b: buffer, c: number, v: any) -> number?
local PUT: { [number]: Put } = table.create(Ops.COMPACT, false) :: any

PUT[Ops.U8] = function(_p: any, b: buffer, c: number, v: any): number?
	if v ~= v // 1 or v < 0 or v > 255 then
		return FAIL
	end
	writeu8(b, c, v)
	return nil
end
PUT[Ops.U16] = function(_p: any, b: buffer, c: number, v: any): number?
	if v ~= v // 1 or v < 0 or v > 65535 then
		return FAIL
	end
	writeu16(b, c, v)
	return nil
end
PUT[Ops.F32] = function(_p: any, b: buffer, c: number, v: any): number?
	if not (v >= -F32_MAX and v <= F32_MAX) then -- NaN fails both comparisons
		return FAIL
	end
	writef32(b, c, v)
	return nil
end
PUT[Ops.QFLOAT] = function(p: any, b: buffer, c: number, v: any): number?
	if v - v ~= 0 then
		return FAIL
	end
	local min, max, step = p.Min, p.Max, p.Step
	if not (v >= min and v <= max) then
		if not p.Clamp and (v < p.Lo or v > p.Hi) then
			return FAIL
		end
		v = if v < min then min else max
	end
	local q = floor((v - min) / step + 0.5)
	local steps, width = p.Steps, p.Width
	-- When the step does not divide the range, the last interval is shorter. Round its
	-- upper half to the last index, which decodes to Max. Larger indices fail the
	-- receiver's range check.
	if q > steps or (q == steps - 1 and v - (min + q * step) > max - v) then
		q = steps
	elseif q < 0 then
		q = 0
	end
	if width == 2 then
		writeu16(b, c, q)
	else
		writeWidth(b, c, width, q)
	end
	return nil
end
PUT[Ops.ANGLE] = function(_p: any, b: buffer, c: number, v: any): number?
	local q = angleIndex(v)
	if q ~= q then -- a step that is not finite wraps to NaN
		return FAIL
	end
	writeu16(b, c, q)
	return nil
end
PUT[Ops.U32] = function(_p: any, b: buffer, c: number, v: any): number?
	if v ~= v // 1 or v < 0 or v > 4294967295 then
		return FAIL
	end
	writeu32(b, c, v)
	return nil
end
PUT[Ops.I8] = function(_p: any, b: buffer, c: number, v: any): number?
	if v ~= v // 1 or v < -128 or v > 127 then
		return FAIL
	end
	writei8(b, c, v)
	return nil
end
PUT[Ops.I16] = function(_p: any, b: buffer, c: number, v: any): number?
	if v ~= v // 1 or v < -32768 or v > 32767 then
		return FAIL
	end
	writei16(b, c, v)
	return nil
end
PUT[Ops.I32] = function(_p: any, b: buffer, c: number, v: any): number?
	if v ~= v // 1 or v < -2147483648 or v > 2147483647 then
		return FAIL
	end
	writei32(b, c, v)
	return nil
end
PUT[Ops.F64] = function(_p: any, b: buffer, c: number, v: any): number?
	if v - v ~= 0 then
		return FAIL
	end
	writef64(b, c, v)
	return nil
end
PUT[Ops.INT] = function(p: any, b: buffer, c: number, v: any): number?
	local min = p.Min
	if v ~= v // 1 or v < min or v > p.Max then
		return FAIL
	end
	writeWidth(b, c, p.Width, v - min)
	return nil
end
PUT[Ops.FLOAT] = function(p: any, b: buffer, c: number, v: any): number?
	if v - v ~= 0 then
		return FAIL
	end
	if not (v >= p.Min and v <= p.Max) then
		if not p.Clamp and (v < p.Lo or v > p.Hi) then
			return FAIL
		end
		v = if v < p.Min then p.Min else p.Max
	end
	writef32(b, c, v)
	return nil
end
PUT[Ops.F16] = function(p: any, b: buffer, c: number, v: any): number?
	if v - v ~= 0 then
		return FAIL
	end
	if v > 65504 or v < -65504 then
		if not p.Clamp then
			return FAIL
		end
		v = if v < 0 then -65504 else 65504
	end
	writeu16(b, c, f16Bits(v))
	return nil
end
PUT[Ops.F24] = function(p: any, b: buffer, c: number, v: any): number?
	if v - v ~= 0 then
		return FAIL
	end
	if v > F24_MAX or v < -F24_MAX then
		if not p.Clamp then
			return FAIL
		end
		v = if v < 0 then -F24_MAX else F24_MAX
	end
	local h = f24Bits(v)
	writeu16(b, c, h % 65536)
	writeu8(b, c + 2, h // 65536)
	return nil
end
PUT[Ops.U24] = function(_p: any, b: buffer, c: number, v: any): number?
	if v ~= v // 1 or v < 0 or v > 16777215 then
		return FAIL
	end
	writeu16(b, c, v % 65536)
	writeu8(b, c + 2, v // 65536)
	return nil
end
PUT[Ops.I24] = function(_p: any, b: buffer, c: number, v: any): number?
	if v ~= v // 1 or v < -8388608 or v > 8388607 then
		return FAIL
	end
	local u = v % 16777216
	writeu16(b, c, u % 65536)
	writeu8(b, c + 2, u // 65536)
	return nil
end
PUT[Ops.RAWF32] = function(_p: any, b: buffer, c: number, v: any): number?
	-- Subtracting zero rejects non-numbers before the buffer write. Adding zero would
	-- lose the sign of -0.
	writef32(b, c, v - 0)
	return nil
end
PUT[Ops.RAWF64] = function(_p: any, b: buffer, c: number, v: any): number?
	writef64(b, c, v - 0)
	return nil
end
PUT[Ops.TIMESTAMP] = function(_p: any, b: buffer, c: number, v: any): number?
	if v - v ~= 0 then
		return FAIL
	end
	local q = Quant.TimestampEncode(v)
	writeu16(b, c, q % 65536)
	writeu8(b, c + 2, q // 65536)
	return nil
end
PUT[Ops.VEC3] = function(_p: any, b: buffer, c: number, v: any): number?
	if VECTOR_IO and type(v) == "vector" then
		if v - v ~= ZERO then
			return FAIL
		end
		writevectorf32x3(b, c, v)
		return nil
	end
	local x, y, z = v.X, v.Y, v.Z
	if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
		return FAIL
	end
	writef32(b, c, x)
	writef32(b, c + 4, y)
	writef32(b, c + 8, z)
	return nil
end
PUT[Ops.VEC3A] = function(_p: any, b: buffer, c: number, v: any): number?
	local x, y, z = v.X, v.Y, v.Z
	local qx = floor((x % TWO_PI) * ANGLE_STEPS + 0.5)
	local qy = floor((y % TWO_PI) * ANGLE_STEPS + 0.5)
	local qz = floor((z % TWO_PI) * ANGLE_STEPS + 0.5)
	-- The u16 write wraps finite steps exactly below 2^53. Larger steps need an
	-- explicit reduction.
	if not (qx * qx + qy * qy + qz * qz < 2 ^ 106) then
		if qx - qx ~= 0 or qy - qy ~= 0 or qz - qz ~= 0 then
			return FAIL
		end
		qx, qy, qz = qx % 65536, qy % 65536, qz % 65536
	end
	writeu16(b, c, qx)
	writeu16(b, c + 2, qy)
	writeu16(b, c + 4, qz)
	return nil
end

-- Convert a vector component from f32 bits to f24 with half-up rounding and carry into
-- the exponent. Return -1 for zero, subnormals, magnitudes of 2^31 or more, infinities
-- and NaNs so the general writer handles them.
local WORDS = buffer.create(12)
local function f24Word(u: number): number
	if u >= 0x30800000 and u < 0x4F000000 then
		return (u + 32) // 64 - 0xC00000
	elseif u >= 0xB0800000 and u < 0xCF000000 then
		return (u + 32) // 64 - 0x2400000 -- bias by 0xC00000 and move the sign from bit 25 to 23
	end
	return -1
end
PUT[Ops.VEC3C] = function(p: any, b: buffer, c: number, v: any): number?
	local comp = p.Comp
	local op, size = comp.Op, comp.Size
	if op == F24 and type(v) == "vector" then
		writef32(WORDS, 0, v.X)
		writef32(WORDS, 4, v.Y)
		writef32(WORDS, 8, v.Z)
		local x, y, z = f24Word(readu32(WORDS, 0)), f24Word(readu32(WORDS, 4)), f24Word(readu32(WORDS, 8))
		if x >= 0 and y >= 0 and z >= 0 then
			writeu32(b, c, x) -- next component overwrites byte four
			writeu32(b, c + 3, y)
			writeu16(b, c + 6, z)
			writeu8(b, c + 8, z // 65536)
			return nil
		end
	end
	local put = PUT[op]
	local x, y = v.X, v.Y
	return put(comp, b, c, x) or put(comp, b, c + size, y) or put(comp, b, c + 2 * size, v.Z)
end
local function headerOnly(): number? -- validated by headerOf
	return nil
end
PUT[Ops.BOOLH], PUT[Ops.ENUMH] = headerOnly, headerOnly
PUT[Ops.ENUM8] = function(p: any, b: buffer, c: number, v: any): number?
	local index = p.Index[v]
	if index == nil then
		return FAIL
	end
	writeu8(b, c, index)
	return nil
end
PUT[Ops.ENUM16] = function(p: any, b: buffer, c: number, v: any): number?
	local index = p.Index[v]
	if index == nil then
		return FAIL
	end
	writeu16(b, c, index)
	return nil
end
PUT[Ops.LIT1] = function(p: any, _b: buffer, _c: number, v: any): number?
	return if v ~= p.Values[1] then FAIL else nil
end
PUT[Ops.NONE] = function(_p: any, _b: buffer, _c: number, v: any): number?
	return if v ~= nil then FAIL else nil
end

return PUT
