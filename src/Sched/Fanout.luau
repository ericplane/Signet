--!optimize 2
--!strict
-- Fanout checks readiness, rates and hooks before routing sends. Shared sends encode
-- once. Nested sends keep the order in which they finish.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Env = require(script.Parent.Parent.Core.Env)
local Log = require(script.Parent.Parent.Features.Log)
local Stats = require(script.Parent.Parent.Features.Stats)
local Use = require(script.Parent.Parent.Features.Use)
local Groups = require(script.Parent.Parent.Features.Groups)
local Ids = require(script.Parent.Parent.Wire.Ids)
local Bucket = require(script.Parent.Parent.Gate.Bucket)
local Stream = require(script.Parent.Stream)
local Armed = require(script.Parent.Armed)
local Datagram = require(script.Parent.Datagram)
local Hold = require(script.Parent.Hold)
local Tab = require(script.Parent.Tab)
local Wake = require(script.Parent.Wake)
local Registry = require(script.Parent.Parent.Schema.Registry)

type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState
type Stream = Shapes.Stream
type SendPlan = Shapes.SendPlan

local Drop = Const.Drop
local ACTOR = Env.ActorState
local DROP_NOT_GRANTED = Drop.NotGranted
local PRIO = Const.Prio
local PRIO_LOW = Const.Prio.Low
local Caps = Defaults.Caps
local AUTO_MAX = Const.Wire.BroadcastAutoMax
local ENCODE_NESTED = Const.Status.EncodeNested
local ENCODE_YIELDED = Const.Status.EncodeYielded
local MAX_NESTED = Stream.MaxNested
local WATCHDOG_EVERY = Caps.WatchdogEveryFires
local OWNER = 1 -- Tab.Slots
-- Slots from Stream.Air, first those of the runtime's table, then those of a member's.
local OPEN, LONE, RESTING, STAGES, SERVING, ANSWER = 1, 2, 6, 13, 22, 23
local STATE, GATE, SEND, PLAN, STREAM, ENCODE, BOOLS, ID, GLOBAL, OFF, STATS, STAGED, SINCE, SUM, TRIED =
	1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
local SHUT = table.freeze({ false })

local loaded, load = Lazy.Loaded, Lazy.Load
@native
local function sibling(name: Lazy.Name): any
	return loaded[name] or load(name)
end

local Fanout = {}

-- A callback can start another send. Each send leases its own target list so
-- interruption releases only that list.
type TargetLease = {
	Targets: { any },
	Seen: { [any]: boolean },
	Slot: number?,
	Owner: thread?,
}
local targetPool: { TargetLease } = {}
local targetDepth = 0

@native
local function acquireTargets(): TargetLease
	targetDepth += 1
	local lease = targetPool[targetDepth]
	if lease == nil then
		lease = { Targets = {}, Seen = {} } :: TargetLease
		targetPool[targetDepth] = lease
	end
	lease.Slot = targetDepth
	lease.Owner = coroutine.running()
	return lease
end

@native
local function releaseTargets(lease: TargetLease)
	local slot = lease.Slot
	if slot == nil then
		error("Signet: internal error: target list released twice", 2)
	end
	if slot ~= targetDepth then
		local last = targetPool[targetDepth]
		targetPool[slot] = last
		last.Slot = slot
		targetPool[targetDepth] = lease
	end
	targetDepth -= 1
	lease.Slot, lease.Owner = nil, nil
	table.clear(lease.Targets)
	table.clear(lease.Seen)
end

function Fanout.ReleaseOwned(owner: thread): ()
	for i = targetDepth, 1, -1 do
		local lease = targetPool[i]
		if lease.Owner == owner then
			releaseTargets(lease)
		end
	end
end

function Fanout.TargetDepth(): number
	return targetDepth
end

type FanoutState = {
	BPartial: { [Shapes.ServerSession]: boolean }?, -- sessions sent the pending B frame
	FullFrame: { [MemberState]: number }, -- last full fan-out for FANOUT_USE_FIREALL
}

function Fanout.InitRuntime(rt: Runtime): ()
	local state: FanoutState = { FullFrame = {} }
	rt.Sched.Fanout = state
end
@native
local function now(rt: Runtime): number
	local t = rt.FrameNow
	return if t > 0 then t else rt.Clock.Now()
end

-- The next flush visits marked sessions. Loading sessions and those with queued work
-- stay marked. FlushServer.Answer can send a listener's reply to the same player
-- sooner.
@native
local function markSession(rt: Runtime, session: any)
	local S = rt.Sched
	local A = S.Air
	if A[SERVING] == session then
		A[ANSWER] = true
		return
	end
	if not session._Marked then
		session._Marked = true
		table.insert(S.Active, session)
	end
	if not S.Hot then
		S.Hot = true
		if A[RESTING] then
			Wake.Rise(rt)
		end
	end
end

-- Server fan-out already marks each session as it copies the record.
@native
local function mark(rt: Runtime, player: any, lane: Shapes.Lane)
	local S = rt.Sched
	if rt.Realm ~= "Server" then
		-- Only the first send in a frame needs to wake the flush.
		if not S.Dirty then
			Wake.MarkDirty(rt)
		end
	elseif player ~= nil then
		local session: any = rt.Sessions[player]
		if session ~= nil and not (session._Marked and S.Hot) then
			markSession(rt, session)
		end
	elseif lane == "B" or lane == "V" then
		Wake.MarkHot(rt)
	end
end

Fanout.Mark = mark

function Fanout.Mismatch(ms: MemberState): string
	local record = ms.Define.Record
	return `Signet: {record.Name} schema differs from the server's (this client's is {record.HashHex}). Client and server must run the same definitions.`
end

function Fanout.NotGranted(ms: MemberState, verb: string): string
	return string.format(
		"%s%s.%s: %s is not granted to this client any more (Net.Server.Revoke); nothing was sent. Grant it again on the server before using it.",
		Const.Prefix,
		ms.FullName,
		verb,
		ms.Define.Record.Name
	)
end

--- Reports a face retained across a hot reload.
function Fanout.Gone(ms: MemberState, verb: string): string
	return `{Const.Prefix}{ms.FullName}.{verb}: {ms.Define.Record.Name} was reloaded without it; nothing was sent.`
end

@native
local function precheck(rt: Runtime, ms: MemberState, verb: string): (boolean, string?)
	local Lifecycle = sibling("Lifecycle")
	local err = Lifecycle.AssertNetwork(rt, ms.FullName, verb)
	if err ~= nil then
		return false, err
	end
	if rt.EditMode then
		return false, nil
	end
	if ms.Define.Mismatch then
		return false, Fanout.Mismatch(ms)
	end
	if (ms.Define :: any)._Revoked then
		Stats.Drop(rt, ms, DROP_NOT_GRANTED)
		return false, if rt.Studio then Fanout.NotGranted(ms, verb) else nil
	end
	if (ms :: any)._Gone then
		return false, Fanout.Gone(ms, verb)
	end
	if Lifecycle.IsResimulating(rt) then
		Stats.Drop(rt, ms, Drop.Resimulating)
		if rt.Studio and not ms.Warned.RESIMULATION_DROP then
			ms.Warned.RESIMULATION_DROP = true
			Log.Emit(
				rt,
				"RESIMULATION_DROP",
				"Warn",
				Const.Prefix
					.. ms.FullName
					.. "."
					.. verb
					.. " was called during a Server Authority resimulation; the send is dropped (it already "
					.. "happened in the original simulation).",
				ms.FullName
			)
		end
		return false, nil
	end
	return true, nil
end

-- Ownership, grants, resimulation and hooks can change between sends. Match a
-- successful precheck without running its side effects.
@native
local function sendReady(rt: Runtime, ds: Shapes.DefineState): boolean
	local r = rt :: any
	if r._UseOutbound ~= false or r._OwnerFailed or rt.EditMode or ds.Mismatch or (ds :: any)._Revoked then
		return false
	end
	-- Env.InActor fills this cache on first use and Env.Override clears it.
	local actor = ACTOR.Value
	if actor == nil then
		actor = Env.InActor()
	end
	return not actor and (rt.Realm == "Server" or not rt.Host.IsResimulating())
end

Fanout.SendReady = sendReady

@native
local function planOf(rt: Runtime, ms: MemberState): SendPlan
	local plan: SendPlan? = ms.SendPlan
	local record = ms.Record
	if plan ~= nil and plan.Record == record then
		return plan
	end
	if plan ~= nil and ms.Air ~= nil then
		-- Reloading replaces both the plan's broadcast count and the lone count.
		ms.Air[SINCE] = -1
	end
	local opts = record.Options
	local payload: any = record.Payload
	local codec: Shapes.CompiledCodec? = if payload == nil
		then nil
		elseif rt.Realm == "Server" then payload.S2C
		else payload.C2S
	local reliable = opts.Delivery == "Reliable"
	local unordered = opts.Delivery == "Unordered"
	local maxSize = if codec ~= nil then codec.Size.MaxSize else nil
	local unicastAll = reliable
		and (
			opts.Broadcast == "Never"
			or (opts.Priority ~= "Bulk" and opts.Broadcast == "Auto" and maxSize ~= nil and maxSize <= AUTO_MAX)
		)
	local call = record.Kind == "Call" or record.Kind == "CallClient"
	local built: SendPlan = {
		Runtime = rt,
		Record = record,
		Member = ms,
		Codec = codec :: Shapes.CompiledCodec,
		Prio = (PRIO :: any)[opts.Priority] or PRIO.Normal,
		Lane = if reliable or unordered then "R" else "U",
		Direct = codec ~= nil
			and not unordered
			and not opts.Chunk
			and (opts.Delivery ~= "Latest" or rt.Realm == "Client" and Stream.Checked(codec) ~= false),
		Flat = codec ~= nil and codec._EncodeMode ~= nil,
		Target = if reliable
			then (if opts.Priority == "Bulk" then "Bulk" else "Rel")
			elseif unordered then "Rel"
			else "Dgram",
		-- A Granted define cannot use a broadcast lane.
		Broadcast = codec ~= nil and reliable and not unicastAll and ms.Define.Record.Audience ~= "Granted",
		UnicastAll = codec ~= nil
			and unicastAll
			and opts.Priority ~= "Bulk" -- armed FireAll writes straight to Rel
			and not opts.Chunk
			and not call
			and ms.Define.Record.Audience ~= "Granted"
			and rt.Realm == "Server",
		VAll = codec ~= nil
			and (opts.Delivery == "Latest" or (opts.Delivery == "Unreliable" and codec._EncodeMode ~= nil and not opts.Chunk))
			and ms.Define.Record.Audience ~= "Granted",
		Stage = opts.QueueBeforeReady == true and not ms.Define.Record.Lazy,
		Latest = opts.Delivery == "Latest",
		Call = call,
		RateLimit = if call then nil else opts.RateLimit :: any,
		Cost = opts.Cost,
		BIds = nil,
		BGlobal = 0,
		BWire = 0,
		BHead = 2,
		BWindow = -1,
		BBytes = 0,
	}
	ms.SendPlan = built
	return built
end

@native
local function noteBroadcast(S: any, plan: SendPlan, bytes: number)
	local window = S.BWindow
	if plan.BWindow == window then
		plan.BBytes += bytes
	else
		plan.BWindow = window
		plan.BBytes = bytes
	end
end

function Fanout.Refusal(status: number): string?
	if status == ENCODE_NESTED then
		return "sends nested more than "
			.. MAX_NESTED
			.. " deep inside encodes (a t.Wrap converter, a t.Custom writer or a metamethod of the value that "
			.. "keeps sending?); this one was not sent"
	elseif status == ENCODE_YIELDED then
		return "the send yielded inside its encode (a t.Wrap converter, a t.Custom writer or a metamethod of the "
			.. "value waited) and was abandoned meanwhile; it was not sent. Converters must not yield."
	end
	return nil
end

local function policy(rt: Runtime, ms: MemberState): string
	return ms.Record.Options.OnInvalid or (if rt.Studio then "Error" else "Drop")
end

local function invalid(
	rt: Runtime,
	ms: MemberState,
	verb: string,
	player: any, -- nil for multiple recipients
	status: number,
	...: any
): string?
	local codec = planOf(rt, ms).Codec
	local prefix = Const.Prefix .. ms.FullName .. "." .. verb .. ": "
	local fixed = Fanout.Refusal(status)
	if fixed ~= nil then
		-- Refusal or abandonment explains the failure without inspecting the payload.
		if policy(rt, ms) == "Error" then
			return prefix .. fixed
		end
		Stats.Drop(rt, ms, Drop.Invalid, player)
		Log.Throttled(rt, "SEND_INVALID:" .. ms.FullName, "SEND_INVALID", "Warn", prefix .. fixed, ms.FullName)
		return nil
	end
	-- Diagnostics inspect raw values so converters and custom writers run only once.
	local thrown = Stream.LastError
	if policy(rt, ms) == "Error" then
		local ok, why = pcall(codec.Explain, ...)
		if not ok or why == nil then
			why = if status == Const.Status.EncodeTooLarge
				then "the record is larger than any frame can carry"
				elseif type(thrown) == "string" then "the encode raised: " .. thrown
				elseif thrown ~= nil then "the encode raised a " .. type(thrown) .. " error"
				else "the value could not be encoded"
		end
		return prefix .. tostring(why)
	end
	Stats.Drop(rt, ms, Drop.Invalid, player)
	local ok, why = pcall(codec.ExplainNoValue, ...)
	if not ok or why == nil then
		why = "the value could not be encoded"
	end
	Log.Throttled(rt, "SEND_INVALID:" .. ms.FullName, "SEND_INVALID", "Warn", prefix .. tostring(why), ms.FullName)
	return nil
end

@native
local function finish(rt: Runtime, ms: MemberState, player: any, lane: Shapes.Lane, bytes: number, ...: any)
	local stats = ms.Stats
	stats.Sent += 1
	stats.BytesOut += bytes
	local debugState: any = rt.Debug
	local tap: ((...any) -> ())? = if debugState ~= nil then debugState.Tap else nil
	if tap ~= nil then
		tap("Out", player, ms, lane, bytes, ...)
	end
	mark(rt, player, lane)
end

-- Routing ---------------------------------------------------------------------
-- Unordered sends a copy on each unicast lane. The reliable copy determines routing,
-- queuing and accounting.
@native
local function kept(ms: MemberState): boolean
	local delivery = ms.Record.Options.Delivery
	return delivery == "Reliable" or delivery == "Unordered"
end

@native
local function laneOf(ms: MemberState): Shapes.Lane
	return if kept(ms) then "R" else "U"
end

local function fieldOf(value: any, field: string): any
	return value[field]
end
-- A second key lookup can raise through a metatable after encoding. Catch the error
-- so the caller can still release its scratch streams.
local function guardedKey(value: any, field: string): any
	local ok, key = pcall(fieldOf, value, field)
	return if ok then key else nil
end

@native
local function latestKey(ms: MemberState, value: any): any
	local field = ms.Record.Options.LatestKey
	if field == nil or type(value) ~= "table" then
		return nil
	end
	return if getmetatable(value) == nil then value[field] else guardedKey(value, field)
end

@native
local function isCall(ms: MemberState): boolean
	local kind = ms.Record.Kind
	return kind == "Call" or kind == "CallClient"
end
@native
function Fanout.Acked(rt: Runtime, session: Shapes.ServerSession, ds: Shapes.DefineState): boolean
	local slot = session.SlotOf[ds]
	if slot == nil or session.Acks[slot] ~= 0 then
		return false
	end
	local ps = rt.PlayerStates[session.Player]
	return ps == nil or ps.Holds[ds] == nil
end

@native
local function routeServer(rt: Runtime, ms: MemberState, player: any, queueable: boolean): (string, any, any)
	local session = rt.Sessions[player]
	if session == nil then
		session = sibling("Server").Ensure(rt, player)
		if session == nil then
			return "Drop", nil, nil
		end
	end
	if session.State == "Closed" then
		return "Drop", nil, nil
	end
	local ds = ms.Define
	if session.NotRequired[ds] then
		-- NotRequired also covers revoked defines. Their records must never reach
		-- this player.
		return "Drop", session, if session.RevokedAt[ds] ~= nil then DROP_NOT_GRANTED else Drop.NotRequired
	end
	local global = ms.GlobalS2C
	if global == nil then
		return "Drop", session, nil
	end
	-- Quarantine blocks inbound traffic only. Outbound sends still go through.
	local state = session.State
	local ready = (state == "Est" or state == "Quarantined") and session.DrainComplete
	local reliable = kept(ms) or isCall(ms)
	if not reliable then
		if not ready or not Fanout.Acked(rt, session, ds) then
			return "Drop", session, Drop.PreHandshake
		end
		return "Direct", session, Ids.Encode(session.IdsS2C :: any, global)
	end
	if not ready then
		if not queueable then
			return "Drop", session, Drop.PreHandshake
		end
		return "Queue", session, global
	end
	if not Fanout.Acked(rt, session, ds) then
		return "Queue", session, global
	end
	return "Direct", session, Ids.Encode(session.IdsS2C :: any, global)
end

@native
local function routeClient(rt: Runtime, ms: MemberState, queueable: boolean): (string, any, any)
	local cs = rt.Client
	if cs == nil then
		return "Drop", nil, nil
	end
	if cs.State == "Rejected" then
		return "Drop", cs, Drop.Rejected
	end
	local keyed = cs.State == "Keyed" or cs.State == "Ready"
	local ds = ms.Define
	local matched = keyed and ms.GlobalC2S ~= nil and ds.Acked and not ds.Mismatch and cs.IdsC2S ~= nil
	local reliable = kept(ms) or isCall(ms)
	if matched then
		return "Direct", cs, Ids.Encode(cs.IdsC2S :: any, ms.GlobalC2S :: number)
	end
	if reliable and queueable then
		return "Queue", cs, 0
	end
	return "Drop", cs, Drop.PreHandshake
end

@native
function Fanout.Route(rt: Runtime, ms: MemberState, player: Shapes.PlayerRef?, queueable: boolean): (string, any, any)
	if rt.Realm == "Server" then
		return routeServer(rt, ms, player, queueable)
	end
	return routeClient(rt, ms, queueable)
end

@native
local function targetStream(target: any, ms: MemberState): Stream
	local opts = ms.Record.Options
	if kept(ms) then
		return if opts.Priority == "Bulk" and target.Bulk ~= nil then target.Bulk else target.Rel
	end
	return target.Dgram
end

-- Number the scratch record once so both copies carry this peer's sequence number.
local function number(rt: Runtime, ms: MemberState, target: any, scratch: Stream, k: number)
	local player = if rt.Realm == "Server" and target ~= nil then target.Player else nil
	Stream.Number(scratch, k, Datagram.NumberUnordered(rt, ms, player))
end

-- The datagram copy counts its own wire bytes.
local function twin(rt: Runtime, target: any, scratch: Stream, k: number, wireId: number?)
	Stream.CopyRecord(scratch, k, target.Dgram, wireId, rt.Frame)
end

-- Scratch records carry canonical ids on the server and id zero on the client.
@native
local function place(
	rt: Runtime,
	ms: MemberState,
	kind: string,
	target: any,
	wireId: number,
	scratch: Stream,
	k: number,
	value: any
): boolean
	local unordered = ms.Record.Options.Delivery == "Unordered"
	if unordered then
		number(rt, ms, target, scratch, k)
	end
	if kind == "Queue" then
		if rt.Realm == "Server" then
			return Hold.ServerQueue(rt, target, ms, scratch, k)
		end
		return Hold.ClientQueue(rt, ms, scratch, k)
	end
	if ms.Record.Options.Delivery == "Latest" then
		-- Read the key first. Game code can run during lookup and OldKeys can replace
		-- target.Latest.
		local key = latestKey(ms, value)
		if rt.Realm == "Server" and wireId == ms.GlobalS2C then
			Datagram.WriteLatest(rt, target.Latest, ms, key, scratch, k)
		else
			local w = Stream.Acquire()
			Stream.CopyRecord(scratch, k, w, wireId, rt.Frame)
			Datagram.WriteLatest(rt, target.Latest, ms, key, w, 1)
			Stream.Release(w)
		end
		return true
	end
	-- A hook can advance the simulation after encodeOnce. Date the copy from this
	-- frame.
	Stream.CopyRecord(scratch, k, targetStream(target, ms), wireId, Stream.BornOf(rt, scratch.Prio[k]))
	if unordered then
		twin(rt, target, scratch, k, wireId)
	end
	return true
end
@native
local function mirror(rt: Runtime, ms: MemberState, plan: SendPlan): boolean
	if plan.Latest then
		return true
	end
	local T = rt.Tab
	if T ~= nil and T[OWNER] then
		Tab.Close(rt)
	end
	local t = now(rt)
	local rl = plan.RateLimit
	if rl ~= nil then
		local bucket = ms.RateBucket
		if bucket == nil then
			bucket = Bucket.New(rl.PerSecond, rl.Burst, t, Caps.BucketRefillClientMirror)
			ms.RateBucket = bucket
		end
		if not Bucket.Take(bucket :: Shapes.Bucket, 1, t) then
			Stats.Drop(rt, ms, Drop.RateLocal)
			if rt.Studio and not ms.Warned.RATE_DROPPED_LOCAL then
				ms.Warned.RATE_DROPPED_LOCAL = true
				Log.Emit(
					rt,
					"RATE_DROPPED_LOCAL",
					"Warn",
					string.format(
						"%s%s fired faster than its RateLimit (%s/s); extra fires are dropped. Raise RateLimit or fire less often.",
						Const.Prefix,
						ms.FullName,
						tostring(rl.PerSecond)
					),
					ms.FullName
				)
			end
			return false
		end
	end
	if plan.Call then
		return true
	end
	local cs = rt.Client
	local m = if cs then cs.Mirror else nil
	if m ~= nil and not Bucket.Take(m.Events, plan.Cost, t) then
		Stats.Drop(rt, ms, Drop.GlobalLocal)
		return false
	end
	return true
end

--- Charges both Latest buckets together. If the slot cannot fit in a datagram, undo
--- refunds both.
@native
function Fanout.MirrorLatest(rt: Runtime, ms: MemberState, undo: boolean?): boolean
	local opts = ms.Record.Options
	local cs = rt.Client
	local m = if cs then cs.Mirror else nil
	if undo then
		if opts.RateLimit ~= nil and ms.RateBucket ~= nil then
			Bucket.Refund(ms.RateBucket :: Shapes.Bucket, 1)
		end
		if m ~= nil then
			Bucket.Refund(m.Events, opts.Cost)
		end
		return true
	end
	local t = now(rt)
	local bucket: Shapes.Bucket? = nil
	if opts.RateLimit ~= nil then
		bucket = ms.RateBucket
		if bucket == nil then
			local rl = opts.RateLimit :: { PerSecond: number, Burst: number }
			bucket = Bucket.New(rl.PerSecond, rl.Burst, t, Caps.BucketRefillClientMirror)
			ms.RateBucket = bucket
		end
		if not Bucket.Take(bucket :: Shapes.Bucket, 1, t) then
			return false
		end
	end
	if m ~= nil and not Bucket.Take(m.Events, opts.Cost, t) then
		if bucket ~= nil then
			Bucket.Refund(bucket, 1)
		end
		return false
	end
	return true
end
@native
local function sendOne(
	rt: Runtime,
	ms: MemberState,
	verb: string,
	player: any,
	codec: Shapes.CompiledCodec,
	...: any
): string?
	local opts = ms.Record.Options
	local kind, target, idOrReason = Fanout.Route(rt, ms, player, opts.QueueBeforeReady)
	if kind == "Drop" then
		if idOrReason ~= nil then
			Stats.Drop(rt, ms, idOrReason, player)
		elseif target == nil and rt.Studio and rt.Realm == "Server" and not rt.Host.IsPlayer(player) then
			-- A missing or invalid first argument differs from a player who left.
			Stats.NoPlayer(rt, ms, verb, player)
		end
		return nil
	end
	local prio = (PRIO :: any)[opts.Priority] or PRIO.Normal
	local frame = Stream.BornOf(rt, prio)
	local hooks = Use.Active(rt)
	local unordered = opts.Delivery == "Unordered"
	if kind == "Direct" and opts.Delivery ~= "Latest" and not unordered and not hooks then
		-- Nested sends commit first, so LastBytes measures only this record.
		local s = targetStream(target, ms)
		local status
		if s._PackMs == ms then
			local a, b = ...
			status = Stream.AppendPacked(s, codec, idOrReason, s._PackBody :: number, prio, ms, frame, a, b)
		else
			status = Stream.Append(s, codec, idOrReason, prio, ms, frame, ...)
		end
		if status ~= nil then
			return invalid(rt, ms, verb, player, status, ...)
		end
		finish(rt, ms, player, laneOf(ms), Stream.LastBytes, ...)
		return nil
	end
	if
		kind == "Direct"
		and opts.Delivery == "Latest"
		and codec._EncodeMode ~= nil
		and not hooks
		and Stream.Encoding() < Stream.MaxNested
	then
		local len = Datagram.WriteStructB(rt, target.Latest, ms, codec, idOrReason, (...), true)
		if len ~= nil then
			finish(rt, ms, player, "U", len, ...)
			return nil
		end
	end
	local scratch = Stream.Acquire()
	-- Queued records keep the canonical id. Direct sends need the salted id,
	-- including writes to Latest slots.
	local append: typeof(Stream.Append) = if unordered then Stream.AppendNumbered else Stream.Append
	local slot = if rt.Realm == "Server" then target.SlotOf[ms.Define] else nil
	local status = append(scratch, codec, idOrReason, prio, ms, frame, ...)
	if status ~= nil then
		Stream.Release(scratch)
		return invalid(rt, ms, verb, player, status, ...)
	end
	local bytes = scratch.N
	local key = if opts.Delivery == "Latest" then latestKey(ms, (...)) else nil
	if hooks and not Use.Outbound(rt, ms, player, bytes, ...) then
		Stream.Release(scratch)
		Stats.Drop(rt, ms, Drop.UseVeto, player)
		return nil
	elseif slot ~= nil and target.SlotOf[ms.Define] ~= slot then
		Stream.Release(scratch)
		Stats.Drop(rt, ms, DROP_NOT_GRANTED, player)
		return nil
	end
	if unordered then
		number(rt, ms, target, scratch, 1)
	end
	if kind == "Queue" then
		if rt.Realm == "Server" and bytes > Caps.ServerStartupBytes and opts.Priority ~= "Bulk" and rt.Studio then
			Stream.Release(scratch)
			return string.format(
				'%s%s.%s: one record of %d B cannot fit the startup queue (%d B); use Priority = "Bulk" or send it from Net.Server.OnReady',
				Const.Prefix,
				ms.FullName,
				verb,
				bytes,
				Caps.ServerStartupBytes
			)
		end
		local queued = if rt.Realm == "Server"
			then Hold.ServerQueue(rt, target, ms, scratch, 1)
			else Hold.ClientQueue(rt, ms, scratch, 1)
		if not queued then
			Stream.Release(scratch)
			return nil
		end
	elseif opts.Delivery == "Latest" then
		Datagram.WriteLatest(rt, target.Latest, ms, key, scratch, 1)
	else
		Stream.CopyRecord(scratch, 1, targetStream(target, ms), nil, frame)
		if unordered then
			twin(rt, target, scratch, 1, nil)
			ms.Stats.BytesOut += bytes
		end
	end
	Stream.Release(scratch)
	finish(rt, ms, player, laneOf(ms), bytes, ...)
	return nil
end

-- A pre-encoded record has already passed outbound hooks. Only its Latest key is
-- available here.
local broadcastOne: (rt: Runtime, ms: MemberState, codec: Shapes.CompiledCodec, made: Stream?, keyed: any, ...any) -> string?

@native
local function sendChunked(
	rt: Runtime,
	ms: MemberState,
	verb: string,
	player: any,
	codec: Shapes.CompiledCodec,
	array: any,
	broadcast: boolean
): string?
	local n = if type(array) == "table" then #array else nil
	-- An empty array still needs one send. A custom __len can also return an invalid
	-- length.
	if n == nil or n <= 0 or n % 1 ~= 0 then
		return if broadcast
			then broadcastOne(rt, ms, codec, nil, nil, array)
			else sendOne(rt, ms, verb, player, codec, array)
	end
	local budget = if broadcast then Const.Wire.DatagramCheckV else Const.Wire.DatagramCheckU
	for chunk in Datagram.Chunks(codec, array, budget) do
		local err: any
		if broadcast then
			err = broadcastOne(rt, ms, codec, nil, nil, chunk)
		else
			err = sendOne(rt, ms, verb, player, codec, chunk)
		end
		if err ~= nil then
			return err
		end
	end
	return nil
end

@native
local function codecOf(rt: Runtime, ms: MemberState): Shapes.CompiledCodec
	local payload = ms.Record.Payload
	return (if rt.Realm == "Server" then payload.S2C else payload.C2S) :: Shapes.CompiledCodec
end

@native
local function fireGeneral(rt: Runtime, ms: MemberState, player: Shapes.PlayerRef?, ...: any): string?
	local ok, err = precheck(rt, ms, "Fire")
	if not ok then
		return err
	end
	local codec = codecOf(rt, ms)
	if rt.Realm == "Client" then
		if rt.Client and rt.Client.State == "Rejected" then
			Stats.Drop(rt, ms, Drop.Rejected)
			return nil
		end
		if not mirror(rt, ms, planOf(rt, ms)) then
			return nil
		end
	end
	if ms.Record.Options.Chunk then
		return sendChunked(rt, ms, "Fire", player, codec, (...), false)
	end
	return sendOne(rt, ms, "Fire", player, codec, ...)
end

-- Only a Direct route can skip normal routing without side effects.
@native
local function directServer(rt: Runtime, ms: MemberState, player: any): (any, number)
	local session = rt.Sessions[player]
	if session == nil then
		return nil, 0
	end
	local state = session.State
	if not ((state == "Est" or state == "Quarantined") and session.DrainComplete) then
		return nil, 0
	end
	local ds = ms.Define
	local global = ms.GlobalS2C
	if global == nil or session.NotRequired[ds] then
		return nil, 0
	end
	local slot, ps = session.SlotOf[ds], rt.PlayerStates[session.Player]
	if slot == nil or session.Acks[slot] ~= 0 or (ps ~= nil and ps.Holds[ds] ~= nil) then
		return nil, 0
	end
	local ids = session.IdsS2C :: any
	return session, ids.Enc[global] or Ids.Encode(ids, global)
end

local function appendFor(codec: Shapes.CompiledCodec): typeof(Stream.Append)
	local mode = codec._EncodeMode
	return if mode == "Numeric"
		then Stream.AppendNumeric
		elseif mode == "Struct" then Stream.AppendStruct
		else Stream.Append
end

local function armServer(rt: Runtime, ms: MemberState, plan: SendPlan)
	local ds, record, codec, prio, lane, target = ms.Define, ms.Record, plan.Codec, plan.Prio, plan.Lane, plan.Target
	local append = appendFor(codec)
	local stats, sched = ms.Stats, rt.Sched
	local p = rt :: any
	local fast: (...any) -> boolean | string
	fast = @native function(player: any, ...: any): boolean | string
		if p.State == "Stopped" or p._EngineState ~= "Ready" or p._UseOutbound ~= false or ms.Record ~= record then
			if ms.Fast == fast then
				ms.Fast = nil
			end
			return false
		end
		local fires = p._Fires + 1
		-- The face checks Mismatch and the guard above checks outbound hooks.
		if fires >= WATCHDOG_EVERY or p._OwnerFailed or (ds :: any)._Revoked or ACTOR.Value ~= false then
			return false
		end
		local session, wire = directServer(rt, ms, player)
		if session == nil then
			return false
		end
		p._Fires = fires
		-- Inline Stream.BornOf to keep one fewer local on the stack during encoding,
		-- as in Stream's target.
		local status = append(
			session[target] or session.Rel,
			codec,
			wire,
			prio,
			ms,
			if prio == PRIO_LOW then p.Clock.Now() else p.Frame,
			...
		)
		if status ~= nil then
			return invalid(rt, ms, "Fire", player, status, ...) or true
		end
		local bytes = Stream.LastBytes
		stats.Sent += 1
		stats.BytesOut += bytes
		local debugState = p.Debug
		local tap = if debugState ~= nil then debugState.Tap else nil
		if tap ~= nil then
			tap("Out", player, ms, lane, bytes, ...)
		end
		local A = sched.Air
		if A[SERVING] == session then -- same check as markSession
			A[ANSWER] = true
			return true
		end
		if not session._Marked then
			session._Marked = true
			table.insert(sched.Active, session)
		end
		if not sched.Hot then
			sched.Hot = true
			if A[RESTING] then
				Wake.Rise(rt)
			end
		end
		return true
	end
	ms.Fast = fast
end

@native
function Fanout.Fire(rt: Runtime, ms: MemberState, player: Shapes.PlayerRef?, ...: any): string?
	local err = fireGeneral(rt, ms, player, ...)
	local plan = planOf(rt, ms)
	if plan.Direct and ms.Fast == nil and (rt :: any)._UseOutbound == false then
		if rt.Realm == "Client" then
			Armed.Client(rt, ms, plan, appendFor(plan.Codec))
		else
			armServer(rt, ms, plan)
		end
	end
	return err
end
-- Shared sends ----------------------------------------------------------------
-- Encode once and run hooks once. The caller must release the returned scratch
-- stream.
@native
local function encodeOnce(
	rt: Runtime,
	ms: MemberState,
	verb: string,
	codec: Shapes.CompiledCodec,
	...: any
): (Stream?, string?, any?)
	local opts = ms.Record.Options
	local scratch = Stream.Acquire()
	local prio = (PRIO :: any)[opts.Priority] or PRIO.Normal
	local append: typeof(Stream.Append) = if opts.Delivery == "Unordered" then Stream.AppendNumbered else Stream.Append
	local status = append(scratch, codec, ms.GlobalS2C or 0, prio, ms, Stream.BornOf(rt, prio), ...)
	if status ~= nil then
		Stream.Release(scratch)
		return nil, invalid(rt, ms, verb, nil, status, ...), nil
	end
	local field = opts.LatestKey
	local keyed = if field ~= nil and (rt :: any)._UseOutbound then { [field] = latestKey(ms, (...)) } else nil
	if Use.Active(rt) and not Use.Outbound(rt, ms, nil, scratch.N, ...) then
		Stream.Release(scratch)
		Stats.Drop(rt, ms, Drop.UseVeto)
		return nil, nil, nil
	end
	return scratch, nil, keyed
end

@native
local function copyTo(rt: Runtime, ms: MemberState, player: any, scratch: Stream, value: any): string?
	local kind, target, idOrReason = routeServer(rt, ms, player, ms.Record.Options.QueueBeforeReady)
	if kind == "Drop" then
		return idOrReason
	end
	if place(rt, ms, kind, target, idOrReason, scratch, 1, value) then
		markSession(rt, target)
	end
	return nil
end

@native
local function fanTo(
	rt: Runtime,
	ms: MemberState,
	verb: string,
	targets: { any },
	lease: TargetLease?,
	made: Stream?,
	keyed: any,
	...: any
): string?
	local scratch, err = made, nil
	if scratch == nil then
		scratch, err, keyed = encodeOnce(rt, ms, verb, codecOf(rt, ms), ...)
	end
	if scratch == nil then
		if lease ~= nil then
			releaseTargets(lease)
		end
		return err
	end
	local bytes = scratch.N
	local dropped: string?, lost: any = nil, nil
	local value = if made ~= nil or keyed ~= nil then keyed else (...)
	-- Copies to ready players can skip general routing and reuse the shared record's
	-- id length.
	local delivery = ms.Record.Options.Delivery
	local latest, unordered = delivery == "Latest", delivery == "Unordered"
	local skip = Stream.IdLength(scratch, 1)
	local key = if latest then latestKey(ms, value) else nil
	local born = Stream.BornOf(rt, scratch.Prio[1])
	for _, player in targets do
		local session, wire = directServer(rt, ms, player)
		if session ~= nil then
			if latest then
				-- Salting preserves the id length. Later Latest copies replace the id
				-- or drop the record, so none needs the canonical id.
				Stream.WriteVar(scratch.Buf, 0, wire)
				Datagram.WriteLatest(rt, (session :: Shapes.ServerSession).Latest, ms, key, scratch, 1)
			else
				if unordered then
					number(rt, ms, session, scratch, 1)
					-- Send the Unordered copy on the datagram lane too.
					Stream.CopyRange(scratch, 1, skip, session.Dgram, wire, nil, nil, rt.Frame)
				end
				Stream.CopyRange(scratch, 1, skip, targetStream(session, ms), wire, nil, nil, born)
			end
			markSession(rt, session)
			continue
		end
		local reason = copyTo(rt, ms, player, scratch, value)
		if reason ~= nil then
			if dropped ~= nil then
				Stats.DropCopy(rt, ms, dropped, lost)
			end
			dropped, lost = reason, player
		end
	end
	Stream.Release(scratch)
	local reached = #targets
	if lease ~= nil then
		releaseTargets(lease)
	end
	if dropped ~= nil then
		-- Count the send once even when several recipients lose a copy.
		Stats.Drop(rt, ms, dropped, lost)
	end
	if rt.Studio then
		Stats.ListReached(rt, ms, reached)
	end
	if unordered then
		ms.Stats.BytesOut += bytes
	end
	finish(rt, ms, nil, laneOf(ms), bytes, ...)
	return nil
end

-- With Chunk enabled, each chunk is a separate send to the same list of targets, as
-- for Fire and FireAll.
local function sendChunks(rt: Runtime, ms: MemberState, verb: string, targets: { any }, ...: any): string?
	local array = (...)
	local n = if type(array) == "table" then #array else nil
	-- A valid empty array still needs one send.
	if n == nil or n <= 0 or n % 1 ~= 0 then
		return fanTo(rt, ms, verb, targets, nil, nil, nil, ...)
	end
	local err: string? = nil
	for chunk in Datagram.Chunks(codecOf(rt, ms), array, Const.Wire.DatagramCheckU) do
		err = fanTo(rt, ms, verb, targets, nil, nil, nil, chunk)
		if err ~= nil then
			break
		end
	end
	return err
end

local function fanChunks(
	rt: Runtime,
	ms: MemberState,
	verb: string,
	targets: { any },
	lease: TargetLease?,
	_made: Stream?,
	_keyed: any,
	...: any
): string?
	if lease == nil then
		return sendChunks(rt, ms, verb, targets, ...)
	end
	-- Even reading the length can run a metamethod that raises.
	local ok, err = pcall(sendChunks, rt, ms, verb, targets, ...)
	releaseTargets(lease)
	if not ok then
		error(err, 0)
	end
	return err
end

-- Collecting targets can run game code. Release the list before propagating an error.
@native
local function collectTargets(
	collect: (targets: { any }, seen: { [any]: boolean }, ...any) -> (),
	...: any
): TargetLease
	local lease = acquireTargets()
	local ok, err = pcall(collect, lease.Targets, lease.Seen, ...)
	if not ok then
		releaseTargets(lease)
		error(err, 0)
	end
	return lease
end

@native
local function collectList(targets: { any }, seen: { [any]: boolean }, players: { any })
	for _, player in players do
		if not seen[player] then
			seen[player] = true
			table.insert(targets, player)
		end
	end
end

@native
local function collectExcept(targets: { any }, excluded: { [any]: boolean }, rt: Runtime, except: any)
	if type(except) == "table" and not rt.Host.IsPlayer(except) then
		for _, player in except do
			excluded[player] = true
		end
	elseif except ~= nil then
		excluded[except] = true
	end
	for player in rt.Sessions do
		if not excluded[player] then
			table.insert(targets, player)
		end
	end
end

@native
local function collectFilter(targets: { any }, _seen: { [any]: boolean }, rt: Runtime, predicate: (any) -> boolean)
	for player, session in rt.Sessions do
		if session.ReadyFired and predicate(player) then
			table.insert(targets, player)
		end
	end
end

@native
local function wrapBroadcast(Records: any, dst: Stream, scratch: Stream, wire: number, ms: MemberState)
	Records.BroadcastWrap(dst, scratch, 1, wire)
	dst.Member[dst.Count] = ms
	dst.Prio[dst.Count] = scratch.Prio[1]
end

-- Broadcasts ------------------------------------------------------------------
-- Refresh the plan's wire id before writing a broadcast if the salt or canonical id
-- changed.
@native
local function address(plan: SendPlan, global: number, ids: Shapes.SaltTables): ()
	if ids ~= plan.BIds or global ~= plan.BGlobal then
		plan.BWire = (ids :: any).Enc[global] or Ids.Encode(ids, global)
		plan.BIds = ids
		plan.BGlobal = global
	end
end

--- After a frame with one ordinary broadcast, checks whether Stream.Lone can handle
--- the next one. Armed's gate protects the send conditions. Hold.CopiesChanged
--- invalidates the separate check for sessions that need copies.
function Fanout.Arm(rt: Runtime, ms: MemberState): ()
	local r, S, air, plan, gk = rt :: any, rt.Sched, ms.Air, ms.SendPlan, rt.GroupKey
	local gate, A = r._FastGate, S.Air
	if
		air == nil
		or gate == nil
		or plan == nil
		or gk == nil
		or plan.Record ~= ms.Record -- member reloaded or removed since the send
		or plan.BGlobal ~= ms.GlobalS2C
		or plan.BIds ~= gk.Ids -- general routing can leave BWire unchanged
	then
		return
	end
	local candidates = if plan.Stage then S.StageCache[ms.Define] else nil
	air[STAGED] = if not plan.Stage or (candidates ~= nil and #candidates == 0) then A[STAGES] else false
	if air[TRIED] == gate then
		return
	end
	air[TRIED] = gate
	air[STATE] = SHUT
	if
		not plan.Broadcast
		or plan.Prio == PRIO_LOW -- age checked at seal time
		or rt.State == "Stopped"
		or r._EngineState ~= "Ready"
		or rt.EditMode
		or r.Debug.Tap ~= nil
		or ACTOR.Value ~= false
	then
		return
	end
	air[GATE] = gate
	air[SEND], air[PLAN], air[STREAM], air[ENCODE] = Stream.Lone, plan, S.BStream, plan.Codec.Encode
	air[BOOLS] = plan.Codec._EncodeMode == "Bools"
	air[ID], air[GLOBAL] = plan.BWire, if plan.BGlobal < 0x80 then 1 else 2
	air[OFF], air[STATS] = rt.Profile.Mode == Const.Mode.Off, ms.Stats
	air[SINCE], air[SUM] = air[SINCE] or -1, air[SUM] or 0
	air[STATE] = A
end

-- After Stream.AppendB succeeds, stage canonical copies only for sessions that must
-- wait and count canonical bytes. Return the error text on failure or nil on success.
@native
local function broadcasted(
	rt: Runtime,
	ms: MemberState,
	plan: SendPlan,
	status: number?,
	bodyLen: number,
	s: Stream,
	...: any
): string?
	if status ~= nil then
		return invalid(rt, ms, "FireAll", nil, status, ...)
	end
	local S = rt.Sched
	local global = plan.BGlobal :: number
	local ordinal = S.BAppended + 1
	S.BAppended = ordinal
	if plan.Stage then
		local candidates = S.StageCache[ms.Define]
		if candidates == nil or #candidates > 0 then
			local scratch = Stream.Acquire()
			local skip = (if plan.BWire < 0x80 then 1 else 2) + plan.BHead
			Stream.CopyRange(s, s.Count, skip, scratch, global, nil, nil, rt.Frame)
			Hold.StageBroadcast(rt, scratch, 1, ordinal)
			Stream.Release(scratch)
		end
	end
	local bytes = (if global < 0x80 then 1 else 2) + bodyLen
	noteBroadcast(S, plan, bytes)
	local stats = ms.Stats
	stats.Sent += 1
	stats.BytesOut += bytes
	local debugState: any = rt.Debug
	local tap: ((...any) -> ())? = if debugState ~= nil then debugState.Tap else nil
	if tap ~= nil then
		tap("Out", nil, ms, "B", bytes, ...)
	end
	S.Hot = true
	if S.Air[RESTING] then
		Wake.Rise(rt)
	end
	return nil
end

@native
local function broadcastDirect(
	rt: Runtime,
	ms: MemberState,
	plan: SendPlan,
	global: number,
	ids: Shapes.SaltTables,
	...: any
): string?
	address(plan, global, ids)
	local S = rt.Sched
	local A = S.Air
	local status, bodyLen, s = Stream.AppendB(if A[OPEN] or A[LONE] then Stream.ShutB(S) else S.BStream, plan, ...)
	return broadcasted(rt, ms, plan, status, bodyLen, s, ...)
end

-- FireAll sends one Latest or Unreliable record on the V lane.
@native
local function vDirect(
	rt: Runtime,
	ms: MemberState,
	plan: SendPlan,
	global: number,
	ids: Shapes.SaltTables,
	...: any
): string?
	local wire = plan.BWire
	if ids ~= plan.BIds or global ~= plan.BGlobal then
		wire = (ids :: any).Enc[global] or Ids.Encode(ids, global)
		plan.BIds, plan.BGlobal, plan.BWire = ids, global, wire
	end
	local S = rt.Sched
	local codec = plan.Codec
	local bytes: number
	local latest = plan.Latest
	local len = if latest
			and codec._EncodeMode == "Struct"
			and (rt :: any)._UseOutbound == false
			and Stream.Encoding() < Stream.MaxNested
		then Datagram.WriteStructB(rt, S.VLatest, ms, codec, wire, (...))
		else nil
	if len ~= nil then
		bytes = len - 1
	elseif not latest then
		local s = S.VStream
		local status: any, bodyLen: number = false, 0
		if codec._EncodeMode == "Struct" then
			status, bodyLen = Stream.AppendStructB(s, codec, wire, plan.Prio, ms, Stream.BornOf(rt, plan.Prio), (...))
		end
		if status ~= nil then
			-- A converter or metatable can send or install a hook mid-write. Only
			-- encode in place when no game code can run.
			if not Stream.InPlaceB(s, plan, ...) then
				return broadcastOne(rt, ms, codec, nil, nil, ...)
			end
			status, bodyLen = Stream.AppendB(s, plan, ...)
			if status ~= nil then
				return invalid(rt, ms, "FireAll", nil, status, ...)
			end
		end
		bytes = (if global < 0x80 then 1 else 2) + bodyLen
	else
		local w = Stream.Acquire()
		local status: any, bodyLen: number = false, 0
		if codec._EncodeMode == "Struct" then
			status, bodyLen = Stream.AppendStructB(w, codec, wire, plan.Prio, ms, rt.Frame, (...))
		end
		if status ~= nil then
			status, bodyLen = Stream.AppendB(w, plan, ...)
			if status ~= nil then
				Stream.Release(w)
				return invalid(rt, ms, "FireAll", nil, status, ...)
			end
		end
		bytes = (if global < 0x80 then 1 else 2) + bodyLen
		local key = latestKey(ms, (...))
		-- Encoding can install an outbound hook. Give it the same veto as in
		-- encodeOnce.
		if (rt :: any)._UseOutbound ~= false and not Use.Outbound(rt, ms, nil, bytes, ...) then
			Stream.Release(w)
			Stats.Drop(rt, ms, Drop.UseVeto)
			return nil
		end
		Datagram.WriteLatest(rt, S.VLatest, ms, key, w, w.Count)
		Stream.Release(w)
	end
	noteBroadcast(S, plan, bytes)
	local stats = ms.Stats
	stats.Sent += 1
	stats.BytesOut += bytes
	local debugState: any = rt.Debug
	local tap: ((...any) -> ())? = if debugState ~= nil then debugState.Tap else nil
	if tap ~= nil then
		tap("Out", nil, ms, "V", bytes, ...)
	end
	S.Hot = true
	if S.Air[RESTING] then
		Wake.Rise(rt)
	end
	return nil
end

--- Returns the number of initial FireAllEach values queued as rows. FireAllEach sends
--- the rest individually.
@native
function Fanout.Rows(rt: Runtime, ms: MemberState, values: { any }, n: number): number
	local plan = planOf(rt, ms)
	local rows = plan.Rows
	if rows == nil then
		-- Slots from before a rebind may retain different Priority and Refresh
		-- settings.
		rows = plan.VAll
			and not (ms :: any)._Rebound
			and ms.Record.Options.Refresh == nil
			and (not plan.Latest or ms.Record.Options.LatestKey ~= nil)
			and (require :: any)(script.Parent.Parent.Codec.Rows).Of(plan.Codec, ms.Record.Options.LatestKey)
		plan.Rows = rows
	end
	local global, gk = ms.GlobalS2C, rt.GroupKey
	local ids = if gk ~= nil then gk.Ids else nil
	local debugState: any = rt.Debug
	-- A tap runs game code between sends, so each value needs its own FireAll.
	if
		not rows
		or global == nil
		or ids == nil
		or not sendReady(rt, ms.Define)
		or (debugState ~= nil and debugState.Tap ~= nil)
		or getmetatable(values :: any) ~= nil
		or Stream.Encoding() >= Stream.MaxNested
	then
		return 0
	end
	local wire = (ids :: any).Enc[global] or Ids.Encode(ids, global)
	local S = rt.Sched
	if plan.Latest then
		n = Datagram.WriteRows(rt, S.VLatest, ms, rows, wire, values, n)
	else
		local s = S.VStream
		n = Stream.AppendRows(s, rows, wire, plan.Prio, ms, Stream.BornOf(rt, plan.Prio), values, n)
		if n > 0 then
			S.Datagram.Runs[s.Count] = n
		end
	end
	if n > 0 then
		-- Count the id and body of each record as FireAll does.
		local total = n * ((if global < 0x80 then 1 else 2) + rows.Size)
		noteBroadcast(S, plan, total)
		local stats = ms.Stats
		stats.Sent += n
		stats.BytesOut += total
		Wake.MarkHot(rt)
	end
	return n
end

--- Processes consecutive Latest structs while their encoders run no game code.
--- Returns the first index left for FireAll.
@native
function Fanout.LatestRun(rt: Runtime, ms: MemberState, values: { any }, i: number, n: number): number
	local plan = planOf(rt, ms)
	local global, gk = ms.GlobalS2C, rt.GroupKey
	local ids = if gk ~= nil then gk.Ids else nil
	local codec = plan.Codec
	local debugState: any = rt.Debug
	if
		not (plan.VAll and plan.Latest)
		or codec._EncodeMode ~= "Struct"
		or global == nil
		or ids == nil
		or not sendReady(rt, ms.Define)
		or (debugState ~= nil and debugState.Tap ~= nil)
		or Stream.Encoding() >= Stream.MaxNested
	then
		return i
	end
	local wire = (ids :: any).Enc[global] or Ids.Encode(ids, global)
	local S = rt.Sched
	local first = i
	local w = Stream.Acquire()
	local bytes
	i, bytes = Datagram.WriteRun(rt, S.VLatest, ms, w, codec, wire, values, i, n)
	Stream.Release(w)
	if i > first then
		-- FireAll omits the length byte per record. Salting keeps the id in the same
		-- pool and preserves its width.
		local total = bytes - (i - first)
		noteBroadcast(S, plan, total)
		local stats = ms.Stats
		stats.Sent += i - first
		stats.BytesOut += total
		Wake.MarkHot(rt)
	end
	return i
end

-- Arm FireAll once ordinary routing establishes its send plan.
local function arm(rt: Runtime, ms: MemberState, plan: SendPlan)
	if plan.Record == ms.Record and not rt.EditMode and rt.Realm == "Server" then
		plan.Append = appendFor(plan.Codec)
		ms.FastAll = plan
	end
end

Fanout.CopyTo = copyTo
Fanout.Invalid = invalid
Fanout.Address = address
Fanout.Broadcasted = broadcasted
Fanout.VDirect = vDirect
Fanout.UnicastRateAdvisory = Stats.UnicastRateAdvisory

local fireAllGeneral: (rt: Runtime, ms: MemberState, ...any) -> string?

@native
function Fanout.FireAll(rt: Runtime, ms: MemberState, ...: any): string?
	local plan = planOf(rt, ms)
	if (plan.Broadcast or plan.VAll) and sendReady(rt, ms.Define) then
		local global = ms.GlobalS2C
		local gk = rt.GroupKey
		local ids = if gk ~= nil then gk.Ids else nil
		if global ~= nil and ids ~= nil then
			if plan.VAll then
				local err = vDirect(rt, ms, plan, global, ids, ...)
				if ms.FastAll == nil and (rt :: any)._UseOutbound == false then
					arm(rt, ms, plan)
				end
				return err
			end
			local err = broadcastDirect(rt, ms, plan, global, ids, ...)
			if ms.FastAll == nil and (rt :: any)._UseOutbound == false then
				arm(rt, ms, plan)
			end
			return err
		end
	end
	local err = fireAllGeneral(rt, ms, ...)
	if ms.FastAll == nil and (plan.UnicastAll or plan.Broadcast) and (rt :: any)._UseOutbound == false then
		arm(rt, ms, plan)
	end
	return err
end

@native
function fireAllGeneral(rt: Runtime, ms: MemberState, ...: any): string?
	local ok, err = precheck(rt, ms, "FireAll")
	if not ok then
		return err
	end
	local opts = ms.Record.Options
	local codec = codecOf(rt, ms)
	local reliable = opts.Delivery == "Reliable"
	if opts.Chunk and not reliable then
		return sendChunked(rt, ms, "FireAll", nil, codec, (...), true)
	end
	return broadcastOne(rt, ms, codec, nil, nil, ...)
end

@native
function broadcastOne(
	rt: Runtime,
	ms: MemberState,
	codec: Shapes.CompiledCodec,
	made: Stream?,
	keyed: any,
	...: any
): string?
	local opts = ms.Record.Options
	local value = if made ~= nil or keyed ~= nil then keyed else (...)
	local reliable = opts.Delivery == "Reliable"
	local maxSize = codec.Size.MaxSize
	-- Broadcasts expose plaintext to every client, so Granted defines need individual
	-- copies.
	local ds = ms.Define
	local granted = ds.Record.Audience == "Granted"
	local unordered = opts.Delivery == "Unordered"
	local unicast = granted
		or unordered
		or reliable
			and (opts.Broadcast == "Never" or (opts.Priority ~= "Bulk" and opts.Broadcast == "Auto" and maxSize ~= nil and maxSize <= AUTO_MAX))
	if unicast then
		if not granted and not unordered then
			Stats.UnicastRateAdvisory(rt, ms)
		end
		local scratch, encodeErr = made, nil
		if scratch == nil then
			scratch, encodeErr, keyed = encodeOnce(rt, ms, "FireAll", codec, ...)
			value = keyed or value
		end
		if scratch == nil then
			return encodeErr
		end
		local bytes = scratch.N
		local dropped: string?, lost: any = nil, nil
		for player in rt.Sessions do
			-- Players who never had the grant or lost it are outside the audience.
			-- Skipping them does not count as a drop.
			if granted and not Registry.Visible(rt, player, ds) then
				continue
			end
			local reason = copyTo(rt, ms, player, scratch, value)
			if reason ~= nil and reason ~= Drop.PreHandshake then
				if dropped ~= nil then
					Stats.DropCopy(rt, ms, dropped, lost)
				end
				dropped, lost = reason, player
			end
		end
		Stream.Release(scratch)
		if dropped ~= nil then
			Stats.Drop(rt, ms, dropped, lost)
		end
		if unordered then
			ms.Stats.BytesOut += bytes
		end
		finish(rt, ms, nil, laneOf(ms), bytes, ...)
		return nil
	end
	if ms.GlobalS2C == nil then
		if made ~= nil then
			Stream.Release(made)
		end
		return nil
	end
	local scratch, encodeErr = made, nil
	if scratch == nil then
		scratch, encodeErr, keyed = encodeOnce(rt, ms, "FireAll", codec, ...)
		value = keyed or value
	end
	if scratch == nil then
		return encodeErr
	end
	local S = rt.Sched
	local Records = sibling("Records")
	local GroupKey = sibling("GroupKey")
	local wire = Ids.Encode(GroupKey.BroadcastIds(rt), ms.GlobalS2C :: number)
	local bytes = scratch.N
	local lane: Shapes.Lane
	if reliable then
		lane = "B"
		wrapBroadcast(Records, Stream.Target(Stream.ShutB(S)), scratch, wire, ms)
		S.BAppended += 1
		if opts.QueueBeforeReady and not ms.Define.Record.Lazy then
			-- Stage copies here to preserve fire order with unicast records.
			Hold.StageBroadcast(rt, scratch, 1, S.BAppended)
		end
	elseif opts.Delivery == "Unreliable" then
		lane = "V"
		wrapBroadcast(Records, S.VStream, scratch, wire, ms)
	else
		lane = "V"
		-- Key lookup can run game code. Read it before acquiring the scratch stream.
		local key = latestKey(ms, value)
		local w = Stream.Acquire()
		wrapBroadcast(Records, w, scratch, wire, ms)
		Datagram.WriteLatest(rt, S.VLatest, ms, key, w, 1)
		Stream.Release(w)
	end
	Stream.Release(scratch)
	noteBroadcast(S, planOf(rt, ms), bytes)
	finish(rt, ms, nil, lane, bytes, ...)
	return nil
end

@native
function Fanout.FireList(rt: Runtime, ms: MemberState, players: { Shapes.PlayerRef }, ...: any): string?
	local ok, err = precheck(rt, ms, "FireList")
	if not ok then
		return err
	end
	if type(players) ~= "table" then
		return Const.Prefix .. ms.FullName .. ".FireList: expected a list of players, got " .. typeof(players)
	end
	local lease = collectTargets(collectList, players)
	if rt.Studio then
		Stats.NoPlayers(rt, ms, "FireList", lease.Seen, players)
	end
	local fan = if ms.Record.Options.Chunk then fanChunks else fanTo
	return fan(rt, ms, "FireList", lease.Targets, lease, nil, nil, ...)
end

@native
function Fanout.FireExcept(rt: Runtime, ms: MemberState, except: any, ...: any): string?
	local ok, err = precheck(rt, ms, "FireExcept")
	if not ok then
		return err
	end
	local lease = collectTargets(collectExcept, rt, except)
	if rt.Studio then
		Stats.NoPlayers(rt, ms, "FireExcept", lease.Seen, except)
	end
	local fan = if ms.Record.Options.Chunk then fanChunks else fanTo
	return fan(rt, ms, "FireExcept", lease.Targets, lease, nil, nil, ...)
end

@native
function Fanout.FireFilter(
	rt: Runtime,
	ms: MemberState,
	predicate: (player: Shapes.PlayerRef) -> boolean,
	...: any
): string?
	local ok, err = precheck(rt, ms, "FireFilter")
	if not ok then
		return err
	end
	if type(predicate) ~= "function" then
		return Const.Prefix .. ms.FullName .. ".FireFilter: expected a predicate function, got " .. typeof(predicate)
	end
	-- A predicate can raise, so collect recipients before acquiring a scratch stream.
	local lease = collectTargets(collectFilter, rt, predicate)
	local fan = if ms.Record.Options.Chunk then fanChunks else fanTo
	return fan(rt, ms, "FireFilter", lease.Targets, lease, nil, nil, ...)
end

@native
function Fanout.FireGroup(rt: Runtime, ms: MemberState, group: any, ...: any): string?
	local ok, err = precheck(rt, ms, "FireGroup")
	if not ok then
		return err
	end
	if not Groups.IsGroup(group) then
		return Const.Prefix .. ms.FullName .. ".FireGroup: expected a Net.Group, got " .. typeof(group)
	end
	local fan = if ms.Record.Options.Chunk then fanChunks else fanTo
	return fan(rt, ms, "FireGroup", Groups.Members(group), nil, nil, nil, ...)
end

--- Routes an encoded record through its verb and releases the scratch stream. Its id
--- is canonical on the server and zero on the client. Taps have no original values.
function Fanout.Encoded(rt: Runtime, ms: MemberState, verb: string, target: any, scratch: Stream, keyed: any): string?
	local ok, err = precheck(rt, ms, verb)
	if ok and rt.Realm == "Client" then
		if rt.Client and rt.Client.State == "Rejected" then
			Stats.Drop(rt, ms, Drop.Rejected)
			ok = false
		else
			ok = mirror(rt, ms, planOf(rt, ms))
		end
	end
	if not ok then
		Stream.Release(scratch)
		return err
	elseif verb == "FireAll" then
		return broadcastOne(rt, ms, codecOf(rt, ms), scratch, keyed)
	elseif verb == "FireGroup" then
		return fanTo(rt, ms, verb, Groups.Members(target), nil, scratch, keyed)
	elseif verb ~= "Fire" then
		local lease = if verb == "FireList"
			then collectTargets(collectList, target)
			else collectTargets(collectExcept, rt, target)
		return fanTo(rt, ms, verb, lease.Targets, lease, scratch, keyed)
	end
	local player = target
	local kind, routed, idOrReason = Fanout.Route(rt, ms, player, ms.Record.Options.QueueBeforeReady)
	local bytes = scratch.N
	if kind == "Drop" then
		if idOrReason ~= nil then
			Stats.Drop(rt, ms, idOrReason, player)
		end
	elseif place(rt, ms, kind, routed, idOrReason, scratch, 1, keyed) then
		if kind == "Direct" then
			local canonical = if player ~= nil then ms.GlobalS2C or 0 else 0
			bytes += (if idOrReason < 0x80 then 1 else 2) - (if canonical < 0x80 then 1 else 2)
			if ms.Record.Options.Delivery == "Unordered" then
				ms.Stats.BytesOut += bytes
			end
		end
		finish(rt, ms, player, laneOf(ms), bytes)
	end
	Stream.Release(scratch)
	return nil
end

return Fanout
