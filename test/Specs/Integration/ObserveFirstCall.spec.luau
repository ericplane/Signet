--!nonstrict
-- Observe runs even the first callback on a listener thread. An error there is logged
-- and the caller still gets the connection.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("ObserveFirstCall", {
	Lives = Net.Value(t.U8, { Default = 3 }),
})

describe("Observe", function()
	it("hands back its connection when the first call throws", function()
		local sim = track.Loopback(Bundle, { Players = 1 })
		local client = sim.As(sim.Players[1])
		local calls = 0
		local ok, connection = pcall(client.Lives.Observe, function()
			calls += 1
			if calls == 1 then
				error("the HUD is not built yet")
			end
		end)
		expect(calls).toBe(1)
		-- The observer stays connected after an error, so the game needs a way to
		-- disconnect it.
		expect(ok).toBe(true)
		expect(type(connection)).toBe("table")
		connection:Disconnect()
		sim.Server.Lives.Set(2)
		sim.Step(3)
		expect(client.Lives.Get()).toBe(2)
		expect(calls).toBe(1)
	end)
end)

local YieldBundle = Net.Define("ObserveFirstCallYield", {
	Round = Net.Value(t.U16, { Default = 5 }),
})

describe("Values.Observe runs initial call on a runner thread and isolates errors", function()
	it("returns connection immediately when initial callback yields", function()
		local sim = track.Loopback(YieldBundle)
		local alice = sim.Players[1]
		local caller = nil
		local cbThread = nil
		local parked = nil
		local conn = nil

		-- A separate coroutine lets the test detect a yield in the caller without
		-- leaving Jest waiting for it.
		local co = coroutine.create(function()
			caller = coroutine.running()
			conn = sim.As(alice).Round.Observe(function()
				cbThread = coroutine.running()
				parked = cbThread
				coroutine.yield()
			end)
		end)
		local ok, err = coroutine.resume(co)
		expect(ok).toBe(true)
		expect(err).toBeNil()
		local callerFinished = coroutine.status(co) == "dead"
		if parked ~= nil and coroutine.status(parked) == "suspended" then
			pcall(coroutine.resume, parked)
		end
		if conn ~= nil then
			conn:Disconnect()
		end
		expect(callerFinished).toBe(true)
		expect(conn).never.toBeNil()
		expect(cbThread).never.toBe(caller)
	end)

	it("isolates a throwing initial callback and still returns a working connection", function()
		local sim = track.Loopback(YieldBundle)
		local alice = sim.Players[1]
		local calls = 0
		local ok, conn = pcall(sim.As(alice).Round.Observe, function()
			calls += 1
			if calls == 1 then
				error("initial boom")
			end
		end)

		expect(ok).toBe(true)
		expect(conn).never.toBeNil()
		conn:Disconnect()
		sim.Server.Round.Set(6)
		sim.Step(3)
		expect(calls).toBe(1)
	end)
end)
