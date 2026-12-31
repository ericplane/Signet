--!nonstrict
-- If the other side has yet to register the define, a call in either direction ends
-- with NoHandler after about 5 seconds.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Base = Net.Define("NoHandlerWaitBase", { Ping = Net.ToServer(t.U8) })
local Late = Net.Define("NoHandlerWaitLate", {
	Up = Net.Call(t.U8, t.U8, { Timeout = 20 }),
	Down = Net.CallClient(t.U8, t.U8, { Timeout = 20 }),
})
local lateRecord = Harness.Internal.BundleRecord(Late)

for _, mode in Harness.Modes do
	describe(`NoHandler wait for a define the other side has not registered (Mode {mode})`, function()
		it("client call: ends NoHandler after about 5 s, not after its 20 s Timeout", function()
			local Runtime = Harness.Internal.Runtime
			local Faces = Harness.Internal.Faces
			local sim = track.Loopback(Base, { Mode = mode })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			Runtime.Register(client, lateRecord)
			local face = Faces.Build(client, lateRecord, "Client")
			local result, took
			local started = Harness.MockNet.Now(sim._MockNet)
			sim.Spawn(function()
				result = face.Up.Try(1)
				took = Harness.MockNet.Now(sim._MockNet) - started
			end)
			for _ = 1, 30 do
				if result ~= nil then
					break
				end
				sim.Run(1)
			end
			expect(result).toEqual({ Ok = false, Error = "NoHandler" })
			expect(math.floor(took + 0.25)).toBe(5) -- seconds waited
		end)

		it("server call: ends NoHandler after about 5 s (the control)", function()
			local Runtime = Harness.Internal.Runtime
			local Faces = Harness.Internal.Faces
			local sim = track.Loopback(Base, { Mode = mode })
			local alice = sim.Players[1]
			local server = Harness.Server(sim)
			Runtime.Register(server, lateRecord)
			local face = Faces.Build(server, lateRecord, "Server")
			sim.Step(3)
			local result, took
			local started = Harness.MockNet.Now(sim._MockNet)
			sim.Spawn(function()
				result = face.Down.Try(alice, 1)
				took = Harness.MockNet.Now(sim._MockNet) - started
			end)
			for _ = 1, 30 do
				if result ~= nil then
					break
				end
				sim.Run(1)
			end
			expect(result).toEqual({ Ok = false, Error = "NoHandler" })
			expect(math.floor(took + 0.25)).toBe(5) -- seconds waited
		end)
	end)
end
