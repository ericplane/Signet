--!nonstrict
-- Collection bounds must hold even when user metamethods control iteration or length.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)
local Validate = require(H.Signet.Codec.Validate)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local S = H.Status

local RUNAWAY = 100000

-- Pass i of __iter yields counts[i] entries with the same value. Once the counts run
-- out, every pass is endless.
local function walks(counts: { number }, value: any): (any, () -> number)
	local runs, calls = 0, 0
	return setmetatable({}, {
		__iter = function()
			runs += 1
			local limit = counts[runs] or math.huge
			local i = 0
			return function()
				calls += 1
				if calls > RUNAWAY then
					error("__iter ran away")
				end
				i += 1
				if i > limit then
					return nil
				end
				return i, value
			end
		end,
	}),
		function()
			return calls
		end
end

local function length(n: number): any
	return setmetatable({ 1, 2, 3 }, {
		__len = function()
			return n
		end,
	})
end

local function explain(schema: any, value: any): string?
	return Validate.Default(H.Node.Normalize(schema, "Test.X"), value, "Test.X")
end

describe("maps and sets walked through an __iter", function()
	it("an endless __iter is refused once the count passes the max", function()
		for _, case in { { t.Map(t.U8, t.U8, 8), 1 }, { t.Set(t.U8, 8), true } } do
			local value, calls = walks({}, case[2])
			local _, _, status = H.Encode(H.Codec(case[1]), value)
			expect(status).toBe(S.EncodeFail)
			expect(calls()).toBe(9)
		end
		expect(explain(t.Map(t.U8, t.U8, 8), (walks({}, 1)))).toBe(
			"Test.X: expected at most 8 entries (t.Map), got more than 8 entries"
		)
		expect(explain(t.Set(t.U8, 8), (walks({}, true)))).toBe(
			"Test.X: expected at most 8 keys (t.Set), got more than 8 keys"
		)
	end)

	it("a huge plain map is refused without counting all of it", function()
		local map = {}
		for i = 1, 300000 do
			map[i * 2] = i
		end
		local started = os.clock()
		local _, _, status = H.Encode(H.Codec(t.Map(t.U32, t.U32, 16)), map)
		expect(status).toBe(S.EncodeFail)
		expect(explain(t.Map(t.U32, t.U32, 16), map)).toBe(
			"Test.X: expected at most 16 entries (t.Map), got more than 16 entries"
		)
		expect(os.clock() - started).toBeLessThan(0.05)
	end)

	it("a write walk that yields more or fewer entries than the count fails the encode", function()
		local codec = H.Codec(t.Map(t.U8, t.U8, 8))
		for _, counts in { { 1, 2 }, { 3, 1 }, { 2, 0 } } do
			local _, _, status = H.Encode(codec, (walks(counts, 1)))
			expect(status).toBe(S.EncodeFail)
			expect(explain(t.Map(t.U8, t.U8, 8), (walks(counts, 1)))).toBe(
				"Test.X: expected the same entries on every walk (t.Map)"
			)
		end
		local _, _, setStatus = H.Encode(H.Codec(t.Set(t.U8, 8)), (walks({ 1, 2 }, true)))
		expect(setStatus).toBe(S.EncodeFail)
	end)

	it("a consistent __iter still encodes", function()
		local data = { [3] = 30, [4] = 40 }
		local proxy = setmetatable({}, {
			__iter = function()
				return next, data
			end,
		})
		local out = H.RoundTrip(H.Codec(t.Map(t.U8, t.U8, 8)), proxy)
		expect(H.DeepEqual(out, data)).toBe(true)
		expect(explain(t.Map(t.U8, t.U8, 8), proxy)).toBeNil()
	end)
end)

describe("arrays whose __len lies", function()
	it("refuses a length that is negative, fractional, NaN or infinite, for every array layout", function()
		local schemas = { t.Array(t.U8, 8), t.Array(t.Bool, 8), t.Array(t.F32, 8), t.Array(t.Optional(t.U8), 8) }
		for _, schema in schemas do
			local codec = H.Codec(schema)
			for _, n in { -1, 0 / 0, 2.5, math.huge } do
				local _, _, status, stream = H.Encode(codec, length(n))
				expect(status).toBe(S.EncodeFail)
				expect(stream.Heap - stream.Heap).toBe(0)
			end
		end
		expect(explain(t.Array(t.U8, 8), length(-1))).toBe(
			"Test.X: expected #value to be a whole number (t.Array), got -1"
		)
		expect(explain(t.Array(t.U8, 8), length(2.5))).toBe(
			"Test.X: expected #value to be a whole number (t.Array), got 2.5"
		)
		expect(explain(t.Array(t.U8, 8), length(0 / 0))).never.toBeNil()
	end)

	it("a whole length from __len is used as given", function()
		local out = H.RoundTrip(H.Codec(t.Array(t.U8, 8)), length(2))
		expect(out).toEqual({ 1, 2 })
		expect(explain(t.Array(t.U8, 8), length(2))).toBeNil()
	end)
end)
