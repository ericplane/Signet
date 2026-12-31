--!nonstrict
-- Values and overrides can share a table through Stock.SetFor(player, Stock.Get()).
-- Patching one must leave the others unchanged.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local map = t.Map(t.U8, t.U16, 128)
local Bundle = Net.Define("SharedMaps", {
	Stock = Net.Value(map, { Delta = true, OnInvalid = "Error" }),
	Other = Net.Value(map, { Delta = true, OnInvalid = "Error" }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- When dense is true the last Set changes every row, so the next patch reads the whole
-- map.
local function start(dense: boolean)
	local sim = track.Loopback(Bundle, { Players = 3, Mode = "Off" })
	local stock = sim.Server.Stock
	stock.Set(table.create(32, 2))
	if dense then
		stock.Set(table.create(32, 3))
	end
	stock.Patch({ [1] = 7 })
	sim.Step(3)
	return sim, stock, if dense then 3 else 2
end

for _, dense in { false, true } do
	describe(if dense then "after a dense Set" else "after a sparse Set", function()
		for _, scope in { "player", "group" } do
			it(`a patch of a {scope}'s override does not reach the others`, function()
				local sim, stock, was = start(dense)
				local p, q, r = sim.Players[1], sim.Players[2], sim.Players[3]
				if scope == "player" then
					stock.SetFor(p, stock.Get())
					sim.Step(3)
					stock.PatchFor(p, { [5] = 555 })
				else
					local group = sim.ServerNet.Group("Reds")
					group:Add(p)
					stock.SetForGroup(group, stock.Get())
					sim.Step(3)
					stock.PatchForGroup(group, { [5] = 555 })
				end
				sim.Step(3)
				stock.PatchFor(q, { [2] = 63 }) -- first patch copies the shared value
				sim.Step(3)
				expect({ stock.Get()[5], stock.GetFor(q)[5], stock.GetFor(p)[5] }).toEqual({ was, was, 555 })
				local function sees(player): number
					return sim.As(player).Stock.Get()[5]
				end
				expect({ sees(p), sees(q), sees(r) }).toEqual({ 555, was, was })
			end)
		end

		it("a patch of everyone's map does not reach an override", function()
			local sim, stock, was = start(dense)
			local p = sim.Players[1]
			stock.SetFor(p, stock.Get())
			stock.Patch({ [5] = 555 })
			sim.Step(3)
			expect({ stock.Get()[5], stock.GetFor(p)[5], sim.As(p).Stock.Get()[5] }).toEqual({ 555, was, was })
		end)

		it("a patch of one value does not reach another value", function()
			local sim, stock, was = start(dense)
			sim.Server.Other.Set(stock.Get())
			stock.Patch({ [5] = 555 })
			sim.Server.Other.Patch({ [6] = 666 })
			sim.Step(3)
			expect({ sim.Server.Other.Get()[5], stock.Get()[6] }).toEqual({ was, was })
			local late = sim.AddPlayer()
			sim.Step(5)
			expect(sim.As(late).Stock.Get()).toEqual(stock.Get())
			expect(sim.As(late).Other.Get()).toEqual(sim.Server.Other.Get())
		end)
	end)
end

it("what a departed player's save reads is its own too", function()
	local sim, stock = start(false)
	local p, q = sim.Players[1], sim.Players[2]
	stock.SetFor(p, { 1, 1, 1, 1, 1, 1 })
	sim.Step(3)
	sim.RemovePlayer(p)
	sim.RemovePlayer(q)
	stock.SetFor(p, stock.Get())
	stock.SetFor(q, stock.Get()) -- first override for this player
	stock.PatchFor(p, { [5] = 555 })
	stock.PatchFor(q, { [5] = 556 })
	stock.Patch({ [6] = 666 })
	expect({ stock.Get()[5], stock.Get()[6] }).toEqual({ 2, 666 })
	expect({ stock.GetFor(p)[5], stock.GetFor(p)[6] }).toEqual({ 555, 2 })
	expect({ stock.GetFor(q)[5], stock.GetFor(q)[6] }).toEqual({ 556, 2 })
end)

it("a table that one value alone holds is patched in place", function()
	local sim = track.Loopback(Bundle, { Mode = "Off" })
	local stock, mine = sim.Server.Stock, { 1, 2, 3 }
	stock.Set(mine)
	stock.Patch({ [2] = 9 }, { 3 })
	stock.Patch({ [1] = 1 }) -- no change
	expect({ stock.Get() == mine, mine[2], mine[3] }).toEqual({ true, 9, nil })
	stock.PatchFor(sim.Players[1], { [1] = 5 })
	local own = stock.GetFor(sim.Players[1])
	stock.PatchFor(sim.Players[1], { [1] = 6 })
	expect({ stock.GetFor(sim.Players[1]) == own, own[1], mine[1] }).toEqual({ true, 6, 1 })
end)
