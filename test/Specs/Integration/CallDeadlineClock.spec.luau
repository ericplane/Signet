--!nonstrict
-- CallContext.Deadline uses the same clock as Net.Now().
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("CallDeadlineClock", {
	Ping = Net.Call(t.U8, t.U8, { Timeout = 10 }),
})

describe("CallContext.Deadline is in Net.Now() server time", function()
	it("matches Net.Now() + Timeout when Clock.ServerTime differs from monotonic Clock.Now (as on Roblox)", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		-- Roblox measures uptime and server time from different origins. Here
		-- Clock.Now() is about 1 second and Clock.ServerTime() is about 1.797 billion
		-- seconds since the Unix epoch.
		local origServerTime = serverRt.Clock.ServerTime
		serverRt.Clock.ServerTime = function()
			return origServerTime() + 1797000000
		end

		local seenDeadline, seenNow
		sim.Server.Ping.Handle(function(_, x, call)
			seenDeadline = call.Deadline
			seenNow = sim.ServerNet.Now()
			return x + 1
		end)

		local res = sim.Await(function()
			return sim.As(alice).Ping.Try(5)
		end)
		serverRt.Clock.ServerTime = origServerTime

		expect(res).toEqual({ Ok = true, Value = 6 })
		expect(seenDeadline).never.toBeNil()
		expect(seenDeadline > seenNow).toBe(true)
		expect(math.abs((seenDeadline - seenNow) - 10) < 1).toBe(true)
	end)
end)
