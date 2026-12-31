--!nonstrict
-- Chunk = true on Fire and FireAll must handle empty arrays the same way as FireList.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("ChunkEmpty", {
	Items = Net.ToClient(t.Array(t.U16, 500), { Delivery = "Unreliable", Chunk = true }),
	NonEmpty = Net.ToClient(
		t.Array(t.U16, 500, { Min = 1 }),
		{ Delivery = "Unreliable", Chunk = true, OnInvalid = "Error" }
	),
})

describe("Chunk = true with empty arrays", function()
	it("delivers an empty array on Fire and FireAll just like FireList", function()
		local sim = track.Loopback(Bundle, { Players = 1 })
		local alice = sim.Players[1]
		local got = {}
		sim.As(alice).Items.On(function(items)
			table.insert(got, #items)
		end)

		sim.Server.Items.Fire(alice, {})
		sim.Server.Items.FireAll({})
		sim.Server.Items.FireList({ alice }, {})
		sim.Step(3)

		expect(got).toEqual({ 0, 0, 0 })
	end)

	it("still validates Min >= 1 on empty arrays for Fire and FireAll", function()
		local sim = track.Loopback(Bundle, { Players = 1 })
		local alice = sim.Players[1]

		expect(function()
			sim.Server.NonEmpty.Fire(alice, {})
		end).toThrow("ChunkEmpty.NonEmpty.Fire")
		expect(function()
			sim.Server.NonEmpty.FireAll({})
		end).toThrow("ChunkEmpty.NonEmpty.FireAll")
		expect(function()
			sim.Server.NonEmpty.FireList({ alice }, {})
		end).toThrow("ChunkEmpty.NonEmpty.FireList")
	end)
end)
