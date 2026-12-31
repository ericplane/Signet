--!nonstrict
-- Forget and ForgetAll clear what a guard remembers, through every combination.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect
local fakePlayer, character, context, identity = S.fakePlayer, S.character, S.context, S.identity

local EAST, WEST = Vector3.new(11, 0, 0), Vector3.new(-11, 0, 0)
local NOW = context(100, 0)

local function newPlayer()
	return fakePlayer({ Character = character(Vector3.zero) })
end

-- `First` passes on an empty memory and refuses `Second`, which passes on an empty one.
local MEMORY: { { any } } = {
	{
		"Cooldown",
		function()
			return Guards.Cooldown(60)
		end,
		1,
		1,
	},
	{
		"MaxSpeed",
		function()
			return Guards.MaxSpeed(identity, 10)
		end,
		EAST,
		WEST,
	},
	{
		"Rate",
		function()
			return Guards.Rate(1, 60)
		end,
		1,
		1,
	},
	{
		"Budget",
		function()
			return Guards.Budget(identity, 10, {
				Burst = 10,
			})
		end,
		10,
		10,
	},
	{
		"Unique",
		function()
			return Guards.Unique(identity, math.huge)
		end,
		"daily",
		"daily",
	},
	{
		"Increasing",
		function()
			return Guards.Increasing(identity)
		end,
		5,
		1,
	},
}

describe("SignetGuards.Forget", function()
	it("makes every guard that remembers forget one player and no other", function()
		for _, case in MEMORY do
			local guard, alice, bob = case[2](), newPlayer(), newPlayer()
			local got = {}
			for _, player in { alice, bob } do
				table.insert(got, (guard(player, case[3], NOW)))
				table.insert(got, (guard(player, case[4], NOW)))
			end
			Guards.Forget(guard, alice)
			table.insert(got, (guard(alice, case[4], NOW)))
			table.insert(got, (guard(bob, case[4], NOW)))
			expect({ case[1], got }).toEqual({ case[1], { true, false, true, false, true, false } })
		end
	end)

	it("forgets every key of the player", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(60, { Key = identity, MaxKeys = 2 })
		expect(guard(player, "a", NOW)).toBe(true)
		expect(guard(player, "b", NOW)).toBe(true)
		Guards.Forget(guard, player)
		for _, key in { "a", "b" } do
			expect(guard(player, key, NOW)).toBe(true)
		end
	end)

	it("starts Increasing at its Start again", function()
		local player = fakePlayer()
		local lap = Guards.Increasing(identity, { MaxStep = 1 })
		for checkpoint = 1, 3 do
			expect(lap(player, checkpoint)).toBe(true)
		end
		Guards.Forget(lap, player)
		expect(lap(player, 4)).toBe(false)
		expect(lap(player, 1)).toBe(true)
	end)

	it("reaches the guards inside All, Any, Not and Custom", function()
		local function pass()
			return true
		end
		local combinations = {
			All = function(guard)
				return Guards.All(pass, guard)
			end,
			Any = function(guard)
				return Guards.Any(guard, Guards.Range(identity, 500, 600))
			end,
			Not = function(guard)
				return Guards.Not(Guards.Not(guard))
			end,
			Custom = function(guard)
				return Guards.Custom("Ready", guard)
			end,
			Nested = function(guard)
				return Guards.All(Guards.Custom("Outer", Guards.Any(Guards.All(pass, guard))), pass)
			end,
		}
		for name, combine in combinations do
			local player = newPlayer()
			local cooldown = Guards.Cooldown(60)
			local whole = combine(cooldown)
			expect(cooldown(player, 1, NOW)).toBe(true)
			expect({ name, (cooldown(player, 1, NOW)) }).toEqual({ name, false })
			Guards.Forget(whole, player)
			expect({ name, (cooldown(player, 1, NOW)) }).toEqual({ name, true })
			Guards.ForgetAll(whole)
			expect({ name, (cooldown(player, 1, NOW)) }).toEqual({ name, true })
		end
	end)

	it("leaves the other players in a combination alone", function()
		local alice, bob = fakePlayer(), fakePlayer()
		local cooldown = Guards.Cooldown(60)
		local whole = Guards.All(cooldown)
		for _, player in { alice, bob } do
			expect(whole(player, 1, NOW)).toBe(true)
		end
		Guards.Forget(whole, alice)
		expect(cooldown(alice, 1, NOW)).toBe(true)
		expect(cooldown(bob, 1, NOW)).toBe(false)
	end)

	it("reaches several guards of one combination", function()
		local player = fakePlayer()
		local cooldown, unique = Guards.Cooldown(60), Guards.Unique(identity, math.huge)
		local claim = Guards.All(cooldown, unique)
		expect(claim(player, "Chest7", NOW)).toBe(true)
		expect(claim(player, "Chest7", NOW)).toBe(false)
		Guards.Forget(claim, player)
		expect(claim(player, "Chest7", NOW)).toBe(true)
	end)

	it("changes nothing for a guard without memory or a player it never saw", function()
		local range = Guards.Range(identity, 0, 1)
		Guards.Forget(range, fakePlayer())
		Guards.ForgetAll(range)
		Guards.Forget(Guards.Cooldown(1), fakePlayer())
		expect(range(fakePlayer(), 0.5)).toBe(true)
	end)

	it("raises for a function this package did not make, a wrapper around a guard included", function()
		local cooldown = Guards.Cooldown(1)
		local function wrapper(player, ...)
			return cooldown(player, ...)
		end
		expect(S.raised(function()
			Guards.Forget(wrapper, fakePlayer())
		end)).toContain("SignetGuards.Forget: ")
		expect(S.raised(function()
			Guards.ForgetAll(wrapper)
		end)).toContain("SignetGuards.ForgetAll: ")
		expect(S.raised(function()
			Guards.ForgetAll(nil)
		end)).toContain("SignetGuards.ForgetAll: ")
	end)

	it("does not mind a function of the game inside a combination", function()
		local player = fakePlayer()
		local cooldown = Guards.Cooldown(60)
		local whole = Guards.All(
			function()
				return true
			end,
			Guards.Custom("Fine", function()
				return true
			end),
			cooldown
		)
		expect(whole(player, nil, NOW)).toBe(true)
		Guards.Forget(whole, player)
		expect(whole(player, nil, NOW)).toBe(true)
	end)
end)

describe("SignetGuards.ForgetAll", function()
	it("makes every guard that remembers forget everyone", function()
		for _, case in MEMORY do
			local guard = case[2]()
			local players = { newPlayer(), newPlayer(), newPlayer() }
			local got = {}
			for _, player in players do
				guard(player, case[3], NOW)
				table.insert(got, (guard(player, case[4], NOW)))
			end
			Guards.ForgetAll(guard)
			for _, player in players do
				table.insert(got, (guard(player, case[4], NOW)))
			end
			expect({ case[1], got }).toEqual({ case[1], { false, false, false, true, true, true } })
		end
	end)

	it("leaves other guards alone", function()
		local player = fakePlayer()
		local one, two = Guards.Cooldown(60), Guards.Cooldown(60)
		expect(one(player, nil, NOW)).toBe(true)
		expect(two(player, nil, NOW)).toBe(true)
		Guards.ForgetAll(one)
		expect(two(player, nil, NOW)).toBe(false)
	end)
end)

describe("SignetGuards.Teleported", function()
	it("makes only MaxSpeed start again: cooldowns and counters stay", function()
		local player = newPlayer()
		local cooldown, counter = Guards.Cooldown(60), Guards.Increasing(identity)
		expect(cooldown(player, nil, NOW)).toBe(true)
		expect(counter(player, 5)).toBe(true)
		Guards.Teleported(player)
		expect(cooldown(player, nil, NOW)).toBe(false)
		expect(counter(player, 5)).toBe(false)
	end)

	it("is the only name: Reset is gone", function()
		expect((Guards :: any).Reset).toBeNil()
	end)
end)
