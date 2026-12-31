--!strict
-- StarterPlayerScripts/Combat.client.luau
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local combat = require(ReplicatedStorage.Shared.Net.Combat).Client

combat.Damaged.On(function(hit)
	DamageNumbers.Show(hit.at, hit.amount)
end)
combat.Effect.On(function(name, at)
	Effects.Play(name, at)
end)
combat.Round.Observe(function(round) -- called now with the current value, then on change
	Hud.SetPhase(round.phase, round.endsAt)
end)

-- Fired before the handshake completes? Reliable events wait in the startup queue (128 events / 16 KB).
local torso = workspace:WaitForChild("Dummy"):WaitForChild("Torso") :: BasePart
combat.Hit.Fire({ target = torso, weapon = "sword", charge = 0.5, crit = false })

RunService.RenderStepped:Connect(function()
	combat.Aim.Fire(workspace.CurrentCamera.CFrame.LookVector)
end)
