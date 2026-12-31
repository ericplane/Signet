--!nonstrict
-- With Broadcast set to "Never", FireAll sends Bulk records to each player on lane R.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("BulkBroadcastNever", {
	BulkNever = Net.ToClient(t.U16, { Priority = "Bulk", Broadcast = "Never" }),
})

describe("Priority = Bulk respects Broadcast = Never on FireAll", function()
	it("sends unicast Bulk copies on lane R instead of broadcasting on lane B", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		local bBefore = serverRt.Stats.Lanes.B.FramesOut
		local got = {}
		sim.As(alice).BulkNever.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.BulkNever.FireAll(55)
		sim.Step(5)
		expect(got).toEqual({ 55 })
		expect(serverRt.Stats.Lanes.B.FramesOut).toBe(bBefore)
	end)
end)
