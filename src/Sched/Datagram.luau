--!native
--!optimize 2
--!strict
-- Datagram packs unreliable records and keeps the newest Latest value for each key.
-- Waiting values gain priority each frame.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Stats = require(script.Parent.Parent.Features.Stats)
local RowKey = require(script.Parent.Parent.Codec.RowKey)
local LatestRx = require(script.Parent.LatestRx)
local Stream = require(script.Parent.Stream)

type Runtime = Shapes.Runtime
type LatestSlot = Shapes.LatestSlot
type Stream = Shapes.Stream

local bcopy, readu8, writeu8 = buffer.copy, buffer.readu8, buffer.writeu8
local bor, band, rshift = bit32.bor, bit32.band, bit32.rshift

local REF_BYTES = Const.Wire.RefReserve
local REFS_C2S = Const.Wire.RefsC2S
local CTRL_BATCH = Const.Ctrl.Batch
local CTRL_ROWS = Const.Ctrl.Rows
local BATCH_MAX = Const.Wire.BatchMax
local MAX_KEYS = Defaults.Caps.LatestKeys
-- Limit resends so a key the game stops updating eventually goes quiet.
local MAX_RESENDS = Defaults.Caps.RefreshResends
local PRIO = Const.Prio

-- Waiting slots gain their class weight per frame. Integer weights preserve the
-- 4:1:0.25 ratio.
local WEIGHT1, WEIGHT2, WEIGHT3 = 16, 4, 1
-- Rounding sweep times up to the same 0.1-second grid lets tables share a Heartbeat.
local SWEEP_GRID = 0.1
-- Compact Fresh when it doubles in size, with this minimum number of slots.
local FRESH_MIN = 64

local NO_REFS: { any } = table.freeze({}) :: any
local normKey, newKey = LatestRx.NormKey, LatestRx.NewKey

type Admit = (ms: Shapes.MemberState, undo: boolean?) -> boolean

-- A pending block holds all of one member's fixed-size rows in one entry. Its slot
-- keys move out of Meta.Tokens so another write calls tokensOf and splits the block
-- into slots first. Pack leaves no block pending. Game code in log sinks waits until
-- Budget.Tell.
type Block = {
	Member: Shapes.MemberState,
	Rows: any, -- Codec/Rows
	Buf: buffer,
	N: number, -- pending rows
	Keys: { any }, -- distinct row keys, possibly more than N from a longer list
	Rising: boolean, -- strictly increasing numeric keys
	Whole: boolean, -- integer keys when Rising is true
	Bare: boolean, -- keys omitted and reconstructed by the receiver from ROWS
	Wire: number,
	Prio: number,
	Frame: number,
	Tokens: { [any]: any }?,
	_Pending: number | false,
	_Token: any, -- the block itself, distinct from every slot token
}

-- A slot gains priority from the frame stored in _Pending. Idle slots store false.
type Meta = {
	Pending: { { LatestSlot } }, -- oldest first within High, Normal and Low
	Tokens: { [any]: { [any]: any } }, -- member and LatestKey value to slot token
	Counts: { [any]: number }, -- keys per member for the LRU limit
	-- Eviction lists belong to individual members.
	Old: { [any]: { Slots: { LatestSlot }, Frames: { number }, Idle: boolean, Stays: boolean, At: number } },
	Blocks: { [any]: Block }?, -- broadcast blocks by member
	Packs: number, -- flushes so far
	Walking: boolean, -- set during Pack and left set if sealing raises
	Over: boolean,
	Fresh: { LatestSlot }, -- server Refresh slots, including stale ones until cleanup
	FreshCap: number,
	FreshAt: number, -- next Refresh sweep, or math.huge if none
}

local Datagram = {}

function Datagram.InitRuntime(rt: Runtime): ()
	rt.Sched.Datagram = {
		Buf = buffer.create(Const.Wire.MaxDatagram),
		Refs = {} :: { any },
		RxMembers = {} :: { [any]: boolean }, -- members to clear on PlayerRemoving
		Meta = setmetatable({}, { __mode = "k" }) :: { [any]: Meta },
		FreshAt = math.huge, -- earliest Refresh sweep for FlushServer
		Runs = {} :: { [number]: number }, -- row count by VStream record
		AnyFresh = false,
		KeysAt = math.huge, -- next OldKeys sweep, 0 for soon or math.huge for none
	}
end

local function metaOf(rt: Runtime, slots: any): Meta
	local metas = rt.Sched.Datagram.Meta
	local meta = metas[slots]
	if meta == nil then
		meta = {
			Pending = { {}, {}, {} },
			Tokens = {},
			Counts = {},
			Old = {},
			Blocks = nil,
			Packs = 0,
			Walking = false,
			Over = false,
			Fresh = {},
			FreshCap = FRESH_MIN,
			FreshAt = math.huge,
		}
		metas[slots] = meta
	end
	return meta
end

-- A busy queue can delay the refresh sweep indefinitely. Compact Fresh as it doubles
-- so evicted slots cannot accumulate between sweeps.
local function dropOrphans(meta: Meta, slots: any)
	local fresh = meta.Fresh
	local kept = 0
	for i = 1, #fresh do
		local slot = fresh[i]
		fresh[i] = nil
		if slots[(slot :: any)._Token] == slot then
			kept += 1
			fresh[kept] = slot
		end
	end
	meta.FreshCap = math.max(FRESH_MIN, 2 * kept)
end

local function sweepAt(rt: Runtime, meta: Meta, due: number)
	local at = math.ceil(due / SWEEP_GRID) * SWEEP_GRID
	if at < meta.FreshAt then
		meta.FreshAt = at
	end
	local scratch = rt.Sched.Datagram
	if at < scratch.FreshAt then
		scratch.FreshAt = at
	end
end

-- If sealing raises, Pack leaves gaps that # cannot count across. Close the gaps and
-- discard evicted slots.
local function compact(meta: Meta, slots: any)
	if not meta.Walking then
		return
	end
	meta.Walking = false
	for p = 1, 3 do
		local list, kept = meta.Pending[p], 0
		for i = 1, table.maxn(list) do
			local slot: any = list[i]
			list[i] = nil
			if slot ~= nil and (slot.Rows ~= nil or slots[slot._Token] == slot) then
				kept += 1
				list[kept] = slot
			end
		end
	end
end

local function prioIndex(ms: Shapes.MemberState): number
	local p = (PRIO :: any)[ms.Record.Options.Priority] or PRIO.Normal
	return if p > 3 then 3 else p
end

-- An Unordered record still has a reliable copy, so shedding its datagram does not
-- count as a drop.
local function dropped(rt: Runtime, ms: any, reason: string, player: any)
	if ms ~= nil and ms.Record.Options.Delivery ~= "Unordered" then
		Stats.Drop(rt, ms, reason, player)
	end
end

local function shed(rt: Runtime, ms: any, player: any)
	rt.Stats.Security.DgramShed += 1
	dropped(rt, ms, Const.Drop.DgramShed, player)
end

-- Skip eviction candidates whose frame or pending state has changed.
local function nextOld(old: any): LatestSlot?
	local list, frames = old.Slots, old.Frames
	for i = #list, 1, -1 do
		local slot, frame = list[i], frames[i]
		list[i], frames[i] = nil, nil
		if slot.Frame == frame and (not slot._Pending) == old.Idle then
			return slot
		end
	end
	return nil
end

-- Evict the oldest idle slot. If all slots are pending, shed the least recently
-- written value. At the cap each new key evicts one slot, so reuse a sorted list.
-- Only an idle list with no older pending slot can survive a flush. Otherwise sort on
-- the second eviction before that flush.
local function evict(rt: Runtime, meta: Meta, ms: any): any
	local old = meta.Old[ms]
	local again = old ~= nil and old.At == meta.Packs
	local slot: any = if old ~= nil and (old.Stays or again) then nextOld(old) else nil
	if slot == nil then
		local idle: { any }, busy: { any } = {}, {}
		local waited = false
		for _, one in meta.Tokens[ms] do
			if one._Pending then
				table.insert(busy, one)
				waited = waited or one.Frame < rt.Frame
			else
				table.insert(idle, one)
			end
		end
		local list: { any }, frames = if idle[1] ~= nil then idle else busy, {}
		local stays = list == idle and not waited
		if stays or again then
			table.sort(list, function(a: any, b: any)
				return a.Frame > b.Frame
			end)
			for i, one in list do
				frames[i] = one.Frame
			end
		else
			slot = list[1]
			for _, one in list do
				if one.Frame < slot.Frame then
					slot = one
				end
			end
			list = {}
		end
		old = { Slots = list, Frames = frames, Idle = idle[1] ~= nil, Stays = stays, At = meta.Packs }
		meta.Old[ms] = old
		slot = slot or nextOld(old)
	end
	if slot._Pending then
		shed(rt, ms, nil)
	end
	return slot
end

-- Compare the last send with the bytes starting at start in b and the refs after r0
-- in srcRefs.
local function sameAsSent(
	slot: LatestSlot,
	b: buffer,
	start: number,
	len: number,
	srcRefs: { any },
	r0: number,
	refN: number
): boolean
	if not slot.Sent or slot.Len ~= len or slot.RefN ~= refN then
		return false
	end
	local a = slot.Buf
	local i = 0
	while i + 4 <= len do
		if buffer.readu32(a, i) ~= buffer.readu32(b, start + i) then
			return false
		end
		i += 4
	end
	while i < len do
		if buffer.readu8(a, i) ~= buffer.readu8(b, start + i) then
			return false
		end
		i += 1
	end
	local refs = slot.Refs
	for j = 1, refN do
		if refs[j] ~= srcRefs[r0 + j] then
			return false
		end
	end
	return true
end

local function newSlot(
	rt: Runtime,
	meta: Meta,
	slots: any,
	ms: Shapes.MemberState,
	token: any,
	key: any,
	len: number
): LatestSlot
	local created: LatestSlot = {
		Member = ms,
		Key = key,
		Buf = buffer.create(math.max(len, 67)),
		Len = 0,
		Refs = NO_REFS,
		RefN = 0,
		Prio = prioIndex(ms),
		Frame = 0,
		Gen = 0,
		SentAt = 0,
		Sent = false,
		Refresh = 0,
		Resends = 0,
	}
	local k: any = if token ~= nil then token else created
	slots[k] = created
	local anyCreated: any = created
	anyCreated._Token = k
	local refresh = ms.Record.Options.Refresh
	if refresh ~= nil and rt.Realm == "Server" then
		created.Refresh = refresh
		local fresh = meta.Fresh
		if #fresh >= meta.FreshCap then
			dropOrphans(meta, slots)
		end
		table.insert(fresh, created)
		rt.Sched.Datagram.AnyFresh = true
	end
	return created
end

-- Latest writes ---------------------------------------------------------------
local function keyedSlot(
	rt: Runtime,
	meta: Meta,
	slots: any,
	ms: Shapes.MemberState,
	tokens: { [any]: any },
	key: any,
	len: number
): LatestSlot
	local nkey = normKey(key)
	local slot: LatestSlot? = tokens[nkey]
	if slot == nil then
		local old: any = if (meta.Counts[ms] or 0) >= MAX_KEYS then evict(rt, meta, ms) else nil
		slot = newSlot(rt, meta, slots, ms, nil, key, len)
		tokens[nkey] = slot
		newKey(rt)
		-- A table of exactly 1,024 entries can rehash on every insert. Add the new
		-- key before removing the old one.
		if old ~= nil then
			tokens[normKey(old.Key)] = nil
			slots[old] = nil
		else
			meta.Counts[ms] = (meta.Counts[ms] or 0) + 1
		end
	end
	return slot :: LatestSlot
end

local function store(
	rt: Runtime,
	meta: Meta,
	slot: LatestSlot,
	src: buffer,
	start: number,
	len: number,
	srcRefs: { any },
	r0: number,
	refN: number,
	gen: number
)
	if slot.Sent then
		if
			not (slot :: any)._Pending
			and rt.FrameNow - slot.SentAt < slot.Refresh
			and sameAsSent(slot, src, start, len, srcRefs, r0, refN)
		then
			-- An identical write within Refresh counts as use without another send.
			slot.Frame = rt.Frame
			return
		end
		slot.Sent = false
	end
	if buffer.len(slot.Buf) < len then
		slot.Buf = buffer.create(math.max(len, 2 * buffer.len(slot.Buf)))
	end
	bcopy(slot.Buf, 0, src, start, len)
	slot.Len = len
	if refN > 0 or slot.RefN > 0 then
		local refs = slot.Refs
		if refs == NO_REFS then
			refs = {}
			slot.Refs = refs
		end
		for i = 1, refN do
			refs[i] = srcRefs[r0 + i]
		end
		for i = refN + 1, slot.RefN do
			refs[i] = nil
		end
		slot.RefN = refN
	end
	slot.Gen = gen
	slot.Resends = 0
	local frame = rt.Frame
	slot.Frame = frame
	local anySlot = slot :: any
	if not anySlot._Pending then
		anySlot._Pending = frame
		table.insert(meta.Pending[slot.Prio], slot)
	end
end

-- Return the member's keys to Meta.Tokens when the block stops waiting.
local function closeBlock(meta: Meta, block: Block)
	block._Pending = false
	block.N = 0
	meta.Tokens[block.Member] = block.Tokens
	block.Tokens = nil
end

-- Replace the closed block at list[at] with one slot per unsent row, skipping the
-- first `sent` rows. Keep the pending frame and queue position. Return the new last
-- index.
local function toSlots(
	rt: Runtime,
	meta: Meta,
	slots: any,
	block: Block,
	sent: number,
	count: number,
	since: number,
	list: { any },
	at: number,
	last: number
): number
	local ms = block.Member
	local tokens = meta.Tokens[ms]
	if tokens == nil then
		tokens = {}
		meta.Tokens[ms] = tokens
	end
	local more = count - sent - 1
	if at < last then
		table.move(list, at + 1, last, at + 1 + more)
	end
	local size, keys, wire = block.Rows.Size, block.Keys, block.Wire
	local field: RowKey.RowKey? = if block.Bare then block.Rows.Key else nil
	local body = Stream.VarLen(wire) + Stream.VarLen(size * 2)
	local len = body + size
	for r = sent + 1, count do
		local key = keys[r]
		local slot = keyedSlot(rt, meta, slots, ms, tokens, key, len)
		if buffer.len(slot.Buf) < len then
			slot.Buf = buffer.create(len)
		end
		local buf = slot.Buf
		Stream.WriteVar(buf, Stream.WriteVar(buf, 0, wire), size * 2)
		if field ~= nil then
			local stride, before, behind = size - field.Size, field.At, body + field.At + field.Size
			bcopy(buf, body, block.Buf, (r - 1) * stride, before)
			RowKey.Write(buf, body + before, field.Size, key - field.Min)
			bcopy(buf, behind, block.Buf, (r - 1) * stride + before, stride - before)
		else
			bcopy(buf, body, block.Buf, (r - 1) * size, size)
		end
		local refs = slot.Refs
		for i = 1, slot.RefN do
			refs[i] = nil
		end
		slot.Len, slot.RefN, slot.Gen, slot.Resends, slot.Frame = len, 0, 0, 0, block.Frame;
		(slot :: any)._Pending = since
		list[at] = slot
		at += 1
	end
	return last + more
end

local function dissolve(rt: Runtime, meta: Meta, slots: any, block: Block)
	compact(meta, slots)
	local list: { any } = meta.Pending[block.Prio]
	local count, since = block.N, block._Pending :: number
	closeBlock(meta, block)
	toSlots(rt, meta, slots, block, 0, count, since, list, table.find(list, block :: any) :: number, #list)
end

-- A missing key table can belong to a pending block. Split its rows into slots before
-- creating a new table.
local function tokensOf(rt: Runtime, meta: Meta, slots: any, ms: Shapes.MemberState): { [any]: any }
	local block = if meta.Blocks ~= nil then meta.Blocks[ms] else nil
	if block ~= nil and block._Pending then
		dissolve(rt, meta, slots, block)
	else
		meta.Tokens[ms] = {}
	end
	return meta.Tokens[ms]
end

-- Reuse one stream to encode structs directly into idle slots and one scratch buffer
-- for writes that need a copy.
local directStream: any = { Buf = buffer.create(0), Cap = 0, Heap = 0 }
local directScratch = buffer.create(67)

function Datagram.WriteStructB(
	rt: Runtime,
	slots: { [any]: LatestSlot },
	ms: Shapes.MemberState,
	codec: Shapes.CompiledCodec,
	wire: number,
	v: any,
	bare: boolean? -- unicast omits the length between id and body
): number?
	local plain = type(v) == "table" and getmetatable(v) == nil
	if codec.Size.MaxSize :: number >= 64 or (codec._EncodeMode == "Struct" and not plain) then
		return nil
	end
	local checked = codec._Checked
	if checked == nil then
		checked = (require :: any)(script.Parent.Parent.Schema.Compile).Checked(codec)
	end
	if not checked then
		return nil
	end
	local anySlots = slots :: any
	local meta = metaOf(rt, anySlots)
	local field = ms.Record.Options.LatestKey
	local slot: LatestSlot?, key: any, tokens: any = nil, nil, nil
	if field ~= nil then
		tokens = meta.Tokens[ms] or tokensOf(rt, meta, anySlots, ms)
		key = v[field]
		slot = tokens[key]
	else
		slot = anySlots[ms]
	end
	local at = if wire < 0x80 then 1 else 2
	local body = if bare then at else at + 1
	-- A failed encode must preserve pending values and the last value saved for
	-- Refresh comparisons. Only idle slots are safe to overwrite.
	local direct = slot ~= nil and not slot.Sent and not (slot :: any)._Pending
	local dst = if direct then (slot :: LatestSlot).Buf else directScratch
	if direct and buffer.len(dst) < 67 then
		dst = buffer.create(67);
		(slot :: LatestSlot).Buf = dst
	end
	directStream.Buf, directStream.Cap = dst, buffer.len(dst)
	local _, nc, status = (checked :: any)(directStream, dst, body, v)
	if status ~= nil then
		return nil
	end
	if wire < 0x80 then
		writeu8(dst, 0, wire)
	else
		writeu8(dst, 0, bor(band(wire, 0x7F), 0x80))
		writeu8(dst, 1, rshift(wire, 7))
	end
	if not bare then
		writeu8(dst, at, (nc - body) * 2)
	end
	if not direct then
		local into = slot
			or if field ~= nil
				then keyedSlot(rt, meta, anySlots, ms, tokens, key, 67)
				else newSlot(rt, meta, anySlots, ms, ms, nil, 67)
		store(rt, meta, into, dst, 0, nc, NO_REFS, 0, 0, 0)
		return nc
	end
	local idle = slot :: LatestSlot
	if idle.RefN ~= 0 then
		local refs = idle.Refs
		for i = 1, idle.RefN do
			refs[i] = nil
		end
		idle.RefN = 0
	end
	idle.Len, idle.Gen, idle.Resends = nc, 0, 0
	local frame = rt.Frame
	idle.Frame = frame
	local anySlot = idle :: any
	anySlot._Pending = frame
	local list = meta.Pending[idle.Prio]
	list[#list + 1] = idle
	return nc
end

--- Keeps only the last write to each member and key before Pack.
function Datagram.WriteLatest(
	rt: Runtime,
	slots: { [any]: LatestSlot },
	ms: Shapes.MemberState,
	key: any,
	s: Stream,
	k: number
): ()
	local anySlots = slots :: any
	local meta = metaOf(rt, anySlots)
	local start = Stream.Start(s, k)
	local len = s.Ends[k] - start
	local r0 = Stream.RefStart(s, k)
	local slot: LatestSlot
	if ms.Record.Options.LatestKey ~= nil then
		local tokens = meta.Tokens[ms] or tokensOf(rt, meta, anySlots, ms)
		slot = tokens[key] or keyedSlot(rt, meta, anySlots, ms, tokens, key, len)
	else
		slot = anySlots[ms] or newSlot(rt, meta, anySlots, ms, ms, key, len)
	end
	store(rt, meta, slot, s.Buf, start, len, s.Refs, r0, s.RefEnds[k] - r0, Stream.Charge(s, k))
end

--- Encodes consecutive plain structs through one scratch stream. Returns the first
--- unhandled index and the number of bytes written.
function Datagram.WriteRun(
	rt: Runtime,
	slots: { [any]: LatestSlot },
	ms: Shapes.MemberState,
	w: Stream,
	codec: Shapes.CompiledCodec,
	wire: number,
	values: { any },
	i: number,
	n: number
): (number, number)
	local anySlots = slots :: any
	local meta = metaOf(rt, anySlots)
	local field = ms.Record.Options.LatestKey
	local tokens = if field ~= nil then meta.Tokens[ms] or tokensOf(rt, meta, anySlots, ms) else nil
	local buf = w.Buf
	local bytes = 0
	local checked = if (codec.Size.MaxSize :: number) < 64 then Stream.Checked(codec) else nil
	if checked then
		-- Inline Stream.StructB on the scratch buffer and write the slot as store
		-- does.
		local at = if wire < 0x80 then 1 else 2
		local w0 = if at == 1 then wire else bor(band(wire, 0x7F), 0x80)
		local w1 = rshift(wire, 7)
		local frame = rt.Frame
		local pending = meta.Pending
		while i <= n do
			local v = rawget(values, i)
			if type(v) ~= "table" or getmetatable(v) ~= nil then
				break
			end
			local b = w.Buf
			local _, len, status = (checked :: any)(w, b, at + 1, v)
			if status ~= nil then
				break
			end
			writeu8(b, 0, w0)
			if at == 2 then
				writeu8(b, 1, w1)
			end
			writeu8(b, at, (len - at - 1) * 2)
			local slot: LatestSlot
			if tokens ~= nil then
				local key = v[field]
				slot = tokens[key] or keyedSlot(rt, meta, anySlots, ms, tokens, key, len)
			else
				slot = anySlots[ms] or newSlot(rt, meta, anySlots, ms, ms, nil, len)
			end
			local anySlot: any = slot
			if anySlot.Sent or anySlot._Pending or buffer.len(slot.Buf) < len then
				store(rt, meta, slot, buf, 0, len, NO_REFS, 0, 0, 0)
			else
				bcopy(slot.Buf, 0, buf, 0, len)
				slot.Len = len
				if slot.RefN > 0 then
					local refs = slot.Refs
					for r = 1, slot.RefN do
						refs[r] = nil
					end
					slot.RefN = 0
				end
				slot.Gen, slot.Resends, slot.Frame = 0, 0, frame
				anySlot._Pending = frame
				local list = pending[slot.Prio]
				list[#list + 1] = slot
			end
			bytes += len
			i += 1
		end
		return i, bytes
	end
	local structB = Stream.StructB
	while i <= n do
		local v = rawget(values, i)
		local len = structB(w, codec, wire, v)
		if len == nil then
			break
		end
		local slot: LatestSlot
		if tokens ~= nil then
			local key = v[field]
			slot = tokens[key] or keyedSlot(rt, meta, anySlots, ms, tokens, key, len)
		else
			slot = anySlots[ms] or newSlot(rt, meta, anySlots, ms, ms, nil, len)
		end
		store(rt, meta, slot, buf, 0, len, NO_REFS, 0, 0, 0)
		bytes += len
		i += 1
	end
	return i, bytes
end

local function trim(keys: { any }, n: number)
	for r = #keys, n + 1, -1 do
		keys[r] = nil
	end
end

-- Keyed rows ------------------------------------------------------------------
-- Increasing integer keys can share a presence bitmap when one bit per number in the
-- range costs at most half as many bits as the keys.
local function countable(block: Block, n: number): boolean
	local field: RowKey.RowKey? = block.Rows.Key
	if field == nil or not (block.Rising and block.Whole) then
		return false
	end
	local first, last = block.Keys[1], block.Keys[n]
	return first >= field.Min and last <= field.Max and last - first < 4 * field.Size * n
end

-- Append keys after the first base entries only if all keys remain distinct.
local function takeKeys(block: Block, base: number, values: { any }, n: number): boolean
	local keys, field = block.Keys, block.Rows.Field
	local rising = block.Rising or base == 0
	local whole = block.Whole or base == 0
	local last = if base == 0 then -math.huge else keys[base]
	local seen: { [any]: boolean }? = nil
	for i = 1, n do
		local key = values[i][field]
		if rising and type(key) == "number" and key > last then
			last = key
			whole = whole and key % 1 == 0
		else
			rising = false
			if seen == nil then
				seen = {}
				for r = 1, base + i - 1 do
					(seen :: any)[keys[r]] = true
				end
			end
			if key == nil or key ~= key or (seen :: any)[key] then
				-- Drop the keys written so far. Those of the first base rows are still
				-- in use.
				trim(keys, base)
				return false
			end
			(seen :: any)[key] = true
		end
		keys[base + i] = key
	end
	block.Rising, block.Whole = rising, whole
	return true
end

--- Queues the initial rows of a FireAllEach with a LatestKey as one block. Returns
--- the number accepted. A zero result leaves the caller to handle the whole list.
function Datagram.WriteRows(
	rt: Runtime,
	slots: { [any]: LatestSlot },
	ms: Shapes.MemberState,
	rows: any, -- Codec/Rows
	wire: number,
	values: { any },
	n: number
): number
	local meta = metaOf(rt, slots)
	compact(meta, slots)
	local blocks = meta.Blocks or {}
	meta.Blocks = blocks
	local field = rows.Field
	local prio = prioIndex(ms)
	local list: { any } = meta.Pending[prio]
	local waiting = #list
	local block: any = blocks[ms]
	local base = 0
	if block ~= nil and block._Pending then
		-- Append distinct keys only if no intervening entry would be overtaken.
		base = block.N
		if list[waiting] ~= block or block.Rows ~= rows or block.Wire ~= wire then
			return 0
		end
	elseif meta.Over or waiting > 4 * n then
		return 0
	else
		for i = 1, waiting do
			if list[i].Member == ms then
				return 0
			end
		end
	end
	n = rows.Plain(values, n)
	if n == 0 or base + n > MAX_KEYS then
		return 0
	end
	if block == nil or block.Rows ~= rows then
		block = {
			Member = ms,
			Rows = rows,
			Buf = buffer.create(n * rows.Size),
			N = 0,
			Keys = table.create(n),
			Rising = true,
			Whole = true,
			Bare = false,
			Wire = wire,
			Prio = prio,
			Frame = 0,
			Tokens = nil,
			_Pending = false,
		}
		block._Token = block
		blocks[ms] = block
		newKey(rt)
	end
	local keys = block.Keys
	local same = true
	for i = 1, n do
		local key = values[i][field]
		if key == nil or key ~= keys[base + i] then
			same = false
			break
		end
	end
	if not same then
		if not takeKeys(block, base, values, n) then
			return 0
		end
		local bare = countable(block, base + n)
		if base == 0 then
			block.Bare = bare
		elseif bare ~= block.Bare then
			trim(keys, base)
			return 0
		end
	end
	local bare = block.Bare
	local size = if bare then rows.Size - rows.Key.Size else rows.Size
	local need = (base + n) * size
	if buffer.len(block.Buf) < need then
		local bigger = buffer.create(math.max(need, 2 * buffer.len(block.Buf)))
		bcopy(bigger, 0, block.Buf)
		block.Buf = bigger
	end
	local good = rows.Write(rows, block.Buf, base * size, values, 1, n, same and rows.Same, bare)
	if not same then
		trim(keys, base + good)
	end
	if good == 0 then
		return 0
	end
	local frame = rt.Frame
	block.N, block.Wire, block.Frame = base + good, wire, frame
	if base == 0 then
		block._Pending = frame
		block.Tokens = meta.Tokens[ms]
		meta.Tokens[ms] = nil
		list[waiting + 1] = block
	end
	return good
end

--- Splits every pending block into individual slots.
function Datagram.Dissolve(rt: Runtime, slots: { [any]: LatestSlot }): ()
	local meta: Meta? = rt.Sched.Datagram.Meta[slots]
	if meta ~= nil and meta.Blocks ~= nil then
		for _, block in meta.Blocks do
			if block._Pending then
				dissolve(rt, meta, slots, block)
			end
		end
	end
end

--- Queues the last value again when its Refresh interval expires, up to MAX_RESENDS
--- times per Fire.
function Datagram.Refresh(rt: Runtime, slots: { [any]: LatestSlot }?, now: number): ()
	local meta = if slots ~= nil then rt.Sched.Datagram.Meta[slots] else nil
	if meta == nil then
		return
	end
	local at = meta.FreshAt
	if at == math.huge then
		return
	elseif now < at then
		local scratch = rt.Sched.Datagram
		if at < scratch.FreshAt then
			scratch.FreshAt = at
		end
		return
	end
	local fresh = meta.Fresh
	local anySlots = slots :: any
	local frame = rt.Frame
	local nextAt = math.huge
	local i, n = 1, #fresh
	while i <= n do
		local slot = fresh[i]
		local anySlot: any = slot
		if anySlots[anySlot._Token] ~= slot then
			fresh[i] = fresh[n]
			fresh[n] = nil
			n -= 1
			continue
		end
		if not anySlot._Pending and slot.Sent and slot.Resends < MAX_RESENDS then
			local due = slot.SentAt + slot.Refresh
			if due <= now then
				slot.Resends += 1
				anySlot._Pending = frame
				table.insert(meta.Pending[slot.Prio], slot)
			elseif due < nextAt then
				nextAt = due
			end
		end
		i += 1
	end
	meta.FreshAt = math.huge
	if nextAt < math.huge then
		sweepAt(rt, meta, nextAt)
	end
end

function Datagram.PendingCount(rt: Runtime, slots: { [any]: LatestSlot }): number
	local meta = rt.Sched.Datagram.Meta[slots]
	if meta == nil then
		return 0
	end
	compact(meta, slots)
	return #meta.Pending[1] + #meta.Pending[2] + #meta.Pending[3]
end

function Datagram.Clear(rt: Runtime, slots: { [any]: LatestSlot }): ()
	table.clear(slots)
	rt.Sched.Datagram.Meta[slots] = nil
end

-- Datagram packing ------------------------------------------------------------
-- Shared packing state saves a closure per player. The emit callback must neither
-- reenter Pack nor deliver synchronously.
local EMPTY = buffer.create(0)
local pOut: buffer = EMPTY
local pRefs: { any } = NO_REFS
local pScratch: any = nil
local pEmit: ((payload: buffer, len: number, refs: { any }, refN: number) -> ())? = nil
local pN, pRefN, pSent, pRecords = 0, 0, 0, 0
local pMax, pBudget = 0, 0
local pGen, pCeiling = 0, 0 -- generic cost and the receiver's limit per frame
local pMaxRecords: number? = nil
local pClosed = false
-- Each datagram spends its payload plus fixed frame and call overhead.
local pLeft, pFixed, pRoom = math.huge, 0, 0
-- On the V lane, consecutive records with the same id share a header when that saves
-- bytes. The layout is [0][lenRefs][refCount?][14][id][count][bodies].
local pBroadcast = false
local rN, rAt, rId0, rId1, rIdLen = 0, 0, 0, 0, 0
local rFolded, rHasRef, rRefs, rCountAt, rInnerAt = false, 0, 0, 0, 0
local rBOff = { 0, 0, 0 }
local rBLen = { 0, 0, 0 }

local function bRecordBody(b: buffer, off: number, len: number, idLen: number): (number, number)
	local stop = off + len
	local c = off + idLen
	local b0 = readu8(b, c)
	local hasRef = b0 % 2
	c += 1
	if b0 >= 0x80 then
		while c < stop and readu8(b, c) >= 0x80 do
			c += 1
		end
		c += 1
	end
	local bodyOff = c + hasRef
	return bodyOff, stop - bodyOff
end

-- Finish the batch count and optional one-byte ref count. If lenRefs needs only one
-- of its two reserved bytes, shift the body back one byte.
local function closeRun()
	if rFolded then
		local out = pOut
		writeu8(out, rCountAt, rN)
		local innerLen = pN - rInnerAt
		local lenRefs = innerLen * 2 + rHasRef
		if lenRefs < 0x80 then
			writeu8(out, rAt + 1, lenRefs)
			if rHasRef == 1 then
				writeu8(out, rAt + 2, rRefs)
			end
			bcopy(out, rInnerAt - 1, out, rInnerAt, innerLen)
			pN -= 1
		else
			writeu8(out, rAt + 1, bor(band(lenRefs, 0x7F), 0x80))
			writeu8(out, rAt + 2, rshift(lenRefs, 7))
			if rHasRef == 1 then
				writeu8(out, rAt + 3, rRefs)
			end
		end
		rFolded = false
	end
	rN = 0
end

local function foldRun(out: buffer, idLen: number, hasRef: number, src: buffer, bodyOff: number, bodyLen: number)
	local innerAt = rAt + 3 + hasRef
	local prev = if idLen == 1 then 3 else 2
	local n1 = innerAt + 2 + idLen
	local n2 = n1 + rBLen[1]
	local n3 = n2 + rBLen[2]
	-- The first body moves right. Each later body shifts less far right and may move
	-- left. To preserve unread bytes, copy bodies moving right in reverse order and
	-- those moving left in forward order.
	if prev == 3 and n3 > rBOff[3] then
		bcopy(out, n3, out, rBOff[3], rBLen[3])
	end
	if n2 > rBOff[2] then
		bcopy(out, n2, out, rBOff[2], rBLen[2])
	end
	bcopy(out, n1, out, rBOff[1], rBLen[1])
	if n2 < rBOff[2] then
		bcopy(out, n2, out, rBOff[2], rBLen[2])
	end
	if prev == 3 and n3 < rBOff[3] then
		bcopy(out, n3, out, rBOff[3], rBLen[3])
	end
	local at = if prev == 3 then n3 + rBLen[3] else n2 + rBLen[2]
	bcopy(out, at, src, bodyOff, bodyLen)
	pN = at + bodyLen
	writeu8(out, rAt, 0)
	writeu8(out, innerAt, CTRL_BATCH)
	writeu8(out, innerAt + 1, rId0)
	if idLen == 2 then
		writeu8(out, innerAt + 2, rId1)
	end
	rCountAt = innerAt + 1 + idLen
	rN = prev + 1
	rFolded, rHasRef, rInnerAt = true, hasRef, innerAt
end

local function finish()
	if pN > 0 then
		if rFolded then
			closeRun()
		else
			rN = 0
		end
		(pEmit :: any)(pOut, pN, pRefs, pRefN)
		pSent += 1
		pLeft -= pN + REF_BYTES * pRefN + pFixed
		local room = pLeft - pFixed
		pRoom = if room < pBudget then room else pBudget
		local refs = pRefs
		for i = 1, pRefN do
			refs[i] = nil
		end
		pN, pRefN, pRecords, pGen = 0, 0, 0, 0
		if pSent >= pMax then
			pClosed = true
		end
	end
end

-- NO_ROOM lasts for this flush. TOO_BIG means no datagram can carry the record.
local ADDED, NO_ROOM, TOO_BIG = 0, 1, 2

local function add(src: buffer, off: number, len: number, srcRefs: { any }, r0: number, rc: number, gen: number): number
	local cost = len + REF_BYTES * rc
	if pClosed or cost > pBudget or gen > pCeiling then
		return if cost > pBudget or gen > pCeiling then TOO_BIG else NO_ROOM
	end
	local bcast = pBroadcast
	local id0, id1, idLen = 0, 0, 0
	local same, folding = false, false
	local bodyOff, bodyLen, hasRef, addBytes = 0, 0, 0, len
	if bcast then
		id0 = readu8(src, off)
		idLen = if id0 < 0x80 then 1 else 2
		id1 = if idLen == 2 then readu8(src, off + 1) else 0
		same = rN > 0
			and id0 ~= 0
			and id0 == rId0
			and id1 == rId1
			and (not rFolded or rHasRef == 1 or rc == 0)
			and rRefs + rc <= 255
		if same then
			if rFolded then
				bodyOff, bodyLen = bRecordBody(src, off, len, idLen)
				if pN - rInnerAt + bodyLen >= 8192 then
					same = false -- keep lenRefs within two bytes
				else
					addBytes = bodyLen
				end
			elseif rN + 1 == (if idLen == 1 then 4 else 3) then
				bodyOff, bodyLen = bRecordBody(src, off, len, idLen)
				local bodies = rBLen[1] + rBLen[2] + (if idLen == 1 then rBLen[3] else 0) + bodyLen
				if 2 + idLen + bodies >= 8192 then
					same = false
				else
					hasRef = if rRefs + rc > 0 then 1 else 0
					folding = true
					addBytes = rAt + 5 + idLen + hasRef + bodies - pN
				end
			end
		end
		if not same and rN > 0 then
			closeRun()
		end
	end
	local maxRecords = pMaxRecords
	if
		pN + REF_BYTES * pRefN + addBytes + REF_BYTES * rc > pRoom
		or (maxRecords ~= nil and (pRecords >= maxRecords or pRefN + rc > REFS_C2S))
		or pGen + gen > pCeiling
	then
		finish()
		if pClosed then
			return NO_ROOM
		elseif cost > pRoom then
			pClosed = true
			return NO_ROOM
		end
		same, folding, addBytes = false, false, len
	end
	pRecords += 1
	pGen += gen
	local out = pOut
	local n = pN
	if n + addBytes > buffer.len(out) then
		-- A custom MaxUnrel can allow more plaintext than the scratch buffer holds.
		local bigger = buffer.create(math.max(n + addBytes, 2 * buffer.len(out)))
		bcopy(bigger, 0, out, 0, n)
		out = bigger
		pOut = bigger
		pScratch.Buf = bigger
	end
	if same and rFolded then
		bcopy(out, n, src, bodyOff, bodyLen)
		pN = n + bodyLen
		rN += 1
		rRefs += rc
		if rN == BATCH_MAX then
			closeRun()
		end
	elseif folding then
		foldRun(out, idLen, hasRef, src, bodyOff, bodyLen)
		rRefs += rc
	else
		bcopy(out, n, src, off, len)
		pN = n + len
		if bcast then
			if same then
				rN += 1
				rRefs += rc
				rBOff[rN], rBLen[rN] = bRecordBody(out, n, len, idLen)
			elseif id0 ~= 0 then
				rN, rAt, rId0, rId1, rIdLen = 1, n, id0, id1, idLen
				rFolded, rHasRef, rRefs = false, 0, rc
				rBOff[1], rBLen[1] = bRecordBody(out, n, len, idLen)
			end
		end
	end
	local refs, refN = pRefs, pRefN
	for i = 1, rc do
		refs[refN + i] = srcRefs[r0 + i]
	end
	pRefN = refN + rc
	return ADDED
end

local POW2: { [number]: number } = {}
for bit = 0, 7 do
	POW2[bit] = 2 ^ bit
end
-- Use one temporary record for a row that needs the ordinary add path.
local rowRecord = buffer.create(4 + 255)

-- Pack rows as [id][length][row] without building each record. Once a BATCH fits,
-- copy its rows together. Return the number added before the flush fills or a row
-- proves too large for any datagram.
local function addRows(src: buffer, at: number, count: number, size: number, wire: number): number
	local head = Stream.WriteVar(rowRecord, Stream.WriteVar(rowRecord, 0, wire), size * 2)
	local id0 = readu8(rowRecord, 0)
	local idLen = if id0 < 0x80 then 1 else 2
	local id1 = if idLen == 2 then readu8(rowRecord, 1) else 0
	local least = if idLen == 1 then 4 else 3 -- minimum run for a BATCH
	local done = 0
	while done < count and not pClosed do
		local left, out = count - done, pOut
		local mine = rN > 0 and rId0 == id0 and rId1 == id1
		if rN > 0 and not mine then
			closeRun()
		end
		local room = math.min(pRoom - REF_BYTES * pRefN, buffer.len(out)) - pN
		if mine and rFolded and rHasRef == 0 then
			local n = math.min(left, BATCH_MAX - rN, (math.min(room, rInnerAt + 8191 - pN)) // size)
			if n > 0 then
				bcopy(out, pN, src, at, n * size)
				pN += n * size
				rN += n
				pRecords += n
				done += n
				at += n * size
				if rN == BATCH_MAX then
					closeRun()
				end
				continue
			elseif pN + REF_BYTES * pRefN + size > pRoom then
				finish()
				continue
			end
		elseif not mine then
			local n = math.min(left, BATCH_MAX, (math.min(room, 8194) - 5 - idLen) // size)
			if n >= least then
				rAt, rId0, rId1, rIdLen = pN, id0, id1, idLen
				rInnerAt = rAt + 3
				writeu8(out, rAt, 0)
				writeu8(out, rInnerAt, CTRL_BATCH)
				bcopy(out, rInnerAt + 1, rowRecord, 0, idLen)
				rCountAt = rInnerAt + 1 + idLen
				rN, rFolded, rHasRef, rRefs = n, true, 0, 0
				pN = rCountAt + 1
				bcopy(out, pN, src, at, n * size)
				pN += n * size
				pRecords += n
				done += n
				at += n * size
				if n == BATCH_MAX then
					closeRun()
				end
				continue
			end
		end
		bcopy(rowRecord, head, src, at, size)
		if add(rowRecord, 0, head + size, NO_REFS, 0, 0, 0) ~= ADDED then
			break
		end
		done += 1
		at += size
	end
	return done
end

-- ROWS stores the first key and the number of missing keys in `gaps`. If any are
-- missing, `present` has one bit per number from first to last. The layout is
-- [0][lenRefs][20][id][count][gaps][present?][first key][rows]. Return the number
-- packed so add can handle the rest.
local function addBare(block: Block, count: number): number
	local field: RowKey.RowKey = block.Rows.Key
	local size, keys, wire = block.Rows.Size - field.Size, block.Keys, block.Wire
	local fixed = 2 + Stream.VarLen(wire) + field.Size -- fixed bytes in lenRefs
	local done = 0
	while done < count and not pClosed do
		if rN > 0 then
			closeRun()
		end
		local out = pOut
		local room = math.min(pRoom - REF_BYTES * pRefN, buffer.len(out)) - pN
		local n = math.min(count - done, BATCH_MAX, if size > 0 then (room - fixed - 3) // size else BATCH_MAX)
		local first = keys[done + 1]
		local gaps, present, inner = 0, 0, 0
		while n > 0 do
			gaps = keys[done + n] - first - n + 1
			present = if gaps > 0 then (n + gaps + 7) // 8 else 0
			inner = fixed + Stream.VarLen(gaps) + present + n * size
			local over = 1 + Stream.VarLen(inner * 2) + inner - room
			if over <= 0 then
				break
			end
			-- Removing the last row can also shorten the bitmap.
			n -= math.max(1, math.ceil((over - present) / math.max(size, 1)))
		end
		if n <= 0 then
			-- If even an empty datagram is too small, let add handle the row.
			if pN == 0 then
				break
			end
			finish()
			continue
		end
		writeu8(out, pN, 0)
		local c = Stream.WriteVar(out, pN + 1, inner * 2)
		writeu8(out, c, CTRL_ROWS)
		c = Stream.WriteVar(out, c + 1, wire)
		writeu8(out, c, n)
		c = Stream.WriteVar(out, c + 1, gaps)
		if gaps > 0 then
			buffer.fill(out, c, 0, present)
			for r = done + 1, done + n do
				local bit = keys[r] - first
				local at = c + bit // 8
				writeu8(out, at, readu8(out, at) + POW2[bit % 8])
			end
			c += present
		end
		RowKey.Write(out, c, field.Size, first - field.Min)
		c += field.Size
		bcopy(out, c, block.Buf, done * size, n * size)
		pN = c + n * size
		pRecords += n
		done += n
	end
	return done
end

local function sentFresh(rt: Runtime, meta: Meta, slot: LatestSlot, now: number)
	slot.Sent = true
	slot.SentAt = now
	sweepAt(rt, meta, now + slot.Refresh)
end

-- Keep the slot pending if space or client mirror tokens run out.
local function packSlot(
	rt: Runtime,
	meta: Meta,
	slots: any,
	slot: LatestSlot,
	admit: Admit?,
	player: any,
	now: number
): boolean
	local anySlot: any = slot
	if slots[anySlot._Token] ~= slot then
		anySlot._Pending = false -- discard ids from an earlier session
		return false
	elseif admit ~= nil and (pClosed or not admit(slot.Member)) then
		return true
	end
	local status = add(slot.Buf, 0, slot.Len, slot.Refs, 0, slot.RefN, slot.Gen or 0)
	if status ~= ADDED and admit ~= nil then
		admit(slot.Member, true)
	end
	if status == NO_ROOM then
		return true
	end
	anySlot._Pending = false
	if status == TOO_BIG then
		shed(rt, slot.Member, player)
	elseif slot.Refresh > 0 then
		sentFresh(rt, meta, slot, now)
	end
	return false
end

-- Each class queues its oldest slot first. Choose among the three heads by
-- accumulated priority, breaking ties in favour of the higher class.
local function packByPriority(rt: Runtime, meta: Meta, slots: any, admit: Admit?, player: any, now: number)
	local frame = rt.Frame
	local pending = meta.Pending
	local l1, l2, l3 = pending[1], pending[2], pending[3]
	local n1, n2, n3 = #l1, #l2, #l3
	local i1, i2, i3 = 1, 1, 1
	local k1, k2, k3 = 0, 0, 0
	while true do
		local p, best = 0, -1
		if i1 <= n1 then
			p, best = 1, WEIGHT1 * (frame - (l1[i1] :: any)._Pending + 1)
		end
		if i2 <= n2 then
			local score = WEIGHT2 * (frame - (l2[i2] :: any)._Pending + 1)
			if score > best then
				p, best = 2, score
			end
		end
		if i3 <= n3 and WEIGHT3 * (frame - (l3[i3] :: any)._Pending + 1) > best then
			p = 3
		end
		if p == 1 then
			local slot = l1[i1]
			l1[i1] = nil
			i1 += 1
			if packSlot(rt, meta, slots, slot, admit, player, now) then
				k1 += 1
				l1[k1] = slot
			end
		elseif p == 2 then
			local slot = l2[i2]
			l2[i2] = nil
			i2 += 1
			if packSlot(rt, meta, slots, slot, admit, player, now) then
				k2 += 1
				l2[k2] = slot
			end
		elseif p == 3 then
			local slot = l3[i3]
			l3[i3] = nil
			i3 += 1
			if packSlot(rt, meta, slots, slot, admit, player, now) then
				k3 += 1
				l3[k3] = slot
			end
		else
			break
		end
	end
end

-- Flush and cleanup -----------------------------------------------------------
--- Packs Latest first. Slots that run out of room wait while plain records are shed.
--- A nil allowance removes the overall byte limit. Client datagrams also respect
--- maxRecords and Gate's ref limit. Server datagrams reach the byte limit before
--- RefsS2C.
function Datagram.Pack(
	rt: Runtime,
	session: any,
	maxDatagrams: number,
	budget: number,
	emit: (payload: buffer, len: number, refs: { any }, refN: number) -> (),
	maxRecords: number?,
	admit: Admit?,
	allowance: number?,
	fixed: number?
): number
	local S = rt.Sched
	local scratch = S.Datagram
	local slots, dgram
	if session == nil then
		slots, dgram = S.VLatest, S.VStream
	else
		slots, dgram = session.Latest, session.Dgram
	end
	local player = if session ~= nil then session.Player else nil
	pScratch = scratch
	pOut = scratch.Buf
	pRefs = scratch.Refs
	pEmit = emit
	pN, pRefN, pSent, pRecords, pGen = 0, 0, 0, 0, 0
	pBroadcast = session == nil
	rN, rFolded = 0, false
	pMax, pBudget, pMaxRecords = maxDatagrams, budget, maxRecords
	pCeiling = Stream.FrameCeiling(rt)
	pClosed = maxDatagrams <= 0
	pLeft, pFixed, pRoom = math.huge, 0, budget
	if allowance ~= nil then
		pLeft, pFixed = allowance, fixed or 0
		pRoom = math.min(budget, allowance - pFixed)
	end

	if slots ~= nil then
		local meta = scratch.Meta[slots]
		if meta ~= nil then
			meta.Packs += 1
			compact(meta, slots)
			meta.Walking = true
			if meta.Over then
				packByPriority(rt, meta, slots, admit, player, rt.FrameNow)
			else
				local anySlots = slots :: any
				local fresh = #meta.Fresh > 0
				local now = rt.FrameNow
				for p = 1, 3 do
					local list = meta.Pending[p]
					local kept, i, listN = 0, 1, #list
					while i <= listN do
						local slot = list[i]
						list[i] = nil
						local anySlot: any = slot
						if anySlots[anySlot._Token] ~= slot then
							local rows = anySlot.Rows
							if rows ~= nil then -- row block
								local count, since = anySlot.N, anySlot._Pending
								-- Close first so a failed seal cannot send rows
								-- twice.
								closeBlock(meta, anySlot)
								local sent = if anySlot.Bare
									then addBare(anySlot, count)
									else addRows(anySlot.Buf, 0, count, rows.Size, anySlot.Wire)
								-- Unsent rows wait as individual slots for
								-- packByPriority.
								if sent < count then
									listN = toSlots(rt, meta, anySlots, anySlot, sent, count, since, list, i, listN)
									continue
								end
							end
							anySlot._Pending = false
						elseif admit ~= nil and (pClosed or not admit(slot.Member)) then
							-- Keep the newest value until both room and mirror tokens
							-- are available.
							kept += 1
							list[kept] = slot
						else
							local status = add(slot.Buf, 0, slot.Len, slot.Refs, 0, slot.RefN, slot.Gen or 0)
							if status == ADDED then
								anySlot._Pending = false
								if fresh and slot.Refresh > 0 then
									sentFresh(rt, meta, slot, now)
								end
								if pBroadcast and admit == nil and rFolded and rHasRef == 0 and i < listN then
									local out, n, runN = pOut, pN, rN
									local id0, id1, idLen = rId0, rId1, rIdLen
									local bodyOff = idLen + 1
									local maxN = math.min(pRoom - REF_BYTES * pRefN, buffer.len(out), rInnerAt + 8191)
									local maxRun = if maxRecords ~= nil
										then math.min(BATCH_MAX, runN + maxRecords - pRecords)
										else BATCH_MAX
									local added = 0
									while i < listN and runN < maxRun do
										local nextSlot = list[i + 1]
										local nextAny: any = nextSlot
										if
											anySlots[nextAny._Token] ~= nextSlot
											or nextSlot.RefN ~= 0
											or (nextSlot.Gen or 0) ~= 0
										then
											break
										end
										local buf = nextSlot.Buf
										if
											readu8(buf, 0) ~= id0
											or (idLen == 2 and readu8(buf, 1) ~= id1)
											or band(readu8(buf, idLen), 0x81) ~= 0
										then
											break
										end
										local len = nextSlot.Len
										local bodyLen = len - bodyOff
										if len > budget or n + bodyLen > maxN then
											break
										end
										bcopy(out, n, buf, bodyOff, bodyLen)
										n += bodyLen
										runN += 1
										added += 1
										i += 1
										list[i] = nil
										nextAny._Pending = false
										if fresh and nextSlot.Refresh > 0 then
											sentFresh(rt, meta, nextSlot, now)
										end
									end
									if added > 0 then
										pN, rN, pRecords = n, runN, pRecords + added
										if runN == BATCH_MAX then
											closeRun()
										end
									end
								end
							else
								if admit ~= nil then
									admit(slot.Member, true)
								end
								if status == NO_ROOM then
									kept += 1
									list[kept] = slot
								else
									anySlot._Pending = false
									shed(rt, slot.Member, player)
								end
							end
						end
						i += 1
					end
				end
			end
			meta.Walking = false
			meta.Over = pClosed and #meta.Pending[1] + #meta.Pending[2] + #meta.Pending[3] > 0
		end
	end
	if dgram ~= nil and dgram.Count >= dgram.Head then
		local ends, refEnds, members, gens = dgram.Ends, dgram.RefEnds, dgram.Member, dgram.Gen
		local runs = scratch.Runs
		for k = dgram.Head, dgram.Count do
			local start = if k == 1 then 0 else ends[k - 1]
			local rows = if pBroadcast then runs[k] else nil
			if rows ~= nil then
				local wire, at = Stream.ReadVar(dgram.Buf, start)
				for _ = addRows(dgram.Buf, at, rows, (ends[k] - at) // rows, wire) + 1, rows do
					shed(rt, members[k], player)
				end
				continue
			end
			local r0 = if k == 1 then 0 else refEnds[k - 1]
			if add(dgram.Buf, start, ends[k] - start, dgram.Refs, r0, refEnds[k] - r0, gens[k] or 0) ~= ADDED then
				shed(rt, members[k], player)
			end
		end
		if pBroadcast then
			table.clear(runs)
		end
		Stream.Clear(dgram)
	end
	if not pClosed then
		finish()
	end
	local sent = pSent
	pEmit = nil
	pScratch = nil
	pOut = EMPTY
	pRefs = NO_REFS
	return sent
end

--- Returns one datagram for all of a player's waiting records. The caller must seal
--- it before another write reuses the buffer. Returns nil without consuming any
--- records when Pack must handle them.
function Datagram.Whole(rt: Runtime, session: any, budget: number): (buffer?, number, { any }?)
	local dgram: Stream = session.Dgram
	local count, len, refN = dgram.Count, dgram.N, dgram.RefCommitted
	local room = budget - REF_BYTES * refN
	if len > room then
		return nil, 0, nil
	end
	local gens, gen = dgram.Gen, 0
	for k = 1, count do
		gen += gens[k]
	end
	if gen > 0 and gen > Stream.FrameCeiling(rt) then
		return nil, 0, nil
	end
	local buf = dgram.Buf
	local slots = session.Latest
	local scratch = rt.Sched.Datagram
	local meta: Meta? = scratch.Meta[slots]
	if meta ~= nil then
		local pending = meta.Pending
		if pending[1][1] ~= nil or pending[2][1] ~= nil or pending[3][1] ~= nil then
			if meta.Over then
				return nil, 0, nil
			end
			local out: buffer, n = scratch.Buf, 0
			room -= len
			for p = 1, 3 do
				for _, slot in pending[p] do
					local size = slot.Len
					if n + size > room or slot.RefN > 0 or slot.Gen > 0 or slots[(slot :: any)._Token] ~= slot then
						return nil, 0, nil
					end
					bcopy(out, n, slot.Buf, 0, size)
					n += size
				end
			end
			bcopy(out, n, buf, 0, len)
			buf, len = out, n + len
			local now = rt.FrameNow
			for p = 1, 3 do
				local list = pending[p]
				for i, slot in list do
					list[i] = nil
					(slot :: any)._Pending = false
					if slot.Refresh > 0 then
						sentFresh(rt, meta, slot, now)
					end
				end
			end
		end
		meta.Packs += 1
		meta.Over = false
	end
	local refs: { any }? = if refN > 0 then table.move(dgram.Refs, 1, refN, 1, table.create(refN)) else nil
	Stream.Clear(dgram)
	return buf, len, refs
end

--- Sheds only plain records when keepLatest is set.
function Datagram.Discard(rt: Runtime, session: any, reason: string, counter: string, keepLatest: boolean?): number
	local S = rt.Sched
	local slots, dgram
	if session == nil then
		slots, dgram = S.VLatest, S.VStream
	else
		slots, dgram = session.Latest, session.Dgram
	end
	local player = if session ~= nil then session.Player else nil
	local n = 0
	local meta = if slots and not keepLatest then S.Datagram.Meta[slots] else nil
	if meta ~= nil then
		meta.Over = false
		Datagram.Dissolve(rt, slots)
		for p = 1, 3 do
			local list = meta.Pending[p]
			for i = 1, #list do
				local slot = list[i]
				list[i] = nil
				(slot :: any)._Pending = false
				n += 1
				Stats.Drop(rt, slot.Member, reason, player)
			end
		end
	end
	if dgram ~= nil then
		local runs = if session == nil then S.Datagram.Runs else nil
		for k = dgram.Head, dgram.Count do
			for _ = 1, if runs ~= nil then runs[k] or 1 else 1 do
				n += 1
				dropped(rt, dgram.Member[k], reason, player)
			end
		end
		if runs ~= nil then
			table.clear(runs)
		end
		Stream.Clear(dgram)
	end
	if n > 0 then
		rt.Stats.Security[counter] += n
	end
	return n
end

--- Removes pending and refreshable values for a revoked define.
function Datagram.DropDefine(rt: Runtime, slots: { [any]: LatestSlot }, ds: any, player: any): number
	local meta = rt.Sched.Datagram.Meta[slots]
	local anySlots = slots :: any
	local n = 0
	if meta ~= nil and meta.Blocks ~= nil then
		-- Split all pending blocks before removing this define's blocks.
		Datagram.Dissolve(rt, slots)
		for ms in meta.Blocks do
			if ms.Define == ds then
				meta.Blocks[ms] = nil
			end
		end
	end
	for token, slot in anySlots do
		local ms = slot.Member
		if ms.Define == ds then
			anySlots[token] = nil
			if meta ~= nil then
				meta.Tokens[ms] = nil
				meta.Counts[ms] = nil
				meta.Old[ms] = nil
			end
			if slot._Pending then
				slot._Pending = false
				n += 1
				Stats.Drop(rt, ms, Const.Drop.NotGranted, player)
			end
		end
	end
	if meta ~= nil and n > 0 then
		meta.Walking = true
		compact(meta, anySlots)
	end
	return n
end

--- Splits arrays at element boundaries and budgets for each element's possible refs.
function Datagram.Chunks(codec: Shapes.CompiledCodec, array: { any }, budget: number): () -> { any }?
	local node = codec.Node
	local maxLength = if node and node.MaxLength then node.MaxLength else Const.DefaultMax.Array
	local size = codec.Size
	local countLen = Stream.VarLen(maxLength)
	local maxSize = size.MaxSize or (budget * maxLength)
	local elemMax = math.max(1, math.ceil((maxSize - countLen) / math.max(1, maxLength)))
	local refsPerElem = if size.Refs > 0 then math.ceil(size.Refs / math.max(1, maxLength)) else 0
	-- Reserve up to two bytes for the id and three for the record length, plus the
	-- count prefix.
	local per = math.floor((budget - 2 - 3 - countLen) / (elemMax + REF_BYTES * refsPerElem))
	if per < 1 then
		per = 1
	end
	local total = #array
	local minimum = if node then node.MinLength or 0 else 0
	local parts = math.ceil(total / per)
	local extra = 0
	if minimum > 0 and parts > 1 and per <= maxLength and total - (parts - 1) * per < minimum then
		-- Spread a short final chunk across the others. If no partition meets the
		-- minimum, the first chunk fails validation before anything is sent.
		per, extra = total // parts, total % parts
	end
	local at = 1
	return function(): { any }?
		if at > total then
			return nil
		end
		local last = math.min(total, at + per - 1 + (if parts <= extra then 1 else 0))
		parts -= 1
		local chunk = table.move(array, at, last, 1, table.create(last - at + 1))
		at = last + 1
		return chunk
	end
end

Datagram.AcceptLatest = LatestRx.AcceptLatest
Datagram.NumberUnordered = LatestRx.NumberUnordered
Datagram.AcceptUnordered = LatestRx.AcceptUnordered
Datagram.ResetLatestRx = LatestRx.ResetLatestRx
Datagram.ResetPlayerRx = LatestRx.ResetPlayerRx
Datagram.PlayerRemoving = LatestRx.PlayerRemoving

return Datagram
