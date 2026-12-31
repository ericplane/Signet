--!nonstrict
-- When a player's key table fills, the Guard refuses new keys and warns once.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach
local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect

local function byId(_player: any, data: any): any
	return data.id
end

describe("a full key table", function()
	it("Unique warns once, naming MaxKeys, when it refuses a new key for lack of room", function()
		local warnings = S.captureWarnings()
		local player = S.fakePlayer()
		local once = Guards.Unique(byId, math.huge, { MaxKeys = 2 })
		expect(once(player, { id = 1 }, S.context(1, 0))).toBe(true)
		expect(once(player, { id = 2 }, S.context(2, 0))).toBe(true)
		expect(#warnings).toBe(0)
		-- A repeated key is an ordinary refusal and needs no warning.
		expect(once(player, { id = 1 }, S.context(3, 0))).toBe(false)
		expect(#warnings).toBe(0)
		expect(once(player, { id = 3 }, S.context(4, 0))).toBe(false)
		expect(#warnings).toBe(1)
		expect(S.count(warnings, "SignetGuards.Unique")).toBe(1)
		expect(S.count(warnings, "MaxKeys")).toBe(1)
		expect(once(player, { id = 4 }, S.context(5, 0))).toBe(false)
		expect(once(S.fakePlayer(), { id = 1 }, S.context(6, 0))).toBe(true)
		expect(#warnings).toBe(1)
	end)

	it("Cooldown, Rate, Budget and Increasing warn the same way", function()
		local function cost()
			return 1
		end
		local function value(_player: any, data: any): number
			return data.n
		end
		local guards = {
			Cooldown = Guards.Cooldown(1000, { Key = byId, MaxKeys = 1 }),
			Rate = Guards.Rate(1, 1000, { Key = byId, MaxKeys = 1 }),
			Budget = Guards.Budget(cost, 0.001, { Burst = 1, Key = byId, MaxKeys = 1 }),
			Increasing = Guards.Increasing(value, { Key = byId, MaxKeys = 1 }),
		}
		local frees = {
			Cooldown = "until one cools down",
			Rate = "until one has its window end",
			Budget = "until one refills",
			Increasing = "until the player leaves",
		}
		local warnings = S.captureWarnings()
		for name, guard in guards do
			local player = S.fakePlayer()
			expect(guard(player, { id = "a", n = 1 }, S.context(1, 0))).toBe(true)
			expect(S.count(warnings, `SignetGuards.{name}`)).toBe(0)
			expect(guard(player, { id = "b", n = 1 }, S.context(2, 0))).toBe(false)
			expect(guard(player, { id = "c", n = 1 }, S.context(3, 0))).toBe(false)
			expect(S.count(warnings, `SignetGuards.{name}`)).toBe(1)
			expect(S.count(warnings, frees[name])).toBe(1)
		end
		expect(S.count(warnings, "MaxKeys")).toBe(4)
	end)

	it("says nothing while expired keys make room", function()
		local warnings = S.captureWarnings()
		local player = S.fakePlayer()
		local once = Guards.Unique(byId, 5, { MaxKeys = 2 })
		for id = 1, 40 do
			expect(once(player, { id = id }, S.context(id * 3, 0))).toBe(true)
		end
		expect(#warnings).toBe(0)
	end)
end)
