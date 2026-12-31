--!strict
-- ServerScriptService/ShopLogic.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Game = require(ReplicatedStorage.Shared.Net.Game)

local PRICES: { [string]: number } = { sword = 60, bow = 80 }

return function(net: typeof(Game.Server)) -- your script calls it with Game.Server, a test with sim.Server
	net.Buy.Handle(function(player, item)
		local left = net.Coins.GetFor(player) - PRICES[item]
		if left < 0 then
			return false
		end
		net.Coins.SetFor(player, left)
		return true
	end)
end
