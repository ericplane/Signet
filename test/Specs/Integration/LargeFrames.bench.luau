--!nonstrict
-- The benchmark times server Heartbeats that deliver large unicast records
-- under a byte budget.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KB = 1024
local WINDOW = 6

-- Match bench/src/Server/SignetConfig.luau with Config.RelaxLimits enabled.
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
		},
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
		BacklogSoft = 8388608,
		BacklogHard = 33554432,
		MemoryCeiling = 67108864,
	},
}

local function filled(size: number, salt: number): buffer
	local b = buffer.create(size)
	for i = 0, size - 4, 4 do
		buffer.writeu32(b, i, (i * 2654435761 + salt) % 4294967296)
	end
	return b
end

return {
	Name = "Large unicast deliveries (Loopback, Mode Integrity, RelaxLimits)",
	Setup = function(require, _mode)
		local Pkg = ReplicatedStorage.Packages.Signet
		local Net = require(Pkg)
		local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
		local t = Net.T
		local bundle = Net.Define("BenchLargeFrames", { Big = Net.ToClient(t.Buffer(300 * KB)) })
		local sim = SignetTest.Loopback(bundle, { Players = 1, Seed = 7, Config = RELAX })
		local player = sim.Players[1]
		local net = sim._MockNet
		local heard = 0
		sim.As(player).Big.On(function()
			heard += 1
		end)
		sim.Step(5)
		local S = sim._ServerRuntime.Sched
		local beat = S.Beat
		local spent = 0
		S.Beat = function(...)
			local t0 = os.clock()
			local busy = beat(...)
			spent += os.clock() - t0
			return busy
		end
		local state = {
			One = { filled(128 * KB, 1) },
			Three = { filled(30 * KB, 2), filled(30 * KB, 3), filled(30 * KB, 4) },
		}
		function state.Deliver(iterations: number, sends: { buffer }): number
			spent = 0
			local before = heard
			for _ = 1, iterations do
				for _, b in sends do
					sim.Server.Big.Fire(player, b)
				end
				for _ = 1, WINDOW do
					MockNet.Step(net)
				end
			end
			assert(heard - before == iterations * #sends, "a large record was not delivered within the window")
			return spent
		end
		return state
	end,
	Cases = {
		{
			Name = "server Heartbeats of a 128 KB Fire, to its delivery",
			Iterations = 20,
			Run = function(state, n)
				return state.Deliver(n, state.One)
			end,
		},
		{
			Name = "server Heartbeats of three 30 KB Fires, to their delivery",
			Iterations = 20,
			Run = function(state, n)
				return state.Deliver(n, state.Three)
			end,
		},
	},
}
