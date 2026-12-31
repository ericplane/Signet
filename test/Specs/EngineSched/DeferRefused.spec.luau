--!nonstrict
-- The Heartbeat uses task.defer to flush at the end of the frame. If scheduling throws,
-- a later Heartbeat must retry.
local RS = game:GetService("ReplicatedStorage")
local AIR = require(RS.Packages.Signet.Sched.Stream).Air
local Jest = require(RS.DevPackages.JestGlobals)
local Test = require(RS.DevPackages.SignetTest)
local Mock = require(RS.DevPackages.SignetTest.MockNet)
local Net = require(RS.Packages.Signet)
local describe, it, expect = Jest.describe, Jest.it, Jest.expect
local bundle = Net.Define("ServerDeferCheck", {
	Ready = Net.ToClient(Net.T.U8),
}, { Audience = "Everyone" })

describe("a flush whose defer is refused", function()
	for _, case in { { "Off", false }, { "Off", true }, { "Integrity", false }, { "Integrity", true } } do
		local mode, resting = case[1], case[2]
		it(`retries a rejected enqueue at the next Heartbeat ({mode}, resting {resting})`, function()
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 1, Seed = 7 })
			sim.Step(10)
			local rt = sim._ServerRuntime
			for _ = 1, 120 do
				if not rt.Sched.Air[AIR.RESTING] then
					Mock.Step(sim._MockNet)
				end
			end
			expect(rt.Sched.Air[AIR.RESTING]).toBe(true)
			rt.Sched.Air[AIR.RESTING] = resting
			local got = {}
			sim.As(sim.Players[1]).Ready.On(function(value)
				table.insert(got, value)
			end)
			local old, errors = rt.Scheduler.Defer, 0
			rt.Scheduler.Defer = function(th, ...)
				if th == rt.Sched.Thread then
					errors += 1
					error("scheduler failed before accepting the thread")
				end
				return old(th, ...)
			end
			local frame = rt.Frame
			sim.Server.Ready.Fire(sim.Players[1], 17)
			pcall(Mock.Step, sim._MockNet)
			rt.Scheduler.Defer = old
			-- A resting server tries twice, once on the send and once on the Heartbeat.
			expect(errors).toBe(if resting then 2 else 1)
			expect(rt.Frame).toBe(frame)
			for _ = 1, 6 do
				Mock.Step(sim._MockNet)
			end
			expect(rt.Frame).toBe(frame + 6)
			expect(got).toEqual({ 17 })
			sim.Destroy()
		end)
	end
end)
