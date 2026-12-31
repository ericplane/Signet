--!nonstrict
-- A departing player cannot stay in a group. A final Value override remains readable
-- for 30 seconds.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Internal = Harness.Internal

local Bundle = Net.Define("LeavingPlayer", {
	Note = Net.ToClient(t.U8),
	Lives = Net.Value(t.U8, { Default = 3 }),
})

describe("A leaving player", function()
	it("is not left in a group that an OnRemoved callback moves them to", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local red = sim.ServerNet.Group("LeavingPlayerRed")
		local lobby = sim.ServerNet.Group("LeavingPlayerLobby")
		-- The game normally sends departing red team members back to the lobby.
		red:OnRemoved(function(player)
			lobby:Add(player)
		end)
		red:Add(alice)
		red:Add(bob)
		red:Remove(bob)
		expect(lobby:Has(bob)).toBe(true)
		expect(lobby:Count()).toBe(1)
		sim.RemovePlayer(alice)
		sim.Step(2)
		expect(red:Count()).toBe(0)
		expect(lobby:Has(alice)).toBe(false)
		expect(lobby:Count()).toBe(1)
		expect(#lobby:Players()).toBe(1)
	end)

	it("keeps a Value override set for them by the game's own PlayerRemoving handler for 30 s only", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice = sim.Players[1]
		sim.OnPlayerRemoving(function(player)
			sim.Server.Lives.SetFor(player, 0) -- mark the departing player dead
		end)
		sim.RemovePlayer(alice)
		sim.Step(2)
		expect(sim.Server.Lives.GetFor(alice)).toBe(0)
		sim.Run(31)
		local server = Harness.Server(sim)
		local ms = Internal.Runtime.Member(server, Internal.BundleRecord(Bundle).ByPath.Lives)
		-- The entry holds a buffer that Jest cannot print, so compare with nil
		-- directly.
		expect(ms.Value.PerPlayer[alice] == nil).toBe(true)
	end)

	it("is not left in a group by the game's own PlayerRemoving handler", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice = sim.Players[1]
		local gone = sim.ServerNet.Group("LeavingPlayerGone")
		sim.OnPlayerRemoving(function(player)
			gone:Add(player)
		end)
		sim.RemovePlayer(alice)
		sim.Step(2)
		expect(gone:Count()).toBe(0)
	end)
end)
