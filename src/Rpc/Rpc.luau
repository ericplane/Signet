--!optimize 2
--!strict
-- Calls in both directions use reliable records. Replies share the event queue and
-- settle pending calls in wire order under the keys that carried the request.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Types = require(script.Parent.Parent.Types)
local Const = require(script.Parent.Parent.Core.Const)
local Raise = require(script.Parent.Parent.Core.Raise)
local Signal = require(script.Parent.Parent.Core.Signal)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Log = require(script.Parent.Parent.Features.Log)
local Stats = require(script.Parent.Parent.Features.Stats)
local Use = require(script.Parent.Parent.Features.Use)
local Ids = require(script.Parent.Parent.Wire.Ids)
local Bucket = require(script.Parent.Parent.Gate.Bucket)
local Stream = require(script.Parent.Parent.Sched.Stream)
local Fanout = require(script.Parent.Parent.Sched.Fanout)
local Hold = require(script.Parent.Parent.Sched.Hold)
local Dispatch = require(script.Parent.Parent.Sched.Dispatch)
local Tab = require(script.Parent.Parent.Sched.Tab)
local Wake = require(script.Parent.Parent.Sched.Wake)
local Failure = require(script.Parent.Failure)
local Idempotency = require(script.Parent.Idempotency)

type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState
type PendingCall = Shapes.PendingCall
type InboundCall = Shapes.InboundCall

local Caps = Defaults.Caps
local RPC = Const.Rpc
local STATUS = Const.Status
local RESULT = Const.InvokeResult
local DETAIL_MAX = 1024
local CORR_POOL = Const.Wire.CorrPool
local CORR_SPILL = 0x1FFFFF -- three varint bytes

local modRecords: any = nil
local function recordsMod(): any
	if modRecords == nil then
		modRecords = (require :: any)(script.Parent.Parent.Wire.Records)
	end
	return modRecords
end

-- Allow four extra bytes for a string or buffer length prefix in a 64-byte reply.
local REPLY_SCRATCH = 68
local replyBuf = buffer.create(REPLY_SCRATCH)
local replyScratch: any =
	{ Buf = replyBuf, Cap = REPLY_SCRATCH, Heap = 0, GenericLeft = Stream.Ceiling, RefN = 0, Refs = {} }

local loaded, load = Lazy.Loaded, Lazy.Load
local function sibling(name: Lazy.Name): any
	return loaded[name] or load(name)
end

local Rpc = {}

type Waiting = {
	Ms: MemberState,
	Player: any,
	Call: InboundCall,
	Record: Shapes.IdemRecord?,
	Args: { any },
	Argc: number,
	Expires: number,
	Tickets: any, -- returned if no handler runs
}

type RpcState = {
	Waiting: { Waiting },
	ClientIn: { [number]: InboundCall },
	Disowned: number, -- last negative id assigned by disown
	Silence: { [any]: { Count: number, Last: number } },
	Earliest: number,
	IdemAt: number,
	-- Sweep needs only sessions with outbound calls, tables of inbound calls and
	-- players with cached idempotency records.
	Out: { [any]: true },
	In: { [{ [number]: InboundCall }]: Shapes.PlayerState | false },
	Idem: { [Shapes.PlayerState]: true },
	Free: { InboundCall },
	PingedAt: number, -- last ping sample for the transport allowance
	Allowance: number,
}

local FREE_MAX = 16
local ASK_MOST = 256 -- maximum request bytes for ask

function Rpc.Init(rt: Runtime): ()
	local state: RpcState = {
		Waiting = {},
		ClientIn = {},
		Disowned = 0,
		Silence = {},
		Earliest = math.huge,
		IdemAt = 0,
		Out = {},
		In = {},
		Idem = {},
		Free = {},
		PingedAt = -math.huge,
		Allowance = 0,
	}
	rt.Rpc = state
end

local function stateOf(rt: Runtime): RpcState
	return rt.Rpc
end

local function soonest(rt: Runtime, at: number)
	local state = stateOf(rt)
	if at < state.Earliest then
		state.Earliest = at
		Wake.At(rt, at)
	end
end

Rpc.Failure = Failure.New
Rpc.IsFailure = Failure.Is

local TokenMethods = {}
TokenMethods.__index = TokenMethods

local settleCancelled: (rt: Runtime, pending: PendingCall) -> ()

function TokenMethods.Cancel(self: any)
	if not Rpc.IsToken(self) then
		error("Signet: call Cancel with a colon: token:Cancel()", 2)
	end
	if self.Cancelled then
		return
	end
	self.Cancelled = true
	local calls = self._Calls
	self._Calls = {}
	-- A resumed caller can flush immediately. Remove all unsent requests for this token
	-- before waking anyone.
	local wake = {}
	for pending, rt in calls do
		local thread = pending.Thread
		if thread ~= nil then
			wake[thread] = rt.Scheduler
			pending.Thread = nil
		end
		settleCancelled(rt, pending)
	end
	for thread, scheduler in wake do
		if coroutine.status(thread) == "suspended" then
			scheduler.Spawn(thread)
		end
	end
end

function Rpc.NewCancelToken(): Types.CancelToken
	local token = setmetatable({ Cancelled = false, _Calls = {} }, TokenMethods)
	return (token :: any) :: Types.CancelToken
end

function Rpc.IsToken(value: any): boolean
	return type(value) == "table" and getmetatable(value) == TokenMethods
end
local RPC_FIELD = table.freeze({
	[RPC.Ok] = "Ok",
	[RPC.Busy] = "Busy",
	[RPC.NoHandler] = "NoHandler",
	[RPC.Rejected] = "Rejected",
	[RPC.Closing] = "Disconnected",
	[RPC.Timeout] = "Timeout",
	[RPC.Disconnected] = "Disconnected",
})

local function countRpc(ms: MemberState, status: number)
	local field = RPC_FIELD[status] or "Err"
	local rpcStats = ms.Stats.Rpc
	rpcStats[field] = (rpcStats[field] or 0) + 1
end

local function ownerCounts(owner: any): { [any]: number }
	local per = owner._RpcPer
	if per == nil then
		per = {}
		owner._RpcPer = per
		owner._RpcCount = 0
	end
	return per
end

-- A reply proves the callee released the correlation id. A local timeout cannot prove
-- that because the callee starts its clock on receipt.
local function freeCorr(owner: any, pending: PendingCall, answered: boolean)
	local corr = pending.Corr
	if corr > CORR_POOL then
		return
	elseif answered then
		table.insert(owner._Free, corr)
	else
		owner._Held[corr] = true
	end
end

local function lateReply(owner: any, corr: number)
	local held = owner._Held
	if held ~= nil and held[corr] then
		held[corr] = nil
		table.insert(owner._Free, corr)
	end
end

-- A reply can settle a call only while that call still owns the slot.
local function settle(
	rt: Runtime,
	pending: PendingCall,
	status: number,
	value: any,
	detail: string?,
	answered: boolean?
): boolean
	if pending.Settled then
		return false
	end
	pending.Settled = true
	pending.Status = status
	pending.Value = value
	pending.Detail = detail
	if status ~= RPC.Ok then
		pending.Error = (Const.RpcError :: any)[status] or "HandlerError"
	end
	local owner = (pending :: any)._Owner
	if owner ~= nil then
		local out = owner.RpcOut
		if out ~= nil and out[pending.Corr] == pending then
			out[pending.Corr] = nil
			freeCorr(owner, pending, answered == true)
		end
		local per = ownerCounts(owner)
		local ms = pending.Member
		per[ms] = math.max(0, (per[ms] or 1) - 1)
		owner._RpcCount = math.max(0, owner._RpcCount - 1)
	end
	local token: any = pending.Cancel
	if token ~= nil and token._Calls ~= nil then
		token._Calls[pending] = nil
	end
	countRpc(pending.Member, status)
	if status == RPC.Timeout then
		rt.Stats.Security.RpcTimeouts += 1
	end
	local thread = pending.Thread
	if thread ~= nil then
		pending.Thread = nil
		-- CancelOnTimeout can kill a handler waiting on this call. Only a suspended
		-- thread can resume.
		if coroutine.status(thread) == "suspended" then
			rt.Scheduler.Spawn(thread)
		end
	end
	return true
end

local function sendCancel(rt: Runtime, pending: PendingCall, unsentOnly: boolean?)
	local owner = (pending :: any)._Owner
	if owner == nil or owner.Ctrl == nil then
		return
	elseif Stream.Encoding() ~= 0 then
		Stream.AfterEncoding(function()
			sendCancel(rt, pending, unsentOnly)
		end)
	elseif
		Hold.RemoveCall(rt, pending, owner.Rel, function(s: Shapes.Stream, k: number): boolean
			local id = if pending.Queued and rt.Client then 0 else Stream.IdLength(s, k)
			return s.Member[k] == pending.Member and Stream.ReadVar(s.Buf, Stream.Start(s, k) + id) == pending.Corr
		end)
	then
		lateReply(owner, pending.Corr)
	elseif not pending.Queued and not unsentOnly then
		recordsMod().WriteRpcCancel(owner.Ctrl, pending.Corr)
		Wake.MarkDirty(rt)
	end
end

settleCancelled = function(rt: Runtime, pending: PendingCall)
	if settle(rt, pending, RPC.Cancelled, nil, nil) then
		sendCancel(rt, pending)
	end
end

-- A queued request can outlive its local call, so it takes an id from 128 up and never
-- one of the one-byte ids that are used again and again.
local function nextCorr(owner: any, out: { [number]: PendingCall }, queued: boolean): number
	if not queued then
		local free: { number } = owner._Free
		if free == nil then
			local pool = table.create(CORR_POOL, 0)
			for i = 1, CORR_POOL do
				pool[i] = CORR_POOL + 1 - i
			end
			free = pool
			owner._Free = pool
			owner._Held = {}
		end
		local n = #free
		if n > 0 then
			local id = free[n]
			free[n] = nil
			return id
		end
	end
	local c = owner.NextCorr or 0
	for _ = 1, CORR_SPILL do
		c = if c <= CORR_POOL or c >= CORR_SPILL then CORR_POOL + 1 else c + 1
		if out[c] == nil then
			owner.NextCorr = c
			return c
		end
	end
	error("Signet: internal error: no free correlation id", 0)
end

local function flushHz(rt: Runtime): number
	local cs = rt.Client
	local limits = if cs and cs.Limits then cs.Limits else rt.Config.Server.Limits
	return if limits.FlushHz > 0 then limits.FlushHz else Caps.ClientFlushHz
end

-- Allow for the round trip in addition to the handler timeout. Cap the allowance at
-- five seconds.
local function deadlineFor(rt: Runtime, timeout: number, player: any, now: number): number
	local ok, rtt = pcall(rt.Host.Ping, player)
	if not ok or type(rtt) ~= "number" or rtt ~= rtt then
		rtt = 0
	end
	local allowance =
		math.clamp(2 * rtt + 2 / flushHz(rt) + Caps.RpcAllowanceBase, Caps.RpcAllowanceMin, Caps.RpcAllowanceMax)
	return now + timeout + allowance
end

local function unregister(owner: any, ms: MemberState, corr: number)
	owner.RpcOut[corr] = nil
	if corr <= CORR_POOL then
		table.insert(owner._Free, corr)
	end
	local per = owner._RpcPer
	per[ms] = math.max(0, per[ms] - 1)
	owner._RpcCount -= 1
end

local function programming(ms: MemberState, text: string): (number, any, any)
	return RESULT.Programming, Const.Prefix .. ms.FullName .. ".Invoke" .. text, nil
end

-- A seventeenth field would double the size of every entry. Keep all entries at 16
-- fields.
@native
local function newPending(
	corr: number,
	ms: MemberState,
	player: Shapes.PlayerRef?,
	owner: any,
	timeout: number,
	deadline: number,
	now: number,
	queued: boolean,
	token: any,
	key: string?
): PendingCall
	local pending: any = {
		Corr = corr,
		Member = ms,
		Player = player,
		Thread = nil,
		Deadline = deadline,
		Queued = queued,
		Settled = false,
		Status = nil,
		Value = nil,
		Detail = nil,
		Cancel = token,
		Key = key,
		SentAt = now,
		_Owner = owner,
		_Timeout = timeout,
		_Replied = nil,
	}
	return pending
end

@native
local function register(rt: Runtime, owner: any, pending: PendingCall)
	local ms = pending.Member
	owner.RpcOut[pending.Corr] = pending
	local per = ownerCounts(owner)
	per[ms] = (per[ms] or 0) + 1
	owner._RpcCount += 1
	stateOf(rt).Out[owner] = true
	soonest(rt, pending.Deadline)
end

local function awaited(rt: Runtime, ms: MemberState, pending: PendingCall): (number, any, any)
	pending.Thread = coroutine.running()
	while not pending.Settled do
		if rt.Watched == nil then
			coroutine.yield()
		else
			rt.Watched(ms.FullName, function()
				pending.Thread = nil
				settleCancelled(rt, pending)
			end)
		end
	end
	pending.Thread = nil
	if pending.Status == RPC.Ok then
		return RESULT.Ok, pending.Value, nil
	end
	return RESULT.Failed, pending.Error, pending.Detail
end

-- Client requests -------------------------------------------------------------
-- While Sched/Armed keeps sends enabled, ask can reuse the gate, session, checking
-- encoder, record size, wire id, limit on calls in flight, event bucket and struct
-- flag. A false encoder means the request needs the full send path.
local function planAsk(rt: Runtime, ms: MemberState, owner: any, gate: any, wireId: number): any
	local mirror, options = owner.Mirror, ms.Record.Options
	if mirror == nil then
		return nil
	end
	local codec = (ms.Record.Request :: any).C2S
	local size, checked: any = codec.Size.MaxSize, false
	if size ~= nil and size <= ASK_MOST and not options.Idempotent then
		checked = Stream.Checked(codec)
	end
	local limits = owner.Limits or rt.Config.Server.Limits
	local struct = codec._EncodeMode == "Struct"
	return { gate, owner, checked, (size or 0) + 8, wireId, limits.RpcInFlightTotal, mirror.Events, struct }
end

-- Send a client's Invoke without options when it can leave immediately. Return the
-- pending call on success or nil without changing state.
@native
local function ask(rt: Runtime, ms: MemberState, plan: any, value: any): PendingCall?
	local owner, checked = plan[2], plan[3]
	local free, options = owner._Free, ms.Record.Options
	local n = #free
	if
		not checked
		or n == 0
		or owner._RpcCount >= plan[6]
		or (owner._RpcPer[ms] or 0) >= options.InFlight
		or plan[8] and (type(value) ~= "table" or getmetatable(value) ~= nil)
	then
		return nil
	end
	Tab.Close(rt)
	local now = rt.Clock.Now()
	local rate, events, cost = ms.RateBucket, plan[7], options.Cost
	if rate ~= nil and Bucket.Refill(rate, now) < 1 or Bucket.Refill(events, now) < cost then
		return nil
	end
	local corr = free[n]
	local bytes = Stream.AppendRequest(owner.Rel, checked, plan[4], plan[5], corr, ms, rt.Frame, value)
	if bytes == nil then
		return nil
	end
	free[n] = nil
	events.Tokens -= cost
	if rate ~= nil then
		rate.Tokens -= 1
	end
	local state, timeout = stateOf(rt), options.Timeout
	if now - state.PingedAt >= 1 then
		state.PingedAt = now
		state.Allowance = deadlineFor(rt, 0, nil, 0)
	end
	local pending = newPending(corr, ms, nil, owner, timeout, now + timeout + state.Allowance, now, false, nil, nil)
	register(rt, owner, pending)
	local stats = ms.Stats
	stats.Sent += 1
	stats.BytesOut += bytes
	Fanout.Mark(rt, nil, "R")
	return pending
end

function Rpc.Invoke(
	rt: Runtime,
	ms: MemberState,
	player: Shapes.PlayerRef?,
	options: Types.InvokeOptions?,
	...: any
): (number, any, any)
	local gate, plan = (rt :: any)._FastGate, (ms :: any)._Ask
	if plan and plan[1] == gate and options == nil and coroutine.isyieldable() then
		local sent = ask(rt, ms, plan, (...))
		if sent ~= nil then
			return awaited(rt, ms, sent)
		end
	end
	local record = ms.Record
	-- Check Actor first because an Actor VM also reports edit mode.
	local guard = sibling("Lifecycle").AssertNetwork(rt, ms.FullName, "Invoke")
	if guard ~= nil then
		return RESULT.Programming, guard, nil
	end
	if rt.EditMode then
		return programming(ms, ": faces are inert in edit mode; mock it with SignetTest.Mock")
	end
	if ms.Define.Mismatch then
		return RESULT.Programming, Fanout.Mismatch(ms), nil
	end
	if (ms :: any)._Gone then
		return RESULT.Programming, Fanout.Gone(ms, "Invoke"), nil
	end
	if (ms.Define :: any)._Revoked then
		countRpc(ms, RPC.Rejected)
		return RESULT.Failed, "Rejected", Fanout.NotGranted(ms, "Invoke")
	end
	if not coroutine.isyieldable() then
		return programming(ms, " yields; call it from a task or script thread")
	end
	local opts = record.Options
	local timeout = opts.Timeout
	local token: any = nil
	local key: string? = nil
	if options ~= nil then
		if type(options) ~= "table" then
			return programming(ms, ": InvokeOptions must be a table, got " .. typeof(options))
		end
		local t = options.Timeout
		if t ~= nil then
			if type(t) ~= "number" or t ~= t or t <= 0 or t > Defaults.CallOptions.TimeoutMax then
				return programming(ms, ": InvokeOptions.Timeout must be a number in (0, 60], got " .. tostring(t))
			end
			timeout = t
		end
		token = options.Cancel
		if token ~= nil and not Rpc.IsToken(token) then
			return programming(ms, ": InvokeOptions.Cancel must come from Net.CancelToken()")
		end
		local k = options.Key
		if k ~= nil and type(k) ~= "string" then
			return programming(ms, ": InvokeOptions.Key must be a string, got " .. typeof(k))
		end
		key = k
	end
	if opts.Idempotent then
		if key == nil or #key < 1 or #key > Caps.IdempotencyKeyMaxBytes or utf8.len(key) == nil then
			return programming(ms, ": Idempotent calls need InvokeOptions.Key (1-64 bytes of valid UTF-8)")
		end
	elseif key ~= nil then
		return programming(ms, ": InvokeOptions.Key is only valid on Idempotent calls")
	end
	local server = rt.Realm == "Server"
	local codec: Shapes.CompiledCodec? = if server then record.Request.S2C else record.Request.C2S
	if codec == nil then
		return programming(ms, ": this call cannot be invoked from the " .. rt.Realm:lower())
	end
	if server and not rt.Host.IsPlayer(player) then
		local sims = Raise.SimPlayer(player, rt.Default)
		return programming(ms, ": expected a player as the first argument" .. if sims then ", got " .. sims else "")
	end
	if token ~= nil and token.Cancelled then
		countRpc(ms, RPC.Cancelled)
		return RESULT.Failed, "Cancelled", nil
	end
	local now = rt.Clock.Now()
	local owner: any
	if server then
		owner = rt.Sessions[player] or sibling("Server").Ensure(rt, player)
		if owner == nil then
			countRpc(ms, RPC.Disconnected)
			return RESULT.Failed, "Disconnected", nil
		end
		local per = ownerCounts(owner)
		if (per[ms] or 0) >= opts.InFlight or owner._RpcCount >= Caps.RpcOutstandingS2C then
			countRpc(ms, RPC.Busy)
			return RESULT.Failed, "Busy", nil
		end
	else
		owner = rt.Client
		if owner == nil or owner.State == "Rejected" then
			countRpc(ms, RPC.Disconnected)
			return RESULT.Failed, "Disconnected", nil
		end
		local per = ownerCounts(owner)
		local limits = owner.Limits
		local total = if limits then limits.RpcInFlightTotal else rt.Config.Server.Limits.RpcInFlightTotal
		if (per[ms] or 0) >= opts.InFlight or owner._RpcCount >= total then
			countRpc(ms, RPC.Busy)
			return RESULT.Failed, "Busy", nil
		end
		-- Match server admission by spending one token for the call and Cost tokens
		-- from the global event bucket.
		Tab.Close(rt)
		local rl = opts.RateLimit
		local bucket: Shapes.Bucket? = nil
		if rl ~= nil then
			bucket = ms.RateBucket
			if bucket == nil then
				bucket = Bucket.New(rl.PerSecond, rl.Burst, now, Caps.BucketRefillClientMirror)
				ms.RateBucket = bucket
			end
			if not Bucket.Take(bucket :: Shapes.Bucket, 1, now) then
				countRpc(ms, RPC.Rate)
				return RESULT.Failed, "RateLimited", nil
			end
		end
		local mirror = owner.Mirror
		if mirror ~= nil and not Bucket.Take(mirror.Events, opts.Cost, now) then
			if bucket ~= nil then
				Bucket.Refund(bucket, 1)
			end
			countRpc(ms, RPC.Rate)
			return RESULT.Failed, "RateLimited", nil
		end
	end
	if owner.RpcOut == nil then
		owner.RpcOut = {}
	end
	local out: { [number]: PendingCall } = owner.RpcOut
	local kind, target, idOrReason = Fanout.Route(rt, ms, player, true)
	if kind == "Drop" then
		-- A reason means the player is present but the define was revoked or its schema
		-- differs.
		local without = idOrReason ~= nil
		countRpc(ms, if without then RPC.Rejected else RPC.Disconnected)
		return RESULT.Failed, if without then "Rejected" else "Disconnected", nil
	end
	local corr = nextCorr(owner, out, kind == "Queue")
	local deadline = deadlineFor(rt, timeout, player, now)
	local pending = newPending(corr, ms, player, owner, timeout, deadline, now, kind == "Queue", token, key)
	-- Hold needs a registered entry to mark when queuing. Register before encoding too,
	-- so the sweep can release the reservation if a converter closes the caller before
	-- it waits.
	register(rt, owner, pending)
	local prio = Const.Prio.Normal
	local status: number?
	local bytes = 0
	if kind == "Direct" then
		-- Nested sends during encoding precede this request.
		local rel: Shapes.Stream = target.Rel
		status = Stream.AppendCall(rel, codec, idOrReason, corr, key, prio, ms, rt.Frame, ...)
		bytes = Stream.LastBytes
	else
		local scratch = Stream.Acquire()
		status = Stream.AppendCall(scratch, codec, idOrReason, corr, key, prio, ms, rt.Frame, ...)
		if status == nil and not pending.Settled and token ~= nil and token.Cancelled then
			settle(rt, pending, RPC.Cancelled, nil, nil)
		elseif status == nil and not pending.Settled then
			bytes = scratch.N
			local queued = if server
				then Hold.ServerQueue(rt, target, ms, scratch, 1)
				else Hold.ClientQueue(rt, ms, scratch, 1)
			if not queued then
				Stream.Release(scratch)
				unregister(owner, ms, corr)
				local without = server and not sibling("Registry").Visible(rt, player, ms.Define)
				countRpc(ms, if without then RPC.Rejected else RPC.Busy)
				return RESULT.Failed, if without then "Rejected" else "Busy", nil
			end
		end
		Stream.Release(scratch)
	end
	-- A converter can revoke access or remove the player before the writer commits.
	if pending.Settled then
		if status == nil then
			if kind == "Direct" then
				sendCancel(rt, pending, true)
			end
			return RESULT.Failed, pending.Error, pending.Detail
		end
		if pending.Status ~= RPC.Cancelled then
			lateReply(owner, corr)
		end
	elseif status ~= nil then
		unregister(owner, ms, corr)
	end
	if status ~= nil then
		local refused = Fanout.Refusal(status)
		if refused ~= nil then
			return RESULT.Programming, Const.Prefix .. ms.FullName .. ".Invoke: " .. refused, nil
		end
		local thrown = Stream.LastError
		local ok, why = pcall((codec :: Shapes.CompiledCodec).Explain, ...)
		if not ok or why == nil then
			why = if type(thrown) == "string"
				then "the encode raised: " .. thrown
				else "the request could not be encoded"
		end
		return RESULT.Programming, Const.Prefix .. ms.FullName .. ".Invoke: " .. tostring(why), nil
	end
	ms.Stats.Sent += 1
	ms.Stats.BytesOut += bytes
	if server then
		local ps = rt.PlayerStates[player]
		if ps ~= nil then
			ps.Uncharged += 1 -- allowance for the reply in Wire/Records
		end
	end
	if token ~= nil then
		-- A converter can cancel the token before the request is registered with it.
		if token.Cancelled then
			settleCancelled(rt, pending)
			return RESULT.Failed, "Cancelled", nil
		end
		token._Calls[pending] = rt
	end
	if pending.Queued then
		-- A held request fails with NoHandler at its timeout or after five seconds,
		-- whichever comes first.
		soonest(rt, now + math.min(timeout, Caps.RpcNoHandlerWait))
	end
	Fanout.Mark(rt, player, "R")
	if kind == "Direct" and not server and gate ~= nil and not (plan and plan[1] == gate) then
		-- A converter can close the gate. Cache the gate from before encoding.
		(ms :: any)._Ask = planAsk(rt, ms, owner, gate, idOrReason)
	end
	return awaited(rt, ms, pending)
end

--- Reserves a correlation id until the test call gets a reply, even though no caller
--- waits.
function Rpc.AppendRawCall(
	rt: Runtime,
	ms: MemberState,
	body: buffer,
	len: number,
	refs: { any }?,
	key: string?
): PendingCall
	local cs = rt.Client
	if rt.Realm ~= "Client" or cs == nil then
		error(`{Const.Prefix}Runtime.AppendRawCall is a client seam (SignetTest.Forge)`, 2)
	end
	local record = ms.Record
	if record.Kind ~= "Call" then
		error(`{Const.Prefix}Runtime.AppendRawCall: {ms.FullName} is a {record.Kind}, not a client-to-server Call`, 2)
	end
	local global, ids = ms.GlobalC2S, cs.IdsC2S
	if global == nil or ids == nil then
		error(
			`{Const.Prefix}Runtime.AppendRawCall: {ms.FullName} has no client-to-server wire id yet (handshake not `
				.. "complete, or the define is not in this client's manifest)",
			2
		)
	end
	if record.Options.Idempotent then
		if key == nil or #key < 1 or #key > Caps.IdempotencyKeyMaxBytes then
			error(`{Const.Prefix}Runtime.AppendRawCall: {ms.FullName} is Idempotent: pass a 1-64 byte key`, 2)
		end
	elseif key ~= nil then
		error(`{Const.Prefix}Runtime.AppendRawCall: {ms.FullName} is not Idempotent: it takes no key`, 2)
	end
	if cs.RpcOut == nil then
		cs.RpcOut = {}
	end
	local out: { [number]: PendingCall } = cs.RpcOut
	local now = rt.Clock.Now()
	local corr = nextCorr(cs, out, false)
	local timeout = record.Options.Timeout
	local deadline = deadlineFor(rt, timeout, nil, now)
	local pending = newPending(corr, ms, nil, cs, timeout, deadline, now, false, nil, key)
	register(rt, cs, pending)
	local corrLen = Stream.VarLen(corr)
	local head = corrLen + (if key ~= nil then 1 + #key else 0)
	local bytes = buffer.create(head + len)
	Stream.WriteVar(bytes, 0, corr)
	if key ~= nil then
		buffer.writeu8(bytes, corrLen, #key)
		buffer.writestring(bytes, corrLen + 1, key)
	end
	buffer.copy(bytes, head, body, 0, len)
	local refN = if refs ~= nil then #refs else 0
	local wire = Ids.Encode(ids, global)
	Tab.Close(rt)
	Stream.AppendBody(cs.Rel, wire, bytes, 0, head + len, refs, refN, Const.Prio.Normal, ms, rt.Frame)
	ms.Stats.Sent += 1
	ms.Stats.BytesOut += Stream.LastBytes
	Wake.MarkDirty(rt)
	return pending
end
-- Stage one reply per call to reject duplicates in the same frame. Settle in wire order
-- after earlier events.
local function stageSettle(
	rt: Runtime,
	ms: MemberState,
	pending: PendingCall,
	status: number,
	value: any,
	detail: string?
)
	(pending :: any)._Replied = true
	Dispatch.StageReply(rt, ms, pending, status, value, detail)
end

-- Match each reply by correlation id and decode with the pending call's codec. The
-- length and reference count let the reader skip late replies.
local decoded = table.create(1)
function Rpc.OnResponse(
	rt: Runtime,
	session: any,
	corr: number,
	status: number,
	reader: Shapes.Reader,
	start: number,
	len: number,
	refCount: number,
	arrivedAt: number?
): number
	local out = session.RpcOut
	local pending: PendingCall? = if out then out[corr] else nil
	local refStart = reader.RefCursor
	if pending == nil or pending.Settled or pending.Queued or (pending :: any)._Replied then
		rt.Stats.Security.RpcRejected += 1
		if pending == nil then
			lateReply(session, corr)
		end
		reader.RefCursor = refStart + refCount
		return STATUS.Ok
	end
	local ms = pending.Member
	ms.Stats.BytesIn += len
	if status ~= RPC.Ok then
		local detail: string? = nil
		if status == RPC.Error and len > 0 then
			detail = buffer.readstring(reader.Buf, start, math.min(len, DETAIL_MAX))
		end
		stageSettle(rt, ms, pending, status, nil, detail)
		return STATUS.Ok
	end
	local response = ms.Record.Response
	local codec = (if rt.Realm == "Server" then response.C2S else response.S2C) :: Shapes.CompiledCodec
	local limit, skip = reader.Limit, reader.Skip
	reader.Limit = start + len
	reader.Skip = false
	decoded[1] = nil
	local decodeStatus, c = codec.Decode(reader, start, decoded, 1)
	local value = decoded[1]
	decoded[1] = nil
	reader.Limit, reader.Skip = limit, skip
	if decodeStatus == STATUS.Ok and (c ~= start + len or reader.RefCursor ~= refStart + refCount) then
		decodeStatus = STATUS.Malformed
	end
	if decodeStatus ~= STATUS.Ok then
		if Const.StatusClass(decodeStatus) ~= "Structural" and decodeStatus ~= STATUS.DecodeBudget then
			-- The reply length and reference count locate the next record. As with
			-- events, a value or race failure drops only this record.
			reader.RefCursor = refStart + refCount
			reader.TicketN = 0
			if decodeStatus ~= STATUS.CustomYielded then
				sibling("Violations").RecordFailure(rt, ms, decodeStatus, session.Player, reader.WrapError)
			end
			stageSettle(rt, ms, pending, RPC.BadResponse, nil, nil)
			return STATUS.Ok
		end
		-- A decode failure fails the call even if the frame drops. Resume the caller
		-- after frame processing.
		local thread = pending.Thread
		pending.Thread = nil
		settle(rt, pending, RPC.BadResponse, nil, nil, true)
		if thread ~= nil and coroutine.status(thread) == "suspended" then
			rt.Scheduler.Defer(thread)
		end
		return decodeStatus
	end
	if reader.TicketN ~= 0 and not sibling("Tickets").Redeem(rt, session.Player, ms, reader, arrivedAt) then
		stageSettle(rt, ms, pending, RPC.BadResponse, nil, nil)
		return STATUS.Ok
	end
	stageSettle(rt, ms, pending, RPC.Ok, value, nil)
	return STATUS.Ok
end

function Rpc.Settle(rt: Runtime, pending: PendingCall, status: number, value: any, detail: string?): ()
	settle(rt, pending, status, value, detail, true)
end

--- Schedules a sweep for a held request. The wait for a handler starts at the time of
--- the call.
function Rpc.Held(rt: Runtime, pending: PendingCall): ()
	local anyPending: any = pending
	anyPending._Hold = true
	soonest(rt, pending.SentAt + math.min(anyPending._Timeout or 0, Caps.RpcNoHandlerWait))
end

function Rpc.Abandon(rt: Runtime, pending: PendingCall, status: number): ()
	settle(rt, pending, status, nil, nil)
end
-- A new Hello settles the caller's pending calls as Disconnected. Reply only while the
-- keys that carried the request remain active.
@native
local function replyTarget(rt: Runtime, player: any, corr: number): Shapes.Stream?
	if corr < 0 or rt.State == "Stopped" then
		return nil
	elseif rt.Realm == "Server" then
		local session = rt.Sessions[player]
		if session == nil then
			return nil
		end
		local state = session.State
		if state ~= "Est" and state ~= "Quarantined" then
			return nil
		end
		return session.Rel
	end
	local cs = rt.Client
	if cs == nil or cs.IdsS2C == nil then
		return nil
	end
	Tab.Close(rt)
	return cs.Rel
end

-- Include the reply body's generic charge so the RPC_RES frame allows enough budget to
-- decode it.
@native
local function reply(
	rt: Runtime,
	ms: MemberState,
	player: any,
	corr: number,
	status: number,
	body: buffer?,
	len: number,
	refs: { any }?,
	refN: number,
	gen: number?
)
	local target = replyTarget(rt, player, corr)
	if target == nil then
		return
	end
	if status == RPC.Busy and rt.Realm == "Server" then
		-- A Busy reply must neither wait behind the backlog it reports nor disappear
		-- when that backlog clears.
		target = rt.Sessions[player].Ctrl
	end
	-- Nested replies use a separate stream to keep each record with its charge and
	-- member.
	local rel = Stream.Target(target)
	if status == RPC.Ok then
		recordsMod().WriteRpcRes(rel, corr, body, len, refs, refN)
		if gen ~= nil then
			Stream.AddCharge(rel, gen)
		end
		if len > 0 and rt.Realm == "Client" then
			-- The server decodes Response.C2S, so use that codec to charge the client's
			-- heap mirror.
			rel.Member[rel.Count] = ms
		end
	else
		recordsMod().WriteRpcErr(rel, corr, status, body, len)
	end
	ms.Stats.BytesOut += len
	if status == RPC.Busy then
		rt.Stats.Security.RpcBusy += 1
	end
	if status ~= RPC.Ok and status ~= RPC.Error then
		countRpc(ms, status)
	end
	Fanout.Mark(rt, player, "R")
end

@native
local function inbound(rt: Runtime, player: any): ({ [number]: InboundCall }?, Shapes.PlayerState?)
	if player == nil then
		return stateOf(rt).ClientIn, nil
	end
	local ps = rt.PlayerStates[player]
	if ps == nil then
		return nil, nil
	end
	return ps.RpcIn, ps
end

-- A waiting duplicate runs no handler. It counts only towards the player's total, with
-- ms set to nil.
@native
local function takeSlot(ps: Shapes.PlayerState?, ms: MemberState?)
	if ps ~= nil then
		ps.RpcInFlight += 1
		if ms ~= nil then
			ps.RpcPerMember[ms] = (ps.RpcPerMember[ms] or 0) + 1
		end
	end
end

@native
local function freeSlot(ps: Shapes.PlayerState?, ms: MemberState?)
	if ps ~= nil then
		ps.RpcInFlight = math.max(0, ps.RpcInFlight - 1)
		if ms ~= nil then
			local left = (ps.RpcPerMember[ms] or 1) - 1
			ps.RpcPerMember[ms] = if left > 0 then left else nil
		end
	end
end

-- The watchdog frees a waiting duplicate at its timeout. Like other expired calls, it
-- gets no reply.
local function answerParked(rt: Runtime, ms: MemberState, player: any, record: Shapes.IdemRecord, status: number)
	local calls, ps = inbound(rt, player)
	local refs = record.Refs
	for _, parked in record.Waiters do
		local corr = parked.Corr
		if calls == nil or calls[corr] ~= parked then
			continue
		end
		calls[corr] = nil
		freeSlot(ps, nil)
		reply(rt, ms, player, corr, status, record.Body, record.Len, refs, if refs then #refs else 0, record.Gen)
	end
	table.clear(record.Waiters)
end

local lastTrace = ""
local function captureError(err: any): string
	local message = Signal.Text(err)
	lastTrace = debug.traceback(message, 2)
	return message
end

local answered: (Runtime, MemberState, any, InboundCall, Shapes.IdemRecord?, boolean, any, string) -> ()
@native
local function runHandler(
	rt: Runtime,
	ms: MemberState,
	player: any,
	call: InboundCall,
	record: Shapes.IdemRecord?,
	args: { any },
	base: number,
	argc: number
)
	local handler = ms.Handler :: (...any) -> ...any
	local ok: boolean, value: any
	if ms.Record.Tuple then -- only the server handles Net.CallArgs
		if argc == 1 then
			ok, value = xpcall(handler, captureError, player, args[base])
		elseif argc == 2 then
			ok, value = xpcall(handler, captureError, player, args[base], args[base + 1])
		elseif argc == 0 then
			ok, value = xpcall(handler, captureError, player)
		else
			ok, value = xpcall(handler, captureError, player, table.unpack(args, base, base + argc - 1))
		end
	else
		-- A t.None handler still receives its context after a nil argument.
		local arg = if argc == 0 then nil else args[base]
		if player ~= nil then
			ok, value = xpcall(handler, captureError, player, arg, call.Context)
		else
			ok, value = xpcall(handler, captureError, arg, call.Context)
		end
	end
	answered(rt, ms, player, call, record, ok, value, lastTrace)
end

@native
function answered(
	rt: Runtime,
	ms: MemberState,
	player: any,
	call: InboundCall,
	record: Shapes.IdemRecord?,
	ok: boolean,
	value: any,
	trace: string
)
	local server = player ~= nil
	local calls, ps = inbound(rt, player)
	local corr = call.Corr
	local zombie = call.Zombie
	if zombie then
		-- The watchdog already freed the slot. Only idempotent calls still need late
		-- replies for the cache and waiting callers.
		if ps ~= nil then
			ps.Zombies = math.max(0, ps.Zombies - 1)
		end
	else
		if calls ~= nil and calls[corr] == call then
			calls[corr] = nil
		end
		freeSlot(ps, ms)
	end
	-- Handlers may retain their context, so only the call record can be recycled.
	local free = stateOf(rt).Free
	if #free < FREE_MAX then
		(call :: any).Context, call.Thread = nil, nil
		table.insert(free, call)
	end
	local status = RPC.Ok
	local detail: string? = nil
	if not ok then
		status = RPC.Error
		Log.Throttled(
			rt,
			"HANDLER_ERROR:" .. ms.FullName,
			"HANDLER_ERROR",
			"Error",
			Const.Prefix .. ms.FullName .. " handler error: " .. trace,
			ms.FullName,
			player
		)
		if rt.Studio then
			detail = string.sub(tostring(value), 1, DETAIL_MAX)
		end
		countRpc(ms, RPC.Error)
		if record ~= nil and ps ~= nil then
			Idempotency.Fail(rt, ps, record)
			if not zombie then
				local body = if detail then buffer.fromstring(detail) else nil
				reply(rt, ms, player, corr, RPC.Error, body, if body then buffer.len(body) else 0, nil, 0)
			end
			local failed: Shapes.IdemRecord = record
			failed.Body = if detail then buffer.fromstring(detail) else nil
			failed.Len = if failed.Body then buffer.len(failed.Body) else 0
			failed.Refs = nil
			answerParked(rt, ms, player, failed, RPC.Error)
			return
		end
		if not zombie then
			local body = if detail then buffer.fromstring(detail) else nil
			reply(rt, ms, player, corr, RPC.Error, body, if body then buffer.len(body) else 0, nil, 0)
		end
		return
	end
	local codec: Shapes.CompiledCodec? = if server then ms.Record.Response.S2C else ms.Record.Response.C2S
	if codec ~= nil and record == nil and not zombie then
		local mode = codec._EncodeMode
		local maxSize = codec.Size.MaxSize
		local vtype = type(value)
		if maxSize ~= nil and maxSize <= 64 then
			if mode == "Numeric" and vtype == "number" then
				replyScratch.Buf, replyScratch.Cap, replyScratch.Heap, replyScratch.GenericLeft, replyScratch.RefN =
					replyBuf, REPLY_SCRATCH, 0, Stream.Ceiling, 0
				local nb, nc, encodeStatus = codec.Encode(replyScratch, replyBuf, 0, value)
				if (encodeStatus == nil or encodeStatus == 0) and type(nc) == "number" then
					countRpc(ms, RPC.Ok)
					reply(rt, ms, player, corr, RPC.Ok, nb, nc, nil, 0, 0)
					return
				end
			elseif (mode == "Numeric" or mode == "Plain") and vtype ~= "table" and vtype ~= "userdata" then
				replyScratch.Buf, replyScratch.Cap, replyScratch.Heap, replyScratch.GenericLeft, replyScratch.RefN =
					replyBuf, REPLY_SCRATCH, 0, Stream.Ceiling, 0
				-- A number encoder can raise on a different type, including nil.
				-- Protect this call like the general encoder below.
				local encoded, nb, nc, encodeStatus = pcall(codec.Encode, replyScratch, replyBuf, 0, value)
				if encoded and (encodeStatus == nil or encodeStatus == 0) and type(nc) == "number" then
					countRpc(ms, RPC.Ok)
					reply(rt, ms, player, corr, RPC.Ok, nb, nc, nil, 0, 0)
					return
				end
			end
		end
	end
	local scratch = Stream.Acquire()
	local body: buffer? = nil
	local len, refN, gen = 0, 0, 0
	if codec ~= nil then
		local encoded, nb, nc, encodeStatus = pcall(codec.Encode, scratch, scratch.Buf, 0, value)
		local why: string? = nil
		if encoded and (encodeStatus == nil or encodeStatus == 0) and type(nc) == "number" then
			body, len, refN = nb, nc, scratch.RefN
			gen = Stream.Ceiling - scratch.GenericLeft
			local ceiling = if gen > 0 then Stream.FrameCeiling(rt) else gen
			if gen > ceiling then
				-- Tighter frame limits can make the reply impossible to send. Return
				-- ERROR here so the flush cannot silently drop it.
				why = string.format(
					"%s%s reply needs %d B of the generic budget, more than one frame may carry (%d B with this "
						.. "Limits.MaxRelFrame)",
					Const.Prefix,
					ms.FullName,
					gen,
					ceiling
				)
				body, len, refN, gen = nil, 0, 0, 0
			end
		else
			local explainedOk, explained = pcall(if rt.Studio then codec.Explain else codec.ExplainNoValue, value)
			why = Const.Prefix
				.. ms.FullName
				.. " reply failed the response schema: "
				.. (if explainedOk and type(explained) == "string" then explained else "invalid value")
		end
		if why ~= nil then
			status = RPC.Error
			Log.Throttled(rt, "HANDLER_ERROR:" .. ms.FullName, "HANDLER_ERROR", "Error", why, ms.FullName, player)
		end
	end
	countRpc(ms, status)
	local refs = if refN > 0 then table.move(scratch.Refs, 1, refN, 1, table.create(refN)) else nil
	if not zombie then
		reply(rt, ms, player, corr, status, body, len, refs, refN, gen)
	end
	if record ~= nil and ps ~= nil then
		Idempotency.Finish(rt, ps, record, status, body, len, refs, gen)
		answerParked(rt, ms, player, record, status)
	end
	Stream.Release(scratch)
end

-- Inbound requests ------------------------------------------------------------
-- Rpc.Plain needs a handler that cannot see a context and its timeout. For short
-- replies, cache the checking encoder, space for Stream.AppendReply and the struct flag
-- too. False leaves the request to OnRequest.
local function planOf(ms: MemberState): any
	local record = ms.Record
	local options = record.Options
	local takes, more = (debug.info :: any)(ms.Handler, "a")
	if
		more
		or takes > 2 and not record.Tuple
		or #ms.Guards > 0
		or ms.Yielded
		or options.Idempotent
		or options.HandlerCpu ~= nil
	then
		return false
	end
	local codec = record.Response.S2C
	local size = if codec ~= nil then codec.Size.MaxSize else nil
	local checked: any = false
	if codec ~= nil and size ~= nil and size < 64 then
		checked = Stream.Checked(codec)
	end
	return { ms.Handler, options.Timeout, checked, (size or 0) + 9, codec ~= nil and codec._EncodeMode == "Struct" }
end

--- Runs a simple handler for a player with no other call in progress. Only a handler
--- that yields needs a call record. The gate keeps the correlation id in serving[10]
--- and puts the record from Rpc.Left in serving[12] before the handler returns.
@native
function Rpc.Plain(
	rt: Runtime,
	ms: MemberState,
	plan: any,
	player: Shapes.PlayerRef,
	ps: Shapes.PlayerState,
	session: Shapes.ServerSession,
	corr: number,
	staged: { any },
	from: number,
	to: number,
	serving: { any }
): ()
	ps.RpcInFlight += 1
	local ok: boolean, value: any
	if to > from then
		ok, value = xpcall(plan[1], captureError, player, table.unpack(staged, from, to))
	else
		ok, value = xpcall(plan[1], captureError, player, staged[from])
	end
	local call: InboundCall? = serving[12]
	serving[10] = nil
	if
		ok
		and call == nil
		and plan[3]
		and session.State == "Est"
		and rt.State ~= "Stopped"
		and (not plan[5] or type(value) == "table" and getmetatable(value) == nil)
	then
		local len = Stream.AppendReply(session.Rel, plan[3], plan[4], corr, value)
		if len ~= nil then
			ps.RpcInFlight = math.max(0, ps.RpcInFlight - 1)
			ms.Stats.BytesOut += len
			countRpc(ms, RPC.Ok)
			Fanout.Mark(rt, player, "R")
			return
		end
	end
	call = call or { Corr = corr, Member = ms, Deadline = 0, Context = nil :: any, Thread = nil, Zombie = false }
	answered(rt, ms, player, call :: InboundCall, nil, ok, value, lastTrace)
end

--- Registers a handler that yields so the call gets the usual deadline and accounting.
function Rpc.Left(
	rt: Runtime,
	ms: MemberState,
	player: Shapes.PlayerRef,
	ps: Shapes.PlayerState,
	corr: number,
	deadline: number,
	co: thread
): InboundCall
	local call: InboundCall =
		{ Corr = corr, Member = ms, Deadline = deadline, Context = nil :: any, Thread = co, Zombie = false }
	if rt.PlayerStates[player] ~= ps then
		return call -- caller already gone
	end
	ps.RpcPerMember[ms] = (ps.RpcPerMember[ms] or 0) + 1
	ps.RpcIn[corr] = call
	soonest(rt, deadline)
	stateOf(rt).In[ps.RpcIn] = ps
	return call
end

local function refuse(rt: Runtime, ms: MemberState, player: any, corr: number, status: number)
	reply(rt, ms, player, corr, status, nil, 0, nil, 0)
end

-- A request that never reaches its handler must return its tickets through
-- Security/Tickets.Unredeemed.
local function unredeemed(rt: Runtime, ms: MemberState, player: any, tickets: any, report: boolean)
	if tickets ~= nil then
		sibling("Tickets").Unredeemed(rt, ms, player, tickets, report)
	end
end

local function silenced(rt: Runtime, player: any, now: number): boolean
	local silence = stateOf(rt).Silence
	local entry = silence[player]
	if entry == nil then
		entry = { Count = 0, Last = now }
		silence[player] = entry
	end
	if now - entry.Last >= Caps.RpcSilentQuietSeconds then
		entry.Count = 0
	end
	entry.Count += 1
	entry.Last = now
	return entry.Count > Caps.RpcSilentAfterRefusals
end

@native
function Rpc.OnRequest(
	rt: Runtime,
	ms: MemberState,
	player: Shapes.PlayerRef?,
	corr: number,
	key: string?,
	verdict: number,
	stage: { any },
	at: number,
	argc: number,
	tickets: any,
	arrivedAt: number?,
	bytes: number?
): ()
	local calls, ps = inbound(rt, player)
	if calls == nil then
		return
	end
	local now = rt.Clock.Now()
	local arrived = if arrivedAt ~= nil and arrivedAt < now then arrivedAt else now
	-- A reply to a duplicate id would settle the original call. Reject duplicates first
	-- and send no reply.
	if calls[corr] ~= nil then
		if player ~= nil then
			sibling("Violations").Strike(rt, player, "RpcDuplicate", ms.FullName)
		end
		return
	end
	-- Work started during shutdown cannot be saved. Refuse it before the handler runs.
	if player ~= nil and rt.Lifecycle ~= nil and rt.Lifecycle.Closing then
		unredeemed(rt, ms, player, tickets, true)
		refuse(rt, ms, player, corr, RPC.Closing)
		return
	end
	if verdict == RPC.Rate then
		Stats.Drop(rt, ms, Const.Drop.Rate, player)
		if not silenced(rt, player, now) then
			refuse(rt, ms, player, corr, RPC.Rate)
		end
		return
	end
	local timeout = ms.Record.Options.Timeout
	-- An expired request gets Busy unless a stored result already answers it.
	local stale = now - arrived >= timeout
	-- A cached reply takes precedence over backpressure, Guards and handlers.
	local record: Shapes.IdemRecord? = nil
	local replay = false
	if ms.Record.Options.Idempotent and ps ~= nil and key ~= nil then
		local found, existing = Idempotency.Lookup(rt, ps, ms, key)
		replay = (found == "Done" or found == "Running") and existing ~= nil
		if replay then
			unredeemed(rt, ms, player, tickets, false)
		end
		if stale and found ~= "Done" then
			found = "Stale"
		end
		if found == "Done" and existing ~= nil then
			local status, refs = existing.Status or RPC.Ok, existing.Refs
			local count = if refs then #refs else 0
			reply(rt, ms, player, corr, status, existing.Body, existing.Len, refs, count, existing.Gen)
			return
		elseif found == "Running" and existing ~= nil then
			-- A duplicate waiting for a reply holds a placeholder and one slot in the
			-- player's total until the reply or its timeout.
			local deadline = now + ms.Record.Options.Timeout
			local placeholder: InboundCall = {
				Corr = corr,
				Member = ms,
				Player = player,
				Deadline = deadline,
				Context = { Deadline = deadline, Cancelled = false },
				Thread = nil,
				Zombie = false,
				IdemKey = key,
			}
			if
				ps.RpcInFlight >= rt.Config.Server.Limits.RpcInFlightTotal
				or not Idempotency.Park(rt, existing, placeholder)
			then
				refuse(rt, ms, player, corr, RPC.Busy)
				return
			end
			takeSlot(ps, nil)
			calls[corr] = placeholder
			soonest(rt, deadline)
			stateOf(rt).In[calls] = ps
			return
		elseif found == "Full" then
			unredeemed(rt, ms, player, tickets, true)
			refuse(rt, ms, player, corr, RPC.Busy)
			return
		end
	end
	if stale then
		Stats.Drop(rt, ms, Const.Drop.Stale, player)
		if not replay then
			unredeemed(rt, ms, player, tickets, true)
		end
		refuse(rt, ms, player, corr, RPC.Busy)
		return
	end
	if verdict == RPC.Rejected then
		unredeemed(rt, ms, player, tickets, true)
		refuse(rt, ms, player, corr, RPC.Rejected)
		return
	end
	local session = if player ~= nil then rt.Sessions[player] else nil
	if session ~= nil and session.BacklogBytes > rt.Config.Server.BacklogSoft then
		Stats.Drop(rt, ms, Const.Drop.Backpressure, player)
		unredeemed(rt, ms, player, tickets, true)
		refuse(rt, ms, player, corr, RPC.Busy)
		return
	end
	-- Check for a free slot before the hooks and Guards. A Guard that counts must not
	-- count a call that never runs.
	if
		ps ~= nil
		and (
			(ps.RpcPerMember[ms] or 0) >= ms.Record.Options.InFlight
			or ps.RpcInFlight >= rt.Config.Server.Limits.RpcInFlightTotal
			or ps.Zombies >= Caps.RpcZombies
		)
	then
		unredeemed(rt, ms, player, tickets, true)
		refuse(rt, ms, player, corr, RPC.Busy)
		return
	end
	if Use.Active(rt) and not Use.Inbound(rt, ms, player, bytes or 0, stage, at, at + argc - 1) then
		Stats.Drop(rt, ms, Const.Drop.UseVeto, player)
		unredeemed(rt, ms, player, tickets, true)
		refuse(rt, ms, player, corr, RPC.Rejected)
		return
	end
	if #ms.Guards > 0 then
		local passed, why = Dispatch.CheckGuards(rt, ms, player, stage, at, argc)
		if not passed then
			Stats.Drop(rt, ms, Const.Drop.Guard, player, why)
			unredeemed(rt, ms, player, tickets, true)
			refuse(rt, ms, player, corr, RPC.Rejected)
			return
		end
	end
	if ps ~= nil and rt.PlayerStates[player] ~= ps then
		return -- caller removed by a hook or Guard
	end
	local state = stateOf(rt)
	if record == nil and ms.Record.Options.Idempotent and ps ~= nil and key ~= nil then
		record = Idempotency.Begin(rt, ps, ms, key)
		state.Idem[ps] = true
		Wake.At(rt, state.IdemAt)
	end
	-- The client's timeout already includes time in the backlog.
	local deadline = arrived + timeout
	-- The handler compares its deadline with Net.Now(). The watchdog uses a monotonic
	-- clock.
	local context: any = if ms.Record.Tuple
		then nil
		else { Deadline = rt.Clock.ServerTime() + (deadline - now), Cancelled = false }
	if key ~= nil then
		context.Key = key
	end
	local call: InboundCall = table.remove(state.Free)
		or { Corr = corr, Member = ms, Deadline = deadline, Context = context, Thread = nil, Zombie = false }
	call.Corr, call.Member, call.Deadline, call.Context, call.Zombie = corr, ms, deadline, context, false
	call.Thread = coroutine.running()
	calls[corr] = call
	takeSlot(ps, ms)
	soonest(rt, deadline)
	state.In[calls] = ps or false
	-- Hold the slot until a handler registers, the deadline passes or five seconds
	-- elapse, whichever comes first.
	if ms.Handler == nil then
		local args = table.move(stage, at, at + argc - 1, 1, table.create(argc))
		local expires = math.min(deadline, now + Caps.RpcNoHandlerWait)
		call.Thread = nil
		table.insert(state.Waiting, {
			Ms = ms,
			Player = player,
			Call = call,
			Record = record,
			Args = args,
			Argc = argc,
			Expires = expires,
			Tickets = tickets,
		})
		soonest(rt, expires)
		return
	end
	if (ms :: any)._Plain == nil and ps ~= nil then
		(ms :: any)._Plain = planOf(ms)
	end
	runHandler(rt, ms, player, call, record, stage, at, argc)
end

--- Treats RPC_CANCEL as advice to the handler. Cancellation alone never frees a slot.
function Rpc.OnCancel(rt: Runtime, session: any, corr: number): ()
	local calls: { [number]: InboundCall }?
	if rt.Realm == "Server" then
		local ps = rt.PlayerStates[session.Player]
		calls = if ps then ps.RpcIn else nil
	else
		calls = stateOf(rt).ClientIn
	end
	local call = if calls then calls[corr] else nil
	if call ~= nil and call.Context ~= nil then
		call.Context.Cancelled = true
	end
end

function Rpc.Handle(rt: Runtime, ms: MemberState, handler: (...any) -> ...any): string?
	if type(handler) ~= "function" then
		return Const.Prefix .. ms.FullName .. ".Handle: expected a function, got " .. typeof(handler)
	end
	if ms.Handler ~= nil then
		return Const.Prefix
			.. ms.FullName
			.. ".Handle: a handler is already registered (exactly one Handle per call per runtime)"
	end
	ms.Handler = handler
	local state = stateOf(rt)
	local kept, ready = {}, {}
	for _, waiting in state.Waiting do
		table.insert(if waiting.Ms == ms then ready else kept, waiting)
	end
	state.Waiting = kept
	for _, waiting in ready do
		rt.Scheduler.Spawn(function()
			waiting.Call.Thread = coroutine.running()
			runHandler(rt, ms, waiting.Player, waiting.Call, waiting.Record, waiting.Args, 1, waiting.Argc)
		end)
	end
	return nil
end
local function holdDeadline(pending: PendingCall): number
	local anyPending: any = pending
	return if anyPending._Hold
		then pending.SentAt + math.min(anyPending._Timeout or 0, Caps.RpcNoHandlerWait)
		else math.huge
end

-- Timeouts and cleanup --------------------------------------------------------
-- A resumed caller can change the tables under examination. Collect expired calls
-- before settling them.
local function sweepOut(
	out: { [number]: PendingCall },
	now: number,
	earliest: number,
	due: { PendingCall }?
): (number, { PendingCall }?)
	for _, pending in out do
		local at = math.min(pending.Deadline, holdDeadline(pending))
		if now >= at then
			due = due or {}
			table.insert(due :: { PendingCall }, pending)
		else
			earliest = math.min(earliest, at)
		end
	end
	return earliest, due
end

local function expire(rt: Runtime, due: { PendingCall }, now: number, keyed: boolean)
	for _, pending in due do
		if pending.Thread == nil and pending.Cancel ~= nil and pending.Cancel.Cancelled then
			-- Cancellation came before token registration, so no request reached the
			-- peer.
			settle(rt, pending, RPC.Cancelled, nil, nil, true)
		elseif not pending.Settled and now >= holdDeadline(pending) then
			-- Release the hold's bytes before a resumed caller retries.
			sendCancel(rt, pending, true)
			settle(rt, pending, RPC.NoHandler, nil, nil)
		elseif settle(rt, pending, if pending.Queued and keyed then RPC.NoHandler else RPC.Timeout, nil, nil) then
			sendCancel(rt, pending)
		end
	end
end

local function watchdog(
	rt: Runtime,
	calls: { [number]: InboundCall },
	ps: Shapes.PlayerState?,
	now: number,
	earliest: number
): number
	for corr, call in calls do
		if now >= call.Deadline then
			-- A timeout releases the slot without undoing the handler's work. Unless
			-- CancelOnTimeout is set, the handler keeps running as a zombie.
			call.Zombie = true
			local context = call.Context -- tuple handlers have no context
			if context ~= nil then
				context.Cancelled = true
			end
			calls[corr] = nil
			freeSlot(ps, if call.IdemKey == nil then call.Member else nil)
			local thread = call.Thread
			if call.Member.Record.Options.CancelOnTimeout and thread ~= nil then
				pcall(rt.Scheduler.Cancel, thread)
				-- A cancelled runner cannot release its suspended slot. A handler
				-- registered late runs in its own thread and holds no such slot.
				local threads = if ps ~= nil then ps.SuspendedThreads else nil
				if ps ~= nil and threads ~= nil and threads[thread] then
					threads[thread] = nil
					if ps.SuspendedListeners > 0 then
						ps.SuspendedListeners -= 1
					end
				end
			elseif ps ~= nil and thread ~= nil and coroutine.status(thread) ~= "dead" then
				ps.Zombies += 1
			end
		else
			earliest = math.min(earliest, call.Deadline)
		end
	end
	return earliest
end

local function expireWaiting(rt: Runtime, state: RpcState, now: number, earliest: number): number
	local kept = {}
	for _, entry in state.Waiting do
		if now >= entry.Expires then
			local calls, ps = inbound(rt, entry.Player)
			local corr = entry.Call.Corr
			if calls ~= nil and calls[corr] == entry.Call then
				calls[corr] = nil
				freeSlot(ps, entry.Ms)
			end
			unredeemed(rt, entry.Ms, entry.Player, entry.Tickets, true)
			refuse(rt, entry.Ms, entry.Player, corr, RPC.NoHandler)
			if entry.Record ~= nil and ps ~= nil then
				Idempotency.Fail(rt, ps, entry.Record)
				answerParked(rt, entry.Ms, entry.Player, entry.Record, RPC.NoHandler)
			end
		else
			table.insert(kept, entry)
			earliest = math.min(earliest, entry.Expires)
		end
	end
	state.Waiting = kept
	return earliest
end

@native
local function sweep(rt: Runtime, now: number)
	local state = stateOf(rt)
	if now >= state.IdemAt then
		state.IdemAt = now + 1
		for ps in state.Idem do
			Idempotency.Expire(rt, ps, now)
			if ps.IdemCount == 0 then
				state.Idem[ps] = nil
			end
		end
		for player, entry in state.Silence do
			if now - entry.Last >= Caps.RpcSilentQuietSeconds then
				state.Silence[player] = nil
			end
		end
	end
	if now < state.Earliest then
		return
	end
	local earliest, due = math.huge, nil
	local outs = state.Out
	for owner in outs do
		local out = owner.RpcOut
		if next(out) ~= nil then
			earliest, due = sweepOut(out, now, earliest, due)
		else
			outs[owner] = nil
		end
	end
	local ins = state.In
	for calls, ps in ins do
		if next(calls) ~= nil then
			earliest = watchdog(rt, calls, ps or nil, now, earliest)
		else
			ins[calls] = nil
		end
	end
	if #state.Waiting > 0 then
		earliest = expireWaiting(rt, state, now, earliest)
	end
	state.Earliest = math.huge
	if due ~= nil then
		local cs = rt.Client
		expire(rt, due, now, cs ~= nil and (cs.State == "Keyed" or cs.State == "Ready"))
	end
	state.Earliest = math.min(state.Earliest, earliest)
end

function Rpc.Sweep(rt: Runtime, now: number): ()
	sweep(rt, now)
	local state = stateOf(rt)
	-- Silence alone needs no wake. The silenced check skips stale counts and the next
	-- sweep clears them.
	Wake.At(rt, if next(state.Idem) ~= nil then math.min(state.IdemAt, state.Earliest) else state.Earliest)
end

-- A resumed caller can insert a new call into this table. Collect the pending calls
-- before settling any.
local function settleAll(rt: Runtime, out: { [number]: PendingCall }?)
	if out == nil then
		return
	end
	local all: { PendingCall } = {}
	for _, pending in out do
		table.insert(all, pending)
	end
	for _, pending in all do
		settle(rt, pending, RPC.Disconnected, nil, nil)
	end
end

--- Rejects pending calls for the define immediately. On the server only calls to this
--- player are affected. A reload supplies its own reason in why.
function Rpc.Revoked(rt: Runtime, ds: Shapes.DefineState, player: Shapes.PlayerRef?, why: string?): ()
	local owner: any = if player ~= nil then rt.Sessions[player] else rt.Client
	if owner == nil then
		return
	elseif player ~= nil then
		Hold.Withdraw(rt, owner, ds, lateReply)
		if why == nil then
			local state = stateOf(rt)
			for _, entry in state.Waiting do
				if entry.Player == player and entry.Ms.Define == ds then
					entry.Expires = 0 -- ineligible for a later Handle
				end
			end
			expireWaiting(rt, state, rt.Clock.Now(), math.huge)
			Dispatch.Revoked(rt, ds, player)
		end
	end
	local matched: { PendingCall } = {}
	for _, pending: PendingCall in owner.RpcOut do
		if pending.Member.Define == ds then
			table.insert(matched, pending)
		end
	end
	local server = rt.Realm == "Server"
	for _, pending in matched do
		local ms = pending.Member
		local detail = if server
			then `{Const.Prefix}{ms.FullName}.Invoke: {why or `{ms.Define.Record.Name} was revoked from this player (Net.Server.Revoke)`}; the call was abandoned.`
			else Fanout.NotGranted(ms, "Invoke")
		settle(rt, pending, RPC.Rejected, nil, detail, (pending :: any)._Withdrawn)
	end
end

--- Drops requests still waiting for a handler because they carry the member's previous
--- types.
function Rpc.DropMember(rt: Runtime, ms: MemberState): ()
	local state = stateOf(rt)
	for _, entry in state.Waiting do
		if entry.Ms == ms then
			entry.Expires = 0
		end
	end
	expireWaiting(rt, state, rt.Clock.Now(), math.huge)
end

-- A new session reuses correlation ids from the beginning. Move unanswered calls to
-- negative ids that no request can use. Their handlers can run until their deadlines.
local function disown(state: RpcState, calls: { [number]: InboundCall })
	for corr, call in table.clone(calls) do
		if corr >= 0 then
			state.Disowned -= 1
			calls[corr], calls[state.Disowned] = nil, call
			call.Corr = state.Disowned
		end
	end
end

--- Settles pending calls when keys change or the session ends. Both peers do this
--- before reading frames under new keys.
function Rpc.Rekeyed(rt: Runtime, player: Shapes.PlayerRef?): ()
	local owner: any = rt.Client
	if rt.Realm == "Server" then
		owner = if player ~= nil then rt.Sessions[player] else nil
	end
	if owner ~= nil then
		settleAll(rt, owner.RpcOut)
		for corr in owner._Held or {} do
			lateReply(owner, corr) -- no reply due
		end
	end
	local calls = inbound(rt, player)
	if calls ~= nil then
		disown(stateOf(rt), calls)
	end
end

function Rpc.PlayerRemoving(rt: Runtime, player: Shapes.PlayerRef): ()
	local state = stateOf(rt)
	local session = rt.Sessions[player]
	-- Server.Close removes the session, but a caller it resumes can start another call
	-- before cleanup finishes.
	for owner in state.Out do
		session = if owner.Player == player then owner else session
	end
	if session ~= nil then
		state.Out[session] = nil
		settleAll(rt, session.RpcOut)
	end
	local ps = rt.PlayerStates[player]
	if ps ~= nil then
		state.In[ps.RpcIn], state.Idem[ps] = nil, nil
		for corr, call in ps.RpcIn do
			local context = call.Context
			if context ~= nil then
				context.Cancelled = true
			end
			local thread = call.Thread
			if thread ~= nil and call.Member.Record.Options.CancelOnTimeout then
				pcall(rt.Scheduler.Cancel, thread)
			end
			ps.RpcIn[corr] = nil
		end
		ps.RpcInFlight = 0
		table.clear(ps.RpcPerMember)
		ps.Zombies = 0
		Idempotency.Clear(rt, ps)
	end
	local kept = {}
	for _, entry in state.Waiting do
		if entry.Player ~= player then
			table.insert(kept, entry)
		end
	end
	state.Waiting = kept
	state.Silence[player] = nil
end

return Rpc
