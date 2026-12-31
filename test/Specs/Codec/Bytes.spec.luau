--!nonstrict
-- Decode rejects buffers written for a different format or schema.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Layout = require(Signet.Schema.Layout)
local Bytes = require(Signet.Schema.Bytes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local function hex(b: buffer): string
	return (string.gsub(buffer.tostring(b), ".", function(ch)
		return string.format("%02x", string.byte(ch))
	end))
end

local function fromHex(text: string): buffer
	return buffer.fromstring((string.gsub(text, "%x%x", function(pair)
		return string.char(tonumber(pair, 16) :: number)
	end)))
end

-- A valid schema header lets the decoder reach the body supplied in hex.
local function framed(schema, body: string): buffer
	local d0 = Layout.Digest(schema)
	local head = buffer.create(5)
	buffer.writeu8(head, 0, Bytes.Format)
	buffer.writeu32(head, 1, d0)
	return fromHex(hex(head) .. body)
end

local function raised(fn, ...): string
	local ok, err = pcall(fn, ...)
	expect(ok).toBe(false)
	return (string.gsub(tostring(err), "^.-:%d+: ", ""))
end

local Golden = t.Struct({
	id = t.U32,
	small = t.I8,
	var = t.VarInt,
	user = t.UserId,
	ratio = t.F32,
	exact = t.F64,
	half = t.F16,
	level = t.Int(0, 1000),
	speed = t.Float(0, 100, 0.5),
	alive = t.Bool,
	name = t.String(16),
	blob = t.Buffer(8),
	tag = t.Optional(t.Enum("red", "blue")),
	at = t.Vector3(),
	pose = t.CFrame(),
	tint = t.Color3,
	list = t.Array(t.U8, 8),
	flags = t.Array(t.Bool, 16),
	scores = t.Map(t.String(8), t.U16, 8),
	seen = t.Set(t.U8, 8),
	shape = t.Variant({ Circle = t.F32, Square = t.U8 }),
	when = t.DateTime,
	material = t.EnumItem.Material,
	extra = t.Unknown(64),
	range = t.NumberRange,
	size = t.UDim2,
	either = t.Either(t.U8, t.String(4)),
	result = t.Result(t.U8, t.Enum("nope")),
	literal = t.Literal("x"),
})

local function goldenValue()
	return {
		id = 123456,
		small = -5,
		var = -300,
		user = 9876543210,
		ratio = 0.25,
		exact = 1 / 3,
		half = 1.5,
		level = 777,
		speed = 42.5,
		alive = true,
		name = "signet",
		blob = buffer.fromstring("\1\2\3"),
		tag = "blue",
		at = Vector3.new(1, 2, 3),
		pose = CFrame.new(4, 5, 6),
		tint = Color3.new(1, 0.5, 0),
		list = { 1, 2, 3 },
		flags = { true, false, true, true },
		scores = { ada = 10 },
		seen = { [4] = true },
		shape = { Type = "Square", Value = 9 },
		when = DateTime.fromUnixTimestampMillis(1798000000123),
		material = Enum.Material.Plastic,
		extra = { 1, "two", false },
		range = NumberRange.new(1, 2),
		size = UDim2.new(0.5, 10, 1, -4),
		either = "ab",
		result = Net.Ok(7),
		literal = "x",
	}
end

local GOLDEN = "011953ab9d3f0000803f000000400000404003010203026162555555555555d53f0a030301070374776f0100040d003e40e2"
	.. "01000903030102038002067369676e657400000080400000a0400000c0400000803f000000400000803e0701036164610a00"
	.. "0104090000003f0a0000000000803ffcfffffffb55ff8000d4db80cb49d7047bbc26a1a201"

describe("Net.Encode and Net.Decode", function()
	it("writes a header (format, schema digest) before the value's wire bytes, and reads them back", function()
		local Save = t.Struct({ coins = t.U32, items = t.Map(t.U16, t.U8, 512) })
		local bytes = Net.Encode(Save, { coins = 40, items = { [7] = 2 } })
		expect(hex(bytes)).toBe(string.sub(hex(framed(Save, "")), 1, 10) .. "28000000" .. "01" .. "0700" .. "02")
		expect(Net.Decode(Save, bytes)).toEqual({ Ok = true, Value = { coins = 40, items = { [7] = 2 } } })
		-- A table of codecs stands for the same struct, so
		-- the digest and bytes must match.
		local literal = Net.Encode(
			{ coins = t.U32, items = t.Map(t.U16, t.U8, 512) },
			{ coins = 40, items = { [7] = 2 } }
		)
		expect(hex(literal)).toBe(hex(bytes))
		-- A freshly built schema can read the bytes because the digest depends on the
		-- schema's contents.
		local again = t.Struct({ items = t.Map(t.U16, t.U8, 512), coins = t.U32 })
		expect(Net.Decode(again, bytes).Ok).toBe(true)
		expect(Net.Decode(t.None, Net.Encode(t.None, nil))).toEqual({ Ok = true })
	end)

	it("pins the format 1 single-case tag and the short final step", function()
		local shape = t.Struct({ a = t.Variant({ Add = t.U8 }), b = t.String(8) })
		local value = { a = { Type = "Add", Value = 2 }, b = "A" }
		local bytes = Net.Encode(shape, value)
		expect(buffer.readu8(bytes, 0)).toBe(1)
		expect(hex(bytes)).toBe(hex(framed(shape, "020141")))
		expect(Net.Decode(shape, bytes).Value).toEqual(value)
		local amount = t.Float(0, 5, 2)
		expect(hex(Net.Encode(amount, 4.75))).toBe(hex(framed(amount, "03")))
		expect(Net.Decode(amount, framed(amount, "03")).Value).toBe(5)
	end)

	it("round-trips every value kind it can hold, and its golden bytes stay format 1", function()
		local value = goldenValue()
		local bytes = Net.Encode(Golden, value)
		local result = Net.Decode(Golden, bytes)
		expect(result.Ok).toBe(true)
		local got = result.Value
		for _, key in { "id", "small", "var", "user", "ratio", "exact", "half", "level", "speed", "alive", "name" } do
			expect(got[key]).toBe(value[key])
		end
		expect(buffer.tostring(got.blob)).toBe("\1\2\3")
		expect({ got.tag, got.at, got.pose, got.list, got.flags, got.scores, got.seen, got.shape }).toEqual({
			"blue",
			Vector3.new(1, 2, 3),
			CFrame.new(4, 5, 6),
			{ 1, 2, 3 },
			{ true, false, true, true },
			{ ada = 10 },
			{ [4] = true },
			{ Type = "Square", Value = 9 },
		})
		expect(got.when.UnixTimestampMillis).toBe(1798000000123)
		expect({ got.material, got.extra, got.range, got.size, got.either, got.result, got.literal }).toEqual({
			Enum.Material.Plastic,
			{ 1, "two", false },
			NumberRange.new(1, 2),
			UDim2.new(0.5, 10, 1, -4),
			"ab",
			{ Ok = true, Value = 7 },
			"x",
		})
		expect(hex(bytes)).toBe(GOLDEN)
	end)

	it("raises on a value the schema refuses, and on a schema with no bytes outside a remote call", function()
		local Save = t.Struct({ coins = t.U32 })
		expect(raised(Net.Encode, Save, { coins = -1 })).toBe(
			"Signet: Net.Encode: data.coins: expected integer 0..4294967295 (t.U32), got -1"
		)
		expect(raised(Net.Encode, t.String(4), "too long")).toBe(
			"Signet: Net.Encode: data: expected string of at most 4 bytes (t.String), got 8 bytes"
		)
		expect(raised(Net.Encode, 5, 1)).toBe(
			"Signet: Net.Encode: expected a codec (t.*) or a table of codecs, got number 5"
		)
		expect(raised(Net.Encode, { owner = t.Instance.Part }, {})).toBe(
			"Signet: Net.Encode: data.owner is a t.Instance: bytes cannot hold an Instance (only a remote call carries one)"
		)
		expect(raised(Net.Decode, t.Array(t.Player, 4), buffer.create(5))).toBe(
			"Signet: Net.Decode: data[] is a t.Player: bytes cannot hold an Instance (only a remote call carries one)"
		)
		expect(raised(Net.Encode, { at = t.Timestamp }, { at = 0 })).toBe(
			"Signet: Net.Encode: data.at is a t.Timestamp: it is relative to when a packet arrives (store a t.F64 or a t.DateTime)"
		)
		expect(raised(Net.Encode, t.Map(t.U8, t.Ticket("Bytes.Spec"), 2), {})).toBe(
			"Signet: Net.Encode: data[value] is a t.Ticket: a ticket holds for one send on the server that issued it"
		)
		expect(raised(Net.Encode, t.Unknown(64), { game:GetService("ReplicatedStorage") })).toBe(
			"Signet: Net.Encode: data: expected nil, a boolean, a finite number, a string, a buffer, a Vector3 or a table of "
				.. "them, at most 16 levels deep and 64 bytes (t.Unknown), got a table with 1 entry"
		)
		expect(raised(Net.Decode, t.U8, "01")).toBe("Signet: Net.Decode: expected a buffer, got string")
	end)

	it("refuses bytes of another schema or format, damaged or cut short, with a reason", function()
		local Save = t.Struct({ coins = t.U32 })
		local bytes = Net.Encode(Save, { coins = 40 })
		local function why(schema, b): string
			local result = Net.Decode(schema, b)
			expect(result.Ok).toBe(false)
			expect(result.Value).toBeNil()
			return result.Error
		end
		expect(why(Save, buffer.create(4))).toBe("4 bytes are too few: Signet's bytes start with a 5-byte header")
		local other = buffer.create(buffer.len(bytes))
		buffer.copy(other, 0, bytes)
		buffer.writeu8(other, 0, 2)
		expect(why(Save, other)).toBe("the bytes are format 2; this Signet reads format 1")
		local wider = t.Struct({ coins = t.U32, gems = t.U16 })
		local d0 = Layout.Digest(Save)
		local d1 = Layout.Digest(wider)
		expect(why(wider, bytes)).toBe(
			`another schema wrote the bytes (digest {string.format("%08x", d0)}; this schema's is {string.format(
				"%08x",
				d1
			)})`
		)
		expect(why(Save, framed(Save, "2800"))).toBe("the bytes do not decode as this schema (Truncated)")
		expect(why(Save, framed(Save, "28000000ff"))).toBe("1 bytes are left after the value")
		local Name = t.String(8, { Min = 2 })
		expect(why(Name, framed(Name, "0161"))).toBe(
			"the bytes do not decode as this schema (Range at t.String(8, { Min = 2 }))"
		)
		expect(why(t.Array(t.U8, 4), framed(t.Array(t.U8, 4), "0501020304050607"))).toBe(
			"the bytes do not decode as this schema (CountOverMax)"
		)
	end)

	it("never raises on bytes, whatever follows a valid header", function()
		local rng = Random.new(166)
		local schemas = { Golden, t.Array(t.Struct({ a = t.U8, b = t.Optional(t.String(8)) }), 16), t.Unknown(256) }
		for _, schema in schemas do
			for _ = 1, 300 do
				local n = rng:NextInteger(0, 48)
				local body = buffer.create(n)
				for i = 0, n - 1 do
					buffer.writeu8(body, i, rng:NextInteger(0, 255))
				end
				local ok, result = pcall(Net.Decode, schema, framed(schema, hex(body)))
				expect(ok).toBe(true)
				expect(type(result.Ok)).toBe("boolean")
			end
		end
	end)
end)
