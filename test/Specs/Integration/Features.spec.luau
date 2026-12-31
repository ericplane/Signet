--!nonstrict
-- These cases follow hooks, nested sends, queue limits and session
-- changes through loopback.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local MockNet = Harness.MockNet
local t = Net.T

local Bundle = Net.Define("IntegrationFeatures", {
	Ping = Net.ToServer(t.U16),
	Note = Net.ToClient(t.U16),
	Ask = Net.Call(t.U8, t.U8),
	Points = Net.ToClient(t.Array({ x = t.U16, y = t.U16 }, 2000), { Delivery = "Unreliable", Chunk = true }),
	Early = Net.ToClient(t.U8, { QueueBeforeReady = false }),
	Chatter = Net.ToClient(t.Buffer(1000), { Priority = "Low" }),
	Big = Net.ToClient(t.Buffer(60000)),
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
	Pair = Net.ToServerArgs(function(a: number, b: string) end)(t.U8, t.String(8)),
})

local LazyBundle = Net.Define("IntegrationFeaturesLazy", {
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
}, { Lazy = true })

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("Net.Use", function()
	it("runs inbound and outbound hooks with their context, and a false return vetoes", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local seenIn, seenOut = {}, {}
		sim.ServerNet.Use({
			Name = "IntegrationVeto",
			Inbound = function(context, data)
				table.insert(seenIn, { context.Event, context.Direction, context.Player, data })
				return data ~= 13
			end,
			Outbound = function(context, data)
				table.insert(seenOut, { context.Event, context.Direction, context.Player, data })
				return data ~= 66
			end,
		})
		local up, down = {}, {}
		sim.Server.Ping.On(function(_, v)
			table.insert(up, v)
		end)
		sim.As(alice).Note.On(function(v)
			table.insert(down, v)
		end)
		for _, v in { 1, 13, 2 } do
			sim.As(alice).Ping.Fire(v)
		end
		for _, v in { 5, 66, 6 } do
			sim.Server.Note.Fire(alice, v)
		end
		sim.Step(2)
		expect(up).toEqual({ 1, 2 })
		expect(down).toEqual({ 5, 6 })
		expect(seenIn[1][1]).toBe("IntegrationFeatures.Ping")
		expect(seenIn[1][2]).toBe("In")
		expect(seenIn[1][3]).toBe(alice)
		expect(#seenIn).toBe(3)
		expect(seenOut[1][2]).toBe("Out")
		expect(seenOut[1][3]).toBe(alice)
		local dropped = sim.Stats().Definitions["IntegrationFeatures.Ping"].Dropped
		expect(dropped).never.toBeNil()
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("rejects a call an inbound hook or a Guard refuses", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local client = sim.As(sim.Players[1])
		sim.Server.Ask.Handle(function(_, v)
			return v
		end)
		sim.Server.Ask.Guard(function(_, v)
			return v ~= 7
		end)
		sim.ServerNet.Use({
			Name = "IntegrationCallVeto",
			Inbound = function(_, data)
				return data ~= 9
			end,
		})
		expect(sim.Await(function()
			return client.Ask.Try(1)
		end)).toEqual({ Ok = true, Value = 1 })
		expect(sim.Await(function()
			return client.Ask.Try(7)
		end)).toEqual({ Ok = false, Error = "Rejected" })
		expect(sim.Await(function()
			return client.Ask.Try(9)
		end)).toEqual({ Ok = false, Error = "Rejected" })
	end)
end)

describe("re-entrant sends (VM scratch pool)", function()
	local reentry = { Fire = nil }
	local Reentrant = Net.Define("IntegrationFeaturesReentrant", {
		Tagged = Net.ToClient(t.Wrap(t.U16, function(value)
			-- Fire on another runtime in this VM before the outer encode returns.
			if reentry.Fire ~= nil then
				reentry.Fire(value)
			end
			return value
		end, function(wire)
			return wire
		end)),
		Plain = Net.ToClient(t.String(16)),
	})

	it("keeps both records intact when a t.Wrap converter or an outbound hook fires again mid-send", function()
		local simA = track.Loopback(Reentrant, { Mode = "Integrity", Players = 2 })
		local simB = track.Loopback(Reentrant, { Mode = "Integrity" })
		local a1, a2 = simA.Players[1], simA.Players[2]
		local b1 = simB.Players[1]
		local gotA, gotB, plainA = {}, {}, {}
		for _, p in simA.Players do
			gotA[p] = {}
			simA.As(p).Tagged.On(function(v)
				table.insert(gotA[p], v)
			end)
			simA.As(p).Plain.On(function(v)
				table.insert(plainA, v)
			end)
		end
		simB.As(b1).Plain.On(function(v)
			table.insert(gotB, v)
		end)
		reentry.Fire = function(value)
			simB.Server.Plain.Fire(b1, "nested" .. value)
		end
		simA.ServerNet.Use({
			Name = "IntegrationReentrantHook",
			Outbound = function(context, data)
				if context.Event == "IntegrationFeaturesReentrant.Tagged" then
					simA.Server.Plain.FireAll("hook" .. tostring(data))
				end
				return true
			end,
		})
		simA.Server.Tagged.FireList({ a1, a2 }, 7)
		simA.Server.Tagged.Fire(a1, 8)
		reentry.Fire = nil
		simA.Step(2)
		simB.Step(2)
		expect(gotA[a1]).toEqual({ 7, 8 })
		expect(gotA[a2]).toEqual({ 7 })
		expect(gotB).toEqual({ "nested7", "nested8" })
		table.sort(plainA)
		expect(plainA).toEqual({ "hook7", "hook7", "hook8", "hook8" })
	end)
end)

describe("listening styles", function()
	it("Once fires once, Wait yields for the next event, and a disconnected listener never runs", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local once, all = 0, 0
		sim.Server.Ping.Once(function()
			once += 1
		end)
		local connection = sim.Server.Ping.On(function()
			all += 1
		end)
		local waited
		sim.Spawn(function()
			local player, v = sim.Server.Ping.Wait()
			waited = { player, v }
		end)
		sim.As(alice).Ping.Fire(4)
		sim.As(alice).Ping.Fire(5)
		sim.Step()
		expect(once).toBe(1)
		expect(all).toBe(2)
		expect(waited[1]).toBe(alice)
		expect(waited[2]).toBe(4)
		connection:Disconnect()
		sim.As(alice).Ping.Fire(6)
		sim.Step()
		expect(all).toBe(2)
	end)

	it("polls client events with Net.Iter and tuple events on the server", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local poll = Net.Iter(sim.As(alice).Note)
		local pairs = Net.Iter(sim.Server.Pair)
		for i = 1, 3 do
			sim.Server.Note.Fire(alice, i)
			sim.As(alice).Pair.Fire(i, "x" .. i)
		end
		sim.Step(2)
		local notes = {}
		for _, v in poll do
			table.insert(notes, v)
		end
		expect(notes).toEqual({ 1, 2, 3 })
		local got = {}
		for _, player, a, b in pairs do
			expect(player).toBe(alice)
			table.insert(got, b .. a)
		end
		expect(got).toEqual({ "x11", "x22", "x33" })
		expect(poll()).toBeNil()
	end)

	it(
		"holds what a player's events wait in Net.Iter against their Server.MemoryCeiling until drained",
		-- Each entry costs 2,003 bytes plus 64 bytes of overhead. Only part of the
		-- 40-record burst fits the 32,768-byte ceiling.
		function()
			local Upload = Net.Define("IntegrationFeaturesUpload", {
				Blob = Net.ToServer(t.String(2000), { RateLimit = { PerSecond = 600, Burst = 600 } }),
			})
			local sim = track.Loopback(Upload, { Mode = "Integrity", Config = { Server = { MemoryCeiling = 32768 } } })
			local alice = sim.Players[1]
			local Server = sim.ServerNet.Server
			local blobs = Net.Iter(sim.Server.Blob)
			for i = 1, 40 do
				sim.As(alice).Blob.Fire(string.rep(string.char(64 + i % 26), 2000))
			end
			sim.Step(4)
			local held = Server.StatsFor(alice).MemoryBytes
			expect(held > 20000 and held <= 32768).toBe(true)
			local n = 0
			for _ in blobs do
				n += 1
			end
			expect(n >= 10 and n < 40).toBe(true)
			expect(sim.Stats().Definitions["IntegrationFeaturesUpload.Blob"].Dropped).never.toBeNil()
			expect(Server.StatsFor(alice).MemoryBytes).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
		end
	)
end)

describe("delivery options", function()
	it("splits a Chunk = true unreliable array at element boundaries into datagrams", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = {}
		sim.As(alice).Points.On(function(points)
			for _, p in points do
				table.insert(got, p.x)
			end
		end)
		local points = {}
		for i = 1, 400 do
			points[i] = { x = i, y = i * 2 }
		end
		sim.Server.Points.Fire(alice, points)
		sim.Step(3)
		table.sort(got)
		expect(#got).toBe(400)
		for i = 1, 400 do
			expect(got[i]).toBe(i)
		end
	end)

	it("drops QueueBeforeReady = false records fired before Ready and delivers later ones", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.2 })
		local got = {}
		sim.As(alice).Early.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.Early.Fire(alice, 1)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 300, "Ready")
		sim.Server.Early.Fire(alice, 2)
		sim.Step(2)
		expect(got).toEqual({ 2 })
	end)

	it("delivers every broadcast chunk exactly once to every ready player in every mode", function()
		for _, mode in Harness.Modes do
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local received = {}
			for _, player in sim.Players do
				local got = {}
				received[player] = got
				sim.As(player).Points.On(function(points)
					for _, point in points do
						table.insert(got, point)
					end
				end)
			end
			local points = {}
			for i = 1, 400 do
				points[i] = { x = i, y = 2 * i }
			end
			sim.Server.Points.FireAll(points)
			sim.Step(3)
			for _, got in received do
				expect(#got).toBe(#points)
				table.sort(got, function(a, b)
					return a.x < b.x
				end)
				expect(got).toEqual(points)
			end
		end
	end)

	it("sheds Low-priority records older than LowMaxAge under a starved budget, never reordering the rest", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Server = { LowMaxAge = 0.2 } } })
		local alice = sim.Players[1]
		sim.ServerNet.Server.SetBudget(alice, 2048)
		local got = {}
		sim.As(alice).Chatter.On(function(b)
			table.insert(got, buffer.readu16(b, 0))
		end)
		-- The 200 KB total is about three times the 64 KB burst.
		for i = 1, 200 do
			local b = buffer.create(1000)
			buffer.writeu16(b, 0, i)
			sim.Server.Chatter.Fire(alice, b)
		end
		sim.Run(8)
		expect(#got < 200).toBe(true)
		for k = 2, #got do
			expect(got[k] > got[k - 1]).toBe(true)
		end
		expect(Harness.Security(Harness.Server(sim)).LowShed > 0).toBe(true)
	end)

	it("never holds broadcast records of a Lazy define for a player who has not required it", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 1, Defines = {} })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local lazyRecord = Internal.BundleRecord(LazyBundle)
		Runtime.Register(server, lazyRecord)
		sim.Step(2)
		local face = Internal.Faces.Build(server, lazyRecord, "Server")
		for i = 1, 5 do
			face.Wave.FireAll(i)
		end
		sim.Step(2)
		local ds = server.DefinesByName.IntegrationFeaturesLazy
		expect(server.PlayerStates[alice].Holds[ds]).toBeNil()
	end)
end)

describe("backlog and budgets", function()
	it("fires OnBacklog when a starved player's queue passes BacklogSoft", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Server = { BacklogSoft = 65536 } } })
		local alice = sim.Players[1]
		sim.ServerNet.Server.SetBudget(alice, 1024)
		local backlog
		sim.ServerNet.Server.OnBacklog(function(player, bytes)
			backlog = { player, bytes }
		end)
		local logs = Harness.Logs()
		for _ = 1, 3 do
			sim.Server.Big.Fire(alice, Harness.Noise(50000, 3))
		end
		sim.Step(3)
		expect(backlog).never.toBeNil()
		expect(backlog[1]).toBe(alice)
		expect(backlog[2] > 65536).toBe(true)
		expect(sim.ServerNet.Server.StatsFor(alice).Queues.BacklogBytes > 0).toBe(true)
		logs.Stop()
		local told = logs.Find("BACKLOG")
		expect(#told).toBe(1)
		expect(told[1].Player).toBe(alice)
		expect(told[1].Level).toBe("Warn")
		expect(told[1].Message).toContain("above Server.BacklogSoft (64 KB)")
		expect(told[1].Message).toContain("their budget of 1 KB/s")
	end)
end)

describe("hard backlog", function()
	local Heavy = Net.Define("IntegrationFeaturesHeavy", {
		Dump = Net.ToClient(t.Buffer(60000)),
		Note = Net.ToClient(t.U16),
		State = Net.Value(t.U16),
	})

	it("drops the reliable queue past BacklogHard, asks for a resync once and re-installs values", function()
		local sim = track.Loopback(Heavy, {
			Mode = "Integrity",
			Config = { Server = { BacklogSoft = 65536, BacklogHard = 262144 } },
		})
		local alice = sim.Players[1]
		local resyncs = {}
		sim.ServerNet.Server.OnResyncNeeded(function(player)
			table.insert(resyncs, player)
		end)
		sim.Server.State.Set(7)
		sim.Step(2)
		local client = sim.As(alice)
		local states = {}
		client.State.Observe(function(v)
			table.insert(states, v)
		end)
		sim.ServerNet.Server.SetBudget(alice, 1024)
		for i = 1, 8 do
			-- These sends queue 400 KB behind a budget of 1 KB per second.
			sim.Server.Dump.Fire(alice, Harness.Noise(50000, i))
		end
		sim.Step(3)
		expect(#resyncs).toBe(1)
		expect(resyncs[1]).toBe(alice)
		local dropped = sim.Stats().Definitions["IntegrationFeaturesHeavy.Dump"].Dropped
		expect(dropped).never.toBeNil()
		-- A fresh budget lets the game resync its value and deliver subsequent events.
		sim.ServerNet.Server.SetBudget(alice, 65536)
		sim.Server.State.Set(9)
		local notes = {}
		client.Note.On(function(v)
			table.insert(notes, v)
		end)
		sim.Server.Note.Fire(alice, 1)
		sim.Run(4)
		expect(notes).toEqual({ 1 })
		expect(states[#states]).toBe(9)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("broadcast lanes across a key rotation", function()
	local Lanes = Net.Define("IntegrationFeaturesLanes", {
		Tick = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
		Pos = Net.ToClient({ id = t.U8, n = t.U16 }, { Delivery = "Latest", LatestKey = "id" }),
		Spot = Net.ToClient({ parts = t.Array(t.Instance.BasePart, 8), pad = t.Buffer(12000) }),
	})

	-- Run Integrity both with the default unsigned server frames and with signed frames
	-- to exercise the V lane's grace period for retired epochs.
	for _, case in { { "Off" }, { "Integrity" }, { "Integrity", "Signed" } } do
		local mode, s2c = case[1], case[2]
		local name = if s2c then `{mode}, {s2c}` else mode
		it(`keeps V datagrams and latest broadcasts flowing through rotations (Mode {name})`, function()
			local options = { Mode = mode, Players = 2 }
			local sim = track.Loopback(Lanes, if s2c then Harness.SignedS2C(options) else options)
			local alice = sim.Players[1]
			local ticks, latest = {}, {}
			sim.As(alice).Tick.On(function(v)
				table.insert(ticks, v)
			end)
			sim.As(alice).Pos.On(function(v)
				local last = latest[v.id]
				expect(last == nil or v.n > last).toBe(true)
				latest[v.id] = v.n
			end)
			for i = 1, 600 do
				sim.Server.Tick.FireAll(i)
				sim.Server.Pos.FireAll({ id = i % 4, n = i })
				if i % 120 == 0 then
					sim.ServerNet.Server.RotateGroupKey()
				end
				Harness.Frames(sim, 1)
			end
			sim.Step(3)
			-- With no network loss only a rotation boundary can cost a datagram.
			expect(#ticks >= 590).toBe(true)
			for k = 2, #ticks do
				expect(ticks[k] > ticks[k - 1]).toBe(true)
			end
			expect(latest[0] >= 596).toBe(true)
			expect(Harness.Security(Harness.Client(sim, alice)).MacFailures.V).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	it(
		"carries an array of Instance refs in a large broadcast record (a record with refs is never fragmented)",
		function()
			local sim = track.Loopback(Lanes, { Mode = "Integrity", Players = 2 })
			local parts = {}
			for i = 1, 5 do
				local p = Instance.new("Part")
				p.Name = "BroadcastRef" .. i
				p.Parent = workspace
				parts[i] = p
			end
			local got = {}
			for _, player in sim.Players do
				sim.As(player).Spot.On(function(v)
					got[player] = v
				end)
			end
			sim.Server.Spot.FireAll({ parts = parts, pad = Harness.Noise(12000, 4) })
			sim.Step(10)
			for _, player in sim.Players do
				expect(got[player]).never.toBeNil()
				expect(got[player].parts).toEqual(parts)
			end
		end
	)
end)

describe("handshake timers and shutdown", function()
	it("reports HelloTimeout for a client that never says Hello, and kicks with KickOnTimeout", function()
		local sim = track.Loopback(Bundle, {
			Mode = "Integrity",
			Manual = true,
			Players = 0,
			Config = { Server = { HelloTimeout = 2, KickOnTimeout = true } },
		})
		local failures = {}
		sim.ServerNet.Server.OnHandshakeFailed(function(player, reason, detail)
			table.insert(failures, { player, reason, detail })
		end)
		local alice = sim.AddPlayer({ LoadDelay = 30 })
		sim.Run(3)
		expect(#failures).toBe(1)
		expect(failures[1][1]).toBe(alice)
		expect(failures[1][2]).toBe("HelloTimeout")
		expect(failures[1][3]).toBe("NoHello")
		sim.Step(2)
		expect(FakePlayer.KickMessage(alice)).never.toBeNil()
	end)

	it("reports a client that loads past HelloTimeout at Info, and counts it late once it is ready", function()
		local sim = track.Loopback(Bundle, {
			Mode = "Integrity",
			Manual = true,
			Players = 0,
			Config = { Server = { HelloTimeout = 2 } },
		})
		local records = {}
		local sink = Net.OnLog(function(record)
			if record.Code == "HANDSHAKE_TIMEOUT" then
				table.insert(records, record)
			end
		end)
		local alice = sim.AddPlayer({ LoadDelay = 3 })
		sim.Run(2.5)
		local joining = sim.ServerNet.Server.StatsFor(alice)
		expect({ joining.Session, joining.Hellos, joining.LastRefusal }).toEqual({ "Joining", 0, nil })
		sim.Run(3.5)
		local ready = sim.ServerNet.Server.StatsFor(alice)
		expect({ ready.Session, ready.Hellos }).toEqual({ "Ready", 1 })
		sink:Disconnect()
		expect(#records).toBe(1)
		expect(records[1].Level).toBe("Info")
		expect(records[1].Player).toBe(alice)
		expect(sim.ServerNet.Server.IsReady(alice)).toBe(true)
		local security = sim.Stats().Security
		expect(security.HelloTimeouts).toBe(1)
		expect(security.HelloLate).toBe(1)
	end)

	it("reports ConfirmTimeout when the CONFIRM never arrives", function()
		local sim = track.Loopback(Bundle, {
			Mode = "Integrity",
			Manual = true,
			Players = 0,
			Config = { Server = { ConfirmTimeout = 2 } },
		})
		local failures = {}
		sim.ServerNet.Server.OnHandshakeFailed(function(player, reason)
			table.insert(failures, { player, reason })
		end)
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		-- Holding every reliable frame also holds the first frame's CONFIRM.
		local transport = Harness.Client(sim, alice).Transport
		local fire = transport.FireServer
		transport.FireServer = function(lane, ...)
			if lane ~= "R" then
				return fire(lane, ...)
			end
		end
		sim.Run(4)
		expect(#failures >= 1).toBe(true)
		expect(failures[1][2]).toBe("ConfirmTimeout")
		expect(sim.ServerNet.Server.IsReady(alice)).toBe(false)
		expect(sim.Stats().Security.ConfirmTimeouts >= 1).toBe(true)
		expect(sim.ServerNet.Server.StatsFor(alice).Session).toBe("Confirming")
	end)

	it("rejects new Hellos with Closing once BindToClose ran", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		MockNet.Close(sim._MockNet)
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local rejected
		sim.ClientNet(alice).Client.OnRejected(function(reason)
			rejected = reason
		end)
		sim.Run(1)
		expect(rejected).toBe("Closing")
	end)
end)

describe("Actors", function()
	local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
	local itLune = if TestHost.IsLune then it else it.skip

	itLune("refuses every network verb from an Actor VM with a clear error, and works again on the main VM", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local Env = Internal.Env
		local client = sim.As(alice)
		local ok, err = pcall(function()
			TestHost.Raw.SetActor(true)
			Env.Override(nil)
			local ok1, e1 = pcall(client.Ping.Fire, 1)
			local ok2, e2 = pcall(sim.Server.Note.Fire, alice, 1)
			local ok3, e3 = pcall(function()
				return client.Ask.Invoke(1)
			end)
			return { ok1, e1, ok2, e2, ok3, e3 }
		end)
		TestHost.Raw.SetActor(false)
		Env.Override(nil)
		expect(ok).toBe(true)
		local r = err
		expect(r[1]).toBe(false)
		expect((string.find(tostring(r[2]), "inside an Actor", 1, true))).never.toBeNil()
		expect(r[3]).toBe(false)
		expect((string.find(tostring(r[4]), "inside an Actor", 1, true))).never.toBeNil()
		expect(r[5]).toBe(false)
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		client.Ping.Fire(2)
		sim.Step()
		expect(got).toBe(1)
	end)
end)

describe("invalid sends live (OnInvalid resolved per runtime)", function()
	it("drops an invalid send on a live server with a SEND_INVALID log instead of raising", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		-- A live server defaults to Drop for invalid sends.
		server.Studio = false
		local logs = Harness.Logs()
		local got = {}
		sim.As(alice).Note.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.Note.Fire(alice, 70000)
		sim.Server.Note.Fire(alice, 1)
		sim.Server.Note.FireAll(-1)
		sim.Step(2)
		logs.Stop()
		server.Studio = true
		expect(got).toEqual({ 1 })
		local invalid = logs.Find("SEND_INVALID")
		expect(#invalid).toBe(1) -- one report per event per second
		expect((string.find(invalid[1].Message, "70000", 1, true))).toBeNil()
		expect(sim.Stats().Definitions["IntegrationFeatures.Note"].Dropped.Invalid).toBe(2)
		-- Simulations default to Studio, where the error must point to the caller.
		expect(function()
			sim.Server.Note.Fire(alice, 70000)
		end).toThrow("IntegrationFeatures.Note.Fire")
	end)
end)

describe("live-only rules (Studio exempts them)", function()
	it("rekeyclient: refuses a fourth client-initiated re-key per player with a low HandshakeBudget strike", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		server.Studio = false
		local client = Harness.Client(sim, alice)
		local Client = require(ReplicatedStorage.Packages.Signet.Session.Client)
		local readies = 0
		sim.ServerNet.Server.OnReady(function()
			readies += 1
		end)
		for _ = 1, 4 do
			sim.Run(6) -- past the five-second cooldown for new keys
			-- Simulate a module reload that starts a new key series on the client.
			Client.OnRehello(client, 1)
			sim.Run(2)
		end
		server.Studio = true
		expect(readies).toBe(3)
		local kinds = {}
		for _, v in sim.Violations(alice) do
			table.insert(kinds, v.Kind .. ":" .. v.Severity)
		end
		expect(kinds).toEqual({ "HandshakeBudget:Low" })
		expect(sim.ServerNet.Server.StatsFor(alice).Rekeys).toBe(3)
	end)

	it("never sends a handler's error text to the caller on a live server", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local server = Harness.Server(sim)
		server.Studio = false
		sim.Server.Ask.Handle(function()
			error("secret internals")
		end)
		local client = sim.As(sim.Players[1])
		local ok, err = pcall(sim.Await, function()
			return client.Ask.Invoke(1)
		end)
		server.Studio = true
		expect(ok).toBe(false)
		expect(err.Error).toBe("HandlerError")
		expect(err.Detail).toBeNil()
	end)
end)

describe("configuration and stats", function()
	it("applies live keys at any time and refuses profile changes after the first handshake", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		sim.ServerNet.Configure({ Server = { Policy = "Report" } })
		expect(Harness.Server(sim).Config.Server.Policy).toBe("Report")
		expect(function()
			sim.ServerNet.Configure({ Profile = { Mode = "Off" } })
		end).toThrow("profile and limits are fixed once the first player handshakes")
		expect(function()
			sim.ClientNet(sim.Players[1]).Configure({ Server = { Policy = "Kick" } })
		end).toThrow("server-authoritative")
	end)

	it("counts traffic in Stats and StatsFor", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.Ping.On(function() end)
		sim.As(alice).Note.On(function() end)
		for i = 1, 5 do
			sim.As(alice).Ping.Fire(i)
			sim.Server.Note.Fire(alice, i)
		end
		sim.Step(3)
		local stats = sim.Stats()
		expect(stats.Realm).toBe("Server")
		expect(stats.Definitions["IntegrationFeatures.Ping"].Received).toBe(5)
		expect(stats.Definitions["IntegrationFeatures.Note"].Sent).toBe(5)
		expect(stats.Lanes.R.FramesIn > 0).toBe(true)
		expect(stats.Lanes.R.FramesOut > 0).toBe(true)
		local clientStats = Runtime.Stats(Harness.Client(sim, alice))
		expect(clientStats.Realm).toBe("Client")
		expect(clientStats.Definitions["IntegrationFeatures.Note"].Received).toBe(5)
		local player = sim.ServerNet.Server.StatsFor(alice)
		expect(player.Score).toBe(0)
		expect(player.Quarantined).toBe(false)
		expect((player :: any).CanZstd).toBeNil()
		expect(player.RpcInFlight).toBe(0)
	end)
end)
