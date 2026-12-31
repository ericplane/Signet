--!nonstrict
-- Destroying a group with no members releases the Value state kept for it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function memberByName(rt, fullName: string)
	for _, ds in rt.DefineList do
		for _, ms in ds.Members do
			if ms.FullName == fullName then
				return ms
			end
		end
	end
	error("member not found: " .. fullName)
end

local Bundle = Net.Define("GroupDestroy", {
	Score = Net.Value(t.U16, { Default = 0 }),
	Inv = Net.Value(t.Map(t.U16, t.Struct({ n = t.U16 }), 64), { Delta = true }),
})

describe("Empty group Destroy cleans Values state", function()
	it("removes PerGroup and GroupConns entries when an empty group is destroyed", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		local scoreMs = memberByName(serverRt, "GroupDestroy.Score")
		local invMs = memberByName(serverRt, "GroupDestroy.Inv")

		local g = sim.ServerNet.Group("Round1")
		g:Add(alice)
		sim.Server.Score.SetForGroup(g, 55)
		sim.Server.Inv.SetForGroup(g, { [1] = { n = 10 } })
		g:Clear()
		g:Destroy()

		expect(scoreMs.Value.PerGroup[g] == nil).toBe(true)
		expect(invMs.Value.PerGroup[g] == nil).toBe(true)
		expect((serverRt :: any).Values.GroupConns[g] == nil).toBe(true)
	end)
end)
