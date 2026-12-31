--!nonstrict
-- Joins, departures, mocks and listeners in a simulation must behave
-- as they do on a live server.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local Bundle = Net.Define("TestkitSimLifecycle", {
	Count = Net.Call(t.None, t.U16),
	Shop = { Buy = Net.Call(t.U8, t.U8) },
	Score = Net.ToClient(t.U16),
})

local sim
afterEach(function()
	if sim ~= nil then
		sim.Destroy()
		sim = nil
	end
end)

describe("a sim's players", function()
	it("lists a new player and has its client by the time PlayerAdded fires", function()
		sim = SignetTest.Loopback(Bundle, { Mode = "Off", Players = 0 })
		local listedAt, hasClient
		sim.OnPlayerAdded(function(player)
			listedAt = table.find(sim.Players, player)
			hasClient = pcall(sim.As, player)
		end)
		local player = sim.AddPlayer()
		expect(listedAt).toBe(1)
		expect(hasClient).toBe(true)
		expect(sim.ServerNet.Server.IsReady(player)).toBe(true)
	end)

	it("survives a PlayerAdded listener that removes the player", function()
		sim = SignetTest.Loopback(Bundle, { Mode = "Off", Players = 0, Manual = true })
		sim.OnPlayerAdded(function(player)
			sim.RemovePlayer(player)
		end)
		local player = sim.AddPlayer()
		sim.Step(2)
		expect(#sim.Players).toBe(0)
		expect(player.Parent).toBeNil()
	end)

	it("drops a kicked player from the sim as it drops a removed one", function()
		sim = SignetTest.Loopback(Bundle, { Mode = "Off", Config = { Server = { Policy = "Kick" } } })
		local player = sim.Players[1]
		local client = sim._ClientRuntime(player)
		sim.ServerNet.Server.Flag(player, "test leave", "Critical")
		sim.Run(0.1)
		expect(player.Parent).toBeNil()
		expect(sim.ServerNet.Server.IsReady(player)).toBe(false)
		expect(#sim.Players).toBe(0)
		expect(client.State).toBe("Stopped")
		expect(function()
			sim.As(player)
		end).toThrow("not a player")
	end)

	it("calls a removal listener once when it removes the player again", function()
		sim = SignetTest.Loopback(Bundle, { Mode = "Off" })
		local calls = 0
		sim.OnPlayerRemoving(function(player)
			calls += 1
			if calls == 1 then
				sim.RemovePlayer(player)
			end
		end)
		sim.RemovePlayer(sim.Players[1])
		expect(calls).toBe(1)
		expect(#sim.Players).toBe(0)
	end)
end)

describe("a sim's listeners and mocks", function()
	it("lets a Ready listener wait on simulated time", function()
		sim = SignetTest.Loopback(Bundle, { Mode = "Off", Players = 0 })
		local waited
		sim.ServerNet.Server.OnReady(function()
			local ok, value = pcall(sim.Wait, 0.1)
			waited = if ok then value else tostring(value)
		end)
		sim.AddPlayer()
		sim.Run(0.25)
		expect(type(waited)).toBe("number")
		expect(waited).toBeGreaterThanOrEqual(0.09)
	end)

	it("iterates a mock to the same members as indexing it", function()
		sim = SignetTest.Loopback(Bundle, { Mode = "Off" })
		local client = sim.As(sim.Players[1])
		local mock = SignetTest.Mock(client, {
			Count = function()
				return 51
			end,
			["Shop.Buy"] = function(n)
				return n + 1
			end,
		})
		local entries, n = {}, 0
		for name, value in mock do
			n += 1
			assert(n <= 3, "the mock's iterator did not stop")
			entries[name] = value
		end
		expect(entries.Count == mock.Count).toBe(true)
		expect(entries.Shop == mock.Shop).toBe(true)
		expect(entries.Score == client.Score).toBe(true)
		n = 0
		for name, value in mock.Shop do
			n += 1
			assert(n <= 1, "the nested mock's iterator did not stop")
			expect(value == mock.Shop[name]).toBe(true)
		end
		expect(n).toBe(1)
	end)

	it("leaves a stopped runtime's debug tap off when a trace disconnects afterwards", function()
		sim = SignetTest.Loopback(Bundle, { Mode = "Off" })
		local rt = sim._ServerRuntime
		local first = sim.ServerNet.Debug.Trace("TestkitSimLifecycle.*")
		local second = sim.ServerNet.Debug.Trace("*.Score")
		expect(type(rt.Debug.Tap)).toBe("function")
		sim.Destroy()
		sim = nil
		expect(rt.Debug.Tap).toBeNil()
		first:Disconnect()
		expect(rt.Debug.Tap).toBeNil()
		second:Disconnect()
		expect(rt.Debug.Tap).toBeNil()
	end)

	it("a client's WaitReady gives up after 30 seconds by default, startup included", function()
		sim = SignetTest.Loopback(Bundle, { Mode = "Off", Manual = true, LoadDelay = 60 })
		local client = sim.ClientNet(sim.Players[1]).Client
		local start = sim.ServerNet.Now()
		local ok, failure = sim.Await(function()
			return client.WaitReady()
		end, 1900)
		local waited = sim.ServerNet.Now() - start
		expect(ok).toBe(false)
		expect(failure).toBe("Timeout")
		expect(waited).toBeGreaterThanOrEqual(30 - 1e-8)
		expect(waited).toBeLessThan(30.04)
	end)
end)
