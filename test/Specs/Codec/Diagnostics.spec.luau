--!nonstrict
-- These checks cover diagnostics for invalid sends, member
-- definitions and schema limits.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local itLune = if TestHost.IsLune then it else it.skip
local t = H.T
local Signet = H.Signet
local Validate = require(Signet.Codec.Validate)
local Zero = require(Signet.Codec.Zero)
local Compile = H.Compile
local Node = H.Node

local function explain(schema, value, direction)
	return H.Codec(schema, direction).Explain(value)
end

-- Only the fields that CheckMember reads are needed from the MemberRecord built by
-- Schema/Define.
local function member(kind, schema, options, directions)
	local node = Node.Normalize(schema, "Combat.X")
	local opts = {
		Delivery = "Reliable",
		Priority = "Normal",
		Broadcast = "Auto",
		Hot = false,
		Chunk = false,
		Cost = 1,
		AllowUnknown = false,
		AllowCustom = false,
		Idempotent = false,
		InFlight = 4,
		QueueBeforeReady = true,
		Timeout = 10,
		CancelOnTimeout = false,
		RateLimit = { PerSecond = 60, Burst = 120 },
	}
	for k, v in options or {} do
		opts[k] = v
	end
	local payload = {}
	for _, dir in directions or { "C2S" } do
		payload[dir] = Compile.Payload(node, { Direction = dir, Path = "Combat.X" })
	end
	return {
		Name = "X",
		Path = "X",
		FullName = "Combat.X",
		Kind = kind,
		Tuple = false,
		Arity = 1,
		C2S = payload.C2S ~= nil,
		S2C = payload.S2C ~= nil,
		Options = opts,
		Schema = node,
		Payload = payload,
		Request = {},
		Response = {},
	}
end

local function check(m, studio, warnings)
	return pcall(Compile.CheckMember, m, {
		Studio = studio == true,
		Warn = function(code, message)
			if warnings then
				table.insert(warnings, { code, message })
			end
		end,
	})
end

describe("send-side messages", function()
	it("has these texts", function()
		expect(explain({ charge = t.Float(0, 1, 1 / 255) }, { charge = 1.5 })).toBe(
			"data.charge: expected number in 0..1 step 1/255 (t.Float), got 1.5"
		)
		expect(explain({ at = t.Vector3(t.F16) }, { at = vector.create(0 / 0, 0, 0) })).toBe(
			"data.at: expected finite Vector3 (t.Vector3(t.F16)), got (nan, 0, 0)"
		)
		expect(explain(t.Map(t.U8, t.U16), { [3] = -1 })).toBe(
			"data[3]: map value: expected integer 0..65535 (t.U16), got -1"
		)
		local args = H.Args({ t.Vector3(), t.F32 }, "C2S", { "position", "speed" })
		expect(args.Explain(vector.create(1, 2, 3), nil)).toBe("argument 2 (speed): expected number (t.F32), got nil")
		expect(Validate.Default(t.Struct({ phase = t.Enum("lobby", "play", "end") }), { phase = "pause" }, "default")).toBe(
			'default.phase: expected "lobby" | "play" | "end" (t.Enum), got "pause"'
		)
	end)

	it("quotes a field name that is no identifier, and sizes a vector inside t.Unknown", function()
		expect(explain({ ["my key"] = t.U8 }, { ["my key"] = "x" })).toBe(
			'data["my key"]: expected integer 0..255 (t.U8), got "x"'
		)
		expect(explain(t.Unknown(100), { vector.create(1, 2, 3), true })).toBeNil()
		for _, bad in { vector.create(0 / 0, 0, 0), vector.create(0, math.huge, 0), vector.create(0, 0, -math.huge) } do
			expect((string.find(explain(t.Unknown(100), { bad }) :: string, "(t.Unknown)", 1, true))).never.toBeNil()
		end
	end)

	it("drops the value in the live form", function()
		local codec = H.Codec({ charge = t.Float(0, 1, 1 / 255) })
		expect(codec.ExplainNoValue({ charge = 1.5 })).toBe("data.charge: expected number in 0..1 step 1/255 (t.Float)")
	end)

	it("diagnostics never replay a wrapper or custom writer and validator", function()
		local wrappedCalls, writes, validations = 0, 0, 0
		local wrapped = t.Wrap(t.U16, function(value)
			wrappedCalls += 1
			return value
		end, function(value)
			return value
		end)
		local wrappedCodec = H.Codec(wrapped)
		local _, _, status = H.Encode(wrappedCodec, -1)
		expect(status).never.toBeNil()
		wrappedCodec.Explain(-1)
		wrappedCodec.ExplainNoValue(-1)
		expect(wrappedCalls).toBe(1)
		local custom = t.Custom({
			Id = "diagnostic-counts",
			MinSize = 1,
			MaxSize = 1,
			Write = function(b, offset)
				writes += 1
				buffer.writeu8(b, offset, 1)
				return 1
			end,
			Read = function()
				return 1, 1
			end,
			Validate = function()
				validations += 1
				return false
			end,
		})
		local customCodec = H.Codec(custom)
		local _, _, customStatus = H.Encode(customCodec, 1)
		expect(customStatus).never.toBeNil()
		customCodec.Explain(1)
		customCodec.ExplainNoValue(1)
		expect(writes).toBe(1)
		expect(validations).toBe(1)
		-- Default validation calls the converter directly. It does not
		-- replay a failed encode.
		expect(Validate.Default(wrapped, 4, "default")).toBeNil()
		expect(wrappedCalls).toBe(2)
	end)

	it("diagnostics and formatting never call value metamethods", function()
		local hits = 0
		local value = setmetatable({}, {
			__index = function()
				hits += 1
				return -1
			end,
			__iter = function()
				hits += 1
				return next, { bad = function() end }
			end,
			__len = function()
				hits += 1
				return 1
			end,
			__tostring = function()
				hits += 1
				return "side effect"
			end,
		})
		local codec = H.Codec({ n = t.U8 })
		local _, _, status = H.Encode(codec, value)
		expect(status).never.toBeNil()
		local encodedHits = hits
		expect(encodedHits).toBe(1)
		codec.Explain(value)
		codec.ExplainNoValue(value)
		H.Codec(t.Unknown(256)).Explain({ nested = value })
		H.Codec(t.Array(t.U8)).Explain(value)
		H.Codec(t.Map(t.String(16), t.U8)).Explain(value)
		Validate.FormatValue(value)
		H.Codec(t.U8).Explain(value)
		expect(hits).toBe(encodedHits)
	end)

	it("names a sim's player where a number, a Bool, a string, an enum or a struct belongs, unread", function()
		local hits = 0
		local function count()
			hits += 1
			return 1
		end
		local meta = { __index = count, __idiv = count, __eq = count, __tostring = count }
		local ann = setmetatable({ Name = "Ann" }, meta)
		local fakes = require(Signet.Codec.Refs).FakePlayers
		fakes[ann] = true
		local got = 'got Player "Ann"'
		expect(explain(t.U8, ann)).toBe(`data: expected integer 0..255 (t.U8), {got}`)
		expect(explain({ coins = t.U32 }, { coins = ann })).toBe(
			`data.coins: expected integer 0..4294967295 (t.U32), {got}`
		)
		expect(explain(t.Bool, ann)).toBe(`data: expected boolean (t.Bool), {got}`)
		expect(explain(t.String(8), ann)).toBe(`data: expected string (t.String), {got}`)
		expect(explain(t.Enum("a", "b"), ann)).toBe(`data: expected "a" | "b" (t.Enum), {got}`)
		expect(explain({ Name = t.String(8) }, ann)).toBe(`data: expected table (struct), {got}`)
		for _, number in { t.F32, t.Int(1, 9), t.Float(0, 1, 0.1), t.VarInt, t.Angle } do
			expect(explain(number, ann)).toContain(got)
		end
		-- Where the schema may accept a player, diagnostics must leave the player
		-- unread. Other objects with this metatable must stay unread everywhere.
		expect(explain(t.Array(t.U8, 4), ann)).toBeNil()
		expect(explain(t.Player, ann)).toBeNil()
		expect(explain(t.Map(t.String(8), t.U8), ann)).toBeNil()
		expect(explain(t.Vector3(), ann)).toBeNil()
		fakes[ann] = nil
		for _, schema in { t.U8, t.Bool, t.String(8), t.Enum("a", "b"), { Name = t.String(8) } } do
			expect(explain(schema, setmetatable({ Name = "Ann" }, meta))).toBeNil()
		end
		expect(hits).toBe(0)
		-- A real Instance can supply its class and name.
		local folder = explain(t.U8, Instance.new("Folder"))
		expect(folder).toBe('data: expected integer 0..255 (t.U8), got Folder "Folder"')
	end)

	it("diagnostics do not read a userdata impersonating a handle twice", function()
		local value = newproxy(true)
		local meta = getmetatable(value)
		local hits = 0
		meta.__metatable = "Signet.Handle"
		meta.__index = function()
			hits += 1
			return nil
		end
		local codec = H.Codec(t.Handle(t.Instance.BasePart))
		local _, _, status = H.Encode(codec, value)
		expect(status).never.toBeNil()
		expect(hits).toBe(1)
		codec.Explain(value)
		codec.ExplainNoValue(value)
		expect(hits).toBe(1)
	end)

	it("returns nil for valid values and explains every failing encode", function()
		local cases = {
			{ { a = t.U8, b = t.String(4) }, { a = 1, b = "ok" }, { a = 300, b = "ok" } },
			{ t.Array(t.Bool, 2), { true }, { true, false, true } },
			{ t.Variant({ A = t.U8 }), { Type = "A", Value = 1 }, { Type = "B", Value = 1 } },
			{ t.Result(t.U8, t.String(4)), { Ok = false, Error = "x" }, { Ok = false, Error = 5 } },
			{ t.Either(t.U8, t.String(4)), "abc", true },
			{ t.Instance.Part, nil, nil },
			{ t.CFrame({ Rotation = "Aligned" }), CFrame.new(), CFrame.Angles(0.1, 0, 0) },
			{ t.Color3, Color3.new(1, 1, 1), "red" },
			{ t.EnumItem.KeyCode, Enum.KeyCode.A, Enum.Material.Plastic },
			{ t.Unknown(8), "abc", string.rep("x", 20) },
		}
		for _, case in cases do
			local codec = H.Codec(case[1], "C2S")
			if case[2] ~= nil then
				expect(codec.Explain(case[2])).toBeNil()
				local _, _, st = H.Encode(codec, case[2])
				expect(st).toBeNil()
			end
			local _, _, st = H.Encode(codec, case[3])
			expect(st).never.toBeNil()
			expect(type(codec.Explain(case[3]))).toBe("string")
		end
	end)

	it("explains the C2S text policy only on client-reachable codecs", function()
		expect(explain(t.String(8), "a\0b", "C2S")).toBe(
			'data: expected valid UTF-8 without control characters (t.String), got "a\\000b"'
		)
		expect(explain(t.String(8), "a\0b", "S2C")).toBeNil()
		expect(explain(t.String(2), "abc")).toBe("data: expected string of at most 2 bytes (t.String), got 3 bytes")
	end)

	local function misnamed(schema, value)
		return Validate.Misnamed(Node.Normalize(schema, "X"), value, "data")
	end

	it("names a misspelled optional field, wherever the schema keeps it", function()
		local player = { Health = t.Optional(t.U8), Id = t.U8 }
		local said = " is not in the schema and would not be sent (did you mean 'Health'?)"
		expect(misnamed(player, { Id = 1, Helth = 5 })).toBe("data.Helth" .. said)
		expect(misnamed({ a = player }, { a = { Id = 1, Helth = 5 } })).toBe("data.a.Helth" .. said)
		expect(misnamed(t.Array(player), { { Id = 1 }, { Id = 2, Haelth = 5 } })).toBe("data[2].Haelth" .. said)
		expect(misnamed(t.Map(t.String(8), player), { Bob = { Id = 1, health = 5 } })).toBe(
			'data["Bob"].health' .. said
		)
		expect(misnamed(t.Optional(player), { Id = 1, Healthh = 5 })).toBe("data.Healthh" .. said)
		expect(misnamed(t.Variant({ Hit = player }), { Type = "Hit", Value = { Id = 1, Heolth = 5 } })).toBe(
			"data.Value.Heolth" .. said
		)
		expect(misnamed(t.Either(t.U8, player), { Id = 1, Healt = 5 })).toBe("data.Healt" .. said)
		expect(misnamed(t.Result(t.U8, player), { Ok = false, Error = { Id = 1, Helth = 5 } })).toBe(
			"data.Error.Helth" .. said
		)
		expect(misnamed({ Health = t.Unknown(64) }, { Helth = 5 })).toBe("data.Helth" .. said)
		local checked = t.Refine(t.Struct(player), function()
			return true
		end)
		expect(misnamed(checked, { Id = 1, Helth = 5 })).toBe("data.Helth" .. said)
	end)

	it("is found by the quick check that runs before every send, which agrees with the words", function()
		local player = { Health = t.Optional(t.U8), Id = t.U8 }
		local right, wrong, other = { Id = 1, Health = 5 }, { Id = 1, Helth = 5 }, { Id = 1, Armor = 5 }
		local checked = t.Refine(t.Struct(player), function()
			return true
		end)
		local function same(v)
			return v
		end
		for i, case in
			{
				{ player, same },
				{ checked, same },
				{ t.Optional(player), same },
				{ t.Either(t.U8, player), same },
				{ t.Either(player, t.U8), same },
				{
					{ a = player, n = t.U8 },
					function(v)
						return { a = v, n = 1 }
					end,
				},
				{
					{ a = t.Optional(player), n = t.Optional(t.U8) },
					function(v)
						return { a = v }
					end,
				},
				{
					t.Array(player),
					function(v)
						return { right, right, v }
					end,
				},
				{
					t.Map(t.String(8), t.Array(player)),
					function(v)
						return { Bob = { v } }
					end,
				},
				{
					t.Variant({ Hit = player, Miss = t.None }),
					function(v)
						return { Type = "Hit", Value = v }
					end,
				},
				{
					t.Result(player, t.U8),
					function(v)
						return { Ok = true, Value = v }
					end,
				},
				{
					t.Result(t.U8, player),
					function(v)
						return { Ok = false, Error = v }
					end,
				},
			} :: { any }
		do
			local node = Node.Normalize(case[1], `Agree{i}`)
			local quick = Validate.NameCheck(node) :: any
			-- Repeat the check because it remembers names it has seen.
			for _ = 1, 3 do
				for _, value in { right, wrong, other, setmetatable({ Id = 1, Helth = 5 }, {}), 5 } :: { any } do
					local whole = case[2](value)
					expect(quick(whole)).toBe(value == wrong)
					expect(Validate.Misnamed(node, whole, "data") ~= nil).toBe(value == wrong)
				end
			end
		end
		expect(Validate.NameCheck(Node.Normalize({ Id = t.U8, Tags = t.Array(t.U8) }, "Agree"))).toBe(false)
		expect((Validate.NameCheck(Node.Normalize({ Health = t.Unknown(64) }, "Agree")) :: any)({ Helth = 5 })).toBe(
			true
		)
	end)

	it("is found after many harmless names, and after the same slip beside the right name", function()
		local schema = { Health = t.Optional(t.U8), Mana = t.Optional(t.U8), Id = t.U8 }
		local quick = Validate.NameCheck(Node.Normalize(schema, "Many")) :: any
		-- No supplied name resembles the missing Mana field.
		expect(quick({ Id = 1, Health = 5, Helth = 5 })).toBe(false)
		for i = 1, 200 do
			expect(quick({ Id = 1, [`Extra{i}`] = i })).toBe(false)
			expect(quick({ Id = 1, [`Extra{i}`] = i, Helth = 5 })).toBe(true)
		end
	end)

	it("is looked for in the first 16 entries of a list or map", function()
		local quick = Validate.NameCheck(Node.Normalize(t.Array({ Health = t.Optional(t.U8) }, 64), "Long")) :: any
		local list = table.create(40, { Health = 1 }) :: { any }
		list[17] = { Helth = 1 }
		expect(quick(list)).toBe(false)
		list[16] = { Helth = 1 }
		expect(quick(list)).toBe(true)
	end)

	it("leaves every other extra field alone", function()
		local node = { Health = t.Optional(t.U8), Hp = t.Optional(t.U8), Slot1 = t.Optional(t.U8), Id = t.U8 }
		for _, extra in { "Armor", "Wealth", "Hq", "HP2", "Slot2", "Slot12", "Heal", "Healthier", "Hlath" } do
			expect(misnamed(node, { Id = 1, [extra] = 5 })).toBeNil()
		end
		expect(misnamed(node, { Id = 1, hp = 5 })).toBe(
			"data.hp is not in the schema and would not be sent (did you mean 'Hp'?)"
		)
		-- All required fields are present.
		expect(misnamed(node, { Id = 1, Health = 5, Helth = 5 })).toBeNil()
		-- A missing required field already fails during encoding.
		expect(misnamed({ Health = t.U8 }, { Helth = 5 })).toBeNil()
		expect(misnamed(node, setmetatable({ Id = 1, Helth = 5 }, {}))).toBeNil()
		expect(misnamed(node, 5)).toBeNil()
		expect(misnamed(node, nil)).toBeNil()
		expect(misnamed(node, { [1] = 5, [true] = 5 })).toBeNil()
	end)
end)

describe("define-time errors", function()
	local function compileError(schema, direction)
		local ok, err = pcall(H.Codec, schema, direction, "Combat.X")
		expect(ok).toBe(false)
		return err
	end

	it("rejects bad bounds with the schema path", function()
		expect(compileError({ charge = t.Float(0, 1, 1e-12) })).toBe(
			"Signet: Combat.X.charge: t.Float(0, 1, 1e-12) needs 2^40 steps (max 2^32 - 1)"
		)
		expect(compileError(t.Int(9, 1))).toMatch("bounds with min")
		expect(compileError(t.Int(0, 1.5))).toMatch("bounds with min")
		expect(compileError(t.Float(0, 1e39))).toMatch("needs finite bounds")
	end)

	it("rejects empty and degenerate containers", function()
		expect(compileError(t.Array(t.None))).toBe(
			"Signet: Combat.X: t.Array(t.None) has no wire size; use a count (t.U16) instead."
		)
		expect(compileError(t.Enum())).toBe("Signet: Combat.X: t.Enum() needs at least one member")
		expect(compileError(t.Enum("a", nil, "b"))).toBe("Signet: Combat.X: t.Enum() member 2 is nil")
		expect(compileError(t.Enum("a", "a"))).toMatch("twice")
		expect(compileError(t.Variant({}))).toMatch("at least one case")
		expect(compileError({})).toMatch("at least one field")
		expect(compileError(t.Optional(t.None))).toMatch("redundant")
		expect(compileError(t.Map(t.Optional(t.U8), t.U8))).toMatch("keys cannot be")
	end)

	it("rejects overlapping t.Either members", function()
		expect(compileError(t.Either(t.U8, t.F32))).toBe(
			"Signet: Combat.X: t.Either(t.U8, t.F32) members are both numbers; use t.Variant"
		)
		expect(compileError(t.Either(t.String(), t.Enum("a")))).toMatch("both strings")
	end)

	it("rejects more than 52 header bits in one struct", function()
		local fields = {}
		for i = 1, 53 do
			fields["b" .. i] = t.Bool
		end
		expect(compileError(fields)).toMatch("53 header bits")
	end)

	it("checks that a type fits one datagram", function()
		local m = member("ToClient", t.Array({ a = t.U32, b = t.U32, c = t.U32, d = t.U32, e = t.F32 }, 64), {
			Delivery = "Latest",
			Hot = true,
			RateLimit = nil,
		}, { "S2C" })
		local ok, err = check(m)
		expect(ok).toBe(false)
		expect(err).toBe(
			'Signet: Combat.X can encode to 1,281 B; a latest event must fit one datagram (945 B for this record on the broadcast lane). Lower t.Array(..., 64) to <= 47, or use Delivery = "Reliable".'
		)
		local chunked = member(
			"ToClient",
			t.Array({ a = t.U32 }, 1000),
			{ Delivery = "Unreliable", Chunk = true },
			{ "S2C" }
		)
		expect((check(chunked))).toBe(true)
	end)

	it("sizes a datagram record with a 2-byte id, Hot or not (a Hot member can get a cold id)", function()
		-- A t.String(947) takes up to 949 bytes. A 1-byte id fills the 950-byte unicast
		-- limit exactly. With TagBytes set to 8, a cold id would cause every
		-- maximum-size send to be shed.
		local ok, err = check(member("ToServer", t.String(947), { Delivery = "Unreliable", Hot = true }))
		expect(ok).toBe(false)
		expect(err).toMatch("948 B for this record on the unicast lane")
		expect((check(member("ToServer", t.String(946), { Delivery = "Unreliable", Hot = true })))).toBe(true)
	end)

	it("caps client->server sizes, retention and refs", function()
		local ok, err = check(member("ToServer", t.Buffer(70000)))
		expect(ok).toBe(false)
		expect(err).toBe("Signet: Combat.X can encode to 70,003 B; client->server events are capped at 65,536 B.")
		ok, err = check(member("ToServer", t.Buffer(20000)))
		expect(ok).toBe(false)
		expect(err).toMatch("Upload")
		expect((check(member("ToServer", t.Buffer(20000), { RateLimit = { PerSecond = 1, Burst = 4 } })))).toBe(true)
		ok, err = check(member("ToServer", t.Array(t.Bool, 100000)))
		expect(ok).toBe(false)
		expect(err).toBe(
			"Signet: Combat.X: t.Array(t.Bool, 100000) can retain 1.6 MB from 12.5 KB on the wire; lower the max or send a buffer."
		)
		ok, err = check(member("ToServer", t.Array(t.Instance.Model, 200)))
		expect(ok).toBe(false)
		expect(err).toBe(
			"Signet: Combat.X: t.Array(t.Instance.Model, 200) can carry 200 refs; client->server frames carry at most 64. Lower the max or use t.Handle."
		)
	end)

	it("requires opt-ins for generic codecs on client->server events", function()
		local ok, err = check(member("ToServer", { meta = t.Unknown() }))
		expect(ok).toBe(false)
		expect(err).toBe(
			"Signet: Combat.X.meta: t.Unknown is not allowed on client->server events (set AllowUnknown = true)"
		)
		expect((check(member("ToServer", { meta = t.Unknown() }, { AllowUnknown = true })))).toBe(true)
		expect((check(member("ToClient", { meta = t.Unknown() }, nil, { "S2C" })))).toBe(true)
	end)

	it("issues the Studio advisories", function()
		local warnings = {}
		expect((check(member("ToServer", { text = t.String() }), true, warnings))).toBe(true)
		expect(warnings[1][1]).toBe("DEFINE_DEFAULT_MAX")
		expect(warnings[1][2]).toMatch("Combat.X.text")
		warnings = {}
		expect((check(member("ToClient", { pos = t.Float(0, 10, 0.5) }, nil, { "S2C" }), true, warnings))).toBe(true)
		expect(warnings[1][1]).toBe("DEFINE_ADVISORY")
		warnings = {}
		expect((check(member("ToServer", { text = t.String() }), false, warnings))).toBe(true)
		expect(#warnings).toBe(0)
	end)

	it("finds a field with an advisory in every kind of container, and names its place", function()
		local text = t.String()
		local cases: { { any } } = {
			{ ".list[]", { list = t.Array(text, 4) } },
			{ ".map[key]", { map = t.Map(text, t.U8, 4) } },
			{ ".map[value]", { map = t.Map(t.U8, text, 4) } },
			{ ".set[key]", { set = t.Set(text, 4) } },
			{ ".maybe", { maybe = t.Optional(text) } },
			{ ".wrap", { wrap = t.Wrap(text, tostring, tostring) } },
			{ ".either.A", { either = t.Either(text, t.U8) } },
			{ ".either.B", { either = t.Either(t.U8, text) } },
			{ ".result.Value", { result = t.Result(text, t.U8) } },
			{ ".result.Error", { result = t.Result(t.U8, text) } },
			{ ".variant.B", { variant = t.Variant({ A = t.U8, B = text }) } },
			{ ".variant.C.deep", { variant = t.Variant({ A = t.U8, C = { deep = text } }) } },
		}
		for _, case in cases do
			local warnings = {}
			expect((check(member("ToServer", case[2]), true, warnings))).toBe(true)
			expect(warnings).toEqual({ { "DEFINE_DEFAULT_MAX", expect.any("string") } })
			expect(warnings[1][2]).toContain(`Signet: Combat.X{case[1]}: `)
		end
		local coarse = t.Float(0, 10, 0.5)
		for _, field in { t.Vector3(coarse), t.CFrame({ Rotation = "Quat", Position = coarse }) } do
			local warnings = {}
			expect((check(member("ToClient", { at = field }, nil, { "S2C" }), true, warnings))).toBe(true)
			expect(warnings).toEqual({ { "DEFINE_ADVISORY", expect.any("string") } })
			expect(warnings[1][2]).toContain("Signet: Combat.X.at: ")
		end
	end)

	it("refuses refs beside more bytes than one frame holds, and too many header bits in a tuple", function()
		local ok, err = check(member("ToClient", { who = t.Player, note = t.Buffer(16384) }, nil, { "S2C" }))
		expect(ok).toBe(false)
		expect(err).toContain("a record with refs is never fragmented and must fit one reliable frame")
		expect((check(member("ToClient", { who = t.Player, note = t.Buffer(16000) }, nil, { "S2C" })))).toBe(true)
		local tooMany, why = pcall(H.Args, table.create(H.Const.Wire.MaxArgs + 1, t.U8), "S2C")
		expect(tooMany).toBe(false)
		expect(why).toContain(`a tuple takes at most {H.Const.Wire.MaxArgs} arguments, got {H.Const.Wire.MaxArgs + 1}`)
	end)

	it("advises on heap amplification only for values that can retain more than AmpWarnRetained", function()
		-- These small optional tables retain 186 bytes per wire byte,
		-- up to 37.5 KB per value.
		local warnings = {}
		local spread = t.Array(t.Optional({ x = t.U8, y = t.U8, z = t.U8 }), 200)
		expect((check(member("ToServer", spread), true, warnings))).toBe(true)
		expect(#warnings).toBe(1)
		expect(warnings[1][1]).toBe("DEFINE_ADVISORY")
		expect(warnings[1][2]).toBe(
			"Signet: Combat.X: decoding can retain up to 186 bytes per wire byte (above 64); consider a buffer or smaller containers."
		)
		-- The tables alone retain 112 bytes per wire byte, but the whole value costs
		-- only 336 bytes. That should give no advisory.
		warnings = {}
		local small = { a = t.Optional({ x = t.U8, y = t.U8 }), b = t.Optional({ x = t.U8, y = t.U8 }) }
		expect((check(member("ToServer", small), true, warnings))).toBe(true)
		expect(#warnings).toBe(0)
	end)

	it("checks LatestKey", function()
		local ok = check(
			member("ToClient", { id = t.U8, pos = t.Vector3() }, { Delivery = "Latest", LatestKey = "id" }, { "S2C" })
		)
		expect(ok).toBe(true)
		local bad, err =
			check(member("ToClient", { id = t.U8 }, { Delivery = "Latest", LatestKey = "nope" }, { "S2C" }))
		expect(bad).toBe(false)
		expect(err).toMatch("LatestKey 'nope'")
	end)

	it("computes datagram costs per lane", function()
		local codec = H.Codec(t.Array(t.U8, 100), "S2C")
		expect(Compile.DatagramCost(codec, 1, "U")).toBe(1 + 101)
		expect(Compile.DatagramCost(codec, 1, "V")).toBe(1 + 101 + 2)
	end)
end)

describe("schema normalisation and constructors", function()
	it("turns plain tables into structs and { codec } into arrays", function()
		local node = Node.Normalize({ b = t.U8, a = { t.U16 } }, "X")
		expect(node.Kind).toBe("Struct")
		expect(node.FieldOrder[1]).toBe("a")
		expect(node.Fields.a.Kind).toBe("Array")
		expect(node.Fields.a.MaxLength).toBe(256)
		expect(node.Fields.a.LengthDefaulted).toBe(true)
		expect(Node.Normalize(t.U8, "X")).toBe(t.U8)
		local input = { x = t.U8 }
		expect(Node.Normalize(input, "X")).toBe(Node.Normalize(input, "Y"))
	end)

	it("names an uncalled constructor", function()
		local ok, err = pcall(Node.Normalize, { name = t.String }, "Chat.Send")
		expect(ok).toBe(false)
		expect(err).toBe(
			"Signet: Chat.Send.name: expected a codec (t.*) or a table of codecs, got function: did you mean t.String()?"
		)
		ok, err = pcall(Node.Normalize, { n = 5 }, "Chat.Send")
		expect(err).toBe("Signet: Chat.Send.n: expected a codec (t.*) or a table of codecs, got number 5")
		ok, err = pcall(Node.Normalize, { t.U8, t.U16 }, "X")
		expect(err).toMatch("exactly")
	end)

	it("checks constructor argument types at the call site", function()
		local ok, err = pcall(t.Int, "1", 2)
		expect(ok).toBe(false)
		expect(err).toMatch("t.Int expects a number")
		expect((pcall(t.Array, 5))).toBe(false)
		expect((pcall(t.Ref, t.U8))).toBe(false)
		expect((pcall(t.Enum, "a", 5))).toBe(false)
		expect((pcall(t.Custom, { Id = "x" }))).toBe(false)
	end)

	it("builds the lazy Roblox class and enum namespaces", function()
		local part = t.Instance.Part
		expect(part.Kind).toBe("Instance")
		expect(part.ClassName).toBe("Part")
		expect(t.Instance.Part).toBe(part)
		expect((pcall(function()
			return t.Instance.NotAClass
		end))).toBe(false)
		local material = t.EnumItem.Material
		expect(material.EnumName).toBe("Material")
		expect((pcall(function()
			return t.EnumItem.Nope
		end))).toBe(false)
		local Classes = require(Signet.Schema.Classes)
		local Enums = require(Signet.Schema.Enums)
		expect(#Classes.Names()).toBe(899)
		expect(#Enums.Names()).toBe(635)
		local tab = Enums.Table("KeyCode")
		expect(tab.ByValue[Enum.KeyCode.A.Value]).toBe(Enum.KeyCode.A)
		-- Engine enum values must fit a 2-byte varint except for the listed Wide enums,
		-- which take 3 bytes.
		for _, name in Enums.Names() do
			local ok, enum = pcall(function()
				return (Enum :: any)[name]
			end)
			if ok and enum then
				local max = 0
				for _, item in enum:GetEnumItems() do
					max = math.max(max, item.Value)
				end
				expect(max < 128 ^ Enums.Groups(name)).toBe(true)
				if Enums.Wide[name] then
					expect(max >= 16384).toBe(true)
				end
			end
		end
	end)

	itLune("loads the class and the enum list with the first codec that names one", function()
		local fresh, loaded = TestHost.Raw.NewRequireScope()
		local Net = fresh(Signet)
		local schema = Signet.Schema
		Net.Define("NoNames", { Hit = Net.ToServer({ Id = Net.T.U16, Part = Net.T.AnyInstance }) })
		expect(loaded(schema.Classes)).toBe(false)
		expect(loaded(schema.Enums)).toBe(false)
		local part = Net.T.Instance.BasePart
		expect(Net.T.Instance.BasePart).toBe(part)
		expect(loaded(schema.Classes)).toBe(true)
		expect(loaded(schema.Enums)).toBe(false)
		Net.Define("EnumNames", { Key = Net.ToServer(Net.T.EnumItem.KeyCode) })
		expect(loaded(schema.Enums)).toBe(true)
		for _, name in { "Instance", "EnumItem" } do
			local _, problem = pcall(function()
				Net.T[name].Part = 1
			end)
			expect(problem).toContain(`Signet: t.{name} is read-only`)
		end
	end)

	it("describes nodes", function()
		expect(Node.Describe(t.Float(0, 1, 1 / 255))).toBe("t.Float(0, 1, 1/255)")
		expect(Node.Describe(t.Vector3(t.F16))).toBe("t.Vector3(t.F16)")
		expect(Node.Describe(t.Instance.BasePart)).toBe("t.Instance.BasePart")
		expect(Node.Describe(Node.Normalize({ a = t.U8 }, "X"))).toBe("struct")
		expect(Node.Describe(t.Array(t.U8, 40))).toBe("t.Array(t.U8, 40)")
	end)

	it("walks every node depth first", function()
		local seen = {}
		Node.Walk(Node.Normalize({ a = t.Optional({ t.U8 }), b = t.Map(t.String(4), t.Bool) }, "X"), function(n, path)
			table.insert(seen, path .. ":" .. n.Kind)
		end)
		expect(table.concat(seen, " ")).toBe(":Struct a:Optional a:Array a[]:U8 b:Map b[key]:String b[value]:Bool")
	end)
end)

describe("zero values", function()
	it("gives every schema its zero value", function()
		local function zero(schema)
			local ok, value = Zero.Of(Node.Normalize(schema, "X"))
			expect(ok).toBe(true)
			return value
		end
		expect(H.DeepEqual(zero({ phase = t.Enum("lobby", "play"), endsAt = t.F64 }), { phase = "lobby", endsAt = 0 })).toBe(
			true
		)
		expect(zero(t.Int(3, 9))).toBe(3)
		expect(zero(t.Int(-3, 9))).toBe(0)
		expect(zero(t.String())).toBe("")
		expect(zero(t.Optional(t.U8))).toBeNil()
		expect(H.DeepEqual(zero(t.Result(t.U8, t.String())), { Ok = true, Value = 0 })).toBe(true)
		expect(H.DeepEqual(zero(t.Variant({ B = t.U8, A = t.Bool })), { Type = "A", Value = false })).toBe(true)
		expect(zero(t.CFrame())).toBe(CFrame.identity)
		expect(zero(t.Vector3())).toBe(vector.create(0, 0, 0))
		expect(#zero({ t.U8 })).toBe(0)
		local ok = Zero.Of(t.Instance.Model)
		expect(ok).toBe(false)
		expect(Zero.Missing(Node.Normalize({ arena = t.Instance.Model }, "X"))).toBe(t.Instance.Model)
	end)

	it("zero values encode under their own schema", function()
		for _, schema in { { a = t.Int(3, 9), b = t.Float(-5, -1, 0.5), c = t.Enum("x", "y") }, t.CFrame(), t.Color3 } do
			local node = Node.Normalize(schema, "X")
			local _, value = Zero.Of(node)
			expect(Validate.Default(node, value, "default")).toBeNil()
		end
	end)
end)
