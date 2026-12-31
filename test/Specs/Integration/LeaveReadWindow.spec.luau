--!nonstrict
-- After departure, the first SetFor of each value starts a 30-second read window.
-- Further writes within that window keep its original deadline.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local it, expect = JestGlobals.it, JestGlobals.expect
local t = Net.T

local Bundle = Net.Define("LeaveReadWindow", {
	Coins = Net.Value(t.U8),
	Gems = Net.Value(t.U8),
	Bag = Net.Value(t.Map(t.U8, t.U8, 8), { Delta = true }),
})

it("a departed player's first SetFor of a value is kept 30 s from that call", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 1 })
	local alice = sim.Players[1]
	sim.Server.Coins.SetFor(alice, 4)
	sim.Step(2)
	sim.RemovePlayer(alice)
	sim.Run(25)
	sim.Server.Gems.SetFor(alice, 7) -- first Gems write 25 seconds after leaving
	sim.Server.Bag.SetFor(alice, { [1] = 2 })
	sim.Run(10) -- 35 seconds after leaving and 10 after the writes
	-- The Coins value Alice left with has had its 30 seconds.
	expect(sim.Server.Coins.GetFor(alice)).toBe(0)
	expect(sim.Server.Gems.GetFor(alice)).toBe(7)
	expect(sim.Server.Bag.GetFor(alice)[1]).toBe(2)
	sim.Run(25)
	expect(sim.Server.Gems.GetFor(alice)).toBe(0)
	expect(sim.Server.Bag.GetFor(alice)[1]).toBe(nil)
	sim.Destroy()
end)

it("a SetFor long after the leave is kept 30 s too, and a second one does not extend it", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 1 })
	local alice = sim.Players[1]
	sim.RemovePlayer(alice)
	sim.Run(40)
	sim.Server.Coins.SetFor(alice, 5)
	sim.Run(20)
	-- Changing Coins keeps the first write's 30-second deadline.
	sim.Server.Coins.SetFor(alice, 6)
	-- The first Gems write starts a separate 30 seconds.
	sim.Server.Gems.SetFor(alice, 9)
	sim.Run(15)
	expect(sim.Server.Coins.GetFor(alice)).toBe(0)
	expect(sim.Server.Gems.GetFor(alice)).toBe(9)
	sim.Run(20)
	expect(sim.Server.Gems.GetFor(alice)).toBe(0)
	sim.Destroy()
end)

it("two first calls half a second apart keep 30 s each", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 1 })
	local alice = sim.Players[1]
	sim.RemovePlayer(alice)
	sim.Run(3)
	sim.Server.Coins.SetFor(alice, 5)
	sim.Run(0.5)
	sim.Server.Gems.SetFor(alice, 7)
	sim.Run(29.75)
	expect({ sim.Server.Coins.GetFor(alice), sim.Server.Gems.GetFor(alice) }).toEqual({ 0, 7 })
	sim.Run(0.5)
	expect(sim.Server.Gems.GetFor(alice)).toBe(0)
	sim.Destroy()
end)
