--!nonstrict
-- When the first listener connects, queued events must reach it before later
-- events in that frame.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("FirstListenerOrder", {
	Down = Net.ToClient(t.U8),
	Open = Net.ToClient(t.U8),
	Up = Net.ToServer(t.U8),
	Read = Net.Call(t.U8, t.U8),
	Write = Net.Call(t.U8, t.U8, { Idempotent = true }),
	Ask = Net.CallClient(t.U8, t.U8),
	Gold = Net.Value(t.U16),
})

for _, mode in Harness.Modes do
	describe("First listener (Mode " .. mode .. ")", function()
		local function loop()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local p = sim.Players[1]
			return sim, p, sim.As(p)
		end

		it("drains the pre-listener queue before later events in that frame", function()
			local sim, p, c = loop()
			local seen = {}
			c.Open.On(function()
				c.Down.On(function(v)
					table.insert(seen, v)
				end)
			end)
			sim.Server.Down.Fire(p, 1)
			sim.Step(3)
			sim.Server.Open.Fire(p, 0)
			sim.Server.Down.Fire(p, 2)
			sim.Step(3)
			expect(seen).toEqual({ 1, 2 })
		end)
	end)
end
