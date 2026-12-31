--!nonstrict
-- The benchmark times idle and broadcast-only server Heartbeats at
-- several player counts.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- lune/bench-run --set=Players=... (absent elsewhere)
local settings = (_G :: any).SignetBench or {}
local COUNTS: { number } = {}
for n in string.gmatch(tostring(settings.Players or "1,10,50"), "[^,]+") do
	local players = tonumber(n)
	assert(players ~= nil, "--set=Players expects a comma-separated list of numbers")
	table.insert(COUNTS, players)
end

-- Match the RelaxLimits config in bench/src/Server/SignetConfig.luau.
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

local function lcg(seed: number): () -> number
	local x = seed
	return function(): number
		x = (x * 1103515245 + 12345) % 2147483648
		return x / 2147483648
	end
end

-- Build the S1 payload from bench/src/Shared/Payloads.luau.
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

local clock = os.clock

local function build(require, players: number)
	local Pkg = ReplicatedStorage.Packages.Signet
	local Net = require(Pkg)
	local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
	local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
	local Flush = require(Pkg.Sched.Flush)
	local Beat = require(ReplicatedStorage.SignetDev.Test.Helpers.Benchmarks.Beat)
	local Runtime = Net._Internal.Runtime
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
	local bundle = Net.Define("FlushLean", {
		Entities = Net.ToClient(t.Array(Entity, 128), { Broadcast = "Always" }),
	}, { Audience = "Everyone" })
	local sim = SignetTest.Loopback(bundle, { Players = players, Seed = 7, Mode = "Integrity", Config = RELAX })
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
	for _, p in sim.Players do
		sim.As(p).Entities.On(function() end)
	end
	sim.Step(3)

	local probe = { Armed = false, InBeat = false, Flush = 0, Beat = 0, Engine = 0 }
	local transport = srt.Transport
	for _, name in { "FireClient", "FireAllClients" } do
		local real = transport[name]
		transport[name] = function(...)
			if probe.InBeat then
				local t0 = clock()
				real(...)
				probe.Engine += clock() - t0
				return
			end
			real(...)
		end
	end
	local hash = srt.Crypto.Blake3
	if hash ~= nil then
		srt.Crypto.Blake3 = function(b)
			if probe.InBeat then
				local t0 = clock()
				local digest = hash(b)
				probe.Engine += clock() - t0
				return digest
			end
			return hash(b)
		end
	end
	local realHeartbeat = Flush.Heartbeat
	Flush.Heartbeat = function(rt, dt)
		if probe.Armed and rt == srt then
			-- Time exactly one server flush per frame.
			probe.Armed = false
			probe.InBeat = true
			local t0 = clock()
			realHeartbeat(rt, dt)
			probe.Flush = clock() - t0
			probe.InBeat = false
			return
		end
		realHeartbeat(rt, dt)
	end

	local samples = table.create(1024, 0)
	local net = sim._MockNet
	Beat.Wrap(net.Server, function(run, dt)
		local t0 = clock()
		run(dt)
		probe.Beat = clock() - t0
	end)
	local rand = lcg(11)
	local lists = { entities(rand, 1), entities(rand, 2), entities(rand, 3), entities(rand, 4) }
	local S = sim.Server
	-- Each of n frames times the server flush during MockNet.Step. The optional
	-- snapshot send falls outside the timed interval.
	return function(n: number, snapshot: boolean): number
		for i = 1, n do
			if snapshot then
				S.Entities.FireAll(lists[i % 4 + 1])
			end
			probe.Armed, probe.Flush, probe.Beat, probe.Engine = true, 0, 0, 0
			MockNet.Step(net)
			assert(probe.Beat > 0, "the server's frame did not run")
			samples[i] = probe.Beat + probe.Flush - probe.Engine
		end
		return trimmed(samples, n) * n
	end
end

local cases = {}
for _, players in COUNTS do
	local iterations = math.max(60, 600 // math.max(1, players // 5))
	for _, snapshot in { true, false } do
		table.insert(cases, {
			Name = `flush, {if snapshot then "S1 snapshot" else "idle"} frame, P={players}`,
			Iterations = iterations,
			Run = function(state, n)
				return state[players](n, snapshot)
			end,
		})
	end
end

return {
	Name = `Lean server flush (Loopback, Integrity; players {table.concat(COUNTS, ", ")}; engine calls subtracted)`,
	Setup = function(require, _mode)
		local state = {}
		for _, players in COUNTS do
			state[players] = build(require, players)
		end
		return state
	end,
	Cases = cases,
}
