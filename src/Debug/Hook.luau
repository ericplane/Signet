--!strict
-- Net.Debug.Trace matches member names against globs and renders values for
-- subscribers. A failing subscriber cannot interrupt networking.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Log = require(script.Parent.Parent.Features.Log)
local Signal = require(script.Parent.Parent.Core.Signal)
local Armed = require(script.Parent.Parent.Sched.Armed)

export type TapFn = (
	dir: "In" | "Out",
	player: Shapes.PlayerRef?,
	ms: Shapes.MemberState,
	lane: Shapes.Lane,
	bytes: number,
	...any
) -> ()

type DebugState = {
	Tap: TapFn?,
	_Subscribers: { TapFn }?,
}

local RENDER_DEPTH = 8
local RENDER_NODES = 256

local Hook = {}

local function debugState(rt: Shapes.Runtime): DebugState
	return rt.Debug
end

function Hook.Init(rt: Shapes.Runtime): ()
	if rt.Debug == nil then
		rt.Debug = { Tap = nil }
	end
	local state = debugState(rt)
	if state._Subscribers == nil then
		state._Subscribers = {}
	end
end

local function tapFailed(rt: Shapes.Runtime, name: string, err: string)
	Log.Throttled(
		rt,
		"DEBUG_HOOK_ERROR:Tap",
		"DEBUG_HOOK_ERROR",
		"Warn",
		`Signet: a debug tap subscriber failed on {name}: {err}`,
		name
	)
end

local function rebuildTap(rt: Shapes.Runtime)
	local state = debugState(rt)
	local subscribers = state._Subscribers :: { TapFn }
	Armed.Bump(rt)
	if #subscribers == 0 then
		state.Tap = nil
		return
	end
	-- Each subscriber gets its own runner and the list stays frozen during dispatch. A
	-- disconnect or yield cannot interrupt other subscribers.
	local list = table.freeze(table.clone(subscribers))
	state.Tap = function(dir, player, ms, lane, bytes, ...)
		for _, fn in list do
			Signal.Run(fn, tapFailed, rt, ms.FullName, dir, player, ms, lane, bytes, ...)
		end
	end
end

function Hook.Subscribe(rt: Shapes.Runtime, fn: TapFn): Shapes.Disconnect
	Hook.Init(rt)
	local subscribers = debugState(rt)._Subscribers :: { TapFn }
	table.insert(subscribers, fn)
	rebuildTap(rt)
	local connected = true
	return function()
		if not connected then
			return
		end
		connected = false
		local index = table.find(subscribers, fn)
		if index ~= nil then
			table.remove(subscribers, index)
		end
		rebuildTap(rt)
	end
end

function Hook.Tap(rt: Shapes.Runtime): TapFn?
	local state: DebugState? = rt.Debug
	return if state ~= nil then state.Tap else nil
end

local function renderInto(value: any, depth: number, budget: { number }, seen: { [any]: boolean }): any
	local kind = typeof(value)
	if value == nil or kind == "boolean" or kind == "number" or kind == "string" or kind == "buffer" then
		return value
	elseif kind == "Instance" then
		local ok, path = pcall(function()
			return (value :: Instance):GetFullName()
		end)
		return `{(value :: Instance).ClassName}:{if ok then path else "?"}`
	elseif kind ~= "table" then
		return tostring(value)
	elseif seen[value] then
		return "<cycle>"
	elseif depth >= RENDER_DEPTH or budget[1] <= 0 then
		return "<...>"
	end
	seen[value] = true
	local out = {}
	for key, item in value do
		budget[1] -= 1
		if budget[1] < 0 then
			break
		end
		local keyKind = type(key)
		local outKey = if keyKind == "string" or keyKind == "number" then key else tostring(key)
		out[outKey] = renderInto(item, depth + 1, budget, seen)
	end
	seen[value] = nil
	return out
end

function Hook.Render(value: any): any
	return renderInto(value, 0, { RENDER_NODES }, {})
end

function Hook.Glob(pattern: string): (name: string) -> boolean
	local escaped = string.gsub(pattern, "[%^%$%(%)%%%.%[%]%+%-]", "%%%0")
	local luaPattern = "^" .. string.gsub(string.gsub(escaped, "%*", ".*"), "%?", ".") .. "$"
	return function(name: string): boolean
		return string.find(name, luaPattern) ~= nil
	end
end

return Hook
