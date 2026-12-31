--!nonstrict
-- If a Guard's callback raises, even Not must refuse the event. The warning names the
-- callback and appears only once.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect

local function boom()
	error("boom")
end
local function zero()
	return Vector3.zero
end
local function now()
	return workspace:GetServerTimeNow()
end

local CASES: { { any } } = {
	{ "Distance", "getTarget", Guards.Distance(boom, 8) },
	{ "Distance", "options.From", Guards.Distance(zero, 8, { From = boom }) },
	{ "MaxSpeed", "getPosition", Guards.MaxSpeed(boom, 16) },
	{ "Range", "getValue", Guards.Range(boom, 0, 1) },
	{ "Owner", "getInstance", Guards.Owner(boom) },
	{
		"Owner",
		"options.OwnerOf",
		Guards.Owner(function()
			return workspace
		end, { OwnerOf = boom }),
	},
	{ "Within", "getInstance", Guards.Within(boom, workspace) },
	{
		"Within",
		"container",
		Guards.Within(function()
			return workspace
		end, boom),
	},
	{ "Budget", "getCost", Guards.Budget(boom, 5) },
	{ "Unique", "getKey", Guards.Unique(boom, 5) },
	{ "Increasing", "getValue", Guards.Increasing(boom) },
	{ "Matches", "getClaim", Guards.Matches(boom, zero) },
	{ "Matches", "getTruth", Guards.Matches(zero, boom) },
	{ "OneOf", "getValue", Guards.OneOf(boom, { A = true }) },
	{ "LineOfSight", "getTarget", Guards.LineOfSight(boom, { From = zero }) },
	{ "LineOfSight", "Raycast", Guards.LineOfSight(zero, { From = zero, Raycast = boom }) },
	{ "HitAt", "getTarget", Guards.HitAt(boom, zero, now) },
	{ "HitAt", "getPoint", Guards.HitAt(zero, boom, now) },
	{ "HitAt", "getStamp", Guards.HitAt(zero, zero, boom) },
	{ 'Custom("mine")', "check", Guards.Custom("mine", boom) },
}

describe("SignetGuards: a function of the game that raises", function()
	it("refuses the event, inverted too, and says once which function it was", function()
		local warned = S.captureWarnings()
		local player = S.fakePlayer({ Character = S.character(Vector3.zero) })
		for i, case in CASES do
			local guard, label = case[3], `{case[1]} {case[2]}`
			for _, asked in
				{ guard, Guards.Not(guard), Guards.All(guard), Guards.Any(guard), Guards.Not(Guards.All(guard)) }
			do
				expect({ label, (asked(player, { x = 1 }, S.context(100, 0))) }).toEqual({ label, false })
			end
			local text = S.why(guard, player, { x = 1 }, S.context(100, 0))
			expect(text).toContain("raised (")
			expect(text).toContain("boom")
			expect(#warned).toBe(i)
			expect(warned[i]).toContain(`SignetGuards.{case[1]}: {case[2]} raised (`)
			expect(warned[i]).toContain("boom")
		end
	end)

	it("judges a RaycastResult of the engine as one the game's own Raycast hands back", function()
		local player = S.fakePlayer({ Character = S.character(Vector3.zero) })
		local wall = S.part(Vector3.new(5, 0, 0))
		local answer: any
		local guard = Guards.LineOfSight(function()
			return Vector3.new(10, 0, 0)
		end, {
			From = zero,
			Raycast = function()
				return answer
			end,
		})
		expect(guard(player, nil)).toBe(true)
		answer = { Instance = wall, Position = Vector3.new(4.5, 0, 0) }
		expect(guard(player, nil)).toBe(false)
		answer = { Instance = wall, Position = Vector3.new(10, 0, 0) }
		expect(guard(player, nil)).toBe(true)
		local warned = S.captureWarnings()
		answer = { Position = Vector3.new(10, 0, 0) }
		expect(guard(player, nil)).toBe(false)
		expect(#warned).toBe(1)
	end)
end)
