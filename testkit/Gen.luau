--!strict
-- Generates and shrinks schema-valid inputs for fuzz tests.

local Rng = require(script.Parent.Rng)
local FakePlayer = require(script.Parent.FakePlayer)

type Node = { [string]: any }

export type Ctx = {
	Rng: Rng.Rng,
	--- Chooses an edge value with this probability and samples uniformly otherwise.
	Edge: number,
	Sender: any,
	Players: { any },
	Pool: { any },
	Custom: { [string]: { any } },
	MaxRewind: number,
	Now: (() -> number)?,
	--- The remaining leaf count limits nested containers at their maximum lengths.
	Budget: number,
	--- Each run caches instance candidates by node and enum items by name.
	Cache: { [any]: any },
}

export type Env = {
	Now: number,
	Issue: (scope: string) -> any,
}

local Gen = {}

local NEG0 = -1 / math.huge
local NAN = 0 / 0
local F16_MAX = 65504
local F24_MAX = 4294950912 -- (2 - 2^-17) * 2^31, as in Codec/Ops.F24Max
local F32_MAX = 3.4028234663852886e38
local F64_MAX = 1.7976931348623157e308
local F16_SUB = 2 ^ -24
local F24_SUB = 2 ^ -47
local F32_SUB = 2 ^ -149
local F64_SUB = 2 ^ -1074
local MAX_PROFILES = 8
local BUDGET = 20000
local MAX_DEPTH = 32
local REFINE_TRIES = 256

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

local FLOAT_EDGES: { [string]: { number } } = {
	F16 = { 0, F16_MAX, -F16_MAX, F16_SUB, NEG0, 1, -1 },
	F24 = { 0, F24_MAX, -F24_MAX, F24_SUB, NEG0, 1, -1 },
	F32 = { 0, F32_MAX, -F32_MAX, F32_SUB, NEG0, 1, -1 },
	F64 = { 0, F64_MAX, -F64_MAX, F64_SUB, NEG0, 2 ^ 53, -2 ^ 53 },
	RawF32 = { 0, math.huge, -math.huge, NAN, F32_MAX, NEG0, F32_SUB },
	RawF64 = { 0, math.huge, -math.huge, NAN, F64_MAX, NEG0, F64_SUB },
}

local VARUINT_EDGES = { 0, 2 ^ 53, 1, 127, 128, 16383, 16384, 2 ^ 32 }
local VARINT_EDGES = { 0, 2 ^ 53, -2 ^ 53, -1, 1, 63, -64, 64 }
local TWO_PI = 2 * math.pi
local ANGLE_EDGES = { 0, math.pi, 65535 * TWO_PI / 65536 }
-- These characters take 2, 3, 4 and 3 bytes. None is a control, bidi control or C1
-- character.
local MULTIBYTE = { "é", "€", "😀", "中" }
local CONTROL = { "\0", "\1", "\7", "\27", "\127" }
-- Compact text packs these characters into six bits each.
local SYMBOLS = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _"

-- A private key distinguishes abstract values from anything the game can supply.
local BOX = newproxy(false)

local function box(kind: string, value: any, extra: any?): any
	return { [BOX] = kind, V = value, X = extra }
end

local function boxKind(v: any): string?
	if typeof(v) == "table" then
		return rawget(v, BOX) :: any
	end
	return nil
end

-- Identifies the placeholder for a ticket issued when a fuzz case runs.
function Gen.IsTicketBox(v: any): boolean
	return boxKind(v) == "Ticket"
end

-- Samples the inclusive range [lo, hi] for spans up to 2^53.
local function randInt(ctx: Ctx, lo: number, hi: number): number
	local span = hi - lo + 1
	if span <= 4294967296 then
		return lo + Rng.U32(ctx.Rng) % span
	end
	local x = (Rng.U32(ctx.Rng) % 2097152) * 4294967296 + Rng.U32(ctx.Rng)
	return lo + x % span
end

local function chance(ctx: Ctx, p: number): boolean
	return Rng.Float(ctx.Rng) < p
end

local function finite(x: any): boolean
	return type(x) == "number" and x - x == 0
end

local scratch = buffer.create(8)

local function randomF32(ctx: Ctx, raw: boolean): number
	while true do
		buffer.writeu32(scratch, 0, Rng.U32(ctx.Rng))
		local x = buffer.readf32(scratch, 0)
		if raw or finite(x) then
			return x
		end
	end
end

local function randomF64(ctx: Ctx, raw: boolean): number
	while true do
		buffer.writeu32(scratch, 0, Rng.U32(ctx.Rng))
		buffer.writeu32(scratch, 4, Rng.U32(ctx.Rng))
		local x = buffer.readf64(scratch, 0)
		if raw or finite(x) then
			return x
		end
	end
end

-- Generates a finite half float with one sign bit, five exponent bits and ten mantissa
-- bits.
local function randomF16(ctx: Ctx): number
	while true do
		local h = Rng.U32(ctx.Rng) % 65536
		local e, m = (h // 1024) % 32, h % 1024
		if e ~= 31 then
			local v = if e == 0 then m * F16_SUB else (1024 + m) * 2 ^ (e - 25)
			return if h >= 32768 then -v else v
		end
	end
end

-- Like Codec/Quant.F24Value, this uses one sign bit, six exponent bits and 17 mantissa
-- bits. Only finite values qualify.
local function randomF24(ctx: Ctx): number
	while true do
		local h = Rng.U32(ctx.Rng) % 16777216
		local e, m = (h // 131072) % 64, h % 131072
		if e ~= 63 then
			local v = if e == 0 then m * F24_SUB else (131072 + m) * 2 ^ (e - 48)
			return if h >= 8388608 then -v else v
		end
	end
end

local function roundF32(x: number): number
	buffer.writef32(scratch, 0, x)
	return buffer.readf32(scratch, 0)
end

-- This comparison treats NaNs as equal and distinguishes -0 from 0.
local function sameNumber(a: number, b: number): boolean
	if a ~= a then
		return b ~= b
	end
	if a == 0 and b == 0 then
		return (1 / a > 0) == (1 / b > 0)
	end
	return a == b
end

local function addUnique(list: { any }, v: any)
	for _, x in list do
		if type(x) == "number" and type(v) == "number" then
			if sameNumber(x, v) then
				return
			end
		elseif x == v then
			return
		end
	end
	table.insert(list, v)
end

-- Schema nodes are interned and frozen, so each node needs only one edge list.
local memo: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

-- Numeric edges ---------------------------------------------------------------

local function intEdges(min: number, max: number): { number }
	local s = if min > 0 then min elseif max < 0 then max else 0
	local out = {}
	for _, v in { s, max, min, min + 1, max - 1, 1, -1 } do
		if v >= min and v <= max then
			addUnique(out, v)
		end
	end
	return out
end

-- Returns the cached edges for a fixed-width integer or t.Int.
local function intEdgesOf(node: Node): { number }
	local cached = memo[node]
	if cached ~= nil then
		return cached
	end
	local range = INT_RANGE[node.Kind]
	local out = if range then intEdges(range[1], range[2]) else intEdges(node.Min, node.Max)
	memo[node] = out
	return out
end

-- The last interval can be shorter than the others. Match Ops.FloatSteps and the
-- writer.
local function floatGrid(node: Node): number
	local r = (node.Max - node.Min) / node.Step
	local n = math.floor(r + 0.5)
	return if math.abs(r - n) <= n * 2 ^ -40 then n else math.ceil(r)
end

local function gridValue(node: Node, k: number): number
	return if k == floatGrid(node) then node.Max else node.Min + k * node.Step
end

local function gridIndex(node: Node, v: number): number
	local q = math.floor((v - node.Min) / node.Step + 0.5)
	local steps = floatGrid(node)
	return if q == steps - 1 and v - (node.Min + q * node.Step) > node.Max - v then steps else math.min(q, steps)
end

local function floatSimplest(node: Node): number
	if node.Step ~= nil then
		local kmax = floatGrid(node)
		return gridValue(node, math.clamp(gridIndex(node, 0), 0, kmax))
	end
	return math.clamp(0, node.Min, node.Max)
end

local function floatEdges(node: Node): { number }
	local cached = memo[node]
	if cached ~= nil then
		return cached
	end
	local out = {}
	if node.Step ~= nil then
		local kmax = floatGrid(node)
		for _, k in { math.clamp(gridIndex(node, 0), 0, kmax), kmax, 0, 1, kmax - 1 } do
			if k >= 0 and k <= kmax then
				addUnique(out, gridValue(node, k))
			end
		end
	else
		for _, v in { floatSimplest(node), node.Max, node.Min } do
			addUnique(out, v)
		end
	end
	memo[node] = out
	return out
end

local function plainFloat(node: Node): boolean
	return node.Kind == "Float" and (not finite(node.Min) or not finite(node.Max))
end

-- Strings and buffers ---------------------------------------------------------

local function stringEdges(node: Node): { string }
	local cached = memo[node]
	if cached ~= nil then
		return cached
	end
	local max = node.MaxLength
	local min = node.MinLength or 0
	local out: { string } = { string.rep("a", min) }
	local function add(s: string)
		if #s >= min and #s <= max then
			addUnique(out, s)
		end
	end
	add(string.rep("a", max))
	add(string.rep("€", max // 3) .. string.rep("a", max % 3))
	add(" ")
	add("\u{200B}")
	add("1e309")
	if not node.NoRichText then
		add("<b>x</b>")
	end
	if node.AllowControl then
		add("\0")
	end
	memo[node] = out
	return out
end

local function randomString(node: Node, ctx: Ctx): string
	local max = node.MaxLength
	local target = randInt(ctx, node.MinLength or 0, max)
	local parts: { string } = {}
	local used = 0
	local packs = node.Compact and chance(ctx, 0.6)
	while used < target do
		local left = target - used
		local piece: string
		if packs then
			local at = randInt(ctx, 1, #SYMBOLS)
			piece = string.sub(SYMBOLS, at, at)
		elseif node.AllowControl and chance(ctx, 0.05) then
			piece = CONTROL[randInt(ctx, 1, #CONTROL)]
		elseif left >= 2 and chance(ctx, 0.1) then
			piece = MULTIBYTE[randInt(ctx, 1, #MULTIBYTE)]
			if #piece > left then
				piece = "é"
			end
		else
			local c = randInt(ctx, 32, 126)
			if c == 60 and node.NoRichText then
				c = 62
			end
			piece = string.char(c)
		end
		table.insert(parts, piece)
		used += #piece
	end
	return table.concat(parts)
end

local function filledBuffer(n: number, byte: number): buffer
	local b = buffer.create(n)
	if byte ~= 0 then
		buffer.fill(b, 0, byte)
	end
	return b
end

local function enumItems(node: Node, ctx: Ctx): { any }
	local key = "EnumItem:" .. tostring(node.EnumName)
	local items = ctx.Cache[key]
	if items == nil then
		local list = ((Enum :: any)[node.EnumName] :: any):GetEnumItems()
		table.sort(list, function(a: any, b: any): boolean
			return a.Value < b.Value
		end)
		items = list
		ctx.Cache[key] = list
	end
	return items
end

local function isA(value: any, class: string): boolean
	if FakePlayer.IsFake(value) then
		return class == "Player" or class == "Instance"
	end
	if typeof(value) ~= "Instance" then
		return false
	end
	local ok, result = pcall(function()
		return (value :: Instance):IsA(class)
	end)
	return ok and result == true
end

local function descendantOf(value: any, ancestor: any): boolean
	if typeof(value) ~= "Instance" or typeof(ancestor) ~= "Instance" then
		return false
	end
	local ok, inside = pcall(function()
		return (value :: Instance):IsDescendantOf(ancestor)
	end)
	return ok and inside == true
end

-- Finds the player represented by the value, or its owner under t.Ref's Owner check.
local function ownerOf(value: any, ctx: Ctx): any
	if FakePlayer.IsFake(value) then
		return value
	end
	for _, player in ctx.Players do
		if FakePlayer.Owns(player, value) then
			return player
		end
	end
	return nil
end

local function instanceCandidates(node: Node, ctx: Ctx, path: string): any
	local cached = ctx.Cache[node]
	if cached ~= nil then
		return cached
	end
	local kind = node.Kind
	local class = if kind == "Player" then "Player" elseif kind == "AnyInstance" then "Instance" else node.ClassName
	local policy = node.Policy
	local list: { any } = {}
	local function consider(value: any)
		if not isA(value, class) then
			return
		end
		if policy ~= nil then
			if policy.Within ~= nil and not descendantOf(value, policy.Within) then
				return
			end
			if policy.Owner == "Self" and not FakePlayer.Owns(ctx.Sender, value) then
				return
			end
		end
		addUnique(list, value)
	end
	for _, player in ctx.Players do
		consider(player)
	end
	for _, value in ctx.Pool do
		consider(value)
	end
	if #list == 0 then
		error(
			`SignetTest.Fuzz: {path}: no candidate for t.{kind}{if kind == "Instance"
					or kind == "Ref"
					or kind == "Handle"
				then " " .. tostring(class)
				else ""}{if policy ~= nil and policy.Owner == "Self" then " owned by the sender" else ""}: pass Instances = \{ ... \} (instances in the game, e.g. under workspace)`,
			0
		)
	end
	-- Include the sender and another player or their instances, then the first and last
	-- candidates.
	local edges: { any } = {}
	for _, value in list do
		if ownerOf(value, ctx) == ctx.Sender then
			addUnique(edges, value)
			break
		end
	end
	for _, value in list do
		local owner = ownerOf(value, ctx)
		if owner ~= nil and owner ~= ctx.Sender then
			addUnique(edges, value)
			break
		end
	end
	addUnique(edges, list[1])
	addUnique(edges, list[#list])
	local entry = { List = list, Edges = edges }
	ctx.Cache[node] = entry
	return entry
end

-- Map and set keys ------------------------------------------------------------

-- Returns the number of possible map or set keys, or math.huge for a practically
-- unbounded set.
local function keySpace(node: Node, ctx: Ctx, path: string): number
	local kind = node.Kind
	local range = INT_RANGE[kind]
	if range then
		return range[2] - range[1] + 1
	elseif kind == "Bool" then
		return 2
	elseif kind == "Enum" or kind == "Literal" then
		return #node.Values
	elseif kind == "Int" then
		return node.Max - node.Min + 1
	elseif kind == "Float" and node.Step ~= nil then
		return floatGrid(node) + 1
	elseif kind == "EnumItem" then
		return #enumItems(node, ctx)
	elseif kind == "Instance" or kind == "Player" or kind == "AnyInstance" or kind == "Ref" or kind == "Handle" then
		return #instanceCandidates(node, ctx, path).List
	elseif kind == "Wrap" or kind == "Clamp" then
		return keySpace(node.Inner, ctx, path)
	elseif kind == "None" then
		return 0
	end
	return math.huge
end

-- Strip the wrappers so equal keys have the same identity once materialised.
local function unbox(node: Node, v: any): (Node, any)
	while v ~= nil do
		if node.Kind == "Optional" or node.Kind == "Clamp" then
			node = node.Inner
		elseif node.Kind == "Either" then
			node, v = node[v.X], v.V
		elseif node.Kind == "Wrap" and node.Refine ~= nil then
			node, v = node.Inner, v.V
		else
			break
		end
	end
	return node, v
end

local function keyId(node: Node, v: any, ctx: Ctx, attempt: number): any
	node, v = unbox(node, v)
	if v == nil then
		return nil
	end
	local kind = boxKind(v)
	if kind == "Wrap" then
		-- Give each ticket a distinct eight-byte preview without issuing a real one.
		local index = 0
		return Gen.Materialize(node, v, {
			Now = if ctx.Now then ctx.Now() else 0,
			Issue = function(_scope: string)
				index += 1
				return string.format("%04x%04x", attempt % 65536, index % 65536)
			end,
		})
	end
	if kind == "Timestamp" then
		local now = if ctx.Now then ctx.Now() else 0
		return math.floor((now + v.V) * 1000 + 0.5) % 16777216
	elseif node.Kind == "Float" then
		return if node.Step then gridIndex(node, v) else roundF32(v)
	elseif node.Kind == "Angle" then
		return math.floor((v % TWO_PI) * (65536 / TWO_PI) + 0.5) % 65536
	elseif kind ~= nil then
		return v
	end
	local t = typeof(v)
	if t == "number" or t == "string" or t == "boolean" or t == "Instance" or t == "table" or t == "EnumItem" then
		return v
	end
	return t .. ":" .. tostring(v)
end

-- Timestamp predicates need simulated time. Trying a sample must never issue a real
-- ticket.
local REFINE_ENV: Env = {
	Now = 0,
	Issue = function(_scope: string): any
		return string.rep("\0", 8)
	end,
}

local function refineEnv(ctx: Ctx): Env
	return if ctx.Now then { Now = ctx.Now(), Issue = REFINE_ENV.Issue } else REFINE_ENV
end

local gen: (node: Node, ctx: Ctx, profile: number?, path: string, depth: number) -> any

-- A wrapper or an Either can conceal an absent entry until the case runs.
local function present(node: Node, v: any, ctx: Ctx): boolean
	node, v = unbox(node, v)
	return v ~= nil and (node.Kind ~= "Wrap" or Gen.Materialize(node, v, refineEnv(ctx)) ~= nil)
end

local function generateEntry(
	node: Node,
	ctx: Ctx,
	profile: number?,
	path: string,
	depth: number,
	required: boolean
): any
	if not required then
		return gen(node, ctx, profile, path, depth)
	end
	local inner = if node.Kind == "Optional" then node.Inner else node
	for i = 1, REFINE_TRIES do
		local value = gen(inner, ctx, if i == 1 then profile else nil, path, depth)
		if present(inner, value, ctx) then
			return value
		end
	end
	error(`SignetTest.Fuzz: {path}: could not generate a present entry for Min; pass Cases`, 0)
end

-- Returns the edge count. A node with no edges always samples uniformly.
local function edgeCount(node: Node, ctx: Ctx, path: string): number
	local kind = node.Kind
	if INT_RANGE[kind] then
		return #intEdgesOf(node)
	elseif FLOAT_EDGES[kind] then
		return #FLOAT_EDGES[kind]
	elseif kind == "Int" then
		return #intEdgesOf(node)
	elseif kind == "Float" then
		return if plainFloat(node) then #FLOAT_EDGES.F32 else #floatEdges(node)
	elseif kind == "Clamp" or kind == "Wrap" then
		return edgeCount(node.Inner, ctx, path)
	elseif kind == "VarUInt" then
		return #VARUINT_EDGES
	elseif kind == "VarInt" then
		return #VARINT_EDGES
	elseif kind == "Angle" or kind == "Timestamp" then
		return 3
	elseif kind == "String" then
		return #stringEdges(node)
	elseif kind == "Buffer" then
		return if node.MaxLength >= 1 then 4 else 1
	elseif kind == "Bool" or kind == "Either" or kind == "Result" then
		return 2
	elseif kind == "Enum" or kind == "Literal" then
		return math.min(2, #node.Values)
	elseif kind == "Variant" then
		return math.min(2, #node.CaseOrder)
	elseif kind == "EnumItem" then
		return math.min(2, #enumItems(node, ctx))
	elseif kind == "Instance" or kind == "Player" or kind == "AnyInstance" or kind == "Ref" or kind == "Handle" then
		return #instanceCandidates(node, ctx, path).Edges
	elseif kind == "Custom" then
		local list = ctx.Custom[node.Custom.Id]
		return if list ~= nil then math.min(2, #list) else 0
	elseif kind == "Optional" then
		return math.max(1, edgeCount(node.Inner, ctx, path))
	elseif kind == "Array" then
		return 4
	elseif kind == "Map" or kind == "Set" then
		return 3
	elseif kind == "Unknown" then
		return 4
	elseif kind == "Ticket" or kind == "Struct" or kind == "Tuple" or kind == "None" then
		return 0
	end
	-- Vectors, CFrames, colours, UDims, ranges, sequences, dates and brick colours each
	-- have three edges.
	return 3
end

-- Use the profile's edge when available. Otherwise pick a random edge with probability
-- Edge or return nil for a uniform sample.
local function pickEdge(node: Node, ctx: Ctx, profile: number?, path: string): number?
	local count = edgeCount(node, ctx, path)
	if count == 0 then
		return nil
	end
	if profile ~= nil and profile <= count then
		return profile
	end
	if ctx.Edge > 0 and chance(ctx, ctx.Edge) then
		return randInt(ctx, 1, count)
	end
	return nil
end

-- Components and sequences ----------------------------------------------------

local function finiteScalar(node: Node?, ctx: Ctx, profile: number?, path: string, depth: number): number
	if node == nil then
		local k = pickEdge({ Kind = "F32" }, ctx, profile, path)
		return if k ~= nil then FLOAT_EDGES.F32[k] else randomF32(ctx, false)
	end
	return gen(node, ctx, profile, path, depth)
end

local function vectorOf(kind: string, parts: { number }): any
	if kind == "Vector3" then
		return Vector3.new(parts[1], parts[2], parts[3])
	end
	return Vector2.new(parts[1], parts[2])
end

-- Choosing right and up along distinct axes gives 24 rotations. The Lune host's Vector3
-- lacks methods, so the calculation uses plain numbers.
local ALIGNED: { CFrame }? = nil
local function alignedRotations(): { CFrame }
	if ALIGNED == nil then
		local list: { CFrame } = {}
		local axes = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }
		for _, x in axes do
			for _, y in axes do
				if x[1] * y[1] + x[2] * y[2] + x[3] * y[3] == 0 then
					local z = { x[2] * y[3] - x[3] * y[2], x[3] * y[1] - x[1] * y[3], x[1] * y[2] - x[2] * y[1] }
					table.insert(list, CFrame.new(0, 0, 0, x[1], y[1], z[1], x[2], y[2], z[2], x[3], y[3], z[3]))
				end
			end
		end
		ALIGNED = list
	end
	return ALIGNED :: { CFrame }
end

-- Returns a random rotation, restricted to the 24 axis-aligned choices for Aligned.
local function rotation(node: Node, ctx: Ctx): CFrame
	if node.Rotation == "Aligned" then
		local list = alignedRotations()
		return list[randInt(ctx, 1, #list)]
	end
	-- Normalising a point sampled uniformly inside the unit ball gives a uniform unit
	-- quaternion.
	local x, y, z, w = 0, 0, 0, 0
	local n = 0
	repeat
		x, y, z, w =
			Rng.Float(ctx.Rng) * 2 - 1,
			Rng.Float(ctx.Rng) * 2 - 1,
			Rng.Float(ctx.Rng) * 2 - 1,
			Rng.Float(ctx.Rng) * 2 - 1
		n = x * x + y * y + z * z + w * w
	until n > 1e-6 and n <= 1
	n = math.sqrt(n)
	return CFrame.new(0, 0, 0, x / n, y / n, z / n, w / n)
end

local function sequence(kind: string, count: number, ctx: Ctx, edge: number?): any
	local times = { 0 }
	for i = 2, count - 1 do
		times[i] = if edge ~= nil then (i - 1) / (count - 1) else Rng.Float(ctx.Rng)
	end
	table.sort(times)
	times[count] = 1
	if kind == "NumberSequence" then
		local points: { NumberSequenceKeypoint } = {}
		for i = 1, count do
			local value = if edge == 2
				then 1e6
				elseif edge == 3 then -1e6
				elseif edge ~= nil then 0
				else Rng.Float(ctx.Rng) * 200 - 100
			points[i] = NumberSequenceKeypoint.new(times[i], value, 0)
		end
		return NumberSequence.new(points)
	end
	local points: { ColorSequenceKeypoint } = {}
	for i = 1, count do
		local c = if edge == 2 then 1 elseif edge ~= nil then 0 else Rng.Float(ctx.Rng)
		points[i] = ColorSequenceKeypoint.new(times[i], Color3.new(c, c, c))
	end
	return ColorSequence.new(points)
end

-- Tries to generate `count` distinct map or set keys. A small key space or too many
-- repeated draws can leave fewer.
local function distinctKeys(node: Node, ctx: Ctx, count: number, profile: number?, path: string, depth: number): { any }
	local keys: { any } = {}
	local seen: { [any]: boolean } = {}
	local attempts = 0
	while #keys < count and attempts < 4 * count + 16 do
		attempts += 1
		local key = gen(node, ctx, if attempts == 1 then profile else nil, path, depth)
		if key ~= nil then
			local id = keyId(node, key, ctx, attempts)
			if id ~= nil and id == id and not seen[id] then
				seen[id] = true
				table.insert(keys, key)
			end
		end
	end
	-- Near the size of the key space, repeated draws can miss a required key. Fill the
	-- gaps in order for types we can enumerate.
	if #keys < count then
		local kind = node.Kind
		local range = INT_RANGE[kind]
		local limit = math.min(count, keySpace(node, ctx, path))
		for i = 1, limit do
			local key
			if range or kind == "Int" then
				key = (if range then range[1] else node.Min) + (i - 1)
			elseif kind == "Float" and node.Step ~= nil then
				key = gridValue(node, i - 1)
			elseif kind == "Enum" or kind == "Literal" then
				key = node.Values[i]
			elseif kind == "Bool" then
				key = i == 2
			else
				break
			end
			local id = keyId(node, key, ctx, attempts + i)
			if id ~= nil and not seen[id] then
				seen[id] = true
				table.insert(keys, key)
				if #keys == count then
					break
				end
			end
		end
	end
	return keys
end

local function plainValue(ctx: Ctx, depth: number): any
	local roll = randInt(ctx, 1, if depth >= 3 then 6 else 8)
	if roll == 1 then
		return chance(ctx, 0.5)
	elseif roll == 2 then
		return randInt(ctx, -1000, 1000)
	elseif roll == 3 then
		return Rng.Float(ctx.Rng) * 100
	elseif roll == 4 then
		return string.rep("x", randInt(ctx, 0, 8))
	elseif roll == 5 then
		return Vector3.new(randInt(ctx, -100, 100), randInt(ctx, -100, 100), randInt(ctx, -100, 100))
	elseif roll == 6 then
		return buffer.create(randInt(ctx, 0, 8))
	elseif roll == 7 then
		local list = {}
		for i = 1, randInt(ctx, 0, 4) do
			list[i] = plainValue(ctx, depth + 1)
		end
		return list
	end
	local map = {}
	for i = 1, randInt(ctx, 0, 3) do
		map["k" .. i] = plainValue(ctx, depth + 1)
	end
	return map
end

-- Generating values -----------------------------------------------------------

function gen(node: Node, ctx: Ctx, profile: number?, path: string, depth: number): any
	if depth > MAX_DEPTH then
		error(`SignetTest.Fuzz: {path}: the schema nests deeper than {MAX_DEPTH} levels`, 0)
	end
	ctx.Budget -= 1
	local kind = node.Kind
	local range = INT_RANGE[kind]
	if range then
		local k = pickEdge(node, ctx, profile, path)
		return if k ~= nil then intEdgesOf(node)[k] else randInt(ctx, range[1], range[2])
	elseif kind == "Int" then
		local k = pickEdge(node, ctx, profile, path)
		return if k ~= nil then intEdgesOf(node)[k] else randInt(ctx, node.Min, node.Max)
	elseif kind == "VarUInt" or kind == "VarInt" then
		local k = pickEdge(node, ctx, profile, path)
		if k ~= nil then
			return (if kind == "VarUInt" then VARUINT_EDGES else VARINT_EDGES)[k]
		end
		local bytes = randInt(ctx, 1, 8)
		if kind == "VarUInt" then
			return randInt(ctx, 0, math.min(2 ^ (7 * bytes) - 1, 2 ^ 53))
		end
		local half = math.min(2 ^ (7 * bytes - 1), 2 ^ 53)
		return randInt(ctx, -half, half - 1)
	elseif FLOAT_EDGES[kind] then
		local k = pickEdge(node, ctx, profile, path)
		if k ~= nil then
			return FLOAT_EDGES[kind][k]
		end
		if kind == "F16" then
			return randomF16(ctx)
		elseif kind == "F24" then
			return randomF24(ctx)
		elseif kind == "F32" or kind == "RawF32" then
			return randomF32(ctx, kind == "RawF32")
		end
		return randomF64(ctx, kind == "RawF64")
	elseif kind == "Float" then
		if plainFloat(node) then
			return gen({ Kind = "F32" }, ctx, profile, path, depth)
		end
		local k = pickEdge(node, ctx, profile, path)
		if k ~= nil then
			return floatEdges(node)[k]
		end
		if node.Step ~= nil then
			return gridValue(node, randInt(ctx, 0, floatGrid(node)))
		end
		return node.Min + Rng.Float(ctx.Rng) * (node.Max - node.Min)
	elseif kind == "Clamp" then
		return gen(node.Inner, ctx, profile, path, depth + 1)
	elseif kind == "Angle" then
		local k = pickEdge(node, ctx, profile, path)
		return if k ~= nil then ANGLE_EDGES[k] else Rng.Float(ctx.Rng) * TWO_PI
	elseif kind == "Timestamp" then
		local k = pickEdge(node, ctx, profile, path)
		local offset = if k == 1
			then 0
			elseif k == 2 then 0.05
			elseif k == 3 then -ctx.MaxRewind
			else -ctx.MaxRewind + Rng.Float(ctx.Rng) * (ctx.MaxRewind + 0.05)
		return box("Timestamp", offset)
	elseif kind == "Bool" then
		local k = pickEdge(node, ctx, profile, path)
		return if k ~= nil then k == 2 else chance(ctx, 0.5)
	elseif kind == "None" then
		return nil
	elseif kind == "String" then
		local k = pickEdge(node, ctx, profile, path)
		return if k ~= nil then stringEdges(node)[k] else randomString(node, ctx)
	elseif kind == "Buffer" then
		local k = pickEdge(node, ctx, profile, path)
		local max = node.MaxLength
		local min = node.MinLength or 0
		if k == 1 then
			return buffer.create(min)
		elseif k == 2 then
			return filledBuffer(max, 0)
		elseif k == 3 then
			return filledBuffer(max, 255)
		elseif k == 4 then
			return buffer.create(math.min(min + 1, max))
		end
		return Rng.Bytes(ctx.Rng, randInt(ctx, min, max))
	elseif kind == "Ticket" then
		return box("Ticket", node.Scope)
	elseif kind == "Enum" or kind == "Literal" then
		local values = node.Values
		local k = pickEdge(node, ctx, profile, path)
		return if k == 1 then values[1] elseif k == 2 then values[#values] else values[randInt(ctx, 1, #values)]
	elseif kind == "EnumItem" then
		local items = enumItems(node, ctx)
		local k = pickEdge(node, ctx, profile, path)
		return if k == 1 then items[1] elseif k == 2 then items[#items] else items[randInt(ctx, 1, #items)]
	elseif kind == "Instance" or kind == "Player" or kind == "AnyInstance" or kind == "Ref" or kind == "Handle" then
		local entry: any = instanceCandidates(node, ctx, path)
		local k = pickEdge(node, ctx, profile, path)
		return if k ~= nil then entry.Edges[k] else entry.List[randInt(ctx, 1, #entry.List)]
	elseif kind == "Vector3" or kind == "Vector2" then
		local dims = if kind == "Vector3" then 3 else 2
		local k = pickEdge(node, ctx, profile, path)
		local parts = {}
		if k ~= nil then
			-- Use the same edge for every component so all are zero, at their largest
			-- or at their smallest together.
			local component = node.Component or { Kind = "F32" }
			local value = gen(component, ctx, k, path, depth + 1)
			for i = 1, dims do
				parts[i] = value
			end
		else
			for i = 1, dims do
				parts[i] = finiteScalar(node.Component, ctx, nil, path, depth + 1)
			end
		end
		return vectorOf(kind, parts)
	elseif kind == "CFrame" then
		local k = pickEdge(node, ctx, profile, path)
		local position = node.Position or { Kind = "F32" }
		if k ~= nil then
			local p = gen(position, ctx, if k == 3 then 1 else k, path, depth + 1)
			if k == 3 then
				-- This matrix gives a half turn about the X axis.
				return CFrame.new(p, p, p, 1, 0, 0, 0, -1, 0, 0, 0, -1)
			end
			return CFrame.new(p, p, p)
		end
		local x = gen(position, ctx, nil, path, depth + 1)
		local y = gen(position, ctx, nil, path, depth + 1)
		local z = gen(position, ctx, nil, path, depth + 1)
		return CFrame.new(x, y, z) * rotation(node, ctx)
	elseif kind == "Color3" then
		local k = pickEdge(node, ctx, profile, path)
		if k == 1 then
			return Color3.new(0, 0, 0)
		elseif k == 2 then
			return Color3.new(1, 1, 1)
		elseif k == 3 then
			return Color3.new(1, 0, 0)
		end
		return Color3.new(randInt(ctx, 0, 255) / 255, randInt(ctx, 0, 255) / 255, randInt(ctx, 0, 255) / 255)
	elseif kind == "Color3Hdr" then
		local k = pickEdge(node, ctx, profile, path)
		if k ~= nil then
			local c = if k == 1 then 0 elseif k == 2 then F16_MAX else -F16_MAX
			return Color3.new(c, c, c)
		end
		return Color3.new(randomF16(ctx), randomF16(ctx), randomF16(ctx))
	elseif kind == "UDim" or kind == "UDim2" then
		local k = pickEdge(node, ctx, profile, path)
		local function one(): UDim
			if k == 1 then
				return UDim.new(0, 0)
			elseif k == 2 then
				return UDim.new(F32_MAX, 2147483647)
			elseif k == 3 then
				return UDim.new(-F32_MAX, -2147483648)
			end
			return UDim.new(roundF32(Rng.Float(ctx.Rng) * 3 - 1), randInt(ctx, -2147483648, 2147483647))
		end
		if kind == "UDim" then
			return one()
		end
		local x, y = one(), one()
		return UDim2.new(x.Scale, x.Offset, y.Scale, y.Offset)
	elseif kind == "BrickColor" then
		local k = pickEdge(node, ctx, profile, path)
		if k ~= nil then
			return BrickColor.new(if k == 1 then 1 elseif k == 2 then 1032 else 194)
		end
		return BrickColor.palette(randInt(ctx, 1, 127))
	elseif kind == "NumberRange" then
		local k = pickEdge(node, ctx, profile, path)
		if k == 1 then
			return NumberRange.new(0)
		elseif k == 2 then
			return NumberRange.new(F32_MAX)
		elseif k == 3 then
			return NumberRange.new(-F32_MAX, F32_MAX)
		end
		local a, b = roundF32(Rng.Float(ctx.Rng) * 2e6 - 1e6), roundF32(Rng.Float(ctx.Rng) * 2e6 - 1e6)
		return NumberRange.new(math.min(a, b), math.max(a, b))
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		local k = pickEdge(node, ctx, profile, path)
		local max = math.max(2, node.MaxLength)
		local count = if k == 1 or k == 3 then 2 elseif k == 2 then max else randInt(ctx, 2, max)
		return sequence(kind, count, ctx, k)
	elseif kind == "DateTime" then
		local k = pickEdge(node, ctx, profile, path)
		-- The last DateTime the engine accepts is 9999-12-31T23:59:59.999Z.
		local ms = if k == 1
			then 0
			elseif k == 2 then 253402300799999
			elseif k == 3 then 1
			else randInt(ctx, 0, 253402300799999)
		return DateTime.fromUnixTimestampMillis(ms)
	elseif kind == "Optional" then
		local k = pickEdge(node, ctx, profile, path)
		if k == 1 or (k == nil and chance(ctx, 0.5)) then
			return nil
		end
		return gen(node.Inner, ctx, if k ~= nil then k elseif profile ~= nil then profile else nil, path, depth + 1)
	elseif kind == "Array" then
		local max = node.MaxLength
		local min = node.MinLength or 0
		local k = pickEdge(node, ctx, profile, path)
		local count = if k == 1
			then min
			elseif k == 2 or k == 4 then max
			elseif k == 3 then math.min(min + 1, max)
			else randInt(ctx, min, max)
		-- A shorter array would be invalid, so Min takes precedence over the budget.
		count = math.max(min, math.min(count, ctx.Budget))
		local item = node.Item
		-- Holes can shorten the length Luau reports. Keep the first Min entries
		-- present.
		local inner = if profile ~= nil then profile else nil
		local out = table.create(count)
		if k == 4 and count > 0 then
			local one = generateEntry(item, ctx, inner, path .. "[1]", depth + 1, min > 0)
			for i = 1, count do
				out[i] = one
			end
			ctx.Budget -= count
			return out
		end
		for i = 1, count do
			out[i] = generateEntry(item, ctx, inner, `{path}[{i}]`, depth + 1, i <= min)
		end
		return out
	elseif kind == "Map" or kind == "Set" then
		local k = pickEdge(node, ctx, profile, path)
		local min = node.MinLength or 0
		local max = math.max(min, math.min(node.MaxLength, keySpace(node.Key, ctx, path)))
		local count = if k == 1
			then min
			elseif k == 2 then max
			elseif k == 3 then math.min(min + 1, max)
			else randInt(ctx, min, max)
		count = math.max(min, math.min(count, ctx.Budget))
		local inner = if profile ~= nil then profile else nil
		local out = {}
		local keys = distinctKeys(node.Key, ctx, count, inner, path .. "[key]", depth + 1)
		if #keys < min then
			error(`SignetTest.Fuzz: {path}: could not make the {min} distinct keys its Min needs; pass Cases`, 0)
		end
		local value = node.Value
		for i, key in keys do
			if kind == "Set" then
				out[key] = true
			else
				out[key] = generateEntry(value, ctx, inner, path .. "[value]", depth + 1, i <= min)
			end
		end
		return out
	elseif kind == "Struct" then
		local out = {}
		for _, key in node.FieldOrder do
			out[key] = gen(node.Fields[key], ctx, profile, path .. "." .. key, depth + 1)
		end
		return out
	elseif kind == "Tuple" then
		local out = {}
		for i, item in node.Items do
			out[i] = gen(item, ctx, profile, `argument {i}`, depth + 1)
		end
		return out
	elseif kind == "Variant" then
		local order = node.CaseOrder
		local k = pickEdge(node, ctx, profile, path)
		local name = if k == 1 then order[1] elseif k == 2 then order[#order] else order[randInt(ctx, 1, #order)]
		return { Type = name, Value = gen(node.Cases[name], ctx, profile, path .. "." .. name, depth + 1) }
	elseif kind == "Either" then
		local k = pickEdge(node, ctx, profile, path)
		local side = if k == 1 then "A" elseif k == 2 then "B" elseif chance(ctx, 0.5) then "A" else "B"
		return box("Either", gen(node[side], ctx, profile, path, depth + 1), side)
	elseif kind == "Result" then
		local k = pickEdge(node, ctx, profile, path)
		local ok = if k == 1 then true elseif k == 2 then false else chance(ctx, 0.5)
		if ok then
			return { Ok = true, Value = gen(node.Ok, ctx, profile, path .. ".Value", depth + 1) }
		end
		return { Ok = false, Error = gen(node.Err, ctx, profile, path .. ".Error", depth + 1) }
	elseif kind == "Wrap" then
		local sample = box("Wrap", gen(node.Inner, ctx, profile, path, depth + 1))
		-- A t.Refine or a converter can refuse a value that the inner schema allows,
		-- and the case can only use one that passes.
		local why
		for _ = 1, REFINE_TRIES do
			local ok, err = pcall(Gen.Materialize, node, sample, refineEnv(ctx))
			if ok then
				return sample
			end
			why = err
			sample = box("Wrap", gen(node.Inner, ctx, nil, path, depth + 1))
		end
		local by = if node.Refine ~= nil then `t.Refine ({node.Refine})` else `t.Wrap's FromWire ({why})`
		error(`SignetTest.Fuzz: {path}: no value passed {by} in {REFINE_TRIES} tries; pass Cases`, 0)
	elseif kind == "Custom" then
		local id = node.Custom.Id
		local list = ctx.Custom[id]
		if list == nil or #list == 0 then
			error(
				`SignetTest.Fuzz: {path}: t.Custom "{id}" needs sample values: pass Custom = \{ ["{id}"] = \{ ... \} \}`,
				0
			)
		end
		local k = pickEdge(node, ctx, profile, path)
		return if k == 1 then list[1] elseif k == 2 then list[#list] else list[randInt(ctx, 1, #list)]
	elseif kind == "Unknown" then
		local k = pickEdge(node, ctx, profile, path)
		if k == 1 then
			return nil
		elseif k == 2 then
			local nested: any = {}
			for _ = 2, 16 do
				nested = { nested }
			end
			return nested
		elseif k == 3 then
			return {}
		elseif k == 4 then
			return string.rep("a", math.max(0, node.MaxLength - 16))
		end
		return plainValue(ctx, 0)
	end
	error(`SignetTest.Fuzz: {path}: Fuzz does not know the schema kind {tostring(kind)}`, 0)
end

-- Generates a schema-valid value, optionally selecting an edge profile.
function Gen.Value(node: Node, ctx: Ctx, profile: number?, path: string?): any
	ctx.Budget = BUDGET
	return gen(node, ctx, profile, path or "data", 0)
end

-- Builds a generator node for a tuple member's argument list.
function Gen.Tuple(nodes: { Node }): Node
	return { Kind = "Tuple", Items = nodes }
end

-- Returns the number of edge profiles to sweep for this schema.
function Gen.Profiles(node: Node, ctx: Ctx): number
	local best = 0
	local function walk(n: Node, depth: number)
		if depth > MAX_DEPTH then
			return
		end
		local ok, count = pcall(edgeCount, n, ctx, "data")
		if ok and count > best then
			best = count
		end
		local kind = n.Kind
		if kind == "Struct" then
			for _, key in n.FieldOrder do
				walk(n.Fields[key], depth + 1)
			end
		elseif kind == "Tuple" then
			for _, item in n.Items do
				walk(item, depth + 1)
			end
		elseif kind == "Array" then
			walk(n.Item, depth + 1)
		elseif kind == "Map" then
			walk(n.Key, depth + 1)
			walk(n.Value, depth + 1)
		elseif kind == "Set" then
			walk(n.Key, depth + 1)
		elseif kind == "Optional" or kind == "Clamp" or kind == "Wrap" then
			walk(n.Inner, depth + 1)
		elseif kind == "Either" then
			walk(n.A, depth + 1)
			walk(n.B, depth + 1)
		elseif kind == "Result" then
			walk(n.Ok, depth + 1)
			walk(n.Err, depth + 1)
		elseif kind == "Variant" then
			for _, name in n.CaseOrder do
				walk(n.Cases[name], depth + 1)
			end
		end
	end
	walk(node, 0)
	return math.min(best, MAX_PROFILES)
end

-- Resolving values for a case -------------------------------------------------

local function copyPlain(v: any, depth: number): any
	if typeof(v) == "table" and getmetatable(v) == nil and depth < 64 then
		local out = {}
		for key, value in v do
			out[copyPlain(key, depth + 1)] = copyPlain(value, depth + 1)
		end
		return out
	elseif typeof(v) == "buffer" then
		local b = buffer.create(buffer.len(v))
		buffer.copy(b, 0, v)
		return b
	end
	return v
end

local function materialize(node: Node, v: any, env: Env): any
	local kind = node.Kind
	if v == nil then
		return nil
	elseif kind == "Optional" or kind == "Clamp" then
		return materialize(node.Inner, v, env)
	end
	local boxed = boxKind(v)
	if boxed == "Timestamp" then
		return env.Now + v.V
	elseif boxed == "Ticket" then
		return env.Issue(v.V)
	elseif boxed == "Wrap" then
		return node.FromWire(materialize(node.Inner, v.V, env))
	elseif boxed == "Either" then
		return materialize(node[v.X], v.V, env)
	end
	if kind == "Struct" then
		local out = {}
		for _, key in node.FieldOrder do
			out[key] = materialize(node.Fields[key], v[key], env)
		end
		return out
	elseif kind == "Tuple" then
		local out = {}
		for i, item in node.Items do
			out[i] = materialize(item, v[i], env)
		end
		return out
	elseif kind == "Array" then
		local out = table.create(#v)
		for i, item in v do
			out[i] = materialize(node.Item, item, env)
		end
		return out
	elseif kind == "Map" or kind == "Set" then
		local out = {}
		for key, value in v do
			out[materialize(node.Key, key, env)] = if kind == "Set" then true else materialize(node.Value, value, env)
		end
		return out
	elseif kind == "Variant" then
		return { Type = v.Type, Value = materialize(node.Cases[v.Type], v.Value, env) }
	elseif kind == "Result" then
		if v.Ok then
			return { Ok = true, Value = materialize(node.Ok, v.Value, env) }
		end
		return { Ok = false, Error = materialize(node.Err, v.Error, env) }
	elseif kind == "Buffer" or kind == "Unknown" or kind == "Custom" then
		return copyPlain(v, 0)
	end
	return v
end

-- Resolves abstract timestamps and tickets for the current case.
function Gen.Materialize(node: Node, v: any, env: Env): any
	return materialize(node, v, env)
end

type Try = (candidate: any) -> boolean

local shrink: (node: Node, v: any, ctx: Ctx, try: Try, depth: number) -> boolean

-- Shrinking values ------------------------------------------------------------

-- Profile 1 gives the simplest value, such as zero, an empty string or collection,
-- false, nil, the first member, the identity or the current time.
local function simplest(node: Node, ctx: Ctx): any
	local saved = ctx.Edge
	ctx.Edge = 0
	ctx.Budget = BUDGET
	local ok, value = pcall(gen, node, ctx, 1, "data", 0)
	ctx.Edge = saved
	return if ok then value else nil
end

local function differs(a: any, b: any): boolean
	if type(a) == "number" and type(b) == "number" then
		return not sameNumber(a, b)
	end
	return a ~= b
end

local function numberCandidates(v: number, s: number, integer: boolean, snap: ((number) -> number)?): { number }
	local out: { number } = {}
	local function add(x: number)
		if snap ~= nil then
			x = snap(x)
		end
		if differs(x, v) then
			for _, y in out do
				if sameNumber(x, y) then
					return
				end
			end
			table.insert(out, x)
		end
	end
	add(s)
	if v ~= v or v == math.huge or v == -math.huge then
		return out
	end
	if not integer then
		add(if v >= 0 then math.floor(v) else math.ceil(v))
	end
	local d = v - s
	local step = d / 2
	step = if step >= 0 then math.floor(step) else math.ceil(step)
	while math.abs(step) >= 1 do
		add(v - step)
		step /= 2
		step = if step >= 0 then math.floor(step) else math.ceil(step)
	end
	if integer and math.abs(d) >= 1 then
		add(v - (if d > 0 then 1 else -1))
	end
	return out
end

local function tryAll(list: { any }, try: Try): boolean
	for _, candidate in list do
		if try(candidate) then
			return true
		end
	end
	return false
end

local function continuation(s: string, i: number): boolean
	local byte = string.byte(s, i)
	return byte ~= nil and byte >= 0x80 and byte <= 0xBF
end

-- Returns the longest prefix that fits in `bytes` without splitting a character.
local function utf8Prefix(s: string, bytes: number): string
	if #s <= bytes then
		return s
	end
	local cut = bytes
	while cut > 0 and continuation(s, cut + 1) do
		cut -= 1
	end
	return string.sub(s, 1, cut)
end

local function withoutLast(s: string): string
	local i = #s
	while i > 1 and continuation(s, i) do
		i -= 1
	end
	return string.sub(s, 1, i - 1)
end

local function scalarShrink(node: Node, v: any, ctx: Ctx, try: Try): boolean
	local kind = node.Kind
	local range = INT_RANGE[kind]
	if range or kind == "Int" then
		return tryAll(numberCandidates(v, intEdgesOf(node)[1], true), try)
	elseif kind == "VarUInt" or kind == "VarInt" then
		return tryAll(numberCandidates(v, 0, true), try)
	elseif FLOAT_EDGES[kind] or plainFloat(node) then
		return tryAll(numberCandidates(v, 0, false), try)
	elseif kind == "Float" then
		local snap: ((number) -> number)? = nil
		if node.Step ~= nil then
			local kmax = floatGrid(node)
			snap = function(x: number): number
				return gridValue(node, math.clamp(gridIndex(node, x), 0, kmax))
			end
		else
			snap = function(x: number): number
				return math.clamp(x, node.Min, node.Max)
			end
		end
		return tryAll(numberCandidates(v, floatSimplest(node), false, snap), try)
	elseif kind == "Angle" then
		return tryAll(numberCandidates(v, 0, false), try)
	elseif kind == "Bool" then
		return v == true and try(false)
	elseif kind == "String" then
		local min = node.MinLength or 0
		local out = {}
		for _, s in { string.rep("a", min), utf8Prefix(v, math.max(min, #v // 2)), withoutLast(v) } do
			if #s >= min and s ~= v and not table.find(out, s) then
				table.insert(out, s)
			end
		end
		return tryAll(out, try)
	elseif kind == "Buffer" then
		local n = buffer.len(v)
		local min = node.MinLength or 0
		if n <= min then
			return false
		end
		if try(buffer.create(min)) then
			return true
		end
		if n >= 2 and n // 2 >= min then
			local half = buffer.create(n // 2)
			buffer.copy(half, 0, v, 0, n // 2)
			return try(half)
		end
		return false
	elseif kind == "Enum" or kind == "Literal" then
		local values = node.Values
		local i = table.find(values, v) or 1
		local out = {}
		if i > 1 then
			table.insert(out, values[1])
			if i > 2 then
				table.insert(out, values[i - 1])
			end
		end
		return tryAll(out, try)
	elseif kind == "EnumItem" then
		local items = enumItems(node, ctx)
		return v ~= items[1] and try(items[1])
	elseif kind == "Instance" or kind == "Player" or kind == "AnyInstance" or kind == "Ref" or kind == "Handle" then
		local entry: any = instanceCandidates(node, ctx, "data")
		local out = {}
		for _, candidate in { entry.Edges[1], entry.List[1] } do
			if candidate ~= v and not table.find(out, candidate) then
				table.insert(out, candidate)
			end
		end
		return tryAll(out, try)
	elseif kind == "Custom" then
		local list = ctx.Custom[node.Custom.Id]
		return list ~= nil and list[1] ~= v and try(list[1])
	end
	-- Try the simplest value first. Vectors and CFrames can also shrink one component
	-- at a time.
	local s = simplest(node, ctx)
	if s ~= nil and s ~= v then
		return try(s)
	end
	return false
end

local function vectorShrink(node: Node, v: any, ctx: Ctx, try: Try, depth: number): boolean
	local dims = if node.Kind == "Vector3" then 3 else 2
	local parts = if dims == 3 then { v.X, v.Y, v.Z } else { v.X, v.Y }
	local s = simplest(node, ctx)
	if s ~= nil and s ~= v and try(s) then
		return true
	end
	local component = node.Component or { Kind = "F32" }
	for i = 1, dims do
		local stop = shrink(component, parts[i], ctx, function(c: any): boolean
			local copy = table.clone(parts)
			copy[i] = c
			return try(vectorOf(node.Kind, copy))
		end, depth + 1)
		if stop then
			return true
		end
	end
	return false
end

local function cframeShrink(node: Node, v: any, ctx: Ctx, try: Try, depth: number): boolean
	local position = v.Position
	local rotationOnly = v - position
	local s = simplest(node, ctx)
	if s ~= nil and s ~= v and try(s) then
		return true
	end
	if rotationOnly ~= CFrame.new() and try(CFrame.new(position)) then
		return true
	end
	local component = node.Position or { Kind = "F32" }
	local parts = { position.X, position.Y, position.Z }
	for i = 1, 3 do
		local stop = shrink(component, parts[i], ctx, function(c: any): boolean
			local copy = table.clone(parts)
			copy[i] = c
			return try(CFrame.new(copy[1], copy[2], copy[3]) * rotationOnly)
		end, depth + 1)
		if stop then
			return true
		end
	end
	return false
end

-- Shrinking containers --------------------------------------------------------

local function arrayShrink(node: Node, v: { any }, ctx: Ctx, try: Try, depth: number): boolean
	local n = #v
	if n == 0 then
		return false
	end
	if try({}) then
		return true
	end
	if n >= 2 then
		local h = n // 2
		if try(table.move(v, 1, h, 1, table.create(h))) then
			return true
		end
		if try(table.move(v, h + 1, n, 1, table.create(n - h))) then
			return true
		end
	end
	-- A failure may depend on the maximum length. Simplify every item at once without
	-- shortening the array.
	local s = simplest(node.Item, ctx)
	local all = table.create(n)
	local changed = false
	for i = 1, n do
		all[i] = s
		if differs(v[i], s) then
			changed = true
		end
	end
	if changed and try(all) then
		return true
	end
	for i = 1, math.min(n, 16) do
		local copy = table.clone(v)
		table.remove(copy, i)
		if try(copy) then
			return true
		end
	end
	for i = 1, n do
		local stop = shrink(node.Item, v[i], ctx, function(c: any): boolean
			local copy = table.clone(v)
			copy[i] = c
			return try(copy)
		end, depth + 1)
		if stop then
			return true
		end
	end
	return false
end

local function mapShrink(node: Node, v: { [any]: any }, ctx: Ctx, try: Try, depth: number): boolean
	local keys = {}
	local min = node.MinLength or 0
	for key, value in v do
		if min == 0 or node.Kind == "Set" or present(node.Value, value, ctx) then
			table.insert(keys, key)
		end
	end
	if #keys == 0 then
		return false
	end
	if min == 0 and try({}) then
		return true
	end
	if #keys > min then
		for i = 1, math.min(#keys, 16) do
			local copy = table.clone(v)
			copy[keys[i]] = nil
			if try(copy) then
				return true
			end
		end
	end
	if node.Kind == "Map" then
		for _, key in keys do
			local stop = shrink(node.Value, v[key], ctx, function(c: any): boolean
				if #keys <= min and not present(node.Value, c, ctx) then
					return false
				end
				local copy = table.clone(v)
				copy[key] = c
				return try(copy)
			end, depth + 1)
			if stop then
				return true
			end
		end
	end
	return false
end

function shrink(node: Node, v: any, ctx: Ctx, try: Try, depth: number): boolean
	if depth > MAX_DEPTH then
		return false
	end
	local kind = node.Kind
	if kind == "Optional" then
		if v == nil then
			return false
		end
		if try(nil) then
			return true
		end
		return shrink(node.Inner, v, ctx, try, depth + 1)
	elseif kind == "Clamp" then
		return shrink(node.Inner, v, ctx, try, depth + 1)
	elseif kind == "None" or v == nil then
		return false
	end
	local boxed = boxKind(v)
	if boxed == "Timestamp" then
		local out = {}
		for _, offset in numberCandidates(v.V, 0, false) do
			table.insert(out, box("Timestamp", offset))
		end
		return tryAll(out, try)
	elseif boxed == "Ticket" then
		return false
	elseif boxed == "Wrap" then
		return shrink(node.Inner, v.V, ctx, function(c: any): boolean
			local sample = box("Wrap", c)
			return pcall(Gen.Materialize, node, sample, refineEnv(ctx)) and try(sample)
		end, depth + 1)
	elseif boxed == "Either" then
		return shrink(node[v.X], v.V, ctx, function(c: any): boolean
			return try(box("Either", c, v.X))
		end, depth + 1)
	end
	if kind == "Struct" or kind == "Tuple" then
		local keys = if kind == "Struct" then node.FieldOrder else nil
		local count = if kind == "Struct" then #node.FieldOrder else #node.Items
		for i = 1, count do
			local key: any = if keys ~= nil then keys[i] else i
			local field = if keys ~= nil then node.Fields[key] else node.Items[i]
			local stop = shrink(field, v[key], ctx, function(c: any): boolean
				local copy = table.clone(v)
				copy[key] = c
				return try(copy)
			end, depth + 1)
			if stop then
				return true
			end
		end
		return false
	elseif kind == "Array" then
		local min = node.MinLength or 0
		if min == 0 then
			return arrayShrink(node, v, ctx, try, depth)
		end
		return arrayShrink(node, v, ctx, function(candidate: any): boolean
			for i = 1, min do
				if not present(node.Item, candidate[i], ctx) then
					return false
				end
			end
			return try(candidate)
		end, depth)
	elseif kind == "Map" or kind == "Set" then
		return mapShrink(node, v, ctx, try, depth)
	elseif kind == "Variant" then
		local first = node.CaseOrder[1]
		if v.Type ~= first then
			local s = simplest(node.Cases[first], ctx)
			if try({ Type = first, Value = s }) then
				return true
			end
		end
		return shrink(node.Cases[v.Type], v.Value, ctx, function(c: any): boolean
			return try({ Type = v.Type, Value = c })
		end, depth + 1)
	elseif kind == "Result" then
		if v.Ok then
			return shrink(node.Ok, v.Value, ctx, function(c: any): boolean
				return try({ Ok = true, Value = c })
			end, depth + 1)
		end
		return shrink(node.Err, v.Error, ctx, function(c: any): boolean
			return try({ Ok = false, Error = c })
		end, depth + 1)
	elseif kind == "Vector3" or kind == "Vector2" then
		return vectorShrink(node, v, ctx, try, depth)
	elseif kind == "CFrame" then
		return cframeShrink(node, v, ctx, try, depth)
	elseif kind == "Unknown" then
		if try(nil) then
			return true
		end
		return typeof(v) == "table" and getmetatable(v) == nil and next(v) ~= nil and try({})
	end
	return scalarShrink(node, v, ctx, try)
end

-- Tries simpler values and stops at the first one the callback accepts.
function Gen.Shrink(node: Node, v: any, ctx: Ctx, try: Try): boolean
	return shrink(node, v, ctx, try, 0)
end

-- Luau literals for replay ----------------------------------------------------

local function number(x: number): string
	if x ~= x then
		return "0 / 0"
	elseif x == math.huge then
		return "math.huge"
	elseif x == -math.huge then
		return "-math.huge"
	elseif x == 0 then
		return if 1 / x < 0 then "-0" else "0"
	elseif x == math.floor(x) and math.abs(x) < 2 ^ 53 then
		return string.format("%d", x)
	end
	for digits = 1, 17 do
		local s = string.format(`%.{digits}g`, x)
		if tonumber(s) == x then
			return s
		end
	end
	return string.format("%.17g", x)
end

local function number32(x: number): string
	if x ~= x or x == math.huge or x == -math.huge or x == 0 or (x == math.floor(x) and math.abs(x) < 2 ^ 24) then
		return number(x)
	end
	for digits = 1, 9 do
		local s = string.format(`%.{digits}g`, x)
		local back = tonumber(s)
		if back ~= nil and roundF32(back) == roundF32(x) then
			return s
		end
	end
	return number(x)
end

local function quote(s: string): string
	local parts = { '"' }
	-- Invalid UTF-8 cannot be copied from the output window.
	local text = utf8.len(s) ~= nil
	for _, code in { string.byte(s, 1, -1) } do
		if code == 34 then
			table.insert(parts, '\\"')
		elseif code == 92 then
			table.insert(parts, "\\\\")
		elseif code == 10 then
			table.insert(parts, "\\n")
		elseif code == 9 then
			table.insert(parts, "\\t")
		elseif code < 32 or code == 127 or (code > 127 and not text) then
			-- A following digit could extend a shorter escape.
			table.insert(parts, string.format("\\%03d", code))
		else
			table.insert(parts, string.char(code))
		end
	end
	table.insert(parts, '"')
	return table.concat(parts)
end

local function stringLiteral(s: string): string
	if #s >= 16 then
		for unit = 1, 4 do
			if #s % unit == 0 then
				local piece = string.sub(s, 1, unit)
				if string.rep(piece, #s // unit) == s then
					return `string.rep({quote(piece)}, {#s // unit})`
				end
			end
		end
		-- The multibyte edge fills the byte limit with one repeated two- to four-byte
		-- character and ASCII padding.
		local first = string.match(s, "^[\194-\244][\128-\191]*")
		if first ~= nil then
			local count = 0
			local at = 1
			while string.sub(s, at, at + #first - 1) == first do
				count += 1
				at += #first
			end
			local rest = string.sub(s, at)
			if count >= 4 and (rest == "" or string.rep(string.sub(rest, 1, 1), #rest) == rest) then
				local tail = if rest == "" then "" else ` .. string.rep({quote(string.sub(rest, 1, 1))}, {#rest})`
				return `string.rep({quote(first)}, {count}){tail}`
			end
		end
	end
	return quote(s)
end

local IDENT = "^[%a_][%w_]*$"
local KEYWORDS = {
	["and"] = true,
	["break"] = true,
	["do"] = true,
	["else"] = true,
	["elseif"] = true,
	["end"] = true,
	["false"] = true,
	["for"] = true,
	["function"] = true,
	["if"] = true,
	["in"] = true,
	["local"] = true,
	["nil"] = true,
	["not"] = true,
	["or"] = true,
	["repeat"] = true,
	["return"] = true,
	["then"] = true,
	["true"] = true,
	["until"] = true,
	["while"] = true,
	["continue"] = true,
}

local function keyLiteral(key: any, render: (any) -> string): string
	if type(key) == "string" and string.match(key, IDENT) and not KEYWORDS[key] then
		return key
	end
	return `[{render(key)}]`
end

-- Keeps short groups on one line and indents longer ones by one tab per level.
local function group(open: string, parts: { string }, close: string, indent: string): string
	if #parts == 0 then
		return open .. close
	end
	local line = open .. " " .. table.concat(parts, ", ") .. " " .. close
	if #line <= 100 and not string.find(line, "\n", 1, true) then
		return line
	end
	local inner = indent .. "\t"
	local short = true
	for _, part in parts do
		if #part > 24 or string.find(part, "\n", 1, true) then
			short = false
			break
		end
	end
	if short then
		-- Pack short items such as numbers and small strings into lines of about 100
		-- columns.
		local lines: { string }, current = {}, ""
		for _, part in parts do
			local piece = part .. ","
			if current ~= "" and #inner + #current + 1 + #piece > 100 then
				table.insert(lines, current)
				current = piece
			else
				current = if current == "" then piece else current .. " " .. piece
			end
		end
		table.insert(lines, current)
		return open .. "\n" .. inner .. table.concat(lines, "\n" .. inner) .. "\n" .. indent .. close
	end
	return open .. "\n" .. inner .. table.concat(parts, ",\n" .. inner) .. ",\n" .. indent .. close
end

local function datatypeLiteral(v: any, indent: string): string?
	local t = typeof(v)
	if t == "Vector3" or t == "vector" then
		return `Vector3.new({number32(v.X)}, {number32(v.Y)}, {number32(v.Z)})`
	elseif t == "Vector2" then
		return `Vector2.new({number32(v.X)}, {number32(v.Y)})`
	elseif t == "CFrame" then
		local c = { v:GetComponents() }
		if v - v.Position == CFrame.new() then
			return `CFrame.new({number32(c[1])}, {number32(c[2])}, {number32(c[3])})`
		end
		local parts = {}
		for i = 1, 12 do
			parts[i] = number32(c[i])
		end
		return "CFrame.new(" .. table.concat(parts, ", ") .. ")"
	elseif t == "Color3" then
		return `Color3.new({number32(v.R)}, {number32(v.G)}, {number32(v.B)})`
	elseif t == "UDim" then
		return `UDim.new({number32(v.Scale)}, {number(v.Offset)})`
	elseif t == "UDim2" then
		return `UDim2.new({number32(v.X.Scale)}, {number(v.X.Offset)}, {number32(v.Y.Scale)}, {number(v.Y.Offset)})`
	elseif t == "BrickColor" then
		return `BrickColor.new({number(v.Number)})`
	elseif t == "NumberRange" then
		return `NumberRange.new({number32(v.Min)}, {number32(v.Max)})`
	elseif t == "DateTime" then
		return `DateTime.fromUnixTimestampMillis({number(v.UnixTimestampMillis)})`
	elseif t == "EnumItem" then
		return tostring(v)
	elseif t == "NumberSequence" then
		local parts = {}
		for _, k in v.Keypoints do
			table.insert(
				parts,
				`NumberSequenceKeypoint.new({number32(k.Time)}, {number32(k.Value)}, {number32(k.Envelope)})`
			)
		end
		return "NumberSequence.new(" .. group("{", parts, "}", indent) .. ")"
	elseif t == "ColorSequence" then
		local parts = {}
		for _, k in v.Keypoints do
			local c = k.Value
			table.insert(
				parts,
				`ColorSequenceKeypoint.new({number32(k.Time)}, Color3.new({number32(c.R)}, {number32(c.G)}, {number32(
					c.B
				)}))`
			)
		end
		return "ColorSequence.new(" .. group("{", parts, "}", indent) .. ")"
	elseif t == "buffer" then
		local n = buffer.len(v)
		local zeros = true
		for i = 0, n - 1 do
			if buffer.readu8(v, i) ~= 0 then
				zeros = false
				break
			end
		end
		if zeros then
			return `buffer.create({n})`
		end
		return `buffer.fromstring({stringLiteral(buffer.tostring(v))})`
	end
	return nil
end

-- Values without a schema -----------------------------------------------------

-- Formats plain values for t.Unknown, t.Custom and t.Wrap, including tables without a
-- struct schema.
local function plainLiteral(v: any, label: (any) -> string?, indent: string, depth: number): string
	if v == nil then
		return "nil"
	elseif type(v) == "boolean" then
		return tostring(v)
	elseif type(v) == "number" then
		return number(v)
	elseif type(v) == "string" then
		return stringLiteral(v)
	end
	local named = label(v)
	if named ~= nil then
		return named
	end
	local data = datatypeLiteral(v, indent)
	if data ~= nil then
		return data
	end
	if typeof(v) == "table" and getmetatable(v) == nil and depth < 64 then
		local parts = {}
		local n = #v
		for i = 1, n do
			parts[i] = plainLiteral(v[i], label, indent .. "\t", depth + 1)
		end
		local keys = {}
		for key in v do
			if not (type(key) == "number" and key >= 1 and key <= n and key == key // 1) then
				table.insert(keys, key)
			end
		end
		table.sort(keys, function(a: any, b: any): boolean
			return tostring(a) < tostring(b)
		end)
		for _, key in keys do
			local render = function(k: any): string
				return plainLiteral(k, label, indent .. "\t", depth + 1)
			end
			table.insert(parts, `{keyLiteral(key, render)} = {plainLiteral(v[key], label, indent .. "\t", depth + 1)}`)
		end
		return group("{", parts, "}", indent)
	end
	return `nil --[[ {typeof(v)} {tostring(v)} ]]`
end

local literal: (node: Node, v: any, label: (any) -> string?, indent: string, depth: number) -> string

local STUB_ENV: Env = {
	Now = 0,
	Issue = function(_scope: string): any
		error("a t.Ticket inside a t.Wrap")
	end,
}

-- Checks whether plainLiteral can rebuild the value from source, including engine
-- datatypes.
local function printable(v: any, depth: number): boolean
	local t = typeof(v)
	if v == nil or t == "boolean" or t == "number" or t == "string" or t == "buffer" then
		return true
	elseif t == "table" then
		if getmetatable(v) ~= nil or depth > 64 then
			return false
		end
		for key, value in v do
			if not printable(key, depth + 1) or not printable(value, depth + 1) then
				return false
			end
		end
		return true
	end
	return t == "Vector3"
		or t == "vector"
		or t == "Vector2"
		or t == "CFrame"
		or t == "Color3"
		or t == "UDim"
		or t == "UDim2"
		or t == "BrickColor"
		or t == "NumberRange"
		or t == "DateTime"
		or t == "EnumItem"
		or t == "NumberSequence"
		or t == "ColorSequence"
end

function literal(node: Node, v: any, label: (any) -> string?, indent: string, depth: number): string
	local kind = node.Kind
	if v == nil then
		return "nil"
	elseif depth > MAX_DEPTH then
		return plainLiteral(v, label, indent, depth)
	elseif kind == "Optional" or kind == "Clamp" then
		return literal(node.Inner, v, label, indent, depth + 1)
	end
	local boxed = boxKind(v)
	if boxed == "Timestamp" then
		local offset = v.V
		return if offset == 0 then "now" elseif offset > 0 then `now + {number(offset)}` else `now - {number(-offset)}`
	elseif boxed == "Ticket" then
		return `sim.ServerNet.Server.Issue(player, {quote(v.V)})`
	elseif boxed == "Wrap" then
		if node.Refine ~= nil then
			return literal(node.Inner, v.V, label, indent, depth + 1)
		end
		-- Prefer the game value from FromWire when it prints as plain data. Otherwise
		-- print the wire value.
		local ok, game = pcall(function(): any
			return node.FromWire(materialize(node.Inner, v.V, STUB_ENV))
		end)
		if ok and printable(game, 0) then
			return plainLiteral(game, label, indent, depth + 1)
		end
		return `{literal(node.Inner, v.V, label, indent, depth + 1)} --[[ the wire value: pass it through FromWire ]]`
	elseif boxed == "Either" then
		return literal(node[v.X], v.V, label, indent, depth + 1)
	end
	if kind == "Struct" then
		local parts = {}
		for _, key in node.FieldOrder do
			if v[key] ~= nil then
				local render = function(k: any): string
					return quote(k)
				end
				table.insert(
					parts,
					`{keyLiteral(key, render)} = {literal(node.Fields[key], v[key], label, indent .. "\t", depth + 1)}`
				)
			end
		end
		return group("{", parts, "}", indent)
	elseif kind == "Tuple" then
		local parts = {}
		for i, item in node.Items do
			parts[i] = literal(item, v[i], label, indent .. "\t", depth + 1)
		end
		return group("{", parts, "}", indent)
	elseif kind == "Array" then
		local n = #v
		local parts: { string } = {}
		local same = n >= 4
		for i = 1, n do
			parts[i] = literal(node.Item, v[i], label, indent .. "\t", depth + 1)
			if same and i > 1 and parts[i] ~= parts[1] then
				same = false
			end
		end
		if same then
			-- >Each element is encoded separately, so repeated values can share a
			-- table.
			return `table.create({n}, {parts[1]})`
		end
		return group("{", parts, "}", indent)
	elseif kind == "Map" or kind == "Set" then
		local entries = {}
		for key, value in v do
			table.insert(entries, {
				Key = literal(node.Key, key, label, indent .. "\t", depth + 1),
				Value = if kind == "Set" then "true" else literal(node.Value, value, label, indent .. "\t", depth + 1),
			})
		end
		table.sort(entries, function(a: any, b: any): boolean
			return a.Key < b.Key
		end)
		local parts = {}
		for _, entry in entries do
			table.insert(parts, `[{entry.Key}] = {entry.Value}`)
		end
		return group("{", parts, "}", indent)
	elseif kind == "Variant" then
		return group("{", {
			`Type = {quote(v.Type)}`,
			`Value = {literal(node.Cases[v.Type], v.Value, label, indent .. "\t", depth + 1)}`,
		}, "}", indent)
	elseif kind == "Result" then
		if v.Ok then
			return group(
				"{",
				{ "Ok = true", `Value = {literal(node.Ok, v.Value, label, indent .. "\t", depth + 1)}` },
				"}",
				indent
			)
		end
		return group(
			"{",
			{ "Ok = false", `Error = {literal(node.Err, v.Error, label, indent .. "\t", depth + 1)}` },
			"}",
			indent
		)
	end
	-- Scalar inputs are checked before rounding. Keep the exact sender value for bounds
	-- and refinements.
	return plainLiteral(v, label, indent, depth)
end

-- Renders an abstract value as Luau source for replay.
function Gen.Literal(node: Node, v: any, label: (any) -> string?, indent: string?): string
	return literal(node, v, label, indent or "", 0)
end

-- Checks whether replaying the value requires a clock reference.
function Gen.HasTimestamp(v: any): boolean
	local seen = {}
	local function walk(x: any, depth: number): boolean
		if boxKind(x) == "Timestamp" then
			return true
		end
		-- The Lune host represents Instances and EnumItems as tables with metatables.
		-- Only descend into plain tables.
		if typeof(x) ~= "table" or getmetatable(x) ~= nil or seen[x] or depth > 64 then
			return false
		end
		seen[x] = true
		for key, value in x do
			if walk(key, depth + 1) or walk(value, depth + 1) then
				return true
			end
		end
		return false
	end
	return walk(v, 0)
end

return Gen
