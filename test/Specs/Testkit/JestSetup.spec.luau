--!nonstrict
-- JestSetup handles obvious matches itself. Each must also pass in Jest and count as
-- one assertion.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage:WaitForChild("DevPackages"):WaitForChild("JestGlobals"))
local describe, expect, it = JestGlobals.describe, JestGlobals.expect, JestGlobals.it

local function calls(): number
	return expect.getState().assertionCalls
end

describe("a check that plainly passes", function()
	it("is what Jest passes", function()
		local list, nan = { 1 }, 0 / 0
		local plain = {
			{ 0, 0 },
			{ 0, -0 },
			{ nan, nan },
			{ "1", 1 },
			{ list, list },
			{ list, { 1 } },
			{ { 1, 2 }, { 1 } },
			{ { 1 }, { 1, 2 } },
			{ { a = { b = nan } }, { a = { b = nan } } },
			{ { a = 0 }, { a = -0 } },
			{ setmetatable({ 1 }, {}), { 1 } },
			{ nil, nil },
			{ {}, false },
		}
		for i, pair in plain do
			for _, matcher in { "toBe", "toEqual" } do
				local answer = pcall(expect(pair[1])[matcher], pair[2])
				local jest = not pcall(expect(pair[1]).never[matcher], pair[2])
				expect(`{i} {matcher} {answer}`).toBe(`{i} {matcher} {jest}`)
			end
		end
	end)

	it("counts once, as one that fails", function()
		local before = calls()
		expect(false).toBe(false)
		expect({ k = "v" }).toEqual({ k = "v" })
		assert(calls() == before + 2, "a check that passes is one call")
		local failed = not pcall(function()
			expect(1).toBe(2)
		end)
		assert(failed, "1 is not 2")
		assert(calls() == before + 3, "a check that fails is one call")
	end)

	it("is seen by expect.assertions", function()
		expect.assertions(2)
		expect(1).toBe(1)
		expect({ 1 }).toEqual({ 1 })
	end)
end)
