--!strict
-- Log sinks share a VM but each runtime throttles its own messages. Frozen records keep
-- one sink from changing what another receives.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Types = require(script.Parent.Parent.Types)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Env = require(script.Parent.Parent.Core.Env)
local Signal = require(script.Parent.Parent.Core.Signal)

type Sink = (record: Types.LogRecord) -> ()

type Throttle = {
	Last: { [string]: number },
	Keys: number,
	WindowStart: number,
	WindowCount: number,
}

-- A long-running server sees many players. Above this key count, sweep keys older than
-- one throttle window.
local THROTTLE_SWEEP_AT = 1024
local PER_KEY_SECONDS = 1 / Defaults.Caps.LogPerKeyPerSecond
local GLOBAL_PER_SECOND = Defaults.Caps.LogGlobalPerSecond

local Log = {}

local sinks: { Sink } = {}
local onceKeys: { [string]: boolean } = {}
local runtimeOnce: { [any]: { [string]: boolean } } = setmetatable({}, { __mode = "k" }) :: any
local vmThrottle: Throttle = { Last = {}, Keys = 0, WindowStart = -math.huge, WindowCount = 0 }
local runtimeThrottles: { [any]: Throttle } = setmetatable({}, { __mode = "k" }) :: any
local sinkFailing = false
-- Signet suppresses its own output while any sink with Replace is connected.
local replacing = 0

local function now(rt: Shapes.Runtime?): number
	if rt ~= nil and rt.Clock ~= nil then
		return rt.Clock.Now()
	end
	return os.clock()
end

local function prefixed(message: string): string
	if string.sub(message, 1, #Const.Prefix) == Const.Prefix then
		return message
	end
	return Const.Prefix .. message
end

local function defaultSink(record: Types.LogRecord, studio: boolean)
	if record.Level == "Info" then
		if studio then
			print(record.Message)
		end
	else
		warn(record.Message)
	end
end

-- Logging a sink's own error could recurse. Report only the first failure in a streak.
local function sinkFailed(_: any, _: any, err: string)
	if not sinkFailing then
		sinkFailing = true
		warn(`{Const.Prefix}a Net.OnLog sink failed: {err}`)
		sinkFailing = false
	end
end

local function dispatch(record: Types.LogRecord, studio: boolean)
	if replacing == 0 then
		defaultSink(record, studio)
	end
	if #sinks == 0 then
		return
	end
	-- A sink can disconnect itself or another sink, so take a snapshot before dispatch.
	-- Signal.Run lets a yielding sink continue on its own thread.
	for _, sink in table.clone(sinks) do
		Signal.Run(sink, sinkFailed, nil, nil, record)
	end
end

function Log.Emit(
	rt: Shapes.Runtime?,
	code: Types.LogCode,
	level: Types.LogLevel,
	message: string,
	event: string?,
	player: Shapes.PlayerRef?
): ()
	local record: Types.LogRecord = table.freeze({
		Code = code,
		Level = level,
		Message = prefixed(message),
		Event = event,
		Player = player,
		Realm = if rt ~= nil then rt.Realm else Env.Realm(),
		At = now(rt),
	})
	dispatch(record, Log.Studio(rt))
end

local function throttleFor(rt: Shapes.Runtime?): Throttle
	if rt == nil then
		return vmThrottle
	end
	local throttle = runtimeThrottles[rt]
	if throttle == nil then
		throttle = { Last = {}, Keys = 0, WindowStart = -math.huge, WindowCount = 0 }
		runtimeThrottles[rt] = throttle
	end
	return throttle
end

local function sweep(throttle: Throttle, t: number)
	local kept = 0
	for key, at in throttle.Last do
		if t - at >= PER_KEY_SECONDS then
			throttle.Last[key] = nil
		else
			kept += 1
		end
	end
	throttle.Keys = kept
end

function Log.Throttled(
	rt: Shapes.Runtime?,
	key: string,
	code: Types.LogCode,
	level: Types.LogLevel,
	message: string,
	event: string?,
	player: Shapes.PlayerRef?
): ()
	local throttle = throttleFor(rt)
	local t = now(rt)
	local last = throttle.Last[key]
	if last ~= nil and t - last < PER_KEY_SECONDS then
		return
	end
	if t - throttle.WindowStart >= 1 then
		throttle.WindowStart = t
		throttle.WindowCount = 0
	end
	if throttle.WindowCount >= GLOBAL_PER_SECOND then
		return
	end
	throttle.WindowCount += 1
	if last == nil then
		throttle.Keys += 1
		if throttle.Keys > THROTTLE_SWEEP_AT then
			sweep(throttle, t)
			throttle.Keys += 1
		end
	end
	throttle.Last[key] = t
	Log.Emit(rt, code, level, message, event, player)
end

function Log.Once(rt: Shapes.Runtime?, key: string, code: Types.LogCode, level: Types.LogLevel, message: string): ()
	if onceKeys[key] then
		return
	end
	onceKeys[key] = true
	Log.Emit(rt, code, level, message)
end

--- Reports once per runtime, even when several share a VM.
function Log.OncePer(
	rt: Shapes.Runtime,
	key: string,
	code: Types.LogCode,
	level: Types.LogLevel,
	message: string,
	event: string?,
	player: Shapes.PlayerRef?
): ()
	local keys = runtimeOnce[rt]
	if keys == nil then
		keys = {}
		runtimeOnce[rt] = keys
	end
	if keys[key] then
		return
	end
	keys[key] = true
	Log.Emit(rt, code, level, message, event, player)
end

function Log.OnLog(sink: (record: Types.LogRecord) -> (), replace: boolean?): Types.Connection
	assert(type(sink) == "function", "Signet: Net.OnLog expects a function")
	table.insert(sinks, sink)
	if replace then
		replacing += 1
	end
	-- Disconnect clears the callback, so it runs only once.
	return Signal.Connection.New(function()
		local index = table.find(sinks, sink)
		if index ~= nil then
			table.remove(sinks, index)
		end
		if replace then
			replacing -= 1
		end
	end)
end

function Log.Reset(): ()
	table.clear(sinks)
	replacing = 0
	table.clear(onceKeys)
	table.clear(runtimeOnce)
	table.clear(runtimeThrottles)
	vmThrottle = { Last = {}, Keys = 0, WindowStart = -math.huge, WindowCount = 0 }
end

function Log.Studio(rt: Shapes.Runtime?): boolean
	if rt ~= nil then
		return rt.Studio == true
	end
	return Env.IsStudio()
end

return Log
