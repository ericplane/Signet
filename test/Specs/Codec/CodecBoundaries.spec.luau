--!nonstrict
-- These cases cover F64, Angle and flag arrays in columns, U8 and (U8, U16) arguments,
-- datatype defaults, single-point ranges and integer widths.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Zero = require(Signet.Codec.Zero)
local Size = require(Signet.Schema.Size)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

describe("Columnar F64, Angle and 5/8-flag array boundaries", function()
	it("round-trips columnar arrays with t.F64 and t.Angle and rejects non-finite F64 on encode and decode", function()
		local schema = t.Array({ d = t.F64, a = t.Angle, id = t.U16 }, 32)
		local codec = H.Codec(schema, "S2C")
		local items = {
			{ d = 0, a = 0, id = 0 },
			{ d = 1e100, a = math.pi / 2, id = 42 },
			{ d = -1.25e-50, a = math.pi, id = 65535 },
		}
		local out = H.RoundTrip(codec, items)
		expect(#out).toBe(3)
		expect(out[1].d).toBe(0)
		expect(out[2].d).toBe(1e100)
		expect(out[3].d).toBe(-1.25e-50)
		expect(math.abs(out[2].a - math.pi / 2)).toBeLessThan(1e-3)
		expect(math.abs(out[3].a - math.pi)).toBeLessThan(1e-3)

		local _, _, stNan = H.Encode(codec, { { d = 0 / 0, a = 0, id = 1 } })
		expect(stNan).never.toBeNil()
		local _, _, stInf = H.Encode(codec, { { d = math.huge, a = 0, id = 1 } })
		expect(stInf).never.toBeNil()

		-- Start with a valid F64 column so only the forged NaN can explain the refusal.
		local encoded, _, stEnc = H.Encode(codec, { { d = 1.5, a = 0, id = 1 } })
		expect(stEnc).toBeNil()
		local c = buffer.len(encoded :: buffer)
		local patched = buffer.create(c)
		buffer.copy(patched, 0, encoded :: buffer, 0, c)
		local found = false
		for off = 1, c - 8 do
			if buffer.readf64(patched, off) == 1.5 then
				buffer.writef64(patched, off, 0 / 0)
				found = true
				break
			end
		end
		expect(found).toBe(true)
		local st = H.Decode(codec, patched)
		expect(st).never.toBe(0)
	end)

	it("round-trips 5-flag and 8-flag columnar structs at exact 8-element byte boundaries", function()
		-- With 5 flags and 0 column bytes per struct, 8 elements fill exactly 40 bits.
		-- The 5-byte flag row ends at the end of the buffer.
		local five = t.Array({ a = t.Bool, b = t.Bool, c = t.Bool, d = t.Bool, e = t.Bool }, 32)
		local codec5 = H.Codec(five, "S2C")
		local arr5 = {}
		for i = 1, 8 do
			arr5[i] = {
				a = (i % 2) == 1,
				b = (i % 3) == 0,
				c = i > 4,
				d = (i % 2) == 0,
				e = i == 8,
			}
		end
		-- H.Encode slices to the exact encoded length so reading 1
		-- byte past EOF would fail.
		local encoded5, refs5, st5 = H.Encode(codec5, arr5)
		expect(st5).toBeNil()
		local dSt5, dC5, dOut5 = H.Decode(codec5, encoded5 :: buffer, refs5)
		expect(dSt5).toBe(0)
		expect(dC5).toBe(buffer.len(encoded5 :: buffer))
		expect(dOut5[1]).toEqual(arr5)

		local eight = t.Array(
			{ a = t.Bool, b = t.Bool, c = t.Bool, d = t.Bool, e = t.Bool, f = t.Bool, g = t.Bool, h = t.Bool, n = t.U8 },
			32
		)
		local codec8 = H.Codec(eight, "S2C")
		local arr8 = {}
		for i = 1, 10 do
			arr8[i] = {
				a = (i % 2) == 1,
				b = (i % 3) == 1,
				c = (i % 4) == 1,
				d = (i % 5) == 1,
				e = (i % 2) == 0,
				f = i > 5,
				g = i == 1 or i == 10,
				h = (i % 3) == 0,
				n = i * 10,
			}
		end
		expect((H.RoundTrip(codec8, arr8))).toEqual(arr8)
	end)
end)

describe("Arity fast-path U8 and (U8, U16) boundaries", function()
	it("accepts 0 and rejects out-of-range values on 1-arg U8 and 2-arg (U8, U16) tuples", function()
		local c1 = H.Args({ t.U8 }, "S2C")
		local b0, r0, s0 = H.Encode(c1, 0)
		expect(s0).toBeNil()
		local d0, _, out0 = H.Decode(c1, b0 :: buffer, r0)
		expect(d0).toBe(0)
		expect(out0[1]).toBe(0)

		local _, _, sNeg = H.Encode(c1, -1)
		expect(sNeg).never.toBeNil()
		local _, _, sHi = H.Encode(c1, 256)
		expect(sHi).never.toBeNil()

		local c2 = H.Args({ t.U8, t.U16 }, "S2C")
		local b2, r2, s2 = H.Encode(c2, 0, 0)
		expect(s2).toBeNil()
		local d2, _, out2 = H.Decode(c2, b2 :: buffer, r2)
		expect(d2).toBe(0)
		expect({ out2[1], out2[2] }).toEqual({ 0, 0 })

		local _, _, s2a = H.Encode(c2, -1, 10)
		expect(s2a).never.toBeNil()
		local _, _, s2b = H.Encode(c2, 256, 10)
		expect(s2b).never.toBeNil()
		local _, _, s2c = H.Encode(c2, 10, -1)
		expect(s2c).never.toBeNil()
		local _, _, s2d = H.Encode(c2, 10, 65536)
		expect(s2d).never.toBeNil()
		local _, _, s2e = H.Encode(c2, 1.5, 10)
		expect(s2e).never.toBeNil()
	end)
end)

describe("Zero datatype defaults", function()
	it("produces valid round-trippable defaults for Clamp, EnumItem, UI/Color/Time datatypes, and Either", function()
		local schemas = {
			t.Clamp(t.Float(5, 10)),
			t.EnumItem.Material,
			t.UDim,
			t.UDim2,
			t.BrickColor,
			t.NumberRange,
			t.NumberSequence(4),
			t.ColorSequence(4),
			t.DateTime,
			t.Either(t.U8, t.String(8)),
		}
		for _, schema in schemas do
			local ok, value = Zero.Of(schema)
			expect(ok).toBe(true)
			local _, _, st = H.Encode(H.Codec(schema, "S2C"), value)
			expect(st).toBeNil()
		end
	end)
end)

describe("Schema/Analysis exact scalar width and single-point bounds", function()
	it("allows single-point Int(n, n) and Float(x, x) and sizes exact Int width boundaries", function()
		expect(Size.ScalarSize(t.Int(5, 5))).toBe(1)
		expect((H.RoundTrip(H.Codec(t.Int(5, 5), "S2C"), 5))).toBe(5)
		expect((H.RoundTrip(H.Codec(t.Float(1.5, 1.5), "S2C"), 1.5))).toBe(1.5)

		expect(Size.ScalarSize(t.Int(0, 255))).toBe(1)
		expect(Size.ScalarSize(t.Int(0, 256))).toBe(2)
		expect(Size.ScalarSize(t.Int(0, 65535))).toBe(2)
		expect(Size.ScalarSize(t.Int(0, 65536))).toBe(3)
		expect(Size.ScalarSize(t.Int(0, 16777215))).toBe(3)
		expect(Size.ScalarSize(t.Int(0, 16777216))).toBe(4)
	end)
end)
