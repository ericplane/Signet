--!nonstrict
-- Indexing overrides by group keeps membership changes and SetForGroup from scanning
-- unrelated groups.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function define()
	return Net.Define("GroupIndex", {
		Score = Net.Value(t.U8, { Default = 0 }),
		Bag = Net.Value(t.Map(t.U8, t.U8, 8), { Default = {}, Delta = true }),
		Other = Net.Value(t.U8, { Default = 9 }),
	})
end

describe("a group's overrides", function()
	it("SetForGroup and ClearForGroup leave the other groups' overrides unread", function()
		local sim = track.Loopback(define(), { Mode = "Off" })
		local groups = {}
		for i = 1, 20 do
			groups[i] = sim.ServerNet.Group(`Zone{i}`)
			sim.Server.Score.SetForGroup(groups[i], i)
		end
		local vs = Harness.Server(sim).Values.ByName["GroupIndex.Score"].Value
		local walks = 0
		setmetatable(vs.PerGroup, {
			__iter = function(self)
				walks += 1
				return next, self
			end,
		})
		for i = 1, 20 do
			sim.Server.Score.SetForGroup(groups[i], i + 1)
		end
		sim.Server.Score.ClearForGroup(groups[20])
		expect(walks).toBe(0)
	end)

	it("a destroyed group leaves nothing behind, and its members return to everyone's value", function()
		local sim = track.Loopback(define(), { Mode = "Off" })
		local player = sim.Players[1]
		local values = Harness.Server(sim).Values
		local red, blue = sim.ServerNet.Group("Red"), sim.ServerNet.Group("Blue")
		red:Add(player)
		blue:Add(player)
		sim.Server.Score.SetForGroup(blue, 4)
		sim.Server.Score.SetForGroup(red, 5)
		sim.Server.Bag.SetForGroup(red, { [1] = 2 })
		sim.Step()
		expect({ sim.As(player).Score.Get(), sim.As(player).Bag.Get()[1] }).toEqual({ 5, 2 })
		red:Destroy()
		sim.Step()
		expect({ sim.As(player).Score.Get(), sim.As(player).Bag.Get()[1] }).toEqual({ 4 })
		blue:Destroy()
		sim.Step()
		expect(sim.As(player).Score.Get()).toBe(0)
		expect({ next(values.GroupConns), next(values.GroupVals) }).toEqual({})
		for _, ms in values.Members do
			expect(next(ms.Value.PerGroup)).toBeNil()
		end
	end)

	it("joining and leaving a group marks exactly the values it overrides", function()
		local sim = track.Loopback(define(), { Mode = "Off" })
		local player = sim.Players[1]
		local group = sim.ServerNet.Group("Team")
		sim.Server.Score.SetForGroup(group, 7)
		sim.Step()
		local values = Harness.Server(sim).Values
		group:Add(player)
		expect(values.PendingN).toBe(1)
		sim.Step()
		expect({ sim.As(player).Score.Get(), sim.As(player).Other.Get() }).toEqual({ 7, 9 })
		sim.Server.Score.ClearForGroup(group)
		sim.Step()
		expect(sim.As(player).Score.Get()).toBe(0)
		group:Remove(player)
		expect(values.PendingN).toBe(0)
	end)

	it("ClearForGroup takes the value out of the group's list, and the last one the list", function()
		local sim = track.Loopback(define(), { Mode = "Off" })
		local group = sim.ServerNet.Group("Short")
		local lists = Harness.Server(sim).Values.GroupVals
		sim.Server.Score.SetForGroup(group, 4)
		sim.Server.Other.SetForGroup(group, 5)
		sim.Server.Score.ClearForGroup(group)
		local names = {}
		for ms in lists[group] do
			table.insert(names, ms.Record.Path)
		end
		expect(names).toEqual({ "Other" })
		group:Add(sim.Players[1])
		sim.Step()
		expect({ sim.As(sim.Players[1]).Score.Get(), sim.As(sim.Players[1]).Other.Get() }).toEqual({ 0, 5 })
		sim.Server.Other.ClearForGroup(group)
		expect(lists[group] == nil or next(lists[group]) == nil).toBe(true)
	end)

	it("a Value removed by a reload is not marked by its old groups, and one that stays is", function()
		local function fewer()
			return Net.Define("GroupIndex", { Other = Net.Value(t.U8, { Default = 9 }) })
		end
		for marked, reload in { [0] = fewer, [1] = define } do
			local sim = track.Loopback(define(), { Mode = "Off" })
			local player = sim.Players[1]
			local group = sim.ServerNet.Group("Reload")
			sim.Server.Score.SetForGroup(group, 7)
			sim.Step()
			local rt = Harness.Server(sim)
			Harness.Internal.Runtime.Register(rt, Harness.Internal.BundleRecord(reload()))
			for _, list in rt.Values.GroupVals do
				for ms in list do
					expect(rt.Members[ms.Record] == ms).toBe(true)
				end
			end
			sim.Step()
			group:Add(player)
			expect(rt.Values.PendingN).toBe(marked)
		end
	end)
end)
