--!nonstrict
-- When FireGroup or FireList gets the wrong kind of target in an Actor, the error names
-- the verb and the target it expects.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local ActorOutbox = require(Signet.Features.ActorOutbox)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("ActorOutboxTargets", {
	Notice = Net.ToClient(t.Buffer(400)),
})

describe("ActorOutbox targets", function()
	it("names the verb and what it expected", function()
		local sim = track.Loopback(Bundle)
		local rt = Harness.Server(sim)
		local ms = rt.DefinesByName.ActorOutboxTargets.Members[1]
		local okGroup, group = pcall(ActorOutbox.FireGroup, rt, ms, "not-a-group", buffer.create(4))
		local okList, list = pcall(ActorOutbox.FireList, rt, ms, "not-a-list", buffer.create(4))
		expect({ okGroup, okList }).toEqual({ true, true })
		expect(
			string.find(tostring(group), "ActorOutboxTargets.Notice.FireGroup: expected a Net.Group", 1, true) ~= nil
		).toBe(true)
		expect(
			string.find(tostring(list), "ActorOutboxTargets.Notice.FireList: expected a list of players", 1, true)
				~= nil
		).toBe(true)
	end)
end)
