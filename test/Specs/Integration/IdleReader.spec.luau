--!nonstrict
-- After delivery an idle reader must release its last buffers and the client's
-- reference array.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local sims = Harness.Tracker()
afterEach(sims.Cleanup)

describe("Idle frame readers", function()
	local bundle = Net.Define("ReceiverIdleReader", { Target = Net.Duplex(Net.T.Instance.BasePart) })
	for _, mode in Harness.Modes do
		it("releases the last buffers and the client reference array after delivery in " .. mode, function()
			local sim = sims.Loopback(bundle, { Mode = mode })
			local p = sim.Players[1]
			local client = sim.As(p)
			local part = Instance.new("Part")
			part.Parent = workspace
			local got = 0
			local function receive(value)
				assert(value == part, "received the wrong part")
				got += 1
			end
			sim.Server.Target.On(function(_, value)
				receive(value)
			end)
			client.Target.On(receive)
			for _ = 1, 2 do
				client.Target.Fire(part)
				sim.Server.Target.Fire(p, part)
				sim.Step()
			end
			part:Destroy()
			expect(got).toBe(4)
			local serverReader = sim._ServerRuntime.Gate.Reader
			local clientReader = sim._ClientRuntime(p).Client._P.Reader
			expect(clientReader.RefCount).toBe(0)
			expect(clientReader.Refs[1]).toBeNil()
			expect(buffer.len(clientReader.Buf)).toBe(0)
			expect(buffer.len(serverReader.Buf)).toBe(0)
		end)
	end
end)
