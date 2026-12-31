--!optimize 2
--!strict
-- The native versions of ChaCha8, ChaCha12, ChaCha20 and HChaCha normalise each sum to
-- u32. The output must match ChaChaLazy byte for byte.

local ChaCha = {}

local C0, C1, C2, C3 = 0x61707865, 0x3320646E, 0x79622D32, 0x6B206574

-- No operation here yields, so the VM can share scratch space for a partial final
-- block.
local tail = buffer.create(64)

local readu32, writeu32, readu8, writeu8 = buffer.readu32, buffer.writeu32, buffer.readu8, buffer.writeu8
local bxor, lrot, bor = bit32.bxor, bit32.lrotate, bit32.bor

--- Supports in-place XOR. With nil src, write exactly 32 or 64 bytes of keystream from
--- block zero.
@native
function ChaCha.Xor(
	key: buffer,
	keyOff: number,
	counter: number,
	n0: number,
	n1: number,
	n2: number,
	src: buffer?,
	srcOff: number,
	dst: buffer,
	dstOff: number,
	len: number,
	rounds: number
): ()
	local k0, k1, k2, k3 =
		readu32(key, keyOff), readu32(key, keyOff + 4), readu32(key, keyOff + 8), readu32(key, keyOff + 12)
	local k4, k5, k6, k7 =
		readu32(key, keyOff + 16), readu32(key, keyOff + 20), readu32(key, keyOff + 24), readu32(key, keyOff + 28)
	local pos = 0
	while pos < len do
		local x0, x1, x2, x3 = C0, C1, C2, C3
		local x4, x5, x6, x7 = k0, k1, k2, k3
		local x8, x9, x10, x11 = k4, k5, k6, k7
		local x12, x13, x14, x15 = counter, n0, n1, n2
		for _ = 1, rounds, 2 do
			x0 = bor(x0 + x4, 0)
			x12 = lrot(bxor(x12, x0), 16)
			x8 = bor(x8 + x12, 0)
			x4 = lrot(bxor(x4, x8), 12)
			x0 = bor(x0 + x4, 0)
			x12 = lrot(bxor(x12, x0), 8)
			x8 = bor(x8 + x12, 0)
			x4 = lrot(bxor(x4, x8), 7)

			x1 = bor(x1 + x5, 0)
			x13 = lrot(bxor(x13, x1), 16)
			x9 = bor(x9 + x13, 0)
			x5 = lrot(bxor(x5, x9), 12)
			x1 = bor(x1 + x5, 0)
			x13 = lrot(bxor(x13, x1), 8)
			x9 = bor(x9 + x13, 0)
			x5 = lrot(bxor(x5, x9), 7)

			x2 = bor(x2 + x6, 0)
			x14 = lrot(bxor(x14, x2), 16)
			x10 = bor(x10 + x14, 0)
			x6 = lrot(bxor(x6, x10), 12)
			x2 = bor(x2 + x6, 0)
			x14 = lrot(bxor(x14, x2), 8)
			x10 = bor(x10 + x14, 0)
			x6 = lrot(bxor(x6, x10), 7)

			x3 = bor(x3 + x7, 0)
			x15 = lrot(bxor(x15, x3), 16)
			x11 = bor(x11 + x15, 0)
			x7 = lrot(bxor(x7, x11), 12)
			x3 = bor(x3 + x7, 0)
			x15 = lrot(bxor(x15, x3), 8)
			x11 = bor(x11 + x15, 0)
			x7 = lrot(bxor(x7, x11), 7)

			x0 = bor(x0 + x5, 0)
			x15 = lrot(bxor(x15, x0), 16)
			x10 = bor(x10 + x15, 0)
			x5 = lrot(bxor(x5, x10), 12)
			x0 = bor(x0 + x5, 0)
			x15 = lrot(bxor(x15, x0), 8)
			x10 = bor(x10 + x15, 0)
			x5 = lrot(bxor(x5, x10), 7)

			x1 = bor(x1 + x6, 0)
			x12 = lrot(bxor(x12, x1), 16)
			x11 = bor(x11 + x12, 0)
			x6 = lrot(bxor(x6, x11), 12)
			x1 = bor(x1 + x6, 0)
			x12 = lrot(bxor(x12, x1), 8)
			x11 = bor(x11 + x12, 0)
			x6 = lrot(bxor(x6, x11), 7)

			x2 = bor(x2 + x7, 0)
			x13 = lrot(bxor(x13, x2), 16)
			x8 = bor(x8 + x13, 0)
			x7 = lrot(bxor(x7, x8), 12)
			x2 = bor(x2 + x7, 0)
			x13 = lrot(bxor(x13, x2), 8)
			x8 = bor(x8 + x13, 0)
			x7 = lrot(bxor(x7, x8), 7)

			x3 = bor(x3 + x4, 0)
			x14 = lrot(bxor(x14, x3), 16)
			x9 = bor(x9 + x14, 0)
			x4 = lrot(bxor(x4, x9), 12)
			x3 = bor(x3 + x4, 0)
			x14 = lrot(bxor(x14, x3), 8)
			x9 = bor(x9 + x14, 0)
			x4 = lrot(bxor(x4, x9), 7)
		end
		if src == nil then
			writeu32(dst, dstOff, bor(x0 + C0, 0))
			writeu32(dst, dstOff + 4, bor(x1 + C1, 0))
			writeu32(dst, dstOff + 8, bor(x2 + C2, 0))
			writeu32(dst, dstOff + 12, bor(x3 + C3, 0))
			writeu32(dst, dstOff + 16, bor(x4 + k0, 0))
			writeu32(dst, dstOff + 20, bor(x5 + k1, 0))
			writeu32(dst, dstOff + 24, bor(x6 + k2, 0))
			writeu32(dst, dstOff + 28, bor(x7 + k3, 0))
			if len > 32 then
				writeu32(dst, dstOff + 32, bor(x8 + k4, 0))
				writeu32(dst, dstOff + 36, bor(x9 + k5, 0))
				writeu32(dst, dstOff + 40, bor(x10 + k6, 0))
				writeu32(dst, dstOff + 44, bor(x11 + k7, 0))
				writeu32(dst, dstOff + 48, bor(x12 + counter, 0))
				writeu32(dst, dstOff + 52, bor(x13 + n0, 0))
				writeu32(dst, dstOff + 56, bor(x14 + n1, 0))
				writeu32(dst, dstOff + 60, bor(x15 + n2, 0))
			end
			return
		end
		local remaining = len - pos
		if remaining >= 64 then
			local s, d = srcOff + pos, dstOff + pos
			writeu32(dst, d, bxor(readu32(src, s), x0 + C0))
			writeu32(dst, d + 4, bxor(readu32(src, s + 4), x1 + C1))
			writeu32(dst, d + 8, bxor(readu32(src, s + 8), x2 + C2))
			writeu32(dst, d + 12, bxor(readu32(src, s + 12), x3 + C3))
			writeu32(dst, d + 16, bxor(readu32(src, s + 16), x4 + k0))
			writeu32(dst, d + 20, bxor(readu32(src, s + 20), x5 + k1))
			writeu32(dst, d + 24, bxor(readu32(src, s + 24), x6 + k2))
			writeu32(dst, d + 28, bxor(readu32(src, s + 28), x7 + k3))
			writeu32(dst, d + 32, bxor(readu32(src, s + 32), x8 + k4))
			writeu32(dst, d + 36, bxor(readu32(src, s + 36), x9 + k5))
			writeu32(dst, d + 40, bxor(readu32(src, s + 40), x10 + k6))
			writeu32(dst, d + 44, bxor(readu32(src, s + 44), x11 + k7))
			writeu32(dst, d + 48, bxor(readu32(src, s + 48), x12 + counter))
			writeu32(dst, d + 52, bxor(readu32(src, s + 52), x13 + n0))
			writeu32(dst, d + 56, bxor(readu32(src, s + 56), x14 + n1))
			writeu32(dst, d + 60, bxor(readu32(src, s + 60), x15 + n2))
		else
			writeu32(tail, 0, bxor(x0 + C0, 0))
			writeu32(tail, 4, bxor(x1 + C1, 0))
			writeu32(tail, 8, bxor(x2 + C2, 0))
			writeu32(tail, 12, bxor(x3 + C3, 0))
			writeu32(tail, 16, bxor(x4 + k0, 0))
			writeu32(tail, 20, bxor(x5 + k1, 0))
			writeu32(tail, 24, bxor(x6 + k2, 0))
			writeu32(tail, 28, bxor(x7 + k3, 0))
			writeu32(tail, 32, bxor(x8 + k4, 0))
			writeu32(tail, 36, bxor(x9 + k5, 0))
			writeu32(tail, 40, bxor(x10 + k6, 0))
			writeu32(tail, 44, bxor(x11 + k7, 0))
			writeu32(tail, 48, bxor(x12 + counter, 0))
			writeu32(tail, 52, bxor(x13 + n0, 0))
			writeu32(tail, 56, bxor(x14 + n1, 0))
			writeu32(tail, 60, bxor(x15 + n2, 0))
			local s, d = srcOff + pos, dstOff + pos
			local words = remaining // 4
			for i = 0, words * 4 - 1, 4 do
				writeu32(dst, d + i, bxor(readu32(src, s + i), readu32(tail, i)))
			end
			for i = words * 4, remaining - 1 do
				writeu8(dst, d + i, bxor(readu8(src, s + i), readu8(tail, i)))
			end
		end
		pos += 64
		-- RFC 8439 specifies a 32-bit counter. Keep the sum in u32 range so a wrap
		-- cannot feed a growing double into the state.
		counter = bor(counter + 1, 0)
	end
end

--- Supplies block zero for the Poly1305 one-time key.
function ChaCha.Block(
	key: buffer,
	keyOff: number,
	counter: number,
	n0: number,
	n1: number,
	n2: number,
	out: buffer,
	outOff: number,
	rounds: number
): ()
	ChaCha.Xor(key, keyOff, counter, n0, n1, n2, nil :: any, 0, out, outOff, 64, rounds)
end

--- Writes ChaCha8 block zero for the Poly1305 one-time keys in Security/Frame. Three
--- frames with 4-byte tags use words 0..4, 5..9 and 10..14. Two frames with 8-byte tags
--- use words 0..5 and 8..13. Neither reads word 15, so skip that write.
@native
function ChaCha.Otk8(key: buffer, n0: number, n1: number, n2: number, dst: buffer): ()
	local k0, k1, k2, k3 = readu32(key, 0), readu32(key, 4), readu32(key, 8), readu32(key, 12)
	local k4, k5, k6, k7 = readu32(key, 16), readu32(key, 20), readu32(key, 24), readu32(key, 28)
	local x0, x1, x2, x3 = C0, C1, C2, C3
	local x4, x5, x6, x7 = k0, k1, k2, k3
	local x8, x9, x10, x11 = k4, k5, k6, k7
	local x12, x13, x14, x15 = 0, n0, n1, n2
	for _ = 1, 4 do
		x0 = bor(x0 + x4, 0)
		x12 = lrot(bxor(x12, x0), 16)
		x8 = bor(x8 + x12, 0)
		x4 = lrot(bxor(x4, x8), 12)
		x0 = bor(x0 + x4, 0)
		x12 = lrot(bxor(x12, x0), 8)
		x8 = bor(x8 + x12, 0)
		x4 = lrot(bxor(x4, x8), 7)

		x1 = bor(x1 + x5, 0)
		x13 = lrot(bxor(x13, x1), 16)
		x9 = bor(x9 + x13, 0)
		x5 = lrot(bxor(x5, x9), 12)
		x1 = bor(x1 + x5, 0)
		x13 = lrot(bxor(x13, x1), 8)
		x9 = bor(x9 + x13, 0)
		x5 = lrot(bxor(x5, x9), 7)

		x2 = bor(x2 + x6, 0)
		x14 = lrot(bxor(x14, x2), 16)
		x10 = bor(x10 + x14, 0)
		x6 = lrot(bxor(x6, x10), 12)
		x2 = bor(x2 + x6, 0)
		x14 = lrot(bxor(x14, x2), 8)
		x10 = bor(x10 + x14, 0)
		x6 = lrot(bxor(x6, x10), 7)

		x3 = bor(x3 + x7, 0)
		x15 = lrot(bxor(x15, x3), 16)
		x11 = bor(x11 + x15, 0)
		x7 = lrot(bxor(x7, x11), 12)
		x3 = bor(x3 + x7, 0)
		x15 = lrot(bxor(x15, x3), 8)
		x11 = bor(x11 + x15, 0)
		x7 = lrot(bxor(x7, x11), 7)

		x0 = bor(x0 + x5, 0)
		x15 = lrot(bxor(x15, x0), 16)
		x10 = bor(x10 + x15, 0)
		x5 = lrot(bxor(x5, x10), 12)
		x0 = bor(x0 + x5, 0)
		x15 = lrot(bxor(x15, x0), 8)
		x10 = bor(x10 + x15, 0)
		x5 = lrot(bxor(x5, x10), 7)

		x1 = bor(x1 + x6, 0)
		x12 = lrot(bxor(x12, x1), 16)
		x11 = bor(x11 + x12, 0)
		x6 = lrot(bxor(x6, x11), 12)
		x1 = bor(x1 + x6, 0)
		x12 = lrot(bxor(x12, x1), 8)
		x11 = bor(x11 + x12, 0)
		x6 = lrot(bxor(x6, x11), 7)

		x2 = bor(x2 + x7, 0)
		x13 = lrot(bxor(x13, x2), 16)
		x8 = bor(x8 + x13, 0)
		x7 = lrot(bxor(x7, x8), 12)
		x2 = bor(x2 + x7, 0)
		x13 = lrot(bxor(x13, x2), 8)
		x8 = bor(x8 + x13, 0)
		x7 = lrot(bxor(x7, x8), 7)

		x3 = bor(x3 + x4, 0)
		x14 = lrot(bxor(x14, x3), 16)
		x9 = bor(x9 + x14, 0)
		x4 = lrot(bxor(x4, x9), 12)
		x3 = bor(x3 + x4, 0)
		x14 = lrot(bxor(x14, x3), 8)
		x9 = bor(x9 + x14, 0)
		x4 = lrot(bxor(x4, x9), 7)
	end
	writeu32(dst, 0, bor(x0 + C0, 0))
	writeu32(dst, 4, bor(x1 + C1, 0))
	writeu32(dst, 8, bor(x2 + C2, 0))
	writeu32(dst, 12, bor(x3 + C3, 0))
	writeu32(dst, 16, bor(x4 + k0, 0))
	writeu32(dst, 20, bor(x5 + k1, 0))
	writeu32(dst, 24, bor(x6 + k2, 0))
	writeu32(dst, 28, bor(x7 + k3, 0))
	writeu32(dst, 32, bor(x8 + k4, 0))
	writeu32(dst, 36, bor(x9 + k5, 0))
	writeu32(dst, 40, bor(x10 + k6, 0))
	writeu32(dst, 44, bor(x11 + k7, 0))
	writeu32(dst, 48, x12)
	writeu32(dst, 52, bor(x13 + n0, 0))
	writeu32(dst, 56, bor(x14 + n1, 0))
end

--- Writes words 0..3 and 12..15 without feed-forward.
function ChaCha.HChaCha(
	key: buffer,
	keyOff: number,
	nonce16: buffer,
	nonceOff: number,
	out: buffer,
	outOff: number,
	rounds: number
): ()
	local x0, x1, x2, x3 = C0, C1, C2, C3
	local x4, x5, x6, x7 =
		readu32(key, keyOff), readu32(key, keyOff + 4), readu32(key, keyOff + 8), readu32(key, keyOff + 12)
	local x8, x9, x10, x11 =
		readu32(key, keyOff + 16), readu32(key, keyOff + 20), readu32(key, keyOff + 24), readu32(key, keyOff + 28)
	local x12, x13, x14, x15 =
		readu32(nonce16, nonceOff),
		readu32(nonce16, nonceOff + 4),
		readu32(nonce16, nonceOff + 8),
		readu32(nonce16, nonceOff + 12)
	for _ = 1, rounds, 2 do
		x0 = bor(x0 + x4, 0)
		x12 = lrot(bxor(x12, x0), 16)
		x8 = bor(x8 + x12, 0)
		x4 = lrot(bxor(x4, x8), 12)
		x0 = bor(x0 + x4, 0)
		x12 = lrot(bxor(x12, x0), 8)
		x8 = bor(x8 + x12, 0)
		x4 = lrot(bxor(x4, x8), 7)

		x1 = bor(x1 + x5, 0)
		x13 = lrot(bxor(x13, x1), 16)
		x9 = bor(x9 + x13, 0)
		x5 = lrot(bxor(x5, x9), 12)
		x1 = bor(x1 + x5, 0)
		x13 = lrot(bxor(x13, x1), 8)
		x9 = bor(x9 + x13, 0)
		x5 = lrot(bxor(x5, x9), 7)

		x2 = bor(x2 + x6, 0)
		x14 = lrot(bxor(x14, x2), 16)
		x10 = bor(x10 + x14, 0)
		x6 = lrot(bxor(x6, x10), 12)
		x2 = bor(x2 + x6, 0)
		x14 = lrot(bxor(x14, x2), 8)
		x10 = bor(x10 + x14, 0)
		x6 = lrot(bxor(x6, x10), 7)

		x3 = bor(x3 + x7, 0)
		x15 = lrot(bxor(x15, x3), 16)
		x11 = bor(x11 + x15, 0)
		x7 = lrot(bxor(x7, x11), 12)
		x3 = bor(x3 + x7, 0)
		x15 = lrot(bxor(x15, x3), 8)
		x11 = bor(x11 + x15, 0)
		x7 = lrot(bxor(x7, x11), 7)

		x0 = bor(x0 + x5, 0)
		x15 = lrot(bxor(x15, x0), 16)
		x10 = bor(x10 + x15, 0)
		x5 = lrot(bxor(x5, x10), 12)
		x0 = bor(x0 + x5, 0)
		x15 = lrot(bxor(x15, x0), 8)
		x10 = bor(x10 + x15, 0)
		x5 = lrot(bxor(x5, x10), 7)

		x1 = bor(x1 + x6, 0)
		x12 = lrot(bxor(x12, x1), 16)
		x11 = bor(x11 + x12, 0)
		x6 = lrot(bxor(x6, x11), 12)
		x1 = bor(x1 + x6, 0)
		x12 = lrot(bxor(x12, x1), 8)
		x11 = bor(x11 + x12, 0)
		x6 = lrot(bxor(x6, x11), 7)

		x2 = bor(x2 + x7, 0)
		x13 = lrot(bxor(x13, x2), 16)
		x8 = bor(x8 + x13, 0)
		x7 = lrot(bxor(x7, x8), 12)
		x2 = bor(x2 + x7, 0)
		x13 = lrot(bxor(x13, x2), 8)
		x8 = bor(x8 + x13, 0)
		x7 = lrot(bxor(x7, x8), 7)

		x3 = bor(x3 + x4, 0)
		x14 = lrot(bxor(x14, x3), 16)
		x9 = bor(x9 + x14, 0)
		x4 = lrot(bxor(x4, x9), 12)
		x3 = bor(x3 + x4, 0)
		x14 = lrot(bxor(x14, x3), 8)
		x9 = bor(x9 + x14, 0)
		x4 = lrot(bxor(x4, x9), 7)
	end
	writeu32(out, outOff, bxor(x0, 0))
	writeu32(out, outOff + 4, bxor(x1, 0))
	writeu32(out, outOff + 8, bxor(x2, 0))
	writeu32(out, outOff + 12, bxor(x3, 0))
	writeu32(out, outOff + 16, x12)
	writeu32(out, outOff + 20, x13)
	writeu32(out, outOff + 24, x14)
	writeu32(out, outOff + 28, x15)
end

--- Runs the same work as the other probe so timing can distinguish native execution
--- from interpretation.
@native
function ChaCha.Probe(iterations: number): number
	local a, b, c, d = C0, C1, C2, C3
	for i = 1, iterations do
		a = bor(a + b, 0)
		d = lrot(bxor(d, a), 16)
		c = bor(c + d + i, 0)
		b = lrot(bxor(b, c), 12)
		a = bor(a + b, 0)
		d = lrot(bxor(d, a), 8)
		c = bor(c + d, 0)
		b = lrot(bxor(b, c), 7)
	end
	return bxor(a, b, c, d)
end

return ChaCha
