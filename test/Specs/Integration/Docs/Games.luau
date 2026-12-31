--!nonstrict
-- The rounds, weapon and leaderboard of docs/guide/recipes/common-cases.md, with players and a clock of the spec's own.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Signet = require(ReplicatedStorage.Packages.Signet)
local t = Signet.T

local Games = {}

Games.Board = Signet.Define("IntegrationDocsBoard", {
	Top = Signet.Value(t.Array({ name = t.String(20), coins = t.U32 }, 10)),
})
Games.Round = Signet.Define("IntegrationDocsRound", {
	State = Signet.Value({ phase = t.Enum("lobby", "vote", "play"), endsAt = t.F64 }),
	Votes = Signet.Value({ castle = t.U8, forest = t.U8 }),
	Vote = Signet.ToServer(t.Enum("castle", "forest")),
	Won = Signet.ToClient(t.String(20)),
})
Games.Bow = Signet.Define("IntegrationDocsBow", {
	Ammo = Signet.Value(t.U8, { Default = 6 }),
	Shoot = Signet.ToServer({ target = t.Optional(t.Player), at = t.Vector3() }, { RateLimit = "Action" }),
	Reload = Signet.ToServer(t.None),
	Shot = Signet.ToClient({ by = t.Player, at = t.Vector3() }, { Delivery = "Unreliable" }),
	Marker = Signet.ToClient(t.U8),
})

function Games.PlayBoard(net, coins)
	type Row = { name: string, coins: number }

	local function updateTop()
		local rows: { Row } = {}
		for player, amount in coins do
			table.insert(rows, { name = player.Name, coins = amount })
		end
		table.sort(rows, function(a: Row, b: Row)
			return a.coins > b.coins
		end)
		net.Top.Set(table.move(rows, 1, 10, 1, {})) -- sends nothing when it is what it was
	end
	return updateTop
end

-- selene: allow(shadowing) -- the page's own names
function Games.PlayRound(ReplicatedStorage, require, Net, Players, Rounds, task)
	local net = require(ReplicatedStorage.Shared.Net.Round).Server
	local playing = Net.Group("Playing")
	local votes: { [Player]: "castle" | "forest" } = {}

	local function phase(name: "lobby" | "vote" | "play", seconds: number)
		net.State.Set({ phase = name, endsAt = Net.Now() + seconds })
		task.wait(seconds)
	end
	local function count()
		local castle, forest = 0, 0
		for _, map in votes do
			if map == "castle" then
				castle += 1
			else
				forest += 1
			end
		end
		net.Votes.Set({ castle = castle, forest = forest })
	end

	net.Vote.On(function(player, map)
		if net.State.Get().phase == "vote" then
			votes[player] = map -- one vote each: a second one replaces the first
			count()
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		votes[player] = nil
	end)

	while true do
		phase("lobby", 15)
		table.clear(votes)
		count()
		phase("vote", 10)
		for _, player in Players:GetPlayers() do
			playing:Add(player)
		end
		phase("play", 120)
		local winner = Rounds.Winner(playing:Players()) -- your rule
		if winner then
			net.Won.FireAll(winner.Name)
		end
		playing:Clear()
	end
end

-- selene: allow(shadowing)
function Games.PlayBow(ReplicatedStorage, require, Health, task)
	local net = require(ReplicatedStorage.Shared.Net.Bow).Server
	local reloading: { [Player]: boolean } = {}

	net.Shoot.Guard(function(player, _, ctx) -- before every shot: may this player shoot now?
		return net.Ammo.GetFor(player) > 0 and not reloading[player] and ctx.Now - ctx.LastAccepted >= 0.2
	end)
	net.Shoot.On(function(player, shot)
		net.Ammo.SetFor(player, net.Ammo.GetFor(player) - 1)
		net.Shot.FireExcept(player, { by = player, at = shot.at }) -- the shooter has drawn it already
		if shot.target and shot.target ~= player then -- check range and line of sight here
			Health.Take(shot.target, 34)
			net.Marker.Fire(player, 34)
		end
	end)
	net.Reload.On(function(player)
		if not reloading[player] then
			reloading[player] = true
			task.wait(1.5)
			reloading[player] = nil
			net.Ammo.SetFor(player, 6)
		end
	end)
end

return Games
