--!nonstrict
-- Every t.* codec must round-trip its edge values in both directions.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T

local function rt(schema, value, direction)
	return (H.RoundTrip(H.Codec(schema, direction), value))
end

describe("integers", function()
	local cases = {
		{ t.U8, { 0, 1, 127, 128, 255 } },
		{ t.U16, { 0, 255, 256, 65535 } },
		{ t.U24, { 0, 65536, 16777215 } },
		{ t.U32, { 0, 16777216, 4294967295 } },
		{ t.I8, { -128, -1, 0, 127 } },
		{ t.I16, { -32768, -1, 0, 32767 } },
		{ t.I24, { -8388608, -1, 0, 1, 8388607 } },
		{ t.I32, { -2147483648, -1, 0, 2147483647 } },
		{ t.VarUInt, { 0, 1, 127, 128, 16383, 16384, 2 ^ 32, 2 ^ 53 - 1, 2 ^ 53 } },
		{
			t.VarInt,
			{ 0, -1, 1, -64, 63, 64, -65, 2 ^ 31, -(2 ^ 31), 2 ^ 53, -(2 ^ 53), 8064514062811136, -8064514062811136 },
		},
	}
	for _, case in cases do
		it(`round-trips {H.Node.Describe(case[1])} edges`, function()
			for _, v in case[2] do
				expect(rt(case[1], v)).toBe(v)
			end
		end)
	end

	it("t.Int sends v - min in the width of the range", function()
		local codec = H.Codec(t.Int(1, 9))
		local bytes = H.Encode(codec, 9)
		expect(buffer.len(bytes)).toBe(1)
		expect(buffer.readu8(bytes, 0)).toBe(8)
		expect(rt(t.Int(-5, 5), -5)).toBe(-5)
		expect(rt(t.Int(0, 2 ^ 40), 2 ^ 40)).toBe(2 ^ 40)
		expect(buffer.len((H.Encode(H.Codec(t.Int(0, 2 ^ 40)), 1)))).toBe(7)
		expect(buffer.len((H.Encode(H.Codec(t.Int(0, 2 ^ 24 - 1)), 1)))).toBe(3)
	end)

	it("refuses non-integers and out-of-width values", function()
		for _, v in { 256, -1, 1.5, 0 / 0, math.huge } do
			local _, _, st = H.Encode(H.Codec(t.U8), v)
			expect(st).never.toBeNil()
		end
		local _, _, st = H.Encode(H.Codec(t.Int(1, 9)), 10)
		expect(st).toBe(H.Status.EncodeFail)
	end)
end)

describe("floats", function()
	it("round-trips f32 / f64 exactly", function()
		expect(rt(t.F32, H.F32(3.25))).toBe(3.25)
		expect(rt(t.F64, math.pi)).toBe(math.pi)
		expect(rt(t.Raw.F64, math.huge)).toBe(math.huge)
		local nan = rt(t.Raw.F32, 0 / 0)
		expect(nan ~= nan).toBe(true)
	end)

	it("refuses NaN and infinities on checked floats", function()
		for _, schema in { t.F32, t.F64, t.F16, t.F24, t.Angle, t.Float(0, 1) } do
			for _, v in { 0 / 0, math.huge, -math.huge } do
				local _, _, st = H.Encode(H.Codec(schema), v)
				expect(st).never.toBeNil()
			end
		end
	end)

	it("f16 has real subnormals and the IEEE patterns", function()
		local codec = H.Codec(t.F16)
		local function bits(v)
			return buffer.readu16((H.Encode(codec, v)), 0)
		end
		expect(bits(1)).toBe(0x3C00)
		expect(bits(-2)).toBe(0xC000)
		expect(bits(0.5)).toBe(0x3800)
		expect(bits(-0)).toBe(0x8000)
		expect(bits(6.103515625e-05)).toBe(0x0400)
		expect(bits(5.9604644775390625e-08)).toBe(0x0001)
		expect(bits(65504)).toBe(0x7BFF)
		expect(math.abs(rt(t.F16, 3e-5) - 2.998e-5) < 1e-8).toBe(true)
		expect(math.abs(rt(t.F16, 1e-6) - 1.013e-6) < 1e-8).toBe(true)
		local _, _, st = H.Encode(codec, 65505)
		expect(st).toBe(H.Status.EncodeFail)
		expect(rt(t.Clamp(t.F16), 1e9)).toBe(65504)
		expect(rt(t.Clamp(t.F16), -1e9)).toBe(-65504)
	end)

	it("every finite half round-trips bit for bit", function()
		local Quant = require(H.Signet.Codec.Quant)
		for h = 0, 65535 do
			local v = Quant.F16Value(h)
			if v ~= nil then
				expect(Quant.F16Bits(v)).toBe(h)
			end
		end
	end)

	it("every f24 exponent and the mantissa edges round-trip", function()
		local Quant = require(H.Signet.Codec.Quant)
		for e = 0, 62 do
			for _, m in { 0, 1, 65536, 131071 } do
				for _, sign in { 0, 0x800000 } do
					local h = sign + e * 131072 + m
					local v = Quant.F24Value(h)
					expect(Quant.F24Bits(v :: number)).toBe(h)
				end
			end
		end
		expect(Quant.F24Value(63 * 131072)).toBeNil()
		expect(rt(t.F24, 1)).toBe(1)
		expect(rt(t.Clamp(t.F24), 1e12)).toBe(4294950912)
	end)

	it("quantized t.Float picks the smallest width and decodes to min + q * step", function()
		local codec = H.Codec(t.Float(0, 1, 1 / 255))
		local bytes = H.Encode(codec, 1)
		expect(buffer.len(bytes)).toBe(1)
		expect(buffer.readu8(bytes, 0)).toBe(255)
		expect(math.abs(rt(t.Float(0, 1, 1 / 255), 0.5) - 128 / 255) < 1e-12).toBe(true)
		expect(buffer.len((H.Encode(H.Codec(t.Float(-2040, 2040, 1 / 16)), 0)))).toBe(2)
		expect(buffer.len((H.Encode(H.Codec(t.Float(0, 1, 1 / 65536)), 0)))).toBe(3)
		local _, _, st = H.Encode(codec, 1.5)
		expect(st).toBe(H.Status.EncodeFail)
		expect(rt(t.Float(0, 1, 1 / 255, { Clamp = true }), 7)).toBe(1)
	end)

	it("ranged f32 stays inside its range: a bound that f32 rounds outward decodes to the bound", function()
		expect(rt(t.Float(0, 0.1), 0.1)).toBe(0.1)
		expect(rt(t.Float(-0.1, 0), -0.1)).toBe(-0.1)
		expect(rt(t.Float(0.1, 0.3), 0.2)).toBe(H.F32(0.2))
		local both = t.Struct({ a = t.Float(0.1, 0.3), b = t.Vector3(t.Float(-0.3, 0.3)) })
		local back = rt(both, { a = 0.3, b = Vector3.new(0.3, -0.3, 0) })
		expect(back.a).toBe(0.3)
		expect((rt(both, back))).toEqual(back)
	end)

	it("a vector at its own bound can be sent, with and without a step", function()
		for _, float in { t.Float(-0.3, 0.3), t.Float(-0.3, 0.3, 0.1) } do
			local at = Vector3.new(0.3, -0.3, 0.3)
			expect((rt(t.Vector3(float), at))).toEqual(at)
			expect(rt(float, H.F32(0.3))).toBe(0.3)
			local stream = H.Writer.NewStream()
			local _, _, status = H.Codec(float, "S2C").Encode(stream, stream.Buf, 0, 0.3001)
			expect(status).toBe(H.Const.Status.EncodeFail)
		end
	end)

	it("t.Angle wraps mod 2pi", function()
		local v = rt(t.Angle, -math.pi / 2)
		expect(math.abs(v - 3 * math.pi / 2) < 1e-4).toBe(true)
		expect(rt(t.Angle, 0)).toBe(0)
		expect(math.abs(rt(t.Angle, 2 * math.pi) - 0) < 1e-9).toBe(true)
	end)

	it("t.Timestamp reconstructs near the arrival time and clamps client stamps", function()
		local codec = H.Codec(t.Timestamp, "S2C")
		local bytes = H.Encode(codec, 1000.25)
		local st, _, out = H.Decode(codec, bytes, nil, { ServerTime = 1000.3 })
		expect(st).toBe(0)
		expect(math.abs(out[1] - 1000.25) < 1e-9).toBe(true)
		local c2s = H.Codec(t.Timestamp, "C2S")
		local old = H.Encode(c2s, 990)
		local _, _, clamped = H.Decode(c2s, old, nil, { ServerTime = 1000, MaxRewind = 1 })
		expect(clamped[1]).toBe(999)
		local future = H.Encode(c2s, 1005)
		local _, _, fclamped = H.Decode(c2s, future, nil, { ServerTime = 1000, MaxRewind = 1 })
		expect(math.abs(fclamped[1] - 1000.05) < 1e-9).toBe(true)
	end)
end)

describe("strings, buffers and enums", function()
	it("round-trips strings and buffers up to their max", function()
		expect(rt(t.String(5), "hello")).toBe("hello")
		expect(rt(t.String(), "")).toBe("")
		local big = string.rep("x", 300)
		expect(rt(t.String(300), big)).toBe(big)
		local b = buffer.fromstring("\0\1\2\255")
		expect(buffer.tostring(rt(t.Buffer(4), b))).toBe("\0\1\2\255")
		local _, _, st = H.Encode(H.Codec(t.String(4)), "hello")
		expect(st).toBe(H.Status.EncodeFail)
	end)

	it("applies the C2S text policy in both directions", function()
		local c2s = H.Codec(t.String(32), "C2S")
		local _, _, st = H.Encode(c2s, "bad\0byte")
		expect(st).toBe(H.Status.EncodeFail)
		_, _, st = H.Encode(c2s, "rtl\u{202E}override")
		expect(st).toBe(H.Status.EncodeFail)
		expect(rt(t.String(32), "tab\tnew\nline", "C2S")).toBe("tab\tnew\nline")
		expect(rt(t.String(32), "héllo ✓ 🎮", "C2S")).toBe("héllo ✓ 🎮")
		expect(rt(t.String(32, { AllowControl = true }), "a\0b", "C2S")).toBe("a\0b")
		_, _, st = H.Encode(H.Codec(t.String(32, { NoRichText = true }), "C2S"), "<b>")
		expect(st).toBe(H.Status.EncodeFail)
		expect(rt(t.String(32), "a\0b", "S2C")).toBe("a\0b")
	end)

	it("round-trips string enums of every width", function()
		expect(rt(t.Enum("a"), "a")).toBe("a")
		expect(rt(t.Enum("a", "b", "c"), "c")).toBe("c")
		local many = {}
		for i = 1, 300 do
			many[i] = "m" .. i
		end
		local codec = H.Codec(t.Enum(table.unpack(many)))
		local bytes = H.Encode(codec, "m300")
		expect(buffer.len(bytes)).toBe(2)
		expect((H.RoundTrip(codec, "m300"))).toBe("m300")
		local _, _, st = H.Encode(H.Codec(t.Enum("a", "b")), "z")
		expect(st).toBe(H.Status.EncodeFail)
	end)

	it("round-trips literals of mixed types", function()
		expect(rt(t.Literal(1, "two", true), true)).toBe(true)
		expect(rt(t.Literal(1, "two", true), 1)).toBe(1)
		expect(buffer.len((H.Encode(H.Codec(t.Literal("only")), "only")))).toBe(0)
	end)
end)

describe("containers", function()
	it("round-trips structs with sorted keys", function()
		local v = rt({ b = t.U8, a = t.String(8), c = t.Bool }, { a = "x", b = 7, c = true })
		expect(H.DeepEqual(v, { a = "x", b = 7, c = true })).toBe(true)
	end)

	it("round-trips optionals present and absent", function()
		local schema = { a = t.Optional(t.U8), b = t.Optional(t.String(4)), c = t.Optional(t.Bool) }
		expect(H.DeepEqual(rt(schema, { a = 1, c = false }), { a = 1, c = false })).toBe(true)
		expect(H.DeepEqual(rt(schema, {}), {})).toBe(true)
		expect(rt(t.Optional(t.U8), nil)).toBeNil()
		expect(rt(t.Optional(t.U8), 9)).toBe(9)
	end)

	it("round-trips arrays of bools, optionals, scalars and structs", function()
		local bools = { true, false, true, true, false, false, true, false, true }
		expect(H.DeepEqual(rt(t.Array(t.Bool, 16), bools), bools)).toBe(true)
		local opts = rt(t.Array(t.Optional(t.U8), 8), { 1, nil, 3 })
		expect(opts[1]).toBe(1)
		expect(opts[2]).toBeNil()
		expect(opts[3]).toBe(3)
		expect(H.DeepEqual(rt({ t.U16 }, { 1, 2, 65535 }), { 1, 2, 65535 })).toBe(true)
		expect(H.DeepEqual(rt(t.Array({ a = t.U8, b = t.Bool }, 4), { { a = 1, b = true } }), { { a = 1, b = true } })).toBe(
			true
		)
		expect(H.DeepEqual(rt(t.Array(t.Enum("x", "y", "z"), 4), { "z", "x" }), { "z", "x" })).toBe(true)
		local _, _, st = H.Encode(H.Codec(t.Array(t.U8, 2)), { 1, 2, 3 })
		expect(st).toBe(H.Status.EncodeFail)
	end)

	it("round-trips maps and sets", function()
		local m = rt(t.Map(t.String(8), t.U32, 8), { a = 1, b = 2 })
		expect(H.DeepEqual(m, { a = 1, b = 2 })).toBe(true)
		local s = rt(t.Set(t.U8, 8), { [3] = true, [9] = true })
		expect(H.DeepEqual(s, { [3] = true, [9] = true })).toBe(true)
		local mb = rt(t.Map(t.U8, t.Bool, 4), { [1] = true, [2] = false })
		expect(H.DeepEqual(mb, { [1] = true, [2] = false })).toBe(true)
	end)

	it("round-trips variants, eithers and results", function()
		local variant = t.Variant({ Hit = { damage = t.U16 }, Miss = t.None, Heal = t.U8 })
		expect(
			H.DeepEqual(rt(variant, { Type = "Hit", Value = { damage = 9 } }), { Type = "Hit", Value = { damage = 9 } })
		).toBe(true)
		expect(H.DeepEqual(rt(variant, { Type = "Miss" }), { Type = "Miss" })).toBe(true)
		local either = t.Either(t.U8, t.String(8))
		expect(rt(either, 5)).toBe(5)
		expect(rt(either, "five")).toBe("five")
		local result = t.Result({ coins = t.U32 }, t.Enum("not-enough-coins", "sold-out"))
		expect(H.DeepEqual(rt(result, { Ok = true, Value = { coins = 5 } }), { Ok = true, Value = { coins = 5 } })).toBe(
			true
		)
		expect(H.DeepEqual(rt(result, { Ok = false, Error = "sold-out" }), { Ok = false, Error = "sold-out" })).toBe(
			true
		)
		local nested = { e = t.Either(t.Bool, t.Enum("a", "b", "c")), o = t.Optional(t.Optional(t.U8) :: any) }
		expect(function()
			H.Codec(nested)
		end).toThrow("redundant")
		local inline = { e = t.Either(t.Bool, t.Enum("a", "b", "c")), r = t.Result(t.Bool, t.U8) }
		expect(
			H.DeepEqual(
				rt(inline, { e = "c", r = { Ok = true, Value = false } }),
				{ e = "c", r = { Ok = true, Value = false } }
			)
		).toBe(true)
		expect(
			H.DeepEqual(
				rt(inline, { e = true, r = { Ok = false, Error = 3 } }),
				{ e = true, r = { Ok = false, Error = 3 } }
			)
		).toBe(true)
	end)

	it("round-trips t.Unknown values", function()
		local v = { 1, 2.5, "x", true, { nested = { -300, 70000 } }, vector.create(1, 2, 3), buffer.fromstring("ab") }
		local out = rt(t.Unknown(), v)
		expect(out[1]).toBe(1)
		expect(out[2]).toBe(2.5)
		expect(out[3]).toBe("x")
		expect(out[4]).toBe(true)
		expect(out[5].nested[2]).toBe(70000)
		expect(out[6].X).toBe(2 - 1)
		expect(buffer.tostring(out[7])).toBe("ab")
		expect(rt(t.Unknown(), nil)).toBeNil()
	end)

	it("round-trips t.Wrap and t.Custom", function()
		local wrapped = t.Wrap(t.U16, function(v)
			return v.id
		end, function(id)
			return { id = id }
		end)
		expect(rt(wrapped, { id = 42 }).id).toBe(42)
		local custom = t.Custom({
			Id = "pair",
			MinSize = 2,
			MaxSize = 2,
			Write = function(b, offset, v)
				buffer.writeu8(b, offset, v[1])
				buffer.writeu8(b, offset + 1, v[2])
				return 2
			end,
			Read = function(b, offset)
				return { buffer.readu8(b, offset), buffer.readu8(b, offset + 1) }, 2
			end,
		})
		expect(H.DeepEqual(rt(custom, { 4, 5 }), { 4, 5 })).toBe(true)
	end)
end)

describe("nested shapes", function()
	it("round-trips a variant with more than 16 cases (u8 tag in the body)", function()
		local cases = {}
		for i = 1, 20 do
			cases["C" .. string.format("%02d", i)] = if i % 2 == 0 then t.U8 else { x = t.Bool }
		end
		local codec = H.Codec(t.Variant(cases))
		expect(H.DeepEqual(H.RoundTrip(codec, { Type = "C20", Value = 9 }), { Type = "C20", Value = 9 })).toBe(true)
		expect(
			H.DeepEqual(
				H.RoundTrip(codec, { Type = "C01", Value = { x = true } }),
				{ Type = "C01", Value = { x = true } }
			)
		).toBe(true)
	end)

	it("round-trips containers of containers", function()
		local schema = {
			grid = t.Array(t.Array(t.U8, 4), 4),
			byName = t.Map(t.String(8), { hp = t.U8, tags = t.Set(t.String(4), 4) }, 4),
			events = t.Array(t.Variant({ Move = t.Vector3(), Stop = t.None }), 4),
			maybe = t.Array(t.Optional(t.Enum("a", "b", "c")), 6),
			deep = t.Optional({ inner = t.Optional({ v = t.Either(t.U8, { s = t.String(4) }) }) }),
		}
		local value = {
			grid = { { 1, 2 }, {}, { 3 } },
			byName = { bob = { hp = 5, tags = { x = true } }, ann = { hp = 9, tags = {} } },
			events = { { Type = "Move", Value = vector.create(1, 2, 3) }, { Type = "Stop" } },
			maybe = { "a", nil, "c" },
			deep = { inner = { v = { s = "hey" } } },
		}
		local out = rt(schema, value)
		expect(H.DeepEqual(out.grid, value.grid)).toBe(true)
		expect(H.DeepEqual(out.byName, value.byName)).toBe(true)
		expect(H.DeepEqual(out.events, value.events)).toBe(true)
		expect(out.maybe[1]).toBe("a")
		expect(out.maybe[2]).toBeNil()
		expect(out.maybe[3]).toBe("c")
		expect(out.deep.inner.v.s).toBe("hey")
	end)

	it("round-trips arrays, sets and maps of Instances (one ref per element, no body bytes on S2C)", function()
		local parts = {}
		for i = 1, 4 do
			local p = Instance.new("Part")
			p.Name = "RoundTripRef" .. i
			p.Parent = workspace
			parts[i] = p
		end
		local list = rt(t.Array(t.Instance.BasePart, 8), parts)
		expect(list).toEqual(parts)
		local set = rt(t.Set(t.Instance.BasePart, 8), { [parts[1]] = true, [parts[3]] = true })
		expect(set).toEqual({ [parts[1]] = true, [parts[3]] = true })
		local map = rt(t.Map(t.Instance.BasePart, t.Instance.BasePart, 8), { [parts[2]] = parts[4] })
		expect(map).toEqual({ [parts[2]] = parts[4] })
		local pairsOf = rt(t.Array({ from = t.Instance.BasePart, to = t.Instance.BasePart }, 4), {
			{ from = parts[1], to = parts[2] },
			{ from = parts[3], to = parts[4] },
		})
		expect(pairsOf[2].to).toBe(parts[4])
		-- Each client reference adds a 2-byte binding tag.
		expect(rt(t.Array(t.Instance.BasePart, 8), parts, "C2S")).toEqual(parts)
		for _, p in parts do
			p:Destroy()
		end
	end)

	it("wraps InstanceHandles for receivers (IsA-checked Get and Wait)", function()
		local Refs = require(H.Signet.Codec.Refs)
		local part = Instance.new("Part")
		local fakeHandle = {
			Get = function()
				return part
			end,
			Wait = function(_, _timeout)
				return part
			end,
		}
		local wrapper = Refs.NewHandle(fakeHandle, "BasePart")
		expect(wrapper:Get()).toBe(part)
		expect(wrapper:Wait(1)).toBe(part)
		local wrong = Refs.NewHandle(fakeHandle, "Model")
		expect(wrong:Get()).toBeNil()
		-- A received wrapper can be forwarded because the sender unwraps it.
		expect(Refs.ToHandle(wrapper, "BasePart")).toBe(fakeHandle)
		expect(Refs.ToHandle(5, "BasePart")).toBeNil()
	end)
end)

describe("tuples", function()
	it("round-trips arities 0..8", function()
		for n = 1, 8 do
			local schemas, values = {}, {}
			for i = 1, n do
				schemas[i] = if i % 2 == 0 then t.Bool else t.U8
				values[i] = if i % 2 == 0 then (i % 4 == 0) else i
			end
			local codec = H.Args(schemas)
			local bytes, refs, st = H.Encode(codec, table.unpack(values, 1, n))
			expect(st).toBeNil()
			local status, _, out = H.Decode(codec, bytes, refs)
			expect(status).toBe(0)
			for i = 1, n do
				expect(out[i]).toBe(values[i])
			end
		end
		local none = H.Codec(t.None)
		expect(none.Arity).toBe(0)
		local bytes = H.Encode(none)
		expect(buffer.len(bytes)).toBe(0)
	end)
end)
