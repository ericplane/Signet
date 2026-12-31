--!strict
-- Old solver: a consumer of an `any`-typed define module
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local _ = ReplicatedStorage
local combat = require(script.Parent.CombatAny).Server
combat.Hit.On(function(player, hit) print(player, hit.target) end)
combat.Effect.FireAll("spark", Vector3.zero)
combat.Round.Set({ phase = "play", endsAt = 0 })
return nil
