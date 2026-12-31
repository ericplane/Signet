--!strict
-- ServerScriptService/SignetConfig.luau (optional, every key has a default)
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local config: Net.Config = {
	Profile = { -- server-authoritative: clients adopt it from the Welcome
		Mode = "Integrity", -- "Integrity" (every frame signed) | "Off"
		TagBytes = 4,
		SaltIds = true,
		Mac = "Hybrid", -- "Hybrid" (Blake3 on broadcasts and large frames) | "Poly1305"
	},
	Server = {
		Policy = "Quarantine",
		KickMessage = "Connection rejected",
		GuardStrike = "None",
		Limits = { -- DECLARED rates, sent in the Welcome; server refills at 1.1x, client mirror 0.9x
			RelFps = 60, RelFpsBurst = 300, RelBps = 32768, RelBpsBurst = 65536,
			UnrelFps = 60, UnrelFpsBurst = 120, UnrelBps = 16384, UnrelBpsBurst = 32768,
			MaxRelFrame = 16384, MaxUnrel = 960,
			EventsPerFrame = 256, EventsPerSecond = 600, EventsBurst = 1200,
			HeapPerSecond = 1048576, HeapBurst = 4194304,
			RpcInFlightTotal = 16, FlushHz = 60,
		},
		OutboundBytesPerSecond = 32768, OutboundBurst = 65536,
		BacklogSoft = 262144, BacklogHard = 1048576, MemoryCeiling = 1572864, LowMaxAge = 1.0,
		HelloTimeout = 60, ConfirmTimeout = 30, KickOnTimeout = false,
		RotateEvery = 300,
		PlayerPosition = nil, -- live; (player: Player) -> Vector3?, used by Net.Near
		MaxRewind = 1.0,
	},
	Client = { KeyExchange = "X25519" }, -- tests only; live clients choose per device
	Debug = { ProfileDetail = false, SizeTable = false }, -- live; inert outside Studio
}
return config
