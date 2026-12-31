--!nonstrict
-- Check how the receiver charges and evicts Latest keys and how a listener can join
-- during dispatch.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Datagram = Fakes.Sched.Datagram
local Dispatch = Fakes.Sched.Dispatch

Fakes.Hooks(JestGlobals)

describe("Datagram.AcceptLatest eviction and ceiling", function()
	it("evicts the oldest sequence key past 1,024 keys and releases its memory charge", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local ps = Fakes.PlayerState(rt, player)
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", Kind = "ToServer" })

		for i = 1, 1024 do
			expect(Datagram.AcceptLatest(rt, "U", ms, player, i, i)).toBe(true)
		end
		local atCap = ps.Memory
		expect(atCap).toBe(1024 * 40)

		-- Key 1 has the lowest sequence number, 1. Evicting it for key 1,025 must keep
		-- memory bounded.
		expect(Datagram.AcceptLatest(rt, "U", ms, player, 1025, 1025)).toBe(true)
		expect(ps.Memory).toBe(atCap)

		-- Sequence 1 is stale for key 2 but valid again for the evicted key 1.
		expect(Datagram.AcceptLatest(rt, "U", ms, player, 2, 1)).toBe(false)
		expect(Datagram.AcceptLatest(rt, "U", ms, player, 1, 1)).toBe(true)
	end)

	it("returns true without tracking when PlayerState.Charge refuses a new AcceptLatest key", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local ps = Fakes.PlayerState(rt, player)
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", Kind = "ToServer" })

		expect(Datagram.AcceptLatest(rt, "U", ms, player, "k1", 10)).toBe(true)
		expect(ps.Memory).toBe(40)

		local PlayerState = require(ReplicatedStorage.Packages.Signet.Session.PlayerState)
		local origCharge = PlayerState.Charge
		PlayerState.Charge = function()
			return false
		end
		local ok, accepted = pcall(Datagram.AcceptLatest, rt, "U", ms, player, "k2", 11)
		PlayerState.Charge = origCharge
		assert(ok, accepted)
		expect(accepted).toBe(true)
		expect(ps.Memory).toBe(40)
		-- Refusing k2 at the memory ceiling must leave no stored sequence, so 1 is
		-- still valid.
		expect(Datagram.AcceptLatest(rt, "U", ms, player, "k2", 1)).toBe(true)
	end)
end)

describe("Dispatch mid-frame subscribe receipt shift", function()
	it("shifts staged ticket receipts when an earlier listener subscribes to a pre-queued event", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		Fakes.PlayerState(rt, player)

		local preEv = Fakes.Member(rt, { Name = "Pre", Kind = "ToServer" })
		local trigger = Fakes.Member(rt, { Name = "Trigger", Kind = "ToServer" })
		local ticketed = Fakes.Member(rt, { Name = "Ticketed", Kind = "ToServer", Delivery = "Unreliable" })

		-- Leave one event waiting for preEv's first listener.
		local s0, at0 = Dispatch.StageEvent(rt, preEv, player, 1)
		s0[at0] = "queued"
		Dispatch.Run(rt)

		local unredeemed = {}
		local Tickets = require(ReplicatedStorage.Packages.Signet.Security.Tickets)
		local origUnredeemed = Tickets.Unredeemed
		Tickets.Unredeemed = function(_rt, ms, p, note, isCall)
			table.insert(unredeemed, { ms = ms, player = p, note = note, isCall = isCall })
		end

		local preSeen = {}
		Dispatch.Connect(rt, trigger, function()
			-- Connecting mid-frame must place the waiting event ahead of the staged
			-- entry with a ticket.
			Dispatch.Connect(rt, preEv, function(_p, v)
				table.insert(preSeen, v)
			end, false)
		end, false)

		local s1, at1 = Dispatch.StageEvent(rt, trigger, player, 1)
		s1[at1] = "go"
		local baseBefore = rt.Sched.Dispatch.Count
		local s2, at2 = Dispatch.StageEvent(rt, ticketed, player, 1)
		s2[at2] = "tok"
		local receipt = { "ticket-receipt" }
		Dispatch.Receipt(rt, baseBefore, receipt)

		local ok, err = pcall(Dispatch.Run, rt)
		Tickets.Unredeemed = origUnredeemed
		assert(ok, err)

		expect(preSeen).toEqual({ "queued" })
		expect(#unredeemed).toBe(1)
		expect(unredeemed[1].ms).toBe(ticketed)
		expect(unredeemed[1].note).toBe(receipt)
	end)
end)
