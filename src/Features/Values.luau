--!strict
-- Replicated values coalesce before a flush. A player override wins, followed by the
-- last group written, the value for everyone and the schema default. Set replaces
-- stored bytes only after encoding succeeds.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Types = require(script.Parent.Parent.Types)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Signal = require(script.Parent.Parent.Core.Signal)
local Groups = require(script.Parent.Groups)
local Stats = require(script.Parent.Stats)
local Log = require(script.Parent.Log)
local Node = require(script.Parent.Parent.Schema.Node)
local Wake = require(script.Parent.Parent.Sched.Wake)

local SERVING, ANSWER = 22, 23 -- Stream.Air

type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState
type Stream = Shapes.Stream
type PlayerRef = Shapes.PlayerRef

-- A player can still need an older version as a delta base. Each line keeps those
-- versions and builds keyframes and deltas on demand.
type Line = {
	Ver: number,
	Img: any, -- current Codec/Delta image
	Imgs: { [number]: any }, -- older versions still held by players
	Holders: { [number]: number }, -- player count by version
	-- A base version indexes the record that leads to Ver. An image from another line
	-- uses its negative id. False means a keyframe is no larger.
	Deltas: { [number]: any },
	Key: ValueRecord?, -- keyframe of Ver
	KeyN: number, -- bytes in the last keyframe
	KeyE: number, -- element count for scaling down the size estimate
}
type Held = { Line: Line?, Ver: number, Ctr: number }
type ValueRecord = Shapes.ValueRecord
type Entry = { Value: any, Enc: ValueRecord?, Line: Line?, Until: number? }
type GroupEntry = { Value: any, Enc: ValueRecord?, Line: Line?, Stamp: number }
type ValueInternal = Shapes.ValueState & {
	_Index: number,
	_Known: { [PlayerRef]: boolean }, -- players installed by MarkPlayer
	_Order: number, -- id of the last Collect list containing this value
	_AllMarked: boolean, -- pending for all who see the shared value
	_Delta: any?,
	_Main: Line?, -- shared line when Delta is enabled
	_Held: { [PlayerRef]: Held },
	_DeltaRx: any?,
	_Timed: boolean?, -- whether the payload contains a t.Timestamp
}
type ValuesState = {
	Members: { MemberState },
	ByName: { [string]: MemberState },
	Pending: { [PlayerRef]: { [MemberState]: boolean } },
	PendingN: number,
	Order: { MemberState }, -- immutable result of the last Collect
	OrderId: number,
	Scratch: Stream?,
	GenericLeft: number,
	GroupConns: { [any]: Shapes.Disconnect },
	GroupVals: { [any]: { [MemberState]: boolean } }, -- members with overrides by group
	Stamp: number,
	Next: number,
}

local Values = {}
local NO_KEYS: { any } = table.freeze({}) :: any
local DeltaM: any = nil
local function delta(): any
	if DeltaM == nil then
		DeltaM = (require :: any)(script.Parent.Parent.Codec.Delta)
	end
	return DeltaM
end
-- An encoder that yields can have its coroutine closed. Weak keys let its depth counter
-- disappear with it.
local encodeDepth: { [thread]: number } = setmetatable({}, { __mode = "k" }) :: any

-- A converter can close its coroutine before the encode finishes. Count only live
-- encodes.
local function underWay(): number
	local n = 0
	for thread, depth in encodeDepth do
		if coroutine.status(thread) ~= "dead" then
			n += depth
		end
	end
	return n
end

-- Patch can edit a map in place only if one value or override owns it. False marks a
-- shared map, as when a game passes Get() to SetFor.
local holders: { [any]: any } = setmetatable({}, { __mode = "kv" }) :: any

@native
local function valueOf(ms: MemberState): ValueInternal
	return ms.Value :: any
end

@native
local function stateOf(rt: Runtime): ValuesState
	return rt.Values
end

@native
local function hold(vs: ValueInternal, by: any, value: any): any
	if vs._Delta.Keyed then
		local holder = holders[value]
		if holder ~= by then
			holders[value] = if holder == nil then by else false
		end
	end
	return value
end

local function takeStream(state: ValuesState): Stream
	local s = state.Scratch
	if s == nil then
		local fresh = (require(script.Parent.Parent.Codec.Writer) :: any).NewStream()
		state.GenericLeft = fresh.GenericLeft
		return fresh
	end
	state.Scratch = nil
	s.N = 0
	s.RefN = 0
	s.Heap = 0
	s.GenericLeft = state.GenericLeft
	return s
end

local function recycle(state: ValuesState, s: Stream)
	if state.Scratch == nil then
		if s.RefN > 0 then
			-- An idle stream must not retain Instances that have left the game.
			table.clear(s.Refs)
		end
		state.Scratch = s
	end
end

-- Copy the encoded value and return the stream to the pool. Reuse the record's buffer
-- while the value fits and fills at least a quarter of it.
@native
local function store(state: ValuesState, old: ValueRecord?, s: Stream): ValueRecord
	local n, refN = s.N, s.RefN
	local record: ValueRecord = old or { Buf = buffer.create(n), N = n }
	local cap = buffer.len(record.Buf)
	if n > cap or 4 * n + 64 < cap then
		record.Buf = buffer.create(n + n // 4)
	end
	buffer.copy(record.Buf, 0, s.Buf, 0, n)
	record.N = n
	if refN > 0 then
		record.Refs, s.Refs = s.Refs, record.Refs or {}
		record.RefN = refN
	elseif record.Refs ~= nil then
		record.Refs, record.RefN = nil, nil
	end
	local gen = state.GenericLeft - s.GenericLeft
	if gen ~= (record.Gen or 0) then
		record.Gen = gen
	end
	recycle(state, s)
	return record
end

-- Strings over 1 KB need a separate allocation. Compare bytes in short chunks and check
-- the Instances too.
@native
local function sameRecord(a: ValueRecord?, b: Stream): boolean
	if a == nil or a.N ~= b.N or (a.RefN or 0) ~= b.RefN then
		return false
	end
	-- Compare short records as bits so changing numbers need no interned strings.
	local n, x, y = b.N, a.Buf, b.Buf
	if n >= 4 and n <= 8 then
		if buffer.readu32(x, 0) ~= buffer.readu32(y, 0) or buffer.readu32(x, n - 4) ~= buffer.readu32(y, n - 4) then
			return false
		end
	elseif n == 2 or n == 3 then
		if buffer.readu16(x, 0) ~= buffer.readu16(y, 0) or buffer.readu16(x, n - 2) ~= buffer.readu16(y, n - 2) then
			return false
		end
	elseif n == 1 then
		if buffer.readu8(x, 0) ~= buffer.readu8(y, 0) then
			return false
		end
	else
		for i = 0, n - 1, 512 do
			local bytes = math.min(512, n - i)
			if buffer.readstring(x, i, bytes) ~= buffer.readstring(y, i, bytes) then
				return false
			end
		end
	end
	for r = 1, b.RefN do
		if (a.Refs :: { any })[r] ~= b.Refs[r] then
			return false
		end
	end
	return true
end

-- A t.Timestamp wraps every 2^24 milliseconds. Identical bytes can represent a later
-- time.
local function isTimed(ms: MemberState): boolean
	local vs = valueOf(ms)
	local timed = vs._Timed
	if timed == nil then
		timed = false
		Node.Walk(ms.Record.Schema :: any, function(node)
			timed = timed or node.Kind == "Timestamp"
		end)
		vs._Timed = timed
	end
	return timed :: boolean
end

local refuse: (rt: Runtime, ms: MemberState, verb: string, value: any, thrown: any, player: any) -> (any?, string?)
local mainLine: (rt: Runtime, ms: MemberState, held: boolean?) -> Line

-- Delta values encode to an image and other values to a stream. On failure, Error mode
-- returns a diagnostic and Drop mode returns nil.
local function encode(
	rt: Runtime,
	ms: MemberState,
	verb: string,
	value: any,
	line: Line?,
	own: boolean?,
	removed: ({ any } | false)?, -- false for a patch that needs the whole map
	player: any -- owner for SetFor or PatchFor
): (any?, string?)
	if (ms :: any)._Gone then
		return nil, (require(script.Parent.Parent.Sched.Fanout) :: any).Gone(ms, verb)
	end
	local codec = ms.Record.Payload.S2C :: Shapes.CompiledCodec
	local state = stateOf(rt)
	local thread = coroutine.running()
	local depth = encodeDepth[thread] or 0
	if depth >= Const.Wire.SendDepth then
		local why = `Signet: {ms.FullName}.{verb}: value Sets nested more than {Const.Wire.SendDepth} deep`
		if (ms.Record.Options.OnInvalid or (if rt.Studio then "Error" else "Drop")) == "Error" then
			return nil, why
		end
		Stats.Drop(rt, ms, Const.Drop.Invalid, player)
		Log.Throttled(rt, `SEND_INVALID:{ms.FullName}`, "SEND_INVALID", "Warn", why, ms.FullName)
		return nil, nil
	end
	local plan = valueOf(ms)._Delta
	if plan ~= nil and line == nil and rt.Realm == "Server" then
		mainLine(rt, ms)
	end
	if plan ~= nil and rt.Studio and codec.Misnamed ~= nil and codec.Misnamed(value) then
		return refuse(rt, ms, verb, value, nil, player)
	end
	local s = takeStream(state)
	encodeDepth[thread] = depth + 1
	if plan ~= nil then
		-- Only a Set replacing the latest image can take ownership of its snapshot.
		local hint = line or valueOf(ms)._Main
		local prev = if hint ~= nil then hint.Img else nil
		local deltas = delta()
		deltas.InFlight = if deltas.InFlight == 0 then 1 else underWay()
		local ceiling = nil
		if plan.Generic then
			ceiling = (require(script.Parent.Parent.Sched.Stream) :: any).FrameCeiling(rt)
		end
		local ok, img = pcall(deltas.Image, plan, value, s, prev, own or line ~= nil, removed, ceiling)
		deltas.InFlight -= 1
		encodeDepth[thread] = if depth == 0 then nil else depth
		recycle(state, s)
		if ok and img ~= nil then
			return img, nil
		end
		return refuse(rt, ms, verb, value, if ok then nil else img, player)
	end
	local ok, b, c, status = pcall(codec.Encode, s, s.Buf, 0, value)
	encodeDepth[thread] = if depth == 0 then nil else depth
	if ok and status == nil then
		s.Buf, s.N = b, c
		return s, nil
	end
	recycle(state, s)
	return refuse(rt, ms, verb, value, if not ok then b else nil, player)
end

function refuse(rt: Runtime, ms: MemberState, verb: string, value: any, thrown: any, player: any): (any?, string?)
	local codec = ms.Record.Payload.S2C :: Shapes.CompiledCodec
	local policy = ms.Record.Options.OnInvalid or (if rt.Studio then "Error" else "Drop")
	-- A patch can name only valid entries yet exceed a limit on the whole map. Keep
	-- Codec/Delta's count error because explaining the patch alone misses it.
	local counted = type(thrown) == "string"
		and (
			string.find(thrown, "the patched map would hold", 1, true) == 1
			or string.find(thrown, "its t.Custom content", 1, true) == 1
		)
	if policy == "Error" then
		local explained, reason = false, nil
		if not counted then
			explained, reason = pcall(codec.Explain, value)
		end
		if not explained or reason == nil then
			reason = if type(thrown) == "string" then thrown else "the value could not be encoded"
		end
		return nil, `Signet: {ms.FullName}.{verb}: {reason}`
	end
	Stats.Drop(rt, ms, Const.Drop.Invalid, player)
	local explained, why = false, nil
	if not counted then
		explained, why = pcall(codec.ExplainNoValue, value)
	end
	if not explained or why == nil then
		why = if counted then thrown else "the value could not be encoded"
	end
	Log.Throttled(
		rt,
		`SEND_INVALID:{ms.FullName}`,
		"SEND_INVALID",
		"Warn",
		`Signet: {ms.FullName}.{verb}: {why}`,
		ms.FullName
	)
	return nil, nil
end

-- Delta records vary by recipient, so charge bytes when the record is written.
local function sent(rt: Runtime, ms: MemberState, player: PlayerRef?, bytes: number, value: any)
	local stats = ms.Stats
	stats.Sent += 1
	stats.BytesOut += bytes
	local debugState = rt.Debug
	local tap = if debugState ~= nil then debugState.Tap else nil
	if tap ~= nil then
		tap("Out", player, ms, "R", bytes, value)
	end
end

local function newLine(img: any): Line
	return { Ver = 0, Img = img, Imgs = {}, Holders = {}, Deltas = {}, Key = nil, KeyN = -1, KeyE = 0 }
end

-- Build the default image on demand. A ToWire converter must not suspend the flush.
function mainLine(rt: Runtime, ms: MemberState, held: boolean?): Line
	local vs = valueOf(ms)
	local main = vs._Main
	if main ~= nil then
		return main
	end
	local state = stateOf(rt)
	local s = takeStream(state)
	local ok, img = Signal.Sealed3(delta().Image, vs._Delta, if held then vs.Everyone else ms.Record.Default, s)
	recycle(state, s)
	if not ok or img == nil then
		-- Net.Define already validated the default. Failure here means a codec defect
		-- and must raise.
		error(
			`Signet: {ms.FullName}: the default value failed to encode ({if ok
				then "image"
				else Signal.Text(Signal.Refusal(img, "a converter must return without yielding"))})`,
			0
		)
	end
	local line = newLine(img)
	vs._Main = line
	return line
end

@native
local function bump(line: Line, img: any)
	local old = line.Ver
	if line.Holders[old] ~= nil then
		line.Imgs[old] = line.Img
	elseif DeltaM.InFlight == 0 then
		DeltaM.Recycle(line.Img)
	end
	line.Ver = old + 1
	line.Img = img
	line.Key = nil
	table.clear(line.Deltas)
end

-- Without a held base the next record must be a keyframe.
@native
local function release(held: Held)
	local line = held.Line
	if line == nil then
		return
	end
	held.Line = nil
	local ver = held.Ver
	local n = (line.Holders[ver] or 1) - 1
	if n <= 0 then
		line.Holders[ver] = nil
		if DeltaM.InFlight == 0 and line.Imgs[ver] ~= nil then
			DeltaM.Recycle(line.Imgs[ver])
		end
		line.Imgs[ver] = nil
	else
		line.Holders[ver] = n
	end
end

-- Count pending deliveries. The caller arranges for the next flush to visit the
-- players.
@native
local function addPending(rt: Runtime, state: ValuesState, n: number)
	local before = state.PendingN
	state.PendingN = before + n
	if before == 0 and n > 0 then
		-- A Heartbeat can go idle only when no deliveries remain.
		Wake.Stir(rt)
		Wake.Rise(rt)
	end
end

@native
local function markSession(rt: Runtime, player: PlayerRef)
	local session: any = rt.Sessions[player]
	if session ~= nil and not session._Marked then
		session._Marked = true
		table.insert(rt.Sched.Active, session)
	end
end

@native
local function markDirty(rt: Runtime, ms: MemberState, player: PlayerRef)
	if not valueOf(ms)._Known[player] then
		return
	end
	local state = stateOf(rt)
	local set = state.Pending[player]
	if set == nil then
		set = {}
		state.Pending[player] = set
	elseif set[ms] then
		return
	end
	set[ms] = true
	local S = rt.Sched
	local A = if S ~= nil then S.Air else nil
	if A ~= nil and A[SERVING] and A[SERVING] == rt.Sessions[player] then
		state.PendingN += 1
		A[ANSWER] = true -- picked up by Sched/FlushServer.Answer
		return
	end
	addPending(rt, state, 1)
	markSession(rt, player)
end

@native
local function clearDirty(rt: Runtime, ms: MemberState, player: PlayerRef)
	local state = stateOf(rt)
	local set = state.Pending[player]
	if set ~= nil and set[ms] then
		set[ms] = nil -- reuse the empty set next frame
		valueOf(ms)._AllMarked = false
		state.PendingN -= 1
	end
end

@native
local function findGroup(rt: Runtime, vs: ValueInternal, player: PlayerRef): GroupEntry?
	local set = Groups.SetOf(rt, player)
	if set == nil then
		return nil
	end
	local best: GroupEntry? = nil
	for group in set do
		local entry: GroupEntry? = vs.PerGroup[group]
		if entry ~= nil and not group._Destroyed and (best == nil or entry.Stamp > (best :: GroupEntry).Stamp) then
			best = entry
		end
	end
	return best
end

@native
local function groupEntry(rt: Runtime, vs: ValueInternal, player: PlayerRef): GroupEntry?
	for _ in vs.PerGroup do
		return findGroup(rt, vs, player)
	end
	return nil
end

@native
local function effective(rt: Runtime, vs: ValueInternal, player: PlayerRef): (any, ValueRecord?)
	local own: Entry? = vs.PerPlayer[player]
	if own ~= nil then
		return own.Value, own.Enc
	end
	local group = groupEntry(rt, vs, player)
	if group ~= nil then
		return group.Value, group.Enc
	end
	return vs.Everyone, vs.EveryoneEnc
end

@native
local function effectiveLine(rt: Runtime, ms: MemberState, vs: ValueInternal, player: PlayerRef): Line
	local own: Entry? = vs.PerPlayer[player]
	if own ~= nil then
		return own.Line :: Line
	end
	local group = groupEntry(rt, vs, player)
	if group ~= nil then
		return group.Line :: Line
	end
	return vs._Main or mainLine(rt, ms)
end

-- Destroying an empty group supplies no player.
local function onGroupChanged(rt: Runtime, group: any, player: PlayerRef?)
	local state = stateOf(rt)
	local list = state.GroupVals[group]
	local gone = group._Destroyed and next(group._Members) == nil
	for ms in list or NO_KEYS :: any do
		local vs = valueOf(ms)
		local entry: GroupEntry? = vs.PerGroup[group]
		if entry == nil then
			continue
		end
		if player ~= nil and vs.PerPlayer[player] == nil then
			markDirty(rt, ms, player)
		end
		if gone then
			vs.PerGroup[group] = nil
		end
	end
	if gone then
		state.GroupVals[group] = nil
		local disconnect = state.GroupConns[group]
		if disconnect ~= nil then
			state.GroupConns[group] = nil
			disconnect()
		end
	end
end

@native
local function newOrder(state: ValuesState, list: { MemberState })
	local id = state.OrderId + 1
	state.Order, state.OrderId = list, id
	for _, ms in list do
		valueOf(ms)._Order = id
	end
end

local function dropGroupVal(state: ValuesState, ms: MemberState, group: any)
	local list = state.GroupVals[group]
	if list ~= nil then
		list[ms] = nil
	end
end

local function dropGroupVals(state: ValuesState, ms: MemberState)
	for _, list in state.GroupVals do
		list[ms] = nil
	end
end

local function watchGroup(rt: Runtime, group: any)
	local state = stateOf(rt)
	if state.GroupConns[group] == nil then
		state.GroupConns[group] = Groups.OnChanged(group, function(player: PlayerRef?)
			onGroupChanged(rt, group, player)
		end)
	end
end

local function checkGroup(rt: Runtime, ms: MemberState, verb: string, group: any): string?
	if not Groups.IsGroup(group) or group._Runtime ~= rt then
		return `Signet: {ms.FullName}.{verb}: expected a Net.Group of this runtime, got {typeof(group)}`
	elseif group._Destroyed then
		return `Signet: group '{group.Name}' was destroyed`
	end
	return nil
end

-- Registration and reloads ----------------------------------------------------
function Values.Init(rt: Runtime): ()
	local state: ValuesState = {
		Members = {},
		ByName = {},
		Pending = {},
		PendingN = 0,
		Order = {},
		OrderId = 0,
		Scratch = nil,
		GenericLeft = 0,
		GroupConns = {},
		GroupVals = {},
		Stamp = 0,
		Next = 0,
	}
	rt.Values = state
end

--- Removes a Value when a reload deletes the member or changes its kind. Runtime.rebind
--- then registers no replacement Value.
function Values.DropMember(rt: Runtime, ms: MemberState): ()
	local state = stateOf(rt)
	local index = table.find(state.Members, ms)
	if index == nil then
		return
	end
	local vs = valueOf(ms)
	for player in vs._Known do
		clearDirty(rt, ms, player)
	end
	table.clear(vs._Known)
	for _, held in vs._Held do
		release(held)
	end
	table.clear(vs._Held)
	table.clear(vs.PerPlayer)
	table.clear(vs.PerGroup)
	dropGroupVals(state, ms)
	table.remove(state.Members, index)
	newOrder(state, {}) -- previous list may still name this member
	state.ByName[ms.FullName] = nil
	if #state.Members == 0 then
		-- No remaining Value needs notification when a group is destroyed.
		for _, disconnect in state.GroupConns do
			disconnect()
		end
		table.clear(state.GroupConns)
		table.clear(state.GroupVals)
	end
end

function Values.Register(rt: Runtime, ms: MemberState): ()
	local state = stateOf(rt)
	-- A reload can register a new MemberState under the same name. Replace the old
	-- entry.
	local existing = state.ByName[ms.FullName]
	if existing ~= nil then
		for player in valueOf(existing)._Known do
			clearDirty(rt, existing, player)
		end
		dropGroupVals(state, existing)
		table.remove(state.Members, table.find(state.Members, existing))
		newOrder(state, {})
	end
	state.ByName[ms.FullName] = ms
	state.Next += 1
	local default = ms.Record.Default
	local vs: ValueInternal = {
		Everyone = default,
		EveryoneEnc = nil,
		PerPlayer = {},
		PerGroup = {},
		Current = default,
		Observers = {},
		_Index = state.Next,
		_Known = {},
		_Order = -1,
		_AllMarked = false,
		_Delta = ms.Record.Delta,
		_Main = nil,
		_Held = {},
		_DeltaRx = nil,
	}
	ms.Value = vs
	table.insert(state.Members, ms)
	-- After startup, build the default image on the defining thread so converter errors
	-- reach the caller.
	if vs._Delta ~= nil and rt.Realm == "Server" and rt.State == "Started" then
		mainLine(rt, ms)
	elseif vs._Delta == nil and rt.Realm == "Server" then
		local codec = ms.Record.Payload.S2C :: Shapes.CompiledCodec
		local s = takeStream(state)
		local ok, b, c, status = pcall(codec.Encode, s, s.Buf, 0, default)
		if not ok or status ~= nil then
			error(
				`Signet: {ms.FullName}: the default value failed to encode ({if ok
					then `status {status}`
					else Signal.Text(b)})`,
				0
			)
		end
		s.Buf, s.N = b, c
		vs.EveryoneEnc = store(state, nil, s)
	end
end

local function reencode(rt: Runtime, ms: MemberState, value: any, fallback: string): any?
	local enc, err = encode(rt, ms, "Set", value)
	if enc == nil and err ~= nil then
		Log.Throttled(
			rt,
			`SEND_INVALID:{ms.FullName}`,
			"SEND_INVALID",
			"Warn",
			`{err} (a value stored before a hot reload; {fallback})`,
			ms.FullName
		)
	end
	return enc
end

--- Keeps stored bytes if the member hash survives a reload. A new layout needs fresh
--- encodings and a keyframe to restart each delta line.
function Values.Rebind(rt: Runtime, ms: MemberState, old: Shapes.MemberRecord): ()
	local vs = valueOf(ms)
	local record = ms.Record
	vs._Delta = record.Delta
	vs._Timed = nil
	if old.Hash0 == record.Hash0 and old.Hash1 == record.Hash1 then
		-- Even with the same layout the default can change. Build the image from the
		-- value the server actually holds.
		if rt.Realm == "Server" and vs._Delta ~= nil and vs._Main == nil then
			mainLine(rt, ms, true)
		end
		return
	end
	vs._DeltaRx = nil
	if rt.Realm ~= "Server" then
		return
	end
	local state = stateOf(rt)
	local isDelta = record.Delta ~= nil
	for _, held in vs._Held do
		release(held)
	end
	table.clear(vs._Held)
	-- An image in the previous layout cannot guide encoding.
	vs._Main = nil
	local enc = reencode(rt, ms, vs.Everyone, "it is reset to the default")
	if enc == nil then
		vs.Everyone = record.Default
		enc = encode(rt, ms, "Set", record.Default)
		if enc == nil then
			error(`Signet: {ms.FullName}: the default value failed to encode`, 0)
		end
	end
	vs.EveryoneEnc = if isDelta then nil else store(state, vs.EveryoneEnc, enc)
	vs._Main = if isDelta then newLine(enc) else nil
	local entries: { [any]: Entry } = vs.PerPlayer :: any
	for _, overrides in { entries, vs.PerGroup :: any } do
		for key, entry: Entry in overrides do
			local own = reencode(rt, ms, entry.Value, "the override is dropped")
			if own == nil then
				overrides[key] = nil
				if overrides == vs.PerGroup then
					dropGroupVal(state, ms, key)
				end
			else
				entry.Enc = if isDelta then nil else store(state, entry.Enc, own)
				entry.Line = if isDelta then newLine(own) else nil
			end
		end
	end
	for player in vs._Known do
		markDirty(rt, ms, player)
	end
end

@native
local function setEveryone(rt: Runtime, ms: MemberState, value: any, enc: any)
	local vs = valueOf(ms)
	local bytes = 0
	if vs._Delta ~= nil then
		bump(vs._Main :: Line, enc)
		hold(vs, vs, value)
	else
		bytes = enc.N
		vs.EveryoneEnc = store(stateOf(rt), vs.EveryoneEnc, enc)
	end
	vs.Everyone = value
	if not vs._AllMarked then
		vs._AllMarked = true
		local n = 0
		local perPlayer, grouped = vs.PerPlayer, next(vs.PerGroup) ~= nil
		local state = stateOf(rt)
		local pending = state.Pending
		for player in vs._Known do
			if perPlayer[player] == nil and (not grouped or findGroup(rt, vs, player) == nil) then
				local set = pending[player]
				if set == nil then
					set = {}
					pending[player] = set
				end
				if not set[ms] then
					set[ms] = true
					n += 1
				end
			end
		end
		addPending(rt, state, n)
		local S = rt.Sched
		if S ~= nil and n * 2 > S.ActivePlayers then
			-- One full pass costs less than marking most players individually.
			Wake.MarkDirty(rt)
		elseif n > 0 then
			for player in vs._Known do
				if (pending[player] or NO_KEYS :: any)[ms] then
					markSession(rt, player)
				end
			end
		end
	end
	sent(rt, ms, nil, bytes, value)
end

function Values.Set(rt: Runtime, ms: MemberState, value: any): string?
	local enc, err = encode(rt, ms, "Set", value, nil, true)
	if enc == nil then
		return err
	end
	local vs = valueOf(ms)
	if vs._Delta == nil and sameRecord(vs.EveryoneEnc, enc) and not isTimed(ms) then
		recycle(stateOf(rt), enc)
		vs.Everyone = value
		return nil
	end
	setEveryone(rt, ms, value, enc)
	return nil
end

-- Map patches -----------------------------------------------------------------
local function readPatch(changes: any, removed: any, entries: { [any]: any }, gone: { any })
	for k, v in changes do
		entries[k] = v
	end
	for _, k in removed do
		table.insert(gone, k)
	end
end

-- An iterator can change its answer and the changes can share the stored map. Take one
-- snapshot of the arguments.
@native
local function patchArgs(
	rt: Runtime,
	ms: MemberState,
	verb: string,
	changes: any,
	removed: any,
	player: any?
): (any, any)
	local plan = valueOf(ms)._Delta
	if plan == nil or not plan.Keyed then
		return nil,
			`Signet: {ms.FullName}.{verb}: needs a Delta = true value whose schema is a t.Map (Set takes any other)`
	elseif type(changes) ~= "table" or (removed ~= nil and type(removed) ~= "table") then
		return nil, `Signet: {ms.FullName}.{verb}: expected a table of entries and an optional list of keys to remove`
	elseif removed == nil and getmetatable(changes) == nil then
		return table.clone(changes), NO_KEYS
	end
	local entries, gone = {}, {}
	local read, thrown = pcall(readPatch, changes, removed or NO_KEYS, entries, gone)
	if not read then
		return nil, select(2, refuse(rt, ms, verb, changes, thrown, player))
	end
	return entries, gone
end

-- Wait for encoding to succeed before committing edits. Copy frozen defaults and start
-- a first override from its effective value.
@native
local function patchOnto(
	rt: Runtime,
	ms: MemberState,
	verb: string,
	entries: { [any]: any },
	gone: { any },
	base: any,
	line: Line?,
	by: any, -- owner of the base map
	player: any?
): (any?, any?, string?)
	local before = if line ~= nil then line.Img else nil
	local enc: any, err = false, nil
	if line ~= nil then
		enc, err = encode(rt, ms, verb, entries, line, true, gone, player)
		if enc == nil then
			return nil, nil, err
		elseif enc ~= false and line.Img ~= before then
			-- Game code changed the value during encoding. Rebuild the patch against
			-- the current base.
			enc = false
		end
	end
	local held = base
	if enc == false or holders[held] ~= by or table.isfrozen(held) then
		held = table.clone(held)
	end
	for _, k in gone do
		rawset(held, k, nil)
	end
	for k, v in entries do
		rawset(held, k, v)
	end
	if enc == false then
		-- A dense image has no patch base. Encoding the whole map creates one for the
		-- next patch.
		enc, err = encode(rt, ms, verb, held, line, line ~= nil, false, player)
		if enc == nil then
			return nil, nil, err
		end
	elseif enc == before then
		return held, false
	end
	return held, enc
end

@native
function Values.Patch(rt: Runtime, ms: MemberState, changes: any, removed: any): string?
	local entries, gone = patchArgs(rt, ms, "Patch", changes, removed)
	if entries == nil then
		return gone
	elseif next(entries) == nil and gone[1] == nil then
		return nil -- empty patch
	end
	local vs = valueOf(ms)
	local held, enc, err = patchOnto(rt, ms, "Patch", entries, gone, vs.Everyone, mainLine(rt, ms), vs)
	if held == nil then
		return err
	elseif enc == false then
		vs.Everyone = hold(vs, vs, held) -- unchanged encoding
	else
		setEveryone(rt, ms, held, enc)
	end
	return nil
end

-- A later write can extend the time a value stays readable. Each timer drops only
-- entries whose deadlines it covers.
local function forget(rt: Runtime, player: PlayerRef, untilThen: number)
	for _, ms in stateOf(rt).Members do
		local perPlayer = valueOf(ms).PerPlayer
		local own: Entry? = perPlayer[player]
		if own ~= nil and own.Until ~= nil and own.Until <= untilThen then
			perPlayer[player] = nil
		end
	end
end

local function storePlayer(rt: Runtime, ms: MemberState, player: PlayerRef, value: any, enc: any)
	local vs = valueOf(ms)
	local isDelta = vs._Delta ~= nil
	local own: Entry? = vs.PerPlayer[player]
	local bytes = if isDelta then 0 else enc.N
	if Groups.Departed(rt, player) then
		if own ~= nil then
			own.Value = value
		else
			local seconds = Defaults.Caps.LeaveReadSeconds
			local untilThen = rt.Clock.Now() + seconds
			own = { Value = value, Enc = nil, Line = nil, Until = untilThen }
			vs.PerPlayer[player] = own :: Entry
			rt.Scheduler.Delay(seconds, forget, rt, player, untilThen)
		end
		if isDelta then
			hold(vs, own, value)
		else
			recycle(stateOf(rt), enc)
		end
		return
	end
	if isDelta then
		if own ~= nil then
			own.Value = value
			bump(own.Line :: Line, enc)
		else
			own = { Value = value, Line = newLine(enc) }
			vs.PerPlayer[player] = own :: Entry
		end
		hold(vs, own, value)
	elseif own ~= nil then
		own.Value = value
		own.Enc = store(stateOf(rt), own.Enc, enc)
	else
		vs.PerPlayer[player] = { Value = value, Enc = store(stateOf(rt), nil, enc) }
	end
	markDirty(rt, ms, player)
	sent(rt, ms, player, bytes, value)
end

function Values.SetFor(rt: Runtime, ms: MemberState, player: Shapes.PlayerRef, value: any): string?
	local vs = valueOf(ms)
	local mine: Entry? = vs.PerPlayer[player]
	local enc, err = encode(rt, ms, "SetFor", value, if mine ~= nil then mine.Line else nil, nil, nil, player)
	if enc == nil then
		return err
	end
	mine = vs.PerPlayer[player] -- converter may have cleared the override
	if mine ~= nil and mine.Line == nil and sameRecord(mine.Enc, enc) and not isTimed(ms) then
		recycle(stateOf(rt), enc)
		mine.Value = value
		return nil
	end
	storePlayer(rt, ms, player, value, enc)
	return nil
end

--- Starts a player's first patch from the effective group value or the value for
--- everyone.
function Values.PatchFor(rt: Runtime, ms: MemberState, player: Shapes.PlayerRef, changes: any, removed: any): string?
	local entries, gone = patchArgs(rt, ms, "PatchFor", changes, removed, player)
	if entries == nil then
		return gone
	elseif next(entries) == nil and gone[1] == nil then
		return nil
	end
	local vs = valueOf(ms)
	local mine: Entry? = vs.PerPlayer[player]
	local base = if mine ~= nil then mine.Value else effective(rt, vs, player)
	local line = if mine ~= nil then mine.Line else nil
	local held, enc, err = patchOnto(rt, ms, "PatchFor", entries, gone, base, line, mine, player)
	if held == nil then
		return err
	elseif enc ~= false then
		storePlayer(rt, ms, player, held, enc)
	elseif mine ~= nil then
		mine.Value = hold(vs, mine, held) -- unchanged encoding
	end
	return nil
end

local function storeGroup(rt: Runtime, ms: MemberState, group: any, value: any, enc: any)
	local state = stateOf(rt)
	local vs = valueOf(ms)
	if group._Destroyed then
		if vs._Delta == nil then
			recycle(state, enc)
		end
		return
	end
	state.Stamp += 1
	local entry: GroupEntry? = vs.PerGroup[group]
	local isDelta = vs._Delta ~= nil
	local bytes = if isDelta then 0 else enc.N
	if entry ~= nil then
		entry.Value = value
		entry.Stamp = state.Stamp
		if isDelta then
			bump(entry.Line :: Line, enc)
		else
			entry.Enc = store(state, entry.Enc, enc)
		end
	else
		entry = {
			Value = value,
			Enc = if isDelta then nil else store(state, nil, enc),
			Line = if isDelta then newLine(enc) else nil,
			Stamp = state.Stamp,
		}
		vs.PerGroup[group] = entry :: GroupEntry
		local list = state.GroupVals[group]
		if list == nil then
			list = {}
			state.GroupVals[group] = list
		end
		list[ms] = true
	end
	if isDelta then
		hold(vs, entry, value)
	end
	watchGroup(rt, group)
	for _, player in Groups.Members(group) do
		if vs.PerPlayer[player] == nil then
			markDirty(rt, ms, player)
		end
	end
	sent(rt, ms, nil, bytes, value)
end

-- Writing the same value still makes this group the last one written. Only players who
-- saw another group's value can see a change.
local function writtenLast(rt: Runtime, ms: MemberState, group: any, entry: GroupEntry)
	local vs = valueOf(ms)
	local state = stateOf(rt)
	local moved: { PlayerRef } = {}
	for _, player in Groups.Members(group) do
		if vs.PerPlayer[player] == nil and findGroup(rt, vs, player) ~= entry then
			table.insert(moved, player)
		end
	end
	state.Stamp += 1
	entry.Stamp = state.Stamp
	for _, player in moved do
		markDirty(rt, ms, player)
	end
end

function Values.SetForGroup(rt: Runtime, ms: MemberState, group: any, value: any): string?
	local invalid = checkGroup(rt, ms, "SetForGroup", group)
	if invalid ~= nil then
		return invalid
	end
	local current: GroupEntry? = valueOf(ms).PerGroup[group]
	local enc, err = encode(rt, ms, "SetForGroup", value, if current ~= nil then current.Line else nil)
	if enc == nil then
		return err
	end
	current = valueOf(ms).PerGroup[group] -- converter may have cleared the override
	if current ~= nil and current.Line == nil and sameRecord(current.Enc, enc) and not isTimed(ms) then
		recycle(stateOf(rt), enc)
		current.Value = value
		writtenLast(rt, ms, group, current)
		return nil
	end
	storeGroup(rt, ms, group, value, enc)
	return nil
end

--- Starts a group's first patch from the value for everyone.
function Values.PatchForGroup(rt: Runtime, ms: MemberState, group: any, changes: any, removed: any): string?
	local invalid = checkGroup(rt, ms, "PatchForGroup", group)
	if invalid ~= nil then
		return invalid
	end
	local entries, gone = patchArgs(rt, ms, "PatchForGroup", changes, removed)
	if entries == nil then
		return gone
	elseif next(entries) == nil and gone[1] == nil then
		return nil
	end
	local vs = valueOf(ms)
	local current: GroupEntry? = vs.PerGroup[group]
	local base = if current ~= nil then current.Value else vs.Everyone
	local line = if current ~= nil then current.Line else nil
	local held, enc, err = patchOnto(rt, ms, "PatchForGroup", entries, gone, base, line, current)
	if held == nil then
		return err
	elseif enc ~= false then
		storeGroup(rt, ms, group, held, enc)
	elseif current ~= nil then
		current.Value = hold(vs, current, held) -- unchanged encoding
	end
	return nil
end

function Values.ClearFor(rt: Runtime, ms: MemberState, player: Shapes.PlayerRef): ()
	local vs = valueOf(ms)
	local own: Entry? = vs.PerPlayer[player]
	if own == nil then
		return
	end
	vs.PerPlayer[player] = nil
	markDirty(rt, ms, player)
end

function Values.ClearForGroup(rt: Runtime, ms: MemberState, group: any): ()
	local vs = valueOf(ms)
	local entry: GroupEntry? = vs.PerGroup[group]
	if entry == nil then
		return
	end
	vs.PerGroup[group] = nil
	local state = stateOf(rt)
	dropGroupVal(state, ms, group)
	for _, player in Groups.Members(group) do
		if vs.PerPlayer[player] == nil then
			markDirty(rt, ms, player)
		end
	end
end

-- Reading and observing values ------------------------------------------------
function Values.Get(rt: Runtime, ms: MemberState): any
	local vs = valueOf(ms)
	return if rt.Realm == "Server" then vs.Everyone else vs.Current
end

function Values.GetFor(rt: Runtime, ms: MemberState, player: Shapes.PlayerRef): any
	local value = effective(rt, valueOf(ms), player)
	return value
end

local function observerFailed(rt: Runtime, ms: MemberState, err: string)
	Log.Throttled(
		rt,
		`LISTENER_ERROR:{ms.FullName}`,
		"LISTENER_ERROR",
		"Error",
		`Signet: {ms.FullName}.Observe callback failed: {err}`,
		ms.FullName
	)
end

-- selene: allow(unused_variable) -- the runtime-first signature is the module contract
function Values.Observe(
	rt: Runtime,
	ms: MemberState,
	callback: (value: any, previous: any, changed: { any }?) -> ()
): Types.Connection
	local vs = valueOf(ms)
	local listener: Shapes.Listener = { Callback = callback :: any, Once = false, Connected = true }
	table.insert(vs.Observers, listener)
	local connection = Signal.Connection.New(function()
		listener.Connected = false
		local index = table.find(vs.Observers, listener)
		if index ~= nil then
			table.remove(vs.Observers, index)
		end
	end)
	if rt.Studio then
		(require :: any)(script.Parent.Parent.Debug.PileUp).Check(rt, ms, vs.Observers, callback)
	end
	Signal.Run(listener.Callback, observerFailed, rt, ms, vs.Current)
	return connection
end

function Values.Apply(rt: Runtime, ms: MemberState, value: any, from: any?, keys: { any }?): ()
	local vs = valueOf(ms)
	local previous = vs.Current
	vs.Current = value
	if type(value) ~= "table" and value == previous then
		return
	end
	-- A keyed delta lists inserted, changed and removed keys. Observers can use that
	-- list only if their previous map was the delta's base.
	local changed = if from == previous then keys else nil
	local observers = vs.Observers
	if #observers == 0 then
		return
	end
	for _, listener in table.clone(observers) do
		if listener.Connected then
			Signal.Run(listener.Callback, observerFailed, rt, ms, value, previous, changed)
		end
	end
end

function Values.Prime(rt: Runtime, ms: MemberState): ()
	if rt.Realm == "Server" and ms.Value ~= nil and valueOf(ms)._Delta ~= nil then
		mainLine(rt, ms)
	end
end

-- Pending deliveries ----------------------------------------------------------
@native
function Values.AnyDirty(rt: Runtime): boolean
	return stateOf(rt).PendingN > 0
end

--- Returns whether the player has a value waiting.
@native
function Values.DirtyFor(rt: Runtime, player: Shapes.PlayerRef): boolean
	local state = stateOf(rt)
	if state.PendingN == 0 then
		return false
	end
	local set = state.Pending[player]
	if set ~= nil then
		for _ in set do
			return true
		end
	end
	return false
end

@native
function Values.Collect(rt: Runtime, player: Shapes.PlayerRef): (number, { MemberState })
	local state = stateOf(rt)
	local set = state.Pending[player]
	if set == nil then
		return 0, NO_KEYS
	end
	-- Most players in a pass need the same values.
	local last, id = state.Order, state.OrderId
	local n = 0
	for ms in set do
		if valueOf(ms)._Order ~= id then
			n = -1
			break
		end
		n += 1
	end
	if n == #last then
		return n, last
	end
	-- Registration order keeps frames deterministic. Scan Members for a dense set and
	-- sort a sparse one.
	local out: { MemberState } = {}
	n = 0
	for ms in set do
		n += 1
		if n >= 12 and n * n >= 4 * #state.Members then
			n = 0
			for _, registered in state.Members do
				if set[registered] then
					n += 1
					out[n] = registered
				end
			end
			newOrder(state, out)
			return n, out
		end
		out[n] = ms
	end
	for i = 2, n do
		local ms = out[i]
		local index = valueOf(ms)._Index
		local at = i
		while at > 1 and valueOf(out[at - 1])._Index > index do
			out[at] = out[at - 1]
			at -= 1
		end
		out[at] = ms
	end
	newOrder(state, out)
	return n, out
end

-- Record that the player holds the line's newest version.
@native
local function advance(held: Held, line: Line)
	release(held)
	local ver = line.Ver
	held.Line, held.Ver = line, ver
	line.Img.Held = true
	line.Holders[ver] = (line.Holders[ver] or 0) + 1
end

local function keyframe(plan: any, line: Line): ValueRecord
	local key = line.Key
	if key == nil then
		key = delta().Encode(plan, nil, line.Img)
		line.Key = key
		line.KeyN = (key :: ValueRecord).N
		line.KeyE = line.Img.N
	end
	return key :: ValueRecord
end

-- Cache each transition so recipients with the same base share a record. A zero lead
-- byte marks a keyframe.
@native
local function deltaRecord(
	rt: Runtime,
	ms: MemberState,
	vs: ValueInternal,
	player: PlayerRef
): (ValueRecord?, number?, Line?)
	local plan = vs._Delta
	local line = effectiveLine(rt, ms, vs, player)
	local held = vs._Held[player]
	local from = if held ~= nil then held.Line else nil
	if held ~= nil and from ~= nil then
		local ver = held.Ver
		if from == line and ver == line.Ver then
			return nil, nil, nil
		end
		local base = if ver == from.Ver then from.Img else from.Imgs[ver]
		local id = ver
		if from ~= line then
			-- A first PatchFor can build a new line from the player's base with few
			-- changes. For unrelated lines, comparing two maps per player costs more
			-- than sharing a keyframe.
			if base == nil or (line.Img.From ~= base.Id and line.Img.Root ~= base.Id) then
				return keyframe(plan, line), 0, line
			end
			id = -base.Id
		end
		local d = line.Deltas[id]
		if d == nil then
			d = false
			if base ~= nil then
				-- Estimate keyframe size from the current element count. Build a
				-- keyframe only if the delta might be larger and use the keyframe on a
				-- tie.
				local s: ValueRecord = delta().Encode(plan, base, line.Img)
				local yard, keyE = line.KeyN, line.KeyE
				if yard < 0 then
					yard, keyE = from.KeyN / 2, from.KeyE -- rough estimate from another line
				end
				local n = line.Img.N
				if n < keyE then
					yard = yard * n / keyE
				end
				if not s.Same and (line.Key ~= nil or s.N >= yard) then
					if s.N < keyframe(plan, line).N then
						d = s
					end
				else
					d = s
				end
			end
			line.Deltas[id] = d
		end
		if d and d.Same and from == line then
			-- An equal or reversed Set leaves the player with the right content.
			advance(held, line)
			return nil, nil, nil
		elseif d then
			return d, held.Ctr, line
		end
	end
	return keyframe(plan, line), 0, line
end

--- Returns a record without its wire id. Delta records depend on the player's base and
--- return nil when the player already has the current version.
@native
function Values.Encoded(rt: Runtime, ms: MemberState, player: Shapes.PlayerRef): (ValueRecord?, number?)
	local vs = valueOf(ms)
	if vs._Delta ~= nil then
		local record, lead = deltaRecord(rt, ms, vs, player)
		return record, lead
	end
	local _, enc = effective(rt, vs, player)
	if enc == nil then
		error(`Signet: {ms.FullName} has no encoded value on this runtime (Values.Register runs on the server)`, 2)
	end
	return enc, nil
end

--- Looks up an encoding while a frame is partly written. Returns false if creating the
--- default image or compiling a reloaded plan could run game code or raise.
@native
function Values.Direct(rt: Runtime, ms: MemberState, player: Shapes.PlayerRef): (ValueRecord? | false, number?, Line?)
	local vs = valueOf(ms)
	if vs._Delta ~= nil then
		if vs._Main == nil or not vs._Delta.Ready then
			return false, nil, nil
		end
		return deltaRecord(rt, ms, vs, player)
	end
	local own: Entry? = vs.PerPlayer[player]
	if own ~= nil then
		return own.Enc or false, nil, nil
	end
	for _ in vs.PerGroup do
		local group = findGroup(rt, vs, player)
		return (if group ~= nil then group.Enc else vs.EveryoneEnc) or false, nil, nil
	end
	return vs.EveryoneEnc or false, nil, nil
end

--- Advances the player's version only once the reliable lane accepts the record. Use
--- lead and bytes from Encoded with no game code in between. Direct can supply the line
--- in known.
@native
function Values.Wrote(
	rt: Runtime,
	ms: MemberState,
	player: Shapes.PlayerRef,
	bytes: number,
	lead: number,
	known: Line?
): ()
	local vs = valueOf(ms)
	local line = known or effectiveLine(rt, ms, vs, player)
	local held: Held = vs._Held[player]
	if held == nil then
		held = { Line = nil, Ver = 0, Ctr = 0 } :: Held
		vs._Held[player] = held
	end
	advance(held, line)
	held.Ctr = if lead == 0 then 1 else lead % 255 + 1
	ms.Stats.BytesOut += bytes
end

Values.Sent = clearDirty

--- Clears pending values once every record Collect found for the player is on its way.
@native
function Values.SentAll(rt: Runtime, player: Shapes.PlayerRef, list: { MemberState }): ()
	local state = stateOf(rt)
	table.clear(state.Pending[player])
	state.PendingN -= #list
	for _, ms in list do
		valueOf(ms)._AllMarked = false
	end
end

function Values.MarkPlayer(rt: Runtime, player: Shapes.PlayerRef, ds: Shapes.DefineState?): ()
	local values = stateOf(rt).Members
	local members = if ds ~= nil then ds.Members else nil
	-- An ACK installs one define. Visit the shorter list when many defines have Values.
	local list = if members ~= nil and #members < #values then members else values
	for _, ms in list do
		if ms.Value ~= nil and (ds == nil or ms.Define == ds) then
			local vs = valueOf(ms)
			vs._Known[player] = true
			local held = vs._Held[player]
			if held ~= nil then
				-- An install, drain or resync starts from a keyframe.
				release(held)
			end
			markDirty(rt, ms, player)
		end
	end
end

--- Keeps overrides readable because a game's PlayerRemoving callback can still run
--- after this one and save the result of GetFor.
function Values.PlayerRemoving(rt: Runtime, player: Shapes.PlayerRef): ()
	local state = stateOf(rt)
	local untilThen: number? = nil
	for _, ms in state.Members do
		local vs = valueOf(ms)
		clearDirty(rt, ms, player)
		vs._Known[player] = nil
		local held = vs._Held[player]
		if held ~= nil then
			release(held)
			vs._Held[player] = nil
		end
		local own: Entry? = vs.PerPlayer[player]
		if own ~= nil then
			own.Enc, own.Line = nil, nil
			untilThen = untilThen or rt.Clock.Now() + Defaults.Caps.LeaveReadSeconds
			own.Until = untilThen
		end
	end
	if untilThen ~= nil then
		rt.Scheduler.Delay(Defaults.Caps.LeaveReadSeconds, forget, rt, player, untilThen)
	end
	state.Pending[player] = nil
end

return Values
