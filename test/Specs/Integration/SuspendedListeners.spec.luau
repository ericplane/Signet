--!nonstrict
-- A listener that yields occupies a suspended slot until the thread ends, even if it
-- ends in error.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("SuspendedListeners", {
	Work = Net.ToServer(t.U8, { RateLimit = { PerSecond = 200, Burst = 200 } }),
	Slow = Net.Call(t.U8, t.U8, { Timeout = 0.2, CancelOnTimeout = true }),
})

describe("SuspendedListeners accounting on post-yield error and Waiting CancelOnTimeout", function()
	it("does not leak SuspendedListeners when a yielded listener throws after resuming", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local alice = sim.Players[1]
		local ps = Harness.PlayerState(sim, alice)
		local shouldThrow = true
		local parked = {}
		local succeeded = 0

		sim.Server.Work.On(function()
			table.insert(parked, coroutine.running())
			coroutine.yield()
			if shouldThrow then
				error("post-yield failure")
			end
			succeeded += 1
		end)

		for i = 1, 65 do
			sim.As(alice).Work.Fire(i)
		end
		sim.Step(3)
		for _, co in parked do
			pcall(coroutine.resume, co)
		end
		table.clear(parked)

		-- After 65 errors following a yield, a healthy event must still find a free
		-- slot.
		shouldThrow = false
		sim.As(alice).Work.Fire(99)
		sim.Step(3)
		for _, co in parked do
			pcall(coroutine.resume, co)
		end

		expect(succeeded).toBe(1)
		expect(ps.SuspendedListeners).toBe(0)
	end)

	it(
		"CancelOnTimeout on a Waiting-spawned call does not decrement an unrelated listener's SuspendedListeners",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Off" })
			local alice = sim.Players[1]
			local ps = Harness.PlayerState(sim, alice)
			local parkedWork = nil

			sim.Server.Work.On(function()
				parkedWork = coroutine.running()
				coroutine.yield()
			end)

			-- Keep one Work listener suspended so cancellation cannot silently free the
			-- wrong slot.
			sim.As(alice).Work.Fire(1)
			sim.Step(2)
			expect(ps.SuspendedListeners).toBe(1)

			-- Invoke Slow before Handle to put the call in state.Waiting.
			local callRes
			sim.Spawn(function()
				callRes = sim.As(alice).Slow.Try(1)
			end)
			sim.Step(2)

			-- A late Handle starts the waiting call through Scheduler.Spawn outside the
			-- Dispatch runner.
			sim.Server.Slow.Handle(function()
				coroutine.yield()
				return 0
			end)
			-- Allow CancelOnTimeout its 0.2 seconds plus the timeout allowance.
			sim.Run(1)

			expect(callRes).toEqual({ Ok = false, Error = "Timeout" })
			-- Only Work should still occupy a suspended slot.
			expect(ps.SuspendedListeners).toBe(1)
			coroutine.resume(parkedWork)
			expect(ps.SuspendedListeners).toBe(0)
		end
	)
end)

local ErrorBundle = Net.Define("SuspendedListenersErrors", {
	Read = Net.Call(t.U8, t.U8),
	Move = Net.ToClient({ id = t.U8, n = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
	Blob = Net.ToServer(t.Buffer(8192)),
	Up = Net.ToServer(t.U8),
})

local TimeoutBundle = Net.Define("SuspendedListenersTimeout", {
	Gold = Net.Value(t.U16, { Default = 0 }),
	Read = Net.Call(t.U8, t.U8, { Timeout = 1, CancelOnTimeout = true }),
	Write = Net.Call(t.U8, t.U32, { Idempotent = true }),
	Move = Net.ToClient({ id = t.U8, n = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
	Pulse = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Up = Net.ToServer(t.U8),
})

describe("Suspended listener slots", function()
	it("repeated errors after resumption cannot lock a player out", function()
		local sim = track.Loopback(ErrorBundle, { Mode = "Off" })
		local p = sim.Players[1]
		local c = sim.As(p)
		local thread, value
		sim.Server.Up.On(function(_, n)
			if n == 65 then
				value = n
				return
			end
			thread = coroutine.running()
			coroutine.yield()
			error("after wait")
		end)
		for i = 1, 64 do
			thread = nil
			c.Up.Fire(i)
			Harness.Frames(sim, 4)
			expect(thread ~= nil).toBe(true)
			coroutine.resume(thread)
		end
		c.Up.Fire(65)
		Harness.Frames(sim, 4)
		expect(value).toBe(65)
	end)

	it("a late handler timeout keeps the unrelated listener charged", function()
		local sim = track.Loopback(TimeoutBundle, { Mode = "Off" })
		local p = sim.Players[1]
		local c = sim.As(p)
		local ps = Harness.PlayerState(sim, p)
		local runner
		sim.Server.Up.On(function()
			runner = coroutine.running()
			coroutine.yield()
		end)
		c.Up.Fire(1)
		sim.Step(2)
		expect(ps.SuspendedListeners).toBe(1)
		sim.Spawn(function()
			c.Read.Try(2)
		end)
		sim.Step(2)
		local late
		sim.Server.Read.Handle(function(_, v)
			late = coroutine.running()
			coroutine.yield()
			return v
		end)
		expect(late ~= nil).toBe(true)
		sim.Run(1.5)
		expect(coroutine.status(late)).toBe("dead")
		expect(ps.SuspendedListeners).toBe(1)
		coroutine.resume(runner)
		expect(ps.SuspendedListeners).toBe(0)
	end)
end)
