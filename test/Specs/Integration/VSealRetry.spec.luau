--!nonstrict
-- After a V seal throws, the values that still wait go with the next flush.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = H.Net
local t = Net.T
local track = H.Tracker()
afterEach(track.Cleanup)

local B = Net.Define("VSealRetry", {
	Big = Net.ToClient({ id = t.U8, pad = t.Buffer(600) }, { Delivery = "Latest", LatestKey = "id" }),
})
it("goes on with the values behind the one whose V seal threw", function()
	local sim = track.Loopback(B, { Mode = "Off" })
	local rt = H.Server(sim)
	local sealer = require(RS.Packages.Signet.Core.CryptoLink).Frame
	local original = sealer.Seal
	local heard = {}
	sim.As(sim.Players[1]).Big.On(function(v)
		table.insert(heard, v.id)
	end)
	for i = 1, 8 do
		sim.Server.Big.FireAll({ id = i, pad = buffer.create(500) })
	end
	local logs = H.Logs()
	sealer.Seal = function(kernels, tx, profile, dgram, ...)
		if dgram and tx == rt.Sched.EmitTx then
			error("failed V seal", 0)
		end
		return original(kernels, tx, profile, dgram, ...)
	end
	local ok, err = pcall(sim.ServerNet.Flush)
	sealer.Seal = original
	assert(ok, err)
	sim.Run(1.25)
	logs.Stop()
	local errors = logs.Find("FLUSH_ERROR")
	expect(errors[1].Message).toContain("failed V seal")
	expect(#errors).toBe(1)
	-- The failed seal loses the datagram holding 1. Value 2 triggers the seal because
	-- it does not fit, so the next flush starts with 3.
	expect(heard).toEqual({ 3, 4, 5, 6, 7, 8 })
	sim.Server.Big.FireAll({ id = 9, pad = buffer.create(500) })
	sim.Step(2)
	expect(heard[7]).toBe(9)
end)
