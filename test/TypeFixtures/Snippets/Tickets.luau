--!strict
-- docs/guide/security.md, "Tickets"
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local Loot = require(ReplicatedStorage.Shared.Net.Loot)

local Inventory = {}
function Inventory.Give(_player: Player, _loot: { string }) end

local function showChest(player: Player, chest: { Id: number }, loot: { string })
	local ticket = Net.Server.Issue(player, "OpenChest", { chest = chest.Id, loot = loot }, { Expires = 30 })
	Loot.Server.ChestFound.Fire(player, { chest = chest.Id, ticket = ticket })
end

Loot.Server.OpenChest.On(function(player, message)
	local bound: any = Net.Server.TicketData(message.ticket)
	if bound ~= nil then
		Inventory.Give(player, bound.loot)
	end
end)

showChest(Players:GetPlayers()[1], { Id = 7 }, { "Sword" })

return nil
