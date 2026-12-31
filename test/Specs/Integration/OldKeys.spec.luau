--!nonstrict
-- Both ends check for unused LatestKey keys once a minute. Forgetting a key must leave
-- sends and deliveries unchanged.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local OldKeys = require(Signet.Sched.OldKeys)
local LatestRx = require(Signet.Sched.LatestRx)
local Datagram = require(Signet.Sched.Datagram)
local Tab = require(Signet.Sched.Tab)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, MockNet = Harness.Net, Harness.MockNet
local Runtime = Harness.Internal.Runtime
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Spot = { id = t.U16, x = t.U16 }
local LATEST = { Delivery = "Latest", LatestKey = "id" }
local Bundle = Net.Define("IntegrationOldKeys", {
	Unit = Net.ToClient(Spot, LATEST),
	Named = Net.ToClient({ id = t.U16, name = t.String(90) }, LATEST),
	Fresh = Net.ToClient(Spot, { Delivery = "Latest", LatestKey = "id", Refresh = 0.3 }),
	Slow = Net.ToClient(Spot, { Delivery = "Latest", LatestKey = "id", Refresh = 40 }),
	Level = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Up = Net.ToServer(Spot, LATEST),
	Aim = Net.ToServer(t.U16, { Delivery = "Latest" }),
	Both = Net.Duplex(Spot, LATEST),
})
local RICH = { Server = { OutboundBytesPerSecond = 8388608, OutboundBurst = 16777216 } }
local Record = Harness.Internal.BundleRecord(Bundle)
local Extra = Net.Define("IntegrationOldKeysExtra", {
	Unit = Net.ToClient(Spot, LATEST),
	Quiet = Net.ToClient(Spot, { Delivery = "Latest", LatestKey = "id", Refresh = 0.1 }),
}, { Audience = "Granted" })

local function member(rt, path: string)
	return Runtime.Member(rt, Record.ByPath[path])
end

-- Count only the slots that have a key.
local function slots(lane: any): number
	local n = 0
	for token, slot in lane do
		n += if token == slot then 1 else 0
	end
	return n
end

-- Count the keys a receiver tracks across all lanes for this member.
local function numbers(rt: any, path: string, player: any?): number
	local root, n = member(rt, path).LatestRx, 0
	local scope = if root ~= nil and player ~= nil then root[player] else root
	for _, lane in { "U", "V" } do
		for _, seq in if scope ~= nil then scope[lane] or {} else {} do
			n += if type(seq) == "number" then 1 else 0
		end
	end
	return n - if scope ~= nil then (if scope.U then 1 else 0) + (if scope.V then 1 else 0) else 0
end

-- Run one check or force a whole round as if the last round began a minute ago.
local function look(rt: any)
	if rt.Tab ~= nil then
		Tab.CatchUp(rt)
	end
	if rt.Sched.Datagram.KeysAt < math.huge then
		OldKeys.Look(rt, rt.FrameNow)
	end
end
local function round(rt: any)
	local scratch = rt.Sched.Datagram
	scratch.KeysAt = if scratch.KeysAt < math.huge then 0 else math.huge -- due unless disabled
	for _ = 1, 50 do
		look(rt)
		if rt.Sched.Datagram.KeysAt > rt.FrameNow then
			return
		end
	end
end

local function twin(seed: number, mode: string, forgets: boolean)
	local x = seed
	local function rnd(n: number): number
		x = (x * 1103515245 + 12345) % 2147483648
		return x // 65536 % n + 1
	end
	local poor = seed % 3 == 0
	local sim = track.Loopback(Bundle, {
		Mode = mode,
		Players = 2,
		Seed = seed,
		Defines = { Extra },
		Config = { Server = if poor then { OutboundBytesPerSecond = 5000, OutboundBurst = 1500 } else {} },
	})
	sim.Step(4)
	local rt, S = Harness.Server(sim), sim.Server
	Harness.StepUntil(sim, function()
		return rt.Frame >= 60
	end, 120, "a common start")
	local log, alive, forgot, first = {}, table.clone(sim.Players), 0, 1
	for i, p in sim.Players do
		for _, path in { "Unit", "Named", "Fresh", "Slow", "Level", "Both" } do
			sim.As(p)[path].On(function(v)
				local text = if type(v) == "table" then `{v.id}={v.x or v.name}` else tostring(v)
				table.insert(log, `{rt.Frame} P{i} {path} {text}`)
			end)
		end
		sim.AsOf(Extra, p).Unit.On(function(v)
			table.insert(log, `{rt.Frame} P{i} extra {v.id}={v.x}`)
		end)
	end
	for _, path in { "Up", "Both" } do
		S[path].On(function(p, v)
			table.insert(log, `{rt.Frame} {path} {table.find(sim.Players, p) or 0} {v.id}={v.x}`)
		end)
	end
	MockNet.SetConditions(sim._MockNet, {
		Latency = 0.03,
		Jitter = 0.03,
		Loss = 0.1,
		Duplicate = 0.1,
		Reorder = 0.3,
		-- Some reordered frames arrive inside the replay window and others beyond it.
		ReorderDelay = 1.5,
	})
	local granted = false
	for frame = 1, 420 do
		if frame == 200 then
			sim.ServerNet.Server.RotateGroupKey()
		elseif frame == 300 then
			sim.RemovePlayer(table.remove(alive))
		end
		-- Quiet stretches let keys fall out of use. A small pool makes the same keys
		-- likely to return.
		for _ = 1, if frame % 60 > 40 then rnd(2) - 1 else rnd(4) do
			local p, k, value = alive[rnd(#alive)], rnd(13), { id = rnd(12), x = frame }
			if k <= 2 then
				S.Unit.FireAll(value)
			elseif k == 3 then
				local list, from = {}, rnd(5)
				for i = 1, 6 + rnd(8) do
					list[i] = { id = from + i, x = frame }
				end
				S.Unit.FireAllEach(list)
			elseif k == 4 then
				S.Unit.Fire(p, value)
			elseif k == 5 then
				S.Named.FireAll({ id = value.id, name = string.rep("n", rnd(90)) })
			elseif k <= 7 and poor then
				-- With little budget, a forgotten Refresh key rejoins the back of the
				-- queue and can arrive later. Send an unkeyed event here instead.
				S.Level.Fire(p, frame)
			elseif k == 6 then
				S.Fresh.FireAll({ id = value.id, x = rnd(2) })
			elseif k == 7 then
				S.Fresh.Fire(p, { id = value.id, x = rnd(2) })
			elseif k == 8 then
				S.Level.FireAll(frame)
			elseif k <= 10 then
				sim.As(p).Up.Fire(value)
			elseif k == 11 then
				sim.As(p).Both.Fire(value)
				S.Both.Fire(p, value)
			elseif k == 12 and rnd(6) == 1 then
				granted = not granted
				local verb = if granted then sim.ServerNet.Server.Grant else sim.ServerNet.Server.Revoke
				verb(alive[1], "IntegrationOldKeysExtra")
			elseif k == 13 and granted then
				sim.ServerOf(Extra).Unit.Fire(alive[1], value)
			end
		end
		Harness.Frames(sim, 1)
		if forgets then
			local before = slots(rt.Sched.VLatest)
			round(rt)
			forgot += before - slots(rt.Sched.VLatest)
			for _, p in alive do
				round(Harness.Client(sim, p))
			end
		else
			for _, p in alive do
				Tab.CatchUp(Harness.Client(sim, p))
			end
		end
		-- Keys have no order within a frame, so compare each frame's deliveries after
		-- sorting.
		local now = table.move(log, first, #log, 1, {})
		table.sort(now)
		table.move(now, 1, #now, first, log)
		first = #log + 1
	end
	local stats = rt.Stats.Lanes
	table.insert(log, `{stats.V.BytesOut} {stats.U.BytesOut} {stats.V.FramesOut} {stats.U.FramesOut}`)
	table.insert(log, `{rt.Stats.Security.DgramShed} {rt.Stats.Security.BcastShed}`)
	expect(#MockNet.TakeErrors(sim._MockNet)).toBe(0)
	return log, forgot
end

describe("LatestKey keys out of use", function()
	it("are looked for from the first key on, whether sent, sent as a list or heard", function()
		for _, how in { "FireAll", "Fire", "FireAllEach", "Up", "Level" } do
			local sim = track.Loopback(Bundle, { Mode = "Off" })
			local rt, p, S = Harness.Server(sim), sim.Players[1], sim.Server
			local client = Harness.Client(sim, p)
			sim.Step(2)
			local list = {}
			for id = 1, 9 do
				list[id] = { id = id, x = id }
			end
			if how == "FireAllEach" then
				S.Unit.FireAllEach(list)
				expect(slots(rt.Sched.VLatest)).toBe(0) -- a list needs no keyed slots
			elseif how == "FireAll" then
				S.Unit.FireAll(list[1])
			elseif how == "Fire" then
				S.Unit.Fire(p, list[1])
			elseif how == "Up" then
				sim.As(p).Up.Fire(list[1])
			else
				S.Level.FireAll(1) -- unkeyed event
				sim.As(p).Up.Fire(list[1])
				sim.As(p).Up.Fire(list[2])
				client.Sched.Datagram.KeysAt = math.huge
			end
			sim.Run(0.2)
			local looks = { rt.Sched.Datagram.KeysAt < math.huge, client.Sched.Datagram.KeysAt < math.huge }
			expect(looks).toEqual({ true, how ~= "Level" })
		end
	end)

	it("leave room under the 1,024 keys, and the memory account, for those that come", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local rt, p, S = Harness.Server(sim), sim.Players[1], sim.Server
		local ps, memory = Harness.PlayerState(sim, p), 0
		sim.Step(2)
		memory = ps.Memory
		local id = 0
		local function some(n: number)
			for _ = 1, n do
				id += 1
				S.Unit.FireAll({ id = id, x = 1 })
			end
			sim.Run(0.1)
		end
		some(1000)
		some(60)
		-- These 20 evictions use the list of oldest keys built by the previous batch.
		some(20)
		expect(slots(rt.Sched.VLatest)).toBe(1024)
		round(rt)
		for k = id - 99, id do
			S.Unit.FireAll({ id = k, x = 2 })
		end
		sim.Run(0.1)
		local lane = rt.Sched.VLatest
		round(rt)
		expect(slots(rt.Sched.VLatest)).toBe(100)
		expect(rt.Sched.VLatest).never.toBe(lane) -- release the large table
		for _ = 1, 12 do
			some(100)
			expect(slots(rt.Sched.VLatest)).toBe(math.min(1024, id - 980))
		end
		-- Some of the client's 90 keys still lie inside the replay window.
		for k = 1, 90 do
			sim.As(p).Up.Fire({ id = k, x = 1 })
			sim.Run(1 / 60)
		end
		round(rt)
		round(rt)
		local kept = numbers(rt, "Up", p)
		expect(kept).toBe(64)
		expect(member(rt, "Up").LatestRx[p].U[LatestRx.COUNT]).toBe(kept)
		expect(ps.Memory).toBe(memory + kept * 40)
	end)

	it("are forgotten on both ends one to two minutes after their last use, and then nothing looks any more", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local rt, p, S = Harness.Server(sim), sim.Players[1], sim.Server
		local client = Harness.Client(sim, p)
		local cs, ps = client.Client, Harness.PlayerState(sim, p)
		sim.Step(2)
		local memory, session = ps.Memory, Harness.Session(sim, p)
		expect(rt.Sched.Datagram.KeysAt).toBe(math.huge)
		local list = {}
		for id = 1, 100 do
			list[id] = { id = id, x = id }
			S.Unit.Fire(p, list[id])
			S.Named.FireAll({ id = id, name = "n" })
			sim.As(p).Up.Fire(list[id])
			sim.Run(1 / 60)
		end
		S.Unit.FireAllEach(list)
		S.Level.FireAll(1)
		sim.Run(50)
		local lane, blocks = rt.Sched.VLatest, rt.Sched.Datagram.Meta[rt.Sched.VLatest].Blocks
		expect({ slots(session.Latest), slots(lane), slots(cs.Latest) }).toEqual({ 100, 100, 100 })
		expect((next(blocks))).never.toBeNil()
		expect(numbers(client, "Named")).toBe(100)
		expect(numbers(rt, "Up", p)).toBe(100)
		expect(ps.Memory).toBe(memory + 100 * 40)
		-- Only newer datagrams can push the last keys out of the replay window.
		for i = 1, 70 do
			S.Level.FireAll(i)
			S.Level.Fire(p, i)
			sim.As(p).Both.Fire({ id = 1, x = i })
			sim.Run(1 / 60)
		end
		sim.Run(75)
		expect({ slots(session.Latest), slots(rt.Sched.VLatest) }).toEqual({ 0, 0 })
		-- Level keeps its one unkeyed slot.
		expect(rt.Sched.VLatest[member(rt, "Level")]).never.toBeNil()
		expect((next(blocks))).toBeNil()
		sim.Run(60)
		expect(slots(cs.Latest)).toBe(0)
		expect(numbers(client, "Named")).toBe(0)
		expect(numbers(rt, "Up", p)).toBe(0)
		expect(ps.Memory).toBe(memory + 40) -- one Both key still in the window
		expect(member(rt, "Up").LatestRx[p]).toBeNil()
		-- Send 70 more datagrams without keys. Once the player leaves, the server has
		-- no keys left to check.
		for i = 1, 70 do
			S.Level.FireAll(i)
			sim.Run(1 / 60)
		end
		expect(rt.Sched.Datagram.KeysAt < math.huge).toBe(true)
		sim.RemovePlayer(p)
		sim.Run(61)
		expect(rt.Sched.Datagram.KeysAt).toBe(math.huge)
		expect(ps.Memory).toBe(0)
	end)

	it("leave nothing to look for, though events without a key go on", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local rt, p, S = Harness.Server(sim), sim.Players[1], sim.Server
		local client = Harness.Client(sim, p)
		sim.Step(2)
		S.Unit.FireAll({ id = 1, x = 1 })
		sim.As(p).Up.Fire({ id = 1, x = 1 })
		for i = 1, 75 do
			S.Level.FireAll(i)
			sim.As(p).Aim.Fire(i)
			sim.Run(1 / 60)
		end
		expect({ rt.Sched.Datagram.KeysAt < math.huge, client.Sched.Datagram.KeysAt < math.huge }).toEqual({
			true,
			true,
		})
		sim.Run(130)
		expect({ rt.Sched.Datagram.KeysAt, client.Sched.Datagram.KeysAt }).toEqual({ math.huge, math.huge })
	end)

	it("wake no server that rests", function()
		local beats = {}
		for case = 1, 2 do
			local sim = track.Loopback(Bundle, { Mode = "Off" })
			local rt = Harness.Server(sim)
			sim.Step(2)
			for id = 1, 20 do
				sim.Server.Unit.FireAll({ id = id, x = id })
			end
			sim.Run(1)
			if case == 2 then
				rt.Sched.Datagram.KeysAt = math.huge -- disable checks
			end
			local n, beat = 0, rt.Sched.Beat
			rt.Sched.Beat = function(...)
				n += 1
				return beat(...)
			end
			sim.Run(130)
			beats[case] = n
			expect(slots(rt.Sched.VLatest)).toBe(if case == 1 then 0 else 20)
		end
		expect(beats[1]).toBe(beats[2])
	end)

	it(
		"stay while a value waits, while Refresh has it to send, and while a refire of its bytes would be skipped",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Off" })
			local rt, S = Harness.Server(sim), sim.Server
			sim.Step(2)
			local got = {}
			sim.As(sim.Players[1]).Slow.On(function(v)
				table.insert(got, v.x)
			end)
			S.Slow.FireAll({ id = 1, x = 5 })
			sim.Run(125) -- sends at 0, 40, 80 and 120 seconds
			expect(got).toEqual({ 5, 5, 5, 5 })
			round(rt)
			round(rt)
			expect(slots(rt.Sched.VLatest)).toBe(1)
			S.Slow.FireAll({ id = 1, x = 5 }) -- same bytes within Refresh
			sim.Run(1)
			expect(#got).toBe(4)
			sim.Run(130)
			expect(slots(rt.Sched.VLatest)).toBe(0)
			S.Slow.FireAll({ id = 1, x = 5 })
			sim.Run(1)
			expect(#got).toBe(5)
			-- A pending value must survive the round.
			S.Unit.FireAll({ id = 3, x = 1 })
			rt.Frame += 5
			round(rt)
			round(rt)
			expect(Datagram.PendingCount(rt, rt.Sched.VLatest)).toBe(1)
			local heard = {}
			sim.As(sim.Players[1]).Unit.On(function(v)
				table.insert(heard, `{v.id}={v.x}`)
			end)
			sim.Run(1)
			expect(heard).toEqual({ "3=1" })
			table.clear(heard)
			-- A pending list must keep its member's slots too.
			local list = {}
			for id = 1, 9 do
				list[id] = { id = id, x = id }
			end
			S.Unit.FireAllEach(list)
			rt.Frame += 5
			round(rt)
			round(rt)
			S.Unit.FireAll({ id = 3, x = 7 }) -- replaces the list entry
			sim.Run(1)
			expect(heard).toEqual({ "1=1", "2=2", "3=7", "4=4", "5=5", "6=6", "7=7", "8=8", "9=9" })
		end
	)

	it("are looked through at most 1,024 at a time, also those of one player, and none is passed over", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 3, Config = RICH })
		local rt, S = Harness.Server(sim), sim.Server
		local client = Harness.Client(sim, sim.Players[1])
		sim.Step(2)
		local PATHS = { "Unit", "Both", "Named" }
		for _, path in PATHS do
			for id = 1, 1024 do
				local value: any = { id = id, x = id, name = "n" }
				S[path].Fire(sim.Players[1], value)
				if path ~= "Both" then
					S[path].FireAll(value)
				end
			end
			for id = 1, 600 do
				S[path].Fire(sim.Players[2], { id = id, x = id, name = "n" })
			end
			sim.Run(1)
		end
		local function count(): number
			local n = slots(rt.Sched.VLatest)
			for _, session in rt.Sessions do
				n += slots(session.Latest)
			end
			return n
		end
		local function heard(): number
			return numbers(client, "Unit") + numbers(client, "Both") + numbers(client, "Named")
		end
		sim.Run(5)
		round(rt)
		rt.Frame += 5
		round(client)
		client.GroupKey.Epochs[client.GroupKey.Current].RxV.Highest += 100
		client.Client.RxU.Highest += 100
		expect(heard()).toBe(5 * 1024)
		for _, side in { { rt, count }, { client, heard } } do
			local at: any, left: any, now: any = side[1], side[2], nil
			now = at.FrameNow
			local n, looks, late = left(), 0, false
			at.Sched.Datagram.KeysAt = 0
			repeat
				look(at)
				looks += 1
				at.FrameNow += 0.5
				local after = left()
				expect(n - after <= 1024).toBe(true)
				n = after
				for i = 1, 2 do
					if at == rt and n > 0 and not late and slots(rt.Sessions[sim.Players[i]].Latest) == 0 then
						late = true -- lane already checked this round
						S.Named.Fire(sim.Players[i], { id = 1, name = "late" })
						n += 1
					end
				end
			until at.Sched.Datagram.KeysAt > at.FrameNow or looks == 30
			expect(looks >= 5).toBe(true)
			expect(looks < 30).toBe(true)
			if at == rt then
				-- The minute runs from the start of this round.
				expect({ late, n, at.Sched.Datagram.KeysAt }).toEqual({ true, 1, now + 60 })
			else
				expect(n).toBe(0)
			end
		end
		sim.Run(130)
		expect(count()).toBe(0)
	end)

	it("leave the order in which the 1,024 let go of the others, with one whose frame came late", function()
		for case = 1, 3 do
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local rt = Harness.Client(sim, sim.Players[1])
			sim.Server.Level.FireAll(1)
			sim.Step(5)
			local ms, rx = member(rt, "Unit"), rt.GroupKey.Epochs[rt.GroupKey.Current].RxV
			local function hear(id: number, seq: number): boolean
				rx.Highest = math.max(rx.Highest, seq)
				return Datagram.AcceptLatest(rt, "V", ms, nil, id, seq)
			end
			local from = rx.Highest
			hear(1, from + 1)
			hear(2, from + 2)
			for id = 4, 1025 do
				hear(id, from + 6 + id // 100)
			end
			-- Key 3 arrives late and exceeds the 1,024-key limit, so key 1 goes first.
			expect(hear(3, from + 5)).toBe(true)
			rx.Highest = from + 66
			if case == 2 then
				round(rt)
				expect(ms.LatestRx.V[2]).toBeNil()
			elseif case == 3 then
				hear(2, from + 40) -- key 2 is no longer among the oldest
				rx.Highest = from + 70
				round(rt)
				expect(ms.LatestRx.V[3]).toBeNil()
				hear(1026, from + 71)
				hear(1027, from + 71)
				expect({ ms.LatestRx.V[2], ms.LatestRx.V[4] }).toEqual({ from + 40 })
				continue
			end
			hear(1026, from + 67)
			hear(1027, from + 67)
			expect(hear(3, from + 4)).toBe(false) -- older than the accepted sequence
			for id = 1000, 1025 do -- most recent sequence
				expect(ms.LatestRx.V[id]).toBe(from + 16)
			end
		end
	end)

	it("of Refresh leave its list when their define is taken from the player", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Defines = { Extra } })
		local rt, p = Harness.Server(sim), sim.Players[1]
		sim.ServerNet.Server.Grant(p, "IntegrationOldKeysExtra")
		sim.Step(4)
		for id = 1, 200 do
			sim.ServerOf(Extra).Quiet.Fire(p, { id = id, x = 1 })
		end
		sim.Server.Slow.Fire(p, { id = 1, x = 1 }) -- keeps the lane alive
		sim.Run(3)
		local session = Harness.Session(sim, p)
		expect(#rt.Sched.Datagram.Meta[session.Latest].Fresh).toBe(201)
		sim.ServerNet.Server.Revoke(p, "IntegrationOldKeysExtra")
		round(rt)
		expect(#rt.Sched.Datagram.Meta[session.Latest].Fresh).toBe(1)
	end)

	it("of Refresh leave its list, a part at a time", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Config = RICH })
		local rt, p, S = Harness.Server(sim), sim.Players[1], sim.Server
		sim.Step(2)
		for id = 1, 900 do
			S.Fresh.Fire(p, { id = id, x = 1 })
			S.Slow.Fire(p, { id = id, x = 1 })
		end
		sim.Run(3)
		round(rt)
		rt.Frame += 5
		round(rt)
		local lane = Harness.Session(sim, p).Latest
		local meta = rt.Sched.Datagram.Meta[lane]
		expect({ slots(lane), #meta.Fresh }).toEqual({ 900, 900 }) -- only Slow remains
		for _, slot in meta.Fresh do
			expect(lane[slot]).toBe(slot)
		end
	end)

	it("lose no value whose field runs a round while it is sent", function()
		-- Salted IDs take a separate path.
		for _, mode in { "Off", "Integrity" } do
			local sim = track.Loopback(Bundle, { Mode = mode, Defines = { Extra } })
			local rt, p, S = Harness.Server(sim), sim.Players[1], sim.Server
			sim.ServerNet.Server.Grant(p, "IntegrationOldKeysExtra")
			sim.Step(4)
			local E, heard = sim.ServerOf(Extra), {}
			sim.As(p).Unit.On(function(v)
				table.insert(heard, v.x)
			end)
			sim.AsOf(Extra, p).Unit.On(function(v)
				table.insert(heard, v.x)
			end)
			local sends = {
				S.Unit.FireAll,
				function(v)
					S.Unit.Fire(p, v)
				end,
				E.Unit.FireAll,
				function(v)
					E.Unit.Fire(p, v)
				end,
				function(v)
					S.Unit.FireAllEach({ v })
				end,
			}
			for i, send in sends do
				for reads = 1, 4 do
					send({ id = 1, x = 0 })
					sim.Run(0.1)
					round(rt)
					rt.Frame += 5
					send({ id = 99, x = 0 }) -- keeps the lane populated after the round
					sim.Run(0.1)
					table.clear(heard)
					local n = 0
					send(setmetatable({ x = i }, {
						__index = function(_, k)
							if k ~= "id" then
								return nil
							end
							n += 1
							if n == reads then
								round(rt)
							end
							return 1
						end,
					}))
					sim.Run(0.1)
					expect({ mode, i, reads, heard }).toEqual({ mode, i, reads, { i } })
				end
			end
		end
	end)

	it("lose no broadcast whose field runs one while the ids are made anew", function()
		for reads = 1, 3 do
			local sim = track.Loopback(Bundle, { Players = 0, Manual = true, Mode = "Integrity" })
			local rt, S = Harness.Server(sim), sim.Server
			sim.Step(2)
			S.Unit.FireAll({ id = 1, x = 0 })
			sim.Run(0.1)
			rt.Frame += 5
			S.Unit.FireAll({ id = 99, x = 0 }) -- keeps the slot alive
			sim.Run(0.1)
			sim.ServerNet.Configure({ Profile = { TagBytes = 8 } })
			expect(rt.GroupKey.Ids).toBeNil()
			local lane, n = rt.Sched.VLatest, 0
			S.Unit.FireAll(setmetatable({ x = 42 }, {
				__index = function(_, k)
					if k ~= "id" then
						return nil
					end
					n += 1
					if n == reads then
						round(rt)
					end
					return 1
				end,
			}))
			local sent = rt.Stats.Lanes.V.FramesOut
			sim.Run(0.1)
			expect({ reads, rt.Stats.Lanes.V.FramesOut - sent }).toEqual({ reads, 1 })
			expect(rt.Sched.Datagram.Meta[lane] == nil or rt.Sched.VLatest == lane).toBe(true)
			local p = sim.AddPlayer()
			sim.Step(10)
			local heard = {}
			sim.As(p).Unit.On(function(v)
				table.insert(heard, v.x)
			end)
			S.Unit.FireAll({ id = 1, x = 999 })
			sim.Run(0.1)
			expect({ reads, heard } :: { any }).toEqual({ reads, { 999 } })
		end
	end)

	it(
		"make no difference to what is sent, heard or counted, over a network that loses, doubles and reorders",
		function()
			local forgot = 0
			for seed = 1, 12 do
				local mode = if seed % 2 == 0 then "Off" else "Integrity"
				local plain = twin(seed, mode, false)
				local log, n = twin(seed, mode, true)
				forgot += n
				expect(#plain > 300).toBe(true)
				for i, line in plain do
					if log[i] ~= line then
						error(`seed {seed}, line {i}: "{line}" without, "{log[i]}" with`)
					end
				end
				expect(#log).toBe(#plain)
				track.Cleanup()
			end
			expect(forgot > 500).toBe(true)
		end
	)
end)
