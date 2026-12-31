--!optimize 2
--!strict
-- Aims the flushes of a steady client stream at the server's receive step, so that a
-- record arrives just in time and waits neither on the client nor on the server.
--
-- The client asks: a reliable frame can carry a PHASE_ASK record. The server answers
-- with a PHASE record, which holds the low byte of the frame's sequence number, the
-- server time of the receive step that took it, and how many of the client's frames
-- since the last PHASE shared a server frame with the one before them. A frame that
-- misses its server frame lands with the next one, so that count tells of misses. The
-- server's first PHASE answers no ask: it tells the client that it may ask.
--
-- From these answers the client keeps three values. Grid is the time of a receive step.
-- Aim is how long before a receive step a frame has to leave to reach it. Lo is the
-- longest lead known to be too short.
--
-- A steady stream then flushes once per server frame, on the last Heartbeat that still
-- reaches the receive step. While the frame mirror is full, a second frame takes the
-- records queued after that flush. A missed frame raises Aim by PhaseMissStep. Only a
-- lead that was measured lowers it: that of a probe, of a timer's frame, or of a frame
-- that landed a server frame early. A probe is one more frame for a server frame that
-- already has its flush, sent closer to the receive step.
--
-- FlushClient runs its timer instead for a sparse stream, after PhaseStale seconds
-- without a PHASE, and at any negotiated FlushHz other than 60.
--
-- The state lies in slots of the client's Sched/Tab array, next to what a Heartbeat
-- reads anyway.

local Defaults = require(script.Parent.Parent.Core.Defaults)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Tab = require(script.Parent.Tab)

type PhaseState = Shapes.PhaseState

local Caps = Defaults.Caps
local PERIOD = 1 / Caps.ClientFlushHz -- one server frame
local PROBE_FLOOR = Caps.PhaseProbeFloor
local STAMP_HZ = Caps.PhaseStampHz
local EVERY = Caps.PhaseEvery
local STALE_AFTER = Caps.PhaseStale
local MISS_STEP = Caps.PhaseMissStep
local WRAP = 16777216 -- a stamp has 24 bits
local HALF_WRAP = 8388608
-- A stream is steady from this many Heartbeats with new records per server frame. The
-- lower bound is for a client with fewer than two Heartbeats per server frame.
local DENSE = 1.5
local DENSE_SLOW = 1.1
local TWO = 0.55 * PERIOD -- the frame time of two Heartbeats per server frame
local DENS_RATE = 0.125
local DT_RATE = Tab.DT_RATE
local MAX_DECAY = Tab.MAX_DECAY
local MAX_OVER = Tab.MAX_OVER
local FAST = Tab.FAST
local Q_UP, Q_DOWN, Q_FLOOR = Tab.Q_UP, Tab.Q_DOWN, Tab.Q_FLOOR
local RETRY = 0.25 -- seconds before a steady stream without a fresh PHASE asks again
-- Seconds until an ask without an answer frees its sequence byte. An answer later than
-- that would need a connection that stalled for as long.
local FORGET = 60
local MARGIN = 0.0001 -- the least change of Aim or Lo a probe is worth, in seconds
local ROUNDING = 1e-6 -- seconds, more than the rounding of a probe's earliest time
local PROBE_WAIT = 0.5 -- seconds to wait for a probe's PHASE before the next probe
local PROBE_HOLD = 10 -- seconds without probes after a miss, while the delay varies
-- Seconds between probes at or below Lo, which find out whether the delay has fallen.
-- Every miss doubles the time, up to RETEST_MOST.
local RETEST = 5
local RETEST_MOST = 320
-- The most misses one PHASE raises Aim for. The next flushes ask again and tell the
-- rest.
local MISS_MOST = 4
-- The number of flushes that all ask after Aim fell or a frame missed, so that a wrong
-- Aim costs only a frame or two.
local TRIAL = 8
-- The part of a receive step's lateness that Grid follows. A step that came early moves
-- it at once.
local GRID_RATE = 0.25

local WAIT, FLUSH, SPARSE, PROBE, SECOND, LATE, STALE = 1, 2, 3, 4, 5, 6, 7
-- Tab.Slots
local DT, DTMAX, SLOWED, QUIET, WINN, DTQ, LONES = 22, 23, 24, 27, 28, 30, 151
local SAMPLES, ANSWERED, AIM, GRID, DENS, WINB, WAITING, LASTTARGET = 113, 114, 115, 116, 117, 118, 119, 120
local SECONDED, TRIALS, FLUSHING, ASKDUE, ASKAT, HOLD, PROBING, PROBED = 121, 122, 123, 124, 125, 126, 127, 128
local LO, RETESTS, WROTE, SEQ, SENTAT, TARGET, EXTRA, ASKED = 129, 130, 131, 132, 133, 134, 135, 136
local ASKEDAT, REACH, LASTSEQ, OWED = 137, 138, 139, 140

local framesLeft = Tab.FramesLeft

local Phase = {}

--- Clears the state in a client's Tab array, or in a new array when none is given.
function Phase.New(tab: PhaseState?): PhaseState
	local ph: PhaseState = tab or Tab.New(false)
	for slot = SAMPLES, OWED do
		ph[slot] = 0
	end
	for _, slot in { DT, DTMAX, SLOWED, QUIET, WINN, LONES } do
		ph[slot] = 0
	end
	for _, slot in { SENTAT, TARGET, EXTRA, ASKED, ASKEDAT } do
		ph[slot] = {}
	end
	for _, slot in { ASKDUE, WROTE, PROBING } do
		ph[slot] = false
	end
	for _, slot in { ANSWERED, ASKAT, PROBED, HOLD } do
		ph[slot] = -math.huge
	end
	ph[REACH], ph[RETESTS], ph[LASTSEQ] = MISS_STEP, RETEST, -1
	ph[DTQ] = 1 -- the first Heartbeat brings it down to twice the frame time
	return ph
end

-- How long the next frame may take: the time 49 of 50 frames stay under, or the longest
-- recent frame if that is shorter, and at most twice the average.
--
-- Both errors cost a server frame of delay. A Heartbeat that waits although the next
-- one comes after the cutoff sends the waiting records too late. One that flushes
-- although the next would still have made it leaves that one's records behind. The
-- longest frame alone would be too careful, since most fast clients have a rare long
-- one.
@native
local function nextFrame(ph: PhaseState): number
	local avg, top, q = ph[DT], ph[DTMAX], ph[DTQ]
	top = if top > MAX_OVER * avg then MAX_OVER * avg elseif top < avg then avg else top
	return if q < top then q else top
end

-- How far above the lead of a probe that arrived on time Aim may stay. One frame on
-- time says little about the next, so the usual margin is PhaseMissStep.
--
-- A client whose frames divide the server's evenly (120 or 240 FPS) has the same few
-- leads in every server frame and none to try in between. There Aim has to come below
-- the probed lead, by as much as nextFrame lies above the average frame.
@native
local function pad(ph: PhaseState): number
	local dt = ph[DT]
	local slack = nextFrame(ph) - dt
	if slack < MISS_STEP and math.abs(PERIOD - math.floor(PERIOD / dt + 0.5) * dt) < MISS_STEP then
		return -slack - MARGIN
	end
	return MISS_STEP
end

--- The stamp a PHASE carries for a server time: units of 0.1 ms, modulo 2^24. Gate
--- writes the same stamp.
function Phase.Stamp(serverTime: number): number
	return math.floor(serverTime * STAMP_HZ) % WRAP
end

--- Whether the reliable frame `seq` may carry an ask. It may not while an earlier frame
--- with the same low sequence byte still waits for its PHASE, which would pass for the
--- answer to this one. That wait ends with a PHASE for the earlier frame or a later
--- one, or after FORGET seconds.
function Phase.MayAsk(ph: PhaseState, seq: number, at: number): boolean
	local i = seq % 256 + 1
	local out = ph[ASKED][i]
	return out == nil or out <= ph[LASTSEQ] or at - ph[ASKEDAT][i] >= FORGET
end

--- Notes a reliable frame that left at server time `at` with the full sequence number
--- `seq`. `target` is the receive step it aims at, 0 for a frame of the timer. `extra`
--- marks a frame that may share its server frame without a miss: the timer's, a probe,
--- or one after the first of a flush.
---
--- ph[WROTE] says that the frame carries an ask, and `probe` that it is a probe. The
--- rings hold the last 256 frames and are made with the first ask.
@native
function Phase.Sent(ph: PhaseState, seq: number, at: number, target: number, extra: boolean, probe: boolean): ()
	local kind = if extra then 1 else 0
	local i = seq % 256 + 1
	if ph[WROTE] then
		ph[WROTE] = false
		ph[ASKDUE] = false
		ph[ASKAT] = at
		if #ph[SENTAT] == 0 then
			ph[SENTAT], ph[TARGET], ph[EXTRA] = table.create(256, 0), table.create(256, 0), table.create(256, 0)
			ph[ASKED], ph[ASKEDAT] = table.create(256, -1), table.create(256, 0)
		end
		ph[ASKED][i] = seq
		ph[ASKEDAT][i] = at
		if probe then
			ph[PROBING] = true
			ph[PROBED] = at
			kind = 2
		end
	elseif #ph[SENTAT] == 0 then
		return
	end
	ph[SEQ] = seq
	ph[SENTAT][i] = at
	ph[TARGET][i] = target
	ph[EXTRA][i] = kind
end

--- Takes a PHASE record that arrived at Clock.Now() time `now`. Returns how many frames
--- it found late, or nil when it gave no sample.
function Phase.OnRecord(ph: PhaseState, seq8: number, stamp: number, doubles: number, now: number): number?
	local i = seq8 + 1
	local seq, last = ph[ASKED][i], ph[LASTSEQ]
	if seq == nil or seq <= last then
		-- No frame with this byte has asked, as for the server's first PHASE.
		return nil
	end
	-- The server answers in the order of the frames, so earlier asks get no PHASE any
	-- more.
	ph[LASTSEQ] = seq
	local sentAt = ph[SENTAT][i]
	local diff = (stamp - Phase.Stamp(sentAt)) % WRAP
	if diff >= HALF_WRAP then
		diff -= WRAP
	end
	local lead = diff / STAMP_HZ -- from the send to the receive step that took the frame
	if ph[SEQ] - seq >= 256 or lead < -0.5 or lead > 2 then
		-- Either 256 frames have left since and the ring entries belong to a later
		-- frame, or the server held this one back. Its server frame is unknown, and the
		-- frame after it may share it.
		ph[OWED] = 1
		return nil
	end
	local received = sentAt + lead
	local target, kind = ph[TARGET][i], ph[EXTRA][i]
	local aim, lo, grid = ph[AIM], ph[LO], received
	-- `doubles` counts the frames since the last PHASE that shared a server frame with
	-- the one before them. These are no misses: a frame after the first of its flush,
	-- one of the timer, a probe, and the frame after a late one, which it meets.
	--
	-- A frame that left more than a server frame before a lead that may still be long
	-- enough could have landed a frame early and met the one before it. The count then
	-- says nothing of misses, and neither does it when the rings no longer hold all
	-- these frames.
	local extras, unsure = ph[OWED], last < 0 or ph[SEQ] - last > 256
	if not unsure then
		for k = last + 1, seq do
			local j = k % 256 + 1
			if ph[EXTRA][j] ~= 0 then
				extras += 1
			elseif ph[TARGET][j] - ph[SENTAT][j] - PERIOD > lo then
				unsure = true
			end
		end
	end
	local misses = if unsure then 0 else math.max(0, doubles - extras)
	local late = target ~= 0 and received - target > PERIOD / 2 -- landed one server frame after its target
	ph[OWED] = if late or target == 0 then 1 else 0 -- the next frame may share this one's
	if kind == 2 then
		ph[PROBING] = false
	end
	if ph[SAMPLES] == 0 or now - ph[ANSWERED] >= STALE_AFTER then
		-- The first sample, or the first after a quiet stretch. The frame made this
		-- receive step and arrived after the one before it, so the delay lies between
		-- lead - PERIOD and lead. Older misses hold no probe back.
		aim, lo, misses = lead, lead - PERIOD, 0
		ph[REACH], ph[RETESTS], ph[HOLD] = MISS_STEP, RETEST, -math.huge
		if ph[LASTTARGET] > received + STALE_AFTER then
			-- The server's clock was set back. Targets that lie ahead of it now would
			-- stop every flush until the clock reaches them again.
			ph[LASTTARGET], ph[WAITING], ph[WINB], ph[PROBED] = 0, 0, 0, -math.huge
		end
	else
		-- When a receive step runs late, mostly only that one does. Frames aimed by it
		-- would leave too late.
		local off = (received - ph[GRID] + PERIOD / 2) % PERIOD - PERIOD / 2
		if off > 0 then
			grid -= off * (1 - GRID_RATE)
		end
		if kind == 2 then
			local left = target - sentAt -- the probe's lead
			if late then
				lo = math.max(lo, left)
				ph[REACH] = MISS_STEP
			else
				if left <= lo then
					-- On time at a lead known to be too short, so the delay has fallen.
					-- Each such probe in a row takes a larger step.
					lo = left - ph[REACH]
					ph[REACH] = math.min(2 * ph[REACH], PERIOD)
				end
				local to, was = left + pad(ph), aim
				aim = math.min(aim, math.max(to, (aim + to) / 2))
				if aim < was then
					ph[TRIALS] = TRIAL
				end
			end
		elseif target == 0 or received - target < -PERIOD / 2 then
			-- A frame of the timer, or one that landed a server frame before its
			-- target. It sets the same bounds as a first sample, and what it shared is
			-- the frame it met.
			aim = math.min(aim, math.max(lead + MISS_STEP, (aim + lead + MISS_STEP) / 2))
			lo = math.max(lo, lead - PERIOD)
			misses = 0
		elseif late and misses == 0 then
			misses = 1
		end
	end
	if misses > 0 then
		aim += MISS_STEP * math.min(misses, MISS_MOST)
		lo = math.max(lo, aim - MISS_STEP)
		if kind == 0 and target ~= 0 and pad(ph) < 0 then
			-- Every flush of a client with evenly dividing frames leaves with about
			-- this lead.
			lo = math.max(lo, target - sentAt)
		end
		ph[HOLD] = sentAt
		ph[TRIALS] = TRIAL
		ph[RETESTS] = math.min(2 * ph[RETESTS], RETEST_MOST)
	end
	ph[AIM] = math.max(aim, lo + MISS_STEP)
	ph[LO] = lo
	ph[GRID] = grid
	ph[QUIET] = 0
	ph[ANSWERED] = now
	ph[SAMPLES] += 1
	return misses
end

--- Averages the frame time on every Heartbeat, and keeps the longest recent frame and
--- the time that 49 of 50 frames stay under. Returns false once the average has been
--- FAST or longer for SLOW_MOST Heartbeats in a row. The timer serves such a client.
---
--- FlushClient's Heartbeat handler holds a copy of this, which must keep the same
--- arithmetic. It works out the last value only on a Heartbeat with something to do.
@native
function Phase.Frame(ph: PhaseState, dt: number): boolean
	local avg = ph[DT]
	avg = if avg == 0 then dt else avg + (dt - avg) * DT_RATE
	ph[DT] = avg
	local top = ph[DTMAX] * MAX_DECAY
	-- nextFrame reads at most twice the average, so a hitch counts as that and decays
	-- from there.
	ph[DTMAX] = if dt > top then math.max(top, math.min(dt, MAX_OVER * avg)) else top
	local q = ph[DTQ]
	local by = math.max(math.abs(q - avg), Q_FLOOR * avg)
	ph[DTQ] = math.clamp(if dt > q then q + Q_UP * by else q - Q_DOWN * by, 0.5 * avg, MAX_OVER * avg)
	local slow = if avg < FAST then 0 else ph[SLOWED] + 1
	ph[SLOWED] = slow
	return slow < Tab.SLOW_MOST
end

-- Whether a probe is due for the last server frame that has its flush, while its
-- receive step is still ahead. A probe takes none of the timer's credit.
--
-- Between Lo and Aim it leaves on the first Heartbeat past the middle of the two, or on
-- the last one above Lo. At or below Lo it leaves once every RETESTS seconds. Where Aim
-- lies only PhaseMissStep above Lo, a probe between them could not move it, so none
-- goes.
@native
local function probeDue(ph: PhaseState, at: number, now: number, aim: number, frames: Shapes.Bucket?): boolean
	local left = ph[LASTTARGET] - at
	if
		at - ph[HOLD] > PROBE_HOLD
		and (not ph[PROBING] or at - ph[PROBED] > PROBE_WAIT)
		and left + pad(ph) < aim - MARGIN
	then
		local lo = math.max(ph[LO], 0)
		if
			(
				if left > lo + MARGIN
					then (left <= (aim + lo) / 2 or left - ph[DT] <= lo + MARGIN) and ph[LO] + MISS_STEP < aim - MARGIN
					else at - ph[PROBED] >= ph[RETESTS]
			)
			and frames
			-- A probe spends a frame token, so the mirror has to be nearly full.
			and framesLeft(ph, frames, now) >= math.max(1, PROBE_FLOOR * frames.Cap)
		then
			ph[FLUSHING] = ph[LASTTARGET]
			ph[ASKDUE] = true
			return true
		end
	end
	return false
end

--- Decides what a Heartbeat with waiting records does. `at` is its server time, `now`
--- its Clock.Now(). `fresh` says that records were queued since the Heartbeat before,
--- `urgent` that the game called Net.Flush(). `credit` is the timer's, and `frames` is
--- the frame mirror. ph[ASKDUE] is left true when the flush is to ask.
---
--- WAIT: nothing. A later Heartbeat still makes the server frame, or it has its flush.
--- FLUSH: the flush of a server frame, aimed at ph[FLUSHING].
--- LATE: this Heartbeat came after the cutoff that its records waited for. They leave
---   without a target (ph[FLUSHING] is 0), so nothing is learned from them.
--- PROBE: one more frame for the server frame ph[FLUSHING], which has its flush. When
---   the next flush is due on the same Heartbeat, the probe takes the records in its
---   place: if it misses, they land where that flush would have put them.
--- SECOND: a second frame for that server frame, at most one. It leaves on the last
---   Heartbeat that reaches it by the average frame time, while the mirror is full.
--- SPARSE, STALE: the timer decides. The stream is sparse, or no sample is fresh.
---
--- After a WAIT, ph[QUIET] holds the server time before which every Heartbeat only
--- waits, as long as the frame after it (nextFrame) ends before then too. FlushClient's
--- Heartbeat handler skips this function until that time.
Phase.WAIT, Phase.FLUSH, Phase.SPARSE, Phase.PROBE, Phase.SECOND, Phase.LATE, Phase.STALE = 1, 2, 3, 4, 5, 6, 7
@native
function Phase.Due(
	ph: PhaseState,
	at: number,
	now: number,
	fresh: boolean,
	urgent: boolean,
	credit: number,
	frames: Shapes.Bucket?
): number
	local dt, aim = ph[DT], ph[AIM]
	local step = ph[GRID]
	step += math.ceil((at + aim - step) / PERIOD - 1e-9) * PERIOD
	local waiting = ph[WAITING]
	-- A note from a wait at low credit (see below) that no Heartbeat took up, because
	-- the credit did not grow enough. So nothing waited.
	if waiting < 0 then
		waiting, ph[WAITING] = 0, 0
	end
	ph[QUIET] = 0
	-- Heartbeats with new records per server frame, averaged over server frames. Empty
	-- ones count as 0, and 32 of them make any stream below 5,000 FPS sparse. LONES
	-- holds the flushes that a resting client's sends asked for, spread over the frames
	-- since.
	local dens = ph[DENS]
	do
		local before = ph[WINB]
		if step > before + PERIOD / 2 then
			local gone = math.max(math.floor((step - before) / PERIOD + 0.5), 1)
			local n, lone = ph[WINN], ph[LONES] / gone
			for _ = 1, math.min(gone, 32) do
				dens += (n + lone - dens) * DENS_RATE
				n = 0
			end
			ph[LONES] = 0
			ph[DENS] = dens
			ph[WINB] = step
			ph[WINN] = 0
		end
		if fresh then
			ph[WINN] += 1
		end
	end
	local steady = if dt < TWO then DENSE else DENSE_SLOW
	if ph[SAMPLES] == 0 or now - ph[ANSWERED] >= STALE_AFTER or dt >= FAST or dt <= 0 then
		-- A steady stream on a fast client asks with the timer's next flush until a
		-- PHASE comes. The difference counts both ways, in case the server's clock was
		-- set back.
		if dens >= steady and dt < FAST and math.abs(at - ph[ASKAT]) >= RETRY then
			ph[ASKDUE] = true
		end
		return STALE
	end
	if not urgent and dens < steady and waiting == 0 then
		return SPARSE -- the timer sends it as soon as its credit allows
	end
	-- SECOND aims at ph[FLUSHING], which still holds this target. Only a LATE flush
	-- clears it, and after one no Heartbeat reaches this server frame any more.
	local last = ph[LASTTARGET]
	if
		step <= last + PERIOD / 2
		and ph[SECONDED] ~= last
		and at + dt > step - aim
		and frames
		-- It may only spend a token that a full mirror could not have kept.
		and framesLeft(ph, frames, now) >= math.max(1, frames.Cap - 1)
	then
		ph[SECONDED] = last
		return SECOND
	end
	-- The earliest time for a probe of the server frame that has its flush, while its
	-- receive step is ahead. Only a retest can come where Aim lies right above Lo, or
	-- once the lead has fallen to Lo, where it stays for every later Heartbeat.
	local probe = math.huge
	if last - at > MARGIN then
		probe = ph[HOLD] + PROBE_HOLD
		if ph[PROBING] then
			probe = math.max(probe, ph[PROBED] + PROBE_WAIT)
		end
		if last - at <= math.max(ph[LO], 0) + MARGIN or ph[LO] + MISS_STEP >= aim - MARGIN then
			probe = math.max(probe, ph[PROBED] + ph[RETESTS])
		end
	end
	if credit >= PERIOD / 2 then
		ph[WAITING] = 0
		if waiting > last + PERIOD / 2 and step > waiting + PERIOD / 2 then
			-- After a long client frame this Heartbeat lies past the cutoff that the
			-- one before waited for. Those records leave now, a server frame late, and
			-- the present server frame still gets a flush of its own. The two then
			-- share a server frame, as the frames of one large flush do, so this one is
			-- not judged.
			ph[FLUSHING] = 0
			return LATE
		end
		if step > last + PERIOD / 2 then
			if urgent or at + nextFrame(ph) > step - aim then
				if not urgent and at > probe - ROUNDING and probeDue(ph, at, now, aim, frames) then
					return PROBE
				end
				ph[LASTTARGET] = step
				ph[FLUSHING] = step
				if ph[TRIALS] > 0 then
					ph[TRIALS] -= 1
					ph[ASKDUE] = true
				else
					ph[ASKDUE] = ph[ASKDUE] or at - ph[ASKAT] >= EVERY -- one still due stays due
				end
				return FLUSH
			end
			ph[WAITING] = step -- a later Heartbeat still makes it
		end
		if step <= last + PERIOD / 2 then
			-- This server frame has its flush. A stream that has gone sparse, by either
			-- bound, is the timer's from the next Heartbeat on.
			if dens >= DENSE then
				ph[QUIET] = math.min(step - aim, at + ph[ANSWERED] + STALE_AFTER - now)
			end
			return WAIT
		end
		-- Every Heartbeat before the cutoff waits, unless the samples grow stale first.
		ph[QUIET] = math.min(step - aim, at + ph[ANSWERED] + STALE_AFTER - now)
	elseif waiting == 0 and dens >= DENSE then
		-- There is too little credit for a flush yet. A Heartbeat that waits now waits
		-- for no server frame, and the first one with enough credit starts to wait for
		-- `step`. The handler skips this function until QUIET, so the negative value
		-- tells it to note that.
		if step > last + PERIOD / 2 then
			ph[WAITING] = -step
		end
		ph[QUIET] = math.min(step - aim, at + ph[ANSWERED] + STALE_AFTER - now)
	end
	if at > probe - ROUNDING and probeDue(ph, at, now, aim, frames) then
		return PROBE
	end
	if probe < last - MARGIN and probe < ph[QUIET] then
		ph[QUIET] = probe
	end
	return WAIT
end

return Phase
