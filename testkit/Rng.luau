--!strict
-- A 32-bit seed replays a simulation with the same xoshiro128** stream as the protocol
-- prototype.

local bxor, lrot, lshift, rshift = bit32.bxor, bit32.lrotate, bit32.lshift, bit32.rshift

export type Rng = { A: number, B: number, C: number, D: number }

local Rng = {}

local function splitmix(x: number): (number, number)
	x = (x + 0x9E3779B9) % 4294967296
	local z = x
	z = bxor(z, rshift(z, 16)) * 0x85EBCA6B % 4294967296
	z = bxor(z, rshift(z, 13)) * 0xC2B2AE35 % 4294967296
	z = bxor(z, rshift(z, 16))
	return x, z
end

-- Creates a deterministic stream from a seed reduced modulo 2^32.
function Rng.New(seed: number): Rng
	if type(seed) ~= "number" or seed ~= seed or seed == math.huge or seed == -math.huge then
		error(`SignetTest: Rng.New: seed must be a finite number, got {tostring(seed)}`, 2)
	end
	local s = math.floor(seed) % 4294967296
	local a, b, c, d
	s, a = splitmix(s)
	s, b = splitmix(s)
	s, c = splitmix(s)
	s, d = splitmix(s)
	-- The all-zero xoshiro state is a fixed point.
	if a == 0 and b == 0 and c == 0 and d == 0 then
		a = 1
	end
	return { A = a, B = b, C = c, D = d }
end

-- Returns the next unsigned 32-bit integer.
function Rng.U32(r: Rng): number
	local a, b, c, d = r.A, r.B, r.C, r.D
	local result = lrot(b * 5 % 4294967296, 7) * 9 % 4294967296
	local t = lshift(b, 9)
	c = bxor(c, a)
	d = bxor(d, b)
	b = bxor(b, c)
	a = bxor(a, d)
	c = bxor(c, t)
	d = lrot(d, 11)
	r.A, r.B, r.C, r.D = a, b, c, d
	return result
end

-- Returns a sample in [0, 1).
function Rng.Float(r: Rng): number
	return Rng.U32(r) / 4294967296
end

-- Returns an integer between the inclusive bounds.
function Rng.Int(r: Rng, lo: number, hi: number): number
	return lo + Rng.U32(r) % (hi - lo + 1)
end

-- Returns the next n bytes from the stream.
function Rng.Bytes(r: Rng, n: number): buffer
	local b = buffer.create(n)
	local i = 0
	while i + 4 <= n do
		buffer.writeu32(b, i, Rng.U32(r))
		i += 4
	end
	while i < n do
		buffer.writeu8(b, i, Rng.U32(r) % 256)
		i += 1
	end
	return b
end

return Rng
