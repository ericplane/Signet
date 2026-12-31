--!nonstrict
-- Malformed bodies must fail within the decode budget and leave the reader usable.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local S = H.Status
local Const = H.Const

local function decodeHex(schema, hex, options)
	local codec = H.Codec(schema, (options and options.Codec) or "C2S")
	local bytes = H.Bytes(hex)
	return H.Decode(codec, bytes, options and options.Refs, options)
end

local function class(status)
	return Const.StatusClass(status)
end

describe("count bombs and lengths before allocation", function()
	it("refuses a count above the declared max", function()
		local st, _, out, r = decodeHex(t.Array(t.U8, 4), "05 01 02 03 04 05")
		expect(st).toBe(S.CountOverMax)
		expect(out[1]).toBeNil()
		expect(r.HeapUsed).toBe(0)
	end)

	it("refuses a count the remaining bytes cannot hold (the 1 GB bomb)", function()
		-- The 5-byte frame claims 2^27 elements.
		local st, _, _, r = decodeHex(t.Array(t.U8, 268435455), "80 80 80 40 00")
		expect(st).toBe(S.CountOverRemaining)
		expect(r.HeapUsed).toBe(0)
		st = decodeHex(t.Array(t.Bool, 100000), "e8 07 ff")
		expect(st).toBe(S.CountOverRemaining)
		st = decodeHex(t.Map(t.U8, t.U8, 1000), "64 01 02")
		expect(st).toBe(S.CountOverRemaining)
		st = decodeHex(t.Array({ a = t.U32, b = t.U32 }, 1000), "10 00 00 00 00 00 00 00 00")
		expect(st).toBe(S.CountOverRemaining)
	end)

	it("bounds containers of zero-byte ref elements by the frame's refs, not its bytes", function()
		-- An Instance takes no body bytes from server to client. The first count of
		-- 2^27 exceeds the declared maximum. The next count fits that maximum but the
		-- frame has no references.
		local st, _, _, r = decodeHex(t.Array(t.Instance.Part, 255), "80 80 80 40", { Codec = "S2C" })
		expect(st).toBe(S.CountOverMax)
		st, _, _, r = decodeHex(t.Array(t.Instance.Part, 255), "c8 01", { Codec = "S2C", Refs = {} })
		expect(st).toBe(S.CountOverRemaining)
		expect(r.HeapUsed).toBe(0)
		st = decodeHex(t.Set(t.Instance.Part, 64), "03", { Codec = "S2C", Refs = {} })
		expect(st).toBe(S.CountOverRemaining)
		-- Client references also take zero bytes when binding is off.
		st = decodeHex(t.Array(t.Ref(t.Instance.Part, { Bind = false }), 64), "10")
		expect(st).toBe(S.CountOverRemaining)
		expect(function()
			H.Codec(t.Array(t.None), "S2C")
		end).toThrow("has no wire size")
	end)

	it("refuses over-long and non-minimal varints", function()
		expect((decodeHex(t.Array(t.U8, 268435455), "ff ff ff ff 01"))).toBe(S.VarIntTooLong)
		expect((decodeHex(t.Array(t.U8, 8), "80 00"))).toBe(S.VarIntTooLong)
		expect((decodeHex(t.VarUInt, "ff ff ff ff ff ff ff ff 01"))).toBe(S.VarIntTooLong)
		expect((decodeHex(t.String(8), "81 00"))).toBe(S.VarIntTooLong)
	end)

	it("refuses strings longer than their max or than the frame", function()
		expect((decodeHex(t.String(4), "05 61 62 63 64 65"))).toBe(S.CountOverMax)
		expect((decodeHex(t.String(64), "0a 61 62 63"))).toBe(S.Truncated)
		expect((decodeHex(t.Buffer(64), "0a 61"))).toBe(S.Truncated)
	end)

	it("refuses truncated fixed blocks", function()
		expect((decodeHex(t.U32, "01 02"))).toBe(S.Truncated)
		expect((decodeHex({ a = t.U16, b = t.F64 }, "01 02 03"))).toBe(S.Truncated)
		expect((decodeHex({ a = t.String(8), b = t.U32 }, "01 61 00"))).toBe(S.Truncated)
		expect((decodeHex(t.CFrame(), "00 00 00"))).toBe(S.Truncated)
		expect((decodeHex(t.Bool, ""))).toBe(S.Truncated)
	end)
end)

describe("structural tags", function()
	it("refuses a variant tag outside the cases", function()
		expect((decodeHex(t.Variant({ A = t.U8, B = t.U8, C = t.U8 }), "03 00"))).toBe(S.BadTag)
	end)

	it("refuses CFrame tags >= 28 and rotation tags on an aligned CFrame", function()
		local pos = string.rep(" 00", 12)
		expect((decodeHex(t.CFrame(), "1c" .. pos))).toBe(S.BadTag)
		expect((decodeHex(t.CFrame({ Rotation = "Aligned" }), "18" .. pos))).toBe(S.BadTag)
	end)

	it("refuses an Instance field with no ref left", function()
		expect((decodeHex(t.Instance.Part, "00 00"))).toBe(S.RefsShort)
	end)

	it("refuses t.Unknown deeper than 16 levels, unknown tags, and budget breaches", function()
		local deep = string.rep("0a 01 ", 17) .. "00" .. string.rep(" 00", 17)
		local st = decodeHex(t.Unknown(), deep, { Codec = "S2C" })
		expect(st).toBe(S.Malformed)
		expect((decodeHex(t.Unknown(), "63", { Codec = "S2C" }))).toBe(S.BadTag)
		-- Even 100 empty strings in a table exceed the 1 KB generic budget.
		local wide = "0a 64" .. string.rep(" 07 00", 100) .. " 00"
		local st2, _, _, r = decodeHex(t.Unknown(), wide, { Codec = "S2C", GenericLeft = 1024 })
		expect(st2).toBe(S.DecodeBudget)
		expect(r.HeapUsed).toBe(0)
	end)
end)

describe("value errors drop the event but keep the frame parseable", function()
	local function valueCase(schema, hex, expected, options)
		local st, c, out = decodeHex(schema, hex, options)
		expect(st).toBe(expected)
		expect(c).toBe(buffer.len(H.Bytes(hex)))
		expect(out[1]).toBeNil()
		expect(class(st) == "Value" or class(st) == "Race" or class(st) == "Policy").toBe(true)
	end

	it("non-finite floats", function()
		valueCase({ x = t.F32, y = t.U8 }, "00 00 c0 7f 05", S.NonFinite)
		valueCase(t.F64, "00 00 00 00 00 00 f0 7f", S.NonFinite)
		valueCase(t.F16, "00 7c", S.NonFinite)
		valueCase(t.F24, "00 00 7e", S.NonFinite)
		valueCase(t.Vector3(), "00 00 00 00 00 00 80 7f 00 00 00 00", S.NonFinite)
		valueCase(t.Array({ p = t.Vector3(), id = t.U8 }, 4), "01 07 00 00 c0 7f 00 00 00 00 00 00 00 00", S.NonFinite)
	end)

	it("out-of-range quantized and ranged values", function()
		valueCase(t.Int(1, 9), "09", S.Range)
		valueCase(t.Float(0, 1, 1 / 255 * 2), "ff", S.Range)
		valueCase(t.Float(0, 1), "00 00 00 40", S.Range)
		valueCase(t.VarUInt, "ff ff ff ff ff ff ff 7f", S.Range)
	end)

	it("invalid UTF-8, control characters and bidi overrides from a client", function()
		valueCase(t.String(8), "02 c3 28", S.String)
		valueCase(t.String(8), "02 c0 80", S.String)
		valueCase(t.String(8), "03 ed a0 80", S.String)
		valueCase(t.String(8), "01 07", S.String) -- BEL
		valueCase(t.String(8), "03 e2 80 ae", S.String) -- U+202E
		valueCase(t.String(8), "02 c2 85", S.String) -- C1 NEL
	end)

	it("non-zero padding bits", function()
		valueCase({ a = t.Bool }, "02", S.Padding)
		valueCase(t.Array(t.Bool, 8), "03 f8", S.Padding)
		valueCase(t.Array(t.Optional(t.U8), 8), "02 04", S.Padding)
		valueCase(t.Array({ a = t.Bool, b = t.U8 }, 4), "01 02 00", S.Padding)
		-- Bit 0 is clear, so t.Either selects A. The enum bits for B must be clear too.
		valueCase({ e = t.Either(t.Bool, t.Enum("a", "b", "c")) }, "04", S.Padding)
		-- An absent Optional must leave its inner Bool bit clear.
		valueCase({ o = t.Optional(t.Bool) }, "02", S.Padding)
	end)

	it("enum indices past the member list", function()
		valueCase({ e = t.Enum("a", "b", "c") }, "03", S.BadEnum)
		valueCase(
			t.Enum(table.unpack((function()
				local m = {}
				for i = 1, 20 do
					m[i] = "m" .. i
				end
				return m
			end)())),
			"14",
			S.BadEnum
		)
	end)

	it("duplicate map keys", function()
		valueCase(t.Map(t.U8, t.U8, 4), "02 01 05 01 06", S.DuplicateKey)
		valueCase(t.Set(t.U8, 4), "02 01 01", S.DuplicateKey)
	end)

	it("map keys that cannot index a table (NaN raw floats, a nil t.Unknown)", function()
		valueCase(t.Map(t.Raw.F32, t.U8, 4), "01 00 00 c0 7f 05", S.Range)
		valueCase(t.Set(t.Raw.F64, 4), "01 00 00 00 00 00 00 f8 7f", S.Range)
		valueCase(t.Map(t.Unknown(8), t.U8, 3), "01 00 05", S.Range)
		valueCase(t.Map(t.Unknown(8), t.U8, 3), "01 00 05", S.Range, { Codec = "S2C" })
		valueCase(t.Set(t.Vector3(t.Raw.F32), 3), "01 00 00 80 3f 00 00 c0 7f 00 00 00 00", S.Range)
	end)

	it("a t.DateTime the host cannot construct", function()
		if pcall(DateTime.fromUnixTimestampMillis, 2 ^ 48 - 1) then
			-- This engine accepts every u48 millisecond count.
			return
		end
		valueCase(t.DateTime, "ff ff ff ff ff ff", S.Range)
	end)

	it("impossible quaternions", function()
		-- Three components of +1/sqrt(2) give a squared length of 1.5.
		valueCase(t.CFrame(), "18 ff ff ff ff ff ff" .. string.rep(" 00", 12), S.Range)
	end)

	it("t.Custom validation failures, and t.Wrap converters that raise", function()
		local custom = t.Custom({
			Id = "even",
			MinSize = 1,
			MaxSize = 1,
			Write = function(b, o, v)
				buffer.writeu8(b, o, v)
				return 1
			end,
			Read = function(b, o)
				return buffer.readu8(b, o), 1
			end,
			Validate = function(v)
				return v % 2 == 0
			end,
		})
		valueCase(custom, "03", S.CustomInvalid, { Codec = "S2C" })
		local wrap = t.Wrap(t.U8, function(v)
			return v
		end, function(v)
			if v > 10 then
				error("too big")
			end
			return v
		end)
		valueCase(wrap, "0b", S.WrapRaised)
	end)
end)

describe("Instance refs", function()
	local Workspace = game:GetService("Workspace")

	local function part(name, parent)
		local p = Instance.new("Part")
		p.Name = name
		p.Parent = parent
		return p
	end

	it("checks class, service, binding tag and presence", function()
		local folder = Instance.new("Folder")
		folder.Name = "Arena"
		folder.Parent = Workspace
		local target = part("Target", folder)
		local codec = H.Codec(t.Instance.BasePart, "C2S")
		local bytes, refs = H.Encode(codec, target)
		local st, _, out = H.Decode(codec, bytes, refs)
		expect(st).toBe(0)
		expect(out[1]).toBe(target)
		-- A different part in the same argument slot can mean a race. A tag mismatch
		-- must carry no strike.
		local other = part("Other", folder)
		st = H.Decode(codec, bytes, { other })
		expect(st).toBe(S.RefMismatch)
		expect(class(st)).toBe("Race")
		st = H.Decode(codec, bytes, {}, { RefCount = 1 })
		expect(st).toBe(S.InstanceMissing)
		st = H.Decode(codec, bytes, { folder })
		expect(st).toBe(S.InstanceType)
		-- Even t.AnyInstance must refuse a service.
		local anyCodec = H.Codec(t.Ref(t.AnyInstance, { Bind = false }), "C2S")
		st = H.Decode(anyCodec, H.Bytes(""), { Workspace })
		expect(st).toBe(S.InstanceType)
		-- The server can remove an ancestor during the round trip, so a missing part
		-- can be a race.
		local gone = part("Gone", folder)
		local gbytes, grefs = H.Encode(codec, gone)
		folder.Parent = nil
		st = H.Decode(codec, gbytes, grefs)
		expect(st).toBe(S.InstanceGone)
		expect(class(st)).toBe("Race")
		folder:Destroy()
	end)

	it("applies t.Ref policies as low-severity policy failures", function()
		local zone = Instance.new("Folder")
		zone.Name = "Zone"
		zone.Parent = Workspace
		local inside = part("In", zone)
		local outside = part("Out", Workspace)
		local codec = H.Codec(t.Ref(t.Instance.BasePart, { Within = zone, Bind = false }), "C2S")
		expect((H.Decode(codec, H.Bytes(""), { inside }))).toBe(0)
		local st = H.Decode(codec, H.Bytes(""), { outside })
		expect(st).toBe(S.InstancePolicy)
		expect(class(st)).toBe("Policy")
		local owned = H.Codec(t.Ref(t.Instance.BasePart, { Owner = "Self", Bind = false }), "C2S")
		local host = {
			OwnsInstance = function(player, instance)
				return player == "me" and instance == inside
			end,
		}
		expect((H.Decode(owned, H.Bytes(""), { inside }, { Host = host, Sender = "me" }))).toBe(0)
		expect((H.Decode(owned, H.Bytes(""), { inside }, { Host = host, Sender = "you" }))).toBe(S.InstancePolicy)
		zone:Destroy()
		outside:Destroy()
	end)

	it("delivers nil for a present optional whose ref did not arrive", function()
		local codec = H.Codec({ maybe = t.Optional(t.Instance.Part), n = t.U8 }, "S2C")
		local st, _, out = H.Decode(codec, H.Bytes("01 07"), {}, { RefCount = 1 })
		expect(st).toBe(0)
		expect(out[1].maybe).toBeNil()
		expect(out[1].n).toBe(7)
	end)

	it("treats registered fake players as Players", function()
		local Refs = require(H.Signet.Codec.Refs)
		local fake = { ClassName = "Player", Name = "Fake1", UserId = 1, Parent = { Name = "Players" } }
		Refs.FakePlayers[fake] = true
		local codec = H.Codec(t.Player, "C2S")
		local bytes, refs = H.Encode(codec, fake)
		expect(buffer.readu16(bytes, 0)).toBe(Refs.TagOf("Player", "Fake1", "Players"))
		local st, _, out = H.Decode(codec, bytes, refs)
		expect(st).toBe(0)
		expect(out[1]).toBe(fake)
		expect((H.Decode(H.Codec(t.Instance.BasePart, "C2S"), bytes, refs))).toBe(S.InstanceType)
		local within = H.Codec(t.Ref(t.Player, { Within = Workspace, Bind = false }), "C2S")
		expect((H.Decode(within, H.Bytes(""), { fake }))).toBe(S.InstancePolicy)
		fake.Parent = nil
		expect((H.Decode(codec, bytes, refs))).toBe(S.InstanceGone)
		expect(Refs.CheckClass(fake, "Instance")).toBe(true)
		expect(Refs.CheckClass(fake, "Part")).toBe(false)
		Refs.FakePlayers[fake] = nil
		expect(Refs.CheckClass(fake, "Player")).toBe(false)
	end)
end)

describe("enum items", function()
	it("decodes through the dense table; unknown values are race class (EnumSkew)", function()
		local codec = H.Codec(t.EnumItem.KeyCode, "C2S")
		expect((H.RoundTrip(codec, Enum.KeyCode.Space))).toBe(Enum.KeyCode.Space)
		local st = H.Decode(codec, H.Bytes("ff 7f"))
		expect(st).toBe(S.EnumSkew)
		expect(class(st)).toBe("Race")
		local _, _, est = H.Encode(codec, Enum.Material.Plastic)
		expect(est).toBe(S.EncodeFail)
	end)
end)

describe("skip mode", function()
	it("walks and validates without allocating or touching the output", function()
		local schema =
			{ name = t.String(16), list = t.Array({ a = t.U8, b = t.Bool }, 8), tags = t.Map(t.U8, t.String(4), 4) }
		local codec = H.Codec(schema, "C2S")
		local value = { name = "abc", list = { { a = 1, b = true }, { a = 2, b = false } }, tags = { [1] = "x" } }
		local bytes = H.Encode(codec, value)
		local st, c, out, r = H.Decode(codec, bytes, {}, { Skip = true })
		expect(st).toBe(0)
		expect(c).toBe(buffer.len(bytes))
		expect(out[1]).toBeNil()
		expect(r.HeapUsed).toBe(0)
		local bad = H.Bytes(H.Hex(bytes):gsub("61 62 63", "61 07 63"))
		local st2 = H.Decode(codec, bad, {}, { Skip = true })
		expect(st2).toBe(S.String)
	end)
end)

describe("heap model", function()
	it("the decoder debits exactly what the encoder charged", function()
		local cases = {
			{ { a = t.U8, b = t.String(8), c = { t.U16 } }, { a = 1, b = "hi", c = { 1, 2, 3 } } },
			{ t.Array({ id = t.U16, alive = t.Bool }, 8), { { id = 1, alive = true }, { id = 2, alive = false } } },
			{ t.Map(t.String(8), t.Vector2(), 8), { a = Vector2.new(1, 2), b = Vector2.new(3, 4) } },
			{ t.Variant({ A = { x = t.U8 }, B = t.Buffer(4) }), { Type = "B", Value = buffer.create(3) } },
			{ t.Result(t.CFrame(), t.U8), { Ok = true, Value = CFrame.new(1, 2, 3) } },
			{ t.Array(t.Bool, 100), table.create(100, true) },
		}
		for _, case in cases do
			local codec = H.Codec(case[1], "C2S")
			local bytes, refs, st, s = H.Encode(codec, case[2])
			expect(st).toBeNil()
			local status, _, _, r = H.Decode(codec, bytes, refs)
			expect(status).toBe(0)
			expect(r.HeapUsed).toBe(s.Heap)
			expect(r.HeapUsed <= codec.HeapCharge).toBe(true)
		end
	end)

	it("a failed encode leaves no heap or generic charge behind", function()
		local codec = H.Codec({ a = t.String(8), b = t.U8 }, "C2S")
		local _, _, st, s = H.Encode(codec, { a = "ok", b = 300 })
		expect(st).toBe(S.EncodeFail)
		expect(s.Heap).toBe(0)
	end)
end)

describe("no false positives", function()
	it("maximum valid values of every codec decode with 0 strikes", function()
		local maxString = string.rep("\u{10FFFF}", 64) -- 256 bytes of 4-byte code points
		local bools = table.create(256, true)
		local bigArray = table.create(256, 255)
		local map = {}
		for i = 1, 64 do
			map[i] = 65535
		end
		local cases = {
			{ t.U32, 4294967295 },
			{ t.I32, -2147483648 },
			{ t.VarUInt, 2 ^ 53 },
			{ t.VarInt, -(2 ^ 53) },
			{ t.F16, -65504 },
			{ t.F24, 4294950912 },
			{ t.Int(-(2 ^ 53), 0), -(2 ^ 53) },
			{ t.Float(-2040, 2040, 1 / 16), 2040 },
			{ t.Float(0, 0.1), 0.1 },
			{ t.String(), maxString },
			{ t.Array(t.Bool), bools },
			{ t.Array(t.U8), bigArray },
			{ t.Map(t.U8, t.U16), map },
			{ t.Enum("a", "b", "c"), "c" },
			{ t.CFrame(), CFrame.new(2040, -2040, 1e30) * CFrame.Angles(3, -3, 1.5) },
			{
				t.CFrame({ Rotation = "Quat", Bits = 10, Position = t.F16 }),
				CFrame.new(1, 2, 3) * CFrame.Angles(0.5, 2, -1),
			},
		}
		for _, case in cases do
			local codec = H.Codec(case[1], "C2S")
			local bytes, refs, st = H.Encode(codec, case[2])
			expect(st).toBeNil()
			local status, c = H.Decode(codec, bytes, refs)
			expect(status).toBe(0)
			expect(c).toBe(buffer.len(bytes))
		end
	end)

	it("honest arrays of 1..256 two-field structs decode cleanly", function()
		local codec = H.Codec(t.Array({ id = t.U8, v = t.U16 }, 256), "C2S")
		for n = 1, 256, 17 do
			local list = table.create(n)
			for i = 1, n do
				list[i] = { id = i % 256, v = i * 3 }
			end
			local bytes = H.Encode(codec, list)
			expect((H.Decode(codec, bytes))).toBe(0)
		end
	end)
end)

describe("fuzz", function()
	it("random mutations never throw and never read past the frame (2,000 cases)", function()
		local schema = {
			id = t.U16,
			name = t.String(32),
			tags = t.Array(t.Enum("a", "b", "c", "d", "e"), 16),
			pos = t.Vector3(t.F16),
			flags = t.Array(t.Bool, 40),
			extra = t.Optional({ hp = t.Int(0, 100), cf = t.CFrame(), when = t.Timestamp }),
			kind = t.Variant({ A = t.U8, B = { x = t.F32 }, C = t.None }),
			bag = t.Map(t.String(8), t.Either(t.U8, t.String(4)), 8),
			any = t.Optional(t.VarInt),
			list = t.Array({ a = t.U8, b = t.F32, c = t.Bool }, 16),
		}
		local codec = H.Codec(schema, "C2S")
		local value = {
			id = 7,
			name = "player",
			tags = { "a", "e", "c" },
			pos = vector.create(1, 2, 3),
			flags = table.create(37, true),
			extra = { hp = 50, cf = CFrame.new(1, 2, 3), when = 100 },
			kind = { Type = "B", Value = { x = 1.5 } },
			bag = { k = 4, s = "str" },
			any = -12345,
			list = { { a = 1, b = 2, c = true }, { a = 3, b = 4, c = false } },
		}
		local good = H.Encode(codec, value)
		local n = buffer.len(good)
		local rng = Random.new(20817)
		for _ = 1, 2000 do
			local len = n
			local mode = rng:NextInteger(1, 4)
			if mode == 1 then
				len = rng:NextInteger(0, n)
			elseif mode == 2 then
				len = n + rng:NextInteger(1, 8)
			end
			local b = buffer.create(len)
			buffer.copy(b, 0, good, 0, math.min(n, len))
			for i = n, len - 1 do
				buffer.writeu8(b, i, rng:NextInteger(0, 255))
			end
			for _ = 1, rng:NextInteger(0, 4) do
				if len > 0 then
					buffer.writeu8(b, rng:NextInteger(0, len - 1), rng:NextInteger(0, 255))
				end
			end
			local ok, st, c = pcall(H.Decode, codec, b, {}, { ServerTime = 100 })
			expect(ok).toBe(true)
			expect(type(st)).toBe("number")
			if class(st) ~= "Structural" and class(st) ~= "Budget" then
				expect(c <= len).toBe(true)
			end
		end
	end)
end)
