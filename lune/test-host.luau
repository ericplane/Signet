--!nonstrict
-- Provides a Roblox environment for Jest under Lune.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local task = require("@lune/task")
local installSnapshots = require("./snapshot-host")

local HOST_VERSION = 1

return function(options)
	options = options or {}
	local H = {
		IsolateModules = options.IsolateModules,
		DT = {}, -- private key for the host datatype name used by typeof
		NIL = {}, -- stored-nil sentinel for instance properties
		STATE = {}, -- private key for instance state
		Seed = options.Seed or tonumber(process.env.SIGNET_TEST_SEED) or 0x5161,
	}
	H.Reflection = roblox.getReflectionDatabase()

	local nativeTypeof = typeof
	local STATE, DT = H.STATE, H.DT
	function H.Typeof(value): string
		local kind = type(value)
		if kind == "table" then
			if rawget(value, STATE) ~= nil then
				return "Instance"
			end
			local name = rawget(value, DT)
			if name ~= nil then
				return name
			end
			return "table"
		elseif kind == "vector" then
			return "Vector3"
		end
		return nativeTypeof(value)
	end

	require("./host/Signal")(H)
	require("./host/Enum")(H)
	require("./host/Datatypes")(H)
	require("./host/Instances")(H)
	require("./host/Services")(H)
	require("./host/Loader")(H)
	require("./host/Project")(H)

	local profileLabels = {}
	local profileEnds = 0
	local shimDebug = {
		traceback = debug.traceback,
		info = debug.info,
		profilebegin = function(label: string)
			if H.CountProfileLabels then
				profileLabels[label] = (profileLabels[label] or 0) + 1
			end
		end,
		profileend = function()
			if H.CountProfileLabels then
				profileEnds += 1
			end
		end,
		setmemorycategory = function()
			return ""
		end,
		resetmemorycategory = function() end,
		dumpcodesize = function() end,
	}

	local shimTask = table.clone(task)
	H.InActor = false
	H.Parallel = false
	shimTask.synchronize = nil
	setmetatable(shimTask, {
		__index = function(_, key: string): any
			if key == "synchronize" then
				return if H.InActor then coroutine.isyieldable else error
			end
			return nil
		end,
	})
	shimTask.desynchronize = function()
		if not H.InActor then
			error("task.desynchronize() can only be called from a script that is a descendant of an Actor", 2)
		end
		if not coroutine.isyieldable() then
			error("attempt to yield across metamethod/C-call boundary", 2)
		end
	end

	local startedAt = os.clock()
	local Datatypes = H.Datatypes
	local globals = {
		assert = assert,
		error = error,
		ipairs = ipairs,
		next = next,
		pairs = pairs,
		pcall = pcall,
		xpcall = xpcall,
		rawequal = rawequal,
		rawget = rawget,
		rawlen = rawlen,
		rawset = rawset,
		getmetatable = getmetatable,
		setmetatable = setmetatable,
		select = select,
		tonumber = tonumber,
		tostring = tostring,
		type = type,
		unpack = table.unpack,
		newproxy = newproxy,
		gcinfo = gcinfo,
		collectgarbage = collectgarbage,
		setfenv = setfenv,

		bit32 = bit32,
		buffer = buffer,
		coroutine = coroutine,
		math = math,
		os = os,
		string = string,
		table = table,
		utf8 = utf8,
		vector = vector,
		debug = shimDebug,
		task = shimTask,

		print = H.Print,
		warn = H.Warn,
		typeof = H.Typeof,
		game = H.Game,
		Game = H.Game,
		workspace = H.Workspace,
		Workspace = H.Workspace,
		Enum = H.Enum,
		Instance = H.InstanceLib,
		plugin = nil,
		shared = {},
		_G = {},

		tick = function()
			return os.time() + (os.clock() % 1)
		end,
		time = function()
			return H.Clock.Time
		end,
		elapsedTime = function()
			return os.clock() - startedAt
		end,
		wait = function(seconds)
			local elapsed = shimTask.wait(seconds)
			return elapsed, os.clock() - startedAt
		end,
		delay = shimTask.delay,
		spawn = function(fn)
			shimTask.defer(fn)
		end,
		version = function()
			return "0.700.0.0"
		end,
		printidentity = function(prefix: string?)
			H.Print((prefix or "Current identity is") .. " 2")
		end,
		settings = function()
			return { Network = { IncomingReplicationLag = 0 }, Rendering = {}, Physics = {} }
		end,
		UserSettings = function()
			return {
				GetService = function(_self, name)
					return { Name = name }
				end,
			}
		end,
		stats = function()
			return H.Game:GetService("Stats")
		end,
	}
	for name, value in Datatypes do
		globals[name] = value
	end
	globals.loadstring = function(source: string, chunkName: string?)
		return H.Loader.LoadString(source, chunkName)
	end
	globals.getfenv = H.Loader.GetEnvironment
	globals.require = H.Loader.Default:RequireFrom(nil)
	H.Globals = globals

	local projectPath = options.Project or process.env.SIGNET_TEST_PROJECT or "test.project.json"
	if options.Place then
		H.Project.LoadPlace(options.Place)
	else
		assert(
			fs.isFile(projectPath),
			`Signet host: project file {projectPath} not found (run from the repository root)`
		)
		H.Project.Load(projectPath)
	end

	local game = H.Game
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	if options.RequireJest ~= false and projectPath == "test.project.json" then
		local devPackages = ReplicatedStorage:FindFirstChild("DevPackages")
		assert(
			devPackages and devPackages:FindFirstChild("Jest"),
			"Jest dependencies are missing. Run `wally install` first (DevPackages/), then retry."
		)
	end
	local signetDev = ReplicatedStorage:FindFirstChild("SignetDev")
	local testRoot = signetDev and signetDev:FindFirstChild("Test")

	installSnapshots(H, testRoot or ReplicatedStorage, process.env.SIGNET_UPDATE_SNAPSHOTS == "1")

	local Clock = H.Clock
	local Remotes = H.Remotes

	local function resetToggles()
		H.Realm = "Server"
		H.LocalPlayer = nil
		H.Studio = false
		H.Running = true
		H.Resimulating = false
		H.SignalBehavior = "Deferred"
		H.InActor = false
		H.Parallel = false
		Clock.Auto = true
		Clock.FrameRate = 60
		Remotes.Mode = "Record"
		table.clear(Remotes.Hooks)
		H.Output.Echo = true
	end

	local SignetHost = {
		Version = HOST_VERSION,
		IsLune = true,
		Game = game,
		TestRoot = testRoot,
		Env = table.freeze(table.clone(process.env)),
		Seed = H.Seed,

		Clock = {
			Step = function(frames: number?, dt: number?)
				Clock.Step(frames, dt)
			end,
			Advance = function(seconds: number)
				Clock.Advance(seconds)
			end,
			Pause = Clock.Pause,
			Resume = Clock.Resume,
			IsPaused = function(): boolean
				return not Clock.Auto
			end,
			Now = function(): number
				return Clock.Time
			end,
			Frame = function(): number
				return Clock.Frame
			end,
			ServerTime = Clock.ServerTime,
			SetFrameRate = function(hz: number)
				Clock.FrameRate = hz
			end,
			SetEpoch = function(unixSeconds: number)
				Clock.Epoch = unixSeconds
			end,
		},

		GetRealm = function(): string
			return H.Realm
		end,
		--- Selects "Server" or "Client". On the client, `localPlayer` becomes
		--- Players.LocalPlayer.
		SetRealm = function(realm: string, localPlayer)
			assert(realm == "Server" or realm == "Client", 'realm must be "Server" or "Client"')
			H.Realm = realm
			H.LocalPlayer = if realm == "Client" then localPlayer else nil
		end,
		SetStudio = function(value: boolean)
			H.Studio = value
		end,
		SetRunning = function(value: boolean)
			H.Running = value
		end,
		--- Sets RunService:IsResimulating() to return true or false. The "error"
		--- setting makes the call raise.
		SetResimulating = function(value: boolean | string)
			assert(type(value) == "boolean" or value == "error", 'resimulating must be a boolean or "error"')
			H.Resimulating = value
		end,
		-- Emulates an Actor so task.synchronize and task.desynchronize can run.
		SetActor = function(value: boolean)
			H.InActor = value
		end,
		--- Emulates an Actor's parallel phase. Both game:GetService and require raise,
		--- even for cached modules.
		SetParallel = function(value: boolean)
			H.Parallel = value
		end,
		--- Selects "Deferred", the Roblox default, or "Immediate" signal delivery.
		SetSignalBehavior = function(value: string)
			assert(value == "Deferred" or value == "Immediate", "signal behavior must be Deferred or Immediate")
			H.SignalBehavior = value
		end,
		FlushDeferred = function()
			H.FlushDeferred()
		end,
		--- Creates an Instance of any class. Scripts cannot create a PlayerGui.
		NewInstance = function(className: string)
			return H.NewInstance(className)
		end,

		Players = {
			Add = function(playerOptions)
				return H.AddPlayer(playerOptions)
			end,
			Remove = function(player)
				H.RemovePlayer(player)
			end,
			Clear = function()
				for _, player in game:GetService("Players"):GetPlayers() do
					H.RemovePlayer(player)
				end
			end,
			SetPing = function(player, seconds: number)
				H.PlayerPing[player] = seconds
			end,
			Kicks = function()
				return table.clone(H.Kicks)
			end,
		},

		Remotes = {
			--- Records calls by default. Choose "Loopback" to also deliver them in this
			--- process.
			SetMode = function(mode: string)
				assert(mode == "Record" or mode == "Loopback", "remote mode must be Record or Loopback")
				Remotes.Mode = mode
			end,
			Log = function()
				return table.clone(Remotes.Log)
			end,
			Clear = function()
				table.clear(Remotes.Log)
				table.clear(Remotes.Stats)
			end,
			Stats = function(remote)
				return Remotes.Stats[remote]
			end,
			-- Each fire calls the callback with Remote, Name, Method, Player, Args,
			-- Bytes, Unreliable, Dropped, Frame and Time in one entry.
			OnFire = function(callback)
				table.insert(Remotes.Hooks, callback)
				return function()
					local index = table.find(Remotes.Hooks, callback)
					if index then
						table.remove(Remotes.Hooks, index)
					end
				end
			end,
			SetUnreliableLimit = function(bytes: number)
				Remotes.UnreliableLimit = bytes
			end,
			EstimateBytes = H.EstimateRemoteBytes,
		},

		Output = {
			Entries = function()
				return table.clone(H.Output.Entries)
			end,
			Clear = function()
				table.clear(H.Output.Entries)
			end,
			SetEcho = function(value: boolean)
				H.Output.Echo = value
			end,
		},

		Profile = {
			Enable = function(value: boolean)
				H.CountProfileLabels = value
			end,
			Labels = function()
				return table.clone(profileLabels)
			end,
			Ends = function()
				return profileEnds
			end,
			Clear = function()
				table.clear(profileLabels)
				profileEnds = 0
			end,
		},

		--- Runs game:BindToClose callbacks as on shutdown and returns true when all
		--- finish.
		Close = function(timeout: number?)
			return H.Close(timeout)
		end,

		-- A client alongside a server needs its own module cache. Each scope can
		-- override globals and check a module with a guard before its first load.
		NewRequireScope = function(globalOverrides, guard)
			local scope = H.Loader.NewScope(globalOverrides, guard)
			return function(module)
				return scope:Require(module)
			end, function(module): boolean
				return scope.Cache[module] ~= nil
			end
		end,
		--- Starts a Script or LocalScript such as a package Boot script in a new
		--- thread.
		RunScript = function(script)
			return H.Loader.RunScript(script)
		end,
		Resolve = function(script, path: string)
			return H.Loader.Resolve(script, path)
		end,
		SourcePath = function(instance): string?
			return H.SourcePaths[instance]
		end,
		CreateInstance = function(className: string)
			return H.NewInstance(className)
		end,
		RegisterClass = function(name: string, superclass: string, tags)
			H.ExtraClasses[name] = { Superclass = superclass, Tags = tags or {} }
		end,
		GenerateGUID = H.GenerateGUID,

		--- JestSetup restores the realm, Studio and running flags, signal behaviour,
		--- clock, remote mode and echo after each test.
		ResetToggles = resetToggles,
		--- After each spec file JestSetup also removes all players and clears logs,
		--- kicks and profile labels in addition to restoring the toggles.
		Reset = function()
			resetToggles()
			for _, player in game:GetService("Players"):GetPlayers() do
				H.RemovePlayer(player)
			end
			H.FlushDeferred()
			table.clear(Remotes.Log)
			table.clear(Remotes.Stats)
			table.clear(H.Kicks)
			table.clear(profileLabels)
			profileEnds = 0
		end,
	}
	-- Expose the host as a global and through _G, which all modules share. Studio
	-- supplies neither, so `(_G :: any).__SignetHost` is nil there.
	globals.__SignetHost = SignetHost
	globals._G.__SignetHost = SignetHost

	local host = {
		H = H,
		Game = game,
		Globals = globals,
		TestRoot = testRoot,
		SignetHost = SignetHost,
		--- Requires a ModuleScript through the default scope with the same cache as
		--- Jest's host.
		Require = function(module)
			return H.Loader.Default:Require(module)
		end,
	}

	local heartbeatThread = nil
	--- Starts the automatic frame loop with one Clock.Step per real frame while
	--- Clock.Auto is true.
	function host.Start()
		if heartbeatThread then
			return
		end
		heartbeatThread = task.spawn(function()
			while true do
				local dt = task.wait(1 / Clock.FrameRate)
				if Clock.Auto then
					local ok, err = pcall(Clock.Step, 1, dt)
					if not ok then
						H.Warn("[Signet host] frame step failed: " .. tostring(err))
					end
				end
			end
		end)
	end
	function host.Stop()
		if heartbeatThread then
			pcall(task.cancel, heartbeatThread)
			heartbeatThread = nil
		end
	end

	return host
end
