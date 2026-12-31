--!native
--!optimize 2
--!strict
-- On a cold cache, touching separate tables can cost more than the work a send or
-- Heartbeat does. The client keeps its timer credit, frame times, waiting records and
-- Phase state together in rt.Tab. One member at a time can write directly into the
-- reliable buffer.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Env = require(script.Parent.Parent.Core.Env)
local Wake = require(script.Parent.Wake)

type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState
export type Tab = Shapes.Tab

local Caps = Defaults.Caps
local Wire = Const.Wire
local ACTOR = Env.ActorState
local BANK = Caps.ClientFlushBank
local PERIOD = 1 / Caps.ClientFlushHz
local WATCHDOG_EVERY = Caps.WatchdogEveryFires
local MODE_OFF = Const.Mode.Off

local Tab = {}

-- Reserve space before the first body for the packed run header and PHASE_ASK.
Tab.HEAD = 8
-- Settle can defer charges for this many frames.
Tab.UNPAID_MOST = 16
-- Phase.Frame and the inlined Heartbeat callback use the same frame time estimates.
Tab.DT_RATE = 0.1
-- The longest recent frame time halves in about 140 Heartbeats.
Tab.MAX_DECAY = 0.995
Tab.MAX_OVER = 2 -- maximum predicted interval in multiples of the average
-- Phase timing needs an average frame time below this threshold in seconds, or
-- roughly 66 FPS and up.
Tab.FAST = 1 / (1.1 * Caps.ClientFlushHz)
Tab.SLOW_MOST = 64 -- consecutive slow Heartbeats before reverting to the timer
local DT_RATE, MAX_DECAY, MAX_OVER, FAST, SLOW_MOST = Tab.DT_RATE, Tab.MAX_DECAY, Tab.MAX_OVER, Tab.FAST, Tab.SLOW_MOST
-- DTQ estimates the 98th percentile of frame times. Each step uses a fraction of the
-- distance from the average, with a minimum distance of Q_FLOOR times that average.
-- The 95th percentile roughly doubles the latency gain with live frame times but adds
-- 7 ms at p99 when one frame in 24 takes twice as long.
Tab.Q_UP, Tab.Q_DOWN, Tab.Q_FLOOR = 0.196, 0.004, 0.01

-- Constants fold only within a module. Each reader declares the slots it uses by
-- these names so EngineSched/TabSlots can check them.
Tab.Slots = table.freeze({
	-- The first slots serve sends on the tab.
	OWNER = 1, -- member using the tab, or false
	AT = 2, -- next body offset in bytes
	END = 3,
	ASK = 4, -- call May first when idle or resimulation is possible
	BUF = 5,
	OP1 = 6, -- first op in Armed's direct array
	KEY1 = 7,
	BODY = 8,
	OP2 = 9,
	KEY2 = 10,
	WRITE = 11,
	REL = 12,
	-- The Heartbeat callback updates these slots.
	SEEN = 13, -- last body offset checked by Heartbeat or a flush
	NEW = 14, -- reliable send outside the tab since the last Heartbeat
	UNPAID = 15, -- number of frames in DUES
	-- Until CALMFRAME or CALMAT, only the reliable stream needs a Heartbeat decision.
	CALMFRAME = 16,
	CALMAT = 17,
	TURN = 18, -- pending Phase code, -1 for a full check or 0 for none
	SOME = 19, -- records waiting at the last check
	TIMER = 20, -- seconds per flush at the negotiated FlushHz
	-- An idle timer can bank Caps.ClientFlushBank periods before adding the latest
	-- dt.
	CREDIT = 21,
	DT = 22, -- average frame time in seconds, or false without PHASE
	DTMAX = 23, -- longest recent frame time, decaying 0.5% per Heartbeat
	SLOWED = 24, -- consecutive Heartbeats with DT at or above FAST
	-- Wake.Soon uses math.huge after an idle frame or a cutoff half a frame after
	-- Heartbeat. A negative cutoff means records are waiting.
	EARLY = 25,
	-- The next Heartbeat counts this decision unless a send intervenes. A positive
	-- value indexes COUNTS, zero means undecided and -1 means already counted.
	COUNTED = 26,
	QUIET = 27, -- earliest server time to reconsider waiting records
	WINN = 28, -- Heartbeats with new records targeting step WINB
	FRESHAT = 29, -- last frame counted in WINN
	DTQ = 30, -- estimated 98th percentile of active frame times
	COUNTS = 31, -- Net.Stats().Phase in Const.PhaseCounts order
	-- The flush thread uses these slots to send the tab as one frame.
	SHRINKAT = 43, -- deadline for Stream.Shrink
	BATCH = 44, -- maximum records per frame
	TX = 45,
	PROFILE = 46, -- session profile saved by the flush that set LASTMS
	WIRE = 47,
	CHARGE = 48, -- heap charge per record
	LEFT = 49, -- sends allowed by both balances, counted from HEAD
	MOST = 50, -- limit on END from buffer space and the watchdog
	ROOM = 51, -- MOST after a flush satisfies the watchdog
	FIRES = 52, -- sends since the watchdog check, excluding tab bodies
	SENT = 53, -- bodies sent since opening minus those present at opening
	TOP = 54, -- highest stream offset since opening
	OUTFRAMES = 55, -- frame count for Stats.Lanes.R
	OUTBYTES = 56,
	BYTES = 57, -- byte mirror balance, followed by time, rate and cap
	BYTESAT = 58,
	BYTERATE = 59,
	BYTECAP = 60,
	FRAMESLEFT = 61, -- frame mirror balance, followed by time, rate and cap
	FRAMESAT = 62,
	FRAMERATE = 63,
	FRAMECAP = 64,
	FRAMES = 65, -- ClientSession.Mirror.RFrames or false
	READAT = 66, -- time of last server clock reading
	-- An open tab keeps both send buckets and the member's direct writer here.
	TOKENS = 67, -- member's RateLimit balance
	TAKEN = 68,
	RATE = 69,
	CAP = 70,
	EVENTS = 71, -- session event balance
	EVTAKEN = 72,
	EVRATE = 73,
	EVCAP = 74,
	COST = 75,
	DIRECT = 76, -- member's armed array
	LASTMS = 77, -- sole member in the last flush, or false
	PROBE = 78, -- host can resimulate
	DUES = 79, -- UNPAID pairs of body byte count and frame time
	-- Phase uses server time unless noted. The first ask allocates the rings, indexed
	-- by the low sequence byte plus one.
	SAMPLES = 113,
	ANSWERED = 114, -- local Clock.Now() at the latest PHASE
	AIM = 115, -- lead in seconds needed to reach a receive step
	GRID = 116, -- server receive step estimated from the latest PHASE
	DENS = 117, -- average busy Heartbeats per server frame
	WINB = 118, -- receive step targeted by the latest busy Heartbeat
	WAITING = 119, -- step the last Heartbeat waited for, negative if in doubt, or 0
	LASTTARGET = 120, -- receive step targeted by the last flush
	SECONDED = 121, -- receive step targeted by the last second frame
	TRIALS = 122, -- flushes to ask on after AIM decreases or a miss
	FLUSHING = 123, -- target step for the flush or probe, or 0 if late
	ASKDUE = 124, -- next flush owes a PHASE_ASK
	ASKAT = 125, -- send time of the last ask
	HOLD = 126, -- send time of the last known miss, delaying probes
	PROBING = 127, -- awaiting the last probe's PHASE
	PROBED = 128, -- send time of the last probe
	LO = 129, -- lead judged too short, with AIM at least PhaseMissStep higher
	RETESTS = 130, -- seconds between probes at or below LO
	-- The sealed frame keeps its PHASE_ASK until delivery to the transport succeeds,
	-- even across a retry.
	WROTE = 131,
	SEQ = 132, -- newest sequence number in the 256-frame rings
	SENTAT = 133, -- server time at each R frame's Heartbeat, or 0 if unknown
	TARGET = 134, -- target step per frame, or 0 for a timed or late send
	EXTRA = 135, -- 1 for an extra frame or one without a target, 2 for a probe
	ASKED = 136, -- sequence number of the ask in each slot, initially -1
	ASKEDAT = 137, -- send time of each corresponding ask
	-- An on-time probe can lower LO to its lead minus REACH. Consecutive successes
	-- double REACH up to one period.
	REACH = 138,
	-- Replies arrive in order. Once a PHASE names this sequence, earlier asks can no
	-- longer receive a reply. The initial value is -1.
	LASTSEQ = 139,
	-- A late or unmeasured frame may share a server frame with its successor. Allow
	-- for one such pair in the next PHASE.
	OWED = 140,
	-- A resting client can note Heartbeats here for CatchUp.
	NOTE = 141, -- index for the next Heartbeat duration
	NOTEEND = 142, -- exclusive limit for NOTE, or 0 for a full check
	NOTELEFT = 143, -- seconds of rest left at the last Heartbeat
	NOTESTOP = 144, -- end of rest, with the last Heartbeat at NOTESTOP - NOTELEFT
	NOTEMOST = 145, -- usual NOTEEND saved while a requested flush waits
	PAID = 146, -- time through which CREDIT has accrued
	-- Wake.Soon records NOTE when a resting send requests a flush. Zero means no
	-- request and -1 means a Heartbeat intervened before the flush.
	LASTASK = 147,
	GATHER = 148, -- time until which Heartbeat groups all sends
	SOON = 149, -- requested resume still pending
	BEATDT = 150, -- last Heartbeat duration excluding notes awaiting CatchUp
	LONES = 151, -- busy frames flushed by request since Phase.Due last counted
	NOTES = 152, -- Heartbeat durations, negative for a requested flush
})

local OWNER, AT, END, ASK, BUF, OP1, KEY1, BODY, OP2, KEY2, WRITE, REL = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12
local SEEN, NEW, UNPAID, CALMFRAME, CALMAT, TURN, SOME, TIMER, DT, EARLY = 13, 14, 15, 16, 17, 18, 19, 20, 22, 25
local SHRINKAT, BATCH, TX, PROFILE, WIRE, CHARGE, LEFT, MOST = 43, 44, 45, 46, 47, 48, 49, 50
local ROOM, FIRES, SENT, TOP, OUTFRAMES, OUTBYTES = 51, 52, 53, 54, 55, 56
local BYTES, BYTESAT, BYTERATE, BYTECAP, FRAMESLEFT, FRAMESAT, FRAMERATE, FRAMECAP = 57, 58, 59, 60, 61, 62, 63, 64
local TOKENS, TAKEN, RATE, CAP, EVENTS, EVTAKEN, EVRATE, EVCAP = 67, 68, 69, 70, 71, 72, 73, 74
local COST, DIRECT, LASTMS, PROBE, DUES, FRAMES, READAT = 75, 76, 77, 78, 79, 65, 66
local ASKDUE, PROBING, WROTE = 124, 127, 131
local CREDIT, DTMAX, SLOWED, COUNTED, IDLES, SPARSES, SLOWS, LONES = 21, 23, 24, 26, 31, 34, 39, 151
local NOTE, NOTEEND, NOTELEFT, NOTESTOP, PAID, LASTASK, SOON, BEATDT, NOTES =
	141, 142, 143, 144, 146, 147, 149, 150, 152
-- A client can note half a second at 240 FPS before checking every queue.
Tab.NOTED_MOST = 120
local SIZE = NOTES + Tab.NOTED_MOST -- one extra note for May
local HEAD = Tab.HEAD
local FLAGS = {
	OWNER,
	BUF,
	KEY1,
	KEY2,
	WRITE,
	REL,
	NEW,
	SOME,
	DT,
	TX,
	PROFILE,
	FRAMES,
	DIRECT,
	LASTMS,
	ASKDUE,
	PROBING,
	WROTE,
	SOON,
}

--- With probe set, the host can resimulate and each send must check May.
function Tab.New(probe: boolean): Tab
	local T: Tab = table.create(SIZE, 0)
	for _, slot in FLAGS do
		T[slot] = false
	end
	T[ASK], T[PROBE] = probe, probe
	T[AT], T[SEEN], T[BODY] = HEAD, HEAD, 1
	T[CALMAT], T[READAT] = -math.huge, -math.huge
	T[TIMER] = 1 / Caps.ClientFlushHz
	T[NOTE] = NOTES
	return T
end

-- A resting client banks elapsed time up to the cap, then adds the last Heartbeat's
-- own dt.
local function banked(T: Tab): number
	local k = T[NOTE]
	if k == NOTES then
		return T[CREDIT]
	end
	local dt = math.abs(T[k - 1])
	return math.min(T[CREDIT] + T[NOTESTOP] - T[NOTELEFT] - dt - T[PAID], BANK * T[TIMER]) + dt
end
Tab.Banked = banked

--- Catches up on Heartbeats a resting client only noted and makes the next one check
--- every queue. Call it before reading rt.Frame, rt.FrameNow, rt.ServerTimeNow or the
--- frame's slots. Only a tab send and its flush can use the last noted time without it.
--- Each note banks timer credit and counts a frame as in FlushClient.Callback. Only the
--- last 64 durations enter the average because earlier samples retain about a
--- thousandth of their weight.
function Tab.CatchUp(rt: Runtime): ()
	local T = rt.Tab
	if T == nil then
		return -- server runtime
	end
	T[NOTEEND] = 0
	local stop = T[NOTE]
	if stop == NOTES then
		return
	end
	local at, last, period = T[NOTESTOP] - T[NOTELEFT], rt.FrameNow, T[TIMER]
	T[CREDIT], T[PAID], T[BEATDT] = banked(T), at, math.abs(T[stop - 1])
	T[NOTE] = NOTES
	if T[EARLY] > 0 and T[EARLY] < math.huge then
		T[EARLY] = at + T[BEATDT] / 2
	end
	if T[LASTASK] == stop then
		T[LASTASK] = NOTES
	elseif T[LASTASK] ~= 0 then
		T[LASTASK] = -1
	end
	if T[SOON] and T[AT] > HEAD then
		-- The last noted Heartbeat may have booked the waiting bodies already.
		T[NEW] = true
	end
	local counted, average = T[COUNTED], T[DT]
	if counted > 0 then
		T[counted] += 1
	end
	T[COUNTED] = 0
	if average then
		local longest, slowed = T[DTMAX], T[SLOWED]
		local from = math.max(NOTES, stop - SLOW_MOST)
		longest *= MAX_DECAY ^ (from - NOTES)
		for k = NOTES, stop - 1 do
			local note = T[k]
			if k >= from then
				local dt = math.abs(note)
				average = if average == 0 then dt else average + (dt - average) * DT_RATE
				longest *= MAX_DECAY
				if dt > longest then
					longest = math.max(longest, math.min(dt, MAX_OVER * average))
				end
				slowed = if average < FAST then 0 else slowed + 1
			end
			counted = if slowed < SLOW_MOST and period == PERIOD then IDLES else SLOWS
			if note < 0 and counted == IDLES then
				counted = SPARSES
				T[LONES] += 1
			end
			T[counted] += 1
		end
		T[counted] -= 1 -- the next Heartbeat counts the last decision
		T[COUNTED], T[DT], T[DTMAX], T[SLOWED] = counted, average, longest, slowed
	end
	rt.Frame += stop - NOTES
	rt.ServerTimeNow += at - last
	rt.FrameNow = at
end
local catchUp, soon = Tab.CatchUp, Wake.Soon

-- Record the bytes written since SEEN and their frame time for the next Settle.
local function owe(T: Tab, t: number): ()
	local k = T[UNPAID]
	T[DUES + 2 * k], T[DUES + 2 * k + 1] = T[AT] - T[SEEN], t
	T[SEEN], T[UNPAID] = T[AT], k + 1
end
Tab.Owe = owe

--- Refills both buckets as Bucket.Take does at each frame's time, using t for sends
--- since SEEN. Integer costs let one debit per frame match individual charges
--- exactly. END allows only the current balance until the next refill.
@native
function Tab.Settle(T: Tab, t: number): ()
	if T[AT] ~= T[SEEN] then
		owe(T, t)
	end
	local body, cost = T[BODY], T[COST]
	local tokens, taken, rate, cap = T[TOKENS], T[TAKEN], T[RATE], T[CAP]
	local events, evTaken, evRate, evCap = T[EVENTS], T[EVTAKEN], T[EVRATE], T[EVCAP]
	for k = DUES, DUES + 2 * T[UNPAID] - 2, 2 do
		local used, at = T[k] / body, T[k + 1]
		if at > taken then
			tokens = math.min(tokens + (at - taken) * rate, cap)
			taken = at
		end
		tokens -= used
		if at > evTaken then
			events = math.min(events + (at - evTaken) * evRate, evCap)
			evTaken = at
		end
		events -= used * cost
	end
	T[UNPAID] = 0
	T[TOKENS], T[TAKEN], T[EVENTS], T[EVTAKEN] = tokens, taken, events, evTaken
	local left = (T[AT] - HEAD) / body + math.min(tokens // 1, events // 1 // cost)
	T[LEFT] = left
	T[END] = math.min(HEAD + left * body, T[MOST])
end

--- Checks a send when ASK is set. False leaves the ordinary path to handle the
--- watchdog or drop a send during resimulation. The first send after an idle frame
--- can wake the flush through Wake.Soon.
function Tab.May(rt: Runtime): boolean
	local T = rt.Tab :: Tab
	if not T[OWNER] then
		catchUp(rt) -- only sends outside the tab need the clocks
	end
	if T[PROBE] and ACTOR.Value == false then
		-- The watchdog check comes before resimulation on the ordinary path.
		local fires = if T[OWNER] then T[FIRES] + (T[AT] - HEAD) / T[BODY] else (rt :: any)._Fires
		if fires + 1 >= WATCHDOG_EVERY or rt.Host.IsResimulating() then
			return false
		end
	end
	T[ASK] = T[PROBE]
	if T[EARLY] > 0 and soon(rt, T) then
		if T[NOTEEND] > 0 then
			-- Heartbeat can arrive before this flush. Allow one more note on the tab.
			-- Outside the tab, Heartbeat must update the clocks for the next send.
			T[NOTEEND] = T[NOTE] + 1
		end
		-- A handler starts with 40 stack slots. Inline Wake.Resume to avoid growing
		-- its stack.
		T[SOON] = pcall(rt.Scheduler.Defer, rt.Sched.Thread, Wake.RISE)
		if T[SOON] then
			rt.Sched.Scheduled = Wake.RISE
		end
	end
	if not T[SOON] then
		T[NOTEEND] = 0 -- retry at the next Heartbeat
	end
	return true
end

-- Client mirrors have no gap credit, so Bucket.Available reduces to this refill.
local function held(b: Shapes.Bucket, t: number): number
	return math.min(b.Tokens + math.max(t - b.Last, 0) * b.Rate, b.Cap)
end
Tab.Held = held

--- Returns the frame mirror's balance from the tab while it is open or from the
--- bucket otherwise.
function Tab.FramesLeft(T: Tab, frames: Shapes.Bucket, t: number): number
	if T[OWNER] then
		return math.min(T[FRAMESLEFT] + math.max(t - T[FRAMESAT], 0) * T[FRAMERATE], T[FRAMECAP])
	end
	return held(frames, t)
end

--- After two flushes of one armed member alone, opens the empty reliable buffer for
--- that member's fixed-size bodies. Can also reopen on a packed run after a burst
--- reaches END. The next send beyond END needs ordinary credit, watchdog and space
--- checks.
function Tab.Open(rt: Runtime, ms: MemberState): ()
	local T, cs, d = rt.Tab :: Tab, rt.Client :: Shapes.ClientSession, (ms :: any)._Direct
	local s, tx, mirror, limits = cs.Rel, cs.TxR, cs.Mirror, cs.Limits
	if
		d == nil
		or d[1] ~= (rt :: any)._FastGate
		or d[2] ~= s
		or not d[17]
		or (if s._PackMs == ms then s.Head ~= 1 or s.HeadOff ~= HEAD else s._PackMs ~= nil or s.N ~= 0)
		or tx == nil
		or mirror == nil
		or ACTOR.Value ~= false
		or d[7].Tap ~= nil
		or d[15] % 1 ~= 0
		or rt.FrameNow <= 0
	then
		return
	end
	local body, idLen, rate, events = d[13], d[12], d[3], d[4]
	local at = if s._PackMs == ms then s.N else HEAD
	local n = (at - HEAD) / body
	-- Match Security/Frame.Overhead for a reliable client frame.
	local over = if T[PROFILE].Mode == MODE_OFF then 0 else 1 + T[PROFILE].TagBytes
	local bytes, frames = mirror.RBytes, mirror.RFrames
	local room = math.min(if limits then limits.MaxRelFrame else Wire.MaxRelFrame, math.floor(bytes.Cap)) - over
	-- As in clientPacked, allow three bytes for PHASE_ASK and one id per record even
	-- if the run can fold.
	local batch = math.min(
		if limits then limits.EventsPerFrame else Defaults.Config.Server.Limits.EventsPerFrame,
		(room - 3) // (idLen + body)
	)
	-- A flush satisfies the watchdog. A run still waiting must keep its earlier fire
	-- count.
	local fires = if n > 0 then (rt :: any)._Fires - n else 0
	local most = HEAD + math.min((s.Cap - HEAD) // body, WATCHDOG_EVERY - 1 - fires) * body
	if batch < 1 or at >= most then
		return
	end
	T[OWNER], T[DIRECT], T[REL], T[BUF], T[BODY] = ms, d, s, s.Buf, body
	T[OP1], T[OP2], T[KEY1], T[KEY2], T[WRITE] = d[18], d[19], d[20] or false, d[21] or false, d[10] or false
	if rate ~= nil then
		T[TOKENS], T[TAKEN], T[RATE], T[CAP] = rate.Tokens, rate.Last, rate.Rate, rate.Cap
	else
		T[TOKENS], T[TAKEN], T[RATE], T[CAP] = math.huge, 0, 0, math.huge
	end
	T[EVENTS], T[EVTAKEN], T[EVRATE], T[EVCAP] = events.Tokens, events.Last, events.Rate, events.Cap
	T[BYTES], T[BYTESAT], T[BYTERATE], T[BYTECAP] = bytes.Tokens, bytes.Last, bytes.Rate, bytes.Cap
	T[FRAMESLEFT], T[FRAMESAT], T[FRAMERATE], T[FRAMECAP] = frames.Tokens, frames.Last, frames.Rate, frames.Cap
	T[COST], T[BATCH], T[FIRES], T[MOST] = d[15], batch, fires, most
	T[ROOM] = HEAD + math.min((s.Cap - HEAD) // body, WATCHDOG_EVERY - 1) * body
	T[AT], T[SEEN], T[UNPAID], T[TOP] = at, at, 0, at
	T[SENT], T[OUTFRAMES], T[OUTBYTES] = -n, 0, 0
	T[SHRINKAT] = s.HwmAt + Caps.StreamShrinkWindow
	T[WIRE], T[TX], T[CHARGE] = d[11], tx, (ms.Record.Payload.C2S :: any).HeapCharge
	rt.Sched.Carry = false -- Tab.Waiting takes over
	if n > 0 then
		d[8](s)
	end
	Tab.Settle(T, rt.FrameNow)
end

--- Call before other code uses the reliable stream, either send bucket, the frame and
--- byte mirrors or the send counters. Catches up on noted Heartbeats, restores
--- balances and counters and returns unsent bodies as a packed run. The next send
--- takes the ordinary path.
function Tab.Close(rt: Runtime): ()
	local T = rt.Tab
	if T == nil then
		return
	end
	catchUp(rt)
	local ms = T[OWNER]
	if not ms then
		return
	end
	if T[AT] ~= T[SEEN] then
		T[NEW] = true
	end
	Tab.Settle(T, rt.FrameNow)
	local d, s: Shapes.Stream, mirror = T[DIRECT], T[REL], (rt.Client :: Shapes.ClientSession).Mirror :: any
	local rate, events, bytes, frames = d[3], d[4], mirror.RBytes, mirror.RFrames
	if rate ~= nil then
		rate.Tokens, rate.Last = T[TOKENS], T[TAKEN]
	end
	events.Tokens, events.Last = T[EVENTS], T[EVTAKEN]
	bytes.Tokens, bytes.Last = T[BYTES], T[BYTESAT]
	frames.Tokens, frames.Last = T[FRAMESLEFT], T[FRAMESAT]
	local at = T[AT]
	local n = (at - HEAD) / d[13]
	local stats, lane, p = d[6], rt.Stats.Lanes.R, rt :: any
	stats.Sent += T[SENT] + n
	stats.BytesOut += (T[SENT] + n) * d[14]
	lane.FramesOut += T[OUTFRAMES]
	lane.BytesOut += T[OUTBYTES]
	p._Fires = T[FIRES] + n
	if n > 0 then
		s._PackMs, s._PackWire, s._PackBody = ms, d[11], d[13]
		s._PackPrio, s._PackBorn = d[16], rt.Frame
		s.Count, s.HeadOff, s.N = n, HEAD, at
	end
	s.Hwm = math.max(s.Hwm, T[TOP], at)
	T[OWNER], T[END] = false, 0
	T[AT], T[SEEN] = HEAD, HEAD
	-- The stream can shrink and new keys can replace the transmit state after Close.
	T[BUF], T[REL] = false, false
	T[TX], T[DIRECT] = false, false
end

--- Reports sends still awaiting a flush.
function Tab.Waiting(rt: Runtime): boolean
	local T = rt.Tab
	return T ~= nil and (T[NEW] or T[AT] > HEAD)
end

--- After a stop or loss of the flush owner, makes the next Heartbeat check every
--- queue.
function Tab.Reset(rt: Runtime): ()
	local T = rt.Tab
	if T ~= nil then
		Tab.Close(rt)
		T[CALMFRAME], T[TURN], T[EARLY], T[ASK], T[SOON] = 0, 0, 0, T[PROBE], false
	end
end

return Tab
