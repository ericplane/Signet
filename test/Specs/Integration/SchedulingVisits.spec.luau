--!nonstrict
-- These cases check which player's queue is visited, how the first observation fails
-- and when the heap mirror forces a packed run to expand.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)
local Ping = Net.Define("SchedulingReviewDepart", {
	Ping = Net.ToServer(t.U8),
})
local Counter = Net.Define("SchedulingReviewObserver", {
	Count = Net.Value(t.U8, { Default = 0 }),
})

it("does no work on another player's queued entries", function()
	local sim = track.Loopback(Ping, { Mode = "Off", Players = 2 })
	local alice, bob = sim.Players[1], sim.Players[2]
	local rt = Harness.Server(sim)
	sim.As(alice).Ping.Fire(5)
	sim.Step(3)
	local q = rt.DefinesByName.SchedulingReviewDepart.Members[1].PreQueue
	local saved, reads = q.Entries, 0
	q.Entries = setmetatable({}, {
		__index = function(_, k)
			reads += 1
			return saved[k]
		end,
	})
	sim.RemovePlayer(bob)
	q.Entries = saved
	local got
	sim.Server.Ping.On(function(_, v)
		got = v
	end)
	expect(got).toBe(5)
	expect(reads).toBe(0)
end)

it("logs the failure of the first observation", function()
	local sim = track.Loopback(Counter)
	local logs = Harness.Logs()
	local ok, conn = pcall(sim.As(sim.Players[1]).Count.Observe, function()
		error("initial observation failed")
	end)
	logs.Stop()
	expect(ok).toBe(true)
	conn:Disconnect()
	expect(#logs.Find("LISTENER_ERROR")).toBe(1)
end)

local Flat = Net.Define("SchedulingPackedFlat", {
	Push = Net.ToServer(t.Struct({ a = t.U16, b = t.F32 })),
})
for _, mode in Harness.Modes do
	it("materializes a packed run whose heap charge exceeds the mirror in " .. mode, function()
		local sim = track.Loopback(Flat, { Mode = mode })
		local p = sim.Players[1]
		local seen = {}
		sim.Server.Push.On(function(_, v)
			table.insert(seen, v.a)
		end)
		for n = 1, 2 do
			sim.As(p).Push.Fire({ a = n, b = 0 })
		end
		local cs = Harness.Client(sim, p).Client
		expect(cs.Rel._PackMs).never.toBeNil()
		local charge = cs.Rel._PackMs.Record.Payload.C2S.HeapCharge
		expect(charge > 1).toBe(true)
		-- Change only the mirror, so an unrelated server limit cannot cause a drop.
		cs.Mirror.Heap.Cap, cs.Mirror.Heap.Tokens = charge - 1, charge - 1
		sim.Run(2)
		expect(seen).toEqual({ 1, 2 })
	end)
end
