--!nonstrict
-- These limits cover a small reliable burst, a hold that never empties and a single
-- reply larger than the normal cache allowance.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Hold = require(Signet.Sched.Hold)
local Stream = require(Signet.Sched.Stream)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)
local Tiny = Net.Define("SchedulingLimitsTiny", {
	Blob = Net.ToServer(t.Buffer(4096)),
})
local Grant = Net.Define("SchedulingLimitsLate", {
	Down = Net.ToClient(t.Buffer(1100)),
}, { Audience = "Granted" })
local Big = Net.Define("SchedulingLimitsBig", {
	Read = Net.Call(t.U8, t.Buffer(280000), { Timeout = 20, Idempotent = true }),
})

for _, mode in Harness.Modes do
	it("drains when RelBpsBurst is 80 in " .. mode, function()
		local sim = track.Loopback(Tiny, {
			Mode = mode,
			Config = { Server = { Limits = { RelBps = 4096, RelBpsBurst = 80 } } },
		})
		local alice = sim.Players[1]
		local seen = {}
		sim.Server.Blob.On(function(_, b)
			table.insert(seen, buffer.len(b))
		end)
		sim.As(alice).Blob.Fire(buffer.create(200))
		sim.As(alice).Blob.Fire(buffer.create(1))
		sim.Run(2)
		expect(seen).toEqual({ 200, 1 })
	end)
end

it("compacts a late-acknowledged hold that never empties", function()
	local sim = track.Loopback(Grant, { Defines = { Tiny, Grant } })
	local player = sim.Players[1]
	local server, session, ps = Harness.Server(sim), Harness.Session(sim, player), Harness.PlayerState(sim, player)
	sim.ServerNet.Server.Grant(player, "SchedulingLimitsLate")
	local b = buffer.create(1024)
	sim.Server.Down.Fire(player, b)
	local ds, q = next(ps.Holds)
	session.Acks[session.SlotOf[ds]] = 0
	Hold.OnAck(server, session, ds)
	for _ = 1, 200 do
		sim.Server.Down.Fire(player, b)
		Stream.Clear(server.Sched.Pay)
		Hold.DrainHolds(server, session, 1100, 16000)
	end
	Stream.Clear(server.Sched.Pay)
	local bytes, count = Stream.Pending(q.Records)
	expect(count).toBe(1)
	expect(bytes).toBe(ps.HoldBytes)
	expect(q.Records.N < 68000).toBe(true)
end)

it("allows a single cached reply larger than 256 KiB", function()
	local sim = track.Loopback(Big, { Mode = "Off" })
	local p = sim.Players[1]
	sim.Server.Read.Handle(function()
		return buffer.create(270000)
	end)
	sim.Spawn(function()
		sim.As(p).Read.Try(1, { Key = "one" })
	end)
	Harness.Frames(sim, 6)
	expect(Harness.PlayerState(sim, p).IdemBytes > 262144).toBe(true)
end)
