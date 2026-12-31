--!native
--!optimize 2
--!strict
-- Stream isolates encoders and lends scratch streams to individual coroutines. Nested
-- sends commit before their caller. A failed encode preserves committed bytes, refs
-- and budgets.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Writer = require(script.Parent.Parent.Codec.Writer)
local Ids = require(script.Parent.Parent.Wire.Ids)
local Wake = require(script.Parent.Wake)

type Stream = Shapes.Stream

local readu8 = buffer.readu8
local writeu8 = buffer.writeu8
local writeu32 = buffer.writeu32
local bcopy = buffer.copy

local INITIAL = Defaults.Caps.StreamInitialBytes
local SHRINK_WINDOW = Defaults.Caps.StreamShrinkWindow
local WATCHDOG_EVERY = Defaults.Caps.WatchdogEveryFires
local ENCODE_FAIL = Const.Status.EncodeFail
local CEILING = Writer.GenericCeiling
local CEILING_MIN = Const.Wire.GenericCeilingMin
local WIRE_MAX_REL = Const.Wire.MaxRelFrame
local CTRL_BATCH = Const.Ctrl.Batch
local RPC_RES = Const.Ctrl.RpcRes
-- A writer can reserve four bytes for a string or buffer length already counted as at
-- least one byte in the body.
local STRUCT_RESERVE = 3
local BATCH_MAX = Const.Wire.BatchMax
local PRIO_LOW, PRIO_NORMAL, PRIO_HIGH = Const.Prio.Low, Const.Prio.Normal, Const.Prio.High
local PACK_HDR = 8
-- Stream.Shrink can compact a queue that never empties once this many sent bytes
-- precede the pending records.
local COMPACT_AT = 65536

local Stream = {}

Stream.Ceiling = CEILING
-- Unsigned LEB128 ids fit in 14 bits and lengths in 28.
local function varLen(n: number): number
	if n < 0x80 then
		return 1
	elseif n < 0x4000 then
		return 2
	elseif n < 0x200000 then
		return 3
	end
	return 4
end

local function writeVar(b: buffer, c: number, n: number): number
	while n >= 0x80 do
		writeu8(b, c, n % 0x80 + 0x80)
		n = n // 0x80
		c += 1
	end
	writeu8(b, c, n)
	return c + 1
end

-- Read only committed varints written by writeVar. This reader assumes trusted input.
local function readVar(b: buffer, c: number): (number, number)
	local n, scale = 0, 1
	while true do
		local byte = readu8(b, c)
		c += 1
		if byte < 0x80 then
			return n + byte * scale, c
		end
		n += (byte - 0x80) * scale
		scale *= 0x80
	end
end

Stream.VarLen = varLen
Stream.ReadVar = readVar
Stream.WriteVar = writeVar
function Stream.New(cap: number?): Stream
	return Writer.NewStream(cap or INITIAL)
end

-- Release Instance refs. Stale numbers beyond Count are harmless.
local function clear(s: Stream): ()
	if s._PackMs ~= nil then
		s._PackMs = nil
	else
		local refs = s.Refs
		for i = 1, math.max(s.RefN, s.RefCommitted) do
			refs[i] = nil
		end
		local members = s.Member
		for k = 1, s.Count do
			members[k] = nil
		end
	end
	s.N = 0
	s.RefN = 0
	s.RefCommitted = 0
	s.Count = 0
	s.Head = 1
	s.HeadOff = 0
	s.HeadRef = 0
	s.Heap = 0
	s.GenericLeft = CEILING
end

local function ensure(s: Stream, need: number, used: number): buffer
	if need > s.Cap then
		return Writer.Grow(s, need, used)
	end
	return s.Buf
end

-- AppendPacked or a client's Fire can store Count bodies of one member at HeadOff
-- with a shared _PackPrio and _PackBorn. To restore individual records, move the
-- bodies to the end of the record span first so adding ids cannot overwrite an unread
-- body.
local function materialize(s: Stream): ()
	local ms = s._PackMs
	if ms == nil then
		return
	end
	s._PackMs = nil
	local n, wire, body = s.Count, s._PackWire :: number, s._PackBody :: number
	local rec = varLen(wire) + body
	local total = n * rec
	local b = ensure(s, math.max(total, s.N), s.N)
	local from = total - n * body
	bcopy(b, from, b, s.HeadOff, n * body)
	local prio, frame = s._PackPrio, s._PackBorn
	local ends, refEnds, prios, born, members, gens = s.Ends, s.RefEnds, s.Prio, s.Born, s.Member, s.Gen
	for k = 1, n do
		bcopy(b, writeVar(b, (k - 1) * rec, wire), b, from, body)
		from += body
		ends[k], refEnds[k], prios[k], born[k], members[k], gens[k] = k * rec, 0, prio, frame, ms, 0
	end
	s.N = total
	if total > s.Hwm then
		s.Hwm = total
	end
	s.Head = 1
	s.HeadOff = 0
	s.HeadRef = 0
end
Stream.Materialize = materialize

--- Returns unsent bytes and record count. A partially sent head counts as one record
--- but contributes only its remaining bytes.
function Stream.Pending(s: Stream): (number, number)
	if s._PackMs ~= nil then
		return s.Count * (varLen(s._PackWire :: number) + (s._PackBody :: number)), s.Count
	end
	if s.Count < s.Head then
		return 0, 0
	end
	return s.N - s.HeadOff, s.Count - s.Head + 1
end

function Stream.Start(s: Stream, k: number): number
	return if k == 1 then 0 else s.Ends[k - 1]
end

function Stream.RefStart(s: Stream, k: number): number
	return if k == 1 then 0 else s.RefEnds[k - 1]
end

function Stream.IdLength(s: Stream, k: number): number
	local start = if k == 1 then 0 else s.Ends[k - 1]
	local _, c = readVar(s.Buf, start)
	return c - start
end

local disturb: (s: Stream) -> ()

-- A queue that never empties never clears its sent bytes, refs or record entries.
-- Move pending records to the front once sent bytes reach COMPACT_AT and at least
-- half the used space. Preserve the offset of a fragment in flight.
local function compact(s: Stream): ()
	if s._PackMs ~= nil or s.Count < s.Head then
		return
	end
	local from = s.Ends[s.Head - 1]
	if from < COMPACT_AT or from * 2 < s.N then
		return
	end
	disturb(s)
	local head, count = s.Head, s.Count
	local ends, refEnds = s.Ends, s.RefEnds
	local refFrom = refEnds[head - 1]
	local n = s.N - from
	bcopy(s.Buf, 0, s.Buf, from, n)
	local refs = s.Refs
	local refN = s.RefCommitted - refFrom
	table.move(refs, refFrom + 1, s.RefCommitted, 1, refs)
	for i = refN + 1, math.max(s.RefN, s.RefCommitted) do
		refs[i] = nil
	end
	local prio, born, members, gens = s.Prio, s.Born, s.Member, s.Gen
	local live = count - head + 1
	for k = 1, live do
		local old = head + k - 1
		ends[k], refEnds[k] = ends[old] - from, refEnds[old] - refFrom
		prio[k], born[k], members[k], gens[k] = prio[old], born[old], members[old], gens[old]
	end
	for k = live + 1, count do
		ends[k], refEnds[k], prio[k], born[k], members[k], gens[k] = nil, nil, nil, nil, nil, nil
	end
	s.Head, s.HeadOff, s.HeadRef = 1, s.HeadOff - from, 0
	s.Count, s.N, s.RefCommitted, s.RefN = live, n, refN, refN
end

--- Shrinks the buffer after sustained low use without losing pending bytes. Call
--- between flushes when no record indices are in use. Set pinned to preserve indices
--- still held by the owner, such as those for canonical Bulk records.
function Stream.Shrink(s: Stream, now: number, pinned: boolean?): ()
	if s.HeadOff >= COMPACT_AT and s.Head > 1 and not pinned then
		compact(s)
	end
	if now - s.HwmAt < SHRINK_WINDOW then
		return
	end
	if s._PackMs ~= nil then
		materialize(s)
	end
	disturb(s)
	local cap = s.Cap
	local hwm = math.max(s.Hwm, s.N)
	if cap > INITIAL and hwm < cap // 4 then
		local target = math.max(INITIAL, 2 * hwm, s.N)
		local b = buffer.create(target)
		if s.N > 0 then
			bcopy(b, 0, s.Buf, 0, s.N)
		end
		s.Buf = b
		s.Cap = target
	end
	s.Hwm = s.N
	s.HwmAt = now
end

-- LastBytes counts only the last append's own bytes, excluding nested records.
Stream.LastBytes = 0
Stream.LastError = nil :: any

-- Commit bytes [N, c) and refs (RefCommitted, RefN] as record Count + 1 with its
-- generic charge.
local function commit(s: Stream, c: number, prio: number, member: any, frame: number, gen: number)
	s.N = c
	if c > s.Hwm then
		s.Hwm = c
	end
	local refN = s.RefN
	s.RefCommitted = refN
	local k = s.Count + 1
	s.Count = k
	s.Ends[k] = c
	s.RefEnds[k] = refN
	s.Prio[k] = prio
	s.Born[k] = frame
	s.Member[k] = member
	s.Gen[k] = gen
end

function Stream.Charge(s: Stream, k: number): number
	return s.Gen[k] or 0
end

function Stream.Charged(s: Stream, from: number?): number
	local gen = s.Gen
	local total = 0
	for k = from or 1, s.Count do
		total += gen[k] or 0
	end
	return total
end

function Stream.AddCharge(s: Stream, gen: number): ()
	local k = s.Count
	if gen > 0 and k > 0 then
		s.Gen[k] = (s.Gen[k] or 0) + gen
	end
end

--- Both peers enforce the server's generic frame ceiling. Before Welcome the client
--- uses the protocol maximum.
function Stream.FrameCeiling(rt: any): number
	local maxRel = WIRE_MAX_REL
	if rt.Realm == "Server" then
		maxRel = rt.Config.Server.Limits.MaxRelFrame
	else
		local cs = rt.Client
		local limits = if cs ~= nil then cs.Limits else nil
		if limits ~= nil then
			maxRel = limits.MaxRelFrame
		end
	end
	return math.max(CEILING_MIN, 16 * maxRel)
end
local function copyRefs(s: Stream, refs: { any }?, from: number, refN: number)
	local base = s.RefCommitted
	if refs ~= nil and refN > 0 then
		local dst = s.Refs
		for i = 1, refN do
			dst[base + i] = refs[from + i]
		end
	end
	s.RefN = base + refN
end

local function copyRange(
	src: Stream,
	k: number,
	skip: number,
	dst: Stream,
	wireId: number?,
	prio: number?,
	member: any,
	frame: number
): ()
	local start = (if k == 1 then 0 else src.Ends[k - 1]) + skip
	local stop = src.Ends[k]
	local r0 = if k == 1 then 0 else src.RefEnds[k - 1]
	local refN = src.RefEnds[k] - r0
	local len = stop - start
	local c = dst.N
	local b = ensure(dst, c + 4 + len, c)
	if wireId ~= nil then
		c = writeVar(b, c, wireId)
	end
	bcopy(b, c, src.Buf, start, len)
	dst.RefN = dst.RefCommitted
	copyRefs(dst, src.Refs, r0, refN)
	commit(dst, c + len, prio or src.Prio[k], if member ~= nil then member else src.Member[k], frame, src.Gen[k] or 0)
end

-- Nested sends ----------------------------------------------------------------
-- Each busy encoder diverts nested sends to a side stream for its level. If an
-- abandoned encoder resumes, releasedAt identifies it.
local busy: { Stream } = {}
local busyN = 0
-- A face's direct Fire checks busyN here because it cannot write during an encode.
local busyFlag = { 0 }
Stream.Busy = busyFlag
local sides: { Stream } = {}
-- An abandoned writer can still resume. Keep its mutable refs and budget private.
local writers: { Stream } = {}
local diverted = 0
local releasedAt: { number } = {}
-- Limit recursive converters before they reach the C stack limit.
local MAX_NESTED = Const.Wire.SendDepth
Stream.MaxNested = MAX_NESTED
local ENCODE_NESTED = Const.Status.EncodeNested
local ENCODE_YIELDED = Const.Status.EncodeYielded

-- A side stream can itself be busy at a deeper level. Follow each diversion in turn.
local function divert(s: Stream): Stream
	for level = 1, busyN do
		if busy[level] == s then
			local side = sides[level]
			if side == nil then
				side = Stream.New(INITIAL)
				sides[level] = side
			end
			s = side
			diverted += 1
		end
	end
	return s
end

--- Gives external writers such as Rpc a stream with no active encoder or packed run.
function Stream.Target(s: Stream): Stream
	if busyN ~= 0 then
		s = divert(s)
	end
	if s._PackMs ~= nil then
		materialize(s)
	end
	return s
end

function Stream.Encoding(): number
	return busyN
end

-- Filtering an unsent call must wait for active writers and any nested records they
-- diverted.
local deferred: { () -> () }? = nil
function Stream.AfterEncoding(callback: () -> ()): ()
	if busyN == 0 then
		callback()
		return
	end
	local list = deferred or {}
	table.insert(list, callback)
	deferred = list
	diverted += 1 -- force active writers through nestedEnd
end

local function runDeferred()
	local list = deferred
	if busyN == 0 and list ~= nil then
		deferred = nil
		for _, callback in list do
			callback()
		end
	end
end

-- A resumed encoder must be able to change only its private state. Detach committed
-- buffers and refs from the innermost encoder outwards and copy back completed nested
-- records.
local function release(from: number)
	if from > busyN then
		return
	end
	diverted += 1
	local at = diverted
	for level = busyN, from, -1 do
		releasedAt[level] = at
		local s = busy[level]
		busy[level] = nil
		if s ~= nil then
			local detached = buffer.create(s.Cap)
			bcopy(detached, 0, s.Buf, 0, s.N)
			s.Buf = detached
			local refs = table.create(s.RefCommitted)
			table.move(s.Refs, 1, s.RefCommitted, 1, refs)
			s.Refs = refs
			s.RefN = s.RefCommitted
			writers[level] = nil
			local side = sides[level]
			if side ~= nil and side.Count > 0 then
				local born = side.Born
				for k = 1, side.Count do
					copyRange(side, k, 0, s, nil, nil, nil, born[k])
				end
				clear(side)
			end
		end
	end
	busyN = from - 1
	busyFlag[1] = busyN
	runDeferred()
end

-- Before resetting a stream, abandon its encoder and all deeper encoders so none can
-- write to live bytes.
local abandonLeases: () -> ()
disturb = function(s: Stream)
	for level = 1, busyN do
		if busy[level] == s then
			release(level)
			return
		end
	end
end

function Stream.Clear(s: Stream): ()
	if busyN ~= 0 then
		disturb(s)
	end
	clear(s)
end

function Stream.Disturb(s: Stream): ()
	if busyN ~= 0 then
		disturb(s)
	end
end

--- Every encode still open at Heartbeat has yielded. Releases those encoders so later
--- sends stop being diverted. Their callers may never return, so the pool gives up
--- the leased streams. A caller that resumes has nothing to return to the pool.
function Stream.Settle(): number
	local released = busyN
	release(1)
	if released > 0 then
		abandonLeases()
	end
	return released
end

-- The outer record must follow completed nested records. Put it last in the side
-- stream and copy everything back without callbacks. The original s.N still holds
-- because a reset would have abandoned this level.
local function splice(s: Stream, level: number, nc: number?, prio: number, member: any, frame: number, gen: number)
	local side = sides[level]
	if side == nil or side.Count == 0 then
		if nc ~= nil then
			Stream.LastBytes = nc - s.N
			commit(s, nc, prio, member, frame, gen)
		end
		return
	end
	local len = 0
	if nc ~= nil then
		local start = s.N
		len = nc - start
		local at = side.N
		local b = ensure(side, at + len, at)
		bcopy(b, at, s.Buf, start, len)
		side.RefN = side.RefCommitted
		local from = s.RefCommitted
		copyRefs(side, s.Refs, from, s.RefN - from)
		commit(side, at + len, prio, member, frame, gen)
	end
	s.RefN = s.RefCommitted
	local born = side.Born
	for k = 1, side.Count do
		copyRange(side, k, 0, s, nil, nil, nil, born[k])
	end
	clear(side)
	if nc ~= nil then
		Stream.LastBytes = len
	end
end
local function nestedEnd(
	s: Stream,
	w: Stream,
	level: number,
	mark: number,
	ok: boolean,
	nb: any,
	nc: any,
	status: any,
	prio: number,
	member: any,
	frame: number
): number?
	if mark < (releasedAt[level] or 0) then
		-- Another caller may already be using the abandoned stream. Leave it
		-- untouched.
		return ENCODE_YIELDED
	end
	if busyN > level then
		-- Abandon deeper yielded encoders before their buffers can be overwritten.
		release(level + 1)
	end
	busyN = level - 1
	busyFlag[1] = busyN
	busy[level] = nil
	local failure: number? = nil
	if ok and status ~= nil and status ~= 0 then
		failure = status
	elseif not ok or nb ~= w.Buf or type(nc) ~= "number" then
		failure = ENCODE_FAIL
	end
	s.Buf, s.Cap = w.Buf, w.Cap
	if failure ~= nil then
		Stream.LastError = if ok then nil else nb
		for i = s.RefCommitted + 1, w.RefN do
			w.Refs[i] = nil
		end
		s.RefN = s.RefCommitted
		splice(s, level, nil, prio, member, frame, 0)
		runDeferred()
		return failure
	end
	s.RefN, s.Heap, s.GenericLeft = w.RefN, w.Heap, w.GenericLeft
	splice(s, level, nc, prio, member, frame, CEILING - w.GenericLeft)
	runDeferred()
	return nil
end

-- Encoding in place -----------------------------------------------------------
-- Reuse the struct check in the immediately following append.
local known: boolean? = nil

-- Correctly typed fields let a plain struct encode without callbacks. If the maximum
-- body would not fit, check actual string and buffer lengths.
local function plainStruct(codec: Shapes.CompiledCodec, v: any, left: number): boolean
	if type(v) ~= "table" or getmetatable(v) ~= nil then
		return false
	end
	local numbers, maybe, vectors = codec._Numbers :: { string }, codec._MaybeNumbers, codec._Vectors
	if numbers == nil then
		-- Decode-only codecs need no field keys. Build them on the first direct
		-- encode.
		numbers, maybe, vectors = (require :: any)(script.Parent.Parent.Schema.Compile).NumberKeys(codec)
	end
	for i = 1, #numbers do
		if type(v[numbers[i]]) ~= "number" then
			return false
		end
	end
	if maybe then
		for i = 1, #maybe do
			local x = v[maybe[i]]
			if x ~= nil and type(x) ~= "number" then
				return false
			end
		end
	end
	if vectors then
		for i = 1, #vectors do
			if type(v[vectors[i]]) ~= "vector" then
				return false
			end
		end
	end
	if left >= (codec.Size.MaxSize :: number) then
		return true
	end
	local texts, room = codec._Texts, codec._Room :: number
	if room == nil then
		texts, room = select(4, (require :: any)(script.Parent.Parent.Schema.Compile).NumberKeys(codec))
	end
	if texts then
		for i = 1, #texts do
			local x = v[texts[i]]
			local kind = type(x)
			room += if kind == "string" then #x elseif kind == "buffer" then buffer.len(x) else 0
		end
	end
	return room <= left
end

-- A new event handler thread has room for 40 values. Each extra call frame brings it
-- closer to growing the stack, so the append calls the encoder itself between open
-- and close.

-- Reserve room for the header in the target stream. Return nil at the nesting limit.
local function target(s: Stream, room: number): Stream?
	if busyN ~= 0 then
		if busyN >= MAX_NESTED then
			return nil
		end
		s = divert(s)
	end
	if s._PackMs ~= nil then
		materialize(s)
	end
	s.RefN = s.RefCommitted
	local need = s.N + room
	if need > s.Cap then
		Writer.Grow(s, need, s.N)
	end
	return s
end

-- No game code runs during an in-place encode, so close can restore the charges saved
-- here.
local heapWas, genericWas = 0, 0

-- First check whether encoding can run in place without calling game code. The second
-- result says the values also fit and the encoder can run without a protected call.
local function inPlace(s: Stream, codec: Shapes.CompiledCodec, c: number, first: any, second: any): (boolean, boolean)
	local mode = codec._EncodeMode
	if mode == "Struct" then
		local direct = known
		if direct == nil then
			direct = busyN == 0 and plainStruct(codec, first, s.Cap - c - STRUCT_RESERVE)
		end
		known = nil
		return direct :: boolean, direct :: boolean
	elseif mode == "Bools" then
		-- A plain Bool array can encode directly because its elements invoke no
		-- callbacks.
		local direct = busyN == 0 and type(first) == "table" and getmetatable(first) == nil
		return direct, direct
	elseif mode and codec.Arity <= 2 then
		-- A table or userdata in place of a scalar can invoke arithmetic metamethods
		-- and needs an isolated writer.
		local a, b = type(first), type(second)
		local direct = a ~= "table" and a ~= "userdata" and b ~= "table" and b ~= "userdata"
		local bare = mode == "Numeric" and a == "number" and (codec.Arity == 1 or b == "number") and c + 8 <= s.Cap
		return direct, bare
	end
	return false, false
end

-- Give each record a fresh generic budget. Return the level's private writer or the
-- stream itself for in-place encoding. Nil lets the caller skip the protected call.
local function open(s: Stream, codec: Shapes.CompiledCodec, c: number, first: any, second: any): Stream?
	local direct, bare = inPlace(s, codec, c, first, second)
	if direct then
		heapWas, genericWas = s.Heap, s.GenericLeft
		s.GenericLeft = CEILING
		return if bare then nil else s
	end
	local level = busyN + 1
	local w: any = writers[level]
	if w == nil then
		w = { _Level = level }
		writers[level] = w
	end
	w.Buf, w.Cap, w.Refs = s.Buf, s.Cap, s.Refs
	w.RefN, w.Heap, w.GenericLeft = s.RefCommitted, s.Heap, CEILING
	w._Mark = diverted
	busyN = level
	busyFlag[1] = level
	busy[level] = s
	return w
end

-- Commit on success. On failure restore refs and charges even if the encoder raises.
-- Preserve completed nested sends and the original error without repeating callbacks.
local function close(
	s: Stream,
	w: Stream,
	ok: boolean,
	nb: any,
	nc: any,
	status: any,
	prio: number,
	member: any,
	frame: number
): number?
	if w ~= s then
		local level: number, mark: number = (w :: any)._Level, (w :: any)._Mark
		if diverted ~= mark or busyN ~= level then
			return nestedEnd(s, w, level, mark, ok, nb, nc, status, prio, member, frame)
		end
		busyN = level - 1
		busyFlag[1] = busyN
		busy[level] = nil
	end
	local failure: number? = nil
	if ok and status ~= nil and status ~= 0 then
		failure = status
	elseif not ok or nb ~= w.Buf or type(nc) ~= "number" then
		-- Reject a failed call, a different buffer or an invalid cursor before
		-- committing bytes.
		failure = ENCODE_FAIL
	end
	if w ~= s then
		s.Buf, s.Cap = w.Buf, w.Cap
	end
	if failure ~= nil then
		Stream.LastError = if ok then nil else nb
		for i = s.RefCommitted + 1, w.RefN do
			w.Refs[i] = nil
		end
		s.RefN = s.RefCommitted
		if w == s then
			s.Heap, s.GenericLeft = heapWas, genericWas
		end
		return failure
	end
	Stream.LastBytes = nc - s.N
	if w ~= s then
		s.RefN, s.Heap, s.GenericLeft = w.RefN, w.Heap, w.GenericLeft
	end
	commit(s, nc, prio, member, frame, CEILING - w.GenericLeft)
	return nil
end

function Stream.Append(
	s: Stream,
	codec: Shapes.CompiledCodec,
	wireId: number,
	prio: number,
	member: any,
	frame: number,
	...: any
): number?
	s = target(s, 4) :: Stream
	if s == nil then
		return ENCODE_NESTED
	end
	local c = s.N
	if wireId < 0x80 then
		writeu8(s.Buf, c, wireId)
		c += 1
	else
		c = writeVar(s.Buf, c, wireId)
	end
	local w = open(s, codec, c, ...)
	if w == nil then
		local nb, nc, status = codec.Encode(s, s.Buf, c, ...)
		return close(s, s, true, nb, nc, status, prio, member, frame)
	end
	local ok, nb, nc, status = pcall(codec.Encode, w, w.Buf, c, ...)
	return close(s, w, ok, nb, nc, status, prio, member, frame)
end

--- Reserves four bytes between id and body for the recipient's Unordered sequence
--- number.
function Stream.AppendNumbered(
	s: Stream,
	codec: Shapes.CompiledCodec,
	wireId: number,
	prio: number,
	member: any,
	frame: number,
	...: any
): number?
	s = target(s, 8) :: Stream
	if s == nil then
		return ENCODE_NESTED
	end
	local c = writeVar(s.Buf, s.N, wireId)
	writeu32(s.Buf, c, 0)
	c += 4
	local w = open(s, codec, c, ...)
	local ok, nb, nc, status = pcall(codec.Encode, w or s, s.Buf, c, ...)
	return close(s, w or s, ok, nb, nc, status, prio, member, frame)
end

function Stream.Number(s: Stream, k: number, number: number): ()
	local _, c = readVar(s.Buf, if k == 1 then 0 else s.Ends[k - 1])
	writeu32(s.Buf, c, number)
end

--- For Numeric codecs, skips mode checks when numeric arguments fit without growth. A
--- busy stream, wrong type or short buffer sends the record through protected Append.
function Stream.AppendNumeric(
	s: Stream,
	codec: Shapes.CompiledCodec,
	wireId: number,
	prio: number,
	member: any,
	frame: number,
	a: any,
	b: any
): number?
	if s._PackMs ~= nil then
		materialize(s)
	end
	local c = s.N
	if busyN ~= 0 or c + 10 > s.Cap or type(a) ~= "number" or (type(b) ~= "number" and codec.Arity == 2) then
		return Stream.Append(s, codec, wireId, prio, member, frame, a, b)
	end
	local buf = s.Buf
	local at = c + 1
	if wireId < 0x80 then
		writeu8(buf, c, wireId)
	else
		at = writeVar(buf, c, wireId)
	end
	local _, nc, status = codec.Encode(s, buf, at, a, b)
	if status ~= nil then
		Stream.LastError = nil
		return status
	end
	s.RefN = s.RefCommitted
	s.GenericLeft = CEILING
	commit(s, nc, prio, member, frame, 0)
	Stream.LastBytes = nc - c
	return nil
end

local function checkedOf(codec: Shapes.CompiledCodec): any
	local checked = codec._Checked
	if checked == nil then
		checked = (require :: any)(script.Parent.Parent.Schema.Compile).Checked(codec)
	end
	return checked
end

Stream.Checked = checkedOf

local function singlePass(codec: Shapes.CompiledCodec, v: any, left: number): any
	return left >= (codec.Size.MaxSize :: number) and type(v) == "table" and getmetatable(v) == nil and checkedOf(codec)
end

--- Encodes a plain struct in place when the body fits. Falls back to protected Append
--- for a busy stream or a value that needs further checks.
function Stream.AppendStruct(
	s: Stream,
	codec: Shapes.CompiledCodec,
	wireId: number,
	prio: number,
	member: any,
	frame: number,
	v: any
): number?
	if s._PackMs ~= nil then
		materialize(s)
	end
	local c = s.N
	if busyN ~= 0 then
		return Stream.Append(s, codec, wireId, prio, member, frame, v)
	end
	local left = s.Cap - c - 2 - STRUCT_RESERVE
	local checked = singlePass(codec, v, left)
	if not checked and not plainStruct(codec, v, left) then
		known = false
		return Stream.Append(s, codec, wireId, prio, member, frame, v)
	end
	local at = c + 1
	if wireId < 0x80 then
		writeu8(s.Buf, c, wireId)
	else
		at = writeVar(s.Buf, c, wireId)
	end
	-- Reusing the call's stack slots for its results saves three slots under the
	-- encoder.
	local _, nc: number, status: any = ((checked or codec.Encode) :: any)(s, s.Buf, at, v)
	if status ~= nil and checked then
		if not plainStruct(codec, v, left) then
			known = false
			return Stream.Append(s, codec, wireId, prio, member, frame, v)
		end
		_, nc, status = codec.Encode(s, s.Buf, at, v)
	end
	if status ~= nil then
		Stream.LastError = nil
		return status
	end
	s.RefN = s.RefCommitted
	s.GenericLeft = CEILING
	commit(s, nc, prio, member, frame, 0)
	Stream.LastBytes = nc - c
	return nil
end

-- Packed records and calls ----------------------------------------------------
--- A second matching fixed-size record without refs lets the stream keep only bodies
--- from PACK_HDR onwards. The flush writes the RUN header and any PHASE_ASK before
--- them. If packing fails, AppendNumeric, AppendStruct or Append restores ordinary
--- records first.
function Stream.AppendPacked(
	s: Stream,
	codec: Shapes.CompiledCodec,
	wireId: number,
	body: number,
	prio: number,
	member: any,
	frame: number,
	a: any,
	b: any
): number?
	local packed = s._PackMs ~= nil
	local mode = codec._EncodeMode
	local struct, numeric = mode == "Struct", mode == "Numeric"
	local fallback = if struct then Stream.AppendStruct elseif numeric then Stream.AppendNumeric else Stream.Append
	local idLen = varLen(wireId)
	if
		busyN ~= 0
		or (if struct
			then not singlePass(codec, a, body)
			else numeric and (type(a) ~= "number" or (type(b) ~= "number" and codec.Arity == 2)))
		or (
			if packed
				then s._PackMs ~= member or s._PackWire ~= wireId
				else s.Count ~= 1
					or s.Member[1] ~= member
					or s.Head ~= 1
					or s.HeadOff ~= 0
					or s.RefCommitted ~= 0
					or s.Gen[1] ~= 0
					or s.Born[1] ~= frame
					or s.Ends[1] ~= idLen + body
					or readVar(s.Buf, 0) ~= wireId
		)
	then
		return fallback(s, codec, wireId, prio, member, frame, a, b)
	end
	local at = if packed then s.N else PACK_HDR + body
	local buf = ensure(s, at + body + STRUCT_RESERVE, s.N)
	local _, nc, status
	if not numeric then
		_, nc, status = checkedOf(codec)(s, buf, at, a)
	else
		_, nc, status = codec.Encode(s, buf, at, a, b)
	end
	if status ~= nil then
		return fallback(s, codec, wireId, prio, member, frame, a, b)
	end
	if packed then
		s.Count += 1
	else
		bcopy(buf, PACK_HDR, buf, idLen, body)
		s.Member[1] = nil
		s._PackMs, s._PackWire, s._PackBody = member, wireId, body
		s._PackPrio, s._PackBorn = prio, frame
		s.Count, s.HeadOff = 2, PACK_HDR
	end
	s.N = nc
	if nc > s.Hwm then
		s.Hwm = nc
	end
	Stream.LastBytes = idLen + body
	return nil
end

--- Writes a request in place with a checking encoder as in AppendCall. The room
--- argument covers the largest possible record. Returns its length or nil without
--- committing a request.
@native
function Stream.AppendRequest(
	s: Stream,
	checked: any,
	room: number,
	wireId: number,
	corr: number,
	member: any,
	frame: number,
	value: any
): number?
	if busyN ~= 0 then
		return nil
	elseif s._PackMs ~= nil then
		materialize(s)
	end
	local c = s.N
	local buf = ensure(s, c + room, c)
	local _, stop: number, status: any = checked(s, buf, writeVar(buf, writeVar(buf, c, wireId), corr), value)
	if status ~= nil then
		return nil
	end
	s.RefN = s.RefCommitted
	commit(s, stop, PRIO_NORMAL, member, frame, 0)
	return stop - c
end

--- Writes an Ok reply as in Writers.WriteRpcRes for a checked value under 64 bytes.
--- The room argument covers the largest record. Returns the value's length or nil
--- without committing a reply. Server streams have no packed runs.
@native
function Stream.AppendReply(s: Stream, checked: any, room: number, corr: number, value: any): number?
	if busyN ~= 0 then
		return nil
	end
	local c = s.N
	local buf = ensure(s, c + room, c)
	local at = c + 3
	if corr < 0x80 then
		writeu8(buf, c + 2, corr)
	else
		at = writeVar(buf, c + 2, corr)
	end
	local _, stop: number, status: any = checked(s, buf, at + 1, value)
	if status ~= nil then
		return nil
	end
	local len = stop - at - 1
	writeu8(buf, c, 0)
	writeu8(buf, c + 1, RPC_RES)
	writeu8(buf, at, len * 2)
	s.RefN = s.RefCommitted
	commit(s, stop, PRIO_HIGH, nil, 0, 0)
	return len
end

--- A broadcast struct needs a one-byte length for direct encoding. Failure leaves the
--- record uncommitted for AppendB.
function Stream.AppendStructB(
	s: Stream,
	codec: Shapes.CompiledCodec,
	wireId: number,
	prio: number,
	member: any,
	frame: number,
	v: any
): (any, number)
	local c = s.N
	if busyN ~= 0 or (codec.Size.MaxSize :: number) >= 64 then
		return false, 0
	end
	local left = s.Cap - c - 3 - STRUCT_RESERVE
	local checked = singlePass(codec, v, left)
	if not checked and not plainStruct(codec, v, left) then
		return false, 0
	end
	local buf = s.Buf
	local at = c + 1
	if wireId < 0x80 then
		writeu8(buf, c, wireId)
	else
		at = writeVar(buf, c, wireId)
	end
	local _, nc: number, status: any
	if checked then
		_, nc, status = (checked :: any)(s, buf, at + 1, v)
	end
	if not checked or status ~= nil then
		if checked and not plainStruct(codec, v, left) then
			return false, 0
		end
		_, nc, status = codec.Encode(s, buf, at + 1, v)
		if status ~= nil then
			Stream.LastError = nil
			return status, 0
		end
	end
	local bodyLen = nc - at - 1
	writeu8(buf, at, bodyLen * 2)
	s.RefN = s.RefCommitted
	s.GenericLeft = CEILING
	commit(s, nc, prio, member, frame, 0)
	Stream.LastBytes = nc - c
	return nil, bodyLen
end

--- Appends Codec/Rows output as a single id followed by rows for Datagram to unpack.
--- Returns the number of initial values accepted before the general path must take
--- over.
function Stream.AppendRows(
	s: Stream,
	rows: any,
	wireId: number,
	prio: number,
	member: any,
	frame: number,
	values: { any },
	n: number
): number
	if busyN ~= 0 then
		return 0
	end
	n = rows.Plain(values, n)
	local c = s.N
	local at = c + varLen(wireId)
	local size = rows.Size
	local buf = s.Buf
	local done, stop = 0, 0
	-- Fill available space first. Grow only if every row so far succeeded.
	while done == stop and done < n do
		buf = ensure(s, at + (done + 1) * size, if done > 0 then at + done * size else c)
		stop = math.min(n, (s.Cap - at) // size)
		done = rows.Write(rows, buf, at + done * size, values, done + 1, stop)
	end
	n = done
	if n > 0 then
		writeVar(buf, c, wireId)
		s.RefN = s.RefCommitted
		s.GenericLeft = CEILING
		s.Heap += n * rows.Retained
		commit(s, at + n * size, prio, member, frame, 0)
	end
	return n
end

--- Writes one uncommitted broadcast record at the start of scratch. The caller must
--- copy it before the next encode.
function Stream.StructB(s: Stream, codec: Shapes.CompiledCodec, wireId: number, v: any): number?
	if (codec.Size.MaxSize :: number) >= 64 then
		return nil
	end
	local checked = checkedOf(codec)
	local buf = s.Buf
	local at = if wireId < 0x80 then 1 else 2
	local _, nc, status: any
	if checked then
		if type(v) ~= "table" or getmetatable(v) ~= nil then
			return nil
		end
		_, nc, status = (checked :: any)(s, buf, at + 1, v)
	elseif plainStruct(codec, v, s.Cap - 3 - STRUCT_RESERVE) then
		_, nc, status = codec.Encode(s, buf, at + 1, v)
	else
		return nil
	end
	if status ~= nil then
		return nil
	end
	writeVar(buf, 0, wireId)
	writeu8(buf, at, (nc - at - 1) * 2)
	return nc
end

-- Broadcast headers -----------------------------------------------------------
-- Fanout supplies these fields from the member's send plan.
export type BroadcastPlan = {
	Codec: Shapes.CompiledCodec,
	Prio: number,
	Member: any,
	Runtime: any,
	BWire: number,
	BHead: number, -- previous header width reserved for lenRefs and the ref count
}

-- A splice can move the record behind nested sends. Find the header from the
-- committed record's own offsets and shift its body if the length and ref count need
-- a different width.
local function headB(s: Stream, plan: BroadcastPlan, room: number, status: number?): (number?, number, Stream)
	if status ~= nil then
		return status, 0, s
	end
	local k = s.Count
	local ends = s.Ends
	local b = s.Buf
	local start = if k > 1 then ends[k - 1] else 0
	local stop = ends[k]
	local lenAt = start + (if readu8(b, start) < 0x80 then 1 else 2)
	local bodyAt = lenAt + room
	local bodyLen = stop - bodyAt
	local refCount = s.RefEnds[k] - (if k > 1 then s.RefEnds[k - 1] else 0)
	local hasRefs = if refCount > 0 then 1 else 0
	local lenRefs = bodyLen * 2 + hasRefs
	local used = varLen(lenRefs) + hasRefs
	if used ~= room then
		local delta = used - room
		b = ensure(s, stop + delta, stop)
		bcopy(b, bodyAt + delta, b, bodyAt, bodyLen)
		stop += delta
		s.N = stop
		ends[k] = stop
		if stop > s.Hwm then
			s.Hwm = stop
		end
	end
	local at = writeVar(b, lenAt, lenRefs)
	if hasRefs == 1 then
		writeu8(b, at, refCount)
	end
	Stream.LastBytes = stop - start
	plan.BHead = used
	return nil, bodyLen, s
end

--- Returns the Heartbeat number except for Low priority server records, which expire
--- by age. Use the current time for those because the last Heartbeat can predate a
--- stall.
@native
function Stream.BornOf(rt: any, prio: number): number
	return if prio == PRIO_LOW and rt.Realm == "Server" then rt.Clock.Now() else rt.Frame
end

--- Returns the failure status or nil, the body length and the stream that took the
--- broadcast. A nested send can divert the record to another stream.
function Stream.AppendB(s: Stream, plan: BroadcastPlan, ...: any): (number?, number, Stream)
	local room = plan.BHead
	if busyN ~= 0 or s.N + 4 + room > s.Cap then
		local to = target(s, 4 + room)
		if to == nil then
			return ENCODE_NESTED, 0, s
		end
		s = to
	else
		s.RefN = s.RefCommitted
	end
	local c = s.N + 1
	if plan.BWire < 0x80 then
		writeu8(s.Buf, s.N, plan.BWire)
	else
		c = writeVar(s.Buf, s.N, plan.BWire)
	end
	c += room
	local w = open(s, plan.Codec, c, ...)
	if w == nil then
		local nb, nc, status = plan.Codec.Encode(s, s.Buf, c, ...)
		local rt = plan.Runtime
		local born = if plan.Prio == PRIO_LOW then rt.Clock.Now() else rt.Frame
		if status == nil and nb == s.Buf and type(nc) == "number" then
			Stream.LastBytes = nc - s.N
			commit(s, nc, plan.Prio, plan.Member, born, CEILING - s.GenericLeft)
			-- This encoder cannot insert nested records ahead of the broadcast, so
			-- patch the length in place when it fits.
			if s.RefN == 0 then
				local n = nc - c
				if room == 1 and n < 64 then
					writeu8(nb, c - 1, n * 2)
					return nil, n, s
				elseif room == 2 and n >= 64 and n < 8192 then
					buffer.writeu16(nb, c - 2, n % 64 * 2 + 128 + n // 64 * 256)
					return nil, n, s
				end
			end
		else
			status = close(s, s, true, nb, nc, status, plan.Prio, plan.Member, born)
		end
		return headB(s, plan, room, status)
	end
	local ok, nb, nc, status = pcall(plan.Codec.Encode, w, w.Buf, c, ...)
	local rt = plan.Runtime
	local born = if plan.Prio == PRIO_LOW then rt.Clock.Now() else rt.Frame
	status = close(s, w, ok, nb, nc, status, plan.Prio, plan.Member, born)
	return headB(s, plan, room, status)
end

-- On a live server with cold caches, touching a table can cost more than the work on
-- it. A lone broadcast uses the empty B buffer and one array, rt.Sched.Air. Other
-- readers and writers must call ShutB before using B.
Stream.Air = table.freeze({
	-- These slots belong to rt.Sched.Air.
	OPEN = 1, -- empty B stream available for a lone broadcast
	LONE = 2, -- lone member's ms.Air or false
	-- The frame starts with the id. Mode Off also keeps the length before the body.
	AT = 3,
	STOP = 4,
	BUF = 5,
	RESTING = 6, -- idle since the last Heartbeat ended in its callback
	TOOK = 7, -- duration of that Heartbeat in seconds
	-- Until either limit, Heartbeat checks only sends unless Wake.Stir intervenes.
	CALMFRAME = 8,
	CALMAT = 9,
	ALONE = 10, -- no loading or waiting session at the end of the last Beat
	LANE = 11,
	WINDOW = 12, -- current broadcast byte window in Budget
	STAGES = 13, -- number of Hold.CopiesChanged calls
	-- FlushServer caches the inputs for sealing a lone frame until Armed.Bump changes
	-- the epoch.
	SEALED = 14,
	PREFIX = 15,
	EPOCH = 16, -- first byte of the prefixed frame
	BIG = 17,
	PLAIN = 18,
	TX = 19,
	PROFILE = 20,
	-- Gate/Backlog treats a gap longer than a frame as a stall.
	LASTBEAT = 21,
	SERVING = 22, -- session whose listeners Gate is running, or false
	ANSWER = 23, -- whether a listener sent back to that session
	ANSWERAT = 24, -- rt.Heartbeats at the last answer attempt
	-- Fanout arms these slots in each member's ms.Air.
	STATE = 1, -- rt.Sched.Air or a closed gate
	GATE = 2, -- gate captured from Armed
	SEND = 3, -- Stream.Lone
	PLAN = 4,
	STREAM = 5,
	ENCODE = 6,
	BOOLS = 7,
	ID = 8,
	GLOBAL = 9, -- canonical id length counted by Net.Stats
	OFF = 10, -- frame includes the record length
	STATS = 11,
	-- Remember the STAGES count at which no session needed a copy. False means this
	-- check cannot be reused.
	STAGED = 12,
	SINCE = 13, -- budget window for SUM
	SUM = 14, -- broadcast bytes in that window
	TRIED = 15, -- gate at the last attempt to arm this member
})
local OPEN, LONE, AT, STOP, BUF, RESTING, WINDOW, STAGES = 1, 2, 3, 4, 5, 6, 12, 13
local STATE, GATE, PLAN, STREAM, ENCODE, BOOLS, ID, GLOBAL, OFF, STATS, STAGED, SINCE, SUM =
	1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14

--- Returns B for reading or appending after converting a lone broadcast into the
--- first ordinary record.
function Stream.ShutB(S: any): Stream
	local A, s = S.Air, S.BStream
	A[OPEN] = false
	local d = A[LONE]
	if d then
		A[LONE], A[BUF] = false, false
		local plan, b, stop = d[PLAN], s.Buf, A[STOP]
		-- Mode Off keeps both fields. Otherwise restore them over the lone id.
		if A[AT] ~= 0 then
			local at = writeVar(b, 0, d[ID])
			writeVar(b, at, (stop - at - A[AT]) * 2)
		end
		commit(s, stop, plan.Prio, plan.Member, plan.Runtime.Frame, 0)
		S.BAppended += 1
		S.Hot = true
	end
	return s
end

-- Close the private writer's level only if no nested work, gate change or new need
-- for copies intervened.
local function alone(rt: any, d: any, w: any): boolean
	local A, level = d[STATE], w._Level
	if busyN ~= level or diverted ~= w._Mark or d[GATE] ~= rt._FastGate or d[STAGED] ~= A[STAGES] then
		return false
	end
	busyN = level - 1
	busyFlag[1] = busyN
	busy[level] = nil
	return true
end

--- Handles FireAll while B is open and the member's gate still matches. Returns true
--- for a lone broadcast or false if nothing was written. Otherwise returns AppendB's
--- results for an ordinary record or a refusal.
function Stream.Lone(rt: any, d: any, ...: any): (any, number, Stream)
	local s: Stream = d[STREAM]
	-- Keep few locals live across the encode to limit stack use.
	do
		local fires = rt._Fires + 1
		if busyN ~= 0 or fires >= WATCHDOG_EVERY or d[STAGED] ~= d[STATE][STAGES] then
			return false, 0, s
		end
		rt._Fires = fires
	end
	local w: any, ok, nb: any, nc: any, status: any = s, true, nil, nil, nil
	s.Heap = 0
	-- Even a later custom writer can observe the offset and buffer capacity. Reserve
	-- exactly what AppendB would and remember the next header width as headB does.
	local room = d[PLAN].BHead
	local body = writeVar(s.Buf, 0, d[ID]) + room
	if d[BOOLS] and type((...)) == "table" and getmetatable((...)) == nil then
		s.GenericLeft = CEILING
		heapWas, genericWas = 0, CEILING
		nb, nc, status = d[ENCODE](s, s.Buf, body, ...)
	else
		w = open(s, d[PLAN].Codec, body, ...)
		if w == nil then
			w = s
			nb, nc, status = d[ENCODE](s, s.Buf, body, ...)
		else
			ok, nb, nc, status = pcall(d[ENCODE], w, w.Buf, body, ...)
		end
	end
	local wire: number, A = d[ID], d[STATE]
	if
		not ok
		or status ~= nil
		or nb ~= w.Buf
		or type(nc) ~= "number"
		or w.RefN ~= 0
		or w.GenericLeft ~= CEILING
		or (w ~= s and not alone(rt, d, w))
	then
		-- Finish as AppendB does after a failure, refs, custom data or an intervening
		-- send. A nested send can disarm the member and leave its STATE frozen.
		rt.Sched.Air[OPEN] = false
		local plan = d[PLAN]
		status = close(s, w, ok, nb, nc, status, plan.Prio, plan.Member, rt.Frame)
		return headB(s, plan, room, status)
	end
	if w ~= s then
		s.Buf, s.Cap = nb, w.Cap
	end
	local n = nc - body
	local at = varLen(n * 2)
	if at ~= room then
		local delta = at - room
		nb = ensure(s, nc + delta, nc)
		bcopy(nb, body + delta, nb, body, n)
		nc += delta
		d[PLAN].BHead = at
	end
	if d[OFF] then
		writeVar(nb, body - room, n * 2)
		at = 0
	elseif wire < 0x80 then
		writeu8(nb, at, wire)
	else
		writeVar(nb, at, wire)
	end
	A[OPEN] = false
	A[LONE] = d
	A[AT] = at
	A[STOP] = nc
	A[BUF] = nb
	local bytes = n + d[GLOBAL]
	if d[SINCE] ~= A[WINDOW] then
		d[SINCE] = A[WINDOW]
		d[SUM] = 0
	end
	d[SUM] += bytes
	local stats = d[STATS]
	stats.Sent += 1
	stats.BytesOut += bytes
	if A[RESTING] then
		Wake.Rise(rt)
	end
	return true, 0, s
end

--- Checks whether an immediate AppendB of these values can avoid running game code.
function Stream.InPlaceB(s: Stream, plan: BroadcastPlan, ...: any): boolean
	if busyN ~= 0 then
		return false
	end
	local direct = inPlace(s, plan.Codec, s.N + 2 + plan.BHead, ...)
	if direct and plan.Codec._EncodeMode == "Struct" then
		known = true
	end
	return direct
end

function Stream.AppendCall(
	s: Stream,
	codec: Shapes.CompiledCodec,
	wireId: number,
	corr: number,
	key: string?,
	prio: number,
	member: any,
	frame: number,
	...: any
): number?
	s = target(s, 9 + if key then #key else 0) :: Stream
	if s == nil then
		return ENCODE_NESTED
	end
	local c = writeVar(s.Buf, writeVar(s.Buf, s.N, wireId), corr)
	if key ~= nil then
		writeu8(s.Buf, c, #key)
		buffer.writestring(s.Buf, c + 1, key)
		c += 1 + #key
	end
	local w = open(s, codec, c, ...)
	local ok, nb, nc, status = pcall(codec.Encode, w or s, s.Buf, c, ...)
	return close(s, w or s, ok, nb, nc, status, prio, member, frame)
end

-- Copying and batching --------------------------------------------------------
--- Diverts copies away from active writers so nested records keep completion order.
function Stream.AppendRaw(
	s: Stream,
	src: buffer,
	off: number,
	len: number,
	refs: { any }?,
	refN: number,
	prio: number,
	member: any,
	frame: number,
	gen: number?
): ()
	if busyN ~= 0 then
		s = divert(s)
	end
	local c = s.N
	local b = ensure(s, if len > 0 then c + len else c + 1, c)
	if len > 0 then
		bcopy(b, c, src, off, len)
	end
	copyRefs(s, refs, 0, refN)
	commit(s, c + len, prio, member, frame, gen or 0)
end

--- Accepts an optional one-byte delta prefix in lead. The refAt argument counts refs
--- before this record.
function Stream.AppendBody(
	s: Stream,
	wireId: number,
	src: buffer,
	off: number,
	len: number,
	refs: { any }?,
	refN: number,
	prio: number,
	member: any,
	frame: number,
	gen: number?,
	lead: number?,
	refAt: number?
): ()
	if busyN ~= 0 then
		s = divert(s)
	end
	if s._PackMs ~= nil then
		materialize(s)
	end
	local c = s.N
	local b = ensure(s, c + 5 + len, c)
	c = writeVar(b, c, wireId)
	if lead ~= nil then
		buffer.writeu8(b, c, lead)
		c += 1
	end
	bcopy(b, c, src, off, len)
	copyRefs(s, refs, refAt or 0, refN)
	Stream.LastBytes = c + len - s.N
	commit(s, c + len, prio, member, frame, gen or 0)
end

--- Copies bytes after skip with an optional replacement id. Keeps the source priority
--- and member unless overridden and uses the caller's frame.
function Stream.CopyRange(
	src: Stream,
	k: number,
	skip: number,
	dst: Stream,
	wireId: number?,
	prio: number?,
	member: any,
	frame: number
): ()
	if busyN ~= 0 then
		dst = divert(dst)
	end
	if dst._PackMs ~= nil then
		materialize(dst)
	end
	local start = (if k == 1 then 0 else src.Ends[k - 1]) + skip
	local stop = src.Ends[k]
	local r0 = if k == 1 then 0 else src.RefEnds[k - 1]
	local refN = src.RefEnds[k] - r0
	local len = stop - start
	local c = dst.N
	local b = ensure(dst, c + 4 + len, c)
	if wireId ~= nil then
		c = writeVar(b, c, wireId)
	end
	bcopy(b, c, src.Buf, start, len)
	dst.RefN = dst.RefCommitted
	copyRefs(dst, src.Refs, r0, refN)
	commit(dst, c + len, prio or src.Prio[k], if member ~= nil then member else src.Member[k], frame, src.Gen[k] or 0)
end

-- Track the frame's final run of equal ids. CountAt stays zero until the records form
-- a BATCH.
export type Run = { On: boolean, N: number, At: number, Id: number, Id2: number, Last: number, CountAt: number }

-- Move bodies right in reverse order to replace repeated ids with
-- [0][BATCH][id][count] in place.
local function fold(dst: Stream, b: buffer, run: Run, idLen: number): number
	local ends = dst.Ends
	local n, last = run.N, dst.Count
	local e = dst.N + 3 + idLen - n * idLen
	local newEnd = e
	for j = last, last - n + 1, -1 do
		local s = (if j == 1 then 0 else ends[j - 1]) + idLen
		local len = ends[j] - s
		e -= len
		bcopy(b, e, b, s, len)
		ends[j] = e + len
	end
	local at = run.At
	writeu8(b, at, 0)
	writeu8(b, at + 1, CTRL_BATCH)
	writeu8(b, at + 2, run.Id)
	if idLen == 2 then
		writeu8(b, at + 3, run.Id2)
	end
	run.CountAt = at + 2 + idLen
	return newEnd
end
Stream.Fold = fold

--- Folds the run once omitted ids save more than the three-byte batch overhead. The
--- one-byte count limits each run to 255 records.
function Stream.CopyRun(src: Stream, k: number, dst: Stream, frame: number, run: Run): ()
	if busyN ~= 0 then
		run.N = 0
		Stream.CopyRange(src, k, 0, dst, nil, nil, nil, frame)
		return
	end
	local ends, refEnds = src.Ends, src.RefEnds
	local start = if k == 1 then 0 else ends[k - 1]
	local len = ends[k] - start
	local sb = src.Buf
	local id = readu8(sb, start)
	local c = dst.N
	local b = dst.Buf
	if c + 1 + len > dst.Cap then
		b = Writer.Grow(dst, c + 1 + len, c)
	end
	local kk = dst.Count + 1
	local n = run.N
	if n > 0 and id == run.Id and run.Last + 1 == kk and (id < 0x80 or readu8(sb, start + 1) == run.Id2) then
		n += 1
		local skip = if id < 0x80 then 1 else 2
		local countAt = run.CountAt
		if countAt == 0 and n == (if skip == 1 then 5 else 3) then
			c = fold(dst, b, run, skip)
			countAt = run.CountAt
		end
		if countAt > 0 then
			writeu8(b, countAt, n)
			start += skip
			len -= skip
			if n == BATCH_MAX then
				n = 0 -- full count byte ends the run
			end
		end
	else
		n = if id == 0 then 0 else 1
		run.At = c
		run.Id = id
		run.CountAt = 0
		if id >= 0x80 then
			run.Id2 = readu8(sb, start + 1)
		end
	end
	bcopy(b, c, sb, start, len)
	c += len
	local r0 = if k == 1 then 0 else refEnds[k - 1]
	local refN = refEnds[k] - r0
	local refs = dst.RefCommitted
	if refN > 0 then
		local dstRefs, srcRefs = dst.Refs, src.Refs
		for i = 1, refN do
			dstRefs[refs + i] = srcRefs[r0 + i]
		end
		refs += refN
	end
	dst.N = c
	if c > dst.Hwm then
		dst.Hwm = c
	end
	dst.RefN = refs
	dst.RefCommitted = refs
	dst.Count = kk
	dst.Ends[kk] = c
	dst.RefEnds[kk] = refs
	dst.Prio[kk] = src.Prio[k]
	dst.Born[kk] = frame
	dst.Member[kk] = src.Member[k]
	dst.Gen[kk] = src.Gen[k] or 0
	run.N = n
	run.Last = kk
end

function Stream.CopyRecord(src: Stream, k: number, dst: Stream, wireId: number?, frame: number): ()
	if wireId == nil then
		Stream.CopyRange(src, k, 0, dst, nil, nil, nil, frame)
		return
	end
	Stream.CopyRange(src, k, Stream.IdLength(src, k), dst, wireId, nil, nil, frame)
end

--- Salts canonical ids in place. The permutation preserves varint width, so a change
--- in width indicates corruption.
function Stream.Translate(s: Stream, k: number, ids: Shapes.SaltTables): (number, number)
	local start = if k == 1 then 0 else s.Ends[k - 1]
	local len = s.Ends[k] - start
	local b = s.Buf
	local id, c = readVar(b, start)
	if id ~= 0 and not ids.Identity then
		local wire = Ids.Encode(ids, id)
		if varLen(wire) ~= c - start then
			error("Signet: internal error: salted id " .. wire .. " changed the varint length of id " .. id, 0)
		end
		writeVar(b, start, wire)
	end
	return start, len
end

--- Restores canonical ids before resending a partial record under new keys.
function Stream.Untranslate(s: Stream, k: number, ids: Shapes.SaltTables): ()
	local start = if k == 1 then 0 else s.Ends[k - 1]
	local b = s.Buf
	local wire = readVar(b, start)
	if wire ~= 0 and not ids.Identity then
		writeVar(b, start, Ids.Decode(ids, wire))
	end
end

--- Keeps record order and metadata when filtering. A partially sent head must retain
--- its offset and survive the filter.
function Stream.Filter(s: Stream, drop: (s: Stream, k: number) -> boolean): number
	if s._PackMs ~= nil then
		materialize(s)
	end
	if busyN ~= 0 then
		disturb(s)
	end
	if s.Count < s.Head then
		return 0
	end
	local head = s.Head
	local headStart = if head == 1 then 0 else s.Ends[head - 1]
	local partial = s.HeadOff > headStart
	local hit = 0
	for k = if partial then head + 1 else head, s.Count do
		if drop(s, k) then
			hit = k
			break
		end
	end
	if hit == 0 then
		return 0
	end
	local keep = Stream.Acquire()
	local removed = 1
	for k = head, s.Count do
		if k ~= hit and (k < hit or not drop(s, k)) then
			copyRange(s, k, 0, keep, nil, nil, nil, s.Born[k])
		elseif k > hit then
			removed += 1
		end
	end
	local offset = s.HeadOff - headStart
	clear(s)
	for k = 1, keep.Count do
		copyRange(keep, k, 0, s, nil, nil, nil, keep.Born[k])
	end
	if partial then
		s.HeadOff = offset
	end
	Stream.Release(keep)
	return removed
end

function Stream.Consume(s: Stream, k: number): ()
	if k >= s.Count then
		Stream.Clear(s)
		return
	end
	s.Head = k + 1
	s.HeadOff = s.Ends[k]
	s.HeadRef = s.RefEnds[k]
end
-- Scratch streams -------------------------------------------------------------
-- Active leases occupy pool[1..depth]. Only release the exact streams acquired by the
-- coroutine.
local pool: { Stream } = {}
local depth = 0

function Stream.Acquire(): Stream
	depth += 1
	local s = pool[depth]
	if s == nil then
		s = Stream.New(Defaults.Caps.StreamInitialBytes)
		pool[depth] = s
	end
	s._PoolSlot = depth
	s._PoolOwner = coroutine.running()
	return s
end

function Stream.Release(scratch: Stream?): ()
	local s = scratch or pool[depth]
	if s == nil then
		error("Signet: internal error: scratch stream released twice", 2)
	end
	local slot = s._PoolSlot
	if slot == nil then
		error("Signet: internal error: scratch stream released twice", 2)
	elseif slot == 0 then
		s._PoolSlot = nil -- already removed from the pool by abandonLeases
		return
	end
	if busyN ~= 0 then
		disturb(s)
	end
	clear(s)
	if slot ~= depth then
		local last = pool[depth]
		pool[slot] = last
		last._PoolSlot = slot
		pool[depth] = s
	end
	s._PoolSlot = nil
	s._PoolOwner = nil
	depth -= 1
end

abandonLeases = function()
	for i = 1, depth do
		local s = pool[i]
		s._PoolSlot, s._PoolOwner = 0, nil
		pool[i] = nil :: any
	end
	depth = 0
end

function Stream.ReleaseOwned(owner: thread): ()
	for i = depth, 1, -1 do
		local s = pool[i]
		if s._PoolOwner == owner then
			Stream.Release(s)
		end
	end
end

function Stream.Depth(): number
	return depth
end

return Stream
