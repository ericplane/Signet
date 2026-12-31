--!native
--!optimize 2
--!strict
-- Wake tracks the earliest deadline for Heartbeat work. A periodic recheck limits the
-- delay if a timer misses registration.

local Shapes = require(script.Parent.Parent.Core.Shapes)

type Runtime = Shapes.Runtime

local Wake = {}

-- Recheck deadlines after this many Heartbeats.
Wake.Recheck = 30
-- Rise and Tab.May pass RISE in place of dt when a send requests a flush in a frame
-- already counted.
Wake.RISE = -1
-- FlushClient.Callback passes DECIDED when it has already chosen the flush.
Wake.DECIDED = -2

-- These client indices match Tab.Slots.
local CALMFRAME, CALMAT, TIMER, CREDIT, EARLY = 16, 17, 20, 21, 25
local NOTE, NOTEEND, NOTELEFT, NOTESTOP, PAID, LASTASK, GATHER, SOON, BEATDT, NOTES =
	141, 142, 143, 144, 146, 147, 148, 149, 150, 152
local RESTING, TOOK, CALMFRAME_S, CALMAT_S = 6, 7, 8, 9 -- server slots in Stream.Air
-- Wait for Heartbeat once 80% of the estimated server frame has passed. Use the last
-- frame duration with a minimum of 1/60 second.
local LATE, FRAME = 0.8, 1 / 60
local GATHER_SPAN = 10 -- seconds

--- Keeps the earliest deadline. A deadline of -math.huge wakes the next Heartbeat.
function Wake.At(rt: Runtime, at: number, ownerStamp: boolean?): ()
	local S = rt.Sched
	if S ~= nil then
		local due = S.WakeAt
		-- An earlier owner refresh must not hide a call or held record from the
		-- 30-Heartbeat recheck.
		if not ownerStamp and at < math.huge and rt.Tab ~= nil and not S.ClientDeadline then
			S.ClientDeadline = true
			rt.Tab[NOTEEND] = 0
		end
		if due ~= nil and at < due then
			S.WakeAt = at
			local T = rt.Tab
			if T ~= nil then
				T[CALMAT] = math.min(T[CALMAT], at)
				T[NOTEEND] = 0
			elseif S.Air ~= nil then
				S.Air[CALMAT_S] = math.min(S.Air[CALMAT_S], at)
			end
		end
	end
end

--- Idle Heartbeats can skip Beat until CalmAt or CalmFrame. Sends set Dirty or Hot
--- and deadlines use Wake.At. Stir ends the rest for inbound work, a queued frame, a
--- pending value or a manual flush. Clients keep both limits in Tab for the callback.
function Wake.Stir(rt: Runtime): ()
	local T = rt.Tab
	if T ~= nil then
		T[CALMFRAME], T[NOTEEND] = 0, 0
		if T[EARLY] ~= 0 then
			Wake.Rise(rt)
		end
		return
	end
	local S = rt.Sched
	if S ~= nil and S.Air ~= nil then
		S.Air[CALMAT_S] = -math.huge
	end
end

--- Decides whether a send should wake the flush thread. With EARLY at math.huge,
--- sends in this resumption cycle can leave together. A second cycle before Heartbeat
--- would cost another frame, so Heartbeat then groups sends for GATHER_SPAN seconds.
---
--- For a steady stream or waiting records, a cutoff half a frame after Heartbeat lets
--- other listeners share its flush. A negative cutoff means records are waiting.
function Wake.Soon(rt: Runtime, T: Shapes.Tab): boolean
	local early, k = math.abs(T[EARLY]), T[NOTE]
	T[EARLY] = 0
	if early == math.huge then
		if T[LASTASK] == k then
			T[GATHER] = rt.Clock.Now() + GATHER_SPAN
			return false
		end
		local short = T[TIMER] - (T[CREDIT] + T[NOTESTOP] - T[NOTELEFT] - T[PAID] + 1e-9)
		if short > 0 then
			-- A client with at most one Heartbeat per period can borrow the next
			-- Heartbeat's credit. On a faster client that would send this flush early
			-- and the next one late.
			local dt = if k > NOTES then math.abs(T[k - 1]) else T[BEATDT]
			if dt < 0.9 * T[TIMER] or short > math.min(dt, T[TIMER]) then
				T[LASTASK] = 0
				return false
			end
		end
		T[LASTASK] = k
		return true
	elseif k > NOTES then
		early = T[NOTESTOP] - T[NOTELEFT] + T[k - 1] / 2
	end
	return rt.Clock.Now() < early
end

--- A quiet Heartbeat ends in its callback with RESTING on the server or EARLY on the
--- client. The first server send wakes a flush at the end of the resumption cycle so
--- listeners can still send on that Heartbeat. In the last fifth of a frame, sends
--- wait and leave together at the next Heartbeat.
function Wake.Rise(rt: Runtime): ()
	local S = rt.Sched
	local A = if S ~= nil then S.Air else nil
	if S == nil then
		return
	elseif A ~= nil and A[RESTING] then
		A[RESTING] = false
		if rt.Clock.Now() - rt.FrameNow > LATE * math.max(A[TOOK], FRAME) then
			return
		end
	else
		local T = rt.Tab
		if T == nil or not Wake.Soon(rt, T) then
			return
		end
	end
	Wake.Resume(rt)
end

function Wake.Resume(rt: Runtime): ()
	-- If Defer raises, the next Heartbeat handles the flush.
	local ok = pcall(rt.Scheduler.Defer, rt.Sched.Thread, Wake.RISE)
	if rt.Tab ~= nil then
		rt.Tab[SOON] = ok
		if ok then
			rt.Sched.Scheduled = Wake.RISE
		end
	end
end

--- Schedules broadcasts and marked sessions for the next flush.
@native
function Wake.MarkHot(rt: Runtime): ()
	local S = rt.Sched
	S.Hot = true
	if S.Air[RESTING] then
		Wake.Rise(rt)
	end
end

--- Makes the next flush visit every server session or every client queue.
@native
function Wake.MarkDirty(rt: Runtime): ()
	local S, T = rt.Sched, rt.Tab
	S.Dirty = true
	if T ~= nil then
		T[CALMFRAME], T[NOTEEND] = 0, 0
	end
	if if T ~= nil then T[EARLY] ~= 0 else S.Air ~= nil and S.Air[RESTING] then
		Wake.Rise(rt)
	end
end

--- Clears the timer registry when due so each owner registers its next deadline.
function Wake.Due(rt: Runtime, now: number): boolean
	local S = rt.Sched
	local frame = rt.Frame
	if now < S.WakeAt and frame < S.RecheckAt then
		return false
	end
	S.WakeAt = math.huge
	S.ClientDeadline = false
	S.RecheckAt = frame + Wake.Recheck
	S.SweptAt = now
	return true
end

function Wake.Init(rt: Runtime): ()
	local S = rt.Sched
	S.WakeAt, S.SweptAt = -math.huge, -math.huge
	S.ClientDeadline = false
	S.RecheckAt = 0
	if rt.Realm == "Server" then
		S.Air[CALMAT_S] = -math.huge
		S.Air[CALMFRAME_S] = 0
	end
end

return Wake
