--!nonstrict
-- Slack is a distance in studs. Squaring the default of 1 hides a units error, so test
-- distances on both sides of 1 stud.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect
local fakePlayer, character, part, identity = S.fakePlayer, S.character, S.part, S.identity

describe("SignetGuards.LineOfSight Slack", function()
	it("is measured in studs above and below one stud", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local wall = part(Vector3.new(5, 0, 0))
		local target = Vector3.new(10, 0, 0)
		local at = 0
		local function raycast()
			return { Instance = wall, Position = Vector3.new(at, 0, 0) }
		end
		local wide = Guards.LineOfSight(identity, { Raycast = raycast, Slack = 3 })
		-- The ray stops 2 studs short of the target.
		at = 8
		expect(wide(player, target)).toBe(true)
		at = 6.9
		expect(wide(player, target)).toBe(false)
		local narrow = Guards.LineOfSight(identity, { Raycast = raycast, Slack = 0.5 })
		-- The ray stops 0.6 studs short of the target.
		at = 9.4
		expect(narrow(player, target)).toBe(false)
		at = 9.6
		expect(narrow(player, target)).toBe(true)
	end)
end)
