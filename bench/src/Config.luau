--!strict
-- Edit ReplicatedStorage.Bench.Config before pressing Play. The server and clients
-- share these settings.
--
-- Only = "Blink" selects one library. Scenarios = { "EntitiesMoving20" } selects one
-- scenario. Duration sets measured seconds per pair. MinPlayers sets the Team Test
-- client count.
--
-- Preset selects a run from PRESETS below. Rounds overrides its repeat count.
-- StartAfter resumes after a library. Exclude skips individual pairs.

export type AttackConfig = {
	Replays: number,
	ReplaySeconds: number,
	GarbageCalls: number,
	GarbageSeconds: number,
	GarbagePerOtherRemote: number,
	OversizeCalls: number,
	OversizeBytes: number,
	OversizeSeconds: number,
	BombRepeats: number,
	DrainMax: number,
	UploadMax: number,
	FrozenFrameMs: number?,
	FrozenWait: number?,
}

export type StallConfig = {
	Frame: number,
	Hold: number,
	Frames: number,
	Continue: boolean,
	Settle: number,
	Recover: number,
}

export type StallTestConfig = {
	Scenario: string,
	Seconds: number,
	Recovers: boolean,
	Signal: string?,
}

export type RemeasureConfig = {
	Max: number,
	Abs: number,
	Rel: number,
	Cells: { [string]: { string } },
}

export type Config = {
	Preset: string?,
	Libraries: string | { string },
	Only: string?,
	Skip: { string },
	Exclude: { [string]: string | { string } },
	StartAfter: string?,
	StartAt: string?,
	Resumes: { RunId: string?, Round: number?, After: string?, Pass: string?, Loaded: (string | { string })? }?,
	Stall: StallConfig,
	StallTest: StallTestConfig,
	Remeasure: RemeasureConfig | false,
	DriftWork: boolean,
	Scenarios: string | { string },
	MinPlayers: number,
	PlayerWaitTimeout: number,
	AdmitRejoins: boolean,
	StartDelay: number,
	OrderProbe: number,
	CallProbe: number,
	LabelProbe: number,
	LoadAll: boolean,
	ColdStart: boolean,
	Ballast: (string | { string })?,
	Repeat: number,
	Rounds: number?,
	LaterRounds: { string }?,
	Shuffle: boolean,
	Alternate: boolean,
	ByScenario: boolean,

	Baseline: number,
	Warmup: number,
	Gap: number,
	Duration: number,
	Drain: number,
	Quiet: number,
	SetupTimeout: number,
	SetupSettle: number,
	ResultTimeout: number,

	EntityCount: number,
	BoolCount: number,
	EntityRateLow: number,
	StaticFiresPerFrame: number,
	SmallRate: number,
	StressRate: number,
	BurstSize: number,
	BurstInterval: number,
	BurstCount: number,
	BoolRate: number,
	MixedRate: number,
	RpcConcurrency: number,
	RpcTimeout: number,
	InventoryItems: number,
	InventoryRate: number,
	UploadItems: number,
	UploadRate: number,
	TargetCount: number,
	TargetRate: number,
	HitRate: number,
	ManyEvents: number,
	ManyRate: number,
	CrowdEntities: number,
	CrowdRate: number,
	KeyedRecords: number,
	KeyedRate: number,
	KeyedChurn: number,
	KeyedJoinAt: number,
	Attack: AttackConfig,

	RelaxLimits: boolean,
	SecurityLimits: string,
	SignetMode: string?,
	Impairment: string?,
	Lockstep: any,
	Seed: number,
	PrintTables: boolean,
	PrintClientLines: boolean,
	ShowGui: boolean,
	ProfilerLabels: boolean,
	Capture: boolean,
	CaptureSink: string?,
	CaptureIgnore: { string },
}

local REMEASURE: RemeasureConfig = {
	Max = 2,
	Abs = 1,
	Rel = 0.25,
	Cells = {
		-- State sync ranks server CPU for both S12 scenarios.
		Server = { "EntitiesMoving20", "EntitiesMoving60", "Booleans", "StateCrowd", "StateKeyed" },
		Client = { "SmallEvents", "SmallEventsStress", "Burst" },
	},
}

local Config: Config = {
	-- Select a preset by name or leave nil to keep the settings below.
	Preset = nil,
	-- Use "All" for the regular libraries. Name variants and instruments separately.
	-- Library names ignore case. In a list, "All" fills its position with the
	-- remaining regular libraries.
	Libraries = "All",
	-- A single library name overrides Libraries and Skip. Use it for an isolated
	-- profiler capture.
	Only = nil,
	-- Skip removes these names from "All".
	Skip = {},
	-- Skip scenarios by library with entries such as { Warp10 = { "LargePayload" } }.
	-- Results mark each pair as excluded.
	Exclude = {},
	-- StartAfter skips through the named library. StartAt includes it and takes
	-- precedence. Leave both nil for the full selection.
	StartAfter = nil,
	StartAt = nil,
	-- Resume metadata from the stall guard. RunId and Round identify the original run,
	-- After or Pass selects the continuation, and Loaded restores its load order when
	-- Ballast is nil.
	Resumes = nil,
	-- Choose a scenario ID, a group or an ordered list of either. Groups include Core,
	-- Workloads, StateSync, Security and All. MixedBroadcast60 needs multiple clients
	-- for group selection. Security runs once at the end because attacks can affect
	-- later measurements.
	Scenarios = "All",

	-- Wait for MinPlayers ready clients or PlayerWaitTimeout seconds, then proceed with
	-- the clients present.
	MinPlayers = 1,
	PlayerWaitTimeout = 120,
	-- Admit late joiners at the next pair. Otherwise they watch.
	AdmitRejoins = false,
	StartDelay = 3, -- seconds before the run starts
	-- Number of paired reliable fires used to check delivery order across remotes. Zero
	-- disables the probe.
	OrderProbe = 3000,
	-- Seconds per remote-call timing variant on each peer. Zero disables the probe.
	CallProbe = 2,
	-- Number of new MicroProfiler labels to introduce between label timings. Zero
	-- disables the probe.
	LabelProbe = 1000,
	-- Set up the selected libraries in run order ahead of the first measurement so
	-- every pair shares the same background work. When false, each library loads at its
	-- turn.
	LoadAll = true,
	-- With LoadAll, ColdStart connects last so its callbacks run first. This keeps the
	-- cost of starting each frame out of the last library's measurements.
	ColdStart = true,
	-- Extra libraries to load first without measuring them. Accepts "All", an ordered
	-- list, or nil. Only and LoadAll = false disable ballast.
	Ballast = nil,
	-- Repeat counts rounds through selected pairs. Security runs once.
	Repeat = 1,
	-- A positive integer overrides Repeat after applying the preset. Leave nil to keep
	-- Repeat.
	Rounds = nil,
	-- Repeat only these scenarios after round one or leave nil to repeat all.
	LaterRounds = nil,
	-- Randomise the order each round to reduce bias from run order and heating.
	Shuffle = false,
	-- Without Shuffle, reverse the order on even rounds so no library always runs late.
	-- Security keeps the configured order.
	Alternate = true,
	-- Run the single round scenarios by library, then each repeated scenario across all
	-- libraries in LaterRounds order. LargePayload runs last. False gives each library
	-- one turn for all its scenarios per round.
	ByScenario = false,

	-- All windows use seconds. Baseline samples idle traffic, Warmup primes the send
	-- path and Gap lets it clear. Duration measures sends, Drain counts late deliveries
	-- and Quiet samples idle work again.
	Baseline = 2,
	Warmup = 2,
	Gap = 1,
	Duration = 10,
	Drain = 2,
	Quiet = 3,
	-- Allow this many seconds for setup.
	SetupTimeout = 30,
	-- Allow this many seconds for setup traffic to settle.
	SetupSettle = 2,
	-- Allow this many seconds for client results.
	ResultTimeout = 10,

	EntityCount = 100, -- S1/S2 entities per snapshot
	BoolCount = 1000, -- S4 booleans per message
	-- The low rate uses Hz. The high rate sends every Heartbeat.
	EntityRateLow = 20,
	StaticFiresPerFrame = 10, -- identical S2 snapshots per frame
	SmallRate = 60, -- S3 events (u8, f32) per second per client
	StressRate = 1200, -- S3 stress events per second per client
	BurstSize = 1000, -- S7 events in a single frame
	BurstInterval = 1, -- seconds between S7 bursts
	-- Each burst contributes one independent latency sample. Extend the measured window
	-- to fit this many bursts.
	BurstCount = 30,
	BoolRate = 20, -- S4 Hz
	MixedRate = 20, -- S5 Hz, each direction
	RpcConcurrency = 4, -- concurrent S6 request loops per client
	-- Allow this many seconds for a reply.
	RpcTimeout = 10,
	-- InventoryItems and UploadItems count item records per message.
	InventoryItems = 4000, -- server -> each client
	InventoryRate = 1, -- Hz
	UploadItems = 1000, -- records per client upload
	UploadRate = 0.5, -- Hz
	-- The target list contains replicated instances and is capped at 32 entries.
	TargetCount = 20, -- parts created and entries per target list
	TargetRate = 10, -- Hz, server -> all
	HitRate = 20, -- Hz, each client -> server
	-- ManyRate counts sends per event per second in each direction. The schemas allow
	-- at most 100 distinct events.
	ManyEvents = 100,
	ManyRate = 1,
	-- StateCrowd sends an update for every entity at CrowdRate and measures the age of
	-- the state each client holds.
	CrowdEntities = 150, -- up to 160 across Lync's four packets
	CrowdRate = 30, -- Hz
	-- A snapshot holds at most 4,096 keyed records and a change list holds at most 256.
	KeyedRecords = 2000,
	KeyedRate = 10, -- Hz
	KeyedChurn = 0.01, -- fraction of records changed per tick
	-- Clients drop their records and rejoin this many seconds into measurement.
	KeyedJoinAt = 5,
	-- One client drives the security scenarios.
	Attack = {
		Replays = 1000, -- captured messages to replay
		ReplaySeconds = 1, -- seconds to send replays
		GarbageCalls = 2000, -- malformed calls on the message remote
		GarbageSeconds = 2, -- seconds to send malformed calls
		-- Measure each other remote separately. Keep its call count below the queue
		-- limit for remotes without listeners.
		GarbagePerOtherRemote = 25,
		OversizeCalls = 20, -- oversized calls per attack
		OversizeBytes = 512 * 1024, -- bytes per oversized call
		OversizeSeconds = 2, -- seconds to send oversized calls
		BombRepeats = 3, -- repeats per X5 variant, 0.3 s apart
		DrainMax = 20, -- maximum seconds to drain calls
		-- Allow this many seconds for the upload. The ordered reply confirms earlier
		-- reliable calls reached the server.
		UploadMax = 180,
		-- Frames longer than FrozenFrameMs milliseconds trigger cleanup. Stop the
		-- security pass if the client remains frozen after FrozenWait seconds.
		FrozenFrameMs = 1000,
		FrozenWait = 30,
	},
	-- A stall requires Frames consecutive server frames longer than Frame seconds
	-- spanning at least Hold seconds. Continue allows recovery when frames stay normal
	-- for Settle seconds within Recover seconds.
	Stall = { Frame = 2, Hold = 60, Frames = 3, Continue = true, Settle = 10, Recover = 60 },
	-- For the StallTest adapter, Scenario starts a busy loop of Seconds per frame.
	-- Recovers lets cleanup stop it. Signal selects Heartbeat (default) or
	-- PreSimulation.
	StallTest = { Scenario = "ManyEvents", Seconds = 15, Recovers = false },
	-- For Cells on each realm, retry when CPU noise exceeds both Abs ms/s and Rel times
	-- the reading. Max limits extra attempts. False or Max = 0 disables retries.
	Remeasure = REMEASURE,
	-- Time two fixed workloads during the settle wait to track CPU drift outside
	-- measured windows.
	DriftWork = true,

	-- Raise configurable library limits for throughput tests. False uses shipped
	-- limits.
	RelaxLimits = true,
	-- Ranked security runs use shipped limits. With "shipped", RelaxLimits skips
	-- attacks so LiveSecurity can run them separately. Use "raised" to include attacks
	-- under raised limits.
	SecurityLimits = "shipped",
	-- Use nil for Integrity or "Off" for unsigned traffic. Select SignetOff alongside
	-- Signet to compare both profiles on one server.
	SignetMode = nil,
	-- Name the expected Studio preset or leave nil for an unimpaired run. Apply it with
	-- bench/tools/netsim.luau so the report can verify it.
	Impairment = nil,
	-- Set true or supply options to time libraries in shared frames. Nil selects a
	-- regular run. Cases lists scenario IDs or "Frame". Warmup, Seconds and
	-- FrameSeconds are durations in seconds. Control names a library or is false. Order
	-- selects AllPerFrame or OnePerFrame. Trim is the fraction removed from each tail.
	-- Probes enables calibration.
	Lockstep = nil,

	-- All adapters share this seed to reproduce the same payloads.
	Seed = 20261006,
	PrintTables = true, -- human summary tables in Output at the end
	PrintClientLines = true, -- one extra line per client result
	ShowGui = true, -- client leaderboard ScreenGui
	-- Emit MicroProfiler labels for phases and calls. Leave off for timing because each
	-- label adds work inside the measured call.
	ProfilerLabels = false,
	-- Capture server and client Output for the Log panel. CaptureSink optionally
	-- streams it to a local sink URL.
	Capture = true,
	CaptureSink = "http://127.0.0.1:34873",
	-- Lines matching these Lua patterns stay out of captures.
	CaptureIgnore = { "^%[Roblox%]", "^CorePackages%." },
}

-- A Luau table cannot store nil, so presets use this marker to clear a key.
local NONE = table.freeze({})

-- Live presets specify their own timings so local Studio edits cannot change them.
local function live(keys: { [string]: any }): { [string]: any }
	local preset: { [string]: any } = {
		Only = NONE,
		Skip = {},
		MinPlayers = 1,
		Repeat = 1,
		LaterRounds = NONE,
		Shuffle = false,
		ByScenario = false,
		LoadAll = true,
		Ballast = NONE,
		StartDelay = 3,
		Baseline = 2,
		Warmup = 2,
		Gap = 1,
		Duration = 10,
		Drain = 2,
		SetupSettle = 2,
		ResultTimeout = 60,
		SignetMode = NONE,
		Impairment = NONE,
		ProfilerLabels = false,
		Capture = true,
		CaptureSink = NONE,
		Stall = { Frame = 2, Hold = 60, Frames = 3, Continue = true, Settle = 10, Recover = 60 },
		Remeasure = REMEASURE,
	}
	for key, value in keys do
		preset[key] = value
	end
	return preset
end

-- A longer baseline reduces the noise in the idle cost subtracted from CPU samples.
local CPU_BASELINE = 3

-- Each peer shares a native code budget. Load Signet after native competitors to avoid
-- displacing them. Use the same workloads and order for every impaired network.
local function impaired(name: string): { [string]: any }
	return live({
		Libraries = { "RemoteEvent", "Blink", "Zap", "Courier", "Signet", "SignetOff" },
		Scenarios = {
			"EntitiesMoving20",
			"EntitiesMoving60",
			"MixedStrings",
			"RpcRoundTrip",
			"InstanceRefs",
			"ManyEvents",
		},
		RelaxLimits = true,
		Quiet = 1,
		Baseline = CPU_BASELINE,
		Duration = 30,
		Repeat = 3,
		Impairment = name,
		-- These runs measure latency.
		Remeasure = false,
	})
end

-- Server allocations can cost more after 30 to 65 minutes. ByScenario runs client
-- measurements first.
local CPU_CELLS = table.clone(REMEASURE.Cells.Client)
table.move(REMEASURE.Cells.Server, 1, #REMEASURE.Cells.Server, #CPU_CELLS + 1, CPU_CELLS)

local PRESETS: { [string]: { [string]: any } } = {
	-- Runs the security suite with each library's shipped limits.
	Security = { Scenarios = "Security", RelaxLimits = false, LoadAll = false },
	-- Checks the live setup and CPU calibration against RemoteEvent, Blink and Signet.
	Pilot = live({
		Libraries = { "RemoteEvent", "CpuCalibration", "Blink", "Signet" },
		Scenarios = {
			"EntitiesMoving20",
			"EntitiesMoving60",
			"EntitiesStatic",
			"Burst",
			"LargePayload",
			"OversizedCalls",
		},
		RelaxLimits = true,
		Quiet = 1,
		Baseline = CPU_BASELINE,
	}),
	-- LiveAll repeats the ranked CPU scenarios. With shipped security limits, run
	-- LiveSecurity separately. SignetSigned and SignetOff appear beside Signet without
	-- ranks. Warp10 runs last.
	LiveAll = live({
		Libraries = { "All", "SignetSigned", "SignetOff", "Warp10" },
		Scenarios = "All",
		RelaxLimits = true,
		Baseline = 2,
		Quiet = 3,
		Repeat = 2,
		LaterRounds = CPU_CELLS,
		ByScenario = true,
	}),
	-- LiveShort loads the whole field and uses LiveAll's windows and rounds for three
	-- libraries, Signet and its three variants. It selects Core, Workloads and
	-- StateSync.
	LiveShort = live({
		Libraries = {
			"RemoteEvent",
			"NetRayCompile",
			"Courier",
			"Signet",
			"SignetSigned",
			"SignetOff",
			"SignetBlake3",
		},
		Scenarios = { "Core", "Workloads", "StateSync" },
		Ballast = "All",
		RelaxLimits = true,
		Baseline = 2,
		Quiet = 3,
		Repeat = 2,
		LaterRounds = CPU_CELLS,
	}),
	-- Runs the ranked security suite on the whole field under shipped limits, after
	-- LiveAll.
	LiveSecurity = live({
		Libraries = { "All", "SignetSigned", "SignetOff" },
		Scenarios = "Security",
		RelaxLimits = false,
		LoadAll = false,
		Quiet = 3,
	}),
	-- Runs crowd and keyed state sync on the selected libraries with raised limits.
	LiveState = live({
		Libraries = {
			"RemoteEvent",
			"Blink",
			"Zap",
			"Courier",
			"Lync",
			"Satset",
			"Signet",
			"SignetOff",
		},
		Scenarios = "StateSync",
		RelaxLimits = true,
		Quiet = 1,
		Repeat = 3,
		Baseline = CPU_BASELINE,
	}),
	-- Measures the ranked CPU scenarios with the field loaded as ballast.
	LiveCpu = live({
		Libraries = {
			"RemoteEvent",
			"Courier",
			"Zap",
			"Blink",
			"BlinkBlox",
			"Signet",
			"SignetSigned",
			"SignetOff",
		},
		Scenarios = { "EntitiesMoving20", "EntitiesMoving60", "Booleans", "SmallEvents", "SmallEventsStress", "Burst" },
		Ballast = "All",
		RelaxLimits = true,
		Quiet = 1,
		Repeat = 3,
		Baseline = CPU_BASELINE,
	}),
	-- Compares Signet with SignetBlake3 on the ranked CPU scenarios, with the field
	-- loaded as ballast. Six rounds take about 45 minutes.
	LiveBlake3 = live({
		Libraries = { "Signet", "SignetBlake3" },
		Scenarios = { "EntitiesMoving20", "EntitiesMoving60", "Booleans", "SmallEvents", "SmallEventsStress", "Burst" },
		Ballast = "All",
		RelaxLimits = true,
		Quiet = 1,
		Repeat = 6,
		Baseline = CPU_BASELINE,
	}),
	-- Runs the latency scenarios under the named Studio network preset.
	ImpairedWiFi = impaired("HomeWiFi"),
	-- Runs the latency scenarios under the 4G network preset.
	Impaired4G = impaired("4G"),
	-- Runs the latency scenarios under the Bad3G network preset.
	Impaired3G = impaired("Bad3G"),
	-- Times the selected libraries in shared frames in one Play Solo session.
	Lockstep = {
		Libraries = { "RemoteEvent", "Blink", "Zap", "ByteNet", "Lync", "Signet", "SignetOff" },
		Lockstep = { Cases = { "EntitiesMoving20", "EntitiesMoving60", "ManyEvents", "Frame" }, Seconds = 20 },
		Only = NONE,
		Skip = {},
		RelaxLimits = true,
		MinPlayers = 1,
	},
	-- Adds the Signet source in bench/prev/src to the same lockstep comparison.
	LockstepPrev = {
		Libraries = {
			"RemoteEvent",
			"Blink",
			"Zap",
			"ByteNet",
			"Lync",
			"Signet",
			"SignetOff",
			"SignetPrev",
		},
		Lockstep = { Cases = { "EntitiesMoving20", "EntitiesMoving60", "ManyEvents", "Frame" }, Seconds = 20 },
		Only = NONE,
		Skip = {},
		RelaxLimits = true,
		MinPlayers = 1,
	},
}
if Config.Preset ~= nil then
	local preset = PRESETS[Config.Preset]
	if preset then
		for key, value in preset do
			(Config :: any)[key] = if value == NONE then nil else value
		end
	else
		local known = {}
		for name in PRESETS do
			table.insert(known, name)
		end
		table.sort(known)
		warn(
			`[Bench] unknown Config.Preset '{Config.Preset}' (known: {table.concat(known, ", ")}); the keys run as written`
		)
	end
end
local rounds = Config.Rounds
if rounds ~= nil then
	if type(rounds) == "number" and rounds >= 1 and rounds == math.floor(rounds) and rounds < math.huge then
		Config.Repeat = rounds
	else
		warn(`[Bench] Config.Rounds must be nil or a whole number from 1, got {rounds}; {Config.Repeat} round(s) run`)
	end
end

return Config
