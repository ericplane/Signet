--!nonstrict
-- Check how the runtime starts, registers members and stops with fake platform
-- services.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)

local describe, it, expect, jest = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest
local beforeEach = JestGlobals.beforeEach

local Signet = Fixtures.Signet

-- Group the functions Runtime calls by module. Record each call as Module.Function.
local STUBS = {
	["Features/Stats"] = { "Init", "Member", "Snapshot", "PlayerSnapshot" },
	["Security/Select"] = { "Init" },
	["Session/PlayerState"] = { "Init" },
	["Session/Server"] = {
		"Init",
		"Ensure",
		"StartAll",
		"SendDefines",
		"Revoke",
		"WaitReady",
		"CryptoUnavailableText",
		"CryptoUnavailable",
	},
	["Session/Client"] = { "Init", "Start", "EarlyHello", "Begin", "Prestep", "QueueAck", "WaitReady" },
	["Session/GroupKey"] = { "Init", "RequestRotation" },
	["Session/Lifecycle"] = { "Init", "Start", "Stop", "Watchdog", "WarnOffLive" },
	["Gate/Gate"] = { "Init", "Connect" },
	["Gate/Violations"] = { "Init", "Flag", "Score", "IsQuarantined", "Unquarantine" },
	["Gate/Backlog"] = { "Init" },
	["Sched/Dispatch"] = { "Init", "Connect", "Wait", "Guard", "Iter", "EmitLocal", "Busy", "DropMember" },
	["Sched/Hold"] = { "Init", "ClientRelease" },
	["Sched/Flush"] = { "Init", "Start", "Stop", "Now", "MarkDirty", "Pending" },
	["Sched/Fanout"] = { "Fire", "FireAll", "FireList", "FireExcept", "FireFilter", "FireGroup" },
	["Sched/Budget"] = { "SetBudget" },
	["Sched/Stream"] = { "Pending", "AppendBody" },
	["Rpc/Rpc"] = { "Init", "Handle", "Invoke", "Rekeyed", "DropMember" },
	["Features/Groups"] = { "Init" },
	["Features/Values"] = { "Init", "Register", "Rebind", "AnyDirty" },
	["Features/Use"] = { "Init" },
	["Features/Near"] = { "Init" },
	["Features/Log"] = { "Once", "Throttled", "Emit" },
}

local calls: { string } = {}
local args: { [string]: { any } } = {}
local returns: { [string]: any } = {}

for path, names in STUBS do
	local node = Signet
	for part in string.gmatch(path, "[^/]+") do
		node = node[part]
	end
	local short = string.match(path, "[^/]+$")
	local fake = {}
	for _, name in names do
		local key = short .. "." .. name
		fake[name] = function(...)
			table.insert(calls, key)
			args[key] = table.pack(...)
			local value = returns[key]
			if type(value) == "function" then
				return value(...)
			end
			return value
		end
	end
	jest.mock(node, function()
		return fake
	end)
end

local Runtime = require(Signet.Runtime)
local Const = require(Signet.Core.Const)
local Defaults = require(Signet.Core.Defaults)
local Registry = require(Signet.Schema.Registry)
local KeySchedule = require(Signet.Security.KeySchedule)
local Ids = require(Signet.Wire.Ids)

beforeEach(function()
	table.clear(calls)
	table.clear(args)
	table.clear(returns)
	-- The stubs must initialise the state that MemberState and the crypto paths read.
	returns["Stats.Member"] = function()
		return { Sent = 0 }
	end
	returns["Select.Init"] = function(rt)
		rt.Crypto = { Ratio = 3, Blake3 = buffer.create }
	end
	returns["Stream.Pending"] = function()
		return 0, 0
	end
	returns["Values.AnyDirty"] = false
	returns["Dispatch.Busy"] = false
	returns["Flush.Pending"] = false
end)

local function seams(overrides)
	local released = 0
	-- Run Scheduler.Delay calls by hand using their Seconds, Fn and Args.
	local delayed = {}
	local s = {
		Transport = {
			Realm = "Server",
			FireClient = function() end,
			FireAllClients = function() end,
			FireServer = function() end,
			Connect = function()
				return function() end
			end,
			SelfCheck = function()
				return nil
			end,
			Release = function()
				released += 1
			end,
		},
		Clock = {
			Now = function()
				return 10
			end,
			ServerTime = function()
				return 1000
			end,
			Cpu = os.clock,
		},
		Scheduler = {
			Delay = function(seconds, fn, ...)
				table.insert(delayed, { Seconds = seconds, Fn = fn, Args = table.pack(...) })
				return #delayed
			end,
		},
		Entropy = {},
		Host = {
			IsStudio = true,
			IsRunning = true,
			GetPlayers = function()
				-- One player limits Runtime.Preload to 2 ms slices on the server.
				return { {} }
			end,
		},
		Released = function()
			return released
		end,
		Delayed = delayed,
	}
	for key, value in overrides or {} do
		s[key] = value
	end
	return s
end

local function newLite(realm: string?, options)
	local s = seams()
	local opts = {
		Realm = realm or "Server",
		Transport = s.Transport,
		Clock = s.Clock,
		Scheduler = s.Scheduler,
		Entropy = s.Entropy,
		Host = s.Host,
	}
	for key, value in options or {} do
		opts[key] = value
	end
	local rt = Runtime.New(opts)
	return rt, s
end

local function new(realm: string?, options)
	local rt, s = newLite(realm, options)
	Runtime.Engine(rt)
	return rt, s
end

local function indexOf(list, value)
	return table.find(list, value) or -1
end

local COMBAT = {
	{ Path = "Hit", Kind = "ToServer" },
	{ Path = "Snap", Kind = "ToClient", Hot = true },
	{ Path = "Score", Kind = "Value" },
	{ Path = "Buy", Kind = "Call" },
}

describe("Runtime.New", function()
	it(
		"calls every Init in the header's order (server): define-time state at New, the engine's on first need",
		function()
			local function inits()
				local list = {}
				for _, name in calls do
					if string.match(name, "%.Init$") then
						table.insert(list, name)
					end
				end
				return list
			end
			local rt = newLite("Server")
			expect(inits()).toEqual({ "Stats.Init", "Groups.Init", "Values.Init", "Use.Init", "Near.Init" })
			expect(rt.Crypto).toBeNil()
			expect(rt.Sched).toBeNil()
			table.clear(calls)
			Runtime.Engine(rt)
			expect(inits()).toEqual({
				"Select.Init",
				"PlayerState.Init",
				"Server.Init",
				"GroupKey.Init",
				"Gate.Init",
				"Violations.Init",
				"Backlog.Init",
				"Dispatch.Init",
				"Hold.Init",
				"Flush.Init",
				"Rpc.Init",
				"Lifecycle.Init",
			})
			table.clear(calls)
			Runtime.Engine(rt)
			expect(#calls).toBe(0)
		end
	)

	it("creates the engine on the first port call that needs it, never for define-time or readiness queries", function()
		local rt = newLite("Server")
		local record = Fixtures.Record("Lazy", COMBAT)
		local ds = Runtime.Register(rt, record)
		expect(Runtime.IsReady(rt, {})).toBe(false)
		expect(Runtime.Pending(rt)).toBe(false)
		expect(Runtime.Configure(rt, { Debug = {} })).toBeNil()
		expect(indexOf(calls, "Select.Init")).toBe(-1)
		Runtime.FireAll(rt, Fixtures.MemberState(ds, "Snap"), 1)
		expect(indexOf(calls, "Select.Init")).toBeGreaterThan(0)
		expect(indexOf(calls, "Select.Init")).toBeLessThan(indexOf(calls, "Fanout.FireAll"))
		local lite = newLite("Client")
		-- A runtime that never creates its engine must still stop cleanly.
		Runtime.Stop(lite)
		expect(lite.State).toBe("Stopped")
		expect(indexOf(calls, "Lifecycle.Stop")).toBe(-1)
	end)

	it("initialises Session/Client instead of Session/Server on a client, and no receive gate or backlog", function()
		new("Client")
		expect(indexOf(calls, "Client.Init")).toBeGreaterThan(0)
		expect(indexOf(calls, "Server.Init")).toBe(-1)
		expect(indexOf(calls, "Gate.Init")).toBe(-1)
		expect(indexOf(calls, "Backlog.Init")).toBe(-1)
		expect(indexOf(calls, "Violations.Init")).toBeGreaterThan(0)
	end)

	it("sets the state Runtime owns, with Signals ready before Select runs", function()
		returns["Select.Init"] = function(rt)
			expect(rt.Signals).never.toBeNil()
			-- Runtime.New builds the registry before the engine runs Select so defines
			-- can register immediately.
			expect(rt.Registry).never.toBeNil()
			rt.Crypto = { Ratio = 3 }
		end
		local rt = new("Server", { Name = "S1", Config = { Profile = { Mode = "Integrity", TagBytes = 8 } } })
		expect(rt.Name).toBe("S1")
		expect(rt.Realm).toBe("Server")
		expect(rt.State).toBe("Created")
		expect(rt.Default).toBe(false)
		expect(rt.Studio).toBe(true)
		expect(rt.EditMode).toBe(false)
		expect(rt.Frame).toBe(0)
		expect(rt.FrameNow).toBe(10)
		expect(rt.ServerTimeNow).toBe(1000)
		expect(rt.Debug.Tap).toBeNil()
		expect(rt.Registry).never.toBeNil()
		expect(rt.Profile.Mode).toBe(Const.Mode.Integrity)
		expect(rt.Profile.TagBytes).toBe(8)
		expect(rt.Profile.SaltIds).toBe(true)
		expect((rt.Profile :: any).BroadcastMode).toBeNil()
		-- Unsigned server-to-client frames are the default, so PlainS2C contributes bit
		-- 6.
		expect(rt.Profile.Byte).toBe(1 + 8 + 16 + 64)
		for _, name in
			{ "Ready", "HandshakeFailed", "Violation", "Backlog", "ResyncNeeded", "Rejected", "Quarantined", "Stopped" }
		do
			expect(rt.Signals[name]).never.toBeNil()
		end
		local other = new("Server")
		expect(other.Id).toBeGreaterThan(rt.Id)
	end)

	it("gives a client the Mode Off profile until the Welcome, and edit mode from Host.IsRunning", function()
		local s = seams()
		s.Host.IsRunning = false
		local rt = Runtime.New({
			Realm = "Client",
			Transport = s.Transport,
			Clock = s.Clock,
			Scheduler = s.Scheduler,
			Entropy = s.Entropy,
			Host = s.Host,
		})
		expect(rt.Profile.Mode).toBe(Const.Mode.Off)
		expect(rt.EditMode).toBe(true)
	end)

	it("validates its options", function()
		expect(function()
			Runtime.New({ Realm = "Both" })
		end).toThrow("Realm")
		local s = seams()
		expect(function()
			Runtime.New({ Realm = "Server", Transport = s.Transport, Clock = s.Clock })
		end).toThrow("Scheduler")
		expect(function()
			new("Server", { Config = { Profile = { TagBytes = 5 } } })
		end).toThrow("TagBytes")
	end)

	it("logs NATIVE_UNAVAILABLE on a server without native codegen", function()
		returns["Select.Init"] = function(rt)
			rt.Crypto = { Ratio = 1.1 }
		end
		new("Server")
		expect(args["Log.Once"][3]).toBe("NATIVE_UNAVAILABLE")
		table.clear(args)
		new("Client")
		expect(args["Log.Once"]).toBeNil()
	end)

	it("announces the hybrid MAC only with a working Blake3, else pure EP4 and BLAKE3_UNAVAILABLE", function()
		local rt = new("Server")
		-- The provisional profile waits for Start to select a MAC with the engine's
		-- crypto modules.
		expect(rt.Profile.Blake3).toBe(false)
		Runtime.Start(rt)
		expect(rt.Profile.Blake3).toBe(true)
		expect(rt.Profile.Byte).toBe(1 + 16 + 32 + 64)
		expect(args["Log.Once"]).toBeNil()
		expect(Runtime.Configure(rt, { Profile = { ServerToClient = "Signed" } })).toBeNil()
		expect(rt.Profile.Byte).toBe(1 + 16 + 32)
		-- Before the first handshake Configure can still change the MAC. Switch to
		-- Poly1305 and back.
		expect(Runtime.Configure(rt, { Profile = { Mac = "Poly1305" } })).toBeNil()
		expect(rt.Profile.Blake3).toBe(false)
		expect(Runtime.Configure(rt, { Profile = { Mac = "Hybrid", Mode = "Off" } })).toBeNil()
		expect(rt.Profile.Blake3).toBe(false)
		expect(rt.Profile.Byte).toBe(0)
		expect(args["Log.Once"]).toBeNil()
		expect(Runtime.Configure(rt, { Profile = { Mac = "Bogus" } })).toMatch(
			'^Signet: Config.Profile.Mac expected "Hybrid"'
		)
		returns["Select.Init"] = function(server)
			-- Simulate a failed known-answer test or missing Blake3 support in
			-- EncodingService.
			server.Crypto = { Ratio = 3 }
		end
		local plain = new("Server")
		Runtime.Start(plain)
		expect(plain.Profile.Blake3).toBe(false)
		expect(plain.Profile.Byte).toBe(1 + 16 + 64)
		expect(args["Log.Once"][3]).toBe("BLAKE3_UNAVAILABLE")
		expect(args["Log.Once"][4]).toBe("Warn")
		table.clear(args)
		Runtime.Start(new("Server", { Config = { Profile = { Mac = "Poly1305" } } }))
		Runtime.Start(new("Server", { Config = { Profile = { Mode = "Off" } } }))
		Runtime.Start(new("Client"))
		expect(args["Log.Once"]).toBeNil()
	end)

	it("keeps a failed engine initialization failed across retries and stops it without starting", function()
		local attempts = 0
		returns["Select.Init"] = function()
			attempts += 1
			error("injected initialization failure", 0)
		end
		local rt, s = newLite("Server")
		for _ = 1, 2 do
			expect(function()
				Runtime.Start(rt)
			end).toThrow("injected initialization failure")
		end
		expect(attempts).toBe(1)
		expect(rt.State).toBe("Created")
		expect(indexOf(calls, "Gate.Connect")).toBe(-1)
		expect(indexOf(calls, "Flush.Start")).toBe(-1)
		Runtime.Stop(rt)
		expect(s.Released()).toBe(1)
		expect(indexOf(calls, "Lifecycle.Stop")).toBe(-1)
		expect(function()
			Runtime.Engine(rt)
		end).toThrow("stopped")
	end)

	it("rejects engine use re-entered from initialization instead of exposing partial state", function()
		returns["Select.Init"] = function(rt)
			Runtime.Stats(rt)
		end
		local rt = newLite("Server")
		expect(function()
			Runtime.Start(rt)
		end).toThrow("initialization is already in progress")
		expect(indexOf(calls, "Stats.Snapshot")).toBe(-1)
		expect(indexOf(calls, "Gate.Connect")).toBe(-1)
	end)

	it("a failed server crypto self-test stays failed in Studio and refuses handshakes elsewhere, never Off", function()
		returns["Select.Init"] = function(rt)
			rt.Crypto = { Ratio = 3, SelfTest = { Ok = false, Flags = 0x80 } }
		end
		returns["Server.CryptoUnavailableText"] = "Signet: the crypto self-test failed on this server (flags 128)"
		local failed = newLite("Server")
		for _ = 1, 2 do
			expect(function()
				Runtime.Start(failed)
			end).toThrow("crypto self-test failed")
		end
		expect(failed.State).toBe("Created")
		expect(indexOf(calls, "Gate.Connect")).toBe(-1)
		Runtime.Stop(failed)
		local s = seams()
		s.Host.IsStudio = false
		local rt = Runtime.New({
			Realm = "Server",
			Transport = s.Transport,
			Clock = s.Clock,
			Scheduler = s.Scheduler,
			Entropy = s.Entropy,
			Host = s.Host,
		})
		Runtime.Engine(rt)
		expect(rt.Profile.Mode).toBe(Const.Mode.Integrity)
		expect(args["Server.CryptoUnavailable"][1]).toBe(rt)
		Runtime.Start(rt)
		-- Start derives the profile again and must keep Integrity enabled.
		expect(rt.Profile.Mode).toBe(Const.Mode.Integrity)
		-- With Mode Off explicitly selected the server has nothing to sign and no
		-- reason to refuse.
		table.clear(calls)
		local off = Runtime.New({
			Realm = "Server",
			Transport = s.Transport,
			Clock = s.Clock,
			Scheduler = s.Scheduler,
			Entropy = s.Entropy,
			Host = s.Host,
			Config = { Profile = { Mode = "Off" } },
		})
		Runtime.Engine(off)
		expect(indexOf(calls, "Server.CryptoUnavailable")).toBe(-1)
		-- A client reports a failed self-test in Hello through Session/Client.
		local cli = new("Client")
		expect(cli.State).toBe("Created")
	end)
end)

describe("Runtime.Preload", function()
	it("registers subscriptions and a handler without initializing the cold engine", function()
		local rt = newLite("Server")
		local record = Fixtures.Record("ColdListeners", COMBAT)
		Runtime.Register(rt, record)
		local event = rt.Members[record.ByPath.Hit]
		Runtime.Connect(rt, event, function() end, true)
		Runtime.Guard(rt, event, function()
			return true
		end)
		local call = rt.Members[record.ByPath.Buy]
		expect(Runtime.Handle(rt, call, 42)).toContain("expected a function, got number")
		local handler = function() end
		expect(Runtime.Handle(rt, call, handler)).toBeNil()
		expect(Runtime.Handle(rt, call, handler)).toContain("a handler is already registered")
		expect(rt._EngineState).toBe("Cold")
		expect(indexOf(calls, "Select.Init")).toBe(-1)
		expect(indexOf(calls, "Dispatch.Connect") > 0).toBe(true)
		expect(indexOf(calls, "Dispatch.Guard") > 0).toBe(true)
		expect(indexOf(calls, "Rpc.Handle")).toBe(-1)
		Runtime.Engine(rt)
		expect(call.Handler).toBe(handler)
	end)

	local function staged()
		local rt = newLite("Server")
		local ticks, waits = 0, 0
		rt.Clock.Cpu = function()
			ticks += 0.003
			return ticks
		end
		rt.Scheduler.Wait = function()
			waits += 1
			expect(rt._EngineState).toBe("Cold")
		end
		return rt, function()
			return waits
		end
	end

	it("prepares hot codecs across checkpoints without initializing the engine or running converters", function()
		local Compile = require(Signet.Schema.Compile)
		local t = require(Signet.Schema.T)
		local converted = 0
		local node = t.Wrap(t.U8, function(value)
			converted += 1
			return value
		end, function(value)
			converted += 1
			return value
		end)
		local hot = Compile.Payload(node, { Direction = "S2C", Path = "Preload.Hot" })
		local cold = Compile.Payload(t.U8, { Direction = "S2C", Path = "Preload.Cold" })
		local record = Fixtures.Record("Preload", {
			{ Path = "Hot", Kind = "ToClient", Hot = true },
			{ Path = "Cold", Kind = "ToClient" },
		})
		record.ByPath.Hot.Payload.S2C = hot
		record.ByPath.Cold.Payload.S2C = cold
		local rt, waits = staged()
		Runtime.Register(rt, record)
		Runtime.Preload(rt, function()
			return true
		end)
		expect(waits() > 0).toBe(true)
		expect(converted).toBe(0)
		expect(rawget(hot, "Encode") ~= nil).toBe(true)
		expect(rawget(hot, "Decode") ~= nil).toBe(true)
		expect(rawget(cold, "Encode")).toBeNil()
		expect(rt._EngineState).toBe("Cold")
		expect(indexOf(calls, "Select.Init")).toBe(-1)
	end)

	it("latches preparation failures so subsequent Start and Fire cannot skip them", function()
		local rt = staged()
		local record = Fixtures.Record("BrokenPreload", { { Path = "Hot", Kind = "ToClient", Hot = true } })
		local attempts = 0
		record.Members[1].Payload.S2C = setmetatable({}, {
			__index = function()
				attempts += 1
				error("preparation failed", 0)
			end,
		})
		Runtime.Register(rt, record)
		expect(function()
			Runtime.Preload(rt, function()
				return true
			end)
		end).toThrow("preparation failed")
		expect(rt._EngineState).toBe("Failed")
		expect(function()
			Runtime.Start(rt)
		end).toThrow("preparation failed")
		expect(function()
			Runtime.Fire(rt, rt.Members[record.Members[1]], nil, 1)
		end).toThrow("preparation failed")
		expect(attempts).toBe(1)
		expect(indexOf(calls, "Select.Init")).toBe(-1)
	end)

	it("checkpoints a server's Hot codecs every 2 ms; a client's wait for its first Ready", function()
		-- Load engine modules first so all Preload calls reach the same checkpoints.
		new("Server")
		local members = {}
		for i = 1, 24 do
			members[i] = { Path = `Hot{i}`, Kind = "ToClient", Hot = true }
		end
		local record = Fixtures.Record("PreloadSlices", members)
		for _, member in record.Members do
			member.Payload.S2C = {}
		end
		local function waitsOf(realm: string, loaded: boolean?): number
			local rt = staged()
			if realm == "Client" then
				rt.Realm = "Client"
			end
			if loaded ~= nil then
				rt.Host.IsLoaded = function()
					return loaded
				end
			end
			local ticks, waits = 0, 0
			rt.Clock.Cpu = function()
				ticks += 0.001
				return ticks
			end
			rt.Scheduler.Wait = function()
				waits += 1
			end
			Runtime.Register(rt, record)
			Runtime.Preload(rt, function()
				return true
			end)
			return waits
		end
		local server = waitsOf("Server", false)
		expect(server > 4).toBe(true)
		expect(waitsOf("Server", true)).toBe(server)
		-- The client waits until Ready to prepare hot codecs.
		local client = waitsOf("Client", false)
		expect(client <= 1).toBe(true)
		expect(waitsOf("Client", nil)).toBe(client)
		expect(waitsOf("Client", true)).toBe(client)
		-- An early client handshake adds one checkpoint just before it begins.
		returns["Client.EarlyHello"] = true
		local early = waitsOf("Client", true)
		expect(early >= client and early <= client + 1).toBe(true)
	end)

	it(
		"an empty server loads on Caps.ServerPreloadSliceEmpty, and on 2 ms from the checkpoint a player is in it",
		function()
			-- Load the engine first so Preload reaches one checkpoint per hot codec.
			new("Server")
			local members = {}
			for i = 1, 60 do
				members[i] = { Path = `Hot{i}`, Kind = "ToClient", Hot = true }
			end
			local record = Fixtures.Record("PreloadEmpty", members)
			for _, member in record.Members do
				member.Payload.S2C = {}
			end
			-- Count clock reads between waits at ms milliseconds per read. From read
			-- joinsAt onwards the server has a player.
			local function gaps(realm: string, ms: number, joinsAt: number?): { number }
				local rt = staged()
				rt.Realm = realm
				local reads, last, out = 0, 0, {}
				rt.Clock.Cpu = function()
					reads += 1
					return reads * ms / 1000
				end
				rt.Scheduler.Wait = function()
					table.insert(out, reads - last)
					last = reads
				end
				rt.Host.GetPlayers = function()
					return if joinsAt ~= nil and reads >= joinsAt then { {} } else {}
				end
				Runtime.Register(rt, record)
				Runtime.Preload(rt, function()
					return true
				end)
				return out
			end
			-- At 0.7 ms per reading, count the read that restarts the slice plus the
			-- checkpoints needed to spend it.
			local function slice(seconds: number): number
				return math.ceil(seconds * 1000 / 0.7) + 1
			end
			local empty, short = slice(Defaults.Caps.ServerPreloadSliceEmpty), slice(0.002)
			local function all(list: { number }, from: number, value: number): boolean
				for i = from, #list do
					if list[i] ~= value then
						return false
					end
				end
				return true
			end
			local alone = gaps("Server", 0.7, nil)
			expect(#alone >= 3 and all(alone, 1, empty)).toBe(true)
			local busy = gaps("Server", 0.7, 0)
			expect(#busy > 3 * #alone and all(busy, 1, short)).toBe(true)
			-- A player joins during the second slice. End it at the next checkpoint and
			-- limit later slices to 2 ms.
			local joined = gaps("Server", 0.7, empty + 8)
			expect(joined[1]).toBe(empty)
			expect(joined[2] > short and joined[2] < empty).toBe(true)
			expect(#joined > 4 and all(joined, 3, short)).toBe(true)
			-- The player list must have no effect on a client's slice.
			returns["Client.EarlyHello"] = true
			expect(#gaps("Client", 4, nil) > 0).toBe(true)
			expect(gaps("Client", 4, nil)).toEqual(gaps("Client", 4, 0))
		end
	)

	it("begins a client's handshake inside Preload once, and the engine skips what it ran", function()
		-- Load the engine so Preload visits only the hot codecs.
		new("Server")
		table.clear(calls)
		local rt = staged()
		rt.Realm = "Client"
		returns["Client.EarlyHello"] = true
		local events: { string } = {}
		local prestepped = 0
		returns["Client.Prestep"] = function()
			prestepped += 1
			-- Run an X25519 slice on each of the first two Heartbeats, then finish the
			-- job.
			local stepped = prestepped <= 2
			table.insert(events, if stepped then "x25519" else "idle")
			return stepped
		end
		rt.Scheduler.Wait = function()
			table.insert(events, "wait")
		end
		local members = {}
		for i = 1, 6 do
			members[i] = { Path = `Hot{i}`, Kind = "ToClient", Hot = true }
		end
		local record = Fixtures.Record("EarlyHandshake", members)
		for _, member in record.Members do
			member.Payload.S2C = setmetatable({}, {
				__index = function(_, key)
					if key == "Private" then
						table.insert(events, "codec")
					end
					return nil
				end,
			})
		end
		Runtime.Register(rt, record)
		Runtime.Preload(rt, function()
			return true
		end)
		-- A Heartbeat spent on an X25519 slice must wait before preparing any codec.
		for i, event in events do
			if event == "x25519" then
				expect(`{i}: {events[i + 1]}`).toBe(`{i}: wait`)
			end
		end
		local codecs = 0
		for _, event in events do
			if event == "codec" then
				codecs += 1
			end
		end
		expect(codecs).toBe(0)
		local function order(list: { string }): { string }
			local out = {}
			for _, name in calls do
				if table.find(list, name) then
					table.insert(out, name)
				end
			end
			return out
		end
		local handshake = { "Select.Init", "Client.Init", "GroupKey.Init", "Client.Begin" }
		expect(order(handshake)).toEqual(handshake)
		expect(prestepped > 2).toBe(true)
		expect(rt._EngineState).toBe("Cold")
		table.clear(calls)
		Runtime.Engine(rt)
		expect(order(handshake)).toEqual({})
		expect(indexOf(calls, "PlayerState.Init") > 0).toBe(true)
		expect(indexOf(calls, "Violations.Init") > 0).toBe(true)
		expect(indexOf(calls, "Gate.Init")).toBe(-1)
		expect(indexOf(calls, "Backlog.Init")).toBe(-1)
		table.clear(calls)
		Runtime.Preload(rt, function()
			return true
		end)
		expect(order(handshake)).toEqual({})
		-- Preload must skip the early handshake on servers, in edit mode and on clients
		-- that need to split key generation across frames.
		for _, options in
			{ { Realm = "Server" }, { Realm = "Client", EditMode = true }, { Realm = "Client", Slow = true } }
		do
			table.clear(calls)
			returns["Client.EarlyHello"] = not options.Slow
			local other = staged()
			other.Realm = options.Realm
			other.EditMode = options.EditMode == true
			Runtime.Preload(other, function()
				return true
			end)
			expect(order(handshake)).toEqual({})
			expect(indexOf(calls, "Client.Prestep")).toBe(-1)
		end
		expect(args["Client.EarlyHello"][1].Realm).toBe("Client")
	end)

	it("refuses Client.KeyExchange once a Preload began the handshake", function()
		local rt = staged()
		rt.Realm = "Client"
		returns["Client.EarlyHello"] = true
		expect(Runtime.Configure(rt, { Client = { KeyExchange = "ServerRandom" } })).toBeNil()
		Runtime.Preload(rt, function()
			return true
		end)
		expect(rt.State).toBe("Created")
		expect(Runtime.Configure(rt, { Client = { KeyExchange = "X25519" } })).toContain(
			"Client.KeyExchange must be set before the client starts"
		)
	end)

	for _, action in { "stop", "engine" } do
		it(`stops preloading after a checkpoint observes {action}`, function()
			local rt = staged()
			local waits = 0
			rt.Scheduler.Wait = function()
				waits += 1
				if action == "stop" then
					Runtime.Stop(rt)
				else
					Runtime.Engine(rt)
				end
			end
			Runtime.Preload(rt, function()
				return rt.State ~= "Stopped"
			end)
			expect(waits).toBe(1)
			expect(rt._EngineState).toBe(if action == "engine" then "Ready" else "Cold")
		end)
	end
end)

describe("Runtime.Start / Stop", function()
	it("connects in order on a server and is idempotent", function()
		local rt = new("Server")
		table.clear(calls)
		Runtime.Start(rt)
		expect(calls).toEqual({ "Gate.Connect", "Flush.Start", "Lifecycle.Start", "Server.StartAll" })
		Runtime.Start(rt)
		expect(#calls).toBe(4)
		expect(rt.State).toBe("Started")
	end)

	it("starts the client handshake first on a client", function()
		local rt = new("Client")
		table.clear(calls)
		Runtime.Start(rt)
		expect(calls).toEqual({ "Client.Start", "Flush.Start", "Lifecycle.Start" })
	end)

	it("connects nothing in edit mode", function()
		local s = seams()
		s.Host.IsRunning = false
		local rt = Runtime.New({
			Realm = "Server",
			Transport = s.Transport,
			Clock = s.Clock,
			Scheduler = s.Scheduler,
			Entropy = s.Entropy,
			Host = s.Host,
		})
		Runtime.Engine(rt)
		table.clear(calls)
		Runtime.Start(rt)
		expect(#calls).toBe(0)
		expect(rt.State).toBe("Started")
	end)

	it("releases everything, fires Stopped once, and never restarts", function()
		local rt, s = new("Server")
		Runtime.Start(rt)
		local stopped = 0
		rt.Signals.Stopped:Connect(function()
			stopped += 1
		end)
		local violationConnection = rt.Signals.Violation:Connect(function() end)
		table.clear(calls)
		Runtime.Stop(rt)
		expect(rt.State).toBe("Stopped")
		-- Flush queued work first and REHELLO records second.
		expect(calls).toEqual({ "Flush.Now", "Flush.Now", "Lifecycle.Stop", "Flush.Stop" })
		expect(s.Released()).toBe(1)
		expect(stopped).toBe(1)
		expect(violationConnection.Connected).toBe(false)
		Runtime.Stop(rt)
		expect(s.Released()).toBe(1)
		expect(function()
			Runtime.Start(rt)
		end).toThrow("cannot be started again")
	end)
end)

describe("port on a stopped runtime", function()
	it("returns the stopped-runtime text instead of acting", function()
		local rt = new("Server")
		local ds = Runtime.Register(rt, Fixtures.Record("PortStop", COMBAT))
		local ms = Fixtures.MemberState(ds, "Snap")
		Runtime.Stop(rt)
		table.clear(calls)
		local expected = "Signet: PortStop.Snap.Fire: this face belongs to a stopped runtime (Net.Stop or sim.Destroy); "
			.. "index the bundle again (require(...).Server)"
		expect(Runtime.Fire(rt, ms, {}, 1)).toBe(expected)
		expect(Runtime.FireAll(rt, ms, 1)).toMatch("Snap.FireAll: this face belongs to a stopped runtime")
		expect(Runtime.FireList(rt, ms, {}, 1)).toMatch("FireList")
		expect(Runtime.FireExcept(rt, ms, {}, 1)).toMatch("FireExcept")
		expect(Runtime.FireFilter(rt, ms, function()
			return true
		end, 1)).toMatch("FireFilter")
		expect(Runtime.FireGroup(rt, ms, {}, 1)).toMatch("FireGroup")
		local connection, err = Runtime.Connect(rt, ms, function() end, true)
		expect(connection.Connected).toBe(false)
		expect(err).toMatch("Snap.Once: this face belongs")
		local guard, gerr = Runtime.Guard(rt, ms, function() end)
		expect(guard.Connected).toBe(false)
		expect(gerr).toMatch("Guard")
		local iter, ierr = Runtime.Iter(rt, ms)
		expect(iter()).toBeNil()
		expect(ierr).toMatch("Iter")
		expect(Runtime.Wait(rt, ms)).toMatch("Wait")
		local status, message = Runtime.Invoke(rt, ms, nil, nil)
		expect(status).toBe(Const.InvokeResult.Programming)
		expect(message).toMatch("Invoke: this face belongs")
		expect(Runtime.Handle(rt, ms, function() end)).toMatch("Handle")
		expect(Runtime.IsReady(rt, {})).toBe(false)
		expect(Runtime.Pending(rt)).toBe(false)
		expect(#calls).toBe(0)
	end)

	it("names the Client face on a client runtime", function()
		local rt = new("Client")
		local ds = Runtime.Register(rt, Fixtures.Record("PortStopC", COMBAT))
		Runtime.Stop(rt)
		expect(Runtime.Fire(rt, Fixtures.MemberState(ds, "Hit"), nil, 1)).toMatch("require%(%.%.%.%)%.Client%)$")
	end)
end)

describe("port delegation", function()
	it("passes payload varargs straight through and returns the owner's error text", function()
		local rt = new("Server")
		local ds = Runtime.Register(rt, Fixtures.Record("Deleg", COMBAT))
		local ms = Fixtures.MemberState(ds, "Snap")
		returns["Fanout.Fire"] = "Signet: Deleg.Snap.Fire: bad"
		local player = {}
		expect(Runtime.Fire(rt, ms, player, 1, nil, 3)).toBe("Signet: Deleg.Snap.Fire: bad")
		local a = args["Fanout.Fire"]
		expect(a.n).toBe(6)
		expect(a[1]).toBe(rt)
		expect(a[2]).toBe(ms)
		expect(a[3]).toBe(player)
		expect(a[4]).toBe(1)
		expect(a[5]).toBeNil()
		expect(a[6]).toBe(3)
		returns["Dispatch.Wait"] = function()
			return "p", "x"
		end
		local err, p, x = Runtime.Wait(rt, ms)
		expect(err).toBeNil()
		expect(p).toBe("p")
		expect(x).toBe("x")
	end)

	it("runs the watchdog every 256th Fire of a started runtime", function()
		local rt = new("Server")
		local ds = Runtime.Register(rt, Fixtures.Record("Dog", COMBAT))
		local ms = Fixtures.MemberState(ds, "Snap")
		Runtime.Start(rt)
		local function watchdogs()
			local n = 0
			for _, name in calls do
				if name == "Lifecycle.Watchdog" then
					n += 1
				end
			end
			return n
		end
		for _ = 1, 255 do
			Runtime.Fire(rt, ms, nil)
		end
		expect(watchdogs()).toBe(0)
		Runtime.Fire(rt, ms, nil)
		expect(watchdogs()).toBe(1)
		for _ = 1, 256 do
			Runtime.FireAll(rt, ms)
		end
		expect(watchdogs()).toBe(2)
	end)

	it("refuses Invoke in edit mode and says why", function()
		local s = seams()
		s.Host.IsRunning = false
		local rt = Runtime.New({
			Realm = "Client",
			Transport = s.Transport,
			Clock = s.Clock,
			Scheduler = s.Scheduler,
			Entropy = s.Entropy,
			Host = s.Host,
		})
		local ds = Runtime.Register(rt, Fixtures.Record("Shop", { { Path = "Buy", Kind = "Call" } }))
		local status, message = Runtime.Invoke(rt, Fixtures.MemberState(ds, "Buy"), nil, nil)
		expect(status).toBe(Const.InvokeResult.Programming)
		expect(message).toBe("Signet: Shop.Buy.Invoke: faces are inert in edit mode; mock it with SignetTest.Mock")
	end)

	it("validates SetBudget before budget math sees the value", function()
		local rt = new("Server")
		local player = {}
		for _, case in { { 0 / 0, "nan" }, { math.huge, "inf" }, { -math.huge, "-inf" }, { 0, "0" }, { -5, "-5" } } do
			local value, shown = case[1], case[2]
			expect(Runtime.SetBudget(rt, player, value)).toBe(
				`Signet: Net.Server.SetBudget: bytesPerSecond must be a finite number > 0, got {shown}`
			)
		end
		expect(Runtime.SetBudget(rt, player, "fast" :: any)).toMatch("got string$")
		expect(args["Budget.SetBudget"]).toBeNil()
		args["Flush.MarkDirty"] = nil
		expect(Runtime.SetBudget(rt, player, 4096)).toBeNil()
		expect(args["Budget.SetBudget"][3]).toBe(4096)
		expect(args["Flush.MarkDirty"][1]).toBe(rt)
	end)

	it("applies the lazy decay before StatsFor and reports readiness from Shapes fields", function()
		local rt = new("Server")
		local player = {}
		table.clear(calls)
		Runtime.StatsFor(rt, player)
		expect(calls).toEqual({ "Violations.Score", "Stats.PlayerSnapshot" })
		expect(Runtime.IsReady(rt, player)).toBe(false)
		rt.Sessions[player] = { ReadyFired = true }
		expect(Runtime.IsReady(rt, player)).toBe(true)
		expect(Runtime.Session(rt, player)).toBe(rt.Sessions[player])
		local cli = new("Client")
		cli.Client = { State = "Keyed" }
		expect(Runtime.IsReady(cli)).toBe(false)
		cli.Client.State = "Ready"
		expect(Runtime.IsReady(cli)).toBe(true)
	end)
end)

describe("Runtime.Register / Member", function()
	it("creates the define and member states once, with stats and value registration", function()
		local rt = new("Server")
		local record = Fixtures.Record("Reg", COMBAT)
		local ds = Runtime.Register(rt, record)
		expect(Runtime.Register(rt, record)).toBe(ds)
		expect(rt.Defines[record]).toBe(ds)
		expect(rt.DefinesByName.Reg).toBe(ds)
		expect(#rt.DefineList).toBe(1)
		expect(#ds.Members).toBe(4)
		for i, ms in ds.Members do
			expect(ms.Record).toBe(record.Members[i])
			expect(ms.Define).toBe(ds)
			expect(ms.Runtime).toBe(rt)
			expect(rt.Members[ms.Record]).toBe(ms)
			expect(ms.Stats).never.toBeNil()
			expect(ms.Listeners).toEqual({})
		end
		local registered = 0
		for _, name in calls do
			if name == "Values.Register" then
				registered += 1
			end
		end
		expect(registered).toBe(1)
		-- The define fits the hot pool, so even the call gets one-byte ids on the
		-- server.
		expect(Fixtures.MemberState(ds, "Snap").GlobalS2C).toBe(1)
		expect(Fixtures.MemberState(ds, "Buy").GlobalC2S).toBe(1)
		expect(Registry.IdMap(rt, "C2S")[1]).toBe(Fixtures.MemberState(ds, "Buy"))
	end)

	it("Member registers the define on demand", function()
		local rt = new("Server")
		local record = Fixtures.Record("OnDemand", COMBAT)
		local ms = Runtime.Member(rt, record.ByPath.Hit)
		expect(ms.Record).toBe(record.ByPath.Hit)
		expect(Runtime.Member(rt, record.ByPath.Hit)).toBe(ms)
	end)

	it("hot reload: a newer record replaces the old one, keeps ids and member state by path", function()
		local rt = new("Server")
		local old = Fixtures.Record("Hot", COMBAT)
		local ds = Runtime.Register(rt, old)
		local hit = Fixtures.MemberState(ds, "Hit")
		hit.Handler = "kept"
		local newer = Fixtures.Record("Hot", COMBAT)
		expect(Runtime.Register(rt, newer)).toBe(ds)
		expect(ds.Record).toBe(newer)
		expect(rt.Defines[old]).toBeNil()
		expect(rt.Defines[newer]).toBe(ds)
		local hitAfter = Fixtures.MemberState(ds, "Hit")
		expect(hitAfter).toBe(hit)
		expect(hitAfter.Record).toBe(newer.ByPath.Hit)
		expect(hitAfter.GlobalC2S).toBe(2)
		expect(rt.Members[old.ByPath.Hit]).toBeNil()
		-- A retained Value follows the new record. Values.Rebind also needs the record
		-- it replaces.
		local score = Fixtures.MemberState(ds, "Score")
		expect(args["Values.Rebind"][2]).toBe(score)
		expect(args["Values.Rebind"][3]).toBe(old.ByPath.Score)
		expect(score.Record).toBe(newer.ByPath.Score)
		expect(Runtime.Register(rt, old)).toBe(ds)
		expect(ds.Record).toBe(newer)
	end)

	it(
		"hot reload: a member removed, of another kind or of other types gives up its queued events and calls",
		function()
			local rt = new("Server")
			Runtime.Engine(rt)
			local ds = Runtime.Register(rt, Fixtures.Record("HotDrop", COMBAT))
			local hit, snap, buy =
				Fixtures.MemberState(ds, "Hit"), Fixtures.MemberState(ds, "Snap"), Fixtures.MemberState(ds, "Buy")
			local dropped, refused = {}, {}
			returns["Dispatch.DropMember"] = function(_rt, ms)
				table.insert(dropped, ms)
			end
			returns["Rpc.DropMember"] = function(_rt, ms)
				table.insert(refused, ms)
			end
			local other = Fixtures.Record("HotDrop", COMBAT)
			other.ByPath.Snap.Hash0 += 1
			Runtime.Register(rt, other)
			expect(#dropped).toBe(1)
			expect(dropped[1]).toBe(snap)
			table.clear(dropped)
			local same = Fixtures.Record("HotDrop", COMBAT)
			same.ByPath.Snap.Hash0 += 1
			Runtime.Register(rt, same)
			expect(#dropped).toBe(0)
			Runtime.Register(
				rt,
				Fixtures.Record("HotDrop", {
					{ Path = "Hit", Kind = "ToClient" },
					{ Path = "Snap", Kind = "ToClient", Hot = true },
					{ Path = "Score", Kind = "Value" },
				})
			)
			-- Snap returns to its original shape, so the intermediate version must be
			-- dropped too.
			expect(#dropped).toBe(3)
			expect(refused).toEqual({ snap, table.unpack(dropped) })
			for _, ms in { hit, snap, buy } do
				expect(table.find(dropped, ms) ~= nil).toBe(true)
			end
			expect(Fixtures.MemberState(ds, "Snap")).toBe(snap)
		end
	)

	it("sends DEFINES to Est sessions that may see a define registered after Start", function()
		local rt = new("Server")
		Runtime.Start(rt)
		local est, waiting, outsider = {}, {}, {}
		rt.Sessions[est] = { State = "Est", Player = est }
		rt.Sessions[waiting] = { State = "Await", Player = waiting }
		rt.Sessions[outsider] = { State = "Est", Player = outsider }
		Registry.Grant(rt, est, "Late")
		local sent = {}
		returns["Server.SendDefines"] = function(_rt, session, list)
			table.insert(sent, { session.Player, list[1] })
		end
		local ds = Runtime.Register(rt, Fixtures.Record("Late", COMBAT, { Audience = "Granted" }))
		expect(#sent).toBe(1)
		expect(sent[1][1]).toBe(est)
		expect(sent[1][2]).toBe(ds)
	end)

	it("client: matches a define registered after the manifest, then queues its ACK and releases holds", function()
		-- Select is mocked, so supply the plain kernels the client needs for keyed
		-- tags.
		local kernels = {
			Ratio = 3,
			ChaCha = require(Signet.Security.ChaChaLazy),
			Blake2s = require(Signet.Security.Blake2sLazy),
		}
		returns["Select.Init"] = function(rt)
			rt.Crypto = kernels
		end
		local rt = new("Client")
		rt.Profile = { Byte = 1 + 16, Mode = Const.Mode.Integrity, TagBytes = 4, SaltIds = true, Blake3 = false }
		local record = Fixtures.Record("Later", COMBAT)
		local kManifest = buffer.create(32)
		local tag0, tag1 = KeySchedule.DefineTag(kernels, kManifest, record.Hash0, record.Hash1)
		Registry.MatchManifest(rt, {
			{
				NameTag = KeySchedule.NameTag(kernels, kManifest, record.NameHash0, record.NameHash1),
				Tag0 = tag0,
				Tag1 = tag1,
				C2SHotBase = 0,
				C2SColdBase = 200,
				S2CHotBase = 5,
				S2CColdBase = 300,
			},
		}, kManifest, 1)
		table.clear(calls)
		local ds = Runtime.Register(rt, record)
		expect(ds.Slot).toBe(1)
		expect(Fixtures.MemberState(ds, "Hit").GlobalC2S).toBe(201)
		expect(Fixtures.MemberState(ds, "Snap").GlobalS2C).toBe(5)
		expect(indexOf(calls, "Client.QueueAck")).toBeGreaterThan(0)
		expect(indexOf(calls, "Hold.ClientRelease")).toBeGreaterThan(indexOf(calls, "Client.QueueAck"))
		-- A define absent from the manifest must stay unmatched and send nothing.
		table.clear(calls)
		Runtime.Register(rt, Fixtures.Record("Unknown", COMBAT))
		expect(indexOf(calls, "Client.QueueAck")).toBe(-1)
	end)
end)

describe("Runtime.Configure", function()
	it("applies a profile before the first Hello and refuses it afterwards; live keys always apply", function()
		local rt = new("Server")
		expect(Runtime.Configure(rt, { Profile = { Mode = "Integrity" } })).toBeNil()
		expect(rt.Profile.Mode).toBe(Const.Mode.Integrity)
		rt.Sessions[{}] = { State = "Keyx", Generation = 0 }
		expect(Runtime.Configure(rt, { Profile = { Mode = "Off" } })).toBe(
			"Signet: profile and limits are fixed once the first player handshakes; put them in "
				.. "ServerScriptService.SignetConfig"
		)
		expect(Runtime.Configure(rt, { Server = { Limits = { RelFps = 30 } } })).toMatch("fixed once")
		expect(Runtime.Configure(rt, { Server = { Policy = "Kick", OutboundBytesPerSecond = 9000 } })).toBeNil()
		expect(rt.Config.Server.Policy).toBe("Kick")
		expect(rt.Profile.Mode).toBe(Const.Mode.Integrity)
		-- Removing the session must leave the profile frozen.
		table.clear(rt.Sessions)
		expect(Runtime.Configure(rt, { Profile = { Mode = "Off" } })).toMatch("fixed once")
	end)

	it("marks the flush dirty on a server with an engine: the next flush visits every session", function()
		local rt = new("Server")
		expect(Runtime.Configure(rt, { Server = { OutboundBytesPerSecond = 9000 } })).toBeNil()
		-- The Flush.Init stub leaves no scheduler state or session to mark.
		expect(args["Flush.MarkDirty"]).toBeNil()
		rt.Sched = {}
		expect(Runtime.Configure(rt, { Server = { OutboundBurst = 32768 } })).toBeNil()
		-- A live change to OutboundBytesPerSecond or OutboundBurst needs a flush to
		-- refresh rates.
		expect(args["Flush.MarkDirty"][1]).toBe(rt)
		rt.Sched = nil
	end)

	it("a started server switched to Mode Off warns like Start (Lifecycle.WarnOffLive), before the freeze", function()
		local rt = new("Server")
		expect(Runtime.Configure(rt, { Profile = { Mode = "Off" } })).toBeNil()
		expect(indexOf(calls, "Lifecycle.WarnOffLive")).toBe(-1)
		expect(Runtime.Configure(rt, { Profile = { Mode = "Integrity" } })).toBeNil()
		Runtime.Start(rt)
		table.clear(calls)
		expect(Runtime.Configure(rt, { Profile = { Mode = "Off" } })).toBeNil()
		expect(rt.Profile.Mode).toBe(Const.Mode.Off)
		expect(calls).toEqual({ "Lifecycle.WarnOffLive" })
		expect(args["Lifecycle.WarnOffLive"][1]).toBe(rt)
		-- The first Hello fixes the profile. A refused change must leave it untouched
		-- and log nothing.
		rt.Sessions[{}] = { State = "Keyx", Generation = 0 }
		table.clear(calls)
		expect(Runtime.Configure(rt, { Server = { Policy = "Kick" } })).toBeNil()
		expect(indexOf(calls, "Lifecycle.WarnOffLive")).toBe(-1)
	end)

	it("refuses Mode Off on a published server at Configure and at Start unless Profile.AllowOffLive", function()
		local live = { IsStudio = false, IsRunning = true, IsLive = true }
		local rt = new("Server", { Host = live })
		local refused = Runtime.Configure(rt, { Profile = { Mode = "Off" } })
		expect(refused).toMatch('profile Mode "Off" refuses to start on a published server')
		expect(refused).toMatch("Profile.AllowOffLive = true")
		expect(rt.Config.Profile.Mode).toBe("Integrity")
		local started = new("Server", { Host = live, Config = { Profile = { Mode = "Off" } } })
		expect(function()
			Runtime.Start(started)
		end).toThrow("refuses to start on a published server")
		expect(started.State).toBe("Created")
		expect(indexOf(calls, "Gate.Connect")).toBe(-1)
		expect(Runtime.Configure(rt, { Profile = { Mode = "Off", AllowOffLive = true } })).toBeNil()
		Runtime.Start(rt)
		expect(rt.Profile.Mode).toBe(Const.Mode.Off)
		-- Studio and unpublished places are exempt from this refusal.
		local studio = new("Server")
		expect(Runtime.Configure(studio, { Profile = { Mode = "Off" } })).toBeNil()
	end)

	it(
		"starts the competitor bench's Off entry on a published server, warning; its Integrity entry is unchanged",
		function()
			local live = { IsStudio = false, IsRunning = true, IsLive = true }
			local off = new("Server", { Host = live, Config = { Profile = { Mode = "Off", AllowOffLive = true } } })
			table.clear(calls)
			Runtime.Start(off)
			expect(off.State).toBe("Started")
			expect(off.Profile.Mode).toBe(Const.Mode.Off)
			expect(calls).toContain("Lifecycle.Start")
			for _, config in { { Profile = { Mode = "Integrity", AllowOffLive = nil } }, {} } do
				local rt = new("Server", { Host = live, Config = config })
				Runtime.Start(rt)
				expect(rt.State).toBe("Started")
				expect(rt.Profile.Mode).toBe(Const.Mode.Integrity)
				expect(rt.Config.Profile.AllowOffLive).toBe(false)
				expect(Runtime.Configure(rt, { Profile = { Mode = "Off" } })).toMatch(
					"refuses to start on a published server"
				)
			end
		end
	)

	it(
		"refuses a RateLimit.PerSecond above the configured global events rate at Start, a later define and Configure",
		function()
			local function rapid(name: string, perSecond: number)
				return Fixtures.Record(name, {
					{ Path = "Hit", Kind = "ToServer", RateLimit = { PerSecond = perSecond, Burst = 1 } },
					{ Path = "Snap", Kind = "ToClient" },
				})
			end
			-- Net.Define can run before server configuration is known. Allow
			-- registration above the default 600 events per second.
			local rt = new("Server")
			Runtime.Register(rt, rapid("Rapid", 2000))
			-- Game scripts can configure the server before Boot starts it.
			expect(Runtime.Configure(rt, { Server = { Policy = "Report" } })).toBeNil()
			expect(Runtime.Configure(rt, { Debug = { SizeTable = true } })).toBeNil()
			expect(Runtime.Configure(rt, { Server = { Limits = { EventsPerSecond = 1000 } } })).toBeNil()
			expect(function()
				Runtime.Start(rt)
			end).toThrow("Rapid.Hit: RateLimit.PerSecond is 2000, above Server.Limits.EventsPerSecond (1000")
			expect(Runtime.Configure(rt, { Server = { Limits = { EventsPerSecond = 600 } } })).toBeNil()
			expect(function()
				Runtime.Start(rt)
			end).toThrow("Rapid.Hit: RateLimit.PerSecond is 2000, above Server.Limits.EventsPerSecond")
			expect(rt.State).toBe("Created")
			expect(indexOf(calls, "Gate.Connect")).toBe(-1)
			-- Api.Start applies SignetConfig before Runtime.Start. A rate equal to the
			-- configured global limit must pass.
			expect(Runtime.Configure(rt, { Server = { Limits = { EventsPerSecond = 2000 } } })).toBeNil()
			Runtime.Start(rt)
			expect(rt.State).toBe("Started")
			-- Refuse the entire change if the new global rate falls below a registered
			-- member's rate.
			local refused = Runtime.Configure(rt, { Server = { Limits = { EventsPerSecond = 1999 } } })
			expect(refused).toContain(
				"Rapid.Hit: RateLimit.PerSecond is 2000, above Server.Limits.EventsPerSecond (1999"
			)
			expect(refused).toContain("raise Server.Limits.EventsPerSecond in ServerScriptService.SignetConfig")
			expect(rt.Config.Server.Limits.EventsPerSecond).toBe(2000)
			expect(function()
				Runtime.Register(rt, rapid("Later", 2001))
			end).toThrow("Later.Hit: RateLimit.PerSecond is 2001")
			expect(rt.DefinesByName.Later).toBeNil()
			local equal = rapid("Equal", 2000)
			local ds = Runtime.Register(rt, equal)
			expect(rt.DefinesByName.Equal).toBe(ds)
			expect(function()
				Runtime.Register(rt, rapid("Equal", 4000))
			end).toThrow("Equal.Hit: RateLimit.PerSecond is 4000")
			expect(ds.Record).toBe(equal)
			-- A preset supplies a default. A lower global rate still limits that
			-- member.
			local lowered = new("Server", { Config = { Server = { Limits = { EventsPerSecond = 20 } } } })
			Runtime.Register(
				lowered,
				Fixtures.Record("Presets", {
					{
						Path = "Hit",
						Kind = "ToServer",
						RateLimit = { PerSecond = 60, Burst = 120 },
						RatePreset = "Default",
					},
				})
			)
			Runtime.Start(lowered)
			expect(lowered.State).toBe("Started")
			-- Only the server knows the configuration and enforces the limit for both
			-- realms.
			local client = new("Client")
			Runtime.Register(client, rapid("ClientRapid", 65535))
			Runtime.Start(client)
			expect(client.State).toBe("Started")
			-- LocalScripts can require defines after Boot calls Net._Start, so check
			-- late registration too.
			local late = Runtime.Register(client, rapid("ClientLate", 65535))
			expect(client.DefinesByName.ClientLate).toBe(late)
		end
	)

	it("returns Options' message for an invalid config", function()
		local rt = new("Server")
		expect(Runtime.Configure(rt, { Profile = { TagBytes = 3 } })).toMatch("^Signet: Config.Profile.TagBytes")
		expect(Runtime.Configure(rt, { Profile = { Mode = "Full" } })).toMatch("^Signet: Config.Profile.Mode expected")
		expect(Runtime.Configure(rt, 5 :: any)).toMatch("expects a Config table")
	end)

	it("client: only Debug, and Client.KeyExchange before Start", function()
		local rt = new("Client")
		expect(Runtime.Configure(rt, { Profile = { Mode = "Off" } })).toMatch("Profile is server%-authoritative")
		expect(Runtime.Configure(rt, { Server = { Policy = "Kick" } })).toMatch("Server is server%-authoritative")
		expect(Runtime.Configure(rt, { Client = { KeyExchange = "ServerRandom" } })).toBeNil()
		expect(rt.Config.Client.KeyExchange).toBe("ServerRandom")
		Runtime.Start(rt)
		expect(Runtime.Configure(rt, { Client = { KeyExchange = "X25519" } })).toMatch("before the client starts")
		expect(Runtime.Configure(rt, { Debug = { ProfileDetail = true } })).toBeNil()
		expect(rt.Config.Debug.ProfileDetail).toBe(true)
	end)
end)

describe("grants", function()
	it("Grant sends DEFINES only for a registered, newly visible define and an Est session", function()
		local rt = new("Server")
		local player = {}
		Runtime.Register(rt, Fixtures.Record("Admin", COMBAT, { Audience = "Granted" }))
		Runtime.Register(rt, Fixtures.Record("Public", COMBAT))
		Runtime.Grant(rt, player, "Admin")
		expect(args["Server.SendDefines"]).toBeNil()
		local session = { State = "Est", Player = player }
		rt.Sessions[player] = session
		Runtime.Grant(rt, player, "Public")
		Runtime.Grant(rt, player, "Admin")
		expect(args["Server.SendDefines"]).toBeNil()
		Runtime.Grant(rt, {}, "Ghost")
		local other = {}
		rt.Sessions[other] = { State = "Est", Player = other }
		Runtime.Grant(rt, other, "Admin")
		expect(args["Server.SendDefines"][2]).toBe(rt.Sessions[other])
		expect(args["Server.SendDefines"][3][1]).toBe(rt.DefinesByName.Admin)
	end)

	it("Revoke tells Session/Server only when the define was visible through a grant", function()
		local rt = new("Server")
		local player = {}
		local ds = Runtime.Register(rt, Fixtures.Record("Admin", COMBAT, { Audience = "Granted" }))
		rt.Sessions[player] = { State = "Est", Player = player }
		Runtime.Revoke(rt, player, "Admin")
		expect(args["Server.Revoke"]).toBeNil()
		Runtime.Grant(rt, player, "Admin")
		Runtime.Revoke(rt, player, "Admin")
		expect(args["Server.Revoke"][3]).toBe(ds)
	end)
end)

describe("Net.Server.MarkDecoy", function()
	local function member(ds, path)
		return Fixtures.MemberState(ds, path)
	end

	it("marks a registered member at once (idempotent) and refuses its receive verbs", function()
		local rt = new("Server")
		local ds = Runtime.Register(rt, Fixtures.Record("Bait", COMBAT))
		local twin = Runtime.Register(rt, Fixtures.Record("Twin", COMBAT))
		expect(Runtime.MarkDecoy(rt, "Bait.Hit")).toBeNil()
		expect(Runtime.MarkDecoy(rt, "Bait.Hit")).toBeNil()
		expect(Runtime.MarkDecoy(rt, "Bait.Buy")).toBeNil()
		expect(member(ds, "Hit").Decoy).toBe(true)
		expect(member(ds, "Buy").Decoy).toBe(true)
		expect(member(twin, "Hit").Decoy).toBe(false)
		expect(member(ds, "Snap").Decoy).toBe(false)
		local hit = member(ds, "Hit")
		local text = "Signet: Bait.Hit.On: Bait.Hit is a decoy (Net.Server.MarkDecoy); the game never receives it, "
			.. "so nothing may listen to or handle it"
		local connection, problem = Runtime.Connect(rt, hit, function() end, false)
		expect(problem).toBe(text)
		expect(connection.Connected).toBe(false)
		local _, onceProblem = Runtime.Connect(rt, hit, function() end, true)
		expect(onceProblem).toContain("Bait.Hit.Once: Bait.Hit is a decoy")
		expect(Runtime.Wait(rt, hit)).toContain("Bait.Hit.Wait: Bait.Hit is a decoy")
		local _, guardProblem = Runtime.Guard(rt, hit, function()
			return true
		end)
		expect(guardProblem).toContain("Bait.Hit.Guard: Bait.Hit is a decoy")
		local iterator, iterProblem = Runtime.Iter(rt, hit, nil)
		expect(iterProblem).toContain("Bait.Hit.Iter: Bait.Hit is a decoy")
		expect(iterator()).toBeNil()
		expect(Runtime.Handle(rt, member(ds, "Buy"), function() end)).toContain("Bait.Buy.Handle: Bait.Buy is a decoy")
		expect(member(ds, "Buy").Handler).toBeNil()
		for _, name in { "Dispatch.Connect", "Dispatch.Wait", "Dispatch.Guard", "Dispatch.Iter", "Rpc.Handle" } do
			expect(indexOf(calls, name)).toBe(-1)
		end
		expect(select(2, Runtime.Connect(rt, member(twin, "Hit"), function() end, false))).toBeNil()
		expect(Runtime.Handle(rt, member(twin, "Buy"), function() end)).toBeNil()
	end)

	it("keeps a mark made before registration and applies it at Register (and across a hot reload)", function()
		local rt = new("Server")
		expect(Runtime.MarkDecoy(rt, "Later.Hit")).toBeNil()
		local ds = Runtime.Register(rt, Fixtures.Record("Later", COMBAT))
		expect(member(ds, "Hit").Decoy).toBe(true)
		expect(member(ds, "Buy").Decoy).toBe(false)
		Runtime.Register(rt, Fixtures.Record("Later", COMBAT))
		expect(member(ds, "Hit").Decoy).toBe(true)
		-- Marks belong to one runtime. A second server must start without them.
		local other = new("Server")
		expect(member(Runtime.Register(other, Fixtures.Record("Later", COMBAT)), "Hit").Decoy).toBe(false)
	end)

	it("returns the developer errors for members that cannot be decoys", function()
		local rt = new("Server")
		local ds = Runtime.Register(rt, Fixtures.Record("Shop", COMBAT))
		Runtime.Register(rt, Fixtures.Record("Admin", COMBAT, { Audience = "Granted" }))
		local head = 'Signet: Net.Server.MarkDecoy("Shop.Snap"): '
		expect(Runtime.MarkDecoy(rt, "Shop.Snap")).toBe(
			head
				.. "it is a ToClient, which a client cannot send, so it baits no one (mark a ToServer, Duplex or Call member)"
		)
		expect(Runtime.MarkDecoy(rt, "Shop.Score")).toContain("it is a Value, which a client cannot send")
		expect(Runtime.MarkDecoy(rt, "Admin.Hit")).toBe(
			'Signet: Net.Server.MarkDecoy("Admin.Hit"): Admin has Audience "Granted": clients that were not granted '
				.. "it never see it, so it baits no one"
		)
		expect(Runtime.MarkDecoy(rt, "Shop.Hti")).toBe(
			'Signet: Net.Server.MarkDecoy("Shop.Hti"): Shop has no member ' .. "'Hti' (did you mean 'Hit'?)"
		)
		expect(Runtime.MarkDecoy(rt, "Shop")).toContain("path must be a member's full name")
		member(ds, "Hit").Listeners = { { Connected = true } }
		expect(Runtime.MarkDecoy(rt, "Shop.Hit")).toContain("already has a listener, guard or handler")
		member(ds, "Buy").Handler = function() end
		expect(Runtime.MarkDecoy(rt, "Shop.Buy")).toContain("already has a listener, guard or handler")
		-- A refused mark must leave no stored entry.
		for _, ms in ds.Members do
			expect(ms.Decoy).toBe(false)
		end
		expect(rt._Decoys).toBeNil()
	end)

	it("raises a stored mark the define cannot honour when the define registers", function()
		local rt = new("Server")
		expect(Runtime.MarkDecoy(rt, "Late.Nope")).toBeNil()
		expect(function()
			Runtime.Register(rt, Fixtures.Record("Late", COMBAT))
		end).toThrow("Late has no member 'Nope'")
		expect(rt.DefinesByName.Late).never.toBeNil()
		local rt2 = new("Server")
		Runtime.MarkDecoy(rt2, "Late.Snap")
		expect(function()
			Runtime.Register(rt2, Fixtures.Record("Late", COMBAT))
		end).toThrow("it is a ToClient")
	end)

	it("applies every valid stored mark before it raises the ones the define cannot honour, together", function()
		local six = {}
		for _, path in { "A", "B", "C", "D", "E", "F" } do
			table.insert(six, { Path = path, Kind = "ToServer" })
		end
		-- Move the bad mark through every insertion position so iteration order cannot
		-- hide a skipped valid mark.
		for position = 1, 7 do
			local rt = new("Server")
			local paths = { "A", "B", "C", "D", "E", "F" }
			table.insert(paths, position, "Nope")
			for _, path in paths do
				expect(Runtime.MarkDecoy(rt, `Six.{path}`)).toBeNil()
			end
			expect(function()
				Runtime.Register(rt, Fixtures.Record("Six", six))
			end).toThrow("Six has no member 'Nope'")
			for _, ms in rt.DefinesByName.Six.Members do
				expect(`{ms.FullName}={ms.Decoy}`).toBe(`{ms.FullName}=true`)
			end
		end
		-- Two bad marks must produce one error naming both in path order.
		local rt = new("Server")
		Runtime.MarkDecoy(rt, "Late.Snap")
		Runtime.MarkDecoy(rt, "Late.Nope")
		Runtime.MarkDecoy(rt, "Late.Hit")
		local ok, err = pcall(Runtime.Register, rt, Fixtures.Record("Late", COMBAT))
		expect(ok).toBe(false)
		local text = tostring(err)
		local nope = string.find(text, `MarkDecoy("Late.Nope"): Late has no member 'Nope'`, 1, true)
		local snap = string.find(text, `MarkDecoy("Late.Snap"): it is a ToClient`, 1, true)
		expect({ nope = nope ~= nil, snap = snap ~= nil }).toEqual({ nope = true, snap = true })
		expect(nope < snap).toBe(true)
		expect(member(rt.DefinesByName.Late, "Hit").Decoy).toBe(true)
	end)

	it("warns once (DEFINE_NOT_REGISTERED) when a marked define is unregistered 10 s after its first mark", function()
		local rt, s = new("Server")
		Runtime.Register(rt, Fixtures.Record("Admin", COMBAT))
		expect(Runtime.MarkDecoy(rt, "Admin.Hit")).toBeNil()
		expect(#s.Delayed).toBe(0)
		expect(Runtime.MarkDecoy(rt, "Amdin.Hit")).toBeNil()
		expect(Runtime.MarkDecoy(rt, "Amdin.Buy")).toBeNil()
		expect(Runtime.MarkDecoy(rt, "Later.Hit")).toBeNil()
		expect(#s.Delayed).toBe(2)
		for _, timer in s.Delayed do
			expect(timer.Seconds).toBe(10)
		end
		Runtime.Register(rt, Fixtures.Record("Later", COMBAT))
		local function runTimers()
			for _, timer in s.Delayed do
				timer.Fn(table.unpack(timer.Args, 1, timer.Args.n))
			end
		end
		runTimers()
		local logged = 0
		for _, call in calls do
			if call == "Log.Once" then
				logged += 1
			end
		end
		expect(logged).toBe(1)
		local log = args["Log.Once"]
		expect(log[2]).toBe("DECOY_UNARMED:Amdin")
		expect(log[3]).toBe("DEFINE_NOT_REGISTERED")
		expect(log[4]).toBe("Warn")
		expect(log[5]).toBe(
			"Signet: Net.Server.MarkDecoy: no define named 'Amdin' is registered on the server (did you mean 'Admin'?), "
				.. "so its decoys are not armed. A decoy is armed once a server script requires its define module."
		)
		expect(member(rt.DefinesByName.Later, "Hit").Decoy).toBe(true)
		-- A stopped runtime must stay silent.
		table.clear(calls)
		Runtime.Stop(rt)
		runTimers()
		expect(table.find(calls, "Log.Once")).toBeNil()
	end)

	it("is a no-op on a stopped runtime", function()
		local rt = new("Server")
		Runtime.Stop(rt)
		expect(Runtime.MarkDecoy(rt, "Any.Thing")).toBeNil()
	end)
end)

describe("SignetTest seams", function()
	it("AppendRaw salts the member's C2S id and appends the body to the chosen stream", function()
		local rt = new("Client")
		local ds = Runtime.Register(rt, Fixtures.Record("Forge", COMBAT))
		local ms = Fixtures.MemberState(ds, "Hit")
		local rel, dgram = {}, {}
		rt.Client = { Rel = rel, Dgram = dgram, IdsC2S = nil }
		expect(function()
			Runtime.AppendRaw(rt, ms, buffer.create(3), 3, nil, "R")
		end).toThrow("no client-to-server wire id")
		ms.GlobalC2S = 130
		local key = buffer.create(16)
		buffer.writeu32(key, 0, 99)
		rt.Client.IdsC2S = Ids.New(key)
		local body = buffer.create(3)
		Runtime.AppendRaw(rt, ms, body, 3, { "ref" }, "U")
		local a = args["Stream.AppendBody"]
		expect(a[1]).toBe(dgram)
		expect(a[2]).toBe(Ids.Encode(Ids.New(key), 130))
		expect(a[3]).toBe(body)
		expect(a[5]).toBe(3)
		expect(a[7]).toBe(1)
		expect(a[8]).toBe(Const.Prio.Normal)
		expect(a[9]).toBe(ms)
		expect(indexOf(calls, "Flush.MarkDirty")).toBeGreaterThan(0)
		local server = new("Server")
		expect(function()
			Runtime.AppendRaw(server, ms, body, 3, nil, "R")
		end).toThrow("client seam")
	end)

	it("Emit goes to Dispatch.EmitLocal", function()
		local rt = new("Server")
		local ds = Runtime.Register(rt, Fixtures.Record("Emit", COMBAT))
		local ms = Fixtures.MemberState(ds, "Hit")
		Runtime.Emit(rt, ms, "p", 1, 2)
		expect(args["Dispatch.EmitLocal"].n).toBe(5)
	end)

	it("Pending reports owed work only", function()
		local rt = new("Server")
		expect(Runtime.Pending(rt)).toBe(false)
		Runtime.Start(rt)
		expect(Runtime.Pending(rt)).toBe(false)
		returns["Values.AnyDirty"] = true
		expect(Runtime.Pending(rt)).toBe(true)
		returns["Values.AnyDirty"] = false
		returns["Flush.Pending"] = true -- staged broadcast or dirty scheduler
		expect(Runtime.Pending(rt)).toBe(true)
		returns["Flush.Pending"] = false
		returns["Dispatch.Busy"] = true
		expect(Runtime.Pending(rt)).toBe(true)
		returns["Dispatch.Busy"] = false
		local player = {}
		local session = { State = "Keyx", Latest = {}, Ctrl = {}, Rel = {}, Bulk = {}, Dgram = {} }
		rt.Sessions[player] = session
		expect(Runtime.Pending(rt)).toBe(true)
		-- The client owes CONFIRM, so the server has no pending work.
		session.State = "Await"
		expect(Runtime.Pending(rt)).toBe(false)
		session.State = "Est"
		returns["Stream.Pending"] = function(s)
			return 10, if s == session.Rel then 1 else 0
		end
		expect(Runtime.Pending(rt)).toBe(true)
		returns["Stream.Pending"] = function()
			return 0, 0
		end
		rt.PlayerStates[player] = { Inbound = { Count = 2 } }
		expect(Runtime.Pending(rt)).toBe(true)
		rt.PlayerStates[player].Inbound.Count = 0
		session.RehelloPending = 1
		expect(Runtime.Pending(rt)).toBe(true)

		local cli = new("Client")
		Runtime.Start(cli)
		cli.Client = { State = "Ready", WantFlush = false, Latest = {} }
		expect(Runtime.Pending(cli)).toBe(false)
		cli.Client.WantFlush = true
		expect(Runtime.Pending(cli)).toBe(true)
		cli.Client.WantFlush = false
		cli.Client.State = "Deriving"
		expect(Runtime.Pending(cli)).toBe(true)
	end)
end)
