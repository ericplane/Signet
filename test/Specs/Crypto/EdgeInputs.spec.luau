--!nonstrict
-- These cases extend the published vectors with NaN, infinities, non-zero offsets and a
-- nonce seed that produces an all-zero state before the guard.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Signet = ReplicatedStorage.Packages.Signet
local Poly1305 = require(Signet.Security.Poly1305)
local X25519 = require(Signet.Security.X25519)
local Drbg = require(Signet.Security.Drbg)
local Select = require(Signet.Security.Select)
local Nonce = require(Signet.Core.Nonce)

local function padded(b: buffer, before: number, after: number): buffer
	local out = buffer.create(before + buffer.len(b) + after)
	buffer.fill(out, 0, 0xAA, before)
	buffer.copy(out, before, b, 0, buffer.len(b))
	buffer.fill(out, before + buffer.len(b), 0x55, after)
	return out
end

describe("crypto edge inputs", function()
	it("X25519.IsCanonical answers false for a NaN, infinite or fractional offset", function()
		local key = buffer.create(32)
		expect(X25519.IsCanonical(key, 0)).toBe(true)
		expect(X25519.IsCanonical(key, 0 / 0)).toBe(false)
		expect(X25519.IsCanonical(key, math.huge)).toBe(false)
		expect(X25519.IsCanonical(key, -math.huge)).toBe(false)
		local paddedKey = buffer.create(33)
		expect(X25519.IsCanonical(paddedKey, 1)).toBe(true)
		expect(X25519.IsCanonical(paddedKey, 0.5)).toBe(false)
	end)

	it("Drbg refuses an infinite or NaN byte count with its own message", function()
		local seed = buffer.create(64)
		local d = Drbg.New(seed, Select.Kernels("Lazy"))
		for _, count in { math.huge, 0 / 0, -1, 1.5 } do
			expect(function()
				Drbg.Bytes(d, count)
			end).toThrow("byte count must be a non-negative integer")
		end
		expect(buffer.len(Drbg.Bytes(d, 0))).toBe(0)
	end)

	it("every Poly1305 variant reads its key, data and extra data at non-zero offsets", function()
		local key = buffer.create(32)
		for i = 0, 31 do
			buffer.writeu8(key, i, (i * 19 + 7) % 256)
		end
		local aad = buffer.fromstring("associated-data-17")
		local ct = buffer.fromstring("ciphertext-payload-spanning-two-poly-blocks-0123456789")
		local want = { Poly1305.Fallback.Tag(key, 0, aad, 0, buffer.len(aad), ct, 0, buffer.len(ct), true) }
		local keyAt, aadAt, ctAt = padded(key, 32, 8), padded(aad, 5, 3), padded(ct, 7, 5)
		for name, variant in { Lazy = Poly1305.Lazy, Bor = Poly1305.Bor, Fallback = Poly1305.Fallback } do
			local got = { variant.Tag(keyAt, 32, aadAt, 5, buffer.len(aad), ctAt, 7, buffer.len(ct), true) }
			expect({ name, got }).toEqual({ name, want })
		end
	end)

	it("the nonce stream leaves the generator's all-zero state", function()
		-- This 16-byte seed makes all the mixed state words zero before the guard runs.
		local seed = buffer.create(16)
		buffer.writeu32(seed, 0, 0x9E3779B9)
		buffer.writeu32(seed, 4, 0xDBC09577)
		buffer.writeu32(seed, 8, 0x481EAE9C)
		buffer.writeu32(seed, 12, 0x95F6199A)
		local out = Nonce.StreamBytes(Nonce.New(seed), 32)
		local nonZero = false
		for i = 0, 31 do
			nonZero = nonZero or buffer.readu8(out, i) ~= 0
		end
		expect(nonZero).toBe(true)
	end)
end)
