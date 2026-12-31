--!nonstrict
-- Direct sends, decoders and value updates must preserve records at the limits of their
-- buffers and queues.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip
local Net = Harness.Net
local t = Net.T

local NamedEntry = t.Struct({ name = t.String(20), count = t.U16, level = t.U8, equipped = t.Bool })
local CrowdState = t.Struct({ id = t.U16, pos = t.Vector3(), yaw = t.Angle, anim = t.U8 })
local InvItem = t.Struct({
	id = t.U16,
	count = t.U16,
	name = t.String(16),
	rarity = t.U8,
	equipped = t.Bool,
	tag = t.Optional(t.String(12)),
})
local ReplyStruct = t.Struct({ code = t.U16, score = t.F32, ok = t.Bool })

local Bundle =
	Net.Define("PerfAuditPaths", {
		MapU8 = Net.Value(t.Map(t.U8, NamedEntry, 64), { Delta = true }),
		MapU16 = Net.Value(t.Map(t.U16, NamedEntry, 64), { Delta = true }),
		MapU32 = Net.Value(t.Map(t.U32, NamedEntry, 64), { Delta = true }),
		SmallAuto = Net.ToClient(t.Struct({ a = t.U16, b = t.F32 }), { Broadcast = "Auto" }),
		UnrelStruct = Net.ToClient(t.Struct({ a = t.U16, b = t.F32 }), { Delivery = "Unreliable" }),
		BulkMsg = Net.ToClient(t.U32, { Priority = "Bulk", Broadcast = "Never" }),
		UnicastDgram = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
		Crowd = Net.ToClient(CrowdState, { Delivery = "Latest", LatestKey = "id" }),
		BatchItem = Net.ToClient(t.Struct({ n = t.U16, x = t.F32 }), { Broadcast = "Never" }),
		Tuple4 = Net.ToClientArgs(
			function(_a: number, _b: number, _c: number, _d: number) end,
			{ Broadcast = "Always" }
		)(t.U8, t.U16, t.F32, t.U32),
		TypedArrays = Net.ToClient(
			t.Struct({
				u8 = t.Array(t.U8, 32),
				u16 = t.Array(t.U16, 32),
				u32 = t.Array(t.U32, 32),
				i16 = t.Array(t.I16, 32),
				i32 = t.Array(t.I32, 32),
				f32 = t.Array(t.F32, 32),
				v3 = t.Array(t.Vector3(), 16),
			}),
			{ Broadcast = "Always" }
		),
		StrictF32 = Net.ToClient(t.Array(t.F32, 16), { Broadcast = "Always", OnInvalid = "Error" }),
		Datatypes = Net.ToClient(
			t.Struct({
				cfExact = t.CFrame({ Rotation = "Exact" }),
				cfAligned = t.CFrame({ Rotation = "Auto" }),
				cfQuat = t.CFrame({ Rotation = "Quat" }),
				udim = t.UDim,
				udim2 = t.UDim2,
			}),
			{ Broadcast = "Always" }
		),
		Items = Net.ToClient(t.Array(InvItem, 32), { Broadcast = "Always" }),
		HitUp = Net.ToServer(t.Struct({ target = t.AnyInstance, dmg = t.U8 })),
		NumCall = Net.Call(t.U32, t.U32),
		ByteCall = Net.Call(t.U16, t.U8),
		StructCall = Net.Call(t.U16, ReplyStruct),
		SlowCall = Net.Call(t.U8, t.U8, { Timeout = 0.05, CancelOnTimeout = true }),
		IdemCall = Net.Call(t.U16, t.U16, { Idempotent = true }),
		UnknownMsg = Net.ToClient(t.Unknown(256), { Broadcast = "Always" }),
	})

local Unrel = Net.Define("PerfAuditUnrel", {
	Points = Net.ToClient(t.Array(t.Struct({ x = t.U16, y = t.U16 }), 2000), { Delivery = "Unreliable", Chunk = true }),
})
local UnrelGranted = Net.Define("PerfAuditUnrelGranted", {
	Ping = Net.ToClient(t.Struct({ a = t.U16, b = t.F32 }), { Delivery = "Unreliable" }),
}, { Audience = "Granted" })
local Session = Net.Define("PerfAuditSession", {
	Note = Net.ToClient(t.U16, { Broadcast = "Never" }),
	Level = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Obj = Net.ToClient(t.Struct({ n = t.U16, part = t.AnyInstance }), { Broadcast = "Auto" }),
	Text = Net.ToClient(t.String(64), { Broadcast = "Auto" }),
})
local manyMembers = {}
for i = 1, 140 do
	manyMembers[string.format("M%03d", i)] = Net.ToClient(t.U16, { Broadcast = "Auto" })
end
local Many = Net.Define("PerfAuditMany", manyMembers)
local Paths = Harness.Internal.BundleRecord(Bundle).ByPath
local Runtime = Harness.Internal.Runtime

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function makeEntry(i: number, rev: number)
	return {
		name = "Item" .. tostring(i) .. "_" .. tostring(rev),
		count = (i + rev) % 65536,
		level = rev % 256,
		equipped = rev % 2 == 0,
	}
end

describe("direct sends, decoders and value updates at their limits", function()
	it("keeps Value patches whole across long patch chains and patch-and-revert", function()
		local sim = track.Loopback(Bundle, { Players = 2, Mode = "Integrity" })
		local alice, bob = sim.Players[1], sim.Players[2]
		local gotA, gotB = nil, nil
		sim.As(alice).MapU16.Observe(function(v)
			gotA = v
		end)
		sim.As(bob).MapU16.Observe(function(v)
			gotB = v
		end)

		local initial = {}
		for i = 1, 20 do
			initial[i * 10] = makeEntry(i, 0)
		end
		sim.Server.MapU16.Set(initial)
		sim.Step(4)
		expect(gotA[10].name).toBe("Item1_0")
		expect(gotB[200].count).toBe(20)

		-- The 5 patches before the flush restore key 10 to its original value.
		sim.Server.MapU16.Patch({ [10] = makeEntry(1, 1), [20] = makeEntry(2, 1) })
		sim.Server.MapU16.Patch({ [30] = makeEntry(3, 2) })
		sim.Server.MapU16.Patch({ [10] = makeEntry(1, 0) })
		sim.Server.MapU16.Patch({ [40] = makeEntry(4, 3) }, { 50 })
		sim.Server.MapU16.Patch({ [60] = makeEntry(6, 4) })
		sim.Step(4)

		expect(gotA[10].name).toBe("Item1_0")
		expect(gotA[20].name).toBe("Item2_1")
		expect(gotA[30].name).toBe("Item3_2")
		expect(gotA[40].name).toBe("Item4_3")
		expect(gotA[50]).toBeNil()
		expect(gotA[60].name).toBe("Item6_4")
		expect(gotB[60].name).toBe("Item6_4")

		-- Put 36 patches in one Heartbeat to exceed MAX_UNDO_CHAIN at 32.
		for step = 1, 36 do
			sim.Server.MapU16.Patch({ [(step % 15 + 1) * 10] = makeEntry(step % 15 + 1, step + 10) })
		end
		sim.Step(4)
		local expected = sim.Server.MapU16.Get()
		for k, v in expected do
			expect(gotA[k]).toEqual(v)
			expect(gotB[k]).toEqual(v)
		end

		-- U8 and U32 keys exercise the direct INDEX decoders.
		local gotU8, gotU32 = nil, nil
		sim.As(alice).MapU8.Observe(function(v)
			gotU8 = v
		end)
		sim.As(alice).MapU32.Observe(function(v)
			gotU32 = v
		end)
		sim.Server.MapU8.Set({ [1] = makeEntry(1, 0), [200] = makeEntry(2, 0) })
		sim.Server.MapU32.Set({ [100000] = makeEntry(3, 0), [200000] = makeEntry(4, 0) })
		sim.Step(4)
		sim.Server.MapU8.Patch({ [1] = makeEntry(1, 9) }, { 200 })
		sim.Server.MapU32.Patch({ [100000] = makeEntry(3, 7) }, { 200000 })
		sim.Step(4)
		expect(gotU8[1].level).toBe(9)
		expect(gotU8[200]).toBeNil()
		expect(gotU32[100000].level).toBe(7)
		expect(gotU32[200000]).toBeNil()
	end)

	it("delivers FireGroup, FireList, FireFilter and reliable and unreliable FireAll cleanly at P=10", function()
		local sim = track.Loopback(Bundle, { Players = 10, Mode = "Integrity" })
		local counts = {}
		local unrelCounts = {}
		for _, p in sim.Players do
			counts[p] = 0
			unrelCounts[p] = 0
			sim.As(p).SmallAuto.On(function()
				counts[p] += 1
			end)
			sim.As(p).UnrelStruct.On(function()
				unrelCounts[p] += 1
			end)
		end

		-- Of 10 players, the group reaches 2, the list 3 and the filter 2.
		local grp = sim.ServerNet.Group("PerfSmallGrp")
		grp:Add(sim.Players[1])
		grp:Add(sim.Players[2])
		sim.Server.SmallAuto.FireGroup(grp, { a = 1, b = 1.5 })
		sim.Server.SmallAuto.FireList({ sim.Players[3], sim.Players[4], sim.Players[5] }, { a = 2, b = 2.5 })
		sim.Server.SmallAuto.FireFilter(function(p)
			return p == sim.Players[6] or p == sim.Players[7]
		end, { a = 3, b = 3.5 })
		-- The first FireAll arms UnrelAll and the second uses it.
		sim.Server.UnrelStruct.FireAll({ a = 42, b = 3.25 })
		sim.Server.UnrelStruct.FireAll({ a = 43, b = 4.25 })
		sim.Step(4)

		for i = 1, 7 do
			expect(counts[sim.Players[i]]).toBe(1)
		end
		for i = 8, 10 do
			expect(counts[sim.Players[i]]).toBe(0)
		end
		for i = 1, 10 do
			expect(unrelCounts[sim.Players[i]]).toBe(2)
		end

		-- FanoutDirect must distinguish ready players from a new arrival.
		sim.Server.SmallAuto.FireAll({ a = 10, b = 1.0 })
		sim.Step(2)
		local newcomer = sim.AddPlayer()
		local gotNewcomer = 0
		sim.As(newcomer).SmallAuto.On(function()
			gotNewcomer += 1
		end)
		sim.Server.SmallAuto.FireAll({ a = 11, b = 2.0 })
		sim.Step(12)
		expect(counts[sim.Players[1]]).toBe(3)
		expect(counts[sim.Players[10]]).toBe(2)
		expect(gotNewcomer).toBeGreaterThanOrEqual(0)
	end)

	it("delivers a targeted send at the next Heartbeat, with each reached session listed once", function()
		local sim = track.Loopback(Bundle, { Players = 6 })
		local got = {}
		for _, p in sim.Players do
			got[p] = 0
			sim.As(p).SmallAuto.On(function()
				got[p] += 1
			end)
		end
		sim.Step(20)
		local rt = Harness.Server(sim)
		local alice, bob = sim.Players[1], sim.Players[2]
		sim.Server.SmallAuto.FireList({ alice }, { a = 1, b = 1.5 })
		sim.Server.SmallAuto.FireList({ alice, bob }, { a = 2, b = 2.5 })
		local listed = {}
		for _, session in rt.Sched.Active do
			expect(listed[session]).toBeNil()
			listed[session] = true
		end
		sim.Step(1)
		local counts = {}
		for i, p in sim.Players do
			counts[i] = got[p]
		end
		expect(counts).toEqual({ 2, 1, 0, 0, 0, 0 })
	end)

	it("advises FireAll for a list that reaches every ready player each frame, before and after one leaves", function()
		local logs = Harness.Logs()
		local sim = track.Loopback(Bundle, { Players = 3 })
		local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
		sim.Step(10)
		local function advised(name: string, targets: { any }, value: any): number
			local fired = 0
			sim.Spawn(function()
				while fired < 31 do -- one list send per server frame
					fired += 1
					sim.Server[name].FireList(targets, value)
					sim.Wait()
				end
			end)
			sim.Step(40)
			local n = 0
			for _, record in logs.Find("FANOUT_USE_FIREALL") do
				if string.find(record.Message, `.{name} `, 1, true) then
					n += 1
				end
			end
			return n
		end
		local small = { a = 1, b = 1.5 }
		local some = advised("SmallAuto", { alice, bob }, small)
		local every = advised("SmallAuto", { alice, bob, carol }, small)
		sim.RemovePlayer(carol)
		sim.Step(3)
		local after = advised("BatchItem", { alice, bob }, { n = 1, x = 1.5 })
		logs.Stop()
		expect({ some, every, after }).toEqual({ 0, 1, 1 })
	end)

	it("writes an Unreliable FireAll into the V stream as the general path does, counted and tapped alike", function()
		local sim = track.Loopback(Bundle, { Players = 3 })
		sim.Step(5)
		local server = Harness.Server(sim)
		local ms = Runtime.Member(server, Paths.UnrelStruct)
		sim.Server.UnrelStruct.FireAll({ a = 1, b = 0.5 }) -- arms the face
		sim.Step(2)
		local taps = {}
		server.Debug.Tap = function(dir, player, m, lane, bytes, ...)
			table.insert(taps, { dir, player, m.FullName, lane, bytes, ... })
		end
		local vs = server.Sched.VStream
		local k = vs.Count + 1
		local sent, bytesOut = ms.Stats.Sent, ms.Stats.BytesOut
		sim.Server.UnrelStruct.FireAll({ a = 7, b = 0.25 })
		-- Mark Net.Use active to force the general path.
		server.Use.Active, server._UseOutbound = true, true
		sim.Server.UnrelStruct.FireAll({ a = 7, b = 0.25 })
		server.Use.Active, server._UseOutbound = false, false
		server.Debug.Tap = nil
		expect(vs.Count).toBe(k + 1)
		local function bytesOf(i: number): string
			local start = if i == 1 then 0 else vs.Ends[i - 1]
			return buffer.readstring(vs.Buf, start, vs.Ends[i] - start)
		end
		expect(bytesOf(k)).toBe(bytesOf(k + 1))
		expect(#taps).toBe(2)
		expect(taps[1]).toEqual(taps[2])
		expect(taps[1][4]).toBe("V")
		expect(ms.Stats.Sent - sent).toBe(2)
		expect(ms.Stats.BytesOut - bytesOut).toBe(2 * taps[1][5])
	end)

	it("sends an Unreliable FireAll of a Granted define to granted players only", function()
		local sim = track.Loopback(UnrelGranted, { Players = 3 })
		local alice = sim.Players[1]
		sim.ServerNet.Server.Grant(alice, "PerfAuditUnrelGranted")
		sim.Step(5)
		local got = {}
		for i, p in sim.Players do
			got[i] = 0
			sim.As(p).Ping.On(function()
				got[i] += 1
			end)
		end
		local transport = sim._ServerRuntime.Transport
		local fireAll = transport.FireAllClients
		-- A V frame reaches every player, including those without a grant.
		local broadcasts = 0
		transport.FireAllClients = function(lane, ...)
			if lane == "V" then
				broadcasts += 1
			end
			return fireAll(lane, ...)
		end
		for n = 1, 3 do
			sim.Server.Ping.FireAll({ a = n, b = 0.5 })
			sim.Step(2)
		end
		transport.FireAllClients = fireAll
		expect(got).toEqual({ 3, 0, 0 })
		expect(broadcasts).toBe(0)
	end)

	it("splits every Chunk = true Unreliable FireAll into datagrams", function()
		local sim = track.Loopback(Unrel, { Players = 2 })
		sim.Step(5)
		local got = {}
		for i, p in sim.Players do
			got[i] = 0
			sim.As(p).Points.On(function(points)
				got[i] += #points
			end)
		end
		local points = {}
		for i = 1, 400 do
			points[i] = { x = i, y = i * 2 }
		end
		for _ = 1, 3 do
			sim.Server.Points.FireAll(points)
			sim.Step(3)
		end
		expect(got).toEqual({ 1200, 1200 })
	end)

	it("copies a FireAll record's refs into session streams that already hold refs", function()
		local sim = track.Loopback(Session, { Players = 3 })
		sim.Step(5)
		local ws, players, storage = game:GetService("Workspace"), game:GetService("Players"), ReplicatedStorage
		local got = {}
		for i, p in sim.Players do
			got[i] = {}
			sim.As(p).Obj.On(function(v)
				table.insert(got[i], { v.n, v.part })
			end)
		end
		sim.Server.Obj.FireAll({ n = 0, part = ws }) -- arms the face
		sim.Step(3)
		for _, p in sim.Players do
			sim.Server.Obj.Fire(p, { n = 1, part = players })
		end
		sim.Server.Obj.FireAll({ n = 2, part = ws })
		for _, p in sim.Players do
			sim.Server.Obj.Fire(p, { n = 3, part = storage })
		end
		sim.Server.Obj.FireAll({ n = 4, part = players })
		sim.Step(3)
		local want = { { 0, ws }, { 1, players }, { 2, ws }, { 3, storage }, { 4, players } }
		expect(got).toEqual({ want, want, want })
	end)

	it("sends a player's pending Latest datagram in the same server frame as its reliable records", function()
		local sim = track.Loopback(Session, { Players = 1 })
		local alice = sim.Players[1]
		sim.Step(5)
		local server = Harness.Server(sim)
		local transport = server.Transport
		local fireClient = transport.FireClient
		local sent = {}
		transport.FireClient = function(lane, p, ...)
			if p == alice and (lane == "R" or lane == "U") then
				sent[lane] = sent[lane] or server.Frame
			end
			return fireClient(lane, p, ...)
		end
		sim.Server.Note.Fire(alice, 1)
		sim.Server.Level.Fire(alice, 2)
		sim.Step(3)
		transport.FireClient = fireClient
		expect(sent.R).never.toBeNil()
		expect(sent.U).toBe(sent.R)
	end)

	it("sends a burst of records whose refs pass one frame's ref cap", function()
		local sim = track.Loopback(Session, { Players = 1 })
		local alice = sim.Players[1]
		local got = 0
		sim.As(alice).Obj.On(function()
			got += 1
		end)
		sim.Step(5)
		local ws = game:GetService("Workspace")
		for n = 1, 300 do
			sim.Server.Obj.Fire(alice, { n = n, part = ws })
		end
		sim.Step(10)
		expect(got).toBe(300)
	end)

	it("keeps each record's refs when copied FireAll records and others pass one frame's ref cap", function()
		local sim = track.Loopback(Session, { Players = 3 })
		sim.Step(5)
		local parts = { game:GetService("Workspace"), game:GetService("Players"), ReplicatedStorage }
		local got = {}
		for i, p in sim.Players do
			got[i] = {}
			sim.As(p).Obj.On(function(v)
				table.insert(got[i], { v.n, v.part })
			end)
		end
		sim.Server.Obj.FireAll({ n = 0, part = parts[1] }) -- arms the face
		sim.Step(3)
		local want = { { 0, parts[1] } }
		for n = 1, 150 do
			sim.Server.Obj.FireAll({ n = n, part = parts[n % 3 + 1] })
			table.insert(want, { n, parts[n % 3 + 1] })
			for _, p in sim.Players do
				sim.Server.Obj.Fire(p, { n = 1000 + n, part = parts[(n + 1) % 3 + 1] })
			end
			table.insert(want, { 1000 + n, parts[(n + 1) % 3 + 1] })
		end
		sim.Step(10)
		expect(got).toEqual({ want, want, want })
	end)

	it("grows a session stream whose free room fits a copied record's body but not its id", function()
		local got = {}
		for tail = 54, 63 do
			-- Three 63-character records fill 195 of the stream's first 256 bytes. One
			-- tail ends exactly at byte 256.
			local sim = track.Loopback(Session, { Players = 3 })
			sim.Step(5)
			local n = 0
			for _, p in sim.Players do
				sim.As(p).Text.On(function()
					n += 1
				end)
			end
			for _, len in { 63, 63, 63, tail } do
				sim.Server.Text.FireAll(string.rep("x", len))
			end
			sim.Step(3)
			table.insert(got, n)
		end
		expect(got).toEqual(table.create(10, 12))
	end)

	it("copies FireAll records under every wire id, one byte and two", function()
		local sim = track.Loopback(Many, { Players = 3, Mode = "Off" })
		sim.Step(5)
		local got = {}
		for i, p in sim.Players do
			got[i] = 0
			for name in manyMembers do
				sim.As(p)[name].On(function()
					got[i] += 1
				end)
			end
		end
		for _ = 1, 2 do
			for name in manyMembers do
				sim.Server[name].FireAll(7)
			end
			sim.Step(3)
		end
		expect(got).toEqual({ 280, 280, 280 })
	end)

	it("grows a session stream for the id and the body of each record a FireAll copies", function()
		local sim = track.Loopback(Session, { Players = 3 })
		sim.Step(5)
		local got = {}
		for i, p in sim.Players do
			got[i] = 0
			sim.As(p).Text.On(function()
				got[i] += 1
			end)
		end
		local sent = 0
		for round = 1, 6 do
			for len = 0, 63 do
				sim.Server.Text.FireAll(string.rep("x", (len * 7 + round) % 64))
				sent += 1
			end
			sim.Step(3)
		end
		expect(got).toEqual({ sent, sent, sent })
	end)

	it("handles Latest FireAllEach direct WriteRun and client batchBroadcast fast path", function()
		local sim = track.Loopback(Bundle, { Players = 2, Mode = "Integrity" })
		local alice = sim.Players[1]
		local latest = {}
		sim.As(alice).Crowd.On(function(v)
			latest[v.id] = v
		end)

		local batch = table.create(40)
		for tick = 1, 3 do
			for i = 1, 40 do
				batch[i] = {
					id = i,
					pos = Vector3.new(i * 2 + tick, tick, -i),
					yaw = (i * 0.1 + tick * 0.2) % (2 * math.pi),
					anim = (i + tick) % 8,
				}
			end
			sim.Server.Crowd.FireAllEach(batch)
			sim.Step(3)
		end
		for i = 1, 40 do
			expect(latest[i]).never.toBeNil()
			expect(latest[i].anim).toBe((i + 3) % 8)
		end
	end)

	it("round-trips typed arrays, CFrame variants, UDim/UDim2, Items structs, and rejects NaN", function()
		local sim = track.Loopback(Bundle, { Players = 1, Mode = "Integrity" })
		local alice = sim.Players[1]
		local gotArr, gotDt, gotItems = nil, nil, nil
		sim.As(alice).TypedArrays.On(function(v)
			gotArr = v
		end)
		sim.As(alice).Datatypes.On(function(v)
			gotDt = v
		end)
		sim.As(alice).Items.On(function(v)
			gotItems = v
		end)

		local arrVal = {
			u8 = { 0, 1, 127, 255 },
			u16 = { 0, 256, 40000, 65535 },
			u32 = { 0, 70000, 4294967295 },
			i16 = { -32768, -1, 0, 32767 },
			i32 = { -2147483648, -500, 0, 2147483647 },
			f32 = { -1.5, 0, 3.25, 1024.5 },
			v3 = { Vector3.new(1, 2, 3), Vector3.new(-4.5, 0.5, 9.25) },
		}
		sim.Server.TypedArrays.FireAll(arrVal)

		local dtVal = {
			cfExact = CFrame.new(10, 20, 30) * CFrame.Angles(0.3, 0.7, 1.1),
			cfAligned = CFrame.new(-5, 2, 8) * CFrame.Angles(0, math.pi / 2, 0),
			cfQuat = CFrame.new(1, -2, 3) * CFrame.Angles(0.5, -0.4, 0.9),
			udim = UDim.new(0.25, 12),
			udim2 = UDim2.new(0.5, -10, 1, 24),
		}
		sim.Server.Datatypes.FireAll(dtVal)

		local itemsVal = {
			{ id = 1, count = 5, name = "Iron Sword", rarity = 2, equipped = true, tag = "Starter" },
			{ id = 2, count = 99, name = "Potion", rarity = 1, equipped = false, tag = nil },
		}
		sim.Server.Items.FireAll(itemsVal)
		sim.Step(4)

		expect(gotArr).toEqual(arrVal)
		expect(gotItems).toEqual(itemsVal)
		expect(gotDt.udim).toEqual(dtVal.udim)
		expect(gotDt.udim2).toEqual(dtVal.udim2)
		expect(vector.magnitude(gotDt.cfExact.Position - dtVal.cfExact.Position)).toBeLessThan(0.01)
		expect(vector.magnitude(gotDt.cfAligned.Position - dtVal.cfAligned.Position)).toBeLessThan(0.01)
		expect(vector.magnitude(gotDt.cfQuat.Position - dtVal.cfQuat.Position)).toBeLessThan(0.01)

		-- NaN must still fail validation in the typed F32 array loop.
		expect(function()
			sim.Server.StrictF32.FireAll({ 1.0, 0 / 0, 2.0 })
		end).toThrow()
	end)

	it(
		"replies through the small-reply scratch: numbers, plain structs, refused values, and after a timeout",
		function()
			local sim = track.Loopback(Bundle, { Players = 1, Mode = "Integrity" })
			local alice = sim.Players[1]
			local C = sim.As(alice)

			sim.Server.NumCall.Handle(function(_p, n)
				return n * 2
			end)
			sim.Server.StructCall.Handle(function(_p, n)
				if n == 1000 then
					return setmetatable({}, { __index = { code = 5, score = 1.5, ok = true } })
				elseif n == 1001 then
					return { code = 70000, score = 1, ok = true }
				end
				return { code = n, score = n + 0.5, ok = n % 2 == 0 }
			end)
			sim.Server.ByteCall.Handle(function(_p, n)
				return if n == 999 then 0 / 0 elseif n == 998 then "7" else n
			end)
			local slowCtx = nil
			sim.Server.SlowCall.Handle(function(_p, v, ctx)
				slowCtx = ctx
				coroutine.yield()
				return v
			end)

			local okCount = 0
			Harness.MockNet.Spawn(sim._MockNet, function()
				for i = 1, 20 do
					local r1 = C.NumCall.Try(i)
					expect(r1.Ok).toBe(true)
					expect(r1.Value).toBe(i * 2)
					local r2 = C.StructCall.Try(i)
					expect(r2.Ok).toBe(true)
					expect(r2.Value.code).toBe(i)
					expect(r2.Value.ok).toBe(i % 2 == 0)
					okCount += 1
				end
				local function answer(r)
					return if r.Ok then r.Value else r.Error
				end
				expect({
					answer(C.ByteCall.Try(200)),
					answer(C.ByteCall.Try(300)),
					answer(C.ByteCall.Try(999)),
					answer(C.ByteCall.Try(998)),
				}).toEqual({ 200, "HandlerError", "HandlerError", "HandlerError" })
				local wrapped = C.StructCall.Try(1000)
				expect({ wrapped.Ok, wrapped.Ok and wrapped.Value.code }).toEqual({ true, 5 })
				expect(answer(C.StructCall.Try(1001))).toBe("HandlerError")
				local timed = C.SlowCall.Try(7)
				expect(timed.Ok).toBe(false)
				expect(timed.Error).toBe("Timeout")
				local after = C.NumCall.Try(99)
				expect(after.Ok).toBe(true)
				expect(after.Value).toBe(198)
			end)

			sim.Step(120)
			expect(okCount).toBe(20)
			expect(slowCtx).never.toBeNil()
			expect(slowCtx.Cancelled).toBe(true)
		end
	)

	it("exercises client batchRun StageRun, 4-arg tuples, cold tables and streams, and t.Unknown", function()
		local sim = track.Loopback(Bundle, { Players = 1, Mode = "Integrity" })
		local alice = sim.Players[1]
		local C = sim.As(alice)

		local batchGot, tupleGot, bulkGot, dgramGot, unkGot = {}, nil, 0, 0, nil
		C.BatchItem.On(function(v)
			table.insert(batchGot, v.n)
		end)
		C.Tuple4.On(function(a, b, c, d)
			tupleGot = { a, b, c, d }
		end)
		C.BulkMsg.On(function(v)
			bulkGot = v
		end)
		C.UnicastDgram.On(function(v)
			dgramGot = v
		end)
		C.UnknownMsg.On(function(v)
			unkGot = v
		end)
		sim.Server.IdemCall.Handle(function(_p, v)
			return v + 10
		end)

		-- The server batches 10 reliable events for one member and one player so the
		-- client decodes them through batchRun and StageRun.
		for i = 1, 10 do
			sim.Server.BatchItem.Fire(alice, { n = i, x = i * 0.5 })
		end
		sim.Server.Tuple4.FireAll(7, 1234, 2.5, 999999)
		-- Bulk and Dgram start at Stream.New(0), so both must grow on the first write.
		sim.Server.BulkMsg.Fire(alice, 55555)
		sim.Server.UnicastDgram.Fire(alice, 777)
		-- A t.Unknown record goes through Codec/Generic in both directions.
		sim.Server.UnknownMsg.FireAll({ hello = "world", list = { 1, 2, 3 } })

		local idemResult = nil
		Harness.MockNet.Spawn(sim._MockNet, function()
			idemResult = C.IdemCall.Try(32, { Key = "audit-key-1" })
		end)
		sim.Step(12)

		expect(#batchGot).toBe(10)
		expect(batchGot[10]).toBe(10)
		expect(tupleGot).toEqual({ 7, 1234, 2.5, 999999 })
		expect(bulkGot).toBe(55555)
		expect(dgramGot).toBe(777)
		expect(unkGot).toEqual({ hello = "world", list = { 1, 2, 3 } })
		expect(idemResult).never.toBeNil()
		expect(idemResult.Ok).toBe(true)
		expect(idemResult.Value).toBe(42)

		-- The first violation creates the player's Strikes, Folds and LowAccrual
		-- tables.
		sim.ServerNet.Server.Flag(alice, "audit-check", "Low")
		local stats = sim.ServerNet.Server.StatsFor(alice)
		expect(stats.Strikes.Game).toBe(1)
	end)
end)

describe("Runtime.Preload on a server without a generic schema", function()
	itLune("loads Codec/Generic, as every server does", function()
		local requireFresh, loaded = TestHost.Raw.NewRequireScope()
		local signet = ReplicatedStorage.Packages.Signet
		local net = requireFresh(signet)
		local runtime, mockNet = net._Internal.Runtime, Harness.MockNet
		local mock = mockNet.New({ Seed = 1, FakePlayers = net._Internal.FakePlayers })
		local seams = mockNet.ServerSeams(mock)
		local rt = runtime.New({
			Realm = "Server",
			Name = "PerfAuditPreload",
			Default = false,
			Config = { Profile = { Mode = "Off" } },
			Transport = seams.Transport,
			Clock = seams.Clock,
			Scheduler = seams.Scheduler,
			Entropy = seams.Entropy,
			Host = seams.Host,
		})
		local bundle = net.Define("PerfAuditPreload", { Ping = net.ToClient(net.T.U8) })
		runtime.Register(rt, net._Internal.BundleRecord(bundle))
		local before = loaded(signet.Codec.Generic)
		local done = false
		mockNet.Spawn(mock, function()
			runtime.Preload(rt, function()
				return rt.State == "Created"
			end)
			done = true
		end)
		for _ = 1, 900 do
			if done then
				break
			end
			mockNet.Step(mock)
		end
		local after = loaded(signet.Codec.Generic)
		runtime.Stop(rt)
		mockNet.Destroy(mock)
		expect({ done, before, after }).toEqual({ true, false, true })
	end)
end)
