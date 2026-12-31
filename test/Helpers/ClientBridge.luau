--!strict
-- Server specs use a RemoteEvent to run probes and collect results on Studio clients.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local ClientBridge = {}
ClientBridge.Protocol = 1
ClientBridge.DefaultTimeout = 30

export type SpecResult = { Name: string, Status: "passed" | "failed" | "skipped", Error: string?, Duration: number }
export type SpecSummary = { Passed: number, Failed: number, Skipped: number, Results: { SpecResult }, Error: string? }

local function devRoot(): Instance?
	return ReplicatedStorage:FindFirstChild("SignetDev")
end

--- Returns the TestBridge RemoteEvent, or nil when the place has none.
function ClientBridge.Remote(): RemoteEvent?
	local root = devRoot()
	local remote = root and root:FindFirstChild("TestBridge")
	if remote and remote:IsA("RemoteEvent") then
		return remote
	end
	return nil
end

--- Returns true only on a running Roblox server with the bridge and at least one
--- client. Always returns false on the Lune host.
function ClientBridge.Available(): boolean
	-- selene: allow(global_usage) -- the Lune host publishes itself on _G
	if (_G :: any).__SignetHost ~= nil then
		return false
	end
	return RunService:IsServer()
		and RunService:IsRunning()
		and ClientBridge.Remote() ~= nil
		and #Players:GetPlayers() > 0
end

--- Sends one request to the player and waits for the reply. Returns (ok, result).
function ClientBridge.Call(player: Player, kind: string, payload: any?, timeout: number?): (boolean, any)
	local remote = ClientBridge.Remote()
	if remote == nil then
		return false, "no ReplicatedStorage.SignetDev.TestBridge in this place"
	end
	local requestId = HttpService:GenerateGUID(false)
	local thread = coroutine.running()
	local finished = false
	local connection: RBXScriptConnection? = nil
	connection = remote.OnServerEvent:Connect(function(sender, messageKind, replyId, ok, result)
		if finished or sender ~= player or messageKind ~= "Reply" or replyId ~= requestId then
			return
		end
		finished = true
		if connection then
			connection:Disconnect()
		end
		task.spawn(thread, ok == true, result)
	end)
	local limit = timeout or ClientBridge.DefaultTimeout
	task.delay(limit, function()
		if not finished then
			finished = true
			if connection then
				connection:Disconnect()
			end
			task.spawn(thread, false, `no reply from {player.Name} within {limit} s ({kind})`)
		end
	end)
	remote:FireClient(player, kind, requestId, payload)
	return coroutine.yield()
end

--- Returns the client agent's info table, or nil if the agent does not answer.
function ClientBridge.Ping(player: Player, timeout: number?): { [string]: any }?
	local ok, info = ClientBridge.Call(player, "Ping", nil, timeout or 10)
	return if ok then info else nil
end

--- Runs a probe on the client and returns its result. Raises
--- an error if the probe fails.
function ClientBridge.RunProbe(player: Player, path: string, args: any?, timeout: number?): any
	local ok, result = ClientBridge.Call(player, "RunProbe", { Path = path, Args = args }, timeout)
	if not ok then
		error(`client probe {path} failed on {player.Name}: {tostring(result)}`, 2)
	end
	return result
end

--- Runs the specs on all connected clients in parallel. Only clients that answer appear
--- in the summary.
function ClientBridge.RunClientSpecs(options: { Filter: string?, Timeout: number? }?): { [Player]: SpecSummary }
	local summaries: { [Player]: SpecSummary } = {}
	local pending = 0
	local thread = coroutine.running()
	local players = Players:GetPlayers()
	if #players == 0 or ClientBridge.Remote() == nil then
		return summaries
	end
	local timeout = (options and options.Timeout) or 120
	for _, player in players do
		pending += 1
		task.spawn(function()
			local ok, result = ClientBridge.Call(player, "RunSpecs", { Filter = options and options.Filter }, timeout)
			if ok then
				summaries[player] = result
			else
				summaries[player] = { Passed = 0, Failed = 0, Skipped = 0, Results = {}, Error = tostring(result) }
			end
			pending -= 1
			if pending == 0 then
				task.spawn(thread)
			end
		end)
	end
	if pending > 0 then
		coroutine.yield()
	end
	return summaries
end

local function resolve(path: string): Instance?
	local node: Instance? = devRoot() and (devRoot() :: Instance):FindFirstChild("Test")
	for part in string.gmatch(path, "[^%.]+") do
		if node == nil then
			return nil
		end
		node = (node :: Instance):WaitForChild(part, 5)
	end
	return node
end

local function collectSpecs(filter: string?): { ModuleScript }
	local test = devRoot() and (devRoot() :: Instance):FindFirstChild("Test")
	local found: { ModuleScript } = {}
	if test == nil then
		return found
	end
	for _, descendant in test:GetDescendants() do
		if descendant:IsA("ModuleScript") and string.sub(descendant.Name, -11) == ".clientspec" then
			local path = descendant:GetFullName()
			if filter == nil or filter == "" or string.find(path, filter, 1, true) then
				table.insert(found, descendant :: ModuleScript)
			end
		end
	end
	table.sort(found, function(a: ModuleScript, b: ModuleScript): boolean
		return a:GetFullName() < b:GetFullName()
	end)
	return found
end

local function handle(kind: string, payload: any): any
	if kind == "Ping" then
		local localPlayer = Players.LocalPlayer
		return {
			Realm = if RunService:IsClient() then "Client" else "Server",
			UserId = localPlayer and localPlayer.UserId,
			Name = localPlayer and localPlayer.Name,
			Ready = true,
			Protocol = ClientBridge.Protocol,
		}
	elseif kind == "RunProbe" then
		local module = resolve(payload.Path)
		if module == nil or not module:IsA("ModuleScript") then
			error(`no probe ModuleScript at SignetDev.Test.{payload.Path}`)
		end
		local requireAny: any = require
		local probe: any = requireAny(module)
		if type(probe) ~= "function" then
			error(`probe {payload.Path} must return a function`)
		end
		local run = probe :: (any) -> any
		return run(payload.Args)
	elseif kind == "RunSpecs" then
		local MiniSpec = require(script.Parent.MiniSpec) :: any
		local summary = { Passed = 0, Failed = 0, Skipped = 0, Results = {} }
		for _, module in collectSpecs(payload and payload.Filter) do
			local result = MiniSpec.RunModule(module)
			summary.Passed += result.Passed
			summary.Failed += result.Failed
			summary.Skipped += result.Skipped
			for _, entry in result.Results do
				table.insert(summary.Results, entry)
			end
		end
		return summary
	end
	error(`unknown TestBridge request {tostring(kind)}`)
end

--- Starts the agent that answers server requests in scripts/RunClientTests.client.luau.
function ClientBridge.StartClient(remote: RemoteEvent?)
	local bridge = remote or ClientBridge.Remote()
	assert(bridge, "no TestBridge RemoteEvent")
	bridge.OnClientEvent:Connect(function(kind, requestId, payload)
		task.spawn(function()
			local ok, result = xpcall(handle, function(message)
				return debug.traceback(tostring(message), 2)
			end, kind, payload)
			bridge:FireServer("Reply", requestId, ok, result)
		end)
	end)
	bridge:FireServer("Ready", { Protocol = ClientBridge.Protocol })
end

return ClientBridge
