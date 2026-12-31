--!nonstrict
-- An event that is refused uses up nothing, whichever guard refuses it and however the
-- guards are combined.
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

local function idOf(_, data)
	return data.id
end
local function amountOf(_, data)
	return data.n
end
local function placeOf(_, data)
	return data.at
end

local EAST, WEST = Vector3.new(11, 0, 0), Vector3.new(-11, 0, 0)

-- Every guard that remembers. `Next` passes only while `First` has left no trace, and
-- `Repeat` is refused once `Next` was accepted. MaxSpeed allows 12 studs from the root,
-- so EAST and WEST cannot both be accepted.
local MEMORY = {
	{
		Name = "Cooldown",
		Make = function()
			return Guards.Cooldown(5)
		end,
		First = {},
		Next = {},
		Repeat = {},
	},
	{
		Name = "MaxSpeed",
		Make = function()
			return Guards.MaxSpeed(placeOf, 10)
		end,
		First = { at = EAST },
		Next = { at = WEST },
		Repeat = { at = EAST },
	},
	{
		Name = "Rate",
		Make = function()
			return Guards.Rate(1, 60)
		end,
		First = {},
		Next = {},
		Repeat = {},
	},
	{
		Name = "Budget",
		Make = function()
			return Guards.Budget(amountOf, 10)
		end,
		First = { n = 10 },
		Next = { n = 10 },
		Repeat = { n = 1 },
	},
	{
		Name = "Unique",
		Make = function()
			return Guards.Unique(idOf, 60)
		end,
		First = { id = "a" },
		Next = { id = "a" },
		Repeat = { id = "a" },
	},
	{
		Name = "Increasing",
		Make = function()
			return Guards.Increasing(amountOf)
		end,
		First = { n = 5 },
		Next = { n = 4 },
		Repeat = { n = 4 },
	},
}

local NOW = context(100, 0)

local function newPlayer()
	return fakePlayer({ Character = character(Vector3.zero) })
end

local function pass()
	return true
end
local function deny()
	return false
end

-- Refuses the first event through `combine(guard, gate)`, opens the gate and checks
-- that the guard behaves as if only the second event had ever come.
local function checkGivesBack(combine: (guard: any, gate: any) -> any)
	for _, kind in MEMORY do
		local open = false
		local guard = combine(kind.Make(), function()
			return open
		end)
		local player = newPlayer()
		local got = { (guard(player, kind.First, NOW)) }
		open = true
		table.insert(got, (guard(player, kind.Next, NOW)))
		table.insert(got, (guard(player, kind.Repeat, NOW)))
		expect({ kind.Name, got }).toEqual({ kind.Name, { false, true, false } })
	end
end

describe("a refused event gives back what the guards before took", function()
	it("inside All", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(guard, gate)
		end)
	end)

	it("from an inner All to an outer one", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(Guards.All(pass, guard), gate)
		end)
	end)

	it("from an Any that passed", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(Guards.Any(deny, guard), gate)
		end)
	end)

	it("from a Custom that passed", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(Guards.Custom("Ready", guard), gate)
		end)
	end)

	it("through a function that returns the guard's answer", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(function(player, data, ctx)
				return guard(player, data, ctx)
			end, gate)
		end)
	end)

	it("through a Custom whose check returns the guard's answer", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(
				Guards.Custom("Ready", function(player, data, ctx)
					return guard(player, data, ctx)
				end),
				gate
			)
		end)
	end)

	it("when Not is what refuses", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(guard, Guards.Not(Guards.Not(gate)))
		end)
	end)

	it("when a Custom is what refuses", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(guard, Guards.Custom("Gate", gate))
		end)
	end)

	it("when an Any is what refuses", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(guard, Guards.Any(deny, gate))
		end)
	end)

	it("when a function of the game answers no boolean", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(guard, function(player)
				return if gate(player) then true else nil
			end)
		end)
	end)

	it("in a branch of Any, before the next branch is asked", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(Guards.Any(Guards.All(guard, deny), guard), gate)
		end)
	end)

	it("three combinations deep", function()
		checkGivesBack(function(guard, gate)
			return Guards.All(
				Guards.Custom("Outer", Guards.All(Guards.Any(deny, Guards.Custom("Inner", guard)), pass)),
				gate
			)
		end)
	end)

	it("but nothing from an earlier event when a guard used nothing this time", function()
		local player = fakePlayer()
		local cooldown = Guards.Cooldown(5)
		local open = true
		local guard = Guards.All(function(p, data, ctx)
			if data.free then
				return true
			end
			return cooldown(p, data, ctx)
		end, function()
			return open
		end)
		expect(guard(player, {}, NOW)).toBe(true)
		open = false
		expect(guard(player, { free = true }, NOW)).toBe(false)
		expect(cooldown(player, {}, NOW)).toBe(false)
	end)

	it("for every pair of guards that remember, in both orders", function()
		for _, one in MEMORY do
			for _, two in MEMORY do
				if one == two then
					continue
				end
				local open = false
				local first, second = one.Make(), two.Make()
				local both = Guards.All(function(player, data, ctx)
					return first(player, data.One, ctx)
				end, function(player, data, ctx)
					return second(player, data.Two, ctx)
				end, function()
					return open
				end)
				local player = newPlayer()
				local got = { (both(player, { One = one.First, Two = two.First }, NOW)) }
				open = true
				table.insert(got, (both(player, { One = one.Next, Two = two.Next }, NOW)))
				table.insert(got, (first(player, one.Repeat, NOW)))
				table.insert(got, (second(player, two.Repeat, NOW)))
				expect({ one.Name, two.Name, got }).toEqual({ one.Name, two.Name, { false, true, false, false } })
			end
		end
	end)
end)

describe("a guard inside Not", function()
	it("never uses anything up: Not refuses exactly when the guard passes", function()
		for _, kind in MEMORY do
			local guard = kind.Make()
			local negated = Guards.Not(guard)
			local player = newPlayer()
			local got = {
				(negated(player, kind.First, NOW)),
				(negated(player, kind.First, NOW)),
				(guard(player, kind.Next, NOW)),
				(negated(player, kind.Repeat, NOW)),
			}
			expect({ kind.Name, got }).toEqual({ kind.Name, { false, false, true, true } })
		end
	end)
end)

describe("a guard inside Any", function()
	it("keeps nothing from a branch that failed when a later branch passes", function()
		for _, kind in MEMORY do
			local guard = kind.Make()
			local either = Guards.Any(Guards.All(guard, deny), pass)
			local player = newPlayer()
			local got = {
				(either(player, kind.First, NOW)),
				(guard(player, kind.Next, NOW)),
				(guard(player, kind.Repeat, NOW)),
			}
			expect({ kind.Name, got }).toEqual({ kind.Name, { true, true, false } })
		end
	end)
end)

describe("a function of the game that raises", function()
	local function boom()
		error("no inventory")
	end

	it("inside All: the guards before it give back and the error goes on", function()
		for _, kind in MEMORY do
			local guard = kind.Make()
			local both = Guards.All(guard, boom)
			local player = newPlayer()
			local ok, err = pcall(both, player, kind.First, NOW)
			expect({ kind.Name, ok }).toEqual({ kind.Name, false })
			expect(tostring(err)).toContain("no inventory")
			expect({ kind.Name, (guard(player, kind.Next, NOW)) }).toEqual({ kind.Name, true })
		end
	end)

	it("inside a nested All: the outer guards give back too", function()
		local outer, inner = Guards.Cooldown(5), Guards.Rate(1, 60)
		local both = Guards.All(outer, Guards.All(inner, boom))
		local player = newPlayer()
		expect((pcall(both, player, nil, NOW))).toBe(false)
		expect(outer(player, nil, NOW)).toBe(true)
		expect(inner(player, nil, NOW)).toBe(true)
	end)

	it("inside Any: the guards after it are not asked", function()
		local asked = 0
		local either = Guards.Any(deny, boom, function()
			asked += 1
			return true
		end)
		local ok, err = pcall(either, newPlayer(), nil, NOW)
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("no inventory")
		expect(asked).toBe(0)
	end)

	it("inside an Any inside an All: the All gives back", function()
		local guard = Guards.Cooldown(5)
		local player = newPlayer()
		expect((pcall(Guards.All(guard, Guards.Any(boom, pass)), player, nil, NOW))).toBe(false)
		expect(guard(player, nil, NOW)).toBe(true)
	end)
end)

describe("giving back restores exactly what was there", function()
	it("Cooldown: the credit of an early event counts for the next wait again", function()
		local player = fakePlayer()
		local open = true
		local guard = Guards.All(Guards.Cooldown(1), function()
			return open
		end)
		expect(guard(player, nil, context(10, 0))).toBe(true)
		open = false
		expect(guard(player, nil, context(10.95, 0))).toBe(false)
		open = true
		-- Still due at 11, so an event at 10.95 moves the next one to 12, less Slack.
		expect(guard(player, nil, context(10.95, 0))).toBe(true)
		expect(guard(player, nil, context(11.85, 0))).toBe(false)
		expect(guard(player, nil, context(11.92, 0))).toBe(true)
	end)

	it("Rate: the refused event leaves the window as it was", function()
		local player = fakePlayer()
		local open = true
		local guard = Guards.All(Guards.Rate(2, 1), function()
			return open
		end)
		expect(guard(player, nil, context(10, 0))).toBe(true)
		expect(guard(player, nil, context(10.5, 0))).toBe(true)
		open = false
		expect(guard(player, nil, context(11.1, 0))).toBe(false)
		open = true
		-- The window holds 10.5 alone: one more fits, and the next fits at 11.5.
		expect(guard(player, nil, context(11.2, 0))).toBe(true)
		expect(guard(player, nil, context(11.3, 0))).toBe(false)
		expect(guard(player, nil, context(11.6, 0))).toBe(true)
	end)

	it("Budget: the bucket holds what it held", function()
		local player = fakePlayer()
		local open = true
		local budget = Guards.Budget(identity, 10)
		local guard = Guards.All(budget, function()
			return open
		end)
		expect(guard(player, 4, context(1, 0))).toBe(true)
		open = false
		expect(guard(player, 5, context(1, 0))).toBe(false)
		expect(guard(player, 6, context(1, 0))).toBe(false)
		expect(budget(player, 6.5, context(1, 0))).toBe(false)
		expect(budget(player, 6, context(1, 0))).toBe(true)
		expect(budget(player, 0.5, context(1, 0))).toBe(false)
	end)

	it("Unique: a key whose window had ended stays free, and a new key takes no place", function()
		local player = fakePlayer()
		local open = true
		local guard = Guards.All(Guards.Unique(identity, 5, { MaxKeys = 1 }), function()
			return open
		end)
		expect(guard(player, "a", context(1, 0))).toBe(true)
		open = false
		expect(guard(player, "a", context(7, 0))).toBe(false)
		expect(guard(player, "b", context(7, 0))).toBe(false)
		open = true
		expect(guard(player, "c", context(7, 0))).toBe(true)
	end)

	it("a refused event with a new key takes no place in a full table", function()
		local kinds = {
			Cooldown = Guards.Cooldown(60, { Key = identity, MaxKeys = 1 }),
			Rate = Guards.Rate(1, 60, { Key = identity, MaxKeys = 1 }),
			Budget = Guards.Budget(function()
				return 1
			end, 0.001, { Burst = 1, Key = identity, MaxKeys = 1 }),
			Unique = Guards.Unique(identity, 60, { MaxKeys = 1 }),
			Increasing = Guards.Increasing(function()
				return 1
			end, { Key = identity, MaxKeys = 1 }),
		}
		local warned = S.captureWarnings()
		for name, guard in kinds do
			local player = fakePlayer()
			expect({ name, (Guards.All(guard, deny)(player, "a", NOW)) }).toEqual({ name, false })
			expect({ name, (guard(player, "b", NOW)) }).toEqual({ name, true })
		end
		expect(#warned).toBe(0)
	end)

	it("a refused event with a known key frees no place in a full table", function()
		S.captureWarnings()
		local options = { Key = idOf, MaxKeys = 2, Burst = 3 }
		local kinds = {
			Rate = Guards.Rate(2, 60, { Key = idOf, MaxKeys = 2 }),
			Budget = Guards.Budget(amountOf, 0.001, options),
			Increasing = Guards.Increasing(amountOf, { Key = idOf, MaxKeys = 2 }),
		}
		for name, guard in kinds do
			local player = fakePlayer()
			expect({ name, (guard(player, { id = "a", n = 1 }, NOW)) }).toEqual({ name, true })
			expect({ name, (guard(player, { id = "b", n = 1 }, NOW)) }).toEqual({ name, true })
			expect({ name, (Guards.All(guard, deny)(player, { id = "a", n = 2 }, NOW)) }).toEqual({ name, false })
			expect({ name, (guard(player, { id = "c", n = 1 }, NOW)) }).toEqual({ name, false })
		end
	end)

	it("MaxSpeed: the start, its time and the allowance left stay", function()
		local player = newPlayer()
		local open = true
		local speed = Guards.MaxSpeed(identity, 10)
		local guard = Guards.All(speed, function()
			return open
		end)
		expect(guard(player, Vector3.zero, context(1, 0))).toBe(true)
		open = false
		expect(guard(player, Vector3.new(6, 0, 0), context(1.5, 0))).toBe(false)
		-- 10 studs/s x 0.5 s plus the 2 studs of Slack, measured from the first claim.
		expect(speed(player, Vector3.new(-7.5, 0, 0), context(1.5, 0))).toBe(false)
		expect(speed(player, Vector3.new(-6.5, 0, 0), context(1.5, 0))).toBe(true)
	end)

	it("one player's refused event changes nothing for another player", function()
		local alice, bob = fakePlayer(), fakePlayer()
		local cooldown = Guards.Cooldown(5)
		local guard = Guards.All(cooldown, function(player)
			return player == bob
		end)
		expect(guard(bob, nil, NOW)).toBe(true)
		expect(guard(alice, nil, NOW)).toBe(false)
		expect(cooldown(bob, nil, NOW)).toBe(false)
		expect(cooldown(alice, nil, NOW)).toBe(true)
	end)
end)

describe("a function of the game that keeps a guard's answer to itself", function()
	it("spends at once, also when the event is refused later", function()
		local player = fakePlayer()
		local fresh = Guards.Unique(identity, 60)
		local guard = Guards.All(function(p, hits, ctx)
			for _, hit in hits do
				if not fresh(p, hit, ctx) then
					return false
				end
			end
			return true
		end, deny)
		expect(guard(player, { "a", "b" }, NOW)).toBe(false)
		expect(fresh(player, "a", NOW)).toBe(false)
		expect(fresh(player, "b", NOW)).toBe(false)
		expect(fresh(player, "c", NOW)).toBe(true)
	end)
end)
