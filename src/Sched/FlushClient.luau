--!native
--!optimize 2
--!strict
-- FlushClient advances the handshake and sends within the server's limits. When a
-- ready client has only reliable records waiting or nothing to send, the Heartbeat
-- callback can decide when to flush. The flush thread handles all other decisions and
-- every flush.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Kept = require(script.Parent.Parent.Core.Kept)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Stats = require(script.Parent.Parent.Features.Stats)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)
local Bucket = require(script.Parent.Parent.Gate.Bucket)
local Stream = require(script.Parent.Stream)
local Datagram = require(script.Parent.Datagram)
local Hold = require(script.Parent.Hold)
local Fanout = require(script.Parent.Fanout)
local Frames = require(script.Parent.Frames)
local Tab = require(script.Parent.Tab)
local Wake = require(script.Parent.Wake)
local Planes = require(script.Parent.Parent.Wire.Planes)
-- Session/Client creates cs.Phase on the first PHASE record. Load Phase then so
-- clients never compile it unless the server uses ClientFlush = "Phase".
local PhaseModule: typeof(require(script.Parent.Phase)) = nil :: any
local function phaseModule(): typeof(require(script.Parent.Phase))
	local m = PhaseModule
	if m == nil then
		m = require(script.Parent.Phase) :: any
		PhaseModule = m
	end
	return m
end

local Frame = CryptoLink.Frame

type Runtime = Shapes.Runtime
type Stream = Shapes.Stream
type FrameProfile = Shapes.FrameProfile
type Tab = Shapes.Tab

local Caps = Defaults.Caps
local FRAMES_PER_FLUSH = Caps.ClientFramesPerFlush
local BANK = Caps.ClientFlushBank
local SHRINK_WINDOW = Caps.StreamShrinkWindow
local Wire = Const.Wire
local MODE_OFF = Const.Mode.Off
local CTRL_RUN = Const.Ctrl.Run
local PLANES_RUN, PLANES_MIN = Wire.PlanesRun, Wire.PlanesMin
local CTRL_PHASE_ASK = Const.Ctrl.PhaseAsk
local writeu8 = buffer.writeu8
local bcopy = buffer.copy
local drainReliable = Frames.DrainReliable
local drainControl = Frames.DrainControl
local heapCharge = Frames.HeapCharge
local PERIOD = 1 / Caps.ClientFlushHz -- default period and server frame in seconds
local MIN_CHARGE = Caps.MinFrameCharge
local DT_RATE, MAX_DECAY, MAX_OVER, FAST, SLOW_MOST = Tab.DT_RATE, Tab.MAX_DECAY, Tab.MAX_OVER, Tab.FAST, Tab.SLOW_MOST
local NOTED_MOST = Tab.NOTED_MOST
local REST_MOST = 1 -- seconds between full queue checks at rest
local DENSE = 1.1 -- lower density bound for a steady stream in Phase
local Q_UP, Q_DOWN, Q_FLOOR = Tab.Q_UP, Tab.Q_DOWN, Tab.Q_FLOOR
-- The engine can correct server time in jumps. Between corrections its rate stays
-- within 0.6% of real time, so advancing the last reading for one period adds at most
-- 0.1 ms of drift.
local STEP_SPAN = PERIOD
-- Phase.Due returns codes in Const.PhaseCounts order. SPARSE and codes from STALE
-- onwards use the timer. TIMED covers clients without PHASE state.
local WAIT, SPARSE, PROBE, SECOND, STALE, SLOW, TIMED = 1, 3, 4, 5, 7, 8, 9
local RISE, DECIDED = Wake.RISE, Wake.DECIDED
-- These indices match Tab.Slots.
local OWNER, AT, END, ASK, BUF, BODY = 1, 2, 3, 4, 5, 8
local SEEN, NEW, UNPAID, CALMFRAME, CALMAT, TURN, SOME, TIMER = 13, 14, 15, 16, 17, 18, 19, 20
local CREDIT, DT, DTMAX, SLOWED, EARLY, COUNTED = 21, 22, 23, 24, 25, 26
local QUIET, WINN, FRESHAT, DTQ = 27, 28, 29, 30
local COUNTS, IDLES, WAITS, SPARSES, SLOWS, ASKS = 31, 31, 32, 34, 39, 40
local SHRINKAT, BATCH, TX, PROFILE, WIRE, CHARGE, LEFT, MOST = 43, 44, 45, 46, 47, 48, 49, 50
local ROOM, FIRES, SENT, TOP, OUTFRAMES, OUTBYTES = 51, 52, 53, 54, 55, 56
local BYTES, BYTESAT, BYTERATE, BYTECAP, FRAMESLEFT, FRAMESAT, FRAMERATE, FRAMECAP = 57, 58, 59, 60, 61, 62, 63, 64
local FRAMES, READAT, LASTMS, DUES = 65, 66, 77, 79
local DENS, WAITING, FLUSHING, ASKDUE, WROTE, SEQ = 117, 119, 123, 124, 131, 132
local NOTE, NOTEEND, NOTELEFT, NOTESTOP, NOTEMOST = 141, 142, 143, 144, 145
local PAID, LASTASK, GATHER, SOON, BEATDT, LONES, NOTES = 146, 147, 148, 149, 150, 151, 152
local HEAD, UNPAID_MOST = 8, 16 -- Tab.HEAD, Tab.UNPAID_MOST
local settle, owe, catchUp, banked = Tab.Settle, Tab.Owe, Tab.CatchUp, Tab.Banked

local loaded, load = Lazy.Loaded, Lazy.Load
local function sibling(name: Lazy.Name): any
	return loaded[name] or load(name)
end

local FlushClient = {}

local function flushHz(limits: Shapes.ResolvedLimits?): number
	return if limits and limits.FlushHz > 0 then limits.FlushHz else Caps.ClientFlushHz
end

-- Callback repeats this check for a stream dense and fast enough for Phase to time.
local function steady(T: Tab): boolean
	return T[DT] ~= false and T[DENS] >= DENSE and T[SLOWED] < SLOW_MOST and T[TIMER] == PERIOD
end

-- Client frames use the negotiated profile even when the server sends unsigned
-- frames.
local function frameProfile(rt: Runtime): FrameProfile
	local S = rt.Sched
	local profile = rt.Profile
	if S.ProfileRef ~= profile then
		S.ProfileRef = profile
		S.FrameProfile = { Mode = profile.Mode, TagBytes = profile.TagBytes, Blake3 = profile.Blake3 }
	end
	return S.FrameProfile
end

-- Keep the byte count identical to Security/Frame.Overhead.
local function overhead(profile: FrameProfile, dgram: boolean, prefix: number): number
	if profile.Mode == MODE_OFF then
		return prefix + (if dgram then 2 else 0)
	end
	return prefix + (if dgram then 2 else 1) + profile.TagBytes
end

local function countFire(rt: Runtime, lane: Shapes.Lane, bytes: number)
	local stats = rt.Stats.Lanes[lane]
	stats.FramesOut += 1
	stats.BytesOut += bytes
end

-- Reset the generic budget for each frame. Reliable unicast frames can combine
-- consecutive records with the same id into a BATCH.
local function newFrame(rt: Runtime, pay: Stream, batch: boolean)
	Stream.Clear(pay)
	pay.GenericLeft = Stream.FrameCeiling(rt)
	local run = rt.Sched.Run
	run.On = batch
	run.N = 0
end

--- Drops a datagram if the byte mirror cannot pay for it. Latest writes to the same
--- key share a slot and incur their charge only at emission.
function FlushClient.Init(rt: Runtime): ()
	local S = rt.Sched
	S.EmitClient = function(payload: buffer, len: number, refs: { any }, count: number)
		local frame = Frame.Seal(rt.Crypto, S.EmitTx, S.EmitProfile, true, 0, 0, payload, 0, len)
		local bytes = buffer.len(frame)
		local cs = rt.Client
		local mirror = if cs ~= nil then cs.Mirror else nil
		if mirror ~= nil and not Bucket.Take(mirror.UBytes, math.max(Caps.MinFrameCharge, bytes), S.EmitNow) then
			Stats.Drop(rt, nil, Const.Drop.BytesLocal)
			return
		end
		if count > 0 then
			rt.Transport.FireServer("U", frame, table.unpack(refs, 1, count))
		else
			rt.Transport.FireServer("U", frame)
		end
		countFire(rt, "U", bytes)
	end
	S.AdmitLatest = function(ms: Shapes.MemberState, undo: boolean?): boolean
		return Fanout.MirrorLatest(rt, ms, undo)
	end
end

-- A transport error must leave sequence numbers contiguous. Keep the sealed R frame
-- and its refs for retry.
local function unsent(rt: Runtime, problem: any, ...: any)
	local cs = rt.Client :: Shapes.ClientSession
	cs.Unsent = table.pack(...)
	cs.WantFlush = true
	Wake.Stir(rt)
	error(problem, 0)
end

local function fire(rt: Runtime, cs: Shapes.ClientSession, now: number, frame: buffer, ...: any)
	local ok, problem = pcall(rt.Transport.FireServer, "R", frame, ...)
	if not ok then
		unsent(rt, problem, frame, ...)
	end
	local bytes = buffer.len(frame)
	countFire(rt, "R", bytes)
	local mirror = cs.Mirror
	if mirror ~= nil then
		Bucket.Debit(mirror.RBytes, math.max(Caps.MinFrameCharge, bytes), now)
	end
end

-- Seal directly from Rel only if all pending bytes form one frame within every mirror
-- limit.
local function clientWhole(
	rt: Runtime,
	cs: Shapes.ClientSession,
	now: number,
	profileR: FrameProfile,
	over: number,
	frameMax: number,
	maxEvents: number
): boolean
	local rel = cs.Rel
	local tx = cs.TxR
	if
		rel.Count < rel.Head
		or rel.Count - rel.Head >= maxEvents
		or cs.Ctrl.Count >= cs.Ctrl.Head
		or cs.Startup.Count >= cs.Startup.Head
		or tx == nil
	then
		return false
	end
	local mirror = cs.Mirror
	local room = frameMax
	if mirror ~= nil then
		room = math.min(room, math.floor(Bucket.Available(mirror.RBytes, now)) - over)
	end
	if
		rel.Count == 1
		and rel.Head == 1
		and rel.HeadOff == 0
		and rel.RefCommitted == 0
		and rel.RefN == 0
		and rel.Gen[1] == 0
	then
		local len = rel.Ends[1]
		if len == rel.N and len <= room then
			local heap = if mirror ~= nil then heapCharge(rel.Member[1]) else 0
			if heap == 0 or Bucket.Take((mirror :: any).Heap, heap, now) then
				local frame = Frame.Seal(rt.Crypto, tx, profileR, false, 0, 0, rel.Buf, 0, len)
				Stream.Clear(rel)
				fire(rt, cs, now, frame)
				return true
			end
			return false
		end
	end
	local start, len, refFrom = Frames.Whole(rt, rel, room, Wire.RefsC2S, true, nil, now)
	if start == nil then
		return false
	end
	local members, heap = rel.Member, 0
	for k = rel.Head, rel.Count do
		heap += heapCharge(members[k])
	end
	if mirror ~= nil and heap > 0 and not Bucket.Take(mirror.Heap, heap, now) then
		return false
	end
	local last = rel.Count
	local frame = Frame.Seal(rt.Crypto, tx, profileR, false, 0, 0, rel.Buf, start, len)
	Frames.ConsumeTo(rel, last)
	local refN = rel.HeadRef - refFrom
	if refN > 0 then
		fire(rt, cs, now, frame, table.unpack(rel.Refs, refFrom + 1, refFrom + refN))
	else
		fire(rt, cs, now, frame)
	end
	if rel.Count < rel.Head then
		Stream.Clear(rel)
	end
	return true
end

-- Gate charges a minimum even for a frame containing only PHASE_ASK. If the byte
-- mirror cannot pay, leave the ask for a later frame.
local function askAlone(cs: Shapes.ClientSession, now: number): boolean
	local mirror = cs.Mirror
	return mirror == nil or Bucket.Available(mirror.RBytes, now) >= Caps.MinFrameCharge
end

-- Packed reliable frames ------------------------------------------------------
local function writeId(b: buffer, at: number, wire: number): number
	if wire < 0x80 then
		writeu8(b, at, wire)
		return at + 1
	end
	writeu8(b, at, wire % 0x80 + 0x80)
	writeu8(b, at + 1, wire // 0x80)
	return at + 2
end

-- Callers set fold when a RUN header takes fewer bytes than repeating the id. The
-- bodies stay behind that header, and larger runs split into byte planes for better
-- zstd compression. Without fold, move each body behind its own id.
local function writeRun(b: buffer, c: number, wire: number, head: number, count: number, body: number, fold: boolean)
	if fold then
		writeu8(b, c, 0)
		writeu8(b, c + 1, CTRL_RUN)
		writeId(b, c + 2, wire)
		if count >= PLANES_RUN and body > 1 and count * body >= PLANES_MIN then
			Planes.Split(b, head, count, body)
		end
		return
	end
	for k = head, head + (count - 1) * body, body do
		c = writeId(b, c, wire)
		bcopy(b, c, b, k, body)
		c += body
	end
end

-- Match Records.WritePhaseAsk. Only Mode Off adds a token.
local function writeAsk(b: buffer, at: number, token: number?): number
	writeu8(b, at, 0)
	writeu8(b, at + 1, CTRL_PHASE_ASK)
	if token == nil then
		return at + 2
	end
	writeu8(b, at + 2, token)
	return at + 3
end

-- Stream.AppendPacked reserves PACK_HDR bytes before the bodies for an ask of up to
-- three bytes and a header or ids of up to four. Seal in place and return true on
-- send, false if a limit blocks it or nil for the ordinary drain.
local function clientPacked(
	rt: Runtime,
	cs: Shapes.ClientSession,
	now: number,
	profileR: FrameProfile,
	over: number,
	frameMax: number,
	maxEvents: number,
	asking: Shapes.PhaseState?
): boolean?
	local rel, tx = cs.Rel, cs.TxR
	if cs.Ctrl.Count >= cs.Ctrl.Head or cs.Startup.Count >= cs.Startup.Head or tx == nil or Stream.Encoding() ~= 0 then
		-- Later readers expect ordinary records once the general drain takes over.
		Stream.Materialize(rel)
		return nil
	end
	local n, wire, body = rel.Count, rel._PackWire :: number, rel._PackBody :: number
	local idLen = if wire < 0x80 then 1 else 2
	local token = if asking ~= nil and profileR.Mode == MODE_OFF then (asking[SEQ] + 1) % 256 else nil
	local askLen = if asking == nil then 0 elseif token == nil then 2 else 3
	local mirror = cs.Mirror
	local avail = if mirror ~= nil then math.floor(Bucket.Available(mirror.RBytes, now)) - over else frameMax
	local take = math.min(n, maxEvents, math.min(frameMax - askLen, avail) // (idLen + body))
	if take < 1 and asking ~= nil then
		-- As in the general drain, an ask must not take a frame while records wait.
		asking, token, askLen = nil, nil, 0
		take = math.min(n, maxEvents, math.min(frameMax, avail) // (idLen + body))
	end
	if take < 1 then
		if idLen + body > frameMax then
			Stream.Materialize(rel)
			return nil
		end
		return false
	end
	local heap = if mirror ~= nil then mirror.Heap else nil
	local charge = if heap ~= nil then heapCharge(rel._PackMs) else 0
	if heap ~= nil and charge > 0 then
		if heap.Credit > 0 or charge > heap.Cap then
			Stream.Materialize(rel)
			return nil
		end
		take = math.min(take, Bucket.Available(heap, now) // charge)
		-- For one waiting record, call Take even on a shortfall so it records the
		-- refill as clientWhole does.
		if (take < 1 and n > 1) or not Bucket.Take(heap, charge * math.max(take, 1), now) then
			return false
		end
	end
	local b, head = rel.Buf, rel.HeadOff
	local fold = take * idLen > 2 + idLen
	local from = head - askLen - (if fold then 2 + idLen else take * idLen)
	writeRun(b, if asking ~= nil then writeAsk(b, from, token) else from, wire, head, take, body, fold)
	local frame = Frame.Seal(rt.Crypto, tx, profileR, false, 0, 0, b, from, head + take * body - from)
	if asking ~= nil then
		asking[WROTE] = true
	end
	if take == n then
		Stream.Clear(rel)
	else
		rel.Count = n - take
		rel.HeadOff = head + take * body
	end
	fire(rt, cs, now, frame)
	return true
end

local function clientFrame(
	rt: Runtime,
	cs: Shapes.ClientSession,
	now: number,
	profileR: FrameProfile,
	over: number,
	frameMax: number,
	maxEvents: number
): boolean
	local again = cs.Unsent
	if again ~= nil then
		cs.Unsent = nil
		fire(rt, cs, now, table.unpack(again, 1, again.n))
		-- The failed frame's scratch stream still holds its refs.
		Stream.Clear(rt.Sched.Pay)
		return true
	end
	-- PHASE_ASK comes first. Set WROTE at seal time and keep it set until the frame
	-- leaves. A retry already carries the ask and a second ask would earn a strike.
	local asking: any = nil
	local phase, tx = cs.Phase, cs.TxR
	-- Mode Off frames have no sequence number. Phase supplies one and the ask carries
	-- its low byte.
	if
		phase ~= nil
		and phase[ASKDUE]
		and tx ~= nil
		and phaseModule().MayAsk(
			phase,
			(if profileR.Mode == MODE_OFF then phase[SEQ] else tx.Seq) + 1,
			rt.ServerTimeNow
		)
	then
		asking = phase
	end
	if cs.Rel._PackMs ~= nil then
		local packed = clientPacked(rt, cs, now, profileR, over, frameMax, maxEvents, asking)
		if packed ~= nil then
			return packed
		end
	end
	if asking == nil and clientWhole(rt, cs, now, profileR, over, frameMax, maxEvents) then
		return true
	end
	local pay: Stream = rt.Sched.Pay
	repeat
		newFrame(rt, pay, true)
		if asking ~= nil then
			sibling("Records").WritePhaseAsk(pay, if profileR.Mode == MODE_OFF then (asking[SEQ] + 1) % 256 else nil)
		end
		-- Reuse maxEvents to save a stack slot on the flush thread.
		maxEvents -= drainControl(cs.Ctrl, pay, frameMax, rt, maxEvents)
		Hold.ClientDrain(rt, frameMax - pay.N)
		local mirror = cs.Mirror
		local room = frameMax - pay.N
		if mirror ~= nil then
			room = math.min(room, math.floor(Bucket.Available(mirror.RBytes, now)) - over)
		end
		-- A queued DEFINE_ACK may be needed to read the first record. Drain all
		-- control records first.
		if room > 0 and cs.Ctrl.Count < cs.Ctrl.Head then
			local heap = if mirror then mirror.Heap else nil
			drainReliable(rt, cs.Rel, room, frameMax, Wire.RefsC2S, now, nil, 0, heap, maxEvents)
		end
		-- An ask alone could consume the space or credit waiting records need.
		-- Rebuild without the ask and leave it due.
		if asking == nil or pay.Count > 1 or (cs.Rel.Count < cs.Rel.Head and cs.Ctrl.Count < cs.Ctrl.Head) then
			break
		end
		asking = nil
		Stream.Clear(pay)
	until false
	local fired = false
	local refN = pay.RefCommitted
	if pay.N > 0 and cs.TxR ~= nil and (asking == nil or pay.Count > 1 or askAlone(cs, now)) then
		local frame = Frame.Seal(rt.Crypto, cs.TxR :: Shapes.TxState, profileR, false, 0, 0, pay.Buf, 0, pay.N)
		if asking ~= nil then
			asking[WROTE] = true
		end
		if refN > 0 then
			fire(rt, cs, now, frame, table.unpack(pay.Refs, 1, refN))
		else
			fire(rt, cs, now, frame)
		end
		fired = true
	end
	Stream.Clear(pay)
	return fired
end

-- Flush limits and timing -----------------------------------------------------
-- The aimed step is the server receive step chosen by Phase, or zero for a late or
-- timed flush. A nonzero beside allows one extra frame. PhaseState.Extra uses 1 for a
-- second frame and 2 for a probe. Here 3 means a probe replaces the next flush.
local function clientFlush(rt: Runtime, cs: Shapes.ClientSession, now: number, aimed: number, beside: number)
	local S = rt.Sched
	local limits = cs.Limits
	local maxRel = if limits then limits.MaxRelFrame else Wire.MaxRelFrame
	local maxUnrel = if limits then limits.MaxUnrel else Wire.MaxDatagram
	local profileR = frameProfile(rt)
	local over = overhead(profileR, false, 0)
	-- Even a larger configured frame cannot carry a record above the mirror's burst
	-- cap. Such a record must fragment.
	local frameMax = math.min(maxRel, if cs.Mirror then math.floor(cs.Mirror.RBytes.Cap) else maxRel) - over
	local maxEvents = if limits then limits.EventsPerFrame else Defaults.Config.Server.Limits.EventsPerFrame
	-- Each R frame costs one frame token. Extra frames can drain a backlog within the
	-- negotiated limits.
	local mirror = cs.Mirror
	local frames = if mirror ~= nil then mirror.RFrames else nil
	local more = limits ~= nil and flushHz(limits) <= limits.RelFps
	local sealed = 0
	local phase = cs.Phase
	local Phase = if phase ~= nil then PhaseModule or phaseModule() else nil
	-- A datagram alone needs no R frame.
	local waits = cs.Rel.Count >= cs.Rel.Head
		or cs.Ctrl.Count >= cs.Ctrl.Head
		or cs.Startup.Count >= cs.Startup.Head
		or cs.Unsent ~= nil
		or (phase ~= nil and phase[ASKDUE])
	while waits and clientFrame(rt, cs, now, profileR, over, frameMax, maxEvents) do
		sealed += 1
		if frames ~= nil then
			Bucket.Debit(frames, 1, now)
		end
		-- Phase starts tracking frames with the first ask.
		if phase ~= nil and Phase ~= nil and (phase[WROTE] or phase[SEQ] > 0) then
			if phase[WROTE] then
				phase[ASKS] += 1
			end
			local extra = beside > 0 or sealed > 1 or aimed == 0
			Phase.Sent(
				phase,
				if profileR.Mode == MODE_OFF then phase[SEQ] + 1 else (cs.TxR :: Shapes.TxState).Seq,
				rt.ServerTimeNow,
				aimed,
				extra,
				beside >= 2
			)
		end
		if
			beside > 0
			or not more
			or sealed >= FRAMES_PER_FLUSH
			or (frames ~= nil and Bucket.Available(frames, now) < 1)
			or not (cs.Rel.Count >= cs.Rel.Head or cs.Ctrl.Count >= cs.Ctrl.Head or cs.Startup.Count >= cs.Startup.Head)
		then
			break
		end
	end
	if beside == 1 or beside == 2 then
		-- An extra R frame leaves datagrams and carry for the server frame's regular
		-- flush.
		return
	end
	-- The byte mirror drops an unpaid datagram. The client sends at most one U
	-- datagram per Heartbeat.
	local txU = cs.TxU
	local dgram = cs.Dgram
	if txU ~= nil and (dgram.Count >= dgram.Head or Datagram.PendingCount(rt, cs.Latest) > 0) then
		local budget = maxUnrel - overhead(profileR, true, 0)
		S.EmitTx = txU
		S.EmitProfile = profileR
		S.EmitNow = now
		Datagram.Pack(rt, cs, Caps.DatagramsClient, budget, S.EmitClient, maxEvents, S.AdmitLatest)
	end
	local rel = cs.Rel
	S.Carry = rel.Count >= rel.Head or cs.Ctrl.Count >= cs.Ctrl.Head
	if now - rel.HwmAt >= SHRINK_WINDOW then
		Stream.Shrink(rel, now)
	end
end

-- Phase counts new arrivals only once per Heartbeat.
local function arrived(T: Tab, frame: number): ()
	if T[FRESHAT] ~= frame then
		T[FRESHAT] = frame
		T[WINN] += 1
	end
end

-- Check for work outside Rel, including a sealed frame awaiting retry.
local function others(rt: Runtime, cs: Shapes.ClientSession): boolean
	return cs.Ctrl.Count >= cs.Ctrl.Head
		or cs.Unsent ~= nil
		or cs.Startup.Count >= cs.Startup.Head
		or cs.Dgram.Count >= cs.Dgram.Head
		or Datagram.PendingCount(rt, cs.Latest) > 0
end

-- When only Rel can have records, the Heartbeat callback can decide until a timer, a
-- recheck or new work wakes the flush thread. If only the owner stamp has a deadline,
-- checking once a second suffices. Pass ms when the last two flushes contained only
-- that member's records.
local function settleDown(rt: Runtime, ms: any): ()
	local S, T, cs = rt.Sched, rt.Tab :: Tab, rt.Client :: Shapes.ClientSession
	T[SOME] = cs.Rel.Count >= cs.Rel.Head or T[AT] > HEAD
	if cs.State == "Ready" and not S.Dirty and not cs.WantFlush and not others(rt, cs) then
		if ms ~= nil then
			Tab.Open(rt, ms)
		end
		T[FRAMES] = if cs.Mirror ~= nil then cs.Mirror.RFrames else false
		T[CALMAT] = math.min(S.WakeAt, S.SweptAt + REST_MOST)
		T[CALMFRAME] = if S.ClientDeadline or rt.Lifecycle == nil then S.RecheckAt else math.huge
	end
end

-- The flush thread runs after Heartbeat. Subtract the delay to recover the server
-- time at Heartbeat.
local function readTime(rt: Runtime, now: number): ()
	local T, clock = rt.Tab :: Tab, rt.Clock
	rt.ServerTimeNow = clock.ServerTime() - (clock.Now() - now)
	T[READAT], T[QUIET] = now, 0
end

-- Check every queue when the tab cannot hold the records or they need more than one
-- frame.
local function flushAll(rt: Runtime, T: Tab, now: number, aimed: number, beside: number): ()
	local S, cs = rt.Sched, rt.Client :: Shapes.ClientSession
	if beside == 0 then
		cs.WantFlush = false
	end
	Tab.Close(rt)
	if S.Dirty or T[NEW] then
		arrived(T, rt.Frame)
	end
	S.Dirty = false
	T[NEW] = false
	local alone = if others(rt, cs) then nil else cs.Rel._PackMs
	local twice = alone ~= nil and alone == T[LASTMS]
	-- A send inside FireServer must not open another tab during this flush.
	T[LASTMS] = false
	clientFlush(rt, cs, now, aimed, beside)
	T[LASTMS], T[PROFILE] = alone or false, frameProfile(rt)
	settleDown(rt, if twice then alone else nil)
	if beside > 0 then
		if not T[SOME] then
			T[WAITING], S.Carry = 0, false -- no records left
		end
		return
	end
	-- Keep credit only while the mirror holds a whole frame token.
	local mirror = cs.Mirror
	if mirror ~= nil and mirror.RFrames ~= nil and Tab.FramesLeft(T, mirror.RFrames, now) < 1 then
		T[CREDIT] = math.min(T[CREDIT], 0)
	end
end

-- Charge the whole run or nothing. If several records cannot all be paid for, leave
-- clientPacked to book the refill.
local function paid(heap: Shapes.Bucket, charge: number, n: number, now: number): boolean
	return (n == 1 or Bucket.Available(heap, now) >= charge * n) and Bucket.Take(heap, charge * n, now)
end

-- Seal the tab's bodies in place in the same order as flushAll. Return the remaining
-- frame tokens. If a mirror falls short, the run spans frames or Stream.Shrink is
-- due, return nil without consuming records so flushAll can take over.
local function whole(rt: Runtime, T: Tab, now: number, asking: boolean): number?
	local at, body = T[AT], T[BODY]
	local n = (at - HEAD) / body
	if n < 1 or n > T[BATCH] or now >= T[SHRINKAT] then
		return nil
	end
	local tx: Shapes.TxState, profile: FrameProfile, wire, b = T[TX], T[PROFILE], T[WIRE], T[BUF]
	local off = profile.Mode == MODE_OFF
	-- Reserve the header before the bodies as clientPacked does.
	local idLen = if wire < 0x80 then 1 else 2
	local fold = n * idLen > 2 + idLen
	local from = HEAD - (if fold then 2 + idLen else n * idLen)
	if asking then
		from -= if off then 3 else 2
	end
	local size = at - from + (if off then 0 else 1 + profile.TagBytes)
	-- Match Bucket.Available followed by Bucket.Debit.
	local left = T[BYTES]
	if now > T[BYTESAT] then
		left = math.min(left + (now - T[BYTESAT]) * T[BYTERATE], T[BYTECAP])
	end
	-- Budget for an id per record before folding, as clientPacked does.
	if
		left < size + (if fold then (n - 1) * idLen - 2 else 0)
		or (T[CHARGE] > 0 and not paid((rt.Client :: any).Mirror.Heap, T[CHARGE], n, now))
	then
		return nil
	end
	local c = if asking then writeAsk(b, from, if off then (T[SEQ] + 1) % 256 else nil) else from
	if n == 1 then
		writeId(b, c, wire)
	else
		writeRun(b, c, wire, HEAD, n, body, fold)
	end
	local frame = Frame.Seal(rt.Crypto, tx, profile, false, 0, 0, b, from, at - from)
	if asking then
		T[WROTE] = true
	end
	if at ~= T[SEEN] then
		owe(T, now)
	end
	T[SENT] += n
	if at > T[TOP] then
		T[TOP] = at
	end
	T[AT], T[SEEN], T[SOME] = HEAD, HEAD, false
	T[FIRES], T[MOST] = 0, T[ROOM]
	c = T[LEFT] - n
	T[LEFT] = c
	T[END] = math.min(HEAD + c * body, T[MOST])
	if c < 4 * n + 8 or T[UNPAID] > UNPAID_MOST - 4 then
		settle(T, now)
	end
	local ok, problem = pcall(rt.Transport.FireServer, "R", frame)
	if not ok then
		unsent(rt, problem, frame)
	end
	if T[OWNER] then
		T[OUTFRAMES] += 1
		T[OUTBYTES] += size
		T[BYTES] = math.max(left - math.max(MIN_CHARGE, size), 0)
		if now > T[BYTESAT] then
			T[BYTESAT] = now
		end
		left = T[FRAMESLEFT]
		if now > T[FRAMESAT] then
			left = math.min(left + (now - T[FRAMESAT]) * T[FRAMERATE], T[FRAMECAP])
			T[FRAMESAT] = now
		end
		left = math.max(left - 1, 0)
		T[FRAMESLEFT] = left
	else
		-- A send or a counter read inside FireServer can close the tab.
		local mirror = (rt.Client :: any).Mirror
		countFire(rt, "R", size)
		Bucket.Debit(mirror.RBytes, math.max(MIN_CHARGE, size), now)
		Bucket.Debit(mirror.RFrames, 1, now)
		left = mirror.RFrames.Tokens
	end
	return left
end

-- Scheduling a flush ----------------------------------------------------------
-- Phase can start a flush with half a period of credit. The timer needs a full
-- period. Each ordinary flush spends a period, allowing at most FlushHz * T + 2.5
-- flushes in T seconds. The frame mirror pays for probes and second frames.
local function run(rt: Runtime, code: number): ()
	local T, now = rt.Tab :: Tab, rt.FrameNow
	local aimed, beside = 0, 0
	if code == SPARSE or code >= STALE then
		T[CREDIT] -= T[TIMER]
		if T[LASTASK] == 0 then
			T[CREDIT] = math.max(0, T[CREDIT])
		end
		if code == STALE or code == SLOW then
			T[WAITING] = 0 -- clear waits based on stale or slow samples
		end
	else
		aimed = T[FLUSHING]
		if code == PROBE then
			-- With enough credit and no later Heartbeat to wait for, Phase.Due lets
			-- the probe replace the flush.
			beside = if T[WAITING] == 0 and T[CREDIT] >= PERIOD / 2 then 3 else 2
		elseif code == SECOND then
			beside = 1
		end
		-- Only the timer can spend credit beyond two periods.
		T[CREDIT] = math.min(T[CREDIT], 2 * PERIOD) - (if beside == 0 then PERIOD else 0)
	end
	T[QUIET] = 0
	if (aimed > 0 or (T[DT] and T[ASKDUE])) and now - T[READAT] >= STEP_SPAN then
		readTime(rt, now) -- refresh the stepped clock for Phase.Sent
	end
	if not T[OWNER] then
		return flushAll(rt, T, now, aimed, beside)
	end
	local tx: Shapes.TxState, off = T[TX], T[PROFILE].Mode == MODE_OFF
	local asking = T[DT]
		and T[ASKDUE]
		and phaseModule().MayAsk(T, (if off then T[SEQ] else tx.Seq) + 1, rt.ServerTimeNow)
	local fresh = T[AT] ~= T[SEEN]
	local left = whole(rt, T, now, asking)
	if left == nil then
		return flushAll(rt, T, now, aimed, beside)
	end
	if fresh then
		arrived(T, rt.Frame) -- later listeners sent in the same Heartbeat
	end
	if T[DT] and (asking or T[SEQ] > 0) then
		if asking then
			T[ASKS] += 1
		end
		phaseModule().Sent(
			T,
			if off then T[SEQ] + 1 else tx.Seq,
			rt.ServerTimeNow,
			aimed,
			beside > 0 or aimed == 0,
			beside >= 2
		)
	end
	if beside > 0 then
		T[WAITING] = 0 -- no records left
	elseif left < 1 then
		T[CREDIT] = math.min(T[CREDIT], 0) -- same credit limit as flushAll
	end
end

-- Decide whether waiting records can leave this Heartbeat. Callback repeats the
-- checks inline. A send that wakes a resting client uses the timer.
local function decide(rt: Runtime, cs: Shapes.ClientSession, now: number, fresh: boolean): number
	local T = rt.Tab :: Tab
	local code, asked = TIMED, T[LASTASK] ~= 0
	fresh = fresh and T[FRESHAT] ~= rt.Frame
	if fresh then
		T[FRESHAT] = rt.Frame
	end
	if cs.Phase ~= nil then
		code = SLOW
		if T[SLOWED] < SLOW_MOST and T[TIMER] == PERIOD and cs.State == "Ready" then
			if asked then
				code = SPARSE
				if fresh then
					T[LONES] += 1
				end
			else
				local frames = if cs.Mirror ~= nil then cs.Mirror.RFrames else nil
				code = phaseModule().Due(T, rt.ServerTimeNow, now, fresh, cs.WantFlush, T[CREDIT], frames)
			end
		end
		if T[COUNTED] >= 0 then
			T[COUNTS + code] += 1
			T[COUNTED] = -1
		end
	end
	if code == WAIT then
		T[CREDIT] = math.min(T[CREDIT], 2 * PERIOD)
	elseif (code == SPARSE or code >= STALE) and not asked and T[CREDIT] + 1e-9 < T[TIMER] then
		return WAIT -- Wake.Soon already checked send requests
	end
	return code
end

-- After a requested flush empties the queue, the next send can ask again. Wake.Soon
-- checks LASTASK for a second send before Heartbeat.
local function askAgain(T: Tab): ()
	if T[LASTASK] ~= 0 and T[CALMFRAME] > 0 and not (T[SOME] or T[NEW]) then
		T[EARLY], T[ASK] = math.huge, true
	end
end

-- After another flush empties the queue, let the client rest and the next send ask
-- for a flush. Keep gathering sends during the gather interval and keep steady
-- streams on Heartbeat.
local function restOn(rt: Runtime, T: Tab): ()
	local now = rt.FrameNow
	if T[CALMFRAME] == 0 or T[SOME] or T[NEW] or T[AT] > HEAD or now < T[GATHER] or T[LASTASK] == 0 and steady(T) then
		return
	end
	local left, stop = math.min(T[CALMAT] - now, REST_MOST), NOTES + math.min(T[CALMFRAME] - rt.Frame - 1, NOTED_MOST)
	T[EARLY], T[ASK] = math.huge, true
	T[PAID], T[NOTESTOP], T[NOTELEFT] = now, now + left, left
	T[NOTEEND], T[NOTEMOST] = stop, stop
end

-- A resting client can send the tab alone in one frame at the last Heartbeat's time.
-- Leave the noted Heartbeats for later so the client can keep resting. Return false
-- if the ordinary flush must take over.
local function lean(rt: Runtime, T: Tab): boolean
	local k, asked = T[NOTE], T[LASTASK]
	if not T[OWNER] or asked <= 0 or T[CALMFRAME] == 0 or T[NEW] or (T[DT] and T[ASKDUE]) then
		return false
	end
	local now, credit = T[NOTESTOP] - T[NOTELEFT], banked(T)
	T[CREDIT], T[PAID], T[SOON] = credit - T[TIMER], now, false
	local tx: Shapes.TxState = T[TX] -- FireServer can close the tab
	local left = whole(rt, T, now, false)
	if left == nil then
		T[CREDIT], T[SOON] = credit, true
		return false
	elseif left < 1 then
		T[CREDIT] = math.min(T[CREDIT], 0) -- same credit limit as flushAll
	end
	if T[DT] then
		if T[NOTE] > NOTES then
			-- Mark the interval for CatchUp to decide whether this Heartbeat still
			-- qualifies as Sparse.
			T[k - 1] = -T[k - 1]
		elseif T[SLOWED] < SLOW_MOST and T[TIMER] == PERIOD then
			if T[COUNTED] >= 0 then
				T[SPARSES] += 1
				T[COUNTED] = -1
			end
			T[LONES] += 1
		end
		if T[SEQ] > 0 then
			phaseModule().Sent(T, if T[PROFILE].Mode == MODE_OFF then T[SEQ] + 1 else tx.Seq, 0, 0, true, false)
		end
	end
	if T[AT] > HEAD then
		T[NOTEEND] = 0 -- another send inside FireServer
	else
		if T[NOTEEND] > 0 then
			T[NOTEEND] = T[NOTEMOST]
		end
		askAgain(T)
	end
	return true
end

-- Heartbeat decisions ---------------------------------------------------------
-- Wake.DECIDED carries the callback's decision and includes later sends. Wake.RISE
-- handles a send request in a frame already counted. If Heartbeat intervenes, use its
-- decision.
local function clientBeat(rt: Runtime, dt: number, now: number): boolean
	local S, T, cs = rt.Sched, rt.Tab :: Tab, rt.Client
	if dt == RISE then
		if lean(rt, T) then
			return true
		elseif T[TURN] <= 0 then
			FlushClient.Clocks(rt, RISE)
		end
		T[SOON] = false
		now = rt.FrameNow
	end
	local code = T[TURN]
	T[TURN] = 0
	if code > 0 then
		if T[CALMFRAME] == 0 then
			-- A later listener sent more records. Include them in the same flush.
			Tab.Close(rt)
		end
		run(rt, code)
		restOn(rt, T)
		return true
	elseif code < 0 and dt == RISE then
		dt = T[BEATDT]
	end
	if T[AT] ~= T[SEEN] then
		settle(T, now)
		T[NEW] = true
	end
	local calm = dt == RISE and cs ~= nil and rt.Frame < T[CALMFRAME] and now < T[CALMAT]
	if calm and not T[NEW] then
		askAgain(T) -- the requested send was refused
		T[LASTASK] = 0
		return false
	end
	if calm and cs ~= nil then
		-- Only the reliable stream has records.
		T[NEW], T[SOME] = false, true
		code = decide(rt, cs, now, true)
		if code == WAIT then
			return false
		end
		run(rt, code)
		restOn(rt, T)
		return true
	end
	T[CALMFRAME] = 0
	local state = if cs ~= nil then cs.State else nil
	local handshake = state == "Init" or state == "Hello" or state == "Deriving"
	if now >= S.SweptAt + REST_MOST then
		S.RecheckAt = rt.Frame -- full check after REST_MOST seconds
	end
	-- Reset deadlines before Step so the timers it registers survive this Heartbeat.
	local timers = (now >= S.WakeAt or rt.Frame >= S.RecheckAt) and Wake.Due(rt, now)
	if handshake then
		sibling("Client").Step(rt, math.max(dt, 0))
	end
	if timers then
		-- The engine may have stopped the handler of the last frame, and that frame can
		-- hold REKEY. A reply in it has to arrive before its call times out.
		Kept.Check()
		sibling("Dispatch").Resume(rt)
		if cs ~= nil and not handshake then
			sibling("Lifecycle").RefreshOwner(rt, now)
			sibling("Client").Keyframes(rt)
		end
		sibling("Rpc").Sweep(rt, now)
		Hold.Expire(rt, now)
		if now >= S.Datagram.KeysAt then
			sibling("OldKeys").Look(rt, now)
		end
	end
	if cs == nil then
		return false
	end
	-- An idle client banks elapsed time so the first record can leave immediately.
	-- For waiting records, a long frame can bring credit up to one period and then
	-- add at most one more.
	local period, credit = 1 / flushHz(cs.Limits), T[CREDIT]
	T[TIMER] = period
	if dt >= 0 then
		credit = math.min(credit, BANK * period)
		T[CREDIT], T[PAID], T[NOTESTOP], T[NOTELEFT] = credit + dt, now, now, 0
		credit = math.min(credit + dt, math.max(credit, period) + period)
	end
	state = cs.State
	if state ~= "Ready" and state ~= "Keyed" then
		if credit + 1e-9 < period then
			return false
		elseif state == "Rejected" then
			T[CREDIT] = math.max(0, credit - period)
			Hold.ClientDrain(rt, 0)
		else
			T[CREDIT] = math.min(credit, period)
		end
		return false
	end
	local fresh = S.Dirty or T[NEW]
	S.Dirty = false
	T[NEW] = false
	if others(rt, cs) then
		Tab.Close(rt) -- include all queues in one flush
	elseif cs.Rel.Count < cs.Rel.Head and T[AT] == HEAD then
		-- An empty Net.Flush or a revocation can leave nothing to send. Release the
		-- wait and carry without consuming a server frame's flush.
		S.Carry = false
		cs.WantFlush = false
		if cs.Phase ~= nil then
			T[WAITING], T[QUIET] = 0, 0
			if T[COUNTED] >= 0 then
				T[COUNTED] = if T[SLOWED] < SLOW_MOST and period == PERIOD and state == "Ready" then IDLES else SLOWS
			end
		end
		settleDown(rt, nil)
		if T[CALMFRAME] > 0 then
			T[EARLY] = if now < T[GATHER] or steady(T) then now + T[BEATDT] / 2 else math.huge
			T[ASK] = true
		end
		T[LASTASK] = 0
		return false
	end
	if T[LASTASK] == 0 then
		T[CREDIT] = credit
	end
	code = decide(rt, cs, now, fresh)
	if code == WAIT then
		settleDown(rt, nil)
		return false
	end
	if code ~= PROBE and code ~= SECOND then
		cs.WantFlush = false
	end
	run(rt, code)
	if T[CALMFRAME] == 0 then
		settleDown(rt, nil)
	end
	restOn(rt, T)
	return true
end

FlushClient.Beat = clientBeat

--- Advances the clocks and counts the frame unless the Heartbeat callback already did
--- so.
function FlushClient.Clocks(rt: Runtime, dt: number): ()
	local T = rt.Tab :: Tab
	catchUp(rt)
	if dt ~= RISE and T[TURN] == 0 then
		local now, last = rt.Clock.Now(), rt.FrameNow
		if T[AT] ~= T[SEEN] then
			settle(T, last)
			T[NEW] = true
		end
		rt.Frame += 1
		rt.FrameNow = now
		rt.ServerTimeNow += now - last
		T[BEATDT], T[LASTASK] = dt, if T[SOON] and T[LASTASK] ~= 0 then -1 else 0
		if T[COUNTED] > 0 then
			T[T[COUNTED]] += 1
		end
		T[COUNTED] = 0
		if T[DT] then
			phaseModule().Frame(T, dt)
		end
	end
	if rt.FrameNow - T[READAT] >= STEP_SPAN then
		readTime(rt, rt.FrameNow)
	end
end

--- Counts the frame and advances the clocks, or notes an idle Heartbeat for later. If
--- nothing is due, the callback ends here. A new handler thread has only 40 stack
--- slots, so keep few locals live across calls and leave every flush to the flush
--- thread.
function FlushClient.Callback(rt: Runtime): (dt: number) -> ()
	local S, T, clock, busy, status = rt.Sched, rt.Tab :: Tab, rt.Clock, Stream.Busy, coroutine.status
	return function(dt: number)
		do
			local k, left = T[NOTE], T[NOTELEFT] - dt
			if k < T[NOTEEND] and left > 0 then
				-- Listeners before and after this callback share a flush but pay at
				-- different times.
				if T[SOON] and T[AT] ~= T[SEEN] then
					owe(T, T[NOTESTOP] - T[NOTELEFT])
				end
				T[k] = dt
				T[NOTE] = k + 1
				T[NOTELEFT] = left
				return
			elseif k > NOTES then
				catchUp(rt)
			end
			T[NOTEEND], T[BEATDT] = 0, dt
			T[LASTASK] = if T[SOON] and T[LASTASK] ~= 0 then -1 else 0
		end
		local now = clock.Now()
		local calm
		do
			local last = rt.FrameNow
			local frame = rt.Frame + 1
			local fresh = T[NEW]
			local at = T[AT]
			if at ~= T[SEEN] then
				-- Inline Tab.Owe using the time those sends read.
				local k = T[UNPAID]
				if k < UNPAID_MOST then
					T[UNPAID] = k + 1
					k = DUES + 2 * k
					T[k], T[k + 1] = at - T[SEEN], last
					T[SEEN] = at
				else
					settle(T, last)
				end
				T[NEW] = true
				fresh = true
			end
			rt.Frame = frame
			rt.FrameNow = now
			rt.ServerTimeNow += now - last
			local counted = T[COUNTED]
			if counted > 0 then
				T[counted] += 1
			end
			T[COUNTED] = 0
			local average, longest = T[DT], 0
			if average then
				-- Keep this arithmetic identical to Phase.Frame.
				average = if average == 0 then dt else average + (dt - average) * DT_RATE
				T[DT] = average
				longest = T[DTMAX] * MAX_DECAY
				if dt > longest then
					longest = math.max(longest, math.min(dt, MAX_OVER * average))
				end
				T[DTMAX] = longest
				T[SLOWED] = if average < FAST then 0 else T[SLOWED] + 1
			end
			if T[CALMFRAME] == math.huge and S.ClientDeadline then
				-- An inbound call can start waiting without a send to wake the flush.
				T[CALMFRAME] = frame + Wake.Recheck - 1
			end
			calm = frame < T[CALMFRAME] and now < T[CALMAT] and T[TURN] == 0 and busy[1] == 0
			local credit = 0
			if calm then
				local period = T[TIMER]
				credit = math.min(T[CREDIT], BANK * period)
				local asked = T[LASTASK] ~= 0
				if asked or not (fresh or T[SOME]) then
					-- A later listener can still send. Leave the next Heartbeat to
					-- cap the banked credit.
					T[CREDIT], T[PAID] = credit + dt, now
					if average then
						T[COUNTED] = if T[SLOWED] < SLOW_MOST and period == PERIOD then IDLES else SLOWS
					end
					if asked then
						-- The pending resume requested by a send will take the
						-- waiting records.
						T[SOON], T[NOTESTOP], T[NOTELEFT] = false, now, 0
						return
					end
					T[ASK] = true
					local left, gather = math.min(T[CALMAT] - now, REST_MOST), T[GATHER] - now
					T[EARLY] = if gather > 0
							or average and T[DENS] >= DENSE and T[SLOWED] < SLOW_MOST and T[TIMER] == PERIOD
						then now + dt / 2
						else math.huge
					if gather > 0 then
						left = math.min(left, gather)
					end
					local stop = NOTES + math.min(T[CALMFRAME] - frame - 1, NOTED_MOST)
					T[NOTELEFT], T[NOTESTOP] = left, now + left
					T[NOTEEND], T[NOTEMOST] = stop, stop
					return
				end
				credit = math.min(credit + dt, math.max(credit, period) + period)
			end
			if average and T[LASTASK] == 0 and (calm or fresh or T[SOME] or S.Dirty) then
				-- Finish Phase.Frame and estimate the next frame as Phase does. A
				-- second frame uses the average.
				local q = T[DTQ]
				local by = math.max(math.abs(q - average), Q_FLOOR * average)
				q = math.clamp(if dt > q then q + Q_UP * by else q - Q_DOWN * by, 0.5 * average, MAX_OVER * average)
				T[DTQ] = q
				longest = if q < longest then q else longest
				longest = if longest < average then average else longest
			end
			if calm then
				if average and T[SLOWED] == 0 and rt.ServerTimeNow + longest < T[QUIET] then
					-- Phase.Due still expects the records to wait for their server
					-- frame.
					if fresh then
						T[NEW] = false
						T[WINN] += 1
						T[FRESHAT] = frame
					end
					if credit >= PERIOD / 2 and T[WAITING] < 0 then
						-- Phase.Due left this note: with the credit for a flush, the
						-- records now wait for that receive step.
						T[WAITING] = -T[WAITING]
					end
					T[CREDIT] = math.min(credit, 2 * PERIOD)
					T[COUNTED] = WAITS
					T[EARLY] = -now - dt / 2
					return
				end
				T[CREDIT] = credit
				T[SOME] = true
				if fresh then
					T[FRESHAT] = frame
				end
			end
		end
		T[EARLY] = 0
		if calm then
			-- Inline decide to limit stack use.
			local code = TIMED
			if T[DT] then
				code = SLOW
				if T[SLOWED] < SLOW_MOST and T[TIMER] == PERIOD then
					local Phase = PhaseModule or phaseModule()
					code = Phase.Due(T, rt.ServerTimeNow, now, T[NEW], false, T[CREDIT], T[FRAMES])
				end
				T[COUNTED] = COUNTS + code
			end
			T[NEW] = false
			if code == WAIT then
				T[CREDIT] = math.min(T[CREDIT], 2 * PERIOD)
				T[EARLY] = -now - dt / 2
				return
			elseif (code == SPARSE or code >= STALE) and T[CREDIT] + 1e-9 < T[TIMER] then
				T[EARLY] = -now - dt / 2
				return
			end
			T[TURN] = code
			dt = DECIDED
		else
			T[TURN] = -1
		end
		if T[SOON] then
			T[SOON] = false
			return -- the pending resume handles this frame
		end
		local thread = S.Thread
		if thread ~= nil and status(thread) == "suspended" then
			rt.Scheduler.Defer(thread, dt)
			-- Even if an earlier resume arrives late, frameLoop takes the latest
			-- decision once.
			S.Scheduled = dt
		elseif thread ~= nil and status(thread) == "dead" then
			-- The engine stopped it along with a script that ran too long.
			sibling("Lifecycle").Watchdog(rt)
		end
	end
end

return FlushClient
