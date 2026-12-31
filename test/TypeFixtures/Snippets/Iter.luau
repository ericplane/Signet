--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local combat = require(ReplicatedStorage.Shared.Net.Combat).Server
local function hitSystem(world)
	for _, player, hit in Net.Iter(combat.Hit, { Max = 1024 }) do
		local e = entityOf[player]
		if e then
			world:set(e, PendingHit, hit)
		end
	end
end
return hitSystem
