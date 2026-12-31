--!strict
-- StarterPlayerScripts/Shoot.client.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Net = require(ReplicatedStorage.Packages.Signet)
local arena = require(ReplicatedStorage.Shared.Net.Arena).Client

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end
	local ray = workspace.CurrentCamera:ViewportPointToRay(input.Position.X, input.Position.Y)
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 300)
	local body = if hit then hit.Instance:FindFirstAncestorOfClass("Model") else nil
	if hit and body and body:FindFirstChildOfClass("Humanoid") then
		arena.Shoot.Fire({ part = hit.Instance, at = hit.Position, when = Net.Now() })
	end
end)
