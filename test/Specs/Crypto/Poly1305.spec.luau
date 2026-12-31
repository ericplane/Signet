--!strict
-- RFC 8439 and OpenSSL vectors exercise carry and clamp boundaries
-- across all three variants.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)
local Rfc = require(script.Parent.generated.Rfc)
local OpenSsl = require(script.Parent.generated.OpenSsl)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Poly1305 = require(ReplicatedStorage.Packages.Signet.Security.Poly1305)
local ChaChaLazy = require(ReplicatedStorage.Packages.Signet.Security.ChaChaLazy)

local VARIANTS: { [string]: any } = { Lazy = Poly1305.Lazy, Bor = Poly1305.Bor, Fallback = Poly1305.Fallback }

-- RFC 8439 A.3 cases 5 through 11 exercise reduction. Case 5 needs the final
-- subtraction, as do the two blocks that sum to exactly 2^130 - 5.
local EDGE = {
	{
		key = "0200000000000000000000000000000000000000000000000000000000000000",
		msg = "ffffffffffffffffffffffffffffffff",
		tag = "03000000000000000000000000000000",
	},
	{
		key = "02000000000000000000000000000000ffffffffffffffffffffffffffffffff",
		msg = "02000000000000000000000000000000",
		tag = "03000000000000000000000000000000",
	},
	{
		key = "0100000000000000000000000000000000000000000000000000000000000000",
		msg = "fffffffffffffffffffffffffffffffff0ffffffffffffffffffffffffffffff11000000000000000000000000000000",
		tag = "05000000000000000000000000000000",
	},
	{
		key = "0100000000000000000000000000000000000000000000000000000000000000",
		msg = "fffffffffffffffffffffffffffffffffbfefefefefefefefefefefefefefefe01010101010101010101010101010101",
		tag = "00000000000000000000000000000000",
	},
	{
		key = "0200000000000000000000000000000000000000000000000000000000000000",
		msg = "fdffffffffffffffffffffffffffffff",
		tag = "faffffffffffffffffffffffffffffff",
	},
	{
		key = "0100000000000000040000000000000000000000000000000000000000000000",
		msg = "e33594d7505e43b900000000000000003394d7505e4379cd01000000000000000000000000000000000000000000000001000000000000000000000000000000",
		tag = "14000000000000005500000000000000",
	},
	{
		key = "0100000000000000040000000000000000000000000000000000000000000000",
		msg = "e33594d7505e43b900000000000000003394d7505e4379cd010000000000000000000000000000000000000000000000",
		tag = "13000000000000000000000000000000",
	},
	{
		key = "0100000000000000000000000000000000000000000000000000000000000000",
		msg = "fffffffffffffffffffffffffffffffffcffffffffffffffffffffffffffffff",
		tag = "00000000000000000000000000000000",
	},
}

local function tagHex(variant: any, key: buffer, aad: buffer?, ct: buffer, aead: boolean, ctOff: number?): string
	local off = ctOff or 0
	local a, b, c, d =
		variant.Tag(key, 0, aad, 0, if aad then buffer.len(aad) else 0, ct, off, buffer.len(ct) - off, aead)
	return Util.HexWords(a, b, c, d)
end

for name, variant in VARIANTS do
	describe(`Poly1305.{name}`, function()
		it("matches the RFC 8439 / OpenSSL one-shot vectors", function()
			expect(#Rfc.Poly1305).toBe(17)
			for i, t in Rfc.Poly1305 do
				expect(`{i}:{tagHex(variant, Util.FromHex(t.key), nil, Util.FromHex(t.msg), false)}`).toBe(
					`{i}:{t.tag}`
				)
			end
		end)

		it("reduces the final sum modulo 2^130 - 5 (RFC 8439 A.3 #5-#11 and h = p)", function()
			for i, t in EDGE do
				expect(`{i}:{tagHex(variant, Util.FromHex(t.key), nil, Util.FromHex(t.msg), false)}`).toBe(
					`{i}:{t.tag}`
				)
			end
		end)

		it("matches the 117 OpenSSL one-shot vectors of the float-robust set", function()
			expect(#OpenSsl.PolyMac).toBe(117)
			for i, t in OpenSsl.PolyMac do
				expect(`{i}:{tagHex(variant, Util.FromHex(t.key), nil, Util.FromHex(t.msg), false)}`).toBe(
					`{i}:{t.tag}`
				)
			end
		end)

		it("matches the 53 OpenSSL AEAD-layout tags, also at an odd ciphertext offset", function()
			expect(#OpenSsl.PolyAead).toBe(53)
			for i, t in OpenSsl.PolyAead do
				local aad = Util.FromHex(t.aad)
				local ct = Util.FromHex(t.ct)
				expect(`{i}:{tagHex(variant, Util.FromHex(t.key), aad, ct, true)}`).toBe(`{i}:{t.tag}`)
				local shifted = buffer.create(buffer.len(ct) + 3)
				buffer.copy(shifted, 3, ct, 0, buffer.len(ct))
				expect(`{i}:{tagHex(variant, Util.FromHex(t.key), aad, shifted, true, 3)}`).toBe(`{i}:{t.tag}`)
			end
		end)

		it("composes ChaCha20-Poly1305 exactly as RFC 8439 2.8 (ciphertext and tag)", function()
			expect(#Rfc.Aead).toBe(9)
			for i, t in Rfc.Aead do
				local key, nonce, aad, pt =
					Util.FromHex(t.key), Util.FromHex(t.nonce), Util.FromHex(t.aad), Util.FromHex(t.pt)
				local n0, n1, n2 = buffer.readu32(nonce, 0), buffer.readu32(nonce, 4), buffer.readu32(nonce, 8)
				local otk = buffer.create(64)
				ChaChaLazy.Block(key, 0, 0, n0, n1, n2, otk, 0, 20)
				local len = buffer.len(pt)
				ChaChaLazy.Xor(key, 0, 1, n0, n1, n2, pt, 0, pt, 0, len, 20)
				expect(`{i}:{Util.Hex(pt)}`).toBe(`{i}:{t.ct}`)
				local a, b, c, d = variant.Tag(otk, 0, aad, 0, buffer.len(aad), pt, 0, len, true)
				expect(`{i}:{Util.HexWords(a, b, c, d)}`).toBe(`{i}:{t.tag}`)
			end
		end)
	end)
end

describe("Poly1305 variants", function()
	it("agree on random keys, lengths and offsets", function()
		for seed = 1, 120 do
			local key = Util.Bytes(32, seed)
			if seed % 7 == 0 then
				-- Set every bit the clamp allows in r and set s to 2^128 - 1.
				buffer.fill(key, 0, 0xFF, 32)
			end
			local len = (seed * 53) % 600
			local msg = Util.Bytes(len, seed * 31)
			if seed % 11 == 0 then
				buffer.fill(msg, 0, 0xFF, len)
			end
			local aad = Util.Bytes(seed % 40, seed + 7)
			local aead = seed % 2 == 0
			local expected = tagHex(Poly1305.Fallback, key, aad, msg, aead)
			expect(tagHex(Poly1305.Lazy, key, aad, msg, aead)).toBe(expected)
			expect(tagHex(Poly1305.Bor, key, aad, msg, aead)).toBe(expected)
		end
	end)

	it("returns u32 words for the maximal reliable frame (16 KB of 0xff)", function()
		local key = buffer.create(32)
		buffer.fill(key, 0, 0xFF, 32)
		local msg = buffer.create(16384)
		buffer.fill(msg, 0, 0xFF, 16384)
		local expected = tagHex(Poly1305.Fallback, key, nil, msg, true)
		for _, variant in VARIANTS do
			local a, b, c, d = variant.Tag(key, 0, nil, 0, 0, msg, 0, 16384, true)
			for _, w in { a, b, c, d } do
				expect(w >= 0 and w < 2 ^ 32 and w // 1 == w).toBe(true)
			end
			expect(Util.HexWords(a, b, c, d)).toBe(expected)
		end
	end)

	it("TagFrame agrees with Tag (empty AAD) across all tail lengths, offsets, 4B/8B and max inputs", function()
		for _, len in { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 31, 32, 64, 147, 511 } do
			local key = Util.Bytes(64, len + 5)
			local msg = Util.Bytes(len + 5, len * 17 + 3)
			if len % 5 == 0 then
				buffer.fill(key, 0, 0xFF, 64)
				buffer.fill(msg, 0, 0xFF, len + 5)
			end
			for _, otkOff in { 0, 32 } do
				for _, ctOff in { 0, 3 } do
					local w0, w1 = Poly1305.Fallback.Tag(key, otkOff, nil, 0, 0, msg, ctOff, len, true)
					for _, variant in VARIANTS do
						local f0, f1 = variant.TagFrame(key, otkOff, msg, ctOff, len, true)
						expect(f0).toBe(w0)
						expect(f1).toBe(w1)
						local s0, s1 = variant.TagFrame(key, otkOff, msg, ctOff, len, false)
						expect(s0).toBe(w0)
						expect(s1).toBe(0)
					end
				end
			end
		end
	end)
end)
