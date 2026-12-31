--!strict
-- Schedules rate-based sends for the server and clients. Every library follows the same
-- schedule during warmup and measurement.

local Schedule = {}

export type Schedule = {
	Interval: number, -- seconds between two slots (1 / rate)
	Offset: number, -- the first slot's time after the phase's start
	Count: number,
	Cap: number, -- the most slots one frame sends (100 ms worth)
	TickTime: number, -- the tick's dt, summed over the phase's ticks so far
	FrameTime: number, -- Heartbeat seconds through the latest tick
	Elapsed: number, -- larger of tick and Heartbeat time
	Done: number, -- slots sent or skipped after a hitch
	Dither: number,
	Held: boolean,
	DitherFrom: number,
}

-- Dither each slot within one 60 Hz server frame.
Schedule.DITHER_SPAN = 1 / 60
local GOLDEN = 0.6180339887498949

-- Run records include this description alongside LatencyMethod.
Schedule.METHOD = "a rate-based phase of D s at r sends/s asks for max(1, round(D x r)) sends, 1/r s apart and "
	.. "centred in the phase (at (k + 0.5)/r s when D x r is whole), on the phase's time (the larger of the tick's "
	.. "summed dt and Heartbeat's dt summed over every frame up to each tick); each frame sends every slot come due, "
	.. "at most 100 ms worth after a hitch; every-frame scenarios send on every tick; a dithered phase (S3, S5, S7 "
	.. "and S10 client -> server) moves slot k by (frac(u0 + k x 0.618...) - 0.5) x min(1/60 s, 1/r), u0 from Config.Seed "
	.. "(the same for every library), each slot held between the first and the last undithered slot where the first "
	.. "lies under two server frames into the phase (Shared/Schedule)"

--- Return the slot count for the phase at the requested rate in Hz.
function Schedule.Count(rate: number, seconds: number): number
	return math.max(1, math.floor(seconds * rate + 0.5))
end

--- Centre slots inside the phase so a send cannot race the phase boundary.
function Schedule.New(rate: number?, seconds: number, seed: number?): Schedule?
	if type(rate) ~= "number" or not (rate > 0) or rate == math.huge then
		return nil
	end
	local interval = 1 / rate
	local count = Schedule.Count(rate, seconds)
	local dithered = type(seed) == "number" and seed == seed and math.abs(seed) < math.huge
	local offset = math.max(0, seconds - (count - 1) * interval) / 2
	local dither = if dithered then math.min(Schedule.DITHER_SPAN, interval) else 0
	return {
		Interval = interval,
		Offset = offset,
		Count = count,
		Cap = math.max(1, math.ceil(rate / 10)),
		TickTime = 0,
		FrameTime = 0,
		Elapsed = 0,
		Done = 0,
		Dither = dither,
		Held = offset < 2 * dither,
		DitherFrom = if dithered then ((seed :: number) * GOLDEN) % 1 else 0,
	}
end

--- Return the dithered time in seconds from phase start for zero-based slot k.
function Schedule.SlotTime(s: Schedule, k: number): number
	local t = s.Offset + k * s.Interval
	if s.Dither > 0 then
		local u = (s.DitherFrom + k * GOLDEN) % 1
		t += (u - 0.5) * s.Dither
		if s.Held then
			t = math.clamp(t, s.Offset, s.Offset + (s.Count - 1) * s.Interval)
		end
	end
	return t
end

--- Use the larger of elapsed tick and Heartbeat time. A physics step can lag wall time
--- when the library's send is expensive.
function Schedule.Due(s: Schedule, dt: number, frameDt: number): number
	s.TickTime += dt
	s.FrameTime += frameDt
	s.Elapsed = math.max(s.TickTime, s.FrameTime)
	-- Honour each slot's own time, including the early half of slot zero's range.
	if s.Done >= s.Count or (s.Dither == 0 and s.Elapsed < s.Offset) then
		return 0
	end
	local due
	if s.Dither > 0 then
		due = s.Done
		while due < s.Count and Schedule.SlotTime(s, due) <= s.Elapsed do
			due += 1
		end
	else
		due = math.min(s.Count, math.floor((s.Elapsed - s.Offset) / s.Interval) + 1)
	end
	local n = due - s.Done
	s.Done = due
	return math.min(n, s.Cap)
end

export type FrameClock = { Since: number }

function Schedule.NewFrameClock(): FrameClock
	return { Since = 0 }
end

function Schedule.Beat(c: FrameClock, dt: number)
	c.Since += dt
end

function Schedule.Take(c: FrameClock): number
	local since = c.Since
	c.Since = 0
	return since
end

return Schedule
