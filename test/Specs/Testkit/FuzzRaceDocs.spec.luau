--!nonstrict
-- The testing guide's Shop example checks purchases during
-- concurrent calls and departures.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local Docs = script.Parent.Parent.Integration.Docs

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Shop = require(Docs.Shop)

-- Keep the guide's exact output so the comparison catches changes
-- to the printed example.
local PRINTOUT = [[SignetTest.Fuzz: Shop.Buy failed (Race) on case 1 of 200, seed 1:
  Check returned false
  1 copy: 1 suspended when the player left; the player left at frame 1 with 1 handler suspended and rejoined
The shrunk case as a spec, ready to paste:
-- SignetTest.Fuzz: Shop.Buy failed (Race) on case 1 of 200, seed 1; shrunk in 2 replays.
-- Check returned false
-- 1 copy: 1 suspended when the player left; the player left at frame 1 with 1 handler suspended and rejoined
it("Shop.Buy: race case 1, seed 1", function()
	-- sim: the sim of the failing run; check, reset: the options it passed
	local player = sim.Players[1]
	SignetTest.Fuzz(sim, "Buy", {
		Cases = { { item = 0, qty = 1 } },
		From = player,
		Race = { Copies = 1, Leave = "MidHandler" },
		Check = check,
		Reset = reset,
	})
end)]]

describe("docs/guide/testing.md Racing your handlers", function()
	-- Send requests together and let a player leave during a purchase to check for
	-- duplicate swords.
	it("Buy never mints swords", function()
		local sim = SignetTest.Loopback(Shop, { Players = 1 })
		local saved: { [number]: { coins: number, swords: number } } = {}
		local sessions: { [Player]: { coins: number, swords: number } } = {}
		sim.OnPlayerAdded(function(player)
			sessions[player] = table.clone(saved[player.UserId] or { coins = 100, swords = 0 })
		end)
		sim.OnPlayerRemoving(function(player)
			saved[player.UserId] = table.clone(sessions[player])
			sessions[player] = nil
		end)
		sim.Server.Buy.Handle(function(player, request)
			local session = sessions[player]
			local price = 10 * request.qty
			if session.coins < price then
				return { Ok = false, Error = "not-enough-coins" }
			end
			-- Charge and grant together before any yield.
			session.coins -= price
			session.swords += request.qty
			-- The simulation clock stands in for a DataStore round trip.
			sim.Wait(0.5)
			return Net.Ok({ coins = session.coins, item = { id = request.item, name = "Sword", rarity = "common" } })
		end)
		SignetTest.Fuzz(sim, "Buy", {
			Race = { Copies = 4, Leave = "MidHandler" },
			Reset = function()
				table.clear(saved)
				for _, player in sim.Players do
					sessions[player] = { coins = 100, swords = 0 }
				end
			end,
			-- The balance must stay non-negative and the swords plus coins must account
			-- for the original 100 coins.
			Check = function(case)
				local session = sessions[case.Player]
				return session.coins >= 0 and session.coins + 10 * session.swords == 100
			end,
		})
		sim.Destroy()
	end)

	it("prints the page's failure when the charge comes after the wait", function()
		local sim = SignetTest.Loopback(Shop, { Players = 1 })
		local saved, sessions = {}, {}
		sim.OnPlayerAdded(function(player)
			sessions[player] = table.clone(saved[player.UserId] or { coins = 100, swords = 0 })
		end)
		sim.OnPlayerRemoving(function(player)
			saved[player.UserId] = table.clone(sessions[player])
			sessions[player] = nil
		end)
		sim.Server.Buy.Handle(function(player, request)
			local session = sessions[player]
			local price = 10 * request.qty
			if session.coins < price then
				return { Ok = false, Error = "not-enough-coins" }
			end
			session.swords += request.qty
			sim.Wait(0.5)
			session.coins -= price
			return Net.Ok({ coins = session.coins, item = { id = request.item, name = "Sword", rarity = "common" } })
		end)
		local function reset()
			table.clear(saved)
			for _, player in sim.Players do
				sessions[player] = { coins = 100, swords = 0 }
			end
		end
		local function check(case)
			local session = sessions[case.Player]
			return session.coins >= 0 and session.coins + 10 * session.swords == 100
		end
		local ok, err = pcall(SignetTest.Fuzz, sim, "Buy", {
			Race = { Copies = 4, Leave = "MidHandler" },
			Reset = reset,
			Check = check,
		})
		expect(ok).toBe(false)
		local text = tostring(err)
		expect(string.sub(text, (string.find(text, "SignetTest.Fuzz: ", 1, true)))).toBe(PRINTOUT)
		local report = SignetTest.Fuzz(sim, "Buy", {
			Race = { Copies = 4, Leave = "MidHandler" },
			Reset = reset,
			Check = check,
			Raise = false,
		})
		-- InFlight = 1 permits only one Buy at a time for each player.
		expect(report.Copies).toBe(1)
		expect(report.Failure.Cause).toBe("Invariant")
		sim.Destroy()
	end)
end)
