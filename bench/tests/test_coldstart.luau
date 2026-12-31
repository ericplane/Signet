-- Check that ColdStart defers one parked thread per signal each frame. A stall that
-- ends a thread must trigger replacement next frame. Check each callback's ordinary
-- work too.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local PATH = process.args[1] or "bench/src/Adapters/ColdStart.luau"
local SIGNALS = { "PreSimulation", "Stepped", "PostSimulation", "Heartbeat" }

local tests = 0
local function is(got: any, want: any, what: string)
	tests += 1
	if got ~= want then
		error(`{what}: expected {tostring(want)}, got {tostring(got)}`, 2)
	end
end

-- Run deferred threads in order after the signal callbacks. Model a timeout by ending a
-- thread after a stall or delaying its next turn.
local function world()
	local callbacks: { [string]: { () -> () } } = {}
	local queue: { thread } = {}
	local w = { errors = 0, resumes = 0, threads = 0, clockReads = 0, callbacks = callbacks, queue = queue }
	local runService = {}
	for _, name in SIGNALS do
		callbacks[name] = {}
		runService[name] = {
			Connect = function(_self, fn)
				table.insert(callbacks[name], fn)
				return {}
			end,
		}
	end
	-- selene: allow(global_usage) -- standalone adapter loader, as bench/tests/test_epochs.luau
	local env = setmetatable({
		game = {
			GetService = function(_self, name)
				assert(name == "RunService", name)
				return runService
			end,
		},
		task = {
			defer = function(th)
				table.insert(queue, th)
			end,
		},
		os = {
			clock = function()
				w.clockReads += 1
				return w.clockReads / 60
			end,
		},
	}, { __index = _G })
	local adapter = luau.load(fs.readFile(PATH), { debugName = PATH, environment = env :: any })()
	adapter.Server({})
	local seen: { [thread]: boolean } = {}
	local late: { thread } = {}
	local function run(batch: { thread }, what: string?)
		for _, th in batch do
			if not seen[th] then
				seen[th] = true
				w.threads += 1
			end
			if coroutine.status(th) ~= "suspended" then
				w.errors += 1 -- the engine logs "cannot resume non-suspended coroutine"
			elseif what == "end" then
				what = nil
				coroutine.close(th)
			else
				w.resumes += 1
				assert(coroutine.resume(th))
			end
		end
	end
	-- The "end" action terminates the first deferred thread. The "hold" action delays
	-- the signal's threads until after the next frame.
	function w.frame(act: ((signal: string) -> string?)?)
		local held = late
		late = {}
		for _, name in SIGNALS do
			for _, fn in callbacks[name] do
				fn()
			end
			local what = act and act(name)
			local batch = table.clone(queue)
			table.clear(queue)
			if what == "hold" then
				table.move(batch, 1, #batch, #late + 1, late)
			else
				run(batch, what)
			end
		end
		run(held)
	end
	return w
end

do
	local w = world()
	for _ = 1, 60 do
		w.frame()
	end
	is(w.threads, 4, "a thread per signal")
	is(w.resumes, 240, "each resumed once a frame")
	is(w.errors, 0, "no resume of a thread that is not parked")
end

do
	local w = world()
	for frame = 1, 60 do
		w.frame(if frame == 10
			then function(signal)
				return if signal == "PostSimulation" then "end" else nil
			end
			else nil)
	end
	is(w.errors, 0, "an ended thread is never deferred again")
	is(w.threads, 5, "the ended thread replaced once")
	is(w.resumes, 239, "every other deferral resumed")
end

do
	local w = world()
	for frame = 1, 60 do
		w.frame(if frame == 10
			then function(signal)
				return if signal == "Heartbeat" then "hold" else nil
			end
			else nil)
	end
	is(w.errors, 0, "a thread that runs late is resumed, not reported")
	is(w.threads, 5, "a thread that has not run by its signal's next frame is replaced")
	is(w.resumes, 240, "the late thread still runs once")
end

-- Each step reads the clock once per call.
do
	local w = world()
	for _, name in SIGNALS do
		local before = w.clockReads
		is(#w.callbacks[name], 1, `{name}: one callback`)
		w.callbacks[name][1]()
		is(
			w.clockReads - before,
			1,
			`{name}: the steps are done when its callback returns, ahead of the next library's`
		)
	end
	w = world()
	for _ = 1, 60 do
		w.frame()
	end
	is(w.clockReads, 240, "the steps run once a frame on each signal")
end

do
	local w = world()
	local callback = w.callbacks.Heartbeat[1]
	local thread: thread? = nil
	local function run(frames: number): number
		local before = gcinfo()
		for _ = 1, frames do
			callback()
			thread = table.remove(w.queue)
			coroutine.resume(thread :: thread)
		end
		return gcinfo() - before
	end
	run(100)
	is(run(20_000), 0, "a frame allocates nothing")
end

print(`test_coldstart: {tests} checks passed`)
