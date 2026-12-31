--!strict
-- Each runtime owns one realm and loads the engine on demand. Only a successful start
-- makes the engine ready. Stop and replace a runtime whose engine fails to initialise.

local Const = require(script.Parent.Core.Const)
local Defaults = require(script.Parent.Core.Defaults)
local Env = require(script.Parent.Core.Env)
local Shapes = require(script.Parent.Core.Shapes)
local Raise = require(script.Parent.Core.Raise)
local Signal = require(script.Parent.Core.Signal)
local Kept = require(script.Parent.Core.Kept)
local Types = require(script.Parent.Types)
local Options = require(script.Parent.Schema.Options)
local Registry = require(script.Parent.Schema.Registry)
local Log = require(script.Parent.Features.Log)
local Stats = require(script.Parent.Features.Stats)
local Groups = require(script.Parent.Features.Groups)
local Values = require(script.Parent.Features.Values)
local Use = require(script.Parent.Features.Use)
local Armed = require(script.Parent.Sched.Armed)
local Tab = require(script.Parent.Sched.Tab)
local Wake = require(script.Parent.Sched.Wake)
local Near = require(script.Parent.Features.Near)
local Presets = require(script.Parent.Features.Presets)
local Node = require(script.Parent.Schema.Node)
local STRUCT_OP = require(script.Parent.Codec.Ops).STRUCT

local CryptoLink: typeof(require(script.Parent.Core.CryptoLink)) = nil :: any
local Native: typeof(require(script.Parent.Core.Native)) = nil :: any
local Ids: typeof(require(script.Parent.Wire.Ids)) = nil :: any
local PlayerState: typeof(require(script.Parent.Session.PlayerState)) = nil :: any
local SessionServer: typeof(require(script.Parent.Session.Server)) = nil :: any
local SessionClient: typeof(require(script.Parent.Session.Client)) = nil :: any
local GroupKey: typeof(require(script.Parent.Session.GroupKey)) = nil :: any
local Lifecycle: typeof(require(script.Parent.Session.Lifecycle)) = nil :: any
local Gate: typeof(require(script.Parent.Gate.Gate)) = nil :: any
local Violations: typeof(require(script.Parent.Gate.Violations)) = nil :: any
local Backlog: typeof(require(script.Parent.Gate.Backlog)) = nil :: any
local Dispatch: typeof(require(script.Parent.Sched.Dispatch)) = nil :: any
local Hold: typeof(require(script.Parent.Sched.Hold)) = nil :: any
local Flush: typeof(require(script.Parent.Sched.Flush)) = nil :: any
local Stream: typeof(require(script.Parent.Sched.Stream)) = nil :: any
local Budget: typeof(require(script.Parent.Sched.Budget)) = nil :: any
local Fanout: typeof(require(script.Parent.Sched.Fanout)) = nil :: any
local Rpc: typeof(require(script.Parent.Rpc.Rpc)) = nil :: any
local engineLoaded = false
local serverLoaded = false
local clientLoaded = false

-- Edit mode can run both realms in one VM. Each realm loads only the handshake and gate
-- modules it uses.
local function loadEngine(server: boolean)
	local root = script.Parent
	if not server and not clientLoaded then
		SessionClient = require(root.Session.Client) :: any
		clientLoaded = true
	end
	if not engineLoaded then
		CryptoLink = require(root.Core.CryptoLink) :: any
		Native = require(root.Core.Native) :: any
		Ids = require(root.Wire.Ids) :: any
		PlayerState = require(root.Session.PlayerState) :: any
		GroupKey = require(root.Session.GroupKey) :: any
		Lifecycle = require(root.Session.Lifecycle) :: any
		Violations = require(root.Gate.Violations) :: any
		Dispatch = require(root.Sched.Dispatch) :: any
		Hold = require(root.Sched.Hold) :: any
		Flush = require(root.Sched.Flush) :: any
		Stream = require(root.Sched.Stream) :: any
		Budget = require(root.Sched.Budget) :: any
		Fanout = require(root.Sched.Fanout) :: any
		Rpc = require(root.Rpc.Rpc) :: any
		require(root.Wire.Records)
		engineLoaded = true
	end
	if server and not serverLoaded then
		Backlog = require(root.Gate.Backlog) :: any
		SessionServer = require(root.Session.Server) :: any
		Gate = require(root.Gate.Gate) :: any
		serverLoaded = true
	end
end

type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState
type PlayerRef = Shapes.PlayerRef

local PREFIX = Const.Prefix
local NATIVE_RATIO = 1.6
local WATCHDOG_EVERY = Defaults.Caps.WatchdogEveryFires
local FIXED_PROFILE_MESSAGE = "Signet: profile and limits are fixed once the first player handshakes; put them in "
	.. "ServerScriptService.SignetConfig"

-- Logs distinguish runtimes in the same VM, so ids never reset.
local nextId = 0

local Runtime = {}
-- At -O2 the compiler can copy a small local function into every caller. Keeping these
-- functions on a table prevents that.
local Cold = {}

function Cold.StoppedText(rt: Runtime, ms: MemberState?, verb: string): string
	local name = if ms ~= nil then ms.FullName else "Net"
	local face = if rt.Realm == "Server" then "Server" else "Client"
	return `{PREFIX}{name}.{verb}: this face belongs to a stopped runtime (Net.Stop or sim.Destroy); index the `
		.. `bundle again (require(...).{face})`
end

local function exhausted(): (number?, ...any)
	return nil
end

-- Off mode has no key to salt ids with. Both directions already use plain frames, so
-- the profile needs no PlainS2C bit.
local function profileFrom(config: Shapes.ResolvedConfig, blake3: boolean): Shapes.Profile
	local p = config.Profile
	local off = p.Mode == "Off"
	local profile: Shapes.Profile = {
		Byte = 0,
		Mode = if off then Const.Mode.Off else Const.Mode.Integrity,
		TagBytes = p.TagBytes,
		SaltIds = p.SaltIds and not off,
		Blake3 = if off or not blake3 or p.Mac == "Poly1305" then false elseif p.Mac == "Blake3" then "All" else true,
		PlainS2C = p.ServerToClient == "Unsigned" and not off,
	}
	profile.Byte = Const.ProfileByte(profile)
	return profile
end

local function offProfile(): Shapes.Profile
	return {
		Byte = 0,
		Mode = Const.Mode.Off,
		TagBytes = 4,
		SaltIds = false,
		Blake3 = false,
		PlainS2C = false,
	}
end

-- An Off build can omit the Security folder.
function Cold.CryptoFolder(): Instance?
	local found, folder = pcall(function()
		return script.Parent.Security
	end)
	return if found then folder else nil
end

-- Edit mode can run without keys. Actor copies send through their main VM.
local function canSign(rt: Runtime): boolean
	return not rt.EditMode or (Cold.CryptoFolder() ~= nil and not Env.InActor())
end

-- The server needs crypto for signing or tickets. A client can send a keyless Hello and
-- wait for a signed Welcome before loading crypto.
local function wantsCrypto(rt: Runtime): boolean
	if rt.Realm == "Server" then
		return (rt.Config.Profile.Mode ~= "Off" or next(Node.TicketScopes) ~= nil) and canSign(rt)
	end
	local read, ok, mode = rt.Host.ServerMode, false, nil
	if read ~= nil then
		ok, mode = pcall(read, nil)
	end
	return canSign(rt) and (if ok and mode ~= nil then mode ~= "Off" else Cold.CryptoFolder() ~= nil)
end

-- The published mode helps clients start loading. The handshake decides the profile.
function Cold.PublishMode(rt: Runtime)
	local publish = rt.Host.ServerMode
	if rt.Realm ~= "Server" or rt.EditMode or publish == nil then
		return
	end
	pcall(publish, if rt.Profile.Mode == Const.Mode.Off then "Off" else "Integrity")
end

-- The server can only advertise algorithms it can verify. Start replaces the
-- provisional profile once the engine has loaded.
local function serverProfile(rt: Runtime, config: Shapes.ResolvedConfig): Shapes.Profile
	local crypto = rt.Crypto
	local blake3 = crypto ~= nil and crypto.Blake3 ~= nil
	if crypto ~= nil and not blake3 and config.Profile.Mac ~= "Poly1305" and config.Profile.Mode ~= "Off" then
		Log.Once(
			rt,
			"BLAKE3_UNAVAILABLE",
			"BLAKE3_UNAVAILABLE",
			"Warn",
			`{PREFIX}EncodingService Blake3 is unavailable or failed its self-test on this server; every frame is `
				.. 'signed with Poly1305 (as with Profile.Mac "Poly1305") for this server\'s lifetime'
		)
	end
	return profileFrom(config, blake3)
end

local function newSignals(rt: Runtime): Shapes.RuntimeSignals
	local function report(err: string)
		Log.Throttled(rt, "LISTENER_ERROR:Signals", "LISTENER_ERROR", "Error", `{PREFIX}a library hook errored: {err}`)
	end
	return {
		Ready = Signal.New(report),
		HandshakeFailed = Signal.New(report),
		Violation = Signal.New(report),
		Backlog = Signal.New(report),
		ResyncNeeded = Signal.New(report),
		Rejected = Signal.New(report),
		Quarantined = Signal.New(report),
		Stopped = Signal.New(report),
	}
end

-- A live server needs Profile.AllowOffLive to run unsigned in Off mode.
function Cold.OffRefused(rt: Runtime, config: Shapes.ResolvedConfig): string?
	local profile = config.Profile
	if profile.Mode ~= "Off" or profile.AllowOffLive or not rt.Host.IsLive then
		return nil
	end
	return `{PREFIX}profile Mode "Off" refuses to start on a published server: frames would not be signed (no `
		.. 'replay or forgery protection). Use "Integrity" (the default), or set Profile.AllowOffLive = true in '
		.. "ServerScriptService.SignetConfig to run unsigned on purpose"
end

-- Scripts can configure the server in any order before Start. Check member rates
-- against the global limit at Start and on each subsequent change.
function Cold.RateRefused(rt: Runtime, config: Shapes.ResolvedConfig): string?
	for _, ds in rt.DefineList do
		local refused = Presets.AboveGlobal(ds.Record, config.Server.Limits)
		if refused ~= nil then
			return refused
		end
	end
	return nil
end

function Cold.CheckRates(rt: Runtime, record: Shapes.DefineRecord)
	if rt.Realm == "Server" and rt.State == "Started" then
		local refused = Presets.AboveGlobal(record, rt.Config.Server.Limits)
		if refused ~= nil then
			error(refused, 0)
		end
	end
end

-- Welcome tells clients which profile and limits to use, so both must stay fixed.
local function configFrozen(rt: Runtime): boolean
	local p = rt :: any
	if p._ConfigFrozen then
		return true
	end
	for _, session in rt.Sessions or {} do
		if session.State ~= "Connecting" or session.Generation > 0 then
			p._ConfigFrozen = true
			return true
		end
	end
	return false
end

local function sameShallow(a: { [string]: any }, b: { [string]: any }): boolean
	for key, value in a do
		if b[key] ~= value then
			return false
		end
	end
	for key, value in b do
		if a[key] ~= value then
			return false
		end
	end
	return true
end

local SEAMS = { "Transport", "Clock", "Scheduler", "Entropy", "Host" }

function Runtime.New(options: Shapes.RuntimeOptions): Runtime
	if type(options) ~= "table" then
		error(`{PREFIX}Runtime.New expects an options table`, 2)
	end
	if options.Realm ~= "Server" and options.Realm ~= "Client" then
		error(`{PREFIX}Runtime.New: Realm must be "Server" or "Client", got {tostring(options.Realm)}`, 2)
	end
	for _, seam in SEAMS do
		if type((options :: any)[seam]) ~= "table" then
			error(`{PREFIX}Runtime.New: missing the {seam} seam`, 2)
		end
	end
	local config = Options.Config(options.Config or {} :: any, nil)
	local host = options.Host
	local clock = options.Clock
	nextId += 1

	local rt: Runtime = {
		Id = nextId,
		Name = options.Name or options.Realm,
		Realm = options.Realm,
		Default = options.Default == true,
		Transport = options.Transport,
		Clock = clock,
		Scheduler = options.Scheduler,
		Entropy = options.Entropy,
		Host = host,
		Config = config,
		Profile = if options.Realm == "Server" then profileFrom(config, false) else offProfile(),
		Studio = host.IsStudio == true,
		EditMode = host.IsRunning == false,
		State = "Created",
		Frame = 0,
		Heartbeats = 0,
		FrameNow = clock.Now(),
		ServerTimeNow = clock.ServerTime(),
		Defines = {},
		DefineList = {},
		DefinesByName = {},
		Members = {},
		Signals = nil :: any,
		Stats = nil :: any,
		Faces = {},
		Api = nil,
		Crypto = nil,
		Registry = nil,
		PlayerStates = {},
		Sessions = {},
		ReasmOpen = nil,
		ServerHandshake = nil,
		Client = nil,
		Tab = if options.Realm == "Client" then Tab.New(host.NeverResimulates ~= true) else nil,
		Wire = nil,
		GroupKey = nil,
		Lifecycle = nil,
		Gate = nil,
		Sched = nil,
		Rpc = nil,
		Groups = nil,
		Values = nil,
		Use = nil,
		Near = nil,
		Debug = { Tap = nil },
		Tickets = nil,
	}
	Env.CheckNames = Env.CheckNames or rt.Studio
	local p = rt :: any
	p._Fires = 0
	Armed.Bump(rt)
	p._ConfigFrozen = false
	p._EngineState = "Cold"
	p._EngineError = nil
	p._Kernel = options.Kernel

	Stats.Init(rt)
	rt.Signals = newSignals(rt)
	Registry.Init(rt)
	Groups.Init(rt)
	Values.Init(rt)
	Use.Init(rt)
	Near.Init(rt)
	return rt
end

local function releaseOwned(thread: thread)
	Stream.ReleaseOwned(thread)
	Fanout.ReleaseOwned(thread)
end

-- Engine loading --------------------------------------------------------------
-- An early handshake can initialise crypto before the engine starts. Reuse that state
-- so the keys and self-tests belong to the same runtime.
local function cryptoState(rt: Runtime)
	if wantsCrypto(rt) then
		CryptoLink = require(script.Parent.Core.CryptoLink) :: any
		CryptoLink.Ensure(rt)
	else
		Native = require(script.Parent.Core.Native) :: any
		Native.Detect(os.clock)
	end
end

local function beginHandshake(rt: Runtime)
	GroupKey = require(script.Parent.Session.GroupKey) :: any
	local p = rt :: any
	p._Handshake = true
	cryptoState(rt)
	SessionClient.Init(rt)
	GroupKey.Init(rt)
	SessionClient.Begin(rt)
end

-- Arrays of structs without a column layout and arrays with a bit row need specialised
-- loops over their items.
local function itemsArray(node: Shapes.SchemaNode, dir: Shapes.Direction): boolean
	local ok, p = pcall((require :: any)(script.Parent.Schema.Compile).Field, node, dir)
	return ok and not p.Bools and not p.Optional and p.Layout == nil and (p.RowBits ~= nil or p.Item.Op == STRUCT_OP)
end

local function loadAll(modules: { Instance }, checkpoint: () -> boolean, skip: { [Instance]: boolean }?): boolean
	for _, module in modules do
		if not (skip and skip[module]) then
			if not checkpoint() then
				return false
			end
			(require :: any)(module)
		end
	end
	return true
end

-- Only load codecs that registered members can use. Only clients apply deltas.
local function memberModules(rt: Runtime, checkpoint: () -> boolean): { Instance }
	local delta, items = false, false
	for member in rt.Members do
		if not checkpoint() then
			return {}
		end
		delta = delta or member.Delta ~= nil
		for _, codecs in if items then {} else { member.Payload, member.Request, member.Response } do
			for dir, codec in codecs :: any do
				for _, node in rawget(codec, "Args") or { rawget(codec, "Node") } do
					Node.Walk(node, function(n: Shapes.SchemaNode)
						items = items or n.Kind == "Array" and itemsArray(n, dir)
					end)
				end
			end
		end
	end
	local list: { Instance } = if delta then { script.Parent.Codec.Delta } else {}
	if delta and rt.Realm == "Client" then
		table.insert(list, script.Parent.Codec.DeltaApply)
	end
	if items then
		table.insert(list, script.Parent.Codec.Items)
	end
	return list
end

-- The server loads member codecs during Preload and the client after Ready. A send or a
-- frame that needs one sooner loads it at that moment.
local function late(rt: Runtime, checkpoint: () -> boolean)
	local folder = script.Parent.Codec
	if
		not loadAll({ folder.Flat, folder.Arity }, checkpoint)
		or not loadAll(memberModules(rt, checkpoint), checkpoint)
	then
		return
	end
	for member, ms in rt.Members do
		if member.Delta ~= nil then
			if not checkpoint() then
				return
			end
			Values.Prime(rt, ms)
		end
		if member.Options.Hot then
			for _, codecs in { member.Payload, member.Request, member.Response } do
				for _, codec in codecs do
					if not checkpoint() then
						return
					end
					local _ = codec.Private
				end
			end
		end
	end
end

-- A wait inside the receive callback can resume in the same frame's Heartbeat. Start
-- loading in the frame after Ready.
local function lateAfterReady(rt: Runtime)
	local connection: Types.Connection
	connection = rt.Signals.Ready:Connect(function()
		connection:Disconnect()
		rt.Scheduler.Spawn(function()
			local cpu, wait, began = rt.Clock.Cpu, rt.Scheduler.Wait, -math.huge
			wait()
			pcall(late, rt, function(): boolean
				if rt.State == "Started" and cpu() - began >= Defaults.Caps.ClientKeygenSliceDesktop then
					wait()
					began = cpu()
				end
				return rt.State == "Started"
			end)
		end)
	end)
end

--- Yields between modules because compiling even one can exceed the time budget. A send
--- that comes earlier loads the rest of the engine at once.
function Runtime.Preload(rt: Runtime, alive: () -> boolean): ()
	local p = rt :: any
	if p._EngineState == "Failed" then
		error(p._EngineError, 2)
	end
	Cold.PublishMode(rt)
	local crypto = wantsCrypto(rt)
	local cpu, wait = rt.Clock.Cpu, rt.Scheduler.Wait
	-- The client's join budget applies until the first Ready.
	local slice = if rt.Realm == "Client" then Defaults.Caps.ClientKeygenSliceLoading else 0.002
	local began = if engineLoaded then cpu() else -math.huge
	local stepping = false
	local server = rt.Realm == "Server"
	local function checkpoint(): boolean
		if not alive() or p._EngineState ~= "Cold" then
			return false
		end
		-- An empty server can spend most of a frame loading.
		local empty = server and #rt.Host.GetPlayers() == 0
		if cpu() - began >= (if empty then Defaults.Caps.ServerPreloadSliceEmpty else slice) then
			local dt = wait()
			began = cpu()
			-- The handshake gets the first part of each Heartbeat. If X25519 runs,
			-- leave module loading for another Heartbeat.
			while stepping and alive() and p._EngineState == "Cold" and SessionClient.Prestep(rt, dt) do
				dt = wait()
				began = cpu()
			end
		end
		return alive() and p._EngineState == "Cold"
	end
	local skip: { [Instance]: boolean } = if server
		then { [script.Parent.Session.Client] = true }
		else {
			[script.Parent.Gate.Backlog] = true,
			[script.Parent.Session.Server] = true,
			[script.Parent.Gate.Gate] = true,
		}
	local function loadEach(modules: { Instance }): boolean
		return loadAll(modules, checkpoint, skip)
	end
	local ok, problem = pcall(function()
		local root = script.Parent
		-- A single require can compile a whole subtree. Load native dependencies first
		-- so the work can span several Heartbeats.
		if crypto and not engineLoaded then
			local folder: any = Cold.CryptoFolder()
			if folder == nil then
				CryptoLink = require(root.Core.CryptoLink) :: any
				CryptoLink.Ensure(rt)
			end
			if not loadEach({ folder.ChaChaBor, folder.Poly1305, folder.X25519, folder.Blake3Mac, folder.Frame }) then
				return
			end
		end
		if
			not engineLoaded
			and not loadEach({
				root.Wire.Ids,
				root.Gate.Bucket,
				root.Codec.Heap,
				root.Codec.Quant,
				root.Codec.Refs,
				root.Codec.Generic,
				root.Codec.Columnar,
				root.Codec.Utf8,
				root.Codec.Writer,
				root.Codec.Reader,
				root.Sched.Stream,
				root.Session.GroupKey,
				root.Session.Client,
			})
		then
			return
		end
		if rt.Realm == "Client" and not rt.EditMode and p._Handshake == nil then
			SessionClient = require(root.Session.Client) :: any
			-- A keyless Hello needs no timing probe.
			local early = true
			if crypto then
				CryptoLink = require(root.Core.CryptoLink) :: any
				CryptoLink.Load()
				early = SessionClient.EarlyHello(rt, p._Kernel)
			end
			if early then
				if not checkpoint() then
					return
				end
				beginHandshake(rt)
				stepping = true
			end
		end
		if
			not engineLoaded
			and not loadEach({
				root.Gate.Violations,
				root.Wire.Records,
				root.Sched.Budget,
				root.Sched.Datagram,
				root.Sched.Hold,
				root.Sched.Fanout,
				root.Sched.Dispatch,
				root.Sched.Frames,
				if rt.Realm == "Server" then root.Sched.FlushServer else root.Sched.FlushClient,
				root.Sched.Flush,
				root.Gate.Backlog,
				root.Session.Server,
				root.Gate.Gate,
				root.Session.Lifecycle,
				root.Rpc.Rpc,
			})
		then
			return
		end
		if not checkpoint() then
			return
		end
		loadEngine(server)
		if crypto then
			CryptoLink.Load()
		end
		if server then
			late(rt, checkpoint)
		else
			p._Late = true
		end
	end)
	if not ok then
		p._EngineState, p._EngineError = "Failed", problem
		error(problem, 2)
	end
end

local function initializeEngine(rt: Runtime)
	local p = rt :: any
	-- Server settings determine which crypto modules to load.
	local prepare: ((Runtime) -> ())? = p._Prepare
	if prepare ~= nil then
		prepare(rt)
	end
	local server = rt.Realm == "Server"
	loadEngine(server)
	if rt.Use ~= nil then
		rt.Use.ReleaseOwned = releaseOwned
	end
	local early = p._Handshake == true
	if not early then
		cryptoState(rt)
	end
	PlayerState.Init(rt)
	if server then
		SessionServer.Init(rt)
	elseif not early then
		SessionClient.Init(rt)
	end
	if not early then
		GroupKey.Init(rt)
	end
	if server then
		Gate.Init(rt)
	end
	Violations.Init(rt)
	if server then
		Backlog.Init(rt)
	end
	Dispatch.Init(rt)
	Hold.Init(rt)
	Flush.Init(rt)
	Rpc.Init(rt)
	Lifecycle.Init(rt)

	if rt.Realm == "Server" then
		local crypto = rt.Crypto
		local selfTest = if crypto ~= nil then crypto.SelfTest else nil
		if selfTest ~= nil and selfTest.Ok == false and rt.Config.Profile.Mode ~= "Off" then
			-- Never fall back to unsigned traffic. Studio stops here and a live server
			-- refuses every handshake in Session/Server.
			if rt.Studio then
				error(SessionServer.CryptoUnavailableText(rt), 2)
			end
			SessionServer.CryptoUnavailable(rt)
		end
		local ratio = if crypto ~= nil then crypto.Ratio else nil
		if type(ratio) == "number" and ratio < NATIVE_RATIO then
			Log.Once(
				rt,
				"NATIVE_UNAVAILABLE",
				"NATIVE_UNAVAILABLE",
				"Warn",
				`{PREFIX}native code generation is not active on this server (crypto ratio {string.format("%.2f", ratio)}); handshakes and sealing run interpreted`
			)
		end
	end
end

--- A failed engine can be partly initialised. Stop the runtime and start a fresh one
--- before trying again.
function Runtime.Engine(rt: Runtime): ()
	local p = rt :: any
	if p._EngineState == "Ready" then
		return
	elseif rt.State == "Stopped" then
		error(`{PREFIX}this runtime was stopped (Net.Stop or sim.Destroy) and cannot initialize its engine`, 2)
	elseif p._EngineState == "Failed" then
		error(p._EngineError, 2)
	elseif p._EngineState == "Initializing" then
		error(`{PREFIX}runtime engine initialization is already in progress`, 2)
	end
	p._EngineState = "Initializing"
	local ok, problem = pcall(initializeEngine, rt)
	if not ok then
		p._EngineState = "Failed"
		p._EngineError = problem
		error(problem, 2)
	end
	p._EngineState = "Ready"
end

local engine = Runtime.Engine

local function connect(rt: Runtime)
	if rt.Realm == "Server" then
		rt.Profile = serverProfile(rt, rt.Config)
		Cold.PublishMode(rt)
		Gate.Connect(rt)
	else
		if (rt :: any)._Late then
			(rt :: any)._Late = nil
			lateAfterReady(rt)
		end
		SessionClient.Start(rt)
	end
	Flush.Start(rt)
	Lifecycle.Start(rt)
	if rt.Realm == "Server" then
		SessionServer.StartAll(rt)
	end
end

-- Startup and shutdown --------------------------------------------------------
function Runtime.Start(rt: Runtime): ()
	if rt.State == "Started" then
		return
	end
	if rt.State == "Stopped" then
		error(`{PREFIX}this runtime was stopped (Net.Stop or sim.Destroy) and cannot be started again`, 2)
	end
	local refused = if rt.Realm == "Server"
		then Cold.OffRefused(rt, rt.Config) or Cold.RateRefused(rt, rt.Config)
		else nil
	if refused ~= nil then
		error(refused, 2)
	end
	engine(rt)
	rt.State = "Started"
	if rt.EditMode then
		return
	end
	if rt.Default then
		Signal.Adopt()
		Kept.Drop()
	end
	local p = rt :: any
	-- A client can wait here for remotes. Until it connects, the flush has no owner and
	-- a missing owner does not mean the flush has stopped.
	p._Connecting = true
	local ok, problem = pcall(connect, rt)
	p._Connecting = nil
	if not ok and rt.State == "Started" then
		-- A later Start must be able to retry. Disconnect any work that Stop did not
		-- already release while the client waited for remotes.
		Lifecycle.Stop(rt, true)
		Flush.Stop(rt)
		rt.State = "Created"
		error(problem, 0)
	end
end

function Runtime.Stop(rt: Runtime): ()
	if rt.State == "Stopped" then
		return
	elseif rt.Realm == "Server" and rt.State == "Started" and not rt.EditMode then
		-- The next runtime has different keys. Flush queued sends before asking each
		-- connected player to start a new handshake.
		pcall(function()
			Flush.Now(rt)
			for _, session in rt.Sessions do
				if session.State == "Est" or session.State == "Await" then
					SessionServer.Rehello(rt, session, Const.Rehello.FlushError)
				end
			end
			Flush.Now(rt)
		end)
	end
	rt.State = "Stopped"
	Armed.Bump(rt)
	if (rt :: any)._EngineState == "Ready" then
		-- Sends can queue before Start, so even a runtime that never starts needs
		-- cleanup.
		Lifecycle.Stop(rt)
		-- Pending calls resume with Disconnected.
		if rt.Realm == "Server" then
			for player in rt.Sessions or {} do
				Rpc.Rekeyed(rt, player)
			end
		else
			Rpc.Rekeyed(rt, nil)
		end
		Flush.Stop(rt)
	end
	rt.Transport.Release()
	local signals = rt.Signals
	signals.Stopped:Fire()
	for _, signal in signals :: any do
		(signal :: Shapes.Signal):DisconnectAll()
	end
	local subscribers = (rt.Debug :: any)._Subscribers
	if subscribers ~= nil then
		-- Disconnecting a trace after Stop must not rebuild the tap.
		table.clear(subscribers)
	end
	rt.Debug.Tap = nil
end

--- Once the handshake fixes the profile and limits, only live settings can change.
function Runtime.Configure(rt: Runtime, config: Types.Config): string?
	if rt.State == "Stopped" then
		return `{PREFIX}Net.Configure: this runtime was stopped (Net.Stop or sim.Destroy)`
	end
	if type(config) ~= "table" then
		return `{PREFIX}Net.Configure expects a Config table, got {typeof(config)}`
	end
	local raw = config :: any
	if rt.Realm == "Client" then
		for key in raw do
			if key ~= "Debug" and key ~= "Client" then
				return `{PREFIX}Net.Configure: {tostring(key)} is server-authoritative; put it in `
					.. "ServerScriptService.SignetConfig (clients adopt the server's profile in the handshake)"
			end
		end
		if raw.Client ~= nil and (rt.State ~= "Created" or (rt :: any)._Handshake ~= nil) then
			return `{PREFIX}Net.Configure: Client.KeyExchange must be set before the client starts (configure it `
				.. "at require time, before Net._Start)"
		end
	end
	local ok, resolved = pcall(Options.Config, raw, rt.Config)
	if not ok then
		return tostring(resolved)
	end
	local nextConfig = resolved :: Shapes.ResolvedConfig
	local server = rt.Realm == "Server"
	if server then
		local refused = Cold.OffRefused(rt, nextConfig)
		if refused ~= nil then
			return refused
		end
	end
	if server and configFrozen(rt) then
		if
			not sameShallow(rt.Config.Profile :: any, nextConfig.Profile :: any)
			or not sameShallow(rt.Config.Server.Limits :: any, nextConfig.Server.Limits :: any)
		then
			return FIXED_PROFILE_MESSAGE
		end
	end
	if server and rt.State == "Started" then
		local refused = Cold.RateRefused(rt, nextConfig)
		if refused ~= nil then
			return refused
		end
	end
	local signs = nextConfig.Profile.Mode ~= "Off" and rt.Crypto == nil and canSign(rt)
	if server and signs and (rt :: any)._EngineState == "Ready" then
		-- Switching to signing before the first handshake can leave a running engine
		-- without crypto. Load it before accepting the change.
		local okCrypto, problem = pcall(CryptoLink.Ensure, rt)
		if not okCrypto then
			return tostring(problem)
		end
	end
	local shield = if server and rt.Gate ~= nil then rt.Gate.Shield else nil
	if shield ~= nil and shield.Beat ~= rt.Heartbeats then
		-- The new budget must not apply to a Heartbeat that has already ended.
		shield.Used = 0
	end
	rt.Config = nextConfig
	if server and rt.Sched ~= nil then
		-- A flush charges broadcasts before it visits individual players. Refresh every
		-- player's budget before that first charge.
		for _, session in rt.Sessions do
			Budget.Refresh(rt, session, rt.Clock.Now())
		end
		Flush.MarkDirty(rt)
		Wake.Stir(rt)
		Armed.Bump(rt)
	end
	if server and not configFrozen(rt) then
		local before = rt.Profile
		rt.Profile = serverProfile(rt, nextConfig)
		if rt.GroupKey ~= nil then
			-- An epoch derived under the previous profile cannot carry over.
			GroupKey.ProfileChanged(rt, before)
		end
		if rt.State == "Started" then
			Cold.PublishMode(rt)
			Lifecycle.WarnOffLive(rt)
		end
	end
	return nil
end

-- Listeners and Guards replace the shared list on each change. Waiters need a private
-- list before the first append.
local NO_SUBSCRIBERS: any = table.freeze({})

local function newMember(rt: Runtime, ds: Shapes.DefineState, member: Shapes.MemberRecord): MemberState
	local ms: MemberState = {
		Record = member,
		Define = ds,
		Runtime = rt,
		FullName = member.FullName,
		GlobalC2S = nil,
		GlobalS2C = nil,
		Listeners = NO_SUBSCRIBERS,
		Guards = NO_SUBSCRIBERS,
		Subscribed = false,
		Yielded = false,
		PreQueue = nil,
		IterQueue = nil,
		Waiters = NO_SUBSCRIBERS,
		Handler = nil,
		Decoy = false,
		LatestRx = nil,
		RateBucket = nil,
		SendPlan = nil,
		Fast = nil,
		FastAll = nil,
		Value = nil,
		Stats = nil :: any,
		Warned = {},
	}
	ms.Stats = Stats.Member(rt, ms)
	if member.Kind == "Value" then
		Values.Register(rt, ms)
	end
	return ms
end

-- Registration and reloads ----------------------------------------------------
-- Match members by path on reload so listeners, Guards and handlers survive.
local function rebind(rt: Runtime, ds: Shapes.DefineState, record: Shapes.DefineRecord)
	local old = ds.Record
	if rt.Realm == "Server" and rt.Sched ~= nil then
		(require(script.Parent.Sched.Datagram) :: any).Dissolve(rt, rt.Sched.VLatest)
	end
	local byPath: { [string]: MemberState } = {}
	for _, ms in ds.Members do
		byPath[ms.Record.Path] = ms
		rt.Members[ms.Record] = nil
	end
	rt.Defines[old] = nil
	rt.Defines[record] = ds
	ds.Record = record
	-- Queued events and calls belong to the member's schema. Drop them if the member
	-- disappears or its types change.
	local function release(ms: MemberState)
		if (rt :: any)._EngineState == "Ready" then
			Dispatch.DropMember(rt, ms)
			Rpc.DropMember(rt, ms)
		end
	end
	local members: { MemberState } = table.create(#record.Members) :: any
	for i, member in record.Members do
		local ms = byPath[member.Path]
		if ms ~= nil and ms.Record.Kind == member.Kind then
			local prior = ms.Record
			ms.Record = member
			ms.FullName = member.FullName;
			(ms :: any)._Rebound = true
			if member.Kind == "Value" then
				Values.Rebind(rt, ms, prior)
			elseif member.Kind == "Call" then
				(ms :: any)._Plain = nil
			end
			if prior.Hash0 ~= member.Hash0 or prior.Hash1 ~= member.Hash1 then
				release(ms)
			end
		else
			ms = newMember(rt, ds, member)
		end
		members[i] = ms :: MemberState
		rt.Members[member] = ms :: MemberState
	end
	ds.Members = members
	for _, ms in byPath do
		if rt.Members[ms.Record] ~= ms then
			(ms :: any)._Gone = true
			-- FireAll checks only the id, so a removed member must lose it.
			ms.GlobalS2C = nil
			if ms.Record.Kind == "Value" then
				Values.DropMember(rt, ms)
			end
			release(ms)
		end
	end
	-- Game code can keep a face for a removed member. Disarm all sends so Sched/Armed
	-- can leave that member disabled.
	Armed.Bump(rt)
end

-- A game can mark a decoy before its define registers, so store marks by name.
local DECOY_KINDS = { ToServer = true, Duplex = true, Call = true }

local function decoyMember(rt: Runtime, ds: Shapes.DefineState, path: string): (MemberState?, string?)
	local record = ds.Record
	local head = `{PREFIX}Net.Server.MarkDecoy("{record.Name}.{path}"): `
	local member = record.ByPath[path]
	if member == nil then
		local paths = {}
		for _, m in record.Members do
			table.insert(paths, m.Path)
		end
		local guess = Options.DidYouMean(path, paths)
		local hint = if guess ~= nil then ` (did you mean '{guess}'?)` else ""
		return nil, `{head}{record.Name} has no member '{path}'{hint}`
	end
	local ms = rt.Members[member]
	if not DECOY_KINDS[member.Kind] then
		return nil,
			`{head}it is a {member.Kind}, which a client cannot send, so it baits no one (mark a ToServer, Duplex or Call member)`
	elseif record.Audience ~= "Everyone" then
		return nil,
			`{head}{record.Name} has Audience "Granted": clients that were not granted it never see it, so it baits no one`
	elseif #ms.Listeners > 0 or #ms.Guards > 0 or #ms.Waiters > 0 or ms.IterQueue ~= nil or ms.Handler ~= nil then
		return nil, `{head}it already has a listener, guard or handler; a decoy is a member the game never uses`
	end
	return ms, nil
end

-- One bad path must not leave other decoys unarmed. Apply all valid marks before
-- reporting errors.
local function markDecoys(rt: Runtime, ds: Shapes.DefineState)
	local marks = (rt :: any)._Decoys
	local paths: { [string]: boolean }? = if marks ~= nil then marks[ds.Record.Name] else nil
	local problems: { string }? = nil
	for path in paths or {} do
		local ms, problem = decoyMember(rt, ds, path)
		if ms ~= nil then
			ms.Decoy = true
		else
			problems = problems or {}
			table.insert(problems :: { string }, problem :: string)
		end
	end
	if problems ~= nil then
		table.sort(problems)
		Raise.User(table.concat(problems, "\n"))
	end
end

-- A define can register after its decoys are marked. Give it time to register before
-- warning about an unknown name.
local function warnUnarmed(rt: Runtime, defineName: string)
	if rt.State == "Stopped" or rt.DefinesByName[defineName] ~= nil then
		return
	end
	local names = {}
	for name in rt.DefinesByName do
		table.insert(names, name)
	end
	local guess = Options.DidYouMean(defineName, names)
	local hint = if guess ~= nil then ` (did you mean '{guess}'?)` else ""
	Log.Once(
		rt,
		`DECOY_UNARMED:{defineName}`,
		"DEFINE_NOT_REGISTERED",
		"Warn",
		`{PREFIX}Net.Server.MarkDecoy: no define named '{defineName}' is registered on the server{hint}, so its `
			.. "decoys are not armed. A decoy is armed once a server script requires its define module."
	)
end

-- A decoy must never have a listener or handler.
function Cold.DecoyText(ms: MemberState, verb: string): string
	return `{PREFIX}{ms.FullName}.{verb}: {ms.FullName} is a decoy (Net.Server.MarkDecoy); the game never `
		.. "receives it, so nothing may listen to or handle it"
end

local function announce(rt: Runtime, ds: Shapes.DefineState)
	if rt.Realm == "Server" then
		Registry.Allocate(rt, ds)
		if rt.State ~= "Started" then
			return
		end
		for player, session in rt.Sessions do
			if session.State == "Est" and Registry.Visible(rt, player, ds) then
				SessionServer.SendDefines(rt, session, { ds })
			end
		end
	elseif (rt :: any)._EngineState == "Ready" and Registry.MatchDefine(rt, ds) and ds.Slot ~= nil then
		SessionClient.QueueAck(rt, ds)
		Hold.ClientRelease(rt, ds)
	end
end

--- Rebinds a newer record to the same define on reload so the server ids survive.
function Runtime.Register(rt: Runtime, record: Shapes.DefineRecord): Shapes.DefineState
	local known = rt.Defines[record]
	if known ~= nil then
		return known
	end
	local existing = rt.DefinesByName[record.Name]
	if existing ~= nil then
		if existing.Record.Serial >= record.Serial then
			return existing
		end
		Cold.CheckRates(rt, record)
		local old = existing.Record
		local changed = old.Hash0 ~= record.Hash0 or old.Hash1 ~= record.Hash1
		rebind(rt, existing, record)
		if rt.Realm == "Client" then
			existing.Slot = nil
			existing.Mismatch = false
			if changed and rt.Studio then
				existing.Ahead = true
				-- The client may need to give the server a different answer after
				-- reload.
				existing.Acked = false
			end
			if changed and (rt :: any)._EngineState == "Ready" then
				Hold.ClientRedefined(rt, existing)
			end
		elseif changed then
			for _, session in rt.Sessions do
				SessionServer.Redefined(rt, session, existing)
			end
		end
		announce(rt, existing)
		markDecoys(rt, existing)
		return existing
	end
	Cold.CheckRates(rt, record)
	local ds: Shapes.DefineState = {
		Record = record,
		Runtime = rt,
		Members = {},
		C2SHotBase = 0,
		C2SColdBase = 0,
		S2CHotBase = 0,
		S2CColdBase = 0,
		Slot = nil,
		Acked = false,
		Fits = false,
		Mismatch = false,
		Live = false,
		LiveEpoch = 0,
		LiveBSeq = 0,
		LiveVSeq = 0,
	}
	local members: { MemberState } = table.create(#record.Members) :: any
	for i, member in record.Members do
		local ms = newMember(rt, ds, member)
		members[i] = ms
		rt.Members[member] = ms
	end
	ds.Members = members
	rt.Defines[record] = ds
	table.insert(rt.DefineList, ds)
	rt.DefinesByName[record.Name] = ds
	announce(rt, ds)
	markDecoys(rt, ds)
	return ds
end

--- Returns nil if a reload removed the member.
function Runtime.Member(rt: Runtime, member: Shapes.MemberRecord): MemberState?
	local ms = rt.Members[member]
	if ms ~= nil then
		return ms
	end
	local ds = Runtime.Register(rt, member.Define)
	if ds.Record == member.Define then
		return rt.Members[member]
	end
	-- A module loaded before the reload may first use its member afterwards.
	for _, now in ds.Members do
		if now.Record.Path == member.Path and now.Record.Kind == member.Kind then
			return now
		end
	end
	return nil
end

-- FireAllEach tries Fanout.Rows first for lists of at least this many values.
local MIN_ROWS = 8

@native
local function tick(rt: Runtime)
	local p = rt :: any
	local fires = p._Fires + 1
	if fires >= WATCHDOG_EVERY then
		fires = 0
		if rt.State == "Started" and not rt.EditMode then
			Lifecycle.Watchdog(rt)
		end
	end
	p._Fires = fires
end

-- Event sends -----------------------------------------------------------------
@native
function Runtime.Fire(rt: Runtime, ms: MemberState, player: PlayerRef?, ...: any): string?
	if rt.State == "Stopped" then
		return Cold.StoppedText(rt, ms, "Fire")
	end
	if (rt :: any)._EngineState ~= "Ready" then
		engine(rt)
	end
	tick(rt)
	return Fanout.Fire(rt, ms, player, ...)
end

@native
function Runtime.FireAll(rt: Runtime, ms: MemberState, ...: any): string?
	if rt.State == "Stopped" then
		return Cold.StoppedText(rt, ms, "FireAll")
	end
	if (rt :: any)._EngineState ~= "Ready" then
		engine(rt)
	end
	tick(rt)
	return Fanout.FireAll(rt, ms, ...)
end

@native
function Runtime.FireAllEach(rt: Runtime, ms: MemberState, values: { any }): string?
	local i, n = 1, #values
	if n >= MIN_ROWS and rt.State ~= "Stopped" and (rt :: any)._EngineState == "Ready" then
		local taken = Fanout.Rows(rt, ms, values, n)
		if taken > 0 then
			tick(rt)
			i += taken
		end
	end
	while i <= n do
		local err = Runtime.FireAll(rt, ms, values[i])
		if err ~= nil then
			return `{err} (value {i} of FireAllEach's list)`
		end
		i += 1
		if i <= n and rt.State ~= "Stopped" then
			i = Fanout.LatestRun(rt, ms, values, i, n)
		end
	end
	return nil
end

@native
function Runtime.FireList(rt: Runtime, ms: MemberState, players: { PlayerRef }, ...: any): string?
	if rt.State == "Stopped" then
		return Cold.StoppedText(rt, ms, "FireList")
	end
	if (rt :: any)._EngineState ~= "Ready" then
		engine(rt)
	end
	tick(rt)
	return Fanout.FireList(rt, ms, players, ...)
end

--- Sends unicast copies because a broadcast would reach excluded players too.
@native
function Runtime.FireExcept(rt: Runtime, ms: MemberState, except: any, ...: any): string?
	if rt.State == "Stopped" then
		return Cold.StoppedText(rt, ms, "FireExcept")
	end
	if (rt :: any)._EngineState ~= "Ready" then
		engine(rt)
	end
	tick(rt)
	return Fanout.FireExcept(rt, ms, except, ...)
end

@native
function Runtime.FireFilter(rt: Runtime, ms: MemberState, predicate: (player: PlayerRef) -> boolean, ...: any): string?
	if rt.State == "Stopped" then
		return Cold.StoppedText(rt, ms, "FireFilter")
	end
	if (rt :: any)._EngineState ~= "Ready" then
		engine(rt)
	end
	tick(rt)
	return Fanout.FireFilter(rt, ms, predicate, ...)
end

@native
function Runtime.FireGroup(rt: Runtime, ms: MemberState, group: any, ...: any): string?
	if rt.State == "Stopped" then
		return Cold.StoppedText(rt, ms, "FireGroup")
	end
	if (rt :: any)._EngineState ~= "Ready" then
		engine(rt)
	end
	tick(rt)
	return Fanout.FireGroup(rt, ms, group, ...)
end
local function subscriptionEngine(rt: Runtime)
	if (rt :: any)._EngineState == "Cold" then
		Dispatch = Dispatch or require(script.Parent.Sched.Dispatch)
	else
		engine(rt)
	end
end

--- An Actor or a second copy of Signet receives no traffic and replicates nothing.
--- Calls and waits would never finish, so they fail here. An Actor can ask during a
--- parallel phase, when require is unavailable.
function Runtime.NoNetwork(rt: Runtime, name: string, verb: string?): string?
	if Env.InActor() then
		return Env.ActorText(if verb ~= nil then `{name}.{verb}` else name)
	end
	return if (rt :: any)._OwnerFailed then Lifecycle.AssertNetwork(rt, name, verb) else nil
end

function Cold.Refusal(rt: Runtime, ms: MemberState, verb: string): string?
	if rt.State == "Stopped" then
		return Cold.StoppedText(rt, ms, verb)
	elseif ms.Decoy then
		return Cold.DecoyText(ms, verb)
	end
	return Runtime.NoNetwork(rt, ms.FullName, verb)
end

function Runtime.Connect(
	rt: Runtime,
	ms: MemberState,
	callback: (...any) -> (),
	once: boolean
): (Types.Connection, string?)
	local refused = Cold.Refusal(rt, ms, if once then "Once" else "On")
	if refused ~= nil then
		return Signal.Connection.Dead(), refused
	end
	subscriptionEngine(rt)
	local connection = Dispatch.Connect(rt, ms, callback, once)
	if rt.Studio then
		(require :: any)(script.Parent.Debug.PileUp).Check(rt, ms, ms.Listeners, callback)
	end
	return connection, nil
end

function Runtime.Wait(rt: Runtime, ms: MemberState): (string?, ...any)
	local refused = Cold.Refusal(rt, ms, "Wait")
	if refused ~= nil then
		return refused
	end
	engine(rt)
	return nil, Dispatch.Wait(rt, ms)
end

--- Passes GuardContext to struct Guards. Tuple Guards get only the unpacked arguments.
function Runtime.Guard(rt: Runtime, ms: MemberState, guard: (...any) -> any): (Types.Connection, string?)
	local refused = Cold.Refusal(rt, ms, "Guard")
	if refused ~= nil then
		return Signal.Connection.Dead(), refused
	end
	subscriptionEngine(rt)
	return Dispatch.Guard(rt, ms, guard), nil
end

function Runtime.Iter(rt: Runtime, ms: MemberState, max: number?): (() -> (number?, ...any), string?)
	local refused = Cold.Refusal(rt, ms, "Iter")
	if refused ~= nil then
		return exhausted, refused
	end
	engine(rt)
	return Dispatch.Iter(rt, ms, max), nil
end
function Runtime.Handle(rt: Runtime, ms: MemberState, handler: (...any) -> ...any): string?
	local refused = Cold.Refusal(rt, ms, "Handle")
	if refused ~= nil then
		return refused
	end
	-- A cold engine has no pending calls to drain, so registration needs only the
	-- member state.
	if (rt :: any)._EngineState == "Cold" then
		if type(handler) ~= "function" then
			return PREFIX .. ms.FullName .. ".Handle: expected a function, got " .. typeof(handler)
		elseif ms.Handler ~= nil then
			return PREFIX
				.. ms.FullName
				.. ".Handle: a handler is already registered (exactly one Handle per call per runtime)"
		end
		ms.Handler = handler
		return nil
	end
	engine(rt)
	return Rpc.Handle(rt, ms, handler)
end

function Runtime.Invoke(
	rt: Runtime,
	ms: MemberState,
	player: PlayerRef?,
	options: Types.InvokeOptions?,
	...: any
): (number, any, any)
	if rt.State == "Stopped" then
		return Const.InvokeResult.Programming, Cold.StoppedText(rt, ms, "Invoke"), nil
	end
	if rt.EditMode and not Env.InActor() then
		return Const.InvokeResult.Programming,
			`{PREFIX}{ms.FullName}.Invoke: faces are inert in edit mode; mock it with SignetTest.Mock`,
			nil
	end
	engine(rt)
	return Rpc.Invoke(rt, ms, player, options, ...)
end
--- Flushes on the Boot thread on the server. Clients wait for the next allowed slot.
function Runtime.Flush(rt: Runtime): ()
	if rt.State ~= "Started" or rt.EditMode then
		return
	end
	Lifecycle.Watchdog(rt)
	Flush.Now(rt)
end

function Runtime.IsReady(rt: Runtime, player: PlayerRef?): boolean
	if rt.State == "Stopped" then
		return false
	end
	if rt.Realm == "Server" then
		local session = if player ~= nil then rt.Sessions[player] else nil
		return session ~= nil and session.ReadyFired == true
	end
	local client = rt.Client
	return client ~= nil and client.State == "Ready"
end

function Runtime.WaitReady(rt: Runtime, player: PlayerRef?, timeout: number?): (boolean, string?)
	if rt.State == "Stopped" then
		return false, nil
	end
	engine(rt)
	if rt.State == "Started" and not rt.EditMode then
		Lifecycle.Watchdog(rt)
	end
	if rt.Realm == "Server" then
		return SessionServer.WaitReady(rt, player, timeout), nil
	end
	return SessionClient.WaitReady(rt, timeout)
end

-- A grant can precede its define, so wait before warning about an unknown name.
local function warnUngranted(rt: Runtime, defineName: string)
	if rt.State == "Stopped" or rt.DefinesByName[defineName] ~= nil then
		return
	end
	local names = {}
	for name in rt.DefinesByName do
		table.insert(names, name)
	end
	local guess = Options.DidYouMean(defineName, names)
	local hint = if guess ~= nil then ` (did you mean '{guess}'?)` else ""
	Log.Once(
		rt,
		`GRANT_UNKNOWN:{defineName}`,
		"DEFINE_NOT_REGISTERED",
		"Warn",
		`{PREFIX}Net.Server.Grant: no define named '{defineName}' is registered on the server{hint}, so the grant `
			.. "gives its player nothing. A define registers once a server script requires its module."
	)
end

--- Stores grants by define name so they can precede registration and the handshake.
function Runtime.Grant(rt: Runtime, player: PlayerRef, defineName: string): ()
	if rt.State == "Stopped" then
		return
	end
	local ds, newly = Registry.Grant(rt, player, defineName)
	if ds == nil then
		local p = rt :: any
		local asked = p._GrantAsked or {}
		p._GrantAsked = asked
		if rt.Studio and not asked[defineName] then
			asked[defineName] = true
			rt.Scheduler.Delay(Defaults.Caps.NotRegisteredWarnSeconds, warnUngranted, rt, defineName)
		end
		return
	elseif not newly then
		return
	end
	local session = rt.Sessions[player]
	if session ~= nil and session.State == "Est" then
		SessionServer.SendDefines(rt, session, { ds })
	end
end

function Runtime.Revoke(rt: Runtime, player: PlayerRef, defineName: string): ()
	if rt.State == "Stopped" then
		return
	end
	local ds, wasVisible = Registry.Revoke(rt, player, defineName)
	if ds == nil or not wasVisible then
		return
	end
	local session = rt.Sessions[player]
	if session ~= nil then
		SessionServer.Revoke(rt, session, ds)
	end
end

function Runtime.MarkDecoy(rt: Runtime, path: string): string?
	if rt.State == "Stopped" then
		return nil
	end
	local defineName, memberPath = string.match(path, "^([^%.]+)%.(.+)$")
	if defineName == nil or memberPath == nil then
		return `{PREFIX}Net.Server.MarkDecoy: path must be a member's full name ("Admin.GiveCash"), got "{path}"`
	end
	local ds = rt.DefinesByName[defineName]
	if ds ~= nil then
		local ms, problem = decoyMember(rt, ds, memberPath)
		if ms == nil then
			return problem
		end
		ms.Decoy = true
		-- The gate may still treat this decoy as an ordinary event.
		Armed.Bump(rt)
	end
	local p = rt :: any
	local marks = p._Decoys or {}
	p._Decoys = marks
	if marks[defineName] == nil then
		marks[defineName] = {}
		if ds == nil then
			rt.Scheduler.Delay(Defaults.Caps.NotRegisteredWarnSeconds, warnUnarmed, rt, defineName)
		end
	end
	marks[defineName][memberPath] = true
	return nil
end

function Runtime.Flag(rt: Runtime, player: PlayerRef, reason: string, severity: Types.Severity): ()
	if rt.State == "Stopped" then
		return
	end
	engine(rt)
	-- A game's PlayerAdded listener can run before Signet's own.
	SessionServer.Ensure(rt, player)
	Violations.Flag(rt, player, reason, severity)
end

function Runtime.Score(rt: Runtime, player: PlayerRef): number
	engine(rt)
	return Violations.Score(rt, player)
end

function Runtime.IsQuarantined(rt: Runtime, player: PlayerRef): boolean
	engine(rt)
	return Violations.IsQuarantined(rt, player)
end

function Runtime.Unquarantine(rt: Runtime, player: PlayerRef): ()
	if rt.State == "Stopped" then
		return
	end
	engine(rt)
	Violations.Unquarantine(rt, player)
end

function Runtime.Stats(rt: Runtime): Types.NetStats
	engine(rt)
	return Stats.Snapshot(rt)
end

function Runtime.StatsFor(rt: Runtime, player: PlayerRef): Types.PlayerStats
	engine(rt)
	Violations.Score(rt, player)
	return Stats.PlayerSnapshot(rt, player)
end

function Runtime.SetBudget(rt: Runtime, player: PlayerRef, bytesPerSecond: number): string?
	local value: any = bytesPerSecond
	if type(value) ~= "number" or value ~= value or value == math.huge or value <= 0 then
		local shown = if type(value) == "number" then tostring(value) else typeof(value)
		return `{PREFIX}Net.Server.SetBudget: bytesPerSecond must be a finite number > 0, got {shown}`
	end
	if rt.State == "Stopped" then
		return nil
	end
	engine(rt)
	SessionServer.Ensure(rt, player) -- as in Flag
	Budget.SetBudget(rt, player, value)
	Flush.MarkDirty(rt)
	return nil
end

--- Requests a rotation at the end of a flush. Manual rotations must be at least five
--- seconds apart.
function Runtime.RotateGroupKey(rt: Runtime): ()
	if rt.State == "Stopped" then
		return
	end
	engine(rt)
	GroupKey.RequestRotation(rt)
end
-- Test helpers ----------------------------------------------------------------
function Runtime.Emit(rt: Runtime, ms: MemberState, player: PlayerRef?, ...: any): ()
	engine(rt)
	Dispatch.EmitLocal(rt, ms, player, ...)
end

--- Lets tests skip send validation and rate mirrors. The next flush seals the record
--- normally.
function Runtime.AppendRaw(rt: Runtime, ms: MemberState, body: buffer, len: number, refs: { any }?, lane: "R" | "U"): ()
	engine(rt)
	local client = rt.Client
	if rt.Realm ~= "Client" or client == nil then
		error(`{PREFIX}Runtime.AppendRaw is a client seam (SignetTest.Forge)`, 2)
	end
	local session = client :: Shapes.ClientSession
	local global = ms.GlobalC2S
	local ids = session.IdsC2S
	if global == nil or ids == nil then
		error(
			`{PREFIX}Runtime.AppendRaw: {ms.FullName} has no client-to-server wire id yet (handshake not complete, `
				.. "or the define is not in this client's manifest)",
			2
		)
	end
	local stream = if lane == "U" then session.Dgram else session.Rel
	local prio = (Const.Prio :: any)[ms.Record.Options.Priority] or Const.Prio.Normal
	local refN = if refs ~= nil then #refs else 0
	if ms.Record.Options.Delivery == "Unordered" then
		local numbered = buffer.create(len + 4)
		buffer.writeu32(numbered, 0, (require(script.Parent.Sched.Datagram) :: any).NumberUnordered(rt, ms, nil))
		buffer.copy(numbered, 4, body, 0, len)
		body, len = numbered, len + 4
	end
	Tab.Close(rt)
	Stream.AppendBody(
		stream,
		Ids.Encode(ids :: Shapes.SaltTables, global :: number),
		body,
		0,
		len,
		refs,
		refN,
		prio,
		ms,
		rt.Frame
	)
	Flush.MarkDirty(rt)
end

--- Keeps a real call pending so tests can receive a reply to forged arguments.
function Runtime.AppendRawCall(
	rt: Runtime,
	ms: MemberState,
	body: buffer,
	len: number,
	refs: { any }?,
	key: string?
): Shapes.PendingCall
	engine(rt)
	local pending = Rpc.AppendRawCall(rt, ms, body, len, refs, key)
	Flush.MarkDirty(rt)
	return pending
end

local function streamPending(s: Shapes.Stream?): boolean
	if s == nil then
		return false
	end
	local _, records = Stream.Pending(s)
	return records > 0
end

--- Ignores queues that can wait indefinitely for acknowledgement when tests check
--- whether the runtime has settled.
function Runtime.Pending(rt: Runtime): boolean
	if rt.State ~= "Started" or rt.EditMode then
		return false
	end
	if Values.AnyDirty(rt) then
		return true
	end
	if Dispatch.Busy(rt) then
		return true
	end
	if Flush.Pending(rt) then
		return true
	end
	if rt.Realm == "Server" then
		for player, session in rt.Sessions do
			local state = session.State
			if state == "Keyx" or session.RehelloPending ~= nil then
				return true
			end
			if state == "Est" then
				if
					streamPending(session.Ctrl)
					or streamPending(session.Rel)
					or streamPending(session.Bulk)
					or streamPending(session.Dgram)
				then
					return true
				end
				for _, slot in session.Latest do
					if slot.Frame >= rt.Frame then
						return true
					end
				end
			end
			local ps = rt.PlayerStates[player]
			if ps ~= nil and ps.Inbound ~= nil and ps.Inbound.Count > 0 then
				return true
			end
		end
		return false
	end
	local client = rt.Client
	if client == nil then
		return false
	end
	local state = client.State
	if state == "Deriving" then
		return true
	end
	if client.WantFlush then
		return true
	end
	if state == "Keyed" or state == "Ready" then
		if streamPending(client.Ctrl) or streamPending(client.Rel) or streamPending(client.Dgram) then
			return true
		end
		if next(client.Latest) ~= nil then
			Tab.CatchUp(rt)
		end
		for _, slot in client.Latest do
			if slot.Frame >= rt.Frame then
				return true
			end
		end
	end
	return false
end

function Runtime.Session(rt: Runtime, player: PlayerRef): Shapes.ServerSession?
	return rt.Sessions[player]
end

return Runtime
