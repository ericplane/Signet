--!nonstrict
-- Provides Roblox services, remotes, players and a controllable frame clock for tests.
local serde = require("@lune/serde")
local task = require("@lune/task")

return function(H)
	local Enum = H.Enum
	local NIL = H.NIL
	local STATE = H.STATE
	local Getter = H.Getter
	local Methods = H.ClassMethods
	local Props = H.ClassProps
	local Events = H.ClassEvents
	local Init = H.ClassInit

	H.Realm = "Server"
	H.LocalPlayer = nil
	H.Studio = false
	H.Running = true
	H.Resimulating = false

	local function isA(value, className: string): boolean
		return H.IsInstance(value) and rawget(value, STATE).Class.Is[className] == true
	end

	local nativePrint = print
	local nativeWarn = warn or print
	H.Output = { Entries = {}, Limit = 5000, Echo = true }

	local function record(kind, ...)
		local args = table.pack(...)
		for i = 1, args.n do
			args[i] = tostring(args[i])
		end
		local message = table.concat(args, " ", 1, args.n)
		local entries = H.Output.Entries
		table.insert(entries, { Type = kind, Message = message, Time = os.clock() })
		if #entries > H.Output.Limit then
			table.remove(entries, 1)
		end
		local logService = H.Services and H.Services.LogService
		if logService then
			local messageType = if kind == "Warning"
				then Enum.MessageType.MessageWarning
				elseif kind == "Error" then Enum.MessageType.MessageError
				else Enum.MessageType.MessageOutput
			H.FireEvent(logService, "MessageOut", message, messageType)
		end
		return message
	end

	function H.Print(...)
		record("Output", ...)
		if H.Output.Echo then
			nativePrint(...)
		end
	end

	function H.Warn(...)
		record("Warning", ...)
		if H.Output.Echo then
			nativeWarn(...)
		end
	end

	-- Virtual clock -----------------------------------------------------------

	local Clock = {
		Time = 0,
		Frame = 0,
		FrameRate = 60,
		Auto = true,
		Epoch = os.time(),
	}
	H.Clock = Clock
	local renderBindings = {}

	local function phase(runService, ...)
		local names = { ... }
		local args = names[#names]
		names[#names] = nil
		for _, name in names do
			H.FireEvent(runService, name, table.unpack(args, 1, args.n))
		end
		H.FlushDeferred()
	end

	--- Drains deferred handlers after each phase so callbacks run in Roblox order.
	function Clock.Step(frames: number?, dt: number?)
		local count = frames or 1
		local delta = dt or 1 / Clock.FrameRate
		local runService = H.Services.RunService
		for _ = 1, count do
			H.FlushDeferred()
			Clock.Time += delta
			Clock.Frame += 1
			if H.Realm == "Client" then
				phase(runService, "PreRender", "RenderStepped", table.pack(delta))
				local ordered = {}
				for name, binding in renderBindings do
					table.insert(ordered, { name = name, priority = binding.priority, fn = binding.fn })
				end
				table.sort(ordered, function(a, b)
					if a.priority == b.priority then
						return a.name < b.name
					end
					return a.priority < b.priority
				end)
				for _, binding in ordered do
					task.spawn(binding.fn, delta)
				end
			end
			phase(runService, "PreAnimation", table.pack(delta))
			phase(runService, "Stepped", table.pack(Clock.Time, delta))
			phase(runService, "PreSimulation", table.pack(delta))
			phase(runService, "Heartbeat", "PostSimulation", table.pack(delta))
		end
	end

	--- Steps whole frames until at least `seconds` of virtual time have passed.
	function Clock.Advance(seconds: number)
		local frames = math.max(1, math.ceil(seconds * Clock.FrameRate - 1e-9))
		Clock.Step(frames)
	end

	function Clock.Pause()
		Clock.Auto = false
	end
	function Clock.Resume()
		Clock.Auto = true
	end
	function Clock.Now(): number
		return Clock.Time
	end
	function Clock.ServerTime(): number
		return Clock.Epoch + Clock.Time
	end

	-- Remote arguments and delivery -------------------------------------------

	local Remotes = {
		-- Record only logs calls. Loopback also delivers them in this process.
		Mode = "Record",
		Log = {},
		LogLimit = 4096,
		Hooks = {},
		Stats = {}, -- [remote] = { Calls, Bytes, Dropped }
		-- Drop UnreliableRemoteEvent sends above this estimate in bytes.
		UnreliableLimit = 1000,
	}
	H.Remotes = Remotes

	local function estimateBytes(value, depth: number?): number
		local kind = H.Typeof(value)
		if value == nil then
			return 1
		elseif kind == "boolean" then
			return 1
		elseif kind == "number" then
			return 9
		elseif kind == "string" then
			return #value + 2
		elseif kind == "buffer" then
			return buffer.len(value) + 3
		elseif kind == "Vector3" then
			return 13
		elseif kind == "CFrame" then
			return 25
		elseif kind == "Instance" then
			return 6
		elseif kind == "EnumItem" then
			return 3
		elseif kind == "table" then
			if (depth or 0) > 32 then
				return 0
			end
			local total = 2
			for k, v in value do
				total += estimateBytes(k, (depth or 0) + 1) + estimateBytes(v, (depth or 0) + 1)
			end
			return total
		end
		return 9
	end
	H.EstimateRemoteBytes = estimateBytes

	-- Roblox copies buffers and tables and strips metatables. Functions and threads
	-- arrive as nil. Instances keep their identity and datatypes keep their values.
	local function copyValue(value, seen)
		local kind = type(value)
		if kind == "table" then
			if H.IsInstance(value) or rawget(value, H.DT) ~= nil then
				return value
			end
			if seen[value] then
				error("Remote argument contains a cyclic table", 0)
			end
			seen[value] = true
			local out = {}
			for k, v in value do
				local copiedKey = copyValue(k, seen)
				if copiedKey ~= nil then
					out[copiedKey] = copyValue(v, seen)
				end
			end
			seen[value] = nil
			return out
		elseif kind == "buffer" then
			local copy = buffer.create(buffer.len(value))
			buffer.copy(copy, 0, value)
			return copy
		elseif kind == "function" or kind == "thread" then
			return nil
		end
		return value
	end

	local function copyArgs(args)
		local out = { n = args.n }
		for i = 1, args.n do
			out[i] = copyValue(args[i], {})
		end
		return out
	end
	H.CopyRemoteArgs = function(...)
		local copied = copyArgs(table.pack(...))
		return table.unpack(copied, 1, copied.n)
	end

	local function logFire(remote, method: string, player, args)
		local bytes = 1 -- the number of arguments
		for i = 1, args.n do
			bytes += estimateBytes(args[i])
		end
		local unreliable = isA(remote, "UnreliableRemoteEvent")
		local entry = {
			Remote = remote,
			Name = rawget(remote, STATE).Name,
			Method = method,
			Player = player,
			Args = args,
			Bytes = bytes,
			Unreliable = unreliable,
			Dropped = unreliable and bytes > Remotes.UnreliableLimit,
			Frame = Clock.Frame,
			Time = Clock.Time,
		}
		table.insert(Remotes.Log, entry)
		if #Remotes.Log > Remotes.LogLimit then
			table.remove(Remotes.Log, 1)
		end
		local stats = Remotes.Stats[remote]
		if stats == nil then
			stats = { Calls = 0, Bytes = 0, Dropped = 0 }
			Remotes.Stats[remote] = stats
		end
		stats.Calls += 1
		stats.Bytes += bytes
		if entry.Dropped then
			stats.Dropped += 1
		end
		for _, hook in table.clone(Remotes.Hooks) do
			task.spawn(hook, entry)
		end
		return entry
	end

	local function deliver(entry)
		if Remotes.Mode ~= "Loopback" or entry.Dropped then
			return
		end
		local remote = entry.Remote
		local method = entry.Method
		local args = entry.Args
		if method == "FireServer" then
			local copied = copyArgs(args)
			H.FireEvent(remote, "OnServerEvent", entry.Player, table.unpack(copied, 1, copied.n))
		elseif method == "FireClient" then
			if H.LocalPlayer == nil or H.LocalPlayer == entry.Player then
				local copied = copyArgs(args)
				H.FireEvent(remote, "OnClientEvent", table.unpack(copied, 1, copied.n))
			end
		elseif method == "FireAllClients" then
			local copied = copyArgs(args)
			H.FireEvent(remote, "OnClientEvent", table.unpack(copied, 1, copied.n))
		end
	end

	-- DataModel and RunService ------------------------------------------------

	local fastFlags = {}
	local closeCallbacks = {}
	H.CloseCallbacks = closeCallbacks

	Props.DataModel = {
		PlaceId = 0,
		GameId = 0,
		JobId = "",
		CreatorId = 0,
		PlaceVersion = 0,
		PrivateServerId = "",
		PrivateServerOwnerId = 0,
		CreatorType = Getter(function()
			return Enum.CreatorType.User
		end),
	}
	Methods.DataModel = {
		GetService = function(self, name: string)
			if H.Parallel then
				-- The host supplies the error text for a parallel GetService call.
				error("GetService can not be used during the parallel phase", 2)
			end
			local service = H.FindService(name)
			if service then
				return service
			end
			local class = H.GetClass(name)
			if class == nil or not class.Tags.Service then
				error(`'{tostring(name)}' is not a valid Service name`, 2)
			end
			service = H.NewInstance(name)
			rawget(service, STATE).Name = name
			H.Instance.SetParent(service, self)
			return service
		end,
		FindService = function(_self, name: string)
			return H.FindService(name)
		end,
		BindToClose = function(_self, callback)
			if type(callback) ~= "function" then
				error("BindToClose expects a function", 2)
			end
			table.insert(closeCallbacks, callback)
		end,
		IsLoaded = function()
			return true
		end,
		GetEngineFeature = function()
			return false
		end,
		DefineFastFlag = function(_self, name, default)
			if fastFlags[name] == nil then
				fastFlags[name] = default
			end
			return fastFlags[name]
		end,
		GetFastFlag = function(_self, name)
			if fastFlags[name] == nil then
				error("Unknown fast flag: " .. tostring(name), 2)
			end
			return fastFlags[name]
		end,
	}
	Methods.DataModel.DefineFastInt = Methods.DataModel.DefineFastFlag
	Methods.DataModel.GetFastInt = Methods.DataModel.GetFastFlag
	Methods.DataModel.DefineFastString = Methods.DataModel.DefineFastFlag
	Methods.DataModel.GetFastString = Methods.DataModel.GetFastFlag
	Methods.DataModel.getService = Methods.DataModel.GetService
	Methods.DataModel.service = Methods.DataModel.GetService
	Events.DataModel = { Loaded = true, Close = true }

	Methods.RunService = {
		IsServer = function()
			return H.Realm == "Server"
		end,
		IsClient = function()
			return H.Realm == "Client"
		end,
		IsStudio = function()
			return H.Studio
		end,
		IsRunning = function()
			return H.Running
		end,
		IsRunMode = function()
			return H.Running and H.Studio
		end,
		IsEdit = function()
			return not H.Running
		end,
		IsResimulating = function()
			if H.Resimulating == "error" then
				error("IsResimulating is not available", 2)
			end
			return H.Resimulating == true
		end,
		BindToRenderStep = function(_self, name: string, priority: number, fn)
			renderBindings[name] = { priority = priority, fn = fn }
		end,
		UnbindFromRenderStep = function(_self, name: string)
			renderBindings[name] = nil
		end,
	}
	Events.RunService = {
		Heartbeat = true,
		PostSimulation = true,
		PreSimulation = true,
		Stepped = true,
		RenderStepped = true,
		PreRender = true,
		PreAnimation = true,
	}

	H.PlayerPing = setmetatable({}, { __mode = "k" })
	H.Kicks = {} -- list of { Player, Message }
	local nextUserId = 1

	-- Players -----------------------------------------------------------------

	Props.Players = {
		LocalPlayer = Getter(function()
			return H.LocalPlayer
		end),
		MaxPlayers = 50,
		PreferredPlayers = 50,
		RespawnTime = 5,
		CharacterAutoLoads = true,
		BubbleChat = false,
		ClassicChat = false,
	}

	local function playersService()
		return H.Services.Players
	end

	local function listPlayers()
		local out = {}
		for _, child in rawget(playersService(), STATE).Children do
			if rawget(child, STATE).ClassName == "Player" then
				table.insert(out, child)
			end
		end
		return out
	end

	Methods.Players = {
		GetPlayers = function()
			return listPlayers()
		end,
		GetPlayerByUserId = function(_self, userId: number)
			for _, player in listPlayers() do
				if player.UserId == userId then
					return player
				end
			end
			return nil
		end,
		GetPlayerFromCharacter = function(_self, character)
			for _, player in listPlayers() do
				if character ~= nil and player.Character == character then
					return player
				end
			end
			return nil
		end,
		GetNameFromUserIdAsync = function(_self, userId: number)
			return `Player{userId}`
		end,
		GetUserIdFromNameAsync = function(_self, name: string)
			for _, player in listPlayers() do
				if player.Name == name then
					return player.UserId
				end
			end
			error(`Players:GetUserIdFromNameAsync() failed because the user does not exist ({name})`, 2)
		end,
	}
	Methods.Players.getPlayers = Methods.Players.GetPlayers
	Events.Players = { PlayerAdded = true, PlayerRemoving = true, PlayerMembershipChanged = true }

	Props.Player = {
		UserId = 0,
		DisplayName = "",
		AccountAge = 0,
		MembershipType = Getter(function()
			return Enum.MembershipType.None
		end),
		Character = NIL,
		Team = NIL,
		Neutral = true,
		LocaleId = "en-us",
		FollowUserId = 0,
		HasVerifiedBadge = false,
		GameplayPaused = false,
		AutoJumpEnabled = true,
		CanLoadCharacterAppearance = true,
		CharacterAppearanceId = 0,
		RespawnLocation = NIL,
		ReplicationFocus = NIL,
	}

	--- Parents the joining player to Players before firing PlayerAdded.
	function H.AddPlayer(options)
		options = options or {}
		local userId = options.UserId or nextUserId
		nextUserId = math.max(nextUserId, userId) + 1
		local player = H.NewInstance("Player")
		local st = rawget(player, STATE)
		st.Name = options.Name or `Player{userId}`
		st.Props.UserId = userId
		st.Props.DisplayName = options.DisplayName or st.Name
		st.Props.AccountAge = options.AccountAge or 365
		H.PlayerPing[player] = options.Ping or 0
		player.Parent = playersService()
		H.FireEvent(playersService(), "PlayerAdded", player)
		return player
	end

	--- Fires PlayerRemoving before unparenting the departing player.
	function H.RemovePlayer(player)
		if player.Parent ~= playersService() then
			return
		end
		H.FireEvent(playersService(), "PlayerRemoving", player)
		player.Parent = nil
		if H.LocalPlayer == player then
			H.LocalPlayer = nil
		end
	end

	Methods.Player = {
		Kick = function(self, message: string?)
			table.insert(H.Kicks, { Player = self, Message = message or "" })
			H.RemovePlayer(self)
		end,
		GetNetworkPing = function(self)
			return H.PlayerPing[self] or 0
		end,
		LoadCharacter = function() end,
		ClearCharacterAppearance = function() end,
		IsInGroup = function()
			return false
		end,
		GetRankInGroup = function()
			return 0
		end,
		GetRoleInGroup = function()
			return "Guest"
		end,
		IsFriendsWith = function()
			return false
		end,
		HasAppearanceLoaded = function()
			return true
		end,
		GetJoinData = function()
			return {}
		end,
		DistanceFromCharacter = function()
			return 0
		end,
		RequestStreamAroundAsync = function() end,
	}
	Events.Player = {
		CharacterAdded = true,
		CharacterRemoving = true,
		CharacterAppearanceLoaded = true,
		Chatted = true,
		Idled = true,
		OnTeleport = true,
	}

	local function checkPlayer(player, method: string)
		if not isA(player, "Player") then
			error(`{method}: player argument must be a Player object`, 3)
		end
		if player.Parent ~= playersService() then
			error(`{method}: player {player.Name} is not connected to this server`, 3)
		end
	end

	-- Remote and bindable events and functions --------------------------------

	Methods.BaseRemoteEvent = {
		FireServer = function(self, ...)
			if H.Realm ~= "Client" then
				error("FireServer can only be called from the client", 2)
			end
			local entry = logFire(self, "FireServer", H.LocalPlayer, copyArgs(table.pack(...)))
			deliver(entry)
		end,
		FireClient = function(self, player, ...)
			if H.Realm ~= "Server" then
				error("FireClient can only be called from the server", 2)
			end
			checkPlayer(player, "FireClient")
			local entry = logFire(self, "FireClient", player, copyArgs(table.pack(...)))
			deliver(entry)
		end,
		FireAllClients = function(self, ...)
			if H.Realm ~= "Server" then
				error("FireAllClients can only be called from the server", 2)
			end
			local entry = logFire(self, "FireAllClients", nil, copyArgs(table.pack(...)))
			deliver(entry)
		end,
	}
	Events.BaseRemoteEvent = { OnServerEvent = true, OnClientEvent = true }

	Props.RemoteFunction = { OnServerInvoke = NIL, OnClientInvoke = NIL }
	Methods.RemoteFunction = {
		InvokeServer = function(self, ...)
			if H.Realm ~= "Client" then
				error("InvokeServer can only be called from the client", 2)
			end
			local entry = logFire(self, "InvokeServer", H.LocalPlayer, copyArgs(table.pack(...)))
			local callback = rawget(self, STATE).Props.OnServerInvoke
			if callback == nil or callback == NIL then
				error("InvokeServer: OnServerInvoke is not set in this Lune host process", 2)
			end
			return H.CopyRemoteArgs(callback(entry.Player, table.unpack(entry.Args, 1, entry.Args.n)))
		end,
		InvokeClient = function(self, player, ...)
			if H.Realm ~= "Server" then
				error("InvokeClient can only be called from the server", 2)
			end
			checkPlayer(player, "InvokeClient")
			local entry = logFire(self, "InvokeClient", player, copyArgs(table.pack(...)))
			local callback = rawget(self, STATE).Props.OnClientInvoke
			if callback == nil or callback == NIL then
				error("InvokeClient: OnClientInvoke is not set in this Lune host process", 2)
			end
			return H.CopyRemoteArgs(callback(table.unpack(entry.Args, 1, entry.Args.n)))
		end,
	}

	Methods.BindableEvent = {
		Fire = function(self, ...)
			H.FireEvent(self, "Event", H.CopyRemoteArgs(...))
		end,
	}
	Events.BindableEvent = { Event = true }
	Props.BindableFunction = { OnInvoke = NIL }
	Methods.BindableFunction = {
		Invoke = function(self, ...)
			local callback = rawget(self, STATE).Props.OnInvoke
			if callback == nil or callback == NIL then
				error("BindableFunction:Invoke: OnInvoke is not set", 2)
			end
			return callback(H.CopyRemoteArgs(...))
		end,
	}

	Props.ModuleScript = { Source = "" }
	Props.BaseScript = {
		Enabled = true,
		Disabled = false,
		LinkedSource = "",
		RunContext = Getter(function(_self, st)
			local value = st.Props.RunContext
			if value == nil or value == NIL then
				return Enum.RunContext.Legacy
			end
			return value
		end, function(_self, st, value)
			st.Props.RunContext = value
		end),
	}
	Props.Script = { Source = "" }
	Props.StringValue = { Value = "" }
	Props.NumberValue = { Value = 0 }
	Props.IntValue = { Value = 0 }
	Props.BoolValue = { Value = false }
	Props.ObjectValue = { Value = NIL }
	Props.Vector3Value = { Value = vector.zero }
	Props.CFrameValue = {
		Value = Getter(function(_self, st)
			local value = st.Props.Value
			return if value == nil then H.CFrame.identity else value
		end, function(_self, st, value)
			st.Props.Value = value
		end),
	}

	-- Parts, models and Workspace ---------------------------------------------

	Props.BasePart = {
		Position = Getter(function(self)
			return self.CFrame.Position
		end, function(self, st, value)
			local cf = self.CFrame
			st.Props.CFrame = cf.Rotation + value
		end),
		Orientation = Getter(function(self)
			local rx, ry, rz = self.CFrame:ToOrientation()
			return vector.create(math.deg(rx), math.deg(ry), math.deg(rz))
		end, function(self, st, value)
			local position = self.CFrame.Position
			st.Props.CFrame = H.CFrame.fromOrientation(math.rad(value.x), math.rad(value.y), math.rad(value.z))
				+ position
		end),
		AssemblyLinearVelocity = vector.zero,
		AssemblyAngularVelocity = vector.zero,
	}
	Methods.BasePart = {
		GetNetworkOwner = function()
			return nil
		end,
		SetNetworkOwner = function() end,
		CanSetNetworkOwnership = function()
			return true
		end,
		GetMass = function()
			return 1
		end,
	}
	Events.BasePart = { Touched = true, TouchEnded = true }

	Props.Model = {
		PrimaryPart = NIL,
	}
	Methods.PVInstance = {
		GetPivot = function(self)
			local st = rawget(self, STATE)
			if st.Class.Is.BasePart then
				return self.CFrame
			end
			local primary = st.Props.PrimaryPart
			if primary and primary ~= NIL then
				return primary.CFrame
			end
			return st.Props.WorldPivot or H.CFrame.identity
		end,
		PivotTo = function(self, cf)
			local st = rawget(self, STATE)
			if st.Class.Is.BasePart then
				self.CFrame = cf
			else
				st.Props.WorldPivot = cf
			end
		end,
	}

	Props.Workspace = {
		DistributedGameTime = Getter(function()
			return Clock.Time
		end),
		StreamingEnabled = false,
		CurrentCamera = NIL,
	}
	Methods.Workspace = {
		GetServerTimeNow = function()
			return Clock.Epoch + Clock.Time
		end,
		GetRealPhysicsFPS = function()
			return Clock.FrameRate
		end,
		Raycast = function()
			return nil
		end,
		Blockcast = function()
			return nil
		end,
		Spherecast = function()
			return nil
		end,
		Shapecast = function()
			return nil
		end,
		GetPartBoundsInBox = function()
			return {}
		end,
		GetPartBoundsInRadius = function()
			return {}
		end,
		GetPartsInPart = function()
			return {}
		end,
	}

	-- Use xorshift32 for repeatable GUIDs with Roblox's uppercase v4 layout.
	local GUID_SEED = 0x5C21BE01
	local guidState = GUID_SEED
	local HEX = "0123456789ABCDEF"
	local function nextNibble(): number
		guidState = bit32.bxor(guidState, bit32.lshift(guidState, 13))
		guidState = bit32.bxor(guidState, bit32.rshift(guidState, 17))
		guidState = bit32.bxor(guidState, bit32.lshift(guidState, 5))
		return guidState % 16
	end
	local function generateGuid(wrap: boolean?)
		local out = table.create(36)
		for i = 1, 36 do
			if i == 9 or i == 14 or i == 19 or i == 24 then
				out[i] = "-"
			elseif i == 15 then
				out[i] = "4"
			elseif i == 20 then
				local nibble = 8 + nextNibble() % 4
				out[i] = string.sub(HEX, nibble + 1, nibble + 1)
			else
				local nibble = nextNibble()
				out[i] = string.sub(HEX, nibble + 1, nibble + 1)
			end
		end
		local text = table.concat(out)
		if wrap == false then
			return text
		end
		return "{" .. text .. "}"
	end
	H.GenerateGUID = generateGuid

	Props.HttpService = { HttpEnabled = false }
	Methods.HttpService = {
		GenerateGUID = function(_self, wrapInCurlyBraces: boolean?)
			return generateGuid(if wrapInCurlyBraces == nil then true else wrapInCurlyBraces)
		end,
		ResetGuidSequence = function(_self, seed: number?)
			guidState = seed or GUID_SEED
		end,
		JSONEncode = function(_self, value)
			return serde.encode("json", value)
		end,
		JSONDecode = function(_self, text: string)
			return serde.decode("json", text)
		end,
		UrlEncode = function(_self, value: string)
			return (
				string.gsub(value, "([^%w%-_%.~])", function(char)
					return string.format("%%%02X", string.byte(char))
				end)
			)
		end,
		GetAsync = function()
			error("Http requests are not enabled. Enable via game settings", 2)
		end,
		PostAsync = function()
			error("Http requests are not enabled. Enable via game settings", 2)
		end,
		RequestAsync = function()
			error("Http requests are not enabled. Enable via game settings", 2)
		end,
	}

	local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	local B64_DECODE = {}
	for i = 1, 64 do
		B64_DECODE[string.byte(B64, i)] = i - 1
	end

	-- EncodingService ---------------------------------------------------------

	local function base64Encode(input: buffer): buffer
		local length = buffer.len(input)
		local out = table.create(math.ceil(length / 3) * 4)
		local i = 0
		while i < length do
			local a = buffer.readu8(input, i)
			local b = if i + 1 < length then buffer.readu8(input, i + 1) else 0
			local c = if i + 2 < length then buffer.readu8(input, i + 2) else 0
			local n = a * 65536 + b * 256 + c
			table.insert(out, string.sub(B64, bit32.rshift(n, 18) + 1, bit32.rshift(n, 18) + 1))
			table.insert(
				out,
				string.sub(B64, bit32.band(bit32.rshift(n, 12), 63) + 1, bit32.band(bit32.rshift(n, 12), 63) + 1)
			)
			table.insert(
				out,
				if i + 1 < length
					then string.sub(B64, bit32.band(bit32.rshift(n, 6), 63) + 1, bit32.band(bit32.rshift(n, 6), 63) + 1)
					else "="
			)
			table.insert(
				out,
				if i + 2 < length then string.sub(B64, bit32.band(n, 63) + 1, bit32.band(n, 63) + 1) else "="
			)
			i += 3
		end
		return buffer.fromstring(table.concat(out))
	end

	local function base64Decode(input: buffer): buffer
		local text = buffer.tostring(input)
		if #text % 4 ~= 0 then
			error("Base64Decode: input is not valid Base64", 3)
		end
		local out = {}
		for i = 1, #text, 4 do
			local values = table.create(4, 0)
			local pad = 0
			for j = 0, 3 do
				local byte = string.byte(text, i + j)
				if byte == 61 then -- '='
					if i + 3 < #text or j < 2 then
						error("Base64Decode: input is not valid Base64", 3)
					end
					pad += 1
					values[j + 1] = 0
				else
					if pad > 0 then
						error("Base64Decode: input is not valid Base64", 3)
					end
					local value = B64_DECODE[byte]
					if value == nil then
						error("Base64Decode: input is not valid Base64", 3)
					end
					values[j + 1] = value
				end
			end
			local n = values[1] * 262144 + values[2] * 4096 + values[3] * 64 + values[4]
			table.insert(out, string.char(bit32.rshift(n, 16)))
			if pad < 2 then
				table.insert(out, string.char(bit32.band(bit32.rshift(n, 8), 255)))
			end
			if pad < 1 then
				table.insert(out, string.char(bit32.band(n, 255)))
			end
		end
		return buffer.fromstring(table.concat(out))
	end

	local MAX_DECOMPRESSED = 1024 * 1024 * 1024

	-- Reads Frame_Content_Size from a zstd header. Returns nil for a missing or
	-- malformed field.
	local function zstdContentSize(input: buffer): number?
		local length = buffer.len(input)
		if length < 6 or buffer.readu32(input, 0) ~= 0xFD2FB528 then
			return nil
		end
		local descriptor = buffer.readu8(input, 4)
		local fcsFlag = bit32.rshift(descriptor, 6)
		local singleSegment = bit32.band(bit32.rshift(descriptor, 5), 1) == 1
		local dictFlag = bit32.band(descriptor, 3)
		if bit32.band(descriptor, 0x08) ~= 0 then
			return nil -- reserved bit
		end
		local offset = 5
		if not singleSegment then
			offset += 1
		end
		offset += ({ [0] = 0, 1, 2, 4 })[dictFlag]
		local size
		if fcsFlag == 0 then
			if not singleSegment then
				return nil
			end
			if offset + 1 > length then
				return nil
			end
			size = buffer.readu8(input, offset)
		elseif fcsFlag == 1 then
			if offset + 2 > length then
				return nil
			end
			size = buffer.readu16(input, offset) + 256
		elseif fcsFlag == 2 then
			if offset + 4 > length then
				return nil
			end
			size = buffer.readu32(input, offset)
		else
			if offset + 8 > length then
				return nil
			end
			size = buffer.readu32(input, offset) + buffer.readu32(input, offset + 4) * 4294967296
		end
		if size > MAX_DECOMPRESSED then
			return nil
		end
		return size
	end
	H.ZstdContentSize = zstdContentSize

	-- Roblox requires the decompressed size in the frame header. Lune's streaming
	-- encoder omits it.
	local function withContentSize(compressed: string, rawLength: number): buffer
		local input = buffer.fromstring(compressed)
		if zstdContentSize(input) ~= nil then
			return input
		end
		local descriptor = buffer.readu8(input, 4)
		local singleSegment = bit32.band(bit32.rshift(descriptor, 5), 1) == 1
		local dictFlag = bit32.band(descriptor, 3)
		local headerEnd = 5 + (if singleSegment then 0 else 1) + ({ [0] = 0, 1, 2, 4 })[dictFlag]
		local out = buffer.create(buffer.len(input) + 4)
		buffer.copy(out, 0, input, 0, headerEnd)
		buffer.writeu8(out, 4, bit32.bor(bit32.band(descriptor, 0x3F), 0x80))
		buffer.writeu32(out, headerEnd, rawLength)
		buffer.copy(out, headerEnd + 4, input, headerEnd)
		return out
	end

	local HASHES = { Md5 = "md5", Sha1 = "sha1", Sha256 = "sha256", Blake3 = "blake3" }
	local function hashHex(input: string | buffer, algorithm): string
		if not H.IsEnumItem(algorithm) or not algorithm:IsA("HashAlgorithm") then
			error("Unable to cast value to HashAlgorithm", 3)
		end
		local name = HASHES[algorithm.Name]
		if name == nil then
			error(
				`EncodingService: {algorithm.Name} is not available in the Lune host (Md5, Sha1, Sha256, Blake3 are)`,
				3
			)
		end
		return serde.hash(name, input)
	end
	local function hexToString(hex: string): string
		return (string.gsub(hex, "%x%x", function(pair)
			return string.char(tonumber(pair, 16) :: number)
		end))
	end

	local function checkZstd(algorithm)
		if algorithm ~= Enum.CompressionAlgorithm.Zstd then
			error("Unable to cast value to CompressionAlgorithm (Zstd expected)", 3)
		end
	end

	Methods.EncodingService = {
		Base64Encode = function(_self, input: buffer)
			return base64Encode(input)
		end,
		Base64Decode = function(_self, input: buffer)
			return base64Decode(input)
		end,
		CompressBuffer = function(_self, input: buffer, algorithm, level: number?)
			checkZstd(algorithm)
			local compressionLevel = level or 1
			if compressionLevel < -7 or compressionLevel > 22 or compressionLevel % 1 ~= 0 then
				error("CompressBuffer: compression level must be an integer from -7 to 22", 2)
			end
			return withContentSize(serde.compress("zstd", input, compressionLevel), buffer.len(input))
		end,
		DecompressBuffer = function(_self, input: buffer, algorithm)
			checkZstd(algorithm)
			local size = zstdContentSize(input)
			if size == nil then
				error("DecompressBuffer: data is invalid, corrupted, missing a size, or larger than 1GB", 2)
			end
			local ok, result = pcall(serde.decompress, "zstd", input)
			if not ok or #result ~= size then
				error("DecompressBuffer: data is invalid or corrupted", 2)
			end
			return buffer.fromstring(result)
		end,
		GetDecompressedBufferSize = function(_self, input: buffer, algorithm)
			checkZstd(algorithm)
			return zstdContentSize(input)
		end,
		ComputeBufferHash = function(_self, input: buffer, algorithm)
			return buffer.fromstring(hexToString(hashHex(input, algorithm)))
		end,
		ComputeStringHash = function(_self, input: string, algorithm)
			return hexToString(hashHex(input, algorithm))
		end,
	}

	-- Logs, tags and statistics -----------------------------------------------

	Methods.LogService = {
		GetLogHistory = function()
			local out = {}
			for _, entry in H.Output.Entries do
				table.insert(out, {
					message = entry.Message,
					messageType = if entry.Type == "Warning"
						then Enum.MessageType.MessageWarning
						else Enum.MessageType.MessageOutput,
					timestamp = entry.Time,
				})
			end
			return out
		end,
		ClearOutput = function()
			table.clear(H.Output.Entries)
		end,
	}
	Events.LogService = { MessageOut = true }

	local tagAdded, tagRemoved = {}, {}
	local function tagSignal(map, tag)
		local signal = map[tag]
		if signal == nil then
			signal = H.Signal.new("Tag:" .. tag)
			map[tag] = signal
		end
		return signal
	end
	function H.OnTagAdded(instance, tag)
		if tagAdded[tag] then
			tagAdded[tag]:Fire(instance)
		end
	end
	function H.OnTagRemoved(instance, tag)
		if tagRemoved[tag] then
			tagRemoved[tag]:Fire(instance)
		end
	end
	Methods.CollectionService = {
		AddTag = function(_self, instance, tag)
			instance:AddTag(tag)
		end,
		RemoveTag = function(_self, instance, tag)
			instance:RemoveTag(tag)
		end,
		HasTag = function(_self, instance, tag)
			return instance:HasTag(tag)
		end,
		GetTags = function(_self, instance)
			return instance:GetTags()
		end,
		GetTagged = function(_self, tag)
			local out = {}
			for _, descendant in H.Game:GetDescendants() do
				if rawget(descendant, STATE).Tags[tag] then
					table.insert(out, descendant)
				end
			end
			return out
		end,
		GetInstanceAddedSignal = function(_self, tag)
			return tagSignal(tagAdded, tag)
		end,
		GetInstanceRemovedSignal = function(_self, tag)
			return tagSignal(tagRemoved, tag)
		end,
	}

	Props.Stats = {
		DataReceiveKbps = 0,
		DataSendKbps = 0,
		HeartbeatTimeMs = 0,
		PhysicsReceiveKbps = 0,
		PhysicsSendKbps = 0,
		InstanceCount = 0,
		PrimitivesCount = 0,
		MovingPrimitivesCount = 0,
		ContactsCount = 0,
	}
	Methods.Stats = {
		GetTotalMemoryUsageMb = function()
			return collectgarbage("count") / 1024
		end,
		GetMemoryUsageMbForTag = function()
			return 0
		end,
	}

	Init.StarterPlayer = function(instance)
		for _, name in { "StarterPlayerScripts", "StarterCharacterScripts" } do
			local child = H.NewInstance(name)
			rawget(child, STATE).Name = name
			H.Instance.SetParent(child, instance)
		end
	end

	local game = H.NewInstance("DataModel")
	rawget(game, STATE).Name = "Game"
	H.Game = game

	function H.FindService(name: string)
		for _, child in rawget(game, STATE).Children do
			local st = rawget(child, STATE)
			if st.ClassName == name and st.Class.Tags.Service then
				return child
			end
		end
		return nil
	end

	H.Services = setmetatable({}, {
		__index = function(_self, name)
			local parallel = H.Parallel
			-- The host's own lookups run outside the script's parallel phase.
			H.Parallel = false
			local service = game:GetService(name)
			H.Parallel = parallel
			return service
		end,
	})

	-- Create these services at startup. The rest wait for the first GetService call.
	for _, name in
		{
			"Workspace",
			"Players",
			"Lighting",
			"ReplicatedFirst",
			"ReplicatedStorage",
			"ServerScriptService",
			"ServerStorage",
			"StarterGui",
			"StarterPack",
			"StarterPlayer",
			"SoundService",
			"Teams",
			"RunService",
			"HttpService",
			"LogService",
		}
	do
		game:GetService(name)
	end
	local camera = H.NewInstance("Camera")
	rawget(camera, STATE).Name = "Camera"
	H.Instance.SetParent(camera, H.Services.Workspace)
	rawget(H.Services.Workspace, STATE).Props.CurrentCamera = camera
	local terrain = H.NewInstance("Terrain")
	H.Instance.SetParent(terrain, H.Services.Workspace)
	rawget(H.Services.Workspace, STATE).Props.Terrain = terrain

	rawget(game, STATE).Props.JobId = generateGuid(false)

	--- Starts BindToClose callbacks in parallel and waits as a server does on shutdown.
	function H.Close(timeout: number?)
		H.FireEvent(game, "Close")
		local pending = #closeCallbacks
		for _, callback in closeCallbacks do
			task.spawn(function()
				pcall(callback)
				pending -= 1
			end)
		end
		local deadline = os.clock() + (timeout or 30)
		while pending > 0 and os.clock() < deadline do
			task.wait()
		end
		return pending == 0
	end

	H.Workspace = H.Services.Workspace
	return game
end
