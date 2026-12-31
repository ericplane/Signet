--!nonstrict
-- A server stall must leave the guard clock current enough to accept a fresh client
-- timestamp.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationServerStallTime", {
	Stamp = Net.ToServer(t.Timestamp),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("server stall timestamp and guard clock", function()
	for _, mode in Harness.Modes do
		it("advances ServerTime past the last Heartbeat after a server stall in " .. mode, function()
			local sim = track.Loopback(Bundle, {
				Mode = mode,
				Config = { Server = { MaxRewind = 1.0 } },
			})
			local alice = sim.Players[1]
			sim.Run(0.5)
			local guardNow: number? = nil
			local gotStamp: number? = nil
			local realNow: number? = nil
			sim.Server.Stamp.Guard(function(_, _, ctx)
				guardNow = ctx.Now
				return true
			end)
			sim.Server.Stamp.On(function(_, ts)
				gotStamp = ts
				realNow = sim.ServerNet.Now()
			end)
			-- Stall the server for 2 s while the client sends a fresh timestamp just as
			-- the server wakes.
			local frames = 120
			sim.Stall(frames)
			for f = 1, frames do
				if f == frames then
					sim.As(alice).Stamp.Fire(sim.ClientNet(alice).Now())
				end
				sim.Run(1 / 60)
			end
			sim.Run(0.2)
			expect(guardNow).never.toBeNil()
			expect(gotStamp).never.toBeNil()
			expect(realNow).never.toBeNil()
			expect(math.abs((guardNow :: number) - (realNow :: number)) < 0.2).toBe(true)
			expect(math.abs((gotStamp :: number) - (realNow :: number)) < 0.2).toBe(true)
		end)
	end
end)
