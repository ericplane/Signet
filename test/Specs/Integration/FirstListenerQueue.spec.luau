--!nonstrict
-- Once the first listener drains an event's queue, player cleanup no longer needs to
-- visit that event.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("FirstListenerQueue", {
	Ping = Net.ToServer(t.U8),
})

describe("Pre-listener queue set", function()
	it("drops an event once its first listener took the queue", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local player = sim.Players[1]
		local rt = Harness.Server(sim)
		local ping = rt.DefinesByName.FirstListenerQueue.Members[1]
		sim.As(player).Ping.Fire(5)
		sim.Step(3)
		expect(rt.Sched.Dispatch.Queued[ping]).toBe(true)
		local value
		sim.Server.Ping.On(function(_, v)
			value = v
		end)
		expect(value).toBe(5)
		expect(rt.Sched.Dispatch.Queued[ping]).toBeNil()
		sim.RemovePlayer(player)
		sim.Step(2)
	end)
end)
