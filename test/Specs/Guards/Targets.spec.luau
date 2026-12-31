--!nonstrict
-- What a target may be and where it is measured, and who owns an Instance.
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

local function realPlayer(userId: number, model: Model?)
	local player = TestHost.AddPlayer({ UserId = userId, Ping = 0 })
	S.Defer(function()
		TestHost.RemovePlayer(player)
	end)
	player.Character = model
	return player
end

describe("SignetGuards.Distance's targets", function()
	it("measures a part at the nearest point of its box", function()
		local wall = part(Vector3.new(20, 0, 0), Vector3.new(38, 10, 1))
		local beside = fakePlayer({ Character = character(Vector3.new(20, 0, 10)) })
		local reach = { Slack = 0 }
		expect(Guards.Distance(identity, 9.6, reach)(beside, wall)).toBe(true)
		expect(Guards.Distance(identity, 9.4, reach)(beside, wall)).toBe(false)
		-- The corner at (1, 5, 0.5) is 3 studs along x and 4 along y from here.
		local offCorner = fakePlayer({ Character = character(Vector3.new(-2, 9, 0.5)) })
		expect(Guards.Distance(identity, 5.1, reach)(offCorner, wall)).toBe(true)
		expect(Guards.Distance(identity, 4.9, reach)(offCorner, wall)).toBe(false)
	end)

	it("a player inside the box is at no distance", function()
		local zone = part(Vector3.zero, Vector3.new(40, 40, 40))
		local player = fakePlayer({ Character = character(Vector3.new(10, 5, -15)) })
		expect(Guards.Distance(identity, 0, { Slack = 0 })(player, zone)).toBe(true)
	end)

	it("follows a part's rotation", function()
		-- 20 studs long and turned by 90 degrees, so it reaches from z = -10 to z = 10.
		local beam = part(Vector3.zero, Vector3.new(20, 1, 1))
		beam.CFrame = CFrame.Angles(0, math.pi / 2, 0)
		local guard = Guards.Distance(identity, 6, { Slack = 0 })
		expect(guard(fakePlayer({ Character = character(Vector3.new(0, 0, 15)) }), beam)).toBe(true)
		expect(guard(fakePlayer({ Character = character(Vector3.new(15, 0, 0)) }), beam)).toBe(false)
	end)

	it("measures an R6 character at its root although its PrimaryPart is the Head", function()
		local target = S.headed(Vector3.new(10, 0, 0), Vector3.new(10, 40, 0))
		local player = fakePlayer({ Character = character(Vector3.zero) })
		expect(Guards.Distance(identity, 8)(player, target)).toBe(true)
	end)

	it("measures any other Model at its pivot", function()
		local crate = scratch("Model", Workspace)
		local lid = part(Vector3.new(0, 9, 0), Vector3.new(30, 1, 30))
		lid.Parent = crate
		crate.PrimaryPart = lid
		local player = fakePlayer({ Character = character(Vector3.zero) })
		expect(Guards.Distance(identity, 7.1)(player, crate)).toBe(true)
		expect(Guards.Distance(identity, 6.9)(player, crate)).toBe(false)
	end)

	itLune("takes a Player and measures their root", function()
		local other = realPlayer(7711, S.headed(Vector3.new(10, 0, 0), Vector3.new(10, 40, 0)))
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local guard = Guards.Distance(identity, 8)
		expect(guard(player, other)).toBe(true)
		other.Character.HumanoidRootPart.Position = Vector3.new(10.5, 0, 0)
		expect(guard(player, other)).toBe(false)
		-- A Player without a character has no position.
		other.Character = nil
		expect(guard(player, other)).toBe(false)
		expect(Guards.Not(guard)(player, other)).toBe(false)
	end)

	itLune("measures a Player, but not a character, at Configure's PlayerPosition", function()
		local model = character(Vector3.new(500, 0, 0))
		local other = realPlayer(7712, model)
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local positions = { [other] = Vector3.new(5, 0, 0), [player] = Vector3.zero }
		S.configure({
			PlayerPosition = function(p)
				return positions[p]
			end,
		})
		local guard = Guards.Distance(identity, 8)
		expect(guard(player, other)).toBe(true)
		expect(guard(player, model)).toBe(false)
	end)

	itLune("adds the round trip at the target's WalkSpeed when they run faster than the player", function()
		local runner = character(Vector3.zero, 32)
		local arm = part(Vector3.zero, Vector3.one)
		arm.Parent = runner
		local player = fakePlayer({ Character = character(Vector3.zero, 20), Ping = 0.2 })
		local guard = Guards.Distance(identity, 8)
		-- 8 studs, 2 of Slack and 0.2 s at 32 studs/s. The arm's near side is 0.5 closer.
		for target, reach in { [runner] = 16.4, [realPlayer(7713, runner)] = 16.4, [arm] = 16.9 } do
			for _, step in { -0.1, 0.1 } do
				local where = Vector3.new(reach + step, 0, 0)
				runner.HumanoidRootPart.Position, arm.Position = where, where
				expect({ typeof(target), reach, step, (guard(player, target)) }).toEqual({
					typeof(target),
					reach,
					step,
					step < 0,
				})
			end
		end
	end)

	it("refuses Workspace as unreadable", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local near = Guards.Distance(identity, 1000)
		expect(near(player, Workspace)).toBe(false)
		expect(Guards.Not(near)(player, Workspace)).toBe(false)
	end)

	it("refuses Terrain as unreadable", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local terrain = (Workspace :: any).Terrain
		for name, guard in { Distance = Guards.Distance(identity, 1000), LineOfSight = Guards.LineOfSight(identity) } do
			expect(S.why(guard, player, terrain)).toBe(`{name}: the target is a Terrain`)
			expect(Guards.Not(guard)(player, terrain)).toBe(false)
		end
	end)
end)

describe("SignetGuards.Owner with Attribute", function()
	local ATTRIBUTE = { Attribute = "OwnerUserId" }

	it("finds the attribute on the nearest ancestor that carries it", function()
		local player, other = fakePlayer(), fakePlayer()
		local plot = scratch("Model", Workspace)
		plot:SetAttribute("OwnerUserId", player.UserId)
		local shed = scratch("Model", plot)
		local button = scratch("Part", shed)
		local guard = Guards.Owner(identity, ATTRIBUTE)
		expect(guard(player, plot)).toBe(true)
		expect(guard(player, button)).toBe(true)
		expect(guard(other, button)).toBe(false)
		-- The shed was sold to the other player.
		shed:SetAttribute("OwnerUserId", other.UserId)
		expect(guard(player, button)).toBe(false)
		expect(guard(other, button)).toBe(true)
		expect(guard(player, plot)).toBe(true)
	end)

	it("a borrowed tool is not theirs, in the hand or in the Backpack", function()
		local body = character(Vector3.zero)
		local borrower, lender = fakePlayer({ Character = body }), fakePlayer()
		local backpack = scratch("Folder")
		borrower.Children.Backpack = backpack
		local guard = Guards.Owner(identity, ATTRIBUTE)
		for _, place in { body, backpack } do
			local tool = scratch("Tool", place)
			tool:SetAttribute("OwnerUserId", lender.UserId)
			expect(guard(borrower, tool)).toBe(false)
			expect(guard(lender, tool)).toBe(true)
		end
	end)

	it("a tool without the attribute is nobody's, also in the player's hand", function()
		local body = character(Vector3.zero)
		local player = fakePlayer({ Character = body })
		local tool = scratch("Tool", body)
		expect(Guards.Owner(identity, ATTRIBUTE)(player, tool)).toBe(false)
		expect(Guards.Any(Guards.Owner(identity, ATTRIBUTE), Guards.Owner(identity))(player, tool)).toBe(true)
	end)
end)

describe("SignetGuards.Owner with OwnerOf", function()
	it("takes a UserId or a Player as the answer", function()
		local player, other = fakePlayer(), fakePlayer()
		local turret = scratch("Model", Workspace)
		for _, answer in { player.UserId, player } :: { any } do
			local guard = Guards.Owner(identity, {
				OwnerOf = function()
					return answer
				end,
			})
			expect(guard(player, turret)).toBe(true)
			expect(guard(other, turret)).toBe(false)
		end
	end)

	it("decides alone: carrying the tool proves nothing", function()
		local body = character(Vector3.zero)
		local borrower, lender = fakePlayer({ Character = body }), fakePlayer()
		local guard = Guards.Owner(identity, {
			OwnerOf = function()
				return lender.UserId
			end,
		})
		expect(guard(borrower, scratch("Tool", body))).toBe(false)
		expect(guard(borrower, body)).toBe(false)
	end)
end)
