--!nonstrict
-- Revocation counts a NotGranted drop only for a client Latest slot that still has an
-- update to send.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Datagram = require(Signet.Sched.Datagram)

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

local Main = Net.Define("RevokeLatestMain", { Ping = Net.ToClient(t.U8) })
local Dyn = Net.Define("RevokeLatestDyn", {
	Pos = Net.ToServer(t.U16, { Delivery = "Latest" }),
}, { Audience = "Granted" })

describe("Client purgeDefine and Datagram.Clear", function()
	it("does not miscount already-sent idle Latest slots as NotGranted drops on Revoke", function()
		local sim = track.Loopback(Dyn, { Defines = { Main, Dyn } })
		local alice = sim.Players[1]
		local clientRt = Harness.Client(sim, alice)

		sim.ServerNet.Server.Grant(alice, "RevokeLatestDyn")
		sim.Step(5)

		-- Flush the update to leave its slot idle.
		sim.As(alice).Pos.Fire(123)
		sim.Step(3)
		expect(Datagram.PendingCount(clientRt, clientRt.Client.Latest)).toBe(0)

		-- The update already left, so revocation must leave the NotGranted count at 0.
		sim.ServerNet.Server.Revoke(alice, "RevokeLatestDyn")
		sim.Step(5)

		local ms = memberByName(clientRt, "RevokeLatestDyn.Pos")
		expect(ms.Stats.Dropped.NotGranted).toBe(0)
	end)
end)
