--!nonstrict
-- Latest must survive group key rotation with signed and unsigned frames. Unicast and
-- broadcast keep separate histories for the same key.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("LatestRotationProfiles", {
	Gold = Net.Value(t.U16, { Default = 0 }),
	Read = Net.Call(t.U8, t.U8, { Timeout = 1, CancelOnTimeout = true }),
	Write = Net.Call(t.U8, t.U32, { Idempotent = true }),
	Move = Net.ToClient({ id = t.U8, n = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
	Pulse = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Up = Net.ToServer(t.U8),
})

describe("Latest across rotation", function()
	for _, s2c in { "Unsigned", "Signed" } do
		it("delays one Latest datagram across rotation " .. s2c, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Profile = { ServerToClient = s2c } } })
			local p = sim.Players[1]
			local rt = Harness.Server(sim)
			local transport = rt.Transport
			local send = transport.FireAllClients
			local seen, ticks = {}, {}
			sim.As(p).Move.On(function(v)
				table.insert(seen, v.n)
			end)
			sim.As(p).Pulse.On(function(v)
				table.insert(ticks, v)
			end)
			sim.Run(5.2)
			for i = 1, 4 do
				sim.Server.Pulse.FireAll(i)
				Harness.Frames(sim, 2)
			end
			local delayed
			transport.FireAllClients = function(lane, data, ...)
				if lane == "V" and delayed == nil then
					delayed = buffer.create(buffer.len(data))
					buffer.copy(delayed, 0, data)
					return
				end
				return send(lane, data, ...)
			end
			local before = rt.GroupKey.Keys.Epoch
			sim.Server.Move.FireAll({ id = 1, n = 1 })
			sim.Server.Pulse.FireAll(5)
			Harness.Frames(sim, 2)
			expect(delayed ~= nil).toBe(true)
			sim.ServerNet.Server.RotateGroupKey()
			Harness.Frames(sim, 5)
			expect(rt.GroupKey.Keys.Epoch).never.toBe(before)
			sim.Server.Move.FireAll({ id = 1, n = 2 })
			Harness.Frames(sim, 3)
			expect(seen).toEqual({ 2 })
			send("V", delayed)
			Harness.Frames(sim, 3)
			sim.Server.Move.FireAll({ id = 1, n = 3 })
			Harness.Frames(sim, 3)
			expect(ticks).toEqual({ 1, 2, 3, 4, 5 })
			expect(seen).toEqual({ 2, 3 })
		end)
	end
end)

local LaneBundle = Net.Define("LatestRotationLanes", {
	Move = Net.ToClient(t.U8, { Delivery = "Latest" }),
	Ping = Net.ToServer(t.U8),
	Buy = Net.Call(t.U8, t.U32, { Idempotent = true }),
})

describe("Latest lanes", function()
	it("characterizes independent unicast and broadcast Latest streams", function()
		local sim = track.Loopback(LaneBundle, { Mode = "Integrity" })
		local p = sim.Players[1]
		local seen = {}
		sim.As(p).Move.On(function(v)
			table.insert(seen, v)
		end)
		local transport = Harness.Server(sim).Transport
		local send = transport.FireAllClients
		local delayed
		transport.FireAllClients = function(lane, data, ...)
			if lane == "V" and delayed == nil then
				delayed = buffer.create(buffer.len(data))
				buffer.copy(delayed, 0, data)
				return
			end
			return send(lane, data, ...)
		end
		sim.Server.Move.FireAll(1)
		sim.Step(3)
		sim.Server.Move.Fire(p, 2)
		sim.Step(3)
		expect(seen).toEqual({ 2 })
		send("V", delayed)
		sim.Step(3)
		expect(seen).toEqual({ 2, 1 })
	end)
end)
