--!nonstrict
-- Each codec sees the same mix of valid and invalid values. A refusal must explain why.
-- An accepted value must produce the same bytes however little
-- room remains in the stream.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local NAN, INF = 0 / 0, math.huge
-- The linter rejects literal colour components outside 0..1.
local color = Color3.new

local LEAVES = {
	U8 = t.U8,
	U16 = t.U16,
	U24 = t.U24,
	U32 = t.U32,
	I8 = t.I8,
	I16 = t.I16,
	I24 = t.I24,
	I32 = t.I32,
	VarUInt = t.VarUInt,
	VarInt = t.VarInt,
	F16 = t.F16,
	F24 = t.F24,
	F32 = t.F32,
	F64 = t.F64,
	Angle = t.Angle,
	Timestamp = t.Timestamp,
	Bool = t.Bool,
	Int = t.Int(-5, 300),
	Float = t.Float(0, 2, 0.5),
	ClampedFloat = t.Clamp(t.Float(0, 2, 0.5)),
	ClampedF16 = t.Clamp(t.F16),
	String = t.String(12),
	Name = t.String(12, { Min = 2 }),
	Buffer = t.Buffer(12),
	Vector3 = t.Vector3(),
	Vector3F16 = t.Vector3(t.F16),
	Vector3Int = t.Vector3(t.Int(-5, 5)),
	Vector2 = t.Vector2(),
	CFrame = t.CFrame(),
	CFrameAligned = t.CFrame({ Rotation = "Aligned" }),
	CFrameQuat = t.CFrame({ Rotation = "Quat", Bits = 10 }),
	CFrameExact = t.CFrame({ Rotation = "Exact" }),
	CFrameF16 = t.CFrame({ Position = t.F16 }),
	Color3 = t.Color3,
	Color3Hdr = t.Color3Hdr,
	UDim = t.UDim,
	UDim2 = t.UDim2,
	DateTime = t.DateTime,
	BrickColor = t.BrickColor,
	NumberRange = t.NumberRange,
	NumberSequence = t.NumberSequence(3),
	ColorSequence = t.ColorSequence(3),
	Enum = t.Enum("Red", "Green"),
	Literal = t.Literal("a", 5, true),
	OneLiteral = t.Literal(5),
	EnumItem = t.EnumItem.KeyCode,
	Player = t.Player,
	Instance = t.Instance.Part,
	Handle = t.Handle(t.Instance.Part),
	Unknown = t.Unknown(24),
	Result = t.Result(t.U8, t.String(4)),
	Variant = t.Variant({ A = t.U8, B = t.None }),
	Either = t.Either(t.U8, t.String(4)),
	Set = t.Set(t.U8, 2),
	Map = t.Map(t.String(4), t.U8, 2),
	Array = t.Array(t.U8, 2),
	Struct = t.Struct({ a = t.U8, b = t.Optional(t.U16) }),
	Tag = t.Custom({
		Id = "Tag",
		MinSize = 1,
		MaxSize = 1,
		Validate = function(v)
			return type(v) == "number"
		end,
		Write = function(b, at, v)
			buffer.writeu8(b, at, v)
			return 1
		end,
		Read = function(b, at)
			return buffer.readu8(b, at), 1
		end,
	}),
}

local VALUES: { any } =
	{ 0, 1, -1, 1.5, 5, 255, 256, 65535, 65536, 2 ^ 24, 2 ^ 31, 2 ^ 32, 2 ^ 53, -2 ^ 31, 1e39, INF, -INF, NAN }
for _, v: any in
	{
		"",
		"a",
		"Red",
		"twelve bytes",
		"thirteen byte",
		"\255\254",
		true,
		false,
		vector.zero,
		vector.create(1, 2.5, -3),
		vector.create(NAN, 0, 0),
		vector.create(0, INF, 0),
		vector.create(1e6, 0, 0),
		Vector2.new(1, 2),
		Vector2.new(NAN, 0),
		Vector2.new(0, INF),
		CFrame.new(),
		CFrame.new(1, 2, 3) * CFrame.Angles(0.1, 0.2, 0.3),
		CFrame.new(NAN, 0, 0),
		CFrame.new(0, 1e6, 0),
		CFrame.new(0, 0, 0, NAN, 0, 0, 0, 1, 0, 0, 0, 1),
		CFrame.new(0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0, 2),
		Color3.new(1, 0.5, 0),
		color(7, -2, 0),
		color(NAN, 0, 0),
		color(1e9, 0, 0),
		UDim.new(0.5, 3),
		UDim.new(NAN, 0),
		UDim2.new(0.5, 3, 1, -4),
		UDim2.new(0, 1, INF, 0),
		DateTime.fromUnixTimestampMillis(1000),
		DateTime.fromUnixTimestampMillis(-1000),
		BrickColor.new("Bright red"),
		NumberRange.new(1, 2),
		NumberRange.new(1, INF),
		NumberSequence.new(1),
		NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.3, 1),
			NumberSequenceKeypoint.new(0.6, 1),
			NumberSequenceKeypoint.new(1, 0),
		}),
		NumberSequence.new({ NumberSequenceKeypoint.new(0, NAN), NumberSequenceKeypoint.new(1, 0) }),
		ColorSequence.new(Color3.new(1, 0, 0)),
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.new()),
			ColorSequenceKeypoint.new(0.3, Color3.new()),
			ColorSequenceKeypoint.new(0.6, Color3.new()),
			ColorSequenceKeypoint.new(1, Color3.new()),
		}),
		Enum.KeyCode.A,
		Enum.Material.Plastic,
		{},
		{ 1 },
		{ 1, 2, 3 },
		{ 1, "x" },
		{ [3] = 1 },
		{ a = 1 },
		{ a = 1, b = 2 },
		{ a = "x" },
		{ a = 1, b = 2, c = 3 },
		{ long_key = 1 },
		{ [1] = true, [2] = true },
		{ [1] = 1, [2] = true },
		{ [1] = true, [2] = true, [3] = true },
		{ Type = "A", Value = 1 },
		{ Type = "A", Value = 300 },
		{ Type = "B" },
		{ Type = "C", Value = 1 },
		{ Type = 5 },
		{ Ok = true, Value = 1 },
		{ Ok = true, Value = -1 },
		{ Ok = false, Error = "bad" },
		{ Ok = false, Error = 5 },
		{ Ok = 1 },
		buffer.create(0),
		buffer.create(12),
		buffer.create(13),
		Instance.new("Part"),
		Instance.new("Folder"),
		print,
	}
do
	table.insert(VALUES, v)
end

local function show(value: any): string
	return if type(value) == "table" then "table" else tostring(value)
end

-- Write after a prefix of before bytes in a stream of cap bytes. Return the status,
-- body in hex and reference count.
local function encode(codec: any, before: number, cap: number, ...: any): (any, string?, number)
	local s = H.Writer.NewStream(16)
	s.Buf, s.Cap = buffer.create(cap), cap
	for i = 0, before - 1 do
		buffer.writeu8(s.Buf, i, 0xA5)
	end
	local ok, b, c, st = pcall(codec.Encode, s, s.Buf, before, ...)
	if not ok then
		return "threw", nil, 0
	elseif st ~= nil then
		return st, nil, 0
	end
	for i = 0, before - 1 do
		if buffer.readu8(b, i) ~= 0xA5 then
			return "overwrote what was before it", nil, 0
		end
	end
	return nil, string.sub(H.Hex(b), before * 3 + 1, c * 3 - 1), s.RefN
end

-- Returns true if the codec accepts the value. Any problems with the explanation or
-- encoding go into wrong.
local function check(name: string, codec: any, value: any, wrong: { string }): boolean
	local status, whole, refs = encode(codec, 5, 4096, value)
	local why = codec.Explain(value)
	local function bad(what: string)
		-- Jest cannot print invalid UTF-8.
		table.insert(wrong, (string.gsub(`{name} of {show(value)}: {what}`, "[^ -~]", "?")))
	end
	if status == "threw" and name == "Tag" then
		-- When a custom Write raises an error, the send reports that error directly.
		return false
	elseif status ~= nil then
		if type(why) ~= "string" then
			bad(`refused ({status}) without a reason`)
		elseif string.find(why, ".luau", 1, true) or string.find(why, "attempt to", 1, true) then
			bad(`refused with an internal error: {why}`)
		elseif not string.find(why, "^data[^:]*: ") then
			bad(`refused with a reason that names no field: {why}`)
		end
		return false
	end
	if why ~= nil then
		bad(`taken, yet explained: {why}`)
	end
	local size = (#(whole :: string) + 1) // 3
	for _, room in { 0, 1, 2, 3, 5, 9, size - 1, size } do
		if room >= 0 and room <= size then
			local tight, bytes, tightRefs = encode(codec, 5, 5 + room, value)
			if tight ~= nil or bytes ~= whole or tightRefs ~= refs then
				bad(`with room for {room} of {size} bytes: {tight}, {bytes} instead of {whole}`)
			end
		end
	end
	return true
end

local WRAPPED = {
	Alone = function(schema)
		return schema
	end,
	Field = function(schema)
		return { before = t.U8, x = schema }
	end,
	Item = function(schema)
		return t.Array(schema, 3)
	end,
	Entry = function(schema)
		return t.Map(t.U8, schema, 3)
	end,
	Maybe = function(schema)
		return { x = t.Optional(schema), after = t.String(3) }
	end,
}
local AROUND = {
	Alone = function(value)
		return value
	end,
	Field = function(value)
		return { before = 1, x = value }
	end,
	Item = function(value)
		return { value, value }
	end,
	Entry = function(value)
		return { [7] = value }
	end,
	Maybe = function(value)
		return { x = value, after = "end" }
	end,
}

-- Lune represents datatypes as tables. A table codec could inspect their fields in Lune
-- even though it cannot do so in Roblox.
local TABLES = {
	Result = true,
	Variant = true,
	Either = true,
	Set = true,
	Map = true,
	Array = true,
	Struct = true,
	Unknown = true,
}
local function skipped(name: string, value: any): boolean
	if string.find(name, "^Vector3") and typeof(value) == "CFrame" then
		-- A Vector3 field accepts values with X, Y and Z.
		return true
	end
	return TABLES[name] and type(value) == "table" and typeof(value) ~= "table"
end

describe("every codec, every value", function()
	for place, wrap in WRAPPED do
		it(`{place}: a refusal says why, and a taken value is written the same with any room left`, function()
			local wrong, taken, refused = {}, 0, 0
			for name, schema in LEAVES do
				if name == "OneLiteral" and place == "Item" then
					-- A list refuses elements with no wire size.
					continue
				end
				local codec = H.Codec(wrap(schema))
				local takes = 0
				for _, value in VALUES do
					if skipped(name, value) then
						continue
					elseif check(name, codec, AROUND[place](value), wrong) then
						takes += 1
					else
						refused += 1
					end
				end
				if takes == 0 and name ~= "Player" and name ~= "Handle" then
					table.insert(wrong, `{name} takes no value of the pool`)
				end
				taken += takes
			end
			expect(table.concat(wrong, "\n", 1, math.min(#wrong, 40))).toBe("")
			expect(taken > 200 and refused > 2000).toBe(true)
		end)
	end

	it("two to four arguments: a refusal says why, and taken ones are written the same with any room left", function()
		local kinds = {
			U8 = { t.U8, 5, 256 },
			U16 = { t.U16, 500, -1 },
			I24 = { t.I24, -70000, 2 ^ 24 },
			F32 = { t.F32, 0.5, NAN },
			Bool = { t.Bool, true, 1 },
			String = { t.String(6), "abc", "too long" },
			Vector3 = { t.Vector3(), vector.create(1, 2, 3), vector.create(NAN, 0, 0) },
			Color3 = { t.Color3, Color3.new(1, 0, 0), "red" },
		}
		local names = {}
		for name in kinds do
			table.insert(names, name)
		end
		table.sort(names)
		local wrong, runs = {}, 0
		local function try(list: { string })
			local schemas, good = {}, {}
			for i, name in list do
				schemas[i], good[i] = kinds[name][1], kinds[name][2]
			end
			local codec = H.Args(schemas)
			local n = #list
			local label = table.concat(list, ", ")
			local status, whole = encode(codec, 5, 256, table.unpack(good, 1, n))
			if status ~= nil then
				table.insert(wrong, `{label}: {status}`)
				return
			end
			for room = 0, (#(whole :: string) + 1) // 3 do
				local tight, bytes = encode(codec, 5, 5 + room, table.unpack(good, 1, n))
				if tight ~= nil or bytes ~= whole then
					table.insert(wrong, `{label} with room for {room}: {tight}, {bytes} instead of {whole}`)
				end
			end
			for i, name in list do
				local args = table.clone(good)
				args[i] = kinds[name][3]
				if encode(codec, 5, 256, table.unpack(args, 1, n)) == nil then
					table.insert(wrong, `{label}: takes a wrong argument {i}`)
				elseif type(codec.Explain(table.unpack(args, 1, n))) ~= "string" then
					table.insert(wrong, `{label}: no reason for argument {i}`)
				end
			end
			runs += 1
		end
		for _, a in names do
			try({ a })
			for _, b in names do
				try({ a, b })
				for _, c in names do
					try({ a, b, c })
					try({ c, "U8", a, b })
				end
			end
		end
		expect(table.concat(wrong, "\n", 1, math.min(#wrong, 40))).toBe("")
		expect(runs).toBe(8 + 64 + 2 * 512)
	end)
end)
