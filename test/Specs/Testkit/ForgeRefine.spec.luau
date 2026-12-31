--!nonstrict
-- A forged record bypasses the sender's t.Refine so the test can observe
-- the server refusing it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local Bundle = Net.Define("TestkitForgeRefine", {
	Even = Net.ToServer(t.Refine(t.U8, function(n: number)
		return n % 2 == 0
	end, "an even byte")),
})

describe("sim.Forge with t.Refine", function()
	it("forges the refused value; the server drops it and strikes", function()
		local sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 51 })
		local player = sim.Players[1]
		local received = {}
		sim.Server.Even.On(function(_player, v)
			table.insert(received, v)
		end)
		sim.Forge(player, "Even", 3)
		sim.Step()
		sim.Forge(player, "Even", 4)
		sim.Step()
		local violations = sim.Violations(player)
		sim.Destroy()
		expect(received).toEqual({ 4 })
		expect(#violations).toBe(1)
		expect(violations[1].Kind).toBe("Range")
	end)
end)
