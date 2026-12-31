--!nonstrict
-- These timings use the benchmark place's definitions for sends.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- lune/bench-run --set=Mode=Off (absent elsewhere)
local settings = (_G :: any).SignetBench or {}
local MODE = settings.Mode or "Integrity"

-- These limits match RelaxLimits in bench/src/Server/SignetConfig.luau.
local RELAX = {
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
			RpcInFlightTotal = 64,
		},
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
		BacklogSoft = 8388608,
		BacklogHard = 33554432,
		MemoryCeiling = 67108864,
		-- After about 100 bursts, listeners would exhaust the default handler budget of
		-- 2 ms/s and delay later frames. Raise it as the benchmark
		-- place does in RelaxLimits.
		HandlerCpu = { PerSecond = 0.1, Burst = 2.5 },
	},
}

local MANY = 100
local BURST = 1000
local RECORDS = 2000
local CHURN = 20
local CROWD = 150
local CALLERS = 4
local SHOUTS = 20

local function defineAll(Net)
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
	local raised = { PerSecond = 65535, Burst = 65535 }
	local bench = Net.Define("Bench", {
		Entities = Net.ToClient(t.Array(Entity, 128), { Broadcast = "Always" }),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments
		Small = Net.ToServerArgs(function(code: number, value: number) end, { Hot = true, RateLimit = raised })(
			t.U8,
			t.F32
		),
		Echo = Net.Call(t.U32, t.U32, { RateLimit = raised, InFlight = 16 }),
	}, { Audience = "Everyone" })
	local manyDefs = {}
	for i = 1, MANY do
		manyDefs[string.format("Event%03d", i)] = Net.Duplex({ a = t.U16, b = t.F32 })
	end
	local many = Net.Define("BenchMany", manyDefs, { Audience = "Everyone" })
	-- Use only the definitions supported by the reference build when
	-- comparing the same workload.
	local function crowd()
		return Net.ToClient(
			t.Struct({ id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle }),
			{ Delivery = "Latest", LatestKey = "id" }
		)
	end
	local ok, state = pcall(Net.Define, "BenchState", {
		Crowd = crowd(),
		Records = Net.Value(
			t.Map(t.U16, t.Struct({ count = t.U16, level = t.U8, equipped = t.Bool }), 4096),
			{ Delta = true }
		),
	}, { Audience = "Everyone" })
	local records = ok
	if not ok then
		ok, state = pcall(Net.Define, "BenchState", { Crowd = crowd() }, { Audience = "Everyone" })
	end
	local shout = Net.Define("BenchUnreliable", {
		Down = Net.ToClient(t.Struct({ a = t.U16, b = t.F32 }), { Delivery = "Unreliable" }),
		Up = Net.ToServer(t.Struct({ a = t.U16, b = t.F32 }), { Delivery = "Unreliable", RateLimit = raised }),
	}, { Audience = "Everyone" })
	return bench, many, if ok then state else nil, shout, records
end

local function lcg(seed: number): () -> number
	local x = seed
	return function(): number
		x = (x * 1103515245 + 12345) % 2147483648
		return x / 2147483648
	end
end

local function entities(rand: () -> number, count: number, epoch: number)
	local list = table.create(count)
	for i = 1, count do
		list[i] = {
			id = if i == 1 then epoch else 1000 + i,
			pos = Vector3.new(rand() * 1000 - 500, rand() * 200, rand() * 1000 - 500),
			rot = Vector3.new(rand() * 3 - 1.5, rand() * 6 - 3, rand() * 0.6 - 0.3),
			hp = math.floor(rand() * 100),
			alive = rand() < 0.9,
			crouching = rand() < 0.2,
			sprinting = rand() < 0.4,
			grounded = rand() < 0.7,
		}
	end
	return list
end

-- Average the middle 80% of samples as Integration/CallPath.bench does.
local function trimmed(list: { number }, n: number): number
	local sorted = table.move(list, 1, n, 1, table.create(n))
	table.sort(sorted)
	local from, to = n // 10 + 1, n - n // 10
	local sum = 0
	for i = from, to do
		sum += sorted[i]
	end
	return sum / (to - from + 1)
end

local function setup(require, _mode)
	local Pkg = ReplicatedStorage.Packages.Signet
	local Net = require(Pkg)
	local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
	local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
	local Flush = require(Pkg.Sched.Flush)
	local Client = require(Pkg.Session.Client)
	local Gate = require(Pkg.Gate.Gate)
	local Bank = require(Pkg.Gate.Bank)
	local Defaults = require(Pkg.Core.Defaults)
	local bench, many, state, shout, hasRecords = defineAll(Net)
	local config: any = RELAX
	if Defaults.Config.Server.ShieldCpu ~= nil then
		-- Disable the inbound shield to isolate the send cost.
		config = { Server = table.clone(RELAX.Server) }
		config.Server.ShieldCpu = math.huge
	end
	local defines: { any } = { many, shout }
	if state then
		table.insert(defines, state)
	end
	local sim =
		SignetTest.Loopback(bench, { Players = 1, Seed = 7, Mode = MODE, Config = config, Defines = defines :: any })
	local player = sim.Players[1]
	local S, C = sim.Server, sim.As(player)
	local SM, CM = sim.ServerOf(many), sim.AsOf(many, player)
	local SZ, CZ = if state then sim.ServerOf(state) else nil, if state then sim.AsOf(state, player) else nil
	local SU, CU = sim.ServerOf(shout), sim.AsOf(shout, player)
	local srt = sim._ServerRuntime
	local mock = sim._MockNet
	local heard = 0
	local function listener()
		heard += 1
	end
	C.Entities.On(listener)
	S.Small.On(listener)
	CU.Down.On(listener)
	SU.Up.On(listener)
	S.Echo.Handle(function(_player, n: number)
		return n
	end)
	local crowdHeard = 0
	if CZ then
		CZ.Crowd.On(function()
			crowdHeard += 1
		end)
	end
	local manyServer, manyClient = table.create(MANY), table.create(MANY)
	for i = 1, MANY do
		local name = string.format("Event%03d", i)
		manyServer[i], manyClient[i] = SM[name], CM[name]
		manyServer[i].On(listener)
		manyClient[i].On(listener)
	end
	local observed = 0
	if CZ and hasRecords then
		CZ.Records.Observe(function()
			observed += 1
		end)
	end
	sim.Step(5)

	local function frame()
		MockNet.Step(mock)
		local errors = MockNet.TakeErrors(mock)
		if errors[1] ~= nil then
			error(`Hot.bench: a sim thread errored: {errors[1]}`, 0)
		end
	end

	-- Measure the module functions called by the flush thread and the client's
	-- transport handler.
	local crt = sim._ClientRuntime(player)
	local probe = { Flush = false, ClientFlush = false, Receive = false, Seconds = 0, Runs = 0 }
	local realHeartbeat = Flush.Heartbeat
	Flush.Heartbeat = function(rt, dt)
		if (probe.Flush and rt == srt) or (probe.ClientFlush and rt == crt) then
			local t0 = os.clock()
			realHeartbeat(rt, dt)
			probe.Seconds += os.clock() - t0
			probe.Runs += 1
			return
		end
		realHeartbeat(rt, dt)
	end
	-- Watch all client lanes because delta values arrive on the player's reliable lane
	-- and snapshots on the broadcast lane.
	for _, name in { "OnR", "OnU", "OnB", "OnV" } do
		local real = Client[name]
		if real == nil then
			continue
		end
		Client[name] = function(rt, ...)
			if probe.Receive then
				local t0 = os.clock()
				real(rt, ...)
				probe.Seconds += os.clock() - t0
				probe.Runs += 1
				return
			end
			real(rt, ...)
		end
	end

	-- While kept.On is set, hold the client's sealed R frames
	-- for the burst receive case.
	local transport = crt.Transport
	local kept = { On = false }
	local fire = transport.FireServer
	transport.FireServer = function(lane, sealed, ...)
		if lane == "R" and kept.On then
			table.insert(kept, sealed)
			return
		end
		return fire(lane, sealed, ...)
	end

	local rand = lcg(11)
	local snapshots = {}
	for _, count in { 20, 60, 100 } do
		snapshots[count] = {
			entities(rand, count, 1),
			entities(rand, count, 2),
			entities(rand, count, 3),
			entities(rand, count, 4),
		}
	end
	local records = {}
	for id = 1, RECORDS do
		records[id] =
			{ count = math.floor(rand() * 1000), level = 1 + math.floor(rand() * 99), equipped = rand() < 0.2 }
	end
	if SZ and hasRecords then
		SZ.Records.Set(records)
	end
	for _ = 1, 4 do
		frame()
	end

	-- Move the S12 crowd before each send so the timings exclude
	-- updates to entity state.
	local crowd = table.create(CROWD)
	for i = 1, CROWD do
		crowd[i] = {
			id = i,
			seq = 0,
			pos = Vector3.new(rand() * 1000 - 500, rand() * 200, rand() * 1000 - 500),
			yaw = rand() * 6 - 3,
		}
	end
	local crowdTick = 0

	local samples = table.create(4096, 0)
	local st = {
		Heard = function(): number
			return heard
		end,
		-- The lune/check-perfgate self-test needs access to the simulation.
		Sim = sim,
	}

	--- Times one call per iteration and leaves gap frames between calls.
	function st.Send(n: number, gap: number, send: (i: number) -> ())
		for i = 1, n do
			local t0 = os.clock()
			send(i)
			samples[i] = os.clock() - t0
			for _ = 1, gap do
				frame()
			end
		end
		return trimmed(samples, n) * n
	end

	--- Times a batch with one pair of clock readings, divides by the call count and
	--- advances one frame.
	function st.Batch(n: number, calls: number, send: (i: number, k: number) -> ())
		for i = 1, n do
			local t0 = os.clock()
			for k = 1, calls do
				send(i, k)
			end
			samples[i] = (os.clock() - t0) / calls
			frame()
		end
		return trimmed(samples, n) * n
	end

	--- Runs before(i) outside the timer, then advances up to 4 frames until the
	--- selected function runs. Times every call to that function.
	function st.Probed(n: number, field: string, before: (i: number) -> ())
		for i = 1, n do
			before(i)
			probe.Seconds, probe.Runs = 0, 0
			probe[field] = true
			for _ = 1, 4 do
				frame()
				if probe.Runs > 0 then
					break
				end
			end
			probe[field] = false
			assert(probe.Runs > 0, `the probed {field} never ran`)
			samples[i] = probe.Seconds
		end
		return trimmed(samples, n) * n
	end

	function st.Snapshot(count: number, i: number)
		S.Entities.FireAll(snapshots[count][i % 4 + 1])
	end

	function st.ManyServer(index: number, a: number)
		manyServer[(index - 1) % MANY + 1].FireAll({ a = a, b = 0.5 })
	end

	function st.ManyClient(index: number, a: number)
		manyClient[(index - 1) % MANY + 1].Fire({ a = a, b = 0.5 })
	end

	-- Before Set, change one field in each of 20 records. Use fresh tables as the
	-- benchmark adapter's SendRecords does.
	local churn = 0
	function st.Churn()
		for _ = 1, CHURN do
			churn = churn % RECORDS + 97
			local id = (churn % RECORDS) + 1
			local old = records[id]
			records[id] = { count = (old.count + 1) % 65536, level = old.level, equipped = old.equipped }
		end
	end
	function st.SetRecords()
		assert(SZ and hasRecords, "this tree has no delta values (Net.Value Delta)")
		SZ.Records.Set(records)
	end
	function st.PatchRecords()
		assert(SZ and hasRecords and SZ.Records.Patch, "this tree has no Net.Value Patch")
		local patch = {}
		for _ = 1, CHURN do
			churn = churn % RECORDS + 97
			local id = (churn % RECORDS) + 1
			local old = records[id]
			local entry = { count = (old.count + 1) % 65536, level = old.level, equipped = old.equipped }
			records[id] = entry
			patch[id] = entry
		end
		SZ.Records.Patch(patch)
	end

	--- Sends BURST client events in one frame for S7. Advances frames until the server
	--- receives all of them.
	function st.BurstSend(n: number)
		local small = C.Small
		for i = 1, n do
			local before = heard
			local t0 = os.clock()
			for k = 1, BURST do
				small.Fire(k % 256, k * 0.5)
			end
			samples[i] = (os.clock() - t0) / BURST
			for _ = 1, 30 do
				frame()
				if heard - before >= BURST then
					break
				end
			end
			assert(heard - before >= BURST, `the burst was not delivered ({heard - before} of {BURST})`)
		end
		return trimmed(samples, n) * n
	end

	--- Pauses the server and queues no sends to isolate the client's Heartbeat and the
	--- work it starts.
	function st.ClientIdle(n: number)
		MockNet.Stall(mock, n)
		for i = 1, n do
			local t0 = os.clock()
			frame()
			samples[i] = os.clock() - t0
		end
		for _ = 1, 4 do
			frame()
		end
		return trimmed(samples, n) * n
	end

	--- Times the client Heartbeats that flush queued events, including the cost of
	--- sealing frames.
	function st.ClientFlush(n: number, count: number)
		local small = C.Small
		local rel = crt.Client.Rel
		-- BurstReceive leaves its last frames here after
		-- delivering them through Gate.OnR.
		table.clear(kept)
		for i = 1, n do
			local before = heard
			for k = 1, count do
				small.Fire(k % 256, k * 0.5)
			end
			probe.Seconds, probe.Runs = 0, 0
			probe.ClientFlush, kept.On = true, true
			for _ = 1, 8 do
				frame()
				if rel.Count < rel.Head then
					break
				end
			end
			probe.ClientFlush, kept.On = false, false
			assert(probe.Runs > 0 and rel.Count < rel.Head, `the client did not flush {count} events`)
			samples[i] = probe.Seconds
			assert(#kept > 0, `no frame sealed for {count} events`)
			for f = 1, #kept do
				fire("R", kept[f])
			end
			table.clear(kept)
			for _ = 1, 30 do
				if heard - before >= count then
					break
				end
				frame()
			end
			assert(heard - before >= count, `the flush delivered {heard - before} of {count}`)
		end
		return trimmed(samples, n) * n
	end

	-- Measure the server's Gate.OnR time for all frames in a burst
	-- and report the cost per event.
	local ps = srt.PlayerStates[player]
	local function unlimited(b)
		b.Rate = 1e15
		b.Cap = 1e15
		b.Tokens = 1e15
	end
	function st.BurstReceive(n: number)
		local small = C.Small
		local onR = Gate.OnR
		for i = 1, n do
			table.clear(kept)
			kept.On = true
			for k = 1, BURST do
				small.Fire(k % 256, k * 0.5)
			end
			-- The client may need several flushes to seal the burst.
			for _ = 1, 10 do
				frame()
			end
			kept.On = false
			assert(#kept > 0, "the burst sealed no frame")
			for _, at in { Bank.Slots.RFRAMES, Bank.Slots.RBYTES, Bank.Slots.HEAP, Bank.Slots.EVENTS, Bank.Slots.CPU } do
				local b = Bank.Get(ps, at)
				unlimited(b)
				Bank.Set(ps, at, b)
			end
			for _, b in ps.PerMember do
				unlimited(b)
			end
			local before = heard
			local t0 = os.clock()
			for f = 1, #kept do
				onR(srt, player, kept[f])
			end
			samples[i] = (os.clock() - t0) / BURST
			assert(heard - before >= BURST, `the server heard {heard - before} of {BURST} burst events`)
			frame()
		end
		return trimmed(samples, n) * n
	end

	function st.Idle(n: number)
		for i = 1, n do
			local t0 = os.clock()
			frame()
			samples[i] = os.clock() - t0
		end
		return trimmed(samples, n) * n
	end

	--- Moves each S12 entity outside the timer before the adapter's SendCrowd workload
	--- sends one Latest FireAll per entity.
	function st.CrowdMove()
		crowdTick += 1
		for i = 1, CROWD do
			local e = crowd[i]
			e.seq = (e.seq + 1) % 65536
			e.pos += Vector3.new(0.25, 0, if crowdTick % 2 == 0 then 0.25 else -0.25)
			e.yaw = (e.yaw + 0.05) % 3
		end
	end
	function st.CrowdSend()
		assert(SZ, "this tree has no LatestKey (Delivery Latest)")
		local crowdFire = SZ.Crowd.FireAll
		for i = 1, CROWD do
			crowdFire(crowd[i])
		end
	end
	function st.Crowd(n: number, each: boolean?)
		local crowdEach = SZ and SZ.Crowd.FireAllEach
		assert(not each or crowdEach, "this tree has no FireAllEach")
		for i = 1, n do
			st.CrowdMove()
			local t0 = os.clock()
			if each then
				crowdEach(crowd)
			else
				st.CrowdSend()
			end
			samples[i] = (os.clock() - t0) / CROWD
			frame()
			frame()
		end
		assert(crowdHeard > 0, "the client heard no crowd state")
		return trimmed(samples, n) * n
	end

	function st.ShoutDown(index: number, a: number)
		SU.Down.FireAll({ a = a, b = index * 0.5 })
	end
	function st.ShoutUp(index: number, a: number)
		CU.Up.Fire({ a = a, b = index * 0.5 })
	end

	-- S6 starts CALLERS concurrent Try calls and advances frames until each returns its
	-- own value. Report time per call.
	local returned = 0
	local function caller(value: number)
		-- Echo returns a CallResult. Check Ok before reading the value.
		local result = C.Echo.Try(value)
		if result.Ok and result.Value == value then
			returned += 1
		end
	end
	function st.Calls(n: number)
		for i = 1, n do
			returned = 0
			local t0 = os.clock()
			for k = 1, CALLERS do
				MockNet.Spawn(mock, caller, i * CALLERS + k)
			end
			for _ = 1, 20 do
				frame()
				if returned >= CALLERS then
					break
				end
			end
			samples[i] = (os.clock() - t0) / CALLERS
			assert(returned >= CALLERS, `{returned} of {CALLERS} calls returned`)
		end
		return trimmed(samples, n) * n
	end

	st.Observed = function(): number
		return observed
	end
	return st
end

return {
	Name = `Hot paths (Loopback, Mode {MODE})`,
	Setup = setup,
	Cases = {
		{
			Name = "S1@60 FireAll 100 entities (send)",
			Iterations = 300,
			Run = function(st, n)
				return st.Send(n, 1, function(i)
					st.Snapshot(100, i)
				end)
			end,
		},
		{
			Name = "S1@20 FireAll 100 entities (send, every 3rd frame)",
			Iterations = 200,
			Run = function(st, n)
				return st.Send(n, 3, function(i)
					st.Snapshot(100, i)
				end)
			end,
		},
		{
			Name = "S1 FireAll 60 entities (send)",
			Iterations = 300,
			Run = function(st, n)
				return st.Send(n, 1, function(i)
					st.Snapshot(60, i)
				end)
			end,
		},
		{
			Name = "S1 FireAll 20 entities (send)",
			Iterations = 300,
			Run = function(st, n)
				return st.Send(n, 1, function(i)
					st.Snapshot(20, i)
				end)
			end,
		},
		{
			Name = "S1@60 server flush of the snapshot",
			Iterations = 300,
			Run = function(st, n)
				return st.Probed(n, "Flush", function(i)
					st.Snapshot(100, i)
				end)
			end,
		},
		{
			Name = "S11 server FireAll, 2 of 100 events per frame (per call)",
			Iterations = 400,
			Run = function(st, n)
				return st.Batch(n, 2, function(i, k)
					st.ManyServer(i * 2 + k, i)
				end)
			end,
		},
		{
			Name = "S11 client Fire, 2 of 100 events per frame (per call)",
			Iterations = 400,
			Run = function(st, n)
				return st.Batch(n, 2, function(i, k)
					st.ManyClient(i * 2 + k, i)
				end)
			end,
		},
		{
			Name = "S11 server FireAll, 20 of 100 events per frame (per call)",
			Iterations = 200,
			Run = function(st, n)
				return st.Batch(n, 20, function(i, k)
					st.ManyServer(i * 20 + k, k)
				end)
			end,
		},
		{
			Name = "S7 burst: client Fire x1000 in one frame (per call)",
			Iterations = 20,
			Run = function(st, n)
				return st.BurstSend(n)
			end,
		},
		{
			Name = "S7 burst: server OnR of the burst (per event)",
			Iterations = 20,
			Run = function(st, n)
				return st.BurstReceive(n)
			end,
		},
		{
			Name = "idle frame, server paused (client)",
			Iterations = 400,
			Run = function(st, n)
				return st.ClientIdle(n)
			end,
		},
		{
			Name = "client flush: Heartbeat with 1 Small event",
			Iterations = 300,
			Run = function(st, n)
				return st.ClientFlush(n, 1)
			end,
		},
		{
			Name = "client flush: Heartbeat with 20 Small events",
			Iterations = 300,
			Run = function(st, n)
				return st.ClientFlush(n, 20)
			end,
		},
		{
			Name = "S7 burst: client flush of the burst (its Heartbeats)",
			Iterations = 20,
			Run = function(st, n)
				return st.ClientFlush(n, BURST)
			end,
		},
		{
			Name = "S12 keyed delta value: Set, 20 of 2000 changed",
			Iterations = 100,
			Run = function(st, n)
				return st.Send(n, 1, function()
					st.Churn()
					st.SetRecords()
				end)
			end,
		},
		{
			Name = "S12 keyed delta value: Patch, 20 of 2000 changed",
			Iterations = 100,
			Run = function(st, n)
				return st.Send(n, 1, st.PatchRecords)
			end,
		},
		{
			Name = "S12 keyed delta value: server flush (delta encode)",
			Iterations = 100,
			Run = function(st, n)
				return st.Probed(n, "Flush", function()
					st.Churn()
					st.SetRecords()
				end)
			end,
		},
		{
			Name = "S12 keyed delta value: client receive (delta apply)",
			Iterations = 100,
			Run = function(st, n)
				local before = st.Observed()
				local seconds = st.Probed(n, "Receive", function()
					st.Churn()
					st.SetRecords()
				end)
				assert(st.Observed() - before >= n, "the client did not observe every Set")
				return seconds
			end,
		},
		{
			Name = "idle frame, 1 player (server + client)",
			Iterations = 400,
			Run = function(st, n)
				return st.Idle(n)
			end,
		},
		{
			Name = "S12 crowd: Latest FireAll x150, LatestKey (per call)",
			Iterations = 100,
			Run = function(st, n)
				return st.Crowd(n)
			end,
		},
		{
			Name = "S12 crowd: Latest FireAllEach of 150, LatestKey (per value)",
			Iterations = 100,
			Run = function(st, n)
				return st.Crowd(n, true)
			end,
		},
		{
			Name = "S12 crowd: server flush of the Latest slots",
			Iterations = 100,
			Run = function(st, n)
				return st.Probed(n, "Flush", function()
					st.CrowdMove()
					st.CrowdSend()
				end)
			end,
		},
		{
			Name = "S12 crowd: client receive of the Latest records",
			Iterations = 100,
			Run = function(st, n)
				return st.Probed(n, "Receive", function()
					st.CrowdMove()
					st.CrowdSend()
				end)
			end,
		},
		{
			Name = "Unreliable FireAll { u16, f32 }, 20 per frame (per call)",
			Iterations = 300,
			Run = function(st, n)
				return st.Batch(n, SHOUTS, function(i, k)
					st.ShoutDown(i, k)
				end)
			end,
		},
		{
			Name = "client Unreliable Fire { u16, f32 }, 20 per frame (per call)",
			Iterations = 300,
			Run = function(st, n)
				return st.Batch(n, SHOUTS, function(i, k)
					st.ShoutUp(i, k)
				end)
			end,
		},
		{
			Name = "S6 Call round trip, 4 callers (per call, frames included)",
			Iterations = 100,
			Run = function(st, n)
				return st.Calls(n)
			end,
		},
	},
}
