--!nonstrict
-- When two map or set keys round to the same key, the writer must refuse them before
-- they reach the reader.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Delta = require(Signet.Codec.Delta)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

describe("keys a codec rounds", function()
	it("refuses a map whose keys round to one key", function()
		local schema = t.Map(t.F16, t.U8, 8)
		expect(function()
			Net.Encode(schema, { [1] = 23, [1.0001] = 54 })
		end).toThrow()
		for _, dir in { "S2C", "C2S" } do
			local codec = H.Codec(schema, dir)
			expect((select(3, H.Encode(codec, { [1] = 23, [1.0001] = 54 })))).toBe(H.Status.EncodeFail)
			expect((H.RoundTrip(codec, { [1] = 23, [1.5] = 54 }))).toEqual({ [1] = 23, [1.5] = 54 })
		end
	end)

	it("refuses a set whose members round to one member, and keeps distinct ones", function()
		for _, key in { t.F16, t.F24, t.F32, t.Raw.F32, t.Float(0, 3), t.Float(0, 3, 0.1), t.Angle } do
			local schema = t.Set(key, 8)
			local got = Net.Decode(schema, Net.Encode(schema, { [1] = true, [2] = true }))
			expect(got.Ok).toBe(true)
			local members = 0
			for _ in got.Value do
				members += 1
			end
			expect(members).toBe(2)
			expect(function()
				Net.Encode(schema, { [1] = true, [1 + 1e-10] = true })
			end).toThrow()
		end
	end)

	it("counts a key rounded to -0 and one rounded to 0 as one key", function()
		for _, case in { { t.F16, 1e-10 }, { t.F24, 1e-30 }, { t.F32, 1e-50 }, { t.Raw.F32, 1e-50 } } do
			local schema, tiny = t.Set(case[1], 4), case[2]
			expect(function()
				Net.Encode(schema, { [-tiny] = true, [tiny] = true })
			end).toThrow()
			local alone = Net.Decode(schema, Net.Encode(schema, { [-tiny] = true, [1] = true }))
			expect(alone.Ok).toBe(true)
		end
	end)

	it("leaves keys that keep their value alone", function()
		local schema = t.Map(t.U8, t.U8, 8)
		local value = { [1] = 1, [2] = 2, [3] = 3 }
		expect(Net.Decode(schema, Net.Encode(schema, value)).Value).toEqual(value)
		local names = t.Set(t.String(8), 4)
		expect(Net.Decode(names, Net.Encode(names, { a = true, b = true })).Value).toEqual({ a = true, b = true })
	end)

	it("refuses a delta map whose keys round to -0 and 0", function()
		local plan = Delta.Plan(t.Map(t.F16, t.U8, 4), "Inv")
		local ok, image = pcall(Delta.Image, plan, { [-1e-10] = 23, [1e-10] = 54 }, H.Writer.NewStream())
		expect(ok and image ~= nil).toBe(false)
		local kept = Delta.Image(plan, { [-1e-10] = 23, [1] = 54 }, H.Writer.NewStream())
		expect(kept).never.toBeNil()
	end)
end)
