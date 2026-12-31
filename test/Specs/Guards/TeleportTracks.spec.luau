--!nonstrict
-- A teleport must clear overlapping position histories and reject invalid targets.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local S = require(script.Parent.Support).new(Guards)
local describe, it = JestGlobals.describe, JestGlobals.it
JestGlobals.afterEach(S.Cleanup)
local expect = S.expect

describe("a teleport with overlapping tracking", function()
	it("clears the NPC model even if the primary part has its own ring", function()
		local npc = S.scratch("Model", Workspace)
		local root = S.part(Vector3.zero)
		root.Parent = npc
		npc.PrimaryPart = root
		Guards.Track(npc)
		Guards.Track(root)
		Guards.Sample(6000)
		expect(Guards.PositionAt(npc, 6000)).never.toBeNil()
		root.Position = Vector3.new(100, 0, 0)
		Guards.Teleported(root)
		Guards.Sample(6000.1)
		local previous = Guards.PositionAt(npc, 6000.05)
		Guards.Untrack(root)
		Guards.Untrack(npc)
		expect(previous).toBeNil()
	end)

	it("rejects a Folder and a table that is not a player", function()
		for _, bad in { S.scratch("Folder"), {} } do
			local ok, err = pcall(Guards.Teleported, bad)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("SignetGuards.Teleported: target must be a Player, Model or BasePart")
		end
	end)
end)

describe("custom LineOfSight results", function()
	local function check(result, target)
		local player = S.fakePlayer()
		local warnings = S.captureWarnings()
		local guard = Guards.LineOfSight(function()
			return target
		end, {
			From = function()
				return Vector3.zero
			end,
			Raycast = function()
				return result
			end,
		})
		expect(guard(player, nil)).toBe(false)
		expect(Guards.Not(guard)(player, nil)).toBe(false)
		expect(#warnings).toBe(1)
	end

	it("refuses a matching hit with a nonfinite position", function()
		local target = S.part(Vector3.new(10, 0, 0))
		check({ Instance = target, Position = Vector3.new(0 / 0, 0, 0) }, target)
	end)

	it("refuses a missing Instance even within slack", function()
		local point = Vector3.new(10, 0, 0)
		check({ Position = point }, point)
	end)

	it("reports nonfinite positions once", function()
		check({ Instance = Workspace, Position = Vector3.new(0 / 0, 0, 0) }, Vector3.new(10, 0, 0))
	end)

	it("refuses a result whose property read raises", function()
		check(
			setmetatable({}, {
				__index = function()
					error("no such member")
				end,
			}),
			Vector3.new(10, 0, 0)
		)
	end)
end)
