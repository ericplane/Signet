--!nonstrict
-- Running Preload and Start separately shows when the client's Hello leaves.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip
local Net = Harness.Net
local MockNet = Harness.MockNet
local Signet = ReplicatedStorage.Packages.Signet
local ServerSession = require(Signet.Session.Server)

local function define(net)
	local t = net.T
	return net.Define("JoinTime", {
		Ping = net.ToServer(t.U8),
		Note = net.ToClient(t.U16),
	}, { Audience = "Everyone" })
end
local Bundle = define(Net)

local track = Harness.Tracker()
local clients = {}
afterEach(function()
	for _, client in clients do
		if client.Self.State ~= "Stopped" then
			pcall(client.Runtime.Stop, client.Self)
		end
	end
	table.clear(clients)
	track.Cleanup()
end)

-- On the simulator's CPU clock every device is fast. Scale puts the client on the real
-- clock to simulate a slow one. Record the frames of Hello, Start, Welcome and CONFIRM.
local function newJoin(net, options)
	options = options or {}
	local sim = track.Loopback(Bundle, { Mode = options.Mode or "Integrity", Manual = true, Players = 0 })
	local server = Harness.Server(sim)
	if options.Mode == "Off" then
		Harness.Frames(sim, 1)
	else
		Harness.StepUntil(sim, function()
			return server.ServerHandshake.Public ~= nil
		end, 120, "static key")
	end
	local mock = sim._MockNet
	local Internal = net._Internal
	local Runtime = Internal.Runtime
	local record = Internal.BundleRecord(if net == Net then Bundle else define(net))
	local player = MockNet.AddPlayer(mock, { LoadDelay = 0 })
	local seams = MockNet.ClientSeams(mock, player)
	local origin, steps = os.clock(), seams.Clock.Cpu
	seams.Clock.Cpu = function()
		local now = if options.Scale then origin + (os.clock() - origin) * options.Scale else steps()
		return now + (if options.Load then options.Load() else 0)
	end
	local join = { Sim = sim, Player = player, Hellos = {}, Connected = {}, Started = false, Frames = {} }
	local fire = seams.Transport.FireServer
	seams.Transport.FireServer = function(lane, frame, ...)
		local key = if lane == "H" then "Hello" elseif lane == "R" then "Confirm" else nil
		if key ~= nil and join.Frames[key] == nil then
			join.Frames[key] = MockNet.Frame(mock)
		end
		if lane == "H" then
			table.insert(join.Hellos, { State = join.Runtime.State, Engine = join.Runtime._EngineState })
			if options.OnHello then
				options.OnHello(join)
			end
		end
		return fire(lane, frame, ...)
	end
	local connect = seams.Transport.Connect
	seams.Transport.Connect = function(lane, handler)
		table.insert(join.Connected, lane)
		if lane == "H" then
			local inner = handler
			handler = function(...)
				if join.Frames.Welcome == nil then
					join.Frames.Welcome = MockNet.Frame(mock)
				end
				return inner(...)
			end
		end
		return connect(lane, handler)
	end
	local rt = Runtime.New({
		Realm = "Client",
		Name = "JoinTime",
		Default = false,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
	})
	rt.Studio = false
	Runtime.Register(rt, record)
	table.insert(clients, { Runtime = Runtime, Self = rt })
	join.Runtime = rt
	join.Faces = Internal.Faces.Build(rt, record, "Client")
	local alive = options.Alive or function()
		return rt.State == "Created"
	end
	function join.Start()
		MockNet.Spawn(mock, function()
			Runtime.Preload(rt, alive)
			local cs = rt.Client
			local pre = if cs ~= nil then cs._P.PreJob else nil
			-- Capture how far Preload gets with the published key
			-- before Start takes over.
			join.PreAtStart = if pre ~= nil then { Done = pre.Done } else nil
			if alive() then
				join.Started = true
				join.Frames.Start = MockNet.Frame(mock)
				Runtime.Start(rt)
			end
		end)
	end
	function join.Ready(): boolean
		return Runtime.IsReady(rt, nil) and Runtime.IsReady(server, player)
	end
	return join
end

describe("the early Hello (Runtime.Preload)", function()
	it("leaves before Start; Start connects the lanes and the queued Welcome completes the handshake", function()
		local join = newJoin(Net)
		local notes = {}
		join.Faces.Note.On(function(v)
			table.insert(notes, v)
		end)
		local pings = {}
		join.Sim.Server.Ping.On(function(_, v)
			table.insert(pings, v)
		end)
		join.Sim.Server.Note.Fire(join.Player, 7)
		join.Start()
		Harness.StepUntil(join.Sim, join.Ready, 600, "Ready")
		expect(#join.Hellos).toBe(1)
		expect(join.Hellos[1].State).toBe("Created")
		expect(join.Hellos[1].Engine).toBe("Cold")
		expect(join.Connected[1]).toBe("H")
		expect(#join.Connected).toBe(5)
		expect(join.Runtime.Client.State).toBe("Ready")
		Harness.StepUntil(join.Sim, function()
			return notes[1] ~= nil
		end, 60, "the startup event")
		expect(notes).toEqual({ 7 })
		join.Faces.Ping.Fire(3)
		Harness.Frames(join.Sim, 12)
		expect(pings).toEqual({ 3 })
		expect(#join.Sim.Violations(join.Player)).toBe(0)
	end)

	it("lets a send during the load initialize the engine; Start finishes the same key series", function()
		local sent = false
		local afterSend = nil
		local join
		join = newJoin(Net, {
			OnHello = function()
				if not sent then
					sent = true
					-- A game script sends after Hello while Preload is suspended.
					MockNet.Spawn(join.Sim._MockNet, function()
						join.Faces.Ping.Fire(9)
						afterSend = { Engine = join.Runtime._EngineState, Started = join.Started }
					end)
				end
			end,
		})
		local pings = {}
		join.Sim.Server.Ping.On(function(_, v)
			table.insert(pings, v)
		end)
		join.Start()
		Harness.StepUntil(join.Sim, join.Ready, 600, "Ready")
		Harness.Frames(join.Sim, 12)
		expect(afterSend).toEqual({ Engine = "Ready", Started = false })
		expect(#join.Hellos).toBe(1)
		expect(pings).toEqual({ 9 })
	end)

	it("leaves nothing connected when the runtime is stopped after the Hello", function()
		local stop = false
		local join = newJoin(Net, {
			OnHello = function()
				stop = true
			end,
			Alive = function()
				return not stop
			end,
		})
		join.Start()
		Harness.Frames(join.Sim, 30)
		expect(#join.Hellos).toBe(1)
		expect(join.Started).toBe(false)
		expect(join.Runtime._EngineState).toBe("Cold")
		expect(#join.Connected).toBe(0)
		Harness.Internal.Runtime.Stop(join.Runtime)
		Harness.Frames(join.Sim, 30)
		expect(join.Runtime.State).toBe("Stopped")
	end)
end)

describe("a Start that failed", function()
	local Runtime = Harness.Internal.Runtime
	-- Fail each startup stage once to see whether Start can recover from a failed lane
	-- connection, exchange choice or first key series.
	for _, fault in { "Connect", "Choose", "Series" } do
		it(`leaves nothing half started, and the next Start completes the handshake ({fault})`, function()
			local join = newJoin(Net)
			local rt = join.Runtime
			local repair
			if fault == "Connect" then
				local connect = rt.Transport.Connect
				rt.Transport.Connect = function(lane, handler)
					if lane == "U" then
						error("the U remote would not connect")
					end
					return connect(lane, handler)
				end
				function repair()
					rt.Transport.Connect = connect
				end
			elseif fault == "Choose" then
				local Exchange = require(Signet.Security.ClientExchange)
				local choose = Exchange.Choose
				Exchange.Choose = function()
					error("no key exchange could be chosen")
				end
				function repair()
					Exchange.Choose = choose
				end
			else
				Runtime.Engine(rt)
				local drbg = rt.Crypto.Drbg
				rt.Crypto.Drbg = nil
				function repair()
					rt.Crypto.Drbg = drbg
				end
			end
			local failed = pcall(Runtime.Start, rt)
			repair()
			expect(failed).toBe(false)
			expect(rt.State).toBe("Created")
			expect(rt.Sched.Conn).toBeNil()
			Harness.Frames(join.Sim, 30)
			expect(#join.Hellos).toBe(0)
			Runtime.Start(rt)
			Harness.StepUntil(join.Sim, join.Ready, 600, "Ready")
			expect(#join.Hellos).toBe(1)
			expect(#join.Sim.Violations(join.Player)).toBe(0)
		end)
	end

	it("stays stopped when it is stopped while its Start waits for a remote", function()
		local join = newJoin(Net)
		local rt = join.Runtime
		local connect, waiting = rt.Transport.Connect, nil
		rt.Transport.Connect = function(lane, handler)
			if lane == "U" then
				waiting = coroutine.running()
				-- The Roblox transport can yield while it waits for a late remote.
				coroutine.yield()
				error("Transport.Connect after Release")
			end
			return connect(lane, handler)
		end
		local outcome
		local thread = coroutine.create(function()
			outcome = { pcall(Runtime.Start, rt) }
		end)
		coroutine.resume(thread)
		expect(waiting).toBe(thread)
		Runtime.Stop(rt)
		coroutine.resume(thread)
		expect(outcome).toEqual({ true })
		expect(rt.State).toBe("Stopped")
		expect(rt.Sched.Conn).toBeNil()
		Harness.Frames(join.Sim, 30)
		expect(#join.Hellos).toBe(0)
	end)

	-- Loopback starts the server immediately. A bare MockNet lets the test choose when
	-- each side starts.
	local function pair()
		local Internal = Net._Internal
		local mock = MockNet.New({ FakePlayers = Internal.FakePlayers, Blake3 = Internal.Platform.Roblox.Blake3() })
		local function runtime(seams, realm: string)
			local rt = Runtime.New({
				Realm = realm,
				Name = "JoinTime" .. realm,
				Default = false,
				Transport = seams.Transport,
				Clock = seams.Clock,
				Scheduler = seams.Scheduler,
				Entropy = seams.Entropy,
				Host = seams.Host,
			})
			table.insert(clients, { Runtime = Runtime, Self = rt })
			return rt
		end
		local player = MockNet.AddPlayer(mock)
		return mock,
			runtime(MockNet.ServerSeams(mock), "Server"),
			runtime(MockNet.ClientSeams(mock, player), "Client"),
			player
	end

	it("keeps the exchange a server had queued", function()
		local mock, server, client, player = pair()
		Runtime.Start(client)
		MockNet.Run(mock, 0.1)
		local connect, players, faults = server.Transport.Connect, server.Host.GetPlayers, 0
		server.Transport.Connect = function(lane, handler)
			if lane == "R" and faults == 0 then
				faults = 1
				-- The H lane delivers Hello while Start is still connecting.
				MockNet.Step(mock)
				error("the R remote would not connect")
			end
			return connect(lane, handler)
		end
		server.Host.GetPlayers = function()
			if faults == 1 then
				faults = 2
				error("the player list could not be read")
			end
			return players()
		end
		local ok, err = pcall(function()
			expect((pcall(Runtime.Start, server))).toBe(false)
			expect(server.Sessions[player].State).toBe("Keyx")
			expect((pcall(Runtime.Start, server))).toBe(false)
			expect({ server.State, server.Sched.Conn }).toEqual({ "Created", nil })
			Runtime.Start(server)
			MockNet.Run(mock, 10)
			expect(Runtime.IsReady(server, player) and Runtime.IsReady(client)).toBe(true)
		end)
		MockNet.Destroy(mock)
		if not ok then
			error(err, 0)
		end
	end)
end)

describe("what loads before the Hello", function()
	local BEFORE = { "Session.Client", "Session.GroupKey", "Security.Select", "Security.X25519", "Wire.Handshake" }
	local AFTER = { "Session.Lifecycle", "Rpc.Rpc", "Wire.Records", "Sched.Flush", "Sched.Hold", "Gate.Violations" }
	-- A client must skip these server modules when Runtime and
	-- Session/Lifecycle load the engine.
	local SERVER = { "Session.Server", "Gate.Gate", "Gate.Shield", "Gate.Backlog", "Sched.FlushServer" }

	local function module(path: string)
		local node = Signet
		for part in string.gmatch(path, "[^%.]+") do
			node = node[part]
		end
		return node
	end

	-- AfterCost sets the client CPU time in seconds to load each AFTER module.
	local function joinFresh(options)
		local requireFresh, loaded = TestHost.Raw.NewRequireScope()
		local net = requireFresh(Signet)
		local snapshot = nil
		options = options or {}
		if options.AfterCost then
			options.Load = function()
				local n = 0
				for _, path in AFTER do
					n += if loaded(module(path)) then 1 else 0
				end
				return n * options.AfterCost
			end
		end
		options.OnHello = function()
			if snapshot == nil then
				snapshot = {}
				for _, path in BEFORE do
					snapshot[path] = loaded(module(path))
				end
				for _, path in AFTER do
					snapshot[path] = loaded(module(path))
				end
			end
		end
		local join = newJoin(net, options)
		join.Net = net
		return join, function()
			return snapshot
		end, loaded, requireFresh
	end

	local function expectNoServerModules(loaded)
		for _, path in SERVER do
			expect(`{path}: {loaded(module(path))}`).toBe(`{path}: false`)
		end
	end

	local function expectSplit(snapshot)
		for _, path in BEFORE do
			expect(`{path}: {snapshot[path]}`).toBe(`{path}: true`)
		end
		for _, path in AFTER do
			expect(`{path}: {snapshot[path]}`).toBe(`{path}: false`)
		end
	end

	itLune("a client loads only the handshake modules first and the rest while the Hello is in flight", function()
		-- Charge each remaining module more than one load budget so the client must
		-- yield between modules.
		local join, atHello, loaded = joinFresh({ AfterCost = 0.008 })
		join.Start()
		Harness.StepUntil(join.Sim, join.Ready, 900, "Ready")
		expectSplit(atHello())
		for _, path in AFTER do
			expect(loaded(module(path))).toBe(true)
		end
		expect(#join.Hellos).toBe(1)
		-- A fast client finishes the exchange in the Welcome handler and can confirm in
		-- the same frame.
		expect(join.PreAtStart).toEqual({ Done = false })
		expect(join.Frames.Confirm).toBe(math.max(join.Frames.Start, join.Frames.Welcome))
		-- The gap of several Heartbeats shows how much loading overlaps the round trip.
		expect(join.Frames.Start - join.Frames.Hello >= 2).toBe(true)
		expect(#join.Sim.Violations(join.Player)).toBe(0)
		expectNoServerModules(loaded)
	end)

	itLune("a slow device keeps its Hello for Start: the whole engine loads first, as before", function()
		-- At 50 times the CPU cost one ladder step exceeds 1/16 ms, so newKeySeries
		-- would split key generation across slices.
		local join, atHello, loaded = joinFresh({ Scale = 50 })
		join.Start()
		Harness.StepUntil(join.Sim, join.Ready, 3000, "Ready")
		local snapshot = atHello()
		for _, path in AFTER do
			expect(`{path}: {snapshot[path]}`).toBe(`{path}: true`)
		end
		expect(join.Hellos[1].State).toBe("Started")
		expect(#join.Hellos).toBe(1)
		expect(loaded(module("Session.Client"))).toBe(true)
		expectNoServerModules(loaded)
	end)

	for _, mode in { "Integrity", "Off" } do
		itLune(`a client never loads the server's modules ({mode}): join, traffic both ways, a re-key, Stop`, function()
			local join, _, loaded = joinFresh({ Mode = mode })
			local notes = {}
			join.Faces.Note.On(function(v)
				table.insert(notes, v)
			end)
			local pings = {}
			join.Sim.Server.Ping.On(function(_, v)
				table.insert(pings, v)
			end)
			join.Start()
			Harness.StepUntil(join.Sim, join.Ready, 900, "Ready")
			join.Faces.Ping.Fire(3)
			join.Sim.Server.Note.Fire(join.Player, 4)
			Harness.StepUntil(join.Sim, function()
				return #notes == 1 and #pings == 1
			end, 120, "traffic both ways")
			-- The server's REHELLO starts another client key series and should lead to
			-- another Ready.
			local session = Harness.Session(join.Sim, join.Player)
			local generation = session.Generation
			ServerSession.Rehello(Harness.Server(join.Sim), session, Harness.Const.Rehello.InboundOverflow)
			Harness.StepUntil(join.Sim, function()
				return session.Generation == generation + 1 and join.Ready() and join.Runtime.Client.State == "Ready"
			end, 900, "Ready after the re-key")
			join.Sim.Server.Note.Fire(join.Player, 5)
			Harness.StepUntil(join.Sim, function()
				return #notes == 2
			end, 120, "a record under the new keys")
			expect(notes).toEqual({ 4, 5 })
			expect(pings).toEqual({ 3 })
			expect(join.Runtime.Profile.Mode).toBe(Harness.Const.Mode[mode])
			join.Net._Internal.Runtime.Stop(join.Runtime)
			expect(join.Runtime.State).toBe("Stopped")
			expect(#join.Sim.Violations(join.Player)).toBe(0)
			expectNoServerModules(loaded)
		end)
	end

	itLune("a client started without Preload loads no server module; a server in the same VM loads them", function()
		local requireFresh, loaded = TestHost.Raw.NewRequireScope()
		local net = requireFresh(Signet)
		local join = newJoin(net)
		local Runtime = net._Internal.Runtime
		Runtime.Start(join.Runtime)
		Harness.StepUntil(join.Sim, join.Ready, 900, "Ready")
		expectNoServerModules(loaded)
		-- Studio edit mode and the test kit can start both realms in one VM.
		local SignetTest = requireFresh(ReplicatedStorage.DevPackages.SignetTest)
		local t = net.T
		local both = net.Define("JoinTimeBothRealms", { Note = net.ToClient(t.U16) }, { Audience = "Everyone" })
		local sim = SignetTest.Loopback(both, { Mode = "Integrity", Players = 1 })
		local ok, err = pcall(function()
			local got = {}
			sim.As(sim.Players[1]).Note.On(function(v)
				table.insert(got, v)
			end)
			sim.Server.Note.Fire(sim.Players[1], 9)
			sim.Step(4)
			expect(got).toEqual({ 9 })
			for _, path in { "Session.Server", "Gate.Gate", "Gate.Shield", "Gate.Backlog" } do
				expect(`{path}: {loaded(module(path))}`).toBe(`{path}: true`)
			end
		end)
		sim.Destroy()
		if not ok then
			error(err, 0)
		end
	end)
end)

describe("Client.EarlyHello", function()
	local Client = require(Signet.Session.Client)
	-- Advance time on each clock read so the ladder has a repeatable slicing schedule.
	local function runtime(keyExchange: string, perRead: number, ping: any?)
		local now = 0
		return {
			Config = { Client = { KeyExchange = keyExchange } },
			Clock = {
				Cpu = function()
					now += perRead
					return now
				end,
			},
			Host = { Ping = ping },
		}
	end
	local function rtt(seconds: number)
		return function(player)
			assert(player == nil, "the local player's ping")
			return seconds
		end
	end

	it("begins early where the key is made at once and the Welcome's handler finishes the exchange", function()
		expect(Client.EarlyHello(runtime("Auto", 0), nil)).toBe(true)
		expect(Client.EarlyHello(runtime("X25519", 0), "Bor")).toBe(true)
		-- At 20 microseconds per step, key generation takes 5.1 ms. That fits
		-- ClientExchangeSyncMaxKeygen regardless of round trip.
		expect(Client.EarlyHello(runtime("Auto", 0.00001), nil)).toBe(true)
		-- A 2 ms step exceeds 1/16 ms, so newKeySeries would split key generation
		-- across slices.
		expect(Client.EarlyHello(runtime("Auto", 0.001, rtt(1)), nil)).toBe(false)
		expect(Client.EarlyHello(runtime("X25519", 0.001), "Lazy")).toBe(false)
		-- ServerRandom needs no client key generation, so Hello can leave at
		-- once on any device.
		expect(Client.EarlyHello(runtime("ServerRandom", 0.001), nil)).toBe(true)
	end)

	it("times a warm step: the first step on a fresh VM runs cold code", function()
		-- Model a cold first step of 1 ms followed by steps of 1 microsecond.
		local reads = 0
		local now = 0
		local rt = runtime("Auto", 0)
		rt.Clock.Cpu = function()
			reads += 1
			now += if reads <= 2 then 0.001 else 0.000001
			return now
		end
		expect(Client.EarlyHello(rt, nil)).toBe(true)
	end)

	it("times the fastest of three warm steps: one preempted step does not make a fast device slow", function()
		-- Reads are 1 microsecond apart except for a single 5 ms preemption inside the
		-- first timed step.
		local reads = 0
		local now = 0
		local rt = runtime("Auto", 0)
		rt.Clock.Cpu = function()
			reads += 1
			now += if reads == 3 then 0.005 else 0.000001
			return now
		end
		expect(Client.EarlyHello(rt, nil)).toBe(true)
		expect(reads).toBe(10)
	end)

	it("begins a longer keygen early only when the round trip spans the exchange slices after Start", function()
		-- At 40 microseconds per step, key generation takes 10.2 ms. Two 6 ms slices
		-- span 33 ms at 60 Hz.
		local step = 0.00002
		expect(Client.EarlyHello(runtime("Auto", step, rtt(0.04)), nil)).toBe(true)
		expect(Client.EarlyHello(runtime("X25519", step, rtt(0.034)), nil)).toBe(true)
		expect(Client.EarlyHello(runtime("Auto", step, rtt(0.02)), nil)).toBe(false)
		expect(Client.EarlyHello(runtime("Auto", step, rtt(0)), nil)).toBe(false)
		expect(Client.EarlyHello(runtime("Auto", step, nil), nil)).toBe(false)
		expect(Client.EarlyHello(
			runtime("Auto", step, function()
				error("no ping")
			end),
			nil
		)).toBe(false)
	end)
end)
