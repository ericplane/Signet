--!native
--!optimize 2
--!strict
-- FlushServer seals broadcasts before draining player queues and sends them
-- afterwards. Values precede startup events. Key rotation waits for broadcasts to
-- drain.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Stats = require(script.Parent.Parent.Features.Stats)
local Values = require(script.Parent.Parent.Features.Values)
local Ids = require(script.Parent.Parent.Wire.Ids)
local Frag = require(script.Parent.Parent.Wire.Frag)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)
local Stream = require(script.Parent.Stream)
local Budget = require(script.Parent.Budget)
local Datagram = require(script.Parent.Datagram)
local Hold = require(script.Parent.Hold)
local Frames = require(script.Parent.Frames)
local Wake = require(script.Parent.Wake)

local Frame = CryptoLink.Frame

type Runtime = Shapes.Runtime
type Stream = Shapes.Stream
type ServerSession = Shapes.ServerSession
type FrameProfile = Shapes.FrameProfile

local Caps = Defaults.Caps
local Wire = Const.Wire
local SINGLE_RECORD = Const.Wire.SingleRecord
local readu8, writeu8 = buffer.readu8, buffer.writeu8
local CALL_BYTES = Budget.CallBytes
local REF_BYTES = Budget.RefBytes
local SHRINK_WINDOW = Caps.StreamShrinkWindow
local SAFETY_FRAMES = 30
local FRAMES_PER_FLUSH = Caps.ServerFramesPerFlush
local EXTRA_BYTES = Caps.ServerExtraBytesPerFlush
local LOADING_FIRECLIENT_MIN = 1024
local REUSE_BYTES = 1000
local VALUES_MAX = Wire.MaxRelFrame - 32 -- payload bytes safe under all frame limits
local TWICE_BURST, GATHER_SPAN = 2.5, 10 -- seconds for Answer
local MODE_OFF = Const.Mode.Off
local PRIO_LOW = Const.Prio.Low
local busy = Stream.Busy
-- These indices match Stream.Air.
local OPEN, LONE, AT, STOP, BUF, CALMFRAME, CALMAT, ALONE, LANE = 1, 2, 3, 4, 5, 8, 9, 10, 11
local SEALED, PREFIX, EPOCH, BIG, PLAIN, TX, PROFILE, LASTBEAT = 14, 15, 16, 17, 18, 19, 20, 21
local SERVING, ANSWER, ANSWERAT = 22, 23, 24 -- Stream.Air
local ANSWERED, TWICE = 7, 8 -- Gate/Bank
local drainReliable = Frames.DrainReliable
local drainControl = Frames.DrainControl
local traceback = Frames.Traceback

local loaded, load = Lazy.Loaded, Lazy.Load
local function sibling(name: Lazy.Name): any
	return loaded[name] or load(name)
end

local FlushServer = {}

-- Unsigned server frames use Mode Off framing even in an Integrity session.
local function frameProfile(rt: Runtime): FrameProfile
	local S = rt.Sched
	local profile = rt.Profile
	if S.ProfileRef ~= profile then
		S.ProfileRef = profile
		local plain = profile.PlainS2C
		S.FrameProfile = {
			Mode = if plain then MODE_OFF else profile.Mode,
			TagBytes = profile.TagBytes,
			Blake3 = if plain then false else profile.Blake3,
		}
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

local function dgramCost(frame: buffer, refs: { any }?): number
	return buffer.len(frame) + CALL_BYTES + REF_BYTES * (if refs then #refs else 0)
end

local function newFrame(rt: Runtime, pay: Stream, batch: boolean)
	if pay.Count ~= 0 or pay.N ~= 0 or pay.RefN ~= 0 or Stream.Busy[1] > 0 then
		Stream.Clear(pay)
	end
	pay.GenericLeft = Stream.FrameCeiling(rt)
	local run = rt.Sched.Run
	run.On = batch
	run.N = 0
end

local function copyRefs(refs: { any }, n: number): { any }?
	if n <= 0 then
		return nil
	end
	return table.move(refs, 1, n, 1, table.create(n))
end

--- Seals U datagrams for delivery after the player's R frame. Seals V datagrams with
--- the epoch key and charges every established player.
function FlushServer.Init(rt: Runtime): ()
	local S = rt.Sched
	-- Hold sends unsigned REKEY and LIVE controls after this walk's B frames.
	S.AfterB = {} :: { ServerSession }
	S.Lean = nil :: { any }?
	-- Keep the position of the id moved by singleRecord until sealing succeeds.
	S.BEditAt = nil :: number?
	-- A transport error leaves the unsent B frames in the list. BFired counts those
	-- already sent.
	S.BFired = 0
	S.ExtraLeft = EXTRA_BYTES
	-- The safety pass visits sessions in drain order and resumes at its saved index.
	S.SafeList, S.SliceAt, S.SafeNext, S.SafeStart = {} :: { ServerSession }, math.huge, 0, 0
	S.EmitUnicast = function(payload: buffer, len: number, refs: { any }, refN: number)
		local frame = Frame.Seal(rt.Crypto, S.EmitTx, S.EmitProfile, true, 0, 0, payload, 0, len)
		table.insert(S.UFrames, frame)
		S.URefs[#S.UFrames] = copyRefs(refs, refN)
	end
	S.EmitBroadcast = function(payload: buffer, len: number, refs: { any }, refN: number)
		local frame = Frame.Seal(rt.Crypto, S.EmitTx, S.EmitProfile, true, S.EmitPrefix, S.EmitEpoch, payload, 0, len)
		table.insert(S.VFrames, frame)
		S.VRefs[#S.VFrames] = copyRefs(refs, refN)
		S.Loading = Budget.ChargeBroadcast(rt, buffer.len(frame) + CALL_BYTES + REF_BYTES * refN, S.EmitNow, true)
	end
end

-- Unsigned broadcasts in Integrity sessions still need the epoch to interpret salted
-- ids. The B and V prefixes follow the session mode.
local function broadcastPrefix(rt: Runtime): number
	return if rt.Profile.Mode == MODE_OFF then 0 else 1
end

-- Allocating blocks over a kilobyte is slow on live servers. Reuse the lane's last
-- large buffer when its length matches. Only a completed send can return a buffer to
-- Transport.Spares.
local function take(rt: Runtime, lane: "R" | "B", len: number): buffer?
	local spares = if len < REUSE_BYTES then nil else rt.Transport.Spares
	if spares == nil then
		return nil
	end
	local frame = spares[lane]
	spares[lane] = nil
	return frame
end

local function recycle(rt: Runtime, lane: "R" | "B", frame: buffer, bytes: number)
	local spares = if bytes < REUSE_BYTES then nil else rt.Transport.Spares
	if spares ~= nil then
		spares[lane] = frame
	end
end

-- A single-record B frame uses an epoch flag and moves the id over lenRefs. Save the
-- overwritten bytes in case sealing raises.
local function singleRecord(b: buffer, start: number, len: number, epoch: number, S: any?): (number, number, number)
	local id = readu8(b, start)
	if id == 0 then
		return start, len, epoch
	end
	local c = start + 1
	if id >= 0x80 then
		c += 1
	end
	local hasRefs = readu8(b, c) % 2 -- low bit of lenRefs in its first byte
	local after = c + 1
	while readu8(b, after - 1) >= 0x80 do
		after += 1
	end
	local skip = after - c + hasRefs
	local at = start + skip
	if S ~= nil then
		S.BEditAt, S.BEditOld = at, readu8(b, at) + (if c == start + 1 then 0 else 256 * readu8(b, at + 1))
	end
	if c == start + 1 then
		writeu8(b, at, id)
	else
		buffer.copy(b, at, b, start, 2)
	end
	return at, len - skip, epoch + SINGLE_RECORD
end

local function lastSmaller(bs: Stream, bigRoom: number): number
	for k = bs.Count, bs.Head, -1 do
		if bs.Ends[k] - Stream.Start(bs, k) <= bigRoom then
			return k
		end
	end
	return 0
end

-- Broadcast pacing ------------------------------------------------------------
-- When all pending records fit, seal directly from B with the same pacing and ref
-- limits as the general path.
local function sealBroadcastWhole(
	rt: Runtime,
	S: any,
	bs: Stream,
	profileB: FrameProfile,
	prefix: number,
	frameMax: number,
	bigRoom: number,
	now: number
): boolean
	if S.BEditAt ~= nil then
		Hold.Unedit(S)
	end
	local start, len, refFrom = Frames.Whole(rt, bs, frameMax, Wire.RefsS2C, false, rt.Config.Server.LowMaxAge, now)
	if start == nil then
		return false
	end
	local head = bs.Head
	local refN = bs.RefCommitted - refFrom
	-- A large record can wait for credit only if no smaller record follows it.
	if bs.Ends[bs.Count] - Stream.Start(bs, bs.Count) > bigRoom and not Budget.MedianEstPositive(rt, now) then
		return false
	end
	local st = rt.GroupKey
	local keys = if st ~= nil then st.Keys else nil
	local epoch = if keys ~= nil then keys.Epoch else sibling("GroupKey").Current(rt).Epoch
	local tx = if keys ~= nil then st.TxB else sibling("GroupKey").Tx(rt, "B")
	if head == bs.Count and prefix == 1 then
		start, len, epoch = singleRecord(bs.Buf, start, len, epoch, S)
	end
	local detail = rt.Studio and rt.Config.Debug.ProfileDetail
	if detail then
		debug.profilebegin("Signet:seal")
	end
	local frame = Frame.Seal(rt.Crypto, tx, profileB, false, prefix, epoch, bs.Buf, start, len, take(rt, "B", len))
	if detail then
		debug.profileend()
	end
	S.BEditAt = nil
	local refs: { any }? = nil
	if refN > 0 then
		refs = table.move(bs.Refs, refFrom + 1, refFrom + refN, 1, table.create(refN))
	end
	local n = #S.BFrames + 1
	S.BFrames[n] = frame
	S.BRefs[n] = refs
	S.BSealed += bs.Count - head + 1
	Stream.Clear(bs)
	S.Loading = Budget.ChargeBroadcast(rt, buffer.len(frame) + CALL_BYTES + REF_BYTES * refN, now)
	return true
end

local function sealBroadcast(rt: Runtime, now: number)
	local S = rt.Sched
	-- Broadcast charges report whether players are loading. A session that starts
	-- loading during the walk invalidates that answer.
	S.Loading = nil
	local profileB = frameProfile(rt)
	local prefix = broadcastPrefix(rt)
	local bs: Stream = S.BStream
	local frameMax, bigRoom = 0, 0
	if bs.Count >= bs.Head then
		local over = overhead(profileB, false, prefix)
		frameMax = Budget.MaxS2CFrame(rt) - over
		bigRoom = Wire.MaxRelFrame - over
	end
	if bs.Count >= bs.Head and not sealBroadcastWhole(rt, S, bs, profileB, prefix, frameMax, bigRoom, now) then
		local pay: Stream = S.Pay
		local GroupKey = sibling("GroupKey")
		local epoch = GroupKey.Current(rt).Epoch
		local tx = GroupKey.Tx(rt, "B")
		-- In debt, allow at most one frame of large records per flush to reach a
		-- smaller record behind them.
		local unheld, debtFrame = lastSmaller(bs, bigRoom), false
		while bs.Head <= bs.Count do
			-- Recheck after each charge so one Heartbeat cannot bypass pacing for the
			-- whole backlog.
			local bigAllowed: boolean? = nil
			newFrame(rt, pay, false)
			while bs.Head <= bs.Count do
				local k = bs.Head
				local start = Stream.Start(bs, k)
				if bs.Prio[k] == PRIO_LOW and bs.HeadOff <= start and Frames.ShedLow(rt, bs, k, now) then
					S.BSealed += 1
					continue
				end
				local room = frameMax - pay.N
				if bs.HeadOff <= start and bs.Ends[k] - start <= frameMax then
					-- Keep records whole when they fit. Raising the frame limit must
					-- not exempt large records from pacing.
					local big = bs.Ends[k] - start > bigRoom
					if big then
						if bigAllowed == nil then
							bigAllowed = Budget.MedianEstPositive(rt, now)
						end
						if not bigAllowed and k > unheld then
							break
						end
					end
					local n, finished = Hold.EmitRecord(rt, pay, bs, k, room, nil, Wire.RefsS2C, frameMax)
					if n == 0 and not finished then
						break
					end
					debtFrame = debtFrame or (n > 0 and big and not bigAllowed)
				else
					-- Pace fragments too. If the final chunk's generic charge exceeds
					-- the remaining budget, start a fresh frame.
					if bigAllowed == nil then
						bigAllowed = Budget.MedianEstPositive(rt, now)
					end
					local gen = Stream.Charge(bs, k)
					if not (gen > 0 and bs.HeadOff <= start and Hold.Unsendable(rt, bs, k)) then
						if
							not (bigAllowed or k <= unheld)
							or (gen > pay.GenericLeft and bs.Ends[k] - math.max(bs.HeadOff, start) <= room)
							or Frag.Split(pay, bs, k, room, true) == 0
						then
							break
						end
						debtFrame = debtFrame or not bigAllowed
						if bs.HeadOff < bs.Ends[k] then
							break
						end
						pay.GenericLeft -= gen
					end
				end
				Stream.Consume(bs, k)
				S.BSealed += 1
			end
			if pay.N == 0 then
				break
			end
			if debtFrame then
				unheld = 0
			end
			local off, n, e = 0, pay.N, epoch
			if pay.Count == 1 and prefix == 1 then
				off, n, e = singleRecord(pay.Buf, 0, n, epoch)
			end
			local detail = rt.Studio and rt.Config.Debug.ProfileDetail
			if detail then
				debug.profilebegin("Signet:seal")
			end
			local frame = Frame.Seal(rt.Crypto, tx, profileB, false, prefix, e, pay.Buf, off, n, take(rt, "B", n))
			if detail then
				debug.profileend()
			end
			local refN = pay.RefCommitted
			table.insert(S.BFrames, frame)
			S.BRefs[#S.BFrames] = copyRefs(pay.Refs, refN)
			S.Loading = Budget.ChargeBroadcast(rt, buffer.len(frame) + CALL_BYTES + REF_BYTES * refN, now)
		end
		Stream.Clear(pay)
		if bs.Count >= bs.Head then
			Stream.Shrink(bs, now)
			S.Hot = true
		end
	end
	-- The V lane gets the lower median of established players' main balances. With no
	-- credit, shed plain records and keep Latest slots pending.
	local vs: Stream = S.VStream
	local scratch = S.Datagram
	if scratch.AnyFresh then
		Datagram.Refresh(rt, S.VLatest, now)
	end
	local meta = scratch.Meta[S.VLatest]
	if (meta ~= nil and Datagram.PendingCount(rt, S.VLatest) > 0) or vs.Count >= vs.Head then
		local allowance = Budget.MedianEstAvailable(rt, now)
		if allowance > 0 then
			local GroupKey = sibling("GroupKey")
			S.EmitTx = GroupKey.Tx(rt, "V")
			S.EmitProfile = profileB
			S.EmitPrefix = prefix
			S.EmitEpoch = GroupKey.Current(rt).Epoch
			S.EmitNow = now
			local over = overhead(profileB, true, prefix)
			local budget = Wire.MaxDatagram - over
			Datagram.Pack(
				rt,
				nil,
				Caps.DatagramsBroadcast,
				budget,
				S.EmitBroadcast,
				nil,
				nil,
				allowance,
				over + CALL_BYTES
			)
			-- A log sink can send and change the lists that Pack walks.
			Budget.Tell(rt)
		else
			Datagram.Discard(rt, nil, Const.Drop.BcastShed, "BcastShed", true)
		end
		if Datagram.PendingCount(rt, S.VLatest) > 0 then
			S.Hot = true
		end
	end
end

local function fireBroadcast(rt: Runtime)
	local S = rt.Sched
	local transport = rt.Transport
	local frames: { buffer } = S.BFrames
	if #frames > 0 then
		local loading: boolean? = S.Loading
		-- After a transport error, the next flush must send the remaining frames
		-- first and in order.
		for i = S.BFired + 1, #frames do
			local frame = frames[i]
			if frame == nil then
				break -- a nested flush sent the rest
			end
			local refs = S.BRefs[i]
			local len = buffer.len(frame)
			if loading == nil and len >= LOADING_FIRECLIENT_MIN then
				loading = false
				for _, session in rt.Sessions do
					local state = session.State
					if state ~= "Est" and state ~= "Quarantined" and state ~= "Closed" then
						loading = true
						break
					end
				end
			end
			-- FireClient can raise after some players receive the frame. Finish by
			-- recipient even if the last loading player has left, or some players
			-- receive it twice.
			local sent = S.Fanout.BPartial
			if len >= LOADING_FIRECLIENT_MIN and (loading or (sent ~= nil and next(sent) ~= nil)) then
				if sent == nil then
					sent = setmetatable({}, { __mode = "k" })
					S.Fanout.BPartial = sent
				end
				for player, session in rt.Sessions do
					if not sent[session] and (session.State == "Est" or session.State == "Quarantined") then
						if refs then
							transport.FireClient("B", player, frame, table.unpack(refs))
						else
							transport.FireClient("B", player, frame)
						end
						sent[session] = true
						countFire(rt, "B", len)
					end
				end
				table.clear(sent)
			else
				if refs then
					transport.FireAllClients("B", frame, table.unpack(refs))
				else
					transport.FireAllClients("B", frame)
				end
				countFire(rt, "B", len)
			end
			S.BFired = i
		end
		local last = frames[#frames]
		table.clear(frames)
		if last then
			recycle(rt, "B", last, buffer.len(last))
		end
		table.clear(S.BRefs)
		S.BFired = 0
	end
	local vframes: { buffer } = S.VFrames
	for i, frame in vframes do
		local refs = S.VRefs[i]
		if refs then
			transport.FireAllClients("V", frame, table.unpack(refs))
		else
			transport.FireAllClients("V", frame)
		end
		countFire(rt, "V", buffer.len(frame))
		vframes[i] = nil
		S.VRefs[i] = nil
	end
end
local function fragInFlight(s: Stream?): boolean
	return s ~= nil and s.Count >= s.Head and s.HeadOff > Stream.Start(s, s.Head)
end

-- Values and fragments --------------------------------------------------------
-- Only one fragmented record can be in flight per reliable lane. Check every queue
-- except the caller's own.
local function laneFragBusy(rt: Runtime, session: ServerSession, own: Stream?): boolean
	local rel, bulk = session.Rel, session.Bulk
	if (rel ~= own and fragInFlight(rel)) or (bulk ~= own and fragInFlight(bulk)) then
		return true
	end
	local ps = rt.PlayerStates[session.Player]
	if ps ~= nil then
		for _, q in ps.Holds do
			if fragInFlight(q.Records) then
				return true
			end
		end
	end
	return false
end

-- Mark this session for the next walk too.
local function again(S: any, session: any)
	if not session._Marked then
		session._Marked = true
		table.insert(S.Active, session)
	end
end

-- Values must precede queued events and Ready. A pending value fragment holds up
-- startup and hold queues because the R lane can carry only one fragment sequence at
-- a time.
local function writeValues(rt: Runtime, session: ServerSession, room: number, whole: number): (number, boolean)
	local S = rt.Sched
	local pay: Stream = S.Pay
	local private = session :: any
	local written = 0
	local frag: Stream? = private._ValueFrag
	if frag ~= nil then
		local n, finished = Hold.EmitRecord(rt, pay, frag, 1, room, nil, Wire.RefsS2C, whole)
		written += n
		if not finished then
			S.Carry = true
			again(S, session)
			return written, true
		end
		private._ValueFrag = nil
		Stream.Clear(frag)
	end
	local player = session.Player
	local n, list = Values.Collect(rt, player)
	if n <= 0 then
		return written, false
	end
	local waiting = false
	local stop = false
	for i = 1, n do
		if stop then
			break
		end
		local ms = list[i]
		local ds = ms.Define
		local slot = session.SlotOf[ds]
		if slot == nil or session.Acks[slot] ~= 0 or session.NotRequired[ds] or ms.GlobalS2C == nil then
			-- The first ACK marks this value for delivery again.
			Values.Sent(rt, ms, player)
			continue
		end
		local enc, lead = Values.Encoded(rt, ms, player)
		if enc == nil then
			Values.Sent(rt, ms, player)
			continue
		end
		local id = Ids.Encode(session.IdsS2C :: any, ms.GlobalS2C)
		local refN = enc.RefN or 0
		local leadN = if lead ~= nil then 1 else 0
		local need = (if id < 0x80 then 1 else 2) + leadN + enc.N + REF_BYTES * refN
		local gen = enc.Gen or 0
		if gen > 0 and gen > Stream.FrameCeiling(rt) then
			Values.Sent(rt, ms, player)
			Stats.Drop(rt, ms, Const.Drop.Invalid, player)
			continue
		end
		if need > whole then
			-- Let other fragments drain before starting this value's fragments.
			stop = true
			S.Carry = true
			again(S, session)
			if laneFragBusy(rt, session, nil) then
				continue
			end
			waiting = true
			local s: Stream = private._ValueStream or Stream.New()
			private._ValueStream = s
			Stream.Clear(s)
			Stream.AppendBody(s, id, enc.Buf, 0, enc.N, enc.Refs, refN, Const.Prio.High, ms, rt.Frame, gen, lead)
			if lead ~= nil then
				Values.Wrote(rt, ms, player, 1 + enc.N, lead)
			end
			Values.Sent(rt, ms, player) -- a later Set queues another update
			local m, finished = Hold.EmitRecord(rt, pay, s, 1, room - written, nil, Wire.RefsS2C, whole)
			written += m
			if finished then
				Stream.Clear(s)
			else
				private._ValueFrag = s
			end
			continue
		end
		if need > room - written or pay.RefCommitted + refN > Wire.RefsS2C or gen > pay.GenericLeft then
			stop = true
			waiting = true
			S.Carry = true
			again(S, session)
			continue
		end
		local before = pay.N
		if refN == 0 and before + need <= pay.Cap and Stream.Busy[1] == 0 then
			-- Later BATCH runs need only the end of the last value. No reader uses
			-- its other metadata.
			local b = pay.Buf
			local at = before + 1
			if id < 0x80 then
				writeu8(b, before, id)
			else
				at = Stream.WriteVar(b, before, id)
			end
			if lead ~= nil then
				writeu8(b, at, lead)
				at += 1
			end
			buffer.copy(b, at, enc.Buf, 0, enc.N)
			pay.N = before + need
			if pay.N > pay.Hwm then
				pay.Hwm = pay.N
			end
			pay.Count += 1
			pay.Ends[pay.Count] = pay.N
		else
			Stream.AppendBody(pay, id, enc.Buf, 0, enc.N, enc.Refs, refN, Const.Prio.High, ms, rt.Frame, gen, lead)
		end
		pay.GenericLeft -= gen
		written += pay.N - before
		if lead ~= nil then
			Values.Wrote(rt, ms, player, 1 + enc.N, lead)
		end
		Values.Sent(rt, ms, player)
	end
	return written, waiting
end

local function roomLeft(room: number, used: number, frameMax: number, pay: Stream): number
	return math.max(0, math.min(room - used, frameMax - pay.N))
end

-- Both Rel and Bulk are empty. Clear the backlog count and shrink only streams due
-- for a check.
local function emptied(session: ServerSession, now: number): ()
	local rel, bulk = session.Rel, session.Bulk
	session.BacklogBytes = 0
	if now - rel.HwmAt >= SHRINK_WINDOW then
		Stream.Shrink(rel, now)
	end
	if bulk ~= nil and now - bulk.HwmAt >= SHRINK_WINDOW then
		Stream.Shrink(bulk, now)
	end
end

-- No value waits for this player. Even an idle session needs budget, backlog and
-- shrink checks.
local function visitIdle(rt: Runtime, session: ServerSession, ps: Shapes.PlayerState?, now: number): boolean
	local ctrl, rel, bulk, dgram = session.Ctrl, session.Rel, session.Bulk, session.Dgram
	local s = session :: any
	if
		ctrl.Count >= ctrl.Head
		or rel.Count >= rel.Head
		or (bulk ~= nil and bulk.Count >= bulk.Head)
		or dgram.Count >= dgram.Head
		or session.RehelloPending ~= nil
		or s._ValueFrag ~= nil
		or (ps ~= nil and next(ps.Holds) ~= nil)
	then
		return false
	end
	local scratch = rt.Sched.Datagram
	local meta = scratch.Meta[session.Latest]
	if meta ~= nil then
		local pending = meta.Pending
		if #pending[1] + #pending[2] + #pending[3] > 0 then
			return false
		end
		local at = meta.FreshAt
		if at ~= math.huge then
			if at <= now then
				return false
			elseif at < scratch.FreshAt then
				scratch.FreshAt = at
			end
		end
	end
	local server = rt.Config.Server
	if
		s._Rate ~= ((if ps then ps.BudgetOverride else nil) or s._Override or server.OutboundBytesPerSecond)
		or s._Burst ~= server.OutboundBurst
	then
		Budget.Refresh(rt, session, now)
	end
	emptied(session, now)
	return true
end

-- Single-frame sends ----------------------------------------------------------
-- Seal directly from Rel only if its bytes make up the entire frame and fit the
-- player's budget.
local function unicastWhole(rt: Runtime, session: ServerSession, now: number): boolean
	local rel, ctrl, bulk, dgram = session.Rel, session.Ctrl, session.Bulk, session.Dgram
	if
		rel.Count < rel.Head
		or ctrl.Count >= ctrl.Head
		or dgram.Count >= dgram.Head
		or (bulk ~= nil and bulk.Count >= bulk.Head)
		or not (session.DrainComplete and session.ReadyFired)
		or session.RehelloPending ~= nil
		or (session :: any)._ValueFrag ~= nil
	then
		return false
	end
	local player = session.Player
	local ps = rt.PlayerStates[player]
	if
		(ps ~= nil and next(ps.Holds) ~= nil)
		or (rt.Sched.Datagram.Meta[session.Latest] ~= nil and Datagram.PendingCount(rt, session.Latest) > 0)
	then
		return false
	end
	local profileR = frameProfile(rt)
	local over = overhead(profileR, false, 0)
	local frameMax = Budget.MaxS2CFrame(rt) - over
	local start: number?, len, refFrom = 0, rel.N, 0
	local lone = rel.Count == 1
		and rel.HeadOff == 0
		and rel.Ends[1] == len
		and len <= frameMax
		and rel.RefCommitted == 0
		and rel.Gen[1] == 0
		and rel.Prio[1] ~= PRIO_LOW
	if not lone then
		start, len, refFrom = Frames.Whole(rt, rel, frameMax, Wire.RefsS2C, true, rt.Config.Server.LowMaxAge, now)
		if start == nil then
			return false
		end
	end
	local cost = len + over + CALL_BYTES + (rel.RefCommitted - refFrom) * REF_BYTES
	local main, reserve = Budget.FrameRoom(rt, session, len, now, cost)
	if main == nil then
		return false
	end
	local detail = rt.Studio and rt.Config.Debug.ProfileDetail
	if detail then
		debug.profilebegin("Signet:seal")
	end
	local tx = session.TxR :: Shapes.TxState
	local last = rel.Count
	local frame = Frame.Seal(rt.Crypto, tx, profileR, false, 0, 0, rel.Buf, start :: number, len, take(rt, "R", len))
	if detail then
		debug.profileend()
	end
	Frames.ConsumeTo(rel, last)
	local refN = rel.HeadRef - refFrom
	if refN > 0 then
		rt.Transport.FireClient("R", player, frame, table.unpack(rel.Refs, refFrom + 1, refFrom + refN))
	else
		rt.Transport.FireClient("R", player, frame)
	end
	if rel.Count < rel.Head then
		Stream.Clear(rel)
	end
	local bytes = buffer.len(frame)
	countFire(rt, "R", bytes)
	recycle(rt, "R", frame, bytes)
	Budget.Spend(rt, session, bytes + CALL_BYTES + REF_BYTES * refN, main, reserve, now)
	if ps ~= nil then
		ps.BytesOut += bytes
	end
	return true
end

-- Track the deltas written by valuesOnly until the entire frame fits.
local leads: { number }, sizes: { number }, lines: { any } = {}, {}, {}

-- A ready player waiting only for values can receive them as one frame. If they do
-- not fit as encoded or would run game code, leave them pending for the general path.
local function valuesOnly(rt: Runtime, session: ServerSession, now: number): boolean
	local rel, ctrl, bulk, dgram = session.Rel, session.Ctrl, session.Bulk, session.Dgram
	local pay: Stream = rt.Sched.Pay
	if
		rel.Count >= rel.Head
		or ctrl.Count >= ctrl.Head
		or dgram.Count >= dgram.Head
		or (bulk ~= nil and bulk.Count >= bulk.Head)
		or not (session.DrainComplete and session.ReadyFired)
		or session.RehelloPending ~= nil
		or (session :: any)._ValueFrag ~= nil
		or Stream.Busy[1] > 0
		or pay.N > 0
		or (rt.Studio and rt.Config.Debug.ProfileDetail)
	then
		return false
	end
	local player = session.Player
	local ps = rt.PlayerStates[player]
	if
		(ps ~= nil and next(ps.Holds) ~= nil)
		or (rt.Sched.Datagram.Meta[session.Latest] ~= nil and Datagram.PendingCount(rt, session.Latest) > 0)
	then
		return false
	end
	local n, list = Values.Collect(rt, player)
	-- Stop at the first record without room. Values.Direct keeps its encoding for
	-- later players.
	local main, reserve = Budget.FrameRoom(rt, session, 0, now, Wire.MaxRelFrame)
	local room = math.max(main :: number, 0) + math.max(reserve, 0)
	local b, limit = pay.Buf, math.min(pay.Cap, VALUES_MAX, math.floor(room))
	local ids: Shapes.SaltTables = session.IdsS2C :: any
	local wireIds = ids.Enc
	local at = 0
	table.clear(leads)
	table.clear(lines)
	local known: any = nil -- last define checked
	for i = 1, n do
		local ms = list[i]
		local ds = ms.Define
		if ds ~= known then
			local slot = session.SlotOf[ds]
			if slot == nil or session.Acks[slot] ~= 0 or session.NotRequired[ds] then
				return false
			end
			known = ds
		end
		local global = ms.GlobalS2C
		if global == nil then
			return false
		end
		local enc, lead, line = Values.Direct(rt, ms, player)
		if enc == false then
			return false
		elseif enc ~= nil then
			local bytes = enc.N
			if enc.RefN ~= nil or enc.Gen ~= nil or at + 3 + bytes > limit then
				return false
			end
			local id = wireIds[global] or Ids.Encode(ids, global)
			if id < 0x80 then
				writeu8(b, at, id)
				at += 1
			else
				at = Stream.WriteVar(b, at, id)
			end
			if lead ~= nil then
				writeu8(b, at, lead)
				at += 1
				leads[i], sizes[i], lines[i] = lead, 1 + bytes, line
			end
			buffer.copy(b, at, enc.Buf, 0, bytes)
			at += bytes
		end
	end
	for i, lead in leads do
		Values.Wrote(rt, list[i], player, sizes[i], lead, lines[i])
		lines[i] = nil
	end
	Values.SentAll(rt, player, list)
	if at == 0 then
		return true
	end
	local tx = session.TxR :: Shapes.TxState
	pay.Hwm = math.max(pay.Hwm, at)
	-- A nonempty Pay makes Flush.Now wait if the transport calls it.
	pay.N = at
	local frame = Frame.Seal(rt.Crypto, tx, frameProfile(rt), false, 0, 0, b, 0, at, take(rt, "R", at))
	rt.Transport.FireClient("R", player, frame)
	pay.N = 0
	local bytes = buffer.len(frame)
	countFire(rt, "R", bytes)
	recycle(rt, "R", frame, bytes)
	Budget.Charge(rt, session, bytes + CALL_BYTES, now)
	if ps ~= nil then
		ps.BytesOut += bytes
	end
	return true
end

local function moreR(session: ServerSession): boolean
	local rel, bulk = session.Rel, session.Bulk
	return rel.Count >= rel.Head or (bulk ~= nil and bulk.Count >= bulk.Head) or (session :: any)._ValueFrag ~= nil
end

local function fireDatagram(rt: Runtime, session: ServerSession, frame: buffer, refs: { any }?, now: number)
	local player = session.Player
	if refs then
		rt.Transport.FireClient("U", player, frame, table.unpack(refs))
	else
		rt.Transport.FireClient("U", player, frame)
	end
	local bytes = buffer.len(frame)
	countFire(rt, "U", bytes)
	Budget.Charge(rt, session, dgramCost(frame, refs), now)
	local ps = rt.PlayerStates[player]
	if ps ~= nil then
		ps.BytesOut += bytes
	end
end

-- Pack and seal U datagrams into UFrames. They spend the balance left after the R
-- frame, including the cost of each engine call.
local function packDatagrams(rt: Runtime, session: ServerSession, profile: FrameProfile, allowance: number)
	local S = rt.Sched
	local txU = session.TxU
	if txU == nil then
		Datagram.Discard(rt, session, Const.Drop.DgramShed, "DgramShed")
		return
	end
	local over = overhead(profile, true, 0)
	S.EmitTx = txU
	S.EmitProfile = profile
	Datagram.Pack(
		rt,
		session,
		if allowance > 0 then Caps.DatagramsPerPlayer else 0,
		Wire.MaxDatagram - over,
		S.EmitUnicast,
		nil,
		nil,
		allowance,
		over + CALL_BYTES
	)
	if Datagram.PendingCount(rt, session.Latest) > 0 then
		again(S, session)
		S.Hot = true
	end
end

-- A nested flush must not find the same frame. Remove each frame from the shared
-- lists before calling the transport.
local function fireDatagrams(rt: Runtime, session: ServerSession, now: number)
	local S = rt.Sched
	local uframes: { buffer }, urefs: { any } = S.UFrames, S.URefs
	local count = #uframes
	if count == 1 then
		local frame, refs = uframes[1], urefs[1]
		uframes[1], urefs[1] = nil, nil
		fireDatagram(rt, session, frame, refs, now)
	elseif count > 1 then
		local frames, refs = table.clone(uframes), table.clone(urefs)
		table.clear(uframes)
		table.clear(urefs)
		for i = 1, count do
			fireDatagram(rt, session, frames[i], refs[i], now)
		end
	end
end

-- Seal directly from the stream when one datagram holds everything and the balance
-- covers even a maximum-size datagram.
local function wholeDatagram(
	rt: Runtime,
	session: ServerSession,
	profile: FrameProfile,
	allowance: number
): (buffer?, { any }?)
	local txU = session.TxU
	if txU == nil or allowance < Wire.MaxDatagram + CALL_BYTES then
		return nil, nil
	end
	local buf, len, refs = Datagram.Whole(rt, session, Wire.MaxDatagram - overhead(profile, true, 0))
	if buf == nil then
		return nil, nil
	end
	return Frame.Seal(rt.Crypto, txU, profile, true, 0, 0, buf, 0, len), refs
end

-- A ready player with only datagrams waiting needs no R frame.
local function datagramsOnly(rt: Runtime, session: ServerSession, now: number): boolean
	local rel, ctrl, bulk, dgram = session.Rel, session.Ctrl, session.Bulk, session.Dgram
	if
		rel.Count >= rel.Head
		or ctrl.Count >= ctrl.Head
		or (bulk ~= nil and bulk.Count >= bulk.Head)
		or not (session.DrainComplete and session.ReadyFired)
		or session.RehelloPending ~= nil
		or (session :: any)._ValueFrag ~= nil
		or (dgram.Count < dgram.Head and Datagram.PendingCount(rt, session.Latest) == 0)
	then
		return false
	end
	local ps = rt.PlayerStates[session.Player]
	if ps ~= nil and next(ps.Holds) ~= nil then
		return false
	end
	local profile = frameProfile(rt)
	local frame, refs = wholeDatagram(rt, session, profile, Budget.Main(rt, session, now))
	if frame ~= nil then
		fireDatagram(rt, session, frame, refs, now)
		return true
	end
	local _, _, held = Budget.Room(rt, session, now)
	packDatagrams(rt, session, profile, held)
	fireDatagrams(rt, session, now)
	return true
end

-- Player queues ---------------------------------------------------------------
-- Extra R frames can carry whole records or continue fragments. Stop before unsigned
-- REKEY or LIVE could overtake the broadcasts they follow.
local function assembleFrame(rt: Runtime, session: ServerSession, now: number, controlOnly: boolean, extra: boolean)
	local S = rt.Sched
	local pay: Stream = S.Pay
	newFrame(rt, pay, true)
	local player = session.Player
	local profileR = frameProfile(rt)
	local frameMax = Budget.MaxS2CFrame(rt) - overhead(profileR, false, 0)
	local ctrl = session.Ctrl
	if ctrl.Count >= ctrl.Head then
		drainControl(ctrl, pay, frameMax, rt, math.huge)
	end
	local rehello = session.RehelloPending
	if rehello ~= nil then
		session.RehelloPending = nil
		if controlOnly then
			sibling("Records").WriteRehello(pay, rehello)
		end
	end
	local frameBound = false
	if not controlOnly then
		-- Fragment records too large for the available main balance plus a full
		-- reserve. Otherwise broadcast debt could stall the queue.
		local room, whole, held = Budget.Room(rt, session, now)
		frameBound = room < held
		local used = 0
		if not session.DrainComplete then
			Hold.BeginDrain(rt, session)
		end
		local wrote, waiting = writeValues(rt, session, roomLeft(room, used, frameMax, pay), whole)
		used += wrote
		-- Only one FRAG sequence can use a lane at a time. Extra frames can continue
		-- one.
		local noStart = extra or (session :: any)._ValueFrag ~= nil
		S.NoFragStart = noStart
		if session.DrainComplete then
			local ps = rt.PlayerStates[session.Player]
			local rel = session.Rel
			if not waiting and ps ~= nil and not ps.ExpectRehello and next(ps.Holds) ~= nil then
				-- Keep holds across rekey. When an ACK arrives late, install the
				-- define's values before delivering its held events.
				S.NoFragStart = noStart or fragInFlight(rel) or fragInFlight(session.Bulk)
				used += Hold.DrainHolds(rt, session, roomLeft(room, used, frameMax, pay), whole)
			end
			if rel.Count >= rel.Head then
				S.NoFragStart = noStart or laneFragBusy(rt, session, rel)
				local left = roomLeft(room, used, frameMax, pay)
				drainReliable(rt, rel, left, whole, Wire.RefsS2C, now, session, 0, nil)
			end
		elseif not waiting then
			Hold.ServerDrain(rt, session, roomLeft(room, used, frameMax, pay), whole)
		end
		local profile = profileR
		local dgram = session.Dgram
		if not extra and (dgram.Count >= dgram.Head or Datagram.PendingCount(rt, session.Latest) > 0) then
			local relCost = if pay.N > 0
				then pay.N + REF_BYTES * pay.RefCommitted + overhead(profile, false, 0) + CALL_BYTES
				else 0
			local frame, refs = wholeDatagram(rt, session, profile, held - relCost)
			if frame ~= nil then
				local n = #S.UFrames + 1
				S.UFrames[n], S.URefs[n] = frame, refs
			else
				packDatagrams(rt, session, profile, held - relCost)
			end
		end
		-- Bulk can spend only spare main tokens.
		if session.DrainComplete and session.Bulk ~= nil and session.Bulk.Count >= session.Bulk.Head then
			local over = overhead(profile, false, 0)
			local mainSpare = Budget.Spare(rt, session, now)
			local spare = mainSpare - (pay.N + REF_BYTES * pay.RefCommitted + over + CALL_BYTES)
			for i, frame in S.UFrames do
				spare -= dgramCost(frame, S.URefs[i])
			end
			local bulkRoom = math.min(spare, frameMax - pay.N)
			if bulkRoom > 0 then
				-- Once the bucket is full, waiting cannot buy more room.
				local bulkWhole = if mainSpare >= math.floor(session.Bucket.Cap)
					then bulkRoom
					else math.max(Wire.MaxRelFrame - over, math.min(frameMax, mainSpare))
				local canon = (session :: any)._BulkCanon or 0
				S.NoFragStart = noStart or laneFragBusy(rt, session, session.Bulk)
				drainReliable(rt, session.Bulk, bulkRoom, bulkWhole, Wire.RefsS2C, now, session, canon, nil)
				if session.Bulk.Count == 0 or session.Bulk.Head > canon then
					(session :: any)._BulkCanon = 0
				end
			end
		end
	end
	local refN = pay.RefCommitted
	local fired = pay.N > 0
	-- Decide whether to send another frame before the transport call so callback
	-- sends alone cannot trigger one.
	local more = fired and frameBound and moreR(session)
	if fired then
		local detail = rt.Studio and rt.Config.Debug.ProfileDetail
		if detail then
			debug.profilebegin("Signet:seal")
		end
		local tx = session.TxR :: Shapes.TxState
		local frame = Frame.Seal(rt.Crypto, tx, profileR, false, 0, 0, pay.Buf, 0, pay.N, take(rt, "R", pay.N))
		if detail then
			debug.profileend()
		end
		if refN > 0 then
			rt.Transport.FireClient("R", player, frame, table.unpack(pay.Refs, 1, refN))
		else
			rt.Transport.FireClient("R", player, frame)
		end
		local bytes = buffer.len(frame)
		countFire(rt, "R", bytes)
		recycle(rt, "R", frame, bytes)
		if extra then
			S.ExtraLeft -= bytes
		end
		Budget.Charge(rt, session, bytes + CALL_BYTES + REF_BYTES * refN, now)
		local ps = rt.PlayerStates[player]
		if ps ~= nil then
			ps.BytesOut += bytes
		end
	end
	Stream.Clear(pay)
	if S.UFrames[1] ~= nil then
		fireDatagrams(rt, session, now)
	end
	return more and S.ExtraLeft > 0 and S.AfterB[#S.AfterB] ~= session
end

local function flushPlayer(
	rt: Runtime,
	session: ServerSession,
	now: number,
	controlOnly: boolean,
	valueWaits: boolean?
): boolean
	local S = rt.Sched
	if not controlOnly and S.Datagram.AnyFresh then
		Datagram.Refresh(rt, session.Latest, now)
	end
	if
		controlOnly
		or not (
			if valueWaits
				then valuesOnly(rt, session, now)
				else unicastWhole(rt, session, now) or datagramsOnly(rt, session, now)
		)
	then
		-- Stop extra reliable frames at the player's frame limit or once the shared
		-- byte allowance is spent.
		if assembleFrame(rt, session, now, controlOnly, false) and session.DrainComplete and session.ReadyFired then
			for _ = 2, FRAMES_PER_FLUSH do
				if not assembleFrame(rt, session, now, false, true) then
					break
				end
			end
		end
	end
	local player = session.Player
	S.NoFragStart = false
	if not session.ReadyFired and session.DrainComplete then
		-- Ready handlers and waiters can call Net.Flush and reuse Pay. Send the
		-- drained frame before running them.
		sibling("Server").OnDrained(rt, session)
	end
	local ctrl, rel, bulk = session.Ctrl, session.Rel, session.Bulk
	if not controlOnly then
		if rel.N == 0 and (bulk == nil or bulk.N == 0) then
			emptied(session, now)
		else
			Budget.CheckBacklog(rt, session, now)
			Stream.Shrink(rel, now)
			if bulk ~= nil then
				Stream.Shrink(bulk, now, ((session :: any)._BulkCanon or 0) > 0)
			end
		end
	end
	if ctrl.Count >= ctrl.Head or rel.Count >= rel.Head or (bulk ~= nil and bulk.Count >= bulk.Head) then
		S.Carry = true
		again(S, session)
	else
		local ps = rt.PlayerStates[player]
		if ps ~= nil and next(ps.Holds) ~= nil then
			for _, q in ps.Holds do
				if (q :: any)._Draining then
					S.Carry = true
					again(S, session)
					break
				end
			end
		end
	end
	return true
end

-- Send a player's waiting records without a Heartbeat walk. Leave control records
-- such as PHASE and Busy for the walk.
local function sendBack(rt: Runtime, session: ServerSession, now: number): boolean
	local waits = (rt :: any).Values.PendingN > 0 and Values.DirtyFor(rt, session.Player)
	if not waits and (unicastWhole(rt, session, now) or datagramsOnly(rt, session, now)) then
		return true
	end
	local ctrl = session.Ctrl
	return ctrl.Count < ctrl.Head and flushPlayer(rt, session, now, false, waits)
end

--- Sends replies to the player whose listeners just finished, at most once per
--- Heartbeat. The next Heartbeat can then rest. If that player needs another frame
--- more than about once a second, group sends at Heartbeat for GATHER_SPAN seconds.
--- Loading or rekeying sessions already have a mark or a dirty flush.
function FlushServer.Answer(rt: Runtime, ps: any, session: ServerSession, now: number): ()
	local S, beat = rt.Sched, rt.Heartbeats
	if
		not (session :: any)._Marked
		and not S.Dirty
		and ps[ANSWERED] ~= beat
		and ps[TWICE] <= now + TWICE_BURST
		and busy[1] == 0
		and session.State == "Est"
	then
		local A, sent = S.Air, ps.BytesOut
		ps[ANSWERED], A[ANSWERAT] = beat, beat
		S.ExtraLeft = 0 -- Heartbeat sends the rest
		local ok, result = xpcall(sendBack, traceback, rt, session, now)
		if ps.BytesOut == sent then
			ps[ANSWERED] = false
		end
		if not ok then
			Hold.FlushFailed(rt, session, result)
		-- The next walk visits sessions that flushPlayer marks as unfinished.
		elseif result and not (session :: any)._Marked then
			-- An idle Heartbeat still needs the next Refresh deadline. Values set for
			-- other players during this flush can also need a wake.
			A[CALMAT] = math.min(A[CALMAT], S.Datagram.FreshAt)
			if (rt :: any).Values.PendingN > 0 then
				Wake.Stir(rt)
				Wake.Rise(rt)
			end
			return
		end
	end
	again(S, session)
	Wake.MarkHot(rt)
end

local function twice(ps: any, now: number)
	local owed = math.max(ps[TWICE], now) + 1
	ps[TWICE] = if owed > now + TWICE_BURST then now + TWICE_BURST + GATHER_SPAN else owed
end

-- Unsigned broadcasts have no sequence threshold. Send their REKEY and LIVE controls
-- after this Heartbeat's B frames.
local function sendBoundaries(rt: Runtime, now: number)
	local after: { ServerSession } = rt.Sched.AfterB
	local sessions = rt.Sessions
	while after[1] ~= nil do
		local session = table.remove(after) :: ServerSession
		local state = session.State
		if sessions[session.Player] == session and (state == "Est" or state == "Quarantined") then
			local ok, err = xpcall(flushPlayer, traceback, rt, session, now, true)
			if not ok then
				Hold.FlushFailed(rt, session, err)
			end
		end
	end
end

-- Spread large safety passes over Heartbeats so each steady session still gets a
-- visit every SAFETY_FRAMES frames.
local function safetySlice(rt: Runtime, S: any, now: number)
	local list: { ServerSession } = S.SafeList
	local i = if S.SafeNext > 0 then S.SafeNext else 1
	S.SafeStart = if i == 1 then rt.Frame else S.SafeStart
	local last = math.min(#list, i + SAFETY_FRAMES - 1)
	local sessions, playerStates = rt.Sessions, rt.PlayerStates
	for k = i, last do
		local session: any = list[k]
		local player, state = session.Player, session.State
		if sessions[player] ~= session or session.TxR == nil or session._Marked then
			continue
		elseif not ((state == "Est" or state == "Quarantined") and session.DrainComplete) then
			S.Dirty = true
		elseif Values.DirtyFor(rt, player) or not visitIdle(rt, session, playerStates[player], now) then
			again(S, session)
			S.Hot = true
		end
	end
	S.SafeNext = if last < #list then last + 1 else 0
	S.SliceAt = if last < #list then S.SliceAt else S.SafeStart + SAFETY_FRAMES
end

-- Session walks ---------------------------------------------------------------
-- Visit marked sessions and mark them again while loading or work remains. Dirty
-- state, safety checks and Refresh can require a full walk. A nested flush visits
-- everyone without consuming the outer marks. The beat argument identifies the
-- Heartbeat whose sends this flush collects.
local function sendSteps(rt: Runtime, now: number, beat: number?)
	local S = rt.Sched
	local A = S.Air
	if A[LONE] then
		Stream.ShutB(S)
	end
	if A[ANSWER] then
		-- A listener requested the flush. Include its replies so far.
		again(S, A[SERVING])
		A[ANSWER] = false
	end
	local answers = beat ~= nil and A[ANSWERAT] == beat
	local nested = S.Walking
	local dg = S.Datagram
	local sweep = now >= dg.FreshAt
	if sweep then
		dg.FreshAt = math.huge
	end
	local all = nested or S.Dirty or rt.Frame >= S.SafetyAt or sweep
	local marked: { any } = S.Active
	if not nested then
		-- Signal handlers can send during this walk. Give their marks to the next
		-- walk.
		S.Active, S.Spare = S.Spare, marked
		S.Hot = false
		S.ExtraLeft = EXTRA_BYTES -- nested walks share this allowance
		if all then
			for _, session in marked do
				session._Marked = false
			end
			table.clear(marked)
		end
	end
	S.Walking = true
	S.Dirty = false
	S.Carry = false
	if all then
		-- Align the next safety pass with the timer sweep so an idle server wakes
		-- only once.
		S.SafetyAt = if S.RecheckAt > rt.Frame then S.RecheckAt else rt.Frame + SAFETY_FRAMES
		S.SafeNext = 0
	end
	if S.AfterB[1] ~= nil then
		-- This flush is nested, or the last one failed. Send the pending broadcasts
		-- before REKEY or a client could receive a copied broadcast twice.
		fireBroadcast(rt)
		sendBoundaries(rt, now)
	end
	local bs: Stream, vs: Stream = S.BStream, S.VStream
	if bs.Count >= bs.Head or vs.Count >= vs.Head or dg.AnyFresh or dg.Meta[S.VLatest] ~= nil then
		sealBroadcast(rt, now)
	else
		S.Loading = nil
	end
	local sessions = rt.Sessions
	local playerStates = rt.PlayerStates
	local values: any = (rt :: any).Values
	local steady = true
	for _, value in if all then sessions :: { [any]: any } else marked do
		local session: ServerSession = value
		if not all then
			value._Marked = false
			if sessions[session.Player] ~= session then
				continue
			end
		end
		if session.TxR == nil then
			continue
		end
		local state = session.State
		local controlOnly = false
		local valueWaits = values.PendingN > 0 and Values.DirtyFor(rt, session.Player)
		if state == "Est" or state == "Quarantined" then
			-- Quarantined sessions still receive. After REHELLO, send only controls
			-- until the next Hello so startup and hold queues survive the key change.
			if not session.DrainComplete then
				steady = false
				again(S, session)
				local ps = playerStates[session.Player]
				controlOnly = ps ~= nil and ps.ExpectRehello
			elseif all and not valueWaits and visitIdle(rt, session, playerStates[session.Player], now) then
				continue
			end
		elseif session.RehelloPending ~= nil then
			-- A control-only frame carries REHELLO during Await after a lost CONFIRM
			-- or during Keyx after Unquarantine.
			steady = false
			again(S, session)
			controlOnly = true
		else
			-- A keyed session waits for CONFIRM, which marks the runtime dirty.
			steady = false
			again(S, session)
			continue
		end
		local ps: any = if answers then playerStates[session.Player] else nil
		local before = if ps ~= nil and ps[ANSWERED] == beat then ps.BytesOut else nil
		local ok, err = xpcall(flushPlayer, traceback, rt, session, now, controlOnly, valueWaits)
		if before ~= nil and ps.BytesOut ~= before then
			twice(ps, now)
		end
		if not ok then
			Hold.FlushFailed(rt, session, err)
		end
	end
	if not all then
		table.clear(marked)
	end
	-- Every known loading session is marked, so a partial walk can also establish
	-- whether all sessions are steady.
	S.Steady = steady
	if all then
		local sliced = steady and S.ActivePlayers > SAFETY_FRAMES
		S.SliceAt = if sliced then rt.Frame + SAFETY_FRAMES - (S.ActivePlayers - 1) // SAFETY_FRAMES else math.huge
		S.SafetyAt = if sliced then math.huge else S.SafetyAt
	end
	if #S.BFrames > 0 or next(S.VFrames) ~= nil then
		fireBroadcast(rt)
	end
	if S.AfterB[1] ~= nil then
		sendBoundaries(rt, now)
	end
	S.Walking = nested
end
-- Broadcasts without a session walk -------------------------------------------
-- Cache the seal inputs for whole B frames without refs or V traffic.
local L_PROFILE, L_CONFIG, L_KEYS, L_TX, L_EPOCH, L_FRAME, L_PREFIX, L_MAX, L_BIG, L_LANE, L_DETAIL, L_PLAIN =
	1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12
local function leanBroadcast(rt: Runtime, S: any, now: number): boolean
	local st = rt.GroupKey
	local keys = if st ~= nil then st.Keys else nil
	local bs: Stream = S.BStream
	local head, count = bs.Head, bs.Count
	if keys == nil or count < head or S.BEditAt ~= nil then
		-- The general path in sealBroadcast creates the first epoch and restores an
		-- id if sealing raised.
		return false
	end
	local L: any = S.Lean
	if L == nil or L[L_KEYS] ~= keys or L[L_PROFILE] ~= rt.Profile or L[L_CONFIG] ~= rt.Config then
		local config = rt.Config
		local profileB = frameProfile(rt)
		local prefix = broadcastPrefix(rt)
		local over = overhead(profileB, false, prefix)
		L = table.create(L_PLAIN) :: { any }
		L[L_PROFILE], L[L_CONFIG], L[L_KEYS] = rt.Profile, config, keys
		L[L_TX], L[L_EPOCH] = st.TxB, keys.Epoch
		L[L_FRAME], L[L_PREFIX] = profileB, prefix
		L[L_MAX], L[L_BIG] = Budget.MaxS2CFrame(rt) - over, Wire.MaxRelFrame - over
		L[L_LANE], L[L_DETAIL] = rt.Stats.Lanes.B, rt.Studio and config.Debug.ProfileDetail
		L[L_PLAIN] = profileB.Mode == MODE_OFF
		S.Lean = L
	end
	local vs: Stream = S.VStream
	local frames: { buffer } = S.BFrames
	local vFrames = false
	for _ in S.VFrames do
		vFrames = true
		break
	end
	if
		L[L_DETAIL]
		or vs.Count >= vs.Head
		or (S.Datagram.Meta[S.VLatest] ~= nil and Datagram.PendingCount(rt, S.VLatest) > 0)
		or frames[1] ~= nil
		or vFrames
	then
		return false
	end
	-- A lone non-Low record without refs or custom data needs only the size check
	-- below. L_BIG never exceeds L_MAX. Frames.Whole checks other cases.
	local start: number?, len = 0, bs.N
	local lone = count == 1
		and bs.HeadOff == 0
		and bs.Ends[1] == len
		and bs.RefN == 0
		and bs.Gen[1] == 0
		and bs.Prio[1] ~= PRIO_LOW
	if not lone then
		start, len = Frames.Whole(rt, bs, L[L_MAX], 0, false, rt.Config.Server.LowMaxAge, now)
		if start == nil then
			return false
		end
	end
	local bigRoom: number = L[L_BIG]
	if len > bigRoom then
		for k = head, count do
			if bs.Ends[k] - Stream.Start(bs, k) > bigRoom then
				return false
			end
		end
	end
	local epoch: number, prefix: number = L[L_EPOCH], L[L_PREFIX]
	if head == count and prefix == 1 then
		start, len, epoch = singleRecord(bs.Buf, start :: number, len, epoch, S)
	end
	local frame: buffer
	local spare = take(rt, "B", len)
	if L[L_PLAIN] then
		-- An unsigned frame contains only the prefix and records, as in
		-- Wire/Plain.Seal.
		local size = prefix + len
		frame = if spare ~= nil and buffer.len(spare) == size then spare else buffer.create(size)
		if prefix == 1 then
			writeu8(frame, 0, epoch)
		end
		buffer.copy(frame, prefix, bs.Buf, start :: number, len)
	else
		frame = Frame.Seal(rt.Crypto, L[L_TX], L[L_FRAME], false, prefix, epoch, bs.Buf, start :: number, len, spare)
	end
	S.BEditAt = nil
	S.BSealed += count - head + 1
	if lone then
		-- A lone broadcast may be followed by another. After several, trying the same
		-- shortcut would likely require rebuilding an ordinary record and warming
		-- both code paths.
		local A = S.Air
		if A[SEALED] ~= (rt :: any)._FastEpoch then
			-- A profile, configuration or key change starts a new epoch.
			A[SEALED] = (rt :: any)._FastEpoch
			A[PREFIX], A[PLAIN], A[TX], A[PROFILE], A[LANE] = L[L_PREFIX], L[L_PLAIN], L[L_TX], L[L_FRAME], L[L_LANE]
			A[EPOCH] = L[L_EPOCH] + SINGLE_RECORD
			A[BIG] = L[L_BIG] - 4 -- reserve four bytes for the record length
		end
		sibling("Fanout").Arm(rt, bs.Member[1])
		A[OPEN] = true
	end
	if lone and busy[1] == 0 then
		-- A lone record changes only these fields, so the rest of Stream.Clear can be
		-- skipped.
		bs.Member[1] = nil
		bs.N, bs.Count, bs.Heap = 0, 0, 0
	else
		Stream.Clear(bs)
	end
	local bytes = buffer.len(frame)
	-- A log handler can flush during the charge and a failed send needs a retry. List
	-- the frame before charging it.
	frames[1] = frame
	local loading = Budget.ChargeBroadcast(rt, bytes + CALL_BYTES, now)
	S.Loading = loading
	if frames[1] ~= frame or S.BFired ~= 0 then
		return true
	end
	if loading and bytes >= LOADING_FIRECLIENT_MIN then
		fireBroadcast(rt)
		return true
	end
	rt.Transport.FireAllClients("B", frame)
	local lane = L[L_LANE]
	lane.FramesOut += 1
	lane.BytesOut += bytes
	frames[1] = nil
	recycle(rt, "B", frame, bytes)
	return true
end

--- Sends the bytes left by Stream.Lone on an otherwise idle Heartbeat. Charges and
--- sends the frame as leanBroadcast does. Returns false without consuming the record
--- when Beat must take over.
function FlushServer.Lone(rt: Runtime, S: any, A: { any }, now: number): boolean
	local at: number = A[AT]
	local len: number = A[STOP] - at
	local frames: { buffer } = S.BFrames
	if
		rt.Frame >= A[CALMFRAME]
		or now >= A[CALMAT]
		or not A[ALONE]
		or S.Hot
		or S.Dirty
		or A[SEALED] ~= (rt :: any)._FastEpoch
		or len > A[BIG]
		or frames[1] ~= nil
	then
		return false
	end
	A[LASTBEAT] = now
	S.Walking = true
	local prefix: number = A[PREFIX]
	local frame: buffer
	local spare = if len < REUSE_BYTES then nil else take(rt, "B", len)
	if A[PLAIN] then
		local size = prefix + len
		frame = if spare ~= nil and buffer.len(spare) == size then spare else buffer.create(size)
		if prefix == 1 then
			writeu8(frame, 0, A[EPOCH])
		end
		buffer.copy(frame, prefix, A[BUF], at, len)
	else
		frame = Frame.Seal(rt.Crypto, A[TX], A[PROFILE], false, prefix, A[EPOCH], A[BUF], at, len, spare)
	end
	A[LONE], A[BUF] = false, false
	A[OPEN] = true
	frames[1] = frame
	local bytes = buffer.len(frame)
	local loading = Budget.ChargeBroadcast(rt, bytes + CALL_BYTES, now)
	-- A log handler may already have flushed the frame.
	if frames[1] == frame and S.BFired == 0 then
		if loading and bytes >= LOADING_FIRECLIENT_MIN then
			S.Loading = loading
			fireBroadcast(rt)
		else
			rt.Transport.FireAllClients("B", frame)
			local lane = A[LANE]
			lane.FramesOut += 1
			lane.BytesOut += bytes
			frames[1] = nil
			if bytes >= REUSE_BYTES then
				recycle(rt, "B", frame, bytes)
			end
		end
	end
	S.Walking = false
	return true
end

-- Skip the session walk when only broadcasts are due.
local function broadcastSteps(rt: Runtime, S: any, now: number)
	S.Hot = false
	S.Walking = true
	if not leanBroadcast(rt, S, now) then
		sealBroadcast(rt, now)
		fireBroadcast(rt)
	end
	S.Walking = false
end

-- A manual request still needs MaybeRotate to check the minimum interval.
local function rotationAt(rt: Runtime): number
	local st = rt.GroupKey
	if st ~= nil and st.RotateDue then
		return -math.huge
	end
	return if st ~= nil and st.Keys ~= nil then st.RotatedAt + rt.Config.Server.RotateEvery else math.huge
end

-- Timers and idle Heartbeats --------------------------------------------------
-- Read deadlines from their owners so a missing Wake.At cannot hide work. Return true
-- when the regular sweeps would only register again. Rotation registers after the
-- flush.
local function settled(rt: Runtime, S: any, now: number): boolean
	local rpc: any, hello: any, owner: any, gate: any = rt.Rpc, rt.ServerHandshake, rt.Lifecycle, rt.Gate
	if rpc == nil or hello == nil or owner == nil or gate == nil then
		return false
	end
	local hold = S.Hold
	local at = math.min(rpc.Earliest, hello.TimersAt)
	if
		now < at
		and owner.Owner ~= "Waiting"
		and next(rpc.Idem) == nil
		and next(rpc.Silence) == nil
		and next(hold.Watch) == nil
		and hello.Jobs[1] == nil
		and next(gate.BacklogActive) == nil
		and next(gate.FoldPending) == nil
		and gate.Shield.HelloSince == nil
		and rt.ReasmOpen == nil
	then
		if rt.Profile.Mode ~= MODE_OFF and (hello.Public == nil or now >= rotationAt(rt)) then
			return false
		end
		S.WakeAt = at
		S.RecheckAt = rt.Frame + Wake.Recheck
		if now >= rpc.IdemAt then
			rpc.IdemAt = now + 1
		end
		if owner.Owner == "Owned" then
			if now >= owner.NextRefresh then
				-- Stamp listeners can register earlier deadlines.
				sibling("Lifecycle").RefreshOwner(rt, now)
			else
				S.WakeAt = math.min(at, owner.NextRefresh)
			end
		end
		if now >= hold.ExpireAt then
			hold.ExpireAt = now + 1
		end
		return true
	end
	return false
end

-- Run timers when one is due. Unless the server stays quiet, drain the backlog and
-- close the shield's window.
local function serverBeat(rt: Runtime, dt: number, now: number): boolean
	local S = rt.Sched
	local A = S.Air
	if A[LONE] then
		Stream.ShutB(S)
	end
	local calmFrame = A[CALMFRAME]
	A[CALMFRAME] = 0
	-- Broadcasts alone need no timer checks. CalmFrame already bounds both safety
	-- passes. A new value or manual flush changes CalmAt, and Refresh can bring it
	-- forward.
	if
		rt.Frame < calmFrame
		and now < A[CALMAT]
		and S.Hot
		and not (S.Dirty or S.Walking or S.Carry)
		and S.Steady
		and S.Active[1] == nil
		and now < S.Datagram.FreshAt
	then
		A[LASTBEAT] = now
		broadcastSteps(rt, S, now)
		-- Only a manual flush during a send can leave work here. That flush changes
		-- CalmAt.
		A[CALMFRAME] = calmFrame
		A[CALMAT] = math.min(A[CALMAT], S.Datagram.FreshAt)
		return true
	end
	-- The last quiet Beat left no frame queued and the shield calm. Wake.Stir ends
	-- that interval.
	local quiet = now < A[CALMAT]
	A[CALMAT] = math.huge
	local due = now >= S.WakeAt or rt.Frame >= S.RecheckAt
	local timers = due and not settled(rt, S, now) and Wake.Due(rt, now)
	if due then
		sibling("Dispatch").Resume(rt)
	end
	if timers then
		sibling("Records").ExpireReassembly(rt, now)
		sibling("Rpc").Sweep(rt, now)
		sibling("Server").Timers(rt, now)
		Hold.Expire(rt, now)
	end
	if quiet and not due then
		A[LASTBEAT] = now
	else
		quiet = sibling("Backlog").DrainAll(rt, now)
	end
	if timers then
		-- Draining the backlog also credits buckets after server stalls.
		sibling("Violations").Pump(rt, now)
		sibling("Server").RunJobs(rt, Caps.HandshakeCpuPerHeartbeat)
	end
	if rt.Frame >= S.SliceAt then
		safetySlice(rt, S, now)
	end
	if A[LONE] then
		-- A timer or backlog handler may have broadcast during this Beat.
		Stream.ShutB(S)
	end
	local values, dg = (rt :: any).Values, S.Datagram
	local valuesDirty = values.PendingN > 0
	local hot = S.Hot
	local worked = S.Dirty or hot or S.Carry or valuesDirty or rt.Frame >= S.SafetyAt or now >= dg.FreshAt
	if
		hot
		and not (timers or S.Dirty or S.Carry or valuesDirty or S.Walking)
		and S.Steady
		and rt.Frame < S.SafetyAt
		and now < dg.FreshAt
		and S.Active[1] == nil
	then
		broadcastSteps(rt, S, now)
	elseif worked then
		sendSteps(rt, now, if dt == Wake.RISE then rt.Heartbeats else rt.Heartbeats - 1)
	end
	if due and now >= dg.KeysAt then
		sibling("OldKeys").Look(rt, now)
	end
	-- Queued B and V records and fragments still use the current epoch's ids. Wait
	-- for both streams to empty. Also skip a flush that may have logged a broadcast
	-- warning because a sink could have queued VLatest. Mode Off keeps its epoch.
	if due and rt.Profile.Mode ~= MODE_OFF then
		-- A log sink can change RotateEvery.
		local at = if timers then -math.huge else rotationAt(rt)
		if now < at then
			S.WakeAt = math.min(S.WakeAt, at)
		else
			local bs: Stream, vs: Stream = if A[LONE] then Stream.ShutB(S) else S.BStream, S.VStream
			local sent = bs.Count < bs.Head and vs.Count < vs.Head and S.Budget.WindowStart ~= now
			if sibling("GroupKey").MaybeRotate(rt, now, sent) then
				Datagram.Clear(rt, S.VLatest)
				S.Dirty = true
			end
		end
	end
	-- Wake.Stir can shorten the interval in which Heartbeats may skip Beat.
	local calm = quiet and not S.Carry and values.PendingN == 0
	A[CALMFRAME] = if calm then math.min(S.RecheckAt, S.SafetyAt, S.SliceAt) else 0
	A[CALMAT] = if calm then math.min(A[CALMAT], S.WakeAt, dg.FreshAt) else -math.huge
	A[ALONE] = S.Steady and S.Active[1] == nil
	return worked
end

FlushServer.Beat = serverBeat
FlushServer.SendSteps = sendSteps

return FlushServer
