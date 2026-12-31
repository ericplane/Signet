--!nonstrict
-- The benchmark measures state replication with the benchmark place's definitions and
-- limits.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- lune/bench-run --set=EvictMb=192 (absent elsewhere)
local settings = (_G :: any).SignetBench or {}
local EVICT_BYTES = (tonumber(settings.EvictMb) or 4) * 1024 * 1024
local CROWD = 150
local RECORDS = 2000
local CHURN = 20

-- Use the RelaxLimits server settings from bench/src/Server/SignetConfig.luau.
local RELAX = {
	Server = {
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
		BacklogSoft = 8388608,
		BacklogHard = 33554432,
		MemoryCeiling = 67108864,
	},
}

-- Match the S12 definitions in defineState in bench/src/Adapters/Signet.luau.
local function define(Net)
	local t = Net.T
	return Net.Define("BenchState", {
		Crowd = Net.ToClient(
			t.Struct({ id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle }),
			{ Delivery = "Latest", LatestKey = "id" }
		),
		Records = Net.Value(
			t.Map(t.U16, t.Struct({ count = t.U16, level = t.U8, equipped = t.Bool }), 4096),
			{ Delta = true }
		),
	}, { Audience = "Everyone" })
end

local function lcg(seed: number): () -> number
	local x = seed
	return function(): number
		x = (x * 1103515245 + 12345) % 2147483648
		return x / 2147483648
	end
end

-- Average the middle 80% of samples as in CallPath.bench.
local function median(list: { number }, n: number): number
	local sorted = table.move(list, 1, n, 1, table.create(n))
	table.sort(sorted)
	local from, to = n // 10 + 1, n - n // 10
	local sum = 0
	for i = from, to do
		sum += sorted[i]
	end
	return sum / (to - from + 1)
end

return {
	Name = "State sync sends (Loopback, Mode Integrity)",
	Setup = function(require, _mode)
		local Pkg = ReplicatedStorage.Packages.Signet
		local Net = require(Pkg)
		local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local Flush = require(Pkg.Sched.Flush)
		local Evict = require(ReplicatedStorage.SignetDev.Test.Helpers.Benchmarks.Evict)
		local bundle = define(Net)
		local sim = SignetTest.Loopback(bundle, { Players = 1, Seed = 7, Config = RELAX })
		local S, C = sim.Server, sim.As(sim.Players[1])
		local srt = sim._ServerRuntime
		C.Crowd.On(function() end)
		C.Records.Observe(function() end)
		sim.Step(5)

		local rand = lcg(31)
		local crowd = table.create(CROWD)
		for id = 1, CROWD do
			crowd[id] = { id = id, seq = 0, pos = Vector3.new(rand() * 500, rand() * 50, rand() * 500), yaw = 0 }
		end
		local records = {}
		for id = 1, RECORDS do
			records[id] =
				{ count = math.floor(rand() * 1000), level = math.floor(rand() * 99) + 1, equipped = rand() < 0.2 }
		end
		S.Records.Set(records)
		sim.Step(3)

		local probe = { On = false, Cold = false, Samples = {}, N = 0 }
		local realHeartbeat = Flush.Heartbeat
		Flush.Heartbeat = function(rt, dt)
			if probe.On and rt == srt then
				-- A step may take several frames to settle. Measure only the first
				-- after the send.
				probe.On = false
				if probe.Cold then
					Evict.Sweep(EVICT_BYTES)
				end
				local t0 = os.clock()
				realHeartbeat(rt, dt)
				local n = probe.N + 1
				probe.N = n
				probe.Samples[n] = os.clock() - t0
				return
			end
			realHeartbeat(rt, dt)
		end

		local state = { S = S, Crowd = crowd, Records = records, Samples = table.create(4096, 0) }

		-- Move every entity for the next snapshot.
		function state.Move(i: number)
			for id = 1, CROWD do
				local e = crowd[id]
				e.seq = i % 65536
				e.pos += Vector3.new(0.25, 0, 0.125)
				e.yaw = (i * 0.01 + id) % 6 - 3
			end
		end

		-- Change one field in each of CHURN records in place and return them by ID.
		function state.Churn(): { [number]: any }
			local changes = {}
			local n = 0
			while n < CHURN do
				local id = math.floor(rand() * RECORDS) + 1
				if changes[id] == nil then
					local old = records[id]
					local rec = { count = (old.count + 1) % 65536, level = old.level, equipped = old.equipped }
					records[id] = rec
					changes[id] = rec
					n += 1
				end
			end
			return changes
		end

		-- Time one call per frame or, with flush set, the server Heartbeat that
		-- follows.
		function state.Timed(
			iterations: number,
			cold: boolean,
			flush: boolean,
			before: (i: number) -> any,
			send: (any) -> ()
		)
			local samples = state.Samples
			probe.Cold = cold
			table.clear(probe.Samples)
			probe.N = 0
			for i = 1, iterations do
				local arg = before(i)
				if flush then
					send(arg)
					probe.On = true
					sim.Step()
					probe.On = false
				else
					if cold then
						Evict.Sweep(EVICT_BYTES)
					end
					local t0 = os.clock()
					send(arg)
					samples[i] = os.clock() - t0
					sim.Step()
				end
			end
			if flush then
				return median(probe.Samples, probe.N) * iterations
			end
			return median(samples, iterations) * iterations
		end

		function state.EachFireAll()
			local fire = S.Crowd.FireAll
			for id = 1, CROWD do
				fire(crowd[id])
			end
		end
		return state
	end,
	Cases = {
		{
			Name = "crowd: 150 x FireAll, warm",
			Iterations = 300,
			Run = function(state, n)
				return state.Timed(n, false, false, state.Move, state.EachFireAll)
			end,
		},
		{
			Name = "crowd: 150 x FireAll, cold",
			Iterations = 300,
			Run = function(state, n)
				return state.Timed(n, true, false, state.Move, state.EachFireAll)
			end,
		},
		{
			Name = "crowd: FireAllEach of 150, warm",
			Iterations = 300,
			Run = function(state, n)
				local S, crowd = state.S, state.Crowd
				return state.Timed(n, false, false, state.Move, function()
					S.Crowd.FireAllEach(crowd)
				end)
			end,
		},
		{
			Name = "crowd: FireAllEach of 150, cold",
			Iterations = 300,
			Run = function(state, n)
				local S, crowd = state.S, state.Crowd
				return state.Timed(n, true, false, state.Move, function()
					S.Crowd.FireAllEach(crowd)
				end)
			end,
		},
		{
			Name = "crowd: flush after the snapshot, cold",
			Iterations = 300,
			Run = function(state, n)
				return state.Timed(n, true, true, state.Move, state.EachFireAll)
			end,
		},
		{
			Name = "keyed: Set of 2,000 records (20 changed), warm",
			Iterations = 200,
			Run = function(state, n)
				local S, records = state.S, state.Records
				return state.Timed(n, false, false, state.Churn, function()
					S.Records.Set(records)
				end)
			end,
		},
		{
			Name = "keyed: Set of 2,000 records (20 changed), cold",
			Iterations = 200,
			Run = function(state, n)
				local S, records = state.S, state.Records
				return state.Timed(n, true, false, state.Churn, function()
					S.Records.Set(records)
				end)
			end,
		},
		{
			Name = "keyed: Patch of the 20 changed, warm",
			Iterations = 200,
			Run = function(state, n)
				local S = state.S
				return state.Timed(n, false, false, state.Churn, function(changes)
					S.Records.Patch(changes)
				end)
			end,
		},
		{
			Name = "keyed: Patch of the 20 changed, cold",
			Iterations = 200,
			Run = function(state, n)
				local S = state.S
				return state.Timed(n, true, false, state.Churn, function(changes)
					S.Records.Patch(changes)
				end)
			end,
		},
		{
			Name = "keyed: flush after the Patch, cold",
			Iterations = 200,
			Run = function(state, n)
				local S = state.S
				return state.Timed(n, true, true, state.Churn, function(changes)
					S.Records.Patch(changes)
				end)
			end,
		},
		{
			Name = "keyed: flush after the Set, cold",
			Iterations = 200,
			Run = function(state, n)
				local S, records = state.S, state.Records
				return state.Timed(n, true, true, state.Churn, function()
					S.Records.Set(records)
				end)
			end,
		},
	},
}
