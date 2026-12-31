--!nonstrict
-- SignetTest.Emit must pass every tuple argument to the listener and include the player
-- on a server face, just like a real delivery.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local Bundle = Net.Define("TestkitEmitArgs", {
	-- selene: allow(unused_variable)
	Pair = Net.ToClientArgs(function(code: number, label: string) end)(t.U8, t.String(32)),
	Action = Net.ToServer(t.U8),
})

local sim
afterEach(function()
	if sim ~= nil then
		sim.Destroy()
		sim = nil
	end
end)

describe("SignetTest.Emit", function()
	it("delivers and checks every argument of a tuple event", function()
		sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 61 })
		local client = sim.As(sim.Players[1])
		local seen = {}
		client.Pair.On(function(code, label)
			table.insert(seen, { code, label })
		end)
		SignetTest.Emit(client.Pair, 7, "hello")
		sim.Step()
		expect(seen).toEqual({ { 7, "hello" } })
		expect(function()
			SignetTest.Emit(client.Pair, 7, 123 :: any)
		end).toThrow("TestkitEmitArgs.Pair")
	end)

	it("takes the sending player first on a server face", function()
		sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 62 })
		local player = sim.Players[1]
		local seen = {}
		sim.Server.Action.On(function(from, value)
			table.insert(seen, { from, value })
		end)
		SignetTest.Emit(sim.Server.Action, player, 9)
		sim.Step()
		expect(#seen).toBe(1)
		expect(seen[1][1]).toBe(player)
		expect(seen[1][2]).toBe(9)
		expect(function()
			(SignetTest.Emit :: any)(sim.Server.Action)
		end).toThrow("pass the sending player before the data")
	end)
end)
