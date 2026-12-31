--!strict
-- Runs signal handlers in connection order up to their first yield. A handler can yield
-- or fail without suspending the caller.

local Shapes = require(script.Parent.Shapes)

export type Connection = Shapes.Connection
export type Signal = Shapes.Signal

local ConnectionMethods = {}
ConnectionMethods.__index = ConnectionMethods

function ConnectionMethods.Disconnect(self: any)
	if type(self) ~= "table" then
		error("Signet: call Disconnect with a colon: connection:Disconnect()", 2)
	end
	if not self.Connected then
		return
	end
	self.Connected = false
	local onDisconnect = self._OnDisconnect
	self._OnDisconnect = nil
	if onDisconnect then
		onDisconnect()
	end
end

function ConnectionMethods.Destroy(self: any)
	ConnectionMethods.Disconnect(self)
end

ConnectionMethods.__tostring = function(self: any): string
	return if self.Connected then "Signet.Connection(connected)" else "Signet.Connection(disconnected)"
end

local Connection = {}

function Connection.New(onDisconnect: (() -> ())?): Connection
	local self = setmetatable({ Connected = true, _OnDisconnect = onDisconnect }, ConnectionMethods)
	return (self :: any) :: Connection
end

function Connection.Dead(): Connection
	local self = setmetatable({ Connected = false }, ConnectionMethods)
	return (self :: any) :: Connection
end

local SignalMethods = {}
SignalMethods.__index = SignalMethods

-- A game's __tostring may throw or return an invalid value.
local function text(err: any): string
	if type(err) == "string" then
		return err
	end
	local ok, s = pcall(tostring, err)
	return if ok then s else `(a {type(err)} error that tostring could not format)`
end

local function traceback(message: any): string
	return debug.traceback(text(message), 2)
end

type Entry = { Callback: (...any) -> (), Connection: any }

-- The idle runner is parked. The live runner belongs to the innermost active call to
-- run.
local idle: thread? = nil
local live: thread? = nil
-- Roblox stops resuming a waiting thread when its creator's script is destroyed.
-- Runners can outlive their callers, so a thread owned by the script that starts Signet
-- creates them.
local maker: thread? = nil

-- Only run hands off callbacks. An external resume of a parked runner must leave it
-- idle.
local function step(self: thread, callback: any, report: any, a: any, b: any, ...: any): boolean
	if live ~= self then
		return true
	end
	local ok: boolean, err: any = xpcall(callback, traceback, ...)
	if not ok then
		local reported, problem = pcall(report, a, b, err)
		if not reported then
			warn(`Signet: an error reporter failed ({text(problem)}) reporting: {err}`)
		end
	end
	return live == self
end

-- Reuse a runner only if the callback finishes inside run. A callback that yields ends
-- its thread on return. A callback that starts Signet also retires its runner because
-- Signal.Adopt changes the owner.
local function runner()
	local self, owner = coroutine.running(), maker
	repeat
		idle = self
	until not step(self, coroutine.yield()) or owner ~= maker
end

local function making()
	local body = coroutine.yield()
	while true do
		body = coroutine.yield(coroutine.create(body))
	end
end

local function make(body: (...any) -> ...any): thread
	if maker ~= nil then
		local ok, thread = coroutine.resume(maker, body)
		if ok then
			return thread
		end
	end
	return coroutine.create(body)
end

local function fresh(): thread
	local thread = make(runner)
	coroutine.resume(thread)
	idle = nil
	return thread
end

-- Run the callback until its first yield. On error, call report(a, b, traceback) on the
-- callback's thread.
local function run(callback: any, report: (a: any, b: any, err: string) -> (), a: any, b: any, ...: any)
	local thread = idle or fresh()
	idle = nil
	local outer = live
	live = thread
	if not coroutine.resume(thread, callback, report, a, b, ...) then
		-- Game code closed the parked runner before the callback ran. A fresh runner
		-- can take the call.
		thread = fresh()
		live = thread
		coroutine.resume(thread, callback, report, a, b, ...)
	end
	live = outer
end

-- Callbacks whose results are needed synchronously run through __index so a yield
-- raises inside the protected call.
local sFn: any, sA: any, sB: any, sC: any, sTo: any = nil, nil, nil, nil, nil
local second: any, third: any = nil, nil
local ONE, THREE, READ, LIST, READ_LIST = 1, 2, 3, 4, 5
local YIELD = "attempt to yield across metamethod/C-call boundary"

local gate = setmetatable({}, {
	__index = function(_: any, form: number): any
		local f, a, b, c, to = sFn, sA, sB, sC, sTo
		sFn, sA, sB, sC, sTo = nil, nil, nil, nil, nil
		if form == ONE then
			return f(a)
		elseif form == THREE then
			return f(a, b, c)
		elseif form == LIST then
			return f(a, table.unpack(b, c, to))
		end
		local value, x, y
		if form == READ_LIST then
			value, x, y = f(a, table.unpack(b, c, to))
		else
			value, x, y = f(a, b, c)
		end
		second, third = x, y
		return value
	end,
})

local function sealed(form: number): any
	return gate[form]
end

local function failed(report: ((err: string) -> ())?, _: any, err: string)
	if report ~= nil then
		report(err)
	else
		warn(`Signet: signal handler error: {err}`)
	end
end

function SignalMethods.Connect(self: any, callback: (...any) -> ()): Connection
	assert(type(callback) == "function", "Signet: Connect expects a function")
	local entry: Entry = { Callback = callback, Connection = nil }
	local list: { Entry } = self._List
	table.insert(list, entry)
	local connection = Connection.New(function()
		local index = table.find(self._List, entry)
		if index then
			table.remove(self._List, index)
		end
	end)
	entry.Connection = connection
	return connection
end

function SignalMethods.Fire(self: any, ...: any)
	local list: { Entry } = self._List
	if #list == 0 then
		return
	end
	local snapshot = table.clone(list)
	local report: ((err: string) -> ())? = self._OnError
	for _, entry in snapshot do
		if entry.Connection.Connected then
			run(entry.Callback, failed, report, nil, ...)
		end
	end
end

function SignalMethods.DisconnectAll(self: any)
	local list: { Entry } = self._List
	self._List = {}
	for _, entry in list do
		entry.Connection:Disconnect()
	end
end

function SignalMethods.Count(self: any): number
	return #self._List
end

local Signal = {}
Signal.Connection = Connection
Signal.Run = run
Signal.Make = make

--- Runtime.Start gives subsequent runners to the script that starts Signet.
function Signal.Adopt(): ()
	local thread = coroutine.create(making)
	coroutine.resume(thread)
	maker = thread
	idle = nil
end

--- SignetTest's sim.Wait uses this to tell whether a listener is on Signal's runner
--- thread.
function Signal.IsRunningCallback(): boolean
	return live ~= nil and live == coroutine.running()
end

function Signal.Sealed1(f: any, a: any): (boolean, any)
	sFn, sA = f, a
	return pcall(sealed, ONE)
end

function Signal.Sealed3(f: any, a: any, b: any, c: any): (boolean, any)
	sFn, sA, sB, sC = f, a, b, c
	return pcall(sealed, THREE)
end

function Signal.SealedRead(f: any, a: any, b: any, c: any): (boolean, any, any)
	sFn, sA, sB, sC = f, a, b, c
	local ok, value = pcall(sealed, READ)
	local n = second
	second, third = nil, nil
	return ok, value, n
end

--- Returns a guard's answer, its reason and the function that takes its pass back.
function Signal.SealedGuard(f: any, a: any, b: any, c: any): (boolean, any, any, any)
	sFn, sA, sB, sC = f, a, b, c
	local ok, value = pcall(sealed, READ)
	local why, undo = second, third
	second, third = nil, nil
	return ok, value, why, undo
end

function Signal.SealedGuardList(f: any, a: any, list: { any }, from: number, to: number): (boolean, any, any, any)
	sFn, sA, sB, sC, sTo = f, a, list, from, to
	local ok, value = pcall(sealed, READ_LIST)
	local why, undo = second, third
	second, third = nil, nil
	return ok, value, why, undo
end

function Signal.SealedList(f: any, a: any, list: { any }, from: number, to: number, handler: any): (boolean, any)
	sFn, sA, sB, sC, sTo = f, a, list, from, to
	if handler ~= nil then
		return xpcall(sealed, handler, LIST)
	end
	return pcall(sealed, LIST)
end

--- Match the VM's yield error exactly so a game's error containing the same words keeps
--- its own message.
function Signal.Refusal(err: any, rule: string): any
	if err == YIELD or (type(err) == "string" and string.sub(err, 1, #YIELD + 1) == YIELD .. "\n") then
		return `{rule}: {err}`
	end
	return err
end

Signal.Text = text
Signal.Yield = YIELD

--- Cuts a game's text for a report at 200 bytes. A game may send the report on as JSON,
--- which takes no broken UTF-8, so the cut comes earlier at a byte that is not text.
function Signal.Brief(s: string): string
	local cut = string.sub(s, 1, 200)
	local _, bad = utf8.len(cut)
	return if bad ~= nil then string.sub(cut, 1, bad - 1) else cut
end

--- A server's Malformed strike carries the start of the reader's error.
function Signal.ReadFailure(err: string?): string?
	local why = err and Signal.Refusal(err, "a t.Custom Read must return without yielding")
	return if why then `a t.Custom Read raised: {Signal.Brief(why)}` else nil
end

function Signal.New(onError: ((err: string) -> ())?): Signal
	local self = setmetatable({ _List = {} :: { Entry }, _OnError = onError }, SignalMethods)
	return (self :: any) :: Signal
end

return Signal
