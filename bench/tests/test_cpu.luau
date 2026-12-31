-- Checks CPU summaries, idle subtraction and noise floors against synthetic timing
-- samples.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local task = require("@lune/task")

local MEASURE_PATH = process.args[1] or "bench/src/Shared/Measure.luau"

local function service()
	return {
		IsClient = function()
			return false
		end,
	}
end
-- selene: allow(global_usage) -- standalone benchmark-module loader, as bench/tests/test_validation.luau
local env = setmetatable({
	game = {
		GetService = function(_self, _name)
			return service()
		end,
	},
	task = task,
}, { __index = _G })
local Measure = luau.load(fs.readFile(MEASURE_PATH), { environment = env })()

local tests = 0
local function near(a: any, b: number, what: string)
	assert(type(a) == "number" and math.abs(a - b) < 1e-9, `{what}: {a} ~= {b}`)
	tests += 1
end
local function is(a: any, b: any, what: string)
	assert(a == b, `{what}: {a} ~= {b}`)
	tests += 1
end

-- Model n measured frames at fps with hb milliseconds of Heartbeat and dt milliseconds
-- per frame.
local function frames(n: number, hb: number?, dt: number, fps: number)
	return {
		Seconds = n * dt / 1000,
		Fps = { P50 = fps },
		FrameMs = { N = n, Mean = dt },
		Sums = {
			HeartbeatN = if hb then n else 0,
			HeartbeatMs = if hb then n * hb else 0,
			HeartbeatMsSq = if hb then n * hb * hb else 0,
			MeasureN = n,
			FrameMs = n * dt,
			FrameMsSq = n * dt * dt,
		},
	}
end
local function cpu(totalMs: number, calls: number)
	return { Total = totalMs / 1000, Calls = calls, Max = 0 }
end

-- The tick costs 1 µs per idle frame and 50 µs with sends and payloads.
local base = { Frames = frames(120, 0.5, 16.667, 60), Tick = cpu(0.12, 120) }
local window = { Frames = frames(720, 0.6, 16.667, 60), Tick = cpu(36, 720) }

-- Without tick coverage the full increase counts. Spread 0.1 ms across 720 frames over
-- ten measured seconds.
local s = Measure.CpuSummary({
	Duration = 10,
	Send = cpu(20, 600),
	Flush = cpu(5, 720),
	Handler = cpu(1, 600),
	Window = window,
	Baseline = base,
	Covers = { Tick = false },
})
near(s.SendMsPerSec, 2, "send ms/s")
near(s.FlushMsPerSec, 0.5, "flush ms/s")
near(s.HandlerMsPerSec, 0.1, "handler ms/s")
near(s.HeartbeatMsPerSec, 7.2, "Heartbeat ms/s, not covered")
near(s.MsPerSec, 9.8, "total, not covered")
near(s.HeartbeatDeltaMs, 0.1, "Heartbeat delta per frame")
near(s.HeartbeatsPerSec, 720 / (720 * 16.667 / 1000), "Heartbeats per second")
is(s.TickMsPerSec, nil, "no tick subtraction when not covered")

-- With coverage subtract the extra tick work, 36 ms less 720 idle ticks of 1 us each.
s = Measure.CpuSummary({
	Duration = 10,
	Send = cpu(20, 600),
	Flush = cpu(5, 720),
	Handler = cpu(1, 600),
	Window = window,
	Baseline = base,
	Covers = { Tick = true },
})
near(s.TickMsPerSec, (36 - 0.72) / 10, "tick ms/s")
near(s.HeartbeatMsPerSec, (72 - (36 - 0.72)) / 10, "Heartbeat ms/s, covered")
near(s.MsPerSec, 2 + 0.5 + (72 - 35.28) / 10 + 0.1, "total, covered")
is(s.HeartbeatCovered, true, "covered flag kept")

-- A small negative within the noise floor reads zero. Keep larger negatives but never
-- let the total fall below zero.
local noisyBase = { Frames = frames(120, 0.5, 16.667, 60), Tick = cpu(0.12, 120) }
-- Give the idle frame times a spread of 0.2 ms.
noisyBase.Frames.Sums.HeartbeatMsSq = 120 * (0.5 * 0.5 + 0.04)
local slightlyLower = { Frames = frames(720, 0.499, 16.667, 60), Tick = cpu(0.72, 720) }
s = Measure.CpuSummary({ Duration = 10, Window = slightlyLower, Baseline = noisyBase, Covers = { Tick = false } })
is(s.HeartbeatMsPerSec, 0, "small negative reads 0")
is(s.Noise, "Heartbeat", "named in Noise")
assert(s.HeartbeatNoiseMsPerSec > 0.072, "noise floor covers the shortfall")
local muchLower = { Frames = frames(720, 0.1, 16.667, 60), Tick = cpu(0.72, 720) }
s = Measure.CpuSummary({
	Duration = 10,
	Send = cpu(1, 10),
	Window = muchLower,
	Baseline = noisyBase,
	Covers = { Tick = false },
})
near(s.HeartbeatMsPerSec, -0.4 * 720 / 10, "large negative kept")
is(s.Noisy, "Heartbeat", "named in Noisy")
is(s.MsPerSec, 0, "total floors at 0")

-- Without readable HeartbeatTime only the timed parts count.
local blindBase = { Frames = frames(120, nil, 16.667, 60) }
local blind = { Frames = frames(720, nil, 16.667, 60) }
s = Measure.CpuSummary({ Duration = 10, Send = cpu(20, 600), Window = blind, Baseline = blindBase })
is(s.HeartbeatMsPerSec, nil, "no Heartbeat term")
near(s.MsPerSec, 2, "timed parts only")
assert(type(s.Without) == "string", "says what is missing")
is(s.Complete, false, "not complete without Stats.HeartbeatTime")
assert(type(s.Partial) == "string", "partial, with why")

-- Only complete coverage permits ranking. Partial summaries remain visible.
local all = { Tick = true, Other = true, Deferred = true }
s = Measure.CpuSummary({ Duration = 10, Window = window, Baseline = base, Covers = all })
is(s.Complete, true, "every part covered: complete")
is(s.Partial, nil, "no Partial when complete")
s = Measure.CpuSummary({
	Duration = 10,
	Window = window,
	Baseline = base,
	Covers = { Tick = true, Other = true, Deferred = false },
})
is(s.Complete, false, "deferred threads not covered: partial")
assert(string.find(s.Partial, "deferred threads", 1, true), "Partial names deferred threads")
assert(type(s.HeartbeatMsPerSec) == "number", "the covered Heartbeat term still counts in the total")
s = Measure.CpuSummary({
	Duration = 10,
	Window = window,
	Baseline = base,
	Covers = { Tick = false, Other = true, Deferred = true },
})
assert(string.find(s.Partial, "misses callbacks on the tick's signal", 1, true), "Partial names the tick's signal")
-- Unknown coverage could count the tick twice. Omit the Heartbeat term.
s = Measure.CpuSummary({ Duration = 10, Send = cpu(20, 600), Window = window, Baseline = base, Covers = {} })
is(s.HeartbeatMsPerSec, nil, "unknown tick coverage: no Heartbeat term in the total")
near(s.HeartbeatUnusedMsPerSec, 7.2, "the value, for reference")
near(s.MsPerSec, 2, "timed parts only, nothing counted twice")
assert(string.find(s.Partial, "not known to cover", 1, true), "Partial says it is not known")

s = Measure.CpuSummary({ Duration = 10, Window = window, Baseline = base, Client = true })
is(s.Capped, 60, "capped at 60")
is(s.FrameCostMs, nil, "no cost when capped")
local freeBase = { Frames = frames(120, 0.5, 5, 200), Tick = cpu(0.12, 120) }
local freeWindow = { Frames = frames(720, 0.6, 5.5, 182), Tick = cpu(36, 720) }
s = Measure.CpuSummary({ Duration = 10, Window = freeWindow, Baseline = freeBase, Client = true })
is(s.Capped, nil, "uncapped")
near(s.FrameCostMs, 0.5, "frame cost ms")
near(s.FrameCostPct, 0.5 / (1000 / 60) * 100, "share of a 60 FPS frame")
local at144 = { Frames = frames(120, 0.5, 1000 / 144, 144) }
s = Measure.CpuSummary({ Duration = 10, Window = freeWindow, Baseline = at144, Client = true })
is(s.Capped, 144, "capped at a monitor rate in the baseline window")
local at90 = { Frames = frames(120, 0.5, 1000 / 90, 90.4) }
s = Measure.CpuSummary({ Duration = 10, Window = freeWindow, Baseline = at90, Client = true, FramerateCap = 90 })
is(s.Capped, 90, "capped at the client's readable cap")
s = Measure.CpuSummary({ Duration = 10, Window = freeWindow, Baseline = at90, Client = true })
is(s.Capped, nil, "90 FPS without that cap is not a cap")
is(Measure.CappedAt(59.2), 60, "within 1 FPS of 60")
is(Measure.CappedAt(58.5), nil, "not within 1 FPS of 60")
local slowed = { Frames = frames(720, 0.6, 1000 / 144.4, 144.4), Tick = cpu(36, 720) }
s = Measure.CpuSummary({ Duration = 10, Window = slowed, Baseline = freeBase, Client = true })
is(s.Capped, nil, "a measured window at a listed rate is not a cap")
near(s.FrameCostMs, 1000 / 144.4 - 5, "its frame cost")
is(Measure.CappedAt(144.2, 120), nil, "144 FPS cannot be a cap under a readable cap of 120")
is(Measure.CappedAt(60.3, 120), 60, "a vsync rate below the readable cap still is")
is(Measure.CappedAt(144.2, 0), 144, "a cap reading of 0 is not interpreted")

local bf = frames(120, 0.5, 16.667, 60)
bf.StatsHeartbeatMs = { Mean = 0.5 }
bf.Stats = { PhysicsStepTime = { Mean = 0.25, N = 120 } }
local wf = frames(720, 0.6, 16.667, 60)
wf.StatsHeartbeatMs = { Mean = 0.6 }
wf.Stats = { PhysicsStepTime = { Mean = 0.75, N = 720 } }
local d = Measure.StatsDeltas({ Frames = bf }, { Frames = wf })
near(d.HeartbeatTime.Delta, 0.1, "HeartbeatTime delta")
near(d.PhysicsStepTime.Delta, 0.5, "probe counter delta")
is(d.FrameTime, nil, "no FrameTime samples, no delta")

-- Remove handler time from covered frames so the summary counts it once.
local inParts = Measure.NewHandlerIn()
inParts.Tick = cpu(0.5, 50)
inParts.TickDeferred = cpu(0.3, 30)
inParts.Other = cpu(0.2, 20)
s = Measure.CpuSummary({
	Duration = 10,
	Handler = cpu(1, 600),
	HandlerIn = inParts,
	Window = window,
	Baseline = base,
	Covers = { Tick = true, Other = false, Deferred = true },
})
near(s.ListenerInHeartbeatMsPerSec, 0.08, "listener time inside covered parts")
near(s.HeartbeatMsPerSec, (72 - (36 - 0.72) - 0.8) / 10, "Heartbeat term without the tick and that listener time")
near(s.MsPerSec, (72 - 35.28 - 0.8) / 10 + 0.1, "total counts the handler once")
s = Measure.CpuSummary({ Duration = 10, HandlerIn = inParts, Window = window, Baseline = base, Covers = {} })
near(s.ListenerInHeartbeatMsPerSec, 0, "nothing taken out when nothing is known to be covered")

-- Check the tick signal, the other signal and deferred threads independently.
local c = Measure.Covers({
	HeartbeatCovers = {
		Heartbeat = { Covered = true },
		PostSimulation = { Covered = false },
		Deferred = { Covered = false },
	},
}, "Heartbeat")
is(c.Tick, true, "Heartbeat covered")
is(c.Other, false, "PostSimulation not covered")
is(c.Deferred, false, "deferred not covered")
c = Measure.Covers({ HeartbeatCovers = { PostSimulation = { Covered = false } } }, "PostSimulation")
is(c.Tick, false, "PostSimulation tick not covered")
is(c.Other, nil, "Heartbeat not probed")
is(next(Measure.Covers(nil, "Heartbeat")), nil, "no probe, nothing known")

local step, begin = Measure.NewStep()
local seen = {}
task.defer(function() -- the tick, the signal's first handler
	begin("Tick")
	table.insert(seen, step.Phase)
end)
-- Dispatch to the game on the same signal as the tick and defer the flush.
task.defer(function()
	table.insert(seen, step.Phase)
	task.defer(function()
		table.insert(seen, step.Phase)
	end)
end)
task.wait(0.05)
is(table.concat(seen, ","), "Tick,Tick,TickDeferred", "phases of the handlers and the deferred flush")
is(step.Phase, nil, "after the signal: nil (a remote-event dispatch, say)")
begin("Other")
is(step.Phase, "Other", "the other signal's part")
task.wait(0.05)
is(step.Phase, nil, "and its end")
local total, parts = Measure.NewCpu(), Measure.NewHandlerIn()
begin("Tick")
Measure.AddListener(total, parts, step, 0.002, 0.0025)
task.wait(0.05)
Measure.AddListener(total, parts, step, 0.001, 0.0012)
near(total.Total, 0.003, "every handler call in the total (the handler's timed part)")
near(parts.Tick.Total, 0.0025, "the whole listener of the call inside the tick's part in it")
Measure.AddListener(total, parts, step, nil, 0.0004)
is(total.Calls, 2, "a delivery the harness took before the handler is no handler call")
begin("Tick")
step.Timing, step.Nested = true, 0
Measure.AddListener(total, parts, step, 0.0015, 0.002)
step.Timing = false
near(step.Nested, 0.002, "nested listener time for the call")
near(parts.Tick.Total, 0.0025, "not in the tick's part again")
near(total.Total, 0.0045, "its handler counted once")

-- An idle flush takes 0.09 ms.
local idleFlush = { Frames = frames(120, 0.5, 16.667, 60), Tick = cpu(12, 120), Flush = cpu(10.8, 120) }
local busyFlush = { Frames = frames(720, 0.5 + 0.09, 16.667, 60), Tick = cpu(72 + 64.8, 720) }
s = Measure.CpuSummary({
	Duration = 10,
	-- Add 0.01 ms of real flushing to the same 0.09 ms of idle work per frame.
	Flush = cpu(64.8 + 7.2, 720),
	Window = busyFlush,
	Baseline = idleFlush,
	Covers = all,
})
near(s.FlushIdleMsPerSec, 6.48, "the idle flush taken out")
near(s.FlushMsPerSec, 0.72, "the flush's work over idle")
-- The same idle work in a library's Heartbeat callback must also cancel out.
local ownIdle = { Frames = frames(120, 0.59, 16.667, 60), Tick = cpu(12, 120) }
local ownBusy = { Frames = frames(720, 0.59 + 0.01, 16.667, 60), Tick = cpu(72, 720) }
s = Measure.CpuSummary({ Duration = 10, Window = ownBusy, Baseline = ownIdle, Covers = all })
near(s.MsPerSec, 0.72, "own Heartbeat callback: the same 0.72 ms/s")
-- Without a baseline flush the full call counts.
s = Measure.CpuSummary({ Duration = 10, Flush = cpu(5, 720), Window = window, Baseline = base, Covers = all })
near(s.FlushMsPerSec, 0.5, "no baseline flush: in full")
local noisyFlush = { Frames = frames(120, 0.5, 16.667, 60), Tick = cpu(12, 120), Flush = cpu(10.8, 120) }
noisyFlush.Flush.Sq = 120 * (0.00009 ^ 2 + 0.00002 ^ 2) -- per-call spread 20 us
s = Measure.CpuSummary({ Duration = 10, Flush = cpu(64.7, 720), Window = window, Baseline = noisyFlush, Covers = all })
is(s.FlushMsPerSec, 0, "a small negative flush term reads 0")
assert(string.find(s.Noise or "", "Flush", 1, true), "named in Noise")

local yanBase = { Frames = frames(120, 0.5, 16.667, 60), Tick = cpu(0.12, 120), Flush = cpu(0, 120) }
local yanWindow = { Frames = frames(720, 0.55, 16.667, 60), Tick = cpu(0.72 + 36, 720) }
s = Measure.CpuSummary({
	Duration = 10,
	-- Subtract the nested listener's 0.02 ms from the 0.05 ms timed flush.
	Flush = cpu(21.6, 720),
	Handler = cpu(10.8, 720),
	HandlerIn = Measure.NewHandlerIn(),
	Window = yanWindow,
	Baseline = yanBase,
	Covers = all,
})
near(s.HeartbeatMsPerSec, 0, "the tick's time comes out whole")
is(s.Noise, nil, "no noise-clipped negative hides a double count")
near(s.MsPerSec, (21.6 + 10.8) / 10, "flushing + handler, each once")
-- Keep nested listener time in raw SendCpu but remove it from the send term.
s = Measure.CpuSummary({ Duration = 10, Send = cpu(20, 600), SendNested = 0.005, Window = window, Baseline = base })
near(s.SendMsPerSec, 1.5, "send calls without the nested listeners")

is(Measure.Throttled(60, 60), false, "one render per Heartbeat: not throttled")
is(Measure.Throttled(58, 60), false, "two renders short at the window's edges: not throttled")
is(Measure.Throttled(57, 60), true, "three short in a second: throttled")
is(Measure.Throttled(15, 60), true, "15 of 60 per second: throttled")
is(Measure.Throttled(711, 720), false, "a 12 s window within 2 + 1 %")
is(Measure.Throttled(700, 720), true, "about 0.4 s of throttled frames in a 12 s window: throttled")
is(Measure.Throttled(0, 0), false, "no frames: nothing to say")
-- Throttling in either window rules out a frame cost estimate. Keep the CPU terms.
local throttledWindow = { Frames = frames(720, 0.6, 5.5, 182), Tick = cpu(36, 720) }
throttledWindow.Frames.Throttled = true
s = Measure.CpuSummary({ Duration = 10, Window = throttledWindow, Baseline = freeBase, Client = true })
is(s.Throttled, true, "throttled measured window")
is(s.FrameCostMs, nil, "no frame cost when throttled")
is(s.FrameCostPct, nil, "no frame cost share when throttled")
is(s.Capped, nil, "not reported as capped")
near(s.ThrottledCostMs, 0.5, "the difference, for reference only")
assert(type(s.MsPerSec) == "number", "the CPU ms per second is still computed")
local throttledBase = { Frames = frames(120, 0.5, 66.667, 15), Tick = cpu(0.12, 120) }
throttledBase.Frames.Throttled = true
s = Measure.CpuSummary({ Duration = 10, Window = freeWindow, Baseline = throttledBase, Client = true })
is(s.Throttled, true, "throttled baseline window")
is(s.FrameCostMs, nil, "no frame cost when the baseline was throttled")
s = Measure.CpuSummary({ Duration = 10, Window = freeWindow, Baseline = freeBase, Client = true })
is(s.Throttled, nil, "an unthrottled client has no Throttled flag")
near(s.FrameCostMs, 0.5, "and its frame cost")

-- Model newest-first callbacks, with PostSimulation ahead of Heartbeat and deferred
-- work completing between signals.
local function newSignal(newestFirst: boolean?)
	local sig = { fns = {} }
	function sig:Connect(fn)
		table.insert(self.fns, fn)
		local conn = {}
		function conn.Disconnect()
			local at = table.find(sig.fns, fn)
			if at then
				table.remove(sig.fns, at)
			end
		end
		return conn
	end
	function sig:Fire(...)
		local fns = table.clone(self.fns)
		if newestFirst then
			for i = #fns, 1, -1 do
				fns[i](...)
			end
			return
		end
		for _, fn in fns do
			fn(...)
		end
	end
	return sig
end
local function realm(client: boolean)
	local run = { RenderStepped = newSignal(), Heartbeat = newSignal() }
	function run.IsClient()
		return client
	end
	local stats = { HeartbeatTime = 0.002, FrameTime = 0.016 }
	-- selene: allow(global_usage) -- standalone benchmark-module loader, as above
	local realmEnv = setmetatable({
		game = {
			GetService = function(_self, name)
				return if name == "RunService" then run elseif name == "Stats" then stats else service()
			end,
		},
		task = task,
	}, { __index = _G })
	return luau.load(fs.readFile(MEASURE_PATH), { environment = realmEnv })(), run
end
local ClientMeasure, clientRun = realm(true)
local sampler = ClientMeasure.StartFrames()
for frame = 1, 120 do
	if frame % 4 == 0 then
		clientRun.RenderStepped:Fire(4 / 60)
	end
	clientRun.Heartbeat:Fire(1 / 60)
end
local f = sampler:Stop()
is(f.Heartbeats, 120, "the client sampler counts its Heartbeats")
is(f.FrameMs.N, 30, "and its RenderStepped frames")
is(f.Throttled, true, "throttled")
is(f.Sums.HeartbeatN, 120, "Stats.HeartbeatTime read on every Heartbeat, not on every render")
near(f.StatsHeartbeatMs.Mean, 2, "in milliseconds")
is(#clientRun.Heartbeat.fns + #clientRun.RenderStepped.fns, 0, "Stop disconnects both")
sampler = ClientMeasure.StartFrames()
for _ = 1, 120 do
	clientRun.RenderStepped:Fire(1 / 60)
	clientRun.Heartbeat:Fire(1 / 60)
end
f = sampler:Stop()
is(f.Throttled, nil, "one render per Heartbeat: not throttled")
is(f.Sums.HeartbeatN, 120, "the same Heartbeat samples as one per render")
local ServerMeasure, serverRun = realm(false)
sampler = ServerMeasure.StartFrames()
for _ = 1, 60 do
	serverRun.Heartbeat:Fire(1 / 60)
end
f = sampler:Stop()
is(f.Heartbeats, nil, "the server's frames are its Heartbeats: no separate count")
is(f.Throttled, nil, "and no throttle")
is(f.FrameMs.N, 60, "server frames")
is(f.Sums.HeartbeatN, 60, "server Heartbeat samples")
is(ServerMeasure.WindowRecord({ Frames = f }).Throttled, nil, "the baseline record carries the flag only when set")

-- An idle frame cap can pace the mean while individual frame times vary.
is(Measure.CappedAt(249.7, nil, 240.0), 240, "the pilot's 240 FPS cap, by its mean")
is(Measure.CappedAt(249.2, nil, 238.0), 240, "the pilot's lowest baseline mean (-0.83 %)")
is(Measure.CappedAt(249.7), nil, "by its p50 alone it reads uncapped (the rule before)")
is(Measure.CappedAt(249.7, nil, 234.9), nil, "more than 2 % below the rate: not a cap")
is(Measure.CappedAt(260, nil, 241.5), nil, "more than 0.5 % above the rate: not a cap")
is(Measure.CappedAt(150, nil, 141.2), 144, "within 2 % below 144")
is(Measure.CappedAt(nil, nil, 59.9), 60, "the mean alone")
is(Measure.CappedAt(97, 90, 89.4), 90, "a readable cap, by its mean")
is(Measure.CappedAt(250, 120, 240.0), nil, "a readable cap of 120 still rules out 240")
local pilotBase = { Frames = frames(480, 0.5, 4.166, 249.8) }
pilotBase.Frames.Fps.Mean = 240.0
local pilotWindow = { Frames = frames(2880, 0.5, 4.166, 249.7) }
pilotWindow.Frames.Fps.Mean = 240.0
s = Measure.CpuSummary({ Duration = 10, Window = pilotWindow, Baseline = pilotBase, Client = true })
is(s.Capped, 240, "the pilot's client reads capped")
near(s.BaselineFpsMean, 240, "the idle mean is recorded")
is(s.FrameCostMs, nil, "and has no frame cost")

local function spanFrames(n: number, span: number, sd: number, blockSd: number, dt: number, fps: number)
	local w = frames(n, nil, dt, fps)
	w.Fps.Mean = fps
	local sums = w.Sums
	local blocks = n // 30
	sums.SpanN = n
	sums.SpanMs = n * span
	sums.SpanMsSq = n * (span * span + sd * sd * (n - 1) / n)
	sums.SpanBlocks = blocks
	sums.SpanBlockMs = blocks * span
	sums.SpanBlockMsSq = blocks * span * span + blockSd * blockSd * (blocks - 1)
	sums.FrameBlocks = blocks
	sums.FrameBlockMs = blocks * dt
	sums.FrameBlockMsSq = blocks * dt * dt + blockSd * blockSd * (blocks - 1)
	sums.BlockFrames = 30
	return w
end
local spanAll =
	{ Pre = true, Tick = true, Other = true, Deferred = true, DeferredTwice = true, Wait = false, Remote = false }

-- Adding 1 ms in each of 600 measured frames gives 60 ms/s over ten seconds even with
-- 720 frames including Drain.
local idleB = { Frames = spanFrames(180, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.18, 180) }
local idleQ = { Frames = spanFrames(60, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.06, 60) }
local known = { Frames = spanFrames(720, 2 + 600 / 720, 0.1, 0.02, 16.667, 60), Tick = cpu(0.72, 720) }
s = Measure.SpanCpuSummary({ Duration = 10, Window = known, Baseline = idleB, Quiet = idleQ, Covers = spanAll })
near(s.SpanMsPerSec, 60, "the known answer: 1 ms per Measure frame at 60 FPS is 60 ms/s")
near(s.MsPerSec, 60, "and the total")
is(s.Complete, true, "every frame position covered: complete")
is(s.Partial, nil, "no Partial")
is(s.Baselines, 2, "two idle windows")
is(s.SpanNoiseFrom, "blocks", "the error from block means")
is(s.Outside, "task.wait resumptions; remote-event handlers", "what the calibration found outside the span")

local driftB = { Frames = spanFrames(180, 1.8, 0.1, 0.02, 16.667, 60) }
local driftQ = { Frames = spanFrames(60, 2.2, 0.1, 0.02, 16.667, 60) }
local drifted = { Frames = spanFrames(720, 2.5, 0.1, 0.02, 16.667, 60) }
s = Measure.SpanCpuSummary({ Duration = 10, Window = drifted, Baseline = driftB, Quiet = driftQ, Covers = spanAll })
near(s.SpanIdleMs, 2.0, "the idle level: the mean of both idle windows")
near(s.SpanBaselineMs, 1.8, "the baseline window's")
near(s.SpanQuietMs, 2.2, "the Quiet window's")
near(s.SpanMsPerSec, 0.5 * 720 / 10, "the drift cancels: 0.5 ms per frame")
s = Measure.SpanCpuSummary({ Duration = 10, Window = drifted, Baseline = driftB, Covers = spanAll })
near(s.SpanMsPerSec, 0.7 * 720 / 10, "with the baseline window alone the drift would count")
is(s.Baselines, 1, "one idle window")

-- Pool the idle windows' block variances. The noise floor is three standard errors.
local function blockFloor(nw: number, kw: number, bsdw: number, idles: { { number } }, secs: number): number
	local seW = math.sqrt(bsdw * bsdw * 30 / nw)
	local pooled, dof = 0, 0
	for _, w in idles do
		pooled += w[3] * w[3] * (w[2] - 1)
		dof += w[2] - 1
	end
	local errSq = 0
	for _, w in idles do
		errSq += pooled / dof * 30 / w[1]
	end
	local seIdle = math.sqrt(errSq) / #idles
	assert(kw >= 2, "the window needs two blocks")
	return 3 * nw * math.sqrt(seW * seW + seIdle * seIdle) / secs
end
local noisyB = { Frames = spanFrames(180, 2, 0.1, 0.3, 16.667, 60) }
local noisyQ = { Frames = spanFrames(60, 2, 0.1, 0.3, 16.667, 60) }
local noisyW = { Frames = spanFrames(720, 2, 0.1, 0.3, 16.667, 60) }
s = Measure.SpanCpuSummary({ Duration = 10, Window = noisyW, Baseline = noisyB, Quiet = noisyQ, Covers = spanAll })
near(s.SpanNoiseMsPerSec, blockFloor(720, 24, 0.3, { { 180, 6, 0.3 }, { 60, 2, 0.3 } }, 10), "the block-mean floor")
local frameFloor = 3 * 720 * math.sqrt(0.01 / 720 + (0.25 * (0.01 / 180 + 0.01 / 60))) / 10
assert(s.SpanNoiseMsPerSec > 5 * frameFloor, "correlated blocks: far above the independent-frames floor")
local shortB = { Frames = spanFrames(25, 2, 0.1, 0, 16.667, 60) }
s = Measure.SpanCpuSummary({ Duration = 10, Window = noisyW, Baseline = shortB, Covers = spanAll })
is(s.SpanNoiseFrom, "frames", "an idle window without two blocks: from frames")

local lowW = { Frames = spanFrames(720, 2 - 0.01, 0.1, 0.3, 16.667, 60) }
s = Measure.SpanCpuSummary({
	Duration = 10,
	Send = cpu(20, 600),
	Window = lowW,
	Baseline = noisyB,
	Quiet = noisyQ,
	Covers = spanAll,
})
is(s.SpanMsPerSec, 0, "a negative within the floor reads 0")
is(s.Noise, "Span", "named in Noise")
local veryLow = { Frames = spanFrames(720, 1.0, 0.1, 0.02, 16.667, 60) }
s = Measure.SpanCpuSummary({
	Duration = 10,
	Send = cpu(20, 600),
	Handler = cpu(1, 600),
	Window = veryLow,
	Baseline = idleB,
	Quiet = idleQ,
	Covers = spanAll,
})
near(s.SpanMsPerSec, -72, "a large negative is kept")
is(s.Noisy, "Span", "named in Noisy")
near(s.MsPerSec, 2.1, "the total stays at the timed calls (send + handler), not below")

-- Remove the tick and covered listeners from the span to count each once.
-- The tick takes 1 µs in Baseline, 2 µs in Quiet and 50 µs under load.
local tickB = { Frames = spanFrames(180, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.18, 180) }
local tickQ = { Frames = spanFrames(60, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.12, 60) }
local tickW = { Frames = spanFrames(720, 2.1, 0.1, 0.02, 16.667, 60), Tick = cpu(36, 720) }
local tickParts = Measure.NewHandlerIn()
tickParts.Tick = cpu(0.5, 50)
tickParts.OtherDeferred = cpu(0.3, 30)
s = Measure.SpanCpuSummary({
	Duration = 10,
	Send = cpu(20, 600),
	Handler = cpu(1, 600),
	HandlerIn = tickParts,
	Window = tickW,
	Baseline = tickB,
	Quiet = tickQ,
	Covers = spanAll,
})
local tickIdle = (1 + 2) / 2 / 1000 -- mean idle cost per call in ms
near(s.TickMsPerSec, (36 - tickIdle * 720) / 10, "the tick over its idle level")
near(s.ListenerInSpanMsPerSec, 0.08, "the listeners inside covered parts")
near(s.SpanMsPerSec, (0.1 * 720 - (36 - tickIdle * 720) - 0.8) / 10, "the span term without them")
near(s.MsPerSec, 2 + s.SpanMsPerSec + 0.1, "send + span + handler")

s = Measure.SpanCpuSummary({
	Duration = 10,
	Window = known,
	Baseline = idleB,
	Quiet = idleQ,
	Covers = { Pre = true, Tick = true, Other = true, Deferred = true, DeferredTwice = false },
})
is(s.Complete, false, "threads deferred twice outside: partial")
assert(string.find(s.Partial, "misses threads deferred twice", 1, true), "Partial names it")
is(s.Outside, "task.wait resumptions (not known); remote-event handlers (not known)", "unknown outside positions")
s = Measure.SpanCpuSummary({ Duration = 10, Send = cpu(20, 600), Window = known, Baseline = idleB, Covers = {} })
is(s.SpanMsPerSec, nil, "unknown tick coverage: no span term in the total")
near(s.SpanUnusedMsPerSec, 60, "the value, for reference")
near(s.MsPerSec, 2, "timed parts only")
assert(string.find(s.Partial, "is not known to hold", 1, true), "Partial says it is not known")
s = Measure.SpanCpuSummary({ Duration = 10, Send = cpu(20, 600), Window = window, Baseline = base, Covers = spanAll })
is(s.SpanMsPerSec, nil, "no span samples: no span term")
assert(string.find(s.Partial, "no frame-span samples", 1, true), "partial, with why")

-- Subtract the average of both idle windows' mean flush calls.
-- The two means are 0.1 and 0.08 ms per call.
local flushB = { Frames = spanFrames(180, 2, 0.1, 0.02, 16.667, 60), Flush = cpu(18, 180) }
local flushQ = { Frames = spanFrames(60, 2, 0.1, 0.02, 16.667, 60), Flush = cpu(4.8, 60) }
s = Measure.SpanCpuSummary({
	Duration = 10,
	Flush = cpu(72 + 7.2, 720),
	Window = known,
	Baseline = flushB,
	Quiet = flushQ,
	Covers = spanAll,
})
near(s.FlushIdleMsPerSec, 0.09 * 720 / 10, "the idle flush: 0.09 ms per call over 720 calls")
near(s.FlushMsPerSec, (79.2 - 64.8) / 10, "the flush's work over idle")

-- Both idle windows contribute to frame cost. Either can reveal a cap.
local cliB = { Frames = spanFrames(600, 1, 0.1, 0.02, 5, 200) }
local cliQ = { Frames = spanFrames(200, 1, 0.1, 0.02, 5.2, 192.3) }
local cliW = { Frames = spanFrames(2400, 1, 0.1, 0.02, 5.6, 178.6) }
s = Measure.SpanCpuSummary({
	Duration = 10,
	Window = cliW,
	Baseline = cliB,
	Quiet = cliQ,
	Covers = spanAll,
	Client = true,
})
near(s.IdleFrameMs, 5.1, "the idle frame time: the mean of both windows")
near(s.FrameCostMs, 0.5, "the frame cost over it")
near(s.FrameCostPct, 0.5 / (1000 / 60) * 100, "as a share of a 60 FPS frame")
near(
	s.FrameCostNoiseMs,
	3 * math.sqrt(0.02 ^ 2 * 30 / 2400 + math.max((0.02 ^ 2 * 30 / 600 + 0.02 ^ 2 * 30 / 200) / 4, 0.2 ^ 2 / 4)),
	"the frame cost's floor"
)
assert(s.FrameCostNoiseMs > 0, "with a floor")
local hitchB = { Frames = spanFrames(480, 1, 0.1, 0.02, 4.29, 249.7) }
hitchB.Frames.Fps.Mean = 233.0
local capQ = { Frames = spanFrames(240, 1, 0.1, 0.02, 4.166, 249.8) }
capQ.Frames.Fps.Mean = 240.0
s = Measure.SpanCpuSummary({
	Duration = 10,
	Window = cliW,
	Baseline = hitchB,
	Quiet = capQ,
	Covers = spanAll,
	Client = true,
})
is(s.Capped, 240, "the Quiet window shows the cap the baseline window's hitch hid")
is(s.FrameCostMs, nil, "no frame cost when capped")
local throttledQ = { Frames = spanFrames(200, 1, 0.1, 0.02, 5.2, 192.3) }
throttledQ.Frames.Throttled = true
s = Measure.SpanCpuSummary({
	Duration = 10,
	Window = cliW,
	Baseline = cliB,
	Quiet = throttledQ,
	Covers = spanAll,
	Client = true,
})
is(s.Throttled, true, "a throttled Quiet window: throttled")
is(s.FrameCostMs, nil, "no frame cost")

-- The idle record must retain mean span and frame rate.
local rec = Measure.WindowRecord(idleB)
near(rec.SpanMs, 2, "WindowRecord.SpanMs")
near(rec.FpsMean, 60, "WindowRecord.FpsMean")

-- Add 2 ms on alternate frames with 0.01 ms of drift per frame and some jitter.
local spans, burns = {}, {}
for fr = 1, 40 do
	spans[fr] = 3 + 0.01 * fr + (if fr % 3 == 0 then 0.05 else 0) + (if fr % 2 == 1 then 2 else 0)
	burns[fr] = if fr % 2 == 1 then 1 else nil
end
local reading, npairs, idleMedian = Measure.SpanReading(spans, burns, 0, 40)
assert(reading and math.abs(reading - 2) < 0.07, `the burn read back: {reading}`)
is(npairs, 19, "every burn frame after an idle frame is a pair (frame 1 has no previous frame)")
assert(idleMedian and idleMedian > 3 and idleMedian < 3.5, "the idle frames' median span")
local outsideSpans, outsideBurns = {}, {}
for fr = 1, 40 do
	outsideSpans[fr] = 3 + (if fr % 4 == 0 then 0.02 else 0)
	outsideBurns[fr] = if fr % 2 == 1 then 1 else nil
end
reading = Measure.SpanReading(outsideSpans, outsideBurns, 0, 40)
assert(reading and math.abs(reading) < 0.05, "outside the span: about 0")
-- Two pings in one frame must still give a reading per burn.
local bunched, bunchedBurns = {}, {}
for fr = 1, 40 do
	local b = if fr % 4 == 1 then 2 elseif fr % 4 == 3 then 1 else 0
	bunched[fr] = 3 + 2 * b
	bunchedBurns[fr] = if b > 0 then b else nil
end
reading = Measure.SpanReading(bunched, bunchedBurns, 0, 40)
near(reading, 2, "per burn, whatever the count in the frame")
reading, npairs = Measure.SpanReading(spans, burns, 0, 10)
is(reading, nil, "fewer than 6 pairs: no reading")
is(npairs, 4, "with the pair count")
is(Measure.SpanCovered({ 2.01, 1.9, 2.2 }), true, "every repeat at 0.75-1.25x the burn: covered")
is(Measure.SpanCovered({ 2.01, 0.1, 2.0 }), false, "one repeat outside: not covered")
is(Measure.SpanCovered({ 2.6, 2.0, 2.0 }), false, "above 1.25x: not covered")
is(Measure.SpanCovered({ 2.0, false, 2.0 }), nil, "a repeat without a reading: not known")
is(Measure.SpanCovered({ 0.0, false, 0.01 }), false, "outside in the repeats that read")
is(Measure.SpanCovered({ 2.0, 2.0 }), nil, "fewer repeats than asked: not known")
local probe = {
	Positions = {
		PreSimulation = { Covered = true },
		PostSimulation = { Covered = true },
		Heartbeat = { Covered = false },
		Deferred = { Covered = true },
		DeferredTwice = { Covered = true },
		Wait = { Covered = false },
		Remote = {},
	},
}
local sc = Measure.SpanCovers(probe, "PostSimulation")
is(sc.Tick, true, "the tick's signal (PostSimulation)")
is(sc.Other, false, "the other signal (Heartbeat)")
is(sc.Pre, true, "PreSimulation")
is(sc.DeferredTwice, true, "deferred twice")
is(sc.Wait, false, "task.wait")
is(sc.Remote, nil, "remote: not known")
is(next(Measure.SpanCovers(nil, "Heartbeat")), nil, "no calibration, nothing known")

local function spanRealm(newestFirst: boolean?, internals: boolean?)
	local run = {}
	for _, name in { "PreSimulation", "Stepped", "PostSimulation", "Heartbeat", "RenderStepped" } do
		run[name] = newSignal(newestFirst)
	end
	function run.IsClient()
		return false
	end
	local queue = {}
	local fakeTask = {}
	function fakeTask.defer(fn, ...)
		table.insert(queue, { fn, table.pack(...) })
	end
	local function drain()
		while #queue > 0 do
			local item = table.remove(queue, 1)
			local fn, args = item[1], item[2]
			if type(fn) == "thread" then
				coroutine.resume(fn, table.unpack(args, 1, args.n))
			else
				fn(table.unpack(args, 1, args.n))
			end
		end
	end
	local clock = { now = 100, step = 0 }
	local fakeOs = table.clone(os)
	function fakeOs.clock()
		clock.now += clock.step
		return clock.now
	end
	-- selene: allow(global_usage) -- standalone benchmark-module loader, as above
	local realmEnv = setmetatable({
		game = {
			GetService = function(_self, name)
				return if name == "RunService" then run elseif name == "Stats" then {} else service()
			end,
		},
		task = fakeTask,
		os = fakeOs,
	}, { __index = _G })
	local source = fs.readFile(MEASURE_PATH)
	if internals then
		local n
		source, n = string.gsub(
			source,
			"\nreturn Measure%s*$",
			"\nMeasure.__TestInternals = { Span = Span, Recv = Recv }\nreturn Measure\n"
		)
		assert(n == 1, "Measure.luau ends with `return Measure`")
	end
	return luau.load(source, { environment = realmEnv })(), run, drain, clock, fakeTask
end
local SpanMeasure, spanRun, drain, clock, fakeTask = spanRealm()
SpanMeasure.StartSpan()
-- Oldest connections fire first here, so the span callbacks stay first.
SpanMeasure.SpanOrder(false)
local flushMs = 0
spanRun.Stepped:Connect(function()
	clock.now += 0.0004
end)
spanRun.Heartbeat:Connect(function()
	local ms = flushMs
	if ms > 0 then
		fakeTask.defer(function()
			fakeTask.defer(function()
				clock.now += ms / 1000
			end)
		end)
	end
end)
local function frame(work: number, flush: number, openFirst: string)
	flushMs = flush
	spanRun[openFirst]:Fire()
	spanRun[if openFirst == "PreSimulation" then "Stepped" else "PreSimulation"]:Fire()
	clock.now += work / 1000
	spanRun.PostSimulation:Fire(1 / 60)
	spanRun.Heartbeat:Fire(1 / 60)
	drain()
	clock.now += 0.010
end
local spanSampler = SpanMeasure.StartFrames()
frame(2, 0, "PreSimulation")
frame(2, 1, "Stepped")
frame(3, 0, "PreSimulation")
-- Opening the next frame finishes this one.
spanRun.PreSimulation:Fire()
local sf = spanSampler:Stop()
is(sf.Sums.SpanN, 3, "three frames finished")
near(sf.Sums.SpanMs, (2 + 0.4) + (2 + 0.4 + 1) + (3 + 0.4), "open to the last close: the twice-deferred flush inside")
is(SpanMeasure.SpanFrame(), 4, "frames opened so far")
local later = SpanMeasure.StartFrames()
-- The second signal must leave the open frame alone.
spanRun.Stepped:Fire()
clock.now += 0.002
spanRun.PostSimulation:Fire(1 / 60)
spanRun.Heartbeat:Fire(1 / 60)
drain()
spanRun.PreSimulation:Fire()
local lf = later:Stop()
is(lf.Sums.SpanN, 0, "a sampler started inside a frame leaves that frame out")
spanRun.PostSimulation:Fire(1 / 60)
spanRun.Heartbeat:Fire(1 / 60)
drain()
spanRun.PreSimulation:Fire()
is(lf.Sums.SpanN, 0, "a stopped sampler takes no more frames")
spanRun.PostSimulation:Fire(1 / 60)
spanRun.Heartbeat:Fire(1 / 60)
drain()
local blocky = SpanMeasure.StartFrames()
for i = 1, 65 do
	frame(if i <= 30 then 1 else 2, 0, "PreSimulation")
end
spanRun.PreSimulation:Fire()
local bf2 = blocky:Stop()
is(bf2.Sums.SpanBlocks, 2, "two complete blocks of 30")
near(bf2.Sums.SpanBlockMs, 1.4 + 2.4, "their means (the 0.4 ms Stepped tick in every frame)")

local seed = 12345
local function rnd(): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed / 2147483648
end
local function gauss(sd: number): number
	local u1, u2 = math.max(rnd(), 1e-12), rnd()
	return sd * math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2)
end
local harnessTick, harnessFlush = 0, 0
spanRun.Heartbeat:Connect(function()
	local ms = harnessTick + harnessFlush
	if ms > 0 then
		clock.now += ms / 1000
		SpanMeasure.SpanTick(ms / 1000, if harnessFlush > 0 then harnessFlush / 1000 else nil)
	end
end)
-- Run the sampler for nMeasure frames with extra work in ms, mark the boundary and add
-- nDrain idle frames. tickAt and flushAt give milliseconds in frame i.
local function spanWindow(
	nMeasure: number,
	nDrain: number,
	extra: number,
	tickAt: (number) -> number,
	flushAt: (number) -> number
)
	local windowSampler = SpanMeasure.StartFrames()
	local tickCpu, flushCpu = SpanMeasure.NewCpu(), SpanMeasure.NewCpu()
	for i = 1, nMeasure + nDrain do
		if i == nMeasure + 1 then
			windowSampler:MarkMeasureEnd()
		end
		harnessTick, harnessFlush = tickAt(i), flushAt(i)
		SpanMeasure.AddCpu(tickCpu, (harnessTick + harnessFlush) / 1000)
		SpanMeasure.AddCpu(flushCpu, harnessFlush / 1000)
		frame(2 + gauss(0.02) + (if i <= nMeasure then extra else 0), 0, "PreSimulation")
	end
	harnessTick, harnessFlush = 0, 0
	-- Opening the next frame finishes this one.
	spanRun.PreSimulation:Fire()
	local w = { Frames = windowSampler:Stop(), Tick = tickCpu, Flush = flushCpu }
	spanRun.PostSimulation:Fire(1 / 60)
	spanRun.Heartbeat:Fire(1 / 60)
	drain()
	return w, flushCpu
end
local function constant(ms: number): (number) -> number
	return function()
		return ms
	end
end
local function knownAnswer(extra: number, tickAt: (number) -> number)
	local b = spanWindow(180, 0, 0, constant(0.01), constant(0))
	local w = spanWindow(600, 120, extra, tickAt, constant(0))
	local q = spanWindow(60, 0, 0, constant(0.01), constant(0))
	return SpanMeasure.SpanCpuSummary({ Duration = 10, Window = w, Baseline = b, Quiet = q, Covers = spanAll }), w
end
local idleRun, idleW = knownAnswer(0, constant(0.01))
local idleSums = idleW.Frames.Sums
is(idleSums.ResN, 600, "the Measure part's frames (MarkMeasureEnd)")
is(idleSums.DrainResN, 120, "the Drain part's frames")
is(idleSums.ResBlocks, 20, "the Measure part's 30-frame blocks")
is(idleSums.DrainResBlocks, 4, "the Drain part's (a block never spans the two parts)")
near(idleSums.ResMs + idleSums.DrainResMs, idleSums.SpanMs - 720 * 0.01, "the residual: the span minus the tick")
is(idleRun.SpanNoiseFrom, "blocks", "the floor from block means")
local busyRun = knownAnswer(1.0, constant(0.01))
assert(
	math.abs(busyRun.SpanMsPerSec - 60) < busyRun.SpanNoiseMsPerSec,
	`1 ms per Measure frame reads 60 ms/s within its floor: {busyRun.SpanMsPerSec} +- {busyRun.SpanNoiseMsPerSec}`
)
assert(
	busyRun.SpanNoiseMsPerSec < 2 * idleRun.SpanNoiseMsPerSec + 0.2,
	`the floor does not grow with the library's cost: {busyRun.SpanNoiseMsPerSec} vs {idleRun.SpanNoiseMsPerSec}`
)
tests += 2
local burstRun = knownAnswer(0, function(i: number): number
	return if i <= 600 and (i - 1) // 30 % 2 == 0 then 2 else 0.01
end)
assert(
	math.abs(burstRun.SpanMsPerSec) <= burstRun.SpanNoiseMsPerSec,
	`the sends come out of the span term: {burstRun.SpanMsPerSec}`
)
assert(
	burstRun.SpanNoiseMsPerSec < 2 * idleRun.SpanNoiseMsPerSec + 0.2,
	`nor into its floor: {burstRun.SpanNoiseMsPerSec} vs {idleRun.SpanNoiseMsPerSec}`
)
tests += 2
local values = {}
for r = 1, 40 do
	values[r] = knownAnswer(1.0, constant(0.01)).SpanMsPerSec
end
local mu, var = 0, 0
for _, v in values do
	mu += v / #values
end
for _, v in values do
	var += (v - mu) ^ 2 / (#values - 1)
end
local trueFloor = 3 * math.sqrt(var)
assert(
	busyRun.SpanNoiseMsPerSec > 0.4 * trueFloor and busyRun.SpanNoiseMsPerSec < 4 * trueFloor,
	`stated floor {busyRun.SpanNoiseMsPerSec} vs the repeats' 3 sd {trueFloor}`
)
tests += 1

s = Measure.SpanCpuSummary({ Duration = 10, Window = drifted, Baseline = driftB, Quiet = driftQ, Covers = spanAll })
near(s.SpanIdleSpreadMs, 0.4, "the idle windows' gap")
assert(s.SpanNoiseMsPerSec >= 3 * 720 * 0.2 / 10, `the gap's half counts in the floor: {s.SpanNoiseMsPerSec}`)
tests += 1
s = Measure.SpanCpuSummary({ Duration = 10, Window = noisyW, Baseline = noisyB, Quiet = noisyQ, Covers = spanAll })
near(s.SpanIdleSpreadMs, 0, "idle windows at the same level: no gap")
local narrowB = { Frames = spanFrames(180, 2, 0.1, 0.1, 16.667, 60) }
local wideQ = { Frames = spanFrames(60, 2, 0.1, 0.5, 16.667, 60) }
s = Measure.SpanCpuSummary({ Duration = 10, Window = noisyW, Baseline = narrowB, Quiet = wideQ, Covers = spanAll })
near(
	s.SpanNoiseMsPerSec,
	blockFloor(720, 24, 0.3, { { 180, 6, 0.1 }, { 60, 2, 0.5 } }, 10),
	"the pooled block variances"
)
is(noisyW.Frames.Sums.ResN, nil, "a fixture without the per-part sums")
local function withParts(w: any, partList: { { number } })
	local sums = w.Frames.Sums
	for k, part in partList do
		local prefix = if k == 1 then "" else "Drain"
		local n, mean, blockSd = part[1], part[2], part[3]
		local blocks = n // 30
		sums[prefix .. "ResN"] = n
		sums[prefix .. "ResMs"] = n * mean
		sums[prefix .. "ResBlocks"] = blocks
		sums[prefix .. "ResBlockMs"] = blocks * mean
		sums[prefix .. "ResBlockMsSq"] = blocks * mean * mean + blockSd * blockSd * (blocks - 1)
	end
	return w
end
local partsW = withParts(
	{ Frames = spanFrames(720, 2, 0.1, 0.3, 16.667, 60) },
	{ { 600, 2.1, 0.3 }, { 120, 1.5, 0.02 } }
)
local partsB = withParts({ Frames = spanFrames(180, 2, 0.1, 0.02, 16.667, 60) }, { { 180, 2, 0.02 } })
local partsQ = withParts({ Frames = spanFrames(60, 2, 0.1, 0.02, 16.667, 60) }, { { 60, 2, 0.02 } })
s = Measure.SpanCpuSummary({ Duration = 10, Window = partsW, Baseline = partsB, Quiet = partsQ, Covers = spanAll })
local partsIdle = (0.02 ^ 2 * 30 / 180 + 0.02 ^ 2 * 30 / 60) / 4
near(
	s.SpanNoiseMsPerSec,
	3 * math.sqrt(600 * 30 * 0.09 + 120 * 30 * 0.0004 + 720 * 720 * partsIdle) / 10,
	"the window's sum from each part's own block variance"
)
-- Remove listener time from the residual in the same frame part as the summary.
local lStep, lBegin = SpanMeasure.NewStep()
local lTotal, lParts = SpanMeasure.NewCpu(), SpanMeasure.NewHandlerIn()
local listening = false
spanRun.Heartbeat:Connect(function()
	if listening then
		lBegin("Tick")
		clock.now += 0.0005
		SpanMeasure.AddListener(lTotal, lParts, lStep, 0.0004, 0.0005)
	end
end)
local lSampler = SpanMeasure.StartFrames()
listening = true
for _ = 1, 4 do
	frame(2, 0, "PreSimulation")
end
listening = false
spanRun.PreSimulation:Fire()
local lf2 = lSampler:Stop()
spanRun.PostSimulation:Fire(1 / 60)
spanRun.Heartbeat:Fire(1 / 60)
drain()
near(lParts.Tick.Total, 0.002, "the listener's whole time in its part")
near(lf2.Sums.SpanMs - lf2.Sums.ResMs, 4 * 0.5, "and out of the span's residual")

local function slowFlush(i: number): number
	return if (i - 1) // 30 % 2 == 0 then 0.10 else 0.14
end
local fb = spanWindow(180, 0, 0, constant(0.01), slowFlush)
local fw, fwCpu = spanWindow(600, 120, 0, constant(0.01), slowFlush)
local fq = spanWindow(60, 0, 0, constant(0.01), slowFlush)
s = SpanMeasure.SpanCpuSummary({
	Duration = 10,
	Flush = fwCpu,
	Window = fw,
	Baseline = fb,
	Quiet = fq,
	Covers = spanAll,
})
is(s.FlushNoiseFrom, "blocks", "the flush's floor from block means")
near(fw.Frames.Sums.FlushMs + fw.Frames.Sums.DrainFlushMs, fwCpu.Total * 1000, "the per-frame flush sums to the calls")
local perCall = SpanMeasure.SpanCpuSummary({
	Duration = 10,
	Flush = fwCpu,
	Window = { Frames = frames(720, nil, 16.667, 60) },
	Baseline = { Frames = frames(180, nil, 16.667, 60), Flush = fb.Flush },
	Quiet = { Frames = frames(60, nil, 16.667, 60), Flush = fq.Flush },
	Covers = spanAll,
})
is(perCall.FlushNoiseFrom, "calls", "without the per-frame sums: per call")
assert(
	s.FlushNoiseMsPerSec > 3 * perCall.FlushNoiseMsPerSec,
	`correlated flush blocks: {s.FlushNoiseMsPerSec} vs per call {perCall.FlushNoiseMsPerSec}`
)
tests += 1
-- Model a library whose two idle windows differ: 138.9 and 152.6 us per flush.
local idleFirst = { Frames = frames(180, nil, 16.667, 60), Flush = cpu(180 * 0.1389, 180) }
idleFirst.Flush.Sq = 180 * (0.0001389 ^ 2)
local idleLast = { Frames = frames(60, nil, 16.667, 60), Flush = cpu(60 * 0.1526, 60) }
idleLast.Flush.Sq = 60 * (0.0001526 ^ 2)
s = Measure.SpanCpuSummary({
	Duration = 10,
	Flush = cpu(720 * 0.140, 720),
	Window = { Frames = frames(720, nil, 16.667, 60) },
	Baseline = idleFirst,
	Quiet = idleLast,
	Covers = spanAll,
})
near(s.FlushIdleSpreadMs, 0.1526 - 0.1389, "the idle flush windows' gap, ms per call")
assert(s.FlushNoiseMsPerSec >= 3 * 720 * (0.1526 - 0.1389) / 2 / 10, `in the flush's floor: {s.FlushNoiseMsPerSec}`)
tests += 1
is(s.Noisy, nil, "so a flush between the two idle levels is not Noisy")

-- Model newest-first callbacks, with PostSimulation ahead of Heartbeat and deferred
-- work completing between signals.

local LiveMeasure, liveRun, liveDrain, liveClock, liveTask = spanRealm(true)
LiveMeasure.StartSpan()
liveRun.PreSimulation:Connect(function()
	liveClock.now += 0.0004
end)
liveRun.Heartbeat:Connect(function()
	liveClock.now += 0.0003
end)
liveRun.PostSimulation:Connect(function()
	liveTask.defer(function()
		liveTask.defer(function()
			liveClock.now += 0.0002
		end)
	end)
end)
local function liveFrame(work: number, postFirst: boolean)
	liveRun.PreSimulation:Fire()
	liveDrain()
	liveRun.Stepped:Fire()
	liveDrain()
	liveClock.now += work / 1000
	local first = if postFirst then "PostSimulation" else "Heartbeat"
	local second = if postFirst then "Heartbeat" else "PostSimulation"
	liveRun[first]:Fire(1 / 60)
	liveDrain()
	liveRun[second]:Fire(1 / 60)
	liveDrain()
	liveClock.now += 0.010
end
local function liveSpan(postFirst: boolean): number
	local liveSampler = LiveMeasure.StartFrames()
	liveFrame(2, postFirst)
	liveFrame(2, postFirst)
	liveRun.PreSimulation:Fire()
	local out = liveSampler:Stop()
	liveRun.PostSimulation:Fire(1 / 60)
	liveDrain()
	liveRun.Heartbeat:Fire(1 / 60)
	liveDrain()
	return out.Sums.SpanMs / out.Sums.SpanN
end
-- With PostSimulation first, Heartbeat closes the span.
LiveMeasure.SpanOrder(true, true)
near(
	liveSpan(true),
	2 + 0.3 + 0.2,
	"before SpanRebind: the library's PreSimulation callback fires before the span opens"
)
-- Rebind at each window start after the library connects.
LiveMeasure.SpanRebind()
near(liveSpan(true), 2 + 0.4 + 0.3 + 0.2, "after it: the span's callbacks first, the library's work all inside")
-- When Heartbeat fires first only PostSimulation closes. With unknown order both chains
-- run and the later close wins.
LiveMeasure.SpanOrder(true, false)
near(liveSpan(false), 2 + 0.4 + 0.3 + 0.2, "Heartbeat before PostSimulation: the close after PostSimulation's threads")
LiveMeasure.SpanOrder(true, nil)
near(liveSpan(true), 2 + 0.4 + 0.3 + 0.2, "order not known: both chains, the later close ends the frame")
near(liveSpan(false), 2 + 0.4 + 0.3 + 0.2, "order not known: both chains (Heartbeat first)")
-- Oldest-first dispatch must leave callbacks in place on rebind.
LiveMeasure.SpanOrder(false, true)
LiveMeasure.SpanRebind()
LiveMeasure.SpanOrder(true, true)
near(liveSpan(true), 2 + 0.4 + 0.3 + 0.2, "a SpanRebind under oldest-first did not move them")

-- A frame without a simulation step needs its own opening. Otherwise Heartbeat extends
-- the previous span by a full frame.

-- Load a library after the harness. Add 0.4 ms in PreSimulation, 0.1 ms in
-- PostSimulation, 0.3 ms in Heartbeat and 0.2 ms after two deferrals.
local function noStepRealm(newestFirst: boolean, postFirst: boolean?)
	local M, run, drainQ, clk, tk = spanRealm(newestFirst)
	M.StartSpan()
	run.PreSimulation:Connect(function()
		clk.now += 0.0004
	end)
	run.PostSimulation:Connect(function()
		clk.now += 0.0001
	end)
	run.Heartbeat:Connect(function()
		clk.now += 0.0003
		tk.defer(function()
			tk.defer(function()
				clk.now += 0.0002
			end)
		end)
	end)
	M.SpanOrder(newestFirst, postFirst)
	-- Rebinding restores first place only when newer callbacks run first.
	M.SpanRebind()
	return { M = M, run = run, drain = drainQ, clock = clk }
end
local function engineFrame(r: any, hasStep: boolean, live: boolean, work: number)
	if hasStep then
		r.run.PreSimulation:Fire()
		if live then
			r.drain()
		end
		r.run.Stepped:Fire()
		if live then
			r.drain()
		end
		r.clock.now += work / 1000
	end
	if live then
		if hasStep then
			r.run.PostSimulation:Fire(1 / 60)
			r.drain()
		end
		r.run.Heartbeat:Fire(1 / 60)
		r.drain()
	else
		r.run.Heartbeat:Fire(1 / 60)
		if hasStep then
			r.run.PostSimulation:Fire(1 / 60)
		end
		r.drain()
	end
	r.clock.now += 0.010
end
-- Alternate steps and skips in the pattern S N S N N S with 2 ms of physics per step.
local PATTERN = { true, false, true, false, false, true }
local STEP_MS, NO_STEP_MS = 2 + 0.4 + 0.1 + 0.3 + 0.2, 0.3 + 0.2
for _, case in
	{
		{ live = true, postFirst = true, what = "live order, PostSimulation first (the live pilot's)" },
		{ live = true, postFirst = nil, what = "live order, order not known" },
		{ live = false, postFirst = false, what = "simulator order, Heartbeat first" },
		{ live = false, postFirst = nil, what = "simulator order, order not known" },
	}
do
	local r = noStepRealm(case.live, case.postFirst)
	-- Run one frame so sampling starts between frames.
	engineFrame(r, true, case.live, 2)
	local before = r.M.SpanFrame()
	local nsSampler = r.M.StartFrames()
	for _, hasStep in PATTERN do
		engineFrame(r, hasStep, case.live, 2)
	end
	-- Opening the next frame finishes this one.
	r.run.PreSimulation:Fire()
	local out = nsSampler:Stop()
	local sums = out.Sums
	is(sums.SpanN, 6, `{case.what}: one record per frame`)
	is(sums.SpanNoStepN, 3, `{case.what}: three frames without a step`)
	near(sums.SpanMs, 3 * STEP_MS + 3 * NO_STEP_MS, `{case.what}: each record holds its own frame's work only`)
	near(sums.SpanMsSq, 3 * STEP_MS ^ 2 + 3 * NO_STEP_MS ^ 2, `{case.what}: every record one frame`)
	near(sums.SpanNoStepMs, 3 * NO_STEP_MS, `{case.what}: the no-step frames' sum`)
	is(r.M.SpanFrame() - before, 7, `{case.what}: every frame opened (6 and the one just opened)`)
	if case.live then
		r.drain()
		r.run.Stepped:Fire()
		r.drain()
		r.run.PostSimulation:Fire(1 / 60)
		r.drain()
		r.run.Heartbeat:Fire(1 / 60)
	else
		r.run.Stepped:Fire()
		r.run.Heartbeat:Fire(1 / 60)
		r.run.PostSimulation:Fire(1 / 60)
	end
	r.drain()
	-- Follow a long stretch without physics with a single simulation step.
	local run2 = r.M.StartFrames()
	for _ = 1, 4 do
		engineFrame(r, false, case.live, 2)
	end
	engineFrame(r, true, case.live, 2)
	r.run.PreSimulation:Fire()
	local out2 = run2:Stop()
	is(out2.Sums.SpanN, 5, `{case.what}: four frames without a step in a row, each its own record`)
	near(out2.Sums.SpanMs, 4 * NO_STEP_MS + STEP_MS, `{case.what}: no record holds a gap between frames`)
end
do
	local nsSpans, nsBurns = {}, {}
	local noStep = { [7] = true, [12] = true, [20] = true, [21] = true, [33] = true, [46] = true, [58] = true }
	for fr = 1, 64 do
		local burn = fr % 2 == 1 and not noStep[fr]
		nsSpans[fr] = (if noStep[fr] then 0.6 else 1.0) + (if burn then 2 else 0)
		nsBurns[fr] = if burn then 1 else nil
	end
	local nsReading, pairCount = Measure.SpanReading(nsSpans, nsBurns, 0, 64)
	near(nsReading :: number, 2, "frames without a step: the PreSimulation burn still reads 2 ms")
	is(pairCount, 28, "every burn frame after a recorded frame (29 burns, the first has none before it)")
	is(Measure.SpanCovered({ nsReading :: number, nsReading :: number, nsReading :: number }), true, "and is covered")
end

-- Complete coverage requires every position, including work deferred twice.
local allCovered = {}
for _, position in Measure.SPAN_POSITIONS do
	allCovered[position] = { Covered = true }
end
is(#Measure.SpanMissing(allCovered), 0, "every frame position covered: nothing missing")
allCovered.Wait = { Covered = false }
allCovered.Remote = { Why = "no other realm pings this one" }
is(#Measure.SpanMissing(allCovered), 0, "task.wait and remote handlers are not frame positions (Outside)")
for _, position in { "PreSimulation", "PostSimulation", "Heartbeat", "Deferred", "DeferredTwice" } do
	local one = table.clone(allCovered)
	one[position] = { Covered = false }
	is(table.concat(Measure.SpanMissing(one), ","), position, `{position} uncovered: missing`)
end

local function netRealm()
	local hb = newSignal()
	local waiting = {}
	function hb.Wait(_self)
		table.insert(waiting, coroutine.running())
		return coroutine.yield()
	end
	local run = { Heartbeat = hb }
	function run.IsClient()
		return true
	end
	local stats = { DataSendKbps = 0, DataReceiveKbps = 0 }
	-- selene: allow(global_usage) -- standalone benchmark-module loader, as above
	local realmEnv = setmetatable({
		game = {
			GetService = function(_self, name)
				return if name == "RunService" then run elseif name == "Stats" then stats else service()
			end,
		},
		task = task,
	}, { __index = _G })
	local M = luau.load(fs.readFile(MEASURE_PATH), { environment = realmEnv })()
	-- Publish the frame's rates before Heartbeat. Run connections before waiting
	-- threads.
	local function netTick(dt: number, send: number, recv: number)
		stats.DataSendKbps, stats.DataReceiveKbps = send, recv
		hb:Fire(dt)
		local resume = waiting
		waiting = {}
		for _, co in resume do
			assert(coroutine.resume(co, dt))
		end
	end
	return M, netTick
end
local NetMeasure, netFrame = netRealm()
do
	local got
	local co = coroutine.create(function()
		got = NetMeasure.Baseline(0.49)
	end)
	coroutine.resume(co)
	for i = 1, 31 do
		netFrame(1 / 60, (i - 1) % 3 + 1, 0.5)
	end
	near(got.Send, 2, "idle window: the mean send rate")
	near(got.Recv, 0.5, "idle window: the mean receive rate")
	near(got.SendSd, math.sqrt(20 / 29), "idle window: the reads' sample standard deviation")
	near(got.Seconds, 0.5, "idle window: its seconds (30 frames)")
	-- Held frames consume window time without sampling the tail of an upload.
	local reads = NetMeasure.NetReads()
	reads.Hold = true
	local held
	co = coroutine.create(function()
		held = NetMeasure.Baseline(0.49, reads)
	end)
	coroutine.resume(co)
	for _ = 1, 12 do
		netFrame(1 / 60, 50, 50) -- unsampled upload tail
	end
	reads.Hold = false
	for _ = 1, 30 do
		netFrame(1 / 60, 1, 0)
	end
	is(held ~= nil, true, "held reads: the window still ends after its seconds")
	near(held.Send, 1, "held reads: only the reads after the wait")
	is(#reads.Send, 18, "held reads: 18 of the window's 30 frames recorded")
	near(held.Seconds, 18 / 60, "held reads: Seconds is the recorded reads' time")
	-- QuietCollect ends the loop without another read. Summarise only existing
	-- readings.
	local early = NetMeasure.NetReads()
	co = coroutine.create(function()
		NetMeasure.Baseline(1, early)
	end)
	coroutine.resume(co)
	for _ = 1, 6 do
		netFrame(1 / 60, 4, 0)
	end
	early.Open = false
	local cut = NetMeasure.BaselineOf(early)
	netFrame(1 / 60, 99, 0)
	near(cut.Send, 4, "a window ended early: its reads so far")
	is(#early.Send, 6, "a window ended early: no read after its end")
	is(coroutine.status(co), "dead", "a window ended early: its loop is done")
	is(NetMeasure.BaselineOf(NetMeasure.NetReads()).Seconds, 0, "a window without a read: Seconds 0")
	local stopAt, waited = false, nil
	co = coroutine.create(function()
		waited = NetMeasure.Settle(5, function()
			return stopAt
		end)
	end)
	coroutine.resume(co)
	for i = 1, 20 do
		stopAt = i == 10
		-- Rates are still falling, so only the timeout can end the wait.
		netFrame(1 / 60, 100 - i * 5, 0)
	end
	near(waited, 10 / 60, "Settle ends at its stop, with the frames waited")
end
do
	local idleBase = { Send = 1, Recv = 0.5, SendSd = 0.2, RecvSd = 0.1, Seconds = 3 }
	local function measured(b)
		local meter = NetMeasure.StartNet(b)
		for _ = 1, 600 do
			netFrame(1 / 60, 11, 0.5)
		end
		meter:MarkMeasureEnd()
		for _ = 1, 120 do
			netFrame(1 / 60, 1, 0.5)
		end
		return meter, meter:Stop()
	end
	local meter, got1 = measured(idleBase)
	near(got1.SendKBps, 10, "against the window before the pair: 11 - 1")
	near(got1.SendKB, 100, "the area against it: 110 + 2 - 12 s x 1")
	is(got1.IdleSendKBps, nil, "no idle level from both windows before the Quiet window")
	meter:Idle(got1, { Send = 3, Recv = 0.5, SendSd = 0.2, RecvSd = 0.1, Seconds = 1 })
	near(got1.IdleSendKBps, 2, "the idle level: the mean of the two windows")
	near(got1.SendKBps, 9, "the mean rate against it: 11 - 2")
	near(got1.SendKB, 88, "the area against it: 112 - 12 s x 2")
	near(got1.RecvKBps, 0, "the receive rate against its own level")
	near(got1.IdleSendSd, 1, "the spread: half the windows' gap where that is larger")
	near(got1.IdleRecvSd, 0.1, "the spread: the pooled standard deviation where that is larger")
	near(got1.BaseSendKBps, 1, "the window before the pair keeps its own figure")
	near(got1.QuietSendKBps, 3, "and the Quiet window its own")
	near(got1.QuietSeconds, 1, "with its seconds")
	local m1, pooled = measured(idleBase)
	m1:Idle(pooled, { Send = 1.2, Recv = 0.5, SendSd = 0.3, RecvSd = 0.1, Seconds = 1 })
	near(pooled.IdleSendSd, math.floor(math.sqrt((0.2 ^ 2 + 0.3 ^ 2) / 2) * 1000 + 0.5) / 1000, "pooled spread")
	local m4, recvGap = measured(idleBase)
	m4:Idle(recvGap, { Send = 1, Recv = 1.5, SendSd = 0.2, RecvSd = 0.1, Seconds = 1 })
	near(recvGap.IdleRecvKBps, 1, "receive: the idle level is the two windows' mean")
	near(recvGap.RecvKBps, -0.5, "receive: the mean rate against it: 0.5 - 1")
	near(recvGap.RecvKB, -6, "receive: the area against it: 6 - 12 s x 1")
	near(recvGap.IdleRecvSd, 0.5, "receive: half the windows' gap where that is larger")
	near(recvGap.QuietRecvKBps, 1.5, "receive: the Quiet window keeps its own figure")
	near(recvGap.BaseRecvKBps, 0.5, "receive: the window before the pair keeps its own figure")
	near(recvGap.IdleSendKBps, 1, "receive: the send side on its own windows")
	local m5, recvPooled = measured(idleBase)
	m5:Idle(recvPooled, { Send = 1, Recv = 0.6, SendSd = 0.2, RecvSd = 0.5, Seconds = 1 })
	near(recvPooled.QuietRecvSd, 0.5, "receive: the Quiet window keeps its own spread")
	near(
		recvPooled.IdleRecvSd,
		math.floor(math.sqrt((0.1 ^ 2 + 0.5 ^ 2) / 2) * 1000 + 0.5) / 1000,
		"receive: the pooled spread where that is larger"
	)
	-- An empty Quiet window leaves the earlier baseline intact and adds no Quiet
	-- figures.
	local m2, none = measured(idleBase)
	m2:Idle(none, { Send = 0, Recv = 0, SendSd = 0, RecvSd = 0, Seconds = 0 })
	near(none.SendKBps, 10, "a Quiet window without reads: the window before the pair alone")
	is(none.QuietSendKBps, nil, "a Quiet window without reads: no Quiet figures")
	is(none.IdleSendKBps, nil, "a Quiet window without reads: no idle level from both")
	-- A zero-second baseline supplies no readings to average with Quiet.
	local m3, lone = measured({ Send = 0, Recv = 0, SendSd = 0, RecvSd = 0, Seconds = 0 })
	m3:Idle(lone, { Send = 3, Recv = 0, SendSd = 0, RecvSd = 0, Seconds = 1 })
	near(lone.QuietSendKBps, 3, "no baseline reads: the Quiet figures recorded")
	is(lone.IdleSendKBps, nil, "no baseline reads: no mean with a stand-in")
	near(lone.SendKBps, 11, "no baseline reads: the record as Stop made it")
	-- Record a short Quiet window without including it in the average.
	local m6, short = measured(idleBase)
	m6:Idle(short, { Send = 3, Recv = 0.5, SendSd = 0.2, RecvSd = 0.1, Seconds = 0.3 }, NetMeasure.QuietMin(1))
	near(short.QuietSeconds, 0.3, "a short Quiet window: its seconds recorded")
	is(short.IdleSendKBps, nil, "a short Quiet window: no mean with it")
	near(short.SendKBps, 10, "a short Quiet window: the window before the pair alone")
	near(NetMeasure.QuietMin(1), 0.5, "the shortest Quiet window averaged: half a second")
	near(NetMeasure.QuietMin(0.4), 0.2, "or half a shorter configured window")
end
do
	-- Only continuous streams exclude Drain from integrated traffic.
	local idleBase = { Send = 1, Recv = 0.5, SendSd = 0.2, RecvSd = 0.1, Seconds = 3 }
	local function streamed(measureOnly)
		local meter = NetMeasure.StartNet(idleBase, measureOnly)
		for _ = 1, 600 do
			netFrame(1 / 60, 11, 0.5)
		end
		meter:MarkMeasureEnd()
		for _ = 1, 120 do
			netFrame(1 / 60, 6, 0.5)
		end
		return meter, meter:Stop()
	end
	local _, both = streamed(nil)
	near(both.SendKB, 110, "Measure and Drain: 110 + 12 - 12 s x 1")
	is(both.MeasureOnly, nil, "Measure and Drain: not marked")
	local sm, only = streamed(true)
	near(only.SendKB, 100, "Measure only: 110 - 10 s x 1")
	near(only.RecvKB, 0, "Measure only: receive 5 - 10 s x 0.5")
	near(only.SendKBps, 10, "Measure only: the rate over its 10 s")
	is(only.MeasureOnly, true, "Measure only: marked")
	sm:Idle(only, { Send = 3, Recv = 0.5, SendSd = 0.2, RecvSd = 0.1, Seconds = 1 })
	near(only.SendKB, 90, "Measure only against the idle level: 110 - 10 s x 2")
end

do
	-- Model deferred OnServerEvent delivery with a live Connected flag.
	local function deferredRemote(tk: any)
		local conns = {}
		local sig = {}
		function sig.Connect(_self, fn)
			local conn = { fn = fn, Connected = true }
			function conn.Disconnect()
				conn.Connected = false
				local at = table.find(conns, conn)
				if at then
					table.remove(conns, at)
				end
			end
			table.insert(conns, conn)
			return conn
		end
		local remote = { OnServerEvent = sig }
		function remote.IsA(_self, class)
			return class == "RemoteEvent"
		end
		-- Queue callbacks newest first and skip connections removed before dispatch.
		function remote.Fire(...)
			local args = table.pack(...)
			for i = #conns, 1, -1 do
				local conn = conns[i]
				tk.defer(function()
					if conn.Connected then
						conn.fn(table.unpack(args, 1, args.n))
					end
				end)
			end
		end
		function remote.Count()
			return #conns
		end
		return remote
	end

	local RM, rRun, rDrain, rClock, rTask = spanRealm(true)
	RM.StartSpan()
	RM.SpanOrder(true, true)
	RM.SpanRebind()
	local Rx = deferredRemote(rTask)
	local lib = { handlerMs = 0.3, deferMs = 0, depth = 0, listenerMs = 0, late = 0 }
	local rStep = { Phase = nil, Timing = false, Nested = 0 }
	local rHandler, rParts = RM.NewCpu(), RM.NewHandlerIn()
	Rx.OnServerEvent:Connect(function()
		rClock.now += lib.handlerMs / 1000
		if lib.listenerMs > 0 then
			rClock.now += lib.listenerMs / 1000
			RM.AddListener(rHandler, rParts, rStep, lib.listenerMs / 2000, lib.listenerMs / 1000)
		end
		if lib.deferMs > 0 then
			local function nest(level: number)
				if level == 0 then
					rClock.now += lib.deferMs / 1000
				else
					rTask.defer(function()
						nest(level - 1)
					end)
				end
			end
			nest(lib.depth)
		end
		if lib.late > 0 then
			-- Queue a second event in the same resumption after the first link runs.
			lib.late -= 1
			rTask.defer(function()
				Rx.Fire()
			end)
		end
	end)
	-- Model 2 ms of physics and 10 ms outside the span in live order.
	local function rFrame()
		rRun.PreSimulation:Fire()
		rDrain()
		rRun.Stepped:Fire()
		rDrain()
		rClock.now += 0.002
		rRun.PostSimulation:Fire(1 / 60)
		rDrain()
		rRun.Heartbeat:Fire(1 / 60)
		rDrain()
		rClock.now += 0.010
	end
	-- Send n events between frames and then drain the queue.
	local function rReceive(n: number)
		for _ = 1, n do
			Rx.Fire()
		end
		rDrain()
	end
	-- Begin with a frame, follow each receive step with a frame and open one more to
	-- finish the last span.
	local function rWindow(steps: number, n: number): any
		local rSampler = RM.StartFrames()
		rFrame()
		for _ = 1, steps do
			rReceive(n)
			rFrame()
		end
		rRun.PreSimulation:Fire()
		local out = rSampler:Stop()
		rRun.Stepped:Fire()
		rClock.now += 0.002
		rRun.PostSimulation:Fire(1 / 60)
		rDrain()
		rRun.Heartbeat:Fire(1 / 60)
		rDrain()
		return out.Sums
	end

	local r0 = rWindow(2, 3)
	is(r0.RecvBatches, 0, "unbound: no batch")
	near(r0.RecvMs, 0, "unbound: no receive time")
	is(r0.RecvRemotes, 0, "unbound: no remote")

	-- Binding last must put the begin listener first so the batch covers every handler.
	RM.RecvBind({ Rx })
	is(Rx.Count(), 2, "the begin listener joins the library's handler")
	local r1 = rWindow(2, 3)
	is(r1.RecvBatches, 2, "one batch per receive step")
	is(r1.RecvCalls, 6, "one call per event")
	near(r1.RecvRawMs, 2 * 3 * 0.3, "the batch holds every handler of its step")
	near(r1.RecvMs, 1.8, "net of nothing: the harness costs 0 on this clock")
	is(r1.RecvRemotes, 1, "one remote bound")
	is(r1.RecvInFrameBatches, 0, "between frames: not inside a frame span")

	-- The batch includes work deferred once or twice. A third deferral runs after
	-- close.
	lib.deferMs, lib.depth = 0.5, 2
	local r2 = rWindow(1, 2)
	near(r2.RecvRawMs, 2 * 0.3 + 2 * 0.5, "threads deferred twice from the handler are inside")
	lib.depth = 3
	local r3 = rWindow(1, 2)
	near(r3.RecvRawMs, 2 * 0.3, "a thread deferred three times is after the close")
	lib.deferMs, lib.depth = 0, 0

	-- A late event must restart the chain so the batch covers its deferred work.
	lib.late, lib.deferMs, lib.depth = 1, 0.4, 2
	local r4 = rWindow(1, 1)
	is(r4.RecvBatches, 1, "the late event joins the open batch")
	is(r4.RecvCalls, 2, "both events' calls")
	near(r4.RecvRawMs, 2 * 0.3 + 2 * 0.4, "the late event's twice-deferred work is inside too")
	lib.late, lib.deferMs, lib.depth = 0, 0, 0

	-- Subtract the fitted harness costs per batch and per call.
	RM.RecvHarness(0.002, 0.001)
	local r5 = rWindow(2, 3)
	near(r5.RecvHarnessMs, 2 * (0.002 + 3 * 0.001), "the harness's cost: per batch + per call")
	near(r5.RecvMs, 1.8 - 2 * 0.005, "taken out of the receive time")
	RM.RecvHarness(0, 0)

	-- A delivery inside the batch counts only in Handler. Its location must still be
	-- recorded.
	lib.listenerMs = 0.1
	local r6 = rWindow(1, 2)
	near(r6.RecvRawMs, 2 * 0.4, "the raw batch holds the listener")
	near(r6.RecvListenerMs, 0.2, "the listener's whole time")
	near(r6.RecvMs, 0.6, "net of the listener")
	is(r6.DeliveriesRecv, 2, "both deliveries inside the receive span")
	is(r6.DeliveriesOutside, 0, "none outside")
	lib.listenerMs = 0

	-- The self-check must detect delivery outside any batch, span or timed call.
	do
		local rSampler = RM.StartFrames()
		rFrame()
		RM.AddListener(rHandler, rParts, rStep, 0.00001, 0.00002)
		rFrame()
		rRun.PreSimulation:Fire()
		local out = rSampler:Stop().Sums
		rRun.Stepped:Fire()
		rRun.PostSimulation:Fire(1 / 60)
		rDrain()
		rRun.Heartbeat:Fire(1 / 60)
		rDrain()
		is(out.DeliveriesOutside, 1, "a delivery with no batch open and the frame span closed is outside")
		is(out.DeliveriesFrame, 0, "and not in a frame")
	end
	-- A timed call accounts for nested delivery through Step.Nested.
	rStep.Timing = true
	do
		local rSampler = RM.StartFrames()
		rFrame()
		RM.AddListener(rHandler, rParts, rStep, 0.00001, 0.00002)
		rFrame()
		rRun.PreSimulation:Fire()
		local out = rSampler:Stop().Sums
		rRun.Stepped:Fire()
		rRun.PostSimulation:Fire(1 / 60)
		rDrain()
		rRun.Heartbeat:Fire(1 / 60)
		rDrain()
		is(out.DeliveriesTimed, 1, "a delivery inside a timed call")
		is(out.DeliveriesOutside, 0, "is not outside")
	end
	rStep.Timing = false
	rStep.Nested = 0

	-- A batch inside an open span already counts towards frame time. Track it
	-- separately from the receive series.
	do
		local rSampler = RM.StartFrames()
		rFrame()
		rRun.PreSimulation:Fire()
		rDrain()
		rReceive(2) -- inside the frame
		rRun.Stepped:Fire()
		rRun.PostSimulation:Fire(1 / 60)
		rDrain()
		rRun.Heartbeat:Fire(1 / 60)
		rDrain()
		rClock.now += 0.010
		rRun.PreSimulation:Fire()
		local out = rSampler:Stop().Sums
		rRun.Stepped:Fire()
		rRun.PostSimulation:Fire(1 / 60)
		rDrain()
		rRun.Heartbeat:Fire(1 / 60)
		rDrain()
		is(out.RecvInFrameBatches, 1, "a batch inside an open frame span")
		near(out.RecvInFrameMs, 0.6, "its time")
		near(out.RecvMs, 0, "not in the receive series (the frame span holds it)")
	end

	local laterMs = 0.2
	local laterConn = Rx.OnServerEvent:Connect(function()
		rClock.now += laterMs / 1000
	end)
	local r7 = rWindow(1, 1)
	near(r7.RecvRawMs, 0.3, "a handler connected after the bind runs before the batch opens")
	RM.RecvBind({ Rx })
	local r8 = rWindow(1, 1)
	near(r8.RecvRawMs, 0.5, "the next bind puts the begin listener first again")
	laterConn.Disconnect()

	do
		local rSampler = RM.StartFrames()
		rFrame()
		-- Bind during the start message with two library events in the same receive
		-- step.
		rTask.defer(function()
			RM.RecvBind({ Rx })
		end)
		Rx.Fire()
		Rx.Fire()
		rDrain()
		rFrame()
		rRun.PreSimulation:Fire()
		local out = rSampler:Stop().Sums
		rRun.Stepped:Fire()
		rRun.PostSimulation:Fire(1 / 60)
		rDrain()
		rRun.Heartbeat:Fire(1 / 60)
		rDrain()
		is(out.RecvBatches, 1, "events queued before a bind still open their batch")
		near(out.RecvRawMs, 0.6, "with both handlers inside")
		is(Rx.Count(), 2, "the old begin listener is gone once they ran")
	end

	-- Check each delivery's location. DeliveriesMeasure must include every class
	-- through MarkMeasureEnd and no Drain deliveries.
	do
		local rSampler = RM.StartFrames()
		rFrame()
		lib.listenerMs = 0.1
		rReceive(1)
		lib.listenerMs = 0
		rRun.PreSimulation:Fire()
		rDrain()
		rStep.Phase = "Tick"
		RM.AddListener(rHandler, rParts, rStep, 0.00001, 0.00002) -- in a frame part
		rStep.Phase = nil
		-- The span stays open after the tick ends.
		RM.AddListener(rHandler, rParts, rStep, 0.00001, 0.00002)
		rRun.Stepped:Fire()
		rClock.now += 0.002
		rRun.PostSimulation:Fire(1 / 60)
		rDrain()
		rRun.Heartbeat:Fire(1 / 60)
		rDrain()
		rStep.Timing = true
		RM.AddListener(rHandler, rParts, rStep, 0.00001, 0.00002)
		rStep.Timing = false
		rStep.Nested = 0
		RM.AddListener(rHandler, rParts, rStep, 0.00001, 0.00002)
		rSampler:MarkMeasureEnd()
		-- After the mark, add one delivery outside and one inside a batch.
		RM.AddListener(rHandler, rParts, rStep, 0.00001, 0.00002)
		lib.listenerMs = 0.1
		rReceive(1)
		lib.listenerMs = 0
		rFrame()
		rRun.PreSimulation:Fire()
		local out = rSampler:Stop().Sums
		rRun.Stepped:Fire()
		rRun.PostSimulation:Fire(1 / 60)
		rDrain()
		rRun.Heartbeat:Fire(1 / 60)
		rDrain()
		is(out.DeliveriesRecv, 2, "classes: two in a receive batch")
		is(out.DeliveriesFrame, 2, "classes: a frame part and the open frame span outside every part")
		is(out.DeliveriesTimed, 1, "classes: one in a timed call")
		is(out.DeliveriesOutside, 2, "classes: two outside every term")
		is(out.DeliveriesMeasure, 5, "DeliveriesMeasure: every class up to the end of the Measure part")
	end

	-- SpanPing runs the Remote burn inside the open receive batch. RecvReading needs
	-- the burn count from that batch's log.
	do
		local IM, _, iDrain, iClock, iTask = spanRealm(true, true)
		IM.StartSpan()
		IM.SpanOrder(true, true)
		IM.SpanRebind()
		local control = deferredRemote(iTask)
		control.OnServerEvent:Connect(function()
			IM.SpanRemoteBurn()
		end)
		IM.RecvBind({ control })
		local state = IM.__TestInternals
		local log = {}
		state.Recv.Log = log
		iClock.step = 0.0001
		control.Fire()
		iDrain()
		state.Span.Calib = { Spans = {}, Burns = {}, Position = "Remote", Active = true, Done = false }
		control.Fire()
		iDrain()
		control.Fire()
		control.Fire()
		iDrain()
		state.Span.Calib = nil
		iClock.step = 0
		state.Recv.Log = nil
		is(#log, 3, "burns: one log entry per batch")
		is(log[1][3], 0, "burns: none outside a calibration repeat at the Remote position")
		is(log[2][3], 1, "burns: the burn inside the open batch is counted in it")
		is(log[3][3], 2, "burns: two events' burns in one batch")
		is(log[2][1] >= 2, true, "burns: the batch holds the burn's 2 ms")
		is(log[1][1] < 2, true, "burns: a batch without one does not")
	end

	RM.RecvUnbind()
	is(Rx.Count(), 1, "unbind leaves the library's handler")

	do
		local log = {}
		for i = 1, 15 do
			local j = ((i * 7) % 5 - 2) * 0.0001
			table.insert(log, { 0.005 + j, 1 })
			table.insert(log, { 0.012 + j, 8 })
		end
		local fitA, fitC, singles, multis = Measure.RecvHarnessFit(log)
		near(fitC, 0.001, "per call: the slope from the single-call batches' median")
		near(fitA, 0.004, "per batch: the single batch's median less one call")
		is(singles, 15, "single-call batches")
		is(multis, 15, "multi-call batches")
		local a2, c2 = Measure.RecvHarnessFit({ { 0.005, 1 }, { 0.006, 1 } })
		is(a2, nil, "no multi-call batch: no fit")
		is(c2, nil, "no multi-call batch: no per-call cost")
		local a3 = Measure.RecvHarnessFit({ { 0.012, 8 } })
		is(a3, nil, "no single-call batch: no fit")
		-- Subtract listener, batch and call costs before dividing by burns. Take the
		-- median across batches with burns.
		local burnLog = {
			{ 2.006, 1, 1, 0 },
			{ 4.012, 2, 2, 0 },
			{ 2.010, 1, 1, 0 },
			{ 0.006, 1, 0, 0 },
			{ 2.106, 1, 1, 0.1 },
			{ 2.004, 1, 1, 0 },
			{ 2.008, 1, 1, 0 },
		}
		local recvRead, n = Measure.RecvReading(burnLog, 0.004, 0.001, 6)
		is(n, 6, "batches with burns")
		near(recvRead, 2.002, "ms per burn, net of the harness and the listener (the median of six)")
		local none = Measure.RecvReading(burnLog, 0.004, 0.001, 7)
		is(none, nil, "too few batches: no reading")
	end

	-- Alternate bursts of one and eight calls.
	do
		local fired = {}
		local count = 0
		local stop = RM.StartPinger(function()
			count += 1
		end, 30, { 1, 8 })
		for _ = 1, 4 do
			count = 0
			rRun.Heartbeat:Fire(1 / 30)
			table.insert(fired, count)
			rClock.now += 1 / 30
		end
		stop()
		is(table.concat(fired, ","), "1,8,1,8", "bursts of 1 and 8 in turn")
	end

	do
		local function verdict(over: { [string]: any }): (boolean, string?)
			local recv = { NewestFirst = true, PerBatchUs = 2.04, PerCallUs = 0.86, Covered = true }
			for k, v in over do
				recv[k] = v
			end
			return Measure.RecvVerdict(recv)
		end
		local ok, why = verdict({})
		is(ok, true, "verdict: complete")
		is(why, nil, "verdict: no why")
		-- Without an event to establish order, coverage must stay incomplete.
		local recvNoOrder = { PerBatchUs = 2.04, PerCallUs = 0.86, Covered = true }
		ok, why = Measure.RecvVerdict(recvNoOrder)
		is(ok, false, "verdict: order not known")
		is(why, "the order of remote-event connections is not known", "verdict: why (order not known)")
		ok, why = verdict({ NewestFirst = false })
		is(ok, false, "verdict: oldest first")
		is(
			why,
			"remote-event connections fire oldest first: the begin listener cannot run first",
			"verdict: why (oldest)"
		)
		-- PerCallUs requires a successful fit in every repeat.
		local recvNoFit = { NewestFirst = true, Covered = true, HarnessRepeats = {} }
		ok, why = Measure.RecvVerdict(recvNoFit)
		is(ok, false, "verdict: harness not fitted")
		is(why, "the harness's own cost could not be fitted", "verdict: why (harness)")
		ok, why = verdict({ Covered = false })
		is(ok, false, "verdict: burn missed")
		is(why, "the receive span missed the Remote position's burn", "verdict: why (missed)")
		local recvNoRead = { NewestFirst = true, PerBatchUs = 2.04, PerCallUs = 0.86 }
		ok, why = Measure.RecvVerdict(recvNoRead)
		is(ok, false, "verdict: burn not read")
		is(why, "the Remote position's burn was not read through it", "verdict: why (not read)")
		ok, why = verdict({ Why = "the probe remote has no event on this realm", NewestFirst = false })
		is(ok, false, "verdict: the record's own error")
		is(
			why,
			"the probe remote has no event on this realm; "
				.. "remote-event connections fire oldest first: the begin listener cannot run first",
			"verdict: the record's own error first"
		)
	end

	do
		local positions = { Remote = { Covered = false } }
		local ok = Measure.SpanCovers({ Positions = positions, Recv = { Complete = true } }, "Heartbeat")
		is(ok.Recv, true, "receive calibration complete")
		is(ok.RecvWhy, nil, "no why when complete")
		local bad = Measure.SpanCovers(
			{ Positions = positions, Recv = { Complete = false, Why = "remote-event connections fire oldest first" } },
			"Heartbeat"
		)
		is(bad.Recv, false, "receive calibration not complete")
		is(bad.RecvWhy, "remote-event connections fire oldest first", "with why")
		is(Measure.SpanCovers({ Positions = positions }, "Heartbeat").Recv, nil, "no receive calibration: not known")
	end

	local function withRecv(w: any, perFrame: number, blockSd: number, extra: { [string]: number }?): any
		local sums = w.Frames.Sums
		local n = sums.SpanN
		local blocks = n // 30
		sums.ResN = n
		sums.ResMs = sums.SpanMs
		sums.RecvMs = n * perFrame
		sums.RecvBlocks = blocks
		sums.RecvBlockMs = blocks * perFrame
		sums.RecvBlockMsSq = blocks * perFrame * perFrame + blockSd * blockSd * (blocks - 1)
		for k, v in extra or {} do
			sums[k] = v
		end
		return w
	end
	local recvCovers = table.clone(spanAll)
	recvCovers.Recv = true
	-- Each of 600 deliveries costs 0.05 ms during Measure. Spread that cost over all
	-- 720 frames.
	local rB = withRecv({ Frames = spanFrames(180, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.18, 180) }, 0, 0)
	local rQ = withRecv({ Frames = spanFrames(60, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.06, 60) }, 0, 0)
	local rW = withRecv(
		{ Frames = spanFrames(720, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.72, 720) },
		0.05 * 600 / 720,
		0.001,
		{ DeliveriesMeasure = 600, DeliveriesOutside = 0, RecvBatches = 600, RecvCalls = 600, RecvHarnessMs = 1.2 }
	)
	s = Measure.SpanCpuSummary({ Duration = 10, Window = rW, Baseline = rB, Quiet = rQ, Covers = recvCovers })
	near(s.RecvMsPerSec, 3, "0.05 ms x 60 deliveries per second")
	is(s.RecvComplete, true, "complete")
	is(s.RecvPartial, nil, "no RecvPartial")
	near(s.MsPerSec, 0, "never in the total: the four terms alone")
	is(s.Complete, true, "the total stays complete")
	is(s.Noise, nil, "nothing in the total's Noise")
	near(s.RecvDeliveriesPerSec, 60, "deliveries per measured second")
	near(s.RecvHarnessMsPerSec, 0.12, "the harness's cost taken out, per second")
	near(s.RecvNoiseMsPerSec, 3 * math.sqrt(720 * 30 * 0.001 * 0.001) / 10, "the floor from the window's block means")
	-- Both idle windows contribute 0.01 ms per frame to subtract.
	local rB2 = withRecv({ Frames = spanFrames(180, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.18, 180) }, 0.01, 0)
	local rQ2 = withRecv({ Frames = spanFrames(60, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.06, 60) }, 0.01, 0)
	s = Measure.SpanCpuSummary({ Duration = 10, Window = rW, Baseline = rB2, Quiet = rQ2, Covers = recvCovers })
	near(s.RecvMsPerSec, 3 - 0.01 * 720 / 10, "over the idle level")
	near(s.RecvIdleMsPerSec, 0.72, "the idle level per second")
	do
		local rQ3 = withRecv({ Frames = spanFrames(60, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.06, 60) }, 0.03, 0)
		s = Measure.SpanCpuSummary({ Duration = 10, Window = rW, Baseline = rB2, Quiet = rQ3, Covers = recvCovers })
		near(s.RecvMsPerSec, 3 - 0.02 * 720 / 10, "over the two idle windows' mean")
		near(
			s.RecvNoiseMsPerSec,
			3 * math.sqrt(720 * 30 * 0.001 * 0.001 + 720 * 720 * 0.01 * 0.01) / 10,
			"the floor: the window's block error and the idle level's"
		)
	end
	local noRecv = table.clone(spanAll)
	s = Measure.SpanCpuSummary({ Duration = 10, Window = rW, Baseline = rB, Quiet = rQ, Covers = noRecv })
	near(s.RecvMsPerSec, 3, "shown without a receive calibration")
	is(s.RecvComplete, nil, "not complete")
	near(s.MsPerSec, 0, "and not in the total")
	is(s.RecvPartial, "no receive calibration", "why")
	local failed = table.clone(spanAll)
	failed.Recv, failed.RecvWhy = false, "the receive span missed the Remote position's burn"
	s = Measure.SpanCpuSummary({ Duration = 10, Window = rW, Baseline = rB, Quiet = rQ, Covers = failed })
	is(
		s.RecvPartial,
		"the receive calibration: the receive span missed the Remote position's burn",
		"the calibration's why"
	)
	local leaky = withRecv(
		{ Frames = spanFrames(720, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.72, 720) },
		0.05 * 600 / 720,
		0.001,
		{ DeliveriesMeasure = 600, DeliveriesOutside = 3 }
	)
	s = Measure.SpanCpuSummary({ Duration = 10, Window = leaky, Baseline = rB, Quiet = rQ, Covers = recvCovers })
	is(s.RecvComplete, nil, "a delivery outside every term: not complete")
	is(
		s.RecvPartial,
		"3 game deliveries ran outside the receive span, the frame span and the timed calls",
		"the self-check's why"
	)
	is(s.DeliveriesOutside, 3, "the count")
	local busyIdle = withRecv({ Frames = spanFrames(180, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.18, 180) }, 0.2, 0)
	local busyQ = withRecv({ Frames = spanFrames(60, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.06, 60) }, 0.2, 0)
	s = Measure.SpanCpuSummary({ Duration = 10, Window = rW, Baseline = busyIdle, Quiet = busyQ, Covers = recvCovers })
	assert(s.RecvMsPerSec < -s.RecvNoiseMsPerSec, "below its idle level beyond the floor")
	tests += 1
	is(s.RecvNoisy, true, "RecvNoisy")
	is(s.Noisy, nil, "not in the total's Noisy")
	near(s.MsPerSec, 0, "the total as without it")
	do
		local nearIdle = 0.05 * 600 / 720 + 0.0001
		local nearB =
			withRecv({ Frames = spanFrames(180, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.18, 180) }, nearIdle, 0)
		local nearQ = withRecv({ Frames = spanFrames(60, 2, 0.1, 0.02, 16.667, 60), Tick = cpu(0.06, 60) }, nearIdle, 0)
		s = Measure.SpanCpuSummary({ Duration = 10, Window = rW, Baseline = nearB, Quiet = nearQ, Covers = recvCovers })
		near(s.RecvMsPerSec, 0, "within its floor: 0")
		is(s.RecvNoisy, nil, "within its floor: not noisy")
		is(s.Noise, nil, "within its floor: not the total's Noise")
	end
	s = Measure.SpanCpuSummary({ Duration = 10, Window = known, Baseline = idleB, Quiet = idleQ, Covers = recvCovers })
	is(s.RecvMsPerSec, nil, "a window without receive batches: no receive term")
	near(s.MsPerSec, 60, "and the total without one")
end

-- Read the adapter counters twice and check the increase per second.
do
	local calls = 0
	local adapter = {
		Frames = function()
			calls += 1
			return { ROut = 100 * calls, RIn = 7 * calls, Name = "text" }
		end,
	}
	local a, b = Measure.Counters(adapter), Measure.Counters(adapter)
	local rates = Measure.CounterRates(a, b, 10) :: any
	near(rates.ROut, 10, "frames out a second")
	near(rates.RIn, 0.7, "frames in a second")
	is(rates.Name, nil, "a reading that is no number is left out")
	is(Measure.Counters({}), nil, "no hook: no reading")
	is(Measure.Counters(nil), nil, "no adapter: no reading")
	is(
		Measure.Counters({
			Frames = function()
				error("the library is not started")
			end,
		}),
		nil,
		"a hook that fails: no reading"
	)
	is(Measure.CounterRates(nil, b, 10), nil, "one reading: no rates")
	is(Measure.CounterRates(a, nil, 10), nil, "one reading: no rates")
	is(Measure.CounterRates(a, b, 0), nil, "no window: no rates")
	near((Measure.CounterRates(b, { ROut = 200 }, 4) :: any).ROut, 0, "a counter that stood still")
	is((Measure.CounterRates(b, { ROut = 200 }, 4) :: any).RIn, nil, "a counter missing from the later reading")
end

-- Run deferred work after each signal in live order with 2 ms of physics inside and 10
-- ms outside the span.
local function bracketFrame(run: any, drainQ: () -> (), clk: any)
	run.PreSimulation:Fire()
	drainQ()
	run.Stepped:Fire()
	drainQ()
	clk.now += 0.002
	run.PostSimulation:Fire(1 / 60)
	drainQ()
	run.Heartbeat:Fire(1 / 60)
	drainQ()
	clk.now += 0.010
end
-- Collect sums over n frames. Call atMark when MarkMeasureEnd runs after markAt frames.
local function bracketWindow(
	M: any,
	run: any,
	drainQ: () -> (),
	clk: any,
	n: number,
	markAt: number?,
	atMark: (() -> ())?
)
	local meter = M.StartFrames()
	for i = 1, n do
		bracketFrame(run, drainQ, clk)
		if i == markAt then
			meter:MarkMeasureEnd()
			if atMark then
				atMark()
			end
		end
	end
	run.PreSimulation:Fire()
	drainQ()
	local sums = meter:Stop().Sums
	run.Stepped:Fire()
	drainQ()
	run.PostSimulation:Fire(1 / 60)
	drainQ()
	run.Heartbeat:Fire(1 / 60)
	drainQ()
	return sums
end

do
	local BM, bRun, bDrain, bClock, bTask = spanRealm(true)
	BM.StartSpan()
	is(BM.BracketOn(), false, "the order of connections not known yet: no bracket")
	BM.SpanOrder(true, true)
	is(BM.BracketOn(), true, "connections fire newest first: the markers can be placed")
	-- The earlier library adds 0.7 ms in Heartbeat and 0.5 ms in deferred work.
	BM.BracketTurn("Old")
	bRun.Heartbeat:Connect(function()
		bClock.now += 0.0007
		bTask.defer(function()
			bClock.now += 0.0005
		end)
	end)
	BM.BracketTurn("Lib")
	local listen = false
	local bTotal, bParts = BM.NewCpu(), BM.NewHandlerIn()
	local bStep, bBegin = BM.NewStep()
	bRun.PreSimulation:Connect(function()
		bClock.now += 0.0004
	end)
	bRun.Stepped:Connect(function()
		bClock.now += 0.0001
	end)
	bRun.Heartbeat:Connect(function()
		bClock.now += 0.0003
		if listen then
			bClock.now += 0.0005
			BM.AddListener(bTotal, bParts, bStep, 0.0004, 0.0005)
		end
	end)
	bRun.PostSimulation:Connect(function()
		bTask.defer(function()
			bClock.now += 0.0002
			bTask.defer(function()
				bClock.now += 0.00005
				bTask.defer(function()
					bClock.now += 0.00003
					bTask.defer(function()
						bClock.now += 0.0009
					end)
				end)
			end)
		end)
	end)
	local sends = 0
	local tickConn: any = nil
	local function startWindow()
		BM.BracketRebind("Head")
		if tickConn then
			tickConn.Disconnect()
		end
		tickConn = bRun.Heartbeat:Connect(function()
			bBegin("Tick")
			bClock.now += 0.001
			for _ = 1, sends do
				bTask.defer(function()
					bClock.now += 0.0006
				end)
			end
		end)
		BM.SpanRebind()
		BM.BracketRebind("Top")
	end
	local function perFrame(n: number): number
		local sums = bracketWindow(BM, bRun, bDrain, bClock, n)
		return sums.LibMs / sums.ResN
	end
	local own = 0.4 + 0.1 + 0.3 + (0.2 + 0.05 + 0.03)

	startWindow()
	local first = bracketWindow(BM, bRun, bDrain, bClock, 4)
	is(first.ResN, 4, "four frames")
	near(first.LibMs / 4, own, "the library's callbacks on all four signals and its threads three deep")
	near(
		first.SpanMs / first.SpanN,
		2 + own + 0.9 + 1 + 0.7 + 0.5,
		"the frame span holds the rest too: the fourth-deep thread, the tick, the older library, the physics step"
	)
	sends = 2
	near(perFrame(4), own + 2 * 0.6, "and the flushes its sends deferred from the tick, without the tick")
	listen = true
	near(perFrame(4), own + 2 * 0.6, "the game's listener called from a library callback is taken out as it runs")
	near(bParts.Tick.Total, 5 * 0.0005, "into the tick's frame part (the four frames and the one that ends the last)")
	listen = false

	-- Separate a send every measured frame from an idle Drain as for the span residual.
	sends = 1
	local byPart = bracketWindow(BM, bRun, bDrain, bClock, 90, 60, function()
		sends = 0
	end)
	is(byPart.ResN, 60, "the Measure part's frames")
	near(byPart.LibMs, 60 * (own + 0.6), "the Measure part's bracket")
	is(byPart.LibBlocks, 2, "its two blocks of 30 frames")
	near(byPart.LibBlockMs, 2 * (own + 0.6), "their means")
	near(byPart.LibBlockMsSq, 2 * (own + 0.6) ^ 2, "and squares")
	is(byPart.DrainResN, 30, "the Drain part's frames")
	near(byPart.DrainLibMs, 30 * own, "the Drain part's bracket")
	is(byPart.DrainLibBlocks, 1, "its one block")

	bRun.Heartbeat:Connect(function()
		bClock.now += 0.0008
	end)
	near(perFrame(4), own, "connected after the window's markers: outside this window")
	startWindow()
	near(perFrame(4), own + 0.8, "inside from the next window on")

	BM.BracketTurn("Next", true)
	bRun.Heartbeat:Connect(function()
		bClock.now += 0.00025
	end)
	startWindow()
	near(perFrame(4), 0.25, "the next library: its own callback, nothing of the libraries before it")
	BM.BracketTurn("Lib", true)
	startWindow()
	near(perFrame(4), own + 0.8, "a later round: its zone of the turn before, the next library's callback outside")
	bRun.Heartbeat:Connect(function()
		bClock.now += 0.00015
	end)
	startWindow()
	near(perFrame(4), own + 0.8 + 0.15, "and what it connects in the later turn, in the new turn's zone")
	local marks = #bRun.Heartbeat.fns
	-- A single round disconnects the previous markers.
	BM.BracketTurn("Last")
	is(#bRun.Heartbeat.fns, marks + 1 - 3, "the three kept markers are gone")
	startWindow()
	near(perFrame(4), 0, "the last library: nothing connected after its marker")
	assert(string.find(BM.BRACKET_METHOD, "3 depths of deferred threads", 1, true), "the method names its depth")
	tests += 1
end

-- Preload callbacks precede the turn marker. BracketAround must still count them when
-- their library is active.
do
	local PM, pRun, pDrain, pClock, pTask = spanRealm(true)
	local got = table.pack(PM.BracketAround("Pre", function()
		pRun.Heartbeat:Connect(function()
			pClock.now += 0.0006
			pTask.defer(function()
				pClock.now += 0.0002
			end)
		end)
		return "a", nil, "c"
	end))
	is(got.n, 3, "BracketAround returns the call's results")
	is(got[1], "a", "the first")
	is(got[3], "c", "and the last, past a nil")
	local failed, why = pcall(PM.BracketAround, "Bad", function()
		error("no such module", 0)
	end)
	is(failed, false, "an error in the call passes through")
	is(why, "no such module", "unchanged")
	PM.StartSpan()
	PM.SpanOrder(true, true)
	-- Run another library first and add one callback during the preloaded library's
	-- setup.
	PM.BracketTurn("Mid")
	pRun.Heartbeat:Connect(function()
		pClock.now += 0.0001
	end)
	local function startWindow()
		PM.BracketRebind("Head")
		PM.SpanRebind()
		PM.BracketRebind("Top")
	end
	startWindow()
	local mid = bracketWindow(PM, pRun, pDrain, pClock, 4)
	near(mid.LibMs / 4, 0.1, "another library's turn: the preloaded library's zone adds nothing")
	PM.BracketTurn("Pre")
	pRun.Heartbeat:Connect(function()
		pClock.now += 0.00005
	end)
	startWindow()
	local pre = bracketWindow(PM, pRun, pDrain, pClock, 4)
	near(pre.LibMs / 4, 0.6 + 0.2 + 0.05, "its turn: the preloaded callback, the thread it defers, and its setup's")
end

-- In oldest-first order an earlier marker cannot run after the library. Expect no
-- marker or bracket series.
do
	local OM, oRun, oDrain, oClock = spanRealm(false)
	OM.StartSpan()
	OM.SpanOrder(false)
	is(OM.BracketOn(), false, "oldest first: no bracket")
	local connected = #oRun.Heartbeat.fns
	OM.BracketTurn("Lib")
	OM.BracketRebind("Head")
	OM.BracketRebind("Top")
	is(#oRun.Heartbeat.fns, connected, "no marker is connected")
	oRun.Heartbeat:Connect(function()
		oClock.now += 0.0003
	end)
	local sums = bracketWindow(OM, oRun, oDrain, oClock, 4)
	is(sums.ResN, 4, "the span's series all the same")
	is(sums.LibMs, nil, "no bracket series")
	is(sums.LibBlocks, nil, "nor its blocks")
end

-- A Heartbeat without a simulation step opens its own bracket at zero. Check it in the
-- same phase totals as other frames.
do
	local NM, nRun, nDrain, nClock = spanRealm(true)
	NM.StartSpan()
	NM.SpanOrder(true, true)
	NM.BracketTurn("Lib")
	local cost = 0
	nRun.Heartbeat:Connect(function()
		nClock.now += cost / 1000
	end)
	NM.BracketRebind("Head")
	NM.SpanRebind()
	NM.BracketRebind("Top")
	local meter = NM.StartFrames()
	for i, ms in { 1, 2, 3, 4, 5 } do
		cost = ms
		nRun.Heartbeat:Fire(1 / 240)
		nDrain()
		nClock.now += 0.004
		if i == 3 then
			meter:MarkMeasureEnd()
		end
	end
	cost = 0
	-- Opening the next frame finishes this one.
	nRun.Heartbeat:Fire(1 / 240)
	nDrain()
	local sums = meter:Stop().Sums
	is(sums.SpanNoStepN, 5, "five frames without a step")
	is(sums.ResN, 3, "three in the Measure part")
	near(sums.LibMs, 1 + 2 + 3, "each with its own bracket")
	near(sums.LibMsSq, 1 + 4 + 9, "and its square")
	is(sums.DrainResN, 2, "two in the Drain part")
	near(sums.DrainLibMs, 4 + 5, "theirs")
end

-- A window carries the bracket's series only where the markers could be placed from its
-- start to its end.
do
	local EM, eRun, eDrain, eClock = spanRealm(true)
	EM.StartSpan()
	local early = EM.StartFrames() -- the order of connections not known yet
	EM.SpanOrder(true, true)
	EM.BracketTurn("Lib")
	EM.BracketRebind("Head")
	EM.SpanRebind()
	EM.BracketRebind("Top")
	bracketFrame(eRun, eDrain, eClock)
	bracketFrame(eRun, eDrain, eClock)
	eRun.PreSimulation:Fire()
	eDrain()
	local sums = early:Stop().Sums
	is(sums.ResN, 2, "the window's frames")
	is(sums.LibMs, nil, "a window that began before the order was known: no bracket series")
	local late = EM.StartFrames()
	bracketFrame(eRun, eDrain, eClock)
	bracketFrame(eRun, eDrain, eClock)
	eRun.PreSimulation:Fire()
	eDrain()
	EM.SpanOrder(false, true)
	is(late:Stop().Sums.LibMs, nil, "nor one that ends with the markers no longer placeable")
end

do
	-- Model n frames at lib ms with block spread libSd and dn Drain frames at dlib ms.
	-- The span takes span ms per frame. Its residual includes the bracket and 1.98 ms
	-- of other work.
	local function libWindow(
		n: number,
		span: number,
		lib: number,
		libSd: number,
		dn: number?,
		dlib: number?,
		dSd: number?
	)
		local frameCount = n + (dn or 0)
		local fr = spanFrames(frameCount, span, 0.1, 0.02, 16.667, 60)
		local sums = fr.Sums
		local function put(prefix: string, count: number, mean: number, sd: number)
			local blocks = count // 30
			sums[prefix .. "ResN"] = count
			sums[prefix .. "ResMs"] = count * (1.98 + mean)
			sums[prefix .. "ResBlocks"] = blocks
			sums[prefix .. "ResBlockMs"] = blocks * span
			sums[prefix .. "ResBlockMsSq"] = blocks * span * span + 0.02 * 0.02 * (blocks - 1)
			sums[prefix .. "LibMs"] = count * mean
			sums[prefix .. "LibBlocks"] = blocks
			sums[prefix .. "LibBlockMs"] = blocks * mean
			sums[prefix .. "LibBlockMsSq"] = blocks * mean * mean + sd * sd * (blocks - 1)
		end
		put("", n, lib, libSd)
		if dn then
			put("Drain", dn, dlib :: number, dSd :: number)
		end
		return { Frames = fr, Tick = cpu(frameCount * 0.001, frameCount) } :: any
	end
	-- The bracket adds work only during Measure. A small idle drift remains between
	-- Baseline and Quiet.
	local before = libWindow(180, 2, 0.020, 0.001)
	local after = libWindow(60, 2, 0.022, 0.001)
	local work = libWindow(600, 2 + 600 * 0.08 / 720, 0.021 + 0.05, 0.002, 120, 0.021, 0.001)
	local floor = 3 * math.sqrt(600 * 30 * 0.002 ^ 2 + 120 * 30 * 0.001 ^ 2 + 720 ^ 2 * (0.002 / 2) ^ 2) / 10
	local bracketed = table.clone(spanAll) :: any
	bracketed.Bracket = true
	local function summary(w: any, covers: any, flush: any?)
		return Measure.SpanCpuSummary({
			Duration = 10,
			Send = cpu(20, 600),
			Handler = cpu(5, 600),
			Flush = flush,
			Window = w,
			Baseline = before,
			Quiet = after,
			Covers = covers,
		})
	end

	local b = summary(work, bracketed)
	is(b.Method, "bracket", "the calibration found the bracket complete: its term in the total")
	near(b.BracketMsPerSec, 3, "0.05 ms in each of 600 frames over 10 s")
	near(b.BracketIdleMs, 0.021, "the idle level: the two idle windows' mean")
	near(b.BracketIdleSpreadMs, 0.002, "and their gap")
	near(b.BracketFrameMs, (600 * 0.071 + 120 * 0.021) / 720, "the window's bracket per frame")
	near(b.BracketNoiseMsPerSec, floor, "3 standard errors: the window's sum by part and the idle level's gap")
	is(b.BracketNoiseFrom, "blocks", "from block means")
	near(b.NoiseMsPerSec, floor, "no manual flush: the total's floor is the bracket's")
	near(b.MsPerSec, 2 + 3 + 0.5, "send + bracket + handler")
	is(b.Complete, true, "complete")
	is(b.Widened, nil, "nothing widened")
	is(b.Noise, nil, "no term read 0")
	is(b.Noisy, nil, "none below its floor")
	near(b.SpanMsPerSec, 4.8, "the span term is still computed")
	near(b.SpanRestMsPerSec, 1.8, "what the frame holds over the bracket: shown, never in the total")
	-- Gaps in frame coverage cannot affect a total based on the bracket alone.
	local gaps = table.clone(bracketed)
	gaps.Pre, gaps.Tick = false, nil
	local g = summary(work, gaps)
	is(g.Method, "bracket", "the frame span misses a position: the bracket's total all the same")
	is(g.Complete, true, "complete by the bracket's calibration")
	is(g.Partial, nil, "no Partial")
	near(g.MsPerSec, 2 + 3 + 0.5, "the same total")

	local missed = table.clone(spanAll) :: any
	missed.Bracket, missed.BracketWhy = false, "the bracket missed the burn at Deferred"
	local m = summary(work, missed)
	is(m.Method, "span", "not complete: the span term in the total")
	is(m.BracketMsPerSec, nil, "no bracket term")
	near(m.BracketUnusedMsPerSec, 3, "its reading, unused")
	is(m.BracketWhy, "the bracket missed the burn at Deferred", "and why")
	near(m.MsPerSec, 2 + 4.8 + 0.5, "send + span + handler")
	near(m.NoiseMsPerSec, m.SpanNoiseMsPerSec, "the total's floor is the span's")
	is(m.Complete, true, "complete by the frame span's calibration")
	is(summary(work, spanAll).BracketWhy, "no bracket calibration", "a probe without the bracket's verdict")
	local bare =
		Measure.SpanCpuSummary({ Duration = 10, Window = known, Baseline = idleB, Quiet = idleQ, Covers = bracketed })
	is(bare.Method, "span", "no bracket series: the span term")
	is(bare.BracketMsPerSec, nil, "no bracket term")
	is(bare.BracketWhy, nil, "and nothing to explain")
	near(bare.MsPerSec, 60, "the known answer")

	local dip = summary(libWindow(600, 2, 0.021 - 0.0005, 0.002, 120, 0.021, 0.001), bracketed)
	near(dip.BracketMsPerSec, 0, "0.03 ms/s below the idle level, inside the floor: 0")
	near(dip.BracketNoiseMsPerSec, floor, "the floor as computed")
	is(dip.Widened, nil, "not widened")
	-- A larger negative still ranks at zero with a floor as wide as the reading.
	local deep = summary(libWindow(600, 2, 0.021 - 0.01, 0.002, 120, 0.021, 0.001), bracketed)
	near(deep.BracketMsPerSec, 0, "0.6 ms/s below the idle level: 0")
	near(deep.BracketNoiseMsPerSec, 0.6, "the floor widened to the reading")
	near(deep.NoiseMsPerSec, 0.6, "in the total's floor")
	is(deep.Widened, "Bracket", "named")
	is(deep.Noisy, nil, "not Noisy")
	is(deep.Complete, true, "still complete")
	near(deep.MsPerSec, 2 + 0.5, "the total: the timed calls")

	local function flushed(w: any, ms: number, calls: number)
		w.Flush = cpu(calls * ms, calls)
		return w
	end
	flushed(before, 0.15, 180)
	flushed(after, 0.15, 60)
	local low = cpu(720 * 0.10, 720)
	local spanRule = summary(work, missed, low)
	near(spanRule.FlushMsPerSec, -3.6, "the flush 0.05 ms a call under its idle cost")
	is(spanRule.Noisy, "Flush", "the span's rule: Noisy, never ranked")
	local bracketRule = summary(work, bracketed, low)
	is(bracketRule.Noisy, nil, "the bracket's rule: not Noisy")
	is(bracketRule.Widened, "Flush", "widened instead")
	near(bracketRule.FlushNoiseMsPerSec, 3.6, "the flush's floor as wide as its reading")
	near(bracketRule.NoiseMsPerSec, math.sqrt(floor ^ 2 + 3.6 ^ 2), "the total's floor: both terms'")
	near(bracketRule.MsPerSec, 2 + 3 + 0.5, "a negative flush counts 0")
	before.Flush, after.Flush = nil, nil

	-- A span far below idle must flag only the span total.
	local sunk = libWindow(600, 1.5, 0.021 + 0.05, 0.002, 120, 0.021, 0.001)
	is(summary(sunk, missed).Noisy, "Span", "the span's total: Noisy")
	local kept = summary(sunk, bracketed)
	is(kept.Noisy, nil, "the bracket's total does not hold the span term")
	near(kept.SpanMsPerSec, -36, "which is still shown")
	near(kept.MsPerSec, 2 + 3 + 0.5, "the total unchanged")

	local function spreadFlush(w: any, ms: number, calls: number, sd: number)
		w.Flush = cpu(calls * ms, calls)
		w.Flush.Sq = calls * ((ms / 1000) ^ 2 + (sd / 1000) ^ 2 * (calls - 1) / calls)
		return w
	end
	spreadFlush(before, 0.15, 180, 0.01)
	spreadFlush(after, 0.15, 60, 0.01)
	local shallow = summary(work, bracketed, spreadFlush({}, 0.1499, 720, 0.01).Flush)
	local flushFloor = 3 * math.sqrt(720 * 0.01 ^ 2 + 720 ^ 2 * (0.01 ^ 2 / 180 + 0.01 ^ 2 / 60) / 4) / 10
	near(shallow.FlushNoiseMsPerSec, flushFloor, "the flush's floor, from its calls")
	near(shallow.FlushMsPerSec, 0, "0.0072 ms/s below its idle cost, inside that floor: 0")
	is(shallow.Noise, "Flush", "named in Noise")
	is(shallow.Noisy, nil, "not in Noisy")
	is(shallow.Widened, nil, "and nothing widened")
	near(shallow.NoiseMsPerSec, math.sqrt(floor ^ 2 + flushFloor ^ 2), "the total's floor: both terms'")
	near(shallow.MsPerSec, 2 + 3 + 0.5, "the total")
	before.Flush, after.Flush = nil, nil

	-- At unit speed the bracket costs 0.064 ms idle and adds cost in each of 600
	-- measured frames. Other work takes 1 ms before the library's slowdown factor.
	local function paced(n: number, speed: number, cost: number, dn: number?, slow: number?)
		local w = libWindow(n, 2, (0.064 + cost) * speed, 0.001 * speed, dn, 0.064 * speed, 0.001 * speed)
		local sums = w.Frames.Sums
		for _, prefix in { "", "Drain" } do
			if sums[prefix .. "LibMs"] then
				sums[prefix .. "ResMs"] = sums[prefix .. "LibMs"] + sums[prefix .. "ResN"] * speed * (slow or 1)
			end
		end
		return w
	end
	local function atSpeeds(ran: any, one: number, two: number): any
		return Measure.SpanCpuSummary({
			Duration = 10,
			Window = ran,
			Baseline = paced(120, one, 0),
			Quiet = paced(120, two, 0),
			Covers = bracketed,
		})
	end
	for _, cost in { 0, 0.005, 0.05, 5 } do
		local still = atSpeeds(paced(600, 1, cost, 120), 1, 1)
		near(still.BracketMsPerSec, cost * 60, "no wave: the known cost")
		near(still.BracketAsReadMsPerSec, cost * 60, "and nothing moved")
		near(still.BracketIdleFactors[1], 1, "whatever the library costs, its own work is not the rest of the frame")
		local wave = atSpeeds(paced(600, 1, cost, 120), 1.1, 0.92)
		near(wave.BracketMsPerSec, cost * 60, "idle windows read at two other speeds: the known cost")
		near(wave.BracketIdleFactors[1], 1 / 1.1, "the first window's factor")
		near(wave.BracketIdleFactors[2], 1 / 0.92, "the second's")
		near(wave.BracketIdleMs, 0.064 * 1.01, "the idle level as it was read")
		near(wave.BracketIdleScaledMs, 0.064, "and at the measured window's speed")
		near(
			wave.BracketAsReadMsPerSec,
			math.max(0, cost * 60 - 0.064 * 0.01 * 720 / 10),
			"the reading over the level as it was read, 0 at the least"
		)
		near(wave.BracketNoiseMsPerSec, still.BracketNoiseMsPerSec, "the wave is not in the floor")
	end
	local far = atSpeeds(paced(600, 2, 0.05, 120), 1, 1)
	near(far.BracketIdleFactors[1], 1.25, "a factor of 2 is held at the cap")
	near(far.BracketMsPerSec, 0.1 * 60 + 0.064 * (2 - 1.25) * 72, "the rest stays in the reading")
	near(atSpeeds(paced(600, 0.5, 0.05, 120), 1, 1).BracketIdleFactors[2], 1 / 1.25, "and so the other way")
	local slows = atSpeeds(paced(600, 1, 0.05, 120, 7), 1, 1)
	near(
		slows.BracketMsPerSec,
		3 - 0.064 * 0.25 * 72,
		"a library that slows the rest of the frame 7 x gains the cap's 0.25"
	)
	local noRest = paced(600, 1.1, 0.05, 120)
	noRest.Frames.Sums.ResMs = noRest.Frames.Sums.LibMs
	local plain = atSpeeds(noRest, 1, 1)
	is(plain.BracketIdleFactors, nil, "no rest of the frame to go by: the idle level as it was read")
	near(plain.BracketMsPerSec, 0.055 * 60 + 0.0064 * 72, "and the reading over it")

	-- With fewer than two blocks, use independent frame spread so missing blocks cannot
	-- erase the floor.
	local function shortWindow(n: number, lib: number, sd: number)
		local w = libWindow(n, 2, lib, 0)
		w.Frames.Sums.LibMsSq = n * (lib * lib + sd * sd * (n - 1) / n)
		return w
	end
	local short = Measure.SpanCpuSummary({
		Duration = 0.75,
		Window = shortWindow(45, 0.07, 0.01),
		Baseline = shortWindow(45, 0.02, 0.005),
		Quiet = shortWindow(45, 0.02, 0.005),
		Covers = bracketed,
	})
	is(short.BracketNoiseFrom, "frames", "one block a window: the frames stand in")
	near(short.BracketMsPerSec, 45 * 0.05 / 0.75, "the term")
	near(
		short.BracketNoiseMsPerSec,
		3 * math.sqrt(45 * 0.01 ^ 2 + 45 ^ 2 * (0.005 ^ 2 / 45 + 0.005 ^ 2 / 45) / 4) / 0.75,
		"its floor: the window's frames and the idle windows' frames"
	)

	-- Adjust frame spread to the speed of the measured window too.
	local function restOf(w: any, speed: number)
		w.Frames.Sums.ResMs = w.Frames.Sums.LibMs + w.Frames.Sums.ResN * speed
		return w
	end
	local slowIdle = function()
		return restOf(shortWindow(45, 0.02 * 1.2, 0.005 * 1.2), 1.2)
	end
	local shortPaced = Measure.SpanCpuSummary({
		Duration = 0.75,
		Window = restOf(shortWindow(45, 0.07, 0.01), 1),
		Baseline = slowIdle(),
		Quiet = slowIdle(),
		Covers = bracketed,
	})
	near(
		shortPaced.BracketMsPerSec,
		short.BracketMsPerSec,
		"one block a window, idle ones 1.2 x as slow: the same term"
	)
	near(shortPaced.BracketNoiseMsPerSec, short.BracketNoiseMsPerSec, "and the same floor")

	-- Check the bracket's burn at every frame position.
	local positions: any = {}
	for _, name in { "PreSimulation", "PostSimulation", "Heartbeat", "Deferred", "DeferredTwice" } do
		positions[name] = { Covered = true, BracketCovered = true }
	end
	positions.Wait = { Covered = false, BracketCovered = false }
	positions.Remote = { Covered = false, BracketCovered = false }
	is(#Measure.BracketMissing(positions), 0, "held at the five frame positions (Wait and Remote are not among them)")
	for _, name in { "PreSimulation", "PostSimulation", "Heartbeat", "Deferred", "DeferredTwice" } do
		positions[name].BracketCovered = false
		is(table.concat(Measure.BracketMissing(positions), ", "), name, `a miss at {name} alone is named`)
		positions[name].BracketCovered = true
	end
	positions.Deferred.BracketCovered = false
	positions.Heartbeat.BracketCovered = nil
	is(table.concat(Measure.BracketMissing(positions), ", "), "Heartbeat, Deferred", "a miss and a reading not known")
	local yes = Measure.SpanCovers({ Positions = positions, BracketComplete = true }, "Heartbeat")
	is(yes.Bracket, true, "the probe's verdict, as the summaries read it")
	is(yes.BracketWhy, nil, "nothing to explain")
	local no =
		Measure.SpanCovers({ Positions = positions, BracketComplete = false, BracketMissing = "Deferred" }, "Heartbeat")
	is(no.Bracket, false, "not complete")
	is(no.BracketWhy, "the bracket missed the burn at Deferred", "the positions it missed")
	local off =
		Measure.SpanCovers({ Positions = positions, BracketComplete = false, BracketWhy = "oldest first" }, "Heartbeat")
	is(off.BracketWhy, "oldest first", "or the probe's own reason")
	is(Measure.SpanCovers({ Positions = positions }, "Heartbeat").Bracket, nil, "a probe without it: not known")
end

do
	local LM, lRun, lDrain, lClock, lTask = spanRealm(true)
	LM.StartSpan()
	LM.SpanOrder(true, true)
	local function setUp(lib: string, signal: string, ms: number, deferMs: number?, twice: boolean?)
		LM.BracketAround(lib, function()
			lRun[signal]:Connect(function()
				lClock.now += ms / 1000
				if deferMs then
					lTask.defer(function()
						if twice then
							lTask.defer(function()
								lClock.now += deferMs / 1000
							end)
						else
							lClock.now += deferMs / 1000
						end
					end)
				end
			end)
		end)
	end
	setUp("A", "Heartbeat", 0.3, 0.1)
	setUp("B", "PreSimulation", 0.5)
	setUp("C", "PostSimulation", 0.2, 0.05, true)
	local sends = 0
	local tickConn: any = nil
	local function turn(lib: string)
		LM.BracketTurn(lib, true)
	end
	local function openWindow()
		LM.BracketRebind("Head")
		if tickConn then
			tickConn.Disconnect()
		end
		tickConn = lRun.Heartbeat:Connect(function()
			lClock.now += 0.001
			for _ = 1, sends do
				lTask.defer(function()
					lClock.now += 0.0006
				end)
			end
		end)
		LM.SpanRebind()
		LM.BracketRebind("Top")
	end
	local function perFrame(n: number): number
		local sums = bracketWindow(LM, lRun, lDrain, lClock, n)
		return sums.LibMs / sums.ResN
	end
	turn("A")
	openWindow()
	near(perFrame(4), 0.3 + 0.1, "A's turn: its zone holds its callback and its thread, nothing of B's or C's")
	sends = 2
	near(perFrame(4), 0.4 + 2 * 0.6, "and the flushes its sends deferred from the tick (the window's zone)")
	sends = 0
	turn("B")
	lRun.Heartbeat:Connect(function()
		lClock.now += 0.0004
	end)
	openWindow()
	near(perFrame(4), 0.5 + 0.4, "B's turn: B's zone, set up after A's and before C's, and its preflight's callback")
	lRun.Heartbeat:Connect(function()
		lClock.now += 0.0007
	end)
	near(perFrame(4), 0.9, "connected after the window's markers: outside this window")
	openWindow()
	near(perFrame(4), 0.9 + 0.7, "inside B's from its next window on (between the head and B's turn's marker)")
	turn("C")
	openWindow()
	near(perFrame(4), 0.2 + 0.05, "C's turn: its callback and its thread two deep, not B's later callbacks")
	-- Later rounds must include earlier zones up to the next library's marker and the
	-- current turn's zone.
	turn("A")
	openWindow()
	near(perFrame(4), 0.4, "round 2, A: its zones, not the callbacks B connected in its own turn")
	turn("B")
	openWindow()
	near(perFrame(4), 0.5 + 0.4 + 0.7, "round 2, B: its setup's zone and its round-1 turn's, both lazy callbacks")
	turn("C")
	openWindow()
	near(perFrame(4), 0.25, "round 2, C: its zones alone")
	setUp("E", "Heartbeat", 0.9)
	LM.BracketTurn("E", false)
	openWindow()
	near(perFrame(4), 0.9, "E's turn in one round: its zone")
	LM.BracketTurn("B", false)
	openWindow()
	near(
		perFrame(4),
		0.5,
		"B again, its marker connected anew after every library: its zone, its lazy callbacks outside"
	)

	for _, position in { "PreSimulation", "PostSimulation", "Heartbeat", "Deferred", "DeferredTwice" } do
		local signal = if position == "Deferred" or position == "DeferredTwice" then "Heartbeat" else position
		local deferMs = if position == "Deferred" or position == "DeferredTwice" then 2 else nil
		local own = if deferMs then 0 else 2
		local tag = position .. "-"
		setUp(tag .. "before", signal, own, deferMs, position == "DeferredTwice")
		setUp(tag .. "middle", signal, own, deferMs, position == "DeferredTwice")
		setUp(tag .. "after", signal, own, deferMs, position == "DeferredTwice")
		LM.BracketTurn(tag .. "middle", true)
		LM.BracketRebind("Head")
		LM.SpanRebind()
		LM.BracketRebind("Top")
		near(perFrame(4), 2, `the middle zone at {position}: its 2 ms alone`)
	end
end

-- Measure.BracketOpen names the active library inside one of its zones.
do
	local KM, kRun, kDrain, kClock = spanRealm(true)
	KM.StartSpan()
	KM.SpanOrder(true, true)
	for _, lib in { "A", "B", "C" } do
		KM.BracketAround(lib, function()
			kRun.Heartbeat:Connect(function()
				kClock.now += 0.0003
			end)
		end)
	end
	local function openWindow()
		KM.BracketRebind("Head")
		KM.SpanRebind()
		KM.BracketRebind("Top")
	end
	local function perFrame(): number
		local sums = bracketWindow(KM, kRun, kDrain, kClock, 4)
		return sums.LibMs / sums.ResN
	end
	local open: { [string]: string | false } = {}
	KM.BracketTurn("A", true)
	openWindow()
	near(perFrame(), 0.3, "round 1, A: its setup's zone")
	KM.BracketTurn("B", true)
	kRun.Heartbeat:Connect(function()
		kClock.now += 0.0004
		open[KM.BracketLib() :: string] = KM.BracketOpen("Heartbeat") or false
	end)
	openWindow()
	near(perFrame(), 0.3 + 0.4, "round 1, B: and the callback of its preflight")
	kRun.Heartbeat:Connect(function()
		kClock.now += 0.0002
	end)
	openWindow()
	near(perFrame(), 0.3 + 0.4 + 0.2, "round 1, B's next window: and the callback of a send in its window")
	is(open.B, "B", "B's callback runs inside a zone of B's")
	KM.BracketTurn("C", true)
	openWindow()
	near(perFrame(), 0.3, "round 1, C: nothing of B's")
	is(open.C, false, "B's callback runs in no zone in C's turn")
	KM.BracketTurn("A", true)
	openWindow()
	near(perFrame(), 0.3, "round 2, A: nothing of B's (not up to the head)")
	is(open.A, false, "nor in A's")
	KM.BracketTurn("B", true)
	openWindow()
	near(perFrame(), 0.9, "round 2, B: both callbacks, once each")
	KM.BracketTurn("C", true)
	openWindow()
	near(perFrame(), 0.3, "round 2, C: nothing of B's")
end

-- BracketComplete requires both zones at every frame position when testing a middle
-- zone.
do
	local positions: any = {}
	for _, name in { "PreSimulation", "PostSimulation", "Heartbeat", "Deferred", "DeferredTwice" } do
		positions[name] =
			{ Covered = true, BracketCovered = true, MiddleReadingsMs = { 2, 2, 2 }, MiddleCovered = true }
	end
	is(#Measure.BracketMissing(positions), 0, "both zones held the burn at every frame position")
	positions.Deferred.MiddleCovered = false
	positions.Heartbeat.MiddleCovered = nil
	is(
		table.concat(Measure.BracketMissing(positions), ", "),
		"Heartbeat (middle zone), Deferred (middle zone)",
		"a middle zone that missed, or whose reading is not known, is named"
	)
	positions.Deferred.BracketCovered = false
	is(
		table.concat(Measure.BracketMissing(positions), ", "),
		"Heartbeat (middle zone), Deferred",
		"the newest zone's miss first"
	)
end

-- Check when the library's own clock covers this pair alone.
do
	local got = Measure.LibClock({
		Clock = function()
			return { FlushP50Us = 84.31234, FlushP95Us = 0 / 0, Note = "x", FlushP99Us = math.huge, Count = 3 }
		end,
	}) :: any
	near(got.FlushP50Us, 84.31, "its numbers, rounded to 0.01")
	is(got.FlushP95Us, nil, "not a NaN")
	is(got.FlushP99Us, nil, "nor an infinity")
	is(got.Note, nil, "nor a string")
	is(got.Count, 3, "any other number kept")
	is(Measure.LibClock({}), nil, "no hook: nil")
	is(
		Measure.LibClock({
			Clock = function()
				error("stats unavailable")
			end,
		}),
		nil,
		"a failing hook: nil"
	)
	is(
		Measure.LibClock({
			Clock = function()
				return {}
			end,
		}),
		nil,
		"no number: nil"
	)
	is(Measure.ClockFresh(1, false), true, "the first window of a library set up at its turn: fresh")
	is(Measure.ClockFresh(1, true), nil, "set up before the first pair: its idle frames are in the reading")
	is(Measure.ClockFresh(2, false), nil, "a later window: the earlier pairs' samples are in it")
	local function row(server: any, clients: { any }): any
		local out = {}
		Measure.LibClockRow(out, server, clients)
		return out
	end
	local fresh = { LibClock = { Window = 1, Fresh = true, FlushP50Us = 4 } }
	local stale = { LibClock = { Window = 2, FlushP50Us = 9 } }
	local other = { LibClock = { Window = 1, Fresh = true, FlushP50Us = 5 } }
	is(row({}, { fresh, other }).CliLibFlushP50Us, 4.5, "every client fresh: their mean")
	is(row({}, { fresh, stale }).CliLibFlushP50Us, nil, "one client stale: no mean")
	is(row({}, { fresh, {} }).CliLibFlushP50Us, 4, "a client without a clock reading does not count")
	is(row({}, { fresh, stale }).CliLibClockWindow, 2, "the clients' latest window")
	is(row({ LibClock = { Window = 3, FlushP50Us = 7 } }, {}).SrvLibFlushP50Us, nil, "the server's stale reading: none")
	is(row({ LibClock = { Window = 1, Fresh = true, FlushP50Us = 7 } }, {}).SrvLibFlushP50Us, 7, "fresh: its median")
end

do
	local CALLPROBE_PATH = process.args[2] or "bench/src/Shared/CallProbe.luau"
	local hb = newSignal(true)
	local queue = {}
	local clk = { now = 50 }
	local probeOs = table.clone(os)
	function probeOs.clock()
		return clk.now
	end
	local fakeBuffer = table.clone(buffer)
	function fakeBuffer.create(n: number)
		clk.now += 3e-6
		return buffer.create(n)
	end
	function fakeBuffer.copy(...)
		clk.now += 1e-6
		return buffer.copy(...)
	end
	-- Model a 5 us resume and 2 us xpcall. Hashing costs 6 us plus 1 us per started
	-- block of 64 bytes.
	local probeTask = {}
	function probeTask.defer(fn, ...)
		table.insert(queue, table.pack(fn, ...))
	end
	function probeTask.wait()
		clk.now += 1 / 60
		hb:Fire(1 / 60)
		while #queue > 0 do
			local item = table.remove(queue, 1)
			if type(item[1]) == "thread" then
				clk.now += 5e-6
				assert(coroutine.resume(item[1], table.unpack(item, 2, item.n)))
			else
				item[1](table.unpack(item, 2, item.n))
			end
		end
	end
	local hashed = {}
	local encoding: any = {
		ComputeBufferHash = function(_self, b: buffer, algorithm)
			assert(algorithm == "Blake3", "the Blake3 algorithm")
			table.insert(hashed, buffer.len(b))
			clk.now += (6 + math.ceil(buffer.len(b) / 64)) * 1e-6
			return buffer.create(32)
		end,
	}
	local function probeXpcall(fn, handler, ...)
		clk.now += 2e-6
		return xpcall(fn, handler, ...)
	end
	-- Model IsResimulating at 0.1 us and GetServerTimeNow at 0.2 us.
	local runService: any = {
		Heartbeat = hb,
		IsResimulating = function(_self)
			clk.now += 0.1e-6
			return false
		end,
	}
	-- selene: allow(global_usage) -- standalone benchmark-module loader, as above
	local probeEnv = setmetatable({
		game = {
			GetService = function(_self, name: string)
				if name == "EncodingService" then
					assert(encoding, "'EncodingService' is not a valid Service name")
				end
				return if name == "EncodingService" then encoding else runService
			end,
		},
		workspace = {
			GetServerTimeNow = function(_self)
				clk.now += 0.2e-6
				return clk.now
			end,
		},
		Enum = { HashAlgorithm = { Blake3 = "Blake3" } },
		task = probeTask,
		os = probeOs,
		buffer = fakeBuffer,
		xpcall = probeXpcall,
	}, { __index = _G })
	local CallProbe = luau.load(fs.readFile(CALLPROBE_PATH), { environment = probeEnv })()
	local fired, sizes = 0, {}
	local out = CallProbe.Run({
		{
			Name = "Slow",
			Bytes = 150,
			Rate = 20,
			Fire = function(b: buffer)
				fired += 1
				sizes[buffer.len(b)] = true
				clk.now += 20e-6
			end,
		},
		{
			Name = "Fast",
			Bytes = 2048,
			Rate = 60,
			Fire = function(_b: buffer)
				clk.now += 5e-6
			end,
		},
	}, 2)
	local slow, fast = out.Slow, out.Fast
	is(slow.Call.N, 40, "20 calls a second for 2 s")
	is(fired, 41, "and one untimed call before them")
	is(sizes[150], true, "each with a buffer of its size")
	near(slow.Call.MeanUs, 20, "the call figure holds the engine's call alone")
	near(slow.Call.P50Us, 20, "its median")
	near(slow.Make.MeanUs, 4, "buffer.create + buffer.copy, timed apart")
	is(slow.Failed, nil, "every call timed")
	is(fast.Call.N, 120, "60 a second: one per frame at 60 FPS")
	near(fast.Call.P90Us, 5, "its p90")
	is(hb.fns[1], nil, "the probe's Heartbeat callback is gone after it")
	local sum = CallProbe.Summary({ 4, 1, 3, 2, 10 })
	is(sum.N, 5, "summary: N")
	near(sum.MeanUs, 4, "mean")
	is(sum.P50Us, 3, "nearest-rank median")
	is(sum.P90Us, 10, "nearest-rank p90")
	is(CallProbe.Summary({}).N, 0, "no calls: N = 0")
	is(string.find(CallProbe.Line(slow), "call median 20 us", 1, true) ~= nil, true, "the log line")

	local engine = CallProbe.EngineVariants()
	local names = {}
	for _, v in engine do
		table.insert(names, v.Name)
	end
	is(
		table.concat(names, ","),
		"Hash2048,Hash147,Hash73,Sign147,Sign2048,Defer,IsResimulating,IsResimulating100,ServerTimeNow,ServerTimeNow100,"
			.. "Empty100",
		"the engine variants"
	)
	local clientNames = {}
	for _, v in CallProbe.ClientVariants({} :: any) do
		table.insert(clientNames, v.Name)
	end
	is(
		table.concat(clientNames, ",", 1, 3),
		"FireServer150,FireServer6,FireServer16",
		"a client times FireServer with 150 bytes and S3's frame sizes"
	)
	is(#clientNames, 14, "and the eleven")
	is(#CallProbe.ServerVariants({} :: any, {} :: any), 15, "the server its four calls and the eleven")
	is(CallProbe.ClientBound(2), 14 * 6, "the server waits for every client variant's bound")
	table.clear(hashed)
	local e = CallProbe.Run(engine, 2)
	for _, name in { "Hash2048", "Hash147", "Hash73", "Sign147", "Sign2048", "Defer" } do
		is(e[name].Call.N, 40, `{name}: 20 a second for 2 s`)
		is(e[name].Absent, nil, `{name}: timed`)
	end
	near(e.Hash2048.Call.MeanUs, 38, "one hash of 2,048 bytes, the buffer's creation outside it")
	near(e.Hash2048.Make.MeanUs, 4, "buffer.create + buffer.copy, timed apart")
	near(e.Hash147.Call.P50Us, 9, "147 bytes")
	near(e.Hash73.Call.P90Us, 8, "73 bytes")
	-- Count the frame hash, copies of the key and digest into 73 bytes and the final
	-- hash.
	near(e.Sign147.Call.MeanUs, 9 + 2 + 8, "a signature: two hashes and the two copies between")
	near(e.Sign2048.Call.MeanUs, 38 + 2 + 8, "a 2,048-byte frame's")
	is(hashed[1] == 2048 and hashed[42] == 147 and hashed[83] == 73, true, "each hash over its buffer's size")
	local sign = table.find(hashed, 147, 124)
	is(sign ~= nil and hashed[sign + 1] == 73, true, "a signature hashes the frame, then 73 bytes")
	near(e.Defer.Call.MeanUs, 5 + 2, "Defer: the callback's entry to the xpcall's return (the resume and the xpcall)")
	near(e.Defer.Xpcall.MeanUs, 2, "and the xpcall alone")
	is(e.Defer.Make, nil, "no buffer")
	is(string.find(CallProbe.Line(e.Defer), "xpcall alone 2 us", 1, true) ~= nil, true, "Defer's log line")
	-- Compare single calls and groups of 100 without buffers to the empty function
	-- cost.
	for name, want in { IsResimulating = 0.1, IsResimulating100 = 10, ServerTimeNow = 0.2, ServerTimeNow100 = 20 } do
		is(e[name].Call.N, 40, `{name}: 20 a second for 2 s`)
		near(e[name].Call.MeanUs, want, `{name}: its calls alone`)
		is(e[name].Make, nil, `{name}: no buffer`)
	end
	is(e.IsResimulating.Calls, 1, "one call a timed call")
	is(e.ServerTimeNow100.Calls, 100, "100 calls a timed call")
	is(e.Empty100.Call.N, 40, "Empty100: timed")
	near(e.Empty100.Call.MeanUs, 0, "Empty100: the Lua calls alone (free on this clock)")
	is(
		string.find(CallProbe.Line(e.IsResimulating100), "100 call(s): median 10 us", 1, true) ~= nil,
		true,
		"a call's log line"
	)
	is(hb.fns[1], nil, "no Heartbeat callback left after the engine variants")
	local resim = runService.IsResimulating
	runService.IsResimulating = nil
	local without = CallProbe.Run(CallProbe.EngineVariants(), 2)
	runService.IsResimulating = resim
	for _, name in { "IsResimulating", "IsResimulating100" } do
		local v = without[name]
		is(
			type(v.Absent) == "string" and string.find(v.Absent, "IsResimulating is missing", 1, true) ~= nil,
			true,
			name
		)
		is(v.Call, nil, `{name}: no call figure on an engine without it`)
	end
	is(without.ServerTimeNow100.Call.N, 40, "ServerTimeNow needs no IsResimulating")

	-- Without engine hashing every Hash and Sign variant must give a reason and no
	-- reading.
	local function absentWith(what: string, copy: any?)
		local module = copy or CallProbe
		local got = module.Run(module.EngineVariants(), 2)
		for _, name in { "Hash2048", "Hash147", "Hash73", "Sign147", "Sign2048" } do
			local v = got[name]
			is(
				type(v.Absent) == "string" and string.find(v.Absent, what, 1, true) ~= nil,
				true,
				`{name}: absent, {what}`
			)
			is(v.Call, nil, `{name}: no call figure`)
			is(string.find(module.Line(v), "absent: ", 1, true), 1, `{name}: the log line says why`)
		end
		is(got.Defer.Call.N, 40, "Defer needs no hash")
	end
	local real = encoding
	encoding = nil
	absentWith("EncodingService is missing")
	encoding = real
	-- Imports resolve on load, so load a fresh copy without the enum item.
	probeEnv.Enum = {}
	absentWith(
		"Enum.HashAlgorithm.Blake3 is missing",
		luau.load(fs.readFile(CALLPROBE_PATH), { environment = probeEnv })()
	)
	probeEnv.Enum = { HashAlgorithm = { Blake3 = "Blake3" } }
	encoding = {
		ComputeBufferHash = function()
			return string.rep("ab", 32)
		end,
	}
	absentWith("returned a string")
	encoding = real
end

do
	local now = 0
	-- selene: allow(global_usage) -- a copy of Measure on a clock only the frames move
	local clockEnv = setmetatable({
		os = {
			clock = function()
				return now
			end,
		},
		gcinfo = function()
			return 100 + now
		end,
		game = {
			GetService = function(_self, _name)
				return service()
			end,
		},
		task = task,
	}, { __index = _G })
	local M = luau.load(fs.readFile(MEASURE_PATH), { environment = clockEnv })()
	for _, case in { { 120, 60 }, { 30, 30 } } do
		now = 0
		local drift = M.NewDrift()
		for i = 0, 3 * case[1] - 1 do
			now = i / case[1]
			M.DriftWork(drift)
		end
		is(drift.Still.Calls, case[2], `drift calls at {case[1]} frames a second`)
		is(drift.Alloc.Calls, case[2], `allocating drift calls at {case[1]} frames a second`)
		near(drift.HeapStartKB, 100, "the heap where the work starts")
		near(drift.HeapEndKB, 100 + case[2] / case[1], "the heap where the work stops, read once")
	end
end

print(`test_cpu: {tests} checks passed`)
