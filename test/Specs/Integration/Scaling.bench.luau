--!nonstrict
-- The benchmark compares server work per frame across player counts.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- lune/bench-run --set=Name=value (absent elsewhere)
local settings = (_G :: any).SignetBench or {}
local EVICT_BYTES = (tonumber(settings.EvictMb) or 4) * 1024 * 1024
local COLD = settings.Cold == 1
local MODE = settings.Mode or "Integrity"
local COUNTS: { number } = {}
for n in string.gmatch(tostring(settings.Players or "1,10,50,100"), "[^,]+") do
	local players = tonumber(n)
	assert(players ~= nil, "--set=Players expects a comma-separated list of numbers")
	table.insert(COUNTS, players)
end

-- Use the benchmark's RelaxLimits configuration from
-- bench/src/Server/SignetConfig.luau.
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
	return Net.Define("Bench", {
		Entities = Net.ToClient(t.Array(Entity, 128), snapshot),
		MixedDown = Net.ToClient(Mixed, snapshot),
		MixedUni = Net.ToClient(Mixed),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments
		SmallDown = Net.ToClientArgs(function(code: number, value: number) end)(t.U8, t.F32),
		-- Send the same event on the broadcast lane to compare one shared record with a
		-- copy per player.
		-- selene: allow(unused_variable)
		SmallAll = Net.ToClientArgs(function(code: number, value: number) end, snapshot)(t.U8, t.F32),
	}, { Audience = "Everyone" })
end

-- Generate repeatable payloads with the shapes from bench/src/Shared/Payloads.luau.
local function lcg(seed: number): () -> number
	local x = seed
	return function(): number
		x = (x * 1103515245 + 12345) % 2147483648
		return x / 2147483648
	end
end

local function entities(rand: () -> number, epoch: number)
	local list = table.create(100)
	for i = 1, 100 do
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

-- Average the middle 80% of samples as in CallPath.bench.luau.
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

local function median(list: { number }): number
	local sorted = table.clone(list)
	table.sort(sorted)
	local n = #sorted
	return if n % 2 == 1 then sorted[(n + 1) // 2] else (sorted[n // 2] + sorted[n // 2 + 1]) / 2
end

local clock = os.clock

-- Start one simulation with the requested number of ready players and return its frame
-- runner.
local function build(require, players: number, evict: () -> ())
	local Pkg = ReplicatedStorage.Packages.Signet
	local Net = require(Pkg)
	local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
	local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
	local Flush = require(Pkg.Sched.Flush)
	local Beat = require(ReplicatedStorage.SignetDev.Test.Helpers.Benchmarks.Beat)
	local Runtime = Net._Internal.Runtime
	local bundle = define(Net)
	local sim = SignetTest.Loopback(bundle, { Players = players, Seed = 7, Mode = MODE, Config = RELAX })
	local srt = sim._ServerRuntime
	local function allReady(): boolean
		for _, p in sim.Players do
			if not (Runtime.IsReady(srt, p) and Runtime.IsReady(sim._ClientRuntime(p), nil)) then
				return false
			end
		end
		return true
	end
	for _ = 1, 1800 do
		if allReady() then
			break
		end
		sim.Step(1)
	end
	assert(allReady(), `{players} players: the handshakes did not finish`)
	local got = 0
	local function count()
		got += 1
	end
	for _, p in sim.Players do
		local C = sim.As(p)
		C.Entities.On(count)
		C.MixedDown.On(count)
		C.MixedUni.On(count)
		C.SmallDown.On(count)
	end
	sim.Step(3)

	-- Measure engine work inside the flush separately so it can be subtracted from the
	-- total.
	local probe = { Armed = false, InBeat = false, Flush = 0, Beat = 0, Engine = 0, Calls = 0, HashBytes = 0 }
	local transport = srt.Transport
	for _, name in { "FireClient", "FireAllClients" } do
		local real = transport[name]
		transport[name] = function(...)
			if probe.InBeat then
				local t0 = clock()
				real(...)
				probe.Engine += clock() - t0
				probe.Calls += 1
				return
			end
			real(...)
		end
	end
	-- Mode Off has no crypto state and nothing to hash.
	local crypto = srt.Crypto
	local hash = if crypto ~= nil then crypto.Blake3 else nil
	if hash ~= nil then
		crypto.Blake3 = function(b)
			if probe.InBeat then
				local t0 = clock()
				local digest = hash(b)
				probe.Engine += clock() - t0
				probe.HashBytes += buffer.len(b)
				return digest
			end
			return hash(b)
		end
	end
	local realHeartbeat = Flush.Heartbeat
	Flush.Heartbeat = function(rt, dt)
		if probe.Armed and rt == srt then
			probe.Armed = false -- exactly one server flush per frame
			probe.InBeat = true
			local t0 = clock()
			realHeartbeat(rt, dt)
			probe.Flush = clock() - t0
			probe.InBeat = false
			return
		end
		realHeartbeat(rt, dt)
	end

	local sends = table.create(512, 0)
	local flushes = table.create(512, 0)
	local totals = table.create(512, 0)
	local net = sim._MockNet
	Beat.Wrap(net.Server, function(run, dt)
		local t0 = clock()
		run(dt)
		probe.Beat = clock() - t0
	end)
	-- Time sends and the server flush separately within each frame.
	local function frames(n: number, send: (i: number) -> ())
		local calls, hashBytes = 0, 0
		for i = 1, n do
			if COLD then
				evict()
			end
			local t0 = clock()
			send(i)
			local sent = clock() - t0
			probe.Armed, probe.Flush, probe.Beat, probe.Engine = true, 0, 0, 0
			MockNet.Step(net)
			assert(probe.Beat > 0, "the server's frame did not run")
			local flushed = probe.Beat + probe.Flush - probe.Engine
			sends[i], flushes[i], totals[i] = sent, flushed, sent + flushed
			calls += probe.Calls
			hashBytes += probe.HashBytes
			probe.Calls, probe.HashBytes = 0, 0
		end
		return trimmed(totals, n) * n,
			{
				Send = trimmed(sends, n),
				Flush = trimmed(flushes, n),
				Calls = calls / n,
				HashBytes = hashBytes / n,
			}
	end

	local rand = lcg(11)
	return {
		Players = sim.Players,
		S = sim.Server,
		Frames = frames,
		Ents = { entities(rand, 1), entities(rand, 2), entities(rand, 3), entities(rand, 4) },
		Mixed = { mixed(rand, 1), mixed(rand, 2), mixed(rand, 3) },
		Got = function(): number
			return got
		end,
	}
end

local CASES = {
	{ Name = "idle", Send = function() end },
	{
		Name = "S1 FireAll 2.2 KB",
		Send = function(st, i)
			st.S.Entities.FireAll(st.Ents[i % 4 + 1])
		end,
	},
	{
		Name = "S5 FireAll small",
		Send = function(st, i)
			st.S.MixedDown.FireAll(st.Mixed[i % 3 + 1])
		end,
	},
	{
		Name = "FireAll (u8,f32) x20, Auto copies",
		Send = function(st, i)
			local face = st.S.SmallDown
			for k = 1, 20 do
				face.FireAll((i + k) % 200, 0.5)
			end
		end,
	},
	{
		Name = "FireAll (u8,f32) x1, Auto copies",
		Send = function(st, i)
			st.S.SmallDown.FireAll(i % 200, 0.5)
		end,
	},
	{
		Name = "FireAll (u8,f32) x1, broadcast lane",
		Send = function(st, i)
			st.S.SmallAll.FireAll(i % 200, 0.5)
		end,
	},
	{
		Name = "FireAll (u8,f32) x20, broadcast lane",
		Send = function(st, i)
			local face = st.S.SmallAll
			for k = 1, 20 do
				face.FireAll((i + k) % 200, 0.5)
			end
		end,
	},
	{
		Name = "Fire Mixed to 1 player",
		Send = function(st, i)
			st.S.MixedUni.Fire(st.Players[1], st.Mixed[i % 3 + 1])
		end,
	},
	{
		Name = "Fire Mixed to every player",
		Send = function(st, i)
			local face, v = st.S.MixedUni, st.Mixed[i % 3 + 1]
			for _, p in st.Players do
				face.Fire(p, v)
			end
		end,
	},
}

local breakdown: { [string]: { [number]: { Send: { number }, Flush: { number }, Calls: number, HashBytes: number } } } =
	{}

local function printTable()
	print(`  per frame, us (trimmed mean; median over rounds so far): send + flush = total [engine calls, hashed KB]`)
	local head = { string.format("  %-36s", "case \\ players") }
	for _, players in COUNTS do
		table.insert(head, string.format("%34d", players))
	end
	print(table.concat(head))
	for _, case in CASES do
		local cells = { string.format("  %-36s", case.Name) }
		for _, players in COUNTS do
			local b = (breakdown[case.Name] or {})[players]
			if b == nil or #b.Send == 0 then
				table.insert(cells, string.format("%34s", "-"))
			else
				local s, f = median(b.Send) * 1e6, median(b.Flush) * 1e6
				table.insert(
					cells,
					string.format(
						"%34s",
						string.format("%.1f + %.1f = %.1f [%.0f, %.1f]", s, f, s + f, b.Calls, b.HashBytes / 1024)
					)
				)
			end
		end
		print(table.concat(cells))
	end
end

local cases = {}
for _, case in CASES do
	for _, players in COUNTS do
		local iterations = math.max(30, 3000 // players)
		table.insert(cases, {
			Name = `P={players} {case.Name}`,
			Iterations = iterations,
			Run = function(state, n)
				local st = state[players]
				local seconds, b = st.Frames(n, function(i)
					case.Send(st, i)
				end)
				local byCount = breakdown[case.Name] or {}
				breakdown[case.Name] = byCount
				local acc = byCount[players] or { Send = {}, Flush = {}, Calls = 0, HashBytes = 0 }
				byCount[players] = acc
				-- The warm-up in lune/bench-run uses a tenth of the iterations. Count
				-- only full rounds.
				if n == iterations then
					table.insert(acc.Send, b.Send)
					table.insert(acc.Flush, b.Flush)
					acc.Calls, acc.HashBytes = b.Calls, b.HashBytes
				end
				return seconds
			end,
		})
	end
end
table.insert(cases, {
	Name = "zz breakdown table",
	Iterations = 1,
	Run = function()
		printTable()
		return 0
	end,
})

return {
	Name = `Player scaling (Loopback, Integrity{if COLD then ", cold" else ""}; players {table.concat(COUNTS, ", ")})`,
	Setup = function(require, _mode)
		local Evict = require(ReplicatedStorage.SignetDev.Test.Helpers.Benchmarks.Evict)
		local function evict()
			Evict.Sweep(EVICT_BYTES)
		end
		local state = {}
		for _, players in COUNTS do
			state[players] = build(require, players, evict)
		end
		return state
	end,
	Cases = cases,
}
