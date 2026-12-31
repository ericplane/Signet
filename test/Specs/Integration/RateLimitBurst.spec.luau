--!nonstrict
-- A RateLimit below 0.5 per second still allows one send when Burst is omitted.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("RateLimitBurst", {
	Save = Net.ToServer(t.U8, { RateLimit = { PerSecond = 0.2 } }),
})

describe("Sub-0.5 RateLimit.PerSecond with omitted Burst clamps Burst to at least 1", function()
	it("allows sending at least one event when RateLimit = { PerSecond = 0.2 } omits Burst", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local got = {}
		sim.Server.Save.On(function(_, v)
			table.insert(got, v)
		end)
		sim.As(alice).Save.Fire(9)
		sim.Step(5)
		expect(got).toEqual({ 9 })
	end)
end)
