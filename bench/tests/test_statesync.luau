-- Checks how the crowd age sampler weights frames at different render rates and across
-- hitches.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local makeHost = require("../../lune/test-host")
local host = makeHost({ RequireJest = false })

local now = 0
local render: ((number) -> ())? = nil
local RunService = {
	RenderStepped = {
		Connect = function(_, fn)
			render = fn
			return {
				Disconnect = function()
					render = nil
				end,
			}
		end,
	},
}
local stubs = {
	Latency = {
		MAX_CLIENT_FPS = 240,
		Now = function()
			return now
		end,
	},
}
local loaded = {}
local function load(name, path)
	if stubs[name] then
		return stubs[name]
	end
	if loaded[name] then
		return loaded[name]
	end
	-- selene: allow(global_usage) -- standalone benchmark-module loader, mirroring the Lune host
	local env = setmetatable({
		script = { Parent = setmetatable({}, {
			__index = function(_, k)
				return k
			end,
		}) },
		require = load,
		game = {
			GetService = function(_, service)
				assert(service == "RunService", service)
				return RunService
			end,
		},
		os = setmetatable({
			clock = function()
				return now
			end,
		}, { __index = os }),
		Random = host.Globals.Random,
		Vector3 = host.Globals.Vector3,
		typeof = host.Globals.typeof,
	}, { __index = _G })
	loaded[name] = luau.load(fs.readFile(path or ("bench/src/Shared/" .. name .. ".luau")), { environment = env })()
	return loaded[name]
end
local StateSync = load("StateSync", process.args[1])

local tests = 0
local function near(a: number, b: number, tol: number, what: string)
	assert(math.abs(a - b) <= tol, `{what}: {a} ~= {b} (tolerance {tol})`)
	tests += 1
end
local function is(a: any, b: any, what: string)
	assert(a == b, `{what}: {a} ~= {b}`)
	tests += 1
end

local ENTITIES = 4
local SEND_HZ = 30

-- Start sends at server time zero at SEND_HZ. Deliver each on the first frame starting
-- at least one 60 Hz frame later.
local function window(fps: number, seconds: number, work: (number, boolean) -> number)
	local config = { CrowdEntities = ENTITIES, Duration = seconds }
	local c = StateSync.NewClient(config)
	StateSync.Reset(c, "Crowd", config)
	local sends = math.floor(seconds * SEND_HZ) + 2
	local times = buffer.create(sends * 8)
	for k = 1, sends do
		buffer.writef64(times, (k - 1) * 8, (k - 1) / SEND_HZ)
	end
	now = 0
	StateSync.Start(c, 1)
	assert(render, "the sampler connects to RenderStepped")
	local held, last = 0, nil
	local renders: { { t: number, held: number } } = {}
	local frames = math.floor(seconds * fps)
	for i = 1, frames do
		local start = i / fps
		local delivered = false
		local due = math.floor((start - 1 / 60) * SEND_HZ + 1e-9) + 1
		if due > held and due <= sends then
			for k = held + 1, due do
				for id = 1, ENTITIES do
					StateSync.Crowd(c, { id = id, seq = k, pos = host.Globals.Vector3.new(0, 0, 0), yaw = 0 }, true)
				end
			end
			held, delivered = due, true
		end
		now = start + work(i, delivered)
		local dt = if last then now - last else 1 / fps
		last = now
		table.insert(renders, { t = now, held = held });
		(render :: any)(dt)
	end
	StateSync.Stop(c)
	local out = StateSync.Finish(c, { Kind = "Crowd", LastSeq = sends, FirstSeq = 1, Times = times })
	local area, span = 0, 0
	for f = 1, #renders - 1 do
		local r = renders[f]
		local shown = renders[f + 1].t - r.t
		local age = if r.held > 0 then (r.t - (r.held - 1) / SEND_HZ) * 1000 else r.t * 1000
		area += age * shown
		span += shown
	end
	return out, frames, area / span
end

local function steady(_: number, _: boolean): number
	return 0.0005
end
-- Model 5 ms of decode work before RenderStepped and shorten the next frame by 5 ms.
local function heavy(_: number, delivered: boolean): number
	return if delivered then 0.0055 else 0.0005
end

-- At a steady 60 FPS the mean across all frames must match the mean over time.
local light, lightFrames, lightUniform = window(60, 10, steady)
is(light.Frames, lightFrames, "steady 60 FPS: every frame sampled")
near(light.AgeMeanMs, lightUniform, 0.05, "steady 60 FPS: mean is time-uniform")

local busy, busyFrames, busyUniform = window(60, 10, heavy)
is(busy.Frames, busyFrames, "costly frames: every frame sampled, whatever the load")
near(busy.AgeMeanMs, busyUniform, 0.05, "costly frames: mean is time-uniform")
assert(
	busy.AgeMeanMs > light.AgeMeanMs,
	`the costlier library must not read fresher ({busy.AgeMeanMs} vs {light.AgeMeanMs})`
)
assert(
	busy.AgeP50Ms >= light.AgeP50Ms,
	`p50 must not favour the costlier library ({busy.AgeP50Ms} vs {light.AgeP50Ms})`
)
is(busy.AgeP50Ms, 34, "costly frames: weighted p50 (bin upper edge)")
tests += 2

-- At 240 FPS four frames share one 60 Hz interval. Weight each by its duration.
local fast, fastFrames, fastUniform = window(240, 5, steady)
is(fast.Frames, fastFrames, "240 FPS: every frame sampled")
near(fast.AgeMeanMs, fastUniform, 0.05, "240 FPS: mean is time-uniform")

-- A hitch every seventh frame checks that weights follow time on screen.
local hitchy, hitchyFrames, hitchyUniform = window(60, 10, function(i: number, delivered: boolean): number
	return (if i % 7 == 0 then 0.012 else 0.0005) + (if delivered then 0.002 else 0)
end)
is(hitchy.Frames, hitchyFrames, "hitches: every frame sampled")
near(hitchy.AgeMeanMs, hitchyUniform, 0.05, "hitches: mean is time-uniform")

local unlocked, unlockedFrames, unlockedUniform = window(400, 3, steady)
is(unlocked.Frames, unlockedFrames, "400 FPS: every frame sampled (the buffers grew)")
near(unlocked.AgeMeanMs, unlockedUniform, 0.05, "400 FPS: mean is time-uniform")

print(`statesync: {tests} checks passed`)
