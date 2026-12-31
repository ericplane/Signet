--!nonstrict
-- A rekey can settle a held CallClient with Disconnected. The request must never reach
-- the client afterwards.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Const = Harness.Const
local SessionServer = require(Signet.Session.Server)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("HeldCallSettled", {
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 5 }),
})

describe("Hold.endedCall skips settled corr <= 127 after REHELLO", function()
	it("does not deliver a CallClient whose caller already settled Disconnected across Rehello", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		local session = Harness.Session(sim, alice)
		local ran = 0
		sim.As(alice).Ask.Handle(function(x)
			ran += 1
			return x + 1
		end)

		local callRes
		sim.Spawn(function()
			callRes = sim.Server.Ask.Try(alice, 7)
		end)
		-- The request is still in session.Rel with correlation id 1, which fits in one
		-- byte at or below 127.
		expect(session.RpcOut[1]).never.toBeNil()
		expect(session.Rel.Count).toBe(1)

		-- REHELLO before the flush makes Hold.Undrain return request 1
		-- to the startup queue.
		SessionServer.Rehello(serverRt, session, Const.Rehello.InboundOverflow)
		sim.Step(10)

		expect(callRes).toEqual({ Ok = false, Error = "Disconnected" })
		expect(ran).toBe(0)
	end)
end)
