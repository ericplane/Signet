--!nonstrict
-- Runs the quick start with a client that fires before the handshake completes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Kit = require(script.Parent.Kit)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Kit.Net
local t = Net.T

-- Block 1: ReplicatedStorage/Shared/Net/Game.luau
local Game = Net.Define("Game", {
	Emote = Net.ToServer(t.Enum("wave", "dance")),
	Emoted = Net.ToClient({ player = t.Player, emote = t.Enum("wave", "dance") }),
	Coins = Net.Value(t.U32, { Default = 100 }),
	Buy = Net.Call(t.Enum("sword", "bow"), t.Bool),
})

local Counted = Net.Define("QuickStartCounted", {
	Hit = Net.ToServer({ target = t.Instance.BasePart, damage = t.U16 }, { RateLimit = "Action" }),
	Score = Net.ToClient(t.U32),
})

local track = Kit.Tracker()
afterEach(track.Cleanup)

local head = Kit.Part("Head", Vector3.new(0, 5, 0))

for _, mode in Kit.Modes do
	describe(`the quick start in Mode {mode}`, function()
		it("delivers an Emote fired before the handshake, sells once and shows the coins, for 3 players", function()
			local sim = track.Loopback(Game, { Mode = mode, Players = 3, Manual = true, Conditions = Kit.Realistic })

			-- Block 2: the server script
			local net = sim.Server
			local PRICES = { sword = 60, bow = 80 }
			net.Emote.On(function(player, emote)
				net.Emoted.FireAll({ player = player, emote = emote })
			end)
			net.Buy.Handle(function(player, item)
				local left = net.Coins.GetFor(player) - PRICES[item]
				if left < 0 then
					return false
				end
				net.Coins.SetFor(player, left)
				return true
			end)

			-- Block 3: each client script, run before its handshake has completed
			local coins, emotes, replies = {}, {}, {}
			for _, player in sim.Players do
				local client = sim.As(player)
				coins[player], emotes[player], replies[player] = {}, {}, {}
				expect(sim.ClientNet(player).Client.IsReady()).toBe(false)
				client.Coins.Observe(function(now)
					table.insert(coins[player], now)
				end)
				client.Emoted.On(function(data)
					expect(data.emote).toBe("wave")
					emotes[player][data.player] = (emotes[player][data.player] or 0) + 1
				end)
				client.Emote.Fire("wave") -- queued
				sim.Spawn(function()
					table.insert(replies[player], client.Buy.Try("sword"))
					table.insert(replies[player], client.Buy.Try("sword")) -- 40 coins are left
				end)
			end

			Kit.Until(sim, function()
				for _, player in sim.Players do
					if #replies[player] < 2 or emotes[player][player] == nil then
						return false
					end
				end
				return true
			end, 10, "every client bought and saw its own emote")
			sim.Run(1)

			for _, player in sim.Players do
				expect(sim.ServerNet.Server.IsReady(player)).toBe(true)
				expect(coins[player]).toEqual({ 100, 40 })
				expect(emotes[player][player]).toBe(1)
				expect(replies[player]).toEqual({ { Ok = true, Value = true }, { Ok = true, Value = false } })
				expect(#sim.Violations(player)).toBe(0)
			end
		end)

		it("keeps every player's Hit stream separate and in order under latency and jitter", function()
			local sim = track.Loopback(Counted, { Mode = mode, Players = 3, Conditions = Kit.Realistic })
			local byPlayer = {}
			sim.Server.Hit.On(function(player, hit)
				byPlayer[player] = byPlayer[player] or {}
				table.insert(byPlayer[player], hit.damage)
				sim.Server.Score.Fire(player, hit.damage * 2)
			end)
			local scores = {}
			for _, player in sim.Players do
				scores[player] = {}
				sim.As(player).Score.On(function(score)
					table.insert(scores[player], score)
				end)
			end
			-- 15 hits each in 3 s: inside the Action preset (10/s, burst 20)
			for n = 1, 15 do
				for i, player in sim.Players do
					sim.As(player).Hit.Fire({ target = head, damage = i * 100 + n })
				end
				sim.Run(0.2)
			end
			sim.Run(1)
			for i, player in sim.Players do
				local expected, doubled = {}, {}
				for n = 1, 15 do
					table.insert(expected, i * 100 + n)
					table.insert(doubled, (i * 100 + n) * 2)
				end
				expect(byPlayer[player]).toEqual(expected)
				expect(scores[player]).toEqual(doubled)
				expect(#sim.Violations(player)).toBe(0)
			end
		end)
	end)
end

describe("the quick start's rules", function()
	it("raises the dot-not-colon error at the caller for a colon call", function()
		local sim = track.Loopback(Game, { Players = 1 })
		local client = sim.As(sim.Players[1])
		local ok, err = pcall(function()
			client.Emote:Fire("wave")
		end)
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("call it with '.' not ':'")
	end)

	it("throws at the caller for an invalid emote (Studio build) and sends nothing", function()
		local sim = track.Loopback(Game, { Players = 1 })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Emote.On(function()
			got += 1
		end)
		local ok, err = pcall(sim.As(alice).Emote.Fire, "jump")
		expect(ok).toBe(false)
		-- as docs/guide/getting-started.md prints it
		expect(tostring(err)).toContain('Game.Emote.Fire: data: expected "wave" | "dance" (t.Enum), got "jump"')
		sim.Step(3)
		expect(got).toBe(0)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("refuses a misspelled definition with a did-you-mean", function()
		local sim = track.Loopback(Game, { Players = 1 })
		local ok, err = pcall(function()
			return sim.As(sim.Players[1]).Emot
		end)
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("did you mean 'Emote'")
	end)
end)
