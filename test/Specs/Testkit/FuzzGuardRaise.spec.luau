--!nonstrict
-- An error in a Guard must fail the Fuzz case just like an error
-- in a listener or handler.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local Bundle = Net.Define("FuzzGuardRaise", {
	Spend = Net.ToServer({ coins = t.U16 }, { RateLimit = { PerSecond = 600, Burst = 600 } }),
	Ask = Net.Call(t.U8, t.U8, { RateLimit = { PerSecond = 600, Burst = 600 } }),
})

-- A busy machine can hold up a frame for longer than the default budget of 50 ms.
local PATIENT = { Server = { HandlerCpu = { PerSecond = 1, Burst = 1 } } }

local sims = {}
afterEach(function()
	for _, sim in sims do
		sim.Destroy()
	end
	table.clear(sims)
end)
local function loopback()
	local sim = SignetTest.Loopback(Bundle, { Players = 1, Config = PATIENT })
	table.insert(sims, sim)
	return sim
end

describe("SignetTest.Fuzz and a guard that raises", function()
	it("fails the case of an event whose guard raises", function()
		local sim = loopback()
		local wallet = { coins = 100 } :: any
		sim.Server.Spend.Guard(function(_, spend)
			-- Once the wallet has enough coins, the check reaches
			-- the missing wallet.limit.
			return wallet.coins >= spend.coins and wallet.limit.daily > 0
		end)
		sim.Server.Spend.On(function() end)
		local report = SignetTest.Fuzz(sim, "Spend", { Cases = 40, Raise = false })
		local failure = report.Failure
		expect(failure).never.toBeNil()
		expect(failure.Kind).toBe("HandlerError")
		expect(failure.Message).toMatch("attempt to index nil with 'daily'")
		expect(failure.Message).toMatch("raised in a Guard")
		expect(failure.Shrunk).toEqual({ coins = 0 })
	end)

	it("fails the case of a call whose guard raises, and leaves the guard as it was", function()
		local sim = loopback()
		local calls = 0
		sim.Server.Ask.Guard(function(_, n)
			calls += 1
			if n > 200 then
				error("guard bug")
			end
			return true
		end)
		sim.Server.Ask.Handle(function(_, n)
			return n
		end)
		local report = SignetTest.Fuzz(sim, "Ask", { Cases = 60, Raise = false })
		expect(report.Failure).never.toBeNil()
		expect(report.Failure.Kind).toBe("HandlerError")
		expect(report.Failure.Message).toMatch("guard bug")
		-- After the run the Guard must still work. An ordinary refusal should leave the
		-- case successful.
		local before = calls
		local reply = sim.Await(function()
			return sim.As(sim.Players[1]).Ask.Try(7)
		end)
		expect(reply).toEqual({ Ok = true, Value = 7 })
		expect(calls).toBe(before + 1)
	end)

	it("fails a race whose other event has the guard that raises", function()
		local sim = loopback()
		sim.Server.Ask.Handle(function(_, n)
			sim.Wait(0.2)
			return n
		end)
		sim.Server.Spend.Guard(function()
			error("spend guard bug")
		end)
		sim.Server.Spend.On(function() end)
		local report = SignetTest.Fuzz(sim, "Ask", {
			Cases = 2,
			Race = { Copies = 1, With = { "Spend" } },
			Raise = false,
			Shrinks = 0,
		})
		expect(report.Failure).never.toBeNil()
		expect(report.Failure.Message).toMatch("spend guard bug")
	end)

	it("fails a guard whose error cannot be read", function()
		local sim = loopback()
		sim.Server.Spend.Guard(function()
			error(setmetatable({}, {
				__tostring = function()
					error("no text")
				end,
			}))
		end)
		sim.Server.Spend.On(function() end)
		local report = SignetTest.Fuzz(sim, "Spend", { Cases = 1, Raise = false, Shrinks = 0 })
		expect(report.Failure).never.toBeNil()
		expect(report.Failure.Message).toMatch("raised in a Guard")
	end)

	it("still counts a guard that refuses, without failing", function()
		local sim = loopback()
		sim.Server.Spend.Guard(function(_, spend)
			return spend.coins < 1000
		end)
		sim.Server.Spend.On(function() end)
		local report = SignetTest.Fuzz(sim, "Spend", { Cases = 40 })
		expect(report.Failure).toBeNil()
		expect(report.Accepted + report.Refused).toBe(40)
		expect(report.Refused > 0).toBe(true)
	end)
end)
