--!strict
-- docs/guide/recipes/common-cases.md: rounds, a weapon and a leaderboard
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)

local coins: { [Player]: number } = {}
local Health = { Take = function(_player: Player, _amount: number) end }
local Rounds = { Winner = function(_players: { Player }): Player? return nil end }

local function board()
	local t = Net.T
	local net = Net.Define("Board", { Top = Net.Value(t.Array({ name = t.String(20), coins = t.U32 }, 10)) }).Server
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
	updateTop()
end

local function round()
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

local function clock(client: typeof(require(ReplicatedStorage.Shared.Net.Round).Client), label: TextLabel)
	task.spawn(function()
		while task.wait(0.2) do
			local state = client.State.Get()
			label.Text = `{state.phase}: {math.max(0, math.ceil(state.endsAt - Net.Now()))}`
		end
	end)
end

local function bow()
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

return { board, round, clock, bow } :: { any }
