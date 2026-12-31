--!optimize 2
--!strict
-- An event handler starts with 40 stack slots. Reading a frame needs about 160, so the
-- stack would move two or three times to blocks over 1 KB. Each VM reuses one receiver
-- thread to keep that space.

local Signal = require(script.Parent.Signal)

type Run = { Owner: { [string]: any }, Arg: any, Thread: thread? }

-- Fresh names the outermost handler on the kept thread. Only that handler may call game
-- code directly, after setting Left. If the call yields or fails, the remote's own
-- thread runs Left to finish the work. Nil means there is nothing left to do.
-- Turn numbers the outermost handlers, so Dispatch can tell a run that never ended.
-- Open is the outermost handler until it returns. Nested calls run on its thread. The
-- engine stops a script that runs too long, and every handler due in that cycle with
-- it. A handler stopped with its frame leaves Open set with nothing running.
local Kept = {
	Fresh = nil :: any,
	Left = nil :: ((co: thread, ok: boolean, err: any) -> ())?,
	Turn = 0,
	Open = nil :: Run?,
}

local resume, yield = coroutine.resume, coroutine.yield

local PARKED = table.freeze({})
local kept: thread? = nil
local entered = false -- handler started on the kept thread

local function enter(fn: (...any) -> (), ...: any)
	if Kept.Open ~= nil then -- otherwise game code resumed the parked thread
		entered = true
		Kept.Fresh = fn
		fn(...)
	end
end

-- The parked thread retains nothing from the last call.
local function body()
	local self = coroutine.running()
	repeat
		enter(yield(PARKED))
	until kept ~= self -- a wait left this thread in use
end

--- Runtime.Start discards the previous thread so Signal.Adopt can give the next one to
--- the script that starts Signet.
function Kept.Drop(): ()
	kept = nil
end

--- Returns true while the open handler runs. A stopped one lost its frame, so its owner
--- gets to clean up through Cut.
function Kept.Check(): boolean
	local run = Kept.Open
	if run == nil then
		return false
	end
	local co = run.Thread
	local status = if co ~= nil then coroutine.status(co) else "dead"
	if status == "normal" or status == "running" then
		return true
	end
	Kept.Open, Kept.Left = nil, nil
	local cut: ((arg: any) -> ())? = run.Owner.Cut
	if cut ~= nil then
		cut(run.Arg)
	end
	return false
end

--- Runs owner[name](arg, ...) on the kept thread. Looking up the handler on each call
--- saves a wrapper call and still picks up replacements. With the resume, this frame
--- just fits 40 slots. It opens its own MicroProfiler label for Studio, because the
--- engine could stop a wrapper before Open is set.
function Kept.Handler(owner: { [string]: any }, name: string, arg: any, labelled: boolean?): (...any) -> ()
	local mine: Run = { Owner = owner, Arg = arg, Thread = nil }
	return function(...: any)
		local fn = owner[name]
		if Kept.Open ~= nil and Kept.Check() then
			Kept.Fresh = nil
			fn(arg, ...)
			return
		end
		Kept.Open, entered = mine, false
		Kept.Turn += 1
		local co = kept
		if co == nil then
			co = Signal.Make(body)
			resume(co)
			kept = co
		end
		mine.Thread = co
		if labelled then
			debug.profilebegin("Signet:recv")
		end
		local ok, mark = resume(co :: thread, fn, arg, ...)
		if labelled then
			debug.profileend()
		end
		Kept.Fresh = nil
		if mark == PARKED then
			Kept.Open = nil
			return
		end
		kept, mine.Thread = nil, nil
		local left = Kept.Left
		Kept.Left = nil
		if left == nil and not ok and entered then
			error(mark, 0) -- still open
		end
		mine.Thread = coroutine.running()
		if left ~= nil then
			left(co :: thread, ok, mark)
		elseif not ok then
			fn(arg, ...) -- closed before the handler ran
		end
		Kept.Open = nil
	end
end

return Kept
