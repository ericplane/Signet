--!strict
-- ChaChaLazy and ChaChaBor must agree on RFC 8439 and OpenSSL vectors for ChaCha8,
-- ChaCha12 and ChaCha20. The XChaCha draft supplies the HChaCha20 cases.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)
local Rfc = require(script.Parent.generated.Rfc)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Variants: { [string]: any } = {
	Lazy = require(ReplicatedStorage.Packages.Signet.Security.ChaChaLazy),
	Bor = require(ReplicatedStorage.Packages.Signet.Security.ChaChaBor),
}

for name, ChaCha in Variants do
	describe(`ChaCha{name}`, function()
		it("matches every RFC 8439 / OpenSSL ChaCha vector (8, 12 and 20 rounds)", function()
			expect(#Rfc.ChaCha).toBe(43)
			for i, t in Rfc.ChaCha do
				local key, nonce, pt = Util.FromHex(t.key), Util.FromHex(t.nonce), Util.FromHex(t.pt)
				local n0, n1, n2 = buffer.readu32(nonce, 0), buffer.readu32(nonce, 4), buffer.readu32(nonce, 8)
				local len = buffer.len(pt)
				-- Use separate buffers at odd offsets for both the key and the output.
				local keyAt = buffer.create(40)
				buffer.copy(keyAt, 5, key, 0, 32)
				local out = buffer.create(len + 3)
				ChaCha.Xor(keyAt, 5, t.counter, n0, n1, n2, pt, 0, out, 3, len, t.rounds)
				expect(`{i}:{Util.Hex(out, 3, len)}`).toBe(`{i}:{t.ct}`)
				-- Reusing the input as output must give the same bytes.
				ChaCha.Xor(key, 0, t.counter, n0, n1, n2, pt, 0, pt, 0, len, t.rounds)
				expect(`{i}:{Util.Hex(pt)}`).toBe(`{i}:{t.ct}`)
			end
		end)

		it("computes HChaCha20 (XChaCha draft section 2.2.1)", function()
			local t = Rfc.HChaCha
			local key = buffer.create(41)
			buffer.copy(key, 9, Util.FromHex(t.key), 0, 32)
			local nonce = buffer.create(20)
			buffer.copy(nonce, 4, Util.FromHex(t.nonce), 0, 16)
			local out = buffer.create(40)
			ChaCha.HChaCha(key, 9, nonce, 4, out, 8, 20)
			expect(Util.Hex(out, 8, 32)).toBe(t.out)
		end)

		it("Block writes the raw keystream (block 0 of the RFC 8439 2.8 one-time key)", function()
			-- RFC 8439 section 2.6.2 gives the expected Poly1305 key.
			local key = Util.FromHex("808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f")
			local nonce = Util.FromHex("000000000001020304050607")
			local out = buffer.create(70)
			buffer.fill(out, 0, 0xAA, 70)
			ChaCha.Block(
				key,
				0,
				0,
				buffer.readu32(nonce, 0),
				buffer.readu32(nonce, 4),
				buffer.readu32(nonce, 8),
				out,
				3,
				20
			)
			expect(Util.Hex(out, 3, 32)).toBe("8ad5a08b905f81cc815040274ab29471a833b637e3fd0da508dbb8e2fdd1a646")
			expect(buffer.readu8(out, 2)).toBe(0xAA)
			expect(buffer.readu8(out, 67)).toBe(0xAA)
		end)

		it("splits a stream at any length without changing it (partial blocks)", function()
			local key = Util.Bytes(32, 7)
			local src = Util.Bytes(300, 11)
			local whole = buffer.create(300)
			ChaCha.Xor(key, 0, 1, 2, 3, 4, src, 0, whole, 0, 300, 8)
			for _, len in { 0, 1, 3, 4, 63, 64, 65, 127, 128, 129, 299 } do
				local part = buffer.create(len)
				ChaCha.Xor(key, 0, 1, 2, 3, 4, src, 0, part, 0, len, 8)
				expect(Util.Hex(part)).toBe(Util.Hex(whole, 0, len))
			end
		end)

		it("Probe is deterministic and returns a u32 checksum", function()
			local a, b = ChaCha.Probe(100), ChaCha.Probe(100)
			expect(a).toBe(b)
			expect(a >= 0 and a < 2 ^ 32).toBe(true)
		end)
	end)
end

describe("ChaChaLazy and ChaChaBor", function()
	it("produce identical output on random inputs, including counter wrap-around", function()
		for seed = 1, 40 do
			local key = Util.Bytes(32, seed)
			local len = (seed * 37) % 300
			local src = Util.Bytes(len, seed + 1000)
			local counter = if seed % 5 == 0 then 0xFFFFFFFE else seed * 7919
			local a, b = buffer.create(len), buffer.create(len)
			Variants.Lazy.Xor(key, 0, counter, seed, seed * 3, 0x4E455453, src, 0, a, 0, len, 8)
			Variants.Bor.Xor(key, 0, counter, seed, seed * 3, 0x4E455453, src, 0, b, 0, len, 8)
			expect(Util.Hex(a)).toBe(Util.Hex(b))
			if len >= 16 then
				local ha, hb = buffer.create(32), buffer.create(32)
				Variants.Lazy.HChaCha(key, 0, src, 0, ha, 0, 20)
				Variants.Bor.HChaCha(key, 0, src, 0, hb, 0, 20)
				expect(Util.Hex(ha)).toBe(Util.Hex(hb))
			end
		end
		expect(Variants.Lazy.Probe(77)).toBe(Variants.Bor.Probe(77))
	end)

	it("Otk8 matches ChaCha8 Block(counter=0) on words 0..14 for both variants", function()
		for seed = 1, 40 do
			local key = if seed % 5 == 0 then buffer.create(32) else Util.Bytes(32, seed + 100)
			if seed % 5 == 0 then
				buffer.fill(key, 0, 0xFF, 32)
			end
			local n0 = if seed % 4 == 0 then 0xFFFFFFFF else seed * 65537
			local n1 = if seed % 3 == 0 then 0xFFFFFFFF else seed * 257 + 1
			local n2 = 0x4E455453
			local ref = buffer.create(64)
			Variants.Lazy.Block(key, 0, 0, n0, n1, n2, ref, 0, 8)
			for _, kind in { "Lazy", "Bor" } do
				local out = buffer.create(72)
				buffer.fill(out, 0, 0xAA, 72)
				Variants[kind].Otk8(key, n0, n1, n2, out)
				for off = 0, 56, 4 do
					expect(buffer.readu32(out, off)).toBe(buffer.readu32(ref, off))
				end
				expect(buffer.readu8(out, 64)).toBe(0xAA)
			end
		end
	end)
end)
