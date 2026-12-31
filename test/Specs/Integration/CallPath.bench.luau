--!nonstrict
-- The benchmark times each stage of a call in one loopback simulation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- lune/bench-run --set=EvictMb=192 (absent elsewhere)
local settings = (_G :: any).SignetBench or {}
local EVICT_BYTES = (tonumber(settings.EvictMb) or 4) * 1024 * 1024
local MODE = settings.Mode or "Integrity"
local ENTITIES = 100
local BOOLS = 1000

-- Use the bench place's RelaxLimits settings from bench/src/Server/SignetConfig.luau.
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
	},
}

-- Match the six definitions in bench/src/Adapters/Signet.luau with RelaxLimits enabled.
local function define(Net)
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
	local Mixed = t.Struct({
		name = t.String(32),
		title = t.Optional(t.String(32)),
		level = t.U16,
		guild = t.Optional(t.Struct({
			name = t.String(32),
			rank = t.U8,
			motto = t.Optional(t.String(64)),
		})),
		settings = t.Struct({
			volume = t.U8,
			sensitivity = t.F32,
			language = t.Optional(t.String(16)),
		}),
		lastMessage = t.Optional(t.String(128)),
	})
	local snapshot = { Broadcast = "Always" }
	local rate = { PerSecond = 600, Burst = 65535 }
	-- This flat struct uses the compiler's Struct mode. Its largest body takes 264
	-- bytes, more than the 256 in a fresh stream.
	local Card = t.Struct({
		name = t.String(32),
		title = t.Optional(t.String(32)),
		level = t.U16,
		motto = t.Optional(t.String(64)),
		lastMessage = t.Optional(t.String(128)),
	})
	return Net.Define("Bench", {
		CardDown = Net.ToClient(Card, snapshot),
		CardAuto = Net.ToClient(Card),
		CardUp = Net.ToServer(Card, { RateLimit = rate }),
		Entities = Net.ToClient(t.Array(Entity, 128), snapshot),
		Bools = Net.ToClient(t.Array(t.Bool, 1024), snapshot),
		MixedDown = Net.ToClient(Mixed, snapshot),
		MixedUp = Net.ToServer(Mixed, { RateLimit = rate }),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments
		Small = Net.ToServerArgs(function(code: number, value: number) end, { Hot = true, RateLimit = rate })(
			t.U8,
			t.F32
		),
		Echo = Net.Call(t.U32, t.U32, { RateLimit = rate, InFlight = 16 }),
		-- This small event uses the armed closure for the S11 workload. With Broadcast
		-- set to "Auto", FireAll sends one unicast copy per player.
		-- selene: allow(unused_variable) -- the signature names the tuple arguments
		SmallDown = Net.ToClientArgs(function(code: number, value: number) end)(t.U8, t.F32),
	}, { Audience = "Everyone" })
end

-- Generate repeatable payloads with the shapes in bench/src/Shared/Payloads.luau.
local function lcg(seed: number): () -> number
	local x = seed
	return function(): number
		x = (x * 1103515245 + 12345) % 2147483648
		return x / 2147483648
	end
end

local function entities(rand: () -> number, epoch: number)
	local list = table.create(ENTITIES)
	for i = 1, ENTITIES do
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

local function bools(rand: () -> number)
	local list = table.create(BOOLS)
	for i = 1, BOOLS do
		list[i] = rand() < 0.5
	end
	return list
end

local function mixed(rand: () -> number, epoch: number)
	return {
		name = "Builderman_" .. tostring(math.floor(rand() * 9999)),
		title = if rand() < 0.5 then "Veteran" else nil,
		level = epoch,
		guild = if rand() < 0.6 then { name = "Night Owls", rank = 3, motto = "gg" } else nil,
		settings = { volume = 70, sensitivity = 0.5, language = "en-US" },
		lastMessage = if rand() < 0.7 then "anyone trading rare sword for pets meet at spawn" else nil,
	}
end

-- Trim the sample tails to limit the influence of GC pauses and scheduler noise.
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
	Name = `Call paths (Loopback, Mode {MODE})`,
	Setup = function(require, _mode)
		local Pkg = ReplicatedStorage.Packages.Signet
		local Net = require(Pkg)
		local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local Flush = require(Pkg.Sched.Flush)
		local Beat = require(ReplicatedStorage.SignetDev.Test.Helpers.Benchmarks.Beat)
		local Client = require(Pkg.Session.Client)
		local bundle = define(Net)
		local sim = SignetTest.Loopback(bundle, { Players = 1, Seed = 7, Mode = MODE, Config = RELAX })
		local player = sim.Players[1]
		local S, C = sim.Server, sim.As(player)
		local srt = sim._ServerRuntime
		local received = 0
		S.Small.On(function()
			received += 1
		end)
		S.MixedUp.On(function()
			received += 1
		end)
		C.Entities.On(function()
			received += 1
		end)
		C.Bools.On(function()
			received += 1
		end)
		C.MixedDown.On(function()
			received += 1
		end)
		C.SmallDown.On(function()
			received += 1
		end)
		S.CardUp.On(function()
			received += 1
		end)
		C.CardDown.On(function()
			received += 1
		end)
		C.CardAuto.On(function()
			received += 1
		end)
		sim.Step(5)

		local Evict = require(ReplicatedStorage.SignetDev.Test.Helpers.Benchmarks.Evict)
		local function evict()
			Evict.Sweep(EVICT_BYTES)
		end

		-- The flush thread and client transport handler look up each function on its
		-- module at every call, so wrappers there can time both.
		local probe = { Flush = false, Receive = false, Cold = false, Samples = {}, N = 0, Rt = srt, Beat = 0 }
		local realHeartbeat = Flush.Heartbeat
		Flush.Heartbeat = function(rt, dt)
			if probe.Flush and rt == probe.Rt then
				-- A step can take several frames to settle. Time only the first flush
				-- after the send.
				probe.Flush = false
				if probe.Cold then
					evict()
				end
				local t0 = os.clock()
				realHeartbeat(rt, dt)
				local n = probe.N + 1
				probe.N = n
				probe.Samples[n] = probe.Beat + os.clock() - t0
				return
			end
			realHeartbeat(rt, dt)
		end
		local function timeBeats(of: any)
			Beat.Wrap(of._MockNet.Server, function(run, dt)
				if probe.Flush and probe.Cold then
					evict()
				end
				local t0 = os.clock()
				run(dt)
				probe.Beat = os.clock() - t0
			end)
		end
		timeBeats(sim)
		local realOnB = Client.OnB
		Client.OnB = function(rt, ...)
			if probe.Receive then
				if probe.Cold then
					evict()
				end
				local t0 = os.clock()
				realOnB(rt, ...)
				local n = probe.N + 1
				probe.N = n
				probe.Samples[n] = os.clock() - t0
				return
			end
			realOnB(rt, ...)
		end

		local rand = lcg(11)
		local state = {
			Sim = sim,
			S = S,
			C = C,
			Player = player,
			Probe = probe,
			Evict = evict,
			Entities = { entities(rand, 1), entities(rand, 2), entities(rand, 3), entities(rand, 4) },
			Bools = { bools(rand), bools(rand) },
			Mixed = { mixed(rand, 1), mixed(rand, 2), mixed(rand, 3) },
			Cards = {
				{ name = "Builderman_4821", title = "Veteran", level = 1, lastMessage = "anyone trading rare sword" },
				{ name = "Builderman_17", level = 2, motto = "gg" },
				{ name = "Builderman_902", title = "Veteran", level = 3, motto = "gg", lastMessage = "meet at spawn" },
			},
			Received = function()
				return received
			end,
		}
		state.Samples = table.create(4096, 0)
		state.UnicodeMixed = {}
		for i, value in state.Mixed do
			local copy = table.clone(value)
			copy.name = "Builder_日本語"
			copy.title = "Vétéran"
			copy.lastMessage = "Trading épée for pets — meet at spawn"
			state.UnicodeMixed[i] = copy
		end

		-- Each frame gives one sample. A cold sample times one send after eviction. A
		-- warm sample averages the second and third sends.
		function state.ServerSend(iterations: number, cold: boolean, send: (i: number) -> ())
			local samples = state.Samples
			for i = 1, iterations do
				if cold then
					evict()
					local t0 = os.clock()
					send(i)
					samples[i] = os.clock() - t0
				else
					send(i)
					local t0 = os.clock()
					send(i + 1)
					send(i + 2)
					samples[i] = (os.clock() - t0) / 2
				end
				sim.Step()
			end
			return median(samples, iterations) * iterations
		end

		function state.Probed(iterations: number, field: string, cold: boolean, before: (i: number) -> (), on: any?)
			local stepped = on or sim
			probe.Cold = cold
			probe.Rt = stepped._ServerRuntime
			table.clear(probe.Samples)
			probe.N = 0
			for i = 1, iterations do
				before(i)
				probe.Beat = 0
				probe[field] = true
				stepped.Step()
				-- The frame can end inside the callback.
				if probe.Flush then
					probe.N += 1
					probe.Samples[probe.N] = probe.Beat
				end
				probe[field] = false
			end
			local n = probe.N
			assert(n > 0, "the probed call never ran")
			return median(probe.Samples, n) * iterations
		end

		-- Create the signed simulation only when its first case runs.
		function state.Signed()
			if state.SignedSim == nil then
				local config = table.clone(RELAX)
				config.Profile = { ServerToClient = "Signed" }
				local signed = SignetTest.Loopback(bundle, { Players = 1, Seed = 7, Mode = MODE, Config = config })
				signed.As(signed.Players[1]).Entities.On(function()
					received += 1
				end)
				signed.Step(5)
				timeBeats(signed)
				state.SignedSim = signed
			end
			return state.SignedSim
		end
		return state
	end,
	Cases = {
		{
			-- Timing an empty Lua call the same way gives the overhead to subtract from
			-- cold samples.
			Name = "floor: empty call, cold",
			Iterations = 600,
			Run = function(state, n)
				local function empty(_i: number) end
				return state.ServerSend(n, true, empty)
			end,
		},
		{
			Name = "S1 FireAll 100 entities, cold",
			Iterations = 600,
			Run = function(state, n)
				local S, lists = state.S, state.Entities
				return state.ServerSend(n, true, function(i)
					S.Entities.FireAll(lists[i % 4 + 1])
				end)
			end,
		},
		{
			Name = "S1 FireAll 100 entities, warm",
			Iterations = 600,
			Run = function(state, n)
				local S, lists = state.S, state.Entities
				return state.ServerSend(n, false, function(i)
					S.Entities.FireAll(lists[i % 4 + 1])
				end)
			end,
		},
		{
			Name = "S4 FireAll 1000 bools, cold",
			Iterations = 600,
			Run = function(state, n)
				local S, lists = state.S, state.Bools
				return state.ServerSend(n, true, function(i)
					S.Bools.FireAll(lists[i % 2 + 1])
				end)
			end,
		},
		{
			Name = "S5 FireAll mixed, cold",
			Iterations = 600,
			Run = function(state, n)
				local S, values = state.S, state.Mixed
				return state.ServerSend(n, true, function(i)
					S.MixedDown.FireAll(values[i % 3 + 1])
				end)
			end,
		},
		{
			Name = "S5 FireAll mixed, warm",
			Iterations = 600,
			Run = function(state, n)
				local S, values = state.S, state.Mixed
				return state.ServerSend(n, false, function(i)
					S.MixedDown.FireAll(values[i % 3 + 1])
				end)
			end,
		},
		{
			Name = "FireAll small Auto copies, cold",
			Iterations = 600,
			Run = function(state, n)
				local face = state.S.SmallDown
				return state.ServerSend(n, true, function(i)
					face.FireAll(i % 200, 0.5)
				end)
			end,
		},
		{
			Name = "FireAll small Auto copies, warm",
			Iterations = 600,
			Run = function(state, n)
				local face = state.S.SmallDown
				return state.ServerSend(n, false, function(i)
					face.FireAll(i % 200, 0.5)
				end)
			end,
		},
		{
			Name = "unicast MixedDown.Fire, cold",
			Iterations = 600,
			Run = function(state, n)
				local S, values, player = state.S, state.Mixed, state.Player
				return state.ServerSend(n, true, function(i)
					S.MixedDown.Fire(player, values[i % 3 + 1])
				end)
			end,
		},
		{
			Name = "flat struct FireAll (broadcast), warm",
			Iterations = 600,
			Run = function(state, n)
				local S, values = state.S, state.Cards
				return state.ServerSend(n, false, function(i)
					S.CardDown.FireAll(values[i % 3 + 1])
				end)
			end,
		},
		{
			Name = "flat struct unicast Fire, warm",
			Iterations = 600,
			Run = function(state, n)
				local S, values, player = state.S, state.Cards, state.Player
				return state.ServerSend(n, false, function(i)
					S.CardAuto.Fire(player, values[i % 3 + 1])
				end)
			end,
		},
		{
			Name = "flat struct client Fire, warm",
			Iterations = 600,
			Run = function(state, n)
				local C, values = state.C, state.Cards
				return state.ServerSend(n, false, function(i)
					C.CardUp.Fire(values[i % 3 + 1])
				end)
			end,
		},
		{
			Name = "unicast MixedDown.Fire, warm",
			Iterations = 600,
			Run = function(state, n)
				local S, values, player = state.S, state.Mixed, state.Player
				return state.ServerSend(n, false, function(i)
					S.MixedDown.Fire(player, values[i % 3 + 1])
				end)
			end,
		},
		{
			Name = "client S3 Small.Fire(u8, f32), cold",
			Iterations = 600,
			Run = function(state, n)
				local C = state.C
				return state.ServerSend(n, true, function(i)
					C.Small.Fire(i % 200, 0.5 * i)
				end)
			end,
		},
		{
			Name = "client S3 Small.Fire, warm (2nd-20th)",
			Iterations = 300,
			Run = function(state, n)
				local C, sim, samples = state.C, state.Sim, state.Samples
				for i = 1, n do
					local small = C.Small
					small.Fire(1, 0.25)
					local t0 = os.clock()
					for k = 2, 20 do
						small.Fire(k, 0.5 * k)
					end
					samples[i] = (os.clock() - t0) / 19
					sim.Step()
				end
				return median(samples, n) * n
			end,
		},
		{
			Name = "client S5 MixedUp.Fire, cold",
			Iterations = 600,
			Run = function(state, n)
				local C, values = state.C, state.Mixed
				return state.ServerSend(n, true, function(i)
					C.MixedUp.Fire(values[i % 3 + 1])
				end)
			end,
		},
		{
			Name = "client S5 MixedUp.Fire, warm",
			Iterations = 600,
			Run = function(state, n)
				local C, values = state.C, state.Mixed
				return state.ServerSend(n, false, function(i)
					C.MixedUp.Fire(values[i % 3 + 1])
				end)
			end,
		},
		{
			Name = "client S5 MixedUp.Fire, Unicode warm",
			Iterations = 600,
			Run = function(state, n)
				local C, values = state.C, state.UnicodeMixed
				return state.ServerSend(n, false, function(i)
					C.MixedUp.Fire(values[i % 3 + 1])
				end)
			end,
		},
		{
			Name = "server flush, idle, warm",
			Iterations = 600,
			Run = function(state, n)
				return state.Probed(n, "Flush", false, function() end)
			end,
		},
		{
			Name = "server flush, idle, cold",
			Iterations = 600,
			Run = function(state, n)
				return state.Probed(n, "Flush", true, function() end)
			end,
		},
		{
			Name = "server flush, one S1 snapshot, cold",
			Iterations = 600,
			Run = function(state, n)
				local S, lists = state.S, state.Entities
				return state.Probed(n, "Flush", true, function(i)
					S.Entities.FireAll(lists[i % 4 + 1])
				end)
			end,
		},
		{
			Name = "server flush, one S1 snapshot, warm",
			Iterations = 600,
			Run = function(state, n)
				local S, lists = state.S, state.Entities
				return state.Probed(n, "Flush", false, function(i)
					S.Entities.FireAll(lists[i % 4 + 1])
				end)
			end,
		},
		{
			Name = "client receive S1 (OnB), cold",
			Iterations = 600,
			Run = function(state, n)
				local S, lists = state.S, state.Entities
				return state.Probed(n, "Receive", true, function(i)
					S.Entities.FireAll(lists[i % 4 + 1])
				end)
			end,
		},
		{
			Name = "client receive S1 (OnB), warm",
			Iterations = 600,
			Run = function(state, n)
				local S, lists = state.S, state.Entities
				return state.Probed(n, "Receive", false, function(i)
					S.Entities.FireAll(lists[i % 4 + 1])
				end)
			end,
		},
		{
			Name = "server flush, one S1 snapshot, cold, signed S2C",
			Iterations = 600,
			Run = function(state, n)
				local signed, lists = state.Signed(), state.Entities
				return state.Probed(n, "Flush", true, function(i)
					signed.Server.Entities.FireAll(lists[i % 4 + 1])
				end, signed)
			end,
		},
		{
			Name = "server flush, one S1 snapshot, warm, signed S2C",
			Iterations = 600,
			Run = function(state, n)
				local signed, lists = state.Signed(), state.Entities
				return state.Probed(n, "Flush", false, function(i)
					signed.Server.Entities.FireAll(lists[i % 4 + 1])
				end, signed)
			end,
		},
		{
			Name = "client receive S1 (OnB), cold, signed S2C",
			Iterations = 600,
			Run = function(state, n)
				local signed, lists = state.Signed(), state.Entities
				return state.Probed(n, "Receive", true, function(i)
					signed.Server.Entities.FireAll(lists[i % 4 + 1])
				end, signed)
			end,
		},
		{
			Name = "client receive S1 (OnB), warm, signed S2C",
			Iterations = 600,
			Run = function(state, n)
				local signed, lists = state.Signed(), state.Entities
				return state.Probed(n, "Receive", false, function(i)
					signed.Server.Entities.FireAll(lists[i % 4 + 1])
				end, signed)
			end,
		},
	},
}
