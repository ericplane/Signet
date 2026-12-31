--!nonstrict
-- Where LineOfSight's ray starts and ends, what it passes through and what counts as
-- having reached the target.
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
local fakePlayer, scratch, character, part, identity = S.fakePlayer, S.scratch, S.character, S.part, S.identity

local AHEAD = Vector3.new(10, 0, 0)

-- Records the ray and answers that nothing is in the way.
local function spy()
	local calls = {}
	return function(...)
		table.insert(calls, table.pack(...))
		return nil
	end, calls
end

-- Stands in for Workspace:Raycast with the parts on the ray's way, nearest first, and
-- honours the params the guard passes.
local function scene(parts: { BasePart })
	local seen = {}
	rawset(Workspace, "Raycast", function(_, _, _, params)
		table.insert(seen, params)
		for _, candidate in parts do
			local skipped = params.RespectCanCollide and not candidate.CanCollide
			for _, excluded in params.FilterDescendantsInstances do
				skipped = skipped or candidate == excluded or candidate:IsDescendantOf(excluded)
			end
			if not skipped then
				return { Instance = candidate, Position = candidate.Position }
			end
		end
		return nil
	end)
	S.Defer(function()
		rawset(Workspace, "Raycast", nil)
	end)
	return seen
end

-- A character of a root and an arm. The arm is farther from the origin.
local function enemy(): (Model, BasePart, BasePart)
	local model = character(Vector3.new(20, 0, 0), 16)
	local arm = part(Vector3.new(25, 0, 0))
	arm.Name = "Arm"
	arm.Parent = model
	return model, model:FindFirstChild("HumanoidRootPart"), arm
end

local function shooter()
	return fakePlayer({ Character = character(Vector3.zero) })
end

describe("SignetGuards.LineOfSight's start", function()
	it("is the player's Head", function()
		local raycast, calls = spy()
		local player = fakePlayer({ Character = S.headed(Vector3.new(0, 3, 0), Vector3.new(0, 5, 0)) })
		expect(Guards.LineOfSight(identity, { Raycast = raycast })(player, AHEAD)).toBe(true)
		expect(calls[1][1]).toEqual(Vector3.new(0, 5, 0))
		expect(calls[1][2]).toEqual(Vector3.new(10, -5, 0))
	end)

	it("is Configure's PlayerPosition when that is set, and the guard's own From before it", function()
		S.configure({
			PlayerPosition = function()
				return Vector3.new(0, 7, 0)
			end,
		})
		local raycast, calls = spy()
		local player = fakePlayer({ Character = S.headed(Vector3.new(0, 3, 0), Vector3.new(0, 5, 0)) })
		expect(Guards.LineOfSight(identity, { Raycast = raycast })(player, AHEAD)).toBe(true)
		expect(Guards.LineOfSight(identity, {
			Raycast = raycast,
			From = function()
				return Vector3.new(0, 9, 0)
			end,
		})(player, AHEAD)).toBe(true)
		expect(calls[1][1]).toEqual(Vector3.new(0, 7, 0))
		expect(calls[2][1]).toEqual(Vector3.new(0, 9, 0))
	end)
end)

describe("SignetGuards.LineOfSight's end", function()
	it("is the nearest point of a part", function()
		local raycast, calls = spy()
		local wall = part(Vector3.new(20, 0, -10), Vector3.new(38, 10, 1))
		expect(Guards.LineOfSight(identity, { Raycast = raycast })(shooter(), wall)).toBe(true)
		-- The wall begins at x = 1 and its near face lies at z = -9.5.
		expect(calls[1][2]).toEqual(Vector3.new(1, 0, -9.5))
	end)

	it("is a character's root", function()
		local raycast, calls = spy()
		local target = S.headed(Vector3.new(20, 0, 0), Vector3.new(20, 2, 0))
		expect(Guards.LineOfSight(identity, { Raycast = raycast })(shooter(), target)).toBe(true)
		expect(calls[1][2]).toEqual(Vector3.new(20, 0, 0))
	end)
end)

describe("SignetGuards.LineOfSight's Raycast option", function()
	it("gets the origin, the direction, the player and the target's body", function()
		local raycast, calls = spy()
		local guard = Guards.LineOfSight(identity, { Raycast = raycast })
		local player = shooter()
		local crate = part(Vector3.new(10, 0, 0))
		expect(guard(player, crate)).toBe(true)
		expect(calls[1][3]).toBe(player)
		expect(calls[1][4]).toBe(crate)
		-- A point has no body.
		expect(guard(player, AHEAD)).toBe(true)
		expect(calls[2][4]).toBeNil()
	end)

	itLune("gets the whole character for a limb and for a Player", function()
		local raycast, calls = spy()
		local guard = Guards.LineOfSight(identity, { Raycast = raycast })
		local model, _, arm = enemy()
		local victim = TestHost.AddPlayer({ UserId = 7721, Ping = 0 })
		S.Defer(function()
			TestHost.RemovePlayer(victim)
		end)
		victim.Character = model
		for i, target in { arm, victim, model } :: { any } do
			expect(guard(shooter(), target)).toBe(true)
			expect(calls[i][4]).toBe(model)
		end
	end)

	it("gets the tracked model for one of its parts", function()
		local raycast, calls = spy()
		local tank = scratch("Model", Workspace)
		local turret = part(Vector3.new(20, 0, 0))
		turret.Parent = tank
		tank.PrimaryPart = turret
		Guards.Track(tank)
		expect(Guards.LineOfSight(identity, { Raycast = raycast })(shooter(), turret)).toBe(true)
		expect(calls[1][4]).toBe(tank)
		Guards.Untrack(tank)
	end)

	it("gets the whole character for a limb that is tracked on its own", function()
		local raycast, calls = spy()
		local model, _, arm = enemy()
		Guards.Track(arm)
		expect(Guards.LineOfSight(identity, { Raycast = raycast })(shooter(), arm)).toBe(true)
		expect(calls[1][4]).toBe(model)
		Guards.Untrack(arm)
	end)

	itLune("counts a hit on any part of the target's body as reached", function()
		local model, root, arm = enemy()
		local victim = TestHost.AddPlayer({ UserId = 7722, Ping = 0 })
		S.Defer(function()
			TestHost.RemovePlayer(victim)
		end)
		victim.Character = model
		local hit: any = { Instance = root, Position = root.Position }
		local guard = Guards.LineOfSight(identity, {
			Raycast = function()
				return hit
			end,
		})
		expect(guard(shooter(), arm)).toBe(true)
		local wall = part(Vector3.new(5, 0, 0))
		hit = { Instance = wall, Position = wall.Position }
		expect(guard(shooter(), arm)).toBe(false)
	end)
end)

describe("SignetGuards.LineOfSight's own ray", function()
	itLune("ignores water and parts that do not collide", function()
		local trigger, wall = part(Vector3.new(5, 0, 0)), part(Vector3.new(6, 0, 0))
		trigger.CanCollide = false
		local seen = scene({ trigger })
		local guard = Guards.LineOfSight(identity)
		expect(guard(shooter(), AHEAD)).toBe(true)
		expect(seen[1].IgnoreWater).toBe(true)
		expect(seen[1].RespectCanCollide).toBe(true)
		scene({ trigger, wall })
		expect(guard(shooter(), AHEAD)).toBe(false)
	end)

	itLune("is not stopped by the target's own torso or by what it wears", function()
		local model, root, arm = enemy()
		local hat = scratch("Accessory", model)
		local handle = part(Vector3.new(18, 0, 0))
		handle.Parent = hat
		local victim = TestHost.AddPlayer({ UserId = 7723, Ping = 0 })
		S.Defer(function()
			TestHost.RemovePlayer(victim)
		end)
		victim.Character = model
		scene({ handle, root, arm })
		expect(Guards.LineOfSight(identity)(shooter(), arm)).toBe(true)
	end)

	itLune("is stopped by a wall between the target's torso and the limb claimed", function()
		local _, root, arm = enemy()
		scene({ root, part(Vector3.new(21, 0, 0)), arm })
		expect(Guards.LineOfSight(identity)(shooter(), arm)).toBe(false)
	end)

	itLune("is stopped by another player and by an invisible wall that collides", function()
		local _, _, arm = enemy()
		local bystander = character(Vector3.new(8, 0, 0))
		local barrier = part(Vector3.new(8, 0, 0))
		barrier.Transparency = 1
		for _, blocker in { bystander:FindFirstChild("HumanoidRootPart"), barrier } do
			scene({ blocker, arm })
			expect(Guards.LineOfSight(identity)(shooter(), arm)).toBe(false)
		end
	end)
end)
