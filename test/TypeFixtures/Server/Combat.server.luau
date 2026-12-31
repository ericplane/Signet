--!strict
-- ServerScriptService/Combat.server.luau
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local combat = require(ReplicatedStorage.Shared.Net.Combat).Server

-- Semantic validation; schema validation (types, ranges, NaN, IsA, ref binding) has already run.
combat.Hit.Guard(function(player, hit, ctx)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	return root ~= nil
		and ((root :: BasePart).Position - hit.target.Position).Magnitude <= 30
		and ctx.Now - ctx.LastAccepted >= 0.08 -- 0.1 s weapon cadence minus 20 ms of jitter
end)

combat.Hit.Guard(function(player)
	if player:GetAttribute("Stunned") == true then
		return false, "stunned"
	end
	return true
end)

combat.Hit.On(function(player, hit)
	local amount = if hit.crit then 40 else 20
	combat.Damaged.Fire(player, { amount = amount, at = hit.target.Position })
	combat.Effect.FireFilter(Net.Near(hit.target.Position, 120), "spark", hit.target.Position)
end)

combat.Ping.On(function(player, sentAt)
	combat.Ping.Fire(player, sentAt)
end)

local SNAPSHOT_HZ = 20
local acc = 0
RunService.Heartbeat:Connect(function(dt)
	acc += dt
	if acc >= 1 / SNAPSHOT_HZ then
		acc = 0
		combat.Snapshot.FireAll(buildSnapshot()) -- latest: sealed once on V, one FireAllClients
	end
end)

combat.Round.Set({ phase = "play", endsAt = workspace:GetServerTimeNow() + 180 })

Net.Server.OnViolation(function(player, violation) -- typed; nothing is auto-kicked
	if violation.Severity == "High" or violation.Severity == "Critical" then
		AntiCheat.Report(player, violation.Kind)
	end
end)
