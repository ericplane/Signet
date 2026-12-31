--!nonstrict
-- A limit is a number or a function that is asked for every event.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect
local fakePlayer, character, part, context, identity = S.fakePlayer, S.character, S.part, S.context, S.identity

local function one()
	return 1
end
local function whenOf(_, data)
	return data.When
end

-- Every limit that has to be a number >= 0, in a guard that passes with a limit of 5.
local LIMITS: { { any } } = {
	{
		"Cooldown",
		"seconds",
		function(limit)
			return Guards.Cooldown(limit)
		end,
	},
	{
		"Distance",
		"maxStuds",
		function(limit)
			return Guards.Distance(function()
				return Vector3.zero
			end, limit)
		end,
	},
	{
		"MaxSpeed",
		"studsPerSecond",
		function(limit)
			return Guards.MaxSpeed(function()
				return Vector3.zero
			end, limit)
		end,
	},
	{
		"Rate",
		"count",
		function(limit)
			return Guards.Rate(limit, 1)
		end,
	},
	{
		"Rate",
		"seconds",
		function(limit)
			return Guards.Rate(1, limit)
		end,
	},
	{
		"Budget",
		"perSecond",
		function(limit)
			return Guards.Budget(one, limit)
		end,
	},
	{
		"Budget",
		"Burst",
		function(limit)
			return Guards.Budget(one, 1, { Burst = limit })
		end,
	},
	{
		"Unique",
		"seconds",
		function(limit)
			return Guards.Unique(one, limit)
		end,
	},
	{
		"Increasing",
		"MaxStep",
		function(limit)
			return Guards.Increasing(one, { MaxStep = limit })
		end,
	},
	{
		"Matches",
		"tolerance",
		function(limit)
			return Guards.Matches(one, one, limit)
		end,
	},
	{
		"HitAt",
		"Radius",
		function(limit)
			return Guards.HitAt(function(_, data)
				return data.Target
			end, function()
				return Vector3.zero
			end, whenOf, { Radius = limit })
		end,
	},
}

local function newPlayer()
	return fakePlayer({ Character = character(Vector3.zero) })
end

local epoch = 20000
local function payload()
	epoch += 10
	local target = part(Vector3.zero)
	Guards.Track(target)
	Guards.Sample(epoch)
	return { Target = target, When = epoch }, context(epoch, 0)
end

describe("a limit given as a function", function()
	it("receives the player and the event, like a getter", function()
		for _, case in LIMITS do
			local seen
			local guard = case[3](function(...)
				seen = table.pack(...)
				return 5
			end)
			local player = newPlayer()
			local data, ctx = payload()
			expect({ case[1], case[2], (guard(player, data, ctx)) }).toEqual({ case[1], case[2], true })
			expect(seen[1]).toBe(player)
			expect(seen[2]).toBe(data)
			expect(seen[3]).toBe(ctx)
		end
	end)

	it("receives every argument of a tuple face", function()
		local seen
		local guard = Guards.Range(
			function(_, _, speed)
				return speed
			end,
			0,
			function(...)
				seen = { select(2, ...) }
				return 16
			end
		)
		expect(guard(fakePlayer(), "to", 12)).toBe(true)
		expect(seen).toEqual({ "to", 12 })
	end)

	it("refuses nil, NaN and a negative number, under Not too, and says which limit it was", function()
		for _, case in LIMITS do
			for _, bad in S.each(nil, 0 / 0, -1) do
				local guard = case[3](function()
					return bad
				end)
				local player = newPlayer()
				local data, ctx = payload()
				local label = `{case[1]} {case[2]} {tostring(bad)}`
				local ok, text = guard(player, data, ctx)
				expect({ label, ok, (Guards.Not(guard)(player, data, ctx)) }).toEqual({ label, false, false })
				expect(text).toContain(`{case[1]}: `)
				expect(text).toContain(`{case[2]} is `)
				expect(text).toContain("not a number >= 0")
			end
		end
	end)

	it("refuses what is no number at all", function()
		for _, case in LIMITS do
			local guard = case[3](function()
				return "5"
			end)
			local data, ctx = payload()
			local label = `{case[1]} {case[2]}`
			expect({ label, (Guards.Not(guard)(newPlayer(), data, ctx)) }).toEqual({ label, false })
		end
	end)

	it("refuses when it raises, under Not too, and warns once", function()
		for _, case in LIMITS do
			local warned = S.captureWarnings()
			local guard = case[3](function()
				error("no weapon")
			end)
			local player = newPlayer()
			local data, ctx = payload()
			local label = `{case[1]} {case[2]}`
			local ok, text = guard(player, data, ctx)
			expect({ label, ok, (Guards.Not(guard)(player, data, ctx)) }).toEqual({ label, false, false })
			expect(text).toContain(`{case[2]} raised (`)
			expect(text).toContain("no weapon")
			expect({ label, #warned }).toEqual({ label, 1 })
			expect(warned[1]).toContain(`{case[2]} raised (`)
			S.Cleanup()
		end
	end)

	it("uses up nothing while it cannot be read", function()
		local limit: number? = nil
		local cooldown = Guards.Cooldown(function()
			return limit
		end)
		local player = fakePlayer()
		expect(cooldown(player, nil, context(1, 0))).toBe(false)
		limit = 5
		expect(cooldown(player, nil, context(1, 0))).toBe(true)
		expect(cooldown(player, nil, context(2, 0))).toBe(false)
	end)
end)

describe("limits that depend on the event", function()
	it("Cooldown: each accepted event sets the wait after it", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(function(_, weapon)
			return if weapon == "Sniper" then 1.5 else 0.3
		end)
		expect(guard(player, "Sniper", context(10, 0))).toBe(true)
		expect(guard(player, "Pistol", context(10.5, 0))).toBe(false)
		expect(guard(player, "Pistol", context(11.41, 0))).toBe(true)
		-- The early shot was due at 11.5, so the next is due at 11.8.
		expect(guard(player, "Pistol", context(11.69, 0))).toBe(false)
		expect(guard(player, "Pistol", context(11.71, 0))).toBe(true)
	end)

	it("Cooldown: 0 never makes a player wait, math.huge never ends", function()
		local player = fakePlayer()
		local none = Guards.Cooldown(function()
			return 0
		end)
		local forever = Guards.Cooldown(function()
			return math.huge
		end)
		for _ = 1, 3 do
			expect(none(player, nil, context(10, 0))).toBe(true)
		end
		expect(forever(player, nil, context(10, 0))).toBe(true)
		expect(forever(player, nil, context(1e9, 0))).toBe(false)
	end)

	it("Distance: 0 leaves the Slack, math.huge allows any distance", function()
		local player = newPlayer()
		local reach = 0
		local guard = Guards.Distance(identity, function()
			return reach
		end)
		expect(guard(player, Vector3.new(1.9, 0, 0))).toBe(true)
		expect(guard(player, Vector3.new(2.1, 0, 0))).toBe(false)
		reach = 50
		expect(guard(player, Vector3.new(51.9, 0, 0))).toBe(true)
		expect(guard(player, Vector3.new(52.1, 0, 0))).toBe(false)
		reach = math.huge
		expect(guard(player, Vector3.new(1e6, 0, 0))).toBe(true)
		expect(guard(player, nil)).toBe(false)
	end)

	it("MaxSpeed: 0 leaves the Slack, math.huge allows any jump, also two at one moment", function()
		local player = newPlayer()
		local speed = 0
		local guard = Guards.MaxSpeed(identity, function()
			return speed
		end)
		expect(guard(player, Vector3.new(2.1, 0, 0), context(10, 0))).toBe(false)
		expect(guard(player, Vector3.new(1.9, 0, 0), context(10, 0))).toBe(true)
		speed = math.huge
		expect(guard(player, Vector3.new(5000, 0, 0), context(10, 0))).toBe(true)
		expect(guard(player, Vector3.new(-5000, 0, 0), context(10, 0))).toBe(true)
		expect(guard(newPlayer(), Vector3.new(5000, 0, 0), context(10, 0))).toBe(true)
	end)

	it("Range: both ends may be negative or infinite, but not nil or NaN", function()
		local player = fakePlayer()
		local low, high = -5, 5
		local guard = Guards.Range(identity, function()
			return low
		end, function()
			return high
		end)
		expect(guard(player, -5)).toBe(true)
		expect(guard(player, -5.1)).toBe(false)
		expect(guard(player, 5.1)).toBe(false)
		low, high = -math.huge, math.huge
		expect(guard(player, -1e300)).toBe(true)
		expect(guard(player, 1e300)).toBe(true)
		for _, bad in S.each(nil, 0 / 0) do
			low = bad
			expect(guard(player, 0)).toBe(false)
			expect(Guards.Not(guard)(player, 0)).toBe(false)
			expect(S.why(guard, player, 0)).toContain("Range: min is ")
		end
	end)

	it("Rate: the count may change between events", function()
		local player = fakePlayer()
		local count = 2
		local guard = Guards.Rate(function()
			return count
		end, 1)
		expect(guard(player, nil, context(10, 0))).toBe(true)
		expect(guard(player, nil, context(10.1, 0))).toBe(true)
		expect(guard(player, nil, context(10.2, 0))).toBe(false)
		count = 3
		expect(guard(player, nil, context(10.3, 0))).toBe(true)
		count = 1
		-- The window still holds 10.3.
		expect(guard(player, nil, context(11.25, 0))).toBe(false)
		expect(guard(player, nil, context(11.35, 0))).toBe(true)
	end)

	it("Rate: a count that grows keeps the events it has already seen", function()
		local player = fakePlayer()
		local count = 2
		local guard = Guards.Rate(function()
			return count
		end, 10)
		expect(guard(player, nil, context(1, 0))).toBe(true)
		expect(guard(player, nil, context(2, 0))).toBe(true)
		expect(guard(player, nil, context(3, 0))).toBe(false)
		count = 40
		for i = 0, 37 do
			expect({ i, (guard(player, nil, context(3 + i / 10, 0))) }).toEqual({ i, true })
		end
		expect(guard(player, nil, context(6.8, 0))).toBe(false)
		-- The events of 1 s, 2 s and 3 s leave the window one after another.
		for _, second in { 11, 12, 13 } do
			expect(guard(player, nil, context(second, 0))).toBe(true)
			expect(guard(player, nil, context(second + 0.05, 0))).toBe(false)
		end
	end)

	it("Rate: 2.9 events are 2", function()
		local player = fakePlayer()
		local guard = Guards.Rate(function()
			return 2.9
		end, 1)
		expect(guard(player, nil, context(10, 0))).toBe(true)
		expect(guard(player, nil, context(10, 0))).toBe(true)
		expect(guard(player, nil, context(10, 0))).toBe(false)
	end)

	it("Rate: a count of 0 refuses all, math.huge refuses none", function()
		local player = fakePlayer()
		local none = Guards.Rate(function()
			return 0
		end, 1)
		local all = Guards.Rate(function()
			return math.huge
		end, 1)
		expect(none(player, nil, context(10, 0))).toBe(false)
		expect(none(player, nil, context(99, 0))).toBe(false)
		for _ = 1, 300 do
			expect(all(player, nil, context(10, 0))).toBe(true)
		end
	end)

	it("Rate: a window of 0 s never fills, one of math.huge never ends", function()
		local player = fakePlayer()
		local none = Guards.Rate(1, function()
			return 0
		end)
		local session = Guards.Rate(1, function()
			return math.huge
		end)
		expect(none(player, nil, context(10, 0))).toBe(true)
		expect(none(player, nil, context(10.1, 0))).toBe(true)
		expect(session(player, nil, context(10, 0))).toBe(true)
		expect(session(player, nil, context(1e9, 0))).toBe(false)
	end)

	it("Budget: 0 a second never refills, math.huge always fits", function()
		local player = fakePlayer()
		local still = Guards.Budget(identity, function()
			return 0
		end, { Burst = 5 })
		expect(still(player, 5, context(10, 0))).toBe(true)
		expect(still(player, 1, context(1e6, 0))).toBe(false)
		local free = Guards.Budget(identity, function()
			return math.huge
		end)
		for _ = 1, 3 do
			expect(free(player, 1e6, context(10, 0))).toBe(true)
		end
	end)

	it("Budget: a Burst of 0 fits free events only, math.huge fits any", function()
		local player = fakePlayer()
		local burst = 0
		local guard = Guards.Budget(identity, 10, {
			Burst = function()
				return burst
			end,
		})
		expect(guard(player, 0, context(10, 0))).toBe(true)
		expect(guard(player, 1, context(20, 0))).toBe(false)
		burst = math.huge
		expect(guard(fakePlayer(), 1e6, context(20, 0))).toBe(true)
	end)

	it("Unique: 0 s lets every key through again, math.huge keeps it for the session", function()
		local player = fakePlayer()
		local none = Guards.Unique(identity, function()
			return 0
		end)
		local session = Guards.Unique(identity, function()
			return math.huge
		end)
		expect(none(player, "a", context(10, 0))).toBe(true)
		expect(none(player, "a", context(10, 0))).toBe(true)
		expect(session(player, "a", context(10, 0))).toBe(true)
		expect(session(player, "a", context(1e9, 0))).toBe(false)
	end)

	it("Increasing: a MaxStep of 0 lets nothing advance, math.huge any step", function()
		local player = fakePlayer()
		local step = 0
		local guard = Guards.Increasing(identity, {
			MaxStep = function()
				return step
			end,
		})
		expect(guard(player, 1)).toBe(false)
		step = 2
		expect(guard(player, 2)).toBe(true)
		expect(guard(player, 5)).toBe(false)
		step = math.huge
		expect(guard(player, 1e9)).toBe(true)
	end)

	it("Matches: a tolerance of 0 is exact, math.huge accepts any number", function()
		local player = fakePlayer()
		local tolerance = 0
		local guard = Guards.Matches(identity, function()
			return 10
		end, function()
			return tolerance
		end)
		expect(guard(player, 10)).toBe(true)
		expect(guard(player, 10.1)).toBe(false)
		tolerance = math.huge
		expect(guard(player, -1e9)).toBe(true)
		expect(guard(player, 0 / 0)).toBe(false)
	end)

	it("HitAt: the Radius may depend on the target", function()
		local data, ctx = payload()
		local radius = 0
		local guard = Guards.HitAt(
			function(_, shot)
				return shot.Target
			end,
			function(_, shot)
				return shot.At
			end,
			whenOf,
			{
				Radius = function()
					return radius
				end,
			}
		)
		local player = fakePlayer()
		-- Slack adds 1 stud.
		data.At = Vector3.new(0.9, 0, 0)
		expect(guard(player, data, ctx)).toBe(true)
		data.At = Vector3.new(5, 0, 0)
		expect(guard(player, data, ctx)).toBe(false)
		radius = 4.5
		expect(guard(player, data, ctx)).toBe(true)
		data.At = Vector3.new(1e5, 0, 0)
		expect(guard(player, data, ctx)).toBe(false)
		radius = math.huge
		expect(guard(player, data, ctx)).toBe(true)
	end)
end)

describe("SignetGuards.Budget's Burst", function()
	it("is perSecond by default, but at least 1, so a slow budget can fit a cost of 1", function()
		local player = fakePlayer()
		-- 10 a minute: one is there at once and the next after 6 s.
		local slow = Guards.Budget(one, 10 / 60)
		expect(slow(player, nil, context(10, 0))).toBe(true)
		expect(slow(player, nil, context(15.9, 0))).toBe(false)
		expect(slow(player, nil, context(16.1, 0))).toBe(true)
		local fast = Guards.Budget(identity, 20)
		expect(fast(player, 21, context(10, 0))).toBe(false)
		expect(fast(player, 20, context(10, 0))).toBe(true)
	end)

	it("follows a perSecond given as a function", function()
		local player = fakePlayer()
		local guard = Guards.Budget(identity, function()
			return 0.5
		end)
		expect(guard(player, 1.1, context(10, 0))).toBe(false)
		expect(guard(player, 1, context(10, 0))).toBe(true)
		expect(guard(player, 1, context(11.9, 0))).toBe(false)
		expect(guard(player, 1, context(12.1, 0))).toBe(true)
	end)
end)

describe("SignetGuards.Increasing's Start", function()
	it("is 0 when MaxStep is set: the first event cannot skip ahead", function()
		local player = fakePlayer()
		local checkpoint = Guards.Increasing(identity, { MaxStep = 1 })
		expect(checkpoint(player, 100)).toBe(false)
		expect(checkpoint(player, 0)).toBe(false)
		expect(checkpoint(player, 1)).toBe(true)
		expect(checkpoint(player, 2)).toBe(true)
	end)

	it("lets any first value pass without MaxStep and Start", function()
		local guard = Guards.Increasing(identity)
		expect(guard(fakePlayer(), -500)).toBe(true)
		expect(guard(fakePlayer(), 0)).toBe(true)
		expect(guard(fakePlayer(), 1e9)).toBe(true)
	end)

	it("-1 suits a counter that begins at 0", function()
		local player = fakePlayer()
		local guard = Guards.Increasing(identity, { MaxStep = 1, Start = -1 })
		expect(guard(player, 1)).toBe(false)
		expect(guard(player, 0)).toBe(true)
		expect(guard(player, 1)).toBe(true)
	end)

	it("counts without MaxStep too", function()
		local player = fakePlayer()
		local guard = Guards.Increasing(identity, { Start = 10 })
		expect(guard(player, 10)).toBe(false)
		expect(guard(player, 5000)).toBe(true)
	end)

	it("may be a function, such as a saved checkpoint, and counts for the first event only", function()
		local saved = 7
		local player = fakePlayer()
		local guard = Guards.Increasing(identity, {
			MaxStep = 1,
			Start = function(p)
				return if p == player then saved else -3
			end,
		})
		expect(guard(player, 9)).toBe(false)
		expect(guard(player, 8)).toBe(true)
		saved = 100
		expect(guard(player, 9)).toBe(true)
		expect(guard(fakePlayer(), -2)).toBe(true)
	end)

	it("applies to every key", function()
		local player = fakePlayer()
		local guard = Guards.Increasing(function(_, data)
			return data.n
		end, {
			MaxStep = 1,
			Key = function(_, data)
				return data.id
			end,
		})
		expect(guard(player, { id = "pistol", n = 1 })).toBe(true)
		expect(guard(player, { id = "rifle", n = 2 })).toBe(false)
		expect(guard(player, { id = "rifle", n = 1 })).toBe(true)
	end)

	it("refuses a Start that is nil, NaN or raises, under Not too", function()
		S.captureWarnings()
		local answers: { () -> any } = {
			function()
				return nil
			end,
			function()
				return 0 / 0
			end,
			function()
				error("no save yet")
			end,
		}
		for _, start in answers do
			local guard = Guards.Increasing(identity, { Start = start })
			expect(guard(fakePlayer(), 1)).toBe(false)
			expect(Guards.Not(guard)(fakePlayer(), 1)).toBe(false)
		end
	end)
end)
