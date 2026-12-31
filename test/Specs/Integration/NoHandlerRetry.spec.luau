--!nonstrict
-- The caller retries as soon as NoHandler returns. The first request must release its
-- space in the queue before the second can fit.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Base = Net.Define("AuditBase", { Ping = Net.ToServer(t.U8) })
local Late = Net.Define("AuditLate", {
	Up = Net.Call(t.Buffer(9000), t.U8, { RateLimit = "Upload", Timeout = 20 }),
	Down = Net.CallClient(t.Buffer(33000), t.U8, { Timeout = 20 }),
})
local record = Harness.Internal.BundleRecord(Late)

for _, side in { "Client", "Server" } do
	it(`reclaims a held {side} request before resuming the NoHandler caller`, function()
		local sim = track.Loopback(Base, {})
		local player = sim.Players[1]
		local client = side == "Client"
		local rt = if client then Harness.Client(sim, player) else Harness.Server(sim)
		Harness.Internal.Runtime.Register(rt, record)
		local face = Harness.Internal.Faces.Build(rt, record, side)
		local results = {}
		sim.Spawn(function()
			for i = 1, 2 do
				local result = if client
					then face.Up.Try(buffer.create(9000))
					else face.Down.Try(player, buffer.create(33000))
				results[i] = result.Error
			end
		end)
		sim.Run(11)
		expect(results).toEqual({ "NoHandler", "NoHandler" })
	end)
end
