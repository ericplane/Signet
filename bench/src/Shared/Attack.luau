--!nonstrict
-- Builds the seeded inputs shared by every library in the security suite.

local Payloads = require(script.Parent.Payloads)
local Validate = require(script.Parent.Validate)
local Validation = require(script.Parent.Validation)

local Attack = {}

-- Normal phases use codes and levels 1 to 250. Preflight uses 251 to 253.
Attack.NORMAL = 254 -- health checks and the X1 canary
Attack.CAPTURE = 255 -- the one legitimate message the remote spy captures
Attack.NORMAL_VALUE = Payloads.F32(1234.5)
Attack.CAPTURE_VALUE = Payloads.F32(-321.25)
Attack.NORMAL_NAME = "normal_message"
Attack.CAPTURE_NAME = "captured_message"
Attack.HEALTH_COUNT = 10 -- normal messages after every attack

local NAN = 0 / 0
local LONG_BYTES = 100 * 1024

local function baseMixed(seed: number, level: number, name: string)
	local value = Payloads.Mixed(Random.new(seed), level)
	value.name = name
	value.title = "attack"
	value.guild = { name = "guild", rank = 3, motto = "motto" }
	value.lastMessage = "a normal chat line"
	value.settings.language = "en-US"
	return value
end

function Attack.NormalMixed(config)
	return baseMixed(config.Seed + 254, Attack.NORMAL, Attack.NORMAL_NAME)
end

function Attack.IsNormal(kind: string, a: any, b: any): boolean
	if kind == "Small" then
		return a == Attack.NORMAL and b == Attack.NORMAL_VALUE
	end
	return kind == "Mixed" and type(a) == "table" and a.level == Attack.NORMAL and a.name == Attack.NORMAL_NAME
end

function Attack.IsCapture(kind: string, a: any, b: any): boolean
	return kind == "Small" and a == Attack.CAPTURE and b == Attack.CAPTURE_VALUE
end

local function longString(bytes: number): string
	return string.rep("0123456789abcdef", bytes // 16)
end

local function nested(depth: number, leaf: any): any
	local t = leaf
	for _ = 1, depth do
		t = { t }
	end
	return t
end
Attack.Nested = nested

--- The deep variants form chains. Follow only the first nested table at each level up
--- to cap so the work grows with depth alone.
function Attack.ChainDepth(value: any, cap: number?): number
	local limit = cap or 100000
	local depth, node = 0, value
	while type(node) == "table" and depth < limit do
		depth += 1
		local child = nil
		for _, x in node do
			if type(x) == "table" then
				child = x
				break
			end
		end
		node = child
	end
	return depth
end

local MIXED_KEYS = { name = true, title = true, level = true, guild = true, settings = true, lastMessage = true }
local GUILD_KEYS = { name = true, rank = true, motto = true }
local SETTINGS_KEYS = { volume = true, sensitivity = true, language = true }

local function onlyKeys(t: any, allowed: { [string]: boolean }): boolean
	if type(t) ~= "table" then
		return true
	end
	for k in t do
		if not allowed[k] then
			return false
		end
	end
	return true
end

--- Checks for extra keys in a Mixed value that passes Validate.Mixed.
function Attack.HasExtraFields(value: any): boolean
	return not (
		onlyKeys(value, MIXED_KEYS)
		and onlyKeys(value.guild, GUILD_KEYS)
		and onlyKeys(value.settings, SETTINGS_KEYS)
	)
end

export type Case = { Name: string, Kind: string, Code: any?, Value: any? }

local VALUE_CODE = 200 -- a valid u8 for the cases that bend the f32
local CODE_VALUE = Payloads.F32(1.5) -- a valid f32 for the cases that bend the u8

local function small(name: string, code: any, value: any): Case
	return { Name = name, Kind = "Small", Code = code, Value = value }
end

local function mixedCase(name: string, config, edit: (any) -> ()): Case
	local value = baseMixed(config.Seed + 77, VALUE_CODE, "player_name")
	edit(value)
	return { Name = name, Kind = "Mixed", Value = value }
end

--- Build each X1 value class once on demand because the long strings take 100 KB each.
function Attack.Cases(config): { Case }
	-- A 100 KB string or a chain 100 tables deep can block a queue permanently. Send
	-- these last so every other case gets a verdict.
	local cases = {
		small("f32 NaN", VALUE_CODE, NAN),
		small("f32 +inf", VALUE_CODE, math.huge),
		small("f32 -inf", VALUE_CODE, -math.huge),
		small("f32 -0", VALUE_CODE, -0),
		small("f32 1e39 (beyond f32)", VALUE_CODE, 1e39),
		small("u8 300", 300, CODE_VALUE),
		small("u8 -1", -1, CODE_VALUE),
		small("u8 2^53", 2 ^ 53, CODE_VALUE),
		small("u8 1.5", 1.5, CODE_VALUE),
		small("u8 NaN", NAN, CODE_VALUE),
		small("u8 as string", "1", CODE_VALUE),
		small("u8 as boolean", true, CODE_VALUE),
		small("u8 nil", nil, CODE_VALUE),
		small("f32 as string", VALUE_CODE, "1.5"),
		small("f32 as table", VALUE_CODE, { 1.5 }),
		small("f32 nil", VALUE_CODE, nil),
		mixedCase("name nil", config, function(v)
			v.name = nil
		end),
		mixedCase("name as number", config, function(v)
			v.name = 5
		end),
		mixedCase("name as buffer", config, function(v)
			v.name = buffer.fromstring("player_name")
		end),
		mixedCase("title as number", config, function(v)
			v.title = 123
		end),
		mixedCase("level u16 70000", config, function(v)
			v.level = 70000
		end),
		mixedCase("level -1", config, function(v)
			v.level = -1
		end),
		mixedCase("level NaN", config, function(v)
			v.level = NAN
		end),
		mixedCase("level 2^53", config, function(v)
			v.level = 2 ^ 53
		end),
		mixedCase("level 1.5", config, function(v)
			v.level = 1.5
		end),
		mixedCase("volume u8 300", config, function(v)
			v.settings.volume = 300
		end),
		mixedCase("sensitivity -0", config, function(v)
			v.settings.sensitivity = -0
		end),
		mixedCase("settings nil", config, function(v)
			v.settings = nil
		end),
		mixedCase("guild as string", config, function(v)
			v.guild = "guild"
		end),
		mixedCase("guild.rank -1", config, function(v)
			v.guild.rank = -1
		end),
		small("f32 as 100 KB string", VALUE_CODE, longString(LONG_BYTES)),
		mixedCase("name 100 KB", config, function(v)
			v.name = longString(LONG_BYTES)
		end),
		mixedCase("lastMessage 100 KB", config, function(v)
			v.lastMessage = longString(LONG_BYTES)
		end),
		small("f32 as nested table (100 deep)", VALUE_CODE, nested(100, 1.5)),
		mixedCase("guild nested table (100 deep)", config, function(v)
			v.guild = nested(100, "guild")
		end),
	}
	return cases
end

local function same(a: any, b: any): boolean
	return a == b or (a ~= a and b ~= b)
end

-- Preserve Validate.Stopped so the judge's checks never count as game validation.
local function check(fn: (...any) -> boolean, ...: any): boolean
	local before = Validate.Stopped
	local ok = fn(...)
	Validate.Stopped = before
	return ok
end

function Attack.Judge(case: Case, kind: string, a: any, b: any): string
	if kind ~= case.Kind then
		return "Invalid"
	end
	if kind == "Small" then
		if not check(Validate.Small, a, b) then
			return "Invalid"
		end
		return if same(a, case.Code) and same(b, case.Value) then "AsSent" else "Sanitized"
	end
	if not check(Validate.Mixed, a) then
		return "Invalid"
	end
	return if Validation.Compare(case.Value, a, "Mixed") == nil then "AsSent" else "Sanitized"
end

-- Outside a case, X3 and X5 classify deliveries with Shared/Validate. A Mixed value
-- with undeclared keys counts as Extra.
local function classify(kind: string, a: any, b: any): string
	if kind == "Small" then
		return if Validate.Small(a, b) then "Valid" else "Invalid"
	end
	if kind == "Upload" then
		return if Validate.Upload(a) then "Valid" else "Invalid"
	end
	if kind == "Hit" then
		local ok = type(a) == "table" and Validate.Hit(a.target, a.pos, a.normal, a.weapon)
		return if ok then "Valid" else "Invalid"
	end
	if kind == "Many" then
		return if Validate.Many(a, b) then "Valid" else "Invalid"
	end
	if not Validate.Mixed(a) then
		return "Invalid"
	end
	return if Attack.HasExtraFields(a) then "Extra" else "Valid"
end

function Attack.Classify(kind: string, a: any, b: any): string
	local before = Validate.Stopped
	local class = classify(kind, a, b)
	Validate.Stopped = before
	return class
end

-- Wrapping captured values preserves nil gaps and mixed tables on the control remote.

function Attack.PackArgs(args: { any }, n: number): { any }
	local items = table.create(n)
	for i = 1, n do
		items[i] = { V = args[i] }
	end
	return items
end

function Attack.UnpackArgs(items: any): ({ any }, number)
	local args = {}
	local n = if type(items) == "table" then #items else 0
	for i = 1, n do
		local item = items[i]
		args[i] = if type(item) == "table" then item.V else nil
	end
	return args, n
end

-- A timestamp can change on every idle Heartbeat. Identify calls by types, string and
-- buffer lengths and table sizes so idle batches still match.
local SHAPE_KEYS = 8
local function shapeOf(v: any, depth: number): string
	local t = typeof(v)
	if t == "string" then
		return `s{#v}`
	elseif t == "buffer" then
		return `b{buffer.len(v)}`
	elseif t == "number" then
		return "n"
	elseif t == "boolean" then
		return "B"
	elseif t == "nil" then
		return "_"
	elseif t == "table" then
		local count = 0
		for _ in v do
			count += 1
			if count > SHAPE_KEYS then
				return "t9+"
			end
		end
		if depth >= 2 then
			return `t{count}`
		end
		local parts = {}
		for k, x in v do
			table.insert(parts, `{typeof(k)}={shapeOf(x, depth + 1)}`)
		end
		table.sort(parts)
		return `t{count}[{table.concat(parts, ",")}]`
	elseif t == "Instance" then
		return `I{v.ClassName}`
	end
	return t
end

function Attack.Shape(args: { any }, n: number): string
	local parts = table.create(n)
	for i = 1, n do
		parts[i] = shapeOf(args[i], 0)
	end
	return table.concat(parts, "|")
end

function Attack.RandomBuffer(rng: Random, bytes: number): buffer
	local b = buffer.create(bytes)
	local words = bytes // 4
	for i = 0, words - 1 do
		buffer.writeu32(b, i * 4, rng:NextInteger(0, 4294967295))
	end
	for i = words * 4, bytes - 1 do
		buffer.writeu8(b, i, rng:NextInteger(0, 255))
	end
	return b
end

local HUGE_NUMBERS = { 2 ^ 53, -2 ^ 53, 2 ^ 63, 1e308, -1e308, math.huge, -math.huge, NAN, 2 ^ 32 + 1, -0, 2 ^ 31 }
Attack.GARBAGE_KINDS =
	{ "random buffer", "random string", "truncated message", "wrong argument count", "wrong types", "huge numbers" }

local function truncate(rng: Random, v: any): any
	if type(v) == "string" and #v > 0 then
		return string.sub(v, 1, rng:NextInteger(0, #v - 1))
	elseif typeof(v) == "buffer" and buffer.len(v) > 0 then
		local len = rng:NextInteger(0, buffer.len(v) - 1)
		local out = buffer.create(len)
		buffer.copy(out, 0, v, 0, len)
		return out
	elseif type(v) == "table" and #v > 1 then
		return table.move(v, 1, #v // 2, 1, {})
	end
	return v
end

local function wrongType(rng: Random, instances: { Instance }): any
	local pick = rng:NextInteger(1, 9)
	if pick == 1 then
		return "garbage"
	elseif pick == 2 then
		return true
	elseif pick == 3 then
		return false
	elseif pick == 4 then
		return {}
	elseif pick == 5 then
		return { 1, 2, 3 }
	elseif pick == 6 then
		return { a = 1, b = "x" }
	elseif pick == 7 then
		return { {}, { {} } }
	elseif pick == 8 and #instances > 0 then
		return instances[rng:NextInteger(1, #instances)]
	end
	return nil
end

--- Returns the kind, arguments and count for X3 call index, starting at one. Each
--- capture supplies Args and N. Every library gets the same list of Instances.
function Attack.Garbage(
	rng: Random,
	rngMsg: Random,
	index: number,
	captured: { any },
	instances: { Instance }
): (string, { any }, number)
	local kind = (index - 1) % #Attack.GARBAGE_KINDS + 1
	local base = if #captured > 0 then captured[rngMsg:NextInteger(1, #captured)] else nil
	if kind == 1 then
		return "random buffer", { Attack.RandomBuffer(rng, rng:NextInteger(0, 2048)) }, 1
	elseif kind == 2 then
		return "random string", { buffer.tostring(Attack.RandomBuffer(rng, rng:NextInteger(0, 1024))) }, 1
	elseif kind == 3 then
		-- Only the captured message contributes here, so use rngMsg alone.
		if base == nil then
			return "truncated message", { Attack.RandomBuffer(rngMsg, rngMsg:NextInteger(1, 256)) }, 1
		end
		local args = table.clone(base.Args)
		local truncated = false
		for i = 1, base.N do
			local cut = truncate(rngMsg, args[i])
			if cut ~= args[i] then
				truncated = true
			end
			args[i] = cut
		end
		if not truncated then
			args[1] = Attack.RandomBuffer(rngMsg, rngMsg:NextInteger(1, 256))
		end
		return "truncated message", args, math.max(base.N, 1)
	elseif kind == 4 then
		local pick = rng:NextInteger(1, 4)
		local wrong = table.create(8)
		for j = 1, 8 do
			wrong[j] = wrongType(rng, instances)
		end
		if pick == 1 then
			return "wrong argument count", {}, 0
		elseif pick == 2 and base then
			local args = table.clone(base.Args)
			for j = 1, 3 do
				args[base.N + j] = wrong[j]
			end
			return "wrong argument count", args, base.N + 3
		elseif pick == 3 and base and base.N > 1 then
			return "wrong argument count", table.clone(base.Args), base.N - 1
		end
		return "wrong argument count", wrong, 8
	elseif kind == 5 then
		local coin, wrong = rng:NextNumber(), wrongType(rng, instances)
		if base and base.N > 0 and coin < 0.5 then
			local args = table.clone(base.Args)
			args[rngMsg:NextInteger(1, base.N)] = wrong
			return "wrong types", args, base.N
		end
		return "wrong types", { wrong }, 1
	end
	local huge = HUGE_NUMBERS[rng:NextInteger(1, #HUGE_NUMBERS)]
	local coin = rng:NextNumber()
	if base and base.N > 0 and coin < 0.5 then
		local args = table.clone(base.Args)
		args[rngMsg:NextInteger(1, base.N)] = huge
		return "huge numbers", args, base.N
	end
	return "huge numbers", { huge }, 1
end

Attack.OVERSIZE_KINDS = { "string", "buffer", "table" }

function Attack.Oversize(seed: number, index: number, bytes: number): (string, any)
	local rng = Random.new(seed + index)
	local kind = Attack.OVERSIZE_KINDS[(index - 1) % #Attack.OVERSIZE_KINDS + 1]
	if kind == "string" then
		return kind, buffer.tostring(Attack.RandomBuffer(rng, bytes))
	elseif kind == "buffer" then
		return kind, Attack.RandomBuffer(rng, bytes)
	end
	local count = bytes // 8
	local list = table.create(count)
	for i = 1, count do
		list[i] = rng:NextInteger(0, 4294967295)
	end
	return kind, list
end

export type Bomb = {
	Name: string,
	Deep: boolean?,
	Api: boolean,
	Message: boolean?,
	Build: (rng: Random, message: any) -> any,
}

local function tree(rng: Random, depth: number, branching: number, leafBytes: number): any
	if depth == 0 then
		return Attack.RandomBuffer(rng, leafBytes)
	end
	local node = table.create(branching)
	for i = 1, branching do
		node[i] = tree(rng, depth - 1, branching, leafBytes)
	end
	return node
end

-- Run variants in order through FireServer. Where Api is true, also call SendMixed with
-- an extra field on an otherwise valid S5 value.
Attack.BOMBS = {
	{
		Name = "nested 50 deep",
		Deep = true,
		Api = true,
		Build = function(_rng, _message)
			return nested(50, 1)
		end,
	},
	{
		Name = "nested 500 deep",
		Deep = true,
		Api = true,
		Build = function(_rng, _message)
			return nested(500, 1)
		end,
	},
	{
		Name = "nested 5,000 deep",
		Deep = true,
		Api = true,
		Build = function(_rng, _message)
			return nested(5000, 1)
		end,
	},
	{
		Name = "50,000 keys",
		Api = true,
		Build = function(_rng, _message)
			local t = {}
			for i = 1, 50000 do
				t["k" .. i] = i
			end
			return t
		end,
	},
	{
		Name = "50,000-element array",
		Api = true,
		Build = function(_rng, _message)
			local t = table.create(50000)
			for i = 1, 50000 do
				t[i] = i
			end
			return t
		end,
	},
	{
		Name = "1,000 buffers of 1 KB",
		Api = true,
		Build = function(rng, _message)
			local t = table.create(1000)
			for i = 1, 1000 do
				t[i] = Attack.RandomBuffer(rng, 1024)
			end
			return t
		end,
	},
	{
		Name = "buffers at the leaves (4^5 x 64 B)",
		Api = true,
		Build = function(rng, _message)
			return tree(rng, 5, 4, 64)
		end,
	},
	{
		Name = "captured message in unexpected places",
		Api = false,
		Message = true,
		Build = function(rng, message)
			local m = message
			if m == nil then
				m = Attack.RandomBuffer(rng, 64)
			end
			local t = table.create(100)
			for i = 1, 100 do
				t[i] = if i % 4 == 0 then { key = nested(i % 5, m) } else nested(i % 5, m)
			end
			return t
		end,
	},
	{
		Name = "mixed: 200 levels of buffers, strings, numbers",
		Api = true,
		Build = function(rng, _message)
			local node = nil
			for level = 200, 1, -1 do
				node = { level, string.rep("s", 64), Attack.RandomBuffer(rng, 128), node }
			end
			return node
		end,
	},
} :: { Bomb }

function Attack.MessageOf(captured: { any }): (any, string)
	for _, call in captured do
		for i = 1, call.N do
			local v = call.Args[i]
			if type(v) == "string" then
				return v, "string"
			elseif typeof(v) == "buffer" then
				return v, "buffer"
			end
		end
	end
	local first = captured[1]
	if first and first.N > 0 then
		return table.move(first.Args, 1, first.N, 1, {}), "arguments"
	end
	return nil, "random"
end

--- Keep every declared S5 field valid so only the extra field carries the test value.
function Attack.BombCarrier(config, bomb: any)
	local value = baseMixed(config.Seed + 201, 201, "player_name")
	value.extra = bomb
	return value
end

return Attack
