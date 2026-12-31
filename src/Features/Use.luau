--!strict
-- Middleware hooks run in order and only false vetoes a record. Hooks cannot yield, so
-- inbound hooks use a sealed call and outbound hooks run on separate coroutines. Nested
-- calls get fresh contexts.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Raise = require(script.Parent.Parent.Core.Raise)
local Signal = require(script.Parent.Parent.Core.Signal)
local Types = require(script.Parent.Parent.Types)
local Const = require(script.Parent.Parent.Core.Const)
local Log = require(script.Parent.Log)
local Armed = require(script.Parent.Parent.Sched.Armed)
local Options = require(script.Parent.Parent.Schema.Options)

type Middleware = Types.Middleware
type Context = { Event: string, Direction: "In" | "Out", Player: Shapes.PlayerRef?, Bytes: number }
type UseState = {
	Active: boolean,
	Hooks: { Middleware },
	Inbound: { Middleware },
	Outbound: { Middleware },
	Context: Context,
	Depth: number,
	ReleaseOwned: ((thread) -> ())?, -- installed when the stream pool loads
}

local MIDDLEWARE_KEYS = { "Name", "Inbound", "Outbound" }

local Use = {}
-- Outbound hooks cannot yield, so this counter follows the same call chain across
-- runtimes.
local outboundDepth = 0

local describe = Raise.Describe

function Use.Init(rt: Shapes.Runtime): ()
	local state: UseState = {
		Active = false,
		Hooks = {},
		Inbound = {},
		Outbound = {},
		Context = { Event = "", Direction = "In", Player = nil, Bytes = 0 },
		Depth = 0,
		ReleaseOwned = nil,
	}
	(rt :: any)._UseOutbound = false
	rt.Use = state
end

local function validate(middleware: any)
	if type(middleware) ~= "table" then
		error(`Signet: Net.Use expects \{ Name, Inbound?, Outbound? }, got {describe(middleware)}`, 0)
	end
	for key in middleware do
		if type(key) ~= "string" or table.find(MIDDLEWARE_KEYS, key) == nil then
			local suggestion = if type(key) == "string" then Options.DidYouMean(key, MIDDLEWARE_KEYS) else nil
			local hint = if suggestion ~= nil then `did you mean '{suggestion}'? ` else ""
			error(`Signet: Net.Use: unknown middleware key '{tostring(key)}' ({hint}valid: Name, Inbound, Outbound)`, 0)
		end
	end
	if type(middleware.Name) ~= "string" or middleware.Name == "" then
		error(`Signet: Net.Use: Name must be a non-empty string, got {describe(middleware.Name)}`, 0)
	end
	for _, key in { "Inbound", "Outbound" } do
		local hook = middleware[key]
		if hook ~= nil and type(hook) ~= "function" then
			error(`Signet: Net.Use: {middleware.Name}.{key} must be a function, got {describe(hook)}`, 0)
		end
	end
	if middleware.Inbound == nil and middleware.Outbound == nil then
		error(`Signet: Net.Use: {middleware.Name} has neither Inbound nor Outbound`, 0)
	end
end

-- Replace arrays so hooks added during a run only affect later runs.
local function rebuild(rt: Shapes.Runtime, state: UseState)
	local inbound, outbound = {}, {}
	for _, middleware in state.Hooks do
		if middleware.Inbound ~= nil then
			table.insert(inbound, middleware)
		end
		if middleware.Outbound ~= nil then
			table.insert(outbound, middleware)
		end
	end
	-- Gate.OnR caches whether the server has inbound hooks.
	local gate = rt.Realm == "Server" and #inbound + #state.Inbound > 0
	state.Inbound = inbound
	state.Outbound = outbound
	state.Active = #state.Hooks > 0
	(rt :: any)._UseOutbound = #outbound > 0
	if gate then
		Armed.Bump(rt)
	else
		Armed.Open(rt)
	end
end

function Use.Add(rt: Shapes.Runtime, middleware: Types.Middleware): Types.Connection
	validate(middleware)
	local state: UseState = rt.Use
	local entry: Middleware = table.freeze({
		Name = middleware.Name,
		Inbound = middleware.Inbound,
		Outbound = middleware.Outbound,
	})
	local index = #state.Hooks + 1
	for at, existing in state.Hooks do
		if existing.Name == entry.Name then
			index = at
			break
		end
	end
	state.Hooks[index] = entry
	rebuild(rt, state)
	-- A later Use can replace this name. Disconnect only the original registration.
	return Signal.Connection.New(function()
		local at = table.find(state.Hooks, entry)
		if at ~= nil then
			table.remove(state.Hooks, at)
			rebuild(rt, state)
		end
	end)
end

function Use.Active(rt: Shapes.Runtime): boolean
	return rt.Use.Active
end

local function hookError(err: any): string
	return debug.traceback(if type(err) == "string" then err else `hook raised {type(err)}`, 2)
end

local function runOutbound(hook: any, ...: any): (boolean, any)
	-- An uncaught error object can make coroutine.resume call tostring. Catch the error
	-- on the hook's own thread.
	return xpcall(hook, hookError, ...)
end

-- Run each hook separately so a yield can release its scratch space and close the
-- coroutine without suspending Fire.
local function callOutbound(state: UseState, hook: any, context: Context, ...: any): (boolean, any)
	local co = coroutine.create(runOutbound)
	local resumed, ok, verdict = coroutine.resume(co, hook, context, ...)
	if coroutine.status(co) ~= "dead" then
		coroutine.close(co)
		if state.ReleaseOwned ~= nil then
			state.ReleaseOwned(co)
		end
		return false, "outbound hooks must not yield (they run inside Fire, between encode and send)"
	end
	if not resumed then
		return false, if type(ok) == "string" then ok else `hook raised {type(ok)}`
	end
	return ok, verdict
end

local function run(
	rt: Shapes.Runtime,
	hooks: { Middleware },
	direction: "In" | "Out",
	ms: Shapes.MemberState,
	player: Shapes.PlayerRef?,
	bytes: number,
	list: { any }?,
	from: number,
	to: number,
	...: any
): boolean
	local state: UseState = rt.Use
	local context: Context
	if state.Depth == 0 then
		context = state.Context
		context.Event = ms.FullName
		context.Direction = direction
		context.Player = player
		context.Bytes = bytes
	else
		context = { Event = ms.FullName, Direction = direction, Player = player, Bytes = bytes }
	end
	state.Depth += 1
	local allowed = true
	for _, middleware in hooks do
		local ok, verdict
		if direction == "In" then
			ok, verdict = Signal.SealedList(middleware.Inbound, context, list :: { any }, from, to, hookError)
			if not ok then
				verdict = Signal.Refusal(
					verdict,
					"inbound hooks must not yield (they run inside the receive, before the guards)"
				)
			end
		else
			ok, verdict = callOutbound(state, middleware.Outbound, context, ...)
		end
		if not ok then
			Log.Throttled(
				rt,
				`LISTENER_ERROR:Use:{middleware.Name}`,
				"LISTENER_ERROR",
				"Error",
				`Signet: Net.Use middleware '{middleware.Name}' failed on {ms.FullName} ({direction}): {verdict}`,
				ms.FullName,
				player
			)
		elseif verdict == false then
			allowed = false
			break
		end
	end
	state.Depth -= 1
	if state.Depth == 0 then
		-- The shared context must not retain a departed player.
		context.Player = nil
	end
	return allowed
end

function Use.Inbound(
	rt: Shapes.Runtime,
	ms: Shapes.MemberState,
	player: Shapes.PlayerRef?,
	bytes: number,
	list: { any },
	from: number,
	to: number
): boolean
	local state: UseState = rt.Use
	if #state.Inbound == 0 then
		return true
	end
	return run(rt, state.Inbound, "In", ms, player, bytes, list, from, to)
end

function Use.Outbound(
	rt: Shapes.Runtime,
	ms: Shapes.MemberState,
	player: Shapes.PlayerRef?,
	bytes: number,
	...: any
): boolean
	local state: UseState = rt.Use
	if #state.Outbound == 0 then
		return true
	end
	if outboundDepth >= Const.Wire.SendDepth then
		Log.Throttled(
			rt,
			`LISTENER_ERROR:Use:{ms.FullName}:depth`,
			"LISTENER_ERROR",
			"Error",
			`Signet: Net.Use outbound sends nested more than {Const.Wire.SendDepth} deep on {ms.FullName}`,
			ms.FullName,
			player
		)
		return false
	end
	outboundDepth += 1
	local allowed = run(rt, state.Outbound, "Out", ms, player, bytes, nil, 0, 0, ...)
	outboundDepth -= 1
	return allowed
end

return Use
