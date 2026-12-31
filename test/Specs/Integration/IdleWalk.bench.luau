--!nonstrict
-- The benchmark times idle Heartbeats with enough sessions to exercise the
-- sliced safety pass.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- lune/bench-run --set=Name=value (absent elsewhere)
local settings = (_G :: any).SignetBench or {}
local MODE = settings.Mode or "Integrity"

local RELAX = {
	Server = {
		Limits = { RelFps = 60, RelFpsBurst = 600, RelBps = 4194304, RelBpsBurst = 8388608, EventsPerFrame = 256 },
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
	},
}

local clock = os.clock

local function build(require, players: number)
	local Pkg = ReplicatedStorage.Packages.Signet
	local Net = require(Pkg)
	local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
	local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
	local Flush = require(Pkg.Sched.Flush)
	local Beat = require(ReplicatedStorage.SignetDev.Test.Helpers.Benchmarks.Beat)
	local t = Net.T
	local bundle = Net.Define(`IdleWalkBench{players}`, {
		Snapshot = Net.ToClient(t.Array(t.U16, 128), { Broadcast = "Always" }),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments
		Notice = Net.ToClientArgs(function(code: number, value: number) end)(t.U8, t.F32),
		Ask = Net.Call(t.U32, t.U32),
	}, { Audience = "Everyone" })
	-- In an interpreted VM, 200 Integrity handshakes can exceed Loopback's 600 frames.
	-- Advance the simulation by hand.
	local sim = SignetTest.Loopback(bundle, { Players = players, Seed = 7, Mode = MODE, Config = RELAX, Manual = true })
	local srt = sim._ServerRuntime
	local Runtime = Net._Internal.Runtime
	local function allReady(): boolean
		for _, p in sim.Players do
			if not (Runtime.IsReady(srt, p) and Runtime.IsReady(sim._ClientRuntime(p), nil)) then
				return false
			end
		end
		return true
	end
	for _ = 1, 30000 do
		if allReady() then
			break
		end
		MockNet.Step(sim._MockNet)
	end
	assert(allReady(), `{players} players: the handshakes did not finish`)
	local probe = { Armed = false, T = 0, Beat = 0 }
	local real = Flush.Heartbeat
	Flush.Heartbeat = function(rt, dt)
		if probe.Armed and rt == srt then
			-- Time exactly one server flush per frame.
			probe.Armed = false
			local t0 = clock()
			real(rt, dt)
			probe.T = clock() - t0
			return
		end
		real(rt, dt)
	end
	local net = sim._MockNet
	Beat.Wrap(net.Server, function(run, dt)
		local t0 = clock()
		run(dt)
		probe.Beat = clock() - t0
	end)
	-- Wait past every session's 30-second NotRequired window to
	-- measure steady idle work.
	for _ = 1, 1900 do
		MockNet.Step(net)
	end
	return function(n: number): number
		local total = 0
		for _ = 1, n do
			probe.Armed, probe.T, probe.Beat = true, 0, 0
			MockNet.Step(net)
			total += probe.Beat + probe.T
		end
		return total
	end
end

local cases = {}
for _, players in { 100, 200 } do
	table.insert(cases, {
		Name = `idle server Heartbeat, {players} players (sum over the run)`,
		Iterations = 120,
		Run = function(state, n)
			return state[players](n)
		end,
	})
end

return {
	Name = `Idle server Heartbeats (Loopback, {MODE})`,
	Setup = function(require, _mode)
		return { [100] = build(require, 100), [200] = build(require, 200) }
	end,
	Cases = cases,
}
