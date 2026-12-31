--[[
	Bench-written replacement for ffrostflame/wally-instance-manager@0.1.0, a 27-line dependency of
	BridgeNet2 1.0.0 that is published without any license. Same three functions, same behaviour:
	instances are kept in a Folder in ReplicatedStorage named after the requesting package.
	Licensed with this repository (Apache-2.0). See bench/vendor/README.md.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Manager = {}

local function folderFor(project: Instance): Instance
	local existing = ReplicatedStorage:FindFirstChild(project.Name)
	if existing then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = project.Name
	folder.Parent = ReplicatedStorage
	return folder
end

function Manager.add(project: Instance, target: Instance)
	target.Parent = folderFor(project)
end

function Manager.get(project: Instance, name: string): Instance?
	local folder = ReplicatedStorage:FindFirstChild(project.Name)
	return if folder then folder:FindFirstChild(name) else nil
end

function Manager.waitForInstance(project: Instance, name: string, timeout: number?): Instance?
	return ReplicatedStorage:WaitForChild(project.Name):WaitForChild(name, timeout or 1)
end

return Manager
