--!nonstrict
-- A quantised t.Float must carry both bounds and keep every decoded value within them.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T

-- Each case gives the minimum, maximum and step. Some steps divide the range only after
-- rounding and others leave a remainder.
local CASES = {
	{ 0, 5, 2 },
	{ 0, 2.5, 1 },
	{ 0, 1, 0.4 },
	{ 0, 1, 0.3 },
	{ -1, 1, 0.3 },
	{ 0, 10, 3 },
	{ 0, 360, 0.7 },
	{ 0, 0.3, 0.1 },
	{ 0, 0.7, 0.1 },
	{ 0, 0.9, 0.3 },
	{ 0, 0.9, 0.03 },
	{ 0, 1, 0.25 },
	{ 0, 1, 1 / 255 },
	{ -1000, 1000, 0.05 },
}

describe("t.Float with a step stays inside its range", function()
	for _, dir in { "S2C", "C2S" } do
		it(`{dir}: both bounds arrive unchanged`, function()
			local outside = {}
			for _, case in CASES do
				local lo, hi, step = case[1], case[2], case[3]
				local codec = H.Codec(t.Float(lo, hi, step), dir)
				for _, sent in { lo, hi } do
					local got = H.RoundTrip(codec, sent)
					if got ~= sent then
						table.insert(outside, `t.Float({lo}, {hi}, {step}): sent {sent}, received {got}`)
					end
				end
			end
			expect(outside).toEqual({})
		end)

		it(`{dir}: every index the receiver accepts decodes inside the range`, function()
			local outside = {}
			for _, case in CASES do
				local lo, hi, step = case[1], case[2], case[3]
				local codec = H.Codec(t.Float(lo, hi, step), dir)
				local width = codec.Size.MaxSize
				local accepted = 0
				for q = 0, math.min(256 ^ width - 1, 70000) do
					local b = buffer.create(width)
					for i = 0, width - 1 do
						buffer.writeu8(b, i, (q // 256 ^ i) % 256)
					end
					local st, _, out = H.Decode(codec, b)
					if st == 0 then
						accepted += 1
						if not (out[1] >= lo and out[1] <= hi) then
							table.insert(outside, `t.Float({lo}, {hi}, {step}): wire index {q} decodes to {out[1]}`)
						end
					end
				end
				expect(accepted > 1).toBe(true)
			end
			expect(outside).toEqual({})
		end)
	end

	it("holds inside a struct, an array of structs and a Vector3", function()
		local row = t.Struct({ x = t.Float(0, 5, 2), id = t.U8 })
		expect(H.RoundTrip(H.Codec(row), { x = 5, id = 1 }).x).toBe(5)
		local rows =
			H.RoundTrip(H.Codec(t.Array(row, 8)), { { x = 5, id = 1 }, { x = 4.4, id = 2 }, { x = 0, id = 3 } })
		expect(rows[1].x).toBe(5)
		expect(rows[2].x).toBe(4)
		expect(rows[3].x).toBe(0)
		local v = H.RoundTrip(H.Codec(t.Vector3(t.Float(0, 5, 2))), vector.create(5, 4.4, 0))
		expect(v.X).toBe(5)
		expect(v.Y).toBe(4)
		expect(v.Z).toBe(0)
	end)

	it("rounds to the nearest value it can carry, the maximum included", function()
		local codec = H.Codec(t.Float(0, 5, 2)) -- carries 0, 2, 4 and 5
		for sent, expected in { [0.9] = 0, [1] = 2, [2.9] = 2, [3] = 4, [3.9] = 4, [4.4] = 4, [4.6] = 5, [5] = 5 } do
			expect({ sent, (H.RoundTrip(codec, sent)) }).toEqual({ sent, expected })
		end
		local clamped = H.Codec(t.Float(0, 5, 2, { Clamp = true }))
		expect((H.RoundTrip(clamped, 9))).toBe(5)
		expect((H.RoundTrip(clamped, -9))).toBe(0)
	end)
end)
