-- Checks the shared send schedule at different frame rates and across phase boundaries.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local Schedule = luau.load(fs.readFile(process.args[1] or "bench/src/Shared/Schedule.luau"))()

local tests = 0
local function is(a: any, b: any, what: string)
	assert(a == b, `{what}: {a} ~= {b}`)
	tests += 1
end
local function near(a: number, b: number, what: string)
	assert(math.abs(a - b) < 1e-9, `{what}: {a} ~= {b}`)
	tests += 1
end

-- Returns the sends and the wall time of every send (one entry per send).
local function run(rate: number, seconds: number, dts: { number }, walls: { number }?): (number, { number })
	local s = Schedule.New(rate, seconds)
	assert(s, "scheduled")
	local sent, at, t = 0, {}, 0
	for i, dt in dts do
		local wall = if walls then walls[i] else dt
		t += wall
		local n = Schedule.Due(s, dt, wall)
		for _ = 1, n do
			table.insert(at, t)
		end
		sent += n
	end
	return sent, at
end

-- Generate steady frames at fps for the seconds between Start and Stop.
local function steady(fps: number, seconds: number): { number }
	local dts = {}
	for _ = 1, math.floor(seconds * fps + 0.5) do
		table.insert(dts, 1 / fps)
	end
	return dts
end

-- Use a fixed Park-Miller seed to reproduce jitter.
local seed = 20261018
local function uniform(lo: number, hi: number): number
	seed = seed * 16807 % 2147483647
	return lo + (hi - lo) * seed / 2147483647
end

-- Vary frame lengths between lo and hi seconds but end exactly on the phase boundary.
local function jittered(lo: number, hi: number, seconds: number): { number }
	local dts, t = {}, 0
	while true do
		local dt = uniform(lo, hi)
		if t + dt >= seconds then
			table.insert(dts, seconds - t)
			return dts
		end
		t += dt
		table.insert(dts, dt)
	end
end

-- Sending every frame and sending nothing both bypass scheduling.
is(Schedule.New(math.huge, 10), nil, "every-frame rate is not scheduled")
is(Schedule.New(0, 10), nil, "rate 0 is not scheduled")
is(Schedule.New(nil, 10), nil, "no rate is not scheduled")
is(Schedule.New(0 / 0, 10), nil, "NaN rate is not scheduled")

-- Round the product of seconds and rate with a minimum of one slot.
is(Schedule.Count(20, 10), 200, "S1@20 over 10 s")
is(Schedule.Count(60, 3), 180, "S3 over 3 s")
is(Schedule.Count(0.5, 10), 5, "S9 upload over 10 s")
is(Schedule.Count(0.5, 3), 2, "S9 upload over 3 s (1.5 rounds up)")
is(Schedule.Count(0.5, 0.6), 1, "a phase shorter than one interval sends once")
is(Schedule.Count(1 / 0.3, 0.6), 2, "the simulator's S7 bursts over 0.6 s")
is(Schedule.Count(1200, 10), 12000, "S3 stress over 10 s (Config.StressRate)")
is(Schedule.Count(300, 0.6), 180, "the simulator's S3 stress over 0.6 s")

do
	local s = Schedule.New(20, 10) :: any
	near(s.Offset, 0.025, "first S1@20 slot half an interval in")
	near(s.Offset + (s.Count - 1) * s.Interval, 9.975, "last S1@20 slot half an interval before the end")
	is(s.Cap, 2, "S1@20: at most 100 ms (2 sends) in one frame")
	local b = Schedule.New(1, 3) :: any
	near(b.Offset, 0.5, "S7 bursts at 0.5, 1.5, 2.5 s")
	is(b.Count, 3, "3 bursts in 3 s")
	is(b.Cap, 1, "one burst per frame")
	is((Schedule.New(100, 10) :: any).Cap, 10, "S11: at most 10 sends in one frame")
	is((Schedule.New(1200, 10) :: any).Cap, 120, "S3 stress: at most 120 sends in one frame")
end

-- Steady frames must give exact counts at every configured rate, duration and client
-- frame rate.
local rates = { 20, 60, 10, 1, 0.5, 100, 1 / 0.3 }
for _, seconds in { 10, 3, 2, 0.6 } do
	for _, fps in { 60, 144, 240 } do
		for _, rate in rates do
			local sent = run(rate, seconds, steady(fps, seconds))
			is(sent, Schedule.Count(rate, seconds), `rate {rate} over {seconds} s at {fps} FPS`)
		end
	end
end
-- At 60 FPS, three seconds of S3 should give one send on each of 180 frames.
do
	local sent, at = run(60, 3, steady(60, 3))
	is(sent, 180, "S3: 180 of 180")
	near(at[1], 1 / 60, "S3's first send on the first frame")
	near(at[180], 3, "S3's last send on the last frame")
end

for _, rate in rates do
	for seconds = 0.6, 12, 0.35 do
		local s = Schedule.New(rate, seconds) :: any
		local first, last = s.Offset, s.Offset + (s.Count - 1) * s.Interval
		local margin = math.min(s.Interval / 4, seconds / 2) - 1e-9
		assert(first >= margin and seconds - last >= margin, `rate {rate} over {seconds} s: slots {first} .. {last}`)
		tests += 1
	end
end

do
	for _, rate in rates do
		for round = 1, 30 do
			local sent = run(rate, 10, jittered(0.004, 0.03, 10))
			is(sent, Schedule.Count(rate, 10), `rate {rate} over 10 s, jittered frames, round {round}`)
		end
	end
	for _, rate in { 20, 10, 1, 0.5 } do
		for _, edge in { -0.02, 0.02 } do
			for round = 1, 10 do
				local sent = run(rate, 10, jittered(0.004, 0.03, 10 + edge))
				is(sent, Schedule.Count(rate, 10), `rate {rate}, window end moved {edge} s, round {round}`)
			end
		end
	end
end

-- Carry unused fractions forward so 100 Hz at 60 FPS gives one or two sends per frame.
do
	local s = Schedule.New(100, 3) :: any
	local sent, most, least = 0, 0, math.huge
	for _ = 1, 180 do
		local n = Schedule.Due(s, 1 / 60, 1 / 60)
		sent += n
		most, least = math.max(most, n), math.min(least, n)
	end
	is(sent, 300, "S11: 300 sends in 3 s")
	is(most, 2, "S11: at most 2 in one frame")
	is(least, 1, "S11: at least 1 in every frame")
end

-- A hitch can release at most 100 ms of sends. Skip the excess without shifting later
-- slots.
do
	local dts = steady(60, 10)
	-- Stretch frame 300 at five seconds to one second so 60 S3 slots fall due together.
	local hitched = {}
	for i, dt in dts do
		if i == 300 then
			table.insert(hitched, 1)
		elseif i < 300 or i > 359 then
			table.insert(hitched, dt)
		end
	end
	local s = Schedule.New(60, 10) :: any
	local most = 0
	local t = 0
	local lastAt = 0
	for _, dt in hitched do
		t += dt
		local n = Schedule.Due(s, dt, dt)
		most = math.max(most, n)
		if n > 0 then
			lastAt = t
		end
	end
	is(most, 6, "S3 after a 1 s hitch: 6 sends (100 ms worth) in one frame")
	is(s.Done, 600, "every slot came due (sent or skipped)")
	near(lastAt, 10, "the last slot still on the last frame")
	local sent = run(60, 10, hitched)
	is(sent, 546, "S3 with a 1 s hitch: the 54 slots past the cap skipped")
end

-- A late Stop must never add slots beyond the phase count.
do
	local sent = run(20, 10, steady(60, 12))
	is(sent, 200, "a window 2 s longer still asks for 200")
	local dts = { 0.007 }
	local t = 0.007
	while t < 10.02 do
		table.insert(dts, 1 / 60)
		t += 1 / 60
	end
	is(run(100, 10, dts), 1000, "S11 with the Stop 20 ms late: 1000, not more")
	-- Let jitter extend each window by up to 50 ms at every rate.
	for _, rate in rates do
		for round = 1, 10 do
			local over = uniform(0.005, 0.05)
			local longer = run(rate, 10, jittered(0.004, 0.03, 10 + over))
			is(longer, Schedule.Count(rate, 10), `rate {rate}, window {over} s longer, round {round}`)
		end
	end
end

do
	local s = Schedule.New(1, 10) :: any
	local sent, wall, long = 0, 0, false
	while true do
		local frame = if long then 0.18 else 1 / 60
		if wall + frame > 10 then
			break -- the Stop arrives before this frame's tick
		end
		wall += frame
		local n = Schedule.Due(s, if long then 0.1 else 1 / 60, frame)
		sent += n
		long = n > 0
	end
	is(sent, 10, "S9 with slow sends and a tick dt that lags: 10 of 10")
	is(s.TickTime < 9.3, true, "the tick's summed dt fell behind by more than the last slot's margin")
	-- Vary frames from 4 to 30 ms and report dt as 50 to 100% of wall time at every
	-- rate.
	for _, rate in rates do
		for round = 1, 10 do
			local walls = jittered(0.004, 0.03, 10)
			local dts = {}
			for i, w in walls do
				dts[i] = w * uniform(0.5, 1)
			end
			is(run(rate, 10, dts, walls), Schedule.Count(rate, 10), `rate {rate}, a tick dt that lags, round {round}`)
		end
	end
end

-- When the tick runs first, the latest Heartbeat delta belongs to the previous frame.
-- The tick's own sum must set a lower bound.
for _, rate in { 60, 100 } do
	for round = 1, 10 do
		local walls = jittered(0.004, 0.03, 2.97)
		table.insert(walls, 0.03)
		local s = Schedule.New(rate, 3) :: any
		local sent, before = 0, 0.004
		for _, w in walls do
			sent += Schedule.Due(s, w, before)
			before = w
		end
		is(sent, Schedule.Count(rate, 3), `rate {rate}, Heartbeat's dt a frame late, round {round}`)
	end
end

do
	for _, fps in { 60, 240 } do
		local s = Schedule.New(1200, 10) :: any
		local most = 0
		for _ = 1, 10 * fps do
			most = math.max(most, Schedule.Due(s, 1 / fps, 1 / fps))
		end
		is(s.Done, 12000, `S3 stress at {fps} FPS: 12,000 slots`)
		is(most, 1200 // fps, `S3 stress at {fps} FPS: {1200 // fps} a frame`)
	end
	for round = 1, 30 do
		is(run(1200, 10, jittered(0.004, 0.03, 10)), 12000, `S3 stress, jittered frames, round {round}`)
		local walls = jittered(0.004, 0.03, 10)
		local dts = {}
		for i, w in walls do
			dts[i] = w * uniform(0.5, 1)
		end
		is(run(1200, 10, dts, walls), 12000, `S3 stress, a tick dt that lags, round {round}`)
	end
end

-- Take must return the sum of Heartbeat deltas since the previous read.
do
	local c = Schedule.NewFrameClock()
	is(Schedule.Take(c), 0, "nothing before the first Heartbeat")
	Schedule.Beat(c, 0.004)
	near(Schedule.Take(c), 0.004, "one frame")
	is(Schedule.Take(c), 0, "taken: back to 0")
	Schedule.Beat(c, 0.004)
	Schedule.Beat(c, 0.005)
	near(Schedule.Take(c), 0.009, "two Heartbeats since the tick: both")
end

-- If the tick skips a frame without a simulation step, the next tick still owes the
-- sends due in that interval.
local function skippedTicks(rate: number, share: number, summed: boolean): number
	local s = Schedule.New(rate, 10) :: any
	local c = Schedule.NewFrameClock()
	local dt = 1 / 240
	Schedule.Beat(c, dt)
	local wall, latest, sent = 0, dt, 0
	while wall + dt <= 10 + 1e-9 do
		wall += dt
		local skip = uniform(0, 1) < share and wall + dt <= 10 + 1e-9
		if not skip then
			-- PostSimulation runs first, so the frame clock includes Heartbeats since
			-- the last tick.
			sent += Schedule.Due(s, dt, if summed then Schedule.Take(c) else latest)
		end
		-- Heartbeat still runs every frame.
		Schedule.Beat(c, dt)
		latest = dt
	end
	return sent
end
for _, share in { 0.02, 0.133, 0.19, 0.5 } do
	for _, rate in { 1200, 60, 20 } do
		for round = 1, 10 do
			is(
				skippedTicks(rate, share, true),
				Schedule.Count(rate, 10),
				`rate {rate}, {share * 100} % of ticks skipped, round {round}`
			)
		end
	end
	local old = skippedTicks(1200, share, false)
	assert(old < 12000 * (1 - share / 2), `the latest Heartbeat dt alone loses the skipped frames: {old} at {share}`)
	tests += 1
end

local SEED = 20261006
local FRAME = 1 / 60
do
	is((Schedule.New(60, 10, nil) :: any).Dither, 0, "no seed: no dither")
	is((Schedule.New(60, 10, 0 / 0) :: any).Dither, 0, "a NaN seed: no dither")
	is((Schedule.New(60, 10, math.huge) :: any).Dither, 0, "an infinite seed: no dither")
	near((Schedule.New(60, 10, SEED) :: any).Dither, FRAME, "S3: one server frame")
	near((Schedule.New(20, 10, SEED) :: any).Dither, FRAME, "S5 / S10: one server frame")
	near((Schedule.New(100, 10, SEED) :: any).Dither, 0.01, "a rate above 60 per second: one interval")
	near((Schedule.New(1, 10, SEED) :: any).Dither, FRAME, "S7: one server frame")
	for _, seconds in { 10, 3, 2 } do
		is((Schedule.New(60, seconds, SEED) :: any).Held, true, `S3 over {seconds} s: slots held inside the grid`)
		is((Schedule.New(20, seconds, SEED) :: any).Held, true, `S5 / S10 over {seconds} s: slots held inside the grid`)
		is((Schedule.New(1, seconds, SEED) :: any).Held, false, `S7 over {seconds} s: no slot held`)
	end
	local from = (Schedule.New(60, 10, SEED) :: any).DitherFrom
	is(from >= 0 and from < 1, true, "the sequence's start lies in [0, 1)")
	is((Schedule.New(60, 3, SEED) :: any).DitherFrom, from, "the start depends on the seed alone")
	is((Schedule.New(60, 10, SEED + 1) :: any).DitherFrom ~= from, true, "another seed, another start")
	local g = Schedule.New(20, 10) :: any
	near(Schedule.SlotTime(g, 0), 0.025, "undithered slot 0")
	near(Schedule.SlotTime(g, 199), 9.975, "undithered slot 199")
end

-- Early dither can put slot zero before the nominal offset. Send it at its own time.
do
	local early
	for n = 1, 50 do
		local s = Schedule.New(1, 10, n) :: any
		if not s.Held and Schedule.SlotTime(s, 0) < s.Offset - 0.002 then
			early = s
			break
		end
	end
	assert(early, "no seed dithers slot 0 early")
	local t, first = 0, nil
	while not first and t < 2 do
		t += 0.001
		if Schedule.Due(early, 0.001, 0.001) > 0 then
			first = t
		end
	end
	local at = Schedule.SlotTime(early, 0)
	is(first >= at and first < at + 0.0011, true, "slot 0 dithered early: sent at its slot time")
	is(first < early.Offset, true, "slot 0 dithered early: before the offset")
end

-- Rate, phase and seed alone must determine slot times for every library, client and
-- window.
for _, rate in { 60, 20 } do
	local a, b = Schedule.New(rate, 10, SEED) :: any, Schedule.New(rate, 10, SEED) :: any
	local same = true
	for k = 0, a.Count - 1 do
		same = same and Schedule.SlotTime(a, k) == Schedule.SlotTime(b, k)
	end
	is(same, true, `rate {rate}: the same slot times for every caller with the seed`)
end

for _, rate in { 60, 20, 10, 1, 0.5, 100, 1 / 0.3 } do
	for _, seconds in { 10, 3, 2, 0.6, 7.35 } do
		local s = Schedule.New(rate, seconds, SEED) :: any
		local slack = if s.Held then 0 else s.Dither / 2
		local lo, hi = s.Offset - slack, s.Offset + (s.Count - 1) * s.Interval + slack
		local prev, ok, held = -math.huge, true, 0
		for k = 0, s.Count - 1 do
			local t = Schedule.SlotTime(s, k)
			local grid = s.Offset + k * s.Interval
			ok = ok and t > prev and t >= lo - 1e-12 and t <= hi + 1e-12 and math.abs(t - grid) <= s.Dither / 2 + 1e-12
			ok = ok and t > 0 and t < seconds
			if (t == lo and k > 0) or (t == hi and k < s.Count - 1) then
				held += 1
			end
			prev = t
		end
		is(ok, true, `rate {rate} over {seconds} s: dithered slots in order, inside the grid's span, within W / 2`)
		is(held, 0, `rate {rate} over {seconds} s: no inner slot held at an edge`)
	end
end

-- Without dither, S3, S5 and S10 meet the same point in the server frame throughout the
-- window.
local function phaseBins(s: any, from: number, to: number): { number }
	local bins = table.create(8, 0)
	for k = from, to do
		local p = (Schedule.SlotTime(s, k) % FRAME) / FRAME
		local b = math.clamp(math.floor(p * 8) + 1, 1, 8)
		bins[b] += 1
	end
	return bins
end
for _, rate in { 60, 20 } do
	local grid = Schedule.New(rate, 10) :: any
	local lo, hi = math.huge, -math.huge
	for k = 0, grid.Count - 1 do
		local p = (Schedule.SlotTime(grid, k) % FRAME) / FRAME
		lo, hi = math.min(lo, p), math.max(hi, p)
	end
	is(hi - lo < 1e-6, true, `rate {rate} undithered: every slot at one phase of the server frame`)
	local s = Schedule.New(rate, 10, SEED) :: any
	local bins = phaseBins(s, 0, s.Count - 1)
	local share = s.Count / 8
	for b = 1, 8 do
		assert(math.abs(bins[b] - share) <= 0.2 * share, `rate {rate} dithered: eighth {b} has {bins[b]} of {share}`)
		tests += 1
	end
	for second = 0, 9 do
		local one = phaseBins(s, second * rate, second * rate + rate - 1)
		local used = 0
		for b = 1, 8 do
			used += if one[b] > 0 then 1 else 0
		end
		assert(used >= 5, `rate {rate} dithered, second {second}: {used} eighths`)
		tests += 1
	end
end

local function runDithered(rate: number, seconds: number, dts: { number }): (number, number)
	local s = Schedule.New(rate, seconds, SEED)
	assert(s, "scheduled")
	local sent, most = 0, 0
	for _, dt in dts do
		local n = Schedule.Due(s, dt, dt)
		sent += n
		most = math.max(most, n)
	end
	return sent, most
end
for _, rate in { 60, 20, 10, 1 } do
	for _, seconds in { 10, 3, 2 } do
		for _, fps in { 60, 144, 240 } do
			is(
				runDithered(rate, seconds, steady(fps, seconds)),
				Schedule.Count(rate, seconds),
				`dithered {rate}/s, {seconds} s, {fps} FPS`
			)
		end
	end
	for round = 1, 20 do
		is(
			runDithered(rate, 10, jittered(0.004, 0.03, 10)),
			Schedule.Count(rate, 10),
			`dithered {rate}/s, jittered, round {round}`
		)
	end
end
for _, case in { { 60, 0.005 }, { 20, 0.02 } } do
	for _, edge in { -case[2], case[2] } do
		for round = 1, 10 do
			is(
				runDithered(case[1], 10, jittered(0.003, 0.0045, 10 + edge)),
				Schedule.Count(case[1], 10),
				`dithered {case[1]}/s, window end moved {edge} s, round {round}`
			)
		end
	end
end
-- Consecutive S3 slots are at least 8.3 ms apart, so a 240 FPS frame never holds two
-- sends.
do
	local sent, most = runDithered(60, 10, steady(240, 10))
	is(sent, 600, "dithered S3 at 240 FPS: 600")
	is(most, 1, "dithered S3 at 240 FPS: at most one send a frame")
	local s = Schedule.New(60, 10, SEED) :: any
	local least, top = math.huge, 0
	for _ = 1, 600 do
		local n = Schedule.Due(s, FRAME, FRAME)
		least, top = math.min(least, n), math.max(top, n)
	end
	is(least == 1 and top == 1 and s.Done == 600, true, "dithered S3 on steady 60 FPS frames: one send a frame")
	local total, zero, two = 0, 0, 0
	for round = 1, 10 do
		local j = Schedule.New(60, 10, SEED) :: any
		for _, dt in jittered(0.014, 0.0193, 10) do
			local n = Schedule.Due(j, dt, dt)
			assert(n <= 2, `dithered S3 near 60 FPS: {n} in one frame, round {round}`)
			total += n
			zero += if n == 0 then 1 else 0
			two += if n == 2 then 1 else 0
		end
	end
	is(total, 6000, "dithered S3 on jittered frames near 60 FPS: 600 in each of 10 rounds")
	is(zero > 0 and two > 0, true, "dithered S3 on jittered frames near 60 FPS: some frames send none, some two")
end
do
	local s = Schedule.New(60, 10, SEED) :: any
	is(Schedule.Due(s, 1, 1), 6, "dithered S3 after a 1 s hitch: 6 sends (100 ms worth) in one frame")
end

local function medianWait(rate: number, startPhase: number, ditherSeed: number?): number
	local s = Schedule.New(rate, 10, ditherSeed) :: any
	local waits = {}
	local wall = 0
	while wall < 10 do
		local dt = uniform(0.9, 1.1) / 240
		wall += dt
		for _ = 1, Schedule.Due(s, dt, dt) do
			local sentAt = startPhase + wall
			local nextFrame = (math.floor((sentAt + uniform(0.001, 0.003)) / FRAME) + 1) * FRAME
			table.insert(waits, nextFrame - sentAt)
		end
	end
	table.sort(waits)
	return waits[(#waits + 1) // 2]
end
for _, rate in { 60, 20 } do
	local loP, hiP, loD, hiD = math.huge, -math.huge, math.huge, -math.huge
	for i = 0, 31 do
		local start = i / 32 * FRAME
		local plain, dithered = medianWait(rate, start, nil), medianWait(rate, start, SEED)
		loP, hiP = math.min(loP, plain), math.max(hiP, plain)
		loD, hiD = math.min(loD, dithered), math.max(hiD, dithered)
	end
	assert(hiP - loP > 0.01, `rate {rate} undithered: medians {loP} .. {hiP} s over the start points`)
	assert(hiD - loD < 0.0025, `rate {rate} dithered: medians {loD} .. {hiD} s over the start points`)
	tests += 2
	print(
		string.format(
			"toy model, %d per second: window medians over 32 start points %.1f-%.1f ms undithered, %.1f-%.1f ms dithered",
			rate,
			loP * 1000,
			hiP * 1000,
			loD * 1000,
			hiD * 1000
		)
	)
end

-- Without dither, every burst reaches the same point in the server frame. One wait time
-- then represents the entire window.
do
	local grid, s = Schedule.New(1, 10) :: any, Schedule.New(1, 10, SEED) :: any
	is(s.Count, 10, "S7: 10 bursts in 10 s")
	local phases = {}
	for k = 0, 9 do
		near(
			Schedule.SlotTime(grid, k) % FRAME,
			Schedule.SlotTime(grid, 0) % FRAME,
			`S7 undithered: burst {k} at one phase`
		)
		phases[k + 1] = (Schedule.SlotTime(s, k) % FRAME) / FRAME
	end
	table.sort(phases)
	local widest, closest = phases[1] + 1 - phases[10], phases[1] + 1 - phases[10]
	for i = 2, 10 do
		widest, closest = math.max(widest, phases[i] - phases[i - 1]), math.min(closest, phases[i] - phases[i - 1])
	end
	assert(widest < 0.15 and closest > 0.04, `S7 dithered: phases {closest} .. {widest} of a frame apart`)
	tests += 1
	local function waits(start: number, dither: number?): (number, number)
		local sc = Schedule.New(1, 10, dither) :: any
		local list = {}
		for k = 0, 9 do
			local t = start + Schedule.SlotTime(sc, k)
			list[k + 1] = math.ceil(t / FRAME - 1e-9) * FRAME - t
		end
		table.sort(list)
		return (list[5] + list[6]) / 2, list[10]
	end
	local medP, medD, topP, topD =
		{ math.huge, -math.huge }, { math.huge, -math.huge }, { math.huge, -math.huge }, { math.huge, -math.huge }
	for i = 0, 31 do
		local start = (i + 0.5) / 32 * FRAME
		local m, t = waits(start, nil)
		medP, topP = { math.min(medP[1], m), math.max(medP[2], m) }, { math.min(topP[1], t), math.max(topP[2], t) }
		m, t = waits(start, SEED)
		medD, topD = { math.min(medD[1], m), math.max(medD[2], m) }, { math.min(topD[1], t), math.max(topD[2], t) }
	end
	assert(medP[2] - medP[1] > 0.012 and topP[2] - topP[1] > 0.012, `S7 undithered: medians {medP[1]} .. {medP[2]} s`)
	assert(medD[2] - medD[1] < 0.003, `S7 dithered: medians {medD[1]} .. {medD[2]} s over the start points`)
	assert(topD[2] - topD[1] < 0.0025, `S7 dithered: longest waits {topD[1]} .. {topD[2]} s over the start points`)
	tests += 3
	print(
		string.format(
			"toy model, S7: window medians over 32 start points %.1f-%.1f ms undithered, %.1f-%.1f ms dithered; longest %.1f-%.1f and %.1f-%.1f ms",
			medP[1] * 1000,
			medP[2] * 1000,
			medD[1] * 1000,
			medD[2] * 1000,
			topP[1] * 1000,
			topP[2] * 1000,
			topD[1] * 1000,
			topD[2] * 1000
		)
	)
end

do
	local s = Schedule.New(1, 30, SEED) :: any
	is(s.Count, 30, "S7: 30 bursts in 30 s")
	is(s.Held, false, "S7 over 30 s: no slot held")
	local phases = {}
	for k = 0, 29 do
		phases[k + 1] = (Schedule.SlotTime(s, k) % FRAME) / FRAME
	end
	table.sort(phases)
	local widest, closest = phases[1] + 1 - phases[30], phases[1] + 1 - phases[30]
	for i = 2, 30 do
		widest, closest = math.max(widest, phases[i] - phases[i - 1]), math.min(closest, phases[i] - phases[i - 1])
	end
	assert(widest < 0.06 and closest > 0.02, `S7, 30 bursts: phases {closest} .. {widest} of a frame apart`)
	tests += 1
	local med, top = { math.huge, -math.huge }, { math.huge, -math.huge }
	for i = 0, 31 do
		local start = (i + 0.5) / 32 * FRAME
		local list = {}
		for k = 0, 29 do
			local t = start + Schedule.SlotTime(s, k)
			list[k + 1] = math.ceil(t / FRAME - 1e-9) * FRAME - t
		end
		table.sort(list)
		local m = list[15]
		med, top =
			{ math.min(med[1], m), math.max(med[2], m) }, { math.min(top[1], list[30]), math.max(top[2], list[30]) }
	end
	assert(med[2] - med[1] < 0.0015, `S7, 30 bursts: medians {med[1]} .. {med[2]} s over the start points`)
	assert(top[2] - top[1] < 0.001, `S7, 30 bursts: longest waits {top[1]} .. {top[2]} s over the start points`)
	tests += 2
	print(
		string.format(
			"toy model, S7 with 30 bursts: window medians over 32 start points %.1f-%.1f ms, longest %.1f-%.1f ms",
			med[1] * 1000,
			med[2] * 1000,
			top[1] * 1000,
			top[2] * 1000
		)
	)
end

do
	local function scenarios(overrides: { [string]: number })
		local config = table.clone(luau.load(fs.readFile("bench/src/Config.luau"))())
		for k, v in overrides do
			config[k] = v
		end
		local source = fs.readFile("bench/src/Shared/Scenarios.luau")
		local stub = { Parent = { Parent = { Config = "Config" } } }
		return luau.load(source, {
			environment = {
				script = stub,
				require = function()
					return config
				end,
			},
		})(),
			config
	end
	local S, config = scenarios({})
	is(config.BurstCount, 30, "Config.BurstCount")
	is(S.Seconds(S.ById.Burst), 30, "S7's window: 30 bursts a second apart")
	for _, s in S.List do
		if s.Id ~= "Burst" then
			is(S.Seconds(s), config.Duration, `{s.Id}'s window is Config.Duration`)
		end
	end
	local short = scenarios({ BurstCount = 2, BurstInterval = 0.3, Duration = 0.6 })
	near(short.Seconds(short.ById.Burst), 0.6, "the simulator's S7 window stays Duration long")
	local long = scenarios({ Duration = 60 })
	is(long.Seconds(long.ById.Burst), 60, "a Duration longer than the bursts take is kept")
	local fast = scenarios({ BurstInterval = 0.25 })
	is(fast.Seconds(fast.ById.Burst), 10, "30 bursts a quarter second apart fit Duration")
	local slow = scenarios({ BurstInterval = 2, BurstCount = 7 })
	is(slow.Seconds(slow.ById.Burst), 14, "7 bursts 2 s apart take 14 s")
end

print(`test_schedule: {tests} checks passed`)
