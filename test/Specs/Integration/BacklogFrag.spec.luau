--!nonstrict
-- A reliable record can exceed BacklogHard while its chunks are in flight. Nothing is
-- lost, so the server must not signal a resync.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("BacklogFrag", {
	Big = Net.ToClient(t.Buffer(1500000)),
	State = Net.Value(t.U16, { Default = 7 }),
})

describe("Valid >1 MB Reliable FRAG does not trigger ResyncNeeded / Values storm", function()
	it("does not fire ResyncNeeded or re-mark Values every Heartbeat when dropped == 0", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		local resyncs = 0
		sim.ServerNet.Server.OnResyncNeeded(function()
			resyncs += 1
		end)

		-- Let the initial State finish syncing before measuring pending values.
		sim.Step(5)
		expect((serverRt :: any).Values.PendingN).toBe(0)

		-- This 1.2 MB record exceeds the 1 MB BacklogHard limit but fits within the 4
		-- MB ReassemblyS2C limit.
		sim.Server.Big.Fire(alice, buffer.create(1200000))
		Harness.Frames(sim, 5)

		expect(resyncs).toBe(0)
		expect((serverRt :: any).Values.PendingN).toBe(0)
	end)
end)
