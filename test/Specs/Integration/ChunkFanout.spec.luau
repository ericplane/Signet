--!nonstrict
-- Chunk = true applies to every send verb, not only Fire and FireAll.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("ChunkFanout", {
	Items = Net.ToClient(t.Array(t.U16, 2000), { Delivery = "Unreliable", Chunk = true }),
	Flags = Net.ToClient(t.Array(t.Bool, 20000), { Delivery = "Unreliable", Chunk = true }),
})

describe("Chunk = true across fan-out verbs", function()
	it("chunks large arrays for FireList, FireExcept, FireFilter and FireGroup", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local big = {}
		for i = 1, 600 do
			big[i] = i
		end

		local total = 0
		sim.As(alice).Items.On(function(chunk)
			total += #chunk
		end)

		local group = sim.ServerNet.Group("Group")
		group:Add(alice)

		sim.Server.Items.FireList({ alice }, big)
		sim.Step(2)
		expect(total).toBe(600)

		total = 0
		sim.Server.Items.FireExcept(bob, big)
		sim.Step(2)
		expect(total).toBe(600)

		total = 0
		sim.Server.Items.FireFilter(function(p)
			return p == alice
		end, big)
		sim.Step(2)
		expect(total).toBe(600)

		total = 0
		sim.Server.Items.FireGroup(group, big)
		sim.Step(2)
		expect(total).toBe(600)
	end)

	it("chunks a large array of booleans for FireAll, the second time too", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local sizes, total = {}, 0
		sim.As(sim.Players[1]).Flags.On(function(chunk)
			table.insert(sizes, #chunk)
			total += #chunk
		end)
		for round = 1, 2 do
			sim.Server.Flags.FireAll(table.create(20000, true))
			sim.Step(2)
			expect(total).toBe(round * 20000)
			expect(#sizes > round).toBe(true)
		end
	end)
end)
