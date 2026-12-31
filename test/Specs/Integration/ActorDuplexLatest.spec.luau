--!nonstrict
-- A client Actor sending a Duplex Latest event writes the client-to-server wire id.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local ActorOutbox = require(Signet.Features.ActorOutbox)
local ActorIntake = require(Signet.Features.ActorIntake)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function memberByName(rt, fullName: string)
	for _, ds in rt.DefineList do
		for _, ms in ds.Members do
			if ms.FullName == fullName then
				return ms
			end
		end
	end
	error("member not found: " .. fullName)
end

local Bundle = Net.Define("ActorDuplexLatest", {
	Sync = Net.Duplex(t.U16, { Delivery = "Latest" }),
})

describe("Client Actor sending Duplex Latest event", function()
	it("writes the C2S wire id instead of id 0 and triggers no BadControl strike", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local alice = sim.Players[1]
		local clientRt = Harness.Client(sim, alice)
		local received = {}
		sim.Server.Sync.On(function(_, v)
			table.insert(received, v)
		end)

		-- Route the batch through ActorIntake on the client.
		local origSchedule = ActorOutbox.Schedule
		local origSend = clientRt.Host.ActorBridgeSend
		local origStamp = clientRt.Host.OwnerStamp
		local sent = {}
		ActorOutbox.Schedule = function() end
		clientRt.Host.OwnerStamp = function()
			return `sim|{clientRt.Clock.Cpu()}`
		end
		clientRt.Host.ActorBridgeSend = function(_owner, version, b, slots, targets, refs)
			local copy = buffer.create(buffer.len(b))
			buffer.copy(copy, 0, b)
			table.insert(sent, { version, copy, table.clone(slots), table.clone(targets), table.clone(refs) })
			return true
		end

		local ms = memberByName(clientRt, "ActorDuplexLatest.Sync")
		local err = ActorOutbox.Fire(clientRt, ms, nil, 77)
		expect(err).toBeNil()
		ActorOutbox.Flush(clientRt)
		for _, m in sent do
			ActorIntake.Accept(clientRt, m[1], m[2], m[3], m[4], m[5])
		end

		ActorOutbox.Schedule = origSchedule
		clientRt.Host.ActorBridgeSend = origSend
		clientRt.Host.OwnerStamp = origStamp

		sim.Step(4)
		expect(received).toEqual({ 77 })
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)
end)
