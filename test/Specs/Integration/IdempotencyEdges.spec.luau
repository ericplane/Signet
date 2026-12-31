--!nonstrict
-- Idempotent calls can outlive a stored result, fill every slot, wait in vain for a
-- handler or lose their player while the handler yields.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Signet = ReplicatedStorage.Packages.Signet
local Idempotency = require(Signet.Rpc.Idempotency)
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("RpcIdemEdges", {
	Buy = Net.Call(t.U16, t.U16, { Idempotent = true, Timeout = 5 }),
	Slow = Net.Call(t.U8, t.U8, { Timeout = 10, CancelOnTimeout = true }),
	Tell = Net.CallClient(t.U8, t.U8),
})

describe("idempotent calls", function()
	it("evicts an expired Done record on direct Lookup at exact now == Expires without waiting for Sweep", function()
		local sim = track.Loopback(Bundle)
		local p = sim.Players[1]
		local c = sim.As(p)
		local runs = 0
		sim.Server.Buy.Handle(function(_player, n)
			runs += 1
			return n + runs
		end)

		local first = sim.Await(function()
			return c.Buy.Try(10, { Key = "exp-key" })
		end)
		expect(first.Ok).toBe(true)
		expect(first.Value).toBe(11)
		expect(runs).toBe(1)

		local serverRt = Harness.Server(sim)
		local ps = serverRt.PlayerStates[p]
		local ms = serverRt.DefinesByName.RpcIdemEdges.Members[1]
		-- Lookup must evict at the exact deadline without help from Sweep or Expire.
		local stBefore, rec = Idempotency.Lookup(serverRt, ps, ms, "exp-key")
		expect(stBefore).toBe("Done")
		expect(rec).never.toBeNil()
		rec.Expires = serverRt.Clock.Now()
		local stAtExact = Idempotency.Lookup(serverRt, ps, ms, "exp-key")
		expect(stAtExact).toBe("New")
		expect(ps.IdemCount).toBe(0)

		-- Idempotency.Expire must also evict when Expires equals the current time.
		local r2 = Idempotency.Begin(serverRt, ps, ms, "exp-sweep")
		Idempotency.Finish(serverRt, ps, r2, 0, nil, 0, nil)
		r2.Expires = serverRt.Clock.Now()
		Idempotency.Expire(serverRt, ps, serverRt.Clock.Now())
		expect(ps.IdemCount).toBe(0)
	end)

	it("returns Busy when all 64 Idempotency slots are Running", function()
		local sim = track.Loopback(Bundle)
		local p = sim.Players[1]
		local c = sim.As(p)
		sim.Server.Buy.Handle(function(_player, n)
			return n
		end)

		local serverRt = Harness.Server(sim)
		local ps = serverRt.PlayerStates[p]
		local ms = serverRt.DefinesByName.RpcIdemEdges.Members[1]
		for i = 1, 64 do
			Idempotency.Begin(serverRt, ps, ms, "busy-" .. i)
		end

		local res = sim.Await(function()
			return c.Buy.Try(7, { Key = "busy-65" })
		end)
		expect(res.Ok).toBe(false)
		expect(res.Error).toBe("Busy")
	end)

	it("cleans up an idempotent waiting call on NoHandler expiry so a later retry succeeds", function()
		local sim = track.Loopback(Bundle)
		local p = sim.Players[1]
		local c = sim.As(p)

		-- Without a handler the call waits the five seconds of RpcNoHandlerWait before
		-- returning NoHandler.
		local first = sim.Await(function()
			return c.Buy.Try(20, { Key = "wait-key" })
		end)
		expect(first.Ok).toBe(false)
		expect(first.Error).toBe("NoHandler")

		-- Once a handler connects, a retry with the same Key must run without waiting
		-- on the expired call.
		sim.Server.Buy.Handle(function(_player, n)
			return n + 1
		end)
		local second = sim.Await(function()
			return c.Buy.Try(20, { Key = "wait-key" })
		end)
		expect(second.Ok).toBe(true)
		expect(second.Value).toBe(21)
	end)

	it("cancels a yielding CancelOnTimeout handler thread when the calling player leaves", function()
		local sim = track.Loopback(Bundle)
		local p = sim.Players[1]
		local c = sim.As(p)

		local handlerThread: thread? = nil
		local completed = false
		local serverRt = Harness.Server(sim)
		sim.Server.Slow.Handle(function(_player, n)
			handlerThread = coroutine.running()
			serverRt.Scheduler.Wait(5)
			completed = true
			return n
		end)

		local co = coroutine.create(function()
			c.Slow.Try(9)
		end)
		coroutine.resume(co)
		sim.Step(6)
		expect(handlerThread).never.toBeNil()
		expect(coroutine.status(handlerThread :: thread)).toBe("suspended")

		sim.RemovePlayer(p)
		sim.Step(4)
		expect(coroutine.status(handlerThread :: thread)).toBe("dead")
		expect(completed).toBe(false)
	end)
end)

describe("call.Key", function()
	it("is the key the client sent, also for a call that waited for its handler", function()
		local sim = track.Loopback(Bundle)
		local c = sim.As(sim.Players[1])
		local keys = {}
		local early
		task.spawn(function()
			early = c.Buy.Try(1, { Key = "order-1" })
		end)
		sim.Step(4)
		sim.Server.Buy.Handle(function(_player, n, call)
			table.insert(keys, call.Key)
			return n
		end)
		sim.Step(4)
		expect(early.Ok).toBe(true)
		-- The repeated key must reuse the answer without running the handler again.
		for _, key in { "order-2", "order-2", string.rep("k", 64), "k\195\169y\0" } do
			local reply = sim.Await(function()
				return c.Buy.Try(2, { Key = key })
			end)
			expect(reply).toEqual({ Ok = true, Value = 2 })
		end
		expect(keys).toEqual({ "order-1", "order-2", string.rep("k", 64), "k\195\169y\0" })
	end)

	it("is nil for every other call", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local seen = {}
		sim.Server.Slow.Handle(function(_player, n, call)
			seen.Server = { call.Key == nil, type(call.Deadline), call.Cancelled }
			return n
		end)
		sim.As(alice).Tell.Handle(function(n, call)
			seen.Client = { call.Key == nil, type(call.Deadline), call.Cancelled }
			return n
		end)
		sim.Await(function()
			return sim.As(alice).Slow.Try(1)
		end)
		sim.Await(function()
			return sim.Server.Tell.Try(alice, 1)
		end)
		expect(seen).toEqual({ Server = { true, "number", false }, Client = { true, "number", false } })
	end)

	it("is never text a DataStore refuses: such a request is struck and not run", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local ran = 0
		sim.Server.Buy.Handle(function(_player, n)
			ran += 1
			return n
		end)
		sim.ForgeCall(alice, "Buy", "a\255b", 7)
		sim.Step(3)
		expect(ran).toBe(0)
		expect(#sim.Violations(alice)).toBe(1)
		sim.ForgeCall(alice, "Buy", "a\195\169b", 7)
		sim.Step(3)
		expect(ran).toBe(1)
		expect(#sim.Violations(alice)).toBe(1)
	end)
end)
