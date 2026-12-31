--!nonstrict
-- Fanout marks each session that receives a copy. The next flush should visit only
-- those sessions.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Fanout = Fakes.Sched.Fanout
local Flush = Fakes.Sched.Flush
local Stream = Fakes.Sched.Stream

local function beat(rt)
	Fakes.Advance(rt, 1 / 60)
	Flush.Heartbeat(rt, 1 / 60)
end

-- Start with a full walk of six ready players and one define covering every delivery
-- mode.
local function crowd()
	local rt = Fakes.Runtime("Server")
	local ds = Fakes.Define(rt)
	local sessions, players = {}, {}
	for i = 1, 6 do
		players[i] = Fakes.Player()
		sessions[i] = Fakes.Session(rt, players[i], { Salt = i })
		Fakes.Ack(sessions[i], ds)
		table.insert(rt.Sched.SafeList, sessions[i])
	end
	rt.Sched.ActivePlayers = 6
	local members = {
		Reliable = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 }),
		Unreliable = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Delivery = "Unreliable" }),
		Latest = Fakes.Member(rt, { Define = ds, GlobalS2C = 5, Delivery = "Latest" }),
		Unordered = Fakes.Member(rt, { Define = ds, GlobalS2C = 6, Delivery = "Unordered" }),
		Bulk = Fakes.Member(rt, { Define = ds, GlobalS2C = 7, Priority = "Bulk" }),
	}
	Flush.MarkDirty(rt)
	beat(rt)
	rt.Transport.Fired = {}
	return rt, players, sessions, members, ds
end

-- A control record queued without a mark leaves only when a flush visits its session.
local function trap(session)
	Stream.AppendRaw(session.Ctrl, buffer.fromstring("\0\10\1"), 0, 3, nil, 0, 0, nil, 0)
end

local function marked(rt, sessions)
	local got = {}
	for i, session in rt.Sched.Active do
		got[i] = table.find(sessions, session)
	end
	return got
end

local function reached(rt, players)
	local got = {}
	for i, player in players do
		for _, call in rt.Transport.Fired do
			if call.Player == player then
				table.insert(got, i)
				break
			end
		end
	end
	rt.Transport.Fired = {}
	return got
end

describe("a fan-out's marks", function()
	Fakes.Hooks(JestGlobals)

	for _, delivery in { "Reliable", "Unreliable", "Latest", "Unordered", "Bulk" } do
		it(`{delivery}: the next flush sends to the listed players and visits nobody else`, function()
			local rt, players, sessions, members = crowd()
			trap(sessions[4])
			expect(Fanout.FireList(rt, members[delivery], { players[2], players[5], players[2] }, 7)).toBeNil()
			expect(rt.Sched.Dirty).toBe(false)
			expect(marked(rt, sessions)).toEqual({ 2, 5 })
			beat(rt)
			expect(reached(rt, players)).toEqual({ 2, 5 })
			expect(#rt.Sched.Active).toBe(0)
			beat(rt)
			expect(reached(rt, players)).toEqual({})
		end)
	end

	it("FireExcept and FireFilter mark their players, an empty list none", function()
		local rt, players, sessions, members = crowd()
		trap(sessions[4])
		Fanout.FireExcept(rt, members.Reliable, { players[1], players[4], players[6] }, 1)
		beat(rt)
		expect(reached(rt, players)).toEqual({ 2, 3, 5 })
		for _, session in sessions do
			session.ReadyFired = true
		end
		Fanout.FireFilter(rt, members.Reliable, function(player)
			return player == players[3]
		end, 1)
		beat(rt)
		expect(reached(rt, players)).toEqual({ 3 })
		Fanout.FireList(rt, members.Reliable, {}, 1)
		expect({ rt.Sched.Dirty, rt.Sched.Hot, Flush.Pending(rt) }).toEqual({ false, false, false })
		beat(rt)
		expect(reached(rt, players)).toEqual({})
	end)

	it("a player sent to twice is listed once, beside one an ordinary Fire marked", function()
		local rt, players, sessions, members = crowd()
		Fanout.Fire(rt, members.Reliable, players[6], 1)
		Fanout.FireList(rt, members.Reliable, { players[6], players[1] }, 2)
		Fanout.FireList(rt, members.Unreliable, { players[1] }, 3)
		expect(marked(rt, sessions)).toEqual({ 6, 1 })
		beat(rt)
		expect(reached(rt, players)).toEqual({ 1, 6 })
	end)

	it("a copy held for an acknowledgement marks its player and leaves once it comes", function()
		local rt, players, sessions, members, ds = crowd()
		sessions[2].Acks[sessions[2].SlotOf[ds]] = nil -- awaiting acknowledgement
		Fanout.FireList(rt, members.Reliable, { players[2], players[3] }, 7)
		expect(marked(rt, sessions)).toEqual({ 2, 3 })
		beat(rt)
		expect(reached(rt, players)).toEqual({ 3 })
		Fakes.Ack(sessions[2], ds)
		Fakes.Sched.Hold.OnAck(rt, sessions[2], ds)
		beat(rt)
		expect(reached(rt, players)).toEqual({ 2 })
	end)

	it("a copy nobody could take marks nobody", function()
		local rt, players, sessions, members = crowd()
		sessions[1].State = "Await"
		sessions[1].DrainComplete = false
		sessions[2].State = "Closed"
		Fanout.FireList(rt, members.Unreliable, { players[1], players[2], Fakes.Player() }, 7)
		expect(#rt.Sched.Active).toBe(0)
		expect(rt.Sched.Dirty).toBe(false)
		expect(members.Unreliable.Stats._Reasons.PreHandshake).toBe(1)
	end)
end)

describe("in the simulator", function()
	local Net, t = Harness.Net, Harness.Net.T
	local bundle = Net.Define("FanoutMarks", {
		Tiny = Net.ToClient(t.U8),
		Big = Net.ToClient(t.Buffer(49152), { Broadcast = "Never" }),
	})
	local granted = Net.Define("FanoutMarksGranted", { Secret = Net.ToClient(t.U8) }, { Audience = "Granted" })
	local track = Harness.Tracker()
	JestGlobals.afterEach(track.Cleanup)

	it("FireAll on a Granted define and FireGroup visit only the granted and the members", function()
		local sim = track.Loopback(bundle, { Players = 5, Defines = { granted } })
		local rt = Harness.Server(sim)
		local heard = {}
		for i, player in sim.Players do
			sim.AsOf(granted, player).Secret.On(function(v)
				table.insert(heard, { i, v })
			end)
			sim.As(player).Tiny.On(function(v)
				table.insert(heard, { i, v })
			end)
		end
		for _, i in { 2, 4 } do
			sim.ServerNet.Server.Grant(sim.Players[i], "FanoutMarksGranted")
		end
		sim.Step(30)
		local S = rt.Sched
		sim.ServerOf(granted).Secret.FireAll(9)
		expect({ S.Dirty, #S.Active }).toEqual({ false, 2 })
		sim.Step()
		local group = sim.ServerNet.Group("Marks")
		group:Add(sim.Players[1])
		group:Add(sim.Players[5])
		sim.Server.Tiny.FireGroup(group, 3)
		expect({ S.Dirty, #S.Active }).toEqual({ false, 2 })
		sim.Step()
		table.sort(heard, function(a, b)
			return a[1] < b[1]
		end)
		expect(heard).toEqual({ { 1, 3 }, { 2, 9 }, { 4, 9 }, { 5, 3 } })
	end)

	it("a Fire to a player already on the list wakes the flush, by the general way and by the short one", function()
		local sim = track.Loopback(bundle, { Players = 2 })
		sim.Step(4)
		local S = Harness.Server(sim).Sched
		-- The first send prepares the member's fast path.
		for n = 1, 4 do
			sim.Server.Tiny.Fire(sim.Players[2], n)
			expect({ S.Hot, #S.Active }).toEqual({ true, 1 })
			-- Simulate a flush that keeps the player on the list.
			S.Hot = false
		end
	end)

	it("a send to somebody else from OnBacklog leaves with the next flush", function()
		local sim = track.Loopback(bundle, {
			Mode = "Off",
			Players = 3,
			Config = {
				Server = {
					OutboundBurst = 65536,
					OutboundBytesPerSecond = 65536,
					BacklogSoft = 65536,
					BacklogHard = 1048576,
				},
			},
		})
		sim.Step(4)
		local slow, other = sim.Players[1], sim.Players[3]
		local fired = Harness.CaptureS2C(sim, other, "R")
		local calls = 0
		sim.ServerNet.Server.OnBacklog(function(player)
			if player == slow and calls == 0 then
				calls += 1
				sim.Server.Tiny.Fire(other, 9)
			end
		end)
		for _ = 1, 8 do
			sim.Server.Big.FireList({ slow }, buffer.create(49152))
		end
		sim.ServerNet.Flush()
		expect({ calls, #fired }).toEqual({ 1, 0 })
		sim.ServerNet.Flush()
		expect(#fired).toBe(1)
	end)
end)
