--!nonstrict
-- As in testing.md, a hybrid server refuses a client with Blake3 disabled for reason
-- "Crypto". AddPlayer should return the refused player without waiting 600 frames for
-- an impossible Ready.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local Bundle = Net.Define("AddPlayerRefused", { Ping = Net.ToServer(t.U8) })

local sims = {}
afterEach(function()
	for _, sim in sims do
		sim.Destroy()
	end
	table.clear(sims)
end)

describe("sim.AddPlayer and a client the server refuses", function()
	it("returns the player, refused with Crypto, in an ordinary sim", function()
		local sim = SignetTest.Loopback(Bundle, { Players = 1 })
		table.insert(sims, sim)
		local started = sim.ServerNet.Now()
		local carol = sim.AddPlayer({ Blake3 = false })
		expect(sim.ServerNet.Now() - started < 5).toBe(true)
		expect(sim.ServerNet.Server.IsReady(carol)).toBe(false)
		local ok, why = sim.ClientNet(carol).Client.WaitReady(1)
		expect(ok).toBe(false)
		expect(why).toBe("Crypto")
		-- The first player must still reach the server after another player is refused.
		local heard = 0
		sim.Server.Ping.On(function()
			heard += 1
		end)
		sim.As(sim.Players[1]).Ping.Fire(1)
		sim.Step(2)
		expect(heard).toBe(1)
	end)

	it("still waits for a client that is only slow", function()
		local sim = SignetTest.Loopback(Bundle, { Players = 0 })
		table.insert(sims, sim)
		local dave = sim.AddPlayer({ LoadDelay = 0.5 })
		expect(sim.ServerNet.Server.IsReady(dave)).toBe(true)
	end)
end)
