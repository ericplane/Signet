--!strict
-- docs/guide/recipes/common-cases.md
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Items = require(ReplicatedStorage.Shared.Items)
local Dungeon = require(ReplicatedStorage.Shared.Net.Dungeon)
local net, client = Dungeon.Server, Dungeon.Client

local player = Players:GetPlayers()[1]
local hits = { { target = 7, amount = 12, crit = false } }
local itemId, soldId = 4, 9
local loadedInventory = { [soldId] = { kind = 1, count = 1 } }
local enemy = { id = 1, kind = 2, health = 100, position = Vector3.zero }
local positions = { { id = 1, position = Vector3.zero } }

for _, hit in hits do
	net.Damage.Fire(player, hit)
end

net.Inventory.SetFor(player, loadedInventory)
net.Inventory.PatchFor(player, { [itemId] = { kind = 3, count = 12 } }, { soldId }) -- one entry changed, one removed

net.Dropped.Fire(player, Items.Sword)
net.Painted.Fire(player, Color3.new(1, 0.5, 0))

client.Dropped.On(function(item)
	print(item:Use())
end)

task.spawn(function()
	-- it spawned, or was hurt: its whole entry
	net.Enemies.Patch({ [enemy.id] = { kind = enemy.kind, health = enemy.health, at = enemy.position } })
	-- it is gone
	net.Enemies.Patch({}, { enemy.id })

	while task.wait(1 / 20) do
		net.Moved.FireAllEach(positions) -- { { id = 1, position = ... }, { id = 2, position = ... }, ... }
	end
end)

return nil
