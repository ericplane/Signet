--!nonstrict
-- Each salt permutes the hot and cold id pools independently. Decoding must invert each
-- permutation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)

local Ids = require(Fixtures.Signet.Wire.Ids)
local Salt = require(Fixtures.Signet.Security.Salt)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local function key16(seed: number): buffer
	local b = buffer.create(16)
	local x = seed
	for i = 0, 3 do
		x = (x * 1103515245 + 12345) % 4294967296
		buffer.writeu32(b, 4 * i, x)
	end
	return b
end

local KEYS = { key16(1), key16(2), key16(0xDEADBEEF), buffer.create(16) }

-- Compute the Feistel permutation independently of the wire module.
local function referencePermute(keys, x, w)
	local h = w // 2
	local l, r = x // 2 ^ h, x % 2 ^ h
	for i = 1, 4 do
		local f = bit32.extract(bit32.bxor(keys[i], r * 40503), 7, h)
		l, r = r, bit32.bxor(l, f)
	end
	return l * 2 ^ h + r
end

describe("Security/Salt.Permute", function()
	it("matches the round function written out, on both widths", function()
		local keys = { 0x01234567, 0x89ABCDEF, 0xFEDCBA98, 0x76543210 }
		for _, w in { 8, 14 } do
			for x = 0, 2 ^ w - 1 do
				if Salt.Permute(keys, x, w) ~= referencePermute(keys, x, w) then
					error(`Permute({x}, {w}) differs from the round function written out`)
				end
			end
		end
	end)

	it("is a permutation of the whole domain and Unpermute inverts it", function()
		local keys = { 7, 77, 777, 7777 }
		for _, w in { 8, 14 } do
			local seen = {}
			for x = 0, 2 ^ w - 1 do
				local y = Salt.Permute(keys, x, w)
				if y < 0 or y >= 2 ^ w or seen[y] or Salt.Unpermute(keys, y, w) ~= x then
					error(`Permute({x}, {w}) = {y} is not a permutation step`)
				end
				seen[y] = true
			end
		end
	end)
end)

describe("Ids.Encode / Decode", function()
	it("is a bijection of the hot pool onto itself for every key (exhaustive)", function()
		for _, key in KEYS do
			local t = Ids.New(key)
			local seen = {}
			for id = 1, 127 do
				local wire = Ids.Encode(t, id)
				expect(wire >= 1 and wire <= 127).toBe(true)
				expect(seen[wire]).toBeNil()
				seen[wire] = id
			end
			-- Use a fresh table so decoding must compute the inverse instead of finding
			-- it in the encoder's cache.
			local fresh = Ids.New(key)
			for wire, id in seen do
				expect(Ids.Decode(fresh, wire)).toBe(id)
			end
		end
	end)

	it("is a bijection of the cold pool onto itself for every key (exhaustive)", function()
		for _, key in KEYS do
			local t = Ids.New(key)
			local fresh = Ids.New(key)
			local seen = {}
			local count = 0
			for id = 128, 16383 do
				local wire = Ids.Encode(t, id)
				if wire < 128 or wire > 16383 or seen[wire] ~= nil then
					error(`cold id {id} maps to {wire} (pool not preserved or not injective)`)
				end
				seen[wire] = true
				count += 1
				if Ids.Decode(fresh, wire) ~= id then
					error(`decode({wire}) ~= {id}`)
				end
			end
			expect(count).toBe(16256)
		end
	end)

	it("Decode is total: every wire id of each pool decodes to a distinct global id of the same pool", function()
		local t = Ids.New(KEYS[3])
		local seen = {}
		for wire = 1, 16383 do
			local id = Ids.Decode(t, wire)
			local samePool = (wire <= 127 and id >= 1 and id <= 127) or (wire >= 128 and id >= 128 and id <= 16383)
			if not samePool or seen[id] then
				error(`wire {wire} decodes to {id}`)
			end
			seen[id] = true
		end
	end)

	it("actually salts (a keyed table is not the identity)", function()
		local t = Ids.New(KEYS[1])
		local moved = 0
		for id = 1, 127 do
			if Ids.Encode(t, id) ~= id then
				moved += 1
			end
		end
		expect(moved > 100).toBe(true)
		local other = Ids.New(KEYS[2])
		local differ = 0
		for id = 128, 1127 do
			if Ids.Encode(t, id) ~= Ids.Encode(other, id) then
				differ += 1
			end
		end
		expect(differ > 900).toBe(true)
	end)

	it("is stable under late registration (a key fixes every id)", function()
		local a, b = Ids.New(KEYS[1]), Ids.New(KEYS[1])
		local early = Ids.Encode(a, 300)
		for id = 128, 5000 do
			Ids.Encode(b, id)
		end
		expect(Ids.Encode(b, 300)).toBe(early)
	end)

	it("nil key gives the identity", function()
		local t = Ids.New(nil)
		expect(t.Identity).toBe(true)
		for _, id in { 1, 2, 127, 128, 999, 16383 } do
			expect(Ids.Encode(t, id)).toBe(id)
			expect(Ids.Decode(t, id)).toBe(id)
		end
	end)

	it("reads K1..K4 as little-endian u32 words of the key", function()
		local key = Fixtures.Bytes({ 1, 0, 0, 0, 2, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0x80 })
		local t = Ids.New(key)
		expect(t.Keys).toEqual({ 1, 2, 3, 0x80000000 })
	end)

	it("passes out-of-pool ids through without memoising them", function()
		local t = Ids.New(KEYS[1])
		expect(Ids.Decode(t, 0)).toBe(0)
		expect(Ids.Decode(t, 16384)).toBe(16384)
		expect(Ids.Decode(t, 2 ^ 27)).toBe(2 ^ 27)
		expect(t.Dec[16384]).toBeNil()
		expect(t.Dec[2 ^ 27]).toBeNil()
	end)

	it("with a known map, memoises decodes of registered ids only (every id still decodes)", function()
		local known = { [5] = true, [300] = true }
		local t = Ids.New(KEYS[1], known)
		local plain = Ids.New(KEYS[1])
		for wire = 1, 16383 do
			expect(Ids.Decode(t, wire)).toBe(Ids.Decode(plain, wire))
		end
		local count = 0
		for wire, global in t.Dec do
			count += 1
			expect(known[global]).toBe(true)
			expect(t.Enc[global]).toBe(wire)
		end
		expect(count).toBe(2)
		-- The decoder reads the live map, so the next decode can cache a newly
		-- registered member.
		known[7] = true
		local wire7 = Ids.Encode(plain, 7)
		expect(Ids.Decode(t, wire7)).toBe(7)
		expect(t.Dec[wire7]).toBe(7)
		-- Identity tables must follow the same rule.
		local identity = Ids.New(nil, known)
		expect(Ids.Decode(identity, 9)).toBe(9)
		expect(identity.Dec[9]).toBeNil()
		expect(Ids.Decode(identity, 300)).toBe(300)
		expect(identity.Dec[300]).toBe(300)
	end)

	it("memoises both directions on first use", function()
		local t = Ids.New(KEYS[1])
		local wire = Ids.Encode(t, 5)
		expect(t.Enc[5]).toBe(wire)
		expect(t.Dec[wire]).toBe(5)
	end)

	it("rejects a short key loudly", function()
		expect(function()
			Ids.New(buffer.create(8))
		end).toThrow("16-byte")
	end)
end)
