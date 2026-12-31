--!nonstrict
-- When a rekey drops queued Bulk records, the session must also forget which records
-- still have canonical ids.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Const = Harness.Const
local SessionServer = require(Signet.Session.Server)
local SessionClient = require(Signet.Session.Client)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("BulkRekey", {
	Bulk = Net.ToClient(t.U16, { Priority = "Bulk", QueueBeforeReady = true }),
	Debt = Net.ToClient(t.Buffer(4500), { Broadcast = "Always" }),
})

describe("Server.dropOldSession clears _BulkCanon when dropping session.Bulk", function()
	it("does not double-salt Priority = Bulk records after a rekey drops queued canonical Bulk records", function()
		local sim = track.Loopback(Bundle, {
			Mode = "Integrity",
			Config = { Server = { OutboundBytesPerSecond = 128, OutboundBurst = 2048 } },
		})
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		local clientRt = Harness.Client(sim, alice)
		local session = Harness.Session(sim, alice)

		-- REHELLO clears DrainComplete so the next Bulk record queues with its
		-- canonical id.
		SessionServer.Rehello(serverRt, session, Const.Rehello.InboundOverflow)
		sim.Server.Bulk.Fire(alice, 111)
		expect((session :: any)._BulkCanon).toBe(1)
		-- A broadcast takes the main bucket down to its -2048 byte floor. Recovery
		-- takes 16 seconds at 128 bytes per second. Reliable traffic can drain through
		-- Reserve, but Bulk needs spare main tokens.
		sim.Server.Debt.FireAll(buffer.create(4200))
		Harness.StepUntil(sim, function()
			return session.DrainComplete
		end, 600, "the drain")
		expect(session.Bulk.Count >= session.Bulk.Head).toBe(true)
		expect((session :: any)._BulkCanon).toBe(1)

		-- The 5 second NewKeyCooldown ends while the bucket is still in debt, so the
		-- rekey finds Bulk queued.
		sim.Run(5.5)
		expect(session.DrainComplete).toBe(true)
		expect(session.Bulk.Count >= session.Bulk.Head).toBe(true)
		SessionClient.OnRehello(clientRt, Const.Rehello.InboundOverflow)
		-- Raise the budget so the new session can start without waiting for the debt.
		sim.ServerNet.Configure({ Server = { OutboundBytesPerSecond = 200000, OutboundBurst = 200000 } })
		sim.Step(10)

		expect((session :: any)._BulkCanon or 0).toBe(0)
		local got = {}
		sim.As(alice).Bulk.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.Bulk.Fire(alice, 777)
		sim.Step(5)
		expect(got).toEqual({ 777 })
	end)
end)
