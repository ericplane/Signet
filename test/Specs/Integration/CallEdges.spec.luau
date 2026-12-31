--!nonstrict
-- These calls cover cancellation on a quiet connection, short InvokeClient timeouts and
-- duplicates waiting on a failed idempotent call.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("CallEdges", {
	Down = Net.ToClient(t.U8),
	Open = Net.ToClient(t.U8),
	Up = Net.ToServer(t.U8),
	Read = Net.Call(t.U8, t.U8),
	Write = Net.Call(t.U8, t.U8, { Idempotent = true }),
	Ask = Net.CallClient(t.U8, t.U8),
	Gold = Net.Value(t.U16),
})

for _, mode in Harness.Modes do
	describe("Server cancel (Mode " .. mode .. ")", function()
		local function loop()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local p = sim.Players[1]
			return sim, p, sim.As(p)
		end

		it("a server cancel reaches a waiting client on an otherwise quiet connection", function()
			local sim, p, c = loop()
			local token, ctx, parked, result = Net.CancelToken()
			c.Ask.Handle(function(v, context)
				ctx, parked = context, coroutine.running()
				coroutine.yield()
				return v
			end)
			sim.Spawn(function()
				result = sim.Server.Ask.Try(p, 1, { Cancel = token })
			end)
			sim.Step(5)
			expect(ctx.Cancelled).toBe(false)
			token:Cancel()
			sim.Step(5)
			expect(result.Error).toBe("Cancelled")
			coroutine.resume(parked)
			expect(ctx.Cancelled).toBe(true)
		end)
	end)
end

local EdgeBundle = Net.Define("CallEdgesMore", {
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 10 }),
	Save = Net.Call(t.U8, t.U8, { Idempotent = true }),
	Buy = Net.Call(t.U8, t.U8, { Idempotent = true, InFlight = 1 }),
})

describe("Call edges", function()
	it("a call to a client respects a short timeout while its handler waits", function()
		local sim = track.Loopback(EdgeBundle, { Mode = "Integrity" })
		local p = sim.Players[1]
		local parked
		sim.As(p).Ask.Handle(function(v)
			parked = coroutine.running()
			coroutine.yield()
			return v
		end)
		local options = { Timeout = 0.4 }
		local answer
		sim.Spawn(function()
			answer = sim.Server.Ask.Try(p, 2, options)
		end)
		sim.Run(1.5)
		expect(parked ~= nil).toBe(true)
		coroutine.resume(parked)
		expect(options).toEqual({ Timeout = 0.4 })
		expect(answer).toEqual({ Ok = false, Error = "Timeout" })
	end)

	it("a retry with the same Key waits for the running call, also at InFlight = 1", function()
		local sim = track.Loopback(EdgeBundle, { Mode = "Off" })
		local c = sim.As(sim.Players[1])
		local parked, runs = nil, 0
		sim.Server.Buy.Handle(function(_, v)
			runs += 1
			parked = coroutine.running()
			coroutine.yield()
			return v + 1
		end)
		expect(sim.Await(function()
			return c.Buy.Try(3, { Key = "one", Timeout = 0.1 })
		end)).toEqual({ Ok = false, Error = "Timeout" })
		local retry
		sim.Spawn(function()
			retry = c.Buy.Try(3, { Key = "one" })
		end)
		sim.Run(0.5)
		expect(retry).toBeNil()
		coroutine.resume(parked)
		sim.Step(5)
		expect(retry).toEqual({ Ok = true, Value = 4 })
		expect(runs).toBe(1)
	end)

	it("the parked duplicate of a failed call receives HandlerError immediately", function()
		local sim = track.Loopback(EdgeBundle, { Mode = "Off" })
		local c = sim.As(sim.Players[1])
		local parked, runs = nil, 0
		sim.Server.Save.Handle(function()
			runs += 1
			parked = coroutine.running()
			coroutine.yield()
			error("not saved")
		end)
		local results = {}
		for i = 1, 2 do
			sim.Spawn(function()
				results[i] = c.Save.Try(3, { Key = "same" }).Error
			end)
		end
		sim.Step(4)
		expect(runs).toBe(1)
		coroutine.resume(parked)
		sim.Step(5)
		expect(results).toEqual({ "HandlerError", "HandlerError" })
		expect(Harness.PlayerState(sim, sim.Players[1]).RpcInFlight).toBe(0)
	end)
end)
