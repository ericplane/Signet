--!nonstrict
-- An Instance can disappear while a reply is in flight. Only that call should fail to
-- decode, leaving the rest of the frame intact.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("CallReplyRace", {
	RelS2C = Net.ToClient(t.U16),
	RelC2S = Net.ToServer(t.U16),
	GetPart = Net.Call(t.None, t.Instance.BasePart),
	ClientPart = Net.CallClient(t.None, t.Instance.BasePart),
})

describe("Rpc.OnResponse race status preserves unrelated Reliable events in same R frame", function()
	it("S2C: InstanceMissing in Call reply does not roll back Reliable events in the same R frame", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local part = Instance.new("Part")
		part.Parent = workspace

		local received = {}
		sim.As(alice).RelS2C.On(function(v)
			table.insert(received, v)
		end)
		sim.Server.GetPart.Handle(function(player)
			sim.Server.RelS2C.Fire(player, 111)
			return part
		end)

		-- Simulate a Part that streams out or is destroyed in flight. Roblox delivers
		-- its ref as nil on the client's R lane.
		local serverRt = Harness.Server(sim)
		local origFire = serverRt.Transport.FireClient
		local dropped = false
		serverRt.Transport.FireClient = function(lane, player, frame, ...)
			if lane == "R" and select("#", ...) > 0 and not dropped then
				dropped = true
				origFire(lane, player, frame, nil)
				return
			end
			origFire(lane, player, frame, ...)
		end

		local result
		sim.Spawn(function()
			result = sim.As(alice).GetPart.Try()
		end)
		-- Queue a second reliable event after the reply to check delivery on both sides
		-- of the bad reply.
		sim.Step(2)
		sim.Server.RelS2C.Fire(alice, 222)
		sim.Step(5)

		serverRt.Transport.FireClient = origFire
		part:Destroy()
		expect(dropped).toBe(true)
		expect(result).toEqual({ Ok = false, Error = "BadResponse" })
		expect(received).toEqual({ 111, 222 })
	end)

	it("C2S: InstanceMissing in CallClient reply does not roll back Reliable events or strike player", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local part = Instance.new("Part")
		part.Parent = workspace

		local received = {}
		sim.Server.RelC2S.On(function(_, v)
			table.insert(received, v)
		end)
		sim.As(alice).ClientPart.Handle(function()
			sim.As(alice).RelC2S.Fire(333)
			return part
		end)

		local clientRt = Harness.Client(sim, alice)
		local origFire = clientRt.Transport.FireServer
		local dropped = false
		clientRt.Transport.FireServer = function(lane, frame, ...)
			if lane == "R" and select("#", ...) > 0 and not dropped then
				dropped = true
				origFire(lane, frame, nil)
				return
			end
			origFire(lane, frame, ...)
		end

		local result
		sim.Spawn(function()
			result = sim.Server.ClientPart.Try(alice)
		end)
		sim.Step(6)

		clientRt.Transport.FireServer = origFire
		part:Destroy()
		expect(dropped).toBe(true)
		expect(result).toEqual({ Ok = false, Error = "BadResponse" })
		expect(received).toEqual({ 333 })
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)
end)
