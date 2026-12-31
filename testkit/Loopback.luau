--!strict
-- Runs server and client runtimes in one VM over a deterministic mock network.

local MockNet = require(script.Parent.MockNet)
local Forge = require(script.Parent.Forge)

local Loopback = {}

local HANDSHAKE_FRAMES = 600 -- maximum frames for handshakes
-- To keep HandlerCpu from delaying work, allow a full second of handler time per second
-- and an hour in one burst.
local REALTIME_OFF = table.freeze({ PerSecond = 1, Burst = 3600 })
local SETTLE_FRAMES = 8 -- maximum extra frames for Step to settle traffic
local AWAIT_FRAMES = 600
local IDLE_SECONDS = 2 -- idle seconds before a test thread's wait raises
-- A stalled machine should not exhaust the idle timeout in one engine frame. Cap each
-- frame's contribution in seconds.
local SLOW_FRAME = 1 / 15
local MAX_PLAYERS = 1000
local WAIT_THREAD = "SignetTest: sim.Wait needs a sim thread (a handler, a listener, sim.Spawn or sim.Await)"

local OPTION_KEYS = {
	Players = true,
	Seed = true,
	Conditions = true,
	Config = true,
	Defines = true,
	Manual = true,
	LoadDelay = true,
	Mode = true,
	Blake3 = true,
}
local CONDITION_KEYS = { Latency = true, Jitter = true, Loss = true, Duplicate = true, Reorder = true, Resend = true }
local PLAYER_KEYS = { UserId = true, LoadDelay = true, Blake3 = true }
local MODES = { Integrity = true, Off = true }
local LANES = { H = true, R = true, B = true, U = true, V = true }

type Watch = { Thread: thread, Idle: number, Cancel: () -> (), Over: boolean }

local function sortedKeys(set: { [string]: boolean }): string
	local keys = {}
	for key in set do
		table.insert(keys, key)
	end
	table.sort(keys)
	return table.concat(keys, ", ")
end

-- Signet's Raise skips frames inside SignetTest to report the developer's line.
local function raise(message: string): never
	local signet: any = (require :: any)((script.Parent :: any).Parent.Signet)
	return signet._Internal.Raise.Outside(script.Parent, message)
end

local function checkKeys(value: any, allowed: { [string]: boolean }, what: string)
	if value == nil then
		return
	end
	if type(value) ~= "table" then
		raise(`SignetTest.Loopback: {what} must be a table, got {typeof(value)}`)
	end
	for key in value do
		if not allowed[key] then
			raise(`SignetTest.Loopback: unknown {what} key '{tostring(key)}' (valid: {sortedKeys(allowed)})`)
		end
	end
end

local function finiteAtLeast(value: any, min: number, what: string): number?
	if value == nil then
		return nil
	end
	if type(value) ~= "number" or value ~= value or value < min or value == math.huge then
		raise(`SignetTest.Loopback: {what} must be a finite number >= {min}, got {tostring(value)}`)
	end
	return value
end

local function chance(value: any, what: string): number?
	local p = finiteAtLeast(value, 0, what)
	if p ~= nil and p > 1 then
		raise(`SignetTest.Loopback: {what} must be a probability in 0..1, got {p}`)
	end
	return p
end

local function flag(value: any, what: string): boolean?
	if value ~= nil and type(value) ~= "boolean" then
		raise(`SignetTest.Loopback: {what} must be a boolean, got {typeof(value)}`)
	end
	return value
end

-- Copy both tables before setting Profile.Mode so the caller's config stays intact.
local function serverConfig(config: any, mode: any): any
	if mode == nil then
		return config
	end
	if not MODES[mode] then
		raise(`SignetTest.Loopback: Mode must be "Integrity" or "Off", got {tostring(mode)}`)
	end
	local out = if config ~= nil then table.clone(config) else {}
	local profile = if out.Profile ~= nil then table.clone(out.Profile) else {}
	profile.Mode = mode
	out.Profile = profile
	return out
end

local function runtimeOptions(seams: any, realm: string, name: string, config: any?): any
	return {
		Realm = realm,
		Name = name,
		Default = false,
		Config = config,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
	}
end

local function refuseStop()
	error("Net.Stop: a sim's runtimes end with sim.Destroy() or sim.RemovePlayer(player)", 2)
end

-- Connects a server runtime and simulated clients over a fresh mock network.
function Loopback.New(net: any, bundle: any, options: any?): any
	local internal: any = if type(net) == "table" then net._Internal else nil
	if type(internal) ~= "table" then
		error(
			"SignetTest.Loopback: this Signet copy has no _Internal seam (SignetTest and Signet versions must match;"
				.. " a live client never has it)",
			3
		)
	end
	local Runtime = internal.Runtime
	-- Game modules see the runtime's API and the parts of Net shared by all runtimes.
	-- Stop always raises here.
	local function netOf(runtime: any): any
		local built: any = internal.Api.Build(runtime)
		local api = table.clone(built)
		for name, value in net do
			if name == "Stop" then
				api[name] = refuseStop
			elseif api[name] == nil and string.sub(name, 1, 1) ~= "_" then
				api[name] = value
			end
		end
		return table.freeze(setmetatable(api, getmetatable(net)) :: any)
	end
	local o: any = options or {}
	checkKeys(o, OPTION_KEYS, "option")
	checkKeys(o.Conditions, CONDITION_KEYS, "Conditions")

	local record = internal.BundleRecord(bundle)
	if record == nil then
		error("SignetTest.Loopback: the first argument must be a bundle returned by Net.Define", 3)
	end
	local records = { record }
	local seen = { [record] = true }
	if o.Defines ~= nil then
		if type(o.Defines) ~= "table" then
			error(`SignetTest.Loopback: Defines must be a list of bundles, got {typeof(o.Defines)}`, 3)
		end
		for i, extra in o.Defines do
			local r = internal.BundleRecord(extra)
			if r == nil then
				error(`SignetTest.Loopback: Defines[{i}] is not a bundle returned by Net.Define`, 3)
			end
			if not seen[r] then
				seen[r] = true
				table.insert(records, r)
			end
		end
	end

	local playerCount = o.Players
	if playerCount == nil then
		playerCount = 1
	elseif
		type(playerCount) ~= "number"
		or playerCount ~= playerCount // 1
		or playerCount < 0
		or playerCount > MAX_PLAYERS
	then
		error(`SignetTest.Loopback: Players must be an integer in 0..{MAX_PLAYERS}, got {tostring(playerCount)}`, 3)
	end
	local seed: number = o.Seed or 1
	if type(seed) ~= "number" or seed ~= seed or math.abs(seed) == math.huge then
		error(`SignetTest.Loopback: Seed must be a finite number, got {tostring(o.Seed)}`, 3)
	end
	local defaultLoadDelay = finiteAtLeast(o.LoadDelay, 0, "LoadDelay") or 0
	local manual = o.Manual == true
	local config = serverConfig(o.Config, o.Mode)
	local conditions: any = o.Conditions or {}

	local mock = MockNet.New({
		Seed = seed,
		Latency = finiteAtLeast(conditions.Latency, 0, "Conditions.Latency"),
		Jitter = finiteAtLeast(conditions.Jitter, 0, "Conditions.Jitter"),
		Loss = chance(conditions.Loss, "Conditions.Loss"),
		Duplicate = chance(conditions.Duplicate, "Conditions.Duplicate"),
		Reorder = chance(conditions.Reorder, "Conditions.Reorder"),
		Resend = finiteAtLeast(conditions.Resend, 0, "Conditions.Resend"),
		FakePlayers = (internal :: any).FakePlayers,
		Blake3 = (internal :: any).Platform.Roblox.Blake3(),
		ServerBlake3 = flag(o.Blake3, "Blake3"),
	})

	local sim: any = {}
	local players: { any } = {}
	local clients: { [any]: { Runtime: any, Seams: any, Faces: any?, Api: any?, Others: { [any]: any }? } } = {}
	-- ServerOf looks up faces by record. The first bundle's face is also sim.Server.
	local serverFaces: { [any]: any } = {}
	local violations: { [any]: { any } } = {}
	local destroyed = false
	local server: any = nil
	local violationConnection: any = nil

	local function alive(verb: string)
		if destroyed then
			raise(`SignetTest: sim.{verb}: this sim was destroyed`)
		end
	end

	local function clientOf(
		player: any,
		verb: string
	): { Runtime: any, Seams: any, Faces: any?, Api: any?, Others: { [any]: any }? }
		local client = clients[player]
		if client == nil then
			raise(
				`SignetTest: sim.{verb}: {tostring(player)} is not a player of this sim (removed, or from another sim)`
			)
		end
		return client
	end

	-- Raises the first thread error from the last steps with its traceback.
	local function raiseThreadErrors()
		local errors = MockNet.TakeErrors(mock)
		if errors[1] ~= nil then
			local more = if #errors > 1 then `\n(and {#errors - 1} more sim thread error(s))` else ""
			error("SignetTest: a sim thread errored: " .. errors[1] .. more, 0)
		end
	end

	-- Handler budgets measure the game's own CPU time. The server counts real time if
	-- the config, a member or a later Configure sets a budget.
	local budgeted, looked = false, 0
	local function measure()
		local set = server.Config.Server
		budgeted = set.ShieldCpu ~= math.huge or set.HandlerCpu.Burst ~= REALTIME_OFF.Burst
		while not budgeted and looked < #server.DefineList do
			looked += 1
			for _, member in server.DefineList[looked].Members do
				budgeted = budgeted or member.Record.Options.HandlerCpu ~= nil
			end
		end
		if budgeted then
			MockNet.MeasureCpu(mock)
		end
	end

	-- A test thread can wait forever if no other thread steps the simulation. Raise
	-- after enough idle engine frames. RunService still measures them when
	-- jest.useFakeTimers replaces task and os.
	local watches: { Watch } = {}
	-- A reply can put an outside thread in mock.Threads.
	local outside: { [thread]: boolean } = setmetatable({}, { __mode = "k" }) :: any
	local heartbeat: any = nil

	-- Waits outside the simulation --------------------------------------------

	local function onEngineFrame(dt: number)
		if watches[1] == nil then
			heartbeat:Disconnect()
			heartbeat = nil
			return
		end
		for _, watch in table.clone(watches) do
			watch.Idle += math.min(dt, SLOW_FRAME)
			local index = if watch.Idle < IDLE_SECONDS then nil else table.find(watches, watch)
			if index ~= nil then
				table.remove(watches, index)
				if coroutine.status(watch.Thread) == "suspended" then
					watch.Over = true
					watch.Cancel()
					task.spawn(watch.Thread)
				end
			end
		end
	end

	-- Yields and raises `message` if the idle timeout ends the wait.
	local function watched(message: string, cancel: () -> ()): ...any
		local thread = coroutine.running()
		if internal.Signal.IsRunningCallback() then
			-- OnReady and Observe use a Signal runner the scheduler has yet to see.
			mock.Threads[thread] = true
		elseif not mock.Threads[thread] then
			outside[thread] = true
		end
		if not outside[thread] or not coroutine.isyieldable() then
			return coroutine.yield()
		end
		local watch: Watch = { Thread = thread, Idle = 0, Cancel = cancel, Over = false }
		table.insert(watches, watch)
		if heartbeat == nil then
			heartbeat = game:GetService("RunService").Heartbeat:Connect(onEngineFrame)
		end
		local got = table.pack(coroutine.yield())
		if watch.Over then
			raise(message)
		end
		local index = table.find(watches, watch)
		if index ~= nil then
			table.remove(watches, index)
		end
		return table.unpack(got, 1, got.n)
	end

	local function watchedWait(what: string, cancel: () -> ()): ...any
		return watched(
			`SignetTest: {what} would wait forever, since nothing steps the sim while your test waits.`
				.. " Put it in sim.Await(function() return ... end), or in sim.Spawn if the test goes on meanwhile.",
			cancel
		)
	end

	local function frame()
		for _, watch in watches do
			watch.Idle = 0
		end
		if not budgeted then
			measure()
		end
		MockNet.Step(mock)
		raiseThreadErrors()
	end

	local function anyPending(): boolean
		if Runtime.Pending(server) then
			return true
		end
		for _, client in clients do
			if Runtime.Pending(client.Runtime) then
				return true
			end
		end
		return false
	end

	local function settle()
		for _ = 1, SETTLE_FRAMES do
			if MockNet.InFlight(mock) == 0 and not anyPending() then
				return
			end
			frame()
		end
	end

	local function ready(player: any): boolean
		local client = clients[player]
		return client ~= nil and Runtime.IsReady(client.Runtime, nil) and Runtime.IsReady(server, player)
	end

	-- A refused client never becomes ready, but its handshake is over.
	local function refused(player: any): boolean
		local client = clients[player]
		local session = if client ~= nil then client.Runtime.Client else nil
		return session ~= nil and session.State == "Rejected"
	end

	local function awaitHandshakes(list: { any })
		for _ = 1, HANDSHAKE_FRAMES do
			local waiting = nil
			for _, player in list do
				if clients[player] ~= nil and not ready(player) and not refused(player) then
					waiting = player
					break
				end
			end
			if waiting == nil then
				settle()
				-- Machine speed can change the number of handshake frames. Clear the
				-- resting flag so the server always sends on the next step.
				local air = server.Sched.Air
				if air ~= nil then
					air[6] = false -- resting flag in Sched/Stream.Air
				end
				return
			end
			frame()
		end
		local names = {}
		for _, player in list do
			if clients[player] ~= nil and not ready(player) then
				table.insert(names, tostring(player))
			end
		end
		error(
			`SignetTest: handshake did not complete within {HANDSHAKE_FRAMES} frames ({table.concat(names, ", ")} not Ready)`,
			0
		)
	end

	-- The client and its place in sim.Players exist before a PlayerAdded listener runs.
	mock.BeforeAdded = function(player: any)
		local seams = MockNet.ClientSeams(mock, player)
		local rt = Runtime.New(runtimeOptions(seams, "Client", "Client:" .. player.Name, nil))
		rt.Watched = watchedWait
		clients[player] = { Runtime = rt, Seams = seams, Faces = nil, Api = nil }
		table.insert(players, player)
		for _, r in records do
			Runtime.Register(rt, r)
		end
	end

	-- Client startup and teardown ---------------------------------------------

	local function addClient(playerOptions: any): any
		checkKeys(playerOptions, PLAYER_KEYS, "AddPlayer option")
		local po: any = playerOptions or {}
		local loadDelay = finiteAtLeast(po.LoadDelay, 0, "LoadDelay") or defaultLoadDelay
		local player = MockNet.AddPlayer(
			mock,
			{ UserId = po.UserId, LoadDelay = loadDelay, Blake3 = flag(po.Blake3, "AddPlayer option Blake3") }
		)
		local client = clients[player]
		if client == nil then
			raiseThreadErrors()
			return player -- a PlayerAdded listener removed it
		end
		local rt, seams = client.Runtime, client.Seams
		if loadDelay > 0 then
			-- The client owns its boot timer so leaving cancels startup.
			seams.Scheduler.Delay(loadDelay, function()
				if not destroyed and clients[player] ~= nil then
					Runtime.Start(rt)
				end
			end)
		else
			Runtime.Start(rt)
		end
		raiseThreadErrors()
		return player
	end

	local function destroy()
		if destroyed then
			return
		end
		destroyed = true
		internal.Env.Sims -= 1
		local firstError = nil
		if violationConnection ~= nil then
			violationConnection:Disconnect()
		end
		local runtimes = {}
		for _, player in players do
			table.insert(runtimes, clients[player].Runtime)
		end
		if server ~= nil then
			table.insert(runtimes, server)
		end
		for _, rt in runtimes do
			if rt.State ~= "Stopped" then
				local ok, err = pcall(Runtime.Stop, rt)
				if not ok and firstError == nil then
					firstError = err
				end
			end
		end
		MockNet.Destroy(mock)
		table.clear(watches)
		table.clear(players)
		table.clear(clients)
		table.clear(violations)
		table.clear(serverFaces)
		if firstError ~= nil then
			error(firstError, 0)
		end
	end

	local function build()
		server = Runtime.New(runtimeOptions(MockNet.ServerSeams(mock), "Server", "Server", config))
		server.Watched = watchedWait
		-- Real CPU budgets can shed simulated traffic when the test machine is busy.
		-- Enable them only when configured.
		local set = if type(config) == "table" and type(config.Server) == "table" then config.Server else {}
		local off = {
			ShieldCpu = if set.ShieldCpu == nil then math.huge else nil,
			HandlerCpu = if set.HandlerCpu == nil then REALTIME_OFF else nil,
		}
		sim._HandlerCpuOff = off.HandlerCpu ~= nil
		if next(off) ~= nil then
			Runtime.Configure(server, { Server = off })
		end
		for _, r in records do
			Runtime.Register(server, r)
		end
		violationConnection = server.Signals.Violation:Connect(function(player: any, violation: any)
			local list = violations[player]
			if list == nil then
				list = {}
				violations[player] = list
			end
			table.insert(list, violation)
		end)
		Runtime.Start(server)
		raiseThreadErrors()
		sim._ServerRuntime = server
		sim.Server = internal.Faces.Build(server, record, "Server")
		sim.ServerNet = netOf(server)
		for _ = 1, playerCount do
			addClient(nil)
		end
		if not manual then
			awaitHandshakes(players)
		end
	end

	sim.Players = players
	sim._MockNet = mock
	sim._Records = records

	-- Server and client faces -------------------------------------------------

	-- Returns the first bundle's client face for the player.
	function sim.As(player: any): any
		alive("As")
		local client = clientOf(player, "As")
		if client.Faces == nil then
			client.Faces = internal.Faces.Build(client.Runtime, record, "Client")
		end
		return client.Faces
	end

	-- Looks up the original bundle or one registered through options.Defines.
	local function recordOf(other: any, verb: string): any
		local r = internal.BundleRecord(other)
		if r == nil or not seen[r] then
			raise(
				`SignetTest: sim.{verb}: not a bundle of this sim (pass it to SignetTest.Loopback, first or in Defines)`
			)
		end
		return r
	end

	-- Build each additional bundle's server face tree on first use and keep it for
	-- later calls.
	local function serverTreeOf(r: any): any
		local faces = serverFaces[r]
		if faces == nil then
			faces = internal.Faces.Build(server, r, "Server")
			serverFaces[r] = faces
		end
		return faces
	end

	-- Each player's client needs its own cached face tree for each additional bundle.
	local function clientTreeOf(r: any, player: any, verb: string): any
		local client = clientOf(player, verb)
		local others: { [any]: any } = client.Others or {}
		client.Others = others
		local faces = others[r]
		if faces == nil then
			faces = internal.Faces.Build(client.Runtime, r, "Client")
			others[r] = faces
		end
		return faces
	end

	-- Returns the server face of a registered bundle.
	function sim.ServerOf(other: any): any
		alive("ServerOf")
		local r = recordOf(other, "ServerOf")
		if r == record then
			return sim.Server
		end
		return serverTreeOf(r)
	end

	-- Returns a registered bundle's client face for the player.
	function sim.AsOf(other: any, player: any): any
		alive("AsOf")
		local r = recordOf(other, "AsOf")
		clientOf(player, "AsOf")
		if r == record then
			return sim.As(player)
		end
		return clientTreeOf(r, player, "AsOf")
	end

	-- Returns the Signet API bound to the player's client runtime.
	function sim.ClientNet(player: any): any
		alive("ClientNet")
		local client = clientOf(player, "ClientNet")
		if client.Api == nil then
			client.Api = netOf(client.Runtime)
		end
		return client.Api
	end

	function sim._ClientRuntime(player: any): any
		return clientOf(player, "_ClientRuntime").Runtime
	end

	-- Advances the requested number of frames and settles zero-latency deliveries.
	function sim.Step(frames: number?)
		alive("Step")
		local n = frames or 1
		if type(n) ~= "number" or n ~= n // 1 or n < 0 or n == math.huge then
			error(`SignetTest: sim.Step: frames must be an integer >= 0, got {tostring(frames)}`, 2)
		end
		for _ = 1, n do
			frame()
		end
		settle()
	end

	-- Advances the simulation for the requested duration in seconds.
	function sim.Run(seconds: number)
		alive("Run")
		if type(seconds) ~= "number" or seconds ~= seconds or seconds < 0 or seconds == math.huge then
			error(`SignetTest: sim.Run: seconds must be a finite number >= 0, got {tostring(seconds)}`, 2)
		end
		for _ = 1, math.floor(seconds / mock.Dt + 0.5) do
			frame()
		end
	end

	-- Steps the simulation until the callback returns or the frame limit expires.
	function sim.Await(fn: () -> ...any, maxFrames: number?): ...any
		alive("Await")
		if type(fn) ~= "function" then
			error(`SignetTest: sim.Await: expected a function, got {typeof(fn)}`, 2)
		end
		local limit = maxFrames or AWAIT_FRAMES
		if type(limit) ~= "number" or limit ~= limit // 1 or limit < 0 then
			error(`SignetTest: sim.Await: maxFrames must be an integer >= 0, got {tostring(maxFrames)}`, 2)
		end
		local done = false
		local results: any = nil
		MockNet.Spawn(mock, function()
			results = table.pack(pcall(fn))
			done = true
		end)
		raiseThreadErrors()
		local frames = 0
		while not done do
			if frames >= limit then
				error(
					`SignetTest: sim.Await: the function did not return within {limit} frames`
						.. " (pass more as the second argument; a wait on the real clock, such as task.wait, never ends"
						.. " in a sim: wait with sim.Wait)",
					2
				)
			end
			frame()
			frames += 1
		end
		if not results[1] then
			-- Preserve the original error so a CallFailure stays a CallFailure.
			error(results[2], 0)
		end
		return table.unpack(results, 2, results.n)
	end

	-- Starts a callback on a simulated thread.
	function sim.Spawn(fn: (...any) -> (), ...: any): thread
		alive("Spawn")
		local thread = MockNet.Spawn(mock, fn, ...)
		raiseThreadErrors()
		return thread
	end

	-- Yields the calling simulation thread and returns the elapsed simulated seconds.
	function sim.Wait(seconds: number?): number
		alive("Wait")
		if
			seconds ~= nil and (type(seconds) ~= "number" or seconds ~= seconds or seconds < 0 or seconds == math.huge)
		then
			error(`SignetTest: sim.Wait: seconds must be a finite number >= 0, got {tostring(seconds)}`, 2)
		end
		if internal.Signal.IsRunningCallback() then
			-- The scheduler may never have seen Signal's listener thread.
			mock.Threads[coroutine.running()] = true
		end
		local thread = coroutine.running()
		if not coroutine.isyieldable() or not mock.Threads[thread] then
			error(WAIT_THREAD, 2)
		end
		local scheduler = MockNet.ServerSeams(mock).Scheduler
		if not outside[thread] then
			return scheduler.Wait(seconds)
		end
		local start = mock.Now
		local timer = scheduler.Delay(seconds or 0, thread :: any)
		watched(WAIT_THREAD, function()
			scheduler.Cancel(timer)
		end)
		return mock.Now - start
	end

	-- Player notifications ----------------------------------------------------

	-- Game listeners run after the runtime's player listeners.
	local function playerHook(verb: string, removing: boolean, callback: any): any
		alive(verb)
		if type(callback) ~= "function" then
			error(`SignetTest: sim.{verb}: expected a function, got {typeof(callback)}`, 3)
		end
		local host = MockNet.ServerSeams(mock).Host
		local stop = if removing then host.OnPlayerRemoving(callback) else host.OnPlayerAdded(callback)
		local connection: any = { Connected = true }
		function connection.Disconnect()
			if connection.Connected then
				connection.Connected = false
				stop()
			end
		end
		connection.Destroy = connection.Disconnect
		return connection
	end

	-- Subscribes to subsequent player joins.
	function sim.OnPlayerAdded(callback: (player: any) -> ()): any
		return playerHook("OnPlayerAdded", false, callback)
	end

	-- Subscribes to removals while the departing player is still present.
	function sim.OnPlayerRemoving(callback: (player: any) -> ()): any
		return playerHook("OnPlayerRemoving", true, callback)
	end

	-- Joins a simulated client and completes its handshake unless manual mode is
	-- enabled.
	function sim.AddPlayer(playerOptions: any?): any
		alive("AddPlayer")
		local player = addClient(playerOptions)
		if not manual then
			awaitHandshakes({ player })
		end
		return player
	end

	-- Both kicks and sim.RemovePlayer must stop the client and remove it from the
	-- simulation.
	mock.AfterRemoving = function(player: any)
		local client = clients[player]
		if client == nil then
			return
		end
		clients[player] = nil
		local i = table.find(players, player)
		if i then
			table.remove(players, i)
		end
		Runtime.Stop(client.Runtime)
	end

	-- Disconnects the player and stops its client runtime.
	function sim.RemovePlayer(player: any)
		alive("RemovePlayer")
		clientOf(player, "RemovePlayer")
		MockNet.RemovePlayer(mock, player)
		raiseThreadErrors()
	end

	-- Freezes the server for the given number of frames while clients keep sending.
	function sim.Stall(frames: number)
		alive("Stall")
		MockNet.Stall(mock, frames)
	end

	-- Forged requests and raw frames ------------------------------------------

	-- A forged call returns immediately. The reply settles the handle by matching the
	-- request's correlation id.
	local function forgedCall(pending: any): any
		return table.freeze({
			Corr = pending.Corr,
			Settled = function(): boolean
				return pending.Settled == true
			end,
			Result = function(): any
				if not pending.Settled then
					return nil
				end
				if pending.Status == 0 then
					return table.freeze({ Ok = true, Value = pending.Value })
				end
				return table.freeze({ Ok = false, Error = pending.Error })
			end,
		})
	end

	local forgedKeys = 0

	-- Try the first bundle's own path before looking up "<Define>.<path>" across all
	-- bundles.
	local function memberAt(path: any): (any, any, string?)
		if type(path) ~= "string" then
			return nil, nil, nil
		end
		local member = record.ByPath[path]
		if member ~= nil then
			return member, record, path
		end
		for _, r in records do
			local prefix = r.Name .. "."
			if string.sub(path, 1, #prefix) == prefix then
				local rest = string.sub(path, #prefix + 1)
				member = r.ByPath[rest]
				if member ~= nil then
					return member, r, rest
				end
			end
		end
		return nil, nil, nil
	end

	-- Follows the dotted member path `rest` through the face tree.
	local function faceAt(tree: any, rest: string): any
		local face = tree
		for part in string.gmatch(rest, "[^%.]+") do
			face = face[part]
		end
		return face
	end

	function sim._Member(path: string): (any, any, ((player: any) -> any)?)
		alive("_Member")
		local member, r, rest = memberAt(path)
		if member == nil or rest == nil then
			return nil, nil, nil
		end
		local serverTree = if r == record then sim.Server else serverTreeOf(r)
		return member,
			faceAt(serverTree, rest),
			function(player: any): any
				return faceAt(if r == record then sim.As(player) else clientTreeOf(r, player, "_Member"), rest)
			end
	end

	local function forge(player: any, path: string, key: string?, keyed: boolean, ...: any): any
		local client = clientOf(player, "Forge")
		local member = memberAt(path)
		if member == nil then
			local hint = if #records > 1
				then " (a member of another bundle of the sim takes its define's name first: 'Shop.Buy')"
				else ""
			raise(`SignetTest: sim.Forge: {record.Name} has no member '{tostring(path)}'{hint}`)
		end
		local kind = member.Kind
		local call = kind == "Call"
		if kind ~= "ToServer" and kind ~= "Duplex" and not call then
			raise(
				`SignetTest: sim.Forge: {member.FullName} is a {kind}; Forge sends client->server events (ToServer, Duplex) and Call requests`
			)
		end
		if keyed and not call then
			raise(`SignetTest: sim.ForgeCall: {member.FullName} is a {kind}, not a Call`)
		end
		local schema = if member.Tuple then member.Args elseif call then member.RequestSchema else member.Schema
		local ok, body, len, refs = pcall(Forge.Encode, net, schema, member.Tuple, "C2S", ...)
		if not ok then
			raise(tostring(body))
		end
		local ms = Runtime.Member(client.Runtime, member)
		if not call then
			local delivery = member.Options.Delivery
			local lane = if delivery == "Reliable" or delivery == "Unordered" then "R" else "U"
			Runtime.AppendRaw(client.Runtime, ms, body, len, refs, lane)
			return nil
		end
		if member.Options.Idempotent and key == nil then
			forgedKeys += 1
			key = `SignetTest.Forge#{forgedKeys}` -- a fresh key per forged request
		elseif not member.Options.Idempotent then
			key = nil
		end
		local sent, pending = pcall(Runtime.AppendRawCall, client.Runtime, ms, body, len, refs, key)
		if not sent then
			raise(pending)
		end
		return forgedCall(pending)
	end

	-- Sends a payload to a simulated member without send-side validation.
	function sim.Forge(player: any, path: string, ...: any): any
		alive("Forge")
		return forge(player, path, nil, false, ...)
	end

	-- Sends a forged call request with the supplied idempotency key.
	function sim.ForgeCall(player: any, path: string, key: string?, ...: any): any
		alive("ForgeCall")
		if key ~= nil and type(key) ~= "string" then
			error(`SignetTest: sim.ForgeCall: key must be a string or nil, got {typeof(key)}`, 2)
		end
		return forge(player, path, key, true, ...)
	end

	-- Delivers raw remote arguments to the simulated server lane.
	function sim.Inject(player: any, lane: string, frameBuffer: buffer, ...: any)
		alive("Inject")
		clientOf(player, "Inject")
		if not LANES[lane] then
			error(`SignetTest: sim.Inject: lane must be "H", "R", "B", "U" or "V", got {tostring(lane)}`, 2)
		end
		MockNet.Deliver(mock, player, lane, frameBuffer, ...)
		raiseThreadErrors()
	end

	-- Returns the player's recorded violations in order.
	function sim.Violations(player: any): { any }
		alive("Violations")
		local list = violations[player]
		return if list ~= nil then table.clone(list) else {}
	end

	-- Returns the server runtime's network statistics.
	function sim.Stats(): any
		alive("Stats")
		return Runtime.Stats(server)
	end

	-- Stops every runtime and detaches the simulated players.
	sim.Destroy = destroy

	-- A failed handshake or registration must tear down any runtimes that have already
	-- started.
	internal.Env.Sims += 1
	local ok, err = pcall(build)
	if not ok then
		pcall(destroy)
		error(err, 0)
	end
	return sim
end

return Loopback
