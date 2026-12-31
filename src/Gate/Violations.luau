--!optimize 2
--!strict
-- Violations scores and groups reports by player. Low points alone cannot quarantine a
-- player. Low and Info reports cannot exhaust the log or hook budgets for High reports.
-- Repeated Low violations in Const.ImpossibleKinds count as High because Signet clients
-- never send those frames.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Types = require(script.Parent.Parent.Types)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Log = require(script.Parent.Parent.Features.Log)
local Stats = require(script.Parent.Parent.Features.Stats)
local PlayerState = require(script.Parent.Parent.Session.PlayerState)
local Wake = require(script.Parent.Parent.Sched.Wake)
local Bucket = require(script.Parent.Bucket)

type Runtime = Shapes.Runtime
type PlayerState = Shapes.PlayerState

local V = Const.Violation
local STATUS = Const.Status
local POINTS = Const.Points
local QUARANTINE_AT = V.QuarantineAt
local LOW_CAP = V.LowCap
local LOW_DECAY = V.LowDecaySeconds
local LOW_ACCRUAL = V.LowAccrualSeconds
local REPEAT_SECONDS = V.RepeatSeconds
local FOLD_SECONDS = V.FoldSeconds
local HOOK_BUDGET = V.HookBudgetPerSecond
local SUSTAINED_SECONDS = V.SustainedSeconds
local REF_MISMATCH_WINDOW = V.RefMismatchWindow
-- A client's timer can save enough flushes to send this many frames.
local SAVED_FRAMES = Defaults.Caps.ClientFlushBank * Defaults.Caps.ClientFramesPerFlush
-- The gate admits 1.1 times the rate. Refusals must account for another 0.9 times the
-- rate to detect double the limit.
local SUSTAINED_REFUSED = V.SustainedFactor - Defaults.Caps.BucketRefillServer
local LOG_PER_SECOND = 10
local LOW_LOG_PER_SECOND = LOG_PER_SECOND // 2
local LOW_LOG_PLAYER_SECONDS = 10
local LOW_HOOK_BUDGET = HOOK_BUDGET // 2

local SUSTAINED: { [string]: boolean } = { EventRate = true, FrameRate = true, RpcRate = true }
-- Each kind in ImpossibleKinds counts distinct seconds under its own LowAccrual key.
local TALLY: { [string]: string } = {}
for kind in Const.ImpossibleKinds :: any do
	TALLY[kind] = kind .. "Seconds"
end

local ServerModule: any = nil
local function server(): any
	if ServerModule == nil then
		ServerModule = require(script.Parent.Parent.Session.Server) :: any
	end
	return ServerModule
end

local Violations = {}

local function gateState(rt: Runtime): any
	local g = rt.Gate
	if g == nil then
		g = {}
		rt.Gate = g
	end
	return g
end

-- Advance LowAt by whole decay steps so frequent reads preserve fractional progress.
local function decay(ps: PlayerState, now: number)
	local low = ps.ScoreLow
	if low <= 0 then
		ps.LowAt = now
		return
	end
	local steps = (now - ps.LowAt) // LOW_DECAY
	if steps > 0 then
		low -= steps
		if low <= 0 then
			ps.ScoreLow = 0
			ps.LowAt = now
		else
			ps.ScoreLow = low
			ps.LowAt += steps * LOW_DECAY
		end
	end
end

local function resolveSeverity(rt: Runtime, kind: Types.ViolationKind, severity: Types.Severity?): Types.Severity
	if severity == "Info" or severity == "Low" or severity == "High" or severity == "Critical" then
		return severity
	end
	if kind == "Guard" then
		return if rt.Config.Server.GuardStrike == "Low" then "Low" else "Info"
	end
	local default = (Const.KindSeverity :: any)[kind]
	return if default ~= nil then default else "High"
end

local function hookBudget(g: any, now: number, low: boolean): boolean
	if now - g.HookWindow >= 1 then
		g.HookWindow = now
		g.HookCalls = 0
		g.LowHookCalls = 0
	end
	if g.HookCalls >= HOOK_BUDGET then
		return false
	end
	if low then
		local lowCalls = g.LowHookCalls or 0
		if lowCalls >= LOW_HOOK_BUDGET then
			return false
		end
		g.LowHookCalls = lowCalls + 1
	end
	g.HookCalls += 1
	return true
end

local function score(ps: PlayerState): number
	return ps.ScoreHigh + ps.ScoreLow
end

local function logBudget(g: any, ps: PlayerState, low: boolean, now: number): boolean
	if g.LogWindow == nil or now - g.LogWindow >= 1 then
		g.LogWindow = now
		g.LogLines = 0
		g.LowLines = 0
	end
	if g.LogLines >= LOG_PER_SECOND then
		return false
	end
	if low then
		local private: any = ps
		local last = private._LowLogAt
		if g.LowLines >= LOW_LOG_PER_SECOND or (last ~= nil and now - last < LOW_LOG_PLAYER_SECONDS) then
			return false
		end
		private._LowLogAt = now
		g.LowLines += 1
	end
	g.LogLines += 1
	return true
end

local function emitReport(
	rt: Runtime,
	ps: PlayerState,
	kind: Types.ViolationKind,
	fold: any,
	count: number,
	quarantined: boolean
)
	local severity: Types.Severity = fold._Severity
	local event: string? = fold._Event
	local signal = rt.Signals.Violation
	if signal:Count() > 0 then
		local report: Types.Violation = table.freeze({
			Kind = kind,
			Severity = severity,
			Event = event,
			Count = count,
			Score = score(ps),
			Quarantined = quarantined,
			Reason = fold._Reason,
		})
		signal:Fire(ps.Player, report)
	end
	if severity ~= "Info" and logBudget(gateState(rt), ps, severity == "Low" and not quarantined, rt.Clock.Now()) then
		-- Frequent strikes must not suppress unrelated errors, so violations have a
		-- separate log budget.
		local who = `{rt.Host.Name(ps.Player)} ({ps.UserId})`
		local what = if event then ` on {event}` else ""
		if kind ~= "Game" and fold._Reason ~= nil then
			what ..= ` ({fold._Reason})`
		end
		local tail = if quarantined then ", quarantined" else ""
		Log.Emit(
			rt,
			"VIOLATION",
			if quarantined then "Error" else "Warn",
			`Signet: violation {kind} ({severity}) x{count} from {who}{what}; score {score(ps)}{tail}`,
			event,
			ps.Player
		)
	end
end

local function quarantine(rt: Runtime, ps: PlayerState)
	ps.Quarantined = true
	local security = rt.Stats.Security
	security.Quarantines = (security.Quarantines or 0) + 1
	local session = rt.Sessions[ps.Player]
	if session ~= nil then
		server().Quarantine(rt, session)
	end
	if rt.Config.Server.Policy == "Kick" then
		-- Kick can raise if the player is leaving. Quarantine already applies either
		-- way.
		pcall(rt.Host.Kick, ps.Player, rt.Config.Server.KickMessage)
	end
end

function Violations.Init(rt: Runtime): ()
	local g = gateState(rt)
	g.FoldPending = {} :: { [PlayerState]: boolean }
	g.HookWindow = -math.huge
	g.HookCalls = 0
	g.LowHookCalls = 0
	g.LogWindow = -math.huge
	g.LogLines = 0
	g.LowLines = 0
end

function Violations.Strike(
	rt: Runtime,
	player: Shapes.PlayerRef,
	kind: Types.ViolationKind,
	event: string?,
	severity: Types.Severity?,
	reason: string?
): boolean
	local ps = PlayerState.Get(rt, player)
	if ps == nil then
		return false -- player gone or never admitted
	end
	local sev = resolveSeverity(rt, kind, severity)
	if sev ~= "Info" then
		local strikes = ps.Strikes
		strikes[kind] = (strikes[kind] or 0) + 1
	end
	if ps.Quarantined then
		-- The gate already drops this player's frames. Further strikes only update
		-- counts.
		return false
	end
	local now = rt.Clock.Now()
	decay(ps, now)
	local points = 0
	if sev == "Low" then
		local accrual = ps.LowAccrual
		local last = accrual[kind]
		if last == nil or now - last >= LOW_ACCRUAL then
			accrual[kind] = now
			local tally = TALLY[kind]
			if tally ~= nil then
				local seconds = (accrual[tally] or 0) + 1
				if seconds == REPEAT_SECONDS then
					sev, seconds = "High", 0
				end
				accrual[tally] = seconds
			end
			if sev == "Low" and ps.ScoreLow < LOW_CAP then
				ps.ScoreLow += POINTS.Low
				points = POINTS.Low
			end
		end
	end
	if sev == "High" or sev == "Critical" then
		points = (POINTS :: any)[sev]
		ps.ScoreHigh += points
	end
	local private: any = ps
	if points > 0 and (Const.CryptoKinds :: any)[kind] then
		private._CryptoScore = (private._CryptoScore or 0) + points
	end
	local quarantinedNow = false
	if points > 0 then
		if rt.Config.Server.Policy == "Report" then
			quarantinedNow = (private._CryptoScore or 0) >= QUARANTINE_AT
		else
			quarantinedNow = score(ps) >= QUARANTINE_AT
		end
	end
	if quarantinedNow then
		quarantine(rt, ps)
	end

	-- Report the first violation of each kind per player immediately. Fold later
	-- occurrences into the next report.
	local folds = ps.Folds
	local fold: any = folds[kind]
	if fold == nil then
		fold = { WindowStart = -math.huge, Pending = 0, LastReportAt = -math.huge }
		folds[kind] = fold
	end
	-- A folded report uses the most severe strike and takes the latest in a tie.
	if fold.Pending == 0 or (POINTS :: any)[sev] >= (POINTS :: any)[fold._Severity] then
		fold._Severity = sev
		fold._Event = event
		fold._Reason = reason
	end
	local worst = fold._Severity
	local g = gateState(rt)
	if quarantinedNow then
		-- The game must receive the final report, so skip folding and the hook budget.
		local count = fold.Pending + 1
		fold.Pending = 0
		fold.LastReportAt = now
		fold.WindowStart = now
		emitReport(rt, ps, kind, fold, count, true)
	elseif now - fold.LastReportAt >= FOLD_SECONDS and hookBudget(g, now, worst == "Low" or worst == "Info") then
		local count = fold.Pending + 1
		fold.Pending = 0
		fold.LastReportAt = now
		fold.WindowStart = now
		emitReport(rt, ps, kind, fold, count, false)
	else
		fold.Pending += 1
		g.FoldPending[ps] = true
		-- Pump must wait for both the fold window and the hook budget.
		Wake.At(rt, -math.huge)
	end
	return quarantinedNow
end

function Violations.Flag(rt: Runtime, player: Shapes.PlayerRef, reason: string, severity: Types.Severity): ()
	Violations.Strike(rt, player, "Game", nil, severity, reason)
end

function Violations.Score(rt: Runtime, player: Shapes.PlayerRef): number
	local ps = PlayerState.Get(rt, player)
	if ps == nil then
		return 0
	end
	decay(ps, rt.Clock.Now())
	return score(ps)
end

function Violations.IsQuarantined(rt: Runtime, player: Shapes.PlayerRef): boolean
	local ps = PlayerState.Get(rt, player)
	return ps ~= nil and ps.Quarantined
end

function Violations.Unquarantine(rt: Runtime, player: Shapes.PlayerRef): ()
	local ps = PlayerState.Get(rt, player)
	if ps == nil then
		return
	end
	local wasQuarantined = ps.Quarantined
	ps.ScoreHigh = 0
	ps.ScoreLow = 0
	ps.LowAt = rt.Clock.Now()
	table.clear(ps.LowAccrual)
	local private: any = ps
	private._CryptoScore = 0
	ps.Quarantined = false
	-- Skipped frames leave replay state behind the client's sequence. Rekey when
	-- lifting quarantine.
	local session = rt.Sessions[player]
	if wasQuarantined and session ~= nil then
		server().Unquarantine(rt, session)
	end
end

@native
function Violations.Pump(rt: Runtime, now: number): ()
	local g = gateState(rt)
	local pending: { [PlayerState]: boolean } = g.FoldPending
	if next(pending) == nil then
		return
	end
	for ps in pending do
		local left = false
		for kind, fold in ps.Folds do
			local f: any = fold
			if f.Pending > 0 then
				local cheap = f._Severity == "Low" or f._Severity == "Info"
				if now - f.LastReportAt >= FOLD_SECONDS and hookBudget(g, now, cheap) then
					local count = f.Pending
					f.Pending = 0
					f.LastReportAt = now
					f.WindowStart = now
					emitReport(rt, ps, kind :: any, f, count, ps.Quarantined)
				else
					left = true
				end
			end
		end
		if not left then
			pending[ps] = nil
		end
	end
	if next(pending) ~= nil then
		Wake.At(rt, now)
	end
end

-- An Instance can change name or parent in flight. Count mismatches once per second and
-- require three distinct seconds within the window for a Low strike.
local function refMismatch(rt: Runtime, player: Shapes.PlayerRef, event: string)
	local ps = PlayerState.Get(rt, player)
	if ps == nil then
		return
	end
	local second = rt.Clock.Now() // 1
	local last = ps.RefMismatchLast
	if last == second then
		return
	end
	local before = ps.RefMismatchBefore
	ps.RefMismatchBefore, ps.RefMismatchLast = last, second
	if before ~= nil and second - before < REF_MISMATCH_WINDOW then
		Violations.Strike(rt, player, "RefMismatch", event)
	end
end

-- A game codec failure carries no strike, so log an explanation for each status.
local GAME_FAULTS: { [number]: (event: string, from: string, why: string?) -> string } = {
	[STATUS.CustomYielded] = function(event, from)
		return `a t.Wrap FromWire or t.Custom Validate yielded reading {event}{from}; the event was dropped without a strike. FromWire and Validate must return without yielding`
	end,
	[STATUS.WrapRaised] = function(event, from, why)
		return `{event}{from} was dropped: {why}`
	end,
	[STATUS.KeysMerged] = function(event, from)
		return `two keys of a map or set in {event}{from} became one when read, by a t.Timestamp clamped on arrival or by a t.Wrap or t.Custom; the event was dropped without a strike. Key by an id or a sequence number instead`
	end,
}

--- Counts race drops without striking the sender unless Instance mismatches recur.
function Violations.RecordFailure(
	rt: Runtime,
	ms: Shapes.MemberState,
	status: number,
	player: Shapes.PlayerRef?,
	why: string?
): ()
	local class = Const.StatusClass(status)
	local security = rt.Stats.Security
	local key = "DecodeFailures." .. class
	security[key] = (security[key] or 0) + 1
	if class == "Race" then
		local reason = if status == STATUS.InstanceMissing
			then "InstanceMissing"
			elseif status == STATUS.InstanceGone then "InstanceGone"
			elseif status == STATUS.RefMismatch then "RefMismatch"
			else "EnumSkew"
		Stats.Drop(rt, ms, reason, player)
		if status == STATUS.RefMismatch and player ~= nil then
			refMismatch(rt, player, ms.FullName)
		end
		return
	end
	Stats.Drop(rt, ms, if class == "Policy" then "InstancePolicy" else "Value", player)
	local fault = GAME_FAULTS[status]
	if fault ~= nil then
		local from = if player ~= nil then ` from {rt.Host.Name(player)} ({rt.Host.UserId(player)})` else ""
		Log.Throttled(
			rt,
			"LISTENER_ERROR:Convert",
			"LISTENER_ERROR",
			"Error",
			`Signet: {fault(ms.FullName, from, why)}`,
			ms.FullName,
			player
		)
	end
	local kind = (Const.StatusViolation :: any)[status]
	if kind ~= nil and player ~= nil then
		Violations.Strike(rt, player, kind, ms.FullName)
	end
end

--- Reports a rate bypass as Info once per second because the client mirror runs below
--- the server rate. A strike requires twice the rate for five seconds.
function Violations.RateRefused(
	rt: Runtime,
	player: Shapes.PlayerRef,
	kind: Types.ViolationKind,
	rate: number,
	event: string?
): boolean
	local ps = PlayerState.Get(rt, player)
	if not SUSTAINED[kind] or ps == nil then
		return false
	end
	local so = ps.SustainedOver
	local slotKey = if event ~= nil then kind .. "\0" .. event else kind
	local entry = so[slotKey]
	if entry == nil then
		entry = { Window = nil :: number?, Count = 0, Run = 0, RunEnd = nil :: number?, Rate = rate }
		so[slotKey] = entry
	end
	local window = rt.Clock.Now() // 1
	local current = entry.Window
	local struck = false
	if current ~= window then
		if current ~= nil then
			local threshold = math.max(1, SUSTAINED_REFUSED * entry.Rate)
			if entry.Count >= threshold then
				local runEnd = entry.RunEnd
				local run = if runEnd ~= nil and runEnd == current - 1 then entry.Run + 1 else 1
				entry.Run = run
				entry.RunEnd = current
				if run >= SUSTAINED_SECONDS then
					struck = true
				end
			end
		end
		entry.Window = window
		entry.Count = 0
		entry.Rate = rate
	end
	local refused = entry.Count + 1
	entry.Count = refused
	if refused == 1 then
		local security = rt.Stats.Security
		security["Signals.RateBypass"] = (security["Signals.RateBypass"] or 0) + 1
		Violations.Strike(rt, player, "RateBypass", event, "Info")
	end
	if struck then
		Violations.Strike(rt, player, kind, event)
	end
	return struck
end

-- Allow the higher of RelFps and one frame per flush. Include the burst, banked flushes
-- and frames a connection can delay for up to SilenceSeconds.
local function honestFrames(rt: Runtime, now: number): Shapes.Bucket
	local limits = rt.Config.Server.Limits
	local rate = math.max(limits.RelFps, limits.FlushHz)
	return Bucket.New(rate, limits.RelFpsBurst + SAVED_FRAMES + V.SilenceSeconds * rate, now)
end

--- Counts reliable frames lost to a full backlog. If losses exceed what an honest
--- client could send, issue a Low FrameRate strike and restart the count. Smaller
--- losses appear only in counters.
function Violations.FrameLost(rt: Runtime, ps: PlayerState, now: number): ()
	local lost = ps.LostFrames or honestFrames(rt, now)
	ps.LostFrames = lost
	if not Bucket.Take(lost, 1, now) then
		lost.Tokens = lost.Cap
		Violations.Strike(rt, ps.Player, "FrameRate")
	end
end

function Violations.PlayerRemoving(rt: Runtime, player: Shapes.PlayerRef): ()
	local ps = PlayerState.Get(rt, player)
	local g = rt.Gate
	if ps ~= nil and g ~= nil and g.FoldPending ~= nil then
		g.FoldPending[ps] = nil
	end
end

return Violations
