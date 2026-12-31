--!nonstrict
-- Keeping the broadcast queue nonempty forces it to reclaim space while records still
-- wait for delivery.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("AuditCast", {
	Page = Net.ToClient(t.Buffer(40000), { Broadcast = "Always" }),
})

it("compacts a paced reliable broadcast FIFO without losing a record", function()
	local sim = track.Loopback(Bundle, {
		Config = { Server = { OutboundBurst = 65536, OutboundBytesPerSecond = 200000 } },
	})
	local s = Harness.Server(sim).Sched
	local bs = s.BStream
	local received, sent = {}, {}
	sim.As(sim.Players[1]).Page.On(function(b)
		table.insert(received, buffer.readu32(b, 0))
	end)
	local function enqueue()
		local b = buffer.create(40000)
		local id = #sent + 1
		buffer.writeu32(b, 0, id)
		table.insert(sent, id)
		sim.Server.Page.FireAll(b)
	end
	for _ = 1, 4 do
		enqueue()
	end
	for _ = 1, 180 do
		Harness.Frames(sim)
		expect(bs.Count >= bs.Head).toBe(true)
		if bs.Count - bs.Head + 1 < 4 then
			enqueue()
		end
	end
	local retained, live = bs.N, bs.N - bs.HeadOff
	expect(s.BSealed >= 12).toBe(true)
	expect(live < 170000).toBe(true)
	sim.Run(2)
	expect(received).toEqual(sent)
	expect(s.BSealed).toBe(s.BAppended)
	expect(retained).toBeLessThan(400000)
end)
