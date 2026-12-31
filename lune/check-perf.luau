--!nonstrict
-- Checks steady-state allocation and startup costs against loopback budgets. Run
-- `lune run lune/check-perf [--only=alloc|startup] [--verbose] [--json=out.json]
-- [--update] [--project=test.project.json] [--signet=Packages.Signet]
-- [--testkit=DevPackages.SignetTest] [--budgets=bench/gates/budgets.json]
-- [--rounds=3] [--ballast=256]`.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local DateTime = require("@lune/datetime")
local makeHost = require("./test-host")
local Bundle = require("./bundle")
local args = require("./lib/Args")()

-- At 60 Hz each window covers one second, so work done once a second lands once per
-- window.
local WINDOW = 60
local WARMUP = 60 -- warm-up frames before settling the collector
-- After this many windows, retry in a fresh simulation once before reporting unsteady
-- results.
local MAX_WINDOWS = 12
local JUNK = 1048576 -- bytes per buffer used to settle the collector
local SIDES = { "server", "client" }

local only: string? = nil
local update, verbose = false, false
local jsonPath: string? = nil
local project = "test.project.json"
local signetPath, testkitPath = "Packages.Signet", "DevPackages.SignetTest"
local budgetsPath = "bench/gates/budgets.json"
local rounds = 3
local ballastMb = 256
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	if key == "only" then
		assert(value == "alloc" or value == "startup", "--only must be alloc or startup")
		only = value
	elseif key == "update" then
		update = true
	elseif key == "verbose" then
		verbose = true
	elseif key == "json" then
		jsonPath = value
	elseif key == "project" then
		project = value
	elseif key == "signet" then
		signetPath = value
	elseif key == "testkit" then
		testkitPath = value
	elseif key == "budgets" then
		budgetsPath = value
	elseif key == "rounds" then
		rounds = assert(tonumber(value), "--rounds must be a number")
	elseif key == "ballast" then
		ballastMb = assert(tonumber(value), "--ballast must be a number (MB)")
	else
		error(
			`unknown argument {arg} (use --only= --update --verbose --json= --project= --signet= --testkit= --budgets=`
				.. " --rounds= --ballast=)"
		)
	end
end
assert(not (update and only ~= nil), "--update measures everything: drop --only")

local host = makeHost({ Project = project })
host.H.Output.Echo = false

local function instance(path: string): any
	local node = host.Game.ReplicatedStorage
	for part in string.gmatch(path, "[^%.]+") do
		node = node:FindFirstChild(part)
		assert(node, `check-perf: ReplicatedStorage.{path} is not in {project}'s tree`)
	end
	return node
end
local signetModule, testkitModule = instance(signetPath), instance(testkitPath)

-- Mounting the same tree elsewhere must give the same hash. Use each ModuleScript's
-- path relative to --signet and keep 12 hexadecimal digits of the source SHA-1.
local function sourceHash(): string
	local root = #signetModule:GetFullName()
	local sources = {}
	for _, descendant in signetModule:GetDescendants() do
		if descendant.ClassName == "ModuleScript" then
			table.insert(sources, { string.sub(descendant:GetFullName(), root + 1), descendant.Source })
		end
	end
	table.sort(sources, function(a, b)
		return a[1] < b[1]
	end)
	local lines = { signetModule.Source }
	for _, entry in sources do
		table.insert(lines, entry[1] .. "\n" .. entry[2])
	end
	return string.sub(serde.hash("sha1", table.concat(lines, "\0")), 1, 12)
end

-- Measure a broadcast snapshot of 100 entities at about 2.2 KB, a small
-- server-to-client tuple and the benchmark's Hot client-to-server tuple.
local function define(Net: any, calls: boolean?): any
	local t = Net.T
	local Entity = t.Struct({
		id = t.U16,
		pos = t.Vector3(),
		rot = t.Vector3(t.Angle),
		hp = t.U8,
		alive = t.Bool,
		crouching = t.Bool,
		sprinting = t.Bool,
		grounded = t.Bool,
	})
	local members = {
		Snapshot = Net.ToClient(t.Array(Entity, 128), { Broadcast = "Always" }),
		Notice = Net.ToClientArgs(function(_code: number, _value: number) end)(t.U8, t.F32),
		Input = Net.ToServerArgs(
			function(_code: number, _value: number) end,
			{ Hot = true, RateLimit = { PerSecond = 600, Burst = 65535 } }
		)(t.U8, t.F32),
	}
	if calls then
		local rate = { PerSecond = 600, Burst = 65535 }
		members.Echo = Net.Call(t.U32, t.U32, { RateLimit = rate, InFlight = 16 })
		members.EchoT = Net.CallArgs(function(_a: number, _b: number) end, { RateLimit = rate, InFlight = 16 })(
			t.U32,
			t.U32,
			t.U32
		)
		members.Ask = Net.CallClient(t.U32, t.U32, { InFlight = 16 })
	end
	return Net.Define("Gate", members, { Audience = "Everyone" })
end

local CONFIG = {
	Server = {
		Limits = {
			RelFps = 60,
			RelFpsBurst = 600,
			RelBps = 4194304,
			RelBpsBurst = 8388608,
			EventsPerFrame = 256,
			EventsPerSecond = 65535,
			EventsBurst = 65535,
			HeapPerSecond = 16777216,
			HeapBurst = 67108864,
		},
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
		BacklogSoft = 8388608,
		BacklogHard = 33554432,
		MemoryCeiling = 67108864,
	},
}

local ENTITIES = table.create(100)
for i = 1, 100 do
	ENTITIES[i] = {
		id = i * 7 + 3,
		pos = vector.create(i / 7, -i / 3, i * 1.5),
		rot = vector.create(i / 100, -i / 50, i / 200),
		hp = i % 101,
		alive = i % 2 == 0,
		crouching = i % 3 == 0,
		sprinting = i % 5 == 0,
		grounded = i % 7 == 0,
	}
end

-- Allocation setup and the startup kernel probe need real timings from os.clock. Once
-- ticks is set, each simulated Clock.Cpu read adds one microsecond.
local ticks: number? = nil
local function cpu(): number
	local now = ticks
	if now == nil then
		return os.clock()
	end
	now += 1e-6
	ticks = now
	return now
end

local measured = { Allocation = {}, Startup = {} }
local details = { Allocation = {}, Startup = {} }
local notes: { string } = {}
local failures: { string } = {}

local function round1(value: number): number
	return math.floor(value * 10 + 0.5) / 10
end

local function sortedKeys(map: { [any]: any }): { any }
	local keys = {}
	for key in map do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

local count = collectgarbage
local acc: { [string]: number } = {}
local current = "harness"
local mark = 0

-- Charge allocations since the last switch to the current owner before switching to
-- `owner`.
local function enter(owner: string): string
	local now = count("count")
	acc[current] = (acc[current] or 0) + (now - mark)
	mark = now
	local previous = current
	current = owner
	return previous
end

local function charged(owner: string, fn: (...any) -> ()): (...any) -> ()
	return function(...)
		local previous = enter(owner)
		fn(...)
		enter(previous)
	end
end

-- A thread resumed by Defer or Delay still runs at its original owner's expense.
local function resumedAs(owner: string, thread: thread): (...any) -> ()
	return function(...)
		if coroutine.status(thread) == "dead" then
			return
		end
		local previous = enter(owner)
		local ok, problem = coroutine.resume(thread, ...)
		enter(previous)
		if not ok then
			error(problem, 0)
		end
	end
end

local function liveSeams(seams: any): any
	seams.Host.IsStudio = false
	seams.Clock.Cpu = cpu
	return seams
end

local function instrument(seams: any, owner: string): any
	liveSeams(seams)
	local scheduler, transport = seams.Scheduler, seams.Transport
	local onHeartbeat, delay, defer, connect =
		scheduler.OnHeartbeat, scheduler.Delay, scheduler.Defer, transport.Connect
	local function target(kind: string, fn: any): any
		return if type(fn) == "function" then charged(owner .. kind, fn) else resumedAs(owner .. kind, fn)
	end
	scheduler.OnHeartbeat = function(callback)
		return onHeartbeat(charged(owner .. ":beat", callback))
	end
	scheduler.Delay = function(seconds, fn, ...)
		local previous = enter("mock")
		local timer = delay(seconds, target(":timer", fn), ...)
		enter(previous)
		return timer
	end
	scheduler.Defer = function(fn, ...)
		local previous = enter("mock")
		local thread = defer(target(":defer", fn), ...)
		enter(previous)
		return thread
	end
	transport.Connect = function(lane, handler)
		return connect(lane, charged(owner .. ":recv" .. lane, handler))
	end
	for _, name in { "FireClient", "FireAllClients", "FireServer" } do
		local fire = transport[name]
		transport[name] = function(...)
			local previous = enter("mock")
			fire(...)
			enter(previous)
		end
	end
	return seams
end

local function settleCollector()
	local swept, steady = false, 0
	local before = count("count")
	for _ = 1, 4096 do
		local _junk = buffer.create(JUNK)
		local now = count("count")
		local grew = (now - before) * 1024
		before = now
		if grew < JUNK then
			swept, steady = true, 0
		elseif swept then
			steady += 1
			if steady >= 8 then
				return
			end
		end
	end
end

type Scenario = {
	Name: string,
	Players: number,
	Heard: number,
	About: string,
	Send: string?,
	Act: (sim: any) -> (),
}
-- Count listener calls so a pipeline that stops delivering cannot pass as
-- allocation-free.
local idle: { [string]: { thread } } = {}
local function caller(list: { thread }, call: (number) -> ()): thread
	local co
	co = coroutine.create(function(x: number)
		while true do
			call(x)
			table.insert(list, co)
			x = coroutine.yield()
		end
	end)
	return co
end
local function invokeMany(kind: string, count: number, call: (number) -> ())
	local list = idle[kind]
	if list == nil then
		list = table.create(64)
		idle[kind] = list
	end
	for i = 1, count do
		local co = table.remove(list) or caller(list, call)
		coroutine.resume(co, i)
	end
end
local SCENARIOS: { Scenario } = {
	{
		Name = "idle",
		Players = 10,
		Heard = 0,
		About = "nothing sent, 10 players",
		Act = function() end,
	},
	{
		Name = "snapshot",
		Players = 10,
		Heard = 20,
		About = "server FireAll(100-entity snapshot) x2, Broadcast Always, 10 players",
		Send = "server",
		Act = function(sim)
			local face = sim.Server.Snapshot
			local previous = enter("server:send")
			face.FireAll(ENTITIES)
			face.FireAll(ENTITIES)
			enter(previous)
		end,
	},
	{
		Name = "small-to-1",
		Players = 1,
		Heard = 20,
		About = "server Fire(player, u8, f32) x20, 1 player",
		Send = "server",
		Act = function(sim)
			local face, player = sim.Server.Notice, sim.Players[1]
			local previous = enter("server:send")
			for i = 1, 20 do
				face.Fire(player, i, 0.5)
			end
			enter(previous)
		end,
	},
	{
		Name = "small-to-10",
		Players = 10,
		Heard = 200,
		About = "server FireAll(u8, f32) x20, Broadcast Auto (per-player copies), 10 players",
		Send = "server",
		Act = function(sim)
			local face = sim.Server.Notice
			local previous = enter("server:send")
			for i = 1, 20 do
				face.FireAll(i, 0.5)
			end
			enter(previous)
		end,
	},
	{
		Name = "client-fire",
		Players = 1,
		Heard = 20,
		About = "client Fire(u8, f32) on a Hot member x20, 1 player",
		Send = "client",
		Act = function(sim)
			local face = sim.As(sim.Players[1]).Input
			local previous = enter("client:send")
			for i = 1, 20 do
				face.Fire(i, 0.5)
			end
			enter(previous)
		end,
	},
	{
		Name = "call-1",
		Players = 1,
		Heard = 5,
		About = "client Invoke(u32) x5 per frame, server echoes, 1 player, reused caller threads",
		Send = "client",
		Act = function(sim)
			local face = sim.As(sim.Players[1]).Echo
			local previous = enter("client:send")
			invokeMany("call-1", 5, function(x)
				face.Invoke(x)
			end)
			enter(previous)
		end,
	},
	{
		Name = "callargs-1",
		Players = 1,
		Heard = 5,
		About = "client Invoke(u32, u32) tuple x5 per frame, server echoes, 1 player, reused caller threads",
		Send = "client",
		Act = function(sim)
			local face = sim.As(sim.Players[1]).EchoT
			local previous = enter("client:send")
			invokeMany("callargs-1", 5, function(x)
				face.Invoke(x, x + 1)
			end)
			enter(previous)
		end,
	},
	{
		Name = "callclient-1",
		Players = 1,
		Heard = 5,
		About = "server CallClient(u32) x5 per frame, the client echoes, 1 player, reused caller threads",
		Send = "server",
		Act = function(sim)
			local face, player = sim.Server.Ask, sim.Players[1]
			local previous = enter("server:send")
			invokeMany("callclient-1", 5, function(x)
				face.Invoke(player, x)
			end)
			enter(previous)
		end,
	},
}

-- Group owners by runtime. For example, "server:recvR" belongs to "server". Only player
-- one counts as "client". Other clients count as "others".
local function sideOf(owner: string): string
	return string.match(owner, "^(%a+)") :: string
end

local function sideTotal(window: { [string]: number }, side: string): number
	local total = 0
	for owner, bytes in window do
		if sideOf(owner) == side then
			total += bytes
		end
	end
	return total
end

type Window = { Bytes: { [string]: number }, Heard: number }

-- Warm up one simulation and settle the collector. Return nil unless two consecutive
-- windows agree on both sides.
local function steadyWindow(
	Loopback: any,
	MockNet: any,
	Net: any,
	bundle: any,
	scenario: Scenario
): (Window?, { Window })
	ticks = nil
	-- Caller threads are bound to one simulation's faces.
	table.clear(idle)
	local sim = Loopback.New(Net, bundle, { Players = scenario.Players, Seed = 7, Config = CONFIG })
	-- A game has no test watching its waits.
	sim._ServerRuntime.Watched = nil
	for _, player in sim.Players do
		sim._ClientRuntime(player).Watched = nil
	end
	ticks = os.clock()
	local heard = 0
	local function listener()
		heard += 1
	end
	for _, player in sim.Players do
		local faces = sim.As(player)
		faces.Snapshot.On(listener)
		faces.Notice.On(listener)
	end
	sim.Server.Input.On(listener)
	local function echo(_player: any, x: number): number
		heard += 1
		return x
	end
	sim.Server.Echo.Handle(echo)
	sim.Server.EchoT.Handle(echo)
	for _, player in sim.Players do
		sim.As(player).Ask.Handle(function(x: number): number
			heard += 1
			return x
		end)
	end
	local mock = sim._MockNet
	local function frame()
		scenario.Act(sim)
		MockNet.Step(mock)
		local errors = MockNet.TakeErrors(mock)
		if errors[1] ~= nil then
			error(`check-perf: {scenario.Name}: a sim thread errored: {errors[1]}`, 0)
		end
	end
	for _ = 1, WARMUP do
		frame()
	end
	settleCollector()
	local windows: { Window } = {}
	local chosen: Window? = nil
	for _ = 1, MAX_WINDOWS do
		local heardBefore = heard
		enter("harness")
		table.clear(acc)
		for _ = 1, WINDOW do
			frame()
		end
		enter("harness")
		local window: Window = { Bytes = {}, Heard = heard - heardBefore }
		for owner, kb in acc do
			window.Bytes[owner] = kb * 1024
		end
		local previous = windows[#windows]
		table.insert(windows, window)
		if
			previous ~= nil
			and sideTotal(window.Bytes, "server") == sideTotal(previous.Bytes, "server")
			and sideTotal(window.Bytes, "client") == sideTotal(previous.Bytes, "client")
		then
			chosen = window
			break
		end
	end
	sim.Destroy()
	ticks = nil
	return chosen, windows
end

local function measureAllocation()
	local scope = Bundle.Scope(host, { Native = false })
	local Net = scope.Require(signetModule)
	local MockNet = scope.Require(testkitModule.MockNet)
	local Loopback = scope.Require(testkitModule.Loopback)
	local bundle = define(Net, true)

	local clientIndex = 0
	local serverSeams, clientSeams = MockNet.ServerSeams, MockNet.ClientSeams
	MockNet.ServerSeams = function(net)
		return instrument(serverSeams(net), "server")
	end
	MockNet.ClientSeams = function(net, player)
		clientIndex += 1
		return instrument(clientSeams(net, player), if clientIndex == 1 then "client" else "others")
	end

	local ballast = table.create(ballastMb)
	for i = 1, ballastMb do
		ballast[i] = buffer.create(1048576)
	end

	for _, scenario in SCENARIOS do
		local chosen, windows, attempts = nil, nil, 0
		-- A collection can prevent steady readings. Retry once in a fresh simulation.
		repeat
			attempts += 1
			clientIndex = 0
			chosen, windows = steadyWindow(Loopback, MockNet, Net, bundle, scenario)
		until chosen ~= nil or attempts == 2
		local info = { About = scenario.About, Windows = #windows, Attempts = attempts, PerFrame = {} }
		details.Allocation[scenario.Name] = info
		if chosen == nil then
			local totals = {}
			for _, window in windows do
				local server = round1(sideTotal(window.Bytes, "server") / WINDOW)
				local client = round1(sideTotal(window.Bytes, "client") / WINDOW)
				table.insert(totals, `{server}/{client}`)
			end
			local list = table.concat(totals, ", ")
			table.insert(
				failures,
				`allocation {scenario.Name}: no two equal windows in a row in {attempts} sims (server/client B per`
					.. ` frame: {list}): the work is not steady, or the collector ran (raise --ballast)`
			)
			continue
		end
		local window = chosen :: Window
		info.Heard = window.Heard / WINDOW
		local expected = scenario.Heard * WINDOW
		if window.Heard ~= expected then
			table.insert(
				failures,
				`allocation {scenario.Name}: the listeners heard {window.Heard} events in {WINDOW} frames, not {expected}`
			)
		end
		for _, side in SIDES do
			measured.Allocation[`{scenario.Name}.{side}`] = round1(sideTotal(window.Bytes, side) / WINDOW)
		end
		if scenario.Send ~= nil then
			local owner = `{scenario.Send}:send`
			measured.Allocation[`{scenario.Name}.{owner}`] = round1((window.Bytes[owner] or 0) / WINDOW)
		end
		for owner, bytes in window.Bytes do
			if bytes ~= 0 and owner ~= "harness" then
				info.PerFrame[owner] = round1(bytes / WINDOW)
			end
		end
	end
	MockNet.ServerSeams, MockNet.ClientSeams = serverSeams, clientSeams
	table.clear(ballast)
end

local function median(values: { number }): number
	local sorted = table.clone(values)
	table.sort(sorted)
	local n = #sorted
	return if n % 2 == 1 then sorted[(n + 1) // 2] else (sorted[n // 2] + sorted[n // 2 + 1]) / 2
end

local function startupRound(mode: string, profileMode: string): { [string]: number }
	local profile = {}
	local scope = Bundle.Scope(host, { Native = if mode == "studio" then "Directive" else false, Profile = profile })
	-- Load the harness first so its own cost stays outside the timed phases.
	local MockNet = scope.Require(testkitModule.MockNet)
	local Loopback = scope.Require(testkitModule.Loopback)
	local sent = 0 -- frame bytes handed to the transport by both sides
	local function counted(seams: any): any
		liveSeams(seams)
		local transport = seams.Transport
		for _, name in { "FireClient", "FireAllClients", "FireServer" } do
			local fire = transport[name]
			transport[name] = function(...)
				for i = 1, select("#", ...) do
					local value = select(i, ...)
					if type(value) == "buffer" then
						sent += buffer.len(value)
					end
				end
				fire(...)
			end
		end
		return seams
	end
	local serverSeams, clientSeams = MockNet.ServerSeams, MockNet.ClientSeams
	MockNet.ServerSeams = function(net)
		return counted(serverSeams(net))
	end
	MockNet.ClientSeams = function(net, player)
		return counted(clientSeams(net, player))
	end
	-- Source rewriting is a host cost. Count it separately for the modules loaded
	-- during this phase.
	local function rewriting(from: number): number
		local seconds = 0
		for i = from, #profile do
			seconds += profile[i].Prepare
		end
		return seconds
	end
	local function step(mock: any)
		MockNet.Step(mock)
		local errors = MockNet.TakeErrors(mock)
		if errors[1] ~= nil then
			error(`check-perf: start-up ({mode}): a sim thread errored: {errors[1]}`, 0)
		end
	end

	ticks = nil
	local p0, t0 = #profile + 1, os.clock()
	local Net = scope.Require(signetModule)
	local bundle = define(Net)
	local p1, t1 = #profile + 1, os.clock()
	-- Probe kernel selection on the real clock, then use fixed ticks for startup
	-- slicing.
	if profileMode == "Off" then
		scope.Require(signetModule.Core.Native).Detect(cpu)
	else
		scope.Require((signetModule:FindFirstChild("Security") or signetModule.Crypto).Select).Detect(cpu)
	end
	ticks = os.clock()
	local sim = Loopback.New(Net, bundle, { Players = 1, Seed = 7, Config = CONFIG, Manual = true, Mode = profileMode })
	local p2, t2 = #profile + 1, os.clock()
	local Runtime = Net._Internal.Runtime
	local player = sim.Players[1]
	local server, client = sim._ServerRuntime, sim._ClientRuntime(player)
	local mock = sim._MockNet
	local readyFrames: number? = nil
	for _ = 1, 600 do
		step(mock)
		if Runtime.IsReady(server, player) and Runtime.IsReady(client, nil) then
			readyFrames = MockNet.Frame(mock)
			break
		end
	end
	local t3 = os.clock()
	assert(readyFrames ~= nil, `check-perf: start-up ({mode}): no handshake within 600 frames`)
	local handshakeBytes = sent
	local result = {
		RequireMs = (t1 - t0 - rewriting(p0) + rewriting(p1)) * 1000,
		EngineMs = (t2 - t1 - rewriting(p1) + rewriting(p2)) * 1000,
		HandshakeMs = (t3 - t2 - rewriting(p2)) * 1000,
		ReadyFrames = readyFrames :: number,
		HandshakeBytes = handshakeBytes,
	}
	result.TotalMs = result.RequireMs + result.EngineMs + result.HandshakeMs
	sim.Destroy()

	-- Measure frames to the first event by broadcasting every frame from Start. The
	-- scope is warm and untimed. The cached probe result lets the whole build use fixed
	-- ticks.
	ticks = os.clock()
	local events =
		Loopback.New(Net, bundle, { Players = 1, Seed = 7, Config = CONFIG, Manual = true, Mode = profileMode })
	local eventMock = events._MockNet
	local first: number? = nil
	events.As(events.Players[1]).Snapshot.On(function()
		if first == nil then
			first = MockNet.Frame(eventMock)
		end
	end)
	for _ = 1, 600 do
		events.Server.Snapshot.FireAll(ENTITIES)
		step(eventMock)
		if first ~= nil then
			break
		end
	end
	assert(first ~= nil, `check-perf: start-up ({mode}): the first event never arrived within 600 frames`)
	result.FirstEventFrames = first :: number
	events.Destroy()
	ticks = nil
	-- Each fresh scope loads a module at most once. Count the src/Security modules it
	-- required this round.
	local cryptoPath = signetModule:GetFullName() .. ".Security."
	local cryptoModules = 0
	for _, entry in profile do
		if string.sub(entry.Name, 1, #cryptoPath) == cryptoPath then
			cryptoModules += 1
		end
	end
	result.CryptoModules = cryptoModules
	return result
end

local PROFILE_MODES = { { Mode = "Integrity", Prefix = "" }, { Mode = "Off", Prefix = "off." } }

local function measureStartup()
	local counts: { [string]: { [number]: boolean } } = {}
	for _, mode in { "interp", "studio" } do
		local times: { [string]: { number } } = {}
		for _ = 1, rounds do
			-- Interleave profiles so load on the machine affects both alike.
			for _, profile in PROFILE_MODES do
				for name, value in startupRound(mode, profile.Mode) do
					local key = profile.Prefix .. name
					if string.sub(name, -2) == "Ms" then
						times[key] = times[key] or {}
						table.insert(times[key], value)
					else
						counts[key] = counts[key] or {}
						counts[key][value] = true
					end
				end
			end
		end
		for name, values in times do
			local prefix, metric = string.match(name, "^(off%.)(.+)$")
			local key = if prefix ~= nil then `{prefix}{mode}.{metric}` else `{mode}.{name}`
			measured.Startup[key] = math.floor(math.min(table.unpack(values)) * 100 + 0.5) / 100
			details.Startup[key] = { Median = math.floor(median(values) * 100 + 0.5) / 100, Samples = values }
		end
	end
	-- Within a profile, frame and byte counts must agree across all rounds in both
	-- interpreted and Studio modes.
	for name, values in counts do
		local list = sortedKeys(values)
		measured.Startup[name] = list[#list]
		if #list > 1 then
			table.insert(
				failures,
				`start-up {name}: rounds disagree ({table.concat(list, ", ")}); it must be exact (Clock.Cpu ticks, seed 7)`
			)
		end
	end
end

-- Sort JSON keys and indent by two spaces to keep --update changes small.
local function encode(value: any, indent: string): string
	if type(value) == "table" then
		local inner = indent .. "  "
		if value[1] ~= nil then
			local items = {}
			for _, item in value do
				table.insert(items, inner .. encode(item, inner))
			end
			return "[\n" .. table.concat(items, ",\n") .. "\n" .. indent .. "]"
		end
		local keys = {}
		for key in value do
			table.insert(keys, key)
		end
		table.sort(keys)
		if #keys == 0 then
			return "{}"
		end
		local items = {}
		for _, key in keys do
			table.insert(items, `{inner}{serde.encode("json", key)}: {encode(value[key], inner)}`)
		end
		return "{\n" .. table.concat(items, ",\n") .. "\n" .. indent .. "}"
	elseif type(value) == "number" then
		if value == math.floor(value) and math.abs(value) < 2 ^ 53 then
			return string.format("%d", value)
		end
		return (string.gsub(string.gsub(string.format("%.2f", value), "0+$", ""), "%.$", ""))
	end
	return serde.encode("json", value)
end

local function load(): any
	if not fs.isFile(budgetsPath) then
		return nil
	end
	return serde.decode("json", fs.readFile(budgetsPath))
end

local DEFAULT_POLICY = {
	AllocationMargin = 0,
	AllocationSlackBytes = 8,
	SendSlackBytes = 0,
	BytesMargin = 0.05, -- fractional margin above baseline HandshakeBytes
	-- Add this slack to ReadyFrames and FirstEventFrames. Zero requires exact counts.
	FrameSlack = 0,
	-- Round the larger of baseline times factor and baseline plus floor up to
	-- TimeRoundMs.
	TimeFactor = 6,
	TimeFloorMs = 150,
	TimeRoundMs = 50,
}

local function budgetFor(policy: any, section: string, key: string, baseline: number): { [string]: number }
	if section == "Allocation" and string.sub(key, -5) == ":send" then
		return { Baseline = baseline, Budget = math.ceil(baseline + (policy.SendSlackBytes or 0)) }
	elseif section == "Allocation" then
		return {
			Baseline = baseline,
			Budget = math.ceil(baseline * (1 + policy.AllocationMargin) + policy.AllocationSlackBytes),
		}
	elseif string.sub(key, -2) == "Ms" then
		local ceiling = math.max(baseline * policy.TimeFactor, baseline + policy.TimeFloorMs)
		return {
			Baseline = baseline,
			Ceiling = math.ceil(ceiling / policy.TimeRoundMs) * policy.TimeRoundMs,
		}
	elseif string.sub(key, -6) == "Frames" then
		return { Baseline = baseline, Budget = baseline + policy.FrameSlack }
	elseif string.sub(key, -7) == "Modules" then
		return { Baseline = baseline, Budget = baseline } -- exact module count
	end
	return { Baseline = baseline, Budget = math.ceil(baseline * (1 + policy.BytesMargin)) }
end

if only ~= "startup" then
	measureAllocation()
end
if only ~= "alloc" then
	measureStartup()
end

local hash = sourceHash()
if jsonPath ~= nil then
	local dir = string.match(jsonPath, "^(.*)/[^/]+$")
	if dir ~= nil and not fs.isDir(dir) then
		fs.writeDir(dir)
	end
	fs.writeFile(jsonPath, encode({
		Source = hash,
		Signet = signetPath,
		Project = project,
		Measured = measured,
		Details = details,
		Notes = notes,
		Lune = _VERSION,
		OS = process.os,
	}, "") .. "\n")
	print(`check-perf: wrote {jsonPath}`)
end

local file = load()
local policy = if file ~= nil and file.Policy ~= nil then file.Policy else DEFAULT_POLICY

if update then
	local out = {
		About = "Budgets of lune/check-perf (the perf step of lune/test-all), written by "
			.. "`lune run lune/check-perf -- --update`. bench/gates/README.md says when and how to update them.",
		Policy = policy,
		Measured = {
			Date = string.sub(DateTime.now():toIsoDate(), 1, 10),
			Source = hash,
			Lune = _VERSION,
			OS = process.os,
			Rounds = rounds,
		},
		Allocation = {},
		Startup = {},
	}
	for _, section in { "Allocation", "Startup" } do
		for key, value in measured[section] do
			out[section][key] = budgetFor(policy, section, key, value)
		end
	end
	local dir = string.match(budgetsPath, "^(.*)/[^/]+$")
	if dir ~= nil and not fs.isDir(dir) then
		fs.writeDir(dir)
	end
	fs.writeFile(budgetsPath, encode(out, "") .. "\n")
	print(`check-perf: wrote {budgetsPath} (source {hash})`)
end

local budgets = (if update then load() else file) or {}
if next(budgets) == nil then
	table.insert(notes, `no budgets file {budgetsPath}: record one with --update`)
end

local tighten: { string } = {}

local function check(section: string, key: string, value: number): (string, string)
	local entry = budgets[section] and budgets[section][key]
	if entry == nil then
		table.insert(failures, `{section} {key}: no budget (run --update and commit the new entry)`)
		return "-", "none  FAIL"
	end
	local limit = entry.Ceiling or entry.Budget
	local status = if value <= limit then "ok" else "FAIL"
	if status == "FAIL" then
		table.insert(
			failures,
			`{section} {key}: {value} > {if entry.Ceiling then "ceiling" else "budget"} {limit} (baseline {entry.Baseline})`
		)
	elseif section == "Allocation" and value < entry.Baseline * 0.9 then
		table.insert(tighten, `{key} {value} (baseline {entry.Baseline})`)
	end
	return tostring(entry.Baseline), `{limit}  {status}`
end

if next(measured.Allocation) ~= nil then
	local margin = `baseline x {1 + policy.AllocationMargin} + {policy.AllocationSlackBytes} B; sends baseline + `
		.. `{policy.SendSlackBytes or 0} B`
	print(`\ncheck-perf: allocation, bytes per steady frame (live-model runtimes, collector idle; budget = {margin})`)
	print(string.format("  %-24s %10s %10s %16s", "scenario.side", "measured", "baseline", "budget"))
	for _, scenario in SCENARIOS do
		local keys = {}
		for _, side in SIDES do
			table.insert(keys, `{scenario.Name}.{side}`)
		end
		if scenario.Send ~= nil then
			table.insert(keys, `{scenario.Name}.{scenario.Send}:send`)
		end
		for _, key in keys do
			local value = measured.Allocation[key]
			if value ~= nil then
				local baseline, limit = check("Allocation", key, value)
				print(string.format("  %-24s %10.1f %10s %16s", key, value, baseline, limit))
			else
				print(string.format("  %-24s %10s", key, "unsteady"))
			end
		end
		local info = details.Allocation[scenario.Name]
		if verbose and info ~= nil then
			local parts = {}
			for _, owner in sortedKeys(info.PerFrame) do
				table.insert(parts, `{owner} {info.PerFrame[owner]}`)
			end
			local where = `window {info.Windows} of sim {info.Attempts}, {info.Heard or "?"} heard per frame`
			print(`      {info.About}; {where}: {table.concat(parts, ", ")}`)
		end
	end
end
if next(measured.Startup) ~= nil then
	print(`\ncheck-perf: start-up, one player in a Loopback sim (fastest of {rounds} rounds; host rewriting excluded)`)
	print(string.format("  %-24s %10s %10s %16s", "mode.metric", "measured", "baseline", "budget"))
	for _, key in sortedKeys(measured.Startup) do
		local value = measured.Startup[key]
		local baseline, limit = check("Startup", key, value)
		print(string.format("  %-24s %10s %10s %16s", key, tostring(value), baseline, limit))
	end
end

for _, note in notes do
	print("  note: " .. note)
end
if #tighten > 0 and not update then
	print(`  more than 10% below baseline: {table.concat(tighten, "; ")} (lock the gain in with --update)`)
end
if #failures > 0 then
	for _, failure in failures do
		print("  " .. failure)
	end
	print("check-perf: FAIL (bench/gates/README.md: fix the regression, or record an intended change with --update)")
	process.exit(1)
end
print(`check-perf: PASS (source {hash})`)
