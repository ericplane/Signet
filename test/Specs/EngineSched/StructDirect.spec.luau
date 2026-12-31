--!nonstrict
-- Check which plain structs and Boolean arrays can encode directly into a stream.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)
local Codec = require(script.Parent.Parent.Codec.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Stream = Fakes.Sched.Stream
local T = Codec.T

Fakes.Hooks(JestGlobals)

local function state(s)
	return {
		s.N,
		s.Count,
		s.Heap,
		s.RefN,
		s.RefCommitted,
		s.GenericLeft,
		s.Hwm,
		s.Ends[s.Count],
		s.Prio[s.Count],
		s.Born[s.Count],
		s.Member[s.Count],
		s.Gen[s.Count],
		Fakes.Hex(s.Buf, 0, s.N),
	}
end

-- Removing the mode forces the protected encoder for the same schema.
local function protected(codec)
	-- Resolve the encoder before cloning the codec.
	local encode = codec.Encode
	local copy = table.clone(codec)
	copy.Encode = encode
	copy._EncodeMode = nil
	return copy
end

local SCHEMAS = {
	flat = { a = T.U16, b = T.F32 }, -- specialised Codec/Flat encoder
	-- More than four fields select Writer.Checked.
	wide = { a = T.U8, b = T.U32, c = T.I16, d = T.F64, on = T.Bool },
	-- Exercise the scope writer with strings, optional numbers and strings, enums,
	-- literals and quantised numbers.
	mixed = {
		name = T.String(8),
		title = T.Optional(T.String(8)),
		hp = T.Optional(T.U8),
		mode = T.Enum("Idle", "Run", "Jump"),
		kind = T.Literal("k"),
		delta = T.VarInt,
		charge = T.Float(0, 1, 1 / 255),
		yaw = T.Angle,
		at = T.Timestamp,
		blob = T.Buffer(4),
		raw = T.Raw.F32,
		big = T.Clamp(T.F16),
	},
	-- Use a required Vector3 for each plan with f32 components, angles or a component
	-- codec.
	moving = { id = T.U16, pos = T.Vector3(), aim = T.Vector3(T.Angle), dir = T.Vector3(T.F16), on = T.Bool },
}

local VALID = {
	flat = { a = 7, b = 0.5 },
	wide = { a = 1, b = 70000, c = -5, d = 1e300, on = true },
	mixed = {
		name = "Ada",
		hp = 9,
		mode = "Run",
		kind = "k",
		delta = -300,
		charge = 0.5,
		yaw = 1.25,
		at = 12.5,
		blob = buffer.fromstring("ab"),
		raw = 2.5,
		big = 1e9,
	},
	moving = {
		id = 7,
		pos = Vector3.new(1.5, -2, 300),
		aim = Vector3.new(0.5, 3, -1),
		dir = Vector3.new(1, 0, 0),
		on = true,
	},
}

-- Try valid values, boundaries and objects whose metamethods reveal unintended reads.
local function fieldValues(): { n: number, [number]: any }
	local sneaky = setmetatable({}, {
		__idiv = function()
			return 1
		end,
		__sub = function()
			return 0
		end,
		__lt = function()
			return false
		end,
		__le = function()
			return true
		end,
		__len = function()
			return 1
		end,
	})
	return table.pack(
		0,
		-0,
		1,
		255,
		256,
		65535,
		65536,
		-1,
		1.5,
		0 / 0,
		math.huge,
		-math.huge,
		3.5e38,
		1e308,
		nil,
		"5",
		"1.5",
		"x",
		false,
		true,
		{},
		sneaky,
		Vector3.new(4, 5, 6),
		Vector3.new(0 / 0, 0, 0),
		Vector3.new(0, math.huge, 0),
		Vector3.new(0, 0, 1e9),
		{ X = 1, Y = 2, Z = 3 }
	)
end

local function variants(schema, valid): { any }
	local list = { table.clone(valid), {} }
	local values = fieldValues()
	for key in schema do
		for i = 1, values.n do
			local v = table.clone(valid)
			v[key] = values[i]
			table.insert(list, v)
		end
	end
	return list
end

describe("Struct mode", function()
	it("marks structs of built-in scalars, and nothing nested, referenced, converted or open", function()
		for name, schema in SCHEMAS do
			expect({ name, Codec.Codec(schema)._EncodeMode }).toEqual({ name, "Struct" })
		end
		local others = {
			nested = { a = T.U8, inner = { b = T.U8 } },
			optionalVector = { a = T.U8, pos = T.Optional(T.Vector3()) },
			vector2 = { a = T.U8, at = T.Vector2() },
			instance = { a = T.U8, target = T.AnyInstance },
			array = { a = T.U8, list = T.Array(T.U8, 4) },
			wrap = {
				a = T.Wrap(T.U8, function(v)
					return v
				end, function(v)
					return v
				end),
			},
			unknown = { a = T.Unknown(8) },
			optionalStruct = { a = T.Optional({ b = T.U8 }) },
		}
		for name, schema in others do
			expect({ name, Codec.Codec(schema, "S2C")._EncodeMode }).toEqual({ name, nil })
		end
		expect(Codec.Codec(T.U16)._EncodeMode).toBe("Numeric")
		expect(Codec.Args({ T.U8, T.F32 })._EncodeMode).toBe("Numeric")
	end)

	it("gives the mode to exactly the built-in scalar field kinds, each also as Optional", function()
		local function same(v)
			return v
		end
		local direct = {
			U8 = T.U8,
			U16 = T.U16,
			U24 = T.U24,
			U32 = T.U32,
			I8 = T.I8,
			I16 = T.I16,
			I24 = T.I24,
			I32 = T.I32,
			VarUInt = T.VarUInt,
			VarInt = T.VarInt,
			F16 = T.F16,
			F24 = T.F24,
			F32 = T.F32,
			F64 = T.F64,
			RawF32 = T.Raw.F32,
			RawF64 = T.Raw.F64,
			Int = T.Int(0, 9),
			Float = T.Float(0, 1, 0.5),
			Clamp = T.Clamp(T.F16),
			Angle = T.Angle,
			Timestamp = T.Timestamp,
			Bool = T.Bool,
			String = T.String(8),
			Buffer = T.Buffer(8),
			Enum = T.Enum("A", "B"),
			Literal = T.Literal("k"),
		}
		-- An engine missing the enum can fail the EnumItem lookup.
		local protectedKinds = {
			EnumItem = T.EnumItem.KeyCode,
			Vector2 = T.Vector2(),
			CFrame = T.CFrame(),
			Color3 = T.Color3,
			Color3Hdr = T.Color3Hdr,
			UDim = T.UDim,
			UDim2 = T.UDim2,
			BrickColor = T.BrickColor,
			NumberRange = T.NumberRange,
			NumberSequence = T.NumberSequence(4),
			ColorSequence = T.ColorSequence(4),
			DateTime = T.DateTime,
			Instance = T.Instance.Part,
			Player = T.Player,
			AnyInstance = T.AnyInstance,
			Ref = T.Ref(T.Instance.Part),
			Handle = T.Handle(T.Instance.Part),
			Array = T.Array(T.U8, 4),
			Map = T.Map(T.U8, T.U8, 4),
			Set = T.Set(T.U8, 4),
			Struct = { b = T.U8 },
			Variant = T.Variant({ A = T.U8 }),
			Either = T.Either(T.U8, T.String(4)),
			Result = T.Result(T.U8, T.String(4)),
			Unknown = T.Unknown(8),
			Custom = T.Custom({
				Id = "pair",
				MinSize = 1,
				MaxSize = 1,
				Write = function(b, offset, v)
					buffer.writeu8(b, offset, v)
					return 1
				end,
				Read = function(b, offset)
					return buffer.readu8(b, offset), 1
				end,
			}),
			Wrap = T.Wrap(T.U8, same, same),
			Ticket = T.Ticket("Offer"),
		}
		for expected, list in { Struct = direct, None = protectedKinds } do
			for kind, schema in list do
				expect({ kind, Codec.Node.Normalize(schema, "x").Kind }).toEqual({ kind, kind })
				for _, field in { schema, T.Optional(schema) } do
					local mode = Codec.Codec({ a = T.U8, x = field }, "S2C")._EncodeMode
					expect({ kind, mode }).toEqual({ kind, if expected == "Struct" then "Struct" else nil })
				end
			end
		end
		-- Only required Vector3 fields qualify, regardless of component codec.
		for _, vector in { T.Vector3(), T.Vector3(T.Angle), T.Vector3(T.F16), T.Vector3(T.Float(-1, 1, 1 / 127)) } do
			expect(Codec.Codec({ a = T.U8, x = vector }, "S2C")._EncodeMode).toBe("Struct")
			expect(Codec.Codec({ a = T.U8, x = T.Optional(vector) }, "S2C")._EncodeMode).toBeNil()
		end
	end)

	it("builds the number keys on the first direct encode only: none for a codec that only decodes", function()
		local codec = Codec.Codec(SCHEMAS.mixed)
		local _ = codec.Decode
		expect({ getmetatable(codec), rawget(codec, "_Numbers"), rawget(codec, "_MaybeNumbers") }).toEqual({})
		local s = Stream.New(256)
		expect(Stream.Append(s, codec, 5, 2, nil, 0, VALID.mixed)).toBeNil()
		expect(rawget(codec, "_Numbers")).toEqual({ "at", "big", "charge", "delta", "raw", "yaw" })
		expect(rawget(codec, "_MaybeNumbers")).toEqual({ "hp" })
		expect(rawget(codec, "_Vectors")).toBe(false)
		expect(rawget(codec, "_Texts")).toEqual({ "blob", "name", "title" })
		expect(rawget(codec, "_Room")).toBe(codec.Size.MaxSize - (4 + 8 + 8))
		local moving = Codec.Codec(SCHEMAS.moving)
		expect(Stream.Append(s, moving, 5, 2, nil, 0, VALID.moving)).toBeNil()
		expect(rawget(moving, "_Numbers")).toEqual({ "id" })
		expect(rawget(moving, "_Vectors")).toEqual({ "aim", "dir", "pos" })
		expect({ rawget(moving, "_Texts"), rawget(moving, "_Room") }).toEqual({ false, moving.Size.MaxSize })
		-- Required numbers can use FieldOrder directly without another table.
		local flat = Codec.Codec(SCHEMAS.flat)
		local _ = flat.Decode
		expect(rawget(flat, "_Numbers")).toBeNil()
		expect(Stream.Append(s, flat, 6, 2, nil, 0, VALID.flat)).toBeNil()
		expect(rawequal(rawget(flat, "_Numbers"), flat.Node.FieldOrder)).toBe(true)
		expect(rawget(flat, "_MaybeNumbers")).toBe(false)
		expect({ rawget(flat, "_Texts"), rawget(flat, "_Room") }).toEqual({ false, flat.Size.MaxSize })
		-- Frozen codecs keep keys in a side table but still check optional numbers.
		local frozen = Codec.Codec(SCHEMAS.mixed)
		table.freeze(frozen)
		expect(Stream.AppendStruct(s, frozen, 7, 2, nil, 0, VALID.mixed)).toBeNil()
		local bad = table.clone(VALID.mixed)
		bad.hp = "9"
		local twin = Stream.New(256)
		local status = Stream.Append(twin, protected(Codec.Codec(SCHEMAS.mixed)), 7, 2, nil, 0, bad)
		expect({ Stream.AppendStruct(s, frozen, 7, 2, nil, 0, bad) }).toEqual({ status })
		expect({ select(2, Codec.Compile.NumberKeys(frozen)) }).toEqual({
			{ "hp" },
			false,
			{ "blob", "name", "title" },
			frozen.Size.MaxSize - 20,
		})
		-- Zero-length strings and buffers need no key because there is no length to
		-- count.
		local empty = Codec.Codec({ none = T.String(0), void = T.Optional(T.Buffer(0)), n = T.U8 })
		expect(empty._EncodeMode).toBe("Struct")
		expect(Stream.Append(s, empty, 8, 2, nil, 0, { none = "", n = 1 })).toBeNil()
		expect({ rawget(empty, "_Texts"), rawget(empty, "_Room") }).toEqual({ false, empty.Size.MaxSize })
	end)

	it(
		"AppendStructB writes AppendB's record for a plain struct, and declines any other with nothing written",
		function()
			local member = { FullName = "M" }
			local took = 0
			for name, schema in SCHEMAS do
				local codec = Codec.Codec(schema, "S2C")
				local prot = protected(codec)
				for _, v in variants(schema, VALID[name]) do
					for _, wire in { 5, 300 } do
						local s, twin = Stream.New(256), Stream.New(256)
						local status, bodyLen = Stream.AppendStructB(s, codec, wire, 2, member, 9, v)
						local last = Stream.LastBytes
						local want, wantLen = Fakes.AppendB(twin, prot, wire, 1, 2, member, 9, v)
						if status == nil then
							took += 1
							expect({ name, want, bodyLen, last }).toEqual({ name, nil, wantLen, Stream.LastBytes })
							expect(state(s)).toEqual(state(twin))
						else
							expect({ name, s.N, s.Count, s.RefN }).toEqual({ name, 0, 0, 0 })
							if status ~= false then
								expect({ name, status }).toEqual({ name, want })
							end
						end
					end
				end
			end
			expect(took).toBeGreaterThan(40)
			-- Exclude two-byte lengths, busy streams and streams without enough room.
			local long = Codec.Codec({ text = T.String(80) }, "S2C")
			local s = Stream.New(256)
			expect((Stream.AppendStructB(s, long, 5, 2, member, 9, { text = "x" }))).toBe(false)
			local flat = Codec.Codec(SCHEMAS.flat, "S2C")
			local small = Stream.New(8)
			expect((Stream.AppendStructB(small, flat, 5, 2, member, 9, VALID.flat))).toBe(false)
			expect((Stream.AppendStructB(Stream.New(64), flat, 5, 2, member, 9, VALID.flat))).toBeNil()
		end
	)

	-- FireAllEach uses Datagram.WriteRun to encode each value at the start of a scratch
	-- stream.
	it("StructB writes AppendStructB's record at the stream's start and takes exactly the values it takes", function()
		local member = { FullName = "M" }
		local schemas = table.clone(SCHEMAS)
		-- Try the largest body with a one-byte lenRefs and one byte more.
		schemas.at63 =
			{ a = T.Vector3(), b = T.Vector3(), c = T.Vector3(), d = T.Vector3(), e = T.Vector3(), f = T.U16, g = T.U8 }
		schemas.at64 = table.clone(schemas.at63)
		schemas.at64.h = T.U8
		-- Put a vector first for the checked encoder in Codec/Flat.
		schemas.vectorFirst = { at = T.Vector3(), n = T.U8 }
		local valid = table.clone(VALID)
		valid.at63 =
			{ a = Vector3.one, b = Vector3.one, c = Vector3.one, d = Vector3.one, e = Vector3.one, f = 1, g = 2 }
		valid.at64 = table.clone(valid.at63)
		valid.at64.h = 3
		valid.vectorFirst = { at = Vector3.new(1, 2, 3), n = 4 }
		local took = 0
		for name, schema in schemas do
			for _, frozen in { false, true } do
				local codec = Codec.Codec(schema, "S2C")
				if frozen then
					table.freeze(codec)
				end
				local list = variants(schema, valid[name])
				table.insert(list, setmetatable(table.clone(valid[name]), {}))
				for _, v in list do
					for _, wire in { 5, 300 } do
						local s, twin = Stream.New(256), Stream.New(256)
						s.Buf = buffer.create(256)
						buffer.fill(s.Buf, 0, 0xAA)
						local len = Stream.StructB(s, codec, wire, v)
						local status = Stream.AppendStructB(twin, codec, wire, 2, member, 9, v)
						if status == nil then
							took += 1
							expect({ name, Fakes.Hex(s.Buf, 0, len) }).toEqual({ name, Fakes.Hex(twin.Buf, 0, twin.N) })
						else
							expect({ name, len }).toEqual({ name, nil })
						end
						expect({ name, s.N, s.Count }).toEqual({ name, 0, 0 })
					end
				end
				-- A run requests the checked encoder once for a codec under 64 bytes.
				-- Frozen codecs cache it separately.
				expect(rawget(codec, "_Checked") == nil).toBe(frozen or codec.Size.MaxSize >= 64)
			end
		end
		expect({ Codec.Codec(schemas.at63).Size.MaxSize, Codec.Codec(schemas.at64).Size.MaxSize }).toEqual({ 63, 64 })
		expect(took).toBeGreaterThan(80)
	end)

	it(
		"AppendStructB takes a struct by the room its value needs too, and leaves one a byte short to AppendB",
		function()
			-- Leave room for the actual encoding so reserving the maximum would force
			-- the stream to grow.
			local member = { FullName = "M" }
			local codec = Codec.Codec({ name = T.String(40), n = T.U8 }, "S2C")
			local prot = protected(codec)
			local value = { name = "Ada", n = 7 }
			local room = codec.Size.MaxSize - 40 + 3
			expect({ codec._EncodeMode, codec.Size.MaxSize }).toEqual({ "Struct", 42 })
			for _, wire in { 5, 300 } do
				for _, short in { 0, 1 } do
					local cap = 2 + 3 + room + 3 - short
					local s, twin = Stream.New(cap), Stream.New(cap)
					for _, x in { s, twin } do
						expect(Stream.Append(x, Fakes.Codec("u8"), 7, 1, member, 3, 2)).toBeNil()
					end
					local buf = s.Buf
					local status, bodyLen = Stream.AppendStructB(s, codec, wire, 2, member, 9, value)
					local where = `wire {wire} short {short}`
					if short == 0 then
						local want, wantLen = Fakes.AppendB(twin, prot, wire, 1, 2, member, 9, value)
						expect({ where, status, bodyLen, s.Buf == buf }).toEqual({ where, want, wantLen, true })
						expect({ where, state(s) }).toEqual({ where, state(twin) })
					else
						expect({ where, status, s.N, s.Count, s.Buf == buf }).toEqual({ where, false, 2, 1, true })
					end
				end
			end
		end
	)

	it("keeps AppendNumeric to Numeric codecs: it reads Arity and Encode, never the Struct mode", function()
		local codec = Codec.Codec(T.U16)
		local _ = codec.Encode
		local reads = {}
		local spy = setmetatable({}, {
			__index = function(_, key)
				table.insert(reads, key)
				return codec[key]
			end,
		})
		local s = Stream.New(64)
		expect(Stream.AppendNumeric(s, spy, 5, 2, nil, 0, 300)).toBeNil()
		expect(reads).toEqual({ "Arity", "Encode" })
		expect(Fakes.Hex(s.Buf, 0, s.N)).toBe("05 2c 01")
	end)

	it("checks a value AppendStruct rejects only once, and checks the next value again", function()
		local codec = Codec.Codec(SCHEMAS.flat)
		local s, twin = Stream.New(64), Stream.New(64)
		local prot = protected(codec)
		-- Build the number keys before measuring the append.
		expect(Stream.Append(s, codec, 5, 2, nil, 0, VALID.flat)).toBeNil()
		expect(Stream.Append(twin, prot, 5, 2, nil, 0, VALID.flat)).toBeNil()
		local reads = {}
		local spy = setmetatable({}, {
			__index = function(_, key)
				table.insert(reads, key)
				return codec[key]
			end,
		})
		local function checks(): number
			local n = 0
			for _, key in reads do
				n += if key == "_Numbers" then 1 else 0
			end
			table.clear(reads)
			return n
		end
		-- A numeric string fails the direct check. Let the encoder decide whether to
		-- accept it.
		local bad = { a = "7", b = 0.5 }
		local status = Stream.Append(twin, prot, 5, 2, nil, 0, bad)
		expect(status).never.toBeNil()
		expect(Stream.AppendStruct(s, spy, 5, 2, nil, 0, bad)).toBe(status)
		expect(checks()).toBe(1)
		expect(Stream.Append(s, spy, 5, 2, nil, 0, VALID.flat)).toBeNil()
		expect(Stream.Append(twin, prot, 5, 2, nil, 0, VALID.flat)).toBeNil()
		expect(checks()).toBe(1)
		expect(state(s)).toEqual(state(twin))
	end)

	it("falls back to Append, which grows the stream, when the stream is full (N == Cap)", function()
		for _, case in
			{
				{ Stream.AppendNumeric, Codec.Codec(T.U16), 300, "05 2c 01" },
				{ Stream.AppendStruct, Codec.Codec(SCHEMAS.flat), VALID.flat, "05 07 00 00 00 00 3f" },
			}
		do
			local append, codec, v, hex = case[1], case[2], case[3], case[4]
			local s = Stream.New(32)
			Stream.AppendRaw(s, buffer.create(32), 0, 32, nil, 0, 1, nil, 0)
			expect({ s.N, s.Cap }).toEqual({ 32, 32 })
			expect(append(s, codec, 5, 2, nil, 0, v)).toBeNil()
			expect({ s.Count, Fakes.Hex(s.Buf, 32, s.N - 32) }).toEqual({ 2, hex })
		end
	end)

	it("never grows a stream on the direct path: the check keeps the writers' 4-byte length reserve", function()
		local codec = Codec.Codec({ name = T.String(8), tag = T.Optional(T.String(8)), n = T.U8 })
		local value = { name = string.rep("a", 8), tag = string.rep("b", 8), n = 1 }
		local cap = 2 + codec.Size.MaxSize + 3
		local s = Stream.New(cap)
		local buf = s.Buf
		expect(s.Cap).toBe(cap)
		expect(Stream.AppendStruct(s, codec, 300, 2, nil, 0, value)).toBeNil()
		expect({ s.Buf == buf, s.Cap, s.N }).toEqual({ true, cap, cap - 3 })
	end)

	it(
		"AppendStructB takes a body of up to 63 bytes: one that can be 64 needs two bytes of length and is AppendB's",
		function()
			local member = { FullName = "M" }
			for _, case in { { 62, true }, { 63, false } } :: { { any } } do
				local codec = Codec.Codec({ text = T.String(case[1]) }, "S2C")
				local prot = protected(codec)
				local value = { text = string.rep("x", case[1]) }
				expect({ codec._EncodeMode, codec.Size.MaxSize }).toEqual({ "Struct", case[1] + 1 })
				local s, twin = Stream.New(256), Stream.New(256)
				local status, bodyLen = Stream.AppendStructB(s, codec, 5, 2, member, 9, value)
				local want, wantLen = Fakes.AppendB(twin, prot, 5, 1, 2, member, 9, value)
				if case[2] then
					-- One byte each for the id and length plus 63 body bytes make 65.
					expect({ bodyLen, s.N, status }).toEqual({ wantLen, 65, want })
					expect(state(s)).toEqual(state(twin))
				else
					expect({ status, s.N, s.Count }).toEqual({ false, 0, 0 })
					-- A 64-byte body needs two length bytes and a one-byte id, making
					-- 67.
					expect({ wantLen, twin.N, want }).toEqual({ 64, 67 })
				end
			end
		end
	)

	-- Only the direct path passes the target stream itself to the encoder.
	local function watched(codec)
		local encode = codec.Encode
		local checked = Codec.Compile.Checked(codec)
		local copy = table.clone(codec)
		local writer
		copy.Encode = function(w, ...)
			writer = w
			return encode(w, ...)
		end
		if checked then
			copy._Checked = function(w, ...)
				local b, c, status = checked(w, ...)
				writer = if status == nil then w else nil
				return b, c, status
			end
		end
		return copy, function(s)
			local direct = writer == s
			writer = nil
			return direct
		end
	end
	-- The largest possible body takes 1,544 bytes, more than any stream in these cases
	-- holds.
	local LONG = { name = T.String(), note = T.Optional(T.String()), blob = T.Buffer(), n = T.U8 }
	-- Start both paths with cap bytes of capacity and one 2-byte record already
	-- committed.
	local function pair(cap: number)
		local s, twin = Stream.New(cap), Stream.New(cap)
		for _, x in { s, twin } do
			expect(Stream.Append(x, Fakes.Codec("u8"), 7, 1, nil, 3, 2)).toBeNil()
		end
		return s, twin
	end

	it(
		-- The fixed part takes 8 bytes. Vary only the bytes held by strings and buffers
		-- to check the exact boundary for writing in place.
		"asks the room of the value, not of the largest body: its strings and buffers at their own length",
		function()
			local codec, direct = watched(Codec.Codec(LONG, "S2C"))
			local prot = protected(codec)
			local fixed = codec.Size.MaxSize - (256 + 256 + 1024)
			expect({ codec._EncodeMode, codec.Size.MaxSize, fixed }).toEqual({ "Struct", 1544, 8 })
			for _, case in
				{
					{ { name = "Ada", blob = buffer.fromstring("xy"), n = 7 }, 5 },
					{ { name = "", blob = buffer.create(0), n = 7 }, 0 },
					{ { name = "Ada", note = "hi", blob = buffer.create(40), n = 7 }, 45 },
					{ { name = string.rep("n", 200), note = "", blob = buffer.create(0), n = 7 }, 200 },
				} :: { { any } }
			do
				local value, held = case[1], case[2]
				local room = fixed + held
				-- AppendStruct reserves two bytes for the wire id. Append has already
				-- written its single byte when it checks.
				for _, how in { { Stream.AppendStruct, 2 }, { Stream.Append, 1 } } :: { { any } } do
					for _, short in { 0, 1 } do
						local s, twin = pair(2 + how[2] + room + 3 - short)
						local buf = s.Buf
						Stream.LastBytes, Stream.LastError = -1, "stale"
						local status = how[1](s, codec, 5, 2, nil, 4, value)
						local last, err = Stream.LastBytes, Stream.LastError
						local took = direct(s)
						Stream.LastBytes, Stream.LastError = -1, "stale"
						local want = Stream.Append(twin, prot, 5, 2, nil, 4, value)
						expect({ held, last, err, status }).toEqual({ held, Stream.LastBytes, Stream.LastError, want })
						expect({ held, state(s) }).toEqual({ held, state(twin) })
						expect({ held, how[2], short, took }).toEqual({ held, how[2], short, short == 0 })
						expect({ held, took and s.Buf ~= buf, last - 1 <= room }).toEqual({ held, false, true })
					end
				end
			end
		end
	)

	it(
		"counts nothing for a value in a string's or a buffer's place that is not one, and reads no length of it",
		function()
			local codec, direct = watched(Codec.Codec(LONG, "S2C"))
			local prot = protected(codec)
			local lengths = 0
			local sized = setmetatable({}, {
				__len = function()
					lengths += 1
					return 500
				end,
			})
			-- The encoder refuses each value before writing. A field's metatable cannot
			-- interfere because nothing reads through it.
			for i, value in
				{
					{ name = 5, blob = buffer.create(1), n = 7 },
					{ name = sized, blob = buffer.create(1), n = 7 },
					{ name = "Ada", note = sized, blob = buffer.create(1), n = 7 },
					{ name = "Ada", blob = "four", n = 7 },
					{ name = "Ada", blob = sized, n = 7 },
					{ name = buffer.create(2), blob = buffer.create(1), n = 7 },
					{ blob = buffer.create(1), n = 7 },
				} :: { any }
			do
				local s, twin = pair(64)
				local status = Stream.AppendStruct(s, codec, 5, 2, nil, 4, value)
				expect({ i, status ~= nil, direct(s) }).toEqual({ i, true, true })
				expect({ i, status }).toEqual({ i, Stream.Append(twin, prot, 5, 2, nil, 4, value) })
				expect({ i, state(s), s.Cap }).toEqual({ i, state(twin), 64 })
			end
			expect(lengths).toBe(0)
		end
	)

	it(
		"checks a value once when the stream is short of its room, and a frozen codec's value by its room too",
		function()
			local codec = Codec.Codec(LONG, "S2C")
			local value = { name = "Ada", blob = buffer.fromstring("xy"), n = 7 }
			local room = 8 + 5
			local s = Stream.New(256)
			expect(Stream.AppendStruct(s, codec, 5, 2, nil, 0, value)).toBeNil()
			local reads = {}
			local spy = setmetatable({}, {
				__index = function(_, key)
					table.insert(reads, key)
					return codec[key]
				end,
			})
			local function checks(): number
				local n = 0
				for _, key in reads do
					n += if key == "_Numbers" then 1 else 0
				end
				table.clear(reads)
				return n
			end
			-- With one byte missing, Append must reuse the check from AppendStruct.
			local short = pair(2 + 2 + room + 3 - 1)
			expect(Stream.AppendStruct(short, spy, 5, 2, nil, 0, value)).toBeNil()
			expect(checks()).toBe(1)
			-- A new value needs a fresh check and can go straight into the stream.
			local fits = pair(2 + 1 + room + 3)
			local buf = fits.Buf
			expect(Stream.Append(fits, spy, 5, 2, nil, 0, value)).toBeNil()
			expect({ checks(), fits.Buf == buf }).toEqual({ 1, true })
			-- A frozen codec must read the keys and fixed size from the side table each
			-- time.
			local frozen, direct = watched(Codec.Codec(LONG, "S2C"))
			table.freeze(frozen)
			for _, shortBy in { 0, 1 } do
				local stream = pair(2 + 2 + room + 3 - shortBy)
				expect(Stream.AppendStruct(stream, frozen, 5, 2, nil, 0, value)).toBeNil()
				expect({ shortBy, direct(stream) }).toEqual({ shortBy, shortBy == 0 })
			end
		end
	)

	-- Try each random struct with an exact fit and with too little room.
	it("holds for random structs and values, every stream sized to the byte", function()
		local Values = require(script.Parent.RandomValues)
		local Rng = Values.Rng
		local ctx = Values.World({})
		local rng = Rng.New(128)
		local function field(): any
			local which = Rng.U32(rng) % 6
			if which == 0 then
				return T.String(Values.Pick(rng, { 0, 1, 20, 127, 128, 300 }))
			elseif which == 1 then
				return T.Buffer(Values.Pick(rng, { 0, 5, 127, 128, 300 }))
			elseif which == 2 then
				return Values.Pick(rng, { T.Bool, T.Enum("a", "b", "c"), T.Literal("k"), T.Literal(1, false, "s") })
			end
			return Values.Pick(rng, { T.U8, T.U16, T.I32, T.F32, T.F64, T.VarInt, T.Angle, T.Float(0, 1, 1 / 255) })
		end
		local started = os.clock()
		local structs, inPlace, protectedSends = 0, 0, 0
		while structs < 400 and os.clock() - started < 5 do
			structs += 1
			local schema = {}
			for i = 1, Values.Int(rng, 1, 8) do
				local f = field()
				schema["f" .. i] = if Values.Chance(rng, 3) then T.Optional(f) else f
			end
			if Values.Chance(rng, 4) then
				schema.at = T.Vector3()
			end
			-- Include four fixed bytes so Append cannot grow by a smaller amount just
			-- to fit the wire id.
			schema.pad = T.U32
			local direction = if Values.Chance(rng, 2) then "S2C" else "C2S"
			local codec, direct = watched(Codec.Codec(schema, direction))
			local prot = protected(codec)
			local node = codec.Node
			expect(codec._EncodeMode).toBe("Struct")
			local fixed = codec.Size.MaxSize
			local texts = {}
			for _, key in node.FieldOrder do
				local f = node.Fields[key]
				local inner = if f.Kind == "Optional" then f.Inner else f
				-- A zero-length field needs no room because the encoder rejects longer
				-- values before writing.
				if (inner.Kind == "String" or inner.Kind == "Buffer") and inner.MaxLength > 0 then
					fixed -= inner.MaxLength
					table.insert(texts, key)
				end
			end
			for case = 1, 12 do
				local valid = case <= 8
				local seed = Rng.U32(rng)
				local function value(): any
					local r = Rng.New(seed)
					return if valid then Values.Value(node, r, ctx) else Values.Invalid(node, r, ctx)
				end
				local room = fixed
				local shape = value()
				if type(shape) == "table" then
					for _, key in texts do
						local x = rawget(shape, key)
						room += if type(x) == "string" then #x elseif type(x) == "buffer" then buffer.len(x) else 0
					end
				end
				-- The encoder rejects overlong strings before writing, so the largest
				-- valid body always gives enough room.
				room = math.min(room, codec.Size.MaxSize)
				-- The encoder accepts a table with all three Vector3 fields. The direct
				-- check requires a vector.
				local plain = valid and (schema.at == nil or type(shape.at) == "vector")
				for _, how in { { Stream.AppendStruct, 2 }, { Stream.Append, 1 } } :: { { any } } do
					for _, short in { 0, 1 } do
						local s, twin = pair(2 + how[2] + room + 3 - short)
						local buf = s.Buf
						Stream.LastBytes, Stream.LastError = -1, "stale"
						local status = how[1](s, codec, 5, 2, nil, 4, value())
						local last, err = Stream.LastBytes, Stream.LastError
						local took = direct(s)
						Stream.LastBytes, Stream.LastError = -1, "stale"
						local want = Stream.Append(twin, prot, 5, 2, nil, 4, value())
						local where = `struct {structs} case {case} seed {seed} short {short} cap {s.Cap}`
						expect({ where, last, tostring(err), status }).toEqual({
							where,
							Stream.LastBytes,
							tostring(Stream.LastError),
							want,
						})
						expect({ where, state(s) }).toEqual({ where, state(twin) })
						-- A plain value must go straight into the buffer when it fits.
						-- The direct path must never grow the buffer or run one byte
						-- short.
						expect({ where, took and (short == 1 or s.Buf ~= buf) }).toEqual({ where, false })
						if plain then
							expect({ where, took }).toEqual({ where, short == 0 })
						end
						inPlace += if took then 1 else 0
						protectedSends += if took then 0 else 1
					end
				end
			end
		end
		expect({ structs > 10, inPlace > 100, protectedSends > 100 }).toEqual({ true, true, true })
	end)

	for _, direction in { "S2C", "C2S" } do
		it(`leaves exactly the protected path's stream, status, LastError and LastBytes ({direction})`, function()
			local member = { FullName = "M" }
			for name, schema in SCHEMAS do
				local codec = Codec.Codec(schema, direction)
				local prot = protected(codec)
				local values = variants(schema, VALID[name])
				local proxy = setmetatable({}, { __index = VALID[name] })
				local locked = setmetatable(table.clone(VALID[name]), { __metatable = false })
				for _, v in { proxy, locked, setmetatable(table.clone(VALID[name]), {}), 5, "s", true } do
					table.insert(values, v)
				end
				for _, wire in { 5, 300 } do
					for _, cap in { 64, 1 } do
						for i, v in values do
							local a, b, c = Stream.New(cap), Stream.New(cap), Stream.New(cap)
							for _, s in { a, b, c } do
								expect(Stream.Append(s, Fakes.Codec("u8"), 7, 1, member, 3, 2)).toBeNil()
								s.GenericLeft = 77
							end
							local results = {}
							for k, run in
								{
									function()
										return Stream.Append(a, codec, wire, 2, member, 4, v)
									end,
									function()
										return Stream.AppendStruct(c, codec, wire, 2, member, 4, v)
									end,
									function()
										return Stream.Append(b, prot, wire, 2, member, 4, v)
									end,
								}
							do
								Stream.LastBytes, Stream.LastError = -1, "stale"
								local status = run()
								results[k] = { status, Stream.LastBytes, Stream.LastError }
							end
							local where = `{name} {direction} wire {wire} cap {cap} value {i}`
							expect({ where, results[1] }).toEqual({ where, results[3] })
							expect({ where, results[2] }).toEqual({ where, results[3] })
							expect({ where, state(a) }).toEqual({ where, state(b) })
							expect({ where, state(c) }).toEqual({ where, state(b) })
						end
					end
				end
			end
		end)
	end

	it(
		"runs a proxy's __index, a locked metatable's and a field's metamethods only inside an isolated writer",
		function()
			local codec = Codec.Codec(SCHEMAS.flat)
			local depths = {}
			local proxy = setmetatable({}, {
				__index = function(_, key)
					table.insert(depths, Stream.Encoding())
					return if key == "a" then 3 else 0.25
				end,
			})
			local locked = setmetatable({}, {
				__metatable = "locked",
				__index = function(_, key)
					table.insert(depths, Stream.Encoding())
					return if key == "a" then 4 else 0.25
				end,
			})
			local field = {
				a = setmetatable({}, {
					__idiv = function()
						table.insert(depths, Stream.Encoding())
						return 1
					end,
				}),
				b = 1,
			}
			local s = Stream.New(64)
			expect(Stream.AppendStruct(s, codec, 5, 2, nil, 0, proxy)).toBeNil()
			expect(Stream.Append(s, codec, 5, 2, nil, 0, locked)).toBeNil()
			expect(Stream.AppendStruct(s, codec, 5, 2, nil, 0, field)).toBe(Codec.Status.EncodeFail)
			expect(depths).toEqual({ 1, 1, 1, 1, 1 })
			expect(s.Count).toBe(2)
			expect(Fakes.Hex(s.Buf, 0, s.N)).toBe("05 03 00 00 00 80 3e 05 04 00 00 00 80 3e")
			expect(Stream.Encoding()).toBe(0)
		end
	)

	it("diverts a send a metamethod makes into the same stream and splices it in first", function()
		local codec = Codec.Codec(SCHEMAS.flat)
		local s = Stream.New(64)
		local inner
		local value = setmetatable({}, {
			__index = function(_, key)
				if key == "a" and inner == nil then
					inner = Stream.AppendStruct(s, codec, 6, 2, nil, 0, { a = 9, b = 1 })
				end
				return if key == "a" then 2 else 0.5
			end,
		})
		expect(Stream.AppendStruct(s, codec, 5, 2, nil, 0, value)).toBeNil()
		expect(inner).toBeNil()
		expect(s.Count).toBe(2)
		expect(Fakes.Hex(s.Buf, 0, s.N)).toBe("06 09 00 00 00 80 3f 05 02 00 00 00 00 3f")
		expect(Stream.Encoding()).toBe(0)
	end)

	it(
		"asks nothing of a struct sent inside another encode, and a send refused there leaves no decision behind",
		function()
			local codec = Codec.Codec(SCHEMAS.flat)
			local s = Stream.New(256)
			-- Build the number keys before measuring the append.
			expect(Stream.Append(s, codec, 5, 2, nil, 0, VALID.flat)).toBeNil()
			local reads = {}
			local spy = setmetatable({}, {
				__index = function(_, key)
					table.insert(reads, key)
					return codec[key]
				end,
			})
			local function checks(): number
				local n = 0
				for _, key in reads do
					n += if key == "_Numbers" then 1 else 0
				end
				table.clear(reads)
				return n
			end
			-- A nested append from a converter uses the protected path without
			-- checking, whichever append is called.
			local asked = {}
			local outer = Codec.Codec(T.Wrap(T.U16, function(v)
				for _, nested in { Stream.Append, Stream.AppendStruct } do
					expect(nested(s, spy, 6, 2, nil, 0, VALID.flat)).toBeNil()
					table.insert(asked, checks())
				end
				return v
			end, function(v)
				return v
			end))
			expect(Stream.Append(s, outer, 5, 2, nil, 0, 4)).toBeNil()
			expect(asked).toEqual({ 0, 0 })
			-- Refuse a send at the depth limit before encoding. The next struct must
			-- still be checked and written in place.
			local refused
			local deep
			deep = Codec.Codec(T.Wrap(T.U16, function(v)
				if Stream.Encoding() < Stream.MaxNested then
					Stream.Append(s, deep, 7, 2, nil, 0, 1)
				else
					refused = Stream.AppendStruct(s, spy, 6, 2, nil, 0, VALID.flat)
				end
				return v
			end, function(v)
				return v
			end))
			expect(Stream.Append(s, deep, 7, 2, nil, 0, 1)).toBeNil()
			expect({ refused, Stream.Encoding(), checks() }).toEqual({ Codec.Status.EncodeNested, 0, 0 })
			local fresh = Stream.New(64)
			local buf = fresh.Buf
			expect(Stream.Append(fresh, spy, 6, 2, nil, 0, VALID.flat)).toBeNil()
			expect({ checks(), fresh.Buf == buf, Fakes.Hex(fresh.Buf, 0, fresh.N) }).toEqual({
				1,
				true,
				"06 07 00 00 00 00 3f",
			})
		end
	)

	it("falls back to Append on a busy stream (a converter's send), exactly as Append would", function()
		local flat = Codec.Codec(SCHEMAS.flat)
		local results = {}
		for _, nested in { Stream.AppendStruct, Stream.Append } do
			local s = Stream.New(64)
			local during
			local outer = Codec.Codec(T.Wrap(T.U16, function(v)
				during = Stream.Encoding()
				expect(nested(s, flat, 6, 2, nil, 0, { a = 9, b = 1 })).toBeNil()
				return v
			end, function(v)
				return v
			end))
			expect(Stream.Append(s, outer, 5, 2, nil, 0, 4)).toBeNil()
			table.insert(results, { during, s.Count, Fakes.Hex(s.Buf, 0, s.N), Stream.Encoding() })
		end
		expect(results[1]).toEqual(results[2])
		expect(results[1]).toEqual({ 1, 2, "06 09 00 00 00 80 3f 05 04 00", 0 })
	end)
end)

describe("Bools mode", function()
	local SCHEMA = T.Array(T.Bool, 16)

	-- The recording encoder reveals whether it receives the caller's stream or a
	-- scratch stream.
	local function watched(codec)
		local encode = codec.Encode
		local copy = table.clone(codec)
		local seen, depths = {}, {}
		copy.Encode = function(w, ...)
			table.insert(seen, w)
			table.insert(depths, Stream.Encoding())
			return encode(w, ...)
		end
		return copy, seen, depths
	end

	local function lists(): { any }
		local rng = Random.new(5)
		local out = { {}, { true }, { false }, { true, 1 }, { "x" }, { true, nil, true }, table.create(17, true) }
		for _, n in { 7, 8, 9, 16 } do
			local list = table.create(n)
			for i = 1, n do
				list[i] = rng:NextNumber() < 0.5
			end
			table.insert(out, list)
		end
		local odd = table.create(9, true)
		odd[9] = 0
		table.insert(out, odd)
		return out
	end

	it("marks a payload that is an array of Bool, and nothing else", function()
		expect(Codec.Codec(SCHEMA, "S2C")._EncodeMode).toBe("Bools")
		expect(Codec.Codec(SCHEMA, "C2S")._EncodeMode).toBe("Bools")
		local others = {
			optionalItems = T.Array(T.Optional(T.Bool), 4),
			bytes = T.Array(T.U8, 4),
			optional = T.Optional(T.Array(T.Bool, 4)),
			field = { list = T.Array(T.Bool, 4) },
			nested = T.Array(T.Array(T.Bool, 2), 2),
		}
		for name, schema in others do
			expect({ name, Codec.Codec(schema, "S2C")._EncodeMode }).toEqual({ name, nil })
		end
		expect(Codec.Args({ SCHEMA })._EncodeMode).toBeNil()
	end)

	it("encodes a plain list in place and anything else protected, each as the protected path does", function()
		local member = { FullName = "M" }
		local codec = Codec.Codec(SCHEMA, "S2C")
		local prot = protected(codec)
		local spy, seen, depths = watched(codec)
		local counted = setmetatable({ true, false }, {
			__len = function()
				return 3
			end,
			__index = function()
				return true
			end,
		})
		local values = lists()
		local throws = setmetatable({}, {
			__len = function()
				error("no length")
			end,
		})
		for _, v in { counted, throws, setmetatable({ true }, {}), 5, "x", false } do
			table.insert(values, v)
		end
		table.insert(values, nil)
		local inPlace = 0
		for i = 1, #values + 1 do
			local v = values[i]
			local plain = type(v) == "table" and getmetatable(v) == nil
			for _, b in { false, true } do
				for _, cap in { 64, 2 } do
					local s, twin = Stream.New(cap), Stream.New(cap)
					table.clear(seen)
					table.clear(depths)
					local status, want, last, thrown
					if b then
						status = table.pack(Fakes.AppendB(s, spy, 5, 1, 2, member, 9, v))
						last, thrown = Stream.LastBytes, Stream.LastError
						want = table.pack(Fakes.AppendB(twin, prot, 5, 1, 2, member, 9, v))
						status[4], want[4] = status[4] == s, want[4] == twin
					else
						status = table.pack(Stream.Append(s, spy, 5, 2, member, 9, v))
						last, thrown = Stream.LastBytes, Stream.LastError
						want = table.pack(Stream.Append(twin, prot, 5, 2, member, 9, v))
					end
					local where = `value {i} AppendB {b} cap {cap}`
					expect({ where, status }).toEqual({ where, want })
					expect({ where, state(s), last, thrown }).toEqual({
						where,
						state(twin),
						Stream.LastBytes,
						Stream.LastError,
					})
					expect({ where, #seen, seen[1] == s, depths[1] }).toEqual({
						where,
						1,
						plain,
						if plain then 0 else 1,
					})
					if plain then
						inPlace += 1
					end
				end
			end
		end
		expect(inPlace).toBe(4 * #lists())
	end)

	it("takes the protected path in a busy stream: a converter's send", function()
		local member = { FullName = "M" }
		local codec = Codec.Codec(SCHEMA, "S2C")
		local spy, _, depths = watched(codec)
		local results = {}
		for _, inner in { spy, protected(codec) } do
			local s = Stream.New(64)
			local outer = Codec.Codec(T.Wrap(T.U16, function(v)
				expect(Stream.Append(s, inner, 6, 2, member, 0, { true, false, true })).toBeNil()
				return v
			end, function(v)
				return v
			end))
			expect(Stream.Append(s, outer, 5, 2, member, 0, 4)).toBeNil()
			table.insert(results, { s.Count, Fakes.Hex(s.Buf, 0, s.N), Stream.Encoding() })
		end
		expect(results[1]).toEqual(results[2])
		expect(results[1]).toEqual({ 2, "06 03 05 05 04 00", 0 })
		expect(depths).toEqual({ 2 })
	end)
end)
