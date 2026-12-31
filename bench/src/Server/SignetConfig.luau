--!strict
-- Supplies Signet's server configuration for the benchmark place. Each package copy
-- reads it at startup.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BenchConfig = require(ReplicatedStorage:WaitForChild("Bench"):WaitForChild("Config")) :: any

local MODES = { Integrity = true, Off = true }

-- Space rotations seven days apart to keep group key traffic out of other libraries'
-- measurements.
local ROTATE_EVERY = 7 * 24 * 3600

local config: { [string]: any } = { Server = { RotateEvery = ROTATE_EVERY } }

local mode = BenchConfig.SignetMode
if mode ~= nil then
	assert(MODES[mode], `[Bench] Config.SignetMode must be nil, "Integrity" or "Off", got {mode}`)
end
if mode == "Off" then
	-- Published servers require an explicit opt-in for Mode Off.
	config.Profile = { Mode = "Off", AllowOffLive = true }
end

if not BenchConfig.RelaxLimits then
	return config
end

config.Server = {
	RotateEvery = ROTATE_EVERY,
	Limits = {
		-- RelFps stays at the shipped 60 reliable frames per second.
		RelBps = 4194304, -- 4 MB/s
		RelBpsBurst = 8388608,
		-- The handshake carries the per-player event rate and burst as u16 values.
		-- At the wire maximum a flush sends a burst of 1,000 events in four frames.
		EventsPerFrame = 256,
		EventsPerSecond = 65535,
		EventsBurst = 65535,
		-- The heap limit covers retained decode memory per player.
		HeapPerSecond = 16777216, -- 16 MB/s
		HeapBurst = 67108864,
		RpcInFlightTotal = 64,
	},
	OutboundBytesPerSecond = 8388608, -- 8 MB/s per player, server -> client
	OutboundBurst = 16777216,
	BacklogSoft = 8388608,
	BacklogHard = 33554432,
	MemoryCeiling = 67108864,
	-- Handler CPU limits apply per player. Signet ships with 2 ms/s and a 50 ms burst.
	HandlerCpu = { PerSecond = 0.1, Burst = 2.5 },
}

return config
