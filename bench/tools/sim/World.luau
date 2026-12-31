--!nocheck
-- Provides the services, globals and ModuleScript loader for one simulated peer.

local luau = require("@lune/luau")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")

local Scheduler = require("./Scheduler")
local Signal = require("./Signal")
local Instances = require("./Instances")

local World = {}

local REPLICATED = {
	ReplicatedStorage = true,
	ReplicatedFirst = true,
	Workspace = true,
	StarterPlayer = true,
	StarterGui = true,
	Lighting = true,
	StarterPack = true,
}
World.REPLICATED = REPLICATED

local SERVICE_CLASS = {
	Workspace = "Workspace",
}

-- Courier sends Instance fields as InstanceHandle references even if the receiver lacks
-- the Instance. Model new, Get, Wait and the InstanceHandle type.
local HandleMT = {}
HandleMT.__index = HandleMT
function HandleMT:Get()
	return rawget(self, "_inst")
end
function HandleMT:Wait(_timeout: number?)
	return rawget(self, "_inst")
end
local function newInstanceHandle(inst)
	return setmetatable({ _inst = inst }, HandleMT)
end
World.InstanceHandleMT = HandleMT
World.newInstanceHandle = newInstanceHandle

-- Courier 0.3.2 and later call whole-vector buffer functions without checking for them.
-- Supply equivalent bytes and values for that generated code only. Other scripts see
-- Lune's own buffer library.
local VectorStandIns = {
	readvectorf32x3 = function(b: buffer, at: number): vector
		return vector.create(buffer.readf32(b, at), buffer.readf32(b, at + 4), buffer.readf32(b, at + 8))
	end,
	writevectorf32x3 = function(b: buffer, at: number, v: vector)
		buffer.writef32(b, at, v.x)
		buffer.writef32(b, at + 4, v.y)
		buffer.writef32(b, at + 8, v.z)
	end,
}

-- Lune 0.10.5 lacks const. Its restriction applies only at compile time, so local gives
-- the same runtime behaviour.
local function transform(src: string): string
	src = string.gsub(src, "^(%s*)const(%s)", "%1local%2")
	src = string.gsub(src, "\n([ \t]*)const(%s)", "\n%1local%2")
	local out = {}
	local pos = 1
	while true do
		local s, e = string.find(src, "%w<<", pos)
		if not s then
			break
		end
		local depth = 2
		local j = e + 1
		while j <= #src and depth > 0 do
			local ch = string.sub(src, j, j)
			if ch == "<" then
				depth += 1
			elseif ch == ">" then
				depth -= 1
			elseif ch == "\n" then
				break
			end
			j += 1
		end
		if depth == 0 and string.sub(src, j, j) == "(" then
			table.insert(out, string.sub(src, pos, s))
			pos = j
		else
			table.insert(out, string.sub(src, pos, e))
			pos = e + 1
		end
	end
	table.insert(out, string.sub(src, pos))
	return table.concat(out)
end
World.transform = transform

local RandomMT = {}
RandomMT.__index = RandomMT
local function newRandom(seed: number?)
	local s = math.floor(seed or os.clock() * 1e6) % 2147483647
	if s <= 0 then
		s += 2147483646
	end
	return setmetatable({ _s = s }, RandomMT)
end
function RandomMT:_next(): number
	self._s = (self._s * 48271) % 2147483647
	return self._s / 2147483647
end
function RandomMT:NextNumber(min: number?, max: number?): number
	local lo, hi = min or 0, max or 1
	return lo + (hi - lo) * self:_next()
end
function RandomMT:NextInteger(min: number, max: number): number
	return min + math.floor(self:_next() * (max - min + 1))
end
function RandomMT:Clone()
	return setmetatable({ _s = self._s }, RandomMT)
end
local RandomLib = { new = newRandom }

-- Roblox uses native vectors. Convert constructor arguments for Lune datatypes that
-- require Vector3 userdata.
local function toLuneArgs(...)
	local args = table.pack(...)
	for i = 1, args.n do
		if type(args[i]) == "vector" then
			local v = args[i]
			args[i] = roblox.Vector3.new(v.x, v.y, v.z)
		end
	end
	return table.unpack(args, 1, args.n)
end

local function wrapDatatype(lib)
	local proxy = {}
	for k, v in lib do
		if type(v) == "function" then
			proxy[k] = function(...)
				return v(toLuneArgs(...))
			end
		else
			proxy[k] = v
		end
	end
	return proxy
end

-- A separate script environment adds a metatable lookup to every global and disables
-- builtin fastcalls and imports.
local function spliceHeader(source: string, header: string): string
	local position = 1
	while true do
		local lineEnd = string.find(source, "\n", position, true)
		local line = string.sub(source, position, (lineEnd or #source + 1) - 1)
		if string.match(line, "^%s*%-%-!") and lineEnd then
			position = lineEnd + 1
		else
			break
		end
	end
	return string.sub(source, 1, position - 1) .. header .. string.sub(source, position)
end
World.spliceHeader = spliceHeader

local BUILTINS = table.freeze({
	assert = assert,
	collectgarbage = collectgarbage,
	gcinfo = gcinfo,
	getfenv = getfenv,
	getmetatable = getmetatable,
	ipairs = ipairs,
	loadstring = loadstring,
	newproxy = newproxy,
	next = next,
	pairs = pairs,
	pcall = pcall,
	rawequal = rawequal,
	rawget = rawget,
	rawlen = rawlen,
	rawset = rawset,
	select = select,
	setfenv = setfenv,
	setmetatable = setmetatable,
	tonumber = tonumber,
	tostring = tostring,
	type = type,
	unpack = unpack,
	xpcall = xpcall,
	bit32 = bit32,
	buffer = buffer,
	coroutine = coroutine,
	math = math,
	string = string,
	table = table,
	utf8 = utf8,
	vector = vector,
})

-- Check for a leading native directive or an @native function.
local function asksNative(source: string): boolean
	for line in string.gmatch(source, "([^\n]*)\n") do
		if not string.match(line, "^%s*%-%-!") then
			break
		elseif string.match(line, "^%s*%-%-!native%s*$") then
			return true
		end
	end
	return string.find(source, "\n%s*@native%s") ~= nil
		or string.find(source, "[=%(,]%s*@native%s+function") ~= nil
		or string.find(source, "^%s*@native%s") ~= nil
end

function World.new(opts: {
	label: string,
	isServer: boolean,
	out: (string, string) -> (),
	liveCode: boolean?,
	traceLabels: boolean?,
})
	local W = Instances.newWorld(opts.label)
	W.isServer = opts.isServer
	W.serde = serde
	W.json = {
		encode = function(v)
			return serde.encode("json", v, false)
		end,
		decode = function(text)
			return serde.decode("json", text)
		end,
	}
	local game = W.new("DataModel")
	W.state[game].Name = "Game"
	W.game = game
	W.state[game].props.JobId = if opts.isServer then "" else "00000000-0000-0000-0000-000000000000"
	W.state[game].props.PlaceId = 0
	W.state[game].props.PlaceVersion = 0
	W.state[game].props.GameId = 0
	W.state[game].props.CreatorId = 0

	local services = {}
	function W.getService(name: string)
		local s = services[name]
		if s then
			return s
		end
		s = W.new(SERVICE_CLASS[name] or name)
		W.state[s].Name = name
		W.rawSetParent(s, game)
		services[name] = s
		return s
	end

	local stats = W.getService("Stats")
	local sp = W.state[stats].props
	sp.DataSendKbps = 0
	sp.DataReceiveKbps = 0
	sp.HeartbeatTime = 0
	sp.FrameTime = 1 / 60
	sp.PhysicsStepTime = 0
	sp.RenderCPUFrameTime = 0
	sp.InstanceCount = 0
	W.stats = stats

	local ws = W.getService("Workspace")
	local cam = W.new("Camera")
	W.state[cam].Name = "Camera"
	W.rawSetParent(cam, ws)
	W.state[ws].props.CurrentCamera = cam
	W.state[ws].props.Gravity = 196.2
	W.state[game].props.Workspace = ws

	local players = W.getService("Players")
	W.players = players
	W.runService = W.getService("RunService")
	for _, name in
		{
			"ReplicatedStorage",
			"ReplicatedFirst",
			"ServerScriptService",
			"ServerStorage",
			"StarterPlayer",
			"StarterGui",
			"Lighting",
			"HttpService",
			"CollectionService",
			"TextService",
			"StarterPack",
			"Teams",
			"SoundService",
			"Chat",
			"TweenService",
			"Debris",
			"UserInputService",
			"GuiService",
			"ContextActionService",
			"TextChatService",
			"MarketplaceService",
			"EncodingService",
			"LocalizationService",
			"PolicyService",
			"ProximityPromptService",
		}
	do
		W.getService(name)
	end
	if not opts.isServer then
		W.state[W.getService("ServerScriptService")].Name = "ServerScriptService"
	end
	W.setExtra(players, function(_self, key)
		if key == "LocalPlayer" then
			return W.localPlayer
		elseif key == "MaxPlayers" then
			return 50
		end
		return nil
	end)
	W.setExtra(game, function(_self, key)
		local svc = services[key]
		if svc then
			return svc
		end
		return nil
	end)

	local function simTypeof(v)
		local t = type(v)
		if t == "vector" then
			return "Vector3"
		elseif t == "userdata" and W.state[v] then
			return "Instance"
		elseif t == "table" then
			if Signal.isSignal(v) then
				return "RBXScriptSignal"
			elseif Signal.isConnection(v) then
				return "RBXScriptConnection"
			elseif getmetatable(v) == RandomMT then
				return "Random"
			elseif getmetatable(v) == HandleMT then
				return "InstanceHandle"
			end
			return "table"
		end
		return typeof(v)
	end

	local function emit(kind: string, ...)
		local parts = table.pack(...)
		for i = 1, parts.n do
			parts[i] = tostring(parts[i])
		end
		opts.out(kind, table.concat(parts, " ", 1, parts.n))
	end

	local function dateTime(ms: number)
		local function stamp(_self, _format, _locale)
			local s = math.floor(ms / 1000)
			return string.format("%02d:%02d:%02d.%03d", s // 3600 % 24, s // 60 % 60, s % 60, ms % 1000)
		end
		return {
			UnixTimestampMillis = ms,
			UnixTimestamp = math.floor(ms / 1000),
			FormatLocalTime = stamp,
			FormatUniversalTime = stamp,
		}
	end

	local debugLib = table.clone(debug)
	W.labels = {}
	debugLib.profilebegin = if opts.traceLabels
		then function(label)
			W.labels[label] = (W.labels[label] or 0) + 1
		end
		else function(_label) end
	debugLib.profileend = function() end
	debugLib.setmemorycategory = function() end
	debugLib.resetmemorycategory = function() end
	debugLib.dumpcodesize = function() end

	local osLib = table.clone(os)
	-- Use real elapsed time within frames and virtual time between frames.
	osLib.clock = Scheduler.clock

	local Vector3Lib = {
		new = function(x, y, z)
			return vector.create(x or 0, y or 0, z or 0)
		end,
		zero = vector.create(0, 0, 0),
		one = vector.create(1, 1, 1),
		xAxis = vector.create(1, 0, 0),
		yAxis = vector.create(0, 1, 0),
		zAxis = vector.create(0, 0, 1),
	}

	local worldTask = Scheduler.taskFor(opts.label)
	local G = {
		game = game,
		Game = game,
		workspace = ws,
		Workspace = ws,
		script = nil,
		Instance = {
			new = function(className: string, parent: any?)
				return W.new(className, parent)
			end,
			fromExisting = function(inst)
				return W.methods.Clone(inst)
			end,
		},
		task = worldTask,
		typeof = simTypeof,
		print = function(...)
			emit("print", ...)
		end,
		warn = function(...)
			emit("warn", ...)
		end,
		error = error,
		tick = function()
			return 1.7e9 + Scheduler.now
		end,
		time = function()
			return Scheduler.now
		end,
		elapsedTime = function()
			return Scheduler.now
		end,
		wait = worldTask.wait,
		delay = function(t, f)
			worldTask.delay(t, f)
		end,
		spawn = function(f)
			Scheduler.defer(f)
		end,
		debug = debugLib,
		os = osLib,
		Vector3 = Vector3Lib,
		Vector2 = roblox.Vector2,
		Vector3int16 = roblox.Vector3int16,
		Vector2int16 = roblox.Vector2int16,
		CFrame = wrapDatatype(roblox.CFrame),
		Color3 = roblox.Color3,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Rect = roblox.Rect,
		Ray = wrapDatatype(roblox.Ray),
		Region3 = wrapDatatype(roblox.Region3),
		Region3int16 = roblox.Region3int16,
		BrickColor = roblox.BrickColor,
		NumberRange = roblox.NumberRange,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		Font = roblox.Font,
		PhysicalProperties = roblox.PhysicalProperties,
		Faces = roblox.Faces,
		Axes = roblox.Axes,
		Enum = roblox.Enum,
		Random = RandomLib,
		InstanceHandle = { new = newInstanceHandle },
		VectorStandIns = VectorStandIns,
		DateTime = {
			now = function()
				return dateTime(math.floor((1.7e9 + Scheduler.now) * 1000))
			end,
			fromUnixTimestampMillis = function(ms)
				return dateTime(ms)
			end,
		},
		TweenInfo = {
			new = function(...)
				return { ... }
			end,
		},
		shared = {},
		_G = {},
		_VERSION = "Luau",
		version = function()
			return "0.700.0.0"
		end,
		settings = function()
			return setmetatable({}, {
				__index = function()
					return {}
				end,
			})
		end,
		UserSettings = function()
			return setmetatable({}, {
				__index = function()
					return {}
				end,
			})
		end,
		SharedTable = {
			new = function(t)
				return t or {}
			end,
		},
		require = nil,
	}
	W.globals = setmetatable(G, { __index = BUILTINS })

	local cache = {}

	local function resolve(from, path: string)
		local parts = string.split(path, "/")
		local cur
		local first = parts[1]
		local start = 2
		if first == "@self" then
			cur = from
		elseif first == "." then
			cur = from.Parent
		elseif first == ".." then
			cur = from.Parent and from.Parent.Parent
		elseif first == "@game" then
			cur = game
		else
			error(`require("{path}"): unsupported path prefix in simulator`)
		end
		for i = start, #parts do
			local seg = parts[i]
			if cur == nil then
				break
			end
			if seg == ".." then
				cur = cur.Parent
			elseif seg ~= "." and seg ~= "" then
				cur = W.methods.FindFirstChild(cur, seg)
			end
		end
		if cur == nil then
			error(`require("{path}") from {W.fullName(from)}: module not found`)
		end
		return cur
	end

	function W.makeEnv(scriptInst)
		local env = setmetatable({}, { __index = W.globals })
		env.script = scriptInst
		env.require = function(target)
			return W.require(target, scriptInst)
		end
		return env
	end

	function W.liveGlobals(source: string): { string }
		local used = {}
		for name in G do
			if
				name ~= "script"
				and name ~= "require"
				and string.find(source, "%f[%w_]" .. name .. "%f[^%w_]") ~= nil
			then
				table.insert(used, name)
			end
		end
		table.sort(used)
		return used
	end

	local function compileLive(scriptInst, source: string, chunkName: string): (() -> ...any)?
		local used = W.liveGlobals(source)
		local okCompile, bytecode
		while true do
			local header = "local script, require"
				.. (if #used > 0 then ", " .. table.concat(used, ", ") else "")
				.. " = ...; "
			okCompile, bytecode =
				pcall(luau.compile, spliceHeader(source, header), { optimizationLevel = 2, debugLevel = 1 })
			-- Type functions cannot name locals, so leave that global in the script
			-- environment.
			local outer = if okCompile
				then nil
				else string.match(tostring(bytecode), "Type function cannot reference outer local '([%w_]+)'")
			local at = outer and table.find(used, outer)
			if not at then
				break
			end
			table.remove(used, at)
		end
		if not okCompile then
			return nil
		end
		local native = opts.isServer and asksNative(source)
		local okLoad, chunk = pcall(luau.load, bytecode, { debugName = chunkName, codegenEnabled = native })
		if not okLoad then
			return nil
		end
		W.liveCode.scripts += 1
		W.liveCode.native += if native then 1 else 0
		local values = table.create(#used)
		for i, name in used do
			values[i] = G[name]
		end
		local function requireFrom(target)
			return W.require(target, scriptInst)
		end
		return function()
			return chunk(scriptInst, requireFrom, table.unpack(values, 1, #used))
		end
	end
	W.liveCode = { scripts = 0, native = 0, fallback = 0 }

	function W.compile(scriptInst)
		local s = W.state[scriptInst]
		local source = transform(s.props.Source or "")
		local chunkName = opts.label .. ":" .. W.fullName(scriptInst)
		if (buffer :: any).readvectorf32x3 == nil and string.find(chunkName, ".Bench.Generated.", 1, true) then
			source = string.gsub(source, "buffer%.(%a+vectorf32x3)", "VectorStandIns.%1")
		end
		if opts.liveCode then
			local live = compileLive(scriptInst, source, chunkName)
			if live then
				return live
			end
			W.liveCode.fallback += 1
		end
		local ok, fn = pcall(
			luau.load,
			source,
			{ debugName = chunkName, environment = W.makeEnv(scriptInst), injectGlobals = false }
		)
		if not ok then
			error(`compile error in {chunkName}: {fn}`, 0)
		end
		return fn
	end

	function W.require(target, from)
		if type(target) == "string" then
			target = resolve(from, target)
		end
		if not W.isInstance(target) then
			error("Attempted to call require with invalid argument(s).", 2)
		end
		local s = W.state[target]
		if s.ClassName ~= "ModuleScript" then
			error(`require: {W.fullName(target)} is a {s.ClassName}, not a ModuleScript`, 2)
		end
		local c = cache[target]
		if c then
			if c.loading then
				-- Wait for a concurrent load to finish. Recursive loads raise an error.
				local guard = 0
				while cache[target].loading and guard < 600 do
					guard += 1
					Scheduler.wait()
				end
				if cache[target].loading then
					error(`require: {W.fullName(target)} never finished loading`, 2)
				end
				return cache[target].value
			end
			if c.failed then
				error(`Requested module experienced an error while loading: {W.fullName(target)}`, 2)
			end
			return c.value
		end
		cache[target] = { loading = true }
		local fn = W.compile(target)
		local results = table.pack(pcall(fn))
		if not results[1] then
			cache[target] = { failed = true }
			error(`{results[2]}`, 0)
		end
		if results.n ~= 2 then
			cache[target] = { failed = true }
			error(`Module code did not return exactly one value: {W.fullName(target)}`, 2)
		end
		cache[target] = { value = results[2] }
		return results[2]
	end

	function W.runScript(scriptInst)
		local fn = W.compile(scriptInst)
		return Scheduler.spawn(fn)
	end

	W.services = services
	return W
end

--- Copies a Lune roblox instance tree (from a built place) into a simulator world.
function World.copyTree(W, luneInst, parent, onPair)
	local className = luneInst.ClassName
	local inst = W.new(className)
	local s = W.state[inst]
	s.Name = luneInst.Name
	local okA, attrs = pcall(function()
		return luneInst:GetAttributes()
	end)
	if okA and attrs then
		for k, v in attrs do
			s.attrs[k] = v
		end
	end
	local okT, tags = pcall(function()
		return luneInst:GetTags()
	end)
	if okT and tags then
		for _, t in tags do
			s.tags[t] = true
			W.tagged[t] = W.tagged[t] or {}
			table.insert(W.tagged[t], inst)
		end
	end
	if luneInst:IsA("LuaSourceContainer") then
		s.props.Source = luneInst.Source
	end
	if luneInst:IsA("ValueBase") then
		local ok, v = pcall(function()
			return luneInst.Value
		end)
		if ok then
			s.props.Value = v
		end
	end
	if onPair then
		onPair(luneInst, inst)
	end
	for _, child in luneInst:GetChildren() do
		World.copyTree(W, child, inst, onPair)
	end
	if parent then
		W.rawSetParent(inst, parent)
	end
	return inst
end

return World
