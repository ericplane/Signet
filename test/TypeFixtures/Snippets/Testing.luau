--!strict
-- docs/guide/testing.md: the loopback spec, the soak example and the fuzz spec (lune/check-snippets keeps them
-- verbatim)
-- Combat.spec.luau (Jest-Lua in Studio, or under Lune with a Roblox host)
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SignetTest = require(ReplicatedStorage.Packages.SignetTest)
local Combat = require(ReplicatedStorage.Shared.Net.Combat)

it("delivers a hit and rejects garbage", function()
	local sim = SignetTest.Loopback(Combat, { Players = 2, Seed = 7 })
	local alice = sim.Players[1]
	local got = {}
	sim.Server.Hit.On(function(player, hit) table.insert(got, { player, hit.crit }) end)
	local target = workspace:WaitForChild("Baseplate") :: BasePart
	sim.As(alice).Hit.Fire({ target = target, weapon = "sword", charge = 1, crit = true })
	sim.Step() -- one frame: client flush, server gate + dispatch
	expect(got[1][1]).toBe(alice)

	sim.Forge(alice, "Aim", Vector3.new(4, 0, 0)) -- encoded with send validation OFF
	sim.Step() -- sealed correctly, but out of schema
	expect(sim.Violations(alice)[1].Kind).toBe("Range") -- high severity; no listener ever sees it

	sim.Inject(alice, "R", buffer.create(32))
	sim.Step()
	expect(sim.Violations(alice)[2].Kind).toBe("Replay") -- rejected before any MAC work
	sim.Destroy()
end)

local ServerScriptService = game:GetService("ServerScriptService")
-- ShopLogic.spec.luau
local Game = require(ReplicatedStorage.Shared.Net.Game)
local installShop = require(ServerScriptService.ShopLogic)

it("sells one sword, and no second one", function()
	local sim = SignetTest.Loopback(Game, { Players = 1 })
	installShop(sim.Server)
	local client = sim.As(sim.Players[1])
	local first = sim.Await(function() return client.Buy.Invoke("sword") end)
	local second = sim.Await(function() return client.Buy.Invoke("sword") end)
	expect(first).toBe(true)
	expect(second).toBe(false)
	sim.Step()
	expect(client.Coins.Get()).toBe(40)
	sim.Destroy()
end)

local Shop = require(ReplicatedStorage.Shared.Net.Shop)
local sim = SignetTest.Loopback(Shop, {
	Players = 4,
	Seed = 42,
	Conditions = { Latency = 0.08, Jitter = 0.02, Loss = 0.05, Duplicate = 0.01, Reorder = 0.02 },
	Config = { Server = { Policy = "Report" } },
})
sim.Server.Catalog.Handle(function(player)
	return { { id = 1, name = "Sword", rarity = "rare" } }
end)
local bob = sim.AddPlayer({ LoadDelay = 0.5 })
sim.Run(2)
local catalog = sim.Await(function()
	return sim.As(bob).Catalog.Invoke() -- yields in the sim thread until the reply crosses the simulated network
end, 120)
expect(catalog[1].name).toBe("Sword")
sim.Destroy()

-- sim.ServerOf / sim.AsOf: the typed faces of a bundle passed in Defines
local both = SignetTest.Loopback(Combat, { Defines = { Shop } })
both.ServerOf(Shop).Catalog.Handle(function(player)
	return {}
end)
local items = both.Await(function()
	return both.AsOf(Shop, both.Players[1]).Catalog.Invoke()
end)
local count: number = #items
both.AsOf(Combat, both.Players[1]).Ability.Cast.Fire({ slot = 2 })
both.ServerOf(Combat).Hit.On(function(player, hit)
	local crit: boolean = hit.crit
	print(player, crit)
end)
both.Destroy()

-- The handler returns a successful call result for the fuzzer to inspect.
local Net = require(ReplicatedStorage.Packages.Signet)
-- Shop.spec.luau: every request the schema allows, against the real handler
it("Buy survives every valid request", function()
	local sim = SignetTest.Loopback(Shop, { Players = 2 })
	local coins: { [Player]: number } = {}
	local function reset()
		for _, player in sim.Players do
			coins[player] = 100
		end
	end
	sim.Server.Buy.Handle(function(player, request)
		local price = 10 * request.qty
		if coins[player] < price then
			return { Ok = false, Error = "not-enough-coins" }
		end
		coins[player] -= price
		return Net.Ok({ coins = coins[player], item = { id = request.item, name = "Sword", rarity = "common" } })
	end)
	SignetTest.Fuzz(sim, "Buy", {
		Cases = 300,
		Reset = reset, -- before every case, so each one starts from the same state
		Check = function(case) -- after every case: return false (or raise) to fail it
			return coins[case.Player] >= 0
		end,
	})
	sim.Destroy()
end)

-- the report and the failure are typed; a Cases list replays values exactly
local fuzzed = SignetTest.Fuzz(both, "Ability.Cast", { Cases = { { slot = 2 } }, Edge = 0, Shrinks = 0, Raise = false })
local failure = fuzzed.Failure
if failure then
	local kind: "HandlerError" | "Invariant" | "HandlerCpu" | "Unanswered" | "Race" = failure.Kind
	local spec: string? = failure.Spec
	print(kind, spec, failure.Shrunk, failure.Reproduced, fuzzed.Accepted + fuzzed.Refused)
end
SignetTest.Fuzz(both, "Hit", { Cases = "many" }) -- ERR: Cases is a count or a list of values
SignetTest.Fuzz(both, "Hit", { Check = function(case: SignetTest.FuzzCase): boolean
	return case.Accepted
end, MaxCpu = 0.01 })
SignetTest.Fuzz(both, "Hit", { -- a Check may also raise (expect) and return nothing
	Check = function(case)
		assert(case.Index > 0)
	end,
	Reset = function() end,
	Instances = { workspace },
	From = both.Players[1],
})

-- Race coverage from the testing guide.
-- Shop.spec.luau: Buy against duplication, with requests at once and a player who leaves mid-purchase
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
		session.coins -= price -- charge and grant in ONE step, before any yield
		session.swords += request.qty
		sim.Wait(0.5) -- then the slow part: a DataStore round trip on the sim's clock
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
		Check = function(case) -- no coins minted, none below zero
			local session = sessions[case.Player]
			return session.coins >= 0 and session.coins + 10 * session.swords == 100
		end,
	})
	sim.Destroy()
end)

-- the race report, its failure and the interleaving are typed; the sim's join, leave and wait
local raced = SignetTest.Fuzz(both, "Hit", {
	Race = { Copies = 2, With = { "Aim" }, Leave = "MidHandler" },
	Check = function(case: SignetTest.FuzzCase): boolean
		local race: SignetTest.FuzzInterleaving? = case.Race
		return race == nil or race.Overlap < 2
	end,
	Raise = false,
})
local copies: number? = raced.Copies
local raceFailure = raced.Failure
if raceFailure then
	local cause: ("HandlerError" | "Invariant" | "Unanswered")? = raceFailure.Cause
	local interleaving = raceFailure.Race
	if interleaving then
		local first: SignetTest.FuzzCopy = interleaving.Copies[1]
		local sent: "Face" | "Direct" = first.Sent
		local outcome: "Ran" | "Refused" | "Left" = first.Outcome
		local leftAt: number? = if interleaving.Leave then interleaving.Leave.Frame else nil
		print(cause, sent, outcome, interleaving.Overlap, interleaving.With[1].Path, interleaving.Text, leftAt, copies)
	end
end
SignetTest.Fuzz(both, "Hit", { Race = { Leave = "Always" } }) -- ERR: Leave is "MidHandler"
SignetTest.Fuzz(both, "Hit", { Cases = { { crit = true } }, Race = { With = { Aim = { Vector3.zero } } } })
local race: SignetTest.FuzzRace = { Copies = 3 }
SignetTest.Fuzz(both, "Hit", { Race = race })
both.OnPlayerAdded(function(player: Player)
	print(player.UserId)
end):Disconnect()
both.OnPlayerRemoving(function(player: Player)
	print(player.Name)
end)
both.Spawn(function()
	local waited: number = both.Wait(0.5)
	print(waited)
end)

return { count }
