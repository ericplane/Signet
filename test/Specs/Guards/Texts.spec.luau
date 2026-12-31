--!nonstrict
-- The text a refusal answers with.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect
local fakePlayer, scratch, character, part, context, identity, why =
	S.fakePlayer, S.scratch, S.character, S.part, S.context, S.identity, S.why

local function newPlayer(ping: number?)
	return fakePlayer({ Character = character(Vector3.zero), Ping = ping })
end

local function named(className: string, name: string, parent: Instance?): any
	local instance = scratch(className, parent)
	instance.Name = name
	return instance
end

describe("the text of a refusal", function()
	it("Cooldown: the time left, and the key", function()
		local player = fakePlayer()
		-- Without Slack the time left and the time until an event passes are the same.
		local plain = Guards.Cooldown(3, { Slack = 0 })
		expect(plain(player, nil, context(100, 0))).toBe(true)
		expect(why(plain, player, nil, context(100.9, 0))).toBe("Cooldown: 2.1 s left")
		local keyed = Guards.Cooldown(3, { Slack = 0, Key = identity })
		expect(keyed(player, "Fireball", context(100, 0))).toBe(true)
		expect(why(keyed, player, "Fireball", context(100.9, 0))).toBe('Cooldown: 2.1 s left for "Fireball"')
	end)

	it("Distance: how far and how far was allowed", function()
		-- 50 + 2 studs, and 16 studs/s x 0.1 s of ping.
		local guard = Guards.Distance(identity, 50)
		expect(why(guard, newPlayer(0.1), Vector3.new(62.4, 0, 0))).toBe("Distance: 62.4 studs away, 53.6 allowed")
	end)

	it("MaxSpeed: the move since the last claim, or the distance from the known position", function()
		local player = newPlayer()
		local guard = Guards.MaxSpeed(identity, 60, { Slack = 4 })
		expect(guard(player, Vector3.zero, context(10, 0))).toBe(true)
		expect(why(guard, player, Vector3.new(120, 0, 0), context(10.5, 0))).toBe(
			"MaxSpeed: moved 120 studs in 0.5 s, 34 allowed"
		)
		expect(why(Guards.MaxSpeed(identity, 60), newPlayer(), Vector3.new(500, 0, 0), context(10, 0))).toBe(
			"MaxSpeed: 500 studs from the player's known position, 62 allowed"
		)
	end)

	it("Range", function()
		expect(why(Guards.Range(identity, 0, 64), fakePlayer(), 70)).toBe("Range: 70 is not in 0 to 64")
	end)

	it("Owner", function()
		local sword = named("Tool", "Sword", Workspace)
		expect(why(Guards.Owner(identity), newPlayer(), sword)).toBe('Owner: "Sword" is not theirs')
	end)

	it("Within", function()
		local guard = Guards.Within(identity, named("Folder", "Arena", Workspace))
		expect(why(guard, fakePlayer(), named("Part", "Block", Workspace))).toBe(
			'Within: "Block" is not inside "Arena"'
		)
	end)

	it("Rate", function()
		local player = fakePlayer()
		local guard = Guards.Rate(5, 10)
		for _ = 1, 5 do
			expect(guard(player, nil, context(1, 0))).toBe(true)
		end
		expect(why(guard, player, nil, context(1, 0))).toBe("Rate: more than 5 in 10 s")
	end)

	it("Budget: what was left, or that the cost never fits", function()
		local player = fakePlayer()
		local guard = Guards.Budget(identity, 10)
		expect(guard(player, 7.5, context(1, 0))).toBe(true)
		expect(why(guard, player, 5, context(1, 0))).toBe("Budget: cost 5, 2.5 left")
		expect(why(Guards.Budget(identity, 0.5), player, 5, context(1, 0))).toBe("Budget: cost 5, but Burst is 1")
	end)

	it("Unique: the key, as a string, a number or an Instance", function()
		local player = fakePlayer()
		local guard = Guards.Unique(identity, 60)
		for text, key in { ['"hit-17"'] = "hit-17", ["17"] = 17, ['"Chest"'] = named("Part", "Chest") } :: any do
			expect(guard(player, key, context(1, 0))).toBe(true)
			expect(why(guard, player, key, context(1, 0))).toBe(`Unique: {text} was already used`)
		end
	end)

	it("Increasing: not above the last value, or too far above it", function()
		local player = fakePlayer()
		local guard = Guards.Increasing(identity)
		expect(guard(player, 7)).toBe(true)
		expect(why(guard, player, 5)).toBe("Increasing: 5 is not above 7")
		expect(why(Guards.Increasing(identity, { MaxStep = 1 }), player, 100)).toBe(
			"Increasing: 100 is more than 1 above 0"
		)
	end)

	it("Matches", function()
		local guard = Guards.Matches(identity, function()
			return 7
		end)
		expect(why(guard, fakePlayer(), 12)).toBe("Matches: claimed 12, the server has 7")
	end)

	it("OneOf", function()
		expect(why(Guards.OneOf(identity, { Bow = true }), fakePlayer(), "Excalibur")).toBe(
			'OneOf: "Excalibur" is not allowed'
		)
	end)

	it("LineOfSight: what is in the way", function()
		local wall = named("Part", "Wall", Workspace)
		local guard = Guards.LineOfSight(identity, {
			Raycast = function()
				return { Instance = wall, Position = Vector3.new(5, 0, 0) }
			end,
		})
		expect(why(guard, newPlayer(), Vector3.new(10, 0, 0))).toBe('LineOfSight: "Wall" is in the way')
	end)

	it("HitAt: the miss, a stamp too old or a stamp ahead", function()
		local target = part(Vector3.zero)
		Guards.Track(target)
		for i = 0, 20 do
			Guards.Sample(3000 + i / 20)
		end
		local guard = Guards.HitAt(function()
			return target
		end, function(_, data)
			return data.at
		end, function(_, data)
			return data.when
		end)
		local now = context(3001, 0)
		local player = fakePlayer({ Ping = 0.25 })
		expect(why(guard, player, { at = Vector3.new(12.4, 0, 0), when = 3000.9 }, now)).toBe(
			"HitAt: 12.4 studs from the target's path, 4 allowed"
		)
		-- 0.25 s of ping and a Band of 0.1 s.
		expect(why(guard, player, { at = Vector3.zero, when = 3000.1 }, now)).toBe(
			"HitAt: the stamp is 0.9 s old, 0.35 allowed"
		)
		expect(why(guard, player, { at = Vector3.zero, when = 3001.2 }, now)).toBe(
			"HitAt: the stamp is 0.2 s ahead of the server"
		)
	end)

	it("Custom: its name, and the check's own text behind it", function()
		local silent = Guards.Custom("NotStunned", function()
			return false
		end)
		local spoken = Guards.Custom("NotStunned", function()
			return false, "stunned for 2 s"
		end)
		expect(why(silent, fakePlayer(), nil)).toBe("NotStunned")
		expect(why(spoken, fakePlayer(), nil)).toBe("NotStunned: stunned for 2 s")
		local ranged = Guards.Custom("Bow", Guards.Range(identity, 0, 64))
		expect(why(ranged, fakePlayer(), 70)).toBe("Bow: Range: 70 is not in 0 to 64")
	end)

	it("Not: the guard that passed", function()
		local arena = named("Folder", "Arena", Workspace)
		local guard = Guards.Not(Guards.Within(identity, arena))
		expect(why(guard, fakePlayer(), named("Part", "Block", arena))).toBe("Not: Within passed")
	end)

	it("Any: how many were asked, and the text of the last", function()
		local guard = Guards.Any(Guards.Within(identity, named("Folder", "Arena", Workspace)), Guards.Owner(identity))
		expect(why(guard, newPlayer(), named("Part", "Door", Workspace))).toBe(
			'Any: none of 2 passed, the last: Owner: "Door" is not theirs'
		)
	end)

	it("All: the text of the guard that refused, or the place of a silent function", function()
		local function pass()
			return true
		end
		local range = Guards.Range(identity, 0, 64)
		expect(why(Guards.All(pass, range), fakePlayer(), 70)).toBe("Range: 70 is not in 0 to 64")
		expect(why(
			Guards.All(range, function()
				return false
			end, pass),
			fakePlayer(),
			5
		)).toBe("All: guard 2 of 3 returned false")
		expect(why(
			Guards.All(range, function()
				return false, "stunned"
			end),
			fakePlayer(),
			5
		)).toBe("stunned")
	end)
end)

describe("the text for input that cannot be read", function()
	it("names a missing target, position or limit, and a getter that raised", function()
		S.captureWarnings()
		expect(why(Guards.Distance(identity, 8), newPlayer(), nil)).toBe("Distance: the target is nil")
		expect(why(Guards.Distance(identity, 8), fakePlayer(), Vector3.zero)).toBe(
			"Distance: no known position for the player"
		)
		expect(why(Guards.MaxSpeed(identity, 8), fakePlayer(), Vector3.zero, context(1, 0))).toBe(
			"MaxSpeed: no known position for the player"
		)
		expect(why(
			Guards.Cooldown(function()
				return nil
			end),
			fakePlayer(),
			nil,
			context(1, 0)
		)).toBe("Cooldown: seconds is nil, not a number >= 0")
		local raising = why(
			Guards.Distance(function()
				error("no such field", 0)
			end, 8),
			newPlayer(),
			nil
		)
		expect(raising).toBe("Distance: getTarget raised (no such field)")
	end)

	it("names an event without a time, and the first of several inputs that fail", function()
		local player, now = fakePlayer(), context(1, 0)
		expect(why(Guards.Cooldown(1), player, nil, context(0 / 0, 0))).toBe("Cooldown: the event has no time")
		expect(why(Guards.Cooldown(identity, { Key = identity }), player, {}, now)).toBe(
			"Cooldown: seconds is a table, not a number >= 0"
		)
	end)

	it("HitAt says what is wrong with its target, and asks for a Radius only after that", function()
		local warned = S.captureWarnings()
		local guard = Guards.HitAt(function(_, data)
			return data.target
		end, function()
			return Vector3.zero
		end, function()
			return 1
		end, {
			Radius = function(_, data)
				return data.target:GetAttribute("Radius")
			end,
		})
		local now = context(1, 0)
		local absent, waiting = newPlayer(), newPlayer()
		absent.Name, absent.Character, waiting.Name = "Alex", nil, "Kim"
		expect(why(guard, newPlayer(), {}, now)).toBe("HitAt: the target is nil")
		expect(why(guard, newPlayer(), { target = absent }, now)).toBe('HitAt: "Alex" has no character')
		expect(#warned).toBe(0)
		expect(why(guard, newPlayer(), { target = waiting }, now)).toBe(
			'HitAt: "Kim" is neither a character nor tracked'
		)
		expect(why(guard, newPlayer(), { target = named("Part", "Wall", Workspace) }, now)).toBe(
			'HitAt: "Wall" is neither a character nor tracked'
		)
	end)

	it("every guard says something, beginning with its name", function()
		local player = newPlayer()
		local guards = {
			Distance = Guards.Distance(identity, 8),
			MaxSpeed = Guards.MaxSpeed(identity, 8),
			Range = Guards.Range(identity, 0, 1),
			Owner = Guards.Owner(identity),
			Within = Guards.Within(identity, Workspace),
			Cooldown = Guards.Cooldown(1, { Key = identity }),
			Rate = Guards.Rate(1, 1, { Key = identity }),
			Budget = Guards.Budget(identity, 1),
			Unique = Guards.Unique(identity, 1),
			Increasing = Guards.Increasing(identity),
			Matches = Guards.Matches(identity, identity),
			OneOf = Guards.OneOf(identity, {}),
			LineOfSight = Guards.LineOfSight(identity),
			HitAt = Guards.HitAt(identity, identity, identity),
		}
		for name, guard in guards do
			local text = why(guard, player, nil, context(1, 0))
			expect({ name, type(text), string.sub(tostring(text), 1, #name + 2) }).toEqual({
				name,
				"string",
				`{name}: `,
			})
		end
	end)
end)

describe("how values are written in a text", function()
	it("numbers have at most two decimals and no trailing zeros", function()
		local guard = Guards.Range(identity, 0.5, 64)
		expect(why(guard, fakePlayer(), 70.1234)).toBe("Range: 70.12 is not in 0.5 to 64")
		expect(why(guard, fakePlayer(), 70.5)).toBe("Range: 70.5 is not in 0.5 to 64")
		expect(why(guard, fakePlayer(), -3)).toBe("Range: -3 is not in 0.5 to 64")
		-- Two decimals would leave nothing of a small number.
		expect(why(guard, fakePlayer(), -0.001)).toBe("Range: -0.001 is not in 0.5 to 64")
	end)

	it("a long string and one with control characters or broken UTF-8 are only described", function()
		local guard = Guards.OneOf(identity, {})
		expect(why(guard, fakePlayer(), string.rep("x", 500))).toBe("OneOf: a string of 500 bytes is not allowed")
		for _, text in { "a\nb", "a\255b" } do
			expect(why(guard, fakePlayer(), text)).toBe("OneOf: a string of 3 bytes is not allowed")
		end
	end)

	it("a table that only looks like a player is a table, and its fields cannot break the line", function()
		S.captureWarnings()
		local hit = Guards.HitAt(identity, function()
			return Vector3.zero
		end, function()
			return 1
		end)
		for _, name in S.each(nil, 5, "a\nb", {}) do
			local sent = { UserId = 1, Name = name, ClassName = "c\nd", Character = 5 }
			expect(why(Guards.OneOf(identity, {}), fakePlayer(), sent)).toBe("OneOf: a table is not allowed")
			local text = why(hit, fakePlayer(), sent, context(1, 0))
			expect(text).toContain(" is neither a character nor tracked")
			expect(string.find(text, "\n", 1, true)).toBeNil()
		end
	end)

	it("an Instance whose name is long or has control characters cannot break the line", function()
		local part_ = named("Part", "a\nb", Workspace)
		expect(string.find(why(Guards.Owner(identity), newPlayer(), part_), "\n", 1, true)).toBeNil()
	end)
end)

describe("an accepted event", function()
	it("carries no text, also when a branch of Any refused with one", function()
		local player = newPlayer()
		local range = Guards.Range(identity, 0, 10)
		local cases = {
			range,
			Guards.All(range),
			Guards.Any(Guards.Range(identity, 6, 10), range),
			Guards.Not(Guards.Range(identity, 6, 10)),
			Guards.Custom("Fine", range),
			Guards.All(Guards.Any(Guards.Range(identity, 6, 10), Guards.Cooldown(1)), range),
		}
		for i, guard in cases do
			local ok, text = guard(player, 5, context(1, 0))
			expect({ i, ok, text }).toEqual({ i, true })
		end
	end)
end)
