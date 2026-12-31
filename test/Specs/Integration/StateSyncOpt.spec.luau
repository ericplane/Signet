--!nonstrict
-- State updates must survive long absences, key swaps and suspended Set calls. These
-- cases also check single-player values, inline fields and packing.

local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t = H.Net, H.Net.T
local it, expect = Jest.it, Jest.expect
local track = H.Tracker()
Jest.afterEach(track.Cleanup)

it("a player away for more Patches than the chain keeps, and three Patches in one frame, end exact", function()
	local rec = t.Struct({ name = t.String(32), hp = t.U16, pos = t.Vector3() })
	local bundle = Net.Define("OptK1Chain", {
		M = Net.Value(t.Map(t.U16, rec, 256), { Delta = true }),
	})
	local sim = track.Loopback(bundle, { Players = 2, Seed = 11, Mode = "Off" })
	local away = sim.ServerNet.Group("OptK1Away")
	sim.Server.M.SetForGroup(away, {})
	sim.Step(3)

	local expected = {}
	for id = 1, 40 do
		expected[id] = { name = `u_{id}`, hp = 100 + id, pos = vector.create(id, 0, -id) }
	end
	sim.Server.M.Set(table.clone(expected))
	sim.Step(3)

	-- Player 2 misses 20 patches, including three in one frame. The chain retains only
	-- 16.
	away:Add(sim.Players[2])
	for step = 1, 20 do
		local reps = if step == 5 or step == 19 then 3 else 1
		for r = 1, reps do
			local id = ((step + r) % 40) + 1
			local patch = {}
			expected[id] = { name = `u_{step}_{r}`, hp = step * 10 + r, pos = vector.create(step, r, -id) }
			patch[id] = expected[id]
			sim.Server.M.Patch(patch)
		end
		sim.Step(1)
	end

	away:Remove(sim.Players[2])
	sim.Step(5)
	expect(sim.As(sim.Players[1]).M.Get()).toEqual(expected)
	expect(sim.As(sim.Players[2]).M.Get()).toEqual(expected)
end)

it("one removal with one insert, and a Patch of the whole unchanged map, end exact", function()
	local rec = t.Struct({ name = t.String(32), hp = t.U16 })
	local bundle = Net.Define("OptK1Swap", {
		M = Net.Value(t.Map(t.U16, rec, 256), { Delta = true }),
	})
	local sim = track.Loopback(bundle, { Players = 1, Seed = 12, Mode = "Off" })
	sim.Step(3)

	local expected = {}
	for id = 1, 30 do
		expected[id] = { name = `k_{id}`, hp = id }
	end
	sim.Server.M.Set(table.clone(expected))
	sim.Step(3)

	expected[10] = nil
	expected[99] = { name = "added_99", hp = 999 }
	sim.Server.M.Patch({ [99] = expected[99] }, { 10 })
	sim.Step(3)
	expect(sim.As(sim.Players[1]).M.Get()).toEqual(expected)

	sim.Server.M.Patch(table.clone(expected))
	sim.Step(3)
	expect(sim.As(sim.Players[1]).M.Get()).toEqual(expected)
end)

it("suspended Sets resumed out of order and a closed one leave the map exact", function()
	local hook: (() -> ())? = nil
	local function wrap(v)
		local f = hook
		hook = nil
		if f then
			f()
		end
		return v
	end
	local entry = t.Struct({ tag = t.Wrap(t.U8, wrap, function(v)
		return v
	end), x = t.U8 })
	local bundle = Net.Define("OptK1Reentry", {
		M = Net.Value(t.Map(t.U8, entry, 32), { Delta = true, OnInvalid = "Error" }),
	})
	local sim = track.Loopback(bundle, { Players = 1, Seed = 13, Mode = "Off" })
	sim.Step(3)

	local orig = {}
	for i = 1, 8 do
		orig[i] = { tag = i, x = i }
	end
	sim.Server.M.Set(table.clone(orig))
	sim.Step(3)

	local v1, v2, v3 = table.clone(orig), table.clone(orig), table.clone(orig)
	v1[2] = { tag = 41, x = 41 }
	v2[3] = { tag = 52, x = 52 }
	v3[4] = { tag = 63, x = 63 }

	hook = function()
		coroutine.yield()
	end
	local co1 = coroutine.create(function()
		sim.Server.M.Set(v1)
	end)
	expect(coroutine.resume(co1)).toBe(true)

	hook = function()
		coroutine.yield()
	end
	local co2 = coroutine.create(function()
		sim.Server.M.Set(v2)
	end)
	expect(coroutine.resume(co2)).toBe(true)

	hook = function()
		coroutine.yield()
	end
	local co3 = coroutine.create(function()
		sim.Server.M.Set(v3)
	end)
	expect(coroutine.resume(co3)).toBe(true)

	coroutine.close(co3)
	expect(coroutine.resume(co1)).toBe(true)
	sim.Step(2)
	expect(sim.As(sim.Players[1]).M.Get()).toEqual(v1)
	expect(coroutine.resume(co2)).toBe(true)
	sim.Step(2)
	expect(sim.As(sim.Players[1]).M.Get()).toEqual(v2)

	sim.Server.M.Patch({ [1] = { tag = 77, x = 77 } })
	sim.Step(2)
	local expected = table.clone(v2)
	expected[1] = { tag = 77, x = 77 }
	expect(sim.As(sim.Players[1]).M.Get()).toEqual(expected)
end)

it("a PatchFor sends to its player only", function()
	local rec = t.Struct({ count = t.U16 })
	local bundle = Net.Define("OptK2Dirty", {
		M = Net.Value(t.Map(t.U16, rec, 64), { Delta = true }),
	})
	local sim = track.Loopback(bundle, { Players = 4, Seed = 14, Mode = "Off" })
	sim.Step(4)

	local base = { [1] = { count = 1 }, [2] = { count = 2 } }
	sim.Server.M.Set(base)
	sim.Step(4)

	local rt = H.Server(sim)
	local before = {}
	for i, p in sim.Players do
		before[i] = rt.PlayerStates[p].BytesOut
	end

	sim.Server.M.PatchFor(sim.Players[1], { [1] = { count = 42 } })
	sim.Step(3)

	expect(sim.As(sim.Players[1]).M.Get()[1].count).toBe(42)
	expect(sim.As(sim.Players[2]).M.Get()[1].count).toBe(1)
	expect(rt.PlayerStates[sim.Players[1]].BytesOut).toBeGreaterThan(before[1])
	for i = 2, 4 do
		expect(rt.PlayerStates[sim.Players[i]].BytesOut).toBe(before[i])
	end
end)

it("a Latest crowd with Vector3, angle and U32 fields: idle, pending and refused rows", function()
	local entity = t.Struct({ id = t.U16, seq = t.U32, pos = t.Vector3(), yaw = t.Angle })
	local bundle = Net.Define("OptC1Flat", {
		E = Net.ToClient(entity, { Delivery = "Latest", LatestKey = "id", OnInvalid = "Drop" }),
	})
	local sim = track.Loopback(bundle, { Players = 1, Seed = 15, Mode = "Off" })
	local rx = {}
	sim.As(sim.Players[1]).E.On(function(v)
		rx[v.id] = v
	end)
	sim.Step(3)

	-- The first batch creates the slots and the flush leaves them idle.
	local list = {}
	for i = 1, 10 do
		list[i] = { id = i, seq = 100000 + i, pos = vector.create(-i * 1.5, i * 0.25, i), yaw = (i - 5) * 0.5 }
	end
	sim.Server.E.FireAllEach(list)
	sim.Step(3)
	for i = 1, 10 do
		expect(rx[i].seq).toBe(100000 + i)
		expect(rx[i].pos).toBe(list[i].pos)
		local diff = ((rx[i].yaw - list[i].yaw + math.pi) % (2 * math.pi)) - math.pi
		expect(math.abs(diff)).toBeLessThan(0.01)
	end

	-- The second batch writes to idle slots and the third to pending slots, with one
	-- refused row.
	for i = 1, 10 do
		list[i].seq = 200000 + i
	end
	sim.Server.E.FireAllEach(list)
	local mixed = {
		{ id = 1, seq = 300001, pos = vector.create(1, 2, 3), yaw = 0.25 },
		{ id = 2, seq = -5, pos = vector.create(1, 2, 3), yaw = 0.25 }, -- negative U32
		{ id = 3, seq = 300003, pos = vector.create(4, 5, 6), yaw = -0.25 },
	}
	sim.Server.E.FireAllEach(mixed)
	sim.Step(3)
	expect(rx[1].seq).toBe(300001)
	expect(rx[2].seq).toBe(200002)
	expect(rx[3].seq).toBe(300003)
end)

it("an over-budget V lane with three priorities and unequal budgets keeps buckets in step", function()
	local small = t.Struct({ id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle })
	local bundle = Net.Define("OptC2Budget", {
		Hi = Net.ToClient(small, { Delivery = "Latest", LatestKey = "id", Priority = "High" }),
		Norm = Net.ToClient(small, { Delivery = "Latest", LatestKey = "id", Priority = "Normal" }),
		Lo = Net.ToClient(small, { Delivery = "Latest", LatestKey = "id", Priority = "Low" }),
	})
	local sim = track.Loopback(bundle, { Players = 3, Seed = 16, Mode = "Off" })
	local hiCount, normCount = 0, 0
	sim.As(sim.Players[1]).Hi.On(function()
		hiCount += 1
	end)
	sim.As(sim.Players[1]).Norm.On(function()
		normCount += 1
	end)
	sim.Step(3)

	-- Player 2 has a different budget, so finding the median requires sorting.
	sim.ServerNet.Server.SetBudget(sim.Players[2], 16384)
	local hiList, normList, loList = {}, {}, {}
	for i = 1, 80 do
		normList[i] = { id = i, seq = 1, pos = vector.create(i, 0, i), yaw = 0.1 }
		loList[i] = { id = i, seq = 1, pos = vector.create(i, 1, i), yaw = 0.2 }
	end
	for i = 1, 20 do
		hiList[i] = { id = i, seq = 1, pos = vector.create(i, 2, i), yaw = 0.3 }
	end
	for tick = 1, 15 do
		for i = 1, 80 do
			normList[i].seq = tick
			loList[i].seq = tick
		end
		for i = 1, 20 do
			hiList[i].seq = tick
		end
		sim.Server.Hi.FireAllEach(hiList)
		sim.Server.Norm.FireAllEach(normList)
		sim.Server.Lo.FireAllEach(loList)
		sim.Step(1)
	end
	sim.Step(10)
	expect(hiCount).toBeGreaterThan(0)
	expect(normCount).toBeGreaterThan(0)
	local rt = H.Server(sim)
	expect(rt.Sessions[sim.Players[1]].Bucket.Tokens).toBeCloseTo(rt.Sessions[sim.Players[3]].Bucket.Tokens, 3)
end)

it("salted FireGroup and unicast Latest Fire, a metatable value and a refused one", function()
	local entity = t.Struct({ id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle })
	local bundle = Net.Define("OptC3Unicast", {
		E = Net.ToClient(entity, { Delivery = "Latest", LatestKey = "id", OnInvalid = "Drop" }),
	})
	local sim = track.Loopback(bundle, { Players = 3, Seed = 17, Mode = "Integrity" })
	local grp = sim.ServerNet.Group("OptC3Grp")
	grp:Add(sim.Players[1])
	grp:Add(sim.Players[2])
	local rx = { {}, {}, {} }
	for i, p in sim.Players do
		sim.As(p).E.On(function(v)
			rx[i][v.id] = v.seq
		end)
	end
	sim.Step(10)

	-- Integrity salts each player's wire ids.
	for id = 1, 5 do
		sim.Server.E.FireGroup(grp, { id = id, seq = 10 + id, pos = vector.create(id, 0, 0), yaw = 0 })
	end
	sim.Step(4)
	for id = 1, 5 do
		expect(rx[1][id]).toBe(10 + id)
		expect(rx[2][id]).toBe(10 + id)
		expect(rx[3][id]).toBeNil()
	end

	for id = 1, 5 do
		sim.Server.E.Fire(sim.Players[3], { id = id, seq = 50 + id, pos = vector.create(0, id, 0), yaw = 0.5 })
	end
	sim.Step(4)
	for id = 1, 5 do
		expect(rx[3][id]).toBe(50 + id)
	end

	-- A valid value with a metatable must still arrive while an invalid one drops.
	local metaVal = setmetatable({ id = 1, seq = 99, pos = vector.create(1, 1, 1), yaw = 0 }, {})
	sim.Server.E.Fire(sim.Players[3], metaVal)
	sim.Server.E.Fire(sim.Players[3], { id = 2, seq = -1, pos = vector.create(0, 0, 0), yaw = 0 })
	sim.Step(4)
	expect(rx[3][1]).toBe(99)
	expect(rx[3][2]).toBe(52)
end)

-- Compare frames for one dirty value as the work around it changes.
local convHook: (() -> ())? = nil
local UBundle = Net.Define("OptUnicastValue", {
	M = Net.Value(t.Map(t.U16, t.Struct({ count = t.U16 }), 64), { Delta = true }),
	W = Net.Value(t.U16),
	Blob = Net.Value(t.Buffer(70000)),
	Ref = Net.Value(t.Optional(t.Instance.BasePart)),
	Rel = Net.ToClient(t.U8),
	Dg = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Lt = Net.ToClient(t.U8, { Delivery = "Latest" }),
	Big = Net.ToClient(t.Buffer(60000)),
	Bulk = Net.ToClient(t.Buffer(60000), { Priority = "Bulk" }),
	Any = Net.Value(t.Unknown()),
	Conv = Net.ToClient(t.Wrap(t.U8, function(v)
		local f = convHook
		convHook = nil
		if f then
			f()
		end
		return v
	end, function(v)
		return v
	end)),
})

-- Integrity seals the same data with different bytes across runs, so compare only frame
-- lengths.
local function digest(frames, lengths: boolean?)
	local out = {}
	for _, frame in frames do
		if lengths then
			table.insert(out, `{buffer.len(frame)}`)
			continue
		end
		local h = 2166136261
		for i = 0, buffer.len(frame) - 1 do
			h = bit32.bxor(h, buffer.readu8(frame, i))
			h = (h * 16777619) % 4294967296
		end
		table.insert(out, `{buffer.len(frame)}:{string.format("%08x", h)}`)
	end
	return table.concat(out, " ")
end

local function patch(sim, p)
	sim.Server.M.PatchFor(p, { [1] = { count = 42 } })
end

local unicastCases = {
	alone = patch,
	reliable = function(sim, p)
		patch(sim, p)
		sim.Server.Rel.Fire(p, 5)
	end,
	datagram = function(sim, p)
		patch(sim, p)
		sim.Server.Dg.Fire(p, 6)
	end,
	latest = function(sim, p)
		patch(sim, p)
		sim.Server.Lt.Fire(p, 7)
	end,
	bulk = function(sim, p)
		patch(sim, p)
		sim.Server.Big.Fire(p, buffer.create(50000))
	end,
	twoValues = function(sim, p)
		patch(sim, p)
		sim.Server.W.SetFor(p, 9)
	end,
	fragment = function(sim, p)
		sim.Server.Blob.SetFor(p, buffer.create(66000))
	end,
	whole = function(sim, p)
		sim.Server.Blob.SetFor(p, buffer.create(900))
	end,
	-- One frame can exceed the payload scratch buffer's initial 16 KB.
	wholeOverScratch = function(sim, p)
		sim.Server.Blob.SetFor(p, buffer.create(20000))
	end,
	refs = function(sim, p)
		local part = Instance.new("Part")
		part.Parent = workspace
		sim.Server.Ref.SetFor(p, part)
	end,
	noRoom = function(sim, p)
		patch(sim, p)
		local session = H.Session(sim, p)
		local now = H.Server(sim).Clock.Now()
		session.Bucket.Tokens, session.Reserve.Tokens = -60000, 0
		session.Bucket.Last, session.Reserve.Last = now + 1, now + 1
	end,
	unacked = function(sim, p)
		patch(sim, p)
		local session = H.Session(sim, p)
		local ms = H.Internal.Runtime.Member(H.Server(sim), H.Internal.BundleRecord(UBundle).ByPath.M)
		session.Acks[session.SlotOf[ms.Define]] = 1
	end,
	bulkLane = function(sim, p)
		patch(sim, p)
		sim.Server.Bulk.Fire(p, buffer.create(30000))
	end,
	control = function(sim, p)
		patch(sim, p)
		require(game:GetService("ReplicatedStorage").Packages.Signet.Wire.Records).WriteRehello(
			H.Session(sim, p).Ctrl,
			1
		)
	end,
	rehello = function(sim, p)
		patch(sim, p)
		local Server = require(game:GetService("ReplicatedStorage").Packages.Signet.Session.Server)
		Server.Rehello(H.Server(sim), H.Session(sim, p), 1)
	end,
	rehelloSent = function(sim, p)
		local Server = require(game:GetService("ReplicatedStorage").Packages.Signet.Session.Server)
		Server.Rehello(H.Server(sim), H.Session(sim, p), 1)
		-- Send REHELLO so the session drains again when the client answers.
		sim.ServerNet.Flush()
		patch(sim, p)
	end,
	resync = function(sim, p)
		patch(sim, p)
		local Signet = game:GetService("ReplicatedStorage").Packages.Signet
		local Server, Const = require(Signet.Session.Server), require(Signet.Core.Const)
		local rt = H.Server(sim)
		-- A client RESYNC past the REHELLO cooldown lets the established session drain
		-- again.
		Server.OnResync(rt, H.Session(sim, p), Const.LaneId.R, rt.Clock.Now() + 3600)
	end,
	fragmentSlow = function(sim, p)
		H.Server(sim).Config.Server.OutboundBurst = 16384
		sim.Server.Blob.SetFor(p, buffer.create(66000))
		sim.ServerNet.Flush() -- fragments span several flushes
		patch(sim, p)
	end,
	genericOverCeiling = function(sim, p)
		-- This frame limit sets the receivers' generic ceiling to 4,096.
		H.Server(sim).Config.Server.Limits.MaxRelFrame = 256
		local list = {}
		-- The list fits in 1,024 bytes but costs 64 plus 16 times 300, or 4,864,
		-- against the generic ceiling.
		for i = 1, 300 do
			list[i] = i
		end
		sim.Server.Any.SetFor(p, list)
	end,
	fragmentThenPatch = function(sim, p)
		sim.Server.Blob.SetFor(p, buffer.create(66000))
		sim.ServerNet.Flush()
		patch(sim, p)
	end,
	notRequired = function(sim, p)
		patch(sim, p)
		local ms = H.Internal.Runtime.Member(H.Server(sim), H.Internal.BundleRecord(UBundle).ByPath.M)
		H.Session(sim, p).NotRequired[ms.Define] = true
	end,
	generic = function(sim, p)
		sim.Server.Any.SetFor(p, { 1, "two", { 3 } })
	end,
	nestedFlush = function(sim, p)
		patch(sim, p)
		convHook = function()
			sim.ServerNet.Flush()
		end
		sim.Server.Conv.Fire(p, 4)
	end,
	smallFrames = function(sim, p)
		H.Server(sim).Config.Server.OutboundBurst = 16384
		sim.Server.Blob.SetFor(p, buffer.create(20000))
	end,
	joining = function(sim)
		local q = sim.AddPlayer()
		patch(sim, q)
		return q
	end,
}

it("one dirty value's frame, and every case that needs more, as base sends them", function()
	local got = {}
	for _, mode in { "Off", "Integrity" } do
		for name, case in unicastCases do
			local sim = track.Loopback(UBundle, { Players = 2, Seed = 21, Mode = mode })
			sim.Step(4)
			sim.Server.M.Set({ [1] = { count = 1 }, [2] = { count = 2 } })
			sim.Step(4)
			local p = sim.Players[1]
			local r, u = H.CaptureS2C(sim, p, "R"), H.CaptureS2C(sim, p, "U")
			p = case(sim, p) or p
			if p ~= sim.Players[1] then
				r, u = H.CaptureS2C(sim, p, "R"), H.CaptureS2C(sim, p, "U")
			end
			sim.ServerNet.Flush()
			local integrity = mode == "Integrity"
			local first = `{digest(r, integrity)} | {digest(u, integrity)}`
			sim.Step(6)
			got[`{mode} {name}`] = { first, sim.As(p).M.Get()[1].count, sim.As(sim.Players[2]).M.Get()[1].count }
			track.Cleanup()
		end
	end
	-- Compare the first flush's R and U frames to the player, then check what both
	-- clients see.
	expect(got).toEqual({
		["Integrity alone"] = { "8 | ", 42, 1 },
		["Integrity bulkLane"] = { "30012 | ", 42, 1 },
		["Integrity bulk"] = { "50012 | ", 42, 1 },
		["Integrity control"] = { "11 | ", 42, 1 },
		["Integrity datagram"] = { "8 | 4", 42, 1 },
		["Integrity fragmentSlow"] = { "16383 16369 | ", 1, 1 },
		["Integrity fragmentThenPatch"] = { "65535 483 8 | ", 42, 1 },
		["Integrity fragment"] = { "65535 483 | ", 1, 1 },
		["Integrity generic"] = { "16 | ", 1, 1 },
		["Integrity genericOverCeiling"] = { " | ", 1, 1 },
		["Integrity joining"] = { "8 | ", 42, 1 },
		["Integrity latest"] = { "8 | 4", 42, 1 },
		["Integrity nestedFlush"] = { "10 | ", 42, 1 },
		["Integrity noRoom"] = { " | ", 1, 1 },
		["Integrity notRequired"] = { " | ", 1, 1 },
		["Integrity refs"] = { "2 | ", 1, 1 },
		["Integrity rehello"] = { "3 | ", 42, 1 },
		["Integrity rehelloSent"] = { "3 | ", 42, 1 },
		["Integrity reliable"] = { "10 | ", 42, 1 },
		["Integrity resync"] = { " | ", 1, 1 },
		["Integrity smallFrames"] = { "16383 3634 | ", 1, 1 },
		["Integrity twoValues"] = { "11 | ", 42, 1 },
		["Integrity unacked"] = { " | ", 1, 1 },
		["Integrity whole"] = { "903 | ", 1, 1 },
		["Integrity wholeOverScratch"] = { "20004 | ", 1, 1 },
		["Off alone"] = { "8:29b44d26 | ", 42, 1 },
		["Off bulkLane"] = { "30012:996ff800 | ", 42, 1 },
		["Off bulk"] = { "50012:b2f38060 | ", 42, 1 },
		["Off control"] = { "11:1caf0608 | ", 42, 1 },
		["Off datagram"] = { "8:29b44d26 | 4:20070250", 42, 1 },
		["Off fragmentSlow"] = { "16383:8ac5d630 16369:99c139c0 | ", 1, 1 },
		["Off fragmentThenPatch"] = { "65535:7d85c830 483:82117b00 8:29b44d26 | ", 42, 1 },
		["Off fragment"] = { "65535:7d85c830 483:82117b00 | ", 1, 1 },
		["Off generic"] = { "16:4b75de38 | ", 1, 1 },
		["Off genericOverCeiling"] = { " | ", 1, 1 },
		["Off joining"] = { "8:29b44d26 | ", 42, 1 },
		["Off latest"] = { "8:29b44d26 | 4:4c098630", 42, 1 },
		["Off nestedFlush"] = { "10:84f757d0 | ", 42, 1 },
		["Off noRoom"] = { " | ", 1, 1 },
		["Off notRequired"] = { " | ", 1, 1 },
		["Off refs"] = { "2:1887ebf3 | ", 1, 1 },
		["Off rehello"] = { "3:edcc3bcd | ", 42, 1 },
		["Off rehelloSent"] = { "3:edcc3bcd | ", 42, 1 },
		["Off reliable"] = { "10:27129a50 | ", 42, 1 },
		["Off resync"] = { " | ", 1, 1 },
		["Off smallFrames"] = { "16383:9ae676f0 3634:6a357f30 | ", 1, 1 },
		["Off twoValues"] = { "11:9f283000 | ", 42, 1 },
		["Off unacked"] = { " | ", 1, 1 },
		["Off whole"] = { "903:721a60d0 | ", 1, 1 },
		["Off wholeOverScratch"] = { "20004:581ddb80 | ", 1, 1 },
	})
end)

it("a sole dirty value that holds an Instance reaches its player with the Instance", function()
	local got = {}
	for _, mode in { "Off", "Integrity" } do
		local sim = track.Loopback(UBundle, { Players = 2, Seed = 21, Mode = mode })
		sim.Step(4)
		local p = sim.Players[1]
		local part = Instance.new("Part")
		part.Parent = workspace
		sim.Server.Ref.SetFor(p, part)
		sim.Step(6)
		got[mode] = { sim.As(p).Ref.Get() == part, sim.As(sim.Players[2]).Ref.Get() == nil }
		part:Destroy()
		track.Cleanup()
	end
	expect(got).toEqual({ Off = { true, true }, Integrity = { true, true } })
end)

it("a sole dirty value's send that throws leaves the flusher as any send's throw does", function()
	local got = {}
	for _, mode in { "Off", "Integrity" } do
		local sim = track.Loopback(UBundle, { Players = 1, Seed = 21, Mode = mode })
		sim.Step(4)
		sim.Server.M.Set({ [1] = { count = 1 }, [2] = { count = 2 } })
		sim.Step(4)
		local p = sim.Players[1]
		local r = H.CaptureS2C(sim, p, "R")
		local transport = H.Server(sim).Transport
		local fireClient = transport.FireClient
		local armed = true
		transport.FireClient = function(l, q, ...)
			if armed and l == "R" and q == p then
				armed = false
				error("send failed", 0)
			end
			return fireClient(l, q, ...)
		end
		patch(sim, p)
		local ok, err = pcall(sim.ServerNet.Flush)
		sim.Server.Rel.Fire(p, 5)
		sim.ServerNet.Flush()
		local second = #r
		sim.Step(6)
		got[mode] = { ok, tostring(err), second, #r, sim.As(p).M.Get()[1].count }
		track.Cleanup()
	end
	-- The flusher catches the error and clears the frame. The Fire leaves on the next
	-- flush and the value on the frame after that.
	expect(got).toEqual({ Off = { true, "nil", 1, 3, 42 }, Integrity = { true, "nil", 1, 3, 42 } })
end)

it("a joining player's first frames are the drain's while one value waits for it", function()
	local got = {}
	for _, mode in { "Off", "Integrity" } do
		local sim = track.Loopback(UBundle, { Players = 1, Seed = 31, Mode = mode, Manual = true })
		local p = sim.Players[1]
		sim.Server.M.Set({ [1] = { count = 7 } })
		local r = H.CaptureS2C(sim, p, "R")
		for _ = 1, 30 do
			H.Frames(sim, 1)
		end
		got[mode] = { digest(r, mode == "Integrity"), sim.As(p).M.Get()[1].count }
		track.Cleanup()
	end
	expect(got).toEqual({ Off = { "19:c27c6798 55:ca7f7de0", 7 }, Integrity = { "19 55", 7 } })
end)
