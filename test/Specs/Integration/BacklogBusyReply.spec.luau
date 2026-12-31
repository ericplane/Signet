--!nonstrict
-- Even above BacklogHard, a Busy reply must reach the caller without waiting for the
-- backlog to drain.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationBacklogBusyReply", {
	Down = Net.ToClient(t.Buffer(20000)),
	Ping = Net.Call(t.U8, t.U8, { Timeout = 3 }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("backpressure Busy replies under BacklogHard", function()
	it("delivers Busy immediately instead of dropping it on BacklogHard or waiting behind the backlog", function()
		local sim = track.Loopback(Bundle, {
			Players = 1,
			Config = {
				Server = {
					OutboundBytesPerSecond = 200,
					OutboundBurst = 200,
					BacklogSoft = 500,
					BacklogHard = 500,
				},
			},
		})
		local alice = sim.Players[1]
		sim.Server.Ping.Handle(function(_, x)
			return x + 1
		end)
		-- Fragmenting a 20 KB record keeps more than 500 bytes in flight, above both
		-- BacklogSoft and BacklogHard.
		sim.Server.Down.Fire(alice, buffer.create(20000))
		sim.Step(1)
		local result = nil
		sim.Spawn(function()
			result = sim.As(alice).Ping.Try(1)
		end)
		sim.Run(0.5)
		expect(result).never.toBeNil()
		expect(result).toEqual({ Ok = false, Error = "Busy" })
	end)
end)
