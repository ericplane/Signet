--!nonstrict
-- Measures delivery in frames and memory per player and define in loopback simulations.
-- Run `lune run lune/check-loopback [--only=frames|memory] [--memmode=Integrity|Off]
-- [--tree=.] [--verbose] [--json=out.json] [--update --reason="..."]
-- [--baseline=bench/gates/loopback.json]`.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Bundle = require("./bundle")
local PerfSuite = require("./lib/PerfSuite")
local Ledger = require("./lib/Ledger")
local args = require("./lib/Args")()

local GATE = "loopback"
local tree = "."
local only: string? = nil
local update, verbose = false, false
local reason: string? = nil
local jsonPath: string? = nil
local baselinePath = Ledger.FILES.loopback
local ballastMb = 256
local MEMMODES = { "Integrity", "Off" }
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	if key == "memmode" then
		assert(value == "Integrity" or value == "Off", "--memmode must be Integrity or Off")
		MEMMODES = { value }
	elseif key == "only" then
		assert(value == "frames" or value == "memory", "--only must be frames or memory")
		only = value
	elseif key == "tree" then
		tree = value
	elseif key == "update" then
		update = true
	elseif key == "reason" then
		reason = value
	elseif key == "verbose" then
		verbose = true
	elseif key == "json" then
		jsonPath = value
	elseif key == "baseline" then
		baselinePath = value
	elseif key == "ballast" then
		ballastMb = assert(tonumber(value), "--ballast must be a number (MB)")
	else
		error(
			`unknown argument {arg} (use --only= --memmode= --tree= --verbose --json= --update --reason= --baseline=)`
		)
	end
end
assert(not (update and only ~= nil), "--update measures everything: drop --only")
assert(not (update and #MEMMODES < 2), "--update measures everything: drop --memmode")
Ledger.RequireReason(GATE, update, reason)

local started = os.clock()
local host = PerfSuite.Host(tree, ".")
local signetModule = host.Game.ReplicatedStorage.Packages.Signet
local testkitModule = host.Game.ReplicatedStorage.DevPackages.SignetTest
local source = PerfSuite.TreeHash(tree)

-- Use the benchmark place's RelaxLimits settings as in lune/check-perf so pacing cannot
-- delay delivery.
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

-- Every simulated Clock.Cpu reads os.clock until ticks is set. Each read then adds one
-- microsecond, as in lune/check-perf.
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

-- MockNet's probe and the wrappers below attribute allocations to their owners during
-- each join.
local count = collectgarbage
local OWNERS = { "server", "client", "others", "mock", "harness" }
local owned: { [string]: number } = {}
for _, owner in OWNERS do
	owned[owner] = 0
end
local currentOwner, ownedMark = "harness", 0
local function enter(owner: string): string
	local now = count("count")
	owned[currentOwner] += now - ownedMark
	ownedMark = now
	local previous = currentOwner
	currentOwner = owner
	return previous
end
local joiningEndpoint: any = nil
local expectJoin = false
-- A MockNet without Probe cannot charge any server callbacks.
local serverEntries = 0
local PROBE = {
	Enter = function(endpoint: any, _kind: string): string
		local owner = "mock"
		if endpoint ~= nil then
			if endpoint.Realm == "Server" then
				serverEntries += 1
			end
			owner = if endpoint.Realm == "Server"
				then "server"
				elseif endpoint == joiningEndpoint then "client"
				else "others"
		end
		return enter(owner)
	end,
	Leave = function(previous: string)
		enter(previous)
	end,
}

-- Give each run a fresh scope with Studio checks off and Clock.Cpu set to cpu. Run the
-- kernel probe on the real clock before switching to ticks.
local function freshScope(profileMode: string): (any, any, any)
	local scope = Bundle.Scope(host, { Native = false })
	local MockNet = scope.Require(testkitModule.MockNet)
	local Loopback = scope.Require(testkitModule.Loopback)
	local Net = scope.Require(signetModule)
	local serverSeams, clientSeams = MockNet.ServerSeams, MockNet.ClientSeams
	local function live(seams)
		seams.Host.IsStudio = false
		seams.Clock.Cpu = cpu
		-- Roblox copies remote arguments outside the Luau heap. Charge those copies to
		-- the mock.
		local transport = seams.Transport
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
	MockNet.ServerSeams = function(net)
		return live(serverSeams(net))
	end
	MockNet.ClientSeams = function(net, player)
		if expectJoin then
			expectJoin = false
			joiningEndpoint = net.Conns[player].Endpoint -- joining client's work
		end
		return live(clientSeams(net, player))
	end
	-- Loopback constructs the joining runtime itself. Charge that work to the client.
	local Runtime = Net._Internal.Runtime
	for _, name in { "New", "Register", "Start" } do
		local original = Runtime[name]
		Runtime[name] = function(first, ...)
			local previous = enter(if first.Realm == "Server" then "server" else "client")
			local a, b = original(first, ...)
			enter(previous)
			return a, b
		end
	end
	ticks = nil
	if profileMode == "Off" then
		scope.Require(signetModule.Core.Native).Detect(cpu)
	else
		scope.Require((signetModule:FindFirstChild("Security") or signetModule.Crypto).Select).Detect(cpu)
	end
	return Net, MockNet, Loopback
end

local measured = { Frames = {}, Memory = {} }
local failures: { string } = {}
local notes: { string } = {}

local function step(MockNet: any, mock: any)
	MockNet.Step(mock)
	local errors = MockNet.TakeErrors(mock)
	if errors[1] ~= nil then
		error(`check-loopback: a sim thread errored: {errors[1]}`, 0)
	end
end

local function defineFrames(Net: any): any
	local t = Net.T
	return Net.Define("FrameGate", {
		Reliable = Net.ToClient(t.U16),
		Always = Net.ToClient(t.U16, { Broadcast = "Always" }),
		Unreliable = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
		Latest = Net.ToClient(t.Struct({ id = t.U16, v = t.U16 }), { Delivery = "Latest", LatestKey = "id" }),
		Bulk = Net.ToClient(t.U16, { Priority = "Bulk" }),
		Value = Net.Value(t.U16),
		DeltaValue = Net.Value(t.Map(t.U16, t.U16, 64), { Delta = true }),
		Up = Net.ToServer(t.U16),
		UpUnreliable = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
		-- selene: allow(unused_variable) -- the signature names the tuple argument
		UpHot = Net.ToServerArgs(function(v: number) end, { Hot = true })(t.U16),
		Echo = Net.Call(t.U16, t.U16),
	}, { Audience = "Everyone" })
end

type DeliveryCase = { Name: string, Send: (ctx: any, token: number) -> () }
local DELIVERY: { DeliveryCase } = {
	{
		Name = "S2C Reliable Fire",
		Send = function(ctx, token)
			ctx.S.Reliable.Fire(ctx.Player, token)
		end,
	},
	{
		Name = "S2C Reliable FireAll (Broadcast Auto)",
		Send = function(ctx, token)
			ctx.S.Reliable.FireAll(token)
		end,
	},
	{
		Name = "S2C Reliable FireAll (Broadcast Always)",
		Send = function(ctx, token)
			ctx.S.Always.FireAll(token)
		end,
	},
	{
		Name = "S2C Unreliable Fire",
		Send = function(ctx, token)
			ctx.S.Unreliable.Fire(ctx.Player, token)
		end,
	},
	{
		Name = "S2C Latest FireAll (LatestKey)",
		Send = function(ctx, token)
			ctx.S.Latest.FireAll({ id = 1, v = token })
		end,
	},
	{
		Name = "S2C Reliable Fire, Priority Bulk",
		Send = function(ctx, token)
			ctx.S.Bulk.Fire(ctx.Player, token)
		end,
	},
	{
		Name = "S2C Value Set",
		Send = function(ctx, token)
			ctx.S.Value.Set(token)
		end,
	},
	{
		Name = "S2C Value Set (Delta map)",
		Send = function(ctx, token)
			ctx.S.DeltaValue.Set({ [1] = token, [2] = 7 })
		end,
	},
	{
		Name = "C2S Reliable Fire",
		Send = function(ctx, token)
			ctx.C.Up.Fire(token)
		end,
	},
	{
		Name = "C2S Unreliable Fire",
		Send = function(ctx, token)
			ctx.C.UpUnreliable.Fire(token)
		end,
	},
	{
		Name = "C2S Hot tuple Fire",
		Send = function(ctx, token)
			ctx.C.UpHot.Fire(token)
		end,
	},
	{
		Name = "C2S Call round trip",
		Send = function(ctx, token)
			ctx.MockNet.Spawn(ctx.Mock, function()
				local reply = ctx.C.Echo.Invoke(token)
				ctx.Heard(reply)
			end)
		end,
	},
}

local function measureFrames()
	for _, profileMode in { "Integrity", "Off" } do
		local Net, MockNet, Loopback = freshScope(profileMode)
		local bundle = defineFrames(Net)
		ticks = 1000 -- same initial CPU clock for every simulation
		local sim = Loopback.New(Net, bundle, { Players = 1, Seed = 7, Config = CONFIG, Mode = profileMode })
		local player = sim.Players[1]
		local S, C = sim.Server, sim.As(player)
		local mock = sim._MockNet
		local expected: number? = nil
		local heardAt: number? = nil
		local function heard(value: any)
			if expected ~= nil and value == expected and heardAt == nil then
				heardAt = MockNet.Frame(mock)
			end
		end
		C.Reliable.On(heard)
		C.Always.On(heard)
		C.Unreliable.On(heard)
		C.Latest.On(function(rec)
			heard(rec.v)
		end)
		C.Bulk.On(heard)
		C.Value.Observe(heard)
		C.DeltaValue.Observe(function(map)
			heard(map and map[1])
		end)
		S.Up.On(function(_player, v)
			heard(v)
		end)
		S.UpUnreliable.On(function(_player, v)
			heard(v)
		end)
		S.UpHot.On(function(_player, v)
			heard(v)
		end)
		S.Echo.Handle(function(_player, v)
			return v
		end)
		local ctx = { S = S, C = C, Player = player, Mock = mock, MockNet = MockNet, Heard = heard }
		for _ = 1, 10 do
			step(MockNet, mock)
		end
		local token = 100
		for _, case in DELIVERY do
			local counts = {}
			for quiet = 0, 2 do
				-- Let acknowledgements and flushes from the previous delivery settle.
				-- Try three different phases.
				for _ = 1, quiet + 3 do
					step(MockNet, mock)
				end
				token += 1
				expected, heardAt = token, nil
				local sentAt = MockNet.Frame(mock)
				case.Send(ctx, token)
				for _ = 1, 60 do
					step(MockNet, mock)
					if heardAt ~= nil then
						break
					end
				end
				if heardAt == nil then
					table.insert(failures, `frames {profileMode} {case.Name}: not delivered within 60 frames`)
					table.insert(counts, -1)
				else
					table.insert(counts, (heardAt :: number) - sentAt)
				end
				expected = nil
			end
			local key = `{profileMode}: {case.Name}`
			measured.Frames[key] = table.concat(counts, "/")
		end
		sim.Destroy()
		ticks = nil
	end
end

local function defineGate(Net: any, name: string): any
	local t = Net.T
	local Entity = t.Struct({ id = t.U16, pos = t.Vector3(), hp = t.U8, alive = t.Bool })
	return Net.Define(name, {
		Snapshot = Net.ToClient(t.Array(Entity, 128), { Broadcast = "Always" }),
		Notice = Net.ToClientArgs(function(_code: number, _value: number) end)(t.U8, t.F32),
		Input = Net.ToServerArgs(
			function(_code: number, _value: number) end,
			{ Hot = true, RateLimit = { PerSecond = 600, Burst = 65535 } }
		)(t.U8, t.F32),
	}, { Audience = "Everyone" })
end

local ENTITIES = table.create(40)
for i = 1, 40 do
	ENTITIES[i] = { id = i, pos = vector.create(i, -i, i * 0.5), hp = i % 100, alive = i % 2 == 0 }
end

-- Neither measured join falls at a player count of 2^k + 1.
local SCALE_FROM, SCALE_AT = 6, 20

local function perPlayer(name: string, profileMode: string, keep: { any }?): { number }
	local Net, MockNet, Loopback = freshScope(profileMode)
	local bundle = defineGate(Net, name)
	ticks = 1000 -- same initial CPU clock for every simulation
	local sim = Loopback.New(Net, bundle, { Players = 1, Seed = 7, Config = CONFIG, Mode = profileMode })
	local mock = sim._MockNet
	local first = sim.Players[1]
	sim.As(first).Snapshot.On(function() end)
	sim.As(first).Notice.On(function() end)
	sim.Server.Input.On(function() end)
	for i = 1, 30 do
		sim.Server.Snapshot.FireAll(ENTITIES)
		sim.Server.Notice.FireAll(i % 200, 0.5)
		sim.As(first).Input.Fire(i % 200, 0.25)
		step(MockNet, mock)
	end
	for _ = 1, 60 do
		step(MockNet, mock)
	end
	mock.Probe = PROBE
	local totals, servers, clients = {}, {}, {}
	local function join()
		-- Allocating throwaway buffers can start a collection that reaches into the
		-- measurement. Retry when simulations disagree.
		enter("harness")
		for _, owner in OWNERS do
			owned[owner] = 0
		end
		local before = count("count")
		expectJoin = true
		sim.AddPlayer()
		assert(not expectJoin and joiningEndpoint ~= nil, "check-loopback: the joining player's seams were not built")
		for _ = 1, 60 do
			step(MockNet, mock)
		end
		local after = count("count")
		enter("harness")
		joiningEndpoint = nil
		assert(
			serverEntries > 0,
			"check-loopback: MockNet has no Probe seam (testkit/MockNet.luau): no server work was charged"
		)
		table.insert(totals, math.floor((after - before) * 1024 + 0.5))
		table.insert(servers, math.floor(owned.server * 1024 + 0.5))
		table.insert(clients, math.floor(owned.client * 1024 + 0.5))
	end
	for _ = 2, SCALE_FROM do
		join()
	end
	for _ = SCALE_FROM + 1, SCALE_AT - 1 do
		sim.AddPlayer()
	end
	for _ = 1, 60 do
		-- Let the extra joins settle so player 20 starts idle like player 6.
		step(MockNet, mock)
	end
	join()
	mock.Probe = nil
	if keep ~= nil then
		-- Keeping the warm-up simulation alive keeps its join strings interned.
		table.insert(keep, sim)
	else
		sim.Destroy()
	end
	ticks = nil
	local out = {}
	for _, list in { totals, servers, clients } do
		for _, bytes in list do
			table.insert(out, bytes)
		end
	end
	return out
end

-- Measures bytes from defining `n` Duplex events through one player's handshake and 60
-- idle frames.
local function defineCost(prefix: string, n: number, profileMode: string): number
	local Net, MockNet, Loopback = freshScope(profileMode)
	local t = Net.T
	-- As in perPlayer, avoid starting a collection before measuring.
	local before = count("count")
	local defs = {}
	for i = 1, n do
		defs[string.format("%s%03d", prefix, i)] = Net.Duplex({ a = t.U16, b = t.F32 })
	end
	local bundle = Net.Define(prefix .. "Mem", defs, { Audience = "Everyone" })
	ticks = 1000 -- same initial CPU clock for every simulation
	local sim = Loopback.New(Net, bundle, { Players = 1, Seed = 7, Config = CONFIG, Mode = profileMode })
	for _ = 1, 60 do
		step(MockNet, sim._MockNet)
	end
	local bytes = math.floor((count("count") - before) * 1024 + 0.5)
	sim.Destroy()
	ticks = nil
	return bytes
end

local function faceCost(prefix: string, n: number, profileMode: string): number
	local Net, MockNet, Loopback = freshScope(profileMode)
	local t = Net.T
	local defs, names = {}, table.create(n)
	for i = 1, n do
		local name = string.format("%s%03d", prefix, i)
		defs[name] = Net.ToClient(t.U8)
		names[i] = name
	end
	local bundle = Net.Define(prefix .. "Face", defs, { Audience = "Everyone" })
	ticks = 1000 -- same initial CPU clock for every simulation
	local sim = Loopback.New(Net, bundle, { Players = 1, Seed = 7, Config = CONFIG, Mode = profileMode })
	for _ = 1, 60 do
		step(MockNet, sim._MockNet)
	end
	local server, keep = sim.Server, table.create(n)
	local before = count("count")
	for i, name in names do
		keep[i] = server[name]
	end
	local bytes = math.floor((count("count") - before) * 1024 + 0.5)
	sim.Destroy()
	ticks = nil
	return bytes
end

local function measureMemory()
	local ballast = table.create(ballastMb)
	for i = 1, ballastMb do
		ballast[i] = buffer.create(1048576)
	end
	-- Repeat until consecutive measurements agree so a collection cannot set the
	-- baseline.
	local function close(x: number, y: number?): boolean
		return y ~= nil and math.abs(x - y) <= Ledger.MemoryLimit(math.abs(x)) - math.abs(x)
	end
	local function agreed(what: string, measure: (attempt: number) -> any, same: (a: any, b: any) -> boolean): any
		local previous = nil
		local seen = {}
		for attempt = 1, 6 do
			local value = measure(attempt)
			table.insert(seen, value)
			if verbose then
				print(`  {what} sim {attempt}: {if type(value) == "table" then table.concat(value, ",") else value}`)
			end
			if previous ~= nil and same(previous, value) then
				return value
			end
			previous = value
		end
		local shown = {}
		for _, value in seen do
			table.insert(shown, if type(value) == "table" then table.concat(value, ",") else tostring(value))
		end
		table.insert(
			failures,
			`memory {what}: no two measurements in a row agree ({table.concat(shown, " / ")}): not steady`
		)
		return previous
	end
	for _, profileMode in MEMMODES do
		local prefix = if profileMode == "Off" then "Off: " else ""
		-- Keep the warm-up sim alive so shared caches stay warm throughout the
		-- measurement.
		local warm = {}
		perPlayer("MemGate@", profileMode, warm)
		local a = agreed(`{prefix}per player`, function(attempt: number)
			return perPlayer("MemGate" .. string.char(64 + attempt), profileMode)
		end, function(x, y)
			for i, value in x do
				if not close(value, y[i]) then
					return false
				end
			end
			return #x == #y
		end)
		-- Each list of total, server or client measurements covers players 2 through
		-- SCALE_FROM followed by SCALE_AT.
		local per = SCALE_FROM -- joins per list
		local total = 0
		for i = 1, per do
			local who = if i < per then i + 1 else SCALE_AT
			local bytes, server, client = a[i], a[per + i], a[2 * per + i]
			if i < per then
				measured.Memory[`{prefix}per player: join of player {who}`] = bytes
				total += bytes
			end
			measured.Memory[`{prefix}per player: server, join of player {who}`] = server
			measured.Memory[`{prefix}per player: client, join of player {who}`] = client
		end
		measured.Memory[`{prefix}per player: mean of players 2-6`] = math.floor(total / (per - 1) + 0.5)
		for side, offset in { server = per, client = 2 * per } do
			local from, at = a[offset + per - 1], a[offset + per]
			if at > from then
				table.insert(
					failures,
					`memory {prefix}per player: the {side}'s join of player {SCALE_AT} allocates {at} B, player`
						.. ` {SCALE_FROM}'s {from} B: a join must not cost more with more players present (exact)`
				)
			end
		end

		-- Give Off distinct names. Reusing interned Integrity strings before collection
		-- would undercount Off's allocations.
		local off = profileMode == "Off"
		local d1 = agreed(`{prefix}per definition`, function(attempt: number)
			local big = defineCost((if off then "P" else "D") .. string.char(64 + attempt), 100, profileMode)
			local small = defineCost((if off then "Q" else "E") .. string.char(64 + attempt), 10, profileMode)
			return math.floor((big - small) / 90 + 0.5)
		end, close)
		measured.Memory[prefix .. "per definition: Duplex { a u16, b f32 }, server + client"] = d1
		local f1 = agreed(`{prefix}per server face`, function(attempt: number)
			local big = faceCost("F" .. string.char(64 + attempt), 100, profileMode)
			local small = faceCost("G" .. string.char(64 + attempt), 10, profileMode)
			return math.floor((big - small) / 90 + 0.5)
		end, close)
		measured.Memory[prefix .. "per server face: ToClient u8, built on first access"] = f1
		for _, sim in warm do
			sim.Destroy()
		end
	end
	table.clear(ballast)
end

if only ~= "memory" then
	measureFrames()
end
if only ~= "frames" then
	measureMemory()
end

local baseline = if fs.isFile(baselinePath) then serde.decode("json", fs.readFile(baselinePath)) else nil

if update then
	local out = {
		About = "Baselines of lune/check-loopback (the loopback step of lune/test-all), written by "
			.. '`lune run lune/check-loopback -- --update --reason="..."`. Frames: exact (three phases per mode). Memory: '
			.. "bytes, budget = baseline + the noise band (64 B or 0.2 %, the larger). bench/gates/README.md.",
		Source = source,
		Lune = _VERSION,
		Frames = measured.Frames,
		Memory = measured.Memory,
	}
	PerfSuite.WriteJson(baselinePath, out)
	Ledger.Append(GATE, baselinePath, source, reason)
	baseline = out
end

local lower: { string } = {}
if baseline == nil then
	table.insert(failures, `no baseline {baselinePath}: record one with --update --reason="..."`)
	baseline = { Frames = {}, Memory = {} }
end

local function frameList(text: string): { number }
	local out = {}
	for n in string.gmatch(text, "-?%d+") do
		table.insert(out, tonumber(n) :: number)
	end
	return out
end

if next(measured.Frames) ~= nil then
	print(`check-loopback: frames from send to delivery (sent 3 / 4 / 5 frames after the previous one; exact)`)
	print(string.format("  %-58s %10s %10s", "profile: delivery mode", "measured", "baseline"))
	local keys = {}
	for key in measured.Frames do
		table.insert(keys, key)
	end
	table.sort(keys)
	for _, key in keys do
		local now = measured.Frames[key]
		local base = baseline.Frames and baseline.Frames[key]
		local status = "ok"
		if base == nil then
			status = "no baseline"
			table.insert(failures, `frames {key}: no baseline (--update --reason="..." records it)`)
		else
			local a, b = frameList(now), frameList(base)
			local worse, better = false, false
			for i = 1, math.max(#a, #b) do
				local x, y = a[i] or math.huge, b[i] or -1
				if x > y or x < 0 then
					worse = true
				elseif x < y then
					better = true
				end
			end
			if worse then
				status = "FAIL"
				table.insert(failures, `frames {key}: {now}, baseline {base} (a delivery takes more frames)`)
			elseif better then
				status = "fewer"
				table.insert(lower, `frames {key} {now} (baseline {base})`)
			end
		end
		print(string.format("  %-58s %10s %10s  %s", key, now, tostring(base or "-"), status))
	end
end

if next(measured.Memory) ~= nil then
	print(`\ncheck-loopback: Lua memory, bytes (collector idle; budget = baseline + the noise band: 64 B or 0.2 %)`)
	print(string.format("  %-58s %10s %10s %10s", "measure", "measured", "baseline", "budget"))
	local keys = {}
	for key in measured.Memory do
		table.insert(keys, key)
	end
	table.sort(keys)
	for _, key in keys do
		local now = measured.Memory[key]
		local base = baseline.Memory and baseline.Memory[key]
		local status, budget = "ok", "-"
		if base == nil then
			status = "no baseline"
			table.insert(failures, `memory {key}: no baseline (--update --reason="..." records it)`)
		else
			local limit = Ledger.MemoryLimit(base)
			budget = tostring(limit)
			if now > limit then
				status = "FAIL"
				table.insert(
					failures,
					`memory {key}: {now} B > budget {limit} (baseline {base}, + {now - base} B; a raise needs --update --reason=)`
				)
			elseif now < base - (limit - base) then -- below the noise band
				status = "lower"
				table.insert(lower, `memory {key} {now} (baseline {base})`)
			elseif now ~= base then
				status = string.format("ok (%+d B, noise)", now - base)
			end
		end
		print(string.format("  %-58s %10d %10s %10s  %s", key, now, tostring(base or "-"), budget, status))
	end
end

if jsonPath ~= nil then
	PerfSuite.WriteJson(jsonPath, { Source = source, Measured = measured, Notes = notes })
end
for _, note in notes do
	print("  note: " .. note)
end
if #lower > 0 and not update then
	print(`  better than the baseline: {table.concat(lower, "; ")}`)
	print('  lock the gain in: lune run lune/check-loopback -- --update --reason="..." (bench/gates/README.md)')
end
local seconds = math.floor((os.clock() - started) * 10) / 10
if #failures > 0 then
	for _, failure in failures do
		print("  " .. failure)
	end
	print(`check-loopback: FAIL ({seconds} s; bench/gates/README.md)`)
	process.exit(1)
end
print(`check-loopback: PASS (source {source}, {seconds} s)`)
