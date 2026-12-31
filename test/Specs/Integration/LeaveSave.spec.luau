--!nonstrict
-- The game must still be able to read a departing player's override in PlayerRemoving
-- whichever handler the engine runs first.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Item = t.Struct({ kind = t.U16, count = t.U16 })
local Bundle = Net.Define("LeaveSave", {
	Inventory = Net.Value(t.Map(t.U32, Item, 4096), { Delta = true }),
	Coins = Net.Value(t.U32),
})

local function overrides(sim, name)
	return Harness.Internal.Runtime.Member(Harness.Server(sim), Harness.Internal.BundleRecord(Bundle).ByPath[name]).Value
end

it("GetFor answers in PlayerRemoving, for a delta map and a plain value", function()
	local sim = track.Loopback(Bundle, { Players = 1 })
	local saved = {}
	sim.OnPlayerRemoving(function(player)
		saved[player.UserId] = { items = sim.Server.Inventory.GetFor(player), coins = sim.Server.Coins.GetFor(player) }
	end)
	local bob = sim.AddPlayer({ UserId = 77 })
	sim.Run(1)
	sim.Server.Inventory.PatchFor(bob, { [5] = { kind = 1, count = 3 } })
	sim.Server.Coins.SetFor(bob, 250)
	sim.Step(3)
	sim.RemovePlayer(bob)
	sim.Step(2)
	expect(saved[77]).toEqual({ items = { [5] = { kind = 1, count = 3 } }, coins = 250 })
	expect(sim.Server.Coins.GetFor(sim.Players[1])).toBe(0)
	local again = sim.AddPlayer({ UserId = 77 })
	sim.Run(1)
	expect(sim.Server.Coins.GetFor(again)).toBe(0)
	expect(sim.As(again).Inventory.Get()).toEqual({})
end)

it("a last write in PlayerRemoving is what GetFor returns, and nothing is kept for long", function()
	local sim = track.Loopback(Bundle, { Players = 2 })
	local bob = sim.Players[2]
	sim.Server.Inventory.PatchFor(bob, { [5] = { kind = 1, count = 3 } })
	sim.Server.Coins.SetFor(bob, 250)
	sim.Step(3)
	sim.RemovePlayer(bob)
	sim.Server.Coins.SetFor(bob, 300)
	sim.Server.Inventory.PatchFor(bob, { [6] = { kind = 2, count = 1 } }, { 5 })
	expect(sim.Server.Coins.GetFor(bob)).toBe(300)
	expect(sim.Server.Inventory.GetFor(bob)).toEqual({ [6] = { kind = 2, count = 1 } })
	sim.Server.Coins.ClearFor(bob)
	expect(sim.Server.Coins.GetFor(bob)).toBe(0)
	sim.Run(20)
	expect(sim.Server.Inventory.GetFor(bob)).toEqual({ [6] = { kind = 2, count = 1 } })
	sim.Run(11)
	expect(sim.Server.Inventory.GetFor(bob)).toEqual({})
	expect(next(overrides(sim, "Inventory").PerPlayer)).toBe(nil)
	expect(next(overrides(sim, "Coins").PerPlayer)).toBe(nil)
end)

it("a first or repeated SetFor after the player left is read back too, for 30 s", function()
	local sim = track.Loopback(Bundle, { Players = 2 })
	local bob = sim.Players[2]
	sim.RemovePlayer(bob)
	sim.Server.Coins.SetFor(bob, 41)
	sim.Server.Coins.SetFor(bob, 42)
	sim.Server.Inventory.PatchFor(bob, { [6] = { kind = 2, count = 1 } })
	expect(sim.Server.Coins.GetFor(bob)).toBe(42)
	expect(sim.Server.Inventory.GetFor(bob)).toEqual({ [6] = { kind = 2, count = 1 } })
	expect(sim.Server.Inventory.Get()).toEqual({})
	sim.Run(31)
	expect(sim.Server.Coins.GetFor(bob)).toBe(0)
	expect(next(overrides(sim, "Inventory").PerPlayer)).toBe(nil)
	expect(next(overrides(sim, "Coins").PerPlayer)).toBe(nil)
end)
