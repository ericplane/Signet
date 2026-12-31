--!nonstrict
-- A returning player starts with fresh state. The final case shows how a game can
-- remember an offender and flag them on rejoin.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Game = Net.Define("Rejoin", {
	Ping = Net.ToServer(t.U8),
	Claim = Net.ToServer(t.U8, { RateLimit = { PerSecond = 0.01, Burst = 1 } }), -- once in 100 s
	Level = Net.ToServer(t.Int(1, 10)),
})

local function start()
	local sim = track.Loopback(Game, { Mode = "Integrity", Players = 1, Seed = 21 })
	local heard = { Ping = 0, Claim = 0, Level = 0 }
	for name in heard do
		sim.Server[name].On(function()
			heard[name] += 1
		end)
	end
	return sim, sim.Players[1], heard
end

local function rejoin(sim, player)
	local userId = player.UserId
	sim.RemovePlayer(player)
	sim.Step(5)
	return sim.AddPlayer({ UserId = userId })
end

describe("a player who leaves and joins again", function()
	it("starts with no score and out of quarantine", function()
		local sim, mallory, heard = start()
		for _ = 1, 4 do
			-- An out-of-range value scores High.
			sim.Forge(mallory, "Level", 99)
			sim.Step(2)
		end
		expect(sim.ServerNet.Server.IsQuarantined(mallory)).toBe(true)
		sim.As(mallory).Ping.Fire(1)
		sim.Step(4)
		expect(heard.Ping).toBe(0)

		local again = rejoin(sim, mallory)
		expect(again.UserId).toBe(mallory.UserId)
		expect(sim.ServerNet.Server.IsQuarantined(again)).toBe(false)
		expect(sim.ServerNet.Server.Score(again)).toBe(0)
		sim.As(again).Ping.Fire(1)
		sim.Step(4)
		expect(heard.Ping).toBe(1)
		-- After rejoining, three more out-of-range values still leave
		-- the player below quarantine.
		for _ = 1, 3 do
			sim.Forge(again, "Level", 99)
			sim.Step(2)
		end
		expect(sim.ServerNet.Server.IsQuarantined(again)).toBe(false)
	end)

	it("has every rate limit full again: a limit used as a long cooldown lasts one rejoin", function()
		local sim, mallory, heard = start()
		local function claims(player, n: number)
			for i = 1, n do
				sim.Forge(player, "Claim", i)
			end
			sim.Step(4)
		end
		claims(mallory, 5)
		local first = heard.Claim
		-- Allow for the burst and the extra second of jitter the server adds.
		expect(first >= 1 and first <= 2).toBe(true)
		claims(mallory, 5)
		expect(heard.Claim).toBe(first)
		local again = rejoin(sim, mallory)
		claims(again, 5)
		expect(heard.Claim).toBe(2 * first)
	end)

	it("can be flagged by the game on join: a Critical flag quarantines before a frame of theirs is read", function()
		local sim, mallory, heard = start()
		local offenders: { [number]: boolean } = {}
		sim.ServerNet.Server.OnViolation(function(player, violation)
			if violation.Quarantined then
				-- A game can persist this flag by UserId in a DataStore or MemoryStore.
				offenders[player.UserId] = true
			end
		end)
		sim.OnPlayerAdded(function(player)
			if offenders[player.UserId] then
				sim.ServerNet.Server.Flag(player, "quarantined before", "Critical")
			end
		end)
		for _ = 1, 4 do
			sim.Forge(mallory, "Level", 99)
			sim.Step(2)
		end
		expect(offenders[mallory.UserId]).toBe(true)
		local userId = mallory.UserId
		sim.RemovePlayer(mallory)
		sim.Step(5)
		-- Quarantine on join leaves Hello unanswered. The simulator waits for Ready and
		-- fails because this player cannot reach it.
		local ok = pcall(sim.AddPlayer, { UserId = userId })
		expect(ok).toBe(false)
		local player = sim.Players[#sim.Players]
		expect(player.UserId).toBe(userId)
		expect(sim.ServerNet.Server.IsQuarantined(player)).toBe(true)
		expect(Harness.Session(sim, player).State).never.toBe("Est")
		expect(heard.Ping).toBe(0)
	end)
end)
