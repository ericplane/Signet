--!native
--!optimize 2
--!strict
-- The server charges outbound bytes including wire overhead and sheds excess backlog.
-- Broadcasts can put the main bucket in debt but cannot spend the unicast reserve.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Bucket = require(script.Parent.Parent.Gate.Bucket)
local Stats = require(script.Parent.Parent.Features.Stats)
local Log = require(script.Parent.Parent.Features.Log)
local Values = require(script.Parent.Parent.Features.Values)
local Stream = require(script.Parent.Stream)

type Runtime = Shapes.Runtime
type ServerSession = Shapes.ServerSession

local Caps = Defaults.Caps
local CALL_BYTES = 12
local REF_BYTES = Const.Wire.RefReserve
local MAX_S2C = Const.Wire.MaxS2CFrame
local MIN_S2C = Const.Wire.MaxRelFrame
local BACKLOG_SIGNAL_SECONDS = 1
local RESYNC_SECONDS = 10
local WARN_SECONDS = 60
local JOIN_EVERY = 32 -- broadcasts between attempts to rejoin the shared bucket

local WINDOW, SINCE, SUM = 12, 13, 14 -- Stream.Air

local Budget = {}

Budget.CallBytes = CALL_BYTES
Budget.RefBytes = REF_BYTES

type State = {
	WindowStart: number,
	WindowBytes: number,
	WarnedAt: number,
	Warning: string?, -- warning awaiting delivery to the log
	-- Players who receive only broadcasts can share one balance. Charge the shared
	-- bucket once and give a player a private copy before changing that player's
	-- balance alone.
	Shared: Shapes.Bucket,
	Apart: { ServerSession }, -- dense list of established sessions with private buckets
	Count: number, -- length of Apart, or -1 until gather rebuilds the list
	Est: number, -- all established sessions, including Apart
	Loading: boolean,
	Round: number, -- broadcasts until the next attempt to share
}

--- A window id lets each member start a new broadcast total on its first send in that
--- window.
function Budget.InitRuntime(rt: Runtime): ()
	local state: State = {
		WindowStart = 0,
		WindowBytes = 0,
		WarnedAt = -math.huge,
		Warning = nil,
		Shared = Bucket.New(0, 0, 0),
		Apart = {},
		Count = -1,
		Est = 0,
		Loading = false,
		Round = 0,
	}
	rt.Sched.Budget = state
	rt.Sched.BWindow = 0
end

-- PlayerState keeps the override across rekeys. Until PlayerState exists, the session
-- holds the override.
local function rateFor(rt: Runtime, session: ServerSession): number
	local ps = rt.PlayerStates[session.Player]
	local override = if ps then ps.BudgetOverride else nil
	return override or (session :: any)._Override or rt.Config.Server.OutboundBytesPerSecond
end

local function reserveRate(rate: number): number
	return math.max(Caps.UnicastReserveMin, Caps.UnicastReserveFraction * rate)
end

local function copy(from: Shapes.Bucket, to: Shapes.Bucket)
	to.Tokens, to.Last, to.Rate, to.Cap, to.Floor = from.Tokens, from.Last, from.Rate, from.Cap, from.Floor
end

-- A player leaving the shared bucket keeps its balance and refill time.
local function part(rt: Runtime, session: ServerSession): Shapes.Bucket
	local s = session :: any
	local own: Shapes.Bucket = s._Own
	copy(session.Bucket, own)
	session.Bucket, s._Own = own, false
	local state: State = rt.Sched.Budget
	local n = state.Count
	if n >= 0 then
		state.Apart[n + 1], state.Count = session, n + 1
	end
	return own
end

--- Clears the session list when a session leaves or changes state. The next broadcast
--- must call gather before charging any player.
function Budget.Moved(rt: Runtime, session: ServerSession): ()
	if (session :: any)._Own then
		part(rt, session)
	end
	local state: State = rt.Sched.Budget
	state.Count = -1
	table.clear(state.Apart)
end

-- Give everyone a private bucket so the next round can choose a fresh balance to share.
local function gather(rt: Runtime, state: State): number
	local apart, n, loading = state.Apart, 0, false
	state.Count = -1
	table.clear(apart)
	for _, session in rt.Sessions do
		if (session :: any)._Own then
			part(rt, session)
		end
		local kind = session.State
		if kind == "Est" then
			n += 1
			apart[n] = session
		elseif kind ~= "Quarantined" and kind ~= "Closed" then
			loading = true
		end
	end
	state.Count, state.Est, state.Loading, state.Round = n, n, loading, 0
	return n
end

-- The other buckets can catch up as they refill, so start with the fullest bucket at
-- the configured rate if possible. Only identical buckets can share.
local function join(rt: Runtime, state: State)
	local apart, n, shared = state.Apart, state.Count, state.Shared
	state.Count = -1 -- list under construction
	if n == state.Est then
		local rate = rt.Config.Server.OutboundBytesPerSecond
		local best = apart[1].Bucket
		for i = 2, n do
			local b = apart[i].Bucket
			local usual = b.Rate == rate
			if usual == (best.Rate == rate) then
				usual = b.Tokens > best.Tokens
			end
			if usual then
				best = b
			end
		end
		copy(best, shared)
	end
	for i = n, 1, -1 do
		local session = apart[i]
		local b = session.Bucket
		if
			b.Tokens == shared.Tokens
			and b.Last == shared.Last
			and b.Rate == shared.Rate
			and b.Cap == shared.Cap
			and b.Floor == shared.Floor
		then
			(session :: any)._Own, session.Bucket = b, shared
			apart[i], apart[n] = apart[n], nil
			n -= 1
		end
	end
	state.Count = n
end

function Budget.Init(rt: Runtime, session: ServerSession): ()
	rt.Sched.Budget.Count = -1
	local now = rt.Clock.Now()
	local burst = rt.Config.Server.OutboundBurst
	local rate = rateFor(rt, session)
	session.Bucket = Bucket.New(rate, burst, now, 1, -burst)
	session.Reserve = Bucket.New(reserveRate(rate), Caps.UnicastReserveBurst, now, 1, 0)
	session.BacklogBytes = 0
	if session.Latest == nil then
		session.Latest = {}
	end
	local s = session :: any
	s._Rate = rate
	s._Burst = burst
	s._BacklogAt = -math.huge
	s._BacklogTold = false
	s._ResyncAt = -math.huge
	s._Own = false -- private bucket saved while the session shares
end

local function refreshRate(rt: Runtime, session: ServerSession, now: number)
	local s = session :: any
	local rate = rateFor(rt, session)
	local burst = rt.Config.Server.OutboundBurst
	if s._Rate ~= rate or s._Burst ~= burst then
		s._Rate = rate
		s._Burst = burst
		if s._Own then
			part(rt, session)
		end
		Bucket.SetRate(session.Bucket, rate, burst, now)
		session.Bucket.Floor = -burst
		Bucket.SetRate(session.Reserve, reserveRate(rate), Caps.UnicastReserveBurst, now)
	end
end

Budget.Refresh = refreshRate

-- Limit the frame to the current burst, clamped to the protocol's frame limits.
local function maxS2CFrame(rt: Runtime): number
	return math.min(MAX_S2C, math.max(MIN_S2C, rt.Config.Server.OutboundBurst))
end
Budget.MaxS2CFrame = maxS2CFrame

--- Returns room in bytes for this frame, for a whole record with a full reserve, and
--- for datagrams without the frame cap. While the main bucket is in debt, records
--- larger than the reserve must fragment or the queue stalls.
function Budget.Room(rt: Runtime, session: ServerSession, now: number): (number, number, number)
	refreshRate(rt, session, now)
	local main = math.max(Bucket.Available(session.Bucket, now), 0)
	local reserve = session.Reserve
	local profile = rt.Profile
	local overhead = if profile.Mode == Const.Mode.Off or profile.PlainS2C then 0 else 1 + profile.TagBytes
	local frameRoom = maxS2CFrame(rt) - overhead
	local held = main + math.max(Bucket.Available(reserve, now), 0)
	return math.floor(math.min(frameRoom, held)), math.floor(math.min(frameRoom, main + reserve.Cap)), math.floor(held)
end

--- Returns the main balance alone, including any broadcast debt.
function Budget.Main(rt: Runtime, session: ServerSession, now: number): number
	refreshRate(rt, session, now)
	return Bucket.Available(session.Bucket, now)
end

--- Bulk traffic cannot use the reserve or go into debt.
-- selene: allow(unused_variable) -- the shared signature keeps every parameter
function Budget.Spare(rt: Runtime, session: ServerSession, now: number): number
	return math.max(0, math.floor(Bucket.Available(session.Bucket, now)))
end

-- Unicast spends main tokens first, then the reserve. Control traffic can still go
-- into debt. Any excess is charged to the main bucket.
local function spend(
	rt: Runtime,
	session: ServerSession,
	bytes: number,
	mainAvail: number,
	reserveAvail: number?,
	now: number
)
	local main = if (session :: any)._Own then part(rt, session) else session.Bucket
	if mainAvail >= bytes and bytes > 0 then
		Bucket.Debit(main, bytes, now)
		return
	end
	local fromMain = math.min(bytes, math.max(0, mainAvail))
	local rest = bytes - fromMain
	if fromMain > 0 then
		Bucket.Debit(main, fromMain, now)
	end
	if rest > 0 then
		local reserve = session.Reserve
		local fromReserve = math.min(rest, math.max(0, reserveAvail or Bucket.Available(reserve, now)))
		if fromReserve > 0 then
			Bucket.Debit(reserve, fromReserve, now)
		end
		rest -= fromReserve
		if rest > 0 then
			Bucket.Debit(main, rest, now)
		end
	end
end

function Budget.Charge(rt: Runtime, session: ServerSession, bytes: number, now: number): ()
	if bytes > 0 then
		spend(rt, session, bytes, Bucket.Available(session.Bucket, now), nil, now)
	end
end

--- Returns the balances for Spend if the frame fits. After checking the frame limit,
--- callers can pass the full cost including wire overhead, the engine call and refs. If
--- the main bucket covers that cost, the reserve need not be read.
function Budget.FrameRoom(
	rt: Runtime,
	session: ServerSession,
	len: number,
	now: number,
	checkedCost: number?
): (number?, number)
	refreshRate(rt, session, now)
	local main = Bucket.Available(session.Bucket, now)
	if checkedCost ~= nil and main >= checkedCost then
		return main, 0
	end
	local reserve = Bucket.Available(session.Reserve, now)
	local profile = rt.Profile
	local overhead = if profile.Mode == Const.Mode.Off or profile.PlainS2C then 0 else 1 + profile.TagBytes
	if len > math.floor(math.min(maxS2CFrame(rt) - overhead, math.max(main, 0) + math.max(reserve, 0))) then
		return nil, 0
	end
	return main, reserve
end

--- Uses the balances FrameRoom measured at the same instant.
function Budget.Spend(
	rt: Runtime,
	session: ServerSession,
	bytes: number,
	main: number,
	reserve: number,
	now: number
): ()
	spend(rt, session, bytes, main, reserve, now)
end

-- Broadcasts ------------------------------------------------------------------
type Heavy = { Name: string, Bytes: number }

local function topBroadcasters(rt: Runtime): string
	local list: { Heavy } = {}
	local window = rt.Sched.BWindow
	for _, ms in rt.Members do
		local plan, air = ms.SendPlan, ms.Air
		local bytes = if plan ~= nil and plan.BWindow == window then plan.BBytes else 0
		if air ~= nil and air[SINCE] == window then
			bytes += air[SUM]
		end
		if bytes > 0 then
			table.insert(list, { Name = ms.FullName, Bytes = bytes })
		end
	end
	table.sort(list, function(a: Heavy, b: Heavy): boolean
		return a.Bytes > b.Bytes or a.Bytes == b.Bytes and a.Name < b.Name
	end)
	local names = {}
	for i = 1, math.min(3, #list) do
		table.insert(names, list[i].Name)
	end
	return if #names > 0 then table.concat(names, ", ") else "(unknown)"
end

--- Sends the pending warning to the log. Its sinks can run game code.
function Budget.Tell(rt: Runtime): ()
	local state: State = rt.Sched.Budget
	local text = state.Warning
	if text ~= nil then
		state.Warning = nil
		Log.Emit(rt, "BROADCAST_OVER_BUDGET", "Warn", text)
	end
end

-- Both broadcast charges inline the same arithmetic as Bucket.Debit.
local function debit(b: Shapes.Bucket, bytes: number, now: number)
	local tokens = b.Tokens
	local dt = now - b.Last
	if dt > 0 then
		tokens += dt * b.Rate
		if tokens > b.Cap then
			tokens = b.Cap
		end
		b.Last = now
	end
	tokens -= bytes
	if tokens < b.Floor then
		tokens = b.Floor
	end
	b.Tokens = tokens
end

--- Charges every established player and reports whether anyone is loading. A
--- nonpositive byte count returns nil. With hold set, the warning waits for Tell.
function Budget.ChargeBroadcast(rt: Runtime, bytes: number, now: number, hold: boolean?): boolean?
	if bytes <= 0 then
		return nil
	end
	local state: State = rt.Sched.Budget
	local n = state.Count
	if n < 0 then
		n = gather(rt, state)
	end
	-- A log sink can change which sessions are loading.
	local loading = state.Loading
	if n < state.Est then
		debit(state.Shared, bytes, now)
	end
	if n > 0 then
		local apart = state.Apart
		for i = 1, n do
			debit(apart[i].Bucket, bytes, now)
		end
		if state.Round > 0 then
			state.Round -= 1
		else
			state.Round = JOIN_EVERY - 1
			join(rt, state)
		end
	end
	-- Compare the average over each window of at least 5 seconds with 75% of the
	-- per-player budget.
	if now - state.WindowStart >= Caps.BroadcastOverBudgetWindow then
		local elapsed = math.max(now - state.WindowStart, Caps.BroadcastOverBudgetWindow)
		local perSecond = state.WindowBytes / elapsed
		local limit = Caps.BroadcastOverBudgetFraction * rt.Config.Server.OutboundBytesPerSecond
		if state.WindowStart > 0 and perSecond > limit and now - state.WarnedAt >= WARN_SECONDS then
			state.WarnedAt = now
			state.Warning = string.format(
				"%sbroadcast traffic averages %d B/s per player, above 75%% of the %d B/s budget; the heaviest "
					.. 'FireAll definitions are %s. Quantize, lower the rate, or use Delivery = "Latest".',
				Const.Prefix,
				math.floor(perSecond),
				rt.Config.Server.OutboundBytesPerSecond,
				topBroadcasters(rt)
			)
			if not hold then
				Budget.Tell(rt)
			end
		end
		state.WindowStart = now
		state.WindowBytes = 0
		rt.Sched.BWindow += 1
		if rt.Sched.Air ~= nil then
			rt.Sched.Air[WINDOW] = rt.Sched.BWindow
		end
	end
	state.WindowBytes += bytes
	return loading
end

local medianScratch: { number } = {}
--- The V lane can spend the lower median of established players' main balances. With no
--- established players the allowance is unlimited.
function Budget.MedianEstAvailable(rt: Runtime, now: number): number
	local state: State = rt.Sched.Budget
	local apart = if state.Count < 0 then gather(rt, state) else state.Count
	local n = state.Est
	local sharing = n - apart
	local common = if sharing > 0 then Bucket.Available(state.Shared, now) else 0
	if sharing * 2 > n then
		-- A majority shares this balance, so it must be the median.
		return common
	end
	local list = medianScratch
	local same = true
	for i = 1, sharing do
		list[i] = common
	end
	for i = 1, apart do
		local tokens = Bucket.Available(state.Apart[i].Bucket, now)
		list[sharing + i] = tokens
		if same and tokens ~= list[1] then
			same = false
		end
	end
	if n == 0 then
		return math.huge
	elseif same then
		return list[1] -- all balances equal
	end
	for i = #list, n + 1, -1 do
		list[i] = nil
	end
	table.sort(list)
	return list[(n + 1) // 2]
end

--- Allows a broadcast when a majority of established players have a positive main
--- balance or when no player is established.
function Budget.MedianEstPositive(rt: Runtime, now: number): boolean
	local state: State = rt.Sched.Budget
	local apart = if state.Count < 0 then gather(rt, state) else state.Count
	local est = state.Est
	local sharing = est - apart
	local positive = if sharing > 0 and Bucket.Available(state.Shared, now) > 0 then sharing else 0
	if sharing * 2 <= est then
		for i = 1, apart do
			if Bucket.Available(state.Apart[i].Bucket, now) > 0 then
				positive += 1
			end
		end
	end
	return est == 0 or positive * 2 > est
end

-- Backlog ---------------------------------------------------------------------
local function tellBacklog(rt: Runtime, session: ServerSession, message: string)
	Log.Emit(rt, "BACKLOG", "Warn", Const.Prefix .. message, nil, session.Player)
end

function Budget.CheckBacklog(rt: Runtime, session: ServerSession, now: number): ()
	local relBytes = Stream.Pending(session.Rel)
	local bulkBytes = Stream.Pending(session.Bulk)
	local backlog = relBytes + bulkBytes
	session.BacklogBytes = backlog
	local config = rt.Config.Server
	if backlog <= config.BacklogSoft then
		return
	end
	local s = session :: any
	if now - s._BacklogAt >= BACKLOG_SIGNAL_SECONDS then
		s._BacklogAt = now
		-- A game's state can fill the queue once while a player joins.
		if session.DrainComplete and not s._BacklogTold then
			s._BacklogTold = true
			tellBacklog(
				rt,
				session,
				`{backlog // 1024} KB wait to be sent to {session.Player.Name}, above Server.BacklogSoft `
					.. `({config.BacklogSoft // 1024} KB): the game sends this player more than their budget of `
					.. `{math.floor(s._Rate / 1024)} KB/s. Until the queue shrinks, their calls are answered Busy.`
			)
		end
		rt.Signals.Backlog:Fire(session.Player, backlog)
	end
	-- Startup queues have their own caps. Only a ready session can lose records to the
	-- hard backlog limit.
	if relBytes <= config.BacklogHard or not session.DrainComplete then
		return
	end
	local rel = session.Rel
	-- The client needs the remaining chunks to reassemble a FRAG already in flight.
	local first = rel.Head
	if rel.HeadOff > Stream.Start(rel, first) then
		first += 1
	end
	local dropped = 0
	for k = first, rel.Count do
		local ms = rel.Member[k]
		if ms ~= nil then
			Stats.Drop(rt, ms, Const.Drop.BacklogDesync, session.Player)
		end
		dropped += 1
	end
	if dropped == 0 then
		-- Only a partial record exceeds BacklogHard. No records were lost, so no
		-- resync is needed.
		return
	end
	if dropped > 0 then
		if first == rel.Head then
			Stream.Clear(rel)
		else
			local keep = rel.Head
			rel.N = rel.Ends[keep]
			for i = rel.RefEnds[keep] + 1, rel.RefCommitted do
				rel.Refs[i] = nil
			end
			rel.RefCommitted = rel.RefEnds[keep]
			rel.RefN = rel.RefCommitted
			rel.Count = keep
		end
	end
	session.BacklogBytes = Stream.Pending(session.Rel) + bulkBytes
	if now - s._ResyncAt >= RESYNC_SECONDS then
		s._ResyncAt = now
		tellBacklog(
			rt,
			session,
			`dropped {dropped} queued events to {session.Player.Name}: their queue passed Server.BacklogHard `
				.. `({config.BacklogHard // 1024} KB). Signet sends every Net.Value again. Send the rest of the game's `
				.. `state from Net.Server.OnResyncNeeded.`
		)
		rt.Signals.ResyncNeeded:Fire(session.Player)
	end
	-- Values carry state, so the next frame can restore them before sending events.
	Values.MarkPlayer(rt, session.Player, nil)
end

function Budget.SetBudget(rt: Runtime, player: Shapes.PlayerRef, bytesPerSecond: number): ()
	local ps = rt.PlayerStates[player]
	if ps ~= nil then
		ps.BudgetOverride = bytesPerSecond
	end
	local session = rt.Sessions[player]
	if session ~= nil and session.Bucket ~= nil then
		local s = session :: any
		s._Override = bytesPerSecond
		refreshRate(rt, session, rt.Clock.Now())
	end
end

return Budget
