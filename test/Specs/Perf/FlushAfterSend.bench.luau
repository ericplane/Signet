--!nonstrict
-- This benchmark measures a server flush immediately after a send.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- lune/bench-run --set=Mode=Off (absent elsewhere)
local settings = (_G :: any).SignetBench or {}
local MODE = settings.Mode or "Integrity"
local EVICT_BYTES = (tonumber(settings.EvictMb) or 4) * 1024 * 1024
local MANY = 100
local ENTITIES = 100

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
	},
}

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
	local bench = Net.Define("Bench", {
		Entities = Net.ToClient(t.Array(Entity, 128), snapshot),
		MixedDown = Net.ToClient(Mixed, snapshot),
	}, { Audience = "Everyone" })
	local manyDefs = {}
	for i = 1, MANY do
		manyDefs[string.format("Event%03d", i)] = Net.Duplex({ a = t.U16, b = t.F32 })
	end
	return bench, Net.Define("BenchMany", manyDefs, { Audience = "Everyone" })
end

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

-- Averaging the middle 80% reduces the effect of collection pauses and scheduling
-- delays without rounding the result to a clock tick.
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

return {
	Name = `Server Net.Flush after a send (Loopback, Mode {MODE})`,
	Setup = function(require, _mode)
		local Pkg = ReplicatedStorage.Packages.Signet
		local Net = require(Pkg)
		local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local Runtime = Net._Internal.Runtime
		local bench, many = defineAll(Net)
		local sim =
			SignetTest.Loopback(bench, { Players = 1, Seed = 7, Mode = MODE, Config = RELAX, Defines = { many } })
		local player = sim.Players[1]
		local S, C = sim.Server, sim.As(player)
		local SM, CM = sim.ServerOf(many), sim.AsOf(many, player)
		local srt = sim._ServerRuntime
		local heard = 0
		local function listener()
			heard += 1
		end
		C.Entities.On(listener)
		C.MixedDown.On(listener)
		local manyServer = table.create(MANY)
		for i = 1, MANY do
			local name = string.format("Event%03d", i)
			manyServer[i] = SM[name]
			CM[name].On(listener)
		end
		sim.Step(5)

		local Evict = require(ReplicatedStorage.SignetDev.Test.Helpers.Benchmarks.Evict)
		local rand = lcg(11)
		local snapshots = { entities(rand, 1), entities(rand, 2), entities(rand, 3), entities(rand, 4) }
		local mixes = { mixed(rand, 1), mixed(rand, 2), mixed(rand, 3) }
		local samples = table.create(4096, 0)
		local state = {}

		-- Time only Net.Flush. The cold cases evict caches after sending.
		local function flushAfter(iterations: number, cold: boolean, send: (i: number) -> (), on: any?)
			local stepped = on or sim
			local rt = stepped._ServerRuntime
			local before = heard
			for i = 1, iterations do
				send(i)
				if cold then
					Evict.Sweep(EVICT_BYTES)
				end
				local t0 = os.clock()
				Runtime.Flush(rt)
				samples[i] = os.clock() - t0
				stepped.Step()
			end
			stepped.Step()
			assert(heard - before >= iterations, `the client heard {heard - before} of {iterations} sends`)
			return trimmed(samples, iterations) * iterations
		end
		state.FlushAfter = flushAfter
		--- Runs one server flush so Lune can measure allocations per call.
		function state.Flush()
			Runtime.Flush(srt)
		end
		state.Step = sim.Step

		function state.S1(i: number)
			S.Entities.FireAll(snapshots[i % 4 + 1])
		end
		function state.S11(i: number)
			manyServer[i % MANY + 1].FireAll({ a = i % 65536, b = 0.5 })
		end
		function state.S5(i: number)
			S.MixedDown.FireAll(mixes[i % 3 + 1])
		end
		--- Creates the signed simulation only when its first case runs.
		function state.Signed()
			if state.SignedSim == nil then
				local config = table.clone(RELAX)
				config.Profile = { ServerToClient = "Signed" }
				local signed = SignetTest.Loopback(
					bench,
					{ Players = 1, Seed = 7, Mode = MODE, Config = config, Defines = { many } }
				)
				local p = signed.Players[1]
				local sS, sM, cM = signed.Server, signed.ServerOf(many), signed.AsOf(many, p)
				signed.As(p).Entities.On(listener)
				local events = table.create(MANY)
				for i = 1, MANY do
					local name = string.format("Event%03d", i)
					events[i] = sM[name]
					cM[name].On(listener)
				end
				signed.Step(5)
				state.SignedSim = signed
				state.SignedS1 = function(i: number)
					sS.Entities.FireAll(snapshots[i % 4 + 1])
				end
				state.SignedS11 = function(i: number)
					events[i % MANY + 1].FireAll({ a = i % 65536, b = 0.5 })
				end
			end
			return state.SignedSim
		end
		--- Measures a second flush in the same frame with nothing sent between flushes.
		function state.Idle(iterations: number)
			for i = 1, iterations do
				Runtime.Flush(srt)
				local t0 = os.clock()
				Runtime.Flush(srt)
				samples[i] = os.clock() - t0
				sim.Step()
			end
			return trimmed(samples, iterations) * iterations
		end
		return state
	end,
	Cases = {
		{
			Name = "server Net.Flush after one FireAll: S1 100 entities (B), cold",
			Iterations = 300,
			Run = function(state, n)
				return state.FlushAfter(n, true, state.S1)
			end,
		},
		{
			Name = "server Net.Flush after one FireAll: S11 one of 100 events (unicast copy), cold",
			Iterations = 300,
			Run = function(state, n)
				return state.FlushAfter(n, true, state.S11)
			end,
		},
		{
			Name = "server Net.Flush after one FireAll: S5 mixed struct (B), cold",
			Iterations = 300,
			Run = function(state, n)
				return state.FlushAfter(n, true, state.S5)
			end,
		},
		{
			Name = "server Net.Flush after one FireAll: S11 one of 100 events (unicast copy), warm",
			Iterations = 600,
			Run = function(state, n)
				return state.FlushAfter(n, false, state.S11)
			end,
		},
		{
			Name = "server Net.Flush, idle (the second in a frame)",
			Iterations = 600,
			Run = function(state, n)
				return state.Idle(n)
			end,
		},
		{
			Name = "server Net.Flush after one FireAll: S1 100 entities (B), cold, signed S2C",
			Iterations = 300,
			Run = function(state, n)
				local signed = state.Signed()
				return state.FlushAfter(n, true, state.SignedS1, signed)
			end,
		},
		{
			Name = "server Net.Flush after one FireAll: S11 one of 100 events (unicast copy), cold, signed S2C",
			Iterations = 300,
			Run = function(state, n)
				local signed = state.Signed()
				return state.FlushAfter(n, true, state.SignedS11, signed)
			end,
		},
	},
}
