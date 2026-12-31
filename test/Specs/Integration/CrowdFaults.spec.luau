--!nonstrict
-- These cases put queued rows through missing keys, malformed ROWS records, exact byte
-- limits, hot reloads, seal errors and a log sink that sends during a flush.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Internal = ReplicatedStorage.Packages.Signet
local Datagram = require(Internal.Sched.Datagram)
local Runtime = require(Internal.Runtime)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = H.Net
local t = Net.T
local track = H.Tracker()
afterEach(track.Cleanup)

local ROOMS =
	"0 1 2 3 4 5 6 7 8 10 12 13 16 19 20 21 22 23 28 30 34 36 47 63 64 65 66 79 80 81 82 128 255 256 257 765 770 798 800 807 825 827 828 829 854 958"
local key = { Delivery = "Latest", LatestKey = "id", OnInvalid = "Drop" }
local function latest(fields)
	return Net.ToClient(t.Struct(fields), key)
end
local E = Net.Define("CrowdFaults", {
	Tiny = latest({ id = t.U16, hp = t.U8 }),
	Only = latest({ id = t.U16 }),
	Five = latest({ id = t.U16, hp = t.U8, x = t.U32 }),
	Other = latest({ id = t.U16, hp = t.U8 }),
	Throws = Net.ToClient(
		t.Struct({ id = t.U16, hp = t.U8 }),
		{ Delivery = "Latest", LatestKey = "id", OnInvalid = "Error" }
	),
	Flat = Net.ToClient(t.Struct({ id = t.U16, hp = t.U8 }), { Delivery = "Unreliable" }),
}, { Audience = "Everyone" })
local function world(member, mode)
	local sim = track.Loopback(E, { Players = 1, Mode = mode or "Off" })
	sim.Step(4)
	local rt = H.Server(sim)
	local heard = {}
	sim.As(sim.Players[1])[member].On(function(v)
		table.insert(heard, v.id)
	end)
	local ms
	for _, m in rt.Members do
		if m.FullName == "CrowdFaults." .. member then
			ms = m
		end
	end
	return sim, sim.Server[member], heard, rt, ms
end
local function run(n, from, step)
	local list = {}
	for i = 1, n do
		list[i] = { id = (from or 1) + (i - 1) * (step or 1), hp = i % 256, x = i }
	end
	return list
end

describe("a list kept as rows", function()
	it("refuses a first list missing every key", function()
		local sim, event, heard, _, ms = world("Tiny")
		local list = run(8)
		for _, v in list do
			v.id = nil
		end
		event.FireAllEach(list)
		sim.Step(2)
		expect({ #heard, ms.Stats.Sent }).toEqual({ 0, 0 })
	end)

	it("still reports a missing ninth key after eight cached keys", function()
		local sim, event, _, rt = world("Throws")
		event.FireAllEach(run(8))
		sim.Step(2)
		local list = run(9)
		list[9].id = nil
		local ok, err = pcall(event.FireAllEach, list)
		-- Leave no bad block for a later flush during cleanup.
		Datagram.Clear(rt, rt.Sched.VLatest)
		expect(ok).toBe(false)
		expect(string.find(err, "value 9", 1, true) ~= nil).toBe(true)
	end)

	it("reserves the second length byte for a datagram exactly at capacity", function()
		local sim, event, heard = world("Five")
		local frames = H.CaptureS2C(sim, sim.Players[1], "V")
		event.FireAllEach(run(190))
		sim.Step(3)
		expect(#heard).toBe(190)
		for _, frame in frames do
			expect(buffer.len(frame) <= 960).toBe(true)
		end
	end)

	it("rejects a short presence bitmap when the key is the whole row", function()
		local sim, event, heard, rt, ms = world("Only")
		local tr = rt.Transport
		local fire = tr.FireAllClients
		tr.FireAllClients = function(lane, frame, ...)
			if lane == "V" then
				-- The mask spans nine keys and sets both ends, but has only seven keys
				-- for a count of eight. A valid record follows it.
				local id = ms.GlobalS2C
				local bad = string.char(0, 16, 20, id, 8, 1, 63, 1, 10, 0)
				local good = string.char(id, 4, 50, 0)
				frame = buffer.fromstring(buffer.readstring(frame, 0, 2) .. bad .. good)
			end
			return fire(lane, frame, ...)
		end
		event.FireAllEach(run(8))
		sim.Step(2)
		expect(heard).toEqual({})
	end)

	it("keeps the most recent value on a priority change after an idle slot", function()
		local function def(priority)
			return Net.Define("CrowdFaultsPriority", {
				Unit = Net.ToClient(
					t.Struct({ id = t.U16, hp = t.U8 }),
					{ Delivery = "Latest", LatestKey = "id", Priority = priority }
				),
			}, { Audience = "Everyone" })
		end
		local orig, again = def("High"), def("Low")
		local sim = track.Loopback(orig, { Players = 1, Mode = "Off" })
		sim.Step(4)
		local p, rt = sim.Players[1], H.Server(sim)
		local event = sim.Server.Unit
		local seen = {}
		sim.As(p).Unit.On(function(v)
			table.insert(seen, v.hp)
		end)
		event.FireAll({ id = 1, hp = 88 })
		sim.Step(2)
		expect(seen).toEqual({ 88 })
		Runtime.Register(sim._ClientRuntime(p), H.Internal.BundleRecord(again))
		Runtime.Register(rt, H.Internal.BundleRecord(again))
		sim.Step(30)
		table.clear(seen)
		event.FireAll({ id = 1, hp = 99 })
		event.FireAllEach(run(8))
		sim.Step(3)
		expect(seen).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8 })
	end)

	it("makes a waiting list slots of the old options before a reload", function()
		local function def(priority)
			return Net.Define("CrowdFaultsWaiting", {
				Unit = Net.ToClient(
					t.Struct({ id = t.U16, hp = t.U8 }),
					{ Delivery = "Latest", LatestKey = "id", Priority = priority }
				),
			}, { Audience = "Everyone" })
		end
		local orig, again = def("High"), def("Low")
		local sim = track.Loopback(orig, { Players = 1, Mode = "Off" })
		sim.Step(4)
		local rt = H.Server(sim)
		sim.Server.Unit.FireAllEach(run(8))
		Runtime.Register(rt, H.Internal.BundleRecord(again))
		local waiting = rt.Sched.Datagram.Meta[rt.Sched.VLatest].Pending[1]
		expect(#waiting).toBe(8)
		for i, slot in waiting do
			expect({ slot.Key, slot.Prio }).toEqual({ i, 1 })
		end
	end)

	it("DropDefine on the broadcast table leaves a different define pending", function()
		local other = Net.Define(
			"CrowdFaultsOther",
			{ Unit = latest({ id = t.U16, hp = t.U8 }) },
			{ Audience = "Everyone" }
		)
		local sim = track.Loopback(E, { Players = 1, Mode = "Off", Defines = { other } })
		sim.Step(4)
		local p, rt = sim.Players[1], H.Server(sim)
		local seen = {}
		sim.AsOf(other, p).Unit.On(function(v)
			table.insert(seen, v.hp)
		end)
		sim.Server.Tiny.FireAllEach(run(8))
		sim.ServerOf(other).Unit.FireAllEach(run(8))
		local n = Datagram.DropDefine(rt, rt.Sched.VLatest, rt.DefinesByName.CrowdFaults, nil)
		sim.Step(3)
		expect(n).toBe(8)
		expect(seen).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8 })
	end)

	it("never resends already sealed values after the second seal raises", function()
		local sim, event, heard, rt = world("Five")
		local real = rt.Sched.EmitBroadcast
		local seals = 0
		rt.Sched.EmitBroadcast = function(...)
			seals += 1
			if seals == 2 then
				error("test failure on the second seal")
			end
			real(...)
		end
		-- Descending keys keep the exact same BATCH format for both senders.
		event.FireAllEach(run(273, 500, -1))
		sim.Step(3)
		rt.Sched.EmitBroadcast = real
		event.FireAll({ id = 900, hp = 1, x = 2 })
		sim.Step(4)
		local found = 0
		for _, id in heard do
			if id == 500 then
				found += 1
			end
		end
		expect({ found, heard[#heard] }).toEqual({ 1, 900 })
	end)

	for _, first in { "FireAll", "FireAllEach" } do
		for _, next in { "nothing", "a value", "a list" } do
			it(`sends the list behind a {first} whose seal raised, with {next} sent before the next flush`, function()
				local sim, event, _, rt = world("Five")
				local heard = {}
				sim.As(sim.Players[1]).Other.On(function(v)
					table.insert(heard, `{v.id} {v.hp}`)
				end)
				local tiny = 0
				sim.As(sim.Players[1]).Tiny.On(function()
					tiny += 1
				end)
				local real, seals = rt.Sched.EmitBroadcast, 0
				rt.Sched.EmitBroadcast = function(...)
					seals += 1
					if seals == 2 then
						error("test failure on the second seal")
					end
					real(...)
				end
				-- The 273rd value is the first that finds the second datagram full.
				local list = run(273, 500, -1)
				if first == "FireAll" then
					for _, v in list do
						event.FireAll(v)
					end
				else
					event.FireAllEach(list)
				end
				sim.Server.Other.FireAllEach(run(20))
				sim.ServerNet.Flush()
				expect(seals).toBe(2)
				local want = {}
				for i = 1, 20 do
					want[i] = `{i} {i}`
				end
				if next == "a value" then
					sim.Server.Other.FireAll({ id = 3, hp = 99 })
					want[3] = "3 99"
				elseif next == "a list" then
					sim.Server.Tiny.FireAllEach(run(20))
				end
				sim.Step(4)
				expect(heard).toEqual(want)
				expect(tiny).toBe(if next == "a list" then 20 else 0)
			end)
		end
	end

	-- Fail at the chosen broadcast datagram's seal. The returned function restores
	-- normal sealing.
	local function raiseAt(rt, at)
		local real, seals = rt.Sched.EmitBroadcast, 0
		rt.Sched.EmitBroadcast = function(...)
			seals += 1
			if seals == at then
				error("test failure on a seal")
			end
			real(...)
		end
		return function()
			rt.Sched.EmitBroadcast = real
			return seals
		end
	end

	it("sends the one to twenty values behind a list whose seal raised, and one sent before the next flush", function()
		local sim, event, _, rt = world("Five")
		local heard = {}
		sim.As(sim.Players[1]).Other.On(function(v)
			table.insert(heard, v.id)
		end)
		for tail = 1, 20 do
			table.clear(heard)
			local restore = raiseAt(rt, 2)
			event.FireAllEach(run(273, 500, -1))
			local want = {}
			for i, v in run(tail) do
				sim.Server.Other.FireAll(v)
				want[i] = i
			end
			sim.ServerNet.Flush()
			expect(restore()).toBe(2)
			sim.Server.Other.FireAll({ id = 5000, hp = 1 })
			sim.Step(3)
			table.sort(heard)
			table.insert(want, 5000)
			expect(heard).toEqual(want)
		end
	end)

	it("leaves no walk open when a flush raises inside a log sink", function()
		local sim, _, _, rt = world("Flat")
		local real = rt.Sched.EmitBroadcast
		rt.Sched.EmitBroadcast = function()
			error("test failure on a seal")
		end
		local tried = 0
		local conn = Net.OnLog(function(rec)
			if rec.Code == "FLUSH_ERROR" then
				tried += 1
				sim.Server.Flat.FireAll({ id = 2, hp = 1 })
				sim.ServerNet.Flush()
			end
		end, { Replace = true })
		sim.Server.Flat.FireAll({ id = 1, hp = 1 })
		sim.Step(2)
		conn:Disconnect()
		rt.Sched.EmitBroadcast = real
		sim.Step(10)
		expect({ tried > 0, rt.Sched.Walking, rt.Sched.Hot }).toEqual({ true, false, false })
	end)

	it("tells the over-budget warning although a later datagram's seal raised", function()
		local sim, event, _, rt = world("Five")
		sim.Run(6)
		local budget = rt.Sched.Budget
		budget.WindowStart, budget.WindowBytes = rt.FrameNow - 5.01, 1e6
		local logs = H.Logs()
		local restore = raiseAt(rt, 2)
		event.FireAllEach(run(273, 500, -1))
		sim.ServerNet.Flush()
		expect(restore()).toBe(2)
		logs.Stop()
		expect({ #logs.Find("BROADCAST_OVER_BUDGET"), #logs.Find("FLUSH_ERROR") }).toEqual({ 1, 1 })
	end)

	it("keeps what the warning's handler sends on its own events when the keys change in that frame", function()
		local signals = {}
		for i = 1, 96 do
			signals["Signal" .. i] = Net.ToClient(t.Struct({ id = t.U16, hp = t.U8 }), { Delivery = "Unreliable" })
		end
		signals.Crowd = latest({ id = t.U16, hp = t.U8 })
		local d = Net.Define("CrowdFaultsRotate", signals, { Audience = "Everyone" })
		local sim = track.Loopback(d, { Players = 1, Mode = "Integrity" })
		sim.Run(6)
		local rt, client = H.Server(sim), sim.As(sim.Players[1])
		local heard, want = {}, {}
		for i = 1, 96 do
			want[i] = i
			client["Signal" .. i].On(function(v)
				heard[i] = v.hp
			end)
		end
		local budget, epoch = rt.Sched.Budget, rt.GroupKey.Keys and rt.GroupKey.Keys.Epoch or 1
		sim.Server.Crowd.FireAllEach(run(20))
		sim.Run(5.1)
		local conn = Net.OnLog(function(rec)
			if rec.Code == "BROADCAST_OVER_BUDGET" then
				for i = 1, 96 do
					sim.Server["Signal" .. i].FireAll({ id = 1, hp = i })
				end
			end
		end, { Replace = true })
		budget.WindowStart, budget.WindowBytes = rt.FrameNow - 5.01, 1e6
		sim.ServerNet.Server.RotateGroupKey()
		sim.Server.Crowd.FireAllEach(run(20))
		sim.Step(8)
		conn:Disconnect()
		expect({ rt.GroupKey.Keys.Epoch, heard }).toEqual({ epoch + 1, want })
	end)

	it("keeps a Latest value that the warning's handler sends in the frame of a key change", function()
		local sim, event, _, rt = world("Five", "Integrity")
		sim.Run(6)
		local heard = {}
		sim.As(sim.Players[1]).Other.On(function(v)
			table.insert(heard, v.id)
		end)
		event.FireAllEach(run(20))
		sim.Run(5.1)
		local budget, epoch = rt.Sched.Budget, rt.GroupKey.Keys.Epoch
		local conn = Net.OnLog(function(rec)
			if rec.Code == "BROADCAST_OVER_BUDGET" then
				sim.Server.Other.FireAll({ id = 42, hp = 7 })
			end
		end, { Replace = true })
		budget.WindowStart, budget.WindowBytes = rt.FrameNow - 5.01, 1e6
		sim.ServerNet.Server.RotateGroupKey()
		event.FireAllEach(run(20))
		sim.Step(8)
		conn:Disconnect()
		expect({ rt.GroupKey.Keys.Epoch, heard }).toEqual({ epoch + 1, { 42 } })
	end)

	it("lets the warning's handler send another list and flush it", function()
		local sim, event, heard, rt = world("Five")
		sim.Run(6)
		local budget = rt.Sched.Budget
		budget.WindowStart, budget.WindowBytes = rt.FrameNow - 5.01, 1e6
		local order = {}
		local conn = Net.OnLog(function(rec)
			if rec.Code == "BROADCAST_OVER_BUDGET" then
				table.insert(order, "warned")
				event.FireAllEach(run(9, 8, -1))
				sim.ServerNet.Flush()
				table.insert(order, "flushed")
			end
		end, { Replace = true })
		event.FireAllEach(run(273, 500, -1))
		sim.Step(6)
		conn:Disconnect()
		local want = {}
		for _, list in { run(273, 500, -1), run(9, 8, -1) } do
			for _, v in list do
				table.insert(want, v.id)
			end
		end
		expect(order).toEqual({ "warned", "flushed" })
		expect(heard).toEqual(want)
	end)

	it("stops a list at a missing Bool wherever its buffer has grown", function()
		local d = Net.Define("CrowdFaultsBools", {
			Flat = Net.ToClient(
				{ id = t.U16, hp = t.U8, worn = t.Bool, alive = t.Bool },
				{ Delivery = "Unreliable", OnInvalid = "Drop" }
			),
		}, { Audience = "Everyone" })
		local sim = track.Loopback(d, { Mode = "Off" })
		sim.Step(3)
		local heard, want, rows = {}, {}, {}
		sim.As(sim.Players[1]).Flat.On(function(v)
			table.insert(heard, v)
		end)
		for i = 1, 450 do
			rows[i] = { id = 2 * i, hp = i % 251, worn = i % 2 == 0, alive = i % 3 == 0 }
			if i == 64 or i == 128 or i == 256 or i == 434 then
				rows[i].alive = nil
			else
				table.insert(want, rows[i])
			end
		end
		sim.Server.Flat.FireAllEach(rows)
		sim.Step(5)
		expect(heard).toEqual(want)
	end)

	for _, mode in { "Off", "Integrity" } do
		it(`reaches a resting client together with a patched value: {mode}`, function()
			local d = Net.Define("CrowdFaultsJoined", {
				Inv = Net.Value(t.Map(t.U16, t.Struct({ worn = t.Bool, n = t.U16 }), 1024), { Delta = true }),
				Near = latest({ id = t.U16, hp = t.U8, worn = t.Bool, alive = t.Bool }),
				Flat = Net.ToClient(
					{ id = t.U16, hp = t.U8, worn = t.Bool, alive = t.Bool },
					{ Delivery = "Unreliable", OnInvalid = "Drop" }
				),
				Ack = Net.ToServer(t.U16),
			}, { Audience = "Everyone" })
			local options = { Mode = mode, Players = 1, Seed = 111 }
			local sim = track.Loopback(d, if mode == "Off" then options else H.SignedS2C(options))
			local player = sim.Players[1]
			local client, crt = sim.As(player), H.Client(sim, player)
			local inv = {}
			for i = 1, 150 do
				inv[i] = { worn = false, n = i }
			end
			sim.Server.Inv.Set(inv)
			sim.Step(6)
			local near, flat, acks, seen = {}, {}, {}, {}
			client.Near.On(function(v)
				table.insert(near, v)
				if v.id == 14 then
					client.Ack.Fire(v.hp)
				end
			end)
			client.Flat.On(function(v)
				table.insert(flat, v)
			end)
			client.Inv.Observe(function(v, prev, keys)
				if v and v[7].worn then
					table.insert(seen, { prev[7].worn, v[7].n, keys })
				end
			end)
			sim.Server.Ack.On(function(_, id)
				table.insert(acks, id)
			end)
			sim.Run(32)
			local slots = require(Internal.Sched.Tab).Slots
			for _ = 1, 55 do
				if crt.Tab[slots.NOTE] > slots.NOTES + 2 then
					break
				end
				H.Frames(sim, 1)
			end
			-- The client has noted these Heartbeats but has yet to count them.
			expect(crt.Tab[slots.NOTE] > slots.NOTES + 2).toBe(true)
			local many = {}
			for i = 1, 320 do
				many[i] = { id = 2 * i, hp = i % 251, worn = i % 2 == 0, alive = i % 3 == 0 }
			end
			sim.Server.Near.FireAllEach(many)
			sim.Server.Inv.Patch({ [7] = { worn = true, n = 900 } })
			sim.Server.Flat.FireAllEach(many)
			sim.Step(9)
			expect(near).toEqual(many)
			expect(flat).toEqual(many)
			expect(acks).toEqual({ 7 })
			expect(client.Inv.Get()[7]).toEqual({ worn = true, n = 900 })
			expect(seen).toEqual({ { false, 900, { 7 } } })
		end)
	end

	it("an invalid bitmap must not supersede a previous valid datagram still in flight", function()
		local sim, event, heard, rt, ms = world("Tiny")
		local tr = rt.Transport
		local fire, held = tr.FireAllClients, nil
		tr.FireAllClients = function(lane, frame, ...)
			if lane ~= "V" then
				return fire(lane, frame, ...)
			end
			if held == nil then
				held = buffer.fromstring(buffer.tostring(frame))
				return
			end
			-- The mask has the right length and both ends set. All nine bits are set
			-- for a count of eight.
			local bad = string.char(0, 32, 20, ms.GlobalS2C, 8, 1, 255, 1, 10, 0, 1, 2, 3, 4, 5, 6, 7, 8)
			fire(lane, buffer.fromstring(buffer.readstring(frame, 0, 2) .. bad))
			fire(lane, held)
		end
		for _, v in run(8, 10) do
			event.FireAll(v)
		end
		sim.Step(2)
		expect(#heard).toBe(0)
		event.FireAll({ id = 100, hp = 5 })
		sim.Step(3)
		expect(heard).toEqual({ 10, 11, 12, 13, 14, 15, 16, 17 })
	end)

	it("does not grow the broadcast stream to a whole rejected list", function()
		local d = Net.Define("CrowdFaultsLarge", {
			Unit = Net.ToClient(t.Struct({ id = t.U16, hp = t.U8 }), { Delivery = "Unreliable", OnInvalid = "Error" }),
		}, { Audience = "Everyone" })
		local sim = track.Loopback(d, { Players = 1, Mode = "Off" })
		sim.Step(4)
		local rt = H.Server(sim)
		local event = sim.Server.Unit
		local cap = rt.Sched.VStream.Cap
		local ok = pcall(event.FireAllEach, table.create(65536, { id = 1, hp = 999 }))
		sim.Step(4)
		expect(ok).toBe(false)
		expect(rt.Sched.VStream.Cap).toBe(cap)
	end)

	it("after removing Refresh a later refresh never replaces a newer value with the old one", function()
		local function def(refresh)
			return Net.Define("CrowdFaultsRefresh", {
				Unit = Net.ToClient(
					t.Struct({ id = t.U16, hp = t.U8 }),
					{ Delivery = "Latest", LatestKey = "id", Refresh = refresh }
				),
			}, { Audience = "Everyone" })
		end
		local orig, again = def(0.5), def(nil)
		local sim = track.Loopback(orig, { Players = 1, Mode = "Off" })
		sim.Step(4)
		local p, rt = sim.Players[1], H.Server(sim)
		local event = sim.Server.Unit
		local seen = {}
		sim.As(p).Unit.On(function(v)
			if v.id == 1 then
				table.insert(seen, v.hp)
			end
		end)
		event.FireAll({ id = 1, hp = 88 })
		sim.Step(2)
		expect(seen).toEqual({ 88 })
		Runtime.Register(rt, H.Internal.BundleRecord(again))
		event.FireAllEach(run(8))
		sim.Step(2)
		expect(seen).toEqual({ 88, 1 })
		sim.Run(0.8)
		expect(seen[#seen]).toBe(1)
	end)

	it("sheds one value for each new key past 1,024", function()
		local sim, event, heard, rt, ms = world("Tiny")
		event.FireAllEach(run(1024, 2001))
		sim.Step(4)
		expect(#heard).toBe(1024)
		event.FireAllEach(run(1024, 1))
		event.FireAll({ id = 1025, hp = 1 })
		local tokens = rt.Sched.Datagram.Meta[rt.Sched.VLatest].Tokens[ms]
		local missing = 0
		for i = 1, 1024 do
			if not tokens[i] then
				missing = i
			end
		end
		event.FireAll({ id = 1, hp = 2 })
		-- Rows shed key 1 first, so adding it back costs a second key. Separate FireAll
		-- calls break the age tie differently and shed only one.
		expect({ missing, rt.Stats.Security.DgramShed, ms.Stats.Dropped.Shed }).toEqual({ 1, 2, 2 })
	end)

	for _, count in { 273, 1024 } do
		it(`sends what a log sink fires at the broadcast warning after the list, once each ({count})`, function()
			local sim = track.Loopback(E, {
				Players = 1,
				Mode = "Off",
				Config = { Server = { OutboundBytesPerSecond = 1024, OutboundBurst = 65536 } },
			})
			local event = sim.Server.Five
			local values = {}
			local heard = 0
			sim.As(sim.Players[1]).Five.On(function(v)
				heard += 1
				if v.id == 300 then
					table.insert(values, v.hp)
				end
			end)
			sim.Run(6)
			-- Start the five-second byte window and spend over 75% of
			-- the 1 KiB/s allowance.
			event.FireAll({ id = 800, hp = 8, x = 0 })
			sim.ServerNet.Flush()
			event.FireAllEach(run(700, 700, -1))
			sim.Step(3)
			sim.Run(5.1)
			heard = 0
			table.clear(values)
			local warnings = 0
			local conn = Net.OnLog(function(rec)
				if rec.Code == "BROADCAST_OVER_BUDGET" then
					warnings += 1
					event.FireAll({ id = 300, hp = 250, x = 0 })
				end
			end)
			-- Descending keys force BATCH just as for single sends. The sink runs
			-- during packing, so its value is later.
			local from = math.max(500, count)
			event.FireAllEach(run(count, from, -1))
			sim.Step(4)
			conn:Disconnect()
			local ok = pcall(event.FireAll, { id = 2000, hp = 9, x = 0 })
			expect({ warnings, heard, values, ok }).toEqual({ 1, count + 1, { (from - 299) % 256, 250 }, true })
		end)
	end

	it("keeps BATCH bytes and counters when room is tight, within 255 and after it", function()
		local sim, _, _, rt = world("Tiny")
		local S = sim.Server
		local small = run(8, 8, -1)
		local large = run(258)
		local function send(room, lists)
			local at = rt.Stats.Security.DgramShed
			local function each(e, rows)
				if lists then
					e.FireAllEach(rows)
				else
					for _, v in rows do
						e.FireAll(v)
					end
				end
			end
			S.Other.FireAll({ id = 1, hp = 0 })
			each(S.Tiny, small)
			S.Flat.FireAll({ id = 5, hp = 6 })
			each(S.Flat, large)
			each(S.Flat, small)
			local bodies = {}
			local bytes = 0
			Datagram.Pack(rt, nil, 8, 958, function(b, n)
				table.insert(bodies, buffer.readstring(b, 0, n))
				bytes += n + 14
			end, nil, nil, room + 14, 14)
			local shed = rt.Stats.Security.DgramShed - at
			local left = Datagram.Discard(rt, nil, H.Const.Drop.BcastShed, "BcastShed")
			return { table.concat(bodies, "/"), bytes, shed, left }
		end
		for word in string.gmatch(ROOMS, "%d+") do
			local room = tonumber(word)
			local want = send(room, false)
			expect(send(room, true)).toEqual(want)
		end
	end)

	it("discards counts of mixed blocks and runs and reuses the next stream cleanly", function()
		local sim, event, heard, rt, ms = world("Flat")
		sim.Server.Tiny.FireAllEach(run(70))
		sim.Server.Other.FireAllEach(run(15, 100))
		event.FireAllEach(run(10))
		event.FireAll({ id = 11, hp = 4 })
		event.FireAllEach(run(30))
		local before = rt.Stats.Security.BcastShed
		local old = ms.Stats.Dropped.Shed
		local one = Datagram.Discard(rt, nil, H.Const.Drop.BcastShed, "BcastShed", true)
		local two = Datagram.Discard(rt, nil, H.Const.Drop.BcastShed, "BcastShed")
		expect({ one, two, rt.Stats.Security.BcastShed - before, ms.Stats.Dropped.Shed - old }).toEqual({
			41,
			85,
			126,
			41,
		})
		event.FireAll({ id = 7, hp = 1 })
		sim.Step(3)
		expect(heard).toEqual({ 7 })
	end)

	it("leaves a delayed old block behind a new epoch's list", function()
		local sim, event, heard, rt = world("Tiny", "Integrity")
		sim.Run(6)
		local tr = rt.Transport
		local fire = tr.FireAllClients
		local held
		tr.FireAllClients = function(lane, b, ...)
			if lane == "V" and held == nil then
				held = buffer.fromstring(buffer.tostring(b))
				return
			end
			return fire(lane, b, ...)
		end
		event.FireAllEach(run(16))
		sim.Step(2)
		sim.ServerNet.Server.RotateGroupKey()
		sim.Step(4)
		expect(rt.GroupKey.Keys.Epoch).toBe(2)
		event.FireAllEach(run(8))
		sim.Step(2)
		fire("V", held)
		sim.Step(2)
		expect(heard).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8 })
	end)

	it("counts the bytes of a row alone in its datagram without a length", function()
		local d = Net.Define("CrowdFaultsBytes", {
			Head = latest({ id = t.U16, hp = t.U8 }),
			Unit = latest({ id = t.U16, hp = t.U8, x = t.U32, z = t.Vector3() }),
		}, { Audience = "Everyone" })
		local sim = track.Loopback(d, { Players = 1, Mode = "Off" })
		sim.Step(4)
		local p = sim.Players[1]
		local charges, heard = {}, 0
		sim.As(p).Unit.On(function()
			heard += 1
		end)
		sim.ClientNet(p).Use({
			Name = "Size",
			Inbound = function(ctx, v)
				if ctx.Event == "CrowdFaultsBytes.Unit" then
					charges[v.id] = ctx.Bytes
					return ctx.Bytes <= 20
				end
				return true
			end,
		})
		-- After the first five bytes, 19-byte Unit bodies fit in groups of 49, 50 and
		-- 50. That leaves one Unit alone in its datagram.
		sim.Server.Head.FireAll({ id = 1, hp = 5 })
		local list = run(150)
		for _, v in list do
			v.z = Vector3.one
		end
		sim.Server.Unit.FireAllEach(list)
		sim.Step(3)
		local client = Runtime.Stats(sim._ClientRuntime(p)).Definitions["CrowdFaultsBytes.Unit"]
		local server = sim.Stats().Definitions["CrowdFaultsBytes.Unit"]
		-- The last row has no length byte, so the hook sees 20 bytes and the counters
		-- total 3,000. A length byte would give 21 and 3,001.
		expect({ heard, charges[150], client.BytesIn, server.BytesOut }).toEqual({ 150, 20, 3000, 3000 })
	end)

	it("sends all rows but the last when only its distance from the others makes the record too long", function()
		local sim, _, _, rt = world("Five")
		local list = run(19)
		table.insert(list, { id = 150, hp = 99 })
		sim.Server.Other.FireAllEach(list)
		Datagram.Pack(rt, nil, 1, 958, function() end, nil, nil, 28 + 14, 14)
		expect(Datagram.PendingCount(rt, rt.Sched.VLatest)).toBe(1)
	end)

	it("does not overspend a 100-byte payload allowance", function()
		local _, event, _, rt = world("Tiny")
		event.FireAllEach(run(92))
		local total = 0
		Datagram.Pack(rt, nil, 8, 958, function(_, n)
			total += n + 14
		end, nil, nil, 114, 14)
		expect(total <= 114).toBe(true)
	end)

	it("can pack an exact eight-byte allowance when only the key is sent", function()
		local _, event, _, rt = world("Only")
		for room = 0, 14 do
			event.FireAllEach(run(8))
			local total = 0
			Datagram.Pack(rt, nil, 8, 958, function(_, n)
				total += n + 14
			end, nil, nil, room + 14, 14)
			expect(total <= room + 14).toBe(true)
			Datagram.Discard(rt, nil, H.Const.Drop.BcastShed, "BcastShed")
		end
	end)

	it("leaves a refused row out without moving the next key or the next record", function()
		local d = Net.Define("CrowdFaultsHeader", {
			A = latest({ id = t.U24, up = t.Bool, z = t.F32 }),
			B = latest({ id = t.Int(-9000000, 1), up = t.Bool, a = t.F32 }),
			C = latest({ id = t.Int(-2 ^ 53, -2 ^ 53 + 65535), a = t.U16, up = t.Bool, z = t.F32 }),
		}, { Audience = "Everyone" })
		local sim = track.Loopback(d, { Players = 1, Mode = "Off" })
		sim.Step(4)
		local p, rt = sim.Players[1], H.Server(sim)
		local heard, want = {}, {}
		local fire = rt.Transport.FireAllClients
		local sentinel = string.pack("<f", 123.125)
		rt.Transport.FireAllClients = function(lane, b, ...)
			if lane == "V" then
				local s = buffer.tostring(b)
				local pos = 1
				for _ = 1, 3 do
					local at = assert(string.find(s, sentinel, pos, true))
					s = string.sub(s, 1, at - 1) .. "\0\0\192\127" .. string.sub(s, at + 4)
					pos = at + 4
				end
				b = buffer.fromstring(s)
			end
			return fire(lane, b, ...)
		end
		for _, name in { "A", "B", "C" } do
			sim.As(p)[name].On(function(v)
				table.insert(heard, { name, v.id, v.up, v.a, v.z })
			end)
			local list = {}
			for i, off in { 0, 2, 7, 8, 9, 15, 16, 17, 23, 24, 31, 32 } do
				local x = if i == 5 then 123.125 else i
				local id = if name == "A"
					then 16777215 - 32 + off
					elseif name == "B" then -9000000 + off
					else -2 ^ 53 + off
				local a = if name == "A" then nil elseif name == "B" then x else i
				local z = if name == "B" then nil else x
				local up = i % 2 == 0
				list[i] = { id = id, a = a, z = z, up = up }
				if i ~= 5 then
					table.insert(want, { name, id, up, a, z })
				end
			end
			sim.Server[name].FireAllEach(list)
		end
		sim.Step(2)
		expect(heard).toEqual(want)
	end)

	it("revoke clears only the granted player's slots and preserves public rows", function()
		local d = Net.Define(
			"CrowdFaultsGranted",
			{ Unit = latest({ id = t.U16, hp = t.U8 }) },
			{ Audience = "Granted" }
		)
		local sim = track.Loopback(E, { Players = 2, Mode = "Off", Defines = { d } })
		local a, b = sim.Players[1], sim.Players[2]
		local server = sim.ServerNet.Server
		server.Grant(a, "CrowdFaultsGranted")
		server.Grant(b, "CrowdFaultsGranted")
		sim.Step(5)
		local got = { 0, 0, 0, 0 }
		for i, p in { a, b } do
			sim.AsOf(d, p).Unit.On(function()
				got[i] += 1
			end)
			sim.As(p).Tiny.On(function()
				got[i + 2] += 1
			end)
		end
		sim.Server.Tiny.FireAllEach(run(12))
		sim.ServerOf(d).Unit.FireAllEach(run(12))
		server.Revoke(a, "CrowdFaultsGranted")
		sim.Step(4)
		local m = sim.Stats().Definitions["CrowdFaultsGranted.Unit"]
		expect({ got, m.Dropped.NotGranted }).toEqual({ { 0, 12, 12, 12 }, 12 })
	end)

	it("interleaves two lists with a player send, another player leaving, and a listener sending back", function()
		local sim = track.Loopback(E, { Players = 3, Mode = "Off" })
		sim.Step(4)
		local a, b, c = sim.Players[1], sim.Players[2], sim.Players[3]
		local heard = { {}, {} }
		for i, p in { a, b } do
			sim.As(p).Tiny.On(function(v)
				table.insert(heard[i], v.id)
				if i == 1 and v.id == 1 then
					sim.Server.Tiny.FireAllEach(run(8, 31))
				end
			end)
		end
		local e = sim.Server.Tiny
		e.FireAllEach(run(8))
		e.Fire(a, { id = 99, hp = 5 })
		sim.RemovePlayer(c)
		e.FireAllEach(run(8, 11))
		sim.Step(6)
		local first, second = {}, {}
		local targeted = 0
		for _, id in heard[1] do
			if id == 99 then
				targeted += 1
			else
				table.insert(first, id)
			end
		end
		for _, start in { 1, 11, 31 } do
			for i = start, start + 7 do
				table.insert(second, i)
			end
		end
		expect({ targeted, first, heard[2] }).toEqual({ 1, second, second })
	end)
end)
