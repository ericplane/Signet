--!strict
-- Runtimes share these configuration defaults and internal limits.

local Defaults = {}

Defaults.Config = table.freeze({
	Profile = table.freeze({
		Mode = "Integrity",
		TagBytes = 4,
		SaltIds = true,
		-- Hybrid uses Blake3 on B and V and on large frames, and Poly1305 elsewhere.
		-- Either algorithm can also sign every frame.
		Mac = "Hybrid",
		AllowOffLive = false, -- a published server refuses Mode "Off" unless true
		-- Integrity signs server-to-client frames only when this option is Signed.
		ServerToClient = "Unsigned",
	}),
	Server = table.freeze({
		Policy = "Quarantine",
		KickMessage = "Connection rejected",
		GuardStrike = "None",
		Limits = table.freeze({ -- wire order in WELCOME
			RelFps = 60,
			RelFpsBurst = 300,
			RelBps = 32768,
			RelBpsBurst = 65536,
			UnrelFps = 60,
			UnrelFpsBurst = 120,
			UnrelBps = 16384,
			UnrelBpsBurst = 32768,
			MaxRelFrame = 16384,
			MaxUnrel = 960,
			EventsPerFrame = 256,
			EventsPerSecond = 600,
			EventsBurst = 1200,
			HeapPerSecond = 1048576,
			HeapBurst = 4194304,
			RpcInFlightTotal = 16,
			FlushHz = 60,
		}),
		OutboundBytesPerSecond = 32768,
		OutboundBurst = 65536,
		BacklogSoft = 262144,
		BacklogHard = 1048576,
		MemoryCeiling = 1572864,
		LowMaxAge = 1.0,
		HelloTimeout = 60,
		ConfirmTimeout = 30, -- seconds before an alert or a kick with KickOnTimeout
		KickOnTimeout = false,
		RotateEvery = 300,
		PlayerPosition = nil :: any, -- player-to-Vector3 lookup for Net.Near
		MaxRewind = 1.0,
		-- The handler budget counts CPU seconds per player.
		HandlerCpu = table.freeze({ PerSecond = 0.002, Burst = 0.05 }),
		ShieldCpu = 0.008, -- inbound CPU seconds per Heartbeat across all players
		-- Phase aims steady traffic at the last Heartbeat before the server frame.
		-- Timer uses a fixed interval.
		ClientFlush = "Phase",
	}),
	Client = table.freeze({
		-- Auto selects ServerRandom only if key generation looks likely to exceed two
		-- seconds.
		KeyExchange = "Auto",
	}),
	Debug = table.freeze({ ProfileDetail = false, SizeTable = false }),
})

-- These keys can change on a running server. Only Profile and Server.Limits are locked
-- after the first HELLO.
Defaults.LiveKeys = table.freeze({
	["Server.Policy"] = true,
	["Server.GuardStrike"] = true,
	["Server.OutboundBytesPerSecond"] = true,
	["Server.OutboundBurst"] = true,
	["Server.PlayerPosition"] = true,
	["Server.HandlerCpu"] = true,
	["Server.ShieldCpu"] = true,
	["Debug.ProfileDetail"] = true,
	["Debug.SizeTable"] = true,
})

-- The client mirrors each player's bucket for each member.
Defaults.RatePresets = table.freeze({
	Default = table.freeze({ PerSecond = 60, Burst = 120 }),
	Input = table.freeze({ PerSecond = 60, Burst = 300 }),
	Action = table.freeze({ PerSecond = 10, Burst = 20 }),
	Economy = table.freeze({ PerSecond = 2, Burst = 4 }),
	Chat = table.freeze({ PerSecond = 2, Burst = 5 }),
	Upload = table.freeze({ PerSecond = 1, Burst = 4 }),
	Rpc = table.freeze({ PerSecond = 20, Burst = 40 }),
})

-- OnInvalid depends on the environment. QueueBeforeReady defaults to false for Low
-- priority.
Defaults.EventOptions = table.freeze({
	Delivery = "Reliable",
	Priority = "Normal",
	RatePreset = "Default",
	Cost = 1,
	Hot = false,
	Broadcast = "Auto",
	Chunk = false,
	AllowUnknown = false,
	AllowCustom = false,
})
Defaults.CallOptions = table.freeze({
	Timeout = 10,
	TimeoutMax = 60,
	RatePreset = "Rpc",
	InFlight = 4,
	InFlightMax = 16,
	Idempotent = false,
	CancelOnTimeout = false,
	Cost = 1,
})

Defaults.Caps = table.freeze({

	BucketRefillServer = 1.1,
	BucketRefillClientMirror = 0.9,
	MinFrameCharge = 64,
	PerEventJitterSeconds = 1.0, -- server burst = declared burst + 1 s x rate
	UnchargedSeconds = 10, -- seconds of refill banked for uncharged records in Wire/Records
	GapCreditThreshold = 0.25,
	GapCreditGrace = 0.1,
	GapCreditMaxSeconds = 5,
	GapCreditExpiry = 10, -- seconds for a backlog to clear over a slow connection
	InboundBacklogFrames = 600,
	InboundBacklogBytes = 262144,
	RehelloCooldown = 60,
	LossySeconds = 10,
	-- After this many consecutive failures to open R or B frames, the client requests
	-- fresh keys.
	ResyncFrames = 256,
	-- The client requests fresh keys after this many seconds of receiving only
	-- broadcasts under a missing group key.
	LostKeySeconds = 10,
	-- The minimum delay adds five seconds to RehelloCooldown.
	ResyncClientCooldown = 65,

	HandshakeCpuPerHeartbeat = 0.002,
	-- This queue exceeds Roblox's 700-player limit so HELLO messages can be served in
	-- order without dropping any.
	HandshakeQueue = 1024,
	ClientRekeysPerPlayer = 3,
	CryptoRehellosPerPlayer = 2, -- unscored CONFIRM MAC failures answered with REHELLO reason 4
	NewKeyCooldown = 5,
	WelcomeRefireSeconds = 2,
	WelcomeFailuresPerKey = 3,
	HelloBackoffBase = 2,
	HelloBackoffFactor = 1.5,
	HelloBackoffMax = 10,
	HelloBackoffJitter = 0.25,
	ClientWaitReadyTimeout = 30,
	ClientKeygenSliceDesktop = 0.002,
	ClientKeygenSliceLoading = 0.006,
	ServerPreloadSliceEmpty = 0.012,
	ClientExchangeSyncMaxKeygen = 0.008,
	ServerRandomKeygenProjection = 2.0,

	ClientStartupEvents = 128,
	ClientStartupBytes = 16384,
	ServerStartupRecords = 4096,
	ServerStartupBytes = 1048576,
	HoldRecordsPerDefine = 256,
	HoldBytesPerDefine = 65536,
	HoldBytesPerPlayer = 262144,
	NotRequiredSeconds = 30,
	PreListenerC2S = 64, -- fair share per player per event of max(4, ceil(64 / activePlayers))
	PreListenerC2SMinPerPlayer = 4,
	PreListenerS2CEvents = 4096,
	PreListenerS2CBytes = 1048576,
	IterMax = 1024, -- fair share per player per event of max(8, ceil(max / activePlayers))
	IterMinPerPlayer = 8,
	LatestKeys = 1024,
	-- Each sweep forgets keys idle for this many seconds. Sweeps run at the same
	-- interval.
	LatestKeySeconds = 60,
	RefreshResends = 3, -- resends per key after the last Fire under Refresh
	SuspendedListeners = 64,
	NotRegisteredWarnSeconds = 10,
	LeaveReadSeconds = 30,

	ClientFlushHz = 60,
	-- Above ClientFlushHz, RelFps and UnrelFps must each cover FlushHz. UnrelBps must
	-- cover FlushHz * 64 / 0.9.
	ClientFlushHzMax = 240,
	ClientFlushBank = 3, -- idle flush periods banked against mirrored frame tokens
	ClientFramesPerFlush = 8, -- R frames per client flush within the mirrored budget
	-- Once a steady stream finds its lead in Phase mode, it requests a PHASE at this
	-- interval in seconds. Each timestamp tick takes 1 / PhaseStampHz seconds.
	PhaseEvery = 1,
	PhaseStampHz = 10000,
	PhaseStale = 2.5, -- seconds without a PHASE before the client's timer runs again
	PhaseMissStep = 0.00025, -- seconds earlier to aim after each missed server frame
	PhaseProbeFloor = 0.9, -- minimum fraction of mirrored frame capacity for a probe
	-- For each key generation, this R sequence number lets the server invite the client
	-- to request PHASE.
	PhaseAfter = 64,
	ServerFramesPerFlush = 8, -- R frames per ready player per flush within Budget.Room
	ServerExtraBytesPerFlush = 524288, -- bytes per flush across players after each first frame
	DatagramsPerPlayer = 4,
	DatagramsBroadcast = 8,
	DatagramsClient = 1,
	UnicastReserveMin = 4096, -- bytes per second or 25% of the budget if higher
	UnicastReserveFraction = 0.25,
	UnicastReserveBurst = 16384,
	BulkBytesPerPlayer = 4194304,
	BroadcastOverBudgetFraction = 0.75,
	BroadcastOverBudgetWindow = 5,
	FanoutUseFireAllFrames = 30,
	FireAllUnicastWarnRate = 20,
	StreamInitialBytes = 256,
	StreamShrinkWindow = 10,
	PayloadScratchBytes = 16384,

	-- A client can freeze. Silently abandon its reassembly after this many seconds
	-- without a chunk.
	FragIdleSeconds = 120,

	ManualRotateMinSeconds = 5,
	RetiredEpochSeconds = 2,

	RpcOutstandingS2C = 32,
	RpcZombies = 16,
	RpcNoHandlerWait = 5,
	RpcAllowanceMin = 0.25,
	RpcAllowanceMax = 5,
	RpcAllowanceBase = 0.1,
	RpcSilentAfterRefusals = 256,
	RpcSilentQuietSeconds = 10,
	IdempotencyKeyMaxBytes = 64,
	IdempotencyRecords = 64,
	IdempotencyWaiters = 32,
	IdempotencyTtlMin = 120,
	IdempotencyTtlTimeoutFactor = 4,
	IdempotencyReplyBytes = 262144,

	NoBootHeartbeats = 2,
	WatchdogEveryFires = 256,
	PresenceSeconds = 60, -- between checks that every session's player is still here

	OwnerStampRefresh = 1,
	OwnerStaleSeconds = 5,
	ShutdownFlushSeconds = 25,

	LogPerKeyPerSecond = 1,
	LogGlobalPerSecond = 20,
	WhyRing = 32,

	TimestampFuture = 0.05,
})

return table.freeze(Defaults)
