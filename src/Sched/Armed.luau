--!optimize 2
--!strict
-- An ordinary client send can arm a faster send for the same member. Bump changes the
-- runtime's epoch and disarms every member. Outbound hooks and a failed owner keep the
-- gate closed.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Env = require(script.Parent.Parent.Core.Env)
local Ops = require(script.Parent.Parent.Codec.Ops)
local Tab = require(script.Parent.Tab)
local Wake = require(script.Parent.Wake)

type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState
type Stream = Shapes.Stream

local ACTOR = Env.ActorState
local WATCHDOG_EVERY = Defaults.Caps.WatchdogEveryFires
local U8, U16, F32 = Ops.U8, Ops.U16, Ops.F32
local ATOM = -1 -- other fixed-size values checked by Codec/Arity.Atom
local NEW, CALMFRAME, LASTMS = 14, 16, 77 -- Tab.Slots

local Armed = {}

local function numberOp(op: number): boolean
	return op == U8 or op == U16 or op == F32
end

function Armed.Open(rt: Runtime): ()
	local p = rt :: any
	Tab.Close(rt)
	if rt.Tab ~= nil then
		-- The flush thread must check the new session state first.
		rt.Tab[CALMFRAME], rt.Tab[LASTMS] = 0, false
	end
	p._FastGate = if p._UseOutbound or p._OwnerFailed then nil else p._FastEpoch
end

function Armed.Bump(rt: Runtime): ()
	(rt :: any)._FastEpoch = {}
	Armed.Open(rt)
end

-- Match Bucket.Take so a declined send leaves the same balance for the fallback.
local function refill(bucket: any, t: number): number
	local tokens = bucket.Tokens
	if t > bucket.Last then
		tokens += (t - bucket.Last) * bucket.Rate
		local cap = bucket.Cap
		if tokens > cap then
			tokens = cap
		end
		bucket.Tokens = tokens
		bucket.Last = t
	end
	return tokens
end

local Stream: any, Bucket: any, Ids: any, Datagram: any, invalid: any

--- Arms ms.Fast for any value after an ordinary send. For a fixed-size codec without
--- refs, ms._Direct also lets Fire write the record itself. A declined send must leave
--- the mirror tokens unspent.
function Armed.Client(rt: Runtime, ms: MemberState, plan: any, append: any): ()
	if Stream == nil then
		-- Use, Lifecycle and Registry require Armed, so load these on first use.
		local root, load = script.Parent.Parent, require :: any
		Stream, Bucket, Ids = load(root.Sched.Stream), load(root.Gate.Bucket), load(root.Wire.Ids)
		Datagram, invalid = load(root.Sched.Datagram), load(root.Sched.Fanout).Invalid
	end
	local p = rt :: any
	local cs = rt.Client
	local ds = ms.Define
	local global = ms.GlobalC2S
	local rate = ms.RateBucket
	local gate = p._FastGate
	-- Each condition must hold until Bump or Open closes the gate, or the send must
	-- check it again.
	if
		gate == nil
		or p.State == "Stopped"
		or rt.EditMode
		or p._EngineState ~= "Ready"
		or p._UseOutbound ~= false
		or p._OwnerFailed
		or rt.Members[ms.Record] ~= ms
		or ds.Mismatch
		or (ds :: any)._Revoked
		or not ds.Acked
		or cs == nil
		or (cs.State ~= "Keyed" and cs.State ~= "Ready")
		or cs.IdsC2S == nil
		or cs.Mirror == nil
		or global == nil
		or (plan.RateLimit ~= nil and rate == nil)
	then
		return
	end
	local ids = cs.IdsC2S :: any
	local wire = ids.Enc[global] or Ids.Encode(ids, global)
	local s: Stream = (cs :: any)[plan.Target] or cs.Rel
	local codec, prio, lane, cost = plan.Codec, plan.Prio, plan.Lane, plan.Cost
	local latest = plan.Latest
	local numeric = append ~= Stream.Append and not latest
	local atom = not latest and codec._EncodeMode == "Plain" and Stream.Checked(codec) or nil
	local body = if numeric or atom then codec.Size.Fixed else nil
	local packs = body ~= nil and body > 0 and s == cs.Rel
	local events = (cs.Mirror :: any).Events
	local stats, sched, dbg = ms.Stats, rt.Sched, p.Debug
	-- Skip the per-send check on hosts that never resimulate.
	local host = if rt.Host.NeverResimulates then nil else rt.Host
	local T = rt.Tab :: Shapes.Tab
	local fast: (...any) -> boolean | string
	fast = @native function(...: any): boolean | string
		-- selene: allow(shadowing) -- the interpreter loads an upvalue at every use: these are read several times
		local p, rate = p, rate
		if p._FastGate ~= gate then
			-- A recovered owner reopens the gate in the same epoch, so leave the send
			-- armed.
			if (p._FastEpoch ~= gate or p._UseOutbound ~= false) and ms.Fast == fast then
				ms.Fast = nil
				(ms :: any)._Direct = nil
			end
			return false
		end
		local fires = p._Fires + 1
		if fires >= WATCHDOG_EVERY then
			return false
		end
		-- A handler's new thread has only 40 stack slots for the append and its calls.
		-- End the scope of temporary locals before the append.
		do
			local actor = ACTOR.Value
			if actor == nil then
				actor = Env.InActor()
			end
			if actor or (host ~= nil and host.IsResimulating()) then
				return false
			end
		end
		if latest then
			-- Fanout.MirrorLatest charges the buckets when the record leaves.
			local len = if Stream.Encoding() < Stream.MaxNested
				then Datagram.WriteStructB(rt, cs.Latest, ms, codec, wire, (...), true)
				else nil
			if len == nil then
				return false
			end
			p._Fires = fires
			stats.Sent += 1
			stats.BytesOut += len :: number
			if dbg.Tap ~= nil then
				dbg.Tap("Out", nil, ms, lane, len, ...)
			end
			if not sched.Dirty then
				Wake.MarkDirty(rt)
			end
			return true
		end
		do
			local t = p.FrameNow
			if t <= 0 then
				t = rt.Clock.Now()
			end
			if rate ~= nil then
				local tokens = refill(rate, t)
				if tokens >= 1 then
					rate.Tokens = tokens - 1
				elseif not Bucket.Take(rate, 1, t) then
					return false
				end
			end
			local tokens = refill(events, t)
			if tokens >= cost then
				events.Tokens = tokens - cost
			elseif not Bucket.Take(events, cost, t) then
				if rate ~= nil then
					Bucket.Refund(rate, 1)
				end
				return false
			end
		end
		p._Fires = fires
		local status
		if packs then
			local a, b = ...
			status = Stream.AppendPacked(s, codec, wire, body, prio, ms, p.Frame, a, b)
		elseif numeric then
			local a, b = ...
			status = append(s, codec, wire, prio, ms, p.Frame, a, b)
		else
			status = append(s, codec, wire, prio, ms, p.Frame, ...)
		end
		if status ~= nil then
			return invalid(rt, ms, "Fire", nil, status, ...) or true
		end
		local bytes = Stream.LastBytes
		stats.Sent += 1
		stats.BytesOut += bytes
		local tap = dbg.Tap
		if tap ~= nil then
			tap("Out", nil, ms, lane, bytes, ...)
		end
		if s == cs.Rel then
			-- The next Heartbeat can decide whether to flush from this flag alone.
			T[NEW] = true
		else
			Wake.MarkDirty(rt)
		end
		return true
	end
	ms.Fast = fast
	local direct: { any }? = nil
	if body ~= nil then
		local P = codec.Private.Plan
		local struct = codec._EncodeMode == "Struct"
		local ops, keys = P.Ops, nil
		local op1, op2 = 0, 0
		if atom then
			op1 = ATOM
		elseif not struct then
			op1, op2 = if codec.Tuple then ops[1] else P.Op, if codec.Arity == 2 then ops[2] else 0
		elseif P.NFlags == 0 and P.N <= 2 and numberOp(ops[1]) and (P.N == 1 or numberOp(ops[2])) then
			-- Fire can write one or two numeric fields in order as tuple arguments.
			op1, op2, keys = ops[1], if P.N == 2 then ops[2] else 0, P.Keys
		end
		local write = atom or if op1 == 0 then Stream.Checked(codec) else nil
		if op1 ~= 0 or write and P.Block == body then
			local idLen = if wire < 0x80 then 1 else 2
			-- Faces reads these slots by number.
			-- [1] gate [2] stream [3] rate [4] events [5] scheduler [6] stats
			-- [7] debug [8] Stream.Clear [9] Stream.Busy [10] struct or atom writer
			-- [11] wire id [12] id bytes [13] body bytes [14] record bytes
			-- [15] cost [16] priority [17] packs (nil outside Rel)
			-- [18, 19] argument or field ops [20, 21] field keys
			-- [22] encoded id [23] Stream.Materialize
			direct = {
				gate,
				s,
				rate,
				events,
				sched,
				stats,
				dbg,
				Stream.Clear,
				Stream.Busy,
				write,
				wire,
				idLen,
				body,
				idLen + body,
				cost,
				prio,
				if s == cs.Rel then packs else nil,
				op1,
				op2,
				if keys ~= nil then keys[1] else nil,
				if keys ~= nil then keys[2] else nil,
				if idLen == 1 then wire else wire % 0x80 + 0x80 + wire // 0x80 * 256,
				Stream.Materialize,
			}
		end
	end
	(ms :: any)._Direct = direct
end

return Armed
