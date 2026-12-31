--!strict
-- Roblox supplies the clock, scheduler, entropy and host services. Simulations provide
-- their own implementations.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Env = require(script.Parent.Parent.Core.Env)
local Transport = require(script.Parent.Transport)

local GUIDS = 4
local RANDOM_DRAWS = 8
local JITTER_DELTAS = 16

local Platform = {}

-- Hosts without game must be able to require Signet, so look up services on demand.
local function runService(): RunService
	return game:GetService("RunService")
end

local function players(): Players
	return game:GetService("Players")
end

local BRIDGE = "SignetActorBridge_"
local DEBUG = "SignetDebug_"

-- Calling getfenv disables some optimisations in the script. Only Debug/PileUp in
-- Studio needs it.
local function scriptOf(fn: (...any) -> ...any): Instance?
	local ok, value = pcall(function(): any
		return (getfenv(fn) :: any).script
	end)
	return if ok and typeof(value) == "Instance" then value else nil
end

local function defaultRoot(): Instance
	return script.Parent.Parent :: Instance
end

local function serverTime(): number
	return workspace:GetServerTimeNow()
end

function Platform.Clock(): Shapes.Clock
	local ahead = 0
	return {
		Now = os.clock,
		-- A disconnected client keeps running behind the engine's message, but reading
		-- server time can raise.
		ServerTime = function(): number
			local ok, now = pcall(serverTime)
			if not ok then
				return os.clock() + ahead
			end
			ahead = now - os.clock()
			return now
		end,
		Cpu = os.clock,
	}
end

function Platform.Scheduler(): Shapes.Scheduler
	return {
		OnHeartbeat = function(callback: (dt: number) -> ()): Shapes.Disconnect
			local connection = runService().Heartbeat:Connect(callback)
			return function()
				connection:Disconnect()
			end
		end,
		Spawn = task.spawn :: any,
		Defer = task.defer :: any,
		Delay = task.delay :: any,
		Cancel = function(handle: any)
			-- task.cancel throws for finished or currently running threads.
			pcall(task.cancel, handle)
		end,
		Wait = function(seconds: number?): number
			return task.wait(seconds)
		end,
	}
end
-- Timing noise supplements the other seed sources. The generator mixes them with
-- BLAKE2s.
local function jitter(parts: { string }, n: number)
	local b = buffer.create(8 * n)
	local last = os.clock()
	for i = 0, n - 1 do
		local now = os.clock()
		buffer.writef64(b, 8 * i, now - last)
		last = now
	end
	table.insert(parts, buffer.tostring(b))
end

local function f64(value: number): string
	local b = buffer.create(8)
	buffer.writef64(b, 0, value)
	return buffer.tostring(b)
end

function Platform.Entropy(): Shapes.Entropy
	return {
		Seed = function(): buffer
			local parts: { string } = {}
			local okHttp, http = pcall(game.GetService, game, "HttpService")
			for _ = 1, GUIDS do
				local ok, guid = pcall(function(): string
					return (http :: any):GenerateGUID(false)
				end)
				table.insert(parts, if okHttp and ok then guid else "")
			end
			local okJob, jobId = pcall(function(): string
				return game.JobId
			end)
			table.insert(parts, if okJob then jobId else "")
			table.insert(parts, f64(os.clock()))
			local okDate, millis = pcall(function(): number
				return DateTime.now().UnixTimestampMillis
			end)
			table.insert(parts, f64(if okDate then millis else os.time()))
			local okTime, gameTime = pcall(function(): number
				return workspace.DistributedGameTime
			end)
			table.insert(parts, f64(if okTime then gameTime else 0))
			for _ = 1, RANDOM_DRAWS do
				table.insert(parts, f64(Random.new():NextNumber()))
			end
			jitter(parts, JITTER_DELTAS)
			return buffer.fromstring(table.concat(parts))
		end,
		Jitter = function(): buffer
			local parts: { string } = { f64(os.clock()) }
			jitter(parts, JITTER_DELTAS)
			return buffer.fromstring(table.concat(parts))
		end,
	}
end
--- Looks up Blake3 on demand. Security/Select checks its output before enabling it.
function Platform.Blake3(): ((buffer) -> buffer)?
	local ok, service, algorithm = pcall(function(): (any, any)
		return game:GetService("EncodingService"), (Enum :: any).HashAlgorithm.Blake3
	end)
	if not ok or service == nil or algorithm == nil then
		return nil
	end
	return function(b: buffer): buffer
		return service:ComputeBufferHash(b, algorithm)
	end
end

local function isPlayer(value: any): boolean
	if typeof(value) ~= "Instance" then
		return false
	end
	local instance: Instance = value
	return instance:IsA("Player")
end

local function within(instance: Instance, root: Instance?): boolean
	return root ~= nil and (instance == root or instance:IsDescendantOf(root))
end

function Platform.Host(realm: Shapes.Realm, packageRoot: Instance?): Shapes.Host
	local root = packageRoot or defaultRoot()
	local RunService = runService()
	-- Only clients resimulate. Check once before using the engine directly on sends.
	local isResimulating = function(): boolean
		return false
	end
	local never: boolean? = nil
	if realm ~= "Server" then
		-- Only server authority enables resimulation. Scripts cannot change
		-- Workspace.AuthorityMode, so clients in other modes can skip the check on each
		-- send.
		local read, server = pcall(function(): boolean
			return (workspace :: any).AuthorityMode == (Enum :: any).AuthorityMode.Server
		end)
		never = read and not server
		local ok, method = pcall(function(): any
			return (RunService :: any).IsResimulating
		end)
		if not never and ok and type(method) == "function" then
			local called, value = pcall(method, RunService)
			if called and type(value) == "boolean" then
				local engine: (RunService) -> boolean = method
				isResimulating = function(): boolean
					return engine(RunService)
				end
			end
		end
	end
	local Players = players()
	local studio = RunService:IsStudio()
	local rootParts: { [any]: BasePart } = setmetatable({}, { __mode = "k" }) :: any

	local running = RunService:IsRunning() and not Env.InActor()
	local host: Shapes.Host = {
		IsStudio = studio,
		IsRunning = running,
		IsLive = game.PlaceId ~= 0 and not studio,
		GetPlayers = function(): { any }
			return Players:GetPlayers()
		end,
		OnPlayerAdded = function(callback: (player: any) -> ()): Shapes.Disconnect
			local connection = Players.PlayerAdded:Connect(callback)
			return function()
				connection:Disconnect()
			end
		end,
		OnPlayerRemoving = function(callback: (player: any) -> ()): Shapes.Disconnect
			local connection = Players.PlayerRemoving:Connect(callback)
			return function()
				connection:Disconnect()
			end
		end,
		IsPlayer = isPlayer,
		InPlayers = function(player: any): boolean
			return isPlayer(player) and player.Parent == Players
		end,
		UserId = function(player: any): number
			-- The client host can start before LocalPlayer is available.
			return (player or Players.LocalPlayer).UserId
		end,
		Name = function(player: any): string
			return player.Name
		end,
		Ping = function(player: any?): number
			local target = player or Players.LocalPlayer
			if target == nil then
				return 0
			end
			local ok, ping = pcall(target.GetNetworkPing, target)
			return if ok and type(ping) == "number" then ping else 0
		end,
		RootPosition = function(player: any): Vector3?
			local character = player.Character
			if character == nil then
				return nil
			end
			local part = rootParts[player]
			if part == nil or part.Parent ~= character then
				local found = character:FindFirstChild("HumanoidRootPart")
				if found == nil or not found:IsA("BasePart") then
					rootParts[player] = nil
					return nil
				end
				part = found :: BasePart
				rootParts[player] = part
			end
			return (part :: BasePart).Position
		end,
		-- PlayerGui does not count, because a shop may show unsold tools in it.
		OwnsInstance = function(player: any, instance: Instance): boolean
			local ok, owned = pcall(function(): boolean
				return within(instance, player.Character) or within(instance, player:FindFirstChildOfClass("Backpack"))
			end)
			return ok and owned == true
		end,
		Kick = function(player: any, message: string)
			pcall(player.Kick, player, message)
		end,
		LocalPlayer = if realm == "Client" then Players.LocalPlayer else nil,
		IsLoaded = function(): boolean
			local ok, loaded = pcall(game.IsLoaded, game)
			return not ok or loaded == true
		end,
		IsResimulating = isResimulating,
		NeverResimulates = never,
		BindToClose = function(callback: () -> ())
			if realm == "Server" then
				pcall(game.BindToClose, game, callback)
			end
		end,
		OwnerStamp = function(stampRealm: Shapes.Realm, value: string?): string?
			local folder = root:FindFirstChild("Remotes")
			if folder == nil then
				return nil
			end
			local attribute = if stampRealm == "Server"
				then Const.OwnerAttribute.Server
				else Const.OwnerAttribute.Client
			if value ~= nil then
				pcall(folder.SetAttribute, folder, attribute, value)
			end
			local current = folder:GetAttribute(attribute)
			return if type(current) == "string" then current else nil
		end,
		ServerKey = function(value: buffer?): buffer?
			local folder = root:FindFirstChild("Remotes")
			if folder == nil then
				return nil
			end
			if value ~= nil then
				local hex = string.gsub(buffer.tostring(value), ".", function(c: string): string
					return string.format("%02x", string.byte(c))
				end)
				pcall(folder.SetAttribute, folder, Const.ServerKeyAttribute, hex)
				return value
			end
			local hex = folder:GetAttribute(Const.ServerKeyAttribute)
			if type(hex) ~= "string" or #hex ~= 64 or string.find(hex, "[^0-9a-f]") ~= nil then
				return nil
			end
			local key = buffer.create(32)
			for i = 0, 31 do
				buffer.writeu8(key, i, tonumber(string.sub(hex, 2 * i + 1, 2 * i + 2), 16) :: number)
			end
			return key
		end,
		ServerMode = function(value: string?): string?
			local folder = root:FindFirstChild("Remotes")
			if folder == nil then
				return nil
			end
			if value ~= nil then
				pcall(folder.SetAttribute, folder, Const.ServerModeAttribute, value)
				return value
			end
			local mode = folder:GetAttribute(Const.ServerModeAttribute)
			return if mode == "Off" or mode == "Integrity" then mode else nil
		end,
		Blake3 = Platform.Blake3(),
	}
	-- Each owner has an Actor bridge. ServerStorage keeps the server bridge private and
	-- clients create their own bridges locally.
	local bridgeParent: Instance = if realm == "Server" then game:GetService("ServerStorage") else root
	host.ActorBridgeListen = function(callback: (...any) -> (), owner: string): Shapes.Disconnect
		local event = Instance.new("BindableEvent")
		event.Name = BRIDGE .. owner
		event.Event:Connect(callback)
		event.Parent = bridgeParent
		return function()
			event:Destroy()
		end
	end
	host.ActorBridgeSend = function(owner: string, ...: any): boolean
		local event = bridgeParent:FindFirstChild(BRIDGE .. owner)
		if event == nil then
			return false
		end
		(event :: BindableEvent):Fire(...)
		return true
	end
	host.DebugListen = function(answer: (...any) -> ...any, owner: string): Shapes.Disconnect
		local ask = Instance.new("BindableFunction")
		ask.Name = DEBUG .. owner
		ask.OnInvoke = answer
		ask.Parent = bridgeParent
		return function()
			ask:Destroy()
		end
	end
	host.DebugAsk = function(owner: string, ...: any): (boolean, ...any)
		local ask = bridgeParent:FindFirstChild(DEBUG .. owner)
		if ask == nil then
			return false
		end
		return true, (ask :: BindableFunction):Invoke(...)
	end
	host.Replaced = function(old: (...any) -> ...any, new: (...any) -> ...any): boolean
		local was = scriptOf(old)
		return was ~= nil and not was:IsDescendantOf(game) and was ~= scriptOf(new)
	end
	return host
end

function Platform.Seams(realm: Shapes.Realm, packageRoot: Instance?): Shapes.Seams
	local root = packageRoot or defaultRoot()
	return {
		Transport = Transport.Roblox(realm, root),
		Clock = Platform.Clock(),
		Scheduler = Platform.Scheduler(),
		Entropy = Platform.Entropy(),
		Host = Platform.Host(realm, root),
	}
end

return Platform
