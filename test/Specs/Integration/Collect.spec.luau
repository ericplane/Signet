--!nonstrict
-- A weak key can stay alive through its value. Released simulations must
-- still be collectible.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Net = Harness.Net
local SignetTest = Harness.SignetTest
local MockNet = Harness.MockNet
local t = Net.T

local Bundle = Net.Define("IntegrationCollect", {
	Hit = Net.ToServer(t.U8),
	Score = Net.ToClient(t.U8),
})
local Features = Net.Define("IntegrationCollectFeatures", {
	Round = Net.Value(t.U16),
	Claim = Net.ToServer(t.Ticket("Collect")),
	Swing = Net.ToServer(t.U8),
	Note = Net.ToClient(t.U8),
})

-- The first cycle may mark the probes before we release them. Run three full cycles and
-- return false if one fails to finish.
local function collect(): boolean
	for _ = 1, 3 do
		local sentinel = setmetatable({}, { __mode = "k" })
		sentinel[{}] = true
		local spins = 0
		while next(sentinel) ~= nil do
			local _ = table.create(32)
			spins += 1
			if spins > 50000000 then
				return false
			end
		end
	end
	return true
end

local function alive(probe: { [any]: string }): { string }
	local out = {}
	for _, label in probe do
		table.insert(out, label)
	end
	table.sort(out)
	return out
end

describe("dropped sims are collected", function()
	it("a destroyed Loopback goes with its fake players, runtimes and faces", function()
		local probe = setmetatable({}, { __mode = "k" })
		local function build(i: number)
			local sim = SignetTest.Loopback(Bundle, { Players = 2 })
			local got = {}
			sim.Server.Hit.On(function(_player, value)
				table.insert(got, value)
			end)
			sim.As(sim.Players[1]).Hit.Fire(7)
			sim.Server.Score.FireAll(9)
			sim.Step(3)
			expect(got).toEqual({ 7 })
			expect(sim.Players[1]:GetNetworkPing()).toBe(MockNet.Ping(sim._MockNet))
			probe[sim] = `sim{i}`
			probe[sim.ServerNet] = `ServerNet{i}`
			probe[sim._ServerRuntime] = `ServerRuntime{i}`
			probe[sim.Server.Hit] = `face{i}`
			for j, player in sim.Players do
				probe[player] = `sim{i} player{j}`
			end
			sim.Destroy()
		end
		for i = 1, 3 do
			build(i)
		end
		expect(collect()).toBe(true)
		expect(alive(probe)).toEqual({})
	end)

	it("a MockNet dropped without Destroy goes with its players", function()
		local probe = setmetatable({}, { __mode = "k" })
		local function build()
			local net = MockNet.New()
			probe[net] = "net"
			for j = 1, 3 do
				local player = MockNet.AddPlayer(net)
				expect(player:GetNetworkPing()).toBe(MockNet.Ping(net))
				probe[player] = `player{j}`
			end
		end
		build()
		expect(collect()).toBe(true)
		expect(alive(probe)).toEqual({})
	end)

	it("a destroyed Loopback goes with the state of Values, tickets, guards and groups it used", function()
		local Guards = require(ReplicatedStorage.Packages.SignetGuards)
		local probe = setmetatable({}, { __mode = "k" })
		local function build(i: number)
			local sim = SignetTest.Loopback(Bundle, { Players = 2, Defines = { Features } })
			local alice = sim.Players[1]
			local features = sim.ServerOf(Features)
			features.Round.Set(i)
			local claimed, swings = 0, 0
			features.Claim.On(function()
				claimed += 1
			end)
			features.Swing.Guard(Guards.Cooldown(0.5, {
				Key = function(_, v)
					return v
				end,
			}))
			features.Swing.On(function()
				swings += 1
			end)
			local group = sim.ServerNet.Group(`IntegrationCollect{i}`)
			group:Add(alice)
			features.Note.FireGroup(group, 1)
			local face = sim.AsOf(Features, alice)
			face.Claim.Fire(sim.ServerNet.Server.Issue(alice, "Collect"))
			face.Swing.Fire(3)
			sim.Step(3)
			expect(claimed).toBe(1)
			expect(swings).toBe(1)
			probe[sim] = `sim{i}`
			probe[sim._ServerRuntime] = `ServerRuntime{i}`
			probe[alice] = `sim{i} alice`
			probe[group] = `group{i}`
			sim.Destroy()
		end
		for i = 1, 2 do
			build(i)
		end
		expect(collect()).toBe(true)
		expect(alive(probe)).toEqual({})
	end)

	it("a face held alone still knows its runtime and member", function()
		local function build()
			local sim = SignetTest.Loopback(Bundle, { Players = 1 })
			local face = sim.Server.Hit
			sim.Destroy()
			return face
		end
		local face = build()
		expect(collect()).toBe(true)
		local rt, ms, side = Net._Internal.FaceInfo(face)
		expect(rt).never.toBeNil()
		expect(ms).never.toBeNil()
		expect(side).toBe("Server")
		expect(tostring(face)).toBe("Signet.Face(IntegrationCollect.Hit, Server)")
	end)
end)
