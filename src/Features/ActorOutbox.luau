--!strict
-- Each Actor encodes its sends locally and passes a batch to the main VM at the end of
-- the resumption cycle.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Stream = require(script.Parent.Parent.Sched.Stream)
local Fanout = require(script.Parent.Parent.Sched.Fanout)
local Compile = require(script.Parent.Parent.Schema.Compile)
local Writer = require(script.Parent.Parent.Codec.Writer)
local Validate = require(script.Parent.Parent.Codec.Validate)
local Refs = require(script.Parent.Parent.Codec.Refs)
local Lifecycle = require(script.Parent.Parent.Session.Lifecycle)
local Use = require(script.Parent.Use)
local Stats = require(script.Parent.Stats)
local Log = require(script.Parent.Log)

type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState

-- ActorIntake reads each record as slot, verb, generic charge, body length, body and
-- reference count. The body leaves out its id. Numbers are varints except for the
-- one-byte verb. Each slot names the define and member path and carries both hash
-- words. Targets and references follow record order. The verb's high bit marks a Latest
-- key after the target.
local BRIDGE = Const.ActorBridge
local FIRE, FIRE_ALL, FIRE_LIST, FIRE_EXCEPT, FIRE_GROUP = 1, 2, 3, 4, 5
local SPLIT_BYTES = 256 * 1024 -- bytes before an immediate flush
local SPLIT_RECORDS = 4096
local HOLD_TRIES = 600 -- 30 seconds of retries while the main VM starts
local LOST = 1 -- seconds before a scheduled flush counts as lost
local HOLD_BYTES = 768 * 1024 -- bytes retained while the main VM is unavailable
local PRIO = Const.Prio
local FAKES = Refs.FakePlayers -- SignetTest's players
local writeVar = Stream.WriteVar

type Box = {
	Buf: buffer,
	N: number,
	Records: number,
	Tries: number, -- sends that found no bridge
	Deferred: boolean,
	Waiting: boolean, -- batch owned by the retry
	Due: number, -- deadline for the scheduled flush
	Slots: { any },
	SlotOf: { [MemberState]: number },
	Targets: { any },
	Refs: { any },
}

type Flush = (rt: Runtime, timer: boolean?) -> ()

local Outbox = {}
-- Deferring the flush groups parallel sends from the same resumption cycle.
Outbox.Schedule = task.defer :: (fn: Flush, rt: Runtime) -> any
Outbox.Retry = task.delay :: (seconds: number, fn: Flush, rt: Runtime, timer: boolean) -> any

local boxes: { [Runtime]: Box } = setmetatable({}, { __mode = "k" }) :: any
local flush: Flush

local function missing(rt: Runtime, kind: string, what: string)
	Log.OncePer(
		rt,
		"ACTOR_BRIDGE_MISSING:" .. kind,
		"ACTOR_BRIDGE_MISSING",
		"Error",
		"Signet: an Actor's sends found no main VM to take them (Signet must run there too: its Boot scripts start it): "
			.. what
	)
end

local function hand(rt: Runtime, b: Box): boolean
	local send, owner = rt.Host.ActorBridgeSend, Lifecycle.LiveOwner(rt)
	if send == nil or owner == nil then
		return false
	end
	local payload = buffer.create(b.N)
	buffer.copy(payload, 0, b.Buf, 0, b.N)
	return send(owner, BRIDGE.Version, payload, b.Slots, b.Targets, b.Refs)
end

-- Only one retry chain owns an undelivered batch.
local function attempt(rt: Runtime, b: Box)
	local ok, taken = pcall(hand, rt, b)
	if ok and taken then
		-- Recycle the batch tables only after the bridge copies the message.
		b.N, b.Records, b.Tries = 0, 0, 0
		table.clear(b.Slots)
		table.clear(b.SlotOf)
		table.clear(b.Targets)
		table.clear(b.Refs)
	elseif b.Tries < HOLD_TRIES then
		b.Tries += 1
		b.Waiting = true
		b.Due = rt.Clock.Cpu() + LOST
		Outbox.Retry(0.05, flush, rt, true)
	else
		boxes[rt] = nil
		missing(rt, "gone", `{b.Records} sends waited 30 s and were dropped`)
	end
end

function flush(rt: Runtime, timer: boolean?): ()
	local b = boxes[rt]
	if b == nil then
		return
	elseif timer then
		b.Waiting = false
	else
		b.Deferred = false
	end
	if b.Records ~= 0 and not b.Waiting then
		attempt(rt, b)
	end
end

Outbox.Flush = flush

local function players(rt: Runtime, ms: MemberState, verb: string, list: any): { any }
	local out = {}
	for _, player in list do
		if rt.Host.IsPlayer(player) then
			table.insert(out, player)
		elseif rt.Studio then
			Stats.NoPlayer(rt, ms, verb, player)
		end
	end
	return out
end

-- The engine discards a scheduled flush or retry when its script dies. After b.Due the
-- next send schedules another flush.
local function ask(rt: Runtime, b: Box)
	if (not b.Deferred and not b.Waiting) or rt.Clock.Cpu() > b.Due then
		b.Deferred, b.Waiting = true, false
		b.Due = rt.Clock.Cpu() + LOST
		Outbox.Schedule(flush, rt)
	end
end

local function send(rt: Runtime, ms: MemberState, verb: string, code: number, target: any, ...: any): string?
	local record = ms.Record
	local opts = record.Options
	if opts.Chunk then
		return `{Const.Prefix}{ms.FullName}.{verb}: an event with Chunk = true cannot be sent from an Actor; send it from the main VM`
	end
	local server = rt.Realm == "Server"
	-- Resolve recipients here so later list changes cannot redirect the send.
	if code == FIRE_LIST or (code == FIRE_EXCEPT and type(target) == "table" and not rt.Host.IsPlayer(target)) then
		target = players(rt, ms, verb, target)
	elseif code ~= FIRE_GROUP and not (server and rt.Host.IsPlayer(target)) then
		if server and rt.Studio and (code == FIRE or target ~= nil) then
			Stats.NoPlayer(rt, ms, verb, target)
		end
		target = nil
	end
	local codec = (if server then record.Payload.S2C else record.Payload.C2S) :: Shapes.CompiledCodec
	local scratch = Stream.Acquire()
	local append: typeof(Stream.Append) = if opts.Delivery == "Unordered" then Stream.AppendNumbered else Stream.Append
	-- Frame zero stands in until the main VM records the actual send frame.
	local status = append(scratch, codec, 0, (PRIO :: any)[opts.Priority] or PRIO.Normal, ms, 0, ...)
	if status ~= nil then
		Stream.Release(scratch)
		return Fanout.Invalid(rt, ms, verb, if code == FIRE then target else nil, status, ...)
	end
	local refN = scratch.RefCommitted
	for i = 1, refN do
		local ref = scratch.Refs[i]
		-- The bridge cannot be relied on to carry an InstanceHandle.
		if typeof(ref) ~= "Instance" and not FAKES[ref] then
			Stream.Release(scratch)
			return `{Const.Prefix}{ms.FullName}.{verb}: a t.Handle value cannot be sent from an Actor; send it from the main VM`
		end
	end
	-- Capture the scalar Latest key before outbound hooks can change the value.
	local key: any = nil
	if opts.LatestKey ~= nil then
		local value = (...)
		key = if type(value) == "table" then value[opts.LatestKey] else nil
		key = if BRIDGE.Keys[typeof(key)] then key else nil
	end
	-- Outbound hooks run in the Actor that issued the send.
	if Use.Active(rt) and not Use.Outbound(rt, ms, if code == FIRE then target else nil, scratch.N, ...) then
		Stream.Release(scratch)
		Stats.Drop(rt, ms, Const.Drop.UseVeto, if code == FIRE then target else nil)
		return nil
	end
	local len = scratch.N - 1 -- main VM supplies the wire id
	local b = boxes[rt]
	if b == nil then
		b = {
			Buf = buffer.create(256),
			N = 0,
			Records = 0,
			Tries = 0,
			Deferred = false,
			Waiting = false,
			Due = 0,
			Slots = {},
			SlotOf = {},
			Targets = {},
			Refs = {},
		}
		boxes[rt] = b
	elseif b.Tries ~= 0 and (b.N + len + 17 > HOLD_BYTES or b.Records >= BRIDGE.MaxRecords) then
		Stream.Release(scratch)
		ask(rt, b)
		missing(rt, "full", `{ms.FullName}.{verb} was dropped (the outbox holds {b.N} B in {b.Records} sends)`)
		return nil
	end
	local slot = b.SlotOf[ms]
	if slot == nil then
		local slots, define = b.Slots, ms.Define.Record
		slot = #slots // 4 + 1
		slots[slot * 4 - 3], slots[slot * 4 - 2], slots[slot * 4 - 1], slots[slot * 4] =
			define.Name, define.Hash0, define.Hash1, record.Path
		b.SlotOf[ms] = slot
	end
	local buf = b.Buf
	if b.N + len + 17 > buffer.len(buf) then
		buf = buffer.create(2 * (b.N + len + 17))
		buffer.copy(buf, 0, b.Buf, 0, b.N)
		b.Buf = buf
	end
	local c = writeVar(buf, b.N, slot)
	buffer.writeu8(buf, c, if key ~= nil then code + 0x80 else code)
	c = writeVar(buf, writeVar(buf, c + 1, Stream.Charge(scratch, 1)), len)
	buffer.copy(buf, c, scratch.Buf, 1, len)
	b.N = writeVar(buf, c + len, refN)
	table.move(scratch.Refs, 1, refN, #b.Refs + 1, b.Refs)
	Stream.Release(scratch)
	local targets = b.Targets
	if server and code ~= FIRE_ALL then
		targets[#targets + 1] = if target == nil then false else target
	end
	if key ~= nil then
		targets[#targets + 1] = key
	end
	b.Records += 1
	if b.Tries == 0 and (b.N >= SPLIT_BYTES or b.Records >= SPLIT_RECORDS) then
		-- Send this batch before later records to preserve firing order.
		attempt(rt, b)
	else
		ask(rt, b)
	end
	return nil
end

function Outbox.Fire(rt: Runtime, ms: MemberState, player: any, ...: any): string?
	return send(rt, ms, "Fire", FIRE, player, ...)
end

function Outbox.FireAll(rt: Runtime, ms: MemberState, ...: any): string?
	return send(rt, ms, "FireAll", FIRE_ALL, nil, ...)
end

function Outbox.FireAllEach(rt: Runtime, ms: MemberState, values: { any }): string?
	for i = 1, #values do
		local err = send(rt, ms, "FireAll", FIRE_ALL, nil, values[i])
		if err ~= nil then
			return `{err} (value {i} of FireAllEach's list)`
		end
	end
	return nil
end

function Outbox.FireList(rt: Runtime, ms: MemberState, list: { any }, ...: any): string?
	if type(list) ~= "table" then
		return `{Const.Prefix}{ms.FullName}.FireList: expected a list of players, got {typeof(list)}`
	end
	return send(rt, ms, "FireList", FIRE_LIST, list, ...)
end

function Outbox.FireExcept(rt: Runtime, ms: MemberState, except: any, ...: any): string?
	return send(rt, ms, "FireExcept", FIRE_EXCEPT, except, ...)
end

--- Sends the group name so the main VM can use its own membership list.
function Outbox.FireGroup(rt: Runtime, ms: MemberState, group: any, ...: any): string?
	if type(group) ~= "table" or type(group.Name) ~= "string" then
		return `{Const.Prefix}{ms.FullName}.FireGroup: expected a Net.Group, got {typeof(group)}`
	end
	return send(rt, ms, "FireGroup", FIRE_GROUP, group.Name, ...)
end

function Outbox.FireFilter(_rt: Runtime, ms: MemberState): string?
	return `{Const.Prefix}{ms.FullName}.FireFilter: a predicate cannot cross to the main VM; call FireFilter there, or pick the players here and use FireList`
end

local function compile(codec: any)
	local _ = codec.Private
	if codec._EncodeMode == "Struct" then
		Compile.NumberKeys(codec)
	end
end

--- Loads dependencies while building the face in serial. The Actor may later send in
--- parallel, where require fails.
function Outbox.Warm(rt: Runtime, define: Shapes.DefineRecord): ()
	-- The Actor never starts the main engine, so install the release hook here.
	rt.Use.ReleaseOwned = Stream.ReleaseOwned
	Writer.LinkItems()
	Validate.Link()
	local dir = if rt.Realm == "Server" then "S2C" else "C2S"
	for _, member in define.ByPath do
		local codec = member.Payload and (member.Payload :: any)[dir]
		if codec ~= nil then
			pcall(compile, codec)
		end
	end
end

return Outbox
