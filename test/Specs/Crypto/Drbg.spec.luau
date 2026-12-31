--!strict
-- Golden outputs come from an independent Python model using
-- hashlib.blake2s and ChaCha20.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Drbg = require(ReplicatedStorage.Packages.Signet.Security.Drbg)
local Select = require(ReplicatedStorage.Packages.Signet.Security.Select)

local FIRST40 = "276ff5e4f6a6a9a8bbda09a96d09ba61f757f21e08411da733bb197b6d18a860d680ed08a6999b33"
local NEXT200 = "832d3a49fd4f336ab57b100bfca56cd6ef2d75c674c7ed170704c68c65da93f5124944ce214ffbb9c1561e01fe6417"
	.. "95e2616b7a2e0220a52fb34135b6242f3805a048656c9fba79ad5fa63e5395c7029f8176b8725d08854f8c847f4148e73cc94f1e"
	.. "126238182b7c59bbe20a2b29e9886f45fbe3b58161998159e86405fd6d1a33c4ab10d2b1c680118c705d2d731730f85d8266afd0"
	.. "2238269a3c7ea11e3ac0f84d7a8f322daed8289a5e20f84cd23578593715953376c5a03dcb30f04e15974e1109d80525c7"
local AFTER_RESEED16 = "9e14751e23499c5c0e8497101c9e56f0"
local U32_AFTER = 864746754

local function seed(): buffer
	local b = buffer.create(64)
	for i = 0, 63 do
		buffer.writeu8(b, i, i)
	end
	return b
end

for _, kind in { "Lazy", "Bor" } do
	describe(`Drbg ({kind} kernels)`, function()
		local kernels = Select.Kernels(kind :: any)

		it("matches the reference model across refills, reseeds and U32", function()
			local d = Drbg.New(seed(), kernels)
			expect(Util.Hex(Drbg.Bytes(d, 40))).toBe(FIRST40)
			-- Another 200 bytes cross the 224-byte pool boundary
			-- and require a second refill.
			expect(Util.Hex(Drbg.Bytes(d, 200))).toBe(NEXT200)
			Drbg.Reseed(d, buffer.fromstring("hello"))
			expect(Util.Hex(Drbg.Bytes(d, 16))).toBe(AFTER_RESEED16)
			expect(Drbg.U32(d)).toBe(U32_AFTER)
		end)

		it("Fill at an offset equals Bytes, and request sizes do not change the stream", function()
			local a = Drbg.New(seed(), kernels)
			local b = Drbg.New(seed(), kernels)
			local big = buffer.create(1003)
			Drbg.Fill(a, big, 3, 1000)
			local parts = {}
			for _, n in { 1, 0, 223, 224, 225, 327 } do
				table.insert(parts, Util.Hex(Drbg.Bytes(b, n)))
			end
			expect(table.concat(parts)).toBe(Util.Hex(big, 3, 1000))
		end)

		it("erases served bytes and replaces the key on every refill (fast key erasure)", function()
			local d = Drbg.New(seed(), kernels)
			local key0 = Util.Hex(d.Key)
			Drbg.Bytes(d, 10)
			expect(Util.Hex(d.Key)).never.toBe(key0)
			expect(d.Counter).toBe(1)
			expect(d.PoolLeft).toBe(214)
			-- The pool must clear all 10 bytes it hands out.
			expect(Util.Hex(d.Pool, 0, 10)).toBe(string.rep("00", 10))
		end)

		it("depends on every seed byte and on reseed data", function()
			local s2 = seed()
			buffer.writeu8(s2, 63, 0xFF)
			expect(Util.Hex(Drbg.Bytes(Drbg.New(s2, kernels), 16))).never.toBe(string.sub(FIRST40, 1, 32))
			local a, b = Drbg.New(seed(), kernels), Drbg.New(seed(), kernels)
			Drbg.Reseed(a, buffer.fromstring("x"))
			Drbg.Reseed(b, buffer.fromstring("y"))
			expect(Util.Hex(Drbg.Bytes(a, 16))).never.toBe(Util.Hex(Drbg.Bytes(b, 16)))
			-- Even an empty reseed must change the key.
			local c = Drbg.New(seed(), kernels)
			Drbg.Reseed(c, buffer.create(0))
			expect(Util.Hex(Drbg.Bytes(c, 40))).never.toBe(FIRST40)
		end)
	end)
end

describe("Drbg validation", function()
	it("defaults to the Lazy kernels and rejects bad arguments", function()
		local d = Drbg.New(seed(), nil)
		expect(Util.Hex(Drbg.Bytes(d, 40))).toBe(FIRST40)
		expect(function()
			Drbg.New("seed" :: any, nil)
		end).toThrow("seed buffer")
		expect(function()
			Drbg.Bytes(d, -1)
		end).toThrow("non-negative")
		expect(function()
			Drbg.Bytes(d, 1.5)
		end).toThrow("non-negative")
		expect(function()
			Drbg.Reseed(d, nil :: any)
		end).toThrow("buffer")
	end)
end)
