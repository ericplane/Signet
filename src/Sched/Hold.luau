--!optimize 2
--!strict
-- Reliable records wait for the session and define to be ready. Server queues keep
-- canonical ids and client startup and hold queues omit ids. REKEY and LIVE wait for
-- copied broadcasts to seal.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Log = require(script.Parent.Parent.Features.Log)
local Stats = require(script.Parent.Parent.Features.Stats)
local Values = require(script.Parent.Parent.Features.Values)
local Ids = require(script.Parent.Parent.Wire.Ids)
local Frag = require(script.Parent.Parent.Wire.Frag)
local Registry = require(script.Parent.Parent.Schema.Registry)
local PlayerState = require(script.Parent.Parent.Session.PlayerState)
local Stream = require(script.Parent.Stream)
local Tab = require(script.Parent.Tab)
local Wake = require(script.Parent.Wake)

type Runtime = Shapes.Runtime
type Stream = Shapes.Stream
type ServerSession = Shapes.ServerSession
type MemberState = Shapes.MemberState

local Caps = Defaults.Caps
local Drop = Const.Drop
local NOT_GRANTED = Drop.NotGranted
local FRAG_HEADER = Const.Wire.FragReserveR
local FRAG_MIN = Const.Wire.FragMinChunk
local FIRST = Const.FragFlags.First
local LAST = Const.FragFlags.Last
local EXPIRE_EVERY = 1
local CALMFRAME, NOTEEND = 16, 142 -- Tab.Slots

local RecordsModule: any, GroupKeyModule: any, RpcModule: any = nil, nil, nil
@native
local function records(): any
	if RecordsModule == nil then
		RecordsModule = (require :: any)(script.Parent.Parent.Wire.Records)
	end
	return RecordsModule
end
@native
local function groupKey(): any
	if GroupKeyModule == nil then
		GroupKeyModule = (require :: any)(script.Parent.Parent.Session.GroupKey)
	end
	return GroupKeyModule
end
@native
local function rpc(): any
	if RpcModule == nil then
		RpcModule = (require :: any)(script.Parent.Parent.Rpc.Rpc)
	end
	return RpcModule
end

local STAGES = 13 -- Stream.Air

local Hold = {}

type HoldState = {
	ExpireAt: number,
	HeldUntil: number, -- expiry of the oldest held client record
	ClientHeldAt: { [Shapes.DefineState]: number },
	Watch: { [Shapes.PlayerRef]: boolean }?,
}

function Hold.Init(rt: Runtime): ()
	if rt.Sched == nil then
		rt.Sched = {}
	end
	local state: HoldState = { ExpireAt = 0, HeldUntil = math.huge, ClientHeldAt = {} }
	if rt.Realm == "Server" then
		state.Watch = {}
	end
	rt.Sched.Hold = state
	rt.Sched.StageCache = {} :: { [Shapes.DefineState]: { ServerSession } }
end

--- Registers a player for expiry checks while held records or manifest
--- acknowledgements remain outstanding.
function Hold.Watch(rt: Runtime, player: Shapes.PlayerRef): ()
	local state: any = rt.Sched.Hold
	state.Watch[player] = true
	Wake.At(rt, state.ExpireAt)
end

--- Clears the candidate cache when a session can start needing copies. Removed
--- candidates need no invalidation because each send checks again.
function Hold.CopiesChanged(rt: Runtime): ()
	local S = rt.Sched
	local cache = if S ~= nil then S.StageCache else nil
	if cache ~= nil then
		table.clear(cache)
		if S.Air ~= nil then
			S.Air[STAGES] += 1
		end
	end
end
@native
local function recordLength(s: Stream, k: number): number
	return s.Ends[k] - Stream.Start(s, k)
end

@native
local function slotStatus(session: ServerSession, ds: Shapes.DefineState): number?
	local slot = session.SlotOf[ds]
	if slot == nil then
		return nil
	end
	return session.Acks[slot]
end

@native
local function isCall(ms: MemberState): boolean
	local kind = ms.Record.Kind
	return kind == "Call" or kind == "CallClient"
end

-- Once the request leaves the queue, only the transport deadline applies.
@native
local function markSent(rpcOut: { [number]: Shapes.PendingCall }?, b: buffer, corrAt: number)
	if rpcOut == nil then
		return
	end
	local pending = rpcOut[(Stream.ReadVar(b, corrAt))]
	if pending ~= nil then
		pending.Queued = false
		(pending :: any)._Hold = nil
	end
end

-- A timed-out caller must not trigger work on the callee. Skip settled requests.
@native
local function endedCall(rpcOut: { [number]: Shapes.PendingCall }?, b: buffer, corrAt: number): boolean
	local corr = Stream.ReadVar(b, corrAt)
	return rpcOut == nil or rpcOut[corr] == nil
end

-- Until the server registers the define, a client call shares the no-handler limit of
-- a held server call.
local function heldCall(rt: Runtime, rpcOut: { [number]: Shapes.PendingCall }?, b: buffer, corrAt: number)
	local pending = if rpcOut ~= nil then rpcOut[(Stream.ReadVar(b, corrAt))] else nil
	if pending ~= nil then
		rpc().Held(rt, pending)
	end
end

local function pendingOf(session: ServerSession, s: Stream, k: number): Shapes.PendingCall?
	local out = session.RpcOut
	if out == nil then
		return nil
	end
	return out[(Stream.ReadVar(s.Buf, Stream.Start(s, k) + Stream.IdLength(s, k)))]
end

-- A held call uses the no-handler deadline measured from the call. A dropped call
-- fails immediately.
local function divertCall(rt: Runtime, session: ServerSession, s: Stream, k: number, failure: number?)
	local pending = pendingOf(session, s, k)
	if pending == nil then
		return
	end
	if failure == nil then
		(pending :: any)._Hold = true
	else
		rpc().Abandon(rt, pending, failure)
	end
end

local function startupDrop(rt: Runtime, ps: Shapes.PlayerState?, ms: MemberState, player: any)
	if ps ~= nil then
		ps.StartupDropped += 1
	end
	rt.Stats.Security.StartupOverflow += 1
	Stats.Drop(rt, ms, Drop.StartupOverflow, player)
end

local function releaseHold(rt: Runtime, ps: Shapes.PlayerState, ds: Shapes.DefineState, reason: string?): number
	local q = ps.Holds[ds]
	if q == nil then
		return 0
	end
	ps.Holds[ds] = nil
	local held = q.Records
	local n = 0
	for k = held.Head, held.Count do
		n += 1
		local ms = held.Member[k]
		if reason ~= nil and ms ~= nil then
			Stats.Drop(rt, ms, reason, ps.Player)
		end
	end
	ps.HoldBytes = math.max(0, ps.HoldBytes - q.Bytes)
	if q.Bytes > 0 then
		PlayerState.Release(rt, ps, q.Bytes)
	end
	Stream.Clear(held)
	return n
end

local function freeHeld(rt: Runtime, ps: Shapes.PlayerState, q: Shapes.HoldQueue, bytes: number)
	q.Bytes -= bytes
	ps.HoldBytes -= bytes
	PlayerState.Release(rt, ps, bytes)
end

local function holdPut(
	rt: Runtime,
	session: ServerSession,
	ps: Shapes.PlayerState,
	ms: MemberState,
	s: Stream,
	k: number
): boolean
	local ds = ms.Define
	local len = recordLength(s, k)
	local q = ps.Holds[ds]
	if q == nil then
		q = {
			Define = ds,
			Records = Stream.New(),
			Bytes = 0,
			CreatedAt = rt.Clock.Now(),
		}
		ps.Holds[ds] = q
		Hold.CopiesChanged(rt)
		Hold.Watch(rt, session.Player)
	end
	local queue = q :: Shapes.HoldQueue
	local _, count = Stream.Pending(queue.Records)
	if count >= Caps.HoldRecordsPerDefine or queue.Bytes + len > Caps.HoldBytesPerDefine then
		rt.Stats.Security.HoldOverflow += 1
		Stats.Drop(rt, ms, Drop.Held, session.Player)
		return false
	end
	-- Evict the oldest queue for another define. Never evict a queue that is
	-- draining.
	while ps.HoldBytes + len > Caps.HoldBytesPerPlayer do
		local oldest: Shapes.DefineState? = nil
		local oldestAt = math.huge
		for other, hq in ps.Holds do
			if other ~= ds and not (hq :: any)._Draining and hq.CreatedAt < oldestAt then
				oldest, oldestAt = other, hq.CreatedAt
			end
		end
		if oldest == nil then
			rt.Stats.Security.HoldOverflow += 1
			Stats.Drop(rt, ms, Drop.Held, session.Player)
			return false
		end
		local evicted = releaseHold(rt, ps, oldest, Drop.Held)
		rt.Stats.Security.HoldOverflow += evicted
	end
	if not PlayerState.Charge(rt, ps, len) then
		Stats.Drop(rt, ms, Drop.Held, session.Player)
		return false
	end
	Stream.CopyRecord(s, k, queue.Records, nil, Stream.BornOf(rt, s.Prio[k]))
	queue.Bytes += len
	ps.HoldBytes += len
	return true
end

-- Record emission -------------------------------------------------------------
--- Checks whether a lower frame limit makes a previously valid generic charge
--- unsendable.
@native
function Hold.Unsendable(rt: Runtime, s: Stream, k: number): boolean
	local gen = Stream.Charge(s, k)
	if gen == 0 then
		return false
	end
	local ceiling = Stream.FrameCeiling(rt)
	if gen <= ceiling then
		return false
	end
	local ms: MemberState? = s.Member[k]
	if ms ~= nil then
		Stats.Drop(rt, ms, Drop.Invalid)
		Log.Throttled(
			rt,
			"SEND_INVALID:" .. ms.FullName,
			"SEND_INVALID",
			"Warn",
			string.format(
				"%s%s: a record's t.Unknown / t.Custom content needs %d B of the generic budget, more than one frame "
					.. "may carry (%d B with this Limits.MaxRelFrame); it was dropped",
				Const.Prefix,
				ms.FullName,
				gen,
				ceiling
			),
			ms.FullName
		)
	end
	return true
end

--- Salts the id only on first emission. Refs and the generic charge travel with the
--- last fragment. Returns the original byte count for a whole record even in a batch.
--- Zero bytes with true means the record can never be sent.
@native
function Hold.EmitRecord(
	rt: Runtime,
	dst: Stream,
	s: Stream,
	k: number,
	room: number,
	ids: Shapes.SaltTables?,
	maxRefs: number,
	frameMax: number
): (number, boolean)
	local start = Stream.Start(s, k)
	local stop = s.Ends[k]
	local off = if s.Head == k then math.max(s.HeadOff, start) else start
	local r0 = Stream.RefStart(s, k)
	local refN = s.RefEnds[k] - r0
	local remaining = stop - off
	local refsLeft = maxRefs - dst.RefCommitted
	local gen = s.Gen[k] or 0
	local genFits = true
	if gen > 0 then
		if off == start and Hold.Unsendable(rt, s, k) then
			return 0, true
		end
		genFits = gen <= dst.GenericLeft
	end
	if off == start and remaining <= room and refN <= refsLeft and genFits then
		if ids ~= nil then
			Stream.Translate(s, k, ids)
		end
		local run = rt.Sched.Run
		if run ~= nil and run.On then
			Stream.CopyRun(s, k, dst, rt.Frame, run)
		else
			Stream.CopyRange(s, k, 0, dst, nil, nil, nil, rt.Frame)
		end
		if gen > 0 then
			dst.GenericLeft -= gen
		end
		return remaining, true
	end
	if off == start and remaining <= frameMax then
		return 0, false
	end
	if off == start and rt.Sched.NoFragStart then
		-- Only one fragment sequence can use this lane. Another queue or a value may
		-- already be using it.
		return 0, false
	end
	local chunkRoom = room - FRAG_HEADER
	if chunkRoom < 1 and room >= frameMax and rt.Realm == "Server" then
		-- A tiny Bulk bucket may never hold the full reserve for a header. Subtract the
		-- exact header of a chunk with a one-byte length instead.
		chunkRoom = room - 4 - (if off == start then Stream.VarLen(stop - start) elseif refN > 0 then 1 else 0)
	end
	if chunkRoom >= 0x4000 then
		-- Server frames reach 64 KB. A chunk of 16 KB or more needs a third length
		-- byte.
		chunkRoom -= 1
	end
	-- Even a full client mirror or Bulk bucket can leave less than FRAG_MIN for a
	-- chunk.
	if chunkRoom < FRAG_MIN and (chunkRoom < 1 or room < frameMax) then
		return 0, false
	end
	local chunk = math.min(remaining, chunkRoom)
	local last = chunk == remaining
	if last and (refN > refsLeft or not genFits) then
		return 0, false
	end
	if off == start and ids ~= nil then
		Stream.Translate(s, k, ids)
	end
	local flags = (if off == start then FIRST else 0) + (if last then LAST else 0)
	local before = dst.N
	Frag.WriteRecord(
		dst,
		flags,
		if off == start then stop - start else nil,
		s.Buf,
		off,
		chunk,
		if last then refN else 0
	)
	if last and refN > 0 then
		local base = dst.RefCommitted
		local srcRefs, dstRefs = s.Refs, dst.Refs
		for i = 1, refN do
			dstRefs[base + i] = srcRefs[r0 + i]
		end
		dst.RefCommitted = base + refN
		dst.RefN = dst.RefCommitted
		dst.RefEnds[dst.Count] = dst.RefCommitted
	end
	if last and gen > 0 then
		Stream.AddCharge(dst, gen)
		dst.GenericLeft -= gen
	end
	s.HeadOff = off + chunk
	return dst.N - before, last
end
function Hold.ServerQueue(rt: Runtime, session: ServerSession, ms: MemberState, s: Stream, k: number): boolean
	local player = session.Player
	local ps = rt.PlayerStates[player]
	local ds = ms.Define
	if session.NotRequired[ds] then
		Stats.Drop(rt, ms, if session.RevokedAt[ds] ~= nil then NOT_GRANTED else Drop.NotRequired, player)
		return false
	end
	local len = recordLength(s, k)
	local state = session.State
	if not ((state == "Est" or state == "Quarantined") and session.DrainComplete) then
		if ms.Record.Options.Priority == "Bulk" and session.Bulk ~= nil then
			local bulkBytes = Stream.Pending(session.Bulk)
			if bulkBytes + len > Caps.BulkBytesPerPlayer then
				startupDrop(rt, ps, ms, player)
				return false
			end
			Stream.CopyRecord(s, k, session.Bulk, nil, rt.Frame);
			(session :: any)._BulkCanon = session.Bulk.Count
			return true
		end
		local bytes, count = Stream.Pending(session.Rel)
		if bytes + len > Caps.ServerStartupBytes or count >= Caps.ServerStartupRecords then
			startupDrop(rt, ps, ms, player)
			return false
		end
		Stream.CopyRecord(s, k, session.Rel, nil, Stream.BornOf(rt, s.Prio[k]))
		return true
	end
	if slotStatus(session, ds) == 1 then
		Stats.Drop(rt, ms, Drop.NotRequired, player)
		return false
	end
	if ps == nil then
		return false
	end
	if not Registry.Visible(rt, player, ds) then
		Stats.Drop(rt, ms, NOT_GRANTED, player)
		return false
	end
	local bulk, canon = session.Bulk, (session :: any)._BulkCanon or 0
	if ms.Record.Options.Priority == "Bulk" and s ~= bulk and canon >= bulk.Head and Stream.Encoding() == 0 then
		-- Earlier startup records can still be waiting in Bulk. Append behind them
		-- and keep every id up to this record canonical.
		if Stream.Pending(bulk) + len > Caps.BulkBytesPerPlayer then
			startupDrop(rt, ps, ms, player)
			return false
		end
		for i = canon + 1, bulk.Count do
			Stream.Untranslate(bulk, i, session.IdsS2C :: Shapes.SaltTables)
		end
		Stream.CopyRecord(s, k, bulk, nil, rt.Frame);
		(session :: any)._BulkCanon = bulk.Count
		return true
	end
	if isCall(ms) then
		local pending = session.RpcOut
			and session.RpcOut[(Stream.ReadVar(s.Buf, Stream.Start(s, k) + Stream.IdLength(s, k)))]
		if pending ~= nil then
			(pending :: any)._Hold = true
		end
	end
	return holdPut(rt, session, ps, ms, s, k)
end

-- Broadcast copies ------------------------------------------------------------
-- A session still starting up or waiting for a define needs a copy. Track the copied
-- ordinal so REKEY and LIVE wait for B to seal it and the client receives it only
-- once.
@native
local function needsCopy(rt: Runtime, session: ServerSession, ds: Shapes.DefineState): boolean
	local state = session.State
	if state == "Closed" then
		return false
	end
	if not ((state == "Est" or state == "Quarantined") and session.DrainComplete) then
		return true
	end
	local status = slotStatus(session, ds)
	if status == 1 or session.NotRequired[ds] then
		return false
	end
	if status ~= 0 then
		return true
	end
	local ps = rt.PlayerStates[session.Player]
	return ps ~= nil and ps.Holds[ds] ~= nil
end

@native
function Hold.StageBroadcast(rt: Runtime, s: Stream, k: number, ordinal: number?): ()
	local ms: MemberState = s.Member[k]
	local ds = ms.Define
	local S = rt.Sched
	local mark = ordinal or S.BAppended or 0
	local cache = S.StageCache
	local candidates = cache[ds]
	if candidates == nil then
		candidates = {}
		for _, session in rt.Sessions do
			if needsCopy(rt, session, ds) then
				table.insert(candidates, session)
			end
		end
		cache[ds] = candidates
	end
	for _, session in candidates do
		if not needsCopy(rt, session, ds) then
			continue
		end
		if not ((session.State == "Est" or session.State == "Quarantined") and session.DrainComplete) then
			if Hold.ServerQueue(rt, session, ms, s, k) then
				(session :: any)._BCopied = mark
			end
		elseif Hold.ServerQueue(rt, session, ms, s, k) then
			local ps = rt.PlayerStates[session.Player]
			local q: any = if ps ~= nil then ps.Holds[ds] else nil
			-- A Bulk copy may have no hold yet. Save its mark on the session for
			-- OnAck.
			(q or session)._BCopied = mark
		end
	end
end

@native
local function copiesSealed(rt: Runtime, mark: number?): boolean
	if mark == nil then
		return true
	end
	local S = rt.Sched
	local bs: Stream = S.BStream
	return bs.Count < bs.Head or mark <= (S.BSealed or 0)
end

-- Unsigned B frames have no sequence threshold. Send REKEY and LIVE on the ordered
-- transport after the B frames containing the copies.
local function boundaryStream(rt: Runtime, session: ServerSession, pay: Stream): Stream
	local profile = rt.Profile
	if profile.Mode == Const.Mode.Off or profile.PlainS2C then
		local after: { ServerSession } = rt.Sched.AfterB
		if after[#after] ~= session then
			table.insert(after, session)
		end
		return session.Ctrl
	end
	return pay
end

--- Installs values before events and Ready. A rekey that restarts the drain repeats
--- the installation.
function Hold.BeginDrain(rt: Runtime, session: ServerSession): ()
	local s = session :: any
	if s._DrainGeneration == session.Generation then
		return
	end
	if s._DrainGeneration == nil then
		table.insert(rt.Sched.SafeList, session)
	end
	s._DrainGeneration = session.Generation
	Values.MarkPlayer(rt, session.Player, nil)
end

@native
local function maxRefsS2C(): number
	return Const.Wire.RefsS2C
end

function Hold.ServerDrain(rt: Runtime, session: ServerSession, room: number, whole: number): number
	local pay: Stream = rt.Sched.Pay
	local rel = session.Rel
	local ids = session.IdsS2C :: Shapes.SaltTables
	local ps = rt.PlayerStates[session.Player]
	local written = 0
	while rel.Head <= rel.Count do
		local k = rel.Head
		local ms: MemberState? = rel.Member[k]
		local fresh = rel.HeadOff <= Stream.Start(rel, k)
		if ms ~= nil and fresh then
			if isCall(ms) and endedCall(session.RpcOut, rel.Buf, Stream.Start(rel, k) + Stream.IdLength(rel, k)) then
				Stream.Consume(rel, k)
				continue
			end
			local ds = ms.Define
			local status = slotStatus(session, ds)
			if status == 1 or session.NotRequired[ds] then
				if isCall(ms) then
					divertCall(rt, session, rel, k, Const.Rpc.Rejected)
				end
				-- A resumed caller can cancel a later record and compact Rel. Read
				-- the head again.
				Stream.Consume(rel, rel.Head)
				if session.NotRequired[ds] then
					Stats.Drop(rt, ms, Drop.NotRequired, session.Player)
				end
				continue
			elseif status ~= 0 or (ps ~= nil and ps.Holds[ds] ~= nil) then
				-- After a rekey, older records may still be waiting in this define's
				-- hold.
				local failure: number? = Const.Rpc.Rejected
				if ps ~= nil and Registry.Visible(rt, session.Player, ds) then
					failure = if holdPut(rt, session, ps, ms, rel, k) then nil else Const.Rpc.Busy
				elseif not isCall(ms) then
					Stats.Drop(rt, ms, NOT_GRANTED, session.Player)
				end
				if isCall(ms) then
					divertCall(rt, session, rel, k, failure)
				end
				Stream.Consume(rel, rel.Head)
				continue
			end
		end
		local n, finished = Hold.EmitRecord(rt, pay, rel, k, room - written, ids, maxRefsS2C(), whole)
		if not finished then
			written += n
			break
		end
		written += n
		if n > 0 and ms ~= nil and isCall(ms) then
			markSent(session.RpcOut, rel.Buf, Stream.Start(rel, k) + Stream.IdLength(rel, k))
		end
		Stream.Consume(rel, k)
	end
	if rel.Count < rel.Head and session.State == "Est" and copiesSealed(rt, (session :: any)._BCopied) then
		-- Wait for copied broadcasts to seal before REKEY and LIVE or the client
		-- could receive them twice.
		local GroupKey = groupKey()
		local Records = records()
		local keys = GroupKey.Current(rt)
		local bSeq = GroupKey.Tx(rt, "B").Seq
		local vSeq = GroupKey.Tx(rt, "V").Seq
		local dst = boundaryStream(rt, session, pay)
		local before = pay.N
		Records.WriteRekey(dst, keys.Epoch, keys.G, bSeq, vSeq)
		local s = session :: any
		local acked = if s._LiveGeneration == session.Generation then s._LiveAtRekey else nil
		s._LiveAtRekey = nil
		if acked ~= nil then
			for _, ds in acked do
				local slot = session.SlotOf[ds]
				if slot ~= nil and session.Acks[slot] == 0 then
					Records.WriteLive(dst, slot, keys.Epoch, bSeq, vSeq)
				end
			end
		end
		written += pay.N - before
		session.DrainComplete = true
	end
	return written
end

--- Drains each late-acknowledged hold in order before sending LIVE.
@native
function Hold.DrainHolds(rt: Runtime, session: ServerSession, room: number, whole: number): number
	local ps = rt.PlayerStates[session.Player]
	if ps == nil or next(ps.Holds) == nil then
		return 0
	end
	local sched = rt.Sched
	local pay: Stream = sched.Pay
	local ids = session.IdsS2C :: Shapes.SaltTables
	local written = 0
	local noStart = sched.NoFragStart
	local busy: Stream? = nil -- only this hold can continue a FRAG in flight
	for _, q in ps.Holds do
		local held = q.Records
		if held.Count >= held.Head and held.HeadOff > Stream.Start(held, held.Head) then
			busy = held
		end
	end
	for ds, q in ps.Holds do
		if not (q :: any)._Draining then
			continue
		end
		local held = q.Records
		sched.NoFragStart = noStart or (busy ~= nil and busy ~= held)
		local blocked = false
		while held.Head <= held.Count do
			local k = held.Head
			local len = recordLength(held, k)
			local ms = held.Member[k]
			local skip = ms ~= nil
				and isCall(ms)
				and held.HeadOff <= Stream.Start(held, k)
				and endedCall(session.RpcOut, held.Buf, Stream.Start(held, k) + Stream.IdLength(held, k))
			local n, finished = 0, true
			if not skip then
				n, finished = Hold.EmitRecord(rt, pay, held, k, room - written, ids, maxRefsS2C(), whole)
			end
			written += n
			if not finished then
				blocked = true
				break
			end
			if n > 0 and ms ~= nil and isCall(ms) then
				markSent(session.RpcOut, held.Buf, Stream.Start(held, k) + Stream.IdLength(held, k))
			end
			q.Bytes -= len
			ps.HoldBytes = math.max(0, ps.HoldBytes - len)
			PlayerState.Release(rt, ps, len)
			Stream.Consume(held, k)
		end
		if blocked then
			-- New sends join the hold as it drains. Shrink the stream even if it
			-- never empties.
			Stream.Shrink(held, rt.FrameNow)
			if busy ~= nil and busy ~= held then
				-- Keep looking for the hold whose fragment must finish first.
				continue
			end
			break
		end
		if not copiesSealed(rt, (q :: any)._BCopied) then
			continue
		end
		-- Once the hold empties, LIVE tells the client to stop skipping this define.
		local slot = session.SlotOf[ds]
		if slot ~= nil then
			local GroupKey = groupKey()
			local before = pay.N
			records().WriteLive(
				boundaryStream(rt, session, pay),
				slot,
				GroupKey.Current(rt).Epoch,
				GroupKey.Tx(rt, "B").Seq,
				GroupKey.Tx(rt, "V").Seq
			)
			written += pay.N - before
		end
		ps.Holds[ds] = nil
	end
	return written
end

function Hold.OnAck(rt: Runtime, session: ServerSession, ds: Shapes.DefineState): ()
	local player = session.Player
	session.NotRequired[ds] = nil
	Hold.CopiesChanged(rt)
	Values.MarkPlayer(rt, player, ds)
	local s = session :: any
	local ps = rt.PlayerStates[player]
	if not session.DrainComplete then
		-- Startup records need LIVE after REKEY. Holds created during the drain
		-- finish afterwards.
		local held = if ps then ps.Holds[ds] else nil
		if held ~= nil then
			(held :: any)._Draining = true
			return
		end
		local list = s._LiveAtRekey
		if list == nil or s._LiveGeneration ~= session.Generation then
			list = {}
			s._LiveAtRekey = list
			s._LiveGeneration = session.Generation
		end
		table.insert(list, ds)
		return
	end
	if ps == nil then
		return
	end
	local q = ps.Holds[ds]
	if q == nil then
		q = { Define = ds, Records = Stream.New(), Bytes = 0, CreatedAt = rt.Clock.Now() }
		(q :: any)._BCopied = s._BCopied
		ps.Holds[ds] = q
		Hold.Watch(rt, player)
	end
	(q :: any)._Draining = true
	Wake.MarkDirty(rt)
end
local function clientMatched(rt: Runtime, ms: MemberState): boolean
	local cs = rt.Client
	if cs == nil or cs.IdsC2S == nil then
		return false
	end
	local ds = ms.Define
	return (cs.State == "Keyed" or cs.State == "Ready") and ms.GlobalC2S ~= nil and ds.Acked and not ds.Mismatch
end

-- Client queues and expiry ----------------------------------------------------
-- Store the start of the wait in Born. Studio also tracks the first wait for each
-- define so Hold.Expire can warn about it.
local function heldSince(rt: Runtime, ds: Shapes.DefineState, at: number): number
	local state: HoldState = rt.Sched.Hold
	if rt.Studio and state.ClientHeldAt[ds] == nil then
		state.ClientHeldAt[ds] = at
		Wake.At(rt, state.ExpireAt)
	end
	state.HeldUntil = math.min(state.HeldUntil, at + Caps.NotRequiredSeconds)
	Wake.At(rt, state.HeldUntil)
	return at
end

-- A late grant or a stall must not replay old input. Drop records after 30 seconds.
-- Held calls expire sooner under Caps.RpcNoHandlerWait.
local function expireHeld(rt: Runtime, cs: Shapes.ClientSession)
	local state: HoldState = rt.Sched.Hold
	local now = rt.Clock.Now()
	if now < state.HeldUntil then
		return
	end
	local oldest = math.huge
	local function old(s: Stream, k: number): boolean
		local at = s.Born[k]
		if now < at + Caps.NotRequiredSeconds then
			oldest = math.min(oldest, at)
			return false
		end
		rt.Stats.Security.HoldExpired += 1
		Stats.Drop(rt, s.Member[k], Drop.HoldExpired)
		return true
	end
	Stream.Filter(cs.Hold, old)
	Stream.Filter(cs.Startup, old) -- records held before ClientRekeyed
	state.HeldUntil = oldest + Caps.NotRequiredSeconds
end

function Hold.ClientQueue(rt: Runtime, ms: MemberState, s: Stream, k: number): boolean
	local cs = rt.Client
	if cs == nil then
		return false
	end
	if cs.State == "Rejected" then
		Stats.Drop(rt, ms, Drop.Rejected)
		return false
	end
	expireHeld(rt, cs)
	local idLen = Stream.IdLength(s, k)
	local bodyLen = recordLength(s, k) - idLen
	local startupBytes, startupCount = Stream.Pending(cs.Startup)
	local holdBytes, holdCount = Stream.Pending(cs.Hold)
	if
		startupCount + holdCount >= Caps.ClientStartupEvents
		or startupBytes + holdBytes + bodyLen > Caps.ClientStartupBytes
	then
		rt.Stats.Security.StartupOverflow += 1
		Stats.Drop(rt, ms, Drop.StartupOverflow)
		if rt.Studio and not ms.Warned.STARTUP_OVERFLOW then
			ms.Warned.STARTUP_OVERFLOW = true
			Log.Emit(
				rt,
				"STARTUP_OVERFLOW",
				"Warn",
				Const.Prefix
					.. ms.FullName
					.. " was dropped: 128 events or 16 KB already wait on this client for the handshake to finish or "
					.. "for access to their define.",
				ms.FullName
			)
		end
		return false
	end
	if startupCount > 0 or not (cs.State == "Keyed" or cs.State == "Ready") then
		-- The 30 seconds start when a record enters a hold. ClientRekeyed preserves
		-- the original time for records held under earlier keys.
		Stream.CopyRange(s, k, idLen, cs.Startup, nil, nil, ms, math.huge)
		return true
	end
	Stream.CopyRange(s, k, idLen, cs.Hold, nil, nil, ms, heldSince(rt, ms.Define, rt.Clock.Now()))
	if isCall(ms) then
		heldCall(rt, cs.RpcOut, s.Buf, Stream.Start(s, k) + idLen)
	end
	return true
end

--- A revoke can run inside an encoder. Wait for the commit before filtering whole
--- unsent records. If access returns meanwhile, remove only records queued before the
--- revoke.
function Hold.Withdraw(rt: Runtime, session: ServerSession, ds: Shapes.DefineState, release: (any, number) -> ())
	local older = {}
	for _, s in { session.Rel, session.Dgram, session.Bulk } do
		older[s] = s.Count
	end
	Stream.AfterEncoding(@native function()
		local again = Registry.Visible(rt, session.Player, ds)
		local bulk, canon = session.Bulk, (session :: any)._BulkCanon or 0
		local kept = math.max(0, canon - bulk.Head + 1)
		local revoked = @native function(s: Stream, k: number): boolean
			local ms = s.Member[k]
			if ms == nil or ms.Define ~= ds or (again and k > older[s]) then
				return false
			end
			if s == bulk and k <= canon then
				kept -= 1
			elseif isCall(ms) then
				local pending = pendingOf(session, s, k)
				if pending then
					(pending :: any)._Withdrawn = true
				else
					-- The call was already rejected while an encoder was active.
					release(session, (Stream.ReadVar(s.Buf, Stream.Start(s, k) + Stream.IdLength(s, k))))
				end
			end
			Stats.Drop(rt, ms, NOT_GRANTED, session.Player)
			return true
		end
		Stream.Filter(session.Rel, revoked)
		Stream.Filter(session.Dgram, revoked)
		if Stream.Filter(bulk, revoked) > 0 then
			(session :: any)._BulkCanon = kept
		end
	end)
end

--- Cancels whole requests before Ctrl can overtake them. Client queues omit the wire
--- id.
function Hold.RemoveCall(
	rt: Runtime,
	pending: Shapes.PendingCall,
	rel: Stream?,
	matches: (Stream, number) -> boolean
): boolean
	if not pending.Queued and (rel == nil or rel.Head > rel.Count) then
		return false
	end
	local ds = pending.Member.Define
	local cs = if pending.Queued then rt.Client else nil
	if cs ~= nil then
		if Stream.Filter(cs.Startup, matches) > 0 then
			return true
		end
		if Stream.Filter(cs.Hold, matches) == 0 then
			return false
		end
		for i = cs.Hold.Head, cs.Hold.Count do
			if cs.Hold.Member[i].Define == ds then
				return true
			end
		end
		local state: HoldState = rt.Sched.Hold
		state.ClientHeldAt[ds] = nil
		return true
	elseif pending.Queued and (pending :: any)._Hold and pending.Player ~= nil then
		local ps = rt.PlayerStates[pending.Player]
		local q = if ps then ps.Holds[ds] else nil
		if ps and q then
			local before = Stream.Pending(q.Records)
			if Stream.Filter(q.Records, matches) > 0 then
				freeHeld(rt, ps, q, before - Stream.Pending(q.Records))
				if q.Bytes == 0 and not (q :: any)._Draining then
					ps.Holds[ds] = nil
				end
				return true
			end
		end
		return false
	end
	if rel == nil or Stream.Filter(rel, matches) == 0 then
		return false
	end
	if rt.Tab ~= nil then
		rt.Tab[CALMFRAME], rt.Tab[NOTEEND] = 0, 0 -- possibly the last waiting call
	end
	return true
end

local function split(rt: Runtime, queue: Stream, out: Stream?, take: (ms: MemberState) -> boolean, rpcOut: any)
	local cs = rt.Client :: Shapes.ClientSession
	if queue.Count < queue.Head then
		return
	end
	local rest = Stream.Acquire()
	for k = queue.Head, queue.Count do
		local ms: MemberState = queue.Member[k]
		if isCall(ms) and endedCall(rpcOut, queue.Buf, Stream.Start(queue, k)) then
			continue
		elseif take(ms) and out ~= nil then
			local wire = Ids.Encode(cs.IdsC2S :: any, ms.GlobalC2S :: number)
			Stream.CopyRange(queue, k, 0, out, wire, nil, nil, rt.Frame)
			if isCall(ms) then
				markSent(rpcOut, queue.Buf, Stream.Start(queue, k))
			end
		else
			Stream.CopyRange(queue, k, 0, rest, nil, nil, nil, queue.Born[k])
		end
	end
	Stream.Clear(queue)
	for k = 1, rest.Count do
		Stream.CopyRange(rest, k, 0, queue, nil, nil, nil, rest.Born[k])
	end
	Stream.Release(rest)
end

--- Places older startup records ahead of Rel unless a fragment is in flight. Records
--- for defines still unavailable move to holds.
-- selene: allow(unused_variable) -- the shared signature keeps every parameter
@native
function Hold.ClientDrain(rt: Runtime, room: number): number
	local cs = rt.Client
	if cs == nil then
		return 0
	end
	local startup = cs.Startup
	if startup.Count < startup.Head then
		return 0
	end
	if cs.State == "Rejected" then
		for k = startup.Head, startup.Count do
			local ms = startup.Member[k]
			if ms ~= nil then
				Stats.Drop(rt, ms, Drop.Rejected)
			end
		end
		Stream.Clear(startup)
		return 0
	end
	if not (cs.State == "Keyed" or cs.State == "Ready") then
		return 0
	end
	local rel = cs.Rel
	local merged = Stream.Acquire()
	local moved = 0
	for k = startup.Head, startup.Count do
		local ms: MemberState = startup.Member[k]
		if isCall(ms) and endedCall(cs.RpcOut, startup.Buf, Stream.Start(startup, k)) then
			continue
		elseif clientMatched(rt, ms) then
			local before = merged.N
			Stream.CopyRange(
				startup,
				k,
				0,
				merged,
				Ids.Encode(cs.IdsC2S :: any, ms.GlobalC2S :: number),
				nil,
				nil,
				rt.Frame
			)
			moved += merged.N - before
			if isCall(ms) then
				markSent(cs.RpcOut, startup.Buf, Stream.Start(startup, k))
			end
		else
			local at = heldSince(rt, ms.Define, math.min(startup.Born[k], rt.Clock.Now()))
			Stream.CopyRange(startup, k, 0, cs.Hold, nil, nil, nil, at)
			if isCall(ms) then
				heldCall(rt, cs.RpcOut, startup.Buf, Stream.Start(startup, k))
			end
		end
	end
	Stream.Clear(startup)
	if rel._PackMs ~= nil then
		-- A send during the clock read above can leave a packed run.
		Stream.Materialize(rel)
	end
	if rel.HeadOff > Stream.Start(rel, rel.Head) and rel.Count >= rel.Head then
		-- Append behind a partial record to keep its fragments together.
		for k = 1, merged.Count do
			Stream.CopyRange(merged, k, 0, rel, nil, nil, nil, rt.Frame)
		end
	else
		for k = rel.Head, rel.Count do
			Stream.CopyRange(rel, k, 0, merged, nil, nil, nil, rel.Born[k])
		end
		Stream.Clear(rel)
		for k = 1, merged.Count do
			Stream.CopyRange(merged, k, 0, rel, nil, nil, nil, merged.Born[k])
		end
	end
	Stream.Release(merged)
	Wake.MarkDirty(rt)
	return moved
end

--- The server may register a define before rekey and send DEFINES under the previous
--- keys. The new Welcome can therefore match held records. Put them ahead of newer
--- startup records so ClientDrain sends the matches and holds the rest again.
function Hold.ClientRekeyed(rt: Runtime): ()
	local cs = rt.Client
	if cs == nil or cs.Hold.Count < cs.Hold.Head then
		return
	end
	expireHeld(rt, cs)
	local held, startup = cs.Hold, cs.Startup
	local later = Stream.Acquire()
	for k = startup.Head, startup.Count do
		Stream.CopyRange(startup, k, 0, later, nil, nil, nil, startup.Born[k])
	end
	Stream.Clear(startup)
	for k = held.Head, held.Count do
		Stream.CopyRange(held, k, 0, startup, nil, nil, nil, held.Born[k])
	end
	Stream.Clear(held)
	for k = 1, later.Count do
		Stream.CopyRange(later, k, 0, startup, nil, nil, nil, later.Born[k])
	end
	Stream.Release(later)
	table.clear((rt.Sched.Hold :: HoldState).ClientHeldAt)
end

--- Drops waiting sends whose layout no longer matches the reloaded define.
function Hold.ClientRedefined(rt: Runtime, ds: Shapes.DefineState): ()
	local cs = rt.Client
	if cs == nil then
		return
	end
	local function old(s: Stream, k: number): boolean
		local ms: MemberState = s.Member[k]
		if ms.Define ~= ds then
			return false
		end
		Stats.Drop(rt, ms, Drop.Rehandshake)
		return true
	end
	Stream.Filter(cs.Startup, old)
	Stream.Filter(cs.Hold, old)
end

function Hold.ClientRelease(rt: Runtime, ds: Shapes.DefineState): ()
	local cs = rt.Client
	if cs == nil then
		return
	end
	local state: HoldState = rt.Sched.Hold
	state.ClientHeldAt[ds] = nil
	expireHeld(rt, cs)
	Tab.Close(rt)
	split(rt, cs.Hold, cs.Rel, function(ms: MemberState): boolean
		return ms.Define == ds and clientMatched(rt, ms)
	end, cs.RpcOut)
	Wake.MarkDirty(rt)
end
-- Manifest deadlines ----------------------------------------------------------
@native
local function expire(rt: Runtime, state: HoldState, now: number)
	if rt.Realm == "Server" then
		local watched = state.Watch :: { [Shapes.PlayerRef]: boolean }
		for player in watched do
			local session, ps = rt.Sessions[player], rt.PlayerStates[player]
			watched[player] = if session == nil then nil else true
			if session ~= nil and ps ~= nil and next(ps.Holds) ~= nil then
				for ds in ps.Holds do
					if session.NotRequired[ds] then
						local n = releaseHold(rt, ps, ds, Drop.HoldExpired)
						rt.Stats.Security.HoldExpired += n
					end
				end
			end
			if session == nil or session.State ~= "Est" or now - session.EstAt < Caps.NotRequiredSeconds then
				continue -- even the earliest slot is still within its deadline
			end
			-- Each slot gets 30 seconds from the handshake or from its later
			-- announcement in Server.SendDefines.
			local sentAt: { [number]: number }? = (session :: any)._SlotSentAt
			local waiting = false
			for slot, ds in session.Manifest do
				-- A revoked slot may no longer belong to this define.
				if session.Acks[slot] == nil and not session.NotRequired[ds] and session.SlotOf[ds] == slot then
					if
						now - ((if sentAt ~= nil then sentAt[slot] else nil) or session.EstAt) < Caps.NotRequiredSeconds
					then
						waiting = true
						continue
					end
					session.NotRequired[ds] = true
					if ps ~= nil then
						local n = releaseHold(rt, ps, ds, Drop.HoldExpired)
						rt.Stats.Security.HoldExpired += n
					end
					if rt.Studio then
						Log.Once(
							rt,
							"DEFINE_NOT_REQUIRED_BY_CLIENT:" .. ds.Record.Name,
							"DEFINE_NOT_REQUIRED_BY_CLIENT",
							"Warn",
							Const.Prefix
								.. ds.Record.Name
								.. " was not required by a client within 30 s of its announcement; its held records were "
								.. "dropped and later ones are not queued until the client requires it."
						)
					end
				end
			end
			if not waiting then
				(session :: any)._SlotSentAt = nil
				if ps == nil or next(ps.Holds) == nil then
					watched[player] = nil
				end
			end
		end
		return
	end
	for ds, at in state.ClientHeldAt do
		if now - at >= Caps.NotRegisteredWarnSeconds then
			state.ClientHeldAt[ds] = nil
			local name = ds.Record.Name
			if ds.Slot ~= nil then
				Log.Throttled(
					rt,
					"SCHEMA_MISMATCH:" .. name,
					"SCHEMA_MISMATCH",
					"Warn",
					`{Const.Prefix}{name} was reloaded on this client with another schema than the server's. What this client fires on it is held for 30 s and sent if the server reloads it too by then.`
				)
				continue
			end
			Log.Once(
				rt,
				"DEFINE_NOT_REGISTERED:" .. name,
				"DEFINE_NOT_REGISTERED",
				"Warn",
				if ds.Record.Audience == "Everyone"
					then `{Const.Prefix}{name} is not registered on the server (no server script required it).`
					else `{Const.Prefix}{name} has not reached this client: the server has not granted it to this player (Net.Server.Grant), or no server script required it. What this client fires on it is held for 30 s and sent if a grant arrives by then.`
			)
		end
	end
end

function Hold.Expire(rt: Runtime, now: number): ()
	local state: HoldState = rt.Sched.Hold
	if now >= state.ExpireAt then
		state.ExpireAt = now + EXPIRE_EVERY
		expire(rt, state, now)
	end
	if next((state.Watch or state.ClientHeldAt) :: any) ~= nil then
		Wake.At(rt, state.ExpireAt)
	end
	local cs = rt.Client
	if cs ~= nil then
		expireHeld(rt, cs)
		Wake.At(rt, state.HeldUntil)
	end
end

-- Rekey and recovery ----------------------------------------------------------
-- Restore the canonical id and restart a partially sent record after rekey.
local function rewindHead(s: Stream, ids: Shapes.SaltTables)
	if s.Count < s.Head then
		return
	end
	local k = s.Head
	local start = Stream.Start(s, k)
	if s.HeadOff <= start then
		return
	end
	Stream.Untranslate(s, k, ids)
	s.HeadOff = start
end

local function isControl(s: Stream, k: number): boolean
	return buffer.readu8(s.Buf, Stream.Start(s, k)) == 0
end

--- Carries startup and hold queues across rekey and restarts incomplete fragments.
--- Discards previous controls because the client's new Hello already settled those
--- calls as Disconnected.
function Hold.Rewind(rt: Runtime, session: ServerSession): ()
	local ids = session.IdsS2C
	if ids == nil then
		return
	end
	if not session.DrainComplete then
		rewindHead(session.Rel, ids)
		local dropped = Stream.Filter(session.Rel, isControl)
		if dropped > 0 then
			rt.Stats.Security.RehandshakeDropped += dropped
		end
	end
	local ps = rt.PlayerStates[session.Player]
	if ps ~= nil then
		for key, q in ps.Holds do
			if (key :: any) == q.Records then
				-- A revoked define only kept this hold to finish a fragment. Rekey
				-- invalidates the first part.
				releaseHold(rt, ps, key, Drop.Rehandshake)
			else
				rewindHead(q.Records, ids)
			end
		end
	end
end

--- Counts each record lost with its keys as a Rehandshake drop.
function Hold.DropQueued(rt: Runtime, s: Stream, player: Shapes.PlayerRef): number
	Stream.Disturb(s)
	local _, n = Stream.Pending(s)
	for k = s.Head, s.Count do
		Stats.Drop(rt, s.Member[k], Drop.Rehandshake, player)
	end
	Stream.Clear(s)
	return n
end

-- Restore canonical ids to pending records, including a partially sent head.
local function unsalt(s: Stream, ids: Shapes.SaltTables, from: number)
	Stream.Disturb(s)
	if s.Count < s.Head then
		return
	end
	local head = s.Head
	if s.HeadOff > Stream.Start(s, head) then
		rewindHead(s, ids)
		head += 1
	end
	for k = math.max(head, from), s.Count do
		Stream.Untranslate(s, k, ids)
	end
end

--- Restores bytes overwritten by the id of a single-record broadcast if sealing
--- raises.
function Hold.Unedit(S: any): ()
	local at: number? = S.BEditAt
	if at ~= nil then
		S.BEditAt = nil
		local b: buffer, old: number = S.BStream.Buf, S.BEditOld
		local two = buffer.readu8(b, at) >= 0x80
		buffer.writeu8(b, at, old % 256)
		if two then
			buffer.writeu8(b, at + 1, old // 256)
		end
	end
end

--- REHELLO invalidates session and group keys. Carries queued records and copies of
--- unsealed broadcasts into the next startup drain.
function Hold.Undrain(rt: Runtime, session: ServerSession): ()
	local ids = session.IdsS2C
	if not session.DrainComplete or ids == nil then
		return
	end
	session.DrainComplete = false
	Hold.CopiesChanged(rt)
	local private = session :: any
	unsalt(session.Rel, ids, 1)
	local bulk = session.Bulk
	if bulk ~= nil then
		unsalt(bulk, ids, (private._BulkCanon or 0) + 1)
		private._BulkCanon = bulk.Count
	end
	local S = rt.Sched
	local bs: Stream = Stream.ShutB(S)
	Hold.Unedit(S)
	Stream.Disturb(bs)
	if bs.Count < bs.Head then
		return
	end
	local scratch, ps = Stream.Acquire(), rt.PlayerStates[session.Player]
	for k = bs.Head, bs.Count do
		local ms: MemberState? = bs.Member[k]
		if ms == nil or ms.GlobalS2C == nil or not ms.Record.Options.QueueBeforeReady or ms.Define.Record.Lazy then
			continue
		elseif slotStatus(session, ms.Define) ~= 0 or (ps ~= nil and ps.Holds[ms.Define] ~= nil) then
			-- A define still waiting for LIVE already went through needsCopy when the
			-- broadcast was fired.
			continue
		end
		-- The broadcast header is [id][lenRefs][refCount?]. An odd lenRefs includes
		-- the ref count before the body.
		local b = bs.Buf
		local start = Stream.Start(bs, k)
		local c = start + Stream.IdLength(bs, k)
		local hasRefs = buffer.readu8(b, c) % 2
		local _, body = Stream.ReadVar(b, c)
		Stream.Clear(scratch)
		Stream.CopyRange(bs, k, body + hasRefs - start, scratch, ms.GlobalS2C, nil, nil, bs.Born[k])
		Hold.ServerQueue(rt, session, ms, scratch, 1)
	end
	Stream.Release(scratch)
	private._BCopied = S.BAppended
end

--- A client reassembles only one transfer at a time and still needs the rest of a
--- partial record after revocation. Keep that record under the stream itself as the
--- key so no define can add to its queue.
function Hold.ReleaseDefine(rt: Runtime, player: Shapes.PlayerRef, ds: Shapes.DefineState, reason: string): ()
	local ps = rt.PlayerStates[player]
	local q = if ps ~= nil then ps.Holds[ds] else nil
	if ps == nil or q == nil then
		return
	end
	local held = q.Records
	if held.HeadOff <= Stream.Start(held, held.Head) then
		releaseHold(rt, ps, ds, reason)
		return
	end
	ps.Holds[ds] = nil
	ps.Holds[held :: any] = q
	local before = Stream.Pending(held)
	Stream.Filter(held, @native function(s: Stream, k: number): boolean
		Stats.Drop(rt, s.Member[k], reason, player)
		return true
	end)
	freeHeld(rt, ps, q, before - Stream.Pending(held))
end

function Hold.ReleaseHolds(rt: Runtime, player: Shapes.PlayerRef, reason: string?): number
	local ps = rt.PlayerStates[player]
	if ps == nil then
		return 0
	end
	local n = 0
	for ds in ps.Holds do
		n += releaseHold(rt, ps, ds, reason)
	end
	table.clear(ps.Holds)
	ps.HoldBytes = 0
	return n
end

function Hold.PlayerRemoving(rt: Runtime, player: Shapes.PlayerRef): ()
	Hold.ReleaseHolds(rt, player, nil)
	local S = rt.Sched
	S.Hold.Watch[player] = nil
	local listed = S.SafeList
	for i = if listed then #listed else 0, 1, -1 do
		if listed[i].Player == player then
			table.remove(listed, i)
			S.SafeNext -= if i < S.SafeNext then 1 else 0
		end
	end
	local marked = rt.Sched.Active
	if marked ~= nil then
		for i = #marked, 1, -1 do
			local session = marked[i]
			if session.Player == player then
				session._Marked = false
				table.remove(marked, i)
			end
		end
	end
end

-- A record that raises on every flush could block REHELLO forever. Clear the queues
-- and let the next handshake reinstall values.
local function resetOutbound(rt: Runtime, session: ServerSession)
	local dropped = 0
	for _, s in { session.Ctrl, session.Rel, session.Bulk, session.Dgram } do
		dropped += Hold.DropQueued(rt, s, session.Player)
	end
	(session :: any)._BulkCanon = 0
	(session :: any)._ValueFrag = nil
	(require :: any)(script.Parent.Datagram).Clear(rt, session.Latest)
	dropped += Hold.ReleaseHolds(rt, session.Player, Drop.Held)
	rt.Stats.Security.RehandshakeDropped += dropped
end

--- Starts another handshake after a flush error so one bad queue cannot block
--- recovery.
function Hold.FlushFailed(rt: Runtime, session: ServerSession, err: any): ()
	local S = rt.Sched
	S.NoFragStart = false
	S.Loading = nil
	Stream.Clear(S.Pay)
	table.clear(S.UFrames)
	table.clear(S.URefs)
	pcall(resetOutbound, rt, session)
	local key = "FLUSH_ERROR:" .. tostring(rt.Host.UserId(session.Player))
	local why = "the outbound flush failed for a player; the session is re-handshaked: "
	Log.Once(rt, key, "FLUSH_ERROR", "Error", Const.Prefix .. why .. tostring(err))
	pcall((require :: any)(script.Parent.Parent.Session.Server).Rehello, rt, session, Const.Rehello.FlushError)
end

return Hold
