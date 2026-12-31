--!nonstrict
-- Incremental grants should cost work proportional to the number of new defines. A
-- revoked define must still match when granted again.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("incremental manifest matching scaling", function()
	it("matches incremental grants in linear Blake2s calls instead of quadratic re-hashing", function()
		local n = 100
		local Base = Net.Define("IntegrationGrantScaleBase", { Ping = Net.ToServer(t.U8) })
		local bundles = { Base }
		for i = 1, n do
			table.insert(
				bundles,
				Net.Define("IntegrationGrantScale_" .. i, { Up = Net.ToServer(t.U8) }, { Audience = "Granted" })
			)
		end
		local sim = track.Loopback(Base, {
			Players = 1,
			Defines = bundles,
			Mode = "Integrity",
		})
		local alice = sim.Players[1]
		local crt = Harness.Client(sim, alice)
		-- Count the client's Blake2s calls for manifest tags across 100
		-- incremental grants.
		local hashCalls = 0
		local b2 = crt.Crypto.Blake2s
		local origHash, origMac = b2.Hash, b2.MacFromPrefix
		local wrapped = table.clone(b2)
		wrapped.Hash = function(...)
			hashCalls += 1
			return origHash(...)
		end
		wrapped.MacFromPrefix = function(...)
			hashCalls += 1
			return origMac(...)
		end
		crt.Crypto = table.clone(crt.Crypto)
		crt.Crypto.Blake2s = wrapped

		for i = 1, n do
			sim.ServerNet.Server.Grant(alice, "IntegrationGrantScale_" .. i)
		end
		sim.Run(0.5)

		-- Rehashing the manifest on every grant would take roughly 10,000 calls. The
		-- linear case fits well below 500.
		expect(hashCalls < 500).toBe(true)
		local got = 0
		sim.ServerOf(bundles[n + 1]).Up.On(function(_, v)
			got = v
		end)
		sim.AsOf(bundles[n + 1], alice).Up.Fire(42)
		sim.Run(0.3)
		expect(got).toBe(42)

		-- Granting the same define again checks that the pending index
		-- survives revocation.
		sim.ServerNet.Server.Revoke(alice, "IntegrationGrantScale_" .. n)
		sim.Run(0.3)
		sim.ServerNet.Server.Grant(alice, "IntegrationGrantScale_" .. n)
		sim.Run(0.3)
		sim.AsOf(bundles[n + 1], alice).Up.Fire(88)
		sim.Run(0.3)
		expect(got).toBe(88)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)
