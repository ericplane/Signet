--!nonstrict
-- A definition must fail for too many header bits, a span beyond 2^53, a mistyped
-- option or a table containing itself.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Define = require(Signet.Schema.Define)
local H = require(script.Parent.CodecHelper)
local memberText = require(script.Parent.Parent.Parent.Helpers.MemberText)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local function nested(levels: number): (any, any)
	local schema, value = t.Bool, true
	for _ = 1, levels do
		schema = t.Result(schema, schema)
		value = { Ok = false, Error = value }
	end
	return schema, value
end

describe("schema limits", function()
	it("refuses a value that is not a struct and needs more than 52 header bits", function()
		local schema = nested(5) -- 63 bits
		local ok, err = pcall(H.Codec, schema)
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("63 header bits")
		for _, dir in { "S2C", "C2S" } do
			expect((pcall(H.Codec, t.Array(schema, 2), dir))).toBe(false)
		end
		local fits, value = nested(4) -- 31 bits
		expect((H.RoundTrip(H.Codec(fits), value))).toEqual(value)
	end)

	it("refuses a signed t.Int whose span is 2^53 + 1", function()
		expect((pcall(H.Codec, t.Int(-1, 2 ^ 53)))).toBe(false)
		local codec = H.Codec(t.Int(-1, 2 ^ 53 - 1))
		expect((H.RoundTrip(codec, 2 ^ 53 - 1))).toBe(2 ^ 53 - 1)
		expect((H.RoundTrip(codec, -1))).toBe(-1)
	end)

	it("refuses an option that should be a boolean and is not", function()
		expect(function()
			t.String(16, { NoRichText = "true" })
		end).toThrow("NoRichText")
		expect(function()
			t.String(16, { AllowControl = 1 })
		end).toThrow("AllowControl")
		expect(function()
			t.Float(0, 1, nil, { Clamp = "true" })
		end).toThrow("Clamp")
		expect(t.Float(0, 1, nil, { Clamp = false }).Clamp).toBeNil()
		expect(t.String(16, { NoRichText = true }).NoRichText).toBe(true)
	end)

	it("names a schema table that contains itself, every time it is tried", function()
		local struct: any = {}
		struct.inner = { again = struct }
		local list: any = {}
		list[1] = list
		for _ = 1, 2 do
			expect(function()
				Net.Encode(struct, {})
			end).toThrow("Net.Encode.inner.again: this schema table contains itself")
			expect(function()
				Net.Encode(list, {})
			end).toThrow("this schema table contains itself")
			expect(function()
				Net.Encode({ a = { b = 5 } }, {})
			end).toThrow("expected a codec")
		end
		local leaf = { x = t.U8 }
		local twice = { a = leaf, b = leaf, c = { leaf } }
		local value = { a = { x = 1 }, b = { x = 2 }, c = { { x = 3 } } }
		expect(Net.Decode(twice, Net.Encode(twice, value)).Value).toEqual(value)
	end)

	it("says Delta in a member's canonical text", function()
		local plain = Define.Record(Net.Define("LimitsPlain", { V = Net.Value({ x = t.U8 }) }))
		local delta = Define.Record(Net.Define("LimitsDelta", { V = Net.Value({ x = t.U8 }, { Delta = true }) }))
		expect(memberText(delta.ByPath.V)).toContain(" delta")
		expect(memberText(plain.ByPath.V)).never.toContain("delta")
	end)

	it("explains a raw vector component as the encoder treats it", function()
		local codec = H.Codec(t.Vector3(t.Raw.F32), "C2S")
		expect(codec.Explain(Vector3.new(0 / 0, 0, 0))).toBeNil()
		expect((select(3, H.Encode(codec, Vector3.new(0 / 0, 0, 0))))).toBeNil()
		expect(H.Codec(t.Vector3(), "C2S").Explain(Vector3.new(0 / 0, 0, 0))).never.toBeNil()
	end)
end)
