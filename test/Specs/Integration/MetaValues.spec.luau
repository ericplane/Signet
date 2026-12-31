--!nonstrict
-- Proxy iteration and invalid array lengths exercise collection checks on real sends.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationMetaValues", {
	Blob = Net.ToClient(t.Unknown(256)),
	Points = Net.ToClient(t.Array(t.U8, 64), { Delivery = "Unreliable", Chunk = true }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function readOnly(data: { [any]: any }): any
	return setmetatable({}, {
		__index = data,
		__iter = function()
			return next, data
		end,
		__len = function()
			return #data
		end,
		__newindex = function()
			error("read-only")
		end,
	})
end

describe("values with metatables", function()
	it("a read-only proxy in a t.Unknown arrives with its data", function()
		local sim = track.Loopback(Bundle)
		local got = {}
		sim.As(sim.Players[1]).Blob.On(function(value)
			table.insert(got, value)
		end)
		sim.Server.Blob.FireAll(readOnly({ 10, 20, 30 }))
		sim.Server.Blob.FireAll(readOnly({ score = 5, list = readOnly({ 1, 2 }) }))
		sim.Step(3)
		expect(got).toEqual({ { 10, 20, 30 }, { score = 5, list = { 1, 2 } } })
	end)

	it("a chunked array whose __len lies is refused, and a later send still arrives", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local got = {}
		sim.As(alice).Points.On(function(points)
			for _, p in points do
				table.insert(got, p)
			end
		end)
		for _, n in { -1, math.huge, 0 / 0, 2.5 } do
			local lying = setmetatable({ 1, 2, 3 }, {
				__len = function()
					return n
				end,
			})
			expect(function()
				sim.Server.Points.Fire(alice, lying)
			end).toThrow("IntegrationMetaValues.Points.Fire")
			expect(function()
				sim.Server.Points.FireAll(lying)
			end).toThrow("IntegrationMetaValues.Points.FireAll")
		end
		sim.Server.Points.Fire(alice, { 4, 5 })
		sim.Step(3)
		expect(got).toEqual({ 4, 5 })
	end)
end)
