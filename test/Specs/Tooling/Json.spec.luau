--!strict
-- The lockfile needs byte-identical JSON regardless of table iteration order.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Json = require(script.Parent.Cli.Json)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

describe("Json.Encode", function()
	it("sorts object keys and indents with two spaces", function()
		expect(Json.Encode({ b = 1, a = { d = true, c = "x" } })).toBe(
			'{\n  "a": {\n    "c": "x",\n    "d": true\n  },\n  "b": 1\n}\n'
		)
	end)

	it("is independent of insertion order", function()
		local one: { [string]: number } = {}
		local two: { [string]: number } = {}
		for i = 1, 50 do
			one["k" .. i] = i
		end
		for i = 50, 1, -1 do
			two["k" .. i] = i
		end
		expect(Json.Encode(one)).toBe(Json.Encode(two))
	end)

	it("encodes arrays in order and empty arrays only when marked", function()
		expect(Json.Encode({ 3, 1, 2 })).toBe("[\n  3,\n  1,\n  2\n]\n")
		expect(Json.Encode({})).toBe("{}\n")
		expect(Json.Encode(Json.Array({}))).toBe("[]\n")
	end)

	it("prints integers without a fraction and other numbers round-trippably", function()
		expect(Json.Encode({ n = 16384 })).toBe('{\n  "n": 16384\n}\n')
		expect(Json.Encode({ n = -3 })).toBe('{\n  "n": -3\n}\n')
		local text = Json.Encode({ n = 1 / 255 })
		local printed = tonumber(string.match(text, '"n": ([^\n]+)'))
		expect(printed).toBe(1 / 255)
	end)

	it("escapes control characters and quotes", function()
		expect(Json.Encode({ s = 'a"b\\c\n\1' })).toBe('{\n  "s": "a\\"b\\\\c\\n\\u0001"\n}\n')
	end)

	it("refuses values JSON cannot hold", function()
		expect(function()
			Json.Encode({ n = 0 / 0 })
		end).toThrow("non-finite")
		expect(function()
			Json.Encode({ n = math.huge })
		end).toThrow("non-finite")
		expect(function()
			Json.Encode({ f = print })
		end).toThrow("cannot encode function")
		expect(function()
			Json.Encode({ [1] = 1, x = 2 })
		end).toThrow("keys must be strings")
	end)
end)
