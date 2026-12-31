--!nonstrict
-- Only storing a new reply can evict a saved reply. A refused request must
-- leave it available.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("IdempotentEviction", {
	Down = Net.ToClient(t.U8),
	Open = Net.ToClient(t.U8),
	Up = Net.ToServer(t.U8),
	Read = Net.Call(t.U8, t.U8),
	Write = Net.Call(t.U8, t.U8, { Idempotent = true }),
	Ask = Net.CallClient(t.U8, t.U8),
	Gold = Net.Value(t.U16),
})

for _, mode in Harness.Modes do
	describe("Idempotent replies (Mode " .. mode .. ")", function()
		local function loop()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local p = sim.Players[1]
			return sim, p, sim.As(p)
		end

		it("a rejected new request cannot evict a recent stored reply", function()
			local sim, _, c = loop()
			local runs = 0
			sim.Server.Write.Guard(function(_, v)
				return v ~= 65
			end)
			sim.Server.Write.Handle(function()
				runs += 1
				return runs
			end)
			local function send(i)
				return sim.Await(function()
					return c.Write.Try(i, { Key = "order-" .. i })
				end)
			end
			for i = 1, 64 do
				expect(send(i).Value).toBe(i)
				Harness.Frames(sim, 3)
			end
			expect(send(65).Error).toBe("Rejected")
			expect(send(1).Value).toBe(1)
			expect(runs).toBe(64)
		end)
	end)
end
