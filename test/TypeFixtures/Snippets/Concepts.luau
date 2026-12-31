--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local combat = require(ReplicatedStorage.Shared.Net.Combat).Server
combat.Hit.On(function(player, hit)
	combat.Damaged.Fire(player, { amount = if hit.crit then 40 else 20, at = hit.target.Position })
end)

combat.Hit.Guard(function(player, hit, ctx)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	return root ~= nil
		and (root.Position - hit.target.Position).Magnitude <= 30
		and ctx.Now - ctx.LastAccepted >= 0.08 -- 0.1 s weapon cadence minus 20 ms of jitter
end)

return nil
