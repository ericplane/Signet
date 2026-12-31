--!nonstrict
-- If even a full bucket cannot pay for a Bulk record, its fragments must make progress
-- alongside other traffic.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("BulkProgress", {
	Transfer = Net.ToClient(t.Buffer(66000), { Priority = "Bulk", Broadcast = "Never" }),
	Tick = Net.ToClient(t.Buffer(100)),
})

for _, case in { { 80, 100, 0 }, { 2048, 3000, 0 }, { 16384, 16380, 0 }, { 65536, 65525, 0 }, { 65536, 65490, 40 } } do
	local burst, length, tick = case[1], case[2], case[3]
	it(`sends {length} B and the record behind it at burst {burst}, with {tick} B of events a frame`, function()
		local sim = track.Loopback(Bundle, {
			Config = { Server = { OutboundBurst = burst, OutboundBytesPerSecond = 100000 } },
		})
		local alice = sim.Players[1]
		local received = {}
		sim.As(alice).Transfer.On(function(b)
			table.insert(received, buffer.len(b))
		end)
		if tick > 0 then
			sim.Server.Tick.Fire(alice, buffer.create(tick))
			sim.Step(3)
		end
		sim.Server.Transfer.FireAll(buffer.create(length))
		sim.Server.Transfer.FireAll(buffer.create(1))
		for _ = 1, 180 do
			if tick > 0 then
				sim.Server.Tick.Fire(alice, buffer.create(tick))
			end
			sim.Step(1)
		end
		expect(received).toEqual({ length, 1 })
	end)
end

it("fills a burst too small for a fragment's usual reserve", function()
	local sim = track.Loopback(Bundle, {
		-- Each call has 12 bytes, leaving 8 for the fragment header and data.
		Mode = "Off",
		Config = { Server = { OutboundBurst = 20, OutboundBytesPerSecond = 1200 } },
	})
	local alice = sim.Players[1]
	local frames = Harness.CaptureS2C(sim, alice, "R")
	local received = {}
	sim.As(alice).Transfer.On(function(b)
		table.insert(received, buffer.len(b))
	end)
	sim.Server.Transfer.Fire(alice, buffer.create(100))
	sim.Server.Transfer.Fire(alice, buffer.create(1))
	sim.Run(2)
	expect(received).toEqual({ 100, 1 })
	local longest = 0
	for _, frame in frames do
		longest = math.max(longest, buffer.len(frame))
	end
	expect(longest).toBe(8)
end)

it("a record a nearly full bucket holds waits for the room it lacks, and leaves whole", function()
	local sim = track.Loopback(Bundle, { Mode = "Off", Seed = 7 })
	local alice = sim.Players[1]
	local session = Harness.Session(sim, alice)
	sim.Run(1)
	for _ = 1, 11 do
		sim.Server.Tick.Fire(alice, buffer.create(100))
	end
	sim.ServerNet.Flush()
	local tokens = session.Bucket.Tokens
	expect(tokens < 65536 and tokens > 64000).toBe(true)
	local frames = Harness.CaptureS2C(sim, alice, "R")
	local received = {}
	sim.As(alice).Transfer.On(function(b)
		table.insert(received, buffer.len(b))
	end)
	sim.Server.Transfer.Fire(alice, buffer.create(tokens - 9))
	sim.ServerNet.Flush()
	expect(session.Bulk.HeadOff).toBe(0)
	expect(#frames).toBe(0)
	sim.Run(0.2)
	expect(received).toEqual({ tokens - 9 })
	expect(#frames).toBe(1)
end)
