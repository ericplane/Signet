--!nonstrict
-- The Calls guide gives games that use promises a short function for their calls. It
-- must pass on a call's response, its error and a cancellation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Promise = require(ReplicatedStorage.DevPackages.Promise)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("CallPromise", {
	Double = Net.Call(t.U8, t.U16),
	Late = Net.Call(t.U8, t.U8, { Timeout = 10 }),
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
	Sell = Net.CallArgs(function(item: string, qty: number) end)(t.Bool, t.String(8), t.U8),
	Pick = Net.CallClient(t.U8, t.U8, { Timeout = 10 }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- The function of docs/guide/calls.md.
local function asPromise(call)
	return Promise.new(function(resolve, reject, onCancel)
		local token = Net.CancelToken()
		onCancel(function()
			token:Cancel()
		end)
		local result = call(token)
		if result.Ok then
			resolve(result.Value)
		else
			reject(result.Error)
		end
	end)
end

local function outcome(promise)
	local status = promise:getStatus()
	if status == Promise.Status.Started then
		return { "Started" }
	end
	return { status, select(2, promise:await()) }
end

describe("a call as a promise", function()
	it("resolves with the response and rejects with the error", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local client = sim.As(alice)
		sim.Server.Double.Handle(function(_, n)
			return n * 2
		end)
		sim.Server.Late.Handle(function()
			coroutine.yield()
			return 0
		end)
		sim.Server.Sell.Handle(function(_, item, qty)
			return item == "sword" and qty == 2
		end)
		client.Pick.Handle(function(n)
			return n + 1
		end)
		local doubled = asPromise(function(cancel)
			return client.Double.Try(21, { Cancel = cancel })
		end)
		local late = asPromise(function(cancel)
			return client.Late.Try(1, { Timeout = 0.5, Cancel = cancel })
		end)
		local sold = asPromise(function()
			return client.Sell.Try("sword", 2)
		end)
		local picked = asPromise(function(cancel)
			return sim.Server.Pick.Try(alice, 4, { Cancel = cancel })
		end)
		local unanswered = asPromise(function(cancel)
			return sim.Server.Pick.Try(bob, 4, { Timeout = 0.5, Cancel = cancel })
		end)
		expect(outcome(doubled)).toEqual({ "Started" })
		Harness.StepUntil(sim, function()
			return late:getStatus() ~= Promise.Status.Started and unanswered:getStatus() ~= Promise.Status.Started
		end, 60 * 3, "both timeouts")
		expect(outcome(doubled)).toEqual({ Promise.Status.Resolved, 42 })
		expect(outcome(late)).toEqual({ Promise.Status.Rejected, "Timeout" })
		expect(outcome(sold)).toEqual({ Promise.Status.Resolved, true })
		expect(outcome(picked)).toEqual({ Promise.Status.Resolved, 5 })
		expect(outcome(unanswered)[1]).toBe(Promise.Status.Rejected)
	end)

	it("cancels the call with the promise, and tells the handler on either side", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local contexts, parked = {}, {}
		local function wait(v, ctx)
			table.insert(contexts, ctx)
			table.insert(parked, coroutine.running())
			coroutine.yield()
			return v
		end
		sim.Server.Late.Handle(function(_, v, ctx)
			return wait(v, ctx)
		end)
		sim.As(alice).Pick.Handle(wait)
		local late = asPromise(function(cancel)
			return sim.As(alice).Late.Try(3, { Cancel = cancel })
		end)
		local picked = asPromise(function(cancel)
			return sim.Server.Pick.Try(alice, 7, { Cancel = cancel })
		end)
		local after = late:finally(function() end)
		sim.Step(3)
		expect(#contexts).toBe(2)
		for _, promise in { late, picked } do
			promise:cancel()
			expect(promise:getStatus()).toBe(Promise.Status.Cancelled)
		end
		expect(after:getStatus()).toBe(Promise.Status.Cancelled)
		sim.Step(3)
		expect({ contexts[1].Cancelled, contexts[2].Cancelled }).toEqual({ true, true })
		for _, thread in parked do
			coroutine.resume(thread)
		end
		sim.Step(3)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("rejects with Signet's error when the schema refuses the request", function()
		local sim = track.Loopback(Bundle)
		local client = sim.As(sim.Players[1])
		local refused = asPromise(function(cancel)
			return client.Double.Try(300, { Cancel = cancel })
		end)
		local err = outcome(refused)[2]
		expect(refused:getStatus()).toBe(Promise.Status.Rejected)
		expect(tostring(err)).toContain("CallPromise.Double.Invoke: data: expected integer 0..255 (t.U8), got 300")
	end)
end)
