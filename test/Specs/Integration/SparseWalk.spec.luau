--!nonstrict
-- A Heartbeat builds frames only for players with work to send, however many others are
-- connected.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Budget = require(ReplicatedStorage.Packages.Signet.Sched.Budget)
local Hold = require(ReplicatedStorage.Packages.Signet.Sched.Hold)
local Values = require(ReplicatedStorage.Packages.Signet.Features.Values)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local game_ = Net.Define("SparseWalk", {
	Gold = Net.Value(t.U32, { Default = 0 }),
	Blob = Net.Value(t.String(60000), { Default = "" }),
	Zone = Net.Value(t.U8, { Default = 0 }),
	Hit = Net.ToClient(t.U8),
	Pack = Net.ToClient(t.Buffer(20000), { Priority = "Bulk" }),
	Move = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Spark = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
})

local notes = {}
for i = 1, 8 do
	notes[`Note{i}`] = Net.Value(t.String(4000), { Default = "" })
end
local book = Net.Define("SparseWalkBook", notes)
local granted = Net.Define("SparseWalkGranted", { Page = Net.ToClient(t.Buffer(4000)) }, { Audience = "Granted" })

-- Count players through one Budget.Room call per assembled frame. A single queue or
-- values alone use FrameRoom instead.
local function assembled(run)
	local room, frameRoom, count = Budget.Room, Budget.FrameRoom, 0
	Budget.Room = function(...)
		count += 1
		return room(...)
	end
	Budget.FrameRoom = function(...)
		local main, reserve = frameRoom(...)
		count += if main ~= nil then 1 else 0
		return main, reserve
	end
	local ok, err = pcall(run)
	Budget.Room, Budget.FrameRoom = room, frameRoom
	assert(ok, err)
	return count
end

-- Count Heartbeats that assemble no frame before done becomes true.
local function gaps(sim, done)
	local idle = 0
	for _ = 1, 400 do
		if done() then
			return idle
		end
		local built = assembled(function()
			sim.Run(1 / 60)
		end)
		idle += if built == 0 then 1 else 0
	end
	error("still waiting after 400 Heartbeats")
end

local SLOW = { Mode = "Off", Config = { Server = { OutboundBytesPerSecond = 20000, OutboundBurst = 4000 } } }

local function crowd(n, options)
	local sim = track.Loopback(game_, options or { Mode = "Off" })
	for _ = 2, n do
		sim.AddPlayer()
	end
	sim.Step()
	sim.Run(1)
	return sim
end

describe("the session walk", function()
	it(
		"a value whose player has lost the mark still leaves within 30 Heartbeats (the safety pass, in slices)",
		function()
			local sim = crowd(31)
			local S = Harness.Server(sim).Sched
			local player = sim.Players[17]
			sim.Server.Gold.SetFor(player, 7)
			for _, session in S.Active do
				session._Marked = false
			end
			table.clear(S.Active)
			S.Hot = false
			Harness.Frames(sim, 34) -- allow time for the client too
			expect(sim.As(player).Gold.Get()).toBe(7)
		end
	)

	it("one player's value assembles one frame among 12 players, whoever it is", function()
		local sim = crowd(12)
		expect(assembled(function()
			for i, player in sim.Players do
				sim.Server.Gold.SetFor(player, 70 + i)
				sim.Run(1 / 60)
			end
		end)).toBe(12)
		sim.Step()
		for i, player in sim.Players do
			expect(sim.As(player).Gold.Get()).toBe(70 + i)
		end
	end)

	it("everyone's value still reaches all, and one group's its members", function()
		local sim = crowd(6)
		local players = sim.Players
		local group = sim.ServerNet.Group("Reds")
		group:Add(players[2])
		group:Add(players[4])
		sim.Server.Gold.Set(5)
		sim.Server.Zone.SetForGroup(group, 3)
		sim.Step()
		local gold, zone = {}, {}
		for i, p in players do
			gold[i], zone[i] = sim.As(p).Gold.Get(), sim.As(p).Zone.Get()
		end
		expect(gold).toEqual({ 5, 5, 5, 5, 5, 5 })
		expect(zone).toEqual({ 0, 3, 0, 3, 0, 0 })
	end)

	it("everyone's value visits the one player who has no other", function()
		local sim = crowd(6)
		local players, sched = sim.Players, Harness.Server(sim).Sched
		for i = 1, 5 do
			sim.Server.Gold.SetFor(players[i], 100 + i)
		end
		sim.Step()
		sim.Run(1 / 60)
		expect(assembled(function()
			sim.Server.Gold.Set(9)
			expect(sched.Dirty).toBe(false)
			sim.Run(1 / 60)
		end)).toBe(1)
		sim.Step()
		expect({ sim.As(players[5]).Gold.Get(), sim.As(players[6]).Gold.Get() }).toEqual({ 105, 9 })
		sim.Server.Zone.Set(4)
		expect(sched.Dirty).toBe(true) -- all six players need a full visit
		sim.Step()
		for _, player in players do
			expect(sim.As(player).Zone.Get()).toBe(4)
		end
	end)

	it("a player whose value trickles out over a slow link leaves the others unvisited, and gets it whole", function()
		local sim = crowd(12, SLOW)
		local players = sim.Players
		local text = string.rep("abcdefgh", 3000)
		sim.Server.Blob.SetFor(players[3], text)
		sim.Run(1 / 60)
		local scratch = Harness.Server(sim).Sched.Datagram
		local meta, visits = scratch.Meta, 0
		-- A lookup of a session's Latest slots reveals that the walk visits it.
		scratch.Meta = setmetatable({}, {
			__index = function(_, key)
				visits += 1
				return meta[key]
			end,
		})
		local built = assembled(function()
			for _ = 1, 8 do
				sim.Run(1 / 60)
			end
		end)
		scratch.Meta = meta
		expect(sim.As(players[3]).Blob.Get()).toBe("")
		expect(built >= 8 and built <= 9).toBe(true)
		expect(visits <= 50).toBe(true)
		local idle = gaps(sim, function()
			return sim.As(players[3]).Blob.Get() == text
		end)
		expect(idle <= 2).toBe(true)
		-- The first piece uses up the remaining budget.
		sim.Server.Blob.SetFor(players[3], text .. "again")
		idle = gaps(sim, function()
			return #sim.As(players[3]).Blob.Get() == #text + 5
		end)
		expect(idle <= 2).toBe(true)
		expect(sim.As(players[4]).Blob.Get()).toBe("")
	end)

	it("values that wait for room go out as soon as there is room", function()
		local sim = track.Loopback(book, SLOW)
		sim.Step()
		sim.Run(1)
		local alice = sim.Players[1]
		local mine = sim.As(alice)
		for name in notes do
			sim.Server[name].SetFor(alice, string.rep("x", 3500))
		end
		local steps = 0
		local idle = gaps(sim, function()
			steps += 1
			for name in notes do
				if #mine[name].Get() ~= 3500 then
					return false
				end
			end
			return true
		end)
		expect(steps > 20).toBe(true)
		expect(idle <= 2).toBe(true)
	end)

	it("a hold that drains over a slow link is visited on every Heartbeat until it is empty", function()
		local sim = track.Loopback(granted, { Mode = "Off", Defines = { game_, granted }, Config = SLOW.Config })
		local alice = sim.Players[1]
		local rt, session = Harness.Server(sim), Harness.Session(sim, alice)
		local transport = Harness.Client(sim, alice).Transport
		local fire = transport.FireServer
		transport.FireServer = function(lane, ...)
			if lane ~= "R" then -- withhold DEFINE_ACK
				fire(lane, ...)
			end
		end
		sim.ServerNet.Server.Grant(alice, "SparseWalkGranted")
		sim.Step(3)
		for _ = 1, 12 do
			sim.Server.Page.Fire(alice, buffer.create(3500))
		end
		sim.Step(1)
		local holds = Harness.PlayerState(sim, alice).Holds
		local ds = next(holds)
		expect(#holds[ds].Records.Ends >= 12).toBe(true)
		session.Acks[session.SlotOf[ds]] = 0
		Hold.OnAck(rt, session, ds)
		local steps = 0
		local idle = gaps(sim, function()
			steps += 1
			return next(holds) == nil
		end)
		transport.FireServer = fire
		expect(steps > 20).toBe(true)
		expect(idle).toBe(0)
	end)

	it("players with datagrams alone get them without a reliable frame being assembled", function()
		local sim = crowd(6, { Mode = "Off" })
		local players = sim.Players
		local got = {}
		for i, p in players do
			got[i] = {}
			for _, name in { "Move", "Spark", "Hit" } do
				sim.As(p)[name].On(function(v)
					table.insert(got[i], `{name}{v}`)
				end)
			end
		end
		sim.Step()
		local collect, asked = Values.Collect, 0
		Values.Collect = function(...)
			asked += 1
			return collect(...)
		end
		sim.Server.Move.Fire(players[2], 1)
		sim.Server.Spark.Fire(players[2], 2)
		sim.Server.Move.Fire(players[3], 3)
		sim.Server.Hit.Fire(players[3], 4)
		sim.Server.Spark.Fire(players[5], 5)
		sim.Server.Gold.SetFor(players[5], 6)
		sim.Run(1 / 60)
		Values.Collect = collect
		sim.Step()
		table.sort(got[2])
		table.sort(got[3])
		expect(got).toEqual({ {}, { "Move1", "Spark2" }, { "Hit4", "Move3" }, {}, { "Spark5" }, {} })
		expect(sim.As(players[5]).Gold.Get()).toBe(6)
		-- Only players 3 and 5 have an event or value alongside a datagram.
		expect(asked).toBe(2)
	end)

	it("a datagram on every Heartbeat holds up nothing else that waits", function()
		local sim = track.Loopback(game_, { Mode = "Off", Defines = { game_, granted }, Config = SLOW.Config })
		local alice = sim.Players[1]
		sim.Run(1)
		local mine, pages, packs, hits = sim.As(alice), 0, 0, 0
		local busy = { alice }
		local function untilTrue(done)
			gaps(sim, function()
				for i, player in busy do
					sim.Server.Move.Fire(player, i)
				end
				return done()
			end)
		end
		mine.Pack.On(function()
			packs += 1
		end)
		sim.ServerNet.Server.Grant(alice, "SparseWalkGranted")
		untilTrue(function()
			local session = Harness.Session(sim, alice)
			local slot = session.SlotOf[Harness.Server(sim).Defines[Harness.Internal.BundleRecord(granted)]]
			return slot ~= nil and session.Acks[slot] == 0
		end)
		local text = string.rep("abcdefgh", 3000)
		sim.Server.Blob.SetFor(alice, text)
		untilTrue(function()
			return mine.Blob.Get() == text
		end)
		sim.Server.Pack.Fire(alice, buffer.create(20000))
		untilTrue(function()
			return packs == 1
		end)

		local bob = sim.AddPlayer()
		table.insert(busy, bob)
		sim.As(bob).Hit.On(function()
			hits += 1
		end)
		sim.Server.Hit.Fire(bob, 1)
		untilTrue(function()
			return hits == 1
		end)
		local build, record = Harness.Internal.Faces.Build, Harness.Internal.BundleRecord(granted)
		local server = build(Harness.Server(sim), record, "Server")
		build(Harness.Client(sim, bob), record, "Client").Page.On(function()
			pages += 1
		end)
		sim.ServerNet.Server.Grant(bob, "SparseWalkGranted")
		for _ = 1, 12 do
			server.Page.Fire(bob, buffer.create(3500))
		end
		untilTrue(function()
			return pages == 12
		end)
	end)
end)
