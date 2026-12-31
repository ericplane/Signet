--!nonstrict
-- For each type, Fuzz must try only simpler values the schema accepts and finish its
-- search. The source it prints must rebuild the value byte for byte.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local Gen = require(ReplicatedStorage.DevPackages.SignetTest.Gen)
local Rng = require(ReplicatedStorage.DevPackages.SignetTest.Rng)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local function same(v)
	return v
end

local TYPES = {
	U8 = t.U8,
	I16 = t.I16,
	U32 = t.U32,
	I32 = t.I32,
	Int = t.Int(-5, 300),
	VarUInt = t.VarUInt,
	F16 = t.F16,
	F24 = t.F24,
	F32 = t.F32,
	F64 = t.F64,
	RawF32 = t.Raw.F32,
	RawF64 = t.Raw.F64,
	Float = t.Float(-3, 7),
	FloatStep = t.Float(-3, 7, 0.1),
	Angle = t.Angle,
	Bool = t.Bool,
	String = t.String(40),
	StringMin = t.String(40, { Min = 3 }),
	Buffer = t.Buffer(40),
	BufferMin = t.Buffer(40, { Min = 3 }),
	Enum = t.Enum("A", "B", "C", "D"),
	Literal = t.Literal(5, "x", true),
	EnumItem = t.EnumItem.Material,
	Vector3 = t.Vector3(),
	Vector3Int = t.Vector3(t.Int(-5, 5)),
	Vector2 = t.Vector2(),
	CFrame = t.CFrame({ Rotation = "Exact" }),
	CFrameQuat = t.CFrame(),
	Color3 = t.Color3,
	Color3Hdr = t.Color3Hdr,
	UDim = t.UDim,
	UDim2 = t.UDim2,
	BrickColor = t.BrickColor,
	NumberRange = t.NumberRange,
	NumberSequence = t.NumberSequence(5),
	ColorSequence = t.ColorSequence(5),
	DateTime = t.DateTime,
	Unknown = t.Unknown(200),
	Optional = t.Optional(t.I24),
	Clamp = t.Clamp(t.F16),
	Array = t.Array(t.String(6), 9),
	Strings = t.Array(t.String(6), 9, { Min = 2 }),
	Repeated = t.Array(t.Bool, 5, { Min = 4 }),
	Map = t.Map(t.String(5), t.I8, 6),
	MapMin = t.Map(t.U8, t.Optional(t.I8), 6, { Min = 2 }),
	Set = t.Set(t.Enum("end", "two words", "ok"), 3),
	Struct = t.Struct({ plain = t.U8, ["end"] = t.Optional(t.String(4)), ["two words"] = t.F32 }),
	Tagged = t.Variant({ One = t.U8, Two = t.Struct({ x = t.F32 }), None = t.None }),
	Result = t.Result(t.Array(t.U8, 4), t.String(20)),
	Either = t.Either(t.U16, t.String(8)),
	Wrap = t.Wrap(t.U8, same, same),
	Refine = t.Refine(t.I32, function(v)
		return v % 2 == 0
	end),
}

local ROUNDS = 60

local function noLabel()
	return nil
end

-- Maps and sets have no fixed order, so compare their entries separately. Other values
-- can be compared by their encoded bytes.
local function bytesOf(schema, value): string
	local bytes = Net.Encode(schema, value)
	if schema.Kind ~= "Map" and schema.Kind ~= "Set" then
		return buffer.tostring(bytes)
	end
	local entries = {}
	for key, entry in Net.Decode(schema, bytes).Value do
		table.insert(entries, `{#tostring(key)}:{key}={entry}`)
	end
	table.sort(entries)
	return table.concat(entries, ",")
end

describe("a failed fuzz case", function()
	it("prints control characters, digits after them and bytes that are no text as escapes", function()
		local function print8(schema, value)
			return Gen.Literal(schema, value, noLabel)
		end
		expect(print8(t.String(9), '\0012\n"\\é')).toBe('"\\0012\\n\\"\\\\é"')
		expect(print8(t.Buffer(9), buffer.fromstring("\2550\t"))).toBe('buffer.fromstring("\\2550\\t")')
		expect(print8(t.String(40), string.rep("é", 9))).toBe('string.rep("é", 9)')
		expect(print8(t.String(40), string.rep("€", 6) .. "aa")).toBe('string.rep("€", 6) .. string.rep("a", 2)')
	end)

	for name, schema in TYPES do
		it(`{name}: shrinks through valid values to an end, and prints as source that rebuilds it`, function()
			local rng = Random.new(#name)
			local ctx = { Rng = Rng.New(9), Cache = {}, Edge = 0 }
			local wrong = {}
			for round = 1, ROUNDS do
				local value = Gen.Value(schema, ctx, if round <= Gen.Profiles(schema, ctx) then round else nil)
				-- Accept every simpler value in the first half of the rounds and one in
				-- four in the second half.
				local often = if round <= ROUNDS / 2 then 1 else 0.25
				local steps, more = 0, true
				while more and steps < 3000 do
					local actual = Gen.Materialize(schema, value, { Now = 0 })
					local ok, bytes = pcall(bytesOf, schema, actual)
					if not ok then
						table.insert(wrong, `invalid: {Gen.Literal(schema, value, noLabel)}: {bytes}`)
						break
					end
					local source = Gen.Literal(schema, value, noLabel)
					local chunk, why = loadstring("return " .. source)
					if chunk == nil then
						table.insert(wrong, `does not compile: {source}: {why}`)
					elseif bytesOf(schema, chunk()) ~= bytes then
						table.insert(wrong, `another value: {source}`)
					end
					more = Gen.Shrink(schema, value, ctx, function(candidate)
						steps += 1
						if rng:NextNumber() > often then
							return false
						end
						value = candidate
						return true
					end)
				end
				if steps >= 3000 then
					table.insert(wrong, "does not end")
				end
			end
			-- Jest cannot print invalid UTF-8.
			expect((string.gsub(table.concat(wrong, "\n", 1, math.min(#wrong, 12)), "[^ -~\n]", "?"))).toBe("")
		end)
	end
end)

-- Forge writes records independently of the library's codecs so it can simulate a
-- modified client.
describe("Forge", function()
	local HEADER = 5
	local function hex(from: buffer): string
		return (
			string.gsub(buffer.tostring(from), ".", function(c)
				return string.format("%02x", string.byte(c))
			end)
		)
	end
	for name, schema in TYPES do
		if name == "Unknown" then
			-- Forge refuses t.Unknown.
			continue
		end
		it(`{name}: writes a valid value as the library does`, function()
			local ctx = { Rng = Rng.New(11), Cache = {}, Edge = 0 }
			local ordered = schema.Kind ~= "Map" and schema.Kind ~= "Set"
			for round = 1, ROUNDS do
				local sample = Gen.Value(schema, ctx, if round <= Gen.Profiles(schema, ctx) then round else nil)
				local value = Gen.Materialize(schema, sample, { Now = 0 })
				local body, len = Forge.Encode(Net, schema, false, "C2S", value)
				local bytes = Net.Encode(schema, value)
				-- Net.Encode prefixes the value with a version and schema hash. Copy
				-- that 5-byte header before comparing bodies.
				local forged = buffer.create(HEADER + len)
				buffer.copy(forged, 0, bytes, 0, HEADER)
				buffer.copy(forged, HEADER, body, 0, len)
				if ordered and buffer.tostring(forged) ~= buffer.tostring(bytes) then
					error(`{Gen.Literal(schema, sample, noLabel)}: {hex(forged)} instead of {hex(bytes)}`, 0)
				end
				expect(bytesOf(schema, Net.Decode(schema, forged).Value) == bytesOf(schema, value)).toBe(true)
			end
		end)
	end

	it("names the path and the type of a value that has no bytes", function()
		local cases = {
			{ t.U8, 256, "data: 256 does not fit t.U8" },
			{ t.U8, 1.5, "data: 1.5 does not fit t.U8" },
			{ t.VarUInt, -1, "data: -1 does not fit t.VarUInt" },
			{ t.F32, "x", 'data: "x" does not fit t.F32 (expected a number)' },
			{ t.Bool, 1, "data: 1 does not fit t.Bool (expected a boolean)" },
			{ { x = t.Bool }, { x = 5 }, "data.x: 5 does not fit t.Bool" },
			{ { x = t.U8 }, 5, "data: 5 does not fit t.Struct (expected a table)" },
			{ t.Array(t.U8, 3), 5, "data: 5 does not fit t.Array (expected a table)" },
			{ t.Map(t.U8, t.U8, 3), 5, "data: 5 does not fit t.Map (expected a table)" },
			{ t.CFrame(), 5, "data: 5 does not fit t.CFrame (expected a CFrame)" },
			{ t.Color3, 5, "data: 5 does not fit t.Color3" },
			{ t.NumberRange, 5, "data: 5 does not fit t.NumberRange" },
			{ t.UDim2, 5, "data: 5 does not fit t.UDim2" },
			{ t.Result(t.U8, t.U8), 5, "data: 5 does not fit t.Result (expected { Ok, Value } or { Ok, Error })" },
			{ t.Literal("only"), "x", 'data: "x" is not the only member of' },
		}
		for _, case in cases do
			local schema = if case[1].Kind == nil then t.Struct(case[1]) else case[1]
			local ok, why = pcall(Forge.Encode, Net, schema, false, "C2S", case[2])
			expect(ok).toBe(false)
			expect(why).toContain(case[3])
		end
	end)
end)

describe("SignetTest.Fuzz", function()
	it("names the option it cannot use", function()
		local Bundle = Net.Define("GenRoundTripOptions", { Ping = Net.ToServer(t.U8) })
		local sim = SignetTest.Loopback(Bundle, { Mode = "Off" })
		local cases: { { any } } = {
			{ 5, "options must be a table, got number" },
			{ { Casez = 1 }, "unknown option 'Casez'" },
			{ { Cases = 1.5 }, "Cases must be a whole number >= 1 or a list of values, got 1.5" },
			{ { Cases = {} }, "Cases must be a whole number >= 1 or a non-empty list of values" },
			{ { Seed = 0 / 0 }, "Seed must be a finite number, got nan" },
			{ { Edge = 2 }, "Edge must be a number in 0..1, got 2" },
			{ { From = "me" }, "From must be one of sim.Players, got me" },
			{ { Instances = 5 }, "Instances must be a list of Instances, got number" },
			{ { Custom = 5 }, "Custom must be a table of value lists by t.Custom Id, got number" },
			{ { Custom = { Tag = {} } }, 'Custom["Tag"] must be a non-empty list of values' },
			{ { Check = 5 }, "Check must be a function, got number" },
			{ { Reset = 5 }, "Reset must be a function, got number" },
			{ { MaxCpu = 0 }, "MaxCpu must be a positive number of seconds, got 0" },
			{ { Shrinks = -1 }, "Shrinks must be a whole number >= 0, got -1" },
			{ { Raise = 1 }, "Raise must be a boolean, got number" },
			{ { Race = { With = 5 } }, "Race.With must be a list of member paths, got number" },
			{
				{ Race = { With = { [1] = "A", B = 1 } } },
				"a list of member paths or a map of values by path, not both",
			},
			{ { Race = { Copies = 1 } }, "Race with Copies = 1 needs With or Leave" },
		}
		for _, case in cases do
			local ok, why = pcall(SignetTest.Fuzz, sim, "Ping", case[1])
			expect(ok).toBe(false)
			expect(why).toContain(`SignetTest.Fuzz: `)
			expect(why).toContain(case[2])
		end
		for _, case in
			{
				{ 5, "Ping", "the first argument must be a sim from SignetTest.Loopback, got number" },
				{ sim, 5, "path must be a member path" },
			}
		do
			local ok, why = pcall(SignetTest.Fuzz, case[1], case[2])
			expect(ok).toBe(false)
			expect(why).toContain(case[3])
		end
		sim.Destroy()
	end)
end)
