--!optimize 2
--!strict
-- Dispatch stages events before running game code. A structural error discards the
-- frame, while a value error drops one record. Advance the cursor before callbacks so
-- a yield or error cannot replay an entry.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Types = require(script.Parent.Parent.Types)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Kept = require(script.Parent.Parent.Core.Kept)
local Signal = require(script.Parent.Parent.Core.Signal)
local Log = require(script.Parent.Parent.Features.Log)
local Stats = require(script.Parent.Parent.Features.Stats)
local Use = require(script.Parent.Parent.Features.Use)
local Values = require(script.Parent.Parent.Features.Values)
local PlayerState = require(script.Parent.Parent.Session.PlayerState)

type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState
type Listener = Shapes.Listener

local Caps = Defaults.Caps
local Drop = Const.Drop

local EVENT = 1 -- R lane or unknown lane for EmitLocal
local CALL = 2
-- An event queued before the first listener uses its negated arrival number as the
-- kind. Sorting from -1 down restores arrival order.
local REPLY = 4
-- Encoding the lane in the kind saves a header slot.
local EVENT_U = 5
local EVENT_B = 6
local EVENT_V = 7
local EVENT_KIND: { [string]: number } = { R = EVENT, U = EVENT_U, B = EVENT_B, V = EVENT_V }
local EVENT_LANE: { [number]: Shapes.Lane } = { [EVENT] = "R", [EVENT_U] = "U", [EVENT_B] = "B", [EVENT_V] = "V" }
-- Arguments follow six header slots for kind, member, player, wire bytes, argument
-- count and decoded heap.
local HEADER = 6
local STAGE_INITIAL = 1024
-- Keep room for a full frame of small events.
local STAGE_KEEP = 4096
local STAGE_CLEAR = 256
-- Use this many bytes when the parser supplies no count.
local DEFAULT_ENTRY_BYTES = 16
-- A queued entry costs its sender this overhead plus the larger of wire bytes and
-- decoded heap bytes.
local QUEUED_BYTES = 64
-- A client can pass a similar table as a tuple's second argument. This metatable
-- identifies a real Guard context.
local GUARD_CONTEXT = table.freeze({ __metatable = "Signet.GuardContext" })

local RpcModule: any = nil
local ViolationsModule: any = nil
local ShieldModule: any = nil
@native
local function shield(): any
	if ShieldModule == nil then
		ShieldModule = (require :: any)(script.Parent.Parent.Gate.Shield)
	end
	return ShieldModule
end
@native
local function rpc(): any
	if RpcModule == nil then
		RpcModule = (require :: any)(script.Parent.Parent.Rpc.Rpc)
	end
	return RpcModule
end
@native
local function violations(): any
	if ViolationsModule == nil then
		ViolationsModule = (require :: any)(script.Parent.Parent.Gate.Violations)
	end
	return ViolationsModule
end

type GuardContext = { Event: string, Now: number, LastAccepted: number }

type State = {
	Staged: { any },
	Cursor: number,
	Count: number,
	Last: number, -- base of the last staged entry (Dispatch.Tickets)
	Current: thread?,
	Parked: boolean,
	Active: boolean,
	Turn: number, -- Kept.Turn when Active was set
	Detail: boolean,
	Labelled: thread?,
	CurMs: MemberState?,
	CurPlayer: any,
	LList: { Listener },
	LIndex: number,
	LCount: number,
	LMs: MemberState?,
	LPlayer: any,
	LBase: number,
	LArgc: number,
	Ctx: GuardContext,
	LastAccepted: { [MemberState]: { [any]: number } },
	PreOrder: number,
	PreBytes: number, -- client bytes across pre-listener queues, capped at 1 MB
	Queued: { [MemberState]: boolean }, -- queues to visit on PlayerRemoving
	-- Meter handlers with their own CPU limits separately. A reply resumes server
	-- work, and another player's entry does not belong to the sender's budget either.
	MeterMs: MemberState?,
	MeterPlayer: any,
	MeterAt: number,
	Metered: number, -- seconds excluded from the owner's Server.HandlerCpu
	Owner: any, -- player whose frame Gate is dispatching, or nil
	OwnerTime: number?, -- frame arrival time on the server for Guards
	Excluding: boolean,
	Receipts: { [number]: { any } }?, -- ticket redemptions by staged entry base
}

type Queue = {
	Entries: { { any } }, -- player, count, bytes, heap, charge, args, optional order
	Head: number,
	Tail: number,
	PerPlayer: { [any]: number },
	Max: number,
}

local Dispatch = {}

local EMPTY: { Listener } = table.freeze({}) :: any
local WEAK_KEYS = table.freeze({ __mode = "k" })
local NATIVE = table.freeze({})
-- No listener can receive staged records marked GONE after a departure or revocation.
local GONE: any = { _Plain = { Connected = false }, Listeners = {}, Stats = { Received = 0, BytesIn = 0 } }

-- An event's _Plain holds its only listener when that listener can run alone. Refresh
-- it when listeners, Guards, waiters, Iter or yield state change. For calls, clear
-- Rpc's cached plan so planOf rebuilds it on the next request.
@native
local function refreshPlain(ms: MemberState)
	local anyMs: any = ms
	if ms.Record.Kind == "Call" then
		anyMs._Plain = nil
		return
	end
	local plain = #ms.Listeners == 1
		and #ms.Guards == 0
		and #ms.Waiters == 0
		and ms.IterQueue == nil
		and not ms.Yielded
		and ms.Record.Kind ~= "Value"
		and ms.Record.Options.HandlerCpu == nil
	anyMs._Plain = if plain then ms.Listeners[1] else false
end

function Dispatch.Init(rt: Runtime): ()
	if rt.Sched == nil then
		rt.Sched = {}
	end
	local state: State = {
		Staged = table.create(STAGE_INITIAL),
		Cursor = 0,
		Count = 0,
		Last = 0,
		Current = nil,
		Parked = false,
		Active = false,
		Turn = 0,
		Detail = false,
		CurMs = nil,
		CurPlayer = nil,
		LList = EMPTY,
		LIndex = 1,
		LCount = 0,
		LMs = nil,
		LPlayer = nil,
		LBase = 0,
		LArgc = 0,
		Ctx = setmetatable({ Event = "", Now = 0, LastAccepted = 0 }, GUARD_CONTEXT) :: any,
		LastAccepted = {},
		PreOrder = 0,
		PreBytes = 0,
		Queued = {},
		MeterMs = nil,
		MeterPlayer = nil,
		MeterAt = 0,
		Metered = 0,
		Owner = nil,
		OwnerTime = nil,
		Excluding = false,
		Receipts = nil,
	}
	rt.Sched.Dispatch = state
end

@native
local function stateOf(rt: Runtime): State
	return rt.Sched.Dispatch
end

@native
local function activePlayers(rt: Runtime): number
	local n = rt.Sched.ActivePlayers
	return if type(n) == "number" and n > 0 then n else 1
end
local function reportListenerError(rt: Runtime, state: State, err: any, co: thread)
	local ms = state.CurMs
	local name = if ms then ms.FullName else "?"
	-- Report the message and traceback without printing decoded payload values.
	local trace = debug.traceback(co, Signal.Text(err))
	Log.Throttled(
		rt,
		"LISTENER_ERROR:" .. name,
		"LISTENER_ERROR",
		"Error",
		Const.Prefix .. name .. " listener error: " .. trace,
		name,
		state.CurPlayer
	)
end
@native
local function callListener(fn: (...any) -> (), server: boolean, p: any, staged: { any }, base: number, n: number)
	if server then
		if n == 1 then
			fn(p, staged[base])
		elseif n == 0 then
			fn(p)
		elseif n == 2 then
			fn(p, staged[base], staged[base + 1])
		elseif n == 3 then
			fn(p, staged[base], staged[base + 1], staged[base + 2])
		elseif n == 4 then
			fn(p, staged[base], staged[base + 1], staged[base + 2], staged[base + 3])
		else
			fn(p, table.unpack(staged, base, base + n - 1))
		end
	else
		if n == 1 then
			fn(staged[base])
		elseif n == 0 then
			fn()
		elseif n == 2 then
			fn(staged[base], staged[base + 1])
		elseif n == 3 then
			fn(staged[base], staged[base + 1], staged[base + 2])
		elseif n == 4 then
			fn(staged[base], staged[base + 1], staged[base + 2], staged[base + 3])
		else
			fn(table.unpack(staged, base, base + n - 1))
		end
	end
end
@native
-- Queued events ---------------------------------------------------------------
local function newQueue(max: number): Queue
	return { Entries = {}, Head = 1, Tail = 0, PerPlayer = {}, Max = max }
end

@native
local function queueLength(q: Queue): number
	return q.Tail - q.Head + 1
end

@native
-- A zero charge means the sender owes nothing. Only pre-listener entries store a
-- negated arrival number after the arguments.
local function pack(
	p: any,
	bytes: number,
	heap: number,
	charged: number,
	staged: { any },
	base: number,
	n: number,
	pre: State?
): { any }
	local entry = table.create((if pre then 6 else 5) + n)
	if pre then
		pre.PreOrder += 1
		entry[6 + n] = -pre.PreOrder
	end
	entry[1] = p
	entry[2] = n
	entry[3] = bytes
	entry[4] = heap
	entry[5] = charged
	for j = 1, n do
		entry[5 + j] = staged[base + j - 1]
	end
	return entry
end

@native
local function push(q: Queue, entry: { any })
	local tail = q.Tail + 1
	q.Tail = tail
	q.Entries[tail] = entry
	local p = entry[1]
	if p ~= nil then
		q.PerPlayer[p] = (q.PerPlayer[p] or 0) + 1
	end
end

@native
local function pop(q: Queue): { any }?
	local head = q.Head
	if head > q.Tail then
		return nil
	end
	local entry = q.Entries[head]
	q.Entries[head] = nil
	if head == q.Tail then
		q.Head, q.Tail = 1, 0
	else
		q.Head = head + 1
	end
	local p = entry[1]
	if p ~= nil then
		local left = (q.PerPlayer[p] or 1) - 1
		q.PerPlayer[p] = if left > 0 then left else nil
	end
	return entry
end

@native
local function playerState(rt: Runtime, p: any): Shapes.PlayerState?
	if p == nil then
		return nil
	end
	return rt.PlayerStates[p]
end

-- An event that reaches no listener must not use up its tickets.
local function unredeem(rt: Runtime, state: State, ms: MemberState, p: any, i: number)
	local receipts = state.Receipts
	local note = if receipts ~= nil then receipts[i] else nil
	if note ~= nil then
		(receipts :: any)[i] = nil
		require(script.Parent.Parent.Security.Tickets).Unredeemed(rt, ms, p, note, false)
	end
end

-- Reliable and Unordered events can wait for their first subscriber.
@native
local function preQueue(
	rt: Runtime,
	state: State,
	ms: MemberState,
	p: any,
	staged: { any },
	base: number,
	n: number,
	bytes: number,
	heap: number
)
	local delivery = ms.Record.Options.Delivery
	if delivery ~= "Reliable" and delivery ~= "Unordered" then
		Stats.Drop(rt, ms, Drop.PreListener, p)
		unredeem(rt, state, ms, p, base - HEADER - 1)
		return
	end
	local q: Queue? = ms.PreQueue
	if rt.Realm == "Server" then
		local ps = playerState(rt, p)
		if ps == nil and p ~= nil then
			return -- an inbound hook removed the player
		end
		local cap = Caps.PreListenerC2S
		if q == nil then
			q = newQueue(cap)
			ms.PreQueue = q
			state.Queued[ms] = true
		end
		local queue = q :: Queue
		local quota = math.max(Caps.PreListenerC2SMinPerPlayer, math.ceil(cap / activePlayers(rt)))
		local charge = if ps ~= nil then math.max(bytes, heap) + QUEUED_BYTES else 0
		if
			queueLength(queue) >= cap
			or (p ~= nil and (queue.PerPlayer[p] or 0) >= quota)
			or (ps ~= nil and not PlayerState.Charge(rt, ps, charge))
		then
			-- A player over quota loses their own newest entry. Other players keep
			-- theirs.
			Stats.Drop(rt, ms, Drop.PreListener, p)
			unredeem(rt, state, ms, p, base - HEADER - 1)
			return
		end
		push(queue, pack(p, bytes, heap, charge, staged, base, n, state))
		if ps ~= nil then
			ps.PreListenerCount += 1
		end
		return
	end
	if q == nil then
		q = newQueue(Caps.PreListenerS2CEvents)
		ms.PreQueue = q
		state.Queued[ms] = true
	end
	local queue = q :: Queue
	local size = if bytes > 0 then bytes else DEFAULT_ENTRY_BYTES
	if queueLength(queue) >= Caps.PreListenerS2CEvents or state.PreBytes + size > Caps.PreListenerS2CBytes then
		Stats.Drop(rt, ms, Drop.PreListener, p)
		if rt.Studio and not ms.Warned.PRELISTENER_OVERFLOW then
			ms.Warned.PRELISTENER_OVERFLOW = true
			Log.Emit(
				rt,
				"PRELISTENER_OVERFLOW",
				"Warn",
				Const.Prefix
					.. ms.FullName
					.. " received more events before its first listener than the client keeps (4,096 events or 1 MB); "
					.. "connect On / Once earlier or use Net.Iter.",
				ms.FullName
			)
		end
		return
	end
	state.PreBytes += size
	push(queue, pack(p, size, 0, 0, staged, base, n, state))
end

@native
local function iterPush(
	rt: Runtime,
	ms: MemberState,
	p: any,
	staged: { any },
	base: number,
	n: number,
	bytes: number,
	heap: number
)
	local q: Queue = ms.IterQueue
	local quota = math.max(Caps.IterMinPerPlayer, math.ceil(q.Max / activePlayers(rt)))
	local ps = playerState(rt, p)
	local charge = if ps ~= nil then math.max(bytes, heap) + QUEUED_BYTES else 0
	if
		queueLength(q) >= q.Max
		or (p ~= nil and (q.PerPlayer[p] or 0) >= quota)
		or (ps ~= nil and not PlayerState.Charge(rt, ps, charge))
	then
		Stats.Drop(rt, ms, Drop.Iter, p)
		return
	end
	push(q, pack(p, bytes, heap, charge, staged, base, n))
	if ps ~= nil then
		ps.IterCount += 1
	end
end
@native
local function lastAccepted(state: State, ms: MemberState, p: any): number
	local byPlayer = state.LastAccepted[ms]
	if byPlayer == nil or p == nil then
		return 0
	end
	return byPlayer[p] or 0
end

-- Guards and delivery ---------------------------------------------------------
--- Excludes resumed threads and other players' callbacks from sender and member
--- budgets. Shield still measures the whole run.
@native
function Dispatch.Unmetered(rt: Runtime): number?
	local state = stateOf(rt)
	if not state.Active or state.Owner == nil or state.Excluding then
		return nil
	end
	state.Excluding = true
	return rt.Clock.Cpu()
end

@native
function Dispatch.Metered(rt: Runtime, started: number?): ()
	if started == nil then
		return
	end
	local state = stateOf(rt)
	state.Excluding = false
	local spent = rt.Clock.Cpu() - started
	state.Metered += spent
	if state.MeterMs ~= nil then
		state.MeterAt += spent
	end
end

-- A guard that counts or remembers uses something up when it passes. If a later guard
-- refuses the event, the earlier ones take that back, the last one first.
@native
local function takeBack(guards: { Shapes.GuardEntry }, last: number)
	for i = last, 1, -1 do
		local undo = guards[i].Undo
		if undo ~= nil then
			Signal.Sealed1(undo, nil)
		end
	end
end

--- Returns false and the text of the guard that refused, if it gave one.
@native
function Dispatch.CheckGuards(
	rt: Runtime,
	ms: MemberState,
	player: Shapes.PlayerRef?,
	stage: { any },
	at: number,
	argc: number
): (boolean, string?)
	local guards = ms.Guards
	if #guards == 0 then
		return true, nil
	end
	local state = stateOf(rt)
	local tuple = ms.Record.Tuple
	local ctx = state.Ctx
	-- Shield or CPU debt can delay a frame. Use its arrival time so Guards do not see
	-- delayed records as a burst.
	local ownerTime = state.OwnerTime
	local now = if ownerTime ~= nil and player ~= nil and player == state.Owner then ownerTime else rt.ServerTimeNow
	for index, entry in guards do
		entry.Undo = nil
		if entry.Connected then
			-- An earlier Guard may have changed the shared context. Reset it before
			-- each call.
			ctx.Event = ms.FullName
			ctx.Now = now
			ctx.LastAccepted = lastAccepted(state, ms, player)
			local ok: boolean, result: any, why: any, undo: any
			if tuple then
				ok, result, why, undo = Signal.SealedGuardList(entry.Fn, player, stage, at, at + argc - 1)
			else
				-- Without a payload, stage[at] belongs to the next record.
				ok, result, why, undo = Signal.SealedGuard(entry.Fn, player, if argc == 0 then nil else stage[at], ctx)
			end
			if not ok then
				why = "guard error: "
					.. Signal.Text(Signal.Refusal(result, "the guard yielded; a guard must return without yielding"))
				Log.Throttled(
					rt,
					"LISTENER_ERROR:" .. ms.FullName,
					"LISTENER_ERROR",
					"Error",
					Const.Prefix .. ms.FullName .. " " .. why,
					ms.FullName,
					player
				)
				result = false
			elseif type(result) ~= "boolean" then
				if not ms.Warned.GUARD_NOT_BOOLEAN then
					ms.Warned.GUARD_NOT_BOOLEAN = true
					Log.Emit(
						rt,
						"GUARD_NOT_BOOLEAN",
						"Warn",
						Const.Prefix
							.. ms.FullName
							.. " Guard returned "
							.. typeof(result)
							.. " instead of a boolean; the event is rejected. Return true to accept.",
						ms.FullName
					)
				end
				result, why = false, `the guard returned {typeof(result)} instead of a boolean`
			end
			if not result then
				takeBack(guards, index - 1)
				local text = if type(why) == "string" then Signal.Brief(why) else ""
				local detail = if text ~= "" then text else nil
				if player ~= nil then
					local severity = if rt.Config.Server.GuardStrike == "Low" then "Low" else "Info"
					violations().Strike(rt, player, "Guard", ms.FullName, severity, detail)
				end
				return false, detail
			end
			if type(undo) == "function" then
				entry.Undo = undo
			end
		end
	end
	if player ~= nil then
		if rt.PlayerStates[player] == nil then
			return false, nil -- a guard removed the player
		end
		local byPlayer = state.LastAccepted[ms]
		if byPlayer == nil then
			byPlayer = {}
			state.LastAccepted[ms] = byPlayer
		end
		byPlayer[player] = now
	end
	return true, nil
end
@native
local function deliver(
	rt: Runtime,
	state: State,
	ms: MemberState,
	p: any,
	staged: { any },
	base: number,
	n: number,
	bytes: number,
	heap: number
)
	-- Resume waiters with Spawn, never with Defer. Spawn runs them at once and one may
	-- subscribe again before it returns, so detach the list first. Skip threads already
	-- cancelled by CancelOnTimeout.
	local waiters, list, iter = ms.Waiters, ms.Listeners, ms.IterQueue
	local taken = false
	if #waiters > 0 then
		ms.Waiters = {}
		refreshPlain(ms)
		local server = rt.Realm == "Server"
		local started = Dispatch.Unmetered(rt)
		for _, thread in waiters do
			if coroutine.status(thread) ~= "suspended" then
				continue
			end
			taken = true
			if server then
				rt.Scheduler.Spawn(thread, p, table.unpack(staged, base, base + n - 1))
			else
				rt.Scheduler.Spawn(thread, table.unpack(staged, base, base + n - 1))
			end
		end
		Dispatch.Metered(rt, started)
	end
	if iter ~= nil and iter == ms.IterQueue then
		iterPush(rt, ms, p, staged, base, n, bytes, heap)
	end
	if #list > 0 then
		state.LList = list
		state.LIndex = 1
		state.LCount = #list
		state.LMs = ms
		state.LPlayer = p
		state.LBase = base
		state.LArgc = n
	elseif not ms.Subscribed and not taken then
		preQueue(rt, state, ms, p, staged, base, n, bytes, heap)
	end
end

-- Exclude metered time from the sender's charge. Shield charges the member's
-- HandlerCpu when the entry has a player.
@native
local function closeMeter(rt: Runtime, state: State)
	local ms = state.MeterMs :: MemberState
	local spent = rt.Clock.Cpu() - state.MeterAt
	state.MeterMs = nil
	state.Metered += spent
	local p = state.MeterPlayer
	if p == nil then
		return
	end
	state.MeterPlayer = nil
	local ps = rt.PlayerStates[p]
	if ps ~= nil then
		shield().ChargeMember(rt, ps, ms, spent, rt.Clock.Now())
	end
end

@native
local function runEntry(rt: Runtime, state: State, staged: { any }, i: number)
	local kind = staged[i + 1]
	local ms: MemberState = staged[i + 2]
	local p = staged[i + 3]
	local bytes = staged[i + 4]
	local n = staged[i + 5]
	if ms == GONE then
		return
	end
	state.CurMs = ms
	state.CurPlayer = p
	if p ~= nil and kind ~= REPLY and ms.Record.Options.HandlerCpu ~= nil and rt.Realm == "Server" then
		state.MeterMs = ms
		state.MeterPlayer = p
		state.MeterAt = rt.Clock.Cpu()
	elseif state.Owner ~= nil and (kind == REPLY or p ~= state.Owner) then
		-- A reply resumes server code after a yield. A listener can also drain
		-- another player's queue.
		state.MeterMs = ms
		state.MeterAt = rt.Clock.Cpu()
	end
	if kind == CALL then
		if bytes ~= 0 then
			ms.Stats.Received += 1
			ms.Stats.BytesIn += bytes
		end
		rpc().OnRequest(
			rt,
			ms,
			p,
			staged[i + HEADER + 1],
			staged[i + HEADER + 2],
			staged[i + HEADER + 3],
			staged,
			i + HEADER + 5,
			n - 5,
			staged[i + HEADER + n],
			staged[i + HEADER + 4],
			bytes
		)
		return
	elseif kind == REPLY then
		rpc().Settle(rt, staged[i + HEADER + 1], staged[i + HEADER + 2], staged[i + HEADER + 3], staged[i + HEADER + 4])
		return
	end
	local base = i + HEADER + 1
	local lane = EVENT_LANE[kind]
	if lane ~= nil then
		if p ~= nil and ms.Yielded then
			local ps = rt.PlayerStates[p]
			if
				ps ~= nil
				and ps.SuspendedListeners >= Caps.SuspendedListeners
				and Stats.CountSuspended(ps) >= Caps.SuspendedListeners
			then
				Stats.Drop(rt, ms, Drop.Suspended, p)
				unredeem(rt, state, ms, p, i)
				return
			end
		end
		local stats = ms.Stats
		stats.Received += 1
		stats.BytesIn += bytes
		if ms.Record.Kind == "Value" then
			if n == 3 then
				Values.Apply(rt, ms, staged[base], staged[base + 1], staged[base + 2])
			else
				Values.Apply(rt, ms, staged[base])
			end
			return
		end
		local ps = if p ~= nil then rt.PlayerStates[p] else nil
		if Use.Active(rt) and not Use.Inbound(rt, ms, p, bytes, staged, base, base + n - 1) then
			Stats.Drop(rt, ms, Drop.UseVeto, p)
			unredeem(rt, state, ms, p, i)
			return
		end
		if #ms.Guards > 0 then
			local passed, why = Dispatch.CheckGuards(rt, ms, p, staged, base, n)
			if not passed then
				Stats.Drop(rt, ms, Drop.Guard, p, why)
				unredeem(rt, state, ms, p, i)
				return
			end
		end
		if ps ~= nil and rt.PlayerStates[p] ~= ps then
			return -- a hook or a guard has kicked the sender
		end
		local debugState: any = rt.Debug
		local tap: ((...any) -> ())? = if debugState ~= nil then debugState.Tap else nil
		if tap ~= nil then
			tap("In", p, ms, lane, bytes, table.unpack(staged, base, base + n - 1))
		end
	end
	deliver(rt, state, ms, p, staged, base, n, bytes, staged[i + 6])
end
-- Listener threads ------------------------------------------------------------
--- Releases the suspended listener's slot when its coroutine returns.
@native
function Dispatch.Returned(rt: Runtime, p: any): ()
	if p == nil then
		return
	end
	local ps = rt.PlayerStates[p]
	if ps ~= nil and ps.SuspendedListeners > 0 then
		local threads = ps.SuspendedThreads
		if threads ~= nil then
			threads[coroutine.running()] = nil
		end
		ps.SuspendedListeners -= 1
	end
end

@native
local function closeLabel(state: State, co: thread)
	if state.Labelled == co then
		state.Labelled = nil
		debug.profileend()
	end
end

@native
local function runner(rt: Runtime, state: State)
	local self = coroutine.running()
	local server = rt.Realm == "Server"
	while true do
		while true do
			local staged = state.Staged
			if state.LIndex <= state.LCount then
				local j = state.LIndex
				-- If a listener yields, a fresh runner needs the next index.
				state.LIndex = j + 1
				local listener = state.LList[j]
				if listener.Connected then
					if listener.Once then
						(listener :: any)._Conn:Disconnect()
					end
					local p = state.LPlayer
					if state.Detail then
						debug.profilebegin((state.LMs :: MemberState).Record.Label)
						state.Labelled = self
						callListener(listener.Callback, server, p, staged, state.LBase, state.LArgc)
						closeLabel(state, self)
					else
						callListener(listener.Callback, server, p, staged, state.LBase, state.LArgc)
					end
					if state.Current ~= self then
						Dispatch.Returned(rt, p)
						return
					end
				end
			elseif state.Cursor < state.Count then
				if state.MeterMs ~= nil then
					closeMeter(rt, state)
				end
				local i = state.Cursor
				local n = staged[i + 5]
				state.Cursor = i + HEADER + n
				local ms: any = staged[i + 2]
				local p = staged[i + 3]
				local debugState: any = rt.Debug
				local use: any = rt.Use
				local owner = state.Owner
				if
					ms._Plain
					and EVENT_LANE[staged[i + 1]] ~= nil
					and (owner == nil or p == owner)
					and use ~= nil
					and #use.Inbound == 0
					and (debugState == nil or debugState.Tap == nil)
				then
					local stats = ms.Stats
					local kind = staged[i + 1]
					state.CurMs = ms
					state.CurPlayer = p
					while true do
						stats.Received += 1
						stats.BytesIn += staged[i + 4]
						local listener = ms.Listeners[1]
						if listener ~= nil and listener.Connected then
							if listener.Once then
								(listener :: any)._Conn:Disconnect()
							end
							local fn = listener.Callback
							local base = i + HEADER + 1
							if state.Detail then
								debug.profilebegin(ms.Record.Label)
								state.Labelled = self
								callListener(fn, server, p, staged, base, n)
								closeLabel(state, self)
							elseif n == 1 then
								if server then
									fn(p, staged[base])
								else
									fn(staged[base])
								end
							elseif n == 2 then
								if server then
									fn(p, staged[base], staged[base + 1])
								else
									fn(staged[base], staged[base + 1])
								end
							else
								callListener(fn, server, p, staged, base, n)
							end
						end
						if state.Current ~= self then
							Dispatch.Returned(rt, p)
							return
						end
						-- A listener can change hooks, taps, queued entries or its
						-- own _Plain flag. Check again before continuing.
						i += HEADER + n
						debugState = rt.Debug
						if
							i >= state.Count
							or staged[i + 2] ~= ms
							or staged[i + 3] ~= p
							or staged[i + 1] ~= kind
							or not ms._Plain
							or #use.Inbound ~= 0
							or (debugState ~= nil and debugState.Tap ~= nil)
						then
							break
						end
						n = staged[i + 5]
						state.Cursor = i + HEADER + n
					end
				else
					runEntry(rt, state, staged, i)
					if state.Current ~= self then
						Dispatch.Returned(rt, p)
						return
					end
				end
			else
				break
			end
		end
		state.Parked = true
		coroutine.yield()
		state.Parked = false
	end
end

@native
local function pending(state: State): boolean
	return state.Cursor < state.Count or state.LIndex <= state.LCount
end

-- A yield disqualifies the member from direct delivery and counts against the
-- player's suspended listener limit.
local function suspended(rt: Runtime, state: State, thread: thread)
	if state.CurMs then
		(state.CurMs :: MemberState).Yielded = true
		refreshPlain(state.CurMs :: MemberState)
	end
	local ps = playerState(rt, state.CurPlayer)
	if ps ~= nil then
		-- Stats.CountSuspended accounts for listeners that error or are cancelled
		-- after yielding and never return here.
		local threads = ps.SuspendedThreads
		if threads == nil then
			threads = setmetatable({}, WEAK_KEYS) :: any
			ps.SuspendedThreads = threads
		end
		(threads :: { [thread]: boolean })[thread] = true
		ps.SuspendedListeners += 1
	end
end

--- Handles a yield or error from a listener that Gate.OnR calls directly.
function Dispatch.Left(rt: Runtime, co: thread, ok: boolean, err: any): ()
	local state = stateOf(rt)
	if ok then
		suspended(rt, state, co)
	else
		reportListenerError(rt, state, err, co)
	end
end

-- The engine stops a script that runs too long, and Signet's handler with it when the
-- script is a listener. Active then stays set, and no event would reach a listener again.
local function cutOff(state: State): boolean
	local co = state.Current
	local status = if co ~= nil then coroutine.status(co) else "dead"
	if status == "normal" or status == "running" then
		return false
	end
	state.Current, state.MeterMs = nil, nil
	return true
end

--- Returns the seconds to exclude from the sender's CPU charge. Guards use the
--- frame's arrival time. With rest set, finishes the run Gate started, even if no
--- entries remain.
@native
function Dispatch.Run(rt: Runtime, owner: any?, ownerTime: number?, rest: boolean?): number
	local state = stateOf(rt)
	if not rest then
		if state.Active then
			if state.Turn == Kept.Turn or not cutOff(state) then
				-- The active runner drains entries added by callbacks in order.
				return 0
			end
		elseif not pending(state) then
			return 0
		end
		state.Active, state.Turn = true, Kept.Turn
		state.Metered = 0
		state.Owner = owner
		state.OwnerTime = ownerTime
		state.Excluding = false
	end
	local studio = rt.Studio
	state.Detail = studio and rt.Config.Debug.ProfileDetail
	while pending(state) do
		local co = state.Current
		local fresh = co == nil
		if co == nil then
			co = Signal.Make(runner)
			state.Current = co
		end
		local thread = co :: thread
		state.Parked = false
		-- Starting new Studio runners through the scheduler makes script errors
		-- clickable. Parked runners resume directly.
		local ok: boolean, err: any
		if not fresh then
			ok, err = coroutine.resume(thread)
		elseif studio then
			rt.Scheduler.Spawn(thread, rt, state)
			ok, err = coroutine.status(thread) ~= "dead", NATIVE
		else
			ok, err = coroutine.resume(thread, rt, state)
		end
		if not ok then
			state.Current = nil
			closeLabel(state, thread)
			if not studio then
				reportListenerError(rt, state, err, thread)
			elseif err ~= NATIVE then
				rt.Scheduler.Spawn(error, debug.traceback(thread, Signal.Text(err)), 0)
			end
		elseif not state.Parked then
			-- This thread yielded inside a listener. Continue on a fresh runner.
			state.Current = nil
			closeLabel(state, thread)
			suspended(rt, state, thread)
		end
	end
	if state.MeterMs ~= nil then
		closeMeter(rt, state)
	end
	local receipts = state.Receipts
	if receipts ~= nil then
		table.clear(receipts)
	end
	-- A suspended runner can still hold the staging table. Empty it even if it will
	-- be replaced.
	local staged = state.Staged
	if state.Count >= STAGE_CLEAR then
		table.clear(staged)
		if state.Count > STAGE_KEEP then
			state.Staged = table.create(STAGE_INITIAL)
		end
	else
		for i = 1, state.Count do
			staged[i] = nil
		end
	end
	state.Cursor, state.Count, state.Last = 0, 0, 0
	if state.LList ~= EMPTY then
		state.LList = EMPTY
		state.LIndex, state.LCount = 1, 0
		state.LMs, state.LPlayer = nil, nil
	end
	state.CurMs, state.CurPlayer = nil, nil
	state.Owner, state.OwnerTime = nil, nil
	state.Excluding = false
	state.Active = false
	return state.Metered
end

--- Finishes a stopped run when no later frame does. The periodic checks of both sides
--- call this. A run in progress has an open handler or a running listener thread.
function Dispatch.Resume(rt: Runtime): ()
	local state = stateOf(rt)
	if state.Active and Kept.Open == nil and cutOff(state) then
		Dispatch.Run(rt, state.Owner, state.OwnerTime, true)
	end
end

-- Staging and rollback --------------------------------------------------------
@native
function Dispatch.Busy(rt: Runtime): boolean
	local state = stateOf(rt)
	return state.Active or pending(state)
end
@native
function Dispatch.Mark(rt: Runtime): number
	return stateOf(rt).Count
end

@native
function Dispatch.Rollback(rt: Runtime, mark: number): ()
	local state = stateOf(rt)
	local staged = state.Staged
	local receipts = state.Receipts
	local e = mark
	while e < state.Count do
		if staged[e + 1] == REPLY then
			-- The reply never took effect. A later reply can still settle the call.
			staged[e + HEADER + 1]._Replied = nil
		elseif receipts ~= nil then
			receipts[e] = nil
		end
		e += HEADER + staged[e + 5]
	end
	for i = mark + 1, state.Count do
		staged[i] = nil
	end
	if mark < state.Count then
		state.Count = mark
		if state.Last >= mark then
			state.Last = 0
		end
	end
end

--- Drops the events of a frame whose reading was stopped. The last one can lack values,
--- and receive writes values before it counts them.
function Dispatch.Forget(rt: Runtime): ()
	local state = stateOf(rt)
	if not state.Active then
		Dispatch.Rollback(rt, 0)
		table.clear(state.Staged)
	end
end

@native
function Dispatch.StageEvent(
	rt: Runtime,
	ms: MemberState,
	player: Shapes.PlayerRef?,
	argc: number,
	lane: Shapes.Lane?
): ({ any }, number)
	local state = stateOf(rt)
	local staged = state.Staged
	local i = state.Count
	staged[i + 1] = if lane ~= nil then EVENT_KIND[lane] or EVENT else EVENT
	staged[i + 2] = ms
	staged[i + 3] = player
	staged[i + 4] = 0
	staged[i + 5] = argc
	staged[i + 6] = 0
	state.Count = i + HEADER + argc
	state.Last = i
	return staged, i + HEADER + 1
end

@native
function Dispatch.StageCall(
	rt: Runtime,
	ms: MemberState,
	player: Shapes.PlayerRef?,
	corr: number,
	argc: number,
	key: string?,
	verdict: number,
	arrivedAt: number?
): ({ any }, number)
	local state = stateOf(rt)
	local staged = state.Staged
	local i = state.Count
	staged[i + 1] = CALL
	staged[i + 2] = ms
	staged[i + 3] = player
	staged[i + 4] = 0
	staged[i + 5] = 5 + argc -- four call fields, arguments and ticket note
	staged[i + HEADER + 1] = corr
	staged[i + HEADER + 2] = key
	staged[i + HEADER + 3] = verdict
	staged[i + HEADER + 4] = arrivedAt
	staged[i + HEADER + 5 + argc] = nil
	state.Count = i + HEADER + 5 + argc
	state.Last = i
	return staged, i + HEADER + 5
end

--- Stages consecutive records while the decoder succeeds without callbacks. Returns
--- the count and next cursor. A failed body leaves no staged entry or heap charge.
@native
function Dispatch.StageRun(
	rt: Runtime,
	ms: MemberState,
	player: Shapes.PlayerRef?,
	lane: Shapes.Lane?,
	argc: number,
	n: number,
	decode: Shapes.DecodeFn,
	r: Shapes.Reader,
	c: number,
	idLen: number
): (number, number)
	local state = stateOf(rt)
	local staged = state.Staged
	local kind = if lane ~= nil then EVENT_KIND[lane] or EVENT else EVENT
	local i = state.Count
	local done = 0
	while done < n do
		local heap = r.HeapUsed
		r.FailStatus = 0
		local status, nextC = decode(r, c, staged, i + HEADER + 1)
		if status ~= 0 or r.FailStatus ~= 0 then
			r.HeapUsed = heap
			for k = i + HEADER + 1, i + HEADER + argc do
				staged[k] = nil
			end
			break
		end
		staged[i + 1] = kind
		staged[i + 2] = ms
		staged[i + 3] = player
		staged[i + 4] = nextC - c + idLen
		staged[i + 5] = argc
		staged[i + 6] = r.HeapUsed - heap
		c = nextC
		i += HEADER + argc
		done += 1
	end
	if done > 0 then
		state.Count = i
		state.Last = i - HEADER - argc
	end
	return done, c
end

@native
function Dispatch.Receipt(rt: Runtime, base: number, receipt: { any }): ()
	local state = stateOf(rt)
	local receipts: { [number]: { any } } = state.Receipts or {}
	state.Receipts = receipts
	receipts[base] = receipt
end

@native
function Dispatch.Tickets(rt: Runtime, verdict: number, note: any): ()
	local state = stateOf(rt)
	local staged, last = state.Staged, state.Last
	staged[last + HEADER + 3] = verdict
	staged[last + HEADER + staged[last + 5]] = note
end

--- Stages a reply after earlier events so a later structural error rolls back the
--- reply too.
@native
function Dispatch.StageReply(rt: Runtime, ms: MemberState, call: any, status: number, value: any, detail: string?): ()
	local state = stateOf(rt)
	local staged = state.Staged
	local i = state.Count
	staged[i + 1] = REPLY
	staged[i + 2] = ms
	staged[i + 3] = nil
	staged[i + 4] = 0
	staged[i + 5] = 4
	staged[i + HEADER + 1] = call
	staged[i + HEADER + 2] = status
	staged[i + HEADER + 3] = value
	staged[i + HEADER + 4] = detail
	state.Count = i + HEADER + 4
	state.Last = i
end

-- Wire/Records fills in the byte count and arguments at these offsets from the entry
-- base.
Dispatch.EventArgs = HEADER + 1
Dispatch.CallArgs = HEADER + 5
Dispatch.BytesAt = 4
Dispatch.HeapAt = 6
Dispatch.EventV = EVENT_V
Dispatch.EventKind = EVENT_KIND
Dispatch.ReplyKind = REPLY
Dispatch.Header = HEADER
-- Wire/Records can decode these modes without calling game code.
Dispatch.Leaf = { Numeric = true, Plain = true, Struct = true }

-- Subscriptions ---------------------------------------------------------------
local function stageDeliver(state: State, ms: MemberState, entry: { any })
	local staged = state.Staged
	local i = state.Count
	local n = entry[2]
	staged[i + 1] = entry[6 + n]
	staged[i + 2] = ms
	staged[i + 3] = entry[1]
	staged[i + 4] = entry[3]
	staged[i + 5] = n
	staged[i + 6] = entry[4]
	for j = 1, n do
		staged[i + HEADER + j] = entry[5 + j]
	end
	state.Count = i + HEADER + n
end
local function releasePre(rt: Runtime, state: State, entry: { any })
	local p = entry[1]
	if rt.Realm == "Server" then
		local ps = playerState(rt, p)
		if ps ~= nil then
			if ps.PreListenerCount > 0 then
				ps.PreListenerCount -= 1
			end
			PlayerState.Release(rt, ps, entry[5])
		end
	else
		state.PreBytes = math.max(0, state.PreBytes - entry[3])
	end
end

@native
local function releaseIter(rt: Runtime, entry: { any })
	local ps = playerState(rt, entry[1])
	if ps ~= nil then
		if ps.IterCount > 0 then
			ps.IterCount -= 1
		end
		PlayerState.Release(rt, ps, entry[5])
	end
end

-- Deliver events queued before the first subscription in arrival order through the
-- runner.
local function subscribe(rt: Runtime, ms: MemberState)
	if ms.Subscribed then
		return
	end
	ms.Subscribed = true
	local q: Queue? = ms.PreQueue
	if q == nil then
		return
	end
	ms.PreQueue = nil
	local state = stateOf(rt)
	if ms.IterQueue == nil then
		state.Queued[ms] = nil -- no queue left for PlayerRemoving
	end
	-- A listener can subscribe to another event mid-run. That event's queued entries
	-- predate the entries still waiting behind the cursor, so make room ahead of
	-- them.
	local tail = state.Count
	local gap = 0
	if q.Head <= q.Tail and state.Active and state.Cursor < tail then
		for i = q.Head, q.Tail do
			gap += HEADER + q.Entries[i][2]
		end
		local first = state.Cursor
		table.move(state.Staged, first + 1, tail, first + 1 + gap, state.Staged)
		local receipts = state.Receipts
		if receipts ~= nil then
			for i = tail - 1, first, -1 do
				if receipts[i] ~= nil then
					receipts[i + gap] = receipts[i]
					receipts[i] = nil
				end
			end
		end
		if state.Last >= first then
			state.Last += gap
		end
		state.Count = first
	end
	local staged, read = state.Staged, state.Cursor + gap
	while true do
		local entry = pop(q)
		if entry == nil then
			break
		end
		-- A previous subscription may have inserted another queue. Merge both in
		-- arrival order.
		while gap > 0 and read < tail + gap and staged[read + 1] < 0 and staged[read + 1] > entry[6 + entry[2]] do
			local size = HEADER + staged[read + 5]
			table.move(staged, read + 1, read + size, state.Count + 1, staged)
			read += size
			state.Count += size
		end
		releasePre(rt, state, entry)
		stageDeliver(state, ms, entry)
	end
	if gap > 0 then
		state.Count = tail + gap
	end
	Dispatch.Run(rt)
end

local function insertCopy<T>(list: { T }, item: T): { T }
	local copy = table.clone(list)
	table.insert(copy, item)
	return copy
end

local function removeCopy<T>(list: { T }, item: T): { T }
	local index = table.find(list, item)
	if index == nil then
		return list
	end
	local copy = table.clone(list)
	table.remove(copy, index)
	return copy
end

function Dispatch.Connect(rt: Runtime, ms: MemberState, callback: (...any) -> (), once: boolean): Types.Connection
	local listener: Listener = { Callback = callback, Once = once, Connected = true }
	ms.Listeners = insertCopy(ms.Listeners, listener)
	refreshPlain(ms)
	local connection = Signal.Connection.New(function()
		listener.Connected = false
		ms.Listeners = removeCopy(ms.Listeners, listener)
		refreshPlain(ms)
	end)
	local anyListener: any = listener
	anyListener._Conn = connection
	subscribe(rt, ms)
	return connection
end

--- Takes one event without subscribing. Until the first On, Once or Iter, later
--- events keep queuing between Wait calls.
function Dispatch.Wait(rt: Runtime, ms: MemberState): ...any
	if not ms.Subscribed then
		local q: Queue? = ms.PreQueue
		local first = if q ~= nil then pop(q) else nil
		if first ~= nil then
			releasePre(rt, stateOf(rt), first)
			local n = first[2]
			if rt.Realm == "Server" then
				return first[1], table.unpack(first, 6, 5 + n)
			end
			return table.unpack(first, 6, 5 + n)
		end
	end
	if table.isfrozen(ms.Waiters) then
		ms.Waiters = {}
	end
	local thread = coroutine.running()
	table.insert(ms.Waiters, thread)
	refreshPlain(ms)
	if rt.Watched ~= nil then
		return rt.Watched(ms.FullName .. ".Wait", function()
			local index = table.find(ms.Waiters, thread)
			if index ~= nil then
				table.remove(ms.Waiters, index)
				refreshPlain(ms)
			end
		end)
	end
	return coroutine.yield()
end

-- selene: allow(unused_variable) -- the shared signature keeps every parameter
function Dispatch.Guard(rt: Runtime, ms: MemberState, guard: (...any) -> any): Types.Connection
	local entry: Shapes.GuardEntry = { Fn = guard, Connected = true, Undo = nil }
	ms.Guards = insertCopy(ms.Guards, entry)
	refreshPlain(ms)
	return Signal.Connection.New(function()
		entry.Connected = false
		ms.Guards = removeCopy(ms.Guards, entry)
		refreshPlain(ms)
	end)
end

function Dispatch.Iter(rt: Runtime, ms: MemberState, max: number?): () -> (number?, ...any)
	local limit = max or Caps.IterMax
	local q: Queue? = ms.IterQueue
	if q == nil then
		q = newQueue(limit)
		ms.IterQueue = q
		refreshPlain(ms)
		stateOf(rt).Queued[ms] = true
		subscribe(rt, ms)
	else
		(q :: Queue).Max = limit
	end
	local queue = q :: Queue
	local server = rt.Realm == "Server"
	local index = 0
	return @native function(): (number?, ...any)
		local entry = pop(queue)
		if entry == nil then
			return nil
		end
		local p = entry[1]
		releaseIter(rt, entry)
		index += 1
		local n = entry[2]
		if server then
			return index, p, table.unpack(entry, 6, 5 + n)
		end
		return index, table.unpack(entry, 6, 5 + n)
	end
end

function Dispatch.EmitLocal(rt: Runtime, ms: MemberState, player: Shapes.PlayerRef?, ...: any): ()
	local n = select("#", ...)
	local stage, at = Dispatch.StageEvent(rt, ms, player, n)
	for j = 1, n do
		stage[at + j - 1] = (select(j, ...))
	end
	Dispatch.Run(rt)
end

-- Departures and revocation ---------------------------------------------------
-- Removes the player's entries and returns their total charge and count.
-- selene: allow(unused_variable) -- the shared signature keeps every parameter
local function purge(rt: Runtime, q: Queue, player: any): (number, number)
	if q.PerPlayer[player] == nil then
		return 0, 0
	end
	local removed, charged = 0, 0
	local kept = {}
	for i = q.Head, q.Tail do
		local entry = q.Entries[i]
		if entry[1] == player then
			removed += 1
			charged += entry[5]
		else
			table.insert(kept, entry)
		end
	end
	if removed > 0 then
		q.Entries = kept
		q.Head, q.Tail = 1, #kept
		q.PerPlayer[player] = nil
	end
	return charged, removed
end

-- A handler can remove the sender or revoke a grant before later records in the same
-- frame reach their listeners.
local function forget(state: State, player: any, ds: Shapes.DefineState?)
	local staged, e = state.Staged, state.Cursor
	while e < state.Count do
		if staged[e + 3] == player and staged[e + 1] ~= REPLY and (ds == nil or staged[e + 2].Define == ds) then
			staged[e + 1], staged[e + 2] = EVENT, GONE
		end
		e += HEADER + staged[e + 5]
	end
end

--- Discards records for the revoked define that game code has yet to see, even if
--- they arrived before revocation.
function Dispatch.Revoked(rt: Runtime, ds: Shapes.DefineState, player: Shapes.PlayerRef): ()
	local state = stateOf(rt)
	local ps = rt.PlayerStates[player]
	for ms in state.Queued do
		if ms.Define ~= ds then
			continue
		end
		local pre: Queue?, iter: Queue? = ms.PreQueue, ms.IterQueue
		local charged, waited, polled = 0, 0, 0
		if pre ~= nil then
			charged, waited = purge(rt, pre, player)
		end
		if iter ~= nil then
			local more
			more, polled = purge(rt, iter, player)
			charged += more
		end
		if ps ~= nil then
			ps.PreListenerCount -= waited
			ps.IterCount -= polled
			PlayerState.Release(rt, ps, charged)
		end
	end
	forget(state, player, ds)
end

function Dispatch.PlayerRemoving(rt: Runtime, player: Shapes.PlayerRef): ()
	local state = stateOf(rt)
	local charged = 0
	for ms in state.Queued do
		local pre: Queue? = ms.PreQueue
		if pre ~= nil then
			charged += (purge(rt, pre, player))
		end
		-- Iter still delivers a departed player's entries on the next drain. Only the
		-- player's quota key can go.
		local iter: Queue? = ms.IterQueue
		if iter ~= nil then
			iter.PerPlayer[player] = nil
		end
	end
	for _, byPlayer in state.LastAccepted do
		byPlayer[player] = nil
	end
	forget(state, player)
	local ps = rt.PlayerStates[player]
	if ps ~= nil then
		ps.PreListenerCount = 0
		ps.IterCount = 0
		PlayerState.Release(rt, ps, charged)
	end
end

--- Releases queued charges on rebinding because a removed or replaced member cannot
--- deliver its queues.
function Dispatch.DropMember(rt: Runtime, ms: MemberState): ()
	local state = stateOf(rt)
	local pre: Queue? = ms.PreQueue
	if pre ~= nil then
		ms.PreQueue = nil
		for i = pre.Head, pre.Tail do
			releasePre(rt, state, pre.Entries[i])
		end
	end
	local iter: Queue? = ms.IterQueue
	if iter ~= nil then
		for i = iter.Head, iter.Tail do
			releaseIter(rt, iter.Entries[i])
		end
		iter.Entries, iter.Head, iter.Tail = {}, 1, 0
		table.clear(iter.PerPlayer)
	end
	state.Queued[ms] = nil
	state.LastAccepted[ms] = nil
end

return Dispatch
