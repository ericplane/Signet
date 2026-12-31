--!strict
-- Carries harness setup, phase changes and results on a dedicated remote. Measured
-- traffic uses the library under test.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Control = {}

Control.FOLDER = "BenchControl"
Control.REMOTE = "Control"

Control.PROBE = "RecvProbe"

local function get(name: string): RemoteEvent
	if RunService:IsServer() then
		local folder = ReplicatedStorage:FindFirstChild(Control.FOLDER)
		if not folder then
			folder = Instance.new("Folder")
			folder.Name = Control.FOLDER
			folder.Parent = ReplicatedStorage
		end
		local existing = (folder :: Instance):FindFirstChild(name)
		if existing then
			return existing :: RemoteEvent
		end
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote:SetAttribute("BenchLib", "BenchControl")
		remote.Parent = folder
		return remote
	end
	return ReplicatedStorage:WaitForChild(Control.FOLDER):WaitForChild(name) :: RemoteEvent
end

function Control.Get(): RemoteEvent
	return get(Control.REMOTE)
end

function Control.GetProbe(): RemoteEvent
	return get(Control.PROBE)
end

function Control.GetCall(): RemoteEvent
	return get("CallProbe")
end

function Control.GetOrder(): (RemoteEvent, RemoteEvent)
	return get("OrderA"), get("OrderB")
end

return Control
