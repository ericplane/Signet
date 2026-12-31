--!nonstrict
-- The first handshake fixes the profile and limits even after the player leaves. A call
-- to Net.Configure during the connection must make no difference.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local FIXED = "profile and limits are fixed once the first player handshakes"

local Bundle = Net.Define("IntegrationConfigFreeze", {
	Hit = Net.ToServer(t.U8),
})

local sim
afterEach(function()
	if sim ~= nil then
		sim.Destroy()
		sim = nil
	end
end)

for _, mode in { "Integrity", "Off" } do
	describe(`Net.Configure after the first handshake ({mode})`, function()
		it("refuses a profile change while the handshaken player is connected", function()
			sim = SignetTest.Loopback(Bundle, { Players = 1, Mode = mode })
			expect(sim.ServerNet.Server.IsReady(sim.Players[1])).toBe(true)
			expect(function()
				sim.ServerNet.Configure({ Profile = { TagBytes = 8 } })
			end).toThrow(FIXED)
		end)

		it("refuses a profile or limits change after the handshaken player has left", function()
			sim = SignetTest.Loopback(Bundle, { Players = 1, Mode = mode })
			local alice = sim.Players[1]
			expect(sim.ServerNet.Server.IsReady(alice)).toBe(true)
			sim.RemovePlayer(alice)
			sim.Step(2)
			expect(function()
				sim.ServerNet.Configure({ Profile = { TagBytes = 8 } })
			end).toThrow(FIXED)
			expect(function()
				sim.ServerNet.Configure({ Server = { Limits = { RelFps = 30 } } })
			end).toThrow(FIXED)
		end)

		it("still takes a live key after that player has left, before and after the refusal", function()
			sim = SignetTest.Loopback(Bundle, { Players = 1, Mode = mode })
			sim.RemovePlayer(sim.Players[1])
			sim.ServerNet.Configure({ Server = { OutboundBurst = 90000 } })
			expect(function()
				sim.ServerNet.Configure({ Profile = { TagBytes = 8 } })
			end).toThrow(FIXED)
			sim.ServerNet.Configure({ Server = { Policy = "Report" } })
		end)

		it("gives the same answer when an earlier Configure ran while the player was connected", function()
			sim = SignetTest.Loopback(Bundle, { Players = 1, Mode = mode })
			local alice = sim.Players[1]
			sim.ServerNet.Configure({ Server = { Policy = "Report" } })
			sim.RemovePlayer(alice)
			sim.Step(2)
			expect(function()
				sim.ServerNet.Configure({ Profile = { TagBytes = 8 } })
			end).toThrow(FIXED)
		end)

		it("still accepts a profile change before any handshake", function()
			sim = SignetTest.Loopback(Bundle, { Players = 0, Mode = mode })
			sim.ServerNet.Configure({ Profile = { TagBytes = 8 } })
			local alice = sim.AddPlayer()
			expect(sim.ServerNet.Server.IsReady(alice)).toBe(true)
		end)
	end)
end
