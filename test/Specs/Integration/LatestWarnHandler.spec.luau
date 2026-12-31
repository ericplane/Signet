--!nonstrict
-- A broadcast warning handler can send Latest records while a flush is packing lane V.
-- Sealing can also fail mid-pack.
local RS = game:GetService("ReplicatedStorage")
local AIR = require(RS.Packages.Signet.Sched.Stream).Air
local Jest = require(RS.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local B = Net.Define("LatestWarnHandler", {
	Big = Net.ToClient(
		{ id = t.U8, pad = t.Buffer(600) },
		{ Delivery = "Latest", LatestKey = "id", Priority = "High" }
	),
	Low = Net.ToClient(t.U8, { Delivery = "Latest", Priority = "Low" }),
})
local function warnCase(mode)
	local sim = track.Loopback(
		B,
		{ Mode = mode, Players = 2, Config = { Server = { OutboundBytesPerSecond = 1024, OutboundBurst = 65536 } } }
	)
	local rt = Harness.Server(sim)
	local p = sim.Players[1]
	local heard = {}
	sim.As(p).Low.On(function(v)
		table.insert(heard, v)
	end)
	local big = {}
	sim.As(p).Big.On(function(v)
		table.insert(big, v.id)
	end)
	local function send(i)
		sim.Server.Big.FireAll({ id = i, pad = buffer.create(500) })
	end
	sim.Run(6)
	-- Begin the accounting window, then send just before the next deadline.
	send(0)
	sim.ServerNet.Flush()
	local budget = rt.Sched.Budget
	local start = budget.WindowStart
	local dt = sim._MockNet.Dt
	while (sim._MockNet.Frame + 1) * dt - start < 5 do
		Harness.Frames(sim, 1)
	end
	assert(rt.FrameNow - start < 5, "still inside the window")
	local frames = Harness.CaptureS2C(sim, p, "V")
	-- A resting server would flush again just after the manual flush.
	rt.Sched.Air[AIR.RESTING] = false
	for i = 1, 10 do
		send(i)
	end
	sim.ServerNet.Flush()
	local meta = rt.Sched.Datagram.Meta[rt.Sched.VLatest]
	expect({ #frames, meta.Over, #meta.Pending[1], #meta.Pending[3] }).toEqual({ 8, true, 2, 0 })
	local warned = 0
	local conn = Net.OnLog(function(rec)
		if rec.Code == "BROADCAST_OVER_BUDGET" then
			warned += 1
			sim.Server.Low.FireAll(7)
		end
	end)
	Harness.Frames(sim, 1)
	conn:Disconnect()
	expect(warned).toBe(1)
	local pending = #meta.Pending[3]
	sim.Server.Low.FireAll(8)
	sim.ServerNet.Flush()
	sim.Step(4)
	expect(big).toEqual({ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 })
	expect({ pending, heard }).toEqual({ 1, { 8 } })
end
for _, mode in Harness.Modes do
	it("keeps the warning handler's lower priority Latest for the next flush, " .. mode, function()
		warnCase(mode)
	end)
end

it("keeps the packing frames in the log after a V seal throws", function()
	local sim = track.Loopback(B, { Mode = "Off" })
	local rt = Harness.Server(sim)
	local sealer = require(RS.Packages.Signet.Core.CryptoLink).Frame
	local original = sealer.Seal
	local s = rt.Sched
	local logs = Harness.Logs()
	for i = 1, 3 do
		sim.Server.Big.FireAll({ id = i, pad = buffer.create(500) })
	end
	local budget = s.Budget
	local before = budget.WindowBytes
	local sealed, calls = 0, 0
	sealer.Seal = function(kernels, tx, profile, dgram, ...)
		if dgram and tx == s.EmitTx then
			calls += 1
			if calls == 2 then
				error("second V seal", 0)
			end
			local f = original(kernels, tx, profile, dgram, ...)
			sealed = buffer.len(f) + 12
			return f
		end
		return original(kernels, tx, profile, dgram, ...)
	end
	local ok, err = pcall(sim.ServerNet.Flush)
	sealer.Seal = original
	logs.Stop()
	assert(ok, err)
	local e = logs.Find("FLUSH_ERROR")
	expect({ calls, #e, budget.WindowBytes - before }).toEqual({ 2, 1, sealed })
	expect(e[1].Message).toContain("second V seal")
	expect(e[1].Message).toContain("function Pack")
end)
