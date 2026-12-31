--!nonstrict
-- Time each send verb and its server flush with the same struct in every delivery mode.
-- This makes a verb that misses the direct path easier to spot.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- lune/bench-run --set=Name=value (absent elsewhere)
local settings = (_G :: any).SignetBench or {}
local MODE = settings.Mode or "Integrity"
local PLAYERS = tonumber(settings.Players) or 10

local RELAX = {
	Server = { OutboundBytesPerSecond = 8388608, OutboundBurst = 16777216, MemoryCeiling = 67108864 },
}

local clock = os.clock

local function setup(require, _mode)
	local Pkg = ReplicatedStorage.Packages.Signet
	local Net = require(Pkg)
	local Flush = require(Pkg.Sched.Flush)
	local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
	local t = Net.T
	local Pos = t.Struct({ id = t.U16, pos = t.Vector3(), yaw = t.Angle })
	local rate = { PerSecond = 600, Burst = 1200 }
	local bundle = Net.Define("SendPathsBench", {
		Reliable = Net.ToClient(Pos),
		Unreliable = Net.ToClient(Pos, { Delivery = "Unreliable" }),
		Latest = Net.ToClient(Pos, { Delivery = "Latest" }),
		Keyed = Net.ToClient(Pos, { Delivery = "Latest", LatestKey = "id" }),
		UpLatest = Net.ToServer(Pos, { Delivery = "Latest", RateLimit = rate }),
	}, { Audience = "Everyone" })
	local sim = SignetTest.Loopback(bundle, { Players = PLAYERS, Seed = 7, Mode = MODE, Config = RELAX })
	sim.Step(200)
	local probe = { T = 0 }
	local real, srt = Flush.Heartbeat, sim._ServerRuntime
	Flush.Heartbeat = function(rt, dt)
		local t0 = clock()
		real(rt, dt)
		if rt == srt then
			probe.T += clock() - t0
		end
	end
	return { Sim = sim, Probe = probe }
end

local seq = 0
local function value(id: number)
	seq += 1
	return { id = id, pos = Vector3.new(seq % 1000, id, 1), yaw = 1 }
end

-- Measure seconds spent in send or in the resulting server flush over n frames.
local function frames(state, n: number, flush: boolean, send): number
	local sum = 0
	state.Probe.T = 0
	for _ = 1, n do
		local t0 = clock()
		send(state.Sim)
		sum += clock() - t0
		state.Sim.Step(1)
	end
	return if flush then state.Probe.T else sum
end

local VERBS = {
	Fire = function(sim, name: string)
		for i, player in sim.Players do
			sim.Server[name].Fire(player, value(i))
		end
	end,
	FireAll = function(sim, name: string)
		for i = 1, PLAYERS do
			sim.Server[name].FireAll(value(i))
		end
	end,
	FireExcept = function(sim, name: string)
		for i, player in sim.Players do
			sim.Server[name].FireExcept(player, value(i))
		end
	end,
}

local cases = {}
for _, verb in { "Fire", "FireAll", "FireExcept" } do
	for _, name in { "Reliable", "Unreliable", "Latest", "Keyed" } do
		for _, flush in { false, true } do
			table.insert(cases, {
				Name = `{name}.{verb} x{PLAYERS}, {PLAYERS} players: {if flush then "server flush" else "send"} (per frame)`,
				Iterations = 60,
				Run = function(state, n)
					return frames(state, n, flush, function(sim)
						VERBS[verb](sim, name)
					end)
				end,
			})
		end
	end
end
table.insert(cases, {
	Name = "a client's Latest.Fire (per call)",
	Iterations = 60,
	Run = function(state, n)
		local fire = state.Sim.As(state.Sim.Players[1]).UpLatest.Fire
		return frames(state, n, false, function()
			fire(value(1))
		end)
	end,
})

return {
	Name = `Sends by verb and delivery (Loopback, {MODE})`,
	Setup = setup,
	Cases = cases,
}
