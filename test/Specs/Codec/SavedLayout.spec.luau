--!nonstrict
-- Raising a limit can leave the layout unchanged. Net.Encode's header must let the new
-- schema read those bytes and reject a different layout.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Node = require(Signet.Schema.Node)
local Compile = require(Signet.Schema.Compile)
local Layout = require(Signet.Schema.Layout)
local Ops = require(Signet.Codec.Ops)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local function digest(schema): number
	return Layout.Digest(Node.Normalize(schema, "SavedLayout"))
end

local function bytesOf(schema, value): string
	return buffer.tostring(Net.Encode(schema, value))
end

local function custom(id: string, max: number)
	return t.Custom({
		Id = id,
		MinSize = 1,
		MaxSize = max,
		Write = function(b, c, v)
			buffer.writeu8(b, c, v)
			return 1
		end,
		Read = function(b, c)
			return buffer.readu8(b, c), 1
		end,
	})
end

describe("a raised limit", function()
	for _, case in
		{
			{ "a map", t.Map(t.U16, t.U8, 512), t.Map(t.U16, t.U8, 1024), { [7] = 2, [9] = 1 } },
			{ "an array", t.Array(t.U8, 4), t.Array(t.U8, 4000), { 1, 2, 3 } },
			{ "a set", t.Set(t.String(4), 8), t.Set(t.String(40), 80), { ab = true } },
			{ "a string", t.String(8), t.String(2000), "signet" },
			{ "a shortest length", t.String(8, { Min = 3 }), t.String(8), "abc" },
			{ "a buffer", t.Buffer(8), t.Buffer(9), buffer.fromstring("\1\2") },
			{ "t.Unknown", t.Unknown(64), t.Unknown(4096), { 1, "two" } },
			{ "a sequence", t.NumberSequence(4), t.NumberSequence(20), NumberSequence.new(0, 1) },
			{ "text options", t.String(8), t.String(8, { AllowControl = true, NoRichText = true }), "a" },
			{ "a compact text", t.String(8, { Compact = true, Min = 1 }), t.String(200, { Compact = true }), "signet" },
			{ "a whole-number range", t.Int(-5, 100), t.Int(-5, 250), 100 },
			{ "a range of three bytes", t.Int(1, 70000), t.Int(1, 16777216), 70000 },
			{ "a range of seven bytes", t.Int(0, 2 ^ 33), t.Int(0, 2 ^ 53), 2 ^ 33 },
			{ "a range without a step", t.Float(0, 1), t.Float(-100, 100), 0.5 },
			{ "a stepped range", t.Float(0, 10, 0.5), t.Float(0, 100, 0.5), 10 },
			{ "a clamped range", t.Clamp(t.Float(0, 10, 0.5)), t.Float(0, 20, 0.5), 2 },
			{ "a custom codec", custom("Saved", 2), custom("Saved", 200), 7 },
			{ "a vector's component", t.Vector3(t.Int(0, 10)), t.Vector3(t.Int(0, 200)), Vector3.new(1, 2, 3) },
			{
				"nested ones",
				{ name = t.String(4), bag = t.Array({ id = t.U8, on = t.Bool, tag = t.String(2) }, 4) },
				{ name = t.String(9), bag = t.Array({ id = t.U8, on = t.Bool, tag = t.String(200) }, 400) },
				{ name = "ab", bag = { { id = 1, on = true, tag = "x" }, { id = 2, on = false, tag = "" } } },
			},
		}
	do
		it(`keeps older bytes readable: {case[1]}`, function()
			local old, new, value = case[2], case[3], case[4]
			local bytes = Net.Encode(old, value)
			expect(bytesOf(new, value)).toBe(buffer.tostring(bytes))
			local result = Net.Decode(new, bytes)
			expect(result.Ok).toBe(true)
			expect(bytesOf(old, result.Value)).toBe(buffer.tostring(bytes))
		end)
	end

	-- The last step and an f32 beside a bound both read as the bound itself. For
	-- example, 0.3 differs from 3 * 0.1.
	it("reads a decimal on the old limit as if the new range had written it", function()
		for _, case in
			{
				{ t.Float(0, 0.3, 0.1), t.Float(0, 1, 0.1), 0.3 },
				{ t.Float(0, 0.1), t.Float(0, 1), 0.1 },
				{ t.Float(-0.1, 0), t.Float(-1, 0), -0.1 },
			}
		do
			local old, new, value = case[1], case[2], case[3]
			local bytes = Net.Encode(old, value)
			expect(Net.Decode(old, bytes).Value).toBe(value)
			local now = Net.Decode(new, bytes).Value
			expect(now).toBe(Net.Decode(new, Net.Encode(new, value)).Value)
			expect(math.abs(now - value) < 1e-8).toBe(true)
		end
	end)

	it("raised again and lowered: only values outside the new limit are refused", function()
		local function why(schema, bytes): string
			local result = Net.Decode(schema, bytes)
			expect(result.Ok).toBe(false)
			return result.Error
		end
		local full = Net.Encode(t.Array(t.U8, 8), { 1, 2, 3, 4, 5 })
		expect(Net.Decode(t.Array(t.U8, 5), full).Ok).toBe(true)
		expect(why(t.Array(t.U8, 4), full)).toBe("the bytes do not decode as this schema (CountOverMax)")
		expect(why(t.Int(0, 99), Net.Encode(t.Int(0, 200), 100))).toContain("(Range at t.Int(0, 99))")
		expect(why(t.Float(0, 9, 0.5), Net.Encode(t.Float(0, 10, 0.5), 10))).toContain("(Range at ")
		expect(why(t.String(8, { Min = 2 }), Net.Encode(t.String(8), "a"))).toContain("(Range at ")
	end)
end)

describe("any other change", function()
	it("is another schema: older bytes are refused, never misread", function()
		local schemas = {
			t.U8,
			t.I8,
			t.Int(0, 255),
			t.Int(1, 255),
			t.Int(0, 256), -- one more value needs two bytes
			t.Float(0, 1),
			t.Float(0, 10, 1),
			t.Float(0, 10, 0.5),
			t.Float(1, 10, 0.5),
			t.Float(0, 200, 0.5), -- two bytes
			t.Float(0, 5, 2), -- final step ends at 5 instead of 6
			t.Float(0, 7, 2),
			t.Float(0, 8, 2),
			t.F32,
			t.String(8),
			t.String(8, { Compact = true }),
			t.Buffer(8),
			t.Enum("a", "b"),
			t.Enum("b", "a"),
			t.Enum("a,b"),
			t.Enum("a", "b", "c"),
			t.Enum('a","b'),
			t.Literal("a", "b"),
			t.Literal(1),
			t.Literal("1"),
			t.Literal(true),
			t.Literal("true"),
			t.Optional(t.U8),
			t.Array(t.U8, 8),
			t.Set(t.U8, 8),
			t.Map(t.U8, t.U8, 8),
			t.Map(t.U8, t.U16, 8),
			t.Struct({ a = t.U8 }),
			t.Struct({ b = t.U8 }),
			t.Struct({ a = t.U8, b = t.U8 }),
			t.Struct({ a = t.U8, b = t.Optional(t.U8) }),
			t.Struct({ a = t.Struct({ b = t.U8 }) }),
			t.Struct({ ["a:U8(),b"] = t.U8 }),
			t.Variant({ a = t.U8, b = t.U8 }),
			t.Variant({ a = t.U8, c = t.U8 }),
			t.Either(t.U8, t.String(4)),
			t.Either(t.String(4), t.U8),
			t.Result(t.U8, t.U16),
			t.Result(t.U16, t.U8),
			t.Vector3(),
			t.Vector2(),
			t.Vector3(t.F16),
			t.CFrame(),
			t.CFrame({ Rotation = "Exact" }),
			t.CFrame({ Rotation = "Quat" }),
			t.CFrame({ Rotation = "Quat", Bits = 10 }),
			t.CFrame({ Position = t.F16 }),
			t.EnumItem.Material,
			t.EnumItem.KeyCode,
			t.NumberSequence(4),
			t.ColorSequence(4),
			t.Unknown(64),
			custom("One", 8),
			custom("Two", 8),
			t.Refine(t.U8, function()
				return true
			end),
			t.Wrap(t.U8, function(v)
				return v
			end, function(v)
				return v
			end),
			t.None,
			t.Bool,
		}
		local seen = {}
		for i, schema in schemas do
			local d = digest(schema)
			if seen[d] ~= nil then
				error(`{i} and {seen[d]} share the digest of {Layout.Text(Node.Normalize(schema, "SavedLayout"))}`)
			end
			seen[d] = i
		end
		local result =
			Net.Decode(t.Struct({ coins = t.U32, gems = t.U16 }), Net.Encode({ coins = t.U32 }, { coins = 1 }))
		expect(result.Ok).toBe(false)
		expect(result.Error).toContain("another schema wrote the bytes")
	end)
end)

-- A limit can change which values are accepted. Apart from those checks and the fields
-- derived from them, plans with the same digest must agree.
local LIMITS = {
	MaxLength = true,
	MinLength = true,
	Max = true,
	Range = true,
	Steps = true,
	Lo = true,
	Hi = true,
	Clamp = true,
	AllowControl = true,
	NoRichText = true,
	Node = true,
}

local function dump(x: any, seen: { [any]: boolean }): string
	if type(x) == "function" then
		return "fn"
	elseif type(x) ~= "table" then
		return tostring(x)
	elseif seen[x] then
		return "again"
	end
	seen[x] = true
	local keys = {}
	for key in x do
		-- A range without a step uses f32.
		local limit = LIMITS[key] or (key == "Min" and x.Op == Ops.FLOAT)
		if not limit then
			table.insert(keys, key)
		end
	end
	table.sort(keys, function(a, b)
		return `{type(a)}{a}` < `{type(b)}{b}`
	end)
	local parts = {}
	for i, key in keys do
		parts[i] = `{key}={dump(x[key], seen)}`
	end
	seen[x] = nil
	return "{" .. table.concat(parts, ";") .. "}"
end

local function planOf(schema): string
	local codec = Compile.Payload(Node.Normalize(schema, "SavedLayout"), { Direction = "S2C", Path = "SavedLayout" })
	return dump(codec.Private.Plan, {})
end

type Shape = { Schema: (limits: Random) -> any, Value: (rng: Random) -> any }

local NAMES = { "a", "b", "id", "name", "a,b", 'q"r', "c:U8()" }

local function letters(rng: Random, most: number): string
	return string.rep(string.char(rng:NextInteger(97, 122)), rng:NextInteger(0, most))
end

local grow: (rng: Random, depth: number) -> Shape

local function leaf(rng: Random): Shape
	local pick = rng:NextInteger(-2, 10)
	-- Analysis moves header bits between structs, so generate them often.
	if pick <= 1 then
		return {
			Schema = function()
				return t.Bool
			end,
			Value = function(r)
				return r:NextInteger(0, 1) == 1
			end,
		}
	elseif pick == 2 then
		return {
			Schema = function()
				return t.U16
			end,
			Value = function(r)
				return r:NextInteger(0, 65535)
			end,
		}
	-- Vary the upper bound while keeping the lower bound and byte width fixed.
	elseif pick <= 4 then
		local min, width = rng:NextInteger(-3, 3), rng:NextInteger(1, 3)
		local least = if width == 1 then 1 else 256 ^ (width - 1)
		return {
			Schema = function(limits)
				return t.Int(min, min + limits:NextInteger(least, 256 ^ width - 1))
			end,
			Value = function(r)
				return min + r:NextInteger(0, least)
			end,
		}
	elseif pick <= 6 then
		local compact = pick == 6
		return {
			Schema = function(limits)
				local min = limits:NextInteger(0, 2)
				local max = limits:NextInteger(6, if compact then 256 else 400)
				return t.String(max, { Min = min, Compact = compact })
			end,
			Value = function(r)
				return "ab" .. letters(r, 4)
			end,
		}
	elseif pick == 7 then
		local min, step = rng:NextInteger(-2, 2), ({ 0.5, 0.1, 0.25 })[rng:NextInteger(1, 3)]
		return {
			Schema = function(limits)
				return t.Float(min, min + limits:NextInteger(10, 255) * step, step)
			end,
			Value = function(r)
				return min + r:NextInteger(0, 9) * step
			end,
		}
	elseif pick == 8 then
		local lo = rng:NextInteger(-2, 2)
		return {
			Schema = function(limits)
				return t.Float(lo - limits:NextInteger(0, 50), lo + limits:NextInteger(1, 50))
			end,
			Value = function(r)
				return lo + r:NextInteger(0, 4) / 4
			end,
		}
	end
	-- A single enum choice costs no bytes and cannot be an array element.
	local count = ({ 2, 5, 17, 300 })[rng:NextInteger(1, 4)]
	local values = table.create(count)
	for i = 1, count do
		values[i] = "v" .. i
	end
	return {
		Schema = function()
			return t.Enum(table.unpack(values))
		end,
		Value = function(r)
			return values[r:NextInteger(1, count)]
		end,
	}
end

local function structOf(fields: { [string]: Shape }): Shape
	return {
		Schema = function(limits)
			local out = {}
			-- A fixed order gives equal limits for equal seeds.
			for _, name in NAMES do
				if fields[name] ~= nil then
					out[name] = fields[name].Schema(limits)
				end
			end
			return t.Struct(out)
		end,
		Value = function(r)
			local out = {}
			for name, field in fields do
				out[name] = field.Value(r)
			end
			return out
		end,
	}
end

local function arrayOf(item: Shape, optional: boolean): Shape
	return {
		Schema = function(limits)
			local each = item.Schema(limits)
			local wrapped = if optional and each.Kind ~= "Optional" then t.Optional(each) else each
			return t.Array(wrapped, limits:NextInteger(4, 300))
		end,
		Value = function(r)
			local out = {}
			for i = 1, r:NextInteger(0, 4) do
				out[i] = item.Value(r)
			end
			return out
		end,
	}
end

function grow(rng: Random, depth: number): Shape
	local pick = if depth <= 0 then 1 else rng:NextInteger(1, 9)
	if pick <= 2 then
		return leaf(rng)
	elseif pick <= 5 then
		local fields = {}
		for _ = 1, rng:NextInteger(1, 5) do
			fields[NAMES[rng:NextInteger(1, #NAMES)]] = grow(rng, depth - 1)
		end
		return structOf(fields)
	elseif pick <= 7 then
		return arrayOf(grow(rng, depth - 1), rng:NextInteger(1, 4) == 1)
	elseif pick == 8 then
		local value = grow(rng, depth - 1)
		return {
			Schema = function(limits)
				return t.Map(t.String(limits:NextInteger(6, 60)), value.Schema(limits), limits:NextInteger(4, 300))
			end,
			Value = function(r)
				local out = {}
				-- Table order can differ from schema order, so
				-- generate at most one entry.
				if r:NextInteger(0, 1) == 1 then
					out[letters(r, 6)] = value.Value(r)
				end
				return out
			end,
		}
	end
	local inner = grow(rng, depth - 1)
	return {
		Schema = function(limits)
			local schema = inner.Schema(limits)
			return if schema.Kind == "Optional" then schema else t.Optional(schema)
		end,
		Value = function(r)
			return if r:NextInteger(0, 2) > 0 then inner.Value(r) else nil
		end,
	}
end

-- Small nested records let Analysis move inner header bits into the parent header.
local function records(rng: Random): Shape
	local inner = structOf({ a = leaf(rng), b = leaf(rng), id = leaf(rng) })
	return arrayOf(structOf({ a = leaf(rng), b = leaf(rng), id = inner, name = leaf(rng) }), false)
end

describe("random schemas", function()
	it("with other limits have the same digest, the same plan and the same bytes", function()
		local rng = Random.new(1224)
		-- Count both layouts that Analysis can choose, a shared bit row and bits in the
		-- parent header.
		local rows, shared = 0, 0
		for case = 1, 600 do
			local shape = if case % 4 == 0 then records(rng) else grow(rng, rng:NextInteger(0, 4))
			local one, two = shape.Schema(Random.new(case)), shape.Schema(Random.new(case + 9000))
			rows += if string.find(Layout.Text(one), "Array(row", 1, true) then 1 else 0
			shared += if string.find(Layout.Text(one), "^Struct", 1, true) then 1 else 0
			if digest(one) ~= digest(two) then
				error(`case {case}: {Layout.Text(one)}\n  {Layout.Text(two)}`)
			end
			if planOf(one) ~= planOf(two) then
				error(`case {case}: other plans under one digest: {Layout.Text(one)}`)
			end
			for _ = 1, 3 do
				local value = shape.Value(rng)
				local bytes = Net.Encode(one, value)
				local result = Net.Decode(two, bytes)
				if not result.Ok or bytesOf(two, value) ~= buffer.tostring(bytes) then
					error(`case {case}: {result.Error or "other bytes"}: {Layout.Text(one)}`)
				end
				if not H.DeepEqual(result.Value, Net.Decode(one, bytes).Value) then
					error(`case {case}: other values: {Layout.Text(one)}`)
				end
			end
		end
		expect({ rows > 50, shared > 50 }).toEqual({ true, true })
	end)

	it("with one digest have one plan", function()
		local rng = Random.new(4221)
		local plans, repeats = {}, 0
		for case = 1, 4000 do
			local schema = grow(rng, rng:NextInteger(0, 2)).Schema(rng)
			local d, plan = digest(schema), planOf(schema)
			if plans[d] == nil then
				plans[d] = plan
			else
				repeats += 1
				if plans[d] ~= plan then
					error(`case {case}: two plans under the digest of {Layout.Text(schema)}`)
				end
			end
		end
		expect(repeats > 200).toBe(true)
	end)
end)
