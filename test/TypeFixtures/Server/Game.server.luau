--!strict
-- ServerScriptService/Game.server.luau (the quick start: lune/check-snippets)
local net = require(game:GetService("ReplicatedStorage").Shared.Net.Game).Server

local PRICES: { [string]: number } = { sword = 60, bow = 80 }

net.Emote.On(function(player, emote) -- emote is "wave" or "dance": anything else never gets here
	net.Emoted.FireAll({ player = player, emote = emote })
end)

net.Buy.Handle(function(player, item)
	local left = net.Coins.GetFor(player) - PRICES[item]
	if left < 0 then
		return false -- a client only asks: the server knows the price and what the player has
	end
	net.Coins.SetFor(player, left)
	return true
end)
