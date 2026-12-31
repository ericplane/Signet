--!nonstrict
-- A single variant case needs no tag on the wire, so its body must
-- match its declared size.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T

local function hex(codec: any, value: any): string
	local bytes, _, st = H.Encode(codec, value)
	assert(st == nil, `encode failed: {tostring(st)}`)
	return H.Hex(bytes)
end

describe("t.Variant with one case", function()
	for _, dir in { "S2C", "C2S" } do
		it(`{dir}: writes its case and nothing else`, function()
			local codec = H.Codec(t.Variant({ Hit = t.U8 }), dir)
			expect(hex(codec, { Type = "Hit", Value = 7 })).toBe("07")
			expect(codec.Size.MinSize).toBe(1)
			expect(codec.Size.MaxSize).toBe(1)
			expect((H.RoundTrip(codec, { Type = "Hit", Value = 7 }))).toEqual({ Type = "Hit", Value = 7 })
			expect((H.Decode(codec, buffer.create(0)))).never.toBe(0)
			local _, _, st = H.Encode(codec, { Type = "Miss", Value = 7 })
			expect(st).toBe(H.Status.EncodeFail)
		end)

		it(`{dir}: never encodes past the size its schema declares`, function()
			local one = t.Variant({ Hit = t.I8 })
			local shapes = {
				{ t.Struct({ at = t.F32, kind = one }), { at = 1.5, kind = { Type = "Hit", Value = -3 } } },
				{
					t.Array(t.Struct({ kind = one }), 40),
					table.create(40, { kind = { Type = "Hit", Value = 9 } }),
				},
				{ t.Map(t.U8, one, 3), { [1] = { Type = "Hit", Value = 1 }, [2] = { Type = "Hit", Value = 2 } } },
				{ t.Optional(one), { Type = "Hit", Value = 0 } },
			}
			for _, shape in shapes do
				local codec = H.Codec(shape[1], dir)
				local decoded, bytes = H.RoundTrip(codec, shape[2])
				expect(H.DeepEqual(decoded, shape[2])).toBe(true)
				expect(buffer.len(bytes) <= codec.Size.MaxSize).toBe(true)
				expect(buffer.len(bytes) >= codec.Size.MinSize).toBe(true)
			end
		end)
	end

	it("a case without a body takes no bytes", function()
		local codec = H.Codec(t.Variant({ Ping = t.None }))
		expect(hex(codec, { Type = "Ping" })).toBe("")
		expect(codec.Size.MaxSize).toBe(0)
		expect((H.RoundTrip(codec, { Type = "Ping" }))).toEqual({ Type = "Ping" })
	end)

	it("leaves variants of 2 to 16 cases on header bits and larger ones on a tag byte", function()
		local two = H.Codec(t.Variant({ A = t.U8, B = t.None }))
		-- The tag bit needs a header byte before the case body.
		expect(#hex(two, { Type = "A", Value = 7 })).toBe(5)
		expect(#hex(two, { Type = "B" })).toBe(2)
		expect((H.RoundTrip(two, { Type = "B" }))).toEqual({ Type = "B" })
		local cases = {}
		for i = 1, 17 do
			cases[string.format("C%02d", i)] = t.U8
		end
		local many = H.Codec(t.Variant(cases))
		expect(hex(many, { Type = "C01", Value = 7 })).toBe("00 07")
		expect(hex(many, { Type = "C17", Value = 7 })).toBe("10 07")
		expect(many.Size.MaxSize).toBe(2)
		expect((H.Decode(many, H.Bytes("11 07")))).toBe(H.Status.BadTag)
	end)
end)
