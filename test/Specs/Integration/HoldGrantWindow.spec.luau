--!nonstrict
-- Each late announcement starts its own 30-second wait for acknowledgement.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Main = Net.Define("HoldGrantWindowMain", {
	Tick = Net.ToClient(t.U8),
})
local Admin = Net.Define("HoldGrantWindowAdmin", {
	Cmd = Net.ToClient(t.U16),
}, { Audience = "Granted" })

describe("Late Grant Hold.Expire window and Revoke/re-Grant", function()
	it("gives a define granted after 30 s its own 30 s ACK window instead of expiring immediately", function()
		local sim = track.Loopback(Admin, { Defines = { Main, Admin } })
		local alice = sim.Players[1]
		local got = {}
		sim.As(alice).Cmd.On(function(v)
			table.insert(got, v)
		end)

		-- Let 35 seconds pass so the connection is older than the 30-second
		-- NotRequiredSeconds window.
		sim.Run(35)

		-- Hold client R frames so Hold.Expire runs before DEFINE_ACK returns.
		local clientRt = Harness.Client(sim, alice)
		local origFire = clientRt.Transport.FireServer
		local heldC2S = {}
		local delayC2S = true
		clientRt.Transport.FireServer = function(lane, frame, ...)
			if lane == "R" and delayC2S then
				local copy = buffer.create(buffer.len(frame))
				buffer.copy(copy, 0, frame)
				table.insert(heldC2S, { copy, table.pack(...) })
				return
			end
			origFire(lane, frame, ...)
		end

		sim.ServerNet.Server.Grant(alice, "HoldGrantWindowAdmin")
		sim.Server.Cmd.Fire(alice, 42)

		-- A two-second wait covers the one-second Hold.Expire interval while leaving
		-- most of the new 30-second window.
		sim.Run(2)

		delayC2S = false
		clientRt.Transport.FireServer = origFire
		for _, item in heldC2S do
			origFire("R", item[1], table.unpack(item[2], 1, item[2].n))
		end
		sim.Step(5)

		expect(got).toEqual({ 42 })
	end)

	it("holds records sent right after Revoke + re-Grant until DEFINE_ACK instead of dropping NotGranted", function()
		local sim = track.Loopback(Admin, { Defines = { Main, Admin } })
		local alice = sim.Players[1]
		local got = {}
		sim.As(alice).Cmd.On(function(v)
			table.insert(got, v)
		end)

		sim.ServerNet.Server.Grant(alice, "HoldGrantWindowAdmin")
		sim.Step(5)
		sim.Server.Cmd.Fire(alice, 1)
		sim.Step(3)
		expect(got).toEqual({ 1 })

		sim.ServerNet.Server.Revoke(alice, "HoldGrantWindowAdmin")
		sim.Step(5)

		-- Send immediately after the new grant while DEFINE_ACK is still outstanding.
		sim.ServerNet.Server.Grant(alice, "HoldGrantWindowAdmin")
		sim.Server.Cmd.Fire(alice, 99)
		sim.Step(10)

		expect(got).toEqual({ 1, 99 })
	end)
end)
