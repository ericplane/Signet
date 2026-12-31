--!nonstrict
-- Teleported must clear all position histories for the moved object. A failed
-- Raycast must refuse the claim.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local S = require(script.Parent.Support).new(Guards)

local describe, it = JestGlobals.describe, JestGlobals.it
JestGlobals.afterEach(S.Cleanup)
local expect = S.expect

describe("SignetGuards.Teleported", function()
	it("clears the histories of a character's separately tracked parts", function()
		local model = S.scratch("Model", Workspace)
		local root = S.part(Vector3.zero)
		root.Parent = model
		model.PrimaryPart = root
		local player = S.fakePlayer({ Character = model })
		local other = S.part(Vector3.zero)
		Guards.Track(model)
		Guards.Track(root)
		Guards.Track(other)
		Guards.Sample(1000)
		root.Position = Vector3.new(100, 0, 0)
		Guards.Teleported(player)
		Guards.Sample(1000.1)
		expect(Guards.PositionAt(model, 1000.05)).toBeNil()
		expect(Guards.PositionAt(root, 1000.05)).toBeNil()
		expect(Guards.PositionAt(other, 1000.05)).never.toBeNil()
		Guards.Untrack(model)
		Guards.Untrack(root)
		Guards.Untrack(other)
	end)

	it("clears a tracked model's history when given one of its parts", function()
		local npc = S.scratch("Model", Workspace)
		local root = S.part(Vector3.zero)
		root.Parent = npc
		npc.PrimaryPart = root
		Guards.Track(npc)
		Guards.Sample(6000)
		expect(Guards.PositionAt(npc, 6000)).never.toBeNil()
		Guards.Teleported(root)
		expect(Guards.PositionAt(npc, 6000)).toBeNil()
		Guards.Untrack(npc)
	end)

	it("names a target that is not a Player, Model or BasePart", function()
		for _, bad in { "bad", 123, true } do
			local moved, why = pcall(Guards.Teleported, bad :: any)
			expect(moved).toBe(false)
			expect(tostring(why)).toContain("SignetGuards.Teleported: target must be a Player, Model or BasePart")
		end
	end)
end)

describe("SignetGuards.LineOfSight with a Raycast of the game's own", function()
	local function sight(raycast)
		return Guards.LineOfSight(function()
			return Vector3.new(10, 0, 0)
		end, {
			From = function()
				return Vector3.zero
			end,
			Raycast = raycast,
		})
	end

	it("fails closed, under Guards.Not too, on a hit with no finite position", function()
		local player = S.fakePlayer()
		S.captureWarnings()
		local guard = sight(function()
			return { Position = Vector3.new(0 / 0, 0, 0), Instance = Workspace } :: any
		end)
		expect(guard(player, nil)).toBe(false)
		expect(Guards.Not(guard)(player, nil)).toBe(false)
	end)

	it("fails closed on a result that is not a RaycastResult", function()
		local player = S.fakePlayer()
		local warnings = S.captureWarnings()
		local guard = sight(function()
			return 123 :: any
		end)
		expect(guard(player, nil)).toBe(false)
		expect(Guards.Not(guard)(player, nil)).toBe(false)
		expect(S.count(warnings, "expected a RaycastResult or nil, got number") > 0).toBe(true)
	end)

	it("still passes a clear line and a hit on the target", function()
		local player = S.fakePlayer()
		expect(sight(function()
			return nil
		end)(player, nil)).toBe(true)
		expect(sight(function()
			return { Position = Vector3.new(10, 0, 0), Instance = Workspace } :: any
		end)(player, nil)).toBe(true)
	end)
end)
