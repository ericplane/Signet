--!nonstrict
-- When a Latest run fails mid-row the next writer sees the partial row followed by the
-- tail of the preceding run.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local echo = t.Custom({
	Id = "LatestRunScratch",
	MinSize = 16,
	MaxSize = 16,
	Write = function(b, at, inspect)
		local x, y, z = 0, 0, 0
		if inspect then
			x, y, z = buffer.readu32(b, at), buffer.readu32(b, at + 4), buffer.readu32(b, at + 8)
		end
		buffer.fill(b, at, 0, 16)
		buffer.writeu32(b, at, x)
		buffer.writeu32(b, at + 4, y)
		buffer.writeu32(b, at + 8, z)
		return 16
	end,
	Read = function(b, at)
		return { buffer.readu32(b, at), buffer.readu32(b, at + 4), buffer.readu32(b, at + 8) }, 16
	end,
})
local B = Net.Define("LatestRunScratch", {
	E = Net.ToClient(
		{ a = t.U32, b = t.U32, c = t.U32 },
		{ Delivery = "Latest", LatestKey = "a", Hot = true, OnInvalid = "Drop" }
	),
	Echo = Net.ToClient(echo, { Delivery = "Latest", Hot = true }),
})
for _, mode in Harness.Modes do
	it("retains the partial row plus the preceding run tail after a refusal in " .. mode, function()
		local sim = track.Loopback(B, { Mode = mode })
		local client = sim.As(sim.Players[1])
		local got = {}
		client.Echo.On(function(v)
			table.insert(got, v)
		end)
		local delivered = {}
		client.E.On(function(row)
			table.insert(delivered, row.c)
		end)
		sim.Server.E.FireAll({ a = 1, b = 1, c = 1 })
		sim.Server.Echo.FireAll(false)
		sim.Step(3)
		sim.Server.E.FireAllEach({ { a = 1, b = 2, c = 13 }, { a = 2, b = 4, c = 617 }, { a = 3, b = 55, c = -1 } })
		sim.Server.Echo.FireAll(true)
		sim.Step(3)
		expect(delivered).toEqual({ 1, 13, 617 })
		expect(got).toEqual({ { 0, 0, 0 }, { 771, 14080, 512 } })
	end)
end
