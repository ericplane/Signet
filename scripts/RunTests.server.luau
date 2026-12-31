--!nonstrict
-- Starts the Studio test bridge. Jest reads ModuleScript.Source, so start the run from
-- the server command bar.
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
if not RunService:IsStudio() then
	warn("[Signet tests] This test place is intended for Roblox Studio.")
	return
end

print("[Signet tests] Studio test place started.")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local root = ReplicatedStorage:FindFirstChild("SignetDev")
assert(root and root:FindFirstChild("Test"), "[Signet tests] Missing SignetDev.Test; rebuild test.project.json")
local runTests = root.Test:FindFirstChild("RunTests")
assert(runTests and runTests:IsA("ModuleScript"), "[Signet tests] Missing Test.RunTests ModuleScript")
local devPackages = ReplicatedStorage:FindFirstChild("DevPackages")
assert(
	devPackages and devPackages:FindFirstChild("Jest"),
	"[Signet tests] Run wally install, then rebuild test.project.json"
)
assert(
	ReplicatedStorage:FindFirstChild("Packages") and ReplicatedStorage.Packages:FindFirstChild("Signet"),
	"[Signet tests] Missing ReplicatedStorage.Packages.Signet; rebuild test.project.json"
)

local specCount, clientSpecCount = 0, 0
for _, descendant in root.Test:GetDescendants() do
	if descendant:IsA("ModuleScript") then
		if string.match(descendant.Name, "%.spec$") then
			specCount += 1
		elseif string.match(descendant.Name, "%.clientspec$") then
			clientSpecCount += 1
		end
	end
end
assert(specCount > 0, "[Signet tests] No spec modules found; rebuild test.project.json")
print(`[Signet tests] Found {specCount} spec modules and {clientSpecCount} client spec modules.`)

-- Log each client's announcement so the tester can wait for every client before
-- starting a multiplayer run.
local bridge = root:FindFirstChild("TestBridge")
if bridge and bridge:IsA("RemoteEvent") then
	bridge.OnServerEvent:Connect(function(player, kind)
		if kind == "Ready" then
			print(`[Signet tests] Client agent ready: {player.Name} ({#Players:GetPlayers()} connected).`)
		end
	end)
end

local canReadSource = pcall(function()
	return runTests.Source
end)
if canReadSource then
	-- Supports a host that grants source access without weakening its permissions.
	require(runTests)()
	return
end

warn("[Signet tests] Tests have not started: Jest needs the Studio command bar's script-source permissions.")
print("[Signet tests] While Run is active, select the SERVER command bar and execute:")
print('require(game:GetService("ReplicatedStorage").SignetDev.Test.RunTests)()')
print("[Signet tests] Multi-client session (Test > Clients and Servers): wait for every client agent, then:")
print('require(game:GetService("ReplicatedStorage").SignetDev.Test.RunTests)({ Clients = true })')
