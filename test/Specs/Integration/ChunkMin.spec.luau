--!nonstrict
-- Every chunk must meet Min, and the original list must still fit Max.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("AuditChunks", {
	Items = Net.ToClient(t.Array(t.U16, 2000, { Min = 100 }), { Delivery = "Unreliable", Chunk = true }),
	Few = Net.ToClient(
		t.Array(t.U16, 300, { Min = 200 }),
		{ Delivery = "Unreliable", Chunk = true, OnInvalid = "Error" }
	),
})

it("chooses legal chunks when a greedy split would strand fewer than Min", function()
	local sim = track.Loopback(Bundle, {})
	local p = sim.Players[1]
	local got, items = {}, {}
	for i = 1, 500 do
		items[i] = i
	end
	sim.As(p).Items.On(function(part)
		for _, x in part do
			table.insert(got, x)
		end
	end)
	sim.Server.Items.FireList({ p }, items)
	sim.Step(4)
	expect(got).toEqual(items)
end)

it("does not make a list above Max legal by sharing its tail", function()
	local sim = track.Loopback(Bundle, {})
	local p = sim.Players[1]
	local got = {}
	sim.As(p).Few.On(function(part)
		table.insert(got, #part)
	end)
	expect(function()
		-- Two chunks of 250 would each pass, even though 500 exceeds Max.
		sim.Server.Few.Fire(p, table.create(500, 3))
	end).toThrow("AuditChunks.Few.Fire")
	sim.Step(4)
	expect(got).toEqual({})
end)
