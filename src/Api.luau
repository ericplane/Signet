--!optimize 1
--!strict
-- Realm bindings create the default runtime on first use.

local Shapes = require(script.Parent.Core.Shapes)
local Types = require(script.Parent.Types)
local Const = require(script.Parent.Core.Const)
local Defaults = require(script.Parent.Core.Defaults)
local Env = require(script.Parent.Core.Env)
local Raise = require(script.Parent.Core.Raise)
local Signal = require(script.Parent.Core.Signal)
local Version = require(script.Parent.Version)
local Runtime = require(script.Parent.Runtime)
local PlatformRoblox = require(script.Parent.Platform.Roblox)
local PlatformTransport = require(script.Parent.Platform.Transport)
local Define = require(script.Parent.Schema.Define)
local Faces = require(script.Parent.Schema.Faces)
local Node = require(script.Parent.Schema.Node)
local Compile = require(script.Parent.Schema.Compile)
local Canon = require(script.Parent.Schema.Canon)
local Options = require(script.Parent.Schema.Options)
-- Requiring Signet must leave the engine unloaded, so load RPC on first use.
local function rpc(): typeof(require(script.Parent.Rpc.Rpc))
	return require(script.Parent.Rpc.Rpc) :: any
end
-- Live games never load the Studio audit.
local function lazyAudit(): any
	return (require :: any)(script.Parent.Debug.Audit)
end
local Use = require(script.Parent.Features.Use)
local Groups = require(script.Parent.Features.Groups)
local Near = require(script.Parent.Features.Near)
local Log = require(script.Parent.Features.Log)

type Runtime = Shapes.Runtime

local Api = {}

-- Errors should point to game code. Skip the realm implementation and its binding.
local LEVEL = 3
local SEVERITIES = { "Info", "Low", "High", "Critical" }
local ITER_KEYS = { "Max" }
local ON_LOG_KEYS = { "Replace" }

local default: Runtime? = nil
local defaultRelease: { () -> () } = {}
type Startup = { Runtime: Runtime, Owner: thread }
local starting: Startup? = nil

local function failStartup(rt: Runtime, problem: any)
	local p = rt :: any
	p._StartFailure = { problem }
	if p._EngineState ~= "Ready" then
		p._EngineState, p._EngineError = "Failed", problem
	end
end

local function activeStartup(rt: Runtime): Startup?
	if rt.State == "Stopped" then
		return nil
	end
	local active = starting
	if active and active.Runtime == rt and coroutine.status(active.Owner) == "dead" then
		starting = nil
		failStartup(rt, "Signet: startup was cancelled; call Net.Stop before starting again")
	end
	local failure = (rt :: any)._StartFailure
	if failure then
		error(failure[1], 0)
	end
	return if active and active.Runtime == rt then active else nil
end

local describe = Raise.Describe

local function loadServerConfig(): { [string]: any }?
	local found, module = pcall(function()
		return game:GetService("ServerScriptService"):FindFirstChild("SignetConfig")
	end)
	if not found or module == nil then
		return nil
	end
	if not module:IsA("ModuleScript") then
		error("Signet: ServerScriptService.SignetConfig must be a ModuleScript that returns a Net.Config table", 0)
	end
	local loaded, config = pcall(require, module)
	if not loaded then
		error(`Signet: ServerScriptService.SignetConfig failed to load: {config}`, 0)
	elseif type(config) ~= "table" then
		error(`Signet: ServerScriptService.SignetConfig must return a Net.Config table, got {describe(config)}`, 0)
	end
	return config
end

--- Applies server settings before startup, even when a send starts the engine early.
function Api.Prepare(rt: Runtime): ()
	(rt :: any)._Prepare = nil
	local config = loadServerConfig()
	if config ~= nil then
		local issue = Runtime.Configure(rt, config :: any)
		if issue ~= nil then
			error(issue, 0)
		end
	end
end

local function release()
	local list = defaultRelease
	defaultRelease = {}
	for _, disconnect in list do
		disconnect()
	end
end

-- If the package's Boot scripts do not run, start after two Heartbeats.
local function scheduleNoBoot(rt: Runtime)
	if rt.EditMode then
		return
	end
	local beats = 0
	local done = false
	local disconnect: Shapes.Disconnect
	disconnect = rt.Scheduler.OnHeartbeat(function()
		if done then
			return
		end
		beats += 1
		if beats < Defaults.Caps.NoBootHeartbeats then
			return
		end
		done = true
		disconnect()
		-- The caller that started the runtime already received the error.
		if default ~= rt or rt.State ~= "Created" or (rt :: any)._StartFailure or activeStartup(rt) then
			return
		end
		Log.Once(
			nil,
			"NO_BOOT",
			"NO_BOOT",
			"Warn",
			'Signet: the Boot scripts did not run, so networking started from the first script that required Signet and that script owns its connections. Mount the package project ("$path": "default.project.json") so Boot owns them.'
		)
		Api.Start()
	end)
	table.insert(defaultRelease, function()
		if not done then
			done = true
			disconnect()
		end
	end)
end

function Api.Default(): Runtime
	local rt = default
	if rt ~= nil and rt.State ~= "Stopped" then
		return rt
	end
	local realm = Env.Realm()
	if realm == nil and Env.InActor() then
		error(
			"Signet: called inside an Actor (a separate Luau VM) in a parallel phase, where Roblox services cannot be read. Index your defines' .Server or .Client once in the Actor's serial phase (the top of its script); its sends may then run in parallel.",
			0
		)
	elseif realm == nil then
		error("Signet: no default runtime outside Roblox; use SignetTest", 0)
	end
	local seams = PlatformRoblox.Seams(realm)
	local created = Runtime.New({
		Realm = realm,
		Name = realm,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
		Default = true,
	})
	if realm == "Server" and not created.EditMode then
		(created :: any)._Prepare = Api.Prepare
	end
	release()
	default = created
	for _, record in Define.All() do
		Runtime.Register(created, record)
	end
	table.insert(
		defaultRelease,
		Define.OnDefine(function(record: Shapes.DefineRecord)
			if default == created and created.State ~= "Stopped" then
				Runtime.Register(created, record)
			end
		end)
	)
	scheduleNoBoot(created)
	return created
end

function Api.Start(): ()
	local rt = Api.Default()
	local active = activeStartup(rt)
	if rt.State ~= "Created" or rt.EditMode or active then
		return
	end
	local token: Startup = { Runtime = rt, Owner = coroutine.running() }
	starting = token
	local function alive(): boolean
		return default == rt and rt.State == "Created"
	end
	local ok, problem = pcall(function()
		local prepare: ((Runtime) -> ())? = (rt :: any)._Prepare
		if prepare ~= nil then
			prepare(rt)
		end
		if alive() then
			Define.SetSizeTable(rt.Config.Debug.SizeTable)
			Runtime.Preload(rt, alive)
			if alive() then
				Runtime.Start(rt)
				if rt.Studio and rt.Realm == "Server" then
					lazyAudit().Arm(rt)
				end
			end
		end
	end)
	if starting == token then
		starting = nil
	end
	if not ok then
		if rt.State ~= "Stopped" then
			failStartup(rt, problem)
		end
		error(problem, 0)
	end
end

function Api.Stop(): ()
	local rt = default
	default = nil
	if starting and starting.Runtime == rt then
		starting = nil
	end
	release()
	if rt ~= nil and rt.State ~= "Stopped" then
		Runtime.Stop(rt)
	end
end

-- Let startup finish in stages so a waiter does not force a synchronous engine load.
local function awaitStartup(rt: Runtime, timeout: number?): (boolean, number?)
	activeStartup(rt)
	local deadline = if timeout ~= nil then rt.Clock.Now() + timeout else nil
	while
		default == rt
		and (rt.State == "Created" or (rt :: any)._Connecting)
		and not rt.EditMode
		and (rt :: any)._EngineState ~= "Failed"
	do
		local active = activeStartup(rt)
		if active and active.Runtime == rt and active.Owner == coroutine.running() then
			error("Signet: WaitReady cannot wait for startup from inside that same startup", 0)
		end
		if deadline and rt.Clock.Now() >= deadline then
			return false, 0
		end
		rt.Scheduler.Wait()
	end
	activeStartup(rt)
	return true, if deadline then math.max(0, deadline - rt.Clock.Now()) else nil
end

local function expectFunction(name: string, value: any)
	if type(value) ~= "function" then
		Raise.User(`Signet: {name} expects a function, got {describe(value)}`)
	end
end

local function needsNetwork(rt: Runtime, name: string)
	local refused = Runtime.NoNetwork(rt, name)
	if refused ~= nil then
		Raise.User(refused)
	end
end

-- With anywhere set, a server operation also works where Signet does not run the
-- network, such as in an Actor or a second copy.
local function serverOnly(rt: Runtime, name: string, anywhere: boolean?)
	if rt.Realm ~= "Server" then
		Raise.User(`Signet: {name} is server-only; this code runs on the client.`)
	elseif not anywhere then
		needsNetwork(rt, name)
	end
end

local function clientOnly(rt: Runtime, name: string)
	if rt.Realm ~= "Client" then
		Raise.User(`Signet: {name} is client-only; this code runs on the server.`)
	end
	needsNetwork(rt, name)
end

local function expectPlayer(rt: Runtime, name: string, player: any)
	if not rt.Host.IsPlayer(player) then
		Raise.User(`Signet: {name} expects a Player, got {Raise.SimPlayer(player, rt.Default) or describe(player)}`)
	end
end

local function expectTimeout(name: string, timeout: any)
	if timeout ~= nil and (type(timeout) ~= "number" or timeout ~= timeout or timeout <= 0) then
		Raise.User(`Signet: {name}: timeout must be a number of seconds > 0, got {describe(timeout)}`)
	end
end

-- Server operations -----------------------------------------------------------
local Server = {}

function Server.OnReady(rt: Runtime, callback: any): Types.Connection
	serverOnly(rt, "Net.Server.OnReady")
	expectFunction("Net.Server.OnReady", callback)
	return rt.Signals.Ready:Connect(callback)
end

function Server.IsReady(rt: Runtime, player: any): boolean
	serverOnly(rt, "Net.Server.IsReady")
	expectPlayer(rt, "Net.Server.IsReady", player)
	return Runtime.IsReady(rt, player)
end

function Server.WaitReady(rt: Runtime, player: any, timeout: any): boolean
	serverOnly(rt, "Net.Server.WaitReady")
	expectPlayer(rt, "Net.Server.WaitReady", player)
	expectTimeout("Net.Server.WaitReady", timeout)
	local started, remaining = awaitStartup(rt, timeout)
	if not started then
		return false
	end
	local ready = Runtime.WaitReady(rt, player, remaining)
	return ready
end

function Server.OnHandshakeFailed(rt: Runtime, callback: any): Types.Connection
	serverOnly(rt, "Net.Server.OnHandshakeFailed")
	expectFunction("Net.Server.OnHandshakeFailed", callback)
	return rt.Signals.HandshakeFailed:Connect(callback)
end

function Server.OnViolation(rt: Runtime, callback: any): Types.Connection
	serverOnly(rt, "Net.Server.OnViolation")
	expectFunction("Net.Server.OnViolation", callback)
	return rt.Signals.Violation:Connect(callback)
end

function Server.Flag(rt: Runtime, player: any, reason: any, severity: any): ()
	serverOnly(rt, "Net.Server.Flag")
	expectPlayer(rt, "Net.Server.Flag", player)
	if type(reason) ~= "string" then
		error(`Signet: Net.Server.Flag: reason must be a string, got {describe(reason)}`, LEVEL)
	end
	if type(severity) ~= "string" or table.find(SEVERITIES, severity) == nil then
		local hint = ""
		if type(severity) == "string" then
			for _, candidate in SEVERITIES do
				if string.lower(candidate) == string.lower(severity) then
					hint = ` (did you mean "{candidate}"? severities are PascalCase)`
				end
			end
		end
		error(
			`Signet: Net.Server.Flag: severity must be "Info" | "Low" | "High" | "Critical", got {describe(severity)}{hint}`,
			LEVEL
		)
	end
	Runtime.Flag(rt, player, reason, severity)
end

function Server.Score(rt: Runtime, player: any): number
	serverOnly(rt, "Net.Server.Score")
	expectPlayer(rt, "Net.Server.Score", player)
	return Runtime.Score(rt, player)
end

function Server.IsQuarantined(rt: Runtime, player: any): boolean
	serverOnly(rt, "Net.Server.IsQuarantined")
	expectPlayer(rt, "Net.Server.IsQuarantined", player)
	return Runtime.IsQuarantined(rt, player)
end

function Server.Unquarantine(rt: Runtime, player: any): ()
	serverOnly(rt, "Net.Server.Unquarantine")
	expectPlayer(rt, "Net.Server.Unquarantine", player)
	Runtime.Unquarantine(rt, player)
end

local function expectDefineName(name: string, define: any)
	if type(define) ~= "string" or define == "" then
		Raise.User(
			`Signet: {name}: define must be a define name (the first argument of Net.Define), got {describe(define)}`
		)
	end
end

function Server.Grant(rt: Runtime, player: any, define: any): ()
	serverOnly(rt, "Net.Server.Grant")
	expectPlayer(rt, "Net.Server.Grant", player)
	expectDefineName("Net.Server.Grant", define)
	Runtime.Grant(rt, player, define)
end

function Server.Revoke(rt: Runtime, player: any, define: any): ()
	serverOnly(rt, "Net.Server.Revoke")
	expectPlayer(rt, "Net.Server.Revoke", player)
	expectDefineName("Net.Server.Revoke", define)
	Runtime.Revoke(rt, player, define)
end

--- Marks a decoy without changing the schema clients see.
function Server.MarkDecoy(rt: Runtime, path: any): ()
	serverOnly(rt, "Net.Server.MarkDecoy")
	if type(path) ~= "string" then
		Raise.User(`Signet: Net.Server.MarkDecoy expects a member's full name ("Admin.GiveCash"), got {describe(path)}`)
	end
	local problem = Runtime.MarkDecoy(rt, path)
	if problem ~= nil then
		Raise.User(problem)
	end
end

function Server.OnBacklog(rt: Runtime, callback: any): Types.Connection
	serverOnly(rt, "Net.Server.OnBacklog")
	expectFunction("Net.Server.OnBacklog", callback)
	return rt.Signals.Backlog:Connect(callback)
end

function Server.OnResyncNeeded(rt: Runtime, callback: any): Types.Connection
	serverOnly(rt, "Net.Server.OnResyncNeeded")
	expectFunction("Net.Server.OnResyncNeeded", callback)
	return rt.Signals.ResyncNeeded:Connect(callback)
end

function Server.SetBudget(rt: Runtime, player: any, bytesPerSecond: any): ()
	serverOnly(rt, "Net.Server.SetBudget")
	expectPlayer(rt, "Net.Server.SetBudget", player)
	local problem = Runtime.SetBudget(rt, player, bytesPerSecond)
	if problem ~= nil then
		error(problem, LEVEL)
	end
end

function Server.StatsFor(rt: Runtime, player: any): Types.PlayerStats
	serverOnly(rt, "Net.Server.StatsFor")
	expectPlayer(rt, "Net.Server.StatsFor", player)
	return Runtime.StatsFor(rt, player)
end

function Server.RotateGroupKey(rt: Runtime): ()
	serverOnly(rt, "Net.Server.RotateGroupKey")
	Runtime.RotateGroupKey(rt)
end

-- A build can omit Security, so load ticket support on first use.
local function tickets(): any
	return (require :: any)(script.Parent.Core.CryptoLink).Tickets()
end

local function expectTicket(name: string, ticket: any)
	if type(ticket) ~= "string" then
		Raise.User(`Signet: {name} expects a ticket from Net.Server.Issue, got {describe(ticket)}`)
	end
end

function Server.Issue(rt: Runtime, player: any, scope: any, data: any, options: any): any
	serverOnly(rt, "Net.Server.Issue")
	expectPlayer(rt, "Net.Server.Issue", player)
	Runtime.Engine(rt)
	return tickets().Issue(rt, player, scope, data, options)
end

function Server.Void(rt: Runtime, ticket: any): boolean
	serverOnly(rt, "Net.Server.Void")
	expectTicket("Net.Server.Void", ticket)
	return tickets().Void(rt, ticket)
end

function Server.TicketData(rt: Runtime, ticket: any): any
	serverOnly(rt, "Net.Server.TicketData")
	expectTicket("Net.Server.TicketData", ticket)
	return tickets().Data(rt, ticket)
end

-- Client operations -----------------------------------------------------------
local Client = {}

function Client.OnReady(rt: Runtime, callback: any): Types.Connection
	clientOnly(rt, "Net.Client.OnReady")
	expectFunction("Net.Client.OnReady", callback)
	return rt.Signals.Ready:Connect(callback)
end

function Client.IsReady(rt: Runtime): boolean
	clientOnly(rt, "Net.Client.IsReady")
	return Runtime.IsReady(rt, nil)
end

function Client.WaitReady(rt: Runtime, timeout: any): (boolean, Types.WaitReadyFailure?)
	clientOnly(rt, "Net.Client.WaitReady")
	expectTimeout("Net.Client.WaitReady", timeout)
	local started, remaining = awaitStartup(rt, timeout or Defaults.Caps.ClientWaitReadyTimeout)
	if not started then
		return false, "Timeout"
	end
	local ready, failure = Runtime.WaitReady(rt, nil, remaining)
	return ready, failure :: any
end

function Client.OnRejected(rt: Runtime, callback: any): Types.Connection
	clientOnly(rt, "Net.Client.OnRejected")
	expectFunction("Net.Client.OnRejected", callback)
	return rt.Signals.Rejected:Connect(callback)
end

function Client.OnQuarantined(rt: Runtime, callback: any): Types.Connection
	clientOnly(rt, "Net.Client.OnQuarantined")
	expectFunction("Net.Client.OnQuarantined", callback)
	return rt.Signals.Quarantined:Connect(callback)
end

-- Shared operations -----------------------------------------------------------
local Realm = {}

function Realm.Use(rt: Runtime, middleware: any): Types.Connection
	local ok, result = pcall(Use.Add, rt, middleware)
	if not ok then
		error(result, LEVEL)
	end
	return result
end

function Realm.Configure(rt: Runtime, config: any): ()
	if type(config) ~= "table" then
		error(`Signet: Net.Configure expects a Net.Config table, got {describe(config)}`, LEVEL)
	end
	local profile = config.Profile
	if rt.Realm == "Server" and type(profile) == "table" and profile.Mode == "Integrity" then
		local link = (require :: any)(script.Parent.Core.CryptoLink)
		if not link.Present() then
			error(link.Missing(), LEVEL)
		end
	end
	local ok, problem = pcall(Runtime.Configure, rt, config)
	if not ok or problem ~= nil then
		error(problem, LEVEL)
	end
	if rt.Default then
		Define.SetSizeTable(rt.Config.Debug.SizeTable)
	end
end

function Realm.Stats(rt: Runtime): Types.NetStats
	return Runtime.Stats(rt)
end

function Realm.Flush(rt: Runtime): ()
	Runtime.Flush(rt)
end

function Realm.Now(rt: Runtime): number
	return rt.Clock.ServerTime()
end

function Realm.Ping(rt: Runtime, player: any): number
	if player ~= nil and rt.Realm == "Server" and not rt.Host.IsPlayer(player) then
		local got = Raise.SimPlayer(player, rt.Default) or describe(player)
		error(`Signet: Net.Ping expects a Player (or nothing), got {got}`, LEVEL)
	end
	if rt.Realm == "Client" then
		return rt.Host.Ping(nil)
	end
	return if player == nil then 0 else rt.Host.Ping(player)
end

function Realm.Group(rt: Runtime, name: any): Types.Group
	serverOnly(rt, "Net.Group", true)
	local ok, group = pcall(Groups.Get, rt, name)
	if not ok then
		error(group, LEVEL)
	end
	return group
end

function Realm.Near(rt: Runtime, origin: any, radius: any, exclude: any): (player: Player) -> boolean
	serverOnly(rt, "Net.Near", true)
	if typeof(origin) ~= "Vector3" then
		error(`Signet: Net.Near expects a Vector3 origin, got {describe(origin)}`, LEVEL)
	elseif type(radius) ~= "number" or radius ~= radius or radius < 0 or radius == math.huge then
		error(`Signet: Net.Near expects a finite radius >= 0, got {describe(radius)}`, LEVEL)
	end
	if exclude ~= nil and not rt.Host.IsPlayer(exclude) then
		local got = Raise.SimPlayer(exclude, rt.Default) or describe(exclude)
		error(`Signet: Net.Near expects a Player to exclude (or nil), got {got}`, LEVEL)
	end
	return Near.Predicate(rt, origin, radius, exclude)
end

Realm.Server = Server
Realm.Client = Client
Api.Realm = table.freeze(Realm)

function Api.Build(rt: Runtime): Types.RealmApi
	local cached = rt.Api
	if cached ~= nil then
		return cached
	end
	local function bind(source: { [string]: any }): any
		local out: { [string]: any } = {}
		for name, fn in source do
			local call: (...any) -> ...any = fn
			out[name] = function(...)
				return call(rt, ...)
			end
		end
		table.freeze(out)
		return out
	end
	local api: Types.RealmApi = {
		Server = bind(Server),
		Client = bind(Client),
		Use = function(middleware: Types.Middleware): Types.Connection
			return Realm.Use(rt, middleware)
		end,
		Configure = function(config: Types.Config)
			Realm.Configure(rt, config)
		end,
		Stats = function(): Types.NetStats
			return Realm.Stats(rt)
		end,
		Flush = function()
			Realm.Flush(rt)
		end,
		Now = function(): number
			return Realm.Now(rt)
		end,
		Ping = function(player: Player?): number
			return Realm.Ping(rt, player)
		end,
		Group = function(name: string): Types.Group
			return Realm.Group(rt, name)
		end,
		Near = function(origin: Vector3, radius: number, exclude: Player?): (player: Player) -> boolean
			return Realm.Near(rt, origin, radius, exclude)
		end,
		Debug = Api.DebugFor(rt),
	}
	table.freeze(api :: any)
	rt.Api = api
	return api
end

function Api.Iter(face: any, options: Types.IterOptions?): () -> (number?, ...any)
	local rt, ms, side = Faces.Info(face)
	if rt == nil or ms == nil then
		error(`Signet: Net.Iter expects an event face (net.Hit), got {describe(face)}`, LEVEL)
	end
	local kind = ms.Record.Kind
	local receives = kind == "Duplex"
		or (side == "Server" and kind == "ToServer")
		or (side == "Client" and kind == "ToClient")
	if not receives then
		error(
			`Signet: Net.Iter: {ms.FullName} is not an event the {string.lower(side :: string)} receives; poll the face its listeners use`,
			LEVEL
		)
	end
	local max: number? = nil
	if options ~= nil then
		if type(options) ~= "table" then
			error(`Signet: Net.Iter: options must be a table (\{ Max }), got {describe(options)}`, LEVEL)
		end
		for key in options :: any do
			if key ~= "Max" then
				local suggestion = if type(key) == "string" then Options.DidYouMean(key, ITER_KEYS) else nil
				local hint = if suggestion ~= nil then `did you mean '{suggestion}'? ` else ""
				error(`Signet: Net.Iter: unknown option {describe(key)} ({hint}valid: Max)`, LEVEL)
			end
		end
		local value = options.Max
		if value ~= nil and (type(value) ~= "number" or value % 1 ~= 0 or value < 1 or value == math.huge) then
			error(`Signet: Net.Iter: Max must be a positive integer, got {describe(value)}`, LEVEL)
		end
		max = value
	end
	local iterator, problem = Runtime.Iter(rt :: Runtime, ms, max)
	if problem ~= nil then
		error(problem, LEVEL)
	end
	return iterator
end

function Api.OnLog(sink: (record: Types.LogRecord) -> (), options: Types.OnLogOptions?): Types.Connection
	if type(sink) ~= "function" then
		error(`Signet: Net.OnLog expects a function, got {describe(sink)}`, LEVEL)
	end
	local replace = false
	if options ~= nil then
		if type(options) ~= "table" then
			error(`Signet: Net.OnLog: options must be a table (\{ Replace }), got {describe(options)}`, LEVEL)
		end
		for key in options :: any do
			if key ~= "Replace" then
				local suggestion = if type(key) == "string" then Options.DidYouMean(key, ON_LOG_KEYS) else nil
				local hint = if suggestion ~= nil then `did you mean '{suggestion}'? ` else ""
				error(`Signet: Net.OnLog: unknown option {describe(key)} ({hint}valid: Replace)`, LEVEL)
			end
		end
		if options.Replace ~= nil and type(options.Replace) ~= "boolean" then
			error(`Signet: Net.OnLog: Replace must be true or false, got {describe(options.Replace)}`, LEVEL)
		end
		replace = options.Replace == true
	end
	return Log.OnLog(sink, replace)
end

function Api.CancelToken(): Types.CancelToken
	return rpc().NewCancelToken()
end

function Api.IsCallFailure(value: unknown): boolean
	return rpc().IsFailure(value)
end

-- Diagnostics -----------------------------------------------------------------
-- Why loads on first use in either environment. Trace and Audit run only in Studio.

local function lazyWhy(): any
	return (require :: any)(script.Parent.Debug.Why)
end

local UNREACHABLE =
	"Signet: Net.Debug: another copy of Signet runs the network here and does not answer this one. Call it from one of the game's scripts."

-- Studio's command bar and each Actor have their own copies of Signet. Ask the copy
-- that runs the network for diagnostics. A false first result means this copy should
-- answer.
local function askOwner(...: any): (boolean, any, any)
	local realm = Env.Realm()
	if realm == nil then
		return false, nil, nil
	end
	local rt: any = default or { Realm = realm, Host = PlatformRoblox.Host(realm), Clock = PlatformRoblox.Clock() }
	local owner = (require(script.Parent.Session.Lifecycle) :: any).LiveOwner(rt)
	if owner == nil or (rt.Lifecycle ~= nil and rt.Lifecycle.Token == owner) then
		return false, nil, nil
	end
	local called, answered, value, problem = pcall(rt.Host.DebugAsk, owner, ...)
	if not called or not answered then
		print(UNREACHABLE)
		return true, nil, nil
	end
	return true, value, problem
end

local function expectPattern(pattern: any)
	if type(pattern) ~= "string" then
		Raise.User(`Signet: Net.Debug.Trace expects a pattern ("Combat.*"), got {describe(pattern)}`)
	end
end

-- Explains why a member's records were dropped, optionally for one player.
local function why(rt: Runtime, path: any, player: any): string
	local Why = lazyWhy()
	local problem = Why.Problem(rt, path, player)
	if problem ~= nil then
		error(problem, LEVEL)
	end
	local text = Why.Report(rt, path, player)
	print(text)
	return text
end

Api.Debug = table.freeze({
	Why = function(path: string, player: Player?): string
		local asked, text, problem = askOwner("Why", path, player)
		if not asked then
			return why(Api.Default(), path, player)
		elseif problem ~= nil then
			error(problem, 2)
		elseif text == nil then
			return UNREACHABLE
		end
		if default ~= nil then
			text = lazyWhy().WithOwn(default, path, text)
		end
		print(text)
		return text
	end,
	-- Prints matching records in Studio until disconnected.
	Trace = function(pattern: string): Types.Connection
		expectPattern(pattern)
		if not Env.IsStudio() then
			return Signal.Connection.Dead()
		end
		local asked, id = askOwner("Trace", pattern)
		if not asked then
			return lazyWhy().Trace(Api.Default(), pattern)
		elseif id == nil then
			return Signal.Connection.Dead()
		end
		return Signal.Connection.New(function()
			askOwner("Untrace", id)
		end)
	end,
	-- Returns server-side audit findings in Studio.
	Audit = function(): { Types.AuditFinding }
		if not (Env.IsStudio() and Env.Realm() == "Server") then
			return {}
		end
		local asked, findings = askOwner("Audit")
		return if asked then findings or {} else lazyAudit().Run(Api.Default())
	end,
})

--- Uses the runtime's own Studio flag so simulations can choose whether to enable
--- diagnostics.
function Api.DebugFor(rt: Runtime): Types.DebugApi
	local api: Types.DebugApi = {
		Why = function(path: string, player: Player?): string
			return why(rt, path, player)
		end,
		Trace = function(pattern: string): Types.Connection
			expectPattern(pattern)
			if not rt.Studio then
				return Signal.Connection.Dead()
			end
			return lazyWhy().Trace(rt, pattern)
		end,
		Audit = function(): { Types.AuditFinding }
			return if rt.Studio and rt.Realm == "Server" then lazyAudit().Run(rt) else {}
		end,
	}
	table.freeze(api :: any)
	return api
end

Api.Server = Server
Api.Client = Client

-- Published clients cannot access these internal tools.
local internal: { [string]: any } = {
	Runtime = Runtime,
	Platform = table.freeze({ Roblox = PlatformRoblox, Transport = PlatformTransport }),
	Define = Define,
	Faces = Faces,
	Api = Api,
	Node = Node,
	Compile = Compile,
	Canon = Canon,
	Options = Options,
	Const = Const,
	Defaults = Defaults,
	Env = Env,
	Signal = Signal,
	Version = Version,
	Raise = Raise,
	FaceInfo = Faces.Info,
	BundleRecord = Define.Record,
}
local seam = setmetatable(internal, {
	__index = function(self: any, key: any): any
		if key == "Why" then
			return lazyWhy()
		end
		local value: any = nil
		if key == "Codec" then
			local codec = script.Parent.Codec
			value = table.freeze({
				Quant = require(codec.Quant),
				Refs = require(codec.Refs),
				Writer = require(codec.Writer),
				Zero = require(codec.Zero),
			})
		elseif key == "FakePlayers" then
			value = (require(script.Parent.Codec.Refs) :: any).FakePlayers
		elseif key == "Failure" then
			value = rpc().Failure
		else
			return nil
		end
		rawset(self, key, value)
		return value
	end,
}) :: { [string]: any }
Api.Internal = if Env.IsLive() and Env.Realm() == "Client" then nil else seam

return Api
