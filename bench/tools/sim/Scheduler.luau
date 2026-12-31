--!nocheck
-- Advances the simulator's task queues on a virtual clock shared by the server and
-- clients.

local Scheduler = {}

Scheduler.now = 0
Scheduler.frame = 0
Scheduler.errors = 0
Scheduler.errorLog = {} :: { string }
Scheduler.onError = nil :: ((string) -> ())?

local timers: { { time: number, seq: number, thread: thread, args: { any }?, wait: number?, owner: string? } } = {}
local deferred: { { thread: thread, args: { any } } } = {}
local cancelled = setmetatable({}, { __mode = "k" })
local seq = 0

local function report(thread: thread, err: any)
	Scheduler.errors += 1
	local msg = debug.traceback(thread, tostring(err))
	if #Scheduler.errorLog < 400 then
		table.insert(Scheduler.errorLog, msg)
	end
	if Scheduler.onError then
		Scheduler.onError(msg)
	end
end

function Scheduler.resume(thread: thread, ...: any)
	if cancelled[thread] then
		return
	end
	local status = coroutine.status(thread)
	if status ~= "suspended" then
		return
	end
	local ok, err = coroutine.resume(thread, ...)
	if not ok then
		report(thread, err)
	end
end

local function toThread(f: any): thread
	if type(f) == "function" then
		return coroutine.create(f)
	end
	return f
end

function Scheduler.spawn(f: any, ...: any): thread
	local thread = toThread(f)
	Scheduler.resume(thread, ...)
	return thread
end

function Scheduler.defer(f: any, ...: any): thread
	local thread = toThread(f)
	table.insert(deferred, { thread = thread, args = table.pack(...) })
	return thread
end

local function addTimer(t: number, thread: thread, args: { any }?, waitStart: number?, owner: string?)
	seq += 1
	table.insert(timers, {
		time = Scheduler.now + math.max(t, 0),
		seq = seq,
		thread = thread,
		args = args,
		wait = waitStart,
		owner = owner,
	})
end

function Scheduler.delay(t: number?, f: any, ...: any): thread
	local thread = toThread(f)
	addTimer(t or 0, thread, table.pack(...))
	return thread
end

function Scheduler.wait(t: number?): number
	local thread = coroutine.running()
	local start = Scheduler.now
	addTimer(t or 0, thread, nil, start)
	coroutine.yield()
	return Scheduler.now - start
end

Scheduler.dropTimers = {} :: { [string]: boolean }
Scheduler.droppedTimers = 0

local function delayFor(owner: string, t: number?, f: any, ...: any): thread
	local thread = toThread(f)
	addTimer(t or 0, thread, table.pack(...), nil, owner)
	return thread
end

local function waitFor(owner: string, t: number?): number
	local thread = coroutine.running()
	local start = Scheduler.now
	addTimer(t or 0, thread, nil, start, owner)
	coroutine.yield()
	return Scheduler.now - start
end

function Scheduler.cancel(thread: thread)
	cancelled[thread] = true
	pcall(coroutine.close, thread)
end

-- Label simulator waits such as WaitForChild with the world that owns them.
Scheduler.delayFor = delayFor

--- Remove and close the timer thread so a cancelled WaitForChild cannot retain a
--- destroyed Instance.
function Scheduler.dropTimer(thread: thread)
	for i, t in timers do
		if t.thread == thread then
			table.remove(timers, i)
			break
		end
	end
	Scheduler.cancel(thread)
end

function Scheduler.dropOwner(owner: string)
	Scheduler.dropTimers[owner] = true
	local keep = {}
	for _, t in timers do
		if t.owner == owner then
			Scheduler.cancel(t.thread)
		else
			table.insert(keep, t)
		end
	end
	timers = keep
end

-- Within a frame, real elapsed time keeps CPU measurements meaningful. Between frames,
-- increase the clock offset as needed to advance by at least the virtual frame time.
Scheduler.clockOffset = 0
Scheduler.steps = false
local lastFrameClock: number? = nil
local reads = 0

function Scheduler.clock(): number
	if Scheduler.steps then
		reads += 1
		return reads * 1e-6 + Scheduler.clockOffset
	end
	return os.clock() + Scheduler.clockOffset
end

--- Only the frame loop advances virtual time.
function Scheduler.step(dt: number)
	Scheduler.now += dt
	local c = Scheduler.clock()
	if lastFrameClock ~= nil then
		local target = lastFrameClock + dt
		if c < target then
			Scheduler.clockOffset += target - c
			c = target
		end
	end
	lastFrameClock = c
end

--- Resume due timers at least one frame after scheduling. The optional owner filter
--- lets --studio-frame resume server timers at a different point.
function Scheduler.runTimers(only: ((owner: string?) -> boolean)?)
	if #timers == 0 then
		return
	end
	local due = {}
	local keep = {}
	for _, t in timers do
		if t.time <= Scheduler.now + 1e-9 and (only == nil or only(t.owner)) then
			table.insert(due, t)
		else
			table.insert(keep, t)
		end
	end
	timers = keep
	table.sort(due, function(a, b)
		if a.time == b.time then
			return a.seq < b.seq
		end
		return a.time < b.time
	end)
	for _, t in due do
		if t.owner and Scheduler.dropTimers[t.owner] then
			Scheduler.droppedTimers += 1
			Scheduler.cancel(t.thread)
			continue
		end
		if t.wait then
			Scheduler.resume(t.thread, Scheduler.now - t.wait)
		elseif t.args then
			Scheduler.resume(t.thread, table.unpack(t.args, 1, t.args.n))
		else
			Scheduler.resume(t.thread)
		end
	end
end

function Scheduler.runDeferred()
	local guard = 0
	while #deferred > 0 and guard < 200000 do
		guard += 1
		local item = table.remove(deferred, 1)
		Scheduler.resume(item.thread, table.unpack(item.args, 1, item.args.n))
	end
end

function Scheduler.pending(): number
	return #timers + #deferred
end

-- The simulator binds Roblox task operations to this scheduler.
Scheduler.task = table.freeze({
	spawn = Scheduler.spawn,
	defer = Scheduler.defer,
	delay = Scheduler.delay,
	wait = Scheduler.wait,
	cancel = Scheduler.cancel,
	-- Libraries probe for an Actor with pcall. The simulator has none, so desynchronize
	-- raises and synchronize does nothing as in the main VM.
	synchronize = function() end,
	desynchronize = function()
		error("task.desynchronize can only be called from a script that is a descendant of an Actor", 2)
	end,
})

--- Label this world's timers with their owner so they can be dropped together.
function Scheduler.taskFor(owner: string)
	local lib = table.clone(Scheduler.task)
	lib.delay = function(t: number?, f: any, ...: any): thread
		return delayFor(owner, t, f, ...)
	end
	lib.wait = function(t: number?): number
		return waitFor(owner, t)
	end
	return table.freeze(lib)
end

return Scheduler
