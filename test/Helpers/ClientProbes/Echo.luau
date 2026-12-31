--!strict
-- The reply names the client so the server can check who answered.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

return function(args: any): any
	local localPlayer = Players.LocalPlayer
	return {
		Args = args,
		IsClient = RunService:IsClient(),
		UserId = localPlayer and localPlayer.UserId,
		ServerTime = workspace:GetServerTimeNow(),
	}
end
