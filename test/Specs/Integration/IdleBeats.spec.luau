--!nonstrict
-- An idle realm wakes twice a second to run its timers and safety pass together.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local TTL = require(ReplicatedStorage.Packages.Signet.Core.Defaults).Caps.IdempotencyTtlMin

local Bundle = Net.Define("IntegrationIdleBeats", {
	Hit = Net.Duplex(t.U16),
	Buy = Net.Call(t.U8, t.U8, { Idempotent = true }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- Count calls to Beat so a quiet Heartbeat that skips it adds nothing.
local function count(rt)
	local n, real = 0, rt.Sched.Beat
	rt.Sched.Beat = function(...)
		n += 1
		return real(...)
	end
	return function()
		local was = n
		n = 0
		return was
	end
end

describe("the wakeups of an idle realm", function()
	for _, mode in Harness.Modes do
		it(`are two a second once the join has settled ({mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice = sim.Players[1]
			-- Wait past the 30 seconds in which a client can still ask for a define.
			sim.Run(32)
			local server, client = count(Harness.Server(sim)), count(sim._ClientRuntime(alice))
			sim.Step(300)
			expect(server() <= 10).toBe(true)
			expect(client() <= 10).toBe(true)
			-- After traffic stops the safety pass should fall back in
			-- step with the timers.
			for i = 1, 7 do
				sim.Server.Hit.Fire(alice, i)
				sim.As(alice).Hit.Fire(i)
				sim.Step(i)
			end
			sim.Step(60)
			server()
			client()
			sim.Step(300)
			expect(server() <= 10).toBe(true)
			expect(client() <= 10).toBe(true)
		end)
	end

	it("come back to that when the last idempotent answer has expired", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local alice = sim.Players[1]
		sim.Server.Buy.Handle(function(_, id)
			return id
		end)
		sim.Run(32)
		local got = nil
		sim.Spawn(function()
			got = sim.As(alice).Buy.Invoke(3, { Key = "once" })
		end)
		sim.Step(10)
		expect(got).toBe(3)
		local rt = Harness.Server(sim)
		expect((next(rt.Rpc.Idem))).never.toBeNil()
		sim.Run(TTL + 2)
		expect((next(rt.Rpc.Idem))).toBeNil()
		local server = count(rt)
		sim.Step(300)
		expect(server() <= 10).toBe(true)
	end)
end)
