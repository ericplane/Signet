--!strict
-- Start at Counter = 2^32 - 1 so the next refill tests whether the high word reaches
-- the cipher. The expected bytes come from Drbg.spec's independent Python model using
-- hashlib.blake2s and ChaCha20.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Drbg = require(ReplicatedStorage.Packages.Signet.Security.Drbg)
local Select = require(ReplicatedStorage.Packages.Signet.Security.Select)

describe("Drbg refill counter across 2^32", function()
	for _, kind in { "Lazy", "Bor" } do
		it(`continues the refill sequence ({kind} kernels)`, function()
			local seed = buffer.create(64)
			for i = 0, 63 do
				buffer.writeu8(seed, i, i)
			end
			local d = Drbg.New(seed, Select.Kernels(kind :: any))
			d.Counter = 2 ^ 32 - 1
			local sample = Drbg.Bytes(d, 224 + 16) -- one full pool and 16 bytes of the next
			expect(Util.Hex(sample, 0, 16)).toBe("3ef514f42ea90a025663061099a84b0f")
			expect(Util.Hex(sample, 208, 16)).toBe("983f68c0aa6d5fc0e813efa7f37d07ec")
			expect(Util.Hex(sample, 224, 16)).toBe("71b2025b28871a1923a08f89d73192fb")
			expect(d.Counter).toBe(2 ^ 32 + 1)
		end)
	end
end)
