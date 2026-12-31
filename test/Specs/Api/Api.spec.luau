--!nonstrict
-- A fake engine isolates the public API and the default runtime's lifecycle.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Runtime = {}
local Rpc = {}
local Platform = {}
JestGlobals.jest.mock(Signet.Runtime, function()
	return Runtime
end)
JestGlobals.jest.mock(Signet.Rpc.Rpc, function()
	return Rpc
end)
JestGlobals.jest.mock(Signet.Platform.Roblox, function()
	return Platform
end)
-- Api.Internal captures this function when it loads.
function Rpc.Failure(callError, call, detail)
	return { Error = callError, Call = call, Detail = detail }
end
local Api = require(Signet.Api)
local Define = require(Signet.Schema.Define)
local Faces = require(Signet.Schema.Faces)
local Node = require(Signet.Schema.Node)
local Env = require(Signet.Core.Env)
local Log = require(Signet.Features.Log)
local Writer = require(Signet.Codec.Writer)
local Stats = require(Signet.Features.Stats)
local Signal = require(Signet.Core.Signal)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip

local SERVER_API = {
	"Flag",
	"Grant",
	"IsQuarantined",
	"IsReady",
	"Issue",
	"MarkDecoy",
	"OnBacklog",
	"OnHandshakeFailed",
	"OnReady",
	"OnResyncNeeded",
	"OnViolation",
	"Revoke",
	"RotateGroupKey",
	"Score",
	"SetBudget",
	"StatsFor",
	"TicketData",
	"Unquarantine",
	"Void",
	"WaitReady",
}
local CLIENT_API = { "IsReady", "OnQuarantined", "OnReady", "OnRejected", "WaitReady" }

local function keys(t)
	local out = {}
	for key in t do
		table.insert(out, key)
	end
	table.sort(out)
	return out
end

local function messageOf(fn)
	local ok, err = pcall(fn)
	assert(not ok, "expected an error")
	return tostring(err)
end

local calls
local function stub(name, result)
	Runtime[name] = function(...)
		table.insert(calls, { name, ... })
		return result
	end
end

beforeEach(function()
	calls = {}
	table.clear(Runtime)
	Runtime.NoNetwork = function() end
	table.clear(Platform)
	Define.Reset()
	Log.Reset()
	TestHost.SetEcho(false)
end)

-- Studio makes PlaceId read-only. In Lune the spec can set it to exercise Env.IsLive in
-- a published place.
local function publish(placeId: number)
	local dataModel: any = game
	dataModel.PlaceId = placeId
end

afterEach(function()
	Api.Stop()
	Fakes.RestoreAll()
	Define.Reset()
	Log.Reset()
	if TestHost.IsLune then
		publish(0)
	end
	Env.Override(nil)
	TestHost.SetEcho(true)
end)

describe("Api.Build", function()
	it("exposes exactly the RealmApi members, cached per runtime", function()
		local rt = Fakes.Runtime()
		local api = Api.Build(rt)
		expect(Api.Build(rt)).toBe(api)
		expect(keys(api)).toEqual({
			"Client",
			"Configure",
			"Debug",
			"Flush",
			"Group",
			"Near",
			"Now",
			"Ping",
			"Server",
			"Stats",
			"Use",
		})
		expect(keys(api.Server)).toEqual(SERVER_API)
		expect(keys(api.Client)).toEqual(CLIENT_API)
	end)

	it("binds Debug.Why / Debug.Trace to the runtime; Trace is inert unless that runtime runs in Studio", function()
		local rt = Fakes.Runtime()
		rt.Studio = false
		local debugApi = Api.Build(rt).Debug
		expect(keys(debugApi)).toEqual({ "Audit", "Trace", "Why" })
		expect(table.isfrozen(debugApi)).toBe(true)
		expect(debugApi.Why("Fake.Hit")).toContain("no definition 'Fake.Hit' on this runtime")
		expect(debugApi.Trace("Fake.*").Connected).toBe(false)
		expect(function()
			debugApi.Why(nil :: any)
		end).toThrow('Signet: Net.Debug.Why expects a definition path ("Combat.Hit"), got nil')
		expect(function()
			debugApi.Trace(5 :: any)
		end).toThrow('Signet: Net.Debug.Trace expects a pattern ("Combat.*"), got number 5')
	end)

	it("raises realm misuse on the caller's line", function()
		local client = Api.Build(Fakes.Runtime({ Realm = "Client" }))
		local server = Api.Build(Fakes.Runtime())
		local ok, err = pcall(function()
			client.Server.OnViolation(function() end)
		end)
		expect(ok).toBe(false)
		expect(err).toContain("Api.spec")
		expect(err).toContain("Signet: Net.Server.OnViolation is server-only; this code runs on the client.")
		expect(messageOf(function()
			server.Client.IsReady()
		end)).toContain("Signet: Net.Client.IsReady is client-only; this code runs on the server.")
		expect(messageOf(function()
			client.Group("Lobby")
		end)).toContain("Signet: Net.Group is server-only")
		expect(messageOf(function()
			client.Near(Vector3.new(), 5)
		end)).toContain("Signet: Net.Near is server-only")
	end)

	it("connects lifecycle hooks to the runtime's signals", function()
		local rt = Fakes.Runtime()
		local api = Api.Build(rt)
		local got
		local connection = api.Server.OnReady(function(player, info)
			got = { player, info }
		end)
		rt.Signals.Ready:Fire("p", { Rekeyed = false })
		expect(got[1]).toBe("p")
		connection:Disconnect()
		expect(messageOf(function()
			api.Server.OnBacklog(5)
		end)).toContain("Signet: Net.Server.OnBacklog expects a function, got number 5")
		local client = Fakes.Runtime({ Realm = "Client" })
		local rejected
		Api.Build(client).Client.OnRejected(function(reason)
			rejected = reason
		end)
		client.Signals.Rejected:Fire("Version")
		expect(rejected).toBe("Version")
	end)

	it("validates players, defines and severities before the port", function()
		local rt = Fakes.Runtime()
		local api = Api.Build(rt)
		local alice = Fakes.Player(1)
		stub("Grant")
		stub("Flag")
		api.Server.Grant(alice, "Admin")
		expect(calls[1][3]).toBe(alice)
		expect(calls[1][4]).toBe("Admin")
		expect(messageOf(function()
			api.Server.Grant("alice", "Admin")
		end)).toContain('Signet: Net.Server.Grant expects a Player, got "alice"')
		expect(messageOf(function()
			api.Server.Revoke(alice, "")
		end)).toContain("Net.Server.Revoke: define must be a define name")
		expect(messageOf(function()
			api.Server.Flag(alice, "speed", "high")
		end)).toContain('(did you mean "High"? severities are PascalCase)')
		api.Server.Flag(alice, "speed", "High")
		expect(calls[2][1]).toBe("Flag")
		expect(calls[2][5]).toBe("High")
	end)

	it("MarkDecoy checks the path, routes it to the port and raises the port's text on the caller's line", function()
		local api = Api.Build(Fakes.Runtime())
		stub("MarkDecoy", nil)
		api.Server.MarkDecoy("Admin.GiveCash")
		expect(calls[1][1]).toBe("MarkDecoy")
		expect(calls[1][3]).toBe("Admin.GiveCash")
		expect(messageOf(function()
			api.Server.MarkDecoy(5)
		end)).toContain(
			[[Signet: Net.Server.MarkDecoy expects a member's full name ("Admin.GiveCash"), got number 5]]
		)
		stub("MarkDecoy", 'Signet: Net.Server.MarkDecoy("Admin.Banner"): it is a ToClient')
		local ok, err = pcall(function()
			api.Server.MarkDecoy("Admin.Banner")
		end)
		expect(ok).toBe(false)
		expect(err).toContain("Api.spec")
		expect(err).toContain('Signet: Net.Server.MarkDecoy("Admin.Banner"): it is a ToClient')
		local client = Api.Build(Fakes.Runtime({ Realm = "Client" }))
		expect(messageOf(function()
			client.Server.MarkDecoy("Admin.GiveCash")
		end)).toContain("Signet: Net.Server.MarkDecoy is server-only; this code runs on the client.")
	end)

	it("raises the port's returned text", function()
		local api = Api.Build(Fakes.Runtime())
		stub("SetBudget", "Signet: Net.Server.SetBudget: bytesPerSecond must be a finite number > 0, got nan")
		expect(messageOf(function()
			api.Server.SetBudget(Fakes.Player(1), 0 / 0)
		end)).toContain("bytesPerSecond must be a finite number > 0, got nan")
	end)

	it("returns the client's WaitReady failure", function()
		local api = Api.Build(Fakes.Runtime({ Realm = "Client" }))
		Runtime.WaitReady = function()
			return false, "Timeout"
		end
		local ok, failure = api.Client.WaitReady(1)
		expect(ok).toBe(false)
		expect(failure).toBe("Timeout")
		expect(messageOf(function()
			api.Client.WaitReady(-1)
		end)).toContain("timeout must be a number of seconds > 0")
	end)

	it("registers middleware and reports bad ones on the caller's line", function()
		local rt = Fakes.Runtime()
		local api = Api.Build(rt)
		api.Use({ Name = "A", Inbound = function() end })
		expect(rt.Use.Active).toBe(true)
		local ok, err = pcall(function()
			api.Use({ Name = "B" })
		end)
		expect(ok).toBe(false)
		expect(err).toContain("Api.spec")
		expect(err).toContain("Signet: Net.Use: B has neither Inbound nor Outbound")
		for _, row in
			{
				{ { Inbound = print }, "Name must be a non-empty string, got nil" },
				{ { Name = "", Inbound = print }, 'Name must be a non-empty string, got ""' },
				{ { Name = "C", Inbond = print }, "unknown middleware key 'Inbond' (did you mean 'Inbound'? valid: " },
				{ { Name = "C", Zzzzzzz = 1 }, "unknown middleware key 'Zzzzzzz' (valid: " },
				{ { Name = "C", [1] = print }, "unknown middleware key '1' (valid: " },
			}
		do
			expect(messageOf(function()
				api.Use(row[1])
			end)).toContain(row[2])
		end
	end)

	it("configures through the port and raises its errors", function()
		local rt = Fakes.Runtime()
		local api = Api.Build(rt)
		stub("Configure", nil)
		api.Configure({ Debug = { ProfileDetail = true } })
		expect(calls[1][3].Debug.ProfileDetail).toBe(true)
		stub("Configure", "Signet: profile and limits are fixed once the first player handshakes")
		expect(messageOf(function()
			api.Configure({})
		end)).toContain("profile and limits are fixed")
		Runtime.Configure = function()
			error("Signet: Config.Server: unknown key 'Polcy'", 0)
		end
		expect(messageOf(function()
			api.Configure({})
		end)).toContain("unknown key 'Polcy'")
		expect(messageOf(function()
			api.Configure("x")
		end)).toContain("Net.Configure expects a Net.Config table")
	end)

	it("hands out groups, Near predicates, time and ping", function()
		local alice = Fakes.Player(1)
		alice.Position = Vector3.new(1, 0, 0)
		alice.Ping = 0.2
		local rt = Fakes.Runtime({ Players = { alice } })
		local api = Api.Build(rt)
		local lobby = api.Group("Lobby")
		expect(api.Group("Lobby")).toBe(lobby)
		expect(messageOf(function()
			api.Group("")
		end)).toContain("Net.Group expects a non-empty name")
		expect(api.Near(Vector3.new(0, 0, 0), 2)(alice)).toBe(true)
		expect(messageOf(function()
			api.Near(5, 2)
		end)).toContain("Net.Near expects a Vector3 origin")
		expect(messageOf(function()
			api.Near(Vector3.new(), -1)
		end)).toContain("Net.Near expects a finite radius >= 0")
		expect(api.Near(Vector3.new(0, 0, 0), 2, alice)(alice)).toBe(false)
		expect(messageOf(function()
			api.Near(Vector3.new(), 1, "alice")
		end)).toContain("Net.Near expects a Player to exclude (or nil)")
		expect(api.Now()).toBe(1000)
		expect(api.Ping(alice)).toBe(0.2)
		expect(messageOf(function()
			api.Ping("alice")
		end)).toContain("Net.Ping expects a Player (or nothing)")
		Runtime.Stats = function(target)
			return Stats.Snapshot(target)
		end
		expect(api.Stats().Realm).toBe("Server")
	end)
end)

describe("Api.Iter", function()
	it("polls only events this side receives and validates Max", function()
		Fakes.InstallCodec()
		Fakes.Patch(Writer, "NewStream", function()
			return Fakes.Stream()
		end)
		local U8 = Node.Leaf("U8")
		local record = Define.Record(Define.Define("Poll", {
			Hit = Define.Spec("ToServer", U8),
			Score = Define.Spec("ToClient", U8),
		}, nil, "ReplicatedStorage.Poll"))
		local rt = Fakes.Runtime()
		Runtime.Member = function(target, member)
			local _, ms = Fakes.Member(target, { Path = member.Path, DefineName = "Poll", Kind = member.Kind })
			ms.Record = member
			return ms
		end
		local server = Faces.Build(rt, record, "Server")
		local iterator = function() end
		Runtime.Iter = function(_, ms, max)
			table.insert(calls, { ms.FullName, max })
			return iterator, nil
		end
		expect(Api.Iter(server.Hit, { Max = 300 })).toBe(iterator)
		expect(calls[1]).toEqual({ "Poll.Hit", 300 })
		expect(messageOf(function()
			Api.Iter(server.Score)
		end)).toContain("Net.Iter: Poll.Score is not an event the server receives")
		expect(messageOf(function()
			Api.Iter({})
		end)).toContain("Net.Iter expects an event face")
		expect(messageOf(function()
			Api.Iter(server.Hit, { max = 3 })
		end)).toContain("unknown option \"max\" (did you mean 'Max'?")
		expect(messageOf(function()
			Api.Iter(server.Hit, { Max = 0 })
		end)).toContain("Max must be a positive integer")
	end)
end)

describe("the default runtime", function()
	local created
	beforeEach(function()
		created = {}
		Platform.Seams = function(realm)
			local seams = Fakes.Runtime({ Realm = realm })
			return {
				Transport = {},
				Clock = seams.Clock,
				Scheduler = seams.Scheduler,
				Entropy = {},
				Host = seams.Host,
				_Fake = seams,
			}
		end
		Runtime.New = function(options)
			local rt = Fakes.Runtime({ Realm = options.Realm, Default = options.Default })
			rt._Options = options
			table.insert(created, rt)
			return rt
		end
		Runtime.Register = function(rt, record)
			table.insert(calls, { "Register", rt, record.Name })
		end
		Runtime.Start = function(rt)
			rt.State = "Started"
		end
		Runtime.Preload = function() end
		Runtime.Stop = function(rt)
			rt.State = "Stopped"
		end
	end)

	it("is created lazily, once, and registers every define", function()
		Fakes.InstallCodec()
		Define.Define("Early", {}, nil, "ReplicatedStorage.Early")
		local rt = Api.Default()
		expect(Api.Default()).toBe(rt)
		expect(rt._Options.Default).toBe(true)
		expect(rt._Options.Realm).toBe("Server")
		expect(calls[1][3]).toBe("Early")
		Define.Define("Late", {}, nil, "ReplicatedStorage.Late")
		expect(calls[2][3]).toBe("Late")
	end)

	it("explains drops outside Studio too, where Trace is inert", function()
		Env.Override({ Studio = false })
		local function nobody() -- no other copy runs the network
			return nil
		end
		Platform.Host = function()
			return { OwnerStamp = nobody }
		end
		Platform.Clock = function()
			return {}
		end
		expect(Api.Debug.Why("Combat.Hit")).toContain("no definition 'Combat.Hit' on this runtime")
		Api.Default().Host.OwnerStamp = nobody
		expect(Api.Debug.Trace("Combat.*").Connected).toBe(false)
		expect(messageOf(function()
			Api.Debug.Why(5)
		end)).toContain("Net.Debug.Why expects a definition path")
	end)

	itLune(
		"applies ServerScriptService.SignetConfig once: at Start, or first at an early engine start",
		-- Studio restricts writes to script source, so this case builds its
		-- configuration module in Lune.
		function()
			local module = Instance.new("ModuleScript")
			module.Name = "SignetConfig"
			module.Source = 'return { Profile = { Mode = "Off" } }'
			module.Parent = game:GetService("ServerScriptService")
			local applied, configure = {}, Runtime.Configure
			Runtime.Configure = function(rt, config)
				table.insert(applied, { rt, config.Profile.Mode })
				return nil
			end
			local ok, problem = pcall(function()
				local rt = Api.Default()
				expect(rt._Prepare).toBe(Api.Prepare)
				Api.Start()
				expect(applied).toEqual({ { rt, "Off" } })
				expect(rt._Prepare).toBeNil()
				Api.Stop()
				-- A server script can send before Boot. The first engine start must run
				-- the configuration hook and Start must leave it alone.
				local fresh = Api.Default()
				fresh._Prepare(fresh)
				Api.Start()
				expect(#applied).toBe(2)
				expect(applied[2][1]).toBe(fresh)
				expect(fresh.State).toBe("Started")
			end)
			module:Destroy()
			Runtime.Configure = configure
			assert(ok, problem)
		end
	)

	it("starts idempotently and is rebuilt fresh after Stop", function()
		local rt = Api.Default()
		Api.Start()
		Api.Start()
		expect(rt.State).toBe("Started")
		Api.Stop()
		expect(rt.State).toBe("Stopped")
		local fresh = Api.Default()
		expect(fresh).never.toBe(rt)
		expect(#created).toBe(2)
	end)

	it("falls back to NO_BOOT after two Heartbeats when Boot never ran", function()
		local logs = {}
		Log.OnLog(function(record)
			table.insert(logs, record.Code)
		end)
		local rt = Api.Default()
		rt._Heartbeat(1 / 60)
		expect(rt.State).toBe("Created")
		rt._Heartbeat(1 / 60)
		expect(rt.State).toBe("Started")
		expect(logs).toEqual({ "NO_BOOT" })
	end)

	it("does not fall back once Boot started it", function()
		local logs = {}
		Log.OnLog(function(record)
			table.insert(logs, record.Code)
		end)
		local rt = Api.Default()
		Api.Start()
		rt._Heartbeat(1 / 60)
		rt._Heartbeat(1 / 60)
		expect(logs).toEqual({})
		expect(rt._HeartbeatCount()).toBe(0)
	end)

	it("raises a failed Boot start once: the NO_BOOT fallback does not raise it again", function()
		local rt = Api.Default()
		Runtime.Preload = function()
			error("needs the Security folder", 0)
		end
		expect(Api.Start).toThrow("needs the Security folder")
		expect(function()
			rt._Heartbeat(1 / 60)
			rt._Heartbeat(1 / 60)
			rt._Heartbeat(1 / 60)
		end).never.toThrow()
		expect(rt.State).toBe("Created")
		expect(Api.Start).toThrow("needs the Security folder")
	end)

	it("keeps one staged start and suppresses NO_BOOT while it is suspended", function()
		local logs = {}
		Log.OnLog(function(record)
			table.insert(logs, record.Code)
		end)
		local rt = Api.Default()
		local loads = 0
		Runtime.Preload = function()
			loads += 1
			coroutine.yield()
		end
		local owner = coroutine.create(Api.Start)
		expect((coroutine.resume(owner))).toBe(true)
		Api.Start()
		rt._Heartbeat(1 / 60)
		rt._Heartbeat(1 / 60)
		expect(loads).toBe(1)
		expect(logs).toEqual({})
		expect(rt.State).toBe("Created")
		expect((coroutine.resume(owner))).toBe(true)
		expect(rt.State).toBe("Started")
	end)

	it("cancels a stopped preload without clearing the replacement runtime's start", function()
		local old = Api.Default()
		Runtime.Preload = function()
			coroutine.yield()
		end
		local first = coroutine.create(Api.Start)
		expect((coroutine.resume(first))).toBe(true)
		Api.Stop()
		local fresh = Api.Default()
		local second = coroutine.create(Api.Start)
		expect((coroutine.resume(second))).toBe(true)
		expect((coroutine.resume(first))).toBe(true)
		expect(old.State).toBe("Stopped")
		-- The second start still owns its token.
		Api.Start()
		expect(fresh.State).toBe("Created")
		expect((coroutine.resume(second))).toBe(true)
		expect(fresh.State).toBe("Started")
	end)

	it("deducts a pending transport connection from the default client's WaitReady timeout", function()
		Fakes.Patch(Env, "Realm", function()
			return "Client"
		end)
		local rt = Api.Default()
		rt.State = "Started"
		rt._Connecting = true
		rt.Scheduler.Wait = function()
			rt._Clock.Now += 0.25
			rt._Connecting = nil
		end
		local remaining
		Runtime.WaitReady = function(_, _, timeout)
			remaining = timeout
			return true
		end
		expect(Api.Client.WaitReady(Api.Default())).toBe(true)
		expect(remaining).toBe(require(Signet.Core.Defaults).Caps.ClientWaitReadyTimeout - 0.25)
	end)

	it("WaitReady spends the same timeout on preload and handshake", function()
		local rt = Api.Default()
		Runtime.Preload = function()
			coroutine.yield()
		end
		local owner = coroutine.create(Api.Start)
		expect((coroutine.resume(owner))).toBe(true)
		rt.Scheduler.Wait = function()
			rt._Clock.Now += 0.25
			coroutine.yield()
		end
		local remaining, ready
		Runtime.WaitReady = function(_, _, timeout)
			remaining = timeout
			return true
		end
		local waiter = coroutine.create(function()
			ready = Api.Server.WaitReady(Api.Default(), Fakes.Player(1), 1)
		end)
		expect((coroutine.resume(waiter))).toBe(true)
		expect(remaining).toBeNil()
		expect((coroutine.resume(owner))).toBe(true)
		expect((coroutine.resume(waiter))).toBe(true)
		expect(ready).toBe(true)
		expect(remaining).toBe(0.75)
	end)

	for _, engineState in { "Cold", "Ready" } do
		it(`detects a cancelled startup owner with a {engineState} engine and preserves cleanup readiness`, function()
			local rt = Api.Default()
			rt._EngineState = engineState
			Runtime.Preload = function()
				coroutine.yield()
			end
			local owner = coroutine.create(Api.Start)
			expect((coroutine.resume(owner))).toBe(true)
			coroutine.close(owner)
			expect(Api.Start).toThrow("startup was cancelled")
			expect(rt._EngineState).toBe(if engineState == "Ready" then "Ready" else "Failed")
			expect(function()
				Api.Server.WaitReady(Api.Default(), Fakes.Player(1), 1)
			end).toThrow("startup was cancelled")
			local cleanup
			Runtime.Stop = function(stopped)
				cleanup = stopped._EngineState
				stopped.State = "Stopped"
			end
			Api.Stop()
			expect(cleanup).toBe(if engineState == "Ready" then "Ready" else "Failed")
		end)
	end

	it("surfaces a startup error after early engine initialization without losing the cleanup state", function()
		local rt = Api.Default()
		Runtime.Preload = function()
			rt._EngineState = "Ready"
			error("startup configuration failed", 0)
		end
		expect(Api.Start).toThrow("startup configuration failed")
		expect(Api.Start).toThrow("startup configuration failed")
		expect(rt._EngineState).toBe("Ready")
		expect(function()
			Api.Server.WaitReady(Api.Default(), Fakes.Player(1), 1)
		end).toThrow("startup configuration failed")
	end)

	it("keeps a transport-start failure terminal after Runtime.Start already marked the runtime Started", function()
		local rt = Api.Default()
		Runtime.Start = function()
			rt._EngineState = "Ready"
			rt.State = "Started"
			error("transport connect failed", 0)
		end
		expect(Api.Start).toThrow("transport connect failed")
		expect(Api.Start).toThrow("transport connect failed")
		expect(function()
			Api.Server.WaitReady(Api.Default(), Fakes.Player(1), 1)
		end).toThrow("transport connect failed")
		expect(rt._EngineState).toBe("Ready")
	end)

	it("a waiting caller sees a transport-start failure raised while it was suspended", function()
		local rt = Api.Default()
		Runtime.Preload = coroutine.yield
		Runtime.Start = function()
			rt._EngineState = "Ready"
			rt.State = "Started"
			error("transport connect failed", 0)
		end
		Runtime.WaitReady = function()
			return true
		end
		rt.Scheduler.Wait = coroutine.yield
		local owner = coroutine.create(Api.Start)
		expect((coroutine.resume(owner))).toBe(true)
		local ok, problem
		local waiter = coroutine.create(function()
			ok, problem = pcall(Api.Server.WaitReady, Api.Default(), Fakes.Player(1), 1)
		end)
		expect((coroutine.resume(waiter))).toBe(true)
		expect((coroutine.resume(owner))).toBe(false)
		expect((coroutine.resume(waiter))).toBe(true)
		expect(ok).toBe(false)
		expect(problem).toContain("transport connect failed")
	end)

	it("an immediate default WaitReady lets NO_BOOT start the staged engine before the handshake", function()
		local rt = Api.Default()
		local loaded, remaining, waits = false, nil, 0
		Runtime.Preload = function()
			rt.Scheduler.Wait()
			loaded = true
		end
		rt.Scheduler.Wait = function()
			waits += 1
			rt._Clock.Now += 0.125
			rt._Heartbeat(1 / 60)
		end
		Runtime.WaitReady = function(_, _, timeout)
			expect(loaded).toBe(true)
			expect(rt.State).toBe("Started")
			remaining = timeout
			return true
		end
		expect(Api.Server.WaitReady(Api.Default(), Fakes.Player(1), 1)).toBe(true)
		expect(waits).toBe(3)
		expect(remaining).toBe(0.625)
	end)

	it("a preload failure wakes immediate WaitReady through the cached startup error", function()
		local rt = Api.Default()
		Runtime.Preload = function()
			error("boot dependency failed", 0)
		end
		rt.Scheduler.Wait = function()
			local ok = pcall(Api.Start)
			expect(ok).toBe(false)
		end
		Runtime.WaitReady = function()
			expect(rt._EngineState).toBe("Failed")
			error(rt._EngineError, 0)
		end
		expect(function()
			Api.Server.WaitReady(Api.Default(), Fakes.Player(1), 1)
		end).toThrow("boot dependency failed")
	end)

	it("WaitReady times out during preload and refuses a startup owner waiting on itself", function()
		local rt = Api.Default()
		Runtime.Preload = function()
			expect(function()
				Api.Server.WaitReady(Api.Default(), Fakes.Player(1), 1)
			end).toThrow("inside that same startup")
			coroutine.yield()
		end
		local owner = coroutine.create(Api.Start)
		expect((coroutine.resume(owner))).toBe(true)
		rt.Scheduler.Wait = function()
			rt._Clock.Now += 0.25
		end
		Runtime.WaitReady = function()
			error("handshake must not run after the preload timeout")
		end
		expect(Api.Server.WaitReady(Api.Default(), Fakes.Player(1), 0.5)).toBe(false)
		expect(rt.State).toBe("Created")
		expect((coroutine.resume(owner))).toBe(true)
		expect(rt.State).toBe("Started")
	end)

	it("needs a Roblox realm", function()
		Fakes.Patch(Env, "Realm", function()
			return nil
		end)
		expect(messageOf(function()
			Api.Default()
		end)).toContain("Signet: no default runtime outside Roblox; use SignetTest")
	end)

	it("names the Actor when an Actor's parallel phase cannot read the realm", function()
		Fakes.Patch(Env, "Realm", function()
			return nil
		end)
		Fakes.Patch(Env, "InActor", function()
			return true
		end)
		local message = messageOf(function()
			Api.Default()
		end)
		expect(message).toContain("called inside an Actor (a separate Luau VM) in a parallel phase")
		expect(string.find(message, "outside Roblox", 1, true)).toBeNil()
	end)

	it("routes Net.Server through the default runtime", function()
		local rt = Api.Default()
		stub("Score", 12)
		expect(Api.Server.Score(Api.Default(), Fakes.Player(1))).toBe(12)
		expect(calls[#calls][2]).toBe(rt)
	end)
end)

describe("library functions", function()
	it("validates OnLog sinks and forwards call failures and tokens to Rpc", function()
		expect(messageOf(function()
			Api.OnLog(5)
		end)).toContain("Net.OnLog expects a function")
		local connection = Api.OnLog(function() end)
		expect(connection.Connected).toBe(true)
		connection:Disconnect()
		expect(messageOf(function()
			Api.OnLog(function() end, 5)
		end)).toContain("Net.OnLog: options must be a table ({ Replace }), got number 5")
		expect(messageOf(function()
			Api.OnLog(function() end, { replace = true })
		end)).toContain("Net.OnLog: unknown option \"replace\" (did you mean 'Replace'? valid: Replace)")
		expect(messageOf(function()
			Api.OnLog(function() end, { Replace = 1 })
		end)).toContain("Net.OnLog: Replace must be true or false, got number 1")
		Api.OnLog(function() end, { Replace = false }):Disconnect()
		Rpc.IsFailure = function(value)
			return value == "failure"
		end
		Rpc.NewCancelToken = function()
			return "token"
		end
		expect(Api.IsCallFailure("failure")).toBe(true)
		expect(Api.CancelToken()).toBe("token")
	end)

	it("exposes the SignetTest seam with a lazy Why", function()
		local internal = Api.Internal
		for _, key in
			{
				"Runtime",
				"Platform",
				"Define",
				"Faces",
				"Api",
				"Node",
				"Compile",
				"Canon",
				"Options",
				"Const",
				"Defaults",
				"Env",
				"Signal",
				"Version",
				"Codec",
				"FakePlayers",
				"Failure",
				"FaceInfo",
				"BundleRecord",
			}
		do
			expect(internal[key]).never.toBeNil()
		end
		expect(rawget(internal, "Why")).toBeNil()
		expect(type(internal.Why.Hints)).toBe("table")
		expect(internal.FaceInfo).toBe(Faces.Info)
		expect(internal.BundleRecord).toBe(Define.Record)
		expect(internal.Codec.Writer).toBe(Writer)
		expect(internal.Signal).toBe(Signal)
	end)

	it("Env.IsLive: published and outside Studio; overridable", function()
		Env.Override({ Studio = true })
		expect(Env.IsLive()).toBe(false) -- even on Team Test clients
		if TestHost.IsLune then
			Env.Override({ Studio = false })
			expect(Env.IsLive()).toBe(false) -- the Lune host and CLI have PlaceId 0
			-- Lune lets the spec set PlaceId for a published place. The
			-- afterEach hook restores it.
			publish(123)
			Env.Override({ Studio = false })
			expect(Env.IsLive()).toBe(true)
			Env.Override({ Studio = true })
			expect(Env.IsLive()).toBe(false) -- team test in a published place
			publish(0)
		end
		Env.Override({ Live = true })
		expect(Env.IsLive()).toBe(true)
		Env.Override({ Live = false, Studio = false })
		expect(Env.IsLive()).toBe(false)
	end)

	itLune("withholds Net._Internal and Api.Internal on a live client only, decided when Signet is required", function()
		local function load(overrides: any): (any, any)
			local requireFresh = TestHost.Raw.NewRequireScope()
			requireFresh(Signet.Core.Env).Override(overrides)
			local net = requireFresh(Signet)
			return net._Internal, requireFresh(Signet.Api).Internal
		end
		local seam, internal = load({ Live = true, Realm = "Client" })
		expect(seam).toBeNil()
		expect(internal).toBeNil()
		local function present(overrides: any)
			local s, i = load(overrides)
			expect(s).never.toBeNil()
			expect(s).toBe(i)
			expect(s.Runtime).never.toBeNil()
		end
		for _, overrides in
			{
				{ Live = true, Realm = "Server" },
				{ Live = false, Realm = "Client" },
				{ Studio = true, Realm = "Client" },
				{},
			}
		do
			present(overrides)
		end
		-- Leave Live unset so Env.IsLive decides
		-- from the published place and Studio flag.
		publish(123)
		seam, internal = load({ Realm = "Client", Studio = false })
		expect(seam).toBeNil()
		expect(internal).toBeNil()
		present({ Realm = "Client", Studio = true })
		present({ Realm = "Server", Studio = false })
		publish(0)
		present({ Realm = "Client", Studio = false }) -- the CLI has PlaceId 0
	end)
end)
