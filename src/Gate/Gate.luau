--!optimize 2
--!strict
-- The gate checks client frames in order of cost, from shape and limits to replay
-- checks, MAC verification and decoding. Only authenticated frames advance replay
-- state. The whole frame must be structurally valid before dispatch.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)
local Native = require(script.Parent.Parent.Core.Native)
local Reader = require(script.Parent.Parent.Codec.Reader)
local Registry = require(script.Parent.Parent.Schema.Registry)
local Node = require(script.Parent.Parent.Schema.Node)
local Planes = require(script.Parent.Parent.Wire.Planes)
local Refs = require(script.Parent.Parent.Codec.Refs)
local Stats = require(script.Parent.Parent.Features.Stats)
local Log = require(script.Parent.Parent.Features.Log)
local Signal = require(script.Parent.Parent.Core.Signal)
local Kept = require(script.Parent.Parent.Core.Kept)
local Bucket = require(script.Parent.Bucket)
local Bank = require(script.Parent.Bank)
local Violations = require(script.Parent.Violations)
local Backlog = require(script.Parent.Backlog)
local Shield = require(script.Parent.Shield)
local PlayerState = require(script.Parent.Parent.Session.PlayerState)
local Server = require(script.Parent.Parent.Session.Server)
local LatestRx = require(script.Parent.Parent.Sched.LatestRx)
local Wake = require(script.Parent.Parent.Sched.Wake)

-- Use plain framing until the runtime links Security/Frame.
local Frame = CryptoLink.Frame

type Runtime = Shapes.Runtime
type PlayerState = Shapes.PlayerState
type ServerSession = Shapes.ServerSession

local GATE = Const.Gate
local FRAME = Const.Frame
local STATUS = Const.Status
local CTRL_CONFIRM, CTRL_BATCH, CTRL_RUN = Const.Ctrl.Confirm, Const.Ctrl.Batch, Const.Ctrl.Run
local LEAF_MODE = { Numeric = true, Plain = true, Struct = true } -- shared with Wire/Records
local Caps = Defaults.Caps
local MAX_ARGS = Const.Wire.RefsC2S + 1
local MIN_CHARGE = Caps.MinFrameCharge
local GAP_THRESHOLD = Caps.GapCreditThreshold
local PHASE_STAMP_HZ = Caps.PhaseStampHz
local PHASE_AFTER = Caps.PhaseAfter

local EMPTY_FRAME = buffer.create(0)
local EMPTY_REFS: { any } = table.freeze({} :: { any })
local readu8 = buffer.readu8
local take, available, debit = Bucket.Take, Bucket.Available, Bucket.Debit
local OPEN, SESSION, RX, AMP, EPOCH, KNOWN = 1, 2, 3, 4, 5, 6 -- Gate/Bank slots
local RFRAMES, RBYTES, HEAP, EVENTS, CPU, UFRAMES, UBYTES = 8, 16, 24, 32, 40, 48, 56
local SERVING, ANSWER = 22, 23 -- Stream.Air
local EVENT, CALL, EVENT_U = 1, 2, 5 -- Dispatch kinds
local WATCHDOG_EVERY = 32
-- Sample decode latency on one frame in sixteen on both peers.
local DECODE_SAMPLE_EVERY = 16
local READ_YIELDED = "a t.Custom Read raised: a t.Custom Read must return without yielding: "
	.. "attempt to yield across metamethod/C-call boundary"

local GATE_DROPS: { [string]: string } =
	{ H = "GateDrops.H", R = "GateDrops.R", B = "GateDrops.B", U = "GateDrops.U", V = "GateDrops.V" }
local DECODE_FAILURES: { [string]: string } = {
	Structural = "DecodeFailures.Structural",
	Budget = "DecodeFailures.Budget",
	Value = "DecodeFailures.Value",
	Race = "DecodeFailures.Race",
	Policy = "DecodeFailures.Policy",
	Encode = "DecodeFailures.Structural",
	Ok = "DecodeFailures.Structural",
}

local RecordsModule: any = nil
local DispatchModule: any = nil
local RpcModule: any = nil
local LifecycleModule: any = nil
local TicketsModule: any = nil
@native
local function records(): any
	if RecordsModule == nil then
		RecordsModule = require(script.Parent.Parent.Wire.Records) :: any
	end
	return RecordsModule
end
@native
local function rpc(): any
	if RpcModule == nil then
		RpcModule = (require :: any)(script.Parent.Parent.Rpc.Rpc)
	end
	return RpcModule
end
@native
local function dispatch(): any
	if DispatchModule == nil then
		DispatchModule = require(script.Parent.Parent.Sched.Dispatch) :: any
	end
	return DispatchModule
end
@native
local function lifecycle(): any
	if LifecycleModule == nil then
		LifecycleModule = require(script.Parent.Parent.Session.Lifecycle) :: any
	end
	return LifecycleModule
end
@native
local function tickets(): any
	if TicketsModule == nil then
		TicketsModule = require(script.Parent.Parent.Security.Tickets) :: any
	end
	return TicketsModule
end
local FanoutModule: any = nil
@native
local function fanout(): any
	if FanoutModule == nil then
		FanoutModule = require(script.Parent.Parent.Sched.Fanout) :: any
	end
	return FanoutModule
end
local FlushModule: any = nil
@native
local function flush(): any
	if FlushModule == nil then
		FlushModule = require(script.Parent.Parent.Sched.FlushServer) :: any
	end
	return FlushModule
end

local Gate = {}

@native
local function count(rt: Runtime, key: string)
	local security = rt.Stats.Security
	security[key] = (security[key] or 0) + 1
end

local function laneIn(rt: Runtime, lane: Shapes.Lane, bytes: number)
	local stats = rt.Stats.Lanes[lane]
	if stats ~= nil then
		stats.FramesIn += 1
		stats.BytesIn += bytes
	end
end

-- The cache compares the identity of the profile and configuration tables. A change has
-- to replace the table. A table edited in place keeps the old cache.
local function rebuild(rt: Runtime, g: any)
	local p = rt.Profile
	local config = rt.Config
	local limits = config.Server.Limits
	-- PlainS2C affects only server traffic. Client frames use the session mode.
	local unicast: Shapes.FrameProfile = { Mode = p.Mode, TagBytes = p.TagBytes, Blake3 = p.Blake3 }
	g.ProfileRef = p
	g.ConfigRef = config
	g.Unicast = unicast
	g.OverheadR = Frame.Overhead(unicast, false, 0)
	g.OverheadU = Frame.Overhead(unicast, true, 0)
	g.MaxRel = math.min(limits.MaxRelFrame, Const.Wire.MaxRelFrame)
	g.MaxUnrel = math.min(limits.MaxUnrel, Const.Wire.MaxDatagram)
	g.GenericLeft = math.max(Const.Wire.GenericCeilingMin, 16 * limits.MaxRelFrame)
	g.MaxRewind = config.Server.MaxRewind
	g.EventCap = limits.EventsPerFrame
	g.Detail = rt.Studio and config.Debug.ProfileDetail == true
	g.Quick = not g.Detail
	-- Frame.UsesBlake3 includes reliable frames from this size in bytes when the
	-- profile selects Blake3 by payload size.
	local least = g.OverheadR + Const.Wire.Blake3MinPayload
	g.Blake3From = if p.Blake3 == "All" then 0 elseif p.Blake3 then least else math.huge
	g.ShieldCpu = config.Server.ShieldCpu
	g.Phase = config.Server.ClientFlush == "Phase" and config.Server.Limits.FlushHz == Caps.ClientFlushHz
end

@native
local function refresh(rt: Runtime, g: any)
	if g.ProfileRef ~= rt.Profile or g.ConfigRef ~= rt.Config then
		rebuild(rt, g)
	end
end

-- References can be Instances, handles or nil. Only other values need a lookup for
-- simulated players.
@native
local function refsOk(refs: { any }, n: number): boolean
	local fakes = Refs.FakePlayers
	for i = 1, n do
		local v = refs[i]
		if v ~= nil then
			local kind = typeof(v)
			if kind ~= "Instance" and kind ~= "InstanceHandle" and fakes[v] == nil then
				return false
			end
		end
	end
	return true
end

-- The shield adds up inbound CPU time between Heartbeats. Shield.Window closes a window
-- that reaches the budget. A quiet Heartbeat can skip that work.
@native
local function spend(rt: Runtime, g: any, seconds: number)
	local sh, beat = g.Shield, rt.Heartbeats
	if sh.Beat ~= beat then
		sh.Beat, sh.Used = beat, 0
	end
	local used = sh.Used + seconds
	sh.Used = used
	if used >= g.ShieldCpu then
		Wake.Stir(rt)
	end
end

@native
local function watchdog(rt: Runtime)
	local lifecycleModule = LifecycleModule or lifecycle()
	lifecycleModule.Watchdog(rt)
end

function Gate.Init(rt: Runtime): ()
	local g = rt.Gate
	if g == nil then
		g = {}
		rt.Gate = g
	end
	g.Disconnects = {} :: { () -> () }
	g.Reserved = 0
	g.Reader = nil :: Shapes.Reader? -- Reader.New on the first frame
	g.Ctx = nil :: any
	g.ProfileRef = nil :: Shapes.Profile?
	g.ConfigRef = nil :: any
	g.Unicast = nil :: Shapes.FrameProfile?
	g.OverheadR = 0
	g.OverheadU = 0
	g.MaxRel = 0
	g.MaxUnrel = 0
	g.GenericLeft = 0
	g.Detail = false
	g.Quick = false
	g.Blake3From = 0
	-- Frames wait when Shield.Used reaches this limit. Configure triggers a rebuild.
	g.ShieldCpu = rt.Config.Server.ShieldCpu
	g.FrameAt = 0 -- admission time in CPU seconds or zero when idle
	g.WatchdogLeft = 1 -- watchdog due on the first callback
	g.DecodeLeft = 1 -- frames until the next sample, starting with the first
	g.ArrivedAt = 0 -- arrival time for Wire/Records bucket charges
	g.PhaseFrame = -1 -- rt.Heartbeats at the last PhaseStamp reading
	g.PhaseStamp = 0 -- server time before the first R frame of that Heartbeat
	local lanes = rt.Stats.Lanes
	g.LaneR = lanes.R
	g.LaneU = lanes.U
	Shield.Init(rt)
	g.Counts = rt.Stats.Security
end

function Gate.Connect(rt: Runtime): ()
	local g = rt.Gate
	local transport = rt.Transport
	local d: { () -> () } = g.Disconnects
	local function connect(name: Shapes.Lane, handler: (...any) -> ())
		table.insert(d, transport.Connect(name, if rt.Studio then Stats.Labelled("Signet:recv", handler) else handler))
	end
	connect("H", function(player: any, ...: any)
		watchdog(rt)
		local hello = ...
		laneIn(rt, "H", if typeof(hello) == "buffer" then buffer.len(hello) else 0)
		Server.OnHello(rt, player, ...)
	end)
	table.insert(d, transport.Connect("R", Kept.Handler(Gate, "OnR", rt, rt.Studio)))
	table.insert(d, transport.Connect("U", Kept.Handler(Gate, "OnU", rt, rt.Studio)))
	-- Clients never send on B or V. Traffic on either lane trips the alarm.
	connect("B", @native function(player: any)
		Gate.OnTripwire(rt, player, "B")
	end)
	connect("V", @native function(player: any)
		Gate.OnTripwire(rt, player, "V")
	end)
end

function Gate.Disconnect(rt: Runtime): ()
	local g = rt.Gate
	if g == nil or g.Disconnects == nil then
		return
	end
	local list: { () -> () } = g.Disconnects
	g.Disconnects = {}
	for _, disconnect in list do
		pcall(disconnect)
	end
end

-- Admission and rate limits ---------------------------------------------------
-- Refill a Gate/Bank slot in PlayerState as Gate/Bucket does. Keep the overflow and
-- make repeated refills at the same timestamp harmless.
@native
local function level(t: any, at: number, now: number): number
	local tokens, dt = t[at + 1], now - t[at + 2]
	if dt > 0 then
		tokens += dt * t[at + 3]
		local cap = t[at + 4]
		if tokens > cap then
			t[at + 5] += tokens - cap
			tokens = cap
		end
		t[at + 1], t[at + 2] = tokens, now
	end
	return tokens
end

-- Apply the same refill to one member's bucket for this player.
@native
local function memberLevel(b: Shapes.Bucket, now: number): number
	local tokens, dt = b.Tokens, now - b.Last
	if dt > 0 then
		tokens += dt * b.Rate
		local cap = b.Cap
		if tokens > cap then
			b.Spilled += tokens - cap
			tokens = cap
		end
		b.Tokens, b.Last = tokens, now
	end
	return tokens
end

-- A queued record spends event tokens at arrival time. Read the balance without
-- changing it.
@native
local function peek(t: any, at: number, now: number): number
	local tokens, dt = t[at + 1], now - t[at + 2]
	if dt > 0 then
		tokens += dt * t[at + 3]
		local cap = t[at + 4]
		if tokens > cap then
			tokens = cap
		end
	end
	return tokens
end

-- Store the balance calculated from peek at the supplied time.
@native
local function store(t: any, at: number, now: number, tokens: number)
	t[at + 1] = tokens
	if t[at + 2] < now then
		t[at + 2] = now
	end
end

@native
local function refund(t: any, at: number, cost: number)
	local tokens, cap = t[at + 1] + cost, t[at + 4]
	t[at + 1] = if tokens > cap then cap else tokens
end

-- Even an element with only references retains memory. Reserve heap for both bytes and
-- references, capped at the burst so a live limit change cannot make a frame wait
-- forever.
@native
local function reservation(t: any, session: ServerSession, len: number, refCount: number): number
	local reserve = len * session.AmpMax + refCount * session.RefAmpMax
	local cap = t[HEAP + 4]
	return if reserve > cap then cap else reserve
end

-- Charge the lane for a frame, its bytes and its heap reservation, including any gap
-- credit.
@native
local function admitCredit(ps: PlayerState, frames: number, charge: number, reserve: number, now: number): boolean
	local bytes = frames + 8
	if not Bank.Do(take, ps, frames, 1, now) then
		return false
	end
	if Bank.Do(take, ps, bytes, charge, now) then
		if reserve <= 0 or Bank.Do(take, ps, HEAP, reserve, now) then
			if Bank.Do(available, ps, EVENTS, now) >= 1 then
				return true
			elseif reserve > 0 then
				refund(ps, HEAP, reserve)
			end
		end
		refund(ps, bytes, charge)
	end
	refund(ps, frames, 1)
	return false
end

@native
local function admitR(
	g: any,
	ps: PlayerState,
	session: ServerSession,
	len: number,
	refCount: number,
	now: number
): boolean
	local charge = if len < MIN_CHARGE then MIN_CHARGE else len
	local reserve = reservation(ps, session, len, refCount)
	local ft, bt, ht = peek(ps, RFRAMES, now), peek(ps, RBYTES, now), peek(ps, HEAP, now)
	local fits = ft >= 1 and bt >= charge and ht >= reserve and peek(ps, EVENTS, now) >= 1
	if fits then
		ft, bt, ht = ft - 1, bt - charge, ht - reserve
	end
	store(ps, RFRAMES, now, ft)
	store(ps, RBYTES, now, bt)
	store(ps, HEAP, now, ht)
	if fits or admitCredit(ps, RFRAMES, charge, reserve, now) then
		g.Reserved = reserve
		return true
	end
	return false
end

@native
function Gate.AdmitR(
	rt: Runtime,
	ps: PlayerState,
	session: ServerSession,
	len: number,
	now: number,
	refCount: number?
): boolean
	return admitR(rt.Gate, ps, session, len, refCount or 0, now)
end

-- Overflow requires REHELLO subject to cooldown. Ignoring recovery must not extend the
-- period without strikes.
@native
local function overflow(rt: Runtime, ps: PlayerState, session: ServerSession, now: number)
	ps.InboundLost += 1
	session.RSkipped += 1
	Bank.Close(ps)
	count(rt, "InboundLost")
	count(rt, "GateDrops.R")
	Violations.FrameLost(rt, ps, now)
	local outcome = Server.OnInboundOverflow(rt, session, now)
	if outcome == "Rehello" or outcome == "Deferred" then
		Log.Throttled(
			rt,
			`INBOUND_OVERFLOW|{ps.UserId}`,
			"INBOUND_OVERFLOW",
			"Warn",
			if outcome == "Rehello"
				then `Signet: inbound backlog of {rt.Host.Name(ps.Player)} ({ps.UserId}) overflowed; frames were lost and a fresh handshake was requested`
				else `Signet: inbound backlog of {rt.Host.Name(ps.Player)} ({ps.UserId}) overflowed again; frames were lost and a fresh handshake follows when the REHELLO cooldown ends`,
			nil,
			ps.Player
		)
	end
end

@native
local function defer(
	rt: Runtime,
	ps: PlayerState,
	session: ServerSession,
	frame: buffer,
	refs: { any },
	refCount: number,
	now: number
): number
	local g = rt.Gate
	local sh = g.Shield
	if sh.Used >= g.ShieldCpu then
		sh.Waited += 1
		count(rt, "Shield.Deferred")
	end
	if not Backlog.Push(rt, ps, session, frame, refs, refCount, now) then
		overflow(rt, ps, session, now)
		return GATE.Silent
	end
	Backlog.Drain(rt, ps, session, now)
	return GATE.Deferred
end

local function reader(rt: Runtime, g: any): Shapes.Reader
	local r = g.Reader
	if r == nil then
		-- The Lazy crypto kernel runs interpreted Luau.
		r = Reader.New(Native.Interpreted(rt))
		-- The host and Reader.New's C2S direction are the same for every frame.
		r.Host = rt.Host
		g.Reader = r
	end
	return r
end

local function context(rt: Runtime, g: any): any
	local ctx = g.Ctx
	if ctx == nil then
		ctx = {
			Runtime = rt,
			Player = nil,
			Session = nil,
			Lane = "R",
			Direction = "C2S",
			Broadcast = false,
			Reader = reader(rt, g),
			Ids = nil,
			Nested = { Frag = false },
			Events = 0,
			RateRefused = 0,
			Epoch = nil,
			Seq = nil,
			Server = true,
			Members = Registry.IdMap(rt, "C2S"), -- same registry table for the runtime's lifetime
			Preset = true, -- gate sets the fields that change per frame
		}
		g.Ctx = ctx
	end
	return ctx
end

-- Frame decoding --------------------------------------------------------------
-- Settle the reservation against actual retained heap. Later frames pay any excess as
-- debt.
@native
local function parseFrame(
	rt: Runtime,
	g: any,
	ps: PlayerState,
	session: ServerSession,
	lane: Shapes.Lane,
	frame: buffer,
	off: number,
	len: number,
	refs: { any },
	refCount: number,
	seq: number,
	reserved: number,
	now: number,
	arrivedAt: number,
	staged: number?, -- events already read, including a failed last one on U
	failedMember: Shapes.MemberState?,
	failure: number?
): number
	local detail = g.Detail
	local cpu = rt.Clock.Cpu
	-- MAC verification counts towards the Heartbeat budget, so measure from admission.
	local admitted = g.FrameAt
	g.FrameAt = 0
	local left = (g.DecodeLeft or 1) - 1
	local sampled = left <= 0
	g.DecodeLeft = if sampled then DECODE_SAMPLE_EVERY else left
	local started = if sampled or admitted == 0 then cpu() else 0
	if admitted == 0 then
		admitted = started
	end
	if detail then
		debug.profilebegin("Signet:decode")
	end
	local r = g.Reader or reader(rt, g)
	local player = ps.Player
	r.Buf = frame
	r.Limit = off + len
	r.Refs = refs
	r.RefCount = refCount
	r.RefCursor = 0
	r.Skip = false
	if staged == nil then
		r.HeapUsed = 0
	end
	r.FailStatus = 0
	r.FailPath = nil
	r.TicketN = 0
	r.GenericLeft = g.GenericLeft
	-- Timestamps and Guards use arrival time even after a backlog delay or a stall
	-- before the next Heartbeat.
	local serverTime = rt.ServerTimeNow + (arrivedAt - rt.FrameNow)
	r.ServerTime = serverTime
	r.MaxRewind = g.MaxRewind
	r.Sender = player
	local ctx = g.Ctx or context(rt, g)
	ctx.Player = player
	ctx.Session = session
	ctx.Lane = lane
	ctx.Ids = session.IdsC2S
	ctx.Nested.Frag = false
	ctx.Events = staged or 0
	ctx.RateRefused = 0
	ctx.Seq = seq
	ctx.ArrivedAt = arrivedAt
	ctx.Now = arrivedAt -- arrival time for rate checks
	ctx.EventCap = g.EventCap
	ctx.Ps = rt.PlayerStates[player]
	local D = DispatchModule or dispatch()
	local mark = if staged == nil then D.Mark(rt) else 0
	r.ReadFailure = nil
	local ok, status = true, failure or STATUS.Ok
	if failedMember and Const.StatusClass(status) ~= "Structural" and status ~= STATUS.DecodeBudget then
		ok = pcall(Violations.RecordFailure, rt, failedMember, status, player, r.WrapError)
		status = STATUS.Ok
	end
	if ok and status == STATUS.Ok then
		ok, status = pcall((RecordsModule or records()).Parse, rt, ctx, off, off + len)
	end
	if not ok or type(status) ~= "number" then
		-- An unexpected error counts as a structural failure of the frame.
		status = STATUS.Malformed
	end
	local redeemed = rt.Tickets
	if redeemed ~= nil and redeemed.JournalN > 0 then
		tickets().Settle(rt, status ~= STATUS.Ok) -- return tickets on a dropped frame
	end
	local used = r.HeapUsed
	if reserved > used then
		refund(ps, HEAP, reserved - used)
	elseif used > reserved then
		Bank.Do(debit, ps, HEAP, used - reserved, now)
	end
	if detail then
		debug.profileend()
	end
	local result = GATE.Accept
	if status ~= STATUS.Ok then
		D.Rollback(rt, mark)
		count(rt, DECODE_FAILURES[Const.StatusClass(status)])
		local failed = cpu()
		if sampled then
			Stats.Sample(rt, "DecodeMs", (failed - started) * 1000)
		end
		spend(rt, g, failed - admitted)
		local kind = (Const.StatusViolation :: any)[status]
		local reason = Signal.ReadFailure(r.ReadFailure)
		r.ReadFailure = nil
		if kind == nil or (session.Lossy and (Const.MissingStateKinds :: any)[kind]) then
			-- Overflow can lose control state until the next rekey.
			result = GATE.Silent
		elseif reason == READ_YIELDED then
			-- A yielding Read is a game error. Drop the frame without a strike.
			Log.Throttled(
				rt,
				"LISTENER_ERROR:Read",
				"LISTENER_ERROR",
				"Error",
				`Signet: a t.Custom Read yielded reading a frame from {rt.Host.Name(player)} ({ps.UserId}); the frame was dropped without a strike. A Read must return without yielding`,
				nil,
				player
			)
			result = GATE.Silent
		else
			Violations.Strike(rt, player, kind, nil, nil, reason)
			result = GATE.Strike
		end
	else
		local decoded = cpu()
		if sampled then
			Stats.Sample(rt, "DecodeMs", (decoded - started) * 1000)
		end
		local metered = D.Run(rt, player, serverTime)
		-- Charge handler work up to its first yield. Exclude replies, other players'
		-- entries and work already charged to a member budget.
		local finished = cpu()
		spend(rt, g, finished - admitted)
		local tokens = peek(ps, CPU, now) - (finished - decoded - (metered or 0))
		store(ps, CPU, now, tokens)
		if tokens < 0 then
			Shield.Debt(rt, ps, nil, nil, now)
		end
	end
	-- The reader and context survive this frame. Clear their references so the sender
	-- and session can be collected.
	ctx.Player = nil
	ctx.Session = nil
	ctx.Ids = nil
	ctx.Ps = nil
	r.Sender = nil
	r.Skip = false -- decoder may have raised with Skip set
	r.Buf, r.Limit = EMPTY_FRAME, 0
	r.Refs, r.RefCount, r.RefCursor = EMPTY_REFS, 0, 0
	return result
end

-- A failed tag still needs checks against grace and decoy keys.
-- selene: allow(unused_variable)
local function never(...: any): boolean
	return false
end
local previousKeyOpens, decoyKey = never, never
CryptoLink.On(function()
	local Decoy = require(script.Parent.Parent.Security.Decoy) :: any
	previousKeyOpens = Decoy.PreviousKey
	decoyKey = Decoy.Key
end)

-- A refused frame consumes no client sequence number. Carry the skipped count forward
-- to the next check.
@native
local function carrySkipped(ps: PlayerState, session: ServerSession, skip: number)
	local q = ps.Inbound
	if q.Count == 0 then
		session.RSkipped += skip
		return
	end
	local entry = q.Entries[q.Head]
	if entry.Generation == session.Generation then
		entry.Skipped += skip
	end
end

--- Charges buckets at arrival. Each queued frame carries its own count of unchecked
--- sequence numbers.
@native
function Gate.ProcessR(
	rt: Runtime,
	ps: PlayerState,
	session: ServerSession,
	frame: buffer,
	refs: { any },
	refCount: number,
	now: number?,
	arrivedAt: number?,
	skipped: number?
): number
	local g = rt.Gate
	local reserved: number = g.Reserved
	g.Reserved = 0
	refresh(rt, g)
	local fp: Shapes.FrameProfile = g.Unicast
	local clock: number = if now ~= nil then now else rt.Clock.Now()
	local arrival: number = if arrivedAt ~= nil then arrivedAt else clock
	local rx = session.RxR
	if rx == nil then
		if reserved > 0 then
			refund(ps, HEAP, reserved)
		end
		count(rt, "GateDrops.R")
		return GATE.Silent
	end
	local detail = g.Detail
	if detail then
		debug.profilebegin("Signet:open")
	end
	local skip: number = if skipped ~= nil then skipped else session.RSkipped
	if skipped == nil then
		session.RSkipped = 0
	end
	local status, seq = Frame.Check(rx, fp, false, 0, frame, skip)
	local result: number? = nil
	if status ~= FRAME.Ok then
		if status == FRAME.Replay then
			if previousKeyOpens(rt, session, fp, false, frame, clock) then
				result = GATE.Silent
			else
				count(rt, "Replays")
				count(rt, "GateDrops.R")
				Violations.Strike(rt, ps.Player, "Replay")
				result = GATE.Strike
			end
		else
			count(rt, "GateDrops.R")
			Violations.Strike(rt, ps.Player, "Short")
			result = GATE.Strike
		end
	end
	local off, len = 0, 0
	if result == nil then
		local last = rx.Last
		local opened
		opened, off, len = Frame.Open(rt.Crypto, rx, fp, false, 0, frame, seq)
		if opened == FRAME.Ok and seq > last + 1 + skip then
			-- Reliable delivery preserves order, so an honest client leaves no
			-- gaps.
			Shield.SeqGap(rt, ps, session)
		end
		if opened ~= FRAME.Ok then
			count(rt, "MacFailures.R")
			if previousKeyOpens(rt, session, fp, false, frame, clock) then
				result = GATE.Silent
			elseif decoyKey(rt, ps.Player, rx, fp, false, frame, seq, "GateDrops.R") then
				result = GATE.Strike
			elseif session.State == "Await" then
				-- A client crypto failure can surface on the first sealed frame. Treat
				-- it as a handshake failure without a strike.
				count(rt, "GateDrops.R")
				Server.ConfirmMacFailed(rt, session)
				result = GATE.Silent
			else
				count(rt, "GateDrops.R")
				Violations.Strike(rt, ps.Player, "Mac")
				result = GATE.Strike
			end
		end
	end
	if detail then
		debug.profileend()
	end
	if result ~= nil then
		if reserved > 0 then
			refund(ps, HEAP, reserved)
		end
		if skip > 0 then
			carrySkipped(ps, session, skip)
		end
		return result
	end
	if seq == 0 then
		-- Off mode omits the R sequence. Count accepted frames for phasePoint and
		-- PHASE_ASK.
		rx.Last += 1
	end
	local sec = rt.Stats.Security
	sec.FramesIn = (sec.FramesIn or 0) + 1
	if session.State == "Await" then
		-- CONFIRM proves which keys and profile the client adopted. Require it before
		-- dispatch.
		if len < 2 or readu8(frame, off) ~= 0 or readu8(frame, off + 1) ~= CTRL_CONFIRM then
			if reserved > 0 then
				refund(ps, HEAP, reserved)
			end
			if session.Lossy or (fp.Mode == Const.Mode.Off and clock < session.PrevUntil) then
				-- Off mode cannot distinguish a frame sent before Hello under the
				-- previous session.
				return GATE.Silent
			end
			Violations.Strike(rt, ps.Player, "NoConfirm")
			return GATE.Strike
		end
	end
	return parseFrame(rt, g, ps, session, "R", frame, off, len, refs, refCount, seq, reserved, clock, arrival)
end

@native
local function shapeStrike(rt: Runtime, player: Shapes.PlayerRef, drops: string): number
	count(rt, drops)
	Violations.Strike(rt, player, "Shape")
	return GATE.Strike
end

@native
local function notEstablished(rt: Runtime, player: Shapes.PlayerRef, session: ServerSession, state: string): number?
	local private: any = session
	if state == "Await" then
		if private._CryptoFailed then
			count(rt, "GateDrops.R")
			count(rt, "RehandshakeDropped")
			return GATE.Silent
		end
		return nil
	end
	count(rt, "GateDrops.R")
	if private._CryptoRekey or private._CryptoFailed or (state == "Keyx" and session.Keys ~= nil) then
		-- After a crypto or Unquarantine REHELLO and during key generation, discard
		-- frames under previous keys without verification or scoring.
		count(rt, "RehandshakeDropped")
		return GATE.Silent
	end
	if state == "Keyx" or state == "Connecting" then
		Violations.Strike(rt, player, "PreHandshake")
		return GATE.Strike
	end
	return GATE.Silent -- quarantined or closed
end

-- Flush timing and replies ----------------------------------------------------
-- Phase mode counts only frames admitted on arrival. Group them by server Heartbeat.
-- The first frame at or beyond PhaseAfter gets an unsolicited PHASE so the client knows
-- it can send PHASE_ASK. Records identifies the request by sequence, or by the lane's
-- accepted frame count in Off mode.
@native
local function phasePoint(rt: Runtime, g: any, session: ServerSession, open: Shapes.RxState?)
	local rx = open or session.RxR
	-- Each key generation starts with two fresh RxState fields, three in Off mode. The
	-- calculation uses only server time.
	if open == nil and session.State ~= "Est" or rx == nil then
		return
	end
	local frame = g.PhaseFrame
	local at = rx.PhaseAt or -256
	local doubles = at % 256
	if at // 256 == frame and doubles < 255 then
		doubles += 1
	end
	local seq = rx.Last
	-- PHASE echoes the low sequence byte or the Off request token. It includes the
	-- server timestamp in 0.1 ms units modulo 2^24. Since the previous reply, doubles
	-- counts each frame that arrived in the same Heartbeat as its predecessor.
	local ask = rx.PhaseAsk
	if ask == seq or (ask == nil and seq >= PHASE_AFTER) then
		rx.PhaseAsk = false
		records().WritePhase(session.Ctrl, (rx.PhaseToken or seq) % 256, g.PhaseStamp, doubles)
		doubles = 0
		fanout().Mark(rt, session.Player, "R")
	end
	rx.PhaseAt = frame * 256 + doubles
end

@native
local function watchdogDue(g: any): boolean
	local left = (g.WatchdogLeft or 1) - 1
	if left <= 0 then
		g.WatchdogLeft = WATCHDOG_EVERY
		return true
	end
	g.WatchdogLeft = left
	return false
end

-- Every client measures its lead against the same timestamp between flush Heartbeats.
-- Read it before the first admitted frame runs any handlers.
@native
local function stampPhase(rt: Runtime, g: any, now: number)
	g.PhaseFrame = rt.Heartbeats
	g.PhaseStamp = math.floor((rt.ServerTimeNow + (now - rt.FrameNow)) * PHASE_STAMP_HZ) % 16777216
end

-- FlushServer.Answer sends listeners' replies to the sender when the frame ends. A
-- nested frame shares the outer frame's dispatch time, so serve returns nil for it.
@native
local function serve(rt: Runtime, session: ServerSession): { any }?
	local sched = rt.Sched
	local A = if sched ~= nil then sched.Air else nil
	if A == nil or A[SERVING] then
		return nil
	end
	A[SERVING] = session
	return A
end

@native
local function served(rt: Runtime, A: { any }, ps: PlayerState, now: number)
	local session = A[SERVING]
	A[SERVING] = false
	if A[ANSWER] then
		A[ANSWER] = false
		(FlushModule or flush()).Answer(rt, ps, session, now)
	end
end

-- After accepting a frame, let receive handle the next one directly if the session
-- still qualifies.
@native
local function open(
	rt: Runtime,
	g: any,
	ps: PlayerState,
	session: ServerSession,
	epoch: any,
	now: number,
	dgram: boolean
)
	local sched = rt.Sched
	if
		session.State ~= "Est"
		or rt.Sessions[session.Player] ~= session
		or session.RSkipped ~= 0
		or ps.Inbound.Count ~= 0
		or ps.CpuUntil > now
		or not g.Quick
		or sched == nil
		or sched.Dispatch == nil
	then
		return
	end
	local bank: any, tap: any, life = ps, rt.Debug, rt.Lifecycle
	g.Sched, g.Stage, g.Crypto = sched, sched.Dispatch, rt.Crypto
	g.Direct = not rt.Studio
		and #rt.Use.Inbound == 0
		and (tap == nil or tap.Tap == nil)
		and not (life ~= nil and life.Closing)
	local quick: any = bank[KNOWN]
	if not quick or quick.Epoch ~= epoch then
		quick = { Epoch = epoch }
		bank[KNOWN] = quick
	end
	-- A good U frame must not rearm the extra check for a failed reliable tag.
	if not dgram then
		bank[RX] = session.RxR
	elseif bank[EPOCH] ~= epoch then
		bank[RX] = false
	end
	bank[OPEN], bank[SESSION], bank[AMP], bank[EPOCH] = quick, session, session.AmpMax, epoch
end

@native
local function ordinary(rt: Runtime, player: Shapes.PlayerRef, ...: any): number
	local g = rt.Gate
	local n = select("#", ...)
	local frame: buffer = ...
	local refs, refCount = EMPTY_REFS, 0
	if n ~= 1 or typeof(frame) ~= "buffer" then
		if n > MAX_ARGS or typeof(frame) ~= "buffer" then
			return shapeStrike(rt, player, "GateDrops.R")
		end
		refs, refCount = { select(2, ...) }, n - 1
		if not refsOk(refs, refCount) then
			return shapeStrike(rt, player, "GateDrops.R")
		end
	end
	local len = buffer.len(frame)
	local lane = g.LaneR
	if lane ~= nil then
		lane.FramesIn += 1
		lane.BytesIn += len
	end
	local ps = rt.PlayerStates[player]
	if ps == nil or ps.Quarantined then
		count(rt, "GateDrops.R")
		return GATE.Silent
	end
	local session = rt.Sessions[player]
	if session == nil then
		count(rt, "GateDrops.R")
		return GATE.Silent
	end
	local state = session.State
	if state ~= "Est" then
		local early = notEstablished(rt, player, session, state)
		if early ~= nil then
			return early
		end
	end
	ps.BytesIn += len
	-- A listener can call Configure. Read the new epoch on the next frame.
	local epoch = (rt :: any)._FastEpoch
	if g.ProfileRef ~= rt.Profile or g.ConfigRef ~= rt.Config then
		rebuild(rt, g)
	end
	if len > g.MaxRel then
		count(rt, "GateDrops.R")
		Violations.Strike(rt, player, "Oversize")
		return GATE.Strike
	end
	if len < g.OverheadR then
		count(rt, "GateDrops.R")
		Violations.Strike(rt, player, "Short")
		return GATE.Strike
	end
	local now = rt.Clock.Now()
	local last = ps.LastRAt
	ps.LastRAt = now
	if last ~= 0 and now - last > GAP_THRESHOLD then
		Backlog.GapCredit(ps, now - last, now)
	end
	-- Reliable frames must stay in order. Queue behind earlier frames and wait out any
	-- CPU debt or exhausted shield budget.
	if
		ps.Inbound.Count > 0
		or ps.CpuUntil > now
		or g.Shield.Used >= g.ShieldCpu
		or not admitR(g, ps, session, len, refCount, now)
	then
		return defer(rt, ps, session, frame, refs, refCount, now)
	end
	local clock = rt.Clock
	g.FrameAt = if clock.Cpu == clock.Now then now else clock.Cpu()
	if g.Phase and g.PhaseFrame ~= rt.Heartbeats then
		stampPhase(rt, g, now)
	end
	local A = serve(rt, session)
	local result = Gate.ProcessR(rt, ps, session, frame, refs, refCount, now, now)
	g.FrameAt = 0 -- no parsing charge for a refused frame
	if g.Phase and result == GATE.Accept then
		phasePoint(rt, g, session)
	end
	if A ~= nil then
		served(rt, A, ps, now)
	end
	if result == GATE.Accept then
		open(rt, g, ps, session, epoch, now, false)
	end
	return result
end

-- Cached record decoders ------------------------------------------------------
-- All players share a cache of decoder, arity, member, cost, dispatch kind, protection
-- flag, fixed size and LatestKey. True means Latest without a key and false means
-- another delivery mode. A false entry leaves decoding to Wire/Records. Armed.Bump
-- starts a new epoch on a rebind or decoy mark.
local function readable(epoch: any, ms: Shapes.MemberState): any
	local record, options = ms.Record, ms.Record.Options
	local call = record.Kind == "Call"
	local codec = (if call then record.Request else record.Payload :: any).C2S
	local entry: any = false
	local delivery = options.Delivery
	if codec ~= nil and delivery ~= "Unordered" and not options.Idempotent and not ms.Decoy then
		if Node.Own(codec) then
			local fixed = if call then 0 else codec.Size.Fixed or 0
			local kind = if call then CALL elseif delivery == "Reliable" then EVENT else EVENT_U
			local latest = delivery == "Latest" and (options.LatestKey or true)
			entry =
				{ codec.Decode, codec.Arity, ms, options.Cost, kind, not LEAF_MODE[codec._EncodeMode], fixed, latest }
		end
	end
	epoch[ms] = entry
	return entry
end

-- Cache the entry by wire id for this session and its bucket at the negative id.
-- Session/Server clears the cache on new keys, acknowledgements and revocations.
@native
local function learn(rt: Runtime, ps: PlayerState, session: ServerSession, quick: any, id: number): any
	local ids = session.IdsC2S :: Shapes.SaltTables
	local global = if ids.Identity then id else ids.Dec[id]
	local ms = if global ~= nil then Registry.IdMap(rt, "C2S")[global] else nil
	if ms == nil then
		return nil
	end
	local slot, bucket = session.SlotOf[ms.Define], ps.PerMember[ms]
	if ms.Record.Options.RateLimit ~= nil and bucket == nil then
		return nil -- first record creates the bucket
	end
	local entry: any = false
	-- A revoked define loses its slot.
	if slot ~= nil and session.Acks[slot] == 0 then
		entry = quick.Epoch[ms]
		if entry == nil then
			entry = readable(quick.Epoch, ms)
		end
	end
	quick[id], quick[-id] = entry, bucket
	return entry
end

-- Charge handler time to the Heartbeat window and sender. Record where this frame
-- arrived in the server's Heartbeat.
@native
local function finish(
	rt: Runtime,
	ps: PlayerState,
	session: ServerSession,
	now: number,
	admitted: number,
	decoded: number,
	metered: number,
	dgram: boolean
)
	local g = rt.Gate
	local finished = rt.Clock.Cpu()
	spend(rt, g, finished - admitted)
	local tokens = peek(ps, CPU, now) - (finished - decoded - metered)
	store(ps, CPU, now, tokens)
	if tokens < 0 then
		Shield.Debt(rt, ps, nil, nil, now)
	end
	if g.Phase and not dgram then
		local bank: any = ps
		phasePoint(rt, g, session, if bank[SESSION] == session then bank[RX] else nil)
	end
end

-- The active listener needs the runtime, player, player state, session, current time,
-- admission and decode times, server time and datagram flag. A call adds its id and
-- timeout. A yield changes turn because the frame ends before the listener returns. A
-- waiting handler keeps its call record in slot 12.
local call: { any } = table.create(12)
local turn = 0
local function left(co: thread, ok: boolean, err: any)
	turn += 1
	local mine = call
	local rt, player, ps, session, now, admitted, decoded, serverTime, dgram, corr, timeout = table.unpack(mine, 1, 11)
	table.clear(mine)
	local D, S = dispatch(), rt.Sched
	if ok and corr ~= nil then
		call = table.create(12)
		mine[12] = rpc().Left(rt, S.Dispatch.CurMs, player, ps, corr, now + timeout, co)
	end
	D.Left(rt, co, ok, err)
	finish(rt, ps, session, now, admitted, decoded, D.Run(rt, player, serverTime, true), dgram)
	served(rt, S.Air, ps, now)
end

-- Both lanes reach receive after admission and opening. U uses the same admission path
-- even for a replay or failed tag. Leave the first unknown record and the rest of the
-- frame to parseFrame.
@native
local function receive(
	rt: Runtime,
	ps: PlayerState,
	frame: buffer,
	c: number,
	stop: number,
	dgram: boolean,
	seq: number,
	now: number,
	admitted: number,
	reserve: number
): number
	local bank: any, g = ps, rt.Gate
	local quick, session, player = bank[OPEN], bank[SESSION], ps.Player
	local state, cpu, A = g.Stage, rt.Clock.Cpu, g.Sched.Air
	A[SERVING] = session
	local serverTime = rt.ServerTimeNow + (now - rt.FrameNow)
	local r = g.Reader
	r.Buf, r.Limit = frame, stop
	r.HeapUsed = 0
	r.ServerTime = serverTime
	local staged: { any }, i, events = state.Staged, 0, 0
	local failed: Shapes.MemberState?, failure: number? = nil, nil
	while c < stop do
		local at, copies, control = c + 1, 1, 0
		local id = readu8(frame, c)
		if id == 0 and at + 2 < stop then
			control = readu8(frame, at)
			if control ~= CTRL_BATCH and control ~= CTRL_RUN or dgram then
				break
			end
			at += 2
			id = readu8(frame, at - 1)
		end
		if id >= 0x80 then
			if at >= stop then
				break
			end
			id += (readu8(frame, at) - 1) * 128
			at += 1
		end
		local entry = quick[id]
		if entry == nil then
			entry = learn(rt, ps, session, quick, id)
		end
		if not entry then
			break
		end
		local decode, arity, ms, cost = entry[1], entry[2], entry[3], entry[4]
		local kind, protected, bucket = entry[5], entry[6], quick[-id]
		if (kind == EVENT_U) ~= dgram then
			break -- record for the other lane
		end
		local isCall = kind == CALL
		local idLen = at - c
		if control ~= 0 then
			idLen -= 2
			if control == CTRL_RUN then
				copies = (stop - at) / entry[7]
			else
				copies = if at < stop then readu8(frame, at) else 0
				at += 1
			end
			if isCall or copies < 2 or copies % 1 ~= 0 then
				break
			end
		end
		if events + copies > g.EventCap then
			break
		end
		local corr = 0
		if isCall then
			corr = if at < stop then readu8(frame, at) else 0x80
			at += 1
			idLen += 1
			if corr >= 0x80 then
				local high = if at < stop then readu8(frame, at) else 0x80
				at += 1
				idLen += 1
				if high >= 0x80 then
					break
				end
				corr += (high - 1) * 128
			end
		end
		local room = if bucket then memberLevel(bucket, now) else math.huge
		if room < copies then
			break
		end
		local tokens = level(bank, EVENTS, now)
		if tokens < cost * copies then
			break
		end
		local body = at
		if control == CTRL_RUN then
			Planes.Restore(ms.Record, "C2S", frame, at, stop)
		end
		local todo, used = copies, r.HeapUsed
		repeat
			local before, start = r.HeapUsed, at - idLen
			local out = i + 7
			if isCall then
				staged[out], staged[i + 9], staged[i + 10] = corr, 0, now
				out = i + 11
			end
			local ok, status, nextC = true, 0, 0
			if protected then
				ok, status, nextC = pcall(decode, r, at, staged, out)
			else
				status, nextC = decode(r, at, staged, out)
			end
			if not ok or status ~= 0 then
				if dgram then
					-- The body has already been read. Charge it once and let parseFrame
					-- handle the failure.
					for k = out, out + arity - 1 do
						staged[k] = nil
					end
					failed, failure = ms, if ok then status else STATUS.Malformed
					at, todo = if ok then nextC else stop, 0
				end
				break
			end
			staged[i + 2], staged[i + 3], staged[i + 4] = ms, player, nextC - start
			if isCall then
				staged[i + 1], staged[i + 5] = CALL, 5 + arity
			else
				staged[i + 1], staged[i + 5], staged[i + 6] = kind, arity, r.HeapUsed - before
			end
			at = nextC
			todo -= 1
			local field = dgram and entry[8]
			if field then
				local value = staged[out]
				local key = if field ~= true and type(value) == "table" then value[field] else nil
				if not LatestRx.AcceptLatest(rt, "U", ms, player, key, seq) then
					for k = i + 1, i + 6 + arity do
						staged[k] = nil
					end
					Stats.Drop(rt, ms, "LatestOlder", player)
					continue
				end
			end
			state.Last = i
			i = out + arity - (if isCall then 0 else 1)
		until todo == 0
		if todo > 0 then
			r.HeapUsed = used -- parser reads the body again
			if control == CTRL_RUN then
				Planes.Undo(entry[7], frame, body, stop)
			end
			break
		end
		if bucket then
			bucket.Tokens = room - copies
		end
		bank[EVENTS + 1] = tokens - cost * copies
		if isCall then
			ps.Uncharged += 1 -- allowance for cancellation
		end
		events += copies
		state.Count = i
		c = at
		if failed then
			break
		end
	end
	if c < stop or failed then
		g.FrameAt = admitted
		local result = parseFrame(
			rt,
			g,
			ps,
			session,
			if dgram then "U" else "R",
			frame,
			c,
			stop - c,
			EMPTY_REFS,
			0,
			seq,
			reserve,
			now,
			now,
			events,
			failed,
			failure
		)
		if g.Phase and result == GATE.Accept and not dgram then
			phasePoint(rt, g, session)
		end
		served(rt, A, ps, now)
		return result
	end
	g.DecodeLeft -= 1
	local used = r.HeapUsed
	if reserve > used then
		refund(bank, HEAP, reserve - used)
	elseif used > reserve then
		Bank.Do(debit, ps, HEAP, used - reserve, now)
	end
	r.Buf, r.Limit = EMPTY_FRAME, 0
	local decoded = cpu()
	if i == 0 or Kept.Fresh ~= (if dgram then Gate.OnU else Gate.OnR) or not g.Direct then
		local metered = (DispatchModule or dispatch()).Run(rt, player, serverTime)
		finish(rt, ps, session, now, admitted, decoded, metered, dgram)
		served(rt, A, ps, now)
		return GATE.Accept
	end
	-- Call listeners on the current thread while possible. If a listener yields or
	-- errors, left ends the frame and a runner handles the remaining listeners.
	Kept.Fresh = nil
	Kept.Left = left
	call[1], call[2], call[3], call[4] = rt, player, ps, session
	call[5], call[6], call[7], call[8], call[9] = now, admitted, decoded, serverTime, dgram
	state.Active, state.Metered, state.Excluding = true, 0, false
	state.Owner, state.OwnerTime, state.Turn = player, serverTime, Kept.Turn
	-- A runner handles records staged by a listener after this count.
	local mine, epoch, own = turn, bank[EPOCH], state.Count
	-- Events queued before the first subscription have their own kinds.
	local event = if dgram then EVENT_U else EVENT
	i = 0
	repeat
		local kind, ms, n = staged[i + 1], staged[i + 2], staged[i + 5]
		local plain, asks = ms._Plain, kind == CALL
		if
			(rt :: any)._FastEpoch ~= epoch -- hook or tap change
			or not plain and (not asks or ms.Record.Options.HandlerCpu ~= nil)
			or plain and not asks and (kind ~= event or n > 3)
		then
			break
		end
		state.Cursor = i + 6 + n
		state.CurMs, state.CurPlayer = ms, player
		local stats = ms.Stats
		stats.Received += 1
		stats.BytesIn += staged[i + 4]
		if plain and not asks then
			if plain.Connected then
				if plain.Once then
					plain._Conn:Disconnect()
				end
				local fn = plain.Callback
				if n == 1 then
					fn(player, staged[i + 7])
				elseif n == 2 then
					fn(player, staged[i + 7], staged[i + 8])
				elseif n == 0 then
					fn(player)
				else
					fn(player, staged[i + 7], staged[i + 8], staged[i + 9])
				end
			end
		else
			local R, corr = RpcModule or rpc(), staged[i + 7]
			if
				plain
				and ps.RpcInFlight == 0
				and ps.Zombies == 0
				and session.BacklogBytes == 0
				and rt.Clock.Now() - now < plain[2]
			then
				call[10], call[11] = corr, plain[2]
				R.Plain(rt, ms, plain, player, ps, session, corr, staged, i + 11, i + 5 + n, call)
			else
				R.OnRequest(rt, ms, player, corr, nil, 0, staged, i + 11, n - 5, nil, now, staged[i + 4])
			end
		end
		if turn ~= mine then
			dispatch().Returned(rt, player)
			return GATE.Accept
		end
		i = state.Cursor
	until i >= own
	Kept.Left = nil
	table.clear(call)
	local metered
	if i >= state.Count and i <= 64 then
		metered = state.Metered
		for k = 1, i do
			staged[k] = nil
		end
		state.Cursor, state.Count, state.Last = 0, 0, 0
		state.Owner, state.OwnerTime = nil, nil
		state.CurMs, state.CurPlayer = nil, nil
		state.Active, state.Excluding = false, false
	else
		metered = dispatch().Run(rt, player, serverTime, true)
	end
	finish(rt, ps, session, now, admitted, decoded, metered, dgram)
	served(rt, A, ps, now)
	return GATE.Accept
end

--- Kept calls this after the engine stopped a receive handler. Replies that waited for
--- the end of the frame go out with the next flush. The lost frame may have held
--- CONFIRM or the acknowledgements, so sessions without them start over.
function Gate.Cut(rt: Runtime): ()
	dispatch().Forget(rt)
	local A, now = rt.Sched.Air, rt.Clock.Now()
	A[SERVING], A[ANSWER] = false, false
	for _, ps in rt.PlayerStates do
		-- A call handler that hung on the short path kept its slot. Every other call
		-- has a record.
		local calls = 0
		for _ in ps.RpcIn do
			calls += 1
		end
		ps.RpcInFlight = calls
	end
	local Flush = (require :: any)(script.Parent.Parent.Sched.Flush)
	Flush.Recover(rt)
	for _, session in rt.Sessions do
		local state = session.State
		if state == "Await" or (state == "Est" and not session.DrainComplete) then
			Server.OnInboundOverflow(rt, session, now)
		end
	end
end

@native
function Gate.OnR(rt: Runtime, player: Shapes.PlayerRef, ...: any): number
	local g = rt.Gate
	if watchdogDue(g) then
		watchdog(rt)
	end
	local frame: buffer = ...
	local ps = rt.PlayerStates[player]
	local bank: any = ps
	local quick = if bank ~= nil then bank[OPEN] else false
	if
		not quick
		or not bank[RX]
		or bank[EPOCH] ~= (rt :: any)._FastEpoch
		or select("#", ...) ~= 1
		or typeof(frame) ~= "buffer"
		or g.DecodeLeft <= 1
	then
		return ordinary(rt, player, ...)
	end
	local len = buffer.len(frame)
	local overhead = g.OverheadR
	local tagBytes = if overhead == 0 then 0 else overhead - 1
	local c, stop = overhead - tagBytes, len - tagBytes
	local first = if c < stop then readu8(frame, c) else 0
	local entry = quick[first]
	local state = g.Stage
	-- A violation callback can reenter before the outer frame releases its references.
	-- Check the reader as well as dispatch state.
	if
		entry == false
		or stop < c
		or len > g.MaxRel
		or state.Active
		or state.Count ~= 0
		or g.Reader.Buf ~= EMPTY_FRAME
		or g.Shield.Used >= g.ShieldCpu
	then
		return ordinary(rt, player, ...)
	end
	local clock = rt.Clock
	local now = clock.Now()
	local rx: Shapes.RxState = bank[RX]
	local charge = if len < MIN_CHARGE then MIN_CHARGE else len
	local reserve, cap = len * bank[AMP], bank[HEAP + 4]
	if reserve > cap then
		reserve = cap
	end
	local ft, bt, ht = peek(bank, RFRAMES, now), peek(bank, RBYTES, now), peek(bank, HEAP, now)
	if ft < 1 or bt < charge or ht < reserve or peek(bank, EVENTS, now) < 1 then
		return ordinary(rt, player, ...)
	end
	local cpu = clock.Cpu
	local admitted = if cpu == clock.Now then now else cpu()
	if tagBytes == 0 then
		rx.Last += 1
	elseif not Frame.Next(g.Crypto, rx, tagBytes, frame, len, len >= g.Blake3From) then
		-- Rebuild the cache after the next valid frame so repeated forgeries do not
		-- force two checks each.
		Bank.Forget(ps)
		return ordinary(rt, player, ...)
	end
	local lane = g.LaneR
	lane.FramesIn += 1
	lane.BytesIn += len
	ps.BytesIn += len
	local last = ps.LastRAt
	ps.LastRAt = now
	if now - last > GAP_THRESHOLD and last ~= 0 then
		Backlog.GapCredit(ps, now - last, now)
	end
	store(bank, RFRAMES, now, ft - 1)
	store(bank, RBYTES, now, bt - charge)
	store(bank, HEAP, now, ht - reserve)
	if g.Phase and g.PhaseFrame ~= rt.Heartbeats then
		stampPhase(rt, g, now)
	end
	g.Counts.FramesIn += 1

	return receive(rt, ps, frame, c, stop, false, rx.Last, now, admitted, reserve)
end

@native
function Gate.OnU(rt: Runtime, player: Shapes.PlayerRef, ...: any): number
	local g = rt.Gate
	if watchdogDue(g) then
		watchdog(rt)
	end
	local n = select("#", ...)
	local frame: buffer = ...
	local refs, refCount = EMPTY_REFS, 0
	if n ~= 1 or typeof(frame) ~= "buffer" then
		if n > MAX_ARGS or typeof(frame) ~= "buffer" then
			return shapeStrike(rt, player, "GateDrops.U")
		end
		refs, refCount = { select(2, ...) }, n - 1
		if not refsOk(refs, refCount) then
			return shapeStrike(rt, player, "GateDrops.U")
		end
	end
	local len = buffer.len(frame)
	local lane = g.LaneU
	if lane ~= nil then
		lane.FramesIn += 1
		lane.BytesIn += len
	end
	local ps = rt.PlayerStates[player]
	-- A U frame can overtake CONFIRM on R. Drop early datagrams without a strike.
	if ps == nil or ps.Quarantined then
		count(rt, "GateDrops.U")
		return GATE.Silent
	end
	local session = rt.Sessions[player]
	if session == nil or session.State ~= "Est" then
		count(rt, "GateDrops.U")
		return GATE.Silent
	end
	ps.BytesIn += len
	if g.ProfileRef ~= rt.Profile or g.ConfigRef ~= rt.Config then
		rebuild(rt, g)
	end
	if len > g.MaxUnrel then
		count(rt, "GateDrops.U")
		Violations.Strike(rt, player, "Oversize")
		return GATE.Strike
	end
	if len < g.OverheadU then
		count(rt, "GateDrops.U")
		Violations.Strike(rt, player, "Short")
		return GATE.Strike
	end
	local now = rt.Clock.Now()
	-- Datagrams shed for CPU debt or an exhausted shield window incur no strike.
	local sh = g.Shield
	if ps.CpuUntil > now or sh.Used >= g.ShieldCpu then
		count(rt, "GateDrops.U")
		if sh.Used >= g.ShieldCpu then
			sh.Shed += 1
			count(rt, "Shield.Shed")
		end
		if ps.CpuUntil > now then
			Shield.Shedding(rt, ps, now)
		end
		return GATE.Silent
	end
	local charge = if len < MIN_CHARGE then MIN_CHARGE else len
	local reserve = reservation(ps, session, len, refCount)
	local ft, bt, ht = level(ps, UFRAMES, now), level(ps, UBYTES, now), level(ps, HEAP, now)
	local bank: any = ps
	local admitted = true
	if ft >= 1 and bt >= charge and ht >= reserve and level(ps, EVENTS, now) >= 1 then
		bank[UFRAMES + 1], bank[UBYTES + 1], bank[HEAP + 1] = ft - 1, bt - charge, ht - reserve
	else
		admitted = admitCredit(ps, UFRAMES, charge, reserve, now)
	end
	if not admitted then
		count(rt, "GateDrops.U")
		Violations.RateRefused(rt, player, "FrameRate", rt.Config.Server.Limits.UnrelFps)
		return GATE.Silent
	end
	local fp: Shapes.FrameProfile = g.Unicast
	local rx = session.RxU
	if rx == nil then
		if reserve > 0 then
			refund(ps, HEAP, reserve)
		end
		count(rt, "GateDrops.U")
		return GATE.Silent
	end
	local clock = rt.Clock
	g.FrameAt = if clock.Cpu == clock.Now then now else clock.Cpu()
	-- Old and duplicate datagrams are ordinary network behaviour and carry no strike.
	local status, seq = Frame.Check(rx, fp, true, 0, frame)
	local result: number? = nil
	if status ~= FRAME.Ok then
		count(rt, "GateDrops.U")
		if status == FRAME.Short then
			Violations.Strike(rt, player, "Short")
			result = GATE.Strike
		else
			result = GATE.Silent
		end
	end
	local off, plen = 0, 0
	if result == nil then
		local opened
		opened, off, plen = Frame.Open(rt.Crypto, rx, fp, true, 0, frame, seq)
		if opened ~= FRAME.Ok then
			count(rt, "MacFailures.U")
			if previousKeyOpens(rt, session, fp, true, frame, now) then
				result = GATE.Silent
			elseif decoyKey(rt, player, rx, fp, true, frame, seq, "GateDrops.U") then
				result = GATE.Strike
			else
				-- Apply the same High severity on U and R to limit attempts to guess a
				-- valid tag.
				count(rt, "GateDrops.U")
				Violations.Strike(rt, player, "Mac")
				result = GATE.Strike
			end
		end
	end
	if result ~= nil then
		if reserve > 0 then
			refund(ps, HEAP, reserve)
		end
		g.FrameAt = 0
		return result
	end
	count(rt, "FramesIn")
	local epoch = (rt :: any)._FastEpoch
	if bank[OPEN] and bank[EPOCH] == epoch and refCount == 0 and g.DecodeLeft > 1 then
		local state = g.Stage
		if not state.Active and state.Count == 0 and g.Reader.Buf == EMPTY_FRAME then
			local admittedAt = g.FrameAt
			g.FrameAt = 0
			return receive(rt, ps, frame, off, off + plen, true, seq, now, admittedAt, reserve)
		end
	end
	local A = serve(rt, session)
	result = parseFrame(rt, g, ps, session, "U", frame, off, plen, refs, refCount, seq, reserve, now, now)
	if A ~= nil then
		served(rt, A, ps, now)
	end
	if result == GATE.Accept then
		open(rt, g, ps, session, epoch, now, true)
	end
	return result :: number
end

@native
function Gate.OnTripwire(rt: Runtime, player: Shapes.PlayerRef, lane: Shapes.Lane): ()
	watchdog(rt)
	count(rt, GATE_DROPS[lane] or GATE_DROPS.B)
	if PlayerState.Get(rt, player) ~= nil then
		Violations.Strike(rt, player, "Tripwire")
	end
end

return Gate
