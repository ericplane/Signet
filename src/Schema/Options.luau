--!optimize 1
--!strict
-- Options validates and normalises settings. Level 0 lets the public caller place
-- errors at the user's line.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Raise = require(script.Parent.Parent.Core.Raise)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Const = require(script.Parent.Parent.Core.Const)
local Presets = require(script.Parent.Parent.Features.Presets)

type NormalizedOptions = Shapes.NormalizedOptions

local Options = {}

local EVENT_KEYS = {
	"Delivery",
	"LatestKey",
	"Refresh",
	"Priority",
	"RateLimit",
	"Cost",
	"QueueBeforeReady",
	"Hot",
	"Broadcast",
	"Chunk",
	"OnInvalid",
	"AllowUnknown",
	"AllowCustom",
	"HandlerCpu",
	"Validated",
}
local CALL_KEYS = {
	"Timeout",
	"RateLimit",
	"InFlight",
	"Idempotent",
	"CancelOnTimeout",
	"Cost",
	"AllowUnknown",
	"AllowCustom",
	"HandlerCpu",
	"Validated",
}
local VALUE_KEYS = { "Default", "OnInvalid", "Delta" }
local DEFINE_KEYS = { "Audience", "Lazy", "Types" }

local DELIVERY = { "Reliable", "Unreliable", "Latest", "Unordered" }
local PRIORITY = { "High", "Normal", "Low", "Bulk" }
local BROADCAST = { "Auto", "Always", "Never" }
local ON_INVALID = { "Error", "Drop" }
local AUDIENCE = { "Everyone", "Granted" }
local PRESETS = { "Default", "Input", "Action", "Economy", "Chat", "Upload", "Rpc" }
-- Validated tells the audit that application code checks inbound values. It affects
-- neither enforcement nor the schema hash.
local VALIDATED = { "Handler", "Middleware" }

local EVENT_VALUE_HINTS: { [string]: { string } } = {
	Delivery = DELIVERY,
	Priority = PRIORITY,
	Broadcast = BROADCAST,
	OnInvalid = ON_INVALID,
	RateLimit = PRESETS,
}
local CALL_VALUE_HINTS: { [string]: { string } } = { RateLimit = PRESETS }

-- LatestKey fields must be stable table keys. Match Compile.CheckMember here so the
-- error can suggest a suitable field.
local SCALAR_KINDS: { [string]: boolean } = {
	U8 = true,
	U16 = true,
	U24 = true,
	U32 = true,
	I8 = true,
	I16 = true,
	I24 = true,
	I32 = true,
	VarUInt = true,
	VarInt = true,
	F32 = true,
	F64 = true,
	Int = true,
	Float = true,
	Bool = true,
	String = true,
	Literal = true,
	Enum = true,
	EnumItem = true,
}

local EMPTY: { [string]: any } = table.freeze({} :: { [string]: any })

local describe = Raise.Describe

local function isFinite(n: any): boolean
	return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

local function quoteList(values: { string }): string
	local parts = table.create(#values)
	for i, value in values do
		parts[i] = `"{value}"`
	end
	return table.concat(parts, " | ")
end

-- Returns the case-insensitive Levenshtein distance or limit + 1 when the names differ
-- by more than the limit.
local function distance(a: string, b: string, limit: number): number
	a, b = string.lower(a), string.lower(b)
	local la, lb = #a, #b
	if math.abs(la - lb) > limit then
		return limit + 1
	end
	local previous = table.create(lb + 1, 0)
	for j = 0, lb do
		previous[j + 1] = j
	end
	for i = 1, la do
		local current = table.create(lb + 1, 0)
		current[1] = i
		local rowMin = i
		local ca = string.byte(a, i)
		for j = 1, lb do
			local cost = if ca == string.byte(b, j) then 0 else 1
			local value = math.min(previous[j + 1] + 1, current[j] + 1, previous[j] + cost)
			current[j + 1] = value
			if value < rowMin then
				rowMin = value
			end
		end
		if rowMin > limit then
			return limit + 1
		end
		previous = current
	end
	return previous[lb + 1]
end

function Options.DidYouMean(key: string, valid: { string }, strict: boolean?): string?
	local best: string? = nil
	local bestDistance = 3
	for _, candidate in valid do
		local limit = 2
		if strict then
			local shortest = math.min(#key, #candidate)
			limit = if shortest <= 2 then 0 elseif shortest <= 4 then 1 else 2
		end
		local d = distance(key, candidate, limit)
		if d <= limit and d < bestDistance then
			best, bestDistance = candidate, d
		end
	end
	return best
end

local function checkTable(raw: any, where: string, what: string)
	if raw ~= nil and type(raw) ~= "table" then
		error(`Signet: {where}: {what} must be a table, got {describe(raw)}`, 0)
	end
end

-- Sort unknown keys so errors never depend on pairs() order.
local function checkKeys(
	raw: { [any]: any },
	valid: { string },
	where: string,
	noun: string,
	valueHints: { [string]: { string } }?
)
	local unknown: { string }? = nil
	for key in raw do
		if type(key) ~= "string" or table.find(valid, key) == nil then
			unknown = unknown or {}
			table.insert(unknown :: { string }, tostring(key))
		end
	end
	if unknown == nil then
		return
	end
	table.sort(unknown)
	local key = unknown[1]
	local suggestion = Options.DidYouMean(key, valid)
	if suggestion == nil and valueHints ~= nil then
		for _, option in valid do
			local values = valueHints[option]
			if values ~= nil and Options.DidYouMean(key, values) ~= nil then
				suggestion = option
				break
			end
		end
	end
	local list = table.concat(valid, ", ")
	local hint = if suggestion ~= nil then `did you mean '{suggestion}'? valid: {list}` else `valid: {list}`
	error(`Signet: {where}: unknown {noun} '{key}' ({hint})`, 0)
end

local function enumValue(value: any, allowed: { string }, where: string): string
	if type(value) == "string" then
		if table.find(allowed, value) ~= nil then
			return value
		end
		for _, candidate in allowed do
			if string.lower(candidate) == string.lower(value) then
				error(`Signet: {where} expected "{candidate}" (enum values are PascalCase), got "{value}"`, 0)
			end
		end
	end
	error(`Signet: {where} expected {quoteList(allowed)}, got {describe(value)}`, 0)
end

local function boolValue(value: any, default: boolean, where: string): boolean
	if value == nil then
		return default
	elseif type(value) ~= "boolean" then
		error(`Signet: {where} expected boolean, got {describe(value)}`, 0)
	end
	return value
end

local function positiveNumber(value: any, default: number, where: string): number
	if value == nil then
		return default
	elseif not isFinite(value) or value <= 0 then
		error(`Signet: {where} must be a finite number > 0, got {describe(value)}`, 0)
	end
	return value
end

-- Handler CPU budgets are in seconds. Burst defaults to 25 times PerSecond.
local function cpuBudget(value: any, where: string): { PerSecond: number, Burst: number }
	if type(value) ~= "table" then
		error(`Signet: {where} expected \{ PerSecond = seconds, Burst = seconds? }, got {describe(value)}`, 0)
	end
	for key in value do
		if key ~= "PerSecond" and key ~= "Burst" then
			error(`Signet: {where}: unknown key {describe(key)} (valid: PerSecond, Burst)`, 0)
		end
	end
	local perSecond: number = value.PerSecond
	if not isFinite(perSecond) or perSecond <= 0 or perSecond > 1 then
		error(`Signet: {where}.PerSecond must be CPU seconds per second in (0, 1], got {describe(perSecond)}`, 0)
	end
	local burst = positiveNumber(value.Burst, 25 * perSecond, `{where}.Burst`)
	return table.freeze({ PerSecond = perSecond, Burst = burst }) :: { PerSecond: number, Burst: number }
end

local function readEnum(opts: { [string]: any }, key: string, allowed: { string }, path: string): string?
	local value = opts[key]
	if value == nil then
		return nil
	end
	return enumValue(value, allowed, `{path}: {key}`)
end

local function readBool(opts: { [string]: any }, key: string, default: boolean, path: string): boolean
	local value = opts[key]
	if value == nil then
		return default
	end
	return boolValue(value, default, `{path}: {key}`)
end

local function readPositive(opts: { [string]: any }, key: string, default: number, path: string): number
	local value = opts[key]
	if value == nil then
		return default
	end
	return positiveNumber(value, default, `{path}: {key}`)
end

local function notOn(path: string, key: string, reason: string): never
	error(`Signet: {path}: {key} {reason}`, 0)
end

local function clientOnlyKeys(opts: { [string]: any }, path: string, kind: string)
	-- A CallClient request is server-initiated, but its response still decodes
	-- untrusted client data.
	local keys = if kind == "CallClient"
		then { "RateLimit", "Cost", "HandlerCpu", "Validated" }
		else { "RateLimit", "Cost", "AllowUnknown", "AllowCustom", "HandlerCpu", "Validated" }
	for _, key in keys do
		if opts[key] ~= nil then
			if key == "AllowUnknown" or key == "AllowCustom" then
				notOn(
					path,
					key,
					`only applies to definitions that decode client data (Net.ToServer, Net.Duplex, Net.Call, a Net.CallClient response); a {kind} never does`
				)
			end
			notOn(
				path,
				key,
				`only applies to client-reachable definitions (Net.ToServer, Net.Duplex, Net.Call); a {kind} is not client-initiated`
			)
		end
	end
end

-- Member options --------------------------------------------------------------
local function checkLatestKey(latestKey: any, member: Shapes.MemberRecord, path: string): string
	if type(latestKey) ~= "string" then
		error(`Signet: {path}: LatestKey expected the name of a payload field (string), got {describe(latestKey)}`, 0)
	end
	local schema = member.Schema
	local fields = if not member.Tuple and schema ~= nil and schema.Kind == "Struct" then schema.Fields else nil
	if fields == nil then
		notOn(path, "LatestKey", "needs a struct payload ({ field = codec, ... }) whose field names the latest stream")
	end
	local field = (fields :: { [string]: Shapes.SchemaNode })[latestKey]
	if field == nil then
		local names = {}
		for name in fields :: { [string]: Shapes.SchemaNode } do
			table.insert(names, name)
		end
		table.sort(names)
		local suggestion = Options.DidYouMean(latestKey, names)
		local hint = if suggestion ~= nil then ` (did you mean '{suggestion}'?)` else ""
		error(`Signet: {path}: LatestKey '{latestKey}' is not a field of the payload{hint}`, 0)
	elseif not SCALAR_KINDS[field.Kind] then
		error(
			`Signet: {path}: LatestKey '{latestKey}' must name a scalar field (number, boolean, string or enum), got a {field.Kind}`,
			0
		)
	end
	return latestKey
end

local defaultsByKind: { [string]: NormalizedOptions } = {}

local function sharedDefaults(
	build: (
		raw: { [string]: any }?,
		kind: Shapes.MemberKind,
		member: Shapes.MemberRecord,
		path: string
	) -> NormalizedOptions,
	kind: Shapes.MemberKind,
	member: Shapes.MemberRecord,
	path: string
): NormalizedOptions
	local shared = defaultsByKind[kind]
	if shared == nil then
		shared = build(EMPTY, kind, member, path)
		defaultsByKind[kind] = shared
	end
	return shared
end

local buildEvent, buildCall

function Options.Event(
	raw: { [string]: any }?,
	kind: Shapes.MemberKind,
	member: Shapes.MemberRecord,
	path: string
): Shapes.NormalizedOptions
	if raw == nil then
		return sharedDefaults(buildEvent, kind, member, path)
	end
	return buildEvent(raw, kind, member, path)
end

function Options.Call(
	raw: { [string]: any }?,
	kind: Shapes.MemberKind,
	member: Shapes.MemberRecord,
	path: string
): Shapes.NormalizedOptions
	if raw == nil then
		return sharedDefaults(buildCall, kind, member, path)
	end
	return buildCall(raw, kind, member, path)
end

function buildEvent(
	raw: { [string]: any }?,
	kind: Shapes.MemberKind,
	member: Shapes.MemberRecord,
	path: string
): Shapes.NormalizedOptions
	checkTable(raw, path, "options")
	local opts: { [string]: any } = raw or EMPTY
	checkKeys(opts, EVENT_KEYS, path, "option", EVENT_VALUE_HINTS)
	local clientSends = kind == "ToServer" or kind == "Duplex"
	local serverSends = kind == "ToClient" or kind == "Duplex"
	local defaults = Defaults.EventOptions

	local delivery = (readEnum(opts, "Delivery", DELIVERY, path) or defaults.Delivery) :: any
	local priority = (readEnum(opts, "Priority", PRIORITY, path) or defaults.Priority) :: any
	if priority == "High" and (delivery == "Reliable" or delivery == "Unordered") then
		notOn(
			path,
			'Priority "High"',
			"is only valid on Unreliable or Latest events (it would reorder the reliable FIFO)"
		)
	elseif priority == "Bulk" and (delivery ~= "Reliable" or kind ~= "ToClient") then
		notOn(path, 'Priority "Bulk"', "is only valid on server->client Reliable events (Net.ToClient)")
	end

	local rateLimit: { PerSecond: number, Burst: number }? = nil
	local preset: string? = nil
	if clientSends then
		rateLimit, preset = Presets.Resolve(opts.RateLimit, false, path)
	else
		clientOnlyKeys(opts, path, kind)
	end

	local kept = delivery == "Reliable" or delivery == "Unordered" -- a reliable copy can wait
	if opts.QueueBeforeReady ~= nil and not kept then
		notOn(
			path,
			"QueueBeforeReady",
			"only applies to Reliable and Unordered events (Unreliable and Latest records are never queued)"
		)
	end
	local queueBeforeReady = readBool(opts, "QueueBeforeReady", kept and priority ~= "Low", path)

	if opts.Broadcast ~= nil and not (serverSends and delivery == "Reliable") then
		notOn(path, "Broadcast", "only applies to server->client Reliable events (how FireAll travels)")
	end
	local broadcast = (readEnum(opts, "Broadcast", BROADCAST, path) or defaults.Broadcast) :: any

	if opts.Chunk ~= nil then
		local schema = member.Schema
		local isArray = not member.Tuple and schema ~= nil and schema.Kind == "Array"
		if delivery ~= "Unreliable" or not isArray then
			notOn(
				path,
				"Chunk",
				'needs Delivery "Unreliable" (not Latest) and a top-level array payload (t.Array or { codec })'
			)
		elseif clientSends and opts.Chunk == true then
			notOn(
				path,
				"Chunk",
				'only splits what the server sends (Net.ToClient): a client sends one datagram a frame, so every piece after the first would be lost. Use Delivery = "Reliable", or send less at a time'
			)
		end
	end
	local chunk = readBool(opts, "Chunk", defaults.Chunk, path)

	local latestKey: string? = nil
	if opts.LatestKey ~= nil then
		if delivery ~= "Latest" then
			notOn(path, "LatestKey", 'only applies to Delivery "Latest" events')
		end
		latestKey = checkLatestKey(opts.LatestKey, member, path)
	end

	-- Refresh bounds how long the sender can suppress a byte-identical Latest update.
	-- It affects scheduling only.
	local refresh: number? = nil
	if opts.Refresh ~= nil then
		if delivery ~= "Latest" or not serverSends then
			notOn(path, "Refresh", 'only applies to server-sent Delivery "Latest" events (Net.ToClient, Net.Duplex)')
		end
		refresh = opts.Refresh
		if not isFinite(refresh) or refresh < 0.1 or refresh > 3600 then
			error(`Signet: {path}: Refresh must be a number of seconds in [0.1, 3600], got {describe(refresh)}`, 0)
		end
	end

	local hot = readBool(opts, "Hot", defaults.Hot, path)
	local callDefaults = Defaults.CallOptions
	return table.freeze({
		Delivery = delivery,
		LatestKey = latestKey,
		Refresh = refresh,
		Priority = priority,
		RateLimit = rateLimit,
		RatePreset = preset,
		Cost = readPositive(opts, "Cost", defaults.Cost, path),
		QueueBeforeReady = queueBeforeReady,
		Hot = hot or delivery ~= "Reliable",
		Broadcast = broadcast,
		Chunk = chunk,
		OnInvalid = readEnum(opts, "OnInvalid", ON_INVALID, path) :: any,
		AllowUnknown = readBool(opts, "AllowUnknown", defaults.AllowUnknown, path),
		AllowCustom = readBool(opts, "AllowCustom", defaults.AllowCustom, path),
		HandlerCpu = if opts.HandlerCpu ~= nil then cpuBudget(opts.HandlerCpu, `{path}: HandlerCpu`) else nil,
		Validated = readEnum(opts, "Validated", VALIDATED, path) :: any,
		Timeout = callDefaults.Timeout,
		InFlight = callDefaults.InFlight,
		Idempotent = false,
		CancelOnTimeout = false,
	}) :: NormalizedOptions
end

-- Calls -----------------------------------------------------------------------
function buildCall(
	raw: { [string]: any }?,
	kind: Shapes.MemberKind,
	member: Shapes.MemberRecord,
	path: string
): Shapes.NormalizedOptions
	checkTable(raw, path, "options")
	local opts: { [string]: any } = raw or EMPTY
	checkKeys(opts, CALL_KEYS, path, "option", CALL_VALUE_HINTS)
	local defaults = Defaults.CallOptions
	local clientCalls = kind == "Call"

	local rateLimit: { PerSecond: number, Burst: number }? = nil
	local preset: string? = nil
	if clientCalls then
		rateLimit, preset = Presets.Resolve(opts.RateLimit, true, path)
	else
		clientOnlyKeys(opts, path, kind)
	end

	local timeout = opts.Timeout
	if timeout == nil then
		timeout = defaults.Timeout
	elseif not isFinite(timeout) or timeout <= 0 or timeout > defaults.TimeoutMax then
		error(
			`Signet: {path}: Timeout must be a number of seconds in (0, {defaults.TimeoutMax}], got {describe(timeout)}`,
			0
		)
	end

	local inFlight = opts.InFlight
	if inFlight == nil then
		inFlight = defaults.InFlight
	elseif not isFinite(inFlight) or inFlight % 1 ~= 0 or inFlight < 1 or inFlight > defaults.InFlightMax then
		error(`Signet: {path}: InFlight must be an integer in 1..{defaults.InFlightMax}, got {describe(inFlight)}`, 0)
	end

	local idempotent = readBool(opts, "Idempotent", defaults.Idempotent, path)
	local cancelOnTimeout = readBool(opts, "CancelOnTimeout", defaults.CancelOnTimeout, path)
	if idempotent then
		if not clientCalls then
			notOn(
				path,
				"Idempotent",
				"only applies to client->server calls (Net.Call): the reply cache lives on the server"
			)
		elseif member.Tuple then
			error(
				`Signet: {path}: Idempotent needs InvokeOptions.Key, which tuple calls (Net.CallArgs) cannot pass; use Net.Call with a struct request`,
				0
			)
		elseif cancelOnTimeout then
			error(
				`Signet: {path}: Idempotent and CancelOnTimeout cannot be combined (a cancelled handler might have committed, so neither a replay nor a retry would be safe)`,
				0
			)
		end
	end

	local eventDefaults = Defaults.EventOptions
	return table.freeze({
		Delivery = "Reliable",
		LatestKey = nil,
		Priority = "Normal",
		RateLimit = rateLimit,
		RatePreset = preset,
		Cost = readPositive(opts, "Cost", defaults.Cost, path),
		QueueBeforeReady = true,
		Hot = false,
		Broadcast = eventDefaults.Broadcast,
		Chunk = false,
		OnInvalid = nil,
		AllowUnknown = readBool(opts, "AllowUnknown", eventDefaults.AllowUnknown, path),
		AllowCustom = readBool(opts, "AllowCustom", eventDefaults.AllowCustom, path),
		HandlerCpu = if opts.HandlerCpu ~= nil then cpuBudget(opts.HandlerCpu, `{path}: HandlerCpu`) else nil,
		Validated = readEnum(opts, "Validated", VALIDATED, path) :: any,
		Timeout = timeout,
		InFlight = inFlight,
		Idempotent = idempotent,
		CancelOnTimeout = cancelOnTimeout,
	}) :: NormalizedOptions
end

local valueDefaults: NormalizedOptions? = nil

function Options.Value(raw: { [string]: any }?, path: string): (Shapes.NormalizedOptions, any, boolean)
	if raw == nil and valueDefaults ~= nil then
		return valueDefaults, nil, false
	end
	checkTable(raw, path, "options")
	local opts: { [string]: any } = raw or EMPTY
	checkKeys(opts, VALUE_KEYS, path, "option", { OnInvalid = ON_INVALID })
	local eventDefaults = Defaults.EventOptions
	local callDefaults = Defaults.CallOptions
	local normalized: NormalizedOptions = table.freeze({
		Delivery = "Reliable",
		LatestKey = nil,
		Priority = "Normal",
		RateLimit = nil,
		RatePreset = nil,
		Cost = eventDefaults.Cost,
		QueueBeforeReady = false, -- no startup slots for values
		Hot = false,
		Broadcast = eventDefaults.Broadcast,
		Chunk = false,
		OnInvalid = readEnum(opts, "OnInvalid", ON_INVALID, path) :: any,
		AllowUnknown = false,
		AllowCustom = false,
		Timeout = callDefaults.Timeout,
		InFlight = callDefaults.InFlight,
		Idempotent = false,
		CancelOnTimeout = false,
		Delta = readBool(opts, "Delta", false, path),
	}) :: any
	if raw == nil then
		valueDefaults = normalized
	end
	return normalized, opts.Default, opts.Default ~= nil
end

function Options.Define(
	raw: { [string]: any }?,
	name: string
): { Audience: ("Everyone" | "Granted")?, Lazy: boolean, Types: any? }
	checkTable(raw, name, "define options")
	local opts: { [string]: any } = raw or EMPTY
	checkKeys(opts, DEFINE_KEYS, name, "define option", { Audience = AUDIENCE })
	local types = opts.Types
	if types ~= nil and (type(types) ~= "table" or type(types.DefineHash) ~= "string") then
		error(
			`Signet: {name}: Types must be the generated types module (a table with a DefineHash string; signet types --luau), got {describe(
				types
			)}`,
			0
		)
	end
	return {
		Audience = readEnum(opts, "Audience", AUDIENCE, name) :: any,
		Lazy = readBool(opts, "Lazy", false, name),
		Types = types,
	}
end

-- Runtime configuration -------------------------------------------------------
type FieldCheck = (value: any, where: string) -> any

local function enumField(allowed: { string }): FieldCheck
	return function(value, where)
		return enumValue(value, allowed, where)
	end
end

local function boolField(value: any, where: string): any
	return boolValue(value, false, where)
end

local function positiveField(value: any, where: string): any
	return positiveNumber(value, 0, where)
end

local function integerField(max: number): FieldCheck
	return function(value, where)
		if not isFinite(value) or value % 1 ~= 0 or value < 1 or value > max then
			error(`Signet: {where} must be an integer in 1..{max}, got {describe(value)}`, 0)
		end
		return value
	end
end

local U8, U16, U32 = 255, 65535, 4294967295

-- Field widths match the 46-byte limits block in WELCOME. Frame limits can only lower
-- the wire caps.
local LIMIT_CHECKS: { [string]: FieldCheck } = {
	RelFps = integerField(U16),
	RelFpsBurst = integerField(U16),
	RelBps = integerField(U32),
	RelBpsBurst = integerField(U32),
	UnrelFps = integerField(U16),
	UnrelFpsBurst = integerField(U16),
	UnrelBps = integerField(U32),
	UnrelBpsBurst = integerField(U32),
	MaxRelFrame = integerField(Const.Wire.MaxRelFrame),
	MaxUnrel = integerField(Const.Wire.MaxDatagram),
	EventsPerFrame = integerField(Const.Wire.EventsPerC2SFrame),
	EventsPerSecond = integerField(U16),
	EventsBurst = integerField(U16),
	HeapPerSecond = integerField(U32),
	HeapBurst = integerField(U32),
	RpcInFlightTotal = integerField(U8),
	FlushHz = integerField(Defaults.Caps.ClientFlushHzMax),
}
local LIMIT_KEYS = {
	"RelFps",
	"RelFpsBurst",
	"RelBps",
	"RelBpsBurst",
	"UnrelFps",
	"UnrelFpsBurst",
	"UnrelBps",
	"UnrelBpsBurst",
	"MaxRelFrame",
	"MaxUnrel",
	"EventsPerFrame",
	"EventsPerSecond",
	"EventsBurst",
	"HeapPerSecond",
	"HeapBurst",
	"RpcInFlightTotal",
	"FlushHz",
}

local SERVER_CHECKS: { [string]: FieldCheck } = {
	Policy = enumField({ "Report", "Quarantine", "Kick" }),
	KickMessage = function(value, where)
		if type(value) ~= "string" or value == "" then
			error(`Signet: {where} expected a non-empty string, got {describe(value)}`, 0)
		end
		return value
	end,
	GuardStrike = enumField({ "None", "Low" }),
	OutboundBytesPerSecond = positiveField,
	OutboundBurst = positiveField,
	BacklogSoft = positiveField,
	BacklogHard = positiveField,
	MemoryCeiling = positiveField,
	LowMaxAge = positiveField,
	HelloTimeout = positiveField,
	ConfirmTimeout = positiveField,
	KickOnTimeout = boolField,
	RotateEvery = positiveField,
	PlayerPosition = function(value, where)
		if type(value) ~= "function" then
			error(`Signet: {where} expected a function (player) -> Vector3?, got {describe(value)}`, 0)
		end
		return value
	end,
	MaxRewind = positiveField,
	HandlerCpu = cpuBudget,
	ShieldCpu = function(value, where) -- math.huge turns the shield off
		if type(value) ~= "number" or not (value > 0) then
			error(`Signet: {where} must be seconds per Heartbeat > 0 (math.huge: off), got {describe(value)}`, 0)
		end
		return value
	end,
	ClientFlush = enumField({ "Timer", "Phase" }),
}
local SERVER_KEYS = {
	"Policy",
	"KickMessage",
	"GuardStrike",
	"Limits",
	"OutboundBytesPerSecond",
	"OutboundBurst",
	"BacklogSoft",
	"BacklogHard",
	"MemoryCeiling",
	"LowMaxAge",
	"HelloTimeout",
	"ConfirmTimeout",
	"KickOnTimeout",
	"RotateEvery",
	"PlayerPosition",
	"MaxRewind",
	"HandlerCpu",
	"ShieldCpu",
	"ClientFlush",
}

local PROFILE_KEYS = { "Mode", "TagBytes", "SaltIds", "Mac", "AllowOffLive", "ServerToClient" }
local MODES = { "Integrity", "Off" }
local MACS = { "Hybrid", "Poly1305", "Blake3" }
local SERVER_TO_CLIENT = { "Signed", "Unsigned" }
local function section(raw: { [string]: any }, key: string, valid: { string }): { [string]: any }
	local value = raw[key]
	if value == nil then
		return EMPTY
	end
	checkTable(value, "Config", key)
	checkKeys(value, valid, `Config.{key}`, "key")
	return value
end

local function applyChecked(
	target: { [string]: any },
	source: { [string]: any },
	checks: { [string]: FieldCheck },
	where: string
)
	for key, check in checks do
		local value = source[key]
		if value ~= nil then
			target[key] = check(value, `{where}.{key}`)
		end
	end
end

-- A lower limit would block every frame, handshake CONFIRM or datagram of the affected
-- kind.
local function needs(limits: { [string]: any }, key: string, min: number)
	if limits[key] < min then
		error(
			`Signet: Config.Server.Limits.{key} must be at least {min} (less lets nothing through), got {limits[key]}`,
			0
		)
	end
end

function Options.Config(raw: { [string]: any }, current: Shapes.ResolvedConfig?): Shapes.ResolvedConfig
	if type(raw) ~= "table" then
		error(`Signet: Config must be a table, got {describe(raw)}`, 0)
	end
	checkKeys(raw, { "Profile", "Server", "Client", "Debug" }, "Config", "key")
	local base: any = current or Defaults.Config

	local profileRaw = section(raw, "Profile", PROFILE_KEYS)
	local profile: { [string]: any } = table.clone(base.Profile)
	if profileRaw.Mode ~= nil then
		profile.Mode = enumValue(profileRaw.Mode, MODES, "Config.Profile.Mode")
	end
	if profileRaw.TagBytes ~= nil then
		local tag = profileRaw.TagBytes
		if tag ~= 4 and tag ~= 8 then
			error(`Signet: Config.Profile.TagBytes expected 4 or 8, got {describe(tag)}`, 0)
		end
		profile.TagBytes = tag
	end
	if profileRaw.SaltIds ~= nil then
		profile.SaltIds = boolValue(profileRaw.SaltIds, false, "Config.Profile.SaltIds")
	end
	if profileRaw.Mac ~= nil then
		profile.Mac = enumValue(profileRaw.Mac, MACS, "Config.Profile.Mac")
	end
	if profileRaw.AllowOffLive ~= nil then
		profile.AllowOffLive = boolValue(profileRaw.AllowOffLive, false, "Config.Profile.AllowOffLive")
	end
	if profileRaw.ServerToClient ~= nil then
		profile.ServerToClient = enumValue(profileRaw.ServerToClient, SERVER_TO_CLIENT, "Config.Profile.ServerToClient")
	end

	local serverRaw = section(raw, "Server", SERVER_KEYS)
	local server: { [string]: any } = table.clone(base.Server)
	applyChecked(server, serverRaw, SERVER_CHECKS, "Config.Server")
	local limits: { [string]: any } = table.clone(base.Server.Limits)
	if serverRaw.Limits ~= nil then
		checkTable(serverRaw.Limits, "Config.Server", "Limits")
		checkKeys(serverRaw.Limits, LIMIT_KEYS, "Config.Server.Limits", "key")
		applyChecked(limits, serverRaw.Limits, LIMIT_CHECKS, "Config.Server.Limits")
	end
	server.Limits = limits
	local caps = Defaults.Caps
	local tag = if profile.Mode == "Off" then 0 else profile.TagBytes
	needs(limits, "RelBpsBurst", caps.MinFrameCharge)
	needs(limits, "UnrelBpsBurst", math.ceil(caps.MinFrameCharge / caps.BucketRefillClientMirror - 1e-6))
	needs(limits, "MaxRelFrame", Const.ConfirmNonceBytes + 3 + (if tag > 0 then 1 + tag else 0))
	needs(limits, "MaxUnrel", 3 + tag)
	local rewind = Const.Wire.TimestampModulo // 2000 -- half the timestamp period in seconds
	if server.MaxRewind > rewind then
		error(`Signet: Config.Server.MaxRewind must be at most {rewind} s, got {server.MaxRewind}`, 0)
	elseif server.RotateEvery < 1 then
		error(`Signet: Config.Server.RotateEvery must be at least 1 s, got {server.RotateEvery}`, 0)
	end
	-- Above the default flush rate, frame buckets must admit one reliable frame and one
	-- datagram per flush.
	local flushHz = limits.FlushHz
	if flushHz > Defaults.Caps.ClientFlushHz and (limits.RelFps < flushHz or limits.UnrelFps < flushHz) then
		error(
			`Signet: Config.Server.Limits.FlushHz {flushHz} is above {Defaults.Caps.ClientFlushHz}: RelFps and UnrelFps must be at least {flushHz} (got RelFps {limits.RelFps}, UnrelFps {limits.UnrelFps})`,
			0
		)
	end
	-- The client's unreliable byte bucket must refill at least MinFrameCharge per flush
	-- to sustain one datagram each time.
	local unrelFloor = math.ceil(flushHz * caps.MinFrameCharge / caps.BucketRefillClientMirror - 1e-6)
	if flushHz > caps.ClientFlushHz and limits.UnrelBps < unrelFloor then
		error(
			`Signet: Config.Server.Limits.FlushHz {flushHz} is above {caps.ClientFlushHz}: UnrelBps must be at least {unrelFloor} for a datagram on every flush (each is charged at least {caps.MinFrameCharge} B and the client's copy refills at {caps.BucketRefillClientMirror}x), got UnrelBps {limits.UnrelBps}`,
			0
		)
	end
	if server.BacklogHard < server.BacklogSoft then
		error(
			`Signet: Config.Server.BacklogHard ({server.BacklogHard}) must be at least BacklogSoft ({server.BacklogSoft})`,
			0
		)
	end

	local clientRaw = section(raw, "Client", { "KeyExchange" })
	local client: { [string]: any } = table.clone(base.Client)
	if clientRaw.KeyExchange ~= nil then
		-- Auto selects the per-device default internally. Users can choose either
		-- explicit mode.
		client.KeyExchange = enumValue(clientRaw.KeyExchange, { "X25519", "ServerRandom" }, "Config.Client.KeyExchange")
	end
	local debugRaw = section(raw, "Debug", { "ProfileDetail", "SizeTable" })
	local debugConfig: { [string]: any } = table.clone(base.Debug)
	for _, key in { "ProfileDetail", "SizeTable" } do
		if debugRaw[key] ~= nil then
			debugConfig[key] = boolValue(debugRaw[key], false, `Config.Debug.{key}`)
		end
	end

	return {
		Profile = profile,
		Server = server,
		Client = client,
		Debug = debugConfig,
	} :: any
end

return Options
