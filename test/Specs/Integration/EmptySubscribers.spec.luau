--!nonstrict
-- Members can share empty subscriber lists until the first Wait, On or Guard needs a
-- private list.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local sims = Harness.Tracker()
afterEach(sims.Cleanup)

describe("Empty subscriber lists", function()
	it("shares empty lists, detaches on first Wait, On and Guard and delivers independently", function()
		local features = Net.Define("ReceiverEmpty", {
			First = Net.ToServer(Net.T.U8),
			Second = Net.ToServer(Net.T.U8),
		}, { Audience = "Everyone" })
		local sim = sims.Loopback(features, { Mode = "Off" })
		local rt = sim._ServerRuntime
		local both = rt.DefinesByName.ReceiverEmpty.Members
		local first, second = both[1], both[2]
		expect(first.Listeners == second.Listeners).toBe(true)
		expect(first.Guards == second.Guards).toBe(true)
		expect(first.Waiters == second.Waiters).toBe(true)
		local got = {}
		sim.Spawn(function()
			local _, x = sim.Server.First.Wait()
			table.insert(got, x)
		end)
		sim.Server.Second.Guard(function(_, x)
			return x > 1
		end)
		sim.Server.Second.On(function(_, x)
			table.insert(got, x)
		end)
		expect(first.Listeners ~= second.Listeners).toBe(true)
		expect(first.Guards ~= second.Guards).toBe(true)
		expect(first.Waiters ~= second.Waiters).toBe(true)
		local client = sim.As(sim.Players[1])
		client.Second.Fire(1)
		client.First.Fire(5)
		client.Second.Fire(7)
		sim.Step()
		expect(got).toEqual({ 5, 7 })
	end)
end)
