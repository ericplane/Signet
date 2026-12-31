--!optimize 1
--!strict
-- Stats keeps counters, sample windows and drop history. The history stores user ids so
-- departed players can be collected.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Types = require(script.Parent.Parent.Types)
local Const = require(script.Parent.Parent.Core.Const)
local Raise = require(script.Parent.Parent.Core.Raise)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Log = require(script.Parent.Log)
local Tab = require(script.Parent.Parent.Sched.Tab)

type Runtime = Shapes.Runtime

local SAMPLE_RING = 1024
local SAMPLE_BYTES = SAMPLE_RING * 4 -- one f32 per sample
local WHY_RING = Defaults.Caps.WhyRing
local DECODE_CLASSES = { "Structural", "Budget", "Value", "Race", "Policy" }
-- Security counters use flat keys of the form Key.Part for each lane or decode class.
local SPLIT: { [string]: { string } } = {
	GateDrops = Const.Lanes,
	MacFailures = Const.Lanes,
	DecodeFailures = DECODE_CLASSES,
	Tickets = Const.TicketOutcomes,
	Signals = Const.SignalKinds,
	Shield = Const.ShieldCounters,
	Resync = Const.ResyncCounters,
}

type Sampler = { Values: buffer, Count: number, Next: number } -- Next is a byte offset
type WhyRecord = { Reason: string, At: number, UserId: number?, Detail: string? }

local Stats = {}

local function zeros(fields: { string }): { [string]: number }
	local map: { [string]: number } = {}
	for _, field in fields do
		map[field] = 0
	end
	return table.freeze(map)
end
-- Members share frozen zero counters until their first drop. Only calls allocate RPC
-- counters.
local NO_DROPS = zeros(Const.DroppedFields)
local NO_CALLS = zeros(Const.RpcFields)
local EMPTY = table.freeze({})
local SESSION =
	{ Connecting = "Joining", Keyx = "Joining", Await = "Confirming", Est = "Ready", Quarantined = "Quarantined" }

local function newSampler(): Sampler
	return { Values = buffer.create(SAMPLE_BYTES), Count = 0, Next = 0 }
end

function Stats.Init(rt: Shapes.Runtime): ()
	local security: { [string]: number } = {}
	for _, key in Const.SecurityCounters do
		local parts = SPLIT[key]
		if parts ~= nil then
			for _, part in parts do
				security[`{key}.{part}`] = 0
			end
		else
			security[key] = 0
		end
	end
	local lanes = {}
	for _, lane in Const.Lanes do
		lanes[lane] = { FramesIn = 0, FramesOut = 0, BytesIn = 0, BytesOut = 0 }
	end
	rt.Stats = {
		Members = {},
		Security = security,
		Lanes = lanes,
		Samples = { FlushMs = newSampler(), DecodeMs = newSampler(), GcKb = newSampler() },
	}
end

-- Keep frequently updated counters in eight slots. Allocate private history only after
-- a drop.
local NO_HISTORY = table.freeze({ __index = table.freeze({ Why = EMPTY, WhyHead = 0, _ByReason = EMPTY }) })

function Stats.Member(rt: Shapes.Runtime, ms: Shapes.MemberState): Shapes.MemberStats
	local kind = ms.Record.Kind
	local stats = {
		Sent = 0,
		Received = 0,
		BytesOut = 0,
		BytesIn = 0,
		Dropped = NO_DROPS,
		Rpc = if kind == "Call" or kind == "CallClient" then table.clone(NO_CALLS) else NO_CALLS,
		FireAllFrames = 0,
	}
	local typed: Shapes.MemberStats = setmetatable(stats, NO_HISTORY) :: any
	rt.Stats.Members[ms.FullName] = typed
	return typed
end

function Stats.Count(rt: Shapes.Runtime, key: string, n: number?): ()
	local security = rt.Stats.Security
	security[key] = (security[key] or 0) + (n or 1)
end

-- Net.Debug.Why needs each player's drops by member. Store each reason, count and last
-- drop time together in a flat list.
local function lose(ps: Shapes.PlayerState, ms: Shapes.MemberState, reason: string, now: number)
	local drops = ps.Drops or {}
	ps.Drops = drops
	local list = drops[ms.FullName]
	if list == nil then
		drops[ms.FullName] = { reason, 1, now }
		return
	end
	local at = table.find(list, reason) or #list + 1
	list[at] = reason
	list[at + 1] = (list[at + 1] or 0) + 1
	list[at + 2] = now
end

--- Records one recipient's loss without counting the whole send again.
function Stats.DropCopy(rt: Shapes.Runtime, ms: Shapes.MemberState, reason: string, player: Shapes.PlayerRef): ()
	local ps = rt.PlayerStates[player]
	if ps ~= nil then
		lose(ps, ms, reason, rt.FrameNow)
	end
end

function Stats.Drop(
	rt: Shapes.Runtime,
	ms: Shapes.MemberState?,
	reason: string,
	player: Shapes.PlayerRef?,
	detail: string?
): ()
	if ms == nil then
		return
	end
	local stats = ms.Stats
	local head = stats.WhyHead % WHY_RING + 1
	local ring: { any } = stats.Why
	local record: WhyRecord? = ring[head]
	if record == nil then
		-- The first drop needs private counters, totals by reason and a history ring.
		if ring == EMPTY then
			ring = table.create(WHY_RING) :: { any }
			stats.Why, stats.Dropped, (stats :: any)._ByReason = ring, table.clone(NO_DROPS), {}
		end
		record = { Reason = reason, At = 0, UserId = nil, Detail = nil }
		ring[head] = record
	end
	stats.WhyHead = head
	local field: string? = (Const.DropField :: any)[reason]
	if field ~= nil then
		stats.Dropped[field] += 1
	end
	local byReason = (stats :: any)._ByReason
	byReason[reason] = (byReason[reason] or 0) + 1
	local slot = record :: WhyRecord
	slot.Reason = reason
	slot.Detail = detail
	-- Game code can start delivery between frames by calling Iter on early events, so
	-- catch up first. The Heartbeat's cached clock keeps a flood of drops from reading
	-- the clock each time.
	Tab.CatchUp(rt)
	slot.At = rt.FrameNow
	if player == nil then
		slot.UserId = nil
		return
	end
	local ps = rt.PlayerStates[player]
	if ps ~= nil then
		slot.UserId = ps.UserId
		lose(ps, ms, reason, slot.At)
	else
		slot.UserId = rt.Host.UserId(player)
	end
end

function Stats.Sample(rt: Shapes.Runtime, sampler: "FlushMs" | "DecodeMs" | "GcKb", value: number): ()
	local ring: Sampler = rt.Stats.Samples[sampler]
	local at = ring.Next
	buffer.writef32(ring.Values, at, value)
	ring.Next = (at + 4) % SAMPLE_BYTES
	if ring.Count < SAMPLE_RING then
		ring.Count += 1
	end
end

--- Wraps a callback in MicroProfiler labels for Studio.
function Stats.Labelled(name: string, fn: (...any) -> ()): (...any) -> ()
	return function(...: any)
		debug.profilebegin(name)
		fn(...)
		debug.profileend()
	end
end

-- The nearest-rank percentile is zero for an empty sample. Only readers copy and sort
-- the samples.
local function percentile(sorted: { number }, p: number): number
	local n = #sorted
	if n == 0 then
		return 0
	end
	return sorted[math.clamp(math.ceil(p * n), 1, n)]
end

-- Only the first Count slots hold samples until the window fills.
local function sortedSamples(ring: Sampler): { number }
	local count, values = ring.Count, ring.Values
	local out: { number } = table.create(count, 0)
	local at = 0
	for i = 1, count do
		out[i] = buffer.readf32(values, at)
		at += 4
	end
	table.sort(out)
	return out
end

-- Include Aim and Lo in the client's phase flush counters while PHASE has samples.
local function phaseStats(rt: Shapes.Runtime): Types.PhaseStats?
	local T, slots = rt.Tab, Tab.Slots
	if T == nil then
		return nil
	end
	local out: { [string]: number } = {}
	for i, name in Const.PhaseCounts do
		out[name] = T[slots.COUNTS + i - 1]
	end
	if T[slots.DT] and T[slots.SAMPLES] > 0 then
		out.AimMs = T[slots.AIM] * 1000
		out.LoMs = T[slots.LO] * 1000
	end
	return out :: any
end

function Stats.Snapshot(rt: Shapes.Runtime): Types.NetStats
	Tab.Close(rt)
	local store = rt.Stats
	local definitions: { [string]: any } = {}
	for name, stats in store.Members do
		definitions[name] = {
			Sent = stats.Sent,
			Received = stats.Received,
			BytesOut = stats.BytesOut,
			BytesIn = stats.BytesIn,
			Dropped = table.clone(stats.Dropped),
			DroppedByReason = table.clone((stats :: any)._ByReason),
			Rpc = table.clone(stats.Rpc),
		}
	end
	local security: { [string]: any } = {}
	for _, key in Const.SecurityCounters do
		local parts = SPLIT[key]
		if parts ~= nil then
			local nested = {}
			for _, part in parts do
				nested[part] = store.Security[`{key}.{part}`] or 0
			end
			security[key] = nested
		else
			security[key] = store.Security[key] or 0
		end
	end
	local lanes: { [string]: any } = {}
	for lane, counters in store.Lanes do
		lanes[lane] = table.clone(counters)
	end
	local flush = sortedSamples(store.Samples.FlushMs)
	local decode = sortedSamples(store.Samples.DecodeMs)
	local gc = sortedSamples(store.Samples.GcKb)
	local profile = rt.Profile
	return {
		Realm = rt.Realm,
		Kernel = if profile.Mode == Const.Mode.Off
			then "None"
			elseif profile.Blake3 == "All" then "Blake3All"
			elseif profile.Blake3 then "Blake3"
			else "Poly1305",
		Definitions = definitions,
		Frames = {
			FlushP50 = percentile(flush, 0.5),
			FlushP95 = percentile(flush, 0.95),
			FlushP99 = percentile(flush, 0.99),
			DecodeP50 = percentile(decode, 0.5),
			DecodeP95 = percentile(decode, 0.95),
			GcP99 = percentile(gc, 0.99),
		},
		Security = security,
		Lanes = lanes,
		Phase = phaseStats(rt),
	}
end

local function pending(s: Shapes.Stream?): number
	if s == nil then
		return 0
	end
	return math.max(0, s.Count - s.Head + 1)
end

--- Recounts at the cap and when taking a snapshot. A listener that errors or is
--- cancelled after yielding dies outside Dispatch.Run and leaves its slot counted.
function Stats.CountSuspended(ps: Shapes.PlayerState): number
	local threads = ps.SuspendedThreads
	if threads == nil then
		return ps.SuspendedListeners
	end
	local count = 0
	for co in threads do
		if coroutine.status(co) == "dead" then
			threads[co] = nil
		else
			count += 1
		end
	end
	ps.SuspendedListeners = count
	return count
end

function Stats.SessionName(session: Shapes.ServerSession?): any
	return if session ~= nil then (SESSION :: any)[session.State] or "None" else "None"
end

local function startupDrops(ps: Shapes.PlayerState): { [string]: number }
	local out: { [string]: number } = {}
	local drops = ps.Drops
	if drops ~= nil then
		for path, list in drops do
			local at = table.find(list, Const.Drop.StartupOverflow)
			if at ~= nil then
				out[path] = list[at + 1]
			end
		end
	end
	return out
end

function Stats.PlayerSnapshot(rt: Shapes.Runtime, player: Shapes.PlayerRef): Types.PlayerStats
	local ps: Shapes.PlayerState? = if rt.PlayerStates ~= nil then rt.PlayerStates[player] else nil
	local session: Shapes.ServerSession? = if rt.Sessions ~= nil then rt.Sessions[player] else nil
	local inPerSecond, outPerSecond = 0, 0
	local holds = 0
	if ps ~= nil then
		local now = rt.Clock.Now()
		local elapsed = now - ps.MeterAt
		if elapsed >= 1 then
			-- Keep the closed window stable for other readers in this frame.
			inPerSecond = (ps.BytesIn - ps.MeterIn) / elapsed
			outPerSecond = (ps.BytesOut - ps.MeterOut) / elapsed
			ps.MeterRateIn = inPerSecond
			ps.MeterRateOut = outPerSecond
			ps.MeterAt = now
			ps.MeterIn = ps.BytesIn
			ps.MeterOut = ps.BytesOut
		elseif ps.MeterRateIn ~= nil then
			inPerSecond = ps.MeterRateIn
			outPerSecond = ps.MeterRateOut or 0
		elseif elapsed > 0 then
			inPerSecond = (ps.BytesIn - ps.MeterIn) / elapsed
			outPerSecond = (ps.BytesOut - ps.MeterOut) / elapsed
		end
		for _, hold in ps.Holds do
			holds += pending(hold.Records)
		end
	end
	local startup = if session ~= nil and not session.DrainComplete then pending(session.Rel) else 0
	return {
		BytesInPerSecond = inPerSecond,
		BytesOutPerSecond = outPerSecond,
		Score = if ps ~= nil then ps.ScoreHigh + ps.ScoreLow else 0,
		Strikes = if ps ~= nil then table.clone(ps.Strikes) :: any else {},
		Quarantined = ps ~= nil and ps.Quarantined,
		Queues = {
			Startup = startup,
			Hold = holds,
			PreListener = if ps ~= nil then ps.PreListenerCount else 0,
			Iter = if ps ~= nil then ps.IterCount else 0,
			BacklogBytes = if session ~= nil then session.BacklogBytes else 0,
			InboundBacklog = if ps ~= nil then ps.Inbound.Count else 0,
		},
		MemoryBytes = if ps ~= nil then ps.Memory else 0,
		RpcInFlight = if ps ~= nil then ps.RpcInFlight else 0,
		Zombies = if ps ~= nil then ps.Zombies else 0,
		SuspendedListeners = if ps ~= nil then Stats.CountSuspended(ps) else 0,
		Rekeys = if ps ~= nil then ps.Rekeys else 0,
		InboundLost = if ps ~= nil then ps.InboundLost else 0,
		StartupDroppedByDefinition = if ps ~= nil and ps.StartupDropped > 0 then startupDrops(ps) else {},
		Session = Stats.SessionName(session),
		Hellos = if session ~= nil then (session :: any)._Hellos or 0 else 0,
		LastRefusal = if session ~= nil then (session :: any)._Refused else nil,
	}
end

--- Issues FANOUT_USE_FIREALL in Studio if a list or filter reaches every ready player
--- frame after frame.
function Stats.ListReached(rt: Shapes.Runtime, ms: Shapes.MemberState, reached: number): ()
	local total = 0
	for _, session in rt.Sessions do
		if session.ReadyFired then
			total += 1
		end
	end
	if total == 0 or reached < total then
		ms.Stats.FireAllFrames = 0
		return
	end
	local frames: { [Shapes.MemberState]: number } = rt.Sched.Fanout.FullFrame
	local last = frames[ms]
	if last == rt.Frame then
		return
	end
	ms.Stats.FireAllFrames = if last == rt.Frame - 1 then ms.Stats.FireAllFrames + 1 else 1
	frames[ms] = rt.Frame
	if ms.Stats.FireAllFrames >= Defaults.Caps.FanoutUseFireAllFrames then
		Log.Once(
			rt,
			"FANOUT_USE_FIREALL:" .. ms.FullName,
			"FANOUT_USE_FIREALL",
			"Info",
			Const.Prefix
				.. ms.FullName
				.. " is sent to every ready player each frame through a list or filter; FireAll encodes and seals it once."
		)
	end
end

local NO_PLAYER: { [string]: string } = {
	Fire = "the first argument is not a Player (got %s), so nothing was sent. The server's Fire takes the player first.",
	FireList = "its list holds something that is not a Player (got %s), which was skipped. It takes a list of players.",
	FireExcept = "it was given something that is not a Player (got %s) and leaves nobody out for it. It takes the player, or a list of players, who must not get the value.",
}

--- Reports a send in Studio when the recipient is not a player.
function Stats.NoPlayer(rt: Shapes.Runtime, ms: Shapes.MemberState, verb: string, value: any): ()
	local got: string, sims = typeof(value), Raise.SimPlayer(value, rt.Default)
	-- A table or userdata can raise in __tostring.
	if type(value) ~= "table" and got ~= "nil" and got ~= "userdata" then
		got = `{got} {string.sub(tostring(value), 1, 40)}`
	end
	Log.OncePer(
		rt,
		`SEND_NO_PLAYER:{ms.FullName}.{verb}`,
		"SEND_INVALID",
		"Warn",
		`{Const.Prefix}{ms.FullName}.{verb}: {if sims
			then (if verb == "FireExcept" then "cannot exclude " else "cannot reach ") .. sims
			else string.format(NO_PLAYER[verb], got)}`,
		ms.FullName
	)
end

--- Checks the recipients in given. A simulated player is a table, so a caller can pass
--- one player as whole and have it mistaken for a list.
function Stats.NoPlayers(
	rt: Shapes.Runtime,
	ms: Shapes.MemberState,
	verb: string,
	given: { [any]: boolean },
	whole: any
): ()
	for value in given do
		if not rt.Host.IsPlayer(value) then
			local isWhole = Raise.SimPlayer(whole, rt.Default) ~= nil and not rt.Host.IsPlayer(whole)
			return Stats.NoPlayer(rt, ms, verb, if isWhole then whole else value)
		end
	end
end

function Stats.UnicastRateAdvisory(rt: Shapes.Runtime, ms: Shapes.MemberState): ()
	if not rt.Studio then
		return
	end
	local t = if rt.FrameNow > 0 then rt.FrameNow else rt.Clock.Now()
	local start = ms.FireAllWindow
	if start == nil or t - start >= 1 then
		ms.FireAllWindow = t
		ms.FireAllCount = 1
		return
	end
	local count = (ms.FireAllCount :: number) + 1
	ms.FireAllCount = count
	-- Check ms.Warned before building the log key. Otherwise every send above the limit
	-- builds the same string for a warning already logged.
	if count > Defaults.Caps.FireAllUnicastWarnRate and not ms.Warned.FIREALL_UNICAST_RATE then
		ms.Warned.FIREALL_UNICAST_RATE = true
		Log.Once(
			rt,
			"FIREALL_UNICAST_RATE:" .. ms.FullName,
			"FIREALL_UNICAST_RATE",
			"Warn",
			Const.Prefix
				.. ms.FullName
				.. '.FireAll sends unicast copies more than 20 times per second; consider Delivery = "Latest" or Broadcast = "Always".'
		)
	end
end

return Stats
