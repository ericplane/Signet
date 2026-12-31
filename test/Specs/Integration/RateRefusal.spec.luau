--!nonstrict
-- Each event counts sustained rate refusals separately so a busy event cannot cause a
-- strike on a quiet one.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Violations = require(Signet.Gate.Violations)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("RateRefusal", {
	Fast = Net.ToServer(t.U8, { RateLimit = { PerSecond = 60, Burst = 60 } }),
	Slow = Net.ToServer(t.U8, { RateLimit = { PerSecond = 2, Burst = 2 } }),
})

describe("Violations.RateRefused tracks sustained refusal per event", function()
	it("does not strike when a low-rate refusal follows a few high-rate refusals", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)

		-- Each second Slow has 1 refusal at 2/s (50%) and Fast has 5 at 60/s (about
		-- 8%). Neither reaches twice its rate. A shared counter would compare all 6
		-- refusals with Slow's threshold of 0.9 times 2, or 1.8.
		local struck = false
		for _ = 1, 7 do
			if Violations.RateRefused(serverRt, alice, "EventRate", 2, "RateRefusal.Slow") then
				struck = true
			end
			for _ = 1, 5 do
				if Violations.RateRefused(serverRt, alice, "EventRate", 60, "RateRefusal.Fast") then
					struck = true
				end
			end
			sim.Run(1)
		end
		expect(struck).toBe(false)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)

	it("strikes a sustained flood on a low-rate event even if interleaved with a high-rate refusal", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)

		local struck = false
		for _ = 1, 7 do
			for _ = 1, 10 do
				if Violations.RateRefused(serverRt, alice, "EventRate", 2, "RateRefusal.Slow") then
					struck = true
				end
			end
			sim.Run(1)
			-- One refusal on the 60/s event at the second boundary must leave Slow's
			-- count intact.
			if Violations.RateRefused(serverRt, alice, "EventRate", 60, "RateRefusal.Fast") then
				struck = true
			end
		end
		expect(struck).toBe(true)
	end)
end)
