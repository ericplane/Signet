--!nonstrict
-- Generate valid and invalid schema values from a seed so failures are reproducible.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Signet = ReplicatedStorage.Packages.Signet
local Ops = require(Signet.Codec.Ops)
local Quant = require(Signet.Codec.Quant)
local Refs = require(Signet.Codec.Refs)
local Rng = require(ReplicatedStorage.DevPackages.SignetTest.Rng)

local Values = {}

local NAN = 0 / 0
local INF = math.huge
local F32_MAX = 3.4028234663852886e38

local function int(rng, lo: number, hi: number): number
	local span = hi - lo
	if span < 4294967296 then
		return lo + Rng.U32(rng) % (span + 1)
	end
	-- A single 32-bit draw cannot span this range. Combine 21 bits and 32 bits for a
	-- 53-bit draw.
	local x = (Rng.U32(rng) % 2097152) * 4294967296 + Rng.U32(rng)
	return lo + x % (span + 1)
end

local function chance(rng, n: number): boolean
	return Rng.U32(rng) % n == 0
end

local function pick(rng, list: { any }): any
	return list[Rng.U32(rng) % #list + 1]
end

-- Choose an edge once in odds draws and use the fallback otherwise.
local function edgeOr(rng, edges: { any }, fallback: () -> any, odds: number?): any
	if #edges > 0 and Rng.U32(rng) % (odds or 4) == 0 then
		return pick(rng, edges)
	end
	return fallback()
end

local scratch = buffer.create(8)
local function f32Bits(rng): number
	buffer.writeu32(scratch, 0, Rng.U32(rng))
	return buffer.readf32(scratch, 0)
end
local function f64Bits(rng): number
	buffer.writeu32(scratch, 0, Rng.U32(rng))
	buffer.writeu32(scratch, 4, Rng.U32(rng))
	return buffer.readf64(scratch, 0)
end
local function finite(x: number): boolean
	return x - x == 0
end
local function uniform(rng, lo: number, hi: number): number
	return lo + (hi - lo) * Rng.Float(rng)
end

export type Ctx = {
	Instances: { [string]: { any } },
	All: { any },
	Loose: any,
	Service: any,
	Players: { any },
	-- Both sides share the same stand-ins because the harness does not emulate
	-- InstanceHandle.
	Handles: { any },
	SharedKeys: { any }, -- invalid map keys shared by both sides
	GenericKeys: { any }, -- shared table and buffer keys for t.Unknown
	ServerTime: number,
}

function Values.World(players: { any }?): Ctx
	local folder = Instance.new("Folder")
	folder.Name = "RandomValues"
	folder.Parent = workspace
	local function make(class: string, name: string, parent: any): any
		local instance = Instance.new(class)
		instance.Name = name
		instance.Parent = parent
		return instance
	end
	local part1 = make("Part", "P1", folder)
	local part2 = make("Part", "P2", folder)
	-- A different parent changes the binding tag even with the same name.
	local part3 = make("Part", "P1", workspace)
	local model = make("Model", "M", folder)
	local inner = make("Part", "Inside", model)
	local sub = make("Folder", "Sub", folder)
	local tool = make("Tool", "Tool", folder)
	local looseTool = Instance.new("Tool")
	local loose = Instance.new("Part")
	loose.Name = "Loose"
	local all = { part1, part2, part3, model, inner, sub, folder, loose, workspace }
	local ctx: Ctx = {
		Instances = {
			Part = { part1, part2, part3, inner },
			BasePart = { part1, part2, part3, inner },
			Model = { model },
			Folder = { sub, folder },
			Tool = { tool, looseTool },
			Instance = { part1, model, sub, folder, inner },
			Player = players or {},
		},
		All = all,
		Loose = loose,
		Service = workspace,
		Players = players or {},
		Handles = { { Fake = 1 }, { Fake = 2 }, { Fake = 3 } },
		SharedKeys = { {}, setmetatable({}, {}), buffer.create(1), Color3.new(1, 0, 0), part1 },
		GenericKeys = { {}, { 1, 2 }, { k = "v" }, buffer.fromstring("k"), buffer.create(0) },
		ServerTime = 1000,
	}
	for _, player in players or {} do
		table.insert(ctx.All, player)
	end
	return ctx
end

-- Count table reads to compare their keys and order.
local PROBE_VALUES = { 7, true, "x", 0.5, -1, false }
local function probe(seed: number): any
	local count = seed
	return setmetatable({}, {
		__index = function(_, _key)
			count += 1
			if count % 7 == 0 then
				return nil
			end
			return PROBE_VALUES[count % #PROBE_VALUES + 1]
		end,
		__len = function()
			count += 1
			return count % 5
		end,
	})
end

-- Arithmetic metamethods let these tables pass some numeric checks. Comparisons with
-- real numbers can still throw.
local function numberLike(seed: number): any
	local count = seed
	local function bump(): number
		count += 1
		return count
	end
	return setmetatable({}, {
		__sub = function()
			bump()
			return 0
		end,
		__mod = function()
			return -(bump() % 5) - 0.75
		end,
		__add = function()
			return bump() * 0.5
		end,
		__mul = function()
			return -bump() * 1.25
		end,
		__div = function()
			return bump() / 3
		end,
		__idiv = function()
			return bump()
		end,
		__unm = function()
			return -bump()
		end,
		__pow = function()
			return bump() + 0.5
		end,
	})
end

local function junk(rng, ctx: Ctx): any
	local which = Rng.U32(rng) % 32
	if which == 0 then
		return nil
	elseif which == 1 then
		return true
	elseif which == 2 then
		return false
	elseif which == 3 then
		return "5"
	elseif which == 4 then
		return "x"
	elseif which == 5 then
		return ""
	elseif which == 6 then
		return 0
	elseif which == 7 then
		return -1
	elseif which == 8 then
		return 0.5
	elseif which == 9 then
		return 1e300
	elseif which == 10 then
		return NAN
	elseif which == 11 then
		return INF
	elseif which == 12 then
		return -INF
	elseif which == 13 then
		return 3.5e38
	elseif which == 14 then
		return 9007199254740994
	elseif which == 15 then
		return 256
	elseif which == 16 then
		return 65536
	elseif which == 17 then
		return -129
	elseif which == 18 then
		return 4294967296
	elseif which == 19 then
		return {}
	elseif which == 20 then
		return probe(Rng.U32(rng) % 6)
	elseif which == 21 then
		return setmetatable({}, {})
	elseif which == 22 then
		return vector.create(1, 2, 3)
	elseif which == 23 then
		return pick(rng, ctx.All)
	elseif which == 24 then
		return Color3.new(0.5, 0.5, 0.5)
	elseif which == 25 then
		return CFrame.new(1, 2, 3)
	elseif which == 26 then
		return buffer.create(2)
	elseif which == 27 then
		return { 1, 2, 3 }
	elseif which == 28 then
		return { Type = "nope", Value = 1, Ok = 3 }
	elseif which == 29 or which == 30 then
		return numberLike(Rng.U32(rng) % 7)
	end
	return -0
end

local INT_RANGE: { [string]: { number } } = {
	U8 = { 0, 255 },
	U16 = { 0, 65535 },
	U24 = { 0, 16777215 },
	U32 = { 0, 4294967295 },
	I8 = { -128, 127 },
	I16 = { -32768, 32767 },
	I24 = { -8388608, 8388607 },
	I32 = { -2147483648, 2147483647 },
}
local VARU_EDGES = {
	0,
	63,
	64,
	127,
	128,
	16383,
	16384,
	2 ^ 21,
	2 ^ 28,
	2 ^ 35,
	2 ^ 49,
	2 ^ 53 - 1,
	2 ^ 53,
	2 ^ 53 + 2,
}
local F16_EDGES =
	{ 0, -0, 5.960464477539063e-08, 6.097555160522461e-05, 6.103515625e-05, 65504, -65504, 65519, 65520, 1e-9 }
local F24_EDGES = { 0, -0, 4294950912, -4294950912, 4294967295, 2 ^ -47, 2 ^ -30, 1e-20 }
local F32_EDGES = { 0, -0, 1.401298464324817e-45, F32_MAX, -F32_MAX, 3.4028235677973366e38, 1e-40, 0.1, 16777217 }
local ANGLE_EDGES = { 0, 2 * math.pi, -2 * math.pi, 2 * math.pi - 1e-12, 1e15, -1e-300, math.pi, -math.pi }

local function number(node: any, rng): number
	local kind = node.Kind
	local range = INT_RANGE[kind]
	if range then
		local lo, hi = range[1], range[2]
		return edgeOr(rng, { lo, hi, 0, lo + 1, hi - 1, 1, -1 }, function()
			return int(rng, lo, hi)
		end)
	elseif kind == "VarUInt" then
		return edgeOr(rng, VARU_EDGES, function()
			return math.floor(2 ^ int(rng, 0, 53) * Rng.Float(rng))
		end)
	elseif kind == "VarInt" then
		local magnitude = edgeOr(rng, VARU_EDGES, function()
			return math.floor(2 ^ int(rng, 0, 53) * Rng.Float(rng))
		end)
		return if chance(rng, 2) then -magnitude else magnitude
	elseif kind == "F32" then
		return edgeOr(rng, F32_EDGES, function()
			local x = f32Bits(rng)
			return if finite(x) then x else Rng.Float(rng) * 100
		end)
	elseif kind == "F64" then
		return edgeOr(rng, { 0, -0, 5e-324, 1.7976931348623157e308 }, function()
			local x = f64Bits(rng)
			return if finite(x) then x else Rng.Float(rng)
		end)
	elseif kind == "RawF32" then
		return edgeOr(rng, { NAN, INF, -INF, -0, 1e300 }, function()
			return f32Bits(rng)
		end)
	elseif kind == "RawF64" then
		return edgeOr(rng, { NAN, INF, -INF, -0 }, function()
			return f64Bits(rng)
		end)
	elseif kind == "F16" then
		return edgeOr(rng, F16_EDGES, function()
			return uniform(rng, -65504, 65504) * (if chance(rng, 2) then 1 else 2 ^ -int(rng, 0, 30))
		end)
	elseif kind == "F24" then
		return edgeOr(rng, F24_EDGES, function()
			return uniform(rng, -4294950912, 4294950912) * 2 ^ -int(rng, 0, 60)
		end)
	elseif kind == "Angle" then
		return edgeOr(rng, ANGLE_EDGES, function()
			return uniform(rng, -1e6, 1e6) * (if chance(rng, 2) then 1 else 1e-6)
		end)
	elseif kind == "Timestamp" then
		return 1000 + uniform(rng, -8000, 8000)
	elseif kind == "Int" then
		local lo, hi = node.Min, node.Max
		return edgeOr(rng, { lo, hi, lo - 1, hi + 1, lo + 0.5 }, function()
			return int(rng, lo, hi)
		end)
	elseif kind == "Float" then
		local lo, hi = node.Min, node.Max
		local step = node.Step
		return edgeOr(rng, { lo, hi, lo - 1e-9, hi + 1e-9, Ops.F32Down(lo), Ops.F32Up(hi), lo - 1, hi + 1 }, function()
			if step and chance(rng, 2) then
				local k = int(rng, 0, math.floor((hi - lo) / step))
				return lo + step * (if chance(rng, 2) then k else k + 0.5)
			end
			return uniform(rng, lo, hi)
		end)
	elseif kind == "Clamp" then
		local inner = node.Inner
		if chance(rng, 3) then
			return number(inner, rng) * (if chance(rng, 2) then 3 else -3) + (if inner.Kind == "Float" then 0 else 1)
		end
		return number(inner, rng)
	end
	error("not a number kind: " .. kind)
end

local ASCII = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _-.,!?"
local UNICODE = { "é", "ß", "€", "中", "😀", "\u{FFFD}", "\u{10FFFF}" }
local BAD = {
	"\0",
	"\1",
	"\t",
	"\n",
	"\127",
	"\194\128",
	"\226\128\174",
	"\226\129\166",
	"<",
	"\192\128",
	"\237\160\128",
	"\244\144\128\128",
	"\255",
	"\226\130",
}

local function text(rng, max: number, wild: boolean): string
	local length = edgeOr(rng, { 0, 1, 3, 4, 5, 127, 128, max, max + 1 }, function()
		return int(rng, 0, math.min(max, 40))
	end)
	if length > max + 1 then
		length = max
	end
	local parts = {}
	local size = 0
	while size < length do
		local piece
		if wild and chance(rng, 6) then
			piece = pick(rng, BAD)
		elseif chance(rng, 8) then
			piece = pick(rng, UNICODE)
		else
			local i = int(rng, 1, #ASCII)
			piece = string.sub(ASCII, i, i)
		end
		if size + #piece > length then
			piece = string.rep("a", length - size)
		end
		table.insert(parts, piece)
		size += #piece
	end
	return table.concat(parts)
end

local function bytes(rng, max: number): buffer
	local length = edgeOr(rng, { 0, 127, 128, max }, function()
		return int(rng, 0, math.min(max, 40))
	end)
	return Rng.Bytes(rng, math.min(length, max))
end

local function vectorValue(node: any, rng, three: boolean): any
	local comp = node.Component
	local function component(): number
		if comp == nil then
			return edgeOr(rng, { 0, -0, 1e30, -1e-30 }, function()
				return uniform(rng, -1000, 1000)
			end, 8)
		end
		return number(comp, rng)
	end
	local x, y = component(), component()
	if three then
		local z = component()
		if chance(rng, 12) then
			-- A plain table can also pass the f32 Vector3 checks.
			return { X = x, Y = y, Z = z }
		end
		return if chance(rng, 2) then Vector3.new(x, y, z) else vector.create(x, y, z)
	end
	return Vector2.new(x, y)
end

local function rotation(rng): CFrame
	local which = Rng.U32(rng) % 4
	if which == 0 then
		local m = pick(rng, Quant.Orientations)
		return CFrame.new(0, 0, 0, m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9])
	elseif which == 1 then
		local m = pick(rng, Quant.Orientations)
		local e = 0.9e-4
		return CFrame.new(0, 0, 0, m[1] + e, m[2], m[3], m[4], m[5] - e, m[6], m[7], m[8], m[9])
	end
	return CFrame.fromEulerAnglesXYZ(uniform(rng, -7, 7), uniform(rng, -7, 7), uniform(rng, -7, 7))
end

local function cframe(node: any, rng): CFrame
	local pos = node.Position
	local function coordinate(): number
		if pos then
			return number(pos, rng)
		end
		return uniform(rng, -5000, 5000)
	end
	local r = rotation(rng)
	return CFrame.new(coordinate(), coordinate(), coordinate()) * r
end

local function generic(rng, depth: number): any
	local which = Rng.U32(rng) % (if depth >= 3 then 7 else 9)
	if which == 0 then
		return nil
	elseif which == 1 then
		return chance(rng, 2)
	elseif which == 2 then
		return int(rng, -100000, 100000)
	elseif which == 3 then
		return uniform(rng, -1e6, 1e6)
	elseif which == 4 then
		return text(rng, 12, false)
	elseif which == 5 then
		return vector.create(1, 2, 3)
	elseif which == 6 then
		return Rng.Bytes(rng, int(rng, 0, 6))
	elseif which == 7 then
		local list = {}
		for i = 1, int(rng, 0, 4) do
			list[i] = generic(rng, depth + 1)
		end
		return list
	end
	local map = {}
	for _ = 1, int(rng, 0, 3) do
		map[text(rng, 6, false)] = generic(rng, depth + 1)
	end
	return map
end

local function value(node: any, rng, ctx: Ctx, depth: number): any
	local kind = node.Kind
	if INT_RANGE[kind] or kind == "VarUInt" or kind == "VarInt" or kind == "F32" or kind == "F64" then
		return number(node, rng)
	elseif kind == "RawF32" or kind == "RawF64" or kind == "F16" or kind == "F24" or kind == "Angle" then
		return number(node, rng)
	elseif kind == "Timestamp" or kind == "Int" or kind == "Float" or kind == "Clamp" then
		return number(node, rng)
	elseif kind == "Bool" then
		return chance(rng, 2)
	elseif kind == "None" then
		return nil
	elseif kind == "String" then
		return text(rng, node.MaxLength, chance(rng, 6))
	elseif kind == "Buffer" then
		return bytes(rng, node.MaxLength)
	elseif kind == "Enum" or kind == "Literal" then
		return pick(rng, node.Values)
	elseif kind == "EnumItem" then
		return pick(rng, (Enum :: any)[node.EnumName]:GetEnumItems())
	elseif kind == "Vector3" then
		return vectorValue(node, rng, true)
	elseif kind == "Vector2" then
		return vectorValue(node, rng, false)
	elseif kind == "CFrame" then
		return cframe(node, rng)
	elseif kind == "Color3" then
		return Color3.new(Rng.Float(rng), Rng.Float(rng), if chance(rng, 8) then 1 else Rng.Float(rng))
	elseif kind == "Color3Hdr" then
		return Color3.new(uniform(rng, 0, 100), Rng.Float(rng), uniform(rng, 0, 65504))
	elseif kind == "UDim" then
		return UDim.new(uniform(rng, -2, 2), int(rng, -2147483648, 2147483647))
	elseif kind == "UDim2" then
		return UDim2.new(uniform(rng, -2, 2), int(rng, -1000, 1000), Rng.Float(rng), int(rng, -1000, 1000))
	elseif kind == "BrickColor" then
		return BrickColor.new(pick(rng, { 1, 5, 21, 23, 194, 1001, 1032 }))
	elseif kind == "NumberRange" then
		local lo = uniform(rng, -100, 100)
		return NumberRange.new(lo, lo + uniform(rng, 0, 50))
	elseif kind == "DateTime" then
		return DateTime.fromUnixTimestampMillis(int(rng, 0, 4102444800000))
	elseif kind == "Ticket" then
		return edgeOr(rng, { string.rep(string.char(0), 8), string.rep(string.char(255), 8) }, function()
			return string.pack("<I4I4", Rng.U32(rng), Rng.U32(rng))
		end)
	elseif kind == "NumberSequence" then
		local n = int(rng, 2, node.MaxLength)
		local points = {}
		for i = 1, n do
			local time = if i == 1 then 0 elseif i == n then 1 else (i - 1) / (n - 1)
			points[i] = NumberSequenceKeypoint.new(time, uniform(rng, -10, 10), uniform(rng, 0, 2))
		end
		return NumberSequence.new(points)
	elseif kind == "ColorSequence" then
		local n = int(rng, 2, node.MaxLength)
		local points = {}
		for i = 1, n do
			local time = if i == 1 then 0 elseif i == n then 1 else (i - 1) / (n - 1)
			points[i] = ColorSequenceKeypoint.new(time, Color3.new(Rng.Float(rng), Rng.Float(rng), Rng.Float(rng)))
		end
		return ColorSequence.new(points)
	elseif kind == "Instance" or kind == "Player" or kind == "AnyInstance" or kind == "Ref" then
		local list = ctx.Instances[node.ClassName] or ctx.Instances.Instance
		if #list == 0 then
			return nil
		end
		return pick(rng, list)
	elseif kind == "Handle" then
		return Refs.NewHandle(pick(rng, ctx.Handles), node.ClassName)
	elseif kind == "Optional" then
		if chance(rng, 3) then
			return nil
		end
		return value(node.Inner, rng, ctx, depth + 1)
	elseif kind == "Array" then
		local max = node.MaxLength
		local n = edgeOr(rng, { 0, 7, 8, 9, 16, max }, function()
			return int(rng, 0, math.min(max, 12))
		end)
		n = math.min(n, max)
		local item = node.Item
		local list = table.create(n)
		for i = 1, n do
			list[i] = value(item, rng, ctx, depth + 1)
		end
		return list
	elseif kind == "Map" or kind == "Set" then
		local out = {}
		for _ = 1, int(rng, 0, node.MaxLength) do
			local key = value(node.Key, rng, ctx, depth + 1)
			if type(key) == "table" or type(key) == "buffer" then
				-- Fresh table and buffer keys hash by address. Reuse t.Unknown keys so
				-- both draws iterate in the same order.
				key = pick(rng, ctx.GenericKeys)
			end
			if key ~= nil and key == key then
				out[key] = if kind == "Map" then value(node.Value, rng, ctx, depth + 1) else true
			end
		end
		return out
	elseif kind == "Struct" then
		local out = {}
		for _, key in node.FieldOrder do
			out[key] = value(node.Fields[key], rng, ctx, depth + 1)
		end
		return out
	elseif kind == "Variant" then
		local name = pick(rng, node.CaseOrder)
		return { Type = name, Value = value(node.Cases[name], rng, ctx, depth + 1) }
	elseif kind == "Either" then
		return value(if chance(rng, 2) then node.A else node.B, rng, ctx, depth + 1)
	elseif kind == "Result" then
		if chance(rng, 2) then
			return { Ok = true, Value = value(node.Ok, rng, ctx, depth + 1) }
		end
		return { Ok = false, Error = value(node.Err, rng, ctx, depth + 1) }
	elseif kind == "Unknown" then
		return generic(rng, 0)
	end
	error("no value generator for " .. kind)
end

function Values.Value(node: any, rng, ctx: Ctx): any
	return value(node, rng, ctx, 0)
end

-- Replace one leaf of a valid value with junk, or the whole value one time in four.
local function mutate(node: any, v: any, rng, ctx: Ctx): any
	local kind = node.Kind
	if type(v) == "table" and getmetatable(v) == nil and not chance(rng, 4) then
		if kind == "Struct" then
			local key = pick(rng, node.FieldOrder)
			v[key] = mutate(node.Fields[key], v[key], rng, ctx)
			return v
		elseif kind == "Array" then
			local n = #v
			if n > 0 and not chance(rng, 4) then
				local i = int(rng, 1, n)
				v[i] = mutate(node.Item, v[i], rng, ctx)
			elseif chance(rng, 2) then
				for i = n + 1, node.MaxLength + 1 do
					v[i] = value(node.Item, rng, ctx, 1)
				end
			else
				v[n + 1] = junk(rng, ctx)
			end
			return v
		elseif kind == "Map" or kind == "Set" then
			local keys = {}
			for key in v do
				table.insert(keys, key)
			end
			if #keys > 0 and chance(rng, 2) then
				local key = keys[int(rng, 1, #keys)]
				if kind == "Map" then
					v[key] = mutate(node.Value, v[key], rng, ctx)
				else
					v[key] = junk(rng, ctx)
				end
			else
				local key = junk(rng, ctx)
				if type(key) == "table" or type(key) == "userdata" or type(key) == "buffer" then
					key = pick(rng, ctx.SharedKeys)
				end
				if key ~= nil and key == key then
					v[key] = if kind == "Map" then value(node.Value, rng, ctx, 1) else true
				end
			end
			return v
		elseif kind == "Variant" then
			if chance(rng, 3) then
				v.Type = junk(rng, ctx)
			else
				v.Value = mutate(node.Cases[v.Type], v.Value, rng, ctx)
			end
			return v
		elseif kind == "Result" then
			if chance(rng, 3) then
				v.Ok = junk(rng, ctx)
			elseif v.Ok then
				v.Value = mutate(node.Ok, v.Value, rng, ctx)
			else
				v.Error = mutate(node.Err, v.Error, rng, ctx)
			end
			return v
		end
	end
	if kind == "Optional" and v ~= nil and not chance(rng, 3) then
		return mutate(node.Inner, v, rng, ctx)
	end
	return junk(rng, ctx)
end

function Values.Invalid(node: any, rng, ctx: Ctx): any
	return mutate(node, value(node, rng, ctx, 0), rng, ctx)
end

Values.Rng = Rng
Values.Int = int
Values.Chance = chance
Values.Pick = pick

return Values
