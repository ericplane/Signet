--!optimize 1
--!strict
-- Draws from the runtime DRBG when crypto is active. Mode Off uses a per-runtime
-- xoshiro128** stream for nonsecret values.

local CryptoLink = require(script.Parent.CryptoLink)

local bxor, lrot, lshift, rshift = bit32.bxor, bit32.lrotate, bit32.lshift, bit32.rshift
local TWO32 = 4294967296

type Stream = { A: number, B: number, C: number, D: number }

local Nonce = {}

-- Splitting the factors into 16-bit halves keeps every partial product below 2^53. The
-- product modulo 2^32 is exact.
local function mul32(a: number, b: number): number
	return ((a // 65536 * b % 65536) * 65536 + a % 65536 * b) % TWO32
end

-- The splitmix32 finaliser maps 32-bit words one to one.
local function mix(z: number): number
	z = mul32(bxor(z, rshift(z, 16)), 0x85EBCA6B)
	z = mul32(bxor(z, rshift(z, 13)), 0xC2B2AE35)
	return bxor(z, rshift(z, 16))
end

local function nextU32(s: Stream): number
	local a, b, c, d = s.A, s.B, s.C, s.D
	local result = lrot(b * 5 % TWO32, 7) * 9 % TWO32
	local t = lshift(b, 9)
	c = bxor(c, a)
	d = bxor(d, b)
	b = bxor(b, c)
	a = bxor(a, d)
	c = bxor(c, t)
	d = lrot(d, 11)
	s.A, s.B, s.C, s.D = a, b, c, d
	return result
end

--- Fold every seed word into the four state words so every byte contributes. Pad the
--- final word with zeros.
function Nonce.New(seed: buffer): Stream
	local n = buffer.len(seed)
	local words = { 0x9E3779B9, 0x243F6A88, 0xB7E15162, 0x6A09E667 }
	local i = 0
	local k = 0
	while i < n do
		local w = 0
		for j = 0, 3 do
			if i + j < n then
				w += buffer.readu8(seed, i + j) * 256 ^ j
			end
		end
		local slot = k % 4 + 1
		words[slot] = mix((bxor(words[slot], w) + k) % TWO32)
		i += 4
		k += 1
	end
	local s: Stream = { A = mix(words[1]), B = mix(words[2]), C = mix(words[3]), D = mix(words[4]) }
	if s.A == 0 and s.B == 0 and s.C == 0 and s.D == 0 then
		s.A = 1 -- avoid the all-zero fixed point
	end
	for _ = 1, 8 do
		nextU32(s)
	end
	return s
end

function Nonce.StreamBytes(s: Stream, n: number): buffer
	local out = buffer.create(n)
	local i = 0
	while i + 4 <= n do
		buffer.writeu32(out, i, nextU32(s))
		i += 4
	end
	if i < n then
		local w = nextU32(s)
		for j = i, n - 1 do
			buffer.writeu8(out, j, w % 256)
			w = w // 256
		end
	end
	return out
end

local function stream(rt: any): Stream
	local s = rt._Nonce
	if s == nil then
		local seed = rt.Entropy.Seed()
		if type(seed) ~= "buffer" or buffer.len(seed) < 32 then
			-- A short seed risks repeating nonces across runtimes. Apply the same
			-- minimum as the DRBG in Security/Select.Init.
			error(
				`Signet: the entropy seed must be at least 32 bytes, got {if type(seed) == "buffer"
					then buffer.len(seed) .. " bytes"
					else typeof(seed)}`,
				3
			)
		end
		s = Nonce.New(seed)
		rt._Nonce = s
	end
	return s
end

function Nonce.Bytes(rt: any, n: number): buffer
	local crypto = rt.Crypto
	if crypto ~= nil then
		return CryptoLink.Load().Drbg.Bytes(crypto.Drbg, n)
	end
	return Nonce.StreamBytes(stream(rt), n)
end

function Nonce.U32(rt: any): number
	local crypto = rt.Crypto
	if crypto ~= nil then
		return CryptoLink.Load().Drbg.U32(crypto.Drbg)
	end
	return nextU32(stream(rt))
end

return Nonce
