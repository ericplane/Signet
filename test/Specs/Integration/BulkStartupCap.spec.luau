--!nonstrict
-- A player still loading must receive both large Bulk records, whether sent
-- by FireAll or Fire.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("AuditStartup", {
	Page = Net.ToClient(t.Buffer(1100000), { Priority = "Bulk", Broadcast = "Never" }),
})

it("applies the same Bulk startup limit to FireAll and Fire", function()
	local sim = track.Loopback(Bundle, {
		Players = 0,
		Manual = true,
		Config = { Server = { OutboundBurst = 2000000, OutboundBytesPerSecond = 2000000 } },
	})
	local p = sim.AddPlayer({ LoadDelay = 0.1 })
	local received = {}
	sim.As(p).Page.On(function(b)
		table.insert(received, buffer.len(b))
	end)
	sim.Server.Page.FireAll(buffer.create(1050000))
	sim.Server.Page.Fire(p, buffer.create(1050001))
	sim.Run(3)
	expect(received).toEqual({ 1050000, 1050001 })
end)
