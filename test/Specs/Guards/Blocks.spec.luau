--!nonstrict
-- These cases check how Guards track each player's state and combine decisions when a
-- value cannot be read.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect
local fakePlayer, scratch, character, part = S.fakePlayer, S.scratch, S.character, S.part
local context, identity, each, captureWarnings, count = S.context, S.identity, S.each, S.captureWarnings, S.count

-- Both getters read the same { id, n } payload.
local function byId(_, data)
	return data.id
end
local function amount(_, data)
	return data.n
end

describe("SignetGuards.Cooldown with Key", function()
	it("keeps one cooldown per key, on the context's clock, recorded only on a pass", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(1, { Key = byId })
		expect(guard(player, { id = "Fireball" }, context(10, 0))).toBe(true)
		expect(guard(player, { id = "Fireball" }, context(10.5, 10))).toBe(false)
		expect(guard(player, { id = "Heal" }, context(10.5, 10))).toBe(true)
		expect(guard(fakePlayer(), { id = "Fireball" }, context(10.5, 10))).toBe(true)
		-- The default Slack lets an event come 0.1 s early.
		expect(guard(player, { id = "Fireball" }, context(10.89, 10.5))).toBe(false)
		expect(guard(player, { id = "Fireball" }, context(10.91, 10.5))).toBe(true)
		expect(guard(player, { id = "Fireball" }, context(11.5, 10.91))).toBe(false)
		-- Keys may be strings, numbers, booleans, Instances
		-- or EnumItems. Other types must fail.
		for _, key in { 7, true, scratch("Tool"), Enum.Material.Plastic } :: { any } do
			expect(guard(player, { id = key }, context(20, 0))).toBe(true)
			expect(guard(player, { id = key }, context(20, 0))).toBe(false)
		end
		for _, key in each(nil, 0 / 0, {}, Vector3.zero, function() end) do
			expect(guard(player, { id = key }, context(30, 0))).toBe(false)
		end
		-- A non-finite clock cannot establish when a cooldown ends.
		expect(guard(player, { id = "Dash" }, context(0 / 0, 0))).toBe(false)
		expect(guard(player, { id = "Dash" }, context(40, 0))).toBe(true)
	end)

	it("bounds the keys per player: past MaxKeys a new key refuses until one cools down", function()
		local warned = captureWarnings()
		local player = fakePlayer()
		local guard = Guards.Cooldown(1, { Key = byId, MaxKeys = 3 })
		for id = 1, 3 do
			expect(guard(player, { id = id }, context(5, 0))).toBe(true)
		end
		expect(guard(player, { id = 4 }, context(5.5, 0))).toBe(false)
		expect(guard(player, { id = 1 }, context(5.5, 0))).toBe(false)
		expect(guard(fakePlayer(), { id = 4 }, context(5.5, 0))).toBe(true)
		-- All three keys have cooled down at 6 s.
		expect(guard(player, { id = 4 }, context(6, 0))).toBe(true)
		expect(guard(player, { id = 5 }, context(6, 0))).toBe(true)
		expect(guard(player, { id = 6 }, context(6, 0))).toBe(true)
		expect(guard(player, { id = 7 }, context(6, 0))).toBe(false)
		-- A Key getter that raises must refuse every attempt and warn only once.
		local raising = Guards.Cooldown(1, {
			Key = function()
				error("no ability table")
			end,
		})
		expect(raising(player, {}, context(1, 0))).toBe(false)
		expect(raising(player, {}, context(2, 0))).toBe(false)
		expect(count(warned, "SignetGuards.Cooldown: options.Key raised (")).toBe(1)
	end)

	it("keeps its own clock on tuple faces", function()
		TestHost.Pause()
		local player = fakePlayer()
		local guard = Guards.Cooldown(2, {
			Key = function(_, slot)
				return slot
			end,
		})
		expect(guard(player, 1)).toBe(true)
		expect(guard(player, 2)).toBe(true)
		expect(guard(player, 1)).toBe(false)
		TestHost.Advance(2)
		expect(guard(player, 1)).toBe(true)
	end)
end)

describe("SignetGuards.Rate", function()
	it("accepts at most count events in any window of seconds", function()
		local player = fakePlayer()
		local guard = Guards.Rate(3, 1)
		expect(guard(player, nil, context(10, 0))).toBe(true)
		expect(guard(player, nil, context(10.2, 0))).toBe(true)
		expect(guard(player, nil, context(10.4, 0))).toBe(true)
		expect(guard(player, nil, context(10.9, 0))).toBe(false) -- fourth attempt in 0.9 s
		expect(guard(player, nil, context(10.99, 0))).toBe(false)
		expect(guard(player, nil, context(11, 0))).toBe(true)
		-- The window still contains 10.2, 10.4 and 11.0.
		expect(guard(player, nil, context(11.1, 0))).toBe(false)
		expect(guard(player, nil, context(11.2, 0))).toBe(true)
		-- Refusals must leave the window in place even when they arrive in a stream.
		for i = 1, 10 do
			expect(guard(player, nil, context(11.2 + i * 0.01, 0))).toBe(false)
		end
		expect(guard(player, nil, context(11.4, 0))).toBe(true)
		-- Another player has a separate window.
		expect(guard(fakePlayer(), nil, context(11.4, 0))).toBe(true)
	end)

	it("is keyed, bounded and refuses an unreadable key", function()
		local player = fakePlayer()
		local guard = Guards.Rate(1, 5, { Key = byId, MaxKeys = 2 })
		expect(guard(player, { id = "a" }, context(1, 0))).toBe(true)
		expect(guard(player, { id = "a" }, context(2, 0))).toBe(false)
		expect(guard(player, { id = "b" }, context(2, 0))).toBe(true)
		expect(guard(player, { id = "c" }, context(3, 0))).toBe(false)
		-- The window for "a" ends at 6.
		expect(guard(player, { id = "c" }, context(6, 0))).toBe(true)
		expect(guard(player, nil, context(7, 0))).toBe(false)
		expect(guard(player, { id = 0 / 0 }, context(7, 0))).toBe(false)
	end)
end)

describe("SignetGuards.Budget", function()
	it("spends a cost from a refilling bucket; a refused event spends nothing", function()
		local player = fakePlayer()
		local guard = Guards.Budget(amount, 100)
		expect(guard(player, { n = 60 }, context(1, 0))).toBe(true)
		expect(guard(player, { n = 50 }, context(1, 0))).toBe(false)
		expect(guard(player, { n = 40 }, context(1, 0))).toBe(true)
		expect(guard(player, { n = 1 }, context(1, 0))).toBe(false)
		expect(guard(player, { n = 25 }, context(1.25, 0))).toBe(true)
		expect(guard(player, { n = 101 }, context(100, 0))).toBe(false)
		expect(guard(player, { n = 100 }, context(100, 0))).toBe(true)
		expect(guard(player, { n = 0 }, context(100, 0))).toBe(true) -- zero cost always fits
		-- Moving the clock backwards must add no credit, then or when it has caught up.
		expect(guard(player, { n = 1 }, context(99, 0))).toBe(false)
		expect(guard(player, { n = 0 }, context(99, 0))).toBe(true)
		expect(guard(player, { n = 1 }, context(100, 0))).toBe(false)
	end)

	it("takes Burst and Key, and refuses costs that are not finite numbers >= 0", function()
		local warned = captureWarnings()
		local player = fakePlayer()
		local guard = Guards.Budget(amount, 10, { Burst = 30, Key = byId })
		expect(guard(player, { id = "sword", n = 30 }, context(1, 0))).toBe(true)
		expect(guard(player, { id = "sword", n = 5 }, context(1, 0))).toBe(false)
		expect(guard(player, { id = "bow", n = 30 }, context(1, 0))).toBe(true)
		expect(guard(player, { id = "sword", n = 20 }, context(3, 0))).toBe(true)
		for _, cost in each(-1, 0 / 0, math.huge, "5", nil) do
			expect(guard(player, { id = "staff", n = cost }, context(10, 0))).toBe(false)
		end
		expect(guard(player, nil, context(10, 0))).toBe(false)
		expect(count(warned, "SignetGuards.Budget: getCost raised (")).toBe(1)
		expect(guard(player, { id = "staff", n = 30 }, context(10, 0))).toBe(true)
	end)
end)

describe("SignetGuards.Budget with a very high limit", function()
	it("math.huge lifts the limit at once, and Burst still bounds one event", function()
		local player = fakePlayer()
		local limit = 10
		local function rate()
			return limit
		end
		local free, bounded = Guards.Budget(amount, rate), Guards.Budget(amount, rate, { Burst = 30 })
		expect(free(player, { n = 10 }, context(1, 0))).toBe(true)
		expect(bounded(player, { n = 30 }, context(1, 0))).toBe(true)
		expect(free(player, { n = 1 }, context(1, 0))).toBe(false)
		limit = math.huge
		for _ = 1, 3 do
			expect(free(player, { n = 1e6 }, context(1, 0))).toBe(true)
			expect(bounded(player, { n = 30 }, context(1, 0))).toBe(true)
		end
		expect(bounded(player, { n = 31 }, context(1, 0))).toBe(false)
		limit = 10
		expect(free(player, { n = 11 }, context(1, 0))).toBe(false)
		expect(free(player, { n = 10 }, context(1, 0))).toBe(true)
	end)

	it("a finite limit counts in full, however high it is", function()
		local player = fakePlayer()
		local guard = Guards.Budget(amount, 2e15)
		expect(guard(player, { n = 2e15 }, context(1, 0))).toBe(true)
		expect(guard(player, { n = 2e15 }, context(1.5, 0))).toBe(false)
		expect(guard(player, { n = 2e15 }, context(2, 0))).toBe(true)
	end)
end)

describe("SignetGuards.Unique", function()
	it("refuses a key accepted within the window; math.huge remembers it for the session", function()
		local player = fakePlayer()
		local guard = Guards.Unique(byId, 5)
		expect(guard(player, { id = 41 }, context(1, 0))).toBe(true)
		expect(guard(player, { id = 41 }, context(5.9, 0))).toBe(false)
		expect(guard(player, { id = 42 }, context(5.9, 0))).toBe(true)
		expect(guard(fakePlayer(), { id = 41 }, context(5.9, 0))).toBe(true)
		expect(guard(player, { id = 41 }, context(6, 0))).toBe(true)
		local once = Guards.Unique(byId, math.huge, { MaxKeys = 2 })
		expect(once(player, { id = "daily" }, context(1, 0))).toBe(true)
		expect(once(player, { id = "daily" }, context(1e6, 0))).toBe(false)
		expect(once(player, { id = "weekly" }, context(1, 0))).toBe(true)
		expect(once(player, { id = "monthly" }, context(1, 0))).toBe(false)
		for _, key in each(nil, 0 / 0, {}) do
			expect(guard(player, { id = key }, context(1, 0))).toBe(false)
		end
	end)
end)

describe("SignetGuards.Increasing", function()
	it("needs a finite value strictly above the last accepted one, at most MaxStep above", function()
		local player = fakePlayer()
		local guard = Guards.Increasing(amount, { MaxStep = 10 })
		expect(guard(player, { n = 5 })).toBe(true)
		expect(guard(player, { n = 5 })).toBe(false)
		expect(guard(player, { n = 4 })).toBe(false)
		expect(guard(player, { n = 15.5 })).toBe(false) -- 10.5 above the last accepted value
		expect(guard(player, { n = 15 })).toBe(true)
		for _, value in each(0 / 0, math.huge, -math.huge, "16", nil) do
			expect(guard(player, { n = value })).toBe(false)
		end
		expect(guard(player, { n = 16 })).toBe(true)
		expect(guard(fakePlayer(), { n = 1 })).toBe(true)
	end)

	it("keeps a counter per key, bounded by MaxKeys", function()
		local player = fakePlayer()
		local guard = Guards.Increasing(amount, { Key = byId, MaxKeys = 2 })
		expect(guard(player, { id = "pistol", n = 1 })).toBe(true)
		expect(guard(player, { id = "rifle", n = 1 })).toBe(true)
		expect(guard(player, { id = "pistol", n = 2 })).toBe(true)
		expect(guard(player, { id = "rocket", n = 1 })).toBe(false)
		expect(guard(player, { id = "rifle", n = 1 })).toBe(false)
	end)
end)

describe("SignetGuards.Matches", function()
	it("compares numbers and Vector3s within a tolerance, anything else exactly", function()
		local player = fakePlayer()
		local ammo = { [player] = 12 }
		local function claim(_, data)
			return data
		end
		local guard = Guards.Matches(claim, function(p)
			return ammo[p]
		end)
		expect(guard(player, 12)).toBe(true)
		expect(guard(player, 11)).toBe(false)
		for _, bad in each(0 / 0, math.huge, "12", nil) do
			expect(guard(player, bad)).toBe(false)
		end
		ammo[player] = 0 / 0
		expect(guard(player, 0 / 0)).toBe(false)
		ammo[player] = nil
		expect(guard(player, nil)).toBe(false)
		local near = Guards.Matches(claim, function()
			return Vector3.new(10, 0, 0)
		end, 0.5)
		expect(near(player, Vector3.new(10.4, 0, 0))).toBe(true)
		expect(near(player, Vector3.new(10, 0.6, 0))).toBe(false)
		expect(near(player, Vector3.new(10, 0 / 0, 0))).toBe(false)
		expect(near(player, 10)).toBe(false)
		local exact = Guards.Matches(claim, function()
			return "Sword"
		end, 3)
		expect(exact(player, "Sword")).toBe(true)
		expect(exact(player, "sword")).toBe(false)
		local within = Guards.Matches(claim, function()
			return 100
		end, 5)
		expect(within(player, 95)).toBe(true)
		expect(within(player, 105)).toBe(true)
		expect(within(player, 105.5)).toBe(false)
	end)
end)

describe("SignetGuards.OneOf", function()
	it("reads a set live or asks a predicate; nil and NaN refuse", function()
		local warned = captureWarnings()
		local player = fakePlayer()
		local unlocked = { Sword = true, Bow = false }
		local guard = Guards.OneOf(byId, unlocked)
		expect(guard(player, { id = "Sword" })).toBe(true)
		expect(guard(player, { id = "Bow" })).toBe(false)
		expect(guard(player, { id = "Staff" })).toBe(false)
		unlocked.Staff = true
		expect(guard(player, { id = "Staff" })).toBe(true)
		for _, value in each(nil, 0 / 0) do
			expect(guard(player, { id = value })).toBe(false)
		end
		local owned = { [player] = { [3] = true } }
		local predicate = Guards.OneOf(byId, function(p, id)
			return owned[p] ~= nil and owned[p][id] == true
		end)
		expect(predicate(player, { id = 3 })).toBe(true)
		expect(predicate(player, { id = 4 })).toBe(false)
		expect(predicate(fakePlayer(), { id = 3 })).toBe(false)
		local raising = Guards.OneOf(byId, function()
			error("no inventory")
		end)
		expect(raising(player, { id = 3 })).toBe(false)
		expect(Guards.Not(raising)(player, { id = 3 })).toBe(false)
		expect(count(warned, "SignetGuards.OneOf: allowed raised (")).toBe(1)
		local answersNil = Guards.OneOf(byId, function()
			return nil :: any
		end)
		expect(Guards.Not(answersNil)(player, { id = 3 })).toBe(false)
	end)
end)

describe("SignetGuards.LineOfSight", function()
	local function ray(hits)
		local calls = {}
		return function(origin, direction, player)
			table.insert(calls, { origin, direction, player })
			return hits(origin, direction)
		end,
			calls
	end

	it("passes with nothing in the way, a hit on the target, or a hit within Slack of it", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local wall = part(Vector3.new(5, 0, 0))
		local target = scratch("Model", Workspace)
		local limb = part(Vector3.new(10, 0, 0))
		limb.Parent = target
		target.PrimaryPart = limb
		local result = nil
		local raycast, calls = ray(function()
			return result
		end)
		local guard = Guards.LineOfSight(identity, { Raycast = raycast })
		expect(guard(player, Vector3.new(10, 0, 0))).toBe(true)
		expect(calls[1][1]).toEqual(Vector3.zero)
		expect(calls[1][2]).toEqual(Vector3.new(10, 0, 0))
		expect(calls[1][3]).toBe(player)
		result = { Instance = wall, Position = Vector3.new(4.5, 0, 0) }
		expect(guard(player, Vector3.new(10, 0, 0))).toBe(false)
		expect(guard(player, target)).toBe(false)
		result = { Instance = limb, Position = Vector3.new(9.5, 0, 0) }
		expect(guard(player, target)).toBe(true)
		result = { Instance = wall, Position = Vector3.new(9.2, 0, 0) }
		expect(guard(player, Vector3.new(10, 0, 0))).toBe(true)
		expect(Guards.LineOfSight(identity, { Raycast = raycast, Slack = 0.5 })(player, Vector3.new(10, 0, 0))).toBe(
			false
		)
		expect(guard(fakePlayer(), Vector3.new(10, 0, 0))).toBe(false)
		for _, bad in each(nil, "here", Vector3.new(0 / 0, 0, 0), scratch("Folder")) do
			expect(guard(player, bad)).toBe(false)
		end
	end)

	it("starts at From, refuses and warns once when the ray test raises, and defaults to Workspace:Raycast", function()
		local warned = captureWarnings()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local raycast, calls = ray(function()
			return nil
		end)
		local turret = Guards.LineOfSight(identity, {
			Raycast = raycast,
			From = function()
				return Vector3.new(0, 50, 0)
			end,
		})
		expect(turret(player, Vector3.new(0, 60, 0))).toBe(true)
		expect(calls[1][1]).toEqual(Vector3.new(0, 50, 0))
		local broken = Guards.LineOfSight(identity, {
			Raycast = function()
				error("bad ray")
			end,
		})
		expect(broken(player, Vector3.one)).toBe(false)
		expect(broken(player, Vector3.one)).toBe(false)
		expect(count(warned, "SignetGuards.LineOfSight: Raycast raised (")).toBe(1)
		-- Cast high above the place so Studio's scenery cannot block the ray. The
		-- default filter excludes the character and the target.
		local default = Guards.LineOfSight(identity)
		local sky = Vector3.new(0, 20000, 0)
		local flyer = fakePlayer({ Character = character(sky) })
		expect(default(flyer, part(sky + Vector3.new(30, 0, 0)))).toBe(true)
		-- The first parts stay in Workspace until afterEach, so
		-- move the second case away.
		local apart = sky + Vector3.new(500, 0, 0)
		expect(default(fakePlayer({ Character = character(apart) }), apart + Vector3.new(30, 0, 0))).toBe(true)
	end)

	itLune("the default ray excludes the character and the Instance From answers, such as a vehicle", function()
		local filters = {}
		rawset(Workspace, "Raycast", function(_, _origin, _direction, params)
			table.insert(filters, table.clone(params.FilterDescendantsInstances))
			return nil
		end)
		S.Defer(function()
			rawset(Workspace, "Raycast", nil)
		end)
		local body = character(Vector3.zero)
		local player = fakePlayer({ Character = body })
		local vehicle = scratch("Model", Workspace)
		local seat = part(Vector3.new(0, 5, 0))
		seat.Parent = vehicle
		vehicle.PrimaryPart = seat
		local target = part(Vector3.new(30, 0, 0))
		local driven = Guards.LineOfSight(identity, {
			From = function()
				return vehicle
			end,
		})
		expect(driven(player, target)).toBe(true)
		expect(table.find(filters[1], body)).never.toBeNil()
		expect(table.find(filters[1], vehicle)).never.toBeNil()
		-- A Vector3 at either end adds no Instance to the filter.
		local fixed = Guards.LineOfSight(identity, {
			From = function()
				return Vector3.zero
			end,
		})
		expect(fixed(player, Vector3.new(30, 0, 0))).toBe(true)
		expect(#filters[2]).toBe(1)
		expect(filters[2][1]).toBe(body)
	end)
end)

describe("SignetGuards.Custom and Not", function()
	it(
		"Custom passes what the check accepts, and refuses with a named warning when it raises or answers no boolean",
		function()
			local warned = captureWarnings()
			local player = fakePlayer()
			local stunned = Guards.Custom("NotStunned", function(p)
				return p.Stunned ~= true
			end)
			expect(stunned(player, nil)).toBe(true)
			player.Stunned = true
			expect(stunned(player, nil)).toBe(false)
			local raising = Guards.Custom("Shop", function()
				error("shop closed")
			end)
			expect(raising(player, nil)).toBe(false)
			expect(raising(player, nil)).toBe(false)
			expect(count(warned, 'SignetGuards.Custom("Shop"): check raised (')).toBe(1)
			local vague = Guards.Custom("Vague", function()
				return 1 :: any
			end)
			expect(vague(player, nil)).toBe(false)
			expect(vague(player, nil)).toBe(false)
			expect(count(warned, 'SignetGuards.Custom("Vague"): check returned number instead of a boolean')).toBe(1)
			expect(#warned).toBe(2)
			expect(Guards.Any(raising, Guards.Range(identity, 0, 1))(player, 0.5)).toBe(true)
			expect(Guards.All(raising, Guards.Range(identity, 0, 1))(player, 0.5)).toBe(false)
		end
	)

	it("Not passes only a readable refusal: unreadable input stays refused", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local near = Guards.Distance(identity, 8)
		local far = Guards.Not(near)
		expect(far(player, Vector3.new(50, 0, 0))).toBe(true)
		expect(far(player, Vector3.new(5, 0, 0))).toBe(false)
		for _, bad in each(nil, "x", Vector3.new(0 / 0, 0, 0)) do
			expect(far(player, bad)).toBe(false)
		end
		expect(far(fakePlayer(), Vector3.new(50, 0, 0))).toBe(false)
		expect(Guards.Not(far)(player, Vector3.new(5, 0, 0))).toBe(true)
		expect(Guards.Not(far)(player, nil)).toBe(false)
		expect(Guards.Not(function()
			return false
		end)(player, nil)).toBe(true)
		expect(Guards.Not(function()
			return nil :: any
		end)(player, nil)).toBe(false)
		local range = Guards.Range(identity, 0, 10)
		expect(Guards.Not(Guards.All(range, Guards.Range(identity, 0, 5)))(player, 7)).toBe(true)
		expect(Guards.Not(Guards.All(range, Guards.Range(identity, 0, 5)))(player, "7")).toBe(false)
		expect(Guards.Not(Guards.Any(Guards.Range(identity, 0, 1), Guards.Range(identity, 2, 3)))(player, 5)).toBe(true)
		expect(Guards.Not(Guards.Any(Guards.Range(identity, 0, 1), Guards.Range(identity, 2, 3)))(player, "5")).toBe(
			false
		)
		-- When Any passes despite an unreadable branch, a later refusal in All must
		-- still count as readable.
		local any = Guards.Any(Guards.Range(identity, 0, 1), Guards.Owner(identity))
		expect(Guards.Not(Guards.All(any, Guards.Range(identity, 5, 6)))(player, 0.5)).toBe(true)
		expect(Guards.Not(function(p, data)
			return range(p, "x") or Guards.Range(identity, 5, 6)(p, data)
		end)(player, 1)).toBe(false)
	end)

	it("Not knows unreadable input inside Custom, and forgets it once a Guard has passed all the same", function()
		local player = fakePlayer()
		local range = Guards.Range(identity, 0, 10)
		local named = Guards.Not(Guards.Custom("InRange", range))
		expect(named(player, 11)).toBe(true)
		expect(named(player, "x")).toBe(false)
		local passes = {
			Guards.Any(Guards.Owner(identity), range),
			Guards.Custom("Lenient", function(p)
				return range(p, "x") or true
			end),
		}
		for i, passing in passes do
			local guard = Guards.Not(function(p, data)
				return passing(p, data) and data > 5
			end)
			expect({ i, (guard(player, 1)) }).toEqual({ i, true })
			expect({ i, (guard(player, 6)) }).toEqual({ i, false })
		end
	end)

	it("no Guard that passes later makes unreadable input readable again", function()
		local player = fakePlayer()
		local range = Guards.Range(identity, 0, 10)
		local later = {
			range,
			Guards.All(range),
			Guards.Any(range),
			Guards.Not(Guards.Range(identity, 5, 6)),
			Guards.Custom("InRange", range),
		}
		for i, passing in later do
			local guard = Guards.Not(function(p, data)
				return range(p, "x") or not passing(p, data)
			end)
			expect({ i, (guard(player, 1)) }).toEqual({ i, false })
		end
	end)

	it("Not refuses an infinite key, which no guard records", function()
		local player, now = fakePlayer(), context(1, 0)
		local function one()
			return 1
		end
		local guards = {
			Cooldown = Guards.Cooldown(1, { Key = identity }),
			Rate = Guards.Rate(1, 1, { Key = identity }),
			Budget = Guards.Budget(one, 1, { Key = identity }),
			Unique = Guards.Unique(identity, 1),
			Increasing = Guards.Increasing(one, { Key = identity }),
		}
		for name, guard in guards do
			for _, key in { math.huge, -math.huge } do
				expect({ name, (guard(player, key, now)) }).toEqual({ name, false })
				expect({ name, (Guards.Not(guard)(player, key, now)) }).toEqual({ name, false })
			end
		end
	end)

	it("Not refuses a value without an end for OneOf, and a MaxStep that cannot be read", function()
		local player = fakePlayer()
		local unknown = Guards.Not(Guards.OneOf(identity, {}))
		expect(unknown(player, 5)).toBe(true)
		for _, value in { math.huge, -math.huge, Vector3.new(math.huge, 0, 0), Vector3.new(0, 0 / 0, 0) } do
			expect(unknown(player, value)).toBe(false)
		end
		-- 0 is not above the start. That alone would be a readable refusal.
		local step: number? = 5
		local stands = Guards.Not(Guards.Increasing(identity, {
			MaxStep = function()
				return step
			end,
		}))
		expect(stands(player, 0)).toBe(true)
		step = nil
		expect(stands(player, 0)).toBe(false)
	end)

	it("Not refuses what Matches cannot compare", function()
		local player = fakePlayer()
		local truth: any = 7
		local differs = Guards.Not(Guards.Matches(identity, function()
			return truth
		end))
		expect(differs(player, 8)).toBe(true)
		for _, bad in each(nil, "8", 0 / 0, math.huge, Vector3.zero) do
			expect(differs(player, bad)).toBe(false)
		end
		for _, bad in each(nil, 0 / 0, math.huge) do
			truth = bad
			expect(differs(player, 8)).toBe(false)
		end
	end)
end)

describe("SignetGuards: keyed state per player", function()
	itLune("drops every guard's state for a leaving player", function()
		TestHost.Pause()
		local player = TestHost.AddPlayer({ UserId = 4545, Ping = 0 })
		local guards = {
			{ Guards.Rate(1, 60), {} },
			{ Guards.Budget(amount, 1), { n = 1 } },
			{ Guards.Unique(byId, math.huge), { id = 1 } },
			{ Guards.Cooldown(60, { Key = byId }), { id = 1 } },
		}
		for _, entry in guards do
			expect(entry[1](player, entry[2])).toBe(true)
			expect(entry[1](player, entry[2])).toBe(false)
		end
		local increasing = Guards.Increasing(amount)
		expect(increasing(player, { n = 5 })).toBe(true)
		expect(increasing(player, { n = 5 })).toBe(false)
		TestHost.RemovePlayer(player)
		TestHost.FlushDeferred()
		-- Leaving clears the player's records. Later calls must never recreate them.
		for _, entry in guards do
			expect(entry[1](player, entry[2])).toBe(true)
			expect(entry[1](player, entry[2])).toBe(true)
		end
		expect(increasing(player, { n = 5 })).toBe(true)
		expect(increasing(player, { n = 1 })).toBe(true)
	end)

	it("keeps a player's records although nothing else holds the player", function()
		local guard = Guards.Unique(identity, math.huge)
		local probe = setmetatable({}, { __mode = "k" })
		local function claim()
			local player = fakePlayer()
			probe[player] = true
			expect(guard(player, "daily reward")).toBe(true)
		end
		claim()
		expect(guard(fakePlayer(), "daily reward")).toBe(true)
		expect(S.collect()).toBe(true)
		expect((next(probe))).never.toBe(nil)
	end)

	it("keeps an Instance key's entry until it expires, even when nothing else holds the Instance", function()
		-- Roblox can collect the Lua wrapper while its Instance lives. A weak entry
		-- would lose the player's record with the wrapper.
		local player = fakePlayer()
		local guard = Guards.Unique(identity, math.huge, { MaxKeys = 1 })
		local probe = setmetatable({}, { __mode = "k" })
		local function claim(): boolean
			local chest = Instance.new("Part")
			probe[chest] = true
			return guard(player, chest)
		end
		expect(claim()).toBe(true)
		expect(S.collect()).toBe(true)
		expect((next(probe))).never.toBe(nil)
		expect(guard(player, "another chest")).toBe(false)
	end)

	it("allocates nothing for an accepted event once a player's key exists", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local ctx: any = context(100, 0)
		local seat = Vector3.new(1, 2, 3)
		local cases: { { any } } = {
			{ "Cooldown", Guards.Cooldown(0.5, { Key = byId }), { id = "a" } },
			{ "Rate", Guards.Rate(3, 1), { id = "a" } },
			{ "Budget", Guards.Budget(amount, 10), { n = 1 } },
			{ "Unique", Guards.Unique(byId, 0.5), { id = "a" } },
			{ "Matches", Guards.Matches(amount, function()
				return 1
			end), { n = 1 } },
			{ "OneOf", Guards.OneOf(byId, { a = true }), { id = "a" } },
			{ "Not", Guards.Not(Guards.Range(amount, 5, 6)), { n = 1 } },
			{ "Custom", Guards.Custom("Always", function()
				return true
			end), { n = 1 } },
			{
				"Owner",
				Guards.Owner(byId, {
					OwnerOf = function()
						return player
					end,
				}),
				{ id = scratch("Model") },
			},
			{
				"Distance",
				Guards.Distance(byId, 8, {
					From = function()
						return seat
					end,
				}),
				{ id = seat },
			},
		}
		for _, entry in cases do
			local guard, data = entry[2], entry[3]
			local refused = 0
			local bytes = S.bytesPerCall(function()
				ctx.Now += 1
				if not guard(player, data, ctx) then
					refused += 1
				end
			end)
			expect({ entry[1], refused, bytes < 4 }).toEqual({ entry[1], 0, true })
		end
		local increasing = Guards.Increasing(amount)
		local payload = { n = 0 }
		expect(S.bytesPerCall(function(i)
			payload.n = i
			increasing(player, payload, ctx)
		end) < 4).toBe(true)
	end)
end)
