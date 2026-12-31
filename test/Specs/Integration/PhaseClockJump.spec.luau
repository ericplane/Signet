--!nonstrict
-- The engine's server clock does not normally jump back. If it does, the phase flush
-- must recover on its own.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationPhaseClockJump", {
	Small = Net.ToServer(t.U32, { RateLimit = { PerSecond = 600, Burst = 1200 } }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("ClientFlush Phase when the server clock is set back", function()
	it("asks for the phase again within seconds, not after the length of the jump", function()
		local sim = track.Loopback(Bundle, {
			Players = 1,
			Conditions = { Latency = 0.015 },
			Config = { Server = { ClientFlush = "Phase", Limits = { EventsPerSecond = 1000, EventsBurst = 2000 } } },
		})
		local alice = sim.Players[1]
		local crt = Harness.Client(sim, alice)
		local shift = 1000 -- server time starts far from zero
		for _, rt in { crt, Harness.Server(sim) } do
			local clock = rt.Clock.ServerTime
			rt.Clock.ServerTime = function()
				return clock() + shift
			end
		end
		sim._MockNet.SubFrame = true
		sim._MockNet.Conns[alice].Fps = 240
		local sent, got, active = 0, 0, true
		sim.Server.Small.On(function()
			got += 1
		end)
		crt.Scheduler.OnHeartbeat(function()
			if active then
				sent += 1
				sim.As(alice).Small.Fire(sent)
			end
		end)
		sim.Run(2)
		local phase = sim.ClientNet(alice).Stats().Phase
		expect(phase.Answers > 0).toBe(true)
		shift -= 60
		sim.Run(4)
		active = false
		sim.Run(0.5)
		local after = sim.ClientNet(alice).Stats().Phase
		expect(after.Asks > phase.Asks).toBe(true)
		expect(after.Answers > phase.Answers).toBe(true)
		expect(got).toBe(sent)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)
