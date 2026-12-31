--!optimize 2
--!strict
-- The shield limits inbound work per Heartbeat and charges handler CPU time to the
-- sender. Players with CPU debt wait for refill without incurring a strike.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Log = require(script.Parent.Parent.Features.Log)
local Bucket = require(script.Parent.Bucket)
local Bank = require(script.Parent.Bank)
local Violations = require(script.Parent.Violations)
local Wake = require(script.Parent.Parent.Sched.Wake)

type Runtime = Shapes.Runtime
type PlayerState = Shapes.PlayerState

export type State = {
	Used: number, -- inbound CPU seconds across all players in one Heartbeat
	Beat: number, -- rt.Heartbeats for this window
	Hot: number, -- consecutive windows that ran past the budget
	Engaged: boolean,
	Reason: string?,
	EngagedAt: number,
	LastSpentAt: number,
	Engagements: number,
	Waited: number, -- reliable frames delayed in this episode
	Shed: number,
	HelloSince: number?, -- start of the first pending handshake's wait
	CpuConfig: { PerSecond: number, Burst: number },
	CpuCount: number, -- player debts excluding member budgets
	CpuAt: number,
	CpuUser: number?,
	-- Log HANDLER_CPU once per budget. A member uses its state as the key and the
	-- server uses the empty string.
	CpuLogged: { [any]: boolean },
}

local HOT_WINDOWS = 3 -- consecutive busy Heartbeats before engagement
local CALM_SECONDS = 5
local HELLO_WAIT_SECONDS = 5 -- seconds a handshake can wait before engagement
local SPIKE_HOLD = 0.5 -- maximum first hold in seconds after a quiet period
local CHAIN_WAIT = 2 * SPIKE_HOLD -- seconds held before reporting a chain
local CHAIN_GAP = SPIKE_HOLD -- maximum seconds between holds in one chain
local CPU = Bank.Slots.CPU
local ROUNDING = 1e-9 -- threshold for rounding errors in CPU seconds

local Shield = {}

local function count(rt: Runtime, key: string)
	local security = rt.Stats.Security
	security[key] = (security[key] or 0) + 1
end

local function state(rt: Runtime): State
	return rt.Gate.Shield
end

function Shield.Init(rt: Runtime): ()
	local sh: State = {
		Used = 0,
		Beat = 0,
		Hot = 0,
		Engaged = false,
		Reason = nil,
		EngagedAt = 0,
		LastSpentAt = -math.huge,
		Engagements = 0,
		Waited = 0,
		Shed = 0,
		HelloSince = nil,
		CpuConfig = rt.Config.Server.HandlerCpu,
		CpuCount = 0,
		CpuAt = -math.huge,
		CpuUser = nil,
		CpuLogged = {},
	}
	rt.Gate.Shield = sh
end

local function ms(seconds: number): string
	return string.format("%g", math.floor(seconds * 1e4 + 0.5) / 10)
end

local function engage(rt: Runtime, sh: State, now: number, reason: string)
	sh.Engaged = true
	sh.Reason = reason
	sh.EngagedAt = now
	sh.Engagements += 1
	Wake.Stir(rt)
	count(rt, "Shield.Engaged")
	local what = if reason == "Handshakes"
		then `handshakes have queued for {HELLO_WAIT_SECONDS} s (a join flood): they are served in order, the key exchange stays inside its slice of every Heartbeat`
		else `inbound work passed Server.ShieldCpu ({ms(rt.Config.Server.ShieldCpu)} ms per Heartbeat) {HOT_WINDOWS} Heartbeats in a row: reliable frames now wait for a later Heartbeat and every player is served in turn (the shield never drops a reliable frame)`
	Log.Emit(rt, "SHIELD_ON", "Warn", `Signet: the server shield engaged: {what}`)
end

local function disengage(rt: Runtime, sh: State, now: number)
	local deferred, shed = sh.Waited, sh.Shed
	sh.Waited, sh.Shed = 0, 0
	sh.Engaged = false
	Log.Emit(
		rt,
		"SHIELD_OFF",
		"Info",
		`Signet: the server shield disengaged after {string.format("%.1f", now - sh.EngagedAt)} s ({sh.Reason}): {deferred} reliable frames waited, {shed} datagrams were shed`
	)
end

local function retune(rt: Runtime, sh: State, now: number)
	local cfg = rt.Config.Server.HandlerCpu
	sh.CpuConfig = cfg
	for _, ps in rt.PlayerStates do
		Bank.Do(Bucket.SetRate, ps, CPU, cfg.PerSecond, cfg.Burst, now)
	end
end

function Shield.Window(rt: Runtime, now: number): ()
	local sh = state(rt)
	local server = rt.Config.Server
	if sh.Used >= server.ShieldCpu then
		sh.Hot += 1
		sh.LastSpentAt = now
		if sh.Hot >= HOT_WINDOWS and not sh.Engaged then
			engage(rt, sh, now, "Inbound")
		end
	else
		sh.Hot = 0
		if not sh.Engaged then
			-- The burst ended before the shield engaged. Discard its counts.
			sh.Waited, sh.Shed = 0, 0
		elseif now - sh.LastSpentAt >= CALM_SECONDS and sh.HelloSince == nil then
			disengage(rt, sh, now)
		end
	end
	sh.Used = 0
	if server.HandlerCpu ~= sh.CpuConfig then
		retune(rt, sh, now)
	end
end

function Shield.Handshakes(rt: Runtime, now: number, queued: number): ()
	local sh = state(rt)
	if queued == 0 then
		if sh.HelloSince ~= nil then
			sh.HelloSince = nil
			if sh.Engaged and now - sh.LastSpentAt >= CALM_SECONDS then
				disengage(rt, sh, now)
			end
		end
		return
	end
	local since = sh.HelloSince
	if since == nil then
		sh.HelloSince = now
	elseif not sh.Engaged and now - since >= HELLO_WAIT_SECONDS then
		engage(rt, sh, now, "Handshakes")
	end
end

local function note(member: Shapes.MemberState, ps: PlayerState, now: number)
	local stats: any = member.Stats
	local entry = stats._Cpu
	if entry == nil then
		entry = { Count = 0, At = 0, UserId = 0 }
		stats._Cpu = entry
	end
	entry.Count += 1
	entry.At = now
	entry.UserId = ps.UserId
end

--- Includes the hold in progress so the difference between readings measures how much
--- of a frame's wait came from CPU debt.
function Shield.Held(ps: PlayerState, now: number): number
	local upto = ps.CpuUntil
	if upto > now then
		upto = now
	end
	local from = ps.CpuHeldFrom
	return if upto > from then ps.CpuHeld + (upto - from) else ps.CpuHeld
end

-- A client can trigger long delays repeatedly. Warn only once per runtime for each
-- budget.
local function warnHold(rt: Runtime, ps: PlayerState, b: Shapes.Bucket, member: Shapes.MemberState?, what: string)
	local logged = state(rt).CpuLogged
	local key: any = if member ~= nil then member else ""
	if logged[key] then
		return
	end
	logged[key] = true
	local name = if member ~= nil then member.FullName else nil
	local budget = if name ~= nil then `{name}'s HandlerCpu` else "Server.HandlerCpu"
	Log.OncePer(
		rt,
		"HANDLER_CPU:" .. (name or ""),
		"HANDLER_CPU",
		"Warn",
		`Signet: the handlers of player {ps.UserId} ran past {budget} ({ms(b.Rate)} ms/s, burst {ms(b.Cap)} ms): {what}. Make the handler cheaper or move heavy work past a yield, raise {budget}, or give a costly member its own HandlerCpu. Logged once: Net.Debug.Why and Net.Server.OnViolation (HandlerCpu, Info) show every hold`,
		name,
		ps.Player
	)
end

--- Caps the first hold after a quiet period. Repeated costly frames keep their debt
--- down to the negative burst limit. A nil budget selects the player's own bucket,
--- otherwise the member's bucket applies.
function Shield.Debt(rt: Runtime, ps: PlayerState, budget: Shapes.Bucket?, member: Shapes.MemberState?, now: number): ()
	local was = ps.CpuUntil
	local b = budget or Bank.Get(ps, CPU)
	-- Rounding can leave less than a nanosecond of debt after refill. Clear it so one
	-- hold cannot immediately start another.
	if was <= now and b.Tokens > -ROUNDING then
		b.Tokens = 0
		if budget == nil then
			Bank.Set(ps, CPU, b)
		end
		return
	end
	local floor = b.Floor
	if was <= now and now - was >= b.Cap / b.Rate then
		local spike = -b.Rate * SPIKE_HOLD
		if spike > floor then
			floor = spike
		end
	end
	local tokens = b.Tokens
	if tokens < floor then
		tokens = floor
		b.Tokens = tokens
		if budget == nil then
			Bank.Set(ps, CPU, b)
		end
	end
	local untilAt = now - tokens / b.Rate
	if untilAt > was then
		if was <= now then
			-- A gap longer than CHAIN_GAP starts a new chain of holds.
			local from = ps.CpuHeldFrom
			if was > from then
				ps.CpuHeld += was - from
			end
			ps.CpuHeldFrom = now
			if now - was > CHAIN_GAP then
				ps.CpuChainHeld = ps.CpuHeld
			end
		end
		ps.CpuUntil = untilAt
		Bank.Close(ps)
		ps.CpuBy = member
	end
	if was > now then
		return
	end
	if untilAt - now > SPIKE_HOLD then
		warnHold(
			rt,
			ps,
			b,
			member,
			`its frames wait {string.format("%.1f", untilAt - now)} s (delayed, not dropped; its datagrams are shed meanwhile)`
		)
	end
	count(rt, "Signals.HandlerCpu")
	if member ~= nil then
		-- Why reports member debt separately from Server.HandlerCpu.
		note(member, ps, now)
	else
		local sh = state(rt)
		sh.CpuCount += 1
		sh.CpuAt = now
		sh.CpuUser = ps.UserId
	end
	Violations.Strike(rt, ps.Player, "HandlerCpu", if member ~= nil then member.FullName else nil, "Info")
end

-- Consecutive short holds can delay input as much as one long hold. Count their
-- combined duration towards the same warning.
local function chainBudget(rt: Runtime, ps: PlayerState): (Shapes.Bucket?, Shapes.MemberState?)
	local member = ps.CpuBy
	local buckets = ps.CpuMember
	local b = if member ~= nil and buckets ~= nil then buckets[member] else nil
	if b == nil then
		member, b = nil, Bank.Get(ps, CPU)
	end
	if state(rt).CpuLogged[if member ~= nil then member else ""] then
		return nil, nil
	end
	return b, member
end

--- Subtracts the reading at arrival so ordinary backlog and bucket delays do not count
--- as CPU holds.
function Shield.Waiting(rt: Runtime, ps: PlayerState, since: number, queued: number, now: number): ()
	local held = Shield.Held(ps, now) - since
	if held < CHAIN_WAIT then
		return
	end
	local b, member = chainBudget(rt, ps)
	if b ~= nil then
		warnHold(
			rt,
			ps,
			b,
			member,
			`a chain of short holds has kept its oldest frame waiting {string.format("%.1f", held)} s ({queued} frames queued) (delayed, not dropped; its datagrams are shed meanwhile)`
		)
	end
end

--- Uses the current chain of holds because discarded datagrams have no queued wait.
function Shield.Shedding(rt: Runtime, ps: PlayerState, now: number): ()
	local held = Shield.Held(ps, now) - ps.CpuChainHeld
	if held < CHAIN_WAIT then
		return
	end
	local b, member = chainBudget(rt, ps)
	if b ~= nil then
		warnHold(
			rt,
			ps,
			b,
			member,
			`a chain of short holds has shed its datagrams for {string.format("%.1f", held)} s (dropped: unreliable; its reliable frames wait meanwhile, delayed, not dropped)`
		)
	end
end

function Shield.ChargeMember(rt: Runtime, ps: PlayerState, member: Shapes.MemberState, spent: number, now: number): ()
	local cfg = member.Record.Options.HandlerCpu
	if cfg == nil then
		return
	end
	local buckets: { [Shapes.MemberState]: Shapes.Bucket } = ps.CpuMember or {}
	ps.CpuMember = buckets
	local bucket = buckets[member]
	if bucket == nil or bucket.Cap ~= cfg.Burst or bucket.Rate ~= cfg.PerSecond then
		bucket = Bucket.New(cfg.PerSecond, cfg.Burst, now, 1, -cfg.Burst)
		buckets[member] = bucket
	end
	Bucket.Debit(bucket, spent, now)
	if bucket.Tokens < 0 then
		Shield.Debt(rt, ps, bucket, member, now)
	end
end

function Shield.SeqGap(rt: Runtime, ps: PlayerState, session: Shapes.ServerSession): ()
	if session.Lossy then
		return
	end
	count(rt, "Signals.SeqGap")
	Violations.Strike(rt, ps.Player, "SeqGap", nil, "Info")
end

-- Report how long CPU budgets held the player's frames and which budget held them last.
local function heldLine(ps: PlayerState, now: number): string?
	local held, left = Shield.Held(ps, now), ps.CpuUntil - now
	if held < 0.05 and left <= 0 then
		return nil
	end
	local budget = if ps.CpuBy ~= nil then `{ps.CpuBy.FullName}'s HandlerCpu` else "Server.HandlerCpu"
	local more = if left > 0 then string.format(" and waits %.1f s more", left) else ""
	return string.format(
		"  what they send has waited %.1f s since they joined%s: handlers ran past %s for them (delayed, not dropped): make the handler cheaper or raise it",
		held,
		more,
		budget
	)
end

--- Reports how the CPU budgets affected the selected player. Without a player, reports
--- the last players to exceed them.
function Shield.Report(rt: Shapes.Runtime, member: Shapes.MemberState?, ps: PlayerState?): { string }
	local lines: { string } = {}
	local g = rt.Gate
	local sh: State? = if g ~= nil then g.Shield else nil
	if sh == nil then
		return lines
	end
	local now = rt.FrameNow
	local security = rt.Stats.Security
	local server = rt.Config.Server
	if ps ~= nil then
		lines[1] = if member == nil or member.Record.C2S then heldLine(ps, now) else nil
	end
	local entry = if member ~= nil and ps == nil then (member.Stats :: any)._Cpu else nil
	if entry ~= nil then
		table.insert(
			lines,
			`  HandlerCpu x{entry.Count} (player {entry.UserId}), last {string.format(
				"%.1f",
				math.max(0, now - entry.At)
			)} s ago: this event's handlers ran past its HandlerCpu; that player's later frames waited in its backlog (delayed, not dropped): make the handler cheaper or raise HandlerCpu`
		)
	end
	if sh.CpuCount > 0 and ps == nil then
		local cfg = server.HandlerCpu
		table.insert(
			lines,
			`  (server) handler CPU: players went over their budget {sh.CpuCount}x (Server.HandlerCpu {ms(cfg.PerSecond)} ms/s, burst {ms(
				cfg.Burst
			)} ms), last {string.format("%.1f", math.max(0, now - sh.CpuAt))} s ago (player {sh.CpuUser}): their later frames waited, nothing was dropped`
		)
	end
	if sh.Engagements > 0 or (security["Shield.Deferred"] or 0) > 0 then
		local status = if sh.Engaged
			then `engaged now ({sh.Reason})`
			elseif sh.Engagements > 0 then `engaged {sh.Engagements}x, last {sh.Reason}`
			else "never engaged"
		table.insert(
			lines,
			`  (server) shield: {status}; {security["Shield.Deferred"] or 0} reliable frames waited for a later Heartbeat (none dropped), {security["Shield.Shed"] or 0} datagrams shed: inbound work passed Server.ShieldCpu ({ms(
				server.ShieldCpu
			)} ms per Heartbeat, every player together)`
		)
	end
	return lines
end

return Shield
