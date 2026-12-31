--!nonstrict
-- Destroying a second group inside OnRemoved must let both members of the first group
-- return to the shared value.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("AuditDestroy", { Lives = Net.Value(t.U8, { Default = 3 }) })

it("finishes notifying each member even if an OnRemoved listener destroys an empty group", function()
	local sim = track.Loopback(Bundle, { Players = 2 })
	local a, b = sim.Players[1], sim.Players[2]
	local team, empty = sim.ServerNet.Group("Team"), sim.ServerNet.Group("Empty")
	team:Add(a)
	team:Add(b)
	sim.Server.Lives.SetForGroup(team, 7)
	sim.Server.Lives.SetForGroup(empty, 8)
	sim.Step(3)
	local function lives()
		return { sim.As(a).Lives.Get(), sim.As(b).Lives.Get() }
	end
	expect(lives()).toEqual({ 7, 7 })
	team:OnRemoved(function()
		empty:Destroy()
	end)
	team:Destroy()
	sim.Step(5)
	expect(lives()).toEqual({ 3, 3 })
end)
