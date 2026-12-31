--!strict
-- Defines the benchmark workloads, their directions and their send schedules.

local Config = require(script.Parent.Parent.Config)

export type Scenario = {
	Id: string,
	Label: string,
	Title: string,
	Direction: string, -- "S2C" | "C2S" | "Both" | "RPC" | "Attack"
	NeedServer: { string },
	NeedClient: { string },
	ServerMessage: string?,
	ServerRate: number?, -- Hz or math.huge for every Heartbeat
	ServerPerFrame: number?, -- sends per firing frame (default 1)
	Moving: boolean?,
	ClientMessage: string?,
	ClientRate: number?, -- Hz or math.huge for every Heartbeat
	ClientPerFrame: number?,
	BurstSize: number?,
	BurstInterval: number?,
	ClientDither: boolean?,
	Rpc: boolean?,
	MultiClient: boolean?, -- in "All" only for runs with Config.MinPlayers > 1
	Group: string?,
	-- Unordered or unreliable delivery prevents pairing by arrival order. Record the
	-- reason latency is unavailable.
	Unordered: string?,
	-- Shared/Security runs this attack for the Attack direction.
	Attack: string?,
	-- S11 shares each rate across all events in turn, even within a frame.
	Spread: boolean?,
	-- S10 needs the target parts created before the run.
	Targets: boolean?,
	SetupMetrics: boolean?,
	-- S12 selects Crowd or Records.
	State: string?,
	-- Missing adapter functions can leave a supported scenario unranked. Show "not
	-- adapted yet" in that case.
	NotAdapted: boolean?,
	Note: string,
}

local EVERY_FRAME = math.huge

local list: { Scenario } = {
	{
		Id = "EntitiesMoving20",
		Label = "S1",
		Title = `{Config.EntityCount} moving entities, FireAll @ {Config.EntityRateLow} Hz`,
		Direction = "S2C",
		NeedServer = { "SendEntities" },
		NeedClient = { "OnEntities" },
		ServerMessage = "Entities",
		ServerRate = Config.EntityRateLow,
		Moving = true,
		Note = "Fresh positions/rotations/hp/flags every send: the realistic bandwidth case.",
	},
	{
		Id = "EntitiesMoving60",
		Label = "S1",
		Title = `{Config.EntityCount} moving entities, FireAll every Heartbeat (~60 Hz)`,
		Direction = "S2C",
		NeedServer = { "SendEntities" },
		NeedClient = { "OnEntities" },
		ServerMessage = "Entities",
		ServerRate = EVERY_FRAME,
		Moving = true,
		Note = "As S1 at the frame rate.",
	},
	{
		Id = "EntitiesStatic",
		Label = "S2",
		Title = `{Config.EntityCount} identical entities x{Config.StaticFiresPerFrame} per frame, FireAll`,
		Direction = "S2C",
		NeedServer = { "SendEntities" },
		NeedClient = { "OnEntities" },
		ServerMessage = "Entities",
		ServerRate = EVERY_FRAME,
		ServerPerFrame = Config.StaticFiresPerFrame,
		Moving = false,
		Note = "COMPRESSION ARTIFACT: the same payload repeated inside one frame is what most published "
			.. "benchmarks measure; Roblox's transport zstd collapses repeats in batched buffers.",
	},
	{
		Id = "SmallEvents",
		Label = "S3",
		Title = `(u8, f32) events, {Config.SmallRate}/s per client`,
		Direction = "C2S",
		NeedServer = { "OnSmall" },
		NeedClient = { "SendSmall" },
		ClientMessage = "Small",
		ClientRate = Config.SmallRate,
		ClientDither = true,
		Note = "Typical input-style traffic.",
	},
	{
		Id = "SmallEventsStress",
		Label = "S3",
		Title = `(u8, f32) events, {Config.StressRate}/s per client`,
		Direction = "C2S",
		NeedServer = { "OnSmall" },
		NeedClient = { "SendSmall" },
		ClientMessage = "Small",
		ClientRate = Config.StressRate,
		Note = "Above most libraries' default per-event rate limits; see RelaxLimits.",
	},
	{
		Id = "Booleans",
		Label = "S4",
		Title = `{Config.BoolCount} random booleans, FireAll @ {Config.BoolRate} Hz`,
		Direction = "S2C",
		NeedServer = { "SendBools" },
		NeedClient = { "OnBools" },
		ServerMessage = "Bools",
		ServerRate = Config.BoolRate,
		Moving = true,
		Note = "Bit-packing vs one byte per boolean.",
	},
	{
		Id = "MixedStrings",
		Label = "S5",
		Title = `struct with short strings + nested optionals, both ways @ {Config.MixedRate} Hz`,
		Direction = "Both",
		NeedServer = { "SendMixed", "OnMixed" },
		NeedClient = { "OnMixed", "SendMixed" },
		ServerMessage = "Mixed",
		ServerRate = Config.MixedRate,
		Moving = true,
		ClientMessage = "Mixed",
		ClientRate = Config.MixedRate,
		ClientDither = true,
		Note = "Strings, optionals and nesting; wrappers validate by hand (Shared/Validate.luau).",
	},
	{
		Id = "RpcRoundTrip",
		Label = "S6",
		Title = `request/response echo, {Config.RpcConcurrency} concurrent callers per client`,
		Direction = "RPC",
		NeedServer = { "HandleEcho" },
		NeedClient = { "Echo" },
		Rpc = true,
		Note = "Latency percentiles and calls/s. Libraries without request/response are skipped.",
	},
	{
		Id = "Burst",
		Label = "S7",
		Title = `{Config.BurstSize} (u8, f32) events in ONE frame every {Config.BurstInterval} s`,
		Direction = "C2S",
		NeedServer = { "OnSmall" },
		NeedClient = { "SendSmall" },
		ClientMessage = "Small",
		BurstSize = Config.BurstSize,
		BurstInterval = Config.BurstInterval,
		ClientDither = true,
		Note = "Blink-style stress: CPU per burst, and whether the library throttles or drops.",
	},
	{
		Id = "MixedBroadcast60",
		Label = "S8",
		Title = "S5 struct to every client, FireAll every Heartbeat (~60 Hz): per-frame fan-out",
		Direction = "S2C",
		NeedServer = { "SendMixed" },
		NeedClient = { "OnMixed" },
		ServerMessage = "Mixed",
		ServerRate = EVERY_FRAME,
		Moving = true,
		MultiClient = true,
		Note = "MULTI-CLIENT: run in Team Test with 4-16 clients (MinPlayers) and compare SrvHeartbeat and SrvMs95 "
			.. "across client counts. A small broadcast every frame is where per-player work shows: one engine call "
			.. "per player per send for per-copy libraries, one per frame for batching ones.",
	},
	-- Shared/Payloads supplies S9 and later workloads. Config sets sizes and rates.
	{
		Id = "LargePayload",
		Label = "S9",
		Title = `inventory sync: {Config.InventoryItems} item records (~64 KB) to all @ {Config.InventoryRate} Hz, `
			.. `{Config.UploadItems} (~16 KB) from each client @ {Config.UploadRate} Hz`,
		Direction = "Both",
		NeedServer = { "SendInventory", "OnUpload" },
		NeedClient = { "OnInventory", "SendUpload" },
		ServerMessage = "Inventory",
		ServerRate = Config.InventoryRate,
		Moving = true,
		ClientMessage = "Upload",
		ClientRate = Config.UploadRate,
		Group = "Workloads",
		Note = "Initial state sync, inventories, plot or map data: whether one large message arrives at all, and its "
			.. "bytes, latency and CPU. About 16 B per record in a tight encoding; table-based libraries send more.",
	},
	{
		Id = "InstanceRefs",
		Label = "S10",
		Title = `Instance references: {Config.TargetCount} targets (Instance, hp, pos) to all @ {Config.TargetRate} Hz, `
			.. `hits (Instance, pos, normal, weapon) from each client @ {Config.HitRate} Hz`,
		Direction = "Both",
		NeedServer = { "SendTargets", "OnHit" },
		NeedClient = { "OnTargets", "SendHit" },
		ServerMessage = "Targets",
		ServerRate = Config.TargetRate,
		Moving = true,
		ClientMessage = "Hit",
		ClientRate = Config.HitRate,
		ClientDither = true,
		Targets = true,
		Group = "Workloads",
		Note = "Hit events, targets, tools. The targets are Workspace.BenchTargets' anchored parts and the players; "
			.. "each library sends Instances the way its documentation says, and the preflight checks their identity.",
	},
	{
		Id = "ManyEvents",
		Label = "S11",
		Title = `{Config.ManyEvents} distinct events (u16, f32), each fired {Config.ManyRate}/s each way, spread over `
			.. "the frames",
		Direction = "Both",
		NeedServer = { "SendMany", "OnMany" },
		NeedClient = { "OnMany", "SendMany" },
		ServerMessage = "Many",
		ServerRate = Config.ManyEvents * Config.ManyRate,
		Moving = true,
		ClientMessage = "Many",
		ClientRate = Config.ManyEvents * Config.ManyRate,
		Spread = true,
		SetupMetrics = true,
		Group = "Workloads",
		Note = "Big games have 100+ remotes: per-event overhead in bytes per message and remotes the library uses; "
			.. "setup time and heap cover the library's whole setup (all S1-S11 definitions, wall time).",
	},
	{
		Id = "StateCrowd",
		Label = "S12",
		Title = `crowd over budget: {Config.CrowdEntities} entities' state (id, seq, pos, yaw) to all @ {Config.CrowdRate} Hz`,
		Direction = "S2C",
		NeedServer = { "SendCrowd" },
		NeedClient = { "OnCrowd" },
		ServerMessage = "Crowd",
		ServerRate = Config.CrowdRate,
		Moving = true,
		Group = "StateSync",
		State = "Crowd",
		NotAdapted = true,
		Unordered = "latest-state delivery: S12 reports the age of the state each client's game holds instead",
		Note = "Every entity's newest state, more than any budget carries: the age of the state each client's game holds "
			.. "(sampled every frame), the entities never updated in the window, and older states handed to the game.",
	},
	{
		Id = "StateKeyed",
		Label = "S12",
		Title = `keyed churn with a late joiner: {Config.KeyedRecords} records, {Config.KeyedChurn * 100} % changed at `
			.. `{Config.KeyedRate} Hz, every client rejoins {Config.KeyedJoinAt} s into the window`,
		Direction = "S2C",
		NeedServer = { "SendRecords", "JoinRecords" },
		NeedClient = { "OnRecords" },
		ServerMessage = "Records",
		ServerRate = Config.KeyedRate,
		Moving = true,
		Group = "StateSync",
		State = "Records",
		NotAdapted = true,
		Unordered = "keyed state: S12 reports the late joiner's convergence and the final state's correctness instead",
		Note = "Keyed records with a 1 % field churn; mid-window every client drops its copy and rejoins: KB/s, the time "
			.. "until it holds an exact server state again, and whether its records equal the server's at the end.",
	},
	-- One client attacks and the server measures the effect on the game.
	{
		Id = "CraftedValues",
		Label = "X1",
		Title = "crafted values through the library's own client API (NaN, inf, out of range, wrong types, 100 KB)",
		Direction = "Attack",
		NeedServer = { "OnSmall" },
		NeedClient = { "SendSmall" },
		Attack = "CraftedValues",
		Note = "An executor calling the game's networking API with values the game never sends. Counted per value: "
			.. "rejected before sending, never delivered, delivered as sent, sanitized or invalid (Shared/Validate).",
	},
	{
		Id = "RemoteSpyRefire",
		Label = "X2",
		Title = `remote spy: one captured message re-fired {Config.Attack.Replays} times in {Config.Attack.ReplaySeconds} s`,
		Direction = "Attack",
		NeedServer = { "OnSmall" },
		NeedClient = { "SendSmall" },
		Attack = "RemoteSpyRefire",
		Note = "The common exploit workflow: capture a call with a remote spy, fire it again and again. How many copies "
			.. "reach the handler, the server's frame time and memory, and how long until it recovers.",
	},
	{
		Id = "MalformedCalls",
		Label = "X3",
		Title = `{Config.Attack.GarbageCalls} malformed FireServer calls on the library's remotes`,
		Direction = "Attack",
		NeedServer = { "OnSmall" },
		NeedClient = { "SendSmall" },
		Attack = "MalformedCalls",
		Note = "Random buffers and strings, truncated messages, wrong argument counts and types, huge numbers: invalid "
			.. "values that reached the handler, server script errors, and whether the library still works.",
	},
	{
		Id = "OversizedCalls",
		Label = "X4",
		Title = `{Config.Attack.OversizeCalls} FireServer calls of {Config.Attack.OversizeBytes // 1024} KB on the library's remote`,
		Direction = "Attack",
		NeedServer = { "OnSmall" },
		NeedClient = { "SendSmall" },
		Attack = "OversizedCalls",
		Note = "A large string, buffer and table in turn: what reached the handler, server ms per message, peak "
			.. "memory, and whether the library still works.",
	},
	{
		Id = "NestedBombs",
		Label = "X5",
		Title = "nested table and buffer bombs, raw and through the library's API",
		Direction = "Attack",
		NeedServer = { "OnSmall" },
		NeedClient = { "SendSmall" },
		Attack = "NestedBombs",
		Note = "Tables nested 50 / 500 / 5,000 deep, 50,000 keys or elements, 1,000 buffers, buffers at the leaves, the "
			.. "captured message in unexpected places, mixed nesting; each variant several times.",
	},
}

local Scenarios = {
	List = list,
	ById = {} :: { [string]: Scenario },
	EVERY_FRAME = EVERY_FRAME,
}
for _, s in list do
	Scenarios.ById[s.Id] = s
end

Scenarios.GROUPS = { "Core", "Workloads", "StateSync", "Security" }

--- Both peers use Config.Duration in seconds. Extend S7 when necessary to fit
--- Config.BurstCount bursts.
function Scenarios.Seconds(s: Scenario): number
	if s.BurstSize and s.BurstInterval then
		return math.max(Config.Duration, Config.BurstCount * s.BurstInterval)
	end
	return Config.Duration
end

--- Fall back to the label when a scenario has no explicit group.
function Scenarios.GroupOf(s: Scenario): string
	if s.Group then
		return s.Group
	end
	local letter, number = string.match(s.Label, "^(%a)(%d+)")
	if letter == "X" then
		return "Security"
	end
	if letter == "S" and tonumber(number) and (tonumber(number) :: number) >= 9 then
		return "Workloads"
	end
	return "Core"
end

local function groupNamed(name: string): string?
	if string.lower(name) == "all" then
		return "All"
	end
	for _, g in Scenarios.GROUPS do
		if string.lower(g) == string.lower(name) then
			return g
		end
	end
	return nil
end

-- Expand IDs and groups once each. With every set, groups retain multi-client
-- scenarios.
local function named(wanted: { string }, key: string, quiet: boolean?, every: boolean?): { Scenario }
	local out, seen = {}, {}
	local function add(s: Scenario)
		if not seen[s.Id] then
			seen[s.Id] = true
			table.insert(out, s)
		end
	end
	for _, name in wanted do
		local group = groupNamed(name)
		if group then
			for _, s in list do
				if
					(group == "All" or Scenarios.GroupOf(s) == group)
					and (every or not s.MultiClient or Config.MinPlayers > 1)
				then
					add(s)
				end
			end
			continue
		end
		local found = nil
		for _, s in list do
			if string.lower(s.Id) == string.lower(name) then
				found = s
			end
		end
		if found then
			add(found)
		elseif not quiet then
			warn(
				`[Bench] unknown scenario '{name}' in {key} (an Id from Shared/Scenarios, or a group: `
					.. `All, {table.concat(Scenarios.GROUPS, ", ")})`
			)
		end
	end
	return out
end

--- Return scenarios in configured order. Ranked security requires shipped limits, so
--- runs with raised limits leave attacks for LiveSecurity unless SecurityLimits is
--- "raised" or withSecurity is set.
function Scenarios.Selected(quiet: boolean?, withSecurity: boolean?): { Scenario }
	local sel = Config.Scenarios
	local wanted: { string } = if sel == nil then { "All" } elseif type(sel) == "string" then { sel } else sel :: any
	local chosen = named(wanted, "Config.Scenarios", quiet)
	if withSecurity or Config.RelaxLimits ~= true or Config.SecurityLimits == "raised" then
		return chosen
	end
	local out = {}
	for _, s in chosen do
		if not s.Attack then
			table.insert(out, s)
		end
	end
	return if #out > 0 then out else chosen
end

--- Expand the scenario IDs and groups in Config.Exclude.
function Scenarios.Named(wanted: { string }, key: string): { Scenario }
	return named(wanted, key, false, true)
end

--- List missing capabilities. An empty list means the adapter supports the scenario.
function Scenarios.Missing(
	s: Scenario,
	serverCaps: { [string]: boolean },
	clientCaps: { [string]: boolean }
): { string }
	local missing = {}
	for _, k in s.NeedServer do
		if not serverCaps[k] then
			table.insert(missing, "Server." .. k)
		end
	end
	for _, k in s.NeedClient do
		if not clientCaps[k] then
			table.insert(missing, "Client." .. k)
		end
	end
	return missing
end

return Scenarios
