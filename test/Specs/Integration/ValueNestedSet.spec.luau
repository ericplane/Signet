--!nonstrict
-- When a converter calls Set on the same value, the outer Set must still write its own
-- rows exactly.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = H.Net
local t = Net.T
local track = H.Tracker()
afterEach(track.Cleanup)

for _, scope in { "player", "group" } do
	it("keeps the outer snapshot when a nested " .. scope .. " Set moves it to a new line", function()
		local during
		local wrapped = t.Wrap(t.U8, function(n)
			if during then
				during(n)
			end
			return n
		end, function(n)
			return n
		end, "ValueNestedSet")
		local B = Net.Define("ValueNestedSet", {
			M = Net.Value(t.Map(t.U8, wrapped, 64), { Delta = true, OnInvalid = "Error" }),
			Other = Net.Value(t.Array(t.U8, 8), { Delta = true }),
		})
		local sim = track.Loopback(B, { Mode = "Off", Players = 1 })
		local p, v = sim.Players[1], sim.Server.M
		local g = sim.ServerNet.Group("Nested")
		g:Add(p)
		local k = if scope == "player" then p else g
		local set = if scope == "player" then v.SetFor else v.SetForGroup
		local clear = if scope == "player" then v.ClearFor else v.ClearForGroup
		local patch = if scope == "player" then v.PatchFor else v.PatchForGroup
		set(k, { 1, 2, 3, 4 })
		sim.Step(3)
		local calls = {}
		during = function(n)
			if n == 14 then
				table.insert(calls, n)
				sim.Server.Other.Set({ 1 })
				set(k, { 15, 2, 3, 4 })
				patch(k, { [5] = 5 }, { 1 })
			elseif n == 15 then
				table.insert(calls, n)
				clear(k)
			end
		end
		set(k, { 14, 3, 3, 4 })
		during = nil
		sim.Step(3)
		expect(calls).toEqual({ 14, 15 })
		expect(v.GetFor(p)).toEqual({ 14, 3, 3, 4 })
		expect(sim.As(p).M.Get()).toEqual({ 14, 3, 3, 4 })
	end)
end
