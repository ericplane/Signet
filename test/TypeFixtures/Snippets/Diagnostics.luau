--!strict
-- What was dropped for one player, on the server and on their client.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)

local function client()
	local support = require(ReplicatedStorage.Shared.Net.Support).Client
	-- client
	support.Why.Handle(function(path)
		return string.sub(Net.Debug.Why(path), 1, 4000)
	end)
end

local function server(player: Player)
	local support = require(ReplicatedStorage.Shared.Net.Support).Server
	Net.Debug.Why("Shop.Buy", player)
	-- server
	local answer = support.Why.Try(player, "Shop.Buy")
	print(if answer.Ok then answer.Value else answer.Error)
end

return { client :: any, server }
