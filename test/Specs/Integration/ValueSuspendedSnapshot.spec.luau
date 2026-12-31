--!nonstrict
-- A suspended Set keeps its snapshot across override replacement and a key swap.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = H.Net
local t = Net.T
local track = H.Tracker()
afterEach(track.Cleanup)

local function wrap(n)
	if n == 13 or n == 14 then
		coroutine.yield(n)
	end
	return n
end
local wrapped = t.Wrap(t.U8, wrap, function(n)
	return n
end, "ValueSuspendedSnapshot")
local B = Net.Define("ValueSuspendedSnapshot", {
	M = Net.Value(t.Map(t.U8, wrapped, 64), { Delta = true, OnInvalid = "Error" }),
	Other = Net.Value(t.Array(t.U8, 8), { Delta = true }),
})
for _, scope in { "player", "group" } do
	it("keeps a suspended Set's snapshot across " .. scope .. " override replacement and a key swap", function()
		local sim = track.Loopback(B, { Mode = "Off", Players = 1 })
		local p = sim.Players[1]
		local v = sim.Server.M
		local group = sim.ServerNet.Group("Snapshot")
		group:Add(p)
		local key = if scope == "player" then p else group
		local set = if scope == "player" then v.SetFor else v.SetForGroup
		local clear = if scope == "player" then v.ClearFor else v.ClearForGroup
		local patch = if scope == "player" then v.PatchFor else v.PatchForGroup
		local function pause(rows)
			local th = coroutine.create(function()
				set(key, rows)
			end)
			local ok, marker = coroutine.resume(th)
			assert(ok, marker)
			expect(marker).toBe(rows[1])
			return function()
				assert(coroutine.resume(th))
			end
		end
		set(key, { 1, 2, 3, 4 })
		sim.Step(3)
		local first = pause({ 13, 2, 3, 4 })
		sim.Server.Other.Set({ 1 })
		set(key, { 1, 2, 3, 4 })
		local second = pause({ 14, 3, 3, 4 })
		clear(key)
		first()
		patch(key, { [5] = 5 }, { 1 })
		sim.Step(2)
		expect(sim.As(p).M.Get()).toEqual({ [2] = 2, [3] = 3, [4] = 4, [5] = 5 })
		second()
		sim.Step(3)
		expect(v.GetFor(p)).toEqual({ 14, 3, 3, 4 })
		expect(sim.As(p).M.Get()).toEqual({ 14, 3, 3, 4 })
	end)
end
