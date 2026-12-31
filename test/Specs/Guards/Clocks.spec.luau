--!nonstrict
-- An event that comes exactly when it is due, and a clock that steps back.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect
local fakePlayer, context = S.fakePlayer, S.context

local function one(): number
	return 1
end

-- Each lets one event through every 0.1 s.
local EVERY_TENTH = {
	Cooldown = function()
		return Guards.Cooldown(0.1, { Slack = 0 })
	end,
	Rate = function()
		return Guards.Rate(1, 0.1)
	end,
	Budget = function()
		return Guards.Budget(one, 10, { Burst = 1 })
	end,
	Unique = function()
		return Guards.Unique(one, 0.1)
	end,
}

describe("an event exactly when it is due", function()
	it("passes although its time is rounded", function()
		for name, make in EVERY_TENTH do
			-- The simulator's clock starts at 0 and the server's counts from 1970.
			for _, start in { 0, 1.8e9 } do
				local guard, player, refused = make(), fakePlayer(), 0
				for i = 1, 600 do
					if not guard(player, nil, context(start + i / 10, 0)) then
						refused += 1
					end
				end
				expect({ name, start, refused }).toEqual({ name, start, 0 })
			end
		end
	end)

	it("is refused a millisecond before", function()
		for name, make in EVERY_TENTH do
			local guard, player = make(), fakePlayer()
			expect({ name, (guard(player, nil, context(10, 0))) }).toEqual({ name, true })
			expect({ name, (guard(player, nil, context(10.099, 0))) }).toEqual({ name, false })
		end
	end)
end)

describe("a clock that steps back", function()
	it("leaves the times of Rate in order", function()
		local count = 2
		local player = fakePlayer()
		local guard = Guards.Rate(function()
			return count
		end, 1)
		expect(guard(player, nil, context(10, 0))).toBe(true)
		expect(guard(player, nil, context(9.75, 0))).toBe(true)
		count = 1
		-- The first event was less than a second ago.
		expect(guard(player, nil, context(10.875, 0))).toBe(false)
		expect(guard(player, nil, context(11, 0))).toBe(true)
	end)

	it("frees no key of Budget before its bucket is full", function()
		S.captureWarnings()
		local player = fakePlayer()
		local function cost(_, data)
			return data.n
		end
		local function key(_, data)
			return data.id
		end
		local guard = Guards.Budget(cost, 1, { Key = key, MaxKeys = 1 })
		expect(guard(player, { id = "a", n = 1 }, context(11, 0))).toBe(true)
		expect(guard(player, { id = "a", n = 0 }, context(10.75, 0))).toBe(true)
		-- "a" is full again at 12.
		expect(guard(player, { id = "b", n = 1 }, context(11.9, 0))).toBe(false)
		expect(guard(player, { id = "b", n = 1 }, context(12, 0))).toBe(true)
	end)
end)
