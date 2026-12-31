--!nonstrict
-- Answers server test requests on the client through TestBridge.
local RunService = game:GetService("RunService")
if not RunService:IsStudio() then
	return
end

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local root = ReplicatedStorage:WaitForChild("SignetDev", 30)
if root == nil then
	warn("[Signet tests] client agent: ReplicatedStorage.SignetDev did not replicate; agent disabled")
	return
end
local bridge = root:WaitForChild("TestBridge", 30)
local helpers = root:WaitForChild("Test"):WaitForChild("Helpers", 30)
if bridge == nil or helpers == nil then
	warn("[Signet tests] client agent: TestBridge or Test.Helpers missing; agent disabled")
	return
end

local ClientBridge = require(helpers:WaitForChild("ClientBridge"))
ClientBridge.StartClient(bridge)
print(`[Signet tests] client agent ready ({game:GetService("Players").LocalPlayer.Name})`)
