--!nonstrict
-- Destroy must release the group name before OnRemoved runs so a callback can create a
-- live group with the same name.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("GroupRecreate", {
	Round = Net.Value(t.U16, { Default = 0 }),
})

describe("Group:Destroy name release order", function()
	it("returns a fresh live group when OnRemoved calls Net.Group with the same name", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local errors = {}
		local unlog = Net.OnLog(function(rec)
			if rec.Level == "Error" then
				table.insert(errors, rec.Message)
			end
		end, { Replace = true })

		local old = sim.ServerNet.Group("Lobby")
		old:Add(alice)
		old:Add(bob)
		sim.Server.Round.SetForGroup(old, 1)
		sim.Step(3)
		expect(sim.As(alice).Round.Get()).toBe(1)

		local recreated = nil
		old:OnRemoved(function(player)
			recreated = sim.ServerNet.Group("Lobby")
			recreated:Add(player)
		end)

		old:Destroy()
		unlog:Disconnect()

		expect(errors).toEqual({})
		expect(recreated).never.toBeNil()
		expect(recreated).never.toBe(old)
		expect(sim.ServerNet.Group("Lobby")).toBe(recreated)
		expect(recreated:Has(alice)).toBe(true)
		expect(recreated:Has(bob)).toBe(true)

		sim.Server.Round.SetForGroup(recreated, 2)
		sim.Step(3)
		expect(sim.As(alice).Round.Get()).toBe(2)
		expect(sim.As(bob).Round.Get()).toBe(2)
	end)
end)
