--!optimize 2
--!strict
-- Unicast records use [id][body]. Broadcast records normally use
-- [id][lenRefs][refCount?][body]. Events wait until the entire frame validates.
-- Authenticated controls take effect as the parser reaches them.

local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Stats = require(script.Parent.Parent.Features.Stats)
local Registry = require(script.Parent.Parent.Schema.Registry)
local Ids = require(script.Parent.Ids)
local RowKey = require(script.Parent.Parent.Codec.RowKey)
local Frag = require(script.Parent.Frag)
local Planes = require(script.Parent.Planes)
local Writers = require(script.Parent.Writers)
local Wake = require(script.Parent.Parent.Sched.Wake)

type Stream = Shapes.Stream
type Reader = Shapes.Reader
type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState

export type ParseContext = {
	Runtime: Shapes.Runtime,
	Player: Shapes.PlayerRef?,
	Session: any,
	Lane: Shapes.Lane,
	Direction: Shapes.Direction,
	Broadcast: boolean, -- record layout for lanes B and V
	Single: boolean?, -- one [id][body] extending to the end of a B frame
	Reader: Shapes.Reader,
	Ids: Shapes.SaltTables, -- decode table for this lane (session or epoch)
	Nested: { Frag: boolean }, -- FRAG forbidden during reassembly
	Events: number, -- event and call count against EventsPerFrame on the server
	RateRefused: number?, -- calls denied a rate token in this frame on the server
	Epoch: number?,
	Retired: boolean?,
	Seq: number?, -- full frame sequence for Latest ordering and LIVE thresholds
	ArrivedAt: number?, -- time the frame reached the server gate before any backlog
	-- A define may be revoked and granted again while its record is in fragments.
	Regranted: { [Shapes.DefineState]: boolean }?,
	Members: { [number]: MemberState },
	Server: boolean,
	Now: number,
	EventCap: number,
	Ps: Shapes.PlayerState?,
	Preset: boolean?, -- preceding five fields supplied by Gate for Records.Parse
	Raced: { any }?, -- Unordered member and number pairs pending frame validation
}

local readu8 = buffer.readu8
local writeu16 = buffer.writeu16
local readu16 = buffer.readu16
local readu32 = buffer.readu32

local band, countrz = bit32.band, bit32.countrz
local CTRL = Const.Ctrl
local MODE_OFF = Const.Mode.Off
local CTRL_REVOKE = CTRL.Revoke
local CTRL_PHASE = CTRL.Phase
local CTRL_BATCH = CTRL.Batch
local CTRL_ROWS = CTRL.Rows
local CTRL_RUN = CTRL.Run
local STATUS = Const.Status
local OK = STATUS.Ok
local RPC = Const.Rpc
local Caps = Defaults.Caps
local FIRST, LAST = Const.FragFlags.First, Const.FragFlags.Last
local MAX_IDEMPOTENCY_KEY = Caps.IdempotencyKeyMaxBytes
-- IDs stop at 16,383 and fit in two bytes. Read a third group only to reject it.
local WIRE_ID_GROUPS = 3
local LENGTH_GROUPS = Const.Wire.LengthGroups
local DROP_SKIP: { any } = {} -- unused output for allocation-free Skip reads
local RATE_REPLIES_PER_FRAME = 8
-- The parser charges records marked by ackState even when it skips delivery
-- because the sender already budgeted for them. Delivery resumes after a new
-- grant and client confirmation.
local REVOKED = -1
-- A datagram on U can beat the DEFINE_ACK on R for a first or renewed grant. In Studio
-- a hot reload can also resolve a mismatch before its new acknowledgement arrives.
local EARLY = -2
-- These built-in decoders run no user code and consume no refs or tickets.
local LEAF_MODE = { Numeric = true, Plain = true, Struct = true }

local Records = {}
local DispatchM: any = nil
local BucketM: any = nil
local BankM: any = nil
local RFRAMES, EVENTS = 8, 32 -- slot offsets in Gate/Bank
-- Derive the entry base and heap slot from the staging cursor.
local EVENT_ARGS, CALL_ARGS, BYTES_AT, HEAP_AT, EVENT_V, HEADER = 0, 0, 0, 0, 0, 0
local EVENT_KIND: { [string]: number } = nil :: any

-- Resolve parser dependencies lazily to avoid require cycles.
local loaded, load = Lazy.Loaded, Lazy.Load
@native
local function sibling(name: Lazy.Name): any
	return loaded[name] or load(name)
end

@native
local function readVarUInt(b: buffer, c: number, limit: number, groups: number): (number?, number)
	local value = 0
	local scale = 1
	for _ = 1, groups do
		if c >= limit then
			return nil, STATUS.Truncated
		end
		local byte = readu8(b, c)
		c += 1
		value += bit32.band(byte, 0x7F) * scale
		if byte < 0x80 then
			return value, c
		end
		scale *= 128
	end
	return nil, STATUS.VarIntTooLong
end

Records.WriteConfirm = Writers.WriteConfirm
Records.WriteRekey = Writers.WriteRekey
Records.WriteRpcRes = Writers.WriteRpcRes
Records.WriteFrag = Writers.WriteFrag
Records.WriteRpcErr = Writers.WriteRpcErr
Records.WriteRpcCancel = Writers.WriteRpcCancel
Records.WriteDefines = Writers.WriteDefines
Records.WriteDefineAck = Writers.WriteDefineAck
Records.WriteLive = Writers.WriteLive
Records.WriteRehello = Writers.WriteRehello
Records.WriteQuarantined = Writers.WriteQuarantined
Records.WriteResync = Writers.WriteResync
Records.WritePhaseAsk = Writers.WritePhaseAsk
Records.WritePhase = Writers.WritePhase
Records.WriteRevoke = Writers.WriteRevoke
Records.EventHeader = Writers.EventHeader
Records.CallHeader = Writers.CallHeader
Records.BroadcastWrap = Writers.BroadcastWrap
-- At -O2 the compiler can copy a small local function into every caller. Keeping these
-- helpers on a table preserves the calls.
local Cold = {}

-- Admission and failures ------------------------------------------------------
-- Violations.RecordFailure counts drops on both sides. Only the server issues strikes.
-- Races carry no strike unless Instance mismatches recur.
function Cold.RecordFailure(rt: Runtime, ctx: ParseContext, ms: MemberState, status: number)
	ctx.Reader.TicketN = 0 -- a dropped record redeems nothing
	sibling("Violations").RecordFailure(rt, ms, status, ctx.Player, ctx.Reader.WrapError)
end

-- Match Bucket.Take's refill and track tokens above capacity. Like Gate.level, this
-- helper can be inlined.
local function level(b: Shapes.Bucket, now: number): number
	local tokens = b.Tokens
	local dt = now - b.Last
	if dt > 0 then
		tokens += dt * b.Rate
		local cap = b.Cap
		if tokens > cap then
			b.Spilled += tokens - cap
			tokens = cap
		end
		b.Tokens = tokens
		b.Last = now
	end
	return tokens
end

-- Each player spends one token per record for this member. The burst allows one extra
-- second of traffic for jitter.
local function memberBucket(ps: Shapes.PlayerState, ms: MemberState, rate: any): Shapes.Bucket
	local bucket = BucketM.New(
		rate.PerSecond,
		rate.Burst + Caps.PerEventJitterSeconds * rate.PerSecond,
		ps.GapAt - ps.Gap, -- full before the player's recent gaps
		Caps.BucketRefillServer
	)
	BucketM.Credit(bucket, ps.Gap, ps.GapAt)
	ps.PerMember[ms] = bucket
	return bucket
end

-- Rate refusals, duplicate Unordered events, replies, cancels, chunks and
-- acknowledgements still take work to parse. Charge their Cost to a separate
-- allowance. When it runs out, debit event tokens even into debt. Gate.admitR
-- then waits for a token before accepting another frame of up to 256 records by
-- default.
@native
local function uncharged(ps: Shapes.PlayerState, cost: number, now: number)
	local left, dt = ps.Uncharged, now - ps.UnchargedAt
	if dt > 0 then
		ps.UnchargedAt = now
		-- Unordered events, requests and server calls credit their follow-up
		-- records. The refill covers fewer than four chunks and
		-- acknowledgements per reliable frame plus the client's event budget
		-- for early datagrams and refusals after a stall.
		local t: any = ps
		local rate = t[EVENTS + 3] + 4 * t[RFRAMES + 3]
		local most = t[EVENTS + 4] + 4 * t[RFRAMES + 4] + Caps.UnchargedSeconds * rate
		if left < most then
			left = math.min(left + dt * rate, most)
		end
	end
	if left >= cost then
		left -= cost
	else
		BankM.Do(BucketM.Debit, ps, EVENTS, cost, now, -math.huge)
	end
	ps.Uncharged = left
end

-- Backlog time must not refill either bucket, so charge both at arrival. After checking
-- the level, take tokens inline as Bucket.Take does on its first branch.
@native
local function admitRecord(rt: Runtime, ps: Shapes.PlayerState, ms: MemberState, now: number): number
	local options = ms.Record.Options
	local cost = options.Cost
	local rate = options.RateLimit
	if rate ~= nil then
		local b = ps.PerMember[ms] or memberBucket(ps, ms, rate)
		local tokens = level(b, now)
		if tokens >= 1 then
			b.Tokens = tokens - 1
		elseif not BucketM.Take(b, 1, now) then
			uncharged(ps, cost, now)
			return rate.PerSecond
		end
	end
	local t: any = ps
	local tokens = BankM.Level(ps, EVENTS, now)
	if tokens >= cost then
		t[EVENTS + 1] = tokens - cost
	elseif not BankM.Do(BucketM.Take, ps, EVENTS, cost, now) then
		local bucket = ps.PerMember[ms]
		if bucket ~= nil then
			BucketM.Refund(bucket, 1)
		end
		uncharged(ps, cost, now)
		return rt.Config.Server.Limits.EventsPerSecond
	end
	return 0
end

@native
local function laneFits(ms: MemberState, lane: Shapes.Lane): boolean
	local delivery = ms.Record.Options.Delivery
	if delivery == "Reliable" then
		return lane == "R" or lane == "B"
	elseif delivery == "Unordered" then
		return lane == "R" or lane == "U"
	end
	return lane == "U" or lane == "V"
end

@native
local function decode(ids: Shapes.SaltTables, id: number): number
	if ids.Identity then
		return id
	end
	local global = ids.Dec[id]
	return if global ~= nil then global else Ids.Decode(ids, id)
end

@native
local function isCall(rt: Runtime, ms: MemberState): boolean
	local kind = ms.Record.Kind
	return kind == (if rt.Realm == "Server" then "Call" else "CallClient")
end

-- A slow connection can delay REVOKE by seconds. The server cannot tell when the client
-- received it, so late records carry no violation.
@native
local function ackState(rt: Runtime, ctx: ParseContext, ms: MemberState): number
	local session = ctx.Session
	local ds = ms.Define
	local regranted = ctx.Regranted
	if session.RevokedAt[ds] ~= nil or (regranted ~= nil and regranted[ds]) then
		return if ctx.Lane == "U" then EARLY else REVOKED
	end
	local slot = session.SlotOf[ds]
	if slot == nil then
		return STATUS.NotAcked
	end
	local ack = session.Acks[slot]
	if ack ~= 0 then
		return if (ack == nil or rt.Studio) and ctx.Lane == "U" then EARLY else STATUS.NotAcked
	end
	return OK
end

-- A codec can continue after a value error. Keep the first failure even when Decode
-- returns Ok.
@native
local function decodeBody(codec: Shapes.CompiledCodec, r: Reader, c: number, out: { any }, at: number): (number, number)
	r.FailStatus = 0
	local status, nextC = codec.Decode(r, c, out, at)
	if status == OK and r.FailStatus ~= 0 then
		status = r.FailStatus
	end
	return status, nextC
end

-- A rate limit must never hide a decoy. Check decoys first and read their bodies
-- without dispatching or replying.
@native
local function decoyRecord(rt: Runtime, ctx: ParseContext, ms: MemberState, codec: any, c: number): (number, number)
	local r = ctx.Reader
	r.Skip = true
	local status, nextC = decodeBody(codec, r, c, DROP_SKIP, 1)
	r.Skip = false
	if Const.StatusClass(status) == "Structural" or status == STATUS.DecodeBudget then
		return status, nextC
	end
	rt.Stats.Security.Decoys += 1
	local player = ctx.Player
	if player ~= nil then
		sibling("Violations").Strike(rt, player, "Decoy", ms.FullName)
	end
	return OK, nextC
end

@native
local function latestKey(ms: MemberState, stage: { any }, at: number): any
	local field = ms.Record.Options.LatestKey
	if field == nil then
		return nil
	end
	local value = stage[at]
	return if type(value) == "table" then value[field] else nil
end
-- Consume a refused delta, discard the stale base and request a keyframe.
local function deltaRecord(
	rt: Runtime,
	ctx: ParseContext,
	ms: MemberState,
	plan: any,
	c: number,
	recordStart: number
): (number, number)
	local Dispatch = DispatchM
	local vs = ms.Value :: any
	local rx = vs._DeltaRx
	local D = sibling("Delta")
	if rx == nil then
		rx = D.NewRx()
		vs._DeltaRx = rx
	end
	local from = rx.Out
	local stage, at = Dispatch.StageEvent(rt, ms, ctx.Player, if plan.Keyed then 3 else 1, ctx.Lane)
	local mark = at - EVENT_ARGS
	local status, nextC = D.Read(plan, rx, ctx.Reader, c, stage, at)
	if status ~= OK then
		Dispatch.Rollback(rt, mark)
		sibling("Client").WantKeyframes(rt)
		if Const.StatusClass(status) == "Structural" or status == STATUS.DecodeBudget then
			return status, nextC
		end
		Cold.RecordFailure(rt, ctx, ms, status)
		return OK, nextC
	end
	if plan.Keyed then
		-- The next map update can arrive before dispatch. Save this change list for
		-- Values.Apply.
		stage[at + 1], stage[at + 2] = from, rx.Chg
		rx.Chg = nil
	end
	stage[mark + BYTES_AT] = nextC - recordStart
	return OK, nextC
end

-- Member records --------------------------------------------------------------
-- Commit Unordered sequence numbers in frame order only after parsing succeeds.
local function countLater(ctx: ParseContext, ms: MemberState, number: number)
	local raced: { any } = ctx.Raced or {}
	ctx.Raced = raced
	local n = #raced
	raced[n + 1], raced[n + 2] = ms, number
end

@native
local function memberRecord(
	rt: Runtime,
	ctx: ParseContext,
	ms: MemberState,
	c: number,
	recordStart: number,
	taken: boolean?
): (number, number)
	local r = ctx.Reader
	local b = r.Buf
	local limit = r.Limit
	local server = ctx.Server
	local player = ctx.Player
	local Dispatch = DispatchM
	local record = ms.Record
	local dir = ctx.Direction
	local ack = OK
	if server and not taken then
		ack = ackState(rt, ctx, ms)
		if ack > OK then
			return ack, c
		end
	end
	local silent = ack ~= OK

	if isCall(rt, ms) then
		if ctx.Broadcast then
			return STATUS.WrongKind, c
		end
		local codec = (record.Request :: any)[dir]
		if codec == nil then
			return STATUS.WrongDirection, c
		end
		local corr, afterCorr = readVarUInt(b, c, limit, LENGTH_GROUPS)
		if corr == nil then
			return afterCorr, c
		end
		c = afterCorr
		local key: string? = nil
		local keyStatus = OK
		if server and record.Options.Idempotent then
			if c >= limit then
				return STATUS.Truncated, c
			end
			local keyLen = readu8(b, c)
			c += 1
			if c + keyLen > limit then
				return STATUS.Truncated, c
			end
			if keyLen == 0 or keyLen > MAX_IDEMPOTENCY_KEY then
				keyStatus = STATUS.IdempotencyKey
			else
				key = buffer.readstring(b, c, keyLen)
				-- Games may save call.Key in a DataStore, which requires valid UTF-8.
				if utf8.len(key) == nil then
					keyStatus = STATUS.IdempotencyKey
				end
			end
			c += keyLen
		end
		local verdict = 0
		if server then
			local events = ctx.Events + 1
			ctx.Events = events
			if events > ctx.EventCap then
				return STATUS.TooManyEvents, c
			elseif ms.Decoy then
				return decoyRecord(rt, ctx, ms, codec, c)
			end
			local ps = ctx.Ps
			local refusedRate = 0
			if ps ~= nil then
				ps.Uncharged += 1 -- allowance for a cancel
				refusedRate = admitRecord(rt, ps, ms, ctx.Now)
			end
			if not silent and (ps == nil or refusedRate ~= 0) then
				verdict = RPC.Rate
				if refusedRate > 0 then
					sibling("Violations").RateRefused(rt, player, "RpcRate", refusedRate, ms.FullName)
				end
				-- Limit RATE replies per frame. Read further refusals without staging
				-- them.
				local refused = (ctx.RateRefused or 0) + 1
				ctx.RateRefused = refused
				if refused > RATE_REPLIES_PER_FRAME then
					Stats.Drop(rt, ms, Const.Drop.Rate, player)
					silent = true
				end
			end
		end
		if silent or keyStatus ~= OK then
			-- A bad key gets no reply. Read the arguments to stay aligned without
			-- staging the call.
			r.Skip = true
			local status, nextC = decodeBody(codec, r, c, DROP_SKIP, 1)
			r.Skip = false
			if Const.StatusClass(status) == "Structural" or status == STATUS.DecodeBudget then
				return status, nextC
			end
			if keyStatus ~= OK then
				Cold.RecordFailure(rt, ctx, ms, keyStatus)
			end
			return OK, nextC
		end
		local stage, at = Dispatch.StageCall(rt, ms, player, corr, codec.Arity, key, verdict, ctx.ArrivedAt)
		local mark = at - CALL_ARGS
		r.Skip = verdict ~= 0
		local status, nextC = decodeBody(codec, r, c, stage, at)
		r.Skip = false
		if status ~= OK then
			if Const.StatusClass(status) == "Structural" or status == STATUS.DecodeBudget then
				return status, nextC
			end
			-- An Instance can disappear or a converter can refuse a value in transit.
			-- Reply instead of leaving the call to time out. Keep the byte count at
			-- zero because the record counts as dropped.
			Dispatch.Tickets(rt, if verdict ~= 0 then verdict else RPC.Rejected, nil)
			Cold.RecordFailure(rt, ctx, ms, status)
			return OK, nextC
		end
		if r.TicketN ~= 0 then
			-- Idempotency can settle the request first. Otherwise Rpc settles the
			-- ticket note with Rejected.
			local redeemed, note = sibling("Tickets").Redeem(rt, player, ms, r, ctx.ArrivedAt, true)
			Dispatch.Tickets(rt, if redeemed then verdict else RPC.Rejected, note)
		end
		stage[mark + BYTES_AT] = nextC - recordStart
		return OK, nextC
	end

	local codec = (record.Payload :: any)[dir]
	if codec == nil then
		return STATUS.WrongDirection, c
	end
	local plan = record.Delta
	if plan ~= nil and not server then
		return deltaRecord(rt, ctx, ms, plan, c, recordStart)
	end
	local admitted = true
	local number = -1
	if record.Options.Delivery == "Unordered" then
		-- A u32 sequence precedes the body. Read a duplicate without charging a second
		-- event token.
		if c + 4 > limit then
			return STATUS.Truncated, c
		end
		number = readu32(b, c)
		c += 4
		if not sibling("Datagram").AcceptUnordered(rt, ctx.Lane, ms, player, number, false) then
			admitted = false
			if ctx.Lane == "R" then
				countLater(ctx, ms, number)
			end
		elseif ack == REVOKED then
			countLater(ctx, ms, number) -- suppress late datagrams after a new grant
		elseif ack == EARLY then
			admitted = false -- R decides delivery and pays the charge
		end
	end
	if server and not taken then
		local events = ctx.Events + 1
		ctx.Events = events
		if events > ctx.EventCap then
			return STATUS.TooManyEvents, c
		elseif ms.Decoy then
			return decoyRecord(rt, ctx, ms, codec, c)
		end
		local ps = ctx.Ps
		if admitted then
			local refusedRate = 0
			if ps == nil then
				admitted = false
			else
				refusedRate = admitRecord(rt, ps, ms, ctx.Now)
				admitted = refusedRate == 0
				if admitted and number >= 0 then
					ps.Uncharged += record.Options.Cost -- allowance for the other copy
				end
			end
			if not (admitted or silent) then
				Stats.Drop(rt, ms, "Rate", player)
				if refusedRate > 0 then
					sibling("Violations").RateRefused(rt, player, "EventRate", refusedRate, ms.FullName)
				end
			end
		elseif ps ~= nil then
			uncharged(ps, record.Options.Cost, ctx.Now)
		end
	end
	if silent or not admitted then
		r.Skip = true
		local status, nextC = decodeBody(codec, r, c, DROP_SKIP, 1)
		r.Skip = false
		if Const.StatusClass(status) == "Structural" or status == STATUS.DecodeBudget then
			return status, nextC
		end
		return OK, nextC
	end
	local stage, at = Dispatch.StageEvent(rt, ms, player, codec.Arity, ctx.Lane)
	local mark, heap = at - EVENT_ARGS, r.HeapUsed
	local status, nextC = decodeBody(codec, r, c, stage, at)
	if status ~= OK then
		if Const.StatusClass(status) == "Structural" or status == STATUS.DecodeBudget then
			return status, nextC
		end
		Dispatch.Rollback(rt, mark)
		Cold.RecordFailure(rt, ctx, ms, status)
		return OK, nextC
	end
	if record.Options.Delivery == "Latest" then
		local seq = if ctx.Retired then -1 else ctx.Seq or 0
		if not sibling("Datagram").AcceptLatest(rt, ctx.Lane, ms, player, latestKey(ms, stage, at), seq) then
			Dispatch.Rollback(rt, mark)
			Stats.Drop(rt, ms, "LatestOlder", player)
			r.TicketN = 0
			return OK, nextC
		end
	end
	if number >= 0 then
		-- Count the event before judging the ticket so its other copy cannot charge and
		-- count it again.
		countLater(ctx, ms, number)
	end
	if r.TicketN ~= 0 then
		local redeemed, receipt = sibling("Tickets").Redeem(rt, player, ms, r, ctx.ArrivedAt, false, true)
		if not redeemed then
			Dispatch.Rollback(rt, mark)
			return OK, nextC
		end
		Dispatch.Receipt(rt, mark, receipt)
	end
	stage[mark + BYTES_AT] = nextC - recordStart
	stage[mark + HEAP_AT] = r.HeapUsed - heap
	return OK, nextC
end
local parseUnicast: (rt: Runtime, ctx: ParseContext, start: number, stop: number) -> number
local parseBroadcast: (rt: Runtime, ctx: ParseContext, start: number, stop: number) -> number
local oneUnicast: (rt: Runtime, ctx: ParseContext, c: number, stop: number) -> (number, number)
local oneBroadcast: (rt: Runtime, ctx: ParseContext, c: number, stop: number) -> (number, number)
local sameRecords: (rt: Runtime, ctx: ParseContext, first: number, c: number, stop: number) -> number

-- Reassembly ------------------------------------------------------------------
-- Reuse frame refs for reassembly, then restore the reader.
@native
local function nested(
	rt: Runtime,
	ctx: ParseContext,
	bytes: buffer,
	parse: (rt: Runtime, ctx: ParseContext, start: number, stop: number) -> number
): number
	local r = ctx.Reader
	local buf, limit = r.Buf, r.Limit
	r.Buf = bytes
	r.Limit = buffer.len(bytes)
	local ok, status = pcall(parse, rt, ctx, 0, buffer.len(bytes))
	r.Buf = buf
	r.Limit = limit
	if not ok then
		return STATUS.Malformed
	end
	return status
end

-- Reassembly must parse as exactly one record with no nested FRAG.
@native
local function reassembled(rt: Runtime, ctx: ParseContext, bytes: buffer): number
	local nest = ctx.Nested
	nest.Frag = true
	local status = nested(rt, ctx, bytes, function(innerRt, innerCtx, start, stop)
		local one = if innerCtx.Broadcast then oneBroadcast else oneUnicast
		local s, nextC = one(innerRt, innerCtx, start, stop)
		if s ~= OK then
			return s
		end
		return if nextC == stop then OK else STATUS.Reassembly
	end)
	nest.Frag = false
	return status
end

-- Release the reassembly's player-memory charge on every exit.
function Cold.DropReassembly(rt: Runtime, session: any, broadcast: boolean)
	local re: any = if broadcast then session._ReasmB else session.Reasm
	if re == nil then
		return
	end
	if broadcast then
		session._ReasmB = nil
	else
		session.Reasm = nil
		local open = rt.ReasmOpen
		if open ~= nil then
			open[session] = nil
		end
	end
	local charged = re._Charged
	if charged ~= nil then
		local ps = rt.PlayerStates[session.Player]
		if ps ~= nil then
			sibling("PlayerState").Release(rt, ps, charged)
		end
	end
end

function Cold.Abandon(rt: Runtime, session: any)
	local re: Shapes.Reassembly = session.Reasm
	session.FragRest = re.Total - re.Got
	Cold.DropReassembly(rt, session, false)
	rt.Stats.Security.FragAbandoned += 1
end

@native
local function fragRecord(rt: Runtime, ctx: ParseContext, c: number, stop: number, broadcast: boolean): (number, number)
	if ctx.Nested.Frag then
		return STATUS.NestedFrag, c
	end
	local r = ctx.Reader
	local status, flags, total, chunkOff, chunkLen, nextC, refN = Frag.ReadRecord(r.Buf, c, stop)
	if status ~= OK then
		return status, c
	end
	local session = ctx.Session
	local server = rt.Realm == "Server"
	local now = rt.Clock.Now()
	local private = session :: any
	local re: Shapes.Reassembly? = if broadcast then private._ReasmB else session.Reasm
	local first = bit32.band(flags, FIRST) ~= 0
	if first then
		if re ~= nil then
			return STATUS.Frag, c
		end
		re = Frag.New(total :: number, ctx.Lane, now)
		if broadcast then
			private._ReasmB = re
		else
			session.Reasm = re
			if server then
				session.FragRest = 0
				-- A module can outlive a stopped server, so track open reassemblies on
				-- the runtime.
				local open = rt.ReasmOpen or {}
				rt.ReasmOpen = open
				open[private] = true
				Wake.At(rt, Frag.ExpiresAt(re))
			end
		end
	elseif re == nil then
		if server and not session.Lossy then
			-- Once the server abandons a record, late chunks carry no violation.
			local rest = session.FragRest - chunkLen
			if chunkLen < 1 or rest < 0 or (rest == 0) ~= (bit32.band(flags, LAST) ~= 0) then
				return STATUS.Frag, c
			end
			session.FragRest = rest
		end
		if refN > r.RefCount - r.RefCursor then
			return STATUS.RefsShort, c
		end
		r.RefCursor += refN -- leave later references for later records
		return OK, nextC
	end
	local cap = if server then Const.Wire.ReassemblyC2S else Const.Wire.ReassemblyS2C
	local fed, complete = Frag.Feed(re :: Shapes.Reassembly, flags, total, r.Buf, chunkOff, chunkLen, now, cap)
	if fed ~= OK then
		Cold.DropReassembly(rt, session, broadcast)
		return fed, c
	end
	if complete ~= nil then
		Cold.DropReassembly(rt, session, broadcast)
		if server then
			ctx.Events -= 1 -- count the completed record instead
		end
		ctx.Regranted = (re :: any)._Regranted
		local inner = reassembled(rt, ctx, complete)
		ctx.Regranted = nil
		if inner ~= OK then
			return inner, c
		end
	elseif first and server then
		-- Charge the declared total until completion or discard. Abandon reassembly
		-- silently if the memory budget refuses it.
		local ps = rt.PlayerStates[session.Player]
		local reasm: any = re
		if ps ~= nil and sibling("PlayerState").Charge(rt, ps, reasm.Total) then
			reasm._Charged = reasm.Total
		else
			Cold.Abandon(rt, session)
		end
	end
	return OK, nextC
end

-- Control records -------------------------------------------------------------
local function serverControl(
	rt: Runtime,
	ctx: ParseContext,
	ctrlType: number,
	c: number,
	stop: number
): (number, number)
	local r = ctx.Reader
	local b = r.Buf
	local session = ctx.Session
	if ctrlType == CTRL.Confirm then
		local n = Const.ConfirmNonceBytes
		if c + n + 1 > stop then
			return STATUS.Truncated, c
		end
		local nonce8 = buffer.create(n)
		buffer.copy(nonce8, 0, b, c, n)
		local status = sibling("Server").OnConfirm(rt, session, nonce8, readu8(b, c + n))
		return status, c + n + 1
	elseif ctrlType == CTRL.DefineAck then
		local count, after = readVarUInt(b, c, stop, LENGTH_GROUPS)
		if count == nil then
			return after, c
		end
		if count < 1 or count > #session.Manifest then
			return STATUS.BadControl, c
		end
		if count * 2 > stop - after then
			return STATUS.Truncated, c
		end
		local acks = table.create(count)
		c = after
		for i = 1, count do
			local slot, nextC = readVarUInt(b, c, stop, LENGTH_GROUPS)
			if slot == nil then
				return nextC, c
			end
			if nextC >= stop then
				return STATUS.Truncated, c
			end
			acks[i] = { Slot = slot, Status = readu8(b, nextC) }
			c = nextC + 1
		end
		return sibling("Server").OnDefineAck(rt, session, acks), c
	elseif ctrlType == CTRL.Resync then
		if c >= stop then
			return STATUS.Truncated, c
		end
		return sibling("Server").OnResync(rt, session, readu8(b, c), ctx.ArrivedAt), c + 1
	elseif ctrlType == CTRL.PhaseAsk then
		-- Clients can keep asking after a live switch to Timer. Accept requests in
		-- either ClientFlush mode. Only g.Phase answers them.
		local rx = session.RxR
		-- Off frames on R have no sequence number. Gate counts them and PHASE echoes
		-- the request token to identify the frame.
		local off = rt.Profile.Mode == MODE_OFF
		local seq = if off and rx ~= nil then rx.Last else ctx.Seq
		if rx == nil or rx.PhaseAsk == seq or ctx.Events ~= 1 then
			return STATUS.BadControl, c -- one request per frame in first position
		end
		if off then
			if c >= stop then
				return STATUS.Truncated, c
			end
			rx.PhaseToken = readu8(b, c)
			c += 1
		end
		rx.PhaseAsk = seq -- Gate answers after accepting the frame
		ctx.Events = 0 -- outside the event cap
		return OK, c
	end
	return STATUS.BadControl, c
end

local function clientControl(
	rt: Runtime,
	ctx: ParseContext,
	ctrlType: number,
	c: number,
	stop: number
): (number, number)
	local b = ctx.Reader.Buf
	local Client = sibling("Client")
	if ctrlType == CTRL.Rekey then
		if c + Const.RekeyBodyLength > stop then
			return STATUS.Truncated, c
		end
		local key = buffer.create(32)
		buffer.copy(key, 0, b, c + 1, 32)
		Client.OnRekey(rt, readu8(b, c), key, readu32(b, c + 33), readu32(b, c + 37))
		return OK, c + Const.RekeyBodyLength
	elseif ctrlType == CTRL.Defines then
		local count, after = readVarUInt(b, c, stop, LENGTH_GROUPS)
		if count == nil then
			return after, c
		end
		if count * 16 > stop - after then
			return STATUS.Malformed, c
		end
		local entries = table.create(count)
		c = after
		for i = 1, count do
			local entry, nextC = Registry.ReadEntry(b, c, stop)
			if entry == nil then
				return STATUS.Malformed, c
			end
			entries[i] = entry
			c = nextC
		end
		Client.OnDefines(rt, entries)
		return OK, c
	elseif ctrlType == CTRL.Live then
		local slot, after = readVarUInt(b, c, stop, LENGTH_GROUPS)
		if slot == nil then
			return after, c
		end
		if after + 9 > stop then
			return STATUS.Truncated, c
		end
		Client.OnLive(rt, slot, readu8(b, after), readu32(b, after + 1), readu32(b, after + 5))
		return OK, after + 9
	elseif ctrlType == CTRL.Rehello then
		if c + 1 > stop then
			return STATUS.Truncated, c
		end
		Client.OnRehello(rt, readu8(b, c))
		return OK, c + 1
	elseif ctrlType == CTRL.Quarantined then
		Client.OnQuarantined(rt)
		return OK, c
	elseif ctrlType == CTRL_REVOKE then
		local count, after = readVarUInt(b, c, stop, LENGTH_GROUPS)
		if count == nil then
			return after, c
		end
		if count < 1 or count > stop - after then
			return STATUS.Malformed, c
		end
		local slots = table.create(count)
		c = after
		for i = 1, count do
			local slot, nextC = readVarUInt(b, c, stop, LENGTH_GROUPS)
			if slot == nil then
				return nextC, c
			end
			slots[i] = slot
			c = nextC
		end
		Client.OnRevoke(rt, slots)
		return OK, c
	elseif ctrlType == CTRL_PHASE then
		if c + 5 > stop then
			return STATUS.Truncated, c
		end
		Client.OnPhase(rt, readu8(b, c), readu16(b, c + 1) + readu8(b, c + 3) * 65536, readu8(b, c + 4))
		return OK, c + 5
	end
	return STATUS.BadControl, c
end

@native
local function controlRecord(
	rt: Runtime,
	ctx: ParseContext,
	c: number,
	stop: number,
	broadcast: boolean
): (number, number)
	local lane = ctx.Lane
	if lane ~= "R" and lane ~= "B" then
		return STATUS.BadControl, c
	end
	local r = ctx.Reader
	if c >= stop then
		return STATUS.Truncated, c
	end
	local ctrlType = readu8(r.Buf, c)
	c += 1
	local server = rt.Realm == "Server"
	if server then
		if not (Const.CtrlC2S :: any)[ctrlType] then
			return STATUS.BadControl, c
		end
		local events = ctx.Events + 1
		ctx.Events = events
		if events > ctx.EventCap then
			return STATUS.TooManyEvents, c
		end
		local ps = ctx.Ps
		if ps ~= nil then
			uncharged(ps, 1, ctx.Now)
		end
	end
	if ctrlType == CTRL.Frag then
		return fragRecord(rt, ctx, c, stop, broadcast)
	elseif broadcast then
		return STATUS.BadControl, c -- only FRAG controls travel on B
	elseif ctrlType == CTRL.RpcRes or ctrlType == CTRL.RpcErr or ctrlType == CTRL.RpcCancel then
		local b = r.Buf
		local corr, after = readVarUInt(b, c, stop, LENGTH_GROUPS)
		if corr == nil then
			return after, c
		elseif ctrlType == CTRL.RpcCancel then
			sibling("Rpc").OnCancel(rt, ctx.Session, corr)
			return OK, after
		end
		local rpcStatus = RPC.Ok
		if ctrlType == CTRL.RpcErr then
			if after >= stop then
				return STATUS.Truncated, c
			end
			rpcStatus = readu8(b, after)
			if rpcStatus == RPC.Ok or rpcStatus > RPC.Closing then
				return STATUS.Malformed, c
			end
			after += 1
		end
		local lenRefs, bodyAt = readVarUInt(b, after, stop, LENGTH_GROUPS)
		if lenRefs == nil then
			return bodyAt, c
		end
		local len, refCount = lenRefs, 0
		if ctrlType == CTRL.RpcRes then
			len = lenRefs // 2
			if lenRefs % 2 == 1 then
				if bodyAt >= stop then
					return STATUS.Truncated, c
				end
				refCount = readu8(b, bodyAt)
				bodyAt += 1
				if refCount == 0 then
					return STATUS.Malformed, c
				end
			end
		end
		if bodyAt + len > stop then
			return STATUS.Truncated, c
		elseif r.RefCursor + refCount > r.RefCount then
			return STATUS.RefsShort, c
		end
		local status =
			sibling("Rpc").OnResponse(rt, ctx.Session, corr, rpcStatus, r, bodyAt, len, refCount, ctx.ArrivedAt)
		return status, bodyAt + len
	elseif server then
		return serverControl(rt, ctx, ctrlType, c, stop)
	end
	return clientControl(rt, ctx, ctrlType, c, stop)
end
oneUnicast = @native function(rt: Runtime, ctx: ParseContext, c: number, stop: number): (number, number)
	local r = ctx.Reader
	local recordStart = c
	local id, after = readVarUInt(r.Buf, c, stop, WIRE_ID_GROUPS)
	if id == nil then
		return after, c
	end
	if id == 0 then
		return controlRecord(rt, ctx, after, stop, false)
	end
	local ms = ctx.Members[decode(ctx.Ids, id)]
	if ms == nil then
		return STATUS.UnknownId, c
	end
	if not laneFits(ms, ctx.Lane) then
		return STATUS.WrongLane, c
	end
	return memberRecord(rt, ctx, ms, after, recordStart)
end

-- Unicast batches and runs ----------------------------------------------------
-- After [0][14], a BATCH carries [id][count]. A RUN carries only [id] after its control
-- prefix. Find the member, the first body and the number of bodies.
@native
local function batchHeader(
	ctx: ParseContext,
	c: number,
	stop: number,
	run: boolean
): (number, number, MemberState?, number)
	if ctx.Lane ~= "R" then
		return STATUS.BadControl, c, nil, 0
	end
	local b = ctx.Reader.Buf
	local id, after = readVarUInt(b, c, stop, WIRE_ID_GROUPS)
	if id == nil then
		return after, c, nil, 0
	elseif id == 0 then
		return STATUS.Malformed, c, nil, 0
	elseif after >= stop then
		return STATUS.Truncated, c, nil, 0
	end
	local count = if run then 0 else readu8(b, after)
	if count < 2 and not run then
		return STATUS.Malformed, c, nil, 0
	end
	local ms = ctx.Members[decode(ctx.Ids, id)]
	if ms == nil then
		return STATUS.UnknownId, c, nil, 0
	elseif not laneFits(ms, ctx.Lane) then
		return STATUS.WrongLane, c, nil, 0
	elseif run then
		local status
		status, count = Planes.Restore(ms.Record, ctx.Direction, b, after, stop)
		return status, after, ms, count
	end
	return OK, after + 1, ms, count
end

-- The first BATCH record refills the buckets. Recheck member identity, decoy and
-- acknowledgement between records because a strike handler can change them.
@native
local function batchRun(
	rt: Runtime,
	ctx: ParseContext,
	ms: MemberState,
	c: number,
	idLen: number,
	count: number
): (number, number, number)
	local record = ms.Record
	local delivery = record.Options.Delivery
	if isCall(rt, ms) or delivery == "Unordered" then
		-- Leave calls and Unordered events to memberRecord. It charges an Unordered
		-- event only after checking that its number is new.
		return OK, c, 0
	end
	local codec = (record.Payload :: any)[ctx.Direction]
	local r = ctx.Reader
	if not ctx.Server then
		if codec ~= nil and record.Delta == nil and LEAF_MODE[codec._EncodeMode] then
			local first, nextC =
				DispatchM.StageRun(rt, ms, nil, ctx.Lane, codec.Arity, count, codec.Decode, r, c, idLen)
			return OK, nextC, first
		end
		return OK, c, 0
	end
	local ps = ctx.Ps
	if ps == nil then
		return OK, c, 0
	end
	local member, bank = ps.PerMember[ms], ps :: any
	local cost = record.Options.Cost
	local cap = ctx.EventCap
	local session, ds = ctx.Session, ms.Define
	local first = 0
	if
		codec ~= nil
		and LEAF_MODE[codec._EncodeMode]
		and r.TicketN == 0
		and not ms.Decoy
		and ackState(rt, ctx, ms) == OK
	then
		-- Built-in decoders cannot change admission state. Charge only the successfully
		-- decoded prefix.
		local staged, tokens, left = ctx.Events, bank[EVENTS + 1], if member ~= nil then member.Tokens else math.huge
		local n = 0
		while n < count and staged + n < cap and left >= 1 and tokens >= cost do
			left -= 1
			tokens -= cost
			n += 1
		end
		first, c = DispatchM.StageRun(rt, ms, ctx.Player, ctx.Lane, codec.Arity, n, codec.Decode, r, c, idLen)
		if first < n then
			tokens, left = bank[EVENTS + 1], if member ~= nil then member.Tokens else math.huge
			for _ = 1, first do
				left -= 1
				tokens -= cost
			end
		end
		ctx.Events = staged + first
		bank[EVENTS + 1] = tokens
		if member ~= nil then
			member.Tokens = left
		end
	end
	for taken = first, count - 1 do
		local slot = session.SlotOf[ds]
		if
			ms.Decoy
			or ms.Record ~= record
			or slot == nil
			or session.Acks[slot] ~= 0
			or session.RevokedAt[ds] ~= nil
			or ctx.Events >= cap
			or (member ~= nil and member.Tokens < 1)
			or bank[EVENTS + 1] < cost
		then
			return OK, c, taken
		end
		ctx.Events += 1
		if member ~= nil then
			member.Tokens -= 1
		end
		bank[EVENTS + 1] -= cost
		local status, nextC = memberRecord(rt, ctx, ms, c, c - idLen, true)
		if status ~= OK then
			return status, nextC, taken
		end
		c = nextC
	end
	return OK, c, count
end

-- Each body of a BATCH or a RUN counts and dispatches as a separate [id][body] record.
parseUnicast = @native function(rt: Runtime, ctx: ParseContext, start: number, stop: number): number
	local r = ctx.Reader
	local c = start
	while c < stop do
		local b = r.Buf
		local first = readu8(b, c)
		if first == 0 and c + 1 < stop and (readu8(b, c + 1) == CTRL_BATCH or readu8(b, c + 1) == CTRL_RUN) then
			local run = readu8(b, c + 1) == CTRL_RUN
			local status, bodyAt, ms, count = batchHeader(ctx, c + 2, stop, run)
			if status ~= OK then
				return status
			end
			local idLen = bodyAt - c - (if run then 2 else 3)
			c = bodyAt
			local done = 0
			while done < count do
				local nextC
				status, nextC = memberRecord(rt, ctx, ms :: MemberState, c, c - idLen)
				if status ~= OK then
					return status
				end
				c = nextC
				done += 1
				if done == 1 then
					local taken
					status, c, taken = batchRun(rt, ctx, ms :: MemberState, c, idLen, count - 1)
					if status ~= OK then
						return status
					end
					done += taken
				end
			end
		elseif first == 0 or first >= 0x80 then
			local status, nextC = oneUnicast(rt, ctx, c, stop)
			if status ~= OK then
				return status
			end
			if nextC < stop and first ~= 0 and not ctx.Server and readu8(b, nextC) == first then
				nextC = sameRecords(rt, ctx, c, nextC, stop)
			end
			c = nextC
		else
			-- A one-byte ID needs neither oneUnicast nor readVarUInt.
			local ms = ctx.Members[decode(ctx.Ids, first)]
			if ms == nil then
				return STATUS.UnknownId
			elseif not laneFits(ms, ctx.Lane) then
				return STATUS.WrongLane
			end
			local status, nextC = memberRecord(rt, ctx, ms, c + 1, c)
			if status ~= OK then
				return status
			end
			if nextC < stop and not ctx.Server and readu8(b, nextC) == first then
				nextC = sameRecords(rt, ctx, c, nextC, stop)
			end
			c = nextC
		end
	end
	return OK
end
-- Gate broadcast delivery on this definition's LIVE boundary.
@native
local function live(ds: Shapes.DefineState, ctx: ParseContext): boolean
	if not ds.Live or ds.Mismatch then
		return false
	end
	if ctx.Epoch ~= ds.LiveEpoch then
		return true
	end
	local threshold = if ctx.Lane == "B" then ds.LiveBSeq else ds.LiveVSeq
	return (ctx.Seq or 0) > threshold
end

-- Broadcast batches -----------------------------------------------------------
-- An outer length and reference count let the receiver skip an unknown member in one
-- step. A V batch uses [0][lenRefs][refCount?][14][id][count][bodies].
@native
local function batchBroadcast(
	rt: Runtime,
	ctx: ParseContext,
	c: number,
	bodyAt: number,
	bodyEnd: number,
	refStart: number,
	refCount: number,
	rows: boolean
): (number, number)
	if ctx.Nested.Frag or ctx.Lane ~= "V" then
		return STATUS.BadControl, c
	end
	local r = ctx.Reader
	local b = r.Buf
	local id, afterId = readVarUInt(b, bodyAt, bodyEnd, WIRE_ID_GROUPS)
	if id == nil then
		return afterId, c
	elseif id == 0 then
		return STATUS.Malformed, c
	elseif afterId >= bodyEnd then
		return STATUS.Truncated, c
	end
	local count = readu8(b, afterId)
	if count < (if rows then 1 else 2) then
		return STATUS.Malformed, c
	end
	local ms = ctx.Members[decode(ctx.Ids, id)]
	if ms == nil or not live(ms.Define, ctx) then
		r.RefCursor = refStart + refCount
		return OK, bodyEnd
	elseif not laneFits(ms, ctx.Lane) then
		return STATUS.WrongLane, c
	end
	local idLen, elemAt, limit = afterId - bodyAt, afterId + 1, r.Limit
	local codec = not ctx.Server
		and refCount == 0
		and ms.Record.Delta == nil
		and not isCall(rt, ms)
		and (ms.Record.Payload :: any)[ctx.Direction]
	local field: RowKey.RowKey? = nil
	local before, keySize, first, passed, span, present = 0, 0, 0, -1, count, 0
	-- Track the current bitmap byte and the key offset of its first bit.
	local bits, passedBy, presentEnd = 0, -8, 0
	if rows then
		if codec then
			field = RowKey.Of(codec, ms.Record.Options.LatestKey)
		end
		local gaps, afterGaps = readVarUInt(b, elemAt, bodyEnd, LENGTH_GROUPS)
		if field == nil or gaps == nil then
			return STATUS.Malformed, c
		end
		before, keySize = field.At, field.Size
		first, span, present, elemAt = RowKey.Header(field, b, afterGaps, gaps, count, bodyEnd)
		if first < 0 then
			return STATUS.Malformed, c
		end
		presentEnd = elemAt - keySize
	end
	r.Limit = bodyEnd
	if codec and LEAF_MODE[codec._EncodeMode] then
		local isLatest = ms.Record.Options.Delivery == "Latest"
		local dgm: any = if isLatest then sibling("Datagram") else nil
		local accept: any = if dgm ~= nil then dgm.AcceptLatest else nil
		local player, lane, seq, arity = ctx.Player, ctx.Lane, if ctx.Retired then -1 else ctx.Seq or 0, codec.Arity
		local decodeFn = codec.Decode
		local dState: any = (rt.Sched :: any).Dispatch
		local stage: { any } = dState.Staged
		local count0: number = dState.Count
		local lastMark = -1
		local stride = HEADER + arity
		local eventV = EVENT_V
		for _ = 1, count do
			if field ~= nil then
				if present > 0 then
					while bits == 0 and present < presentEnd do
						bits = readu8(b, present)
						present += 1
						passedBy += 8
					end
					if bits == 0 then -- fewer keys than rows
						break
					end
					passed = passedBy + countrz(bits)
					bits = band(bits, bits - 1)
				else
					passed += 1
				end
				-- The previous row is already decoded. Borrow its last bytes to make
				-- room for this row's key.
				local from = elemAt - keySize
				if before > 0 then
					buffer.copy(b, from, b, elemAt, before)
				end
				if keySize == 2 then
					writeu16(b, from + before, first + passed)
				else
					RowKey.Write(b, from + before, keySize, first + passed)
				end
				elemAt = from
			end
			local mark = count0
			local at = mark + EVENT_ARGS
			local heap = r.HeapUsed
			r.FailStatus = 0
			local status, nextC = decodeFn(r, elemAt, stage, at)
			if status == OK and r.FailStatus ~= 0 then
				status = r.FailStatus
			end
			if status ~= OK then
				for ai = 0, arity - 1 do
					stage[at + ai] = nil
				end
				dState.Count = count0
				if lastMark >= 0 then
					dState.Last = lastMark
				end
				if Const.StatusClass(status) == "Structural" or status == STATUS.DecodeBudget then
					r.Limit = limit
					return status, c
				end
				Cold.RecordFailure(rt, ctx, ms, status)
			else
				if accept ~= nil and not (accept :: any)(rt, lane, ms, player, latestKey(ms, stage, at), seq) then
					for ai = 0, arity - 1 do
						stage[at + ai] = nil
					end
					Stats.Drop(rt, ms, "LatestOlder", player)
				else
					stage[mark + 1] = eventV
					stage[mark + 2] = ms
					stage[mark + 3] = player
					stage[mark + 4] = nextC - elemAt + idLen
					stage[mark + 5] = arity
					stage[mark + 6] = r.HeapUsed - heap
					count0 = mark + stride
					lastMark = mark
				end
			end
			elemAt = nextC
		end
		dState.Count = count0
		if lastMark >= 0 then
			dState.Last = lastMark
		end
	else
		for _ = 1, count do
			local status, nextC = memberRecord(rt, ctx, ms, elemAt, elemAt - idLen)
			if status ~= OK then
				r.Limit = limit
				return status, c
			end
			elemAt = nextC
		end
	end
	r.Limit = limit
	if elemAt ~= bodyEnd or r.RefCursor ~= refStart + refCount or (field ~= nil and passed ~= span - 1) then
		return STATUS.Malformed, c
	end
	return OK, bodyEnd
end

oneBroadcast = @native function(rt: Runtime, ctx: ParseContext, c: number, stop: number): (number, number)
	local r = ctx.Reader
	local b = r.Buf
	local recordStart = c
	-- Read single-byte IDs and lengths inline. Let readVarUInt diagnose a missing or
	-- invalid value using 0x80 as the fallback.
	local id, afterId = if c < stop then readu8(b, c) else 0x80, c + 1
	if id >= 0x80 then
		local wide, after = readVarUInt(b, c, stop, WIRE_ID_GROUPS)
		if wide == nil then
			return after, c
		end
		id, afterId = wide, after
	end
	local lenRefs, afterLen = if afterId < stop then readu8(b, afterId) else 0x80, afterId + 1
	if lenRefs >= 0x80 then
		local wide, after = readVarUInt(b, afterId, stop, LENGTH_GROUPS)
		if wide == nil then
			return after, c
		end
		lenRefs, afterLen = wide, after
	end
	local bodyAt = afterLen
	local refCount = 0
	if lenRefs % 2 == 1 then
		if bodyAt >= stop then
			return STATUS.Truncated, c
		end
		refCount = readu8(b, bodyAt)
		bodyAt += 1
		if refCount == 0 then
			return STATUS.Malformed, c
		end
	end
	local bodyEnd = bodyAt + lenRefs // 2
	if bodyEnd > stop then
		return STATUS.Truncated, c
	end
	local refStart = r.RefCursor
	if refStart + refCount > r.RefCount then
		return STATUS.RefsShort, c
	end
	if id == 0 then
		local control = if bodyAt < bodyEnd then readu8(b, bodyAt) else 0
		if control == CTRL_BATCH or control == CTRL_ROWS then
			return batchBroadcast(rt, ctx, c, bodyAt + 1, bodyEnd, refStart, refCount, control == CTRL_ROWS)
		end
		if refCount ~= 0 then
			return STATUS.Malformed, c
		end
		local limit = r.Limit
		r.Limit = bodyEnd
		local status, nextC = controlRecord(rt, ctx, bodyAt, bodyEnd, true)
		r.Limit = limit
		if status ~= OK then
			return status, c
		end
		if nextC ~= bodyEnd then
			return STATUS.Malformed, c
		end
		return OK, bodyEnd
	end
	local ms = ctx.Members[decode(ctx.Ids, id)]
	if ms == nil or not live(ms.Define, ctx) then
		-- Skip refs too when the definition is not acked or live.
		r.RefCursor = refStart + refCount
		return OK, bodyEnd
	end
	if not laneFits(ms, ctx.Lane) then
		return STATUS.WrongLane, c
	end
	local limit = r.Limit
	r.Limit = bodyEnd
	local status, nextC = memberRecord(rt, ctx, ms, bodyAt, recordStart)
	r.Limit = limit
	if status ~= OK then
		return status, c
	end
	if nextC ~= bodyEnd or r.RefCursor ~= refStart + refCount then
		return STATUS.Malformed, c
	end
	return OK, bodyEnd
end

-- Consecutive records ---------------------------------------------------------
-- Consecutive records for one member use [id][body] or [id][len][body] on broadcast.
-- Stop before a different ID or a body that does not match its length. The ordinary
-- parser retries that record, so this loop must never run callbacks.
sameRecords = @native function(rt: Runtime, ctx: ParseContext, first: number, c: number, stop: number): number
	local r, b = ctx.Reader, ctx.Reader.Buf
	local id, afterId = readVarUInt(b, first, stop, WIRE_ID_GROUPS)
	local ms = ctx.Members[decode(ctx.Ids, id :: number)]
	local broadcast, idLen = ctx.Broadcast, afterId - first
	if ms == nil or idLen > 2 or (broadcast and not live(ms.Define, ctx)) then
		return c
	end
	local record = ms.Record
	local codec, delivery = (record.Payload :: any)[ctx.Direction], record.Options.Delivery
	if codec == nil or record.Delta ~= nil or not LEAF_MODE[codec._EncodeMode] or delivery == "Unordered" then
		return c
	end
	local lane, seq = ctx.Lane, if ctx.Retired then -1 else ctx.Seq or 0
	local accept: any, heard: any, field: string? = nil, nil, nil
	if delivery == "Latest" then
		accept = sibling("Datagram").AcceptLatest
		local root = ms.LatestRx
		heard, field = if root ~= nil then root[lane] else nil, record.Options.LatestKey
	end
	local id0, id1 = readu8(b, first), if idLen == 2 then readu8(b, first + 1) else 0
	local decodeFn, arity, kind = codec.Decode, codec.Arity, EVENT_KIND[lane]
	local state = (rt.Sched :: any).Dispatch
	local stage: { any }, mark = state.Staged, state.Count
	while c + idLen < stop and readu8(b, c) == id0 and (idLen == 1 or readu8(b, c + 1) == id1) do
		local bodyAt, bodyEnd = c + idLen, -1
		if broadcast then
			local lenRefs = readu8(b, bodyAt)
			bodyAt += 1
			bodyEnd = bodyAt + lenRefs // 2
			if lenRefs >= 0x80 or lenRefs % 2 == 1 or bodyEnd > stop then
				break
			end
		end
		local at, heap = mark + EVENT_ARGS, r.HeapUsed
		r.FailStatus = 0
		local status, nextC = decodeFn(r, bodyAt, stage, at)
		local taken = true
		if status ~= OK or r.FailStatus ~= OK or (broadcast and nextC ~= bodyEnd) then
			r.HeapUsed = heap
			nextC, taken = -1, false
		elseif accept ~= nil then
			-- Apply AcceptLatest inline for a known key.
			local value = stage[at]
			local key = if field ~= nil and type(value) == "table" then value[field] else nil
			local last = if heard ~= nil and key ~= nil then heard[key] else nil
			if last ~= nil and last < seq then
				heard[key] = seq
			elseif not (accept :: any)(rt, lane, ms, nil, key, seq) then
				Stats.Drop(rt, ms, "LatestOlder", nil)
				taken = false
			end
		end
		if taken then
			stage[mark + 1] = kind
			stage[mark + 2] = ms
			stage[mark + 3] = nil
			stage[mark + 4] = nextC - c
			stage[mark + 5] = arity
			stage[mark + 6] = r.HeapUsed - heap
			state.Last = mark
			mark += HEADER + arity
			state.Count = mark
		else
			for i = at, at + arity - 1 do
				stage[i] = nil
			end
			if nextC < 0 then
				break
			end
		end
		c = nextC
	end
	return c
end

parseBroadcast = @native function(rt: Runtime, ctx: ParseContext, start: number, stop: number): number
	local b = ctx.Reader.Buf
	local c = start
	while c < stop do
		local status, nextC = oneBroadcast(rt, ctx, c, stop)
		if status ~= OK then
			return status
		end
		if nextC < stop and readu8(b, c) ~= 0 and readu8(b, nextC) == readu8(b, c) then
			nextC = sameRecords(rt, ctx, c, nextC, stop)
		end
		c = nextC
	end
	return OK
end

-- A single-record B frame gives its record every reference and all bytes to the frame
-- end. Control records cannot use this form.
@native
local function parseSingle(rt: Runtime, ctx: ParseContext, start: number, stop: number): number
	local r = ctx.Reader
	local id, bodyAt = if start < stop then readu8(r.Buf, start) else 0x80, start + 1
	if id >= 0x80 then -- same fallback as oneBroadcast
		local wide, after = readVarUInt(r.Buf, start, stop, WIRE_ID_GROUPS)
		if wide == nil then
			return after
		end
		id, bodyAt = wide, after
	end
	if id == 0 then
		return STATUS.Malformed
	end
	local ms = ctx.Members[decode(ctx.Ids, id)]
	if ms == nil or not live(ms.Define, ctx) then
		r.RefCursor = r.RefCount
		return OK
	end
	if not laneFits(ms, ctx.Lane) then
		return STATUS.WrongLane
	end
	local status, nextC = memberRecord(rt, ctx, ms, bodyAt, start)
	if status ~= OK then
		return status
	end
	return if nextC == stop then OK else STATUS.Malformed
end
@native
function Records.DropReassembly(rt: Runtime, session: any): ()
	Cold.DropReassembly(rt, session, false)
	Cold.DropReassembly(rt, session, true)
end

--- Each Heartbeat releases memory for expired server reassemblies without striking the
--- player.
function Records.ExpireReassembly(rt: Runtime, now: number): ()
	local open = rt.ReasmOpen
	if open == nil then
		return
	end
	local soonest = math.huge
	for session in open do
		local re = session.Reasm
		if re == nil or rt.Sessions[session.Player] ~= session then
			open[session] = nil
		elseif Frag.Expired(re, now) then
			Cold.Abandon(rt, session)
		else
			soonest = math.min(soonest, Frag.ExpiresAt(re))
		end
	end
	Wake.At(rt, soonest) -- new chunks can only delay expiry
end

local function link()
	local D = sibling("Dispatch")
	EVENT_ARGS, CALL_ARGS, BYTES_AT, HEAP_AT, EVENT_V, HEADER =
		D.EventArgs, D.CallArgs, D.BytesAt, D.HeapAt, D.EventV, D.Header
	EVENT_KIND = D.EventKind
	DispatchM = D
	BucketM = sibling("Bucket")
	BankM = sibling("Bank")
end

-- Frame parsing ---------------------------------------------------------------
--- Gate supplies the frame context on the server. Other callers initialise it here.
@native
function Records.Parse(rt: Runtime, ctx: ParseContext, start: number, stop: number): number
	local r = ctx.Reader
	if DispatchM == nil then
		link()
	end
	if not ctx.Preset then
		local server = rt.Realm == "Server"
		ctx.Server = server
		ctx.Members = Registry.IdMap(rt, ctx.Direction)
		if server then
			local at = ctx.ArrivedAt
			ctx.Now = if at ~= nil then at else rt.Clock.Now()
			ctx.EventCap = rt.Config.Server.Limits.EventsPerFrame
			ctx.Ps = rt.PlayerStates[ctx.Player]
			if ctx.Lane == "R" and ctx.Session.State == "Await" then
				-- Require CONFIRM before accepting any other record after Welcome.
				local b = r.Buf
				if start + 1 >= stop or readu8(b, start) ~= 0 or readu8(b, start + 1) ~= CTRL.Confirm then
					return STATUS.NoConfirm
				end
			end
		end
	end
	local raced = ctx.Raced
	if raced ~= nil and raced[1] ~= nil then
		table.clear(raced)
	end
	local status = if not ctx.Broadcast
		then parseUnicast(rt, ctx, start, stop)
		elseif ctx.Single then parseSingle(rt, ctx, start, stop)
		else parseBroadcast(rt, ctx, start, stop)
	if status ~= OK then
		return status
	end
	if r.RefCursor ~= r.RefCount then
		return STATUS.LeftoverRefs
	end
	raced = ctx.Raced
	if raced ~= nil and raced[1] ~= nil then
		local Datagram = sibling("Datagram")
		for i = 1, #raced, 2 do
			Datagram.AcceptUnordered(rt, ctx.Lane, raced[i], ctx.Player, raced[i + 1], true)
		end
	end
	return OK
end

return Records
