--!nonstrict
-- A Guard for an event without arguments gets nil even when the next event in
-- the frame has data.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
JestGlobals.afterEach(track.Cleanup)

local Bundle = Net.Define("GuardData", {
	Ping = Net.ToServer(t.None),
	Hit = Net.ToServer(t.U8),
})

describe("a guard's data", function()
	for _, mode in Harness.Modes do
		it(`{mode}: is nil for t.None when another event follows in the same frame`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local seen, calls, hits = {}, 0, {}
			sim.Server.Ping.Guard(function(_player, data)
				calls += 1
				seen[calls] = if data == nil then "nil" else typeof(data)
				return true
			end)
			sim.Server.Ping.On(function() end)
			sim.Server.Hit.Guard(function(_player, data)
				table.insert(hits, data)
				return true
			end)
			sim.Server.Hit.On(function() end)
			sim.As(alice).Ping.Fire()
			sim.As(alice).Hit.Fire(42)
			sim.As(alice).Ping.Fire()
			sim.Step(2)
			expect(seen).toEqual({ "nil", "nil" })
			expect(hits).toEqual({ 42 })
		end)
	end
end)
