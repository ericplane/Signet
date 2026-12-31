--!optimize 2
--!strict
-- The interpreter can defer u32 normalisation in BLAKE2s because intermediate values
-- stay below 2^39.

local Blake2s = {}

local readu32, writeu32 = buffer.readu32, buffer.writeu32
local bxor, lrot = bit32.bxor, bit32.lrotate

local IV0, IV1, IV2, IV3 = 0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A
local IV4, IV5, IV6, IV7 = 0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19

-- The prefix holds 32 bytes of chaining state, a 64-byte padded key block, the key
-- length and the digest size. An empty message needs the key block for finalisation.
local PREFIX_BYTES = 98

-- No operation here yields, so the VM can share these scratch buffers.
local block = buffer.create(64)
local state = buffer.create(32)

-- The byte counter includes this block.
local function compress(h: buffer, src: buffer, off: number, t: number, last: boolean): ()
	local m0, m1, m2, m3 = readu32(src, off), readu32(src, off + 4), readu32(src, off + 8), readu32(src, off + 12)
	local m4, m5, m6, m7 =
		readu32(src, off + 16), readu32(src, off + 20), readu32(src, off + 24), readu32(src, off + 28)
	local m8, m9, m10, m11 =
		readu32(src, off + 32), readu32(src, off + 36), readu32(src, off + 40), readu32(src, off + 44)
	local m12, m13, m14, m15 =
		readu32(src, off + 48), readu32(src, off + 52), readu32(src, off + 56), readu32(src, off + 60)
	local h0, h1, h2, h3 = readu32(h, 0), readu32(h, 4), readu32(h, 8), readu32(h, 12)
	local h4, h5, h6, h7 = readu32(h, 16), readu32(h, 20), readu32(h, 24), readu32(h, 28)
	local v0, v1, v2, v3, v4, v5, v6, v7 = h0, h1, h2, h3, h4, h5, h6, h7
	local v8, v9, v10, v11 = IV0, IV1, IV2, IV3
	local v12, v13 = bxor(IV4, t % 4294967296), bxor(IV5, t // 4294967296)
	local v14 = if last then bxor(IV6, 0xFFFFFFFF) else IV6
	local v15 = IV7
	v0 += v4 + m0
	v12 = lrot(bxor(v12, v0), 16)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 20)
	v0 += v4 + m1
	v12 = lrot(bxor(v12, v0), 24)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 25)
	v1 += v5 + m2
	v13 = lrot(bxor(v13, v1), 16)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 20)
	v1 += v5 + m3
	v13 = lrot(bxor(v13, v1), 24)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 25)
	v2 += v6 + m4
	v14 = lrot(bxor(v14, v2), 16)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 20)
	v2 += v6 + m5
	v14 = lrot(bxor(v14, v2), 24)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 25)
	v3 += v7 + m6
	v15 = lrot(bxor(v15, v3), 16)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 20)
	v3 += v7 + m7
	v15 = lrot(bxor(v15, v3), 24)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 25)
	v0 += v5 + m8
	v15 = lrot(bxor(v15, v0), 16)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 20)
	v0 += v5 + m9
	v15 = lrot(bxor(v15, v0), 24)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 25)
	v1 += v6 + m10
	v12 = lrot(bxor(v12, v1), 16)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 20)
	v1 += v6 + m11
	v12 = lrot(bxor(v12, v1), 24)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 25)
	v2 += v7 + m12
	v13 = lrot(bxor(v13, v2), 16)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 20)
	v2 += v7 + m13
	v13 = lrot(bxor(v13, v2), 24)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 25)
	v3 += v4 + m14
	v14 = lrot(bxor(v14, v3), 16)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 20)
	v3 += v4 + m15
	v14 = lrot(bxor(v14, v3), 24)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 25)
	v0 += v4 + m14
	v12 = lrot(bxor(v12, v0), 16)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 20)
	v0 += v4 + m10
	v12 = lrot(bxor(v12, v0), 24)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 25)
	v1 += v5 + m4
	v13 = lrot(bxor(v13, v1), 16)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 20)
	v1 += v5 + m8
	v13 = lrot(bxor(v13, v1), 24)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 25)
	v2 += v6 + m9
	v14 = lrot(bxor(v14, v2), 16)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 20)
	v2 += v6 + m15
	v14 = lrot(bxor(v14, v2), 24)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 25)
	v3 += v7 + m13
	v15 = lrot(bxor(v15, v3), 16)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 20)
	v3 += v7 + m6
	v15 = lrot(bxor(v15, v3), 24)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 25)
	v0 += v5 + m1
	v15 = lrot(bxor(v15, v0), 16)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 20)
	v0 += v5 + m12
	v15 = lrot(bxor(v15, v0), 24)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 25)
	v1 += v6 + m0
	v12 = lrot(bxor(v12, v1), 16)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 20)
	v1 += v6 + m2
	v12 = lrot(bxor(v12, v1), 24)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 25)
	v2 += v7 + m11
	v13 = lrot(bxor(v13, v2), 16)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 20)
	v2 += v7 + m7
	v13 = lrot(bxor(v13, v2), 24)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 25)
	v3 += v4 + m5
	v14 = lrot(bxor(v14, v3), 16)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 20)
	v3 += v4 + m3
	v14 = lrot(bxor(v14, v3), 24)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 25)
	v0 += v4 + m11
	v12 = lrot(bxor(v12, v0), 16)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 20)
	v0 += v4 + m8
	v12 = lrot(bxor(v12, v0), 24)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 25)
	v1 += v5 + m12
	v13 = lrot(bxor(v13, v1), 16)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 20)
	v1 += v5 + m0
	v13 = lrot(bxor(v13, v1), 24)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 25)
	v2 += v6 + m5
	v14 = lrot(bxor(v14, v2), 16)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 20)
	v2 += v6 + m2
	v14 = lrot(bxor(v14, v2), 24)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 25)
	v3 += v7 + m15
	v15 = lrot(bxor(v15, v3), 16)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 20)
	v3 += v7 + m13
	v15 = lrot(bxor(v15, v3), 24)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 25)
	v0 += v5 + m10
	v15 = lrot(bxor(v15, v0), 16)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 20)
	v0 += v5 + m14
	v15 = lrot(bxor(v15, v0), 24)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 25)
	v1 += v6 + m3
	v12 = lrot(bxor(v12, v1), 16)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 20)
	v1 += v6 + m6
	v12 = lrot(bxor(v12, v1), 24)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 25)
	v2 += v7 + m7
	v13 = lrot(bxor(v13, v2), 16)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 20)
	v2 += v7 + m1
	v13 = lrot(bxor(v13, v2), 24)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 25)
	v3 += v4 + m9
	v14 = lrot(bxor(v14, v3), 16)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 20)
	v3 += v4 + m4
	v14 = lrot(bxor(v14, v3), 24)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 25)
	v0 += v4 + m7
	v12 = lrot(bxor(v12, v0), 16)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 20)
	v0 += v4 + m9
	v12 = lrot(bxor(v12, v0), 24)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 25)
	v1 += v5 + m3
	v13 = lrot(bxor(v13, v1), 16)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 20)
	v1 += v5 + m1
	v13 = lrot(bxor(v13, v1), 24)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 25)
	v2 += v6 + m13
	v14 = lrot(bxor(v14, v2), 16)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 20)
	v2 += v6 + m12
	v14 = lrot(bxor(v14, v2), 24)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 25)
	v3 += v7 + m11
	v15 = lrot(bxor(v15, v3), 16)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 20)
	v3 += v7 + m14
	v15 = lrot(bxor(v15, v3), 24)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 25)
	v0 += v5 + m2
	v15 = lrot(bxor(v15, v0), 16)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 20)
	v0 += v5 + m6
	v15 = lrot(bxor(v15, v0), 24)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 25)
	v1 += v6 + m5
	v12 = lrot(bxor(v12, v1), 16)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 20)
	v1 += v6 + m10
	v12 = lrot(bxor(v12, v1), 24)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 25)
	v2 += v7 + m4
	v13 = lrot(bxor(v13, v2), 16)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 20)
	v2 += v7 + m0
	v13 = lrot(bxor(v13, v2), 24)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 25)
	v3 += v4 + m15
	v14 = lrot(bxor(v14, v3), 16)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 20)
	v3 += v4 + m8
	v14 = lrot(bxor(v14, v3), 24)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 25)
	v0 += v4 + m9
	v12 = lrot(bxor(v12, v0), 16)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 20)
	v0 += v4 + m0
	v12 = lrot(bxor(v12, v0), 24)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 25)
	v1 += v5 + m5
	v13 = lrot(bxor(v13, v1), 16)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 20)
	v1 += v5 + m7
	v13 = lrot(bxor(v13, v1), 24)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 25)
	v2 += v6 + m2
	v14 = lrot(bxor(v14, v2), 16)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 20)
	v2 += v6 + m4
	v14 = lrot(bxor(v14, v2), 24)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 25)
	v3 += v7 + m10
	v15 = lrot(bxor(v15, v3), 16)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 20)
	v3 += v7 + m15
	v15 = lrot(bxor(v15, v3), 24)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 25)
	v0 += v5 + m14
	v15 = lrot(bxor(v15, v0), 16)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 20)
	v0 += v5 + m1
	v15 = lrot(bxor(v15, v0), 24)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 25)
	v1 += v6 + m11
	v12 = lrot(bxor(v12, v1), 16)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 20)
	v1 += v6 + m12
	v12 = lrot(bxor(v12, v1), 24)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 25)
	v2 += v7 + m6
	v13 = lrot(bxor(v13, v2), 16)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 20)
	v2 += v7 + m8
	v13 = lrot(bxor(v13, v2), 24)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 25)
	v3 += v4 + m3
	v14 = lrot(bxor(v14, v3), 16)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 20)
	v3 += v4 + m13
	v14 = lrot(bxor(v14, v3), 24)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 25)
	v0 += v4 + m2
	v12 = lrot(bxor(v12, v0), 16)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 20)
	v0 += v4 + m12
	v12 = lrot(bxor(v12, v0), 24)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 25)
	v1 += v5 + m6
	v13 = lrot(bxor(v13, v1), 16)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 20)
	v1 += v5 + m10
	v13 = lrot(bxor(v13, v1), 24)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 25)
	v2 += v6 + m0
	v14 = lrot(bxor(v14, v2), 16)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 20)
	v2 += v6 + m11
	v14 = lrot(bxor(v14, v2), 24)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 25)
	v3 += v7 + m8
	v15 = lrot(bxor(v15, v3), 16)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 20)
	v3 += v7 + m3
	v15 = lrot(bxor(v15, v3), 24)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 25)
	v0 += v5 + m4
	v15 = lrot(bxor(v15, v0), 16)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 20)
	v0 += v5 + m13
	v15 = lrot(bxor(v15, v0), 24)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 25)
	v1 += v6 + m7
	v12 = lrot(bxor(v12, v1), 16)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 20)
	v1 += v6 + m5
	v12 = lrot(bxor(v12, v1), 24)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 25)
	v2 += v7 + m15
	v13 = lrot(bxor(v13, v2), 16)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 20)
	v2 += v7 + m14
	v13 = lrot(bxor(v13, v2), 24)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 25)
	v3 += v4 + m1
	v14 = lrot(bxor(v14, v3), 16)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 20)
	v3 += v4 + m9
	v14 = lrot(bxor(v14, v3), 24)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 25)
	v0 += v4 + m12
	v12 = lrot(bxor(v12, v0), 16)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 20)
	v0 += v4 + m5
	v12 = lrot(bxor(v12, v0), 24)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 25)
	v1 += v5 + m1
	v13 = lrot(bxor(v13, v1), 16)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 20)
	v1 += v5 + m15
	v13 = lrot(bxor(v13, v1), 24)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 25)
	v2 += v6 + m14
	v14 = lrot(bxor(v14, v2), 16)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 20)
	v2 += v6 + m13
	v14 = lrot(bxor(v14, v2), 24)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 25)
	v3 += v7 + m4
	v15 = lrot(bxor(v15, v3), 16)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 20)
	v3 += v7 + m10
	v15 = lrot(bxor(v15, v3), 24)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 25)
	v0 += v5 + m0
	v15 = lrot(bxor(v15, v0), 16)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 20)
	v0 += v5 + m7
	v15 = lrot(bxor(v15, v0), 24)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 25)
	v1 += v6 + m6
	v12 = lrot(bxor(v12, v1), 16)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 20)
	v1 += v6 + m3
	v12 = lrot(bxor(v12, v1), 24)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 25)
	v2 += v7 + m9
	v13 = lrot(bxor(v13, v2), 16)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 20)
	v2 += v7 + m2
	v13 = lrot(bxor(v13, v2), 24)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 25)
	v3 += v4 + m8
	v14 = lrot(bxor(v14, v3), 16)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 20)
	v3 += v4 + m11
	v14 = lrot(bxor(v14, v3), 24)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 25)
	v0 += v4 + m13
	v12 = lrot(bxor(v12, v0), 16)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 20)
	v0 += v4 + m11
	v12 = lrot(bxor(v12, v0), 24)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 25)
	v1 += v5 + m7
	v13 = lrot(bxor(v13, v1), 16)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 20)
	v1 += v5 + m14
	v13 = lrot(bxor(v13, v1), 24)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 25)
	v2 += v6 + m12
	v14 = lrot(bxor(v14, v2), 16)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 20)
	v2 += v6 + m1
	v14 = lrot(bxor(v14, v2), 24)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 25)
	v3 += v7 + m3
	v15 = lrot(bxor(v15, v3), 16)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 20)
	v3 += v7 + m9
	v15 = lrot(bxor(v15, v3), 24)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 25)
	v0 += v5 + m5
	v15 = lrot(bxor(v15, v0), 16)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 20)
	v0 += v5 + m0
	v15 = lrot(bxor(v15, v0), 24)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 25)
	v1 += v6 + m15
	v12 = lrot(bxor(v12, v1), 16)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 20)
	v1 += v6 + m4
	v12 = lrot(bxor(v12, v1), 24)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 25)
	v2 += v7 + m8
	v13 = lrot(bxor(v13, v2), 16)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 20)
	v2 += v7 + m6
	v13 = lrot(bxor(v13, v2), 24)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 25)
	v3 += v4 + m2
	v14 = lrot(bxor(v14, v3), 16)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 20)
	v3 += v4 + m10
	v14 = lrot(bxor(v14, v3), 24)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 25)
	v0 += v4 + m6
	v12 = lrot(bxor(v12, v0), 16)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 20)
	v0 += v4 + m15
	v12 = lrot(bxor(v12, v0), 24)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 25)
	v1 += v5 + m14
	v13 = lrot(bxor(v13, v1), 16)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 20)
	v1 += v5 + m9
	v13 = lrot(bxor(v13, v1), 24)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 25)
	v2 += v6 + m11
	v14 = lrot(bxor(v14, v2), 16)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 20)
	v2 += v6 + m3
	v14 = lrot(bxor(v14, v2), 24)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 25)
	v3 += v7 + m0
	v15 = lrot(bxor(v15, v3), 16)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 20)
	v3 += v7 + m8
	v15 = lrot(bxor(v15, v3), 24)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 25)
	v0 += v5 + m12
	v15 = lrot(bxor(v15, v0), 16)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 20)
	v0 += v5 + m2
	v15 = lrot(bxor(v15, v0), 24)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 25)
	v1 += v6 + m13
	v12 = lrot(bxor(v12, v1), 16)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 20)
	v1 += v6 + m7
	v12 = lrot(bxor(v12, v1), 24)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 25)
	v2 += v7 + m1
	v13 = lrot(bxor(v13, v2), 16)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 20)
	v2 += v7 + m4
	v13 = lrot(bxor(v13, v2), 24)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 25)
	v3 += v4 + m10
	v14 = lrot(bxor(v14, v3), 16)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 20)
	v3 += v4 + m5
	v14 = lrot(bxor(v14, v3), 24)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 25)
	v0 += v4 + m10
	v12 = lrot(bxor(v12, v0), 16)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 20)
	v0 += v4 + m2
	v12 = lrot(bxor(v12, v0), 24)
	v8 += v12
	v4 = lrot(bxor(v4, v8), 25)
	v1 += v5 + m8
	v13 = lrot(bxor(v13, v1), 16)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 20)
	v1 += v5 + m4
	v13 = lrot(bxor(v13, v1), 24)
	v9 += v13
	v5 = lrot(bxor(v5, v9), 25)
	v2 += v6 + m7
	v14 = lrot(bxor(v14, v2), 16)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 20)
	v2 += v6 + m6
	v14 = lrot(bxor(v14, v2), 24)
	v10 += v14
	v6 = lrot(bxor(v6, v10), 25)
	v3 += v7 + m1
	v15 = lrot(bxor(v15, v3), 16)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 20)
	v3 += v7 + m5
	v15 = lrot(bxor(v15, v3), 24)
	v11 += v15
	v7 = lrot(bxor(v7, v11), 25)
	v0 += v5 + m15
	v15 = lrot(bxor(v15, v0), 16)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 20)
	v0 += v5 + m11
	v15 = lrot(bxor(v15, v0), 24)
	v10 += v15
	v5 = lrot(bxor(v5, v10), 25)
	v1 += v6 + m9
	v12 = lrot(bxor(v12, v1), 16)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 20)
	v1 += v6 + m14
	v12 = lrot(bxor(v12, v1), 24)
	v11 += v12
	v6 = lrot(bxor(v6, v11), 25)
	v2 += v7 + m3
	v13 = lrot(bxor(v13, v2), 16)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 20)
	v2 += v7 + m12
	v13 = lrot(bxor(v13, v2), 24)
	v8 += v13
	v7 = lrot(bxor(v7, v8), 25)
	v3 += v4 + m13
	v14 = lrot(bxor(v14, v3), 16)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 20)
	v3 += v4 + m0
	v14 = lrot(bxor(v14, v3), 24)
	v9 += v14
	v4 = lrot(bxor(v4, v9), 25)
	writeu32(h, 0, bxor(h0, v0, v8))
	writeu32(h, 4, bxor(h1, v1, v9))
	writeu32(h, 8, bxor(h2, v2, v10))
	writeu32(h, 12, bxor(h3, v3, v11))
	writeu32(h, 16, bxor(h4, v4, v12))
	writeu32(h, 20, bxor(h5, v5, v13))
	writeu32(h, 24, bxor(h6, v6, v14))
	writeu32(h, 28, bxor(h7, v7, v15))
end

-- Sequential mode sets fanout and depth to 1 after the digest size and key length in
-- the parameter block.
local function init(h: buffer, keyLen: number, outLen: number): ()
	writeu32(h, 0, bxor(IV0, 0x01010000, keyLen * 256, outLen))
	writeu32(h, 4, IV1)
	writeu32(h, 8, IV2)
	writeu32(h, 12, IV3)
	writeu32(h, 16, IV4)
	writeu32(h, 20, IV5)
	writeu32(h, 24, IV6)
	writeu32(h, 28, IV7)
end

local function absorbFinal(h: buffer, t0: number, msg: buffer, off: number, len: number): ()
	local t = t0
	local p = off
	local remaining = len
	while remaining > 64 do
		t += 64
		compress(h, msg, p, t, false)
		p += 64
		remaining -= 64
	end
	buffer.fill(block, 0, 0, 64)
	if remaining > 0 then
		buffer.copy(block, 0, msg, p, remaining)
	end
	compress(h, block, 0, t + remaining, true)
end

local function checkSizes(keyLen: number, outLen: number): ()
	if keyLen < 0 or keyLen > 32 or keyLen // 1 ~= keyLen then
		error("Signet: BLAKE2s key length must be 0..32, got " .. tostring(keyLen), 3)
	end
	if outLen < 1 or outLen > 32 or outLen // 1 ~= outLen then
		error("Signet: BLAKE2s digest size must be 1..32, got " .. tostring(outLen), 3)
	end
end

function Blake2s.Hash(
	key: buffer?,
	keyLen: number,
	msg: buffer,
	off: number,
	len: number,
	outLen: number,
	out: buffer,
	outOff: number
): ()
	checkSizes(keyLen, outLen)
	init(state, keyLen, outLen)
	if keyLen > 0 then
		if key == nil then
			error("Signet: BLAKE2s keyLen > 0 needs a key buffer", 2)
		end
		buffer.fill(block, 0, 0, 64)
		buffer.copy(block, 0, key, 0, keyLen)
		if len == 0 then
			-- RFC 7693 makes the key block the final block for an empty message.
			compress(state, block, 0, 64, true)
		else
			compress(state, block, 0, 64, false)
			absorbFinal(state, 64, msg, off, len)
		end
	else
		absorbFinal(state, 0, msg, off, len)
	end
	buffer.copy(out, outOff, state, 0, outLen)
end

--- Caches the state after the key block for repeated MACs.
function Blake2s.Prefix(key: buffer, keyLen: number, outLen: number): buffer
	checkSizes(keyLen, outLen)
	if keyLen == 0 then
		error("Signet: BLAKE2s.Prefix needs a key (keyLen 1..32)", 2)
	end
	local prefix = buffer.create(PREFIX_BYTES)
	init(prefix, keyLen, outLen)
	buffer.copy(prefix, 32, key, 0, keyLen)
	compress(prefix, prefix, 32, 64, false)
	buffer.writeu8(prefix, 96, keyLen)
	buffer.writeu8(prefix, 97, outLen)
	return prefix
end

--- Truncates the digest to outLen. Prefix fixes the digest size used in the hash.
function Blake2s.MacFromPrefix(
	prefix: buffer,
	msg: buffer,
	off: number,
	len: number,
	outLen: number,
	out: buffer,
	outOff: number
): ()
	local digest = buffer.readu8(prefix, 97)
	if outLen < 1 or outLen > digest then
		error(`Signet: BLAKE2s.MacFromPrefix outLen must be 1..{digest} for this prefix, got {outLen}`, 2)
	end
	if len == 0 then
		init(state, buffer.readu8(prefix, 96), digest)
		compress(state, prefix, 32, 64, true)
	else
		buffer.copy(state, 0, prefix, 0, 32)
		absorbFinal(state, 64, msg, off, len)
	end
	buffer.copy(out, outOff, state, 0, outLen)
end

return Blake2s
