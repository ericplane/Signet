--!strict
-- StarterPlayerScripts/Game.client.luau (the quick start: lune/check-snippets)
local net = require(game:GetService("ReplicatedStorage").Shared.Net.Game).Client

net.Coins.Observe(function(coins) -- runs at once, and again after every change
	print("coins", coins)
end)
net.Emoted.On(function(data)
	print(data.player.Name, "does", data.emote)
end)

net.Emote.Fire("wave") -- you can fire at once: it waits until the connection is ready
local reply = net.Buy.Try("sword") -- waits for the answer
if reply.Ok then
	print("bought a sword:", reply.Value)
else
	warn("no answer:", reply.Error)
end
