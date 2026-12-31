--!optimize 2
--!strict
-- Encodes finite half-floats, 24-bit floats, wrapped angles and rotations.

local Ops = require(script.Parent.Ops)

local Quant = {}

local floor = math.floor
local frexp = math.frexp
local sqrt = math.sqrt
local abs = math.abs

local TWO_PI = 2 * math.pi
local HALF_SQRT2 = 1 / sqrt(2)
-- Encoders that inline AngleIndex share this scale.
local ANGLE_STEPS = 65536 / TWO_PI
Quant.AngleSteps = ANGLE_STEPS
Quant.TwoPi = TWO_PI

Quant.F24Max = Ops.F24Max

local NEGATIVE_ZERO: { [string]: string } = {
	["\0\128"] = "\0\0",
	["\0\0\128"] = "\0\0\0",
	["\0\0\0\128"] = "\0\0\0\0",
}

--- Rounding can turn distinct map or set keys into the same key. Returns true for a
--- repeated rounded key and raises for duplicate bytes from t.Wrap or t.Custom. The key
--- type determines an Either's header, so the comparison omits it.
function Quant.KeySeen(
	seen: { [string]: boolean },
	b: buffer,
	from: number,
	stop: number,
	plans: any,
	key: any
): boolean
	local bytes = ""
	if plans.Converted then
		bytes = buffer.readstring(b, from, stop - from)
	else
		local plan = plans[type(key)]
		if plan == nil then
			return false
		end
		local width = plan.Width
		bytes = if plan.Parts == 3 then "v" else "n"
		for at = stop - width * plan.Parts, stop - width, width do
			local part = buffer.readstring(b, at, width)
			bytes ..= if plan.Float then NEGATIVE_ZERO[part] or part else part
		end
	end
	if seen[bytes] then
		if plans.Converted then
			error("two keys of a map or set left their t.Wrap or t.Custom as the same bytes", 0)
		end
		return true
	end
	seen[bytes] = true
	return false
end

--- A half has one sign bit, five exponent bits with bias 15 and ten mantissa bits.
--- Subnormals are preserved.

@native
function Quant.F16Bits(x: number): number
	local sign = 0
	if x < 0 or (x == 0 and 1 / x < 0) then
		sign = 0x8000
		x = -x
	end
	if x >= 65504 then -- largest finite half, including clamped values
		return sign + 0x7BFF
	end
	if x < 6.103515625e-05 then -- exact subnormal scaling by 2^-24
		return sign + floor(x * 16777216 + 0.5)
	end
	local m, e = frexp(x) -- x = m * 2^e, m in [0.5, 1)
	local mant = floor((m * 2 - 1) * 1024 + 0.5)
	if mant == 1024 then
		mant = 0
		e += 1
	end
	return sign + (e + 14) * 1024 + mant
end

-- The top byte selects UNIT and BASE by sign, exponent and leading mantissa bits.
-- Multiplying the low bits by UNIT and adding BASE gives the exact value, including
-- subnormals and -0. Infinities and NaNs both read as NaN.
local function floatTables(exponentBits: number, lowest: number): ({ number }, { number })
	local units: { number }, bases: { number } = {}, {}
	local each = 2 ^ (7 - exponentBits) -- top bytes per exponent
	local low = 2 ^ lowest -- one step of the low bits in a subnormal
	for sign = 1, -1, -2 do
		for e = 0, 2 ^ exponentBits - 1 do
			for m = 0, each - 1 do
				local unit = low * 2 ^ math.max(e - 1, 0)
				local top = if e == 0 then m else m + each
				local span = if exponentBits == 5 then 256 else 65536
				local finite = e < 2 ^ exponentBits - 1
				table.insert(units, if finite then sign * unit else 0)
				table.insert(bases, if finite then sign * unit * top * span else 0 / 0)
			end
		end
	end
	return table.freeze(units), table.freeze(bases)
end

local F16_UNIT, F16_BASE = floatTables(5, -24)
local F24_UNIT, F24_BASE = floatTables(6, -47)
Quant.F16Unit, Quant.F16Base = F16_UNIT, F16_BASE
Quant.F24Unit, Quant.F24Base = F24_UNIT, F24_BASE

@native
function Quant.F16Value(h: number): number?
	local top = h // 256 + 1
	local v = (h % 256) * F16_UNIT[top] + F16_BASE[top]
	return if v == v then v else nil
end

-- An f24 has one sign bit, six exponent bits with bias 31 and 17 mantissa bits.
-- Subnormals are multiples of 2^-47.

local F24_MIN_NORMAL = 2 ^ -30
local F24_SUB_SCALE = 2 ^ 47

@native
function Quant.F24Bits(x: number): number
	local sign = 0
	if x < 0 or (x == 0 and 1 / x < 0) then
		sign = 0x800000
		x = -x
	end
	if x >= 4294950912 then
		return sign + 0x7DFFFF -- exponent 62, mantissa all ones
	end
	if x < F24_MIN_NORMAL then
		return sign + floor(x * F24_SUB_SCALE + 0.5)
	end
	local m, e = frexp(x)
	local mant = floor((m * 2 - 1) * 131072 + 0.5)
	if mant == 131072 then
		mant = 0
		e += 1
	end
	return sign + (e + 30) * 131072 + mant
end

@native
function Quant.F24Value(h: number): number?
	local top = h // 65536 + 1
	local v = (h % 65536) * F24_UNIT[top] + F24_BASE[top]
	return if v == v then v else nil
end

Quant.FloatSteps = Ops.FloatSteps

@native
function Quant.FloatIndex(v: number, min: number, step: number): number
	return floor((v - min) / step + 0.5)
end

--- Rounding costs at most half a step, about 4.8e-5 radians, when the remainder is
--- exact. Very large angles can lose more precision in the remainder itself.

@native
function Quant.AngleIndex(v: number): number
	return floor((v % TWO_PI) * ANGLE_STEPS + 0.5) % 65536
end

-- Wire tags enumerate right axes in the order +X, -X, +Y, -Y, +Z, -Z, then
-- perpendicular up axes in that order. Their cross product gives column three. Each
-- matrix is row-major and its tag is its index minus one.
local ORIENTATIONS: { { number } } = {}
local ORIENTATION_BY_KEY: { [number]: number } = {}
do
	local axes = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }
	for _, x in axes do
		for _, y in axes do
			local dot = x[1] * y[1] + x[2] * y[2] + x[3] * y[3]
			if dot == 0 then
				local z = {
					x[2] * y[3] - x[3] * y[2],
					x[3] * y[1] - x[1] * y[3],
					x[1] * y[2] - x[2] * y[1],
				}
				local m = { x[1], y[1], z[1], x[2], y[2], z[2], x[3], y[3], z[3] }
				table.insert(ORIENTATIONS, m)
				local key = 0
				for i = 9, 1, -1 do
					key = key * 3 + (m[i] + 1)
				end
				ORIENTATION_BY_KEY[key] = #ORIENTATIONS - 1
			end
		end
	end
	table.freeze(ORIENTATIONS)
end
Quant.Orientations = ORIENTATIONS

local SNAP = 1e-4

--- Returns a tag from 0 to 23 for an axis-aligned rotation, or nil otherwise. Each
--- entry must lie within 1e-4 of -1, 0 or 1.
@native
function Quant.AlignedTagM(
	r00: number,
	r01: number,
	r02: number,
	r10: number,
	r11: number,
	r12: number,
	r20: number,
	r21: number,
	r22: number
): number?
	local s8 = floor(r22 + 0.5)
	if not (abs(r22 - s8) <= SNAP) or s8 < -1 or s8 > 1 then
		return nil
	end
	local s7 = floor(r21 + 0.5)
	if not (abs(r21 - s7) <= SNAP) or s7 < -1 or s7 > 1 then
		return nil
	end
	local s6 = floor(r20 + 0.5)
	if not (abs(r20 - s6) <= SNAP) or s6 < -1 or s6 > 1 then
		return nil
	end
	local s5 = floor(r12 + 0.5)
	if not (abs(r12 - s5) <= SNAP) or s5 < -1 or s5 > 1 then
		return nil
	end
	local s4 = floor(r11 + 0.5)
	if not (abs(r11 - s4) <= SNAP) or s4 < -1 or s4 > 1 then
		return nil
	end
	local s3 = floor(r10 + 0.5)
	if not (abs(r10 - s3) <= SNAP) or s3 < -1 or s3 > 1 then
		return nil
	end
	local s2 = floor(r02 + 0.5)
	if not (abs(r02 - s2) <= SNAP) or s2 < -1 or s2 > 1 then
		return nil
	end
	local s1 = floor(r01 + 0.5)
	if not (abs(r01 - s1) <= SNAP) or s1 < -1 or s1 > 1 then
		return nil
	end
	local s0 = floor(r00 + 0.5)
	if not (abs(r00 - s0) <= SNAP) or s0 < -1 or s0 > 1 then
		return nil
	end
	local key = ((((s8 + 1) * 3 + (s7 + 1)) * 3 + (s6 + 1)) * 3 + (s5 + 1)) * 3 + (s4 + 1)
	key = (((key * 3 + (s3 + 1)) * 3 + (s2 + 1)) * 3 + (s1 + 1)) * 3 + (s0 + 1)
	return ORIENTATION_BY_KEY[key]
end

@native
function Quant.AlignedTag(cf: CFrame): number?
	local _, _, _, r00, r01, r02, r10, r11, r12, r20, r21, r22 = (cf :: any):GetComponents()
	return Quant.AlignedTagM(r00, r01, r02, r10, r11, r12, r20, r21, r22)
end

-- A twelve-number CFrame keeps its inputs. Check unit lengths, orthogonality and a
-- positive determinant before treating it as a rotation.
local ROTATION_SLACK = 0.1
@native
function Quant.IsRotation(
	r00: number,
	r01: number,
	r02: number,
	r10: number,
	r11: number,
	r12: number,
	r20: number,
	r21: number,
	r22: number
): boolean
	return abs(r00 * r00 + r01 * r01 + r02 * r02 - 1) <= ROTATION_SLACK
		and abs(r10 * r10 + r11 * r11 + r12 * r12 - 1) <= ROTATION_SLACK
		and abs(r20 * r20 + r21 * r21 + r22 * r22 - 1) <= ROTATION_SLACK
		and abs(r00 * r10 + r01 * r11 + r02 * r12) <= ROTATION_SLACK
		and abs(r00 * r20 + r01 * r21 + r02 * r22) <= ROTATION_SLACK
		and abs(r10 * r20 + r11 * r21 + r12 * r22) <= ROTATION_SLACK
		and r20 * (r01 * r12 - r02 * r11) + r21 * (r02 * r10 - r00 * r12) + r22 * (r00 * r11 - r01 * r10) > 0
end

--- Shepperd's method converts a rotation matrix to a unit quaternion in x, y, z, w
--- order.
@native
function Quant.MatrixToQuat(
	m00: number,
	m01: number,
	m02: number,
	m10: number,
	m11: number,
	m12: number,
	m20: number,
	m21: number,
	m22: number
): (number, number, number, number)
	local x, y, z, w
	local trace = m00 + m11 + m22
	if trace > 0 then
		local s = sqrt(trace + 1) * 2
		w = 0.25 * s
		x = (m21 - m12) / s
		y = (m02 - m20) / s
		z = (m10 - m01) / s
	elseif m00 > m11 and m00 > m22 then
		local s = sqrt(1 + m00 - m11 - m22) * 2
		w = (m21 - m12) / s
		x = 0.25 * s
		y = (m01 + m10) / s
		z = (m02 + m20) / s
	elseif m11 > m22 then
		local s = sqrt(1 + m11 - m00 - m22) * 2
		w = (m02 - m20) / s
		x = (m01 + m10) / s
		y = 0.25 * s
		z = (m12 + m21) / s
	else
		local s = sqrt(1 + m22 - m00 - m11) * 2
		w = (m10 - m01) / s
		x = (m02 + m20) / s
		y = (m12 + m21) / s
		z = 0.25 * s
	end
	local len = sqrt(x * x + y * y + z * z + w * w)
	return x / len, y / len, z / len, w / len
end

--- Make the largest component positive and omit it. Quantize the rest over [-1/sqrt(2),
--- 1/sqrt(2)]. Returns the omitted index from 0 to 3 followed by qa, qb and qc. Refuse
--- a non-finite rotation before the call.
@native
function Quant.QuatEncodeM(
	r00: number,
	r01: number,
	r02: number,
	r10: number,
	r11: number,
	r12: number,
	r20: number,
	r21: number,
	r22: number,
	bits: number
): (number, number, number, number)
	local q1, q2, q3, q4 = Quant.MatrixToQuat(r00, r01, r02, r10, r11, r12, r20, r21, r22)
	local a1, a2, a3, a4 = abs(q1), abs(q2), abs(q3), abs(q4)
	local index, big, u, v, w
	if a1 >= a2 and a1 >= a3 and a1 >= a4 then
		index, big, u, v, w = 0, q1, q2, q3, q4
	elseif a2 >= a3 and a2 >= a4 then
		index, big, u, v, w = 1, q2, q1, q3, q4
	elseif a3 >= a4 then
		index, big, u, v, w = 2, q3, q1, q2, q4
	else
		index, big, u, v, w = 3, q4, q1, q2, q3
	end
	local flip = if big < 0 then -1 else 1
	local top = 2 ^ bits - 1
	local span = 2 * HALF_SQRT2
	local qa = floor((u * flip + HALF_SQRT2) / span * top + 0.5)
	local qb = floor((v * flip + HALF_SQRT2) / span * top + 0.5)
	local qc = floor((w * flip + HALF_SQRT2) / span * top + 0.5)
	qa = if qa < 0 then 0 elseif qa > top then top else qa
	qb = if qb < 0 then 0 elseif qb > top then top else qb
	qc = if qc < 0 then 0 elseif qc > top then top else qc
	return index, qa, qb, qc
end

@native
function Quant.QuatEncode(cf: CFrame, bits: number): (number, number, number, number)
	local _, _, _, r00, r01, r02, r10, r11, r12, r20, r21, r22 = (cf :: any):GetComponents()
	return Quant.QuatEncodeM(r00, r01, r02, r10, r11, r12, r20, r21, r22, bits)
end

--- Reject squared lengths above 1 + 1e-3. Otherwise rebuild and normalise the
--- quaternion in x, y, z, w order.
@native
function Quant.QuatComponents(
	index: number,
	a: number,
	b: number,
	c: number,
	bits: number
): (number?, number, number, number)
	local top = 2 ^ bits - 1
	local scale = 2 * HALF_SQRT2 / top
	local va = a * scale - HALF_SQRT2
	local vb = b * scale - HALF_SQRT2
	local vc = c * scale - HALF_SQRT2
	local sum = va * va + vb * vb + vc * vc
	if sum > 1.001 then
		return nil, 0, 0, 0
	end
	local d = sqrt(math.max(0, 1 - sum))
	local x, y, z, w
	if index == 0 then
		x, y, z, w = d, va, vb, vc
	elseif index == 1 then
		x, y, z, w = va, d, vb, vc
	elseif index == 2 then
		x, y, z, w = va, vb, d, vc
	else
		x, y, z, w = va, vb, vc, d
	end
	local len = sqrt(x * x + y * y + z * z + w * w)
	return x / len, y / len, z / len, w / len
end

-- A timestamp stores milliseconds modulo 2^24. The nearest time to arrival is within
-- about 2.3 hours.

local TS_MOD = 16777216
local TS_HALF = 8388608

@native
function Quant.TimestampEncode(serverTime: number): number
	return floor(serverTime * 1000 + 0.5) % TS_MOD
end

--- Clamp client timestamps to [arrival - maxRewind, arrival + future]. A nil maxRewind
--- disables clamping for server timestamps.
@native
function Quant.TimestampDecode(low24: number, arrival: number, maxRewind: number?, future: number?): number
	local a = floor(arrival * 1000 + 0.5)
	local d = (low24 - a) % TS_MOD
	if d >= TS_HALF then
		d -= TS_MOD
	end
	local v = (a + d) / 1000
	if maxRewind ~= nil then
		local lo = arrival - maxRewind
		local hi = arrival + (future :: number)
		if v < lo then
			v = lo
		elseif v > hi then
			v = hi
		end
	end
	return v
end

return Quant
