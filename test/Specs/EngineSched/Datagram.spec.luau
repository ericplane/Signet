--!nonstrict
-- Check which records fit and which are shed when Latest keys compete for datagram
-- space.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)
local Seeded = require(script.Parent.Parent.Parent.Helpers.Seeded)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Datagram = Fakes.Sched.Datagram
local Stream = Fakes.Sched.Stream
local Const = Fakes.Const

Fakes.Hooks(JestGlobals)

local function record(s, id, body, refs)
	local scratch = Stream.New()
	local bytes = Fakes.Bytes(function(w)
		w.var(id)
		w.raw(buffer.fromstring(body))
	end)
	Stream.AppendRaw(scratch, bytes, 0, buffer.len(bytes), refs, if refs then #refs else 0, 2, nil, 0)
	if s then
		Stream.AppendRaw(s, bytes, 0, buffer.len(bytes), refs, if refs then #refs else 0, 2, nil, 0)
	end
	return scratch
end

-- A member has no counts by reason until its first drop.
local function reasons(ms)
	return ms.Stats._Reasons or {}
end

local function pack(rt, session, max, budget, allowance, fixed)
	local out = {}
	local n = Datagram.Pack(rt, session, max, budget, function(payload, len, refs, refN)
		table.insert(out, { Bytes = buffer.readstring(payload, 0, len), Refs = table.move(refs, 1, refN, 1, {}) })
	end, nil, nil, allowance, fixed)
	return n, out
end

describe("latest slots", function()
	it("only the last write per target and key is sent", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { Delivery = "Latest", GlobalS2C = 3 })
		Datagram.WriteLatest(rt, session.Latest, ms, nil, record(nil, 3, "a"), 1)
		Datagram.WriteLatest(rt, session.Latest, ms, nil, record(nil, 3, "b"), 1)
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(1)
		local n, out = pack(rt, session, 4, 954)
		expect(n).toBe(1)
		expect(out[1].Bytes).toBe("\3b")
		-- A second flush must send nothing until the next write.
		n = pack(rt, session, 4, 954)
		expect(n).toBe(0)
	end)

	it("keeps one slot per LatestKey value", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "a"), 1)
		Datagram.WriteLatest(rt, session.Latest, ms, 2, record(nil, 3, "b"), 1)
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "c"), 1)
		local _, out = pack(rt, session, 4, 954)
		expect(out[1].Bytes).toBe("\3c\3b")
	end)

	it("a revoked define takes its own waiting values along, and leaves the others in order", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local gone = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		local kept = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 4 })
		for key, value in { "a", "b", "c" } do
			Datagram.WriteLatest(rt, session.Latest, kept, key, record(nil, 4, value), 1)
			Datagram.WriteLatest(rt, session.Latest, gone, key, record(nil, 3, value), 1)
		end
		expect(Datagram.DropDefine(rt, session.Latest, gone.Define, session.Player)).toBe(3)
		expect(gone.Stats._Reasons.NotGranted).toBe(3)
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(3)
		local n, out = pack(rt, session, 4, 954)
		expect({ n, out[1].Bytes }).toEqual({ 1, "\4a\4b\4c" })
	end)

	it("caps keys per event at 1,024 (LRU)", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		for key = 1, 1024 do
			rt.Frame = key
			Datagram.WriteLatest(rt, session.Latest, ms, key, record(nil, 3, "x"), 1)
		end
		pack(rt, session, 4, 954)
		rt.Frame = 2000
		Datagram.WriteLatest(rt, session.Latest, ms, 5000, record(nil, 3, "y"), 1)
		local keys = {}
		local count = 0
		for _, slot in session.Latest do
			expect(slot.Member).toBe(ms)
			keys[slot.Key] = true
			count += 1
		end
		expect(count).toBe(1024)
		expect(keys[1]).toBeNil()
		expect(keys[5000]).toBe(true)
	end)

	-- Write more random keys than the table can hold. Evicting a pending value counts
	-- as DgramShed and is necessary only when every slot is pending.
	it("evicts past 1,024 keys what was written longest ago, and a waiting value only when every key waits", function()
		-- LATER and MIDWAY wait 30 frames before allowing small sends. MIDWAY spends
		-- the same allowance partway through the writes.
		local ALL, SOME, NONE, LATER, MIDWAY = 1, 2, 3, 4, 5
		for case = ALL, MIDWAY do
			local rt = Fakes.Runtime("Server")
			local session = Fakes.Session(rt, Fakes.Player())
			local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
			local rec = record(nil, 3, "x")
			local state, lost, sheds = 1, 0, 0
			for frame = 1, 45 do
				rt.Frame = frame
				for i = 1, 60 do
					if case == MIDWAY and frame > 30 and i == 30 then
						pack(rt, session, 40, 954, 300, 0)
					end
					state = state * 48271 % 2147483647
					local oldest, waiting, count, was = math.huge, true, 0, {}
					for _, slot in session.Latest do
						count += 1
						was[slot.Key] = slot
						if not slot._Pending then
							oldest, waiting = math.min(oldest, slot.Frame), false
						end
					end
					local full = count == 1024 and was[state % 3000] == nil
					Datagram.WriteLatest(rt, session.Latest, ms, state % 3000, rec, 1)
					local gone, left, least = nil, 0, math.huge
					for _, slot in session.Latest do
						left += 1
						was[slot.Key] = nil
						least = math.min(least, slot.Frame)
					end
					for _, slot in was do
						expect(gone).toBeNil()
						gone = slot
					end
					if not full then
						expect(gone).toBeNil()
						continue
					end
					lost += 1
					expect(left).toBe(1024)
					if waiting then
						sheds += 1
						expect(gone.Frame <= least).toBe(true)
					else
						expect({ gone._Pending or false, gone.Frame }).toEqual({ false, oldest })
					end
				end
				local none = case == NONE or case == MIDWAY or case == LATER and frame <= 30
				pack(
					rt,
					session,
					40,
					954,
					if none then 0 elseif case == ALL then 954 * 40 elseif case == SOME then 1500 else 300,
					0
				)
			end
			expect(lost > 500).toBe(true)
			expect(reasons(ms).DgramShed or 0).toBe(sheds)
			expect(sheds > 0).toBe(case >= NONE)
		end
	end)

	it("never sends a slot whose table was cleared by a re-key", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "old"), 1)
		-- The server clears Latest when it installs a new key.
		Datagram.Clear(rt, session.Latest)
		local n = pack(rt, session, 4, 954)
		expect(n).toBe(0)
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "new"), 1)
		local _, out = pack(rt, session, 4, 954)
		expect(out[1].Bytes).toBe("\3new")
	end)
end)

describe("Pack", function()
	it("packs latest slots by priority, then plain records in fire order", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local low = Fakes.Member(rt, { Delivery = "Latest", Priority = "Low", GlobalS2C = 1 })
		local high = Fakes.Member(rt, { Delivery = "Latest", Priority = "High", GlobalS2C = 2 })
		local normal = Fakes.Member(rt, { Delivery = "Latest", GlobalS2C = 3 })
		Datagram.WriteLatest(rt, session.Latest, low, nil, record(nil, 1, "L"), 1)
		Datagram.WriteLatest(rt, session.Latest, normal, nil, record(nil, 3, "N"), 1)
		Datagram.WriteLatest(rt, session.Latest, high, nil, record(nil, 2, "H"), 1)
		record(session.Dgram, 9, "p1")
		record(session.Dgram, 9, "p2")
		local n, out = pack(rt, session, 4, 954)
		expect(n).toBe(1)
		expect(out[1].Bytes).toBe("\2H\3N\1L\9p1\9p2")
		expect(session.Dgram.Count).toBe(0)
	end)

	it("splits at record boundaries within the budget and counts 6 B per ref", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ref = {}
		record(session.Dgram, 9, string.rep("a", 9))
		record(session.Dgram, 9, string.rep("b", 9), { ref })
		record(session.Dgram, 9, string.rep("c", 9))
		-- The two 10-byte records and one 6-byte ref fill 26 bytes exactly.
		local n, out = pack(rt, session, 4, 26)
		expect(n).toBe(2)
		expect(#out[1].Bytes).toBe(20)
		expect(out[1].Refs[1]).toBe(ref)
		expect(#out[2].Bytes).toBe(10)
		-- With one byte less, the 6-byte ref forces each record into a separate
		-- datagram.
		record(session.Dgram, 9, string.rep("a", 9))
		record(session.Dgram, 9, string.rep("b", 9), { ref })
		record(session.Dgram, 9, string.rep("c", 9))
		n, out = pack(rt, session, 4, 25)
		expect(n).toBe(3)
		expect(out[2].Refs[1]).toBe(ref)
	end)

	it("ends a client's datagram at the refs that its server takes in one", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		-- A server passes 0 to disable the record limit.
		for maxRecords, wanted in { [256] = { 64, 36 }, [0] = { 100 } } do
			for i = 1, 100 do
				record(session.Dgram, 9, "", { { i } })
			end
			local refs = {}
			Datagram.Pack(rt, session, 4, 954, function(_payload, _len, _refs, refN)
				table.insert(refs, refN)
			end, if maxRecords > 0 then maxRecords else nil)
			expect(refs).toEqual(wanted)
		end
	end)

	it("sends at most maxDatagrams and sheds the rest (DgramShed)", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { Delivery = "Unreliable", GlobalS2C = 9 })
		for _ = 1, 6 do
			local scratch = record(nil, 9, string.rep("z", 499))
			Stream.CopyRecord(scratch, 1, session.Dgram, nil, 0)
			session.Dgram.Member[session.Dgram.Count] = ms
		end
		local n, out = pack(rt, session, 4, 954)
		expect(n).toBe(4)
		expect(#out).toBe(4)
		expect(ms.Stats._Reasons.DgramShed).toBe(2)
		expect(rt.Stats.Security.DgramShed).toBe(2)
		expect(session.Dgram.Count).toBe(0)
	end)

	it("packs the broadcast V lane when session is nil", function()
		local rt = Fakes.Runtime("Server")
		record(rt.Sched.VStream, 4, "v")
		local n, out = pack(rt, nil, 8, 953)
		expect(n).toBe(1)
		expect(out[1].Bytes).toBe("\4v")
	end)

	it("Discard drops everything with the given reason", function()
		local rt = Fakes.Runtime("Server")
		local ms = Fakes.Member(rt, { Delivery = "Latest", GlobalS2C = 3 })
		Datagram.WriteLatest(rt, rt.Sched.VLatest, ms, nil, record(nil, 3, "a"), 1)
		local n = Datagram.Discard(rt, nil, Const.Drop.BcastShed, "BcastShed")
		expect(n).toBe(1)
		expect(ms.Stats._Reasons.BcastShed).toBe(1)
		expect(rt.Stats.Security.BcastShed).toBe(1)
		expect(Datagram.PendingCount(rt, rt.Sched.VLatest)).toBe(0)
	end)
end)

describe("over budget", function()
	it("keeps a Latest slot that finds no room pending with its newest value; it goes in the next flush", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "a"), 1)
		Datagram.WriteLatest(rt, session.Latest, ms, 2, record(nil, 3, "b"), 1)
		-- The 3-byte allowance covers the 2 bytes of "\3a". Adding "\3b" would take 4.
		local n, out = pack(rt, session, 4, 954, 3, 0)
		expect(n).toBe(1)
		expect(out[1].Bytes).toBe("\3a")
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(1)
		expect(rt.Stats.Security.DgramShed).toBe(0)
		Datagram.WriteLatest(rt, session.Latest, ms, 2, record(nil, 3, "c"), 1)
		n, out = pack(rt, session, 4, 954)
		expect(n).toBe(1)
		expect(out[1].Bytes).toBe("\3c")
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(0)
		-- With no datagram allowance, the pending value must survive the flush.
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "d"), 1)
		n = pack(rt, session, 0, 954)
		expect(n).toBe(0)
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(1)
		expect(reasons(ms).DgramShed).toBeNil()
	end)

	it("charges each datagram its payload plus the fixed charge; plain records past the allowance are shed", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { Delivery = "Unreliable", GlobalS2C = 9 })
		local function plain(count, fill)
			for _ = 1, count do
				local scratch = record(nil, 9, string.rep(fill, 9))
				Stream.CopyRecord(scratch, 1, session.Dgram, nil, 0)
				session.Dgram.Member[session.Dgram.Count] = ms
			end
		end
		-- The 5-byte charge leaves 20 of 25 bytes for payload. A third record cannot
		-- fit, and a second datagram would cost another 5 bytes.
		plain(3, "z")
		local n, out = pack(rt, session, 4, 954, 25, 5)
		expect(n).toBe(1)
		expect(#out[1].Bytes).toBe(20)
		expect(ms.Stats._Reasons.DgramShed).toBe(1)
		expect(session.Dgram.Count).toBe(0)
		-- With a 20-byte payload limit, the first two records cost 20 + 5 bytes and the
		-- third costs 10 + 5. That spends exactly 40 bytes.
		plain(3, "y")
		n, out = pack(rt, session, 4, 20, 40, 5)
		expect(n).toBe(2)
		expect(#out[1].Bytes).toBe(20)
		expect(#out[2].Bytes).toBe(10)
		expect(ms.Stats._Reasons.DgramShed).toBe(1)
	end)

	it("picks by accumulated priority: a frame waited adds 4 (High), 1 (Normal) or 0.25 (Low)", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local low = Fakes.Member(rt, { Delivery = "Latest", Priority = "Low", GlobalS2C = 1 })
		local high = Fakes.Member(rt, { Delivery = "Latest", Priority = "High", GlobalS2C = 2 })
		local normal = Fakes.Member(rt, { Delivery = "Latest", GlobalS2C = 3 })
		rt.Frame = 1
		Datagram.WriteLatest(rt, session.Latest, low, nil, record(nil, 1, "L"), 1)
		pack(rt, session, 0, 954) -- Low waits from frame 1
		rt.Frame = 16
		Datagram.WriteLatest(rt, session.Latest, normal, nil, record(nil, 3, "N"), 1)
		Datagram.WriteLatest(rt, session.Latest, high, nil, record(nil, 2, "H"), 1)
		-- Only one record fits per flush. At frame 16, High wins the tie between 4 x 1
		-- and 0.25 x 16.
		local _, out = pack(rt, session, 4, 954, 2, 0)
		expect(out[1].Bytes).toBe("\2H")
		-- Low at 0.25 x 17 beats Normal at 1 x 2.
		rt.Frame = 17
		_, out = pack(rt, session, 4, 954, 2, 0)
		expect(out[1].Bytes).toBe("\1L")
		rt.Frame = 18
		_, out = pack(rt, session, 4, 954, 2, 0)
		expect(out[1].Bytes).toBe("\3N")
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(0)
		-- When all records fit, class alone determines the order.
		rt.Frame = 19
		Datagram.WriteLatest(rt, session.Latest, low, nil, record(nil, 1, "l"), 1)
		Datagram.WriteLatest(rt, session.Latest, normal, nil, record(nil, 3, "n"), 1)
		Datagram.WriteLatest(rt, session.Latest, high, nil, record(nil, 2, "h"), 1)
		_, out = pack(rt, session, 4, 954)
		expect(out[1].Bytes).toBe("\2h\3n\1l")
	end)

	it("delivers every key within ceil(keys x record / room) flushes while all of them refire every frame", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		local KEYS, ALLOWANCE, FIXED = 100, 300, 18
		local rec = record(nil, 3, string.rep("p", 19))
		local bound = math.ceil(KEYS * 20 / (ALLOWANCE - FIXED))
		local last, worst = {}, 0
		for frame = 1, 200 do
			rt.Frame = frame
			for key = 1, KEYS do
				Datagram.WriteLatest(rt, session.Latest, ms, key, rec, 1)
			end
			local charged = 0
			Datagram.Pack(rt, session, 4, 954, function(_payload, len)
				charged += len + FIXED
			end, nil, nil, ALLOWANCE, FIXED)
			expect(charged <= ALLOWANCE).toBe(true)
			for _, slot in session.Latest do
				if not (slot :: any)._Pending then
					if frame > 20 then
						worst = math.max(worst, frame - (last[slot.Key] or 0))
					end
					last[slot.Key] = frame
				end
			end
		end
		expect(worst <= bound).toBe(true)
		expect(worst >= bound - 1).toBe(true)
		expect(rt.Stats.Security.DgramShed).toBe(0)
	end)

	it("keeps the 1,024-key cap while every key waits: the least recently written one goes (DgramShed)", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		for key = 1, 1024 do
			rt.Frame = key
			Datagram.WriteLatest(rt, session.Latest, ms, key, record(nil, 3, "x"), 1)
		end
		pack(rt, session, 0, 954) -- all 1,024 slots stay pending
		rt.Frame = 2000
		Datagram.WriteLatest(rt, session.Latest, ms, 5000, record(nil, 3, "y"), 1)
		local count, keys = 0, {}
		for _, slot in session.Latest do
			count += 1
			keys[slot.Key] = true
		end
		expect(count).toBe(1024)
		expect(keys[1]).toBeNil()
		expect(keys[5000]).toBe(true)
		expect(ms.Stats._Reasons.DgramShed).toBe(1)
		local _, out = pack(rt, session, 4, 954)
		local bytes = 0
		for _, d in out do
			bytes += #d.Bytes
		end
		expect(bytes).toBe(1024 * 2)
	end)

	it(
		"Discard with keepLatest drops the plain records only (the V lane while the median bucket is in debt)",
		function()
			local rt = Fakes.Runtime("Server")
			local latest = Fakes.Member(rt, { Delivery = "Latest", GlobalS2C = 3 })
			local plain = Fakes.Member(rt, { Delivery = "Unreliable", GlobalS2C = 4 })
			Datagram.WriteLatest(rt, rt.Sched.VLatest, latest, nil, record(nil, 3, "a"), 1)
			record(rt.Sched.VStream, 4, "v")
			rt.Sched.VStream.Member[rt.Sched.VStream.Count] = plain
			local n = Datagram.Discard(rt, nil, Const.Drop.BcastShed, "BcastShed", true)
			expect(n).toBe(1)
			expect(plain.Stats._Reasons.BcastShed).toBe(1)
			expect(reasons(latest).BcastShed).toBeNil()
			expect(Datagram.PendingCount(rt, rt.Sched.VLatest)).toBe(1)
		end
	)
end)

describe("Refresh", function()
	local function fresh()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		ms.Record.Options.Refresh = 1
		return rt, session, ms
	end

	it("evicts no key whose value waits to be sent again while another waits for nothing", function()
		local rt, session, ms = fresh()
		for key = 1, 1024 do
			rt.Frame, rt.FrameNow = key, if key <= 2 then 10 else 10.8
			Datagram.WriteLatest(rt, session.Latest, ms, key, record(nil, 3, "x"), 1)
			pack(rt, session, 4, 954)
		end
		rt.Frame = 1025
		Datagram.WriteLatest(rt, session.Latest, ms, 5000, record(nil, 3, "x"), 1)
		Datagram.Refresh(rt, session.Latest, 11.1) -- key 2 is due
		Datagram.WriteLatest(rt, session.Latest, ms, 5001, record(nil, 3, "x"), 1)
		local kept = {}
		for _, slot in session.Latest do
			kept[slot.Key] = true
		end
		expect({ kept[1] == nil, kept[2], kept[3] == nil, kept[4] }).toEqual({ true, true, true, true })
		expect(reasons(ms).DgramShed).toBeNil()
	end)

	it("skips a byte-identical refire within Refresh of the last send; a changed one goes", function()
		local rt, session, ms = fresh()
		rt.FrameNow = 10
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "a"), 1)
		local _, out = pack(rt, session, 4, 954)
		expect(out[1].Bytes).toBe("\3a")
		rt.FrameNow = 10.5
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "a"), 1)
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(0)
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "b"), 1)
		_, out = pack(rt, session, 4, 954)
		expect(out[1].Bytes).toBe("\3b")
		-- Only the last value sent counts. Replace a pending value before it leaves.
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "c"), 1)
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "b"), 1)
		_, out = pack(rt, session, 4, 954)
		expect(out[1].Bytes).toBe("\3b")
		-- Once the refresh interval passes, the same value can go out again.
		rt.FrameNow = 11.6
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "b"), 1)
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(1)
	end)

	it("sends a key unsent for Refresh seconds again with the value last sent; others only when due", function()
		local rt, session, ms = fresh()
		local other = Fakes.Member(rt, { Delivery = "Latest", GlobalS2C = 4 })
		rt.FrameNow = 10
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "a"), 1)
		Datagram.WriteLatest(rt, session.Latest, other, nil, record(nil, 4, "o"), 1)
		pack(rt, session, 4, 954)
		rt.FrameNow = 10.4
		Datagram.WriteLatest(rt, session.Latest, ms, 2, record(nil, 3, "b"), 1)
		pack(rt, session, 4, 954)
		Datagram.Refresh(rt, session.Latest, 10.9)
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(0)
		rt.FrameNow = 11.05
		-- Key 1 went out at 10 and is due. Key 2 went out at 10.4 and must wait.
		Datagram.Refresh(rt, session.Latest, 11.05)
		local _, out = pack(rt, session, 4, 954)
		expect(#out).toBe(1)
		expect(out[1].Bytes).toBe("\3a")
		rt.FrameNow = 11.5
		Datagram.Refresh(rt, session.Latest, 11.5)
		_, out = pack(rt, session, 4, 954)
		expect(out[1].Bytes).toBe("\3b")
		-- The sweep runs every 0.1 seconds. Each key with Refresh is due once a second
		-- until it reaches Caps.RefreshResends of 3 since its last Fire.
		local sends = 0
		for step = 1, 40 do
			local t = 11.5 + step * 0.1
			rt.FrameNow = t
			Datagram.Refresh(rt, session.Latest, t)
			local _, sent = pack(rt, session, 4, 954)
			for _, d in sent do
				sends += #d.Bytes // 2
				expect(string.find(d.Bytes, "\4", 1, true)).toBeNil()
			end
		end
		-- Each of the 2 keys has its second and third resends left.
		expect(sends).toBe(4)
	end)

	it("goes quiet after Caps.RefreshResends resends; a Fire that goes out starts them again", function()
		local rt, session, ms = fresh()
		local function run(from: number, seconds: number): { string }
			local got = {}
			for step = 1, seconds * 10 do
				local t = from + step * 0.1
				rt.FrameNow = t
				Datagram.Refresh(rt, session.Latest, t)
				local _, sent = pack(rt, session, 4, 954)
				for _, d in sent do
					table.insert(got, d.Bytes)
				end
			end
			return got
		end
		rt.FrameNow = 10
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "a"), 1)
		pack(rt, session, 4, 954)
		-- Over 10 idle seconds, "a" goes out again at about 11, 12 and 13 seconds only.
		local got = run(10, 10)
		expect(#got).toBe(3)
		expect(got[3]).toBe("\3a")
		-- An identical value after the refresh interval counts as a fresh Fire.
		rt.FrameNow = 20.05
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "a"), 1)
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(1)
		pack(rt, session, 4, 954)
		expect(#run(20.05, 10)).toBe(3)
		rt.FrameNow = 30.1
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "b"), 1)
		pack(rt, session, 4, 954)
		got = run(30.1, 10)
		expect(#got).toBe(3)
		expect(got[1]).toBe("\3b")
		-- The slot survives the last resend, so the same value within the interval
		-- still gets skipped.
		rt.FrameNow = 33.5
		Datagram.WriteLatest(rt, session.Latest, ms, 1, record(nil, 3, "b"), 1)
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(0)
	end)

	-- Every live Refresh slot must appear in the list. Allow twice the live count or 64
	-- entries, whichever is greater.
	local function checkList(rt, session, bound)
		local list = rt.Sched.Datagram.Meta[session.Latest].Fresh
		local listed = {}
		for _, slot in list do
			listed[slot] = true
		end
		for _, slot in session.Latest do
			expect(listed[slot]).toBe(true)
		end
		return #list <= bound
	end

	it("keeps its list of keys bounded when a re-key clears the table, sent or starved", function()
		for _, starved in { false, true } do
			local rt, session, ms = fresh()
			ms.Record.Options.Refresh = 3600
			local rec = record(nil, 3, "x")
			local within = true
			for round = 1, 30 do
				rt.Frame = round
				rt.FrameNow = round / 60
				-- A rekey clears the table in dropOldSession.
				Datagram.Clear(rt, session.Latest)
				for key = 1, 100 do
					Datagram.WriteLatest(rt, session.Latest, ms, key, rec, 1)
				end
				Datagram.Refresh(rt, session.Latest, rt.FrameNow)
				pack(rt, session, if starved then 0 else 4, 954)
				within = within and checkList(rt, session, 2 * 100)
			end
			expect(within).toBe(true) -- 3,000 slots created, 100 live
		end
	end)

	it("keeps its list of keys within twice the 1,024-key cap while new keys evict, sent or starved", function()
		for _, starved in { false, true } do
			local rt, session, ms = fresh()
			ms.Record.Options.Refresh = 3600
			local rec = record(nil, 3, "x")
			local most = 0
			for key = 1, 2300 do
				rt.Frame = key
				rt.FrameNow = key / 60
				Datagram.WriteLatest(rt, session.Latest, ms, key, rec, 1)
				Datagram.Refresh(rt, session.Latest, rt.FrameNow)
				if not starved then
					pack(rt, session, 4, 954)
				elseif key % 100 == 0 then
					-- Without a send there is no sweep to trim the list.
					pack(rt, session, 0, 954)
				end
				most = math.max(most, #rt.Sched.Datagram.Meta[session.Latest].Fresh)
			end
			expect(most <= 2 * 1024).toBe(true)
			expect(checkList(rt, session, 2 * 1024)).toBe(true)
			local live = 0
			for _ in session.Latest do
				live += 1
			end
			expect(live).toBe(1024)
		end
	end)
end)

describe("a seeded mix of Latest writes and packs", function()
	-- Compare bytes sent, slots kept and records shed on both lanes as priorities,
	-- sizes, keys and budgets change.
	local function walk(seed: number): string
		local rng = Seeded.new(seed)
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local members = {
			Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", Priority = "Low", GlobalS2C = 1 }),
			Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 2 }),
			Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", Priority = "High", GlobalS2C = 3 }),
			Fakes.Member(rt, { Delivery = "Latest", Priority = "High", GlobalS2C = 4 }),
		}
		local ref = {}
		local log = {}
		for frame = 1, 300 do
			rt.Frame = frame
			for _ = 1, rng:NextInteger(0, 12) do
				local m = rng:NextInteger(1, #members)
				local size = if rng:NextNumber() < 0.05 then rng:NextInteger(900, 1100) else rng:NextInteger(1, 60)
				local refs = if rng:NextNumber() < 0.1 then { ref } else nil
				local key = if m == 4 then nil else rng:NextInteger(1, if m == 1 then 40 else 8)
				local lane = if rng:NextNumber() < 0.5 then session.Latest else rt.Sched.VLatest
				Datagram.WriteLatest(rt, lane, members[m], key, record(nil, m, string.rep("x", size), refs), 1)
			end
			if rng:NextNumber() < 0.03 then
				Datagram.Clear(rt, session.Latest) -- simulate a rekey
			end
			for _, lane in { session, nil :: any } do
				local max = ({ 0, 1, 2, 4 })[rng:NextInteger(1, 4)]
				local budget = if rng:NextNumber() < 0.3 then 60 else 954
				local allowance = if rng:NextNumber() < 0.7 then rng:NextInteger(0, 600) else nil
				local fixed = rng:NextInteger(0, 20)
				local maxRecords = if rng:NextNumber() < 0.2 then rng:NextInteger(1, 6) else nil
				local admit = if rng:NextNumber() < 0.2
					then function(ms)
						return ms ~= members[2]
					end
					else nil
				local sent = {}
				local n = Datagram.Pack(rt, lane, max, budget, function(payload, len, _refs, refN)
					table.insert(sent, `{buffer.readstring(payload, 0, len)}/{refN}`)
				end, maxRecords, admit, allowance, fixed)
				local slots = if lane then session.Latest else rt.Sched.VLatest
				table.insert(log, `{frame} {n} {Datagram.PendingCount(rt, slots)} {table.concat(sent, ",")}`)
			end
		end
		for i, ms in members do
			local r = reasons(ms)
			table.insert(log, `{i} {r.DgramShed or 0} {r.BcastShed or 0}`)
		end
		table.insert(log, `{rt.Stats.Security.DgramShed}`)
		local h = 2166136261
		for _, line in log do
			for i = 1, #line do
				h = bit32.bxor(h, string.byte(line, i))
				h = (h * 16777619) % 4294967296
			end
		end
		return string.format("%08x", h)
	end

	it("sends, keeps and sheds as recorded", function()
		expect({ walk(1), walk(2), walk(3) }).toEqual({ "8fe2d690", "3986d154", "da948460" })
	end)
end)

describe("slots that leave their table while they wait", function()
	it("never sends the broadcast slot the 1,024-key cap evicts while every key waits", function()
		local rt = Fakes.Runtime("Server")
		local slots = rt.Sched.VLatest
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		for key = 1, 1024 do
			rt.Frame = key
			-- A lenRefs of 2 encodes a one-byte body.
			Datagram.WriteLatest(rt, slots, ms, key, record(nil, 3, "\2x"), 1)
		end
		pack(rt, nil, 0, 954) -- all 1,024 slots stay pending
		rt.Frame = 2000
		Datagram.WriteLatest(rt, slots, ms, 5000, record(nil, 3, "\2y"), 1)
		local _, out = pack(rt, nil, 4, 954)
		local bytes, ys = 0, 0
		for _, d in out do
			bytes += #d.Bytes
			ys += select(2, string.gsub(d.Bytes, "y", ""))
		end
		expect({ bytes, ys, ms.Stats._Reasons.DgramShed, Datagram.PendingCount(rt, slots) }).toEqual({ 1054, 1, 1, 0 })
	end)

	it("never sends that evicted slot when no pack closed before it (not over budget)", function()
		local rt = Fakes.Runtime("Server")
		local slots = rt.Sched.VLatest
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		for key = 1, 1024 do
			rt.Frame = key
			Datagram.WriteLatest(rt, slots, ms, key, record(nil, 3, "\2x"), 1)
		end
		rt.Frame = 2000
		Datagram.WriteLatest(rt, slots, ms, 5000, record(nil, 3, "\2y"), 1)
		local over = rt.Sched.Datagram.Meta[slots].Over
		local _, out = pack(rt, nil, 4, 954)
		local bytes, xs = 0, 0
		for _, d in out do
			bytes += #d.Bytes
			xs += select(2, string.gsub(d.Bytes, "x", ""))
		end
		expect({ over, bytes, xs, ms.Stats._Reasons.DgramShed, Datagram.PendingCount(rt, slots) }).toEqual({
			false,
			1054,
			1023,
			1,
			0,
		})
	end)

	it("sheds a waiting record over the receivers' generic ceiling once the datagrams run out, as with room", function()
		local rows = {}
		for _, broadcast in { false, true } do
			for _, max in { 0, 1 } do
				local rt = Fakes.Runtime("Server")
				local session = Fakes.Session(rt, Fakes.Player())
				local slots = if broadcast then rt.Sched.VLatest else session.Latest
				local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
				for key = 1, 5 do
					local w = Stream.New()
					local bytes = Fakes.Bytes(function(b)
						b.var(3)
						b.raw(buffer.fromstring(string.rep("x", if key == 5 then 3 else 400)))
					end)
					local gen = if key == 5 then Stream.FrameCeiling(rt) + 1 else 0
					Stream.AppendRaw(w, bytes, 0, buffer.len(bytes), nil, 0, 2, nil, 0, gen)
					Datagram.WriteLatest(rt, slots, ms, key, w, 1)
				end
				local n = pack(rt, if broadcast then nil else session, max, 954)
				local r = reasons(ms)
				table.insert(rows, `{n} {Datagram.PendingCount(rt, slots)} {r.DgramShed or 0} {r.BcastShed or 0}`)
			end
		end
		expect(rows).toEqual({ "0 4 1 0", "1 2 1 0", "0 4 1 0", "1 2 1 0" })
	end)
end)

describe("Chunks", function()
	it("splits a top-level array into datagram-sized slices", function()
		local codec = Fakes.Codec("u8")
		codec.Node = { Kind = "Array", MaxLength = 1000 }
		codec.Size = { MinSize = 1, MaxSize = 2 + 1000 * 4, Refs = 0 }
		local array = table.create(1000, 7)
		local sizes = {}
		for chunk in Datagram.Chunks(codec, array, 950) do
			table.insert(sizes, #chunk)
		end
		-- Each element takes at most ceil((4002 - 2) / 1000) = 4 bytes. After headers,
		-- floor((950 - 2 - 3 - 2) / 4) = 235 elements fit.
		expect(sizes[1]).toBe(235)
		local total = 0
		for _, n in sizes do
			total += n
		end
		expect(total).toBe(1000)
		expect(#sizes).toBe(5)
	end)
end)

describe("an Unordered member's datagram copy", function()
	it("counts no drop when it finds no room or is discarded: its reliable twin delivers the record", function()
		local rt = Fakes.Runtime("Server")
		local session = Fakes.Session(rt, Fakes.Player())
		local raced = Fakes.Member(rt, { Delivery = "Unordered", GlobalS2C = 9 })
		local plain = Fakes.Member(rt, { Delivery = "Unreliable", GlobalS2C = 10 })
		local function queue(ms)
			Stream.CopyRecord(record(nil, 9, string.rep("z", 499)), 1, session.Dgram, nil, 0)
			session.Dgram.Member[session.Dgram.Count] = ms
		end
		for _, ms in { raced, raced, plain } do
			queue(ms)
		end
		-- One datagram takes the first record and leaves the other two to be shed.
		expect((pack(rt, session, 1, 954))).toBe(1)
		expect(reasons(raced).DgramShed).toBeNil()
		expect(reasons(plain).DgramShed).toBe(1)
		expect(rt.Stats.Security.DgramShed).toBe(2)
		queue(raced)
		queue(plain)
		expect(Datagram.Discard(rt, session, "BytesLocal", "DgramShed")).toBe(2)
		expect(reasons(raced).BytesLocal).toBeNil()
		expect(reasons(plain).BytesLocal).toBe(1)
	end)
end)

describe("an Unordered member's two copies", function()
	local function accept(rt, ms, player, lane, n)
		return Datagram.AcceptUnordered(rt, lane, ms, player, n, true)
	end

	it("numbers each peer's records from 0 and wraps at 2^32", function()
		local rt = Fakes.Runtime("Server")
		local ms = Fakes.Member(rt, { Delivery = "Unordered", GlobalS2C = 3 })
		local alice, bob = Fakes.Player(), Fakes.Player()
		expect({ Datagram.NumberUnordered(rt, ms, alice), Datagram.NumberUnordered(rt, ms, alice) }).toEqual({ 0, 1 })
		expect(Datagram.NumberUnordered(rt, ms, bob)).toBe(0)
		expect(Datagram.NumberUnordered(rt, ms, nil)).toBe(0)
		for _, by in ms.LatestRx do
			if by[alice] == 2 then
				by[alice] = 4294967295
			end
		end
		expect(Datagram.NumberUnordered(rt, ms, alice)).toBe(4294967295)
		expect(Datagram.NumberUnordered(rt, ms, alice)).toBe(0)
		expect(Datagram.NumberUnordered(rt, ms, bob)).toBe(1)
	end)

	it("delivers the first copy to arrive and drops its twin, whichever lane it came on", function()
		local rt = Fakes.Runtime("Server")
		local ms = Fakes.Member(rt, { Delivery = "Unordered", GlobalC2S = 3 })
		local alice = Fakes.Player()
		-- The reliable copy arrives first, so the datagram is late.
		expect(accept(rt, ms, alice, "R", 0)).toBe(true)
		expect(accept(rt, ms, alice, "U", 0)).toBe(false)
		-- When the datagram wins, the reliable copy is the duplicate.
		expect(accept(rt, ms, alice, "U", 1)).toBe(true)
		expect(accept(rt, ms, alice, "U", 1)).toBe(false)
		expect(accept(rt, ms, alice, "R", 1)).toBe(false)
		expect(accept(rt, ms, alice, "U", 1)).toBe(false)
		-- Deliver datagrams out of order ahead of the reliable lane. Only their
		-- matching reliable copies should be duplicates.
		expect(accept(rt, ms, alice, "U", 4)).toBe(true)
		expect(accept(rt, ms, alice, "U", 2)).toBe(true)
		expect(accept(rt, ms, alice, "R", 2)).toBe(false)
		expect(accept(rt, ms, alice, "R", 3)).toBe(true) -- no datagram yet for 3
		expect(accept(rt, ms, alice, "U", 3)).toBe(false)
		expect(accept(rt, ms, alice, "R", 4)).toBe(false)
		expect(accept(rt, ms, alice, "R", 5)).toBe(true)
		expect(accept(rt, ms, Fakes.Player(), "U", 1)).toBe(true)
	end)

	it("tracks 128 numbers ahead of the reliable lane: a datagram beyond them waits for its reliable twin", function()
		local rt = Fakes.Runtime("Client")
		local ms = Fakes.Member(rt, { Delivery = "Unordered", GlobalS2C = 3 })
		expect(accept(rt, ms, nil, "U", 127)).toBe(true)
		expect(accept(rt, ms, nil, "U", 128)).toBe(false)
		expect(accept(rt, ms, nil, "U", 4294967295)).toBe(false)
		for n = 0, 126 do
			expect(accept(rt, ms, nil, "R", n)).toBe(true)
		end
		expect(accept(rt, ms, nil, "R", 127)).toBe(false)
		-- Refusing datagram 128 must leave its reliable copy eligible.
		expect(accept(rt, ms, nil, "R", 128)).toBe(true)
		expect(accept(rt, ms, nil, "U", 256)).toBe(true) -- 129 + 127
		expect(accept(rt, ms, nil, "U", 257)).toBe(false)
		-- Fill two successive windows with early datagrams. Each reliable copy must be
		-- a duplicate.
		for n = 129, 255 do
			expect(accept(rt, ms, nil, "U", n)).toBe(true)
		end
		for n = 129, 256 do
			expect(accept(rt, ms, nil, "R", n)).toBe(false)
			expect(accept(rt, ms, nil, "U", n + 128)).toBe(true)
		end
		for n = 257, 384 do
			expect(accept(rt, ms, nil, "U", n)).toBe(false)
			expect(accept(rt, ms, nil, "R", n)).toBe(false)
		end
		expect(accept(rt, ms, nil, "R", 385)).toBe(true)
	end)

	it("never takes a datagram that arrives 65,504 records late for a number to come", function()
		-- With 16-bit numbers a late datagram for record 0 could pass for record
		-- 65,536. That would deliver 0 twice and lose the new record.
		local rt = Fakes.Runtime("Server")
		local ms = Fakes.Member(rt, { Delivery = "Unordered", GlobalC2S = 3 })
		local alice = Fakes.Player()
		for n = 0, 65504 do
			accept(rt, ms, alice, "R", n)
		end
		expect(accept(rt, ms, alice, "U", 0)).toBe(false)
		for n = 65505, 65535 do
			accept(rt, ms, alice, "R", n)
		end
		expect(accept(rt, ms, alice, "R", 65536)).toBe(true)
	end)

	it("follows the reliable copies wherever their numbers go: a gap, a wrap, a sender that starts again", function()
		local rt = Fakes.Runtime("Client")
		local ms = Fakes.Member(rt, { Delivery = "Unordered", GlobalS2C = 3 })
		expect(accept(rt, ms, nil, "U", 3)).toBe(true)
		-- Dropping the sender's queue skips records 0 to 9. Record 10 is new and moves
		-- the window past the earlier marks.
		expect(accept(rt, ms, nil, "R", 10)).toBe(true)
		expect(accept(rt, ms, nil, "U", 3)).toBe(false)
		expect(accept(rt, ms, nil, "U", 11)).toBe(true)
		expect(accept(rt, ms, nil, "R", 11)).toBe(false)
		-- Skipping 14 on the reliable lane frees its bit for 14 + 128.
		expect(accept(rt, ms, nil, "U", 14)).toBe(true)
		expect(accept(rt, ms, nil, "R", 16)).toBe(true)
		expect(accept(rt, ms, nil, "U", 14 + 128)).toBe(true)
		expect(accept(rt, ms, nil, "R", 14 + 128)).toBe(false)
		-- A reliable copy one window ahead of 150 shares its bit but has a different
		-- number.
		expect(accept(rt, ms, nil, "U", 150)).toBe(true)
		expect(accept(rt, ms, nil, "R", 150 + 128)).toBe(true)
		-- A gap wider than the window clears all earlier marks.
		expect(accept(rt, ms, nil, "U", 300)).toBe(true)
		expect(accept(rt, ms, nil, "R", 500)).toBe(true)
		expect(accept(rt, ms, nil, "U", 300 + 256)).toBe(true) -- same bit as 300
		expect(accept(rt, ms, nil, "R", 300 + 256)).toBe(false)
		expect(accept(rt, ms, nil, "U", 20)).toBe(false)
		expect(accept(rt, ms, nil, "U", 557)).toBe(true)
		expect(accept(rt, ms, nil, "R", 557)).toBe(false)
		-- Cross the 32-bit wrap with datagrams already waiting on the other side.
		expect(accept(rt, ms, nil, "R", 4294967294)).toBe(true)
		expect(accept(rt, ms, nil, "U", 0)).toBe(true)
		expect(accept(rt, ms, nil, "U", 126)).toBe(true)
		expect(accept(rt, ms, nil, "U", 127)).toBe(false)
		expect(accept(rt, ms, nil, "R", 4294967295)).toBe(true)
		expect(accept(rt, ms, nil, "R", 0)).toBe(false)
		expect(accept(rt, ms, nil, "R", 1)).toBe(true)
		expect(accept(rt, ms, nil, "U", 126)).toBe(false)
		-- A reloaded define starts numbering at 0. Datagrams must wait until the
		-- reliable lane establishes the new sequence.
		expect(accept(rt, ms, nil, "R", 300)).toBe(true)
		expect(accept(rt, ms, nil, "U", 0)).toBe(false)
		expect(accept(rt, ms, nil, "R", 0)).toBe(true)
		expect(accept(rt, ms, nil, "U", 1)).toBe(true)
		expect(accept(rt, ms, nil, "R", 1)).toBe(false)
	end)

	it("counts a number only once its copy is delivered: a copy read and refused leaves its twin free", function()
		local rt = Fakes.Runtime("Server")
		local ms = Fakes.Member(rt, { Delivery = "Unordered", GlobalC2S = 3 })
		local alice = Fakes.Player()
		local function read(lane, n)
			return Datagram.AcceptUnordered(rt, lane, ms, alice, n, false)
		end
		-- If the define is still unacknowledged, reading and refusing the datagram must
		-- leave the reliable copy eligible.
		expect(read("U", 0)).toBe(true)
		expect(read("U", 0)).toBe(true)
		expect(read("R", 0)).toBe(true)
		expect(accept(rt, ms, alice, "R", 0)).toBe(true)
		expect(read("U", 0)).toBe(false)
		-- A reliable copy refused for lack of a rate token still leaves one chance to
		-- deliver the datagram.
		expect(read("R", 1)).toBe(true)
		expect(read("U", 1)).toBe(true)
		expect(accept(rt, ms, alice, "U", 1)).toBe(true)
		expect(read("U", 1)).toBe(false)
		-- Reading a duplicate leaves the mark in place. Counting the reliable copy
		-- retires it.
		expect(read("R", 1)).toBe(false)
		expect(read("R", 1)).toBe(false)
		expect(accept(rt, ms, alice, "R", 1)).toBe(false)
		expect(read("R", 1)).toBe(true)
		expect(accept(rt, ms, alice, "U", 2)).toBe(true)
		expect(read("R", 2)).toBe(false)
		expect(accept(rt, ms, alice, "U", 3)).toBe(true)
	end)

	it("reads a frame's copies against the window as the frame found it, and counts them in order after", function()
		local rt = Fakes.Runtime("Server")
		local ms = Fakes.Member(rt, { Delivery = "Unordered", GlobalC2S = 3 })
		local alice = Fakes.Player()
		local function read(lane, n)
			return Datagram.AcceptUnordered(rt, lane, ms, alice, n, false)
		end
		-- Deliver datagrams 1, 2 and 4 before a single reliable frame carrying 0 to 3.
		for _, n in { 1, 2, 4 } do
			expect(accept(rt, ms, alice, "U", n)).toBe(true)
		end
		expect({ read("R", 0), read("R", 1), read("R", 2), read("R", 3) }).toEqual({ true, false, false, true })
		for n = 0, 3 do
			accept(rt, ms, alice, "R", n)
		end
		-- Moving past 3 must preserve the mark for 4. Only 5 is new.
		expect(read("R", 4)).toBe(false)
		expect(read("U", 4)).toBe(false)
		expect(read("U", 5)).toBe(true)
		expect(read("U", 132)).toBe(false)
		expect(read("U", 131)).toBe(true)
	end)

	it("keeps its numbers through a re-key and lets go of them when the player leaves", function()
		local rt = Fakes.Runtime("Server")
		local ms = Fakes.Member(rt, { Delivery = "Unordered", GlobalC2S = 3 })
		local alice = Fakes.Player()
		Fakes.PlayerState(rt, alice)
		expect(Datagram.NumberUnordered(rt, ms, alice)).toBe(0)
		expect(accept(rt, ms, alice, "U", 5)).toBe(true)
		-- A reliable copy sealed before a rekey must still match its delivered datagram
		-- afterwards.
		Datagram.ResetPlayerRx(rt, alice)
		expect(accept(rt, ms, alice, "U", 5)).toBe(false)
		expect(accept(rt, ms, alice, "R", 5)).toBe(false)
		expect(Datagram.NumberUnordered(rt, ms, alice)).toBe(1)
		Datagram.PlayerRemoving(rt, alice)
		for _, by in ms.LatestRx do
			expect(by[alice]).toBeNil()
		end
		expect(Datagram.NumberUnordered(rt, ms, alice)).toBe(0)
		expect(accept(rt, ms, alice, "U", 5)).toBe(true)
	end)
end)

describe("AcceptLatest", function()
	it("drops a record that is not newer per lane and key (client)", function()
		local rt = Fakes.Runtime("Client")
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id" })
		expect(Datagram.AcceptLatest(rt, "U", ms, nil, 1, 10)).toBe(true)
		expect(Datagram.AcceptLatest(rt, "U", ms, nil, 1, 10)).toBe(false)
		expect(Datagram.AcceptLatest(rt, "U", ms, nil, 1, 9)).toBe(false)
		expect(Datagram.AcceptLatest(rt, "U", ms, nil, 2, 9)).toBe(true)
		expect(Datagram.AcceptLatest(rt, "V", ms, nil, 1, 3)).toBe(true)
		expect(Datagram.AcceptLatest(rt, "U", ms, nil, 1, 11)).toBe(true)
		Datagram.ResetLatestRx(rt, "V")
		expect(Datagram.AcceptLatest(rt, "V", ms, nil, 1, 1)).toBe(true)
	end)

	it("keeps server tables per sender, charged to and released from the memory account", function()
		local rt = Fakes.Runtime("Server")
		local a, b = Fakes.Player(), Fakes.Player()
		local psA = Fakes.PlayerState(rt, a)
		Fakes.PlayerState(rt, b)
		local ms = Fakes.Member(rt, { Delivery = "Latest" })
		expect(Datagram.AcceptLatest(rt, "U", ms, a, nil, 5)).toBe(true)
		expect(Datagram.AcceptLatest(rt, "U", ms, b, nil, 2)).toBe(true)
		expect(Datagram.AcceptLatest(rt, "U", ms, a, nil, 4)).toBe(false)
		expect(psA.Memory > 0).toBe(true)
		Datagram.PlayerRemoving(rt, a)
		expect(ms.LatestRx[a]).toBeNil()
		expect(psA.Memory).toBe(0)
		expect(ms.LatestRx[b]).never.toBeNil()
	end)

	it("handles NaN keys without throwing", function()
		local rt = Fakes.Runtime("Client")
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id" })
		expect(Datagram.AcceptLatest(rt, "U", ms, nil, 0 / 0, 3)).toBe(true)
		expect(Datagram.AcceptLatest(rt, "U", ms, nil, 0 / 0, 2)).toBe(false)
	end)

	it("remembers 1,024 keys and forgets the one heard of longest ago", function()
		for _, spread in { 1100, 3000 } do
			local rt = Fakes.Runtime("Client")
			local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id" })
			local heard, count = {}, 0 -- independent model of the same rule
			local state = spread
			for seq = 1, 3500 do
				state = state * 48271 % 2147483647
				local key = if seq % 7 == 0 then 1 else state % spread + 2
				if heard[key] == nil then
					count += 1
					if count > 1024 then
						local oldest, at = nil, math.huge
						for k, s in heard do
							if s < at then
								oldest, at = k, s
							end
						end
						heard[oldest] = nil
						count -= 1
					end
				elseif seq % 5 == 0 then
					expect(Datagram.AcceptLatest(rt, "V", ms, nil, key, heard[key])).toBe(false)
				end
				heard[key] = seq
				expect(Datagram.AcceptLatest(rt, "V", ms, nil, key, seq)).toBe(true)
				if seq % 500 == 0 then
					local kept = 0
					for k, s in heard do
						kept += if ms.LatestRx.V[k] == s then 1 else 0
					end
					expect(kept).toBe(count)
				end
			end
		end
	end)
end)

describe("broadcast V-lane BATCH folding", function()
	local function varBytes(n: number): string
		local bytes = {}
		while n >= 0x80 do
			table.insert(bytes, bit32.bor(bit32.band(n, 0x7F), 0x80))
			n = bit32.rshift(n, 7)
		end
		table.insert(bytes, n)
		return string.char(table.unpack(bytes))
	end

	local function bRecord(s, id: number, body: string, refs: { any }?)
		local refN = if refs then #refs else 0
		local lenRefs = #body * 2 + (if refN > 0 then 1 else 0)
		local raw = varBytes(id) .. varBytes(lenRefs) .. (if refN > 0 then string.char(refN) else "") .. body
		local buf = buffer.fromstring(raw)
		local scratch = Stream.New()
		Stream.AppendRaw(scratch, buf, 0, #raw, refs, refN, 2, nil, 0)
		if s then
			Stream.AppendRaw(s, buf, 0, #raw, refs, refN, 2, nil, 0)
		end
		return scratch
	end

	it("folds 1-byte ids from 4 records (1-B and 2-B lenRefs) and keeps 1-3 standalone", function()
		local rt = Fakes.Runtime("Server")
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 3 })
		for k = 1, 3 do
			Datagram.WriteLatest(rt, rt.Sched.VLatest, ms, k, bRecord(nil, 3, "ab"), 1)
		end
		local n, out = pack(rt, nil, 4, 953)
		expect(n).toBe(1)
		expect(out[1].Bytes).toBe(string.rep("\3\4" .. "ab", 3))
		-- Four bodies give an inner length of 3 + 8 = 11 bytes. Below 64 bytes, lenRefs
		-- = 22 fits in one byte.
		for k = 1, 4 do
			Datagram.WriteLatest(rt, rt.Sched.VLatest, ms, k, bRecord(nil, 3, string.char(64 + k) .. "x"), 1)
		end
		n, out = pack(rt, nil, 4, 953)
		expect(n).toBe(1)
		expect(out[1].Bytes).toBe("\0\22\14\3\4AxBxCxDx")
		-- Five 18-byte bodies give an inner length of 3 + 90 = 93 bytes. At 64 or more,
		-- lenRefs needs two bytes. Here 186 (0xBA) encodes as 0xBA 0x01.
		local bodies = {}
		for k = 1, 5 do
			local b = string.rep(string.char(96 + k), 18)
			bodies[k] = b
			Datagram.WriteLatest(rt, rt.Sched.VLatest, ms, k, bRecord(nil, 3, b), 1)
		end
		n, out = pack(rt, nil, 4, 953)
		expect(n).toBe(1)
		expect(out[1].Bytes).toBe("\0" .. varBytes(93 * 2) .. "\14\3\5" .. table.concat(bodies))
	end)

	it("folds 2-byte ids from 3 records and never folds unicast U", function()
		local rt = Fakes.Runtime("Server")
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 200 })
		local id2 = varBytes(200)
		for k = 1, 2 do
			Datagram.WriteLatest(rt, rt.Sched.VLatest, ms, k, bRecord(nil, 200, "z" .. k), 1)
		end
		local _, out = pack(rt, nil, 4, 953)
		expect(out[1].Bytes).toBe(id2 .. "\4z1" .. id2 .. "\4z2")
		for k = 1, 3 do
			Datagram.WriteLatest(rt, rt.Sched.VLatest, ms, k, bRecord(nil, 200, "z" .. k), 1)
		end
		_, out = pack(rt, nil, 4, 953)
		-- The control byte, 2-byte id, count byte and 6 body bytes make 10, so lenRefs
		-- is 20.
		expect(out[1].Bytes).toBe("\0\20\14" .. id2 .. "\3z1z2z3")
		-- Even 5 identical records stay separate on the unicast U lane.
		local session = Fakes.Session(rt, Fakes.Player())
		for k = 1, 5 do
			Datagram.WriteLatest(rt, session.Latest, ms, k, record(nil, 200, "u"), 1)
		end
		_, out = pack(rt, session, 4, 954)
		expect(out[1].Bytes).toBe(string.rep(id2 .. "u", 5))
	end)

	it("breaks runs around mixed members and carries Instance refs without overflowing", function()
		local rt = Fakes.Runtime("Server")
		local r1, r2, r3 = { "r1" }, { "r2" }, { "r3" }
		for i = 1, 4 do
			bRecord(rt.Sched.VStream, 5, string.char(48 + i))
		end
		bRecord(rt.Sched.VStream, 6, "m")
		bRecord(rt.Sched.VStream, 5, "a")
		bRecord(rt.Sched.VStream, 5, "b")
		local _, out = pack(rt, nil, 4, 953)
		-- Only the first 4 records of A fold together. Their inner length is 3 + 4 = 7
		-- and lenRefs is 14. B breaks the run and the last 2 records of A stay
		-- separate.
		expect(out[1].Bytes).toBe("\0\14\14\5\0041234\6\2m\5\2a\5\2b")
		-- Include refs in the first 4 records so a later record with a ref can join the
		-- batch.
		bRecord(rt.Sched.VStream, 5, "A", { r1 })
		bRecord(rt.Sched.VStream, 5, "B")
		bRecord(rt.Sched.VStream, 5, "C", { r2 })
		bRecord(rt.Sched.VStream, 5, "D")
		bRecord(rt.Sched.VStream, 5, "E", { r3 })
		_, out = pack(rt, nil, 4, 953)
		-- The inner length is 3 + 5 = 8. The ref bit makes lenRefs 17 and the ref count
		-- is 3.
		expect(out[1].Bytes).toBe("\0\17\3\14\5\5" .. "ABCDE")
		expect(out[1].Refs).toEqual({ r1, r2, r3 })
		-- Once a batch folds without refs, a record with a ref must start a new run.
		for i = 1, 4 do
			bRecord(rt.Sched.VStream, 5, string.char(64 + i))
		end
		bRecord(rt.Sched.VStream, 5, "R", { r1 })
		_, out = pack(rt, nil, 4, 953)
		expect(out[1].Bytes).toBe("\0\14\14\5\4" .. "ABCD\5\3\1R")
		expect(out[1].Refs).toEqual({ r1 })
	end)

	it("carries any mix of ids, sizes and refs in order, folded or not, in no more bytes than alone", function()
		local random = Random.new(20261225)
		local function varAt(bytes: string, at: number): (number, number)
			local value, shift = 0, 0
			repeat
				local byte = string.byte(bytes, at)
				value += bit32.lshift(bit32.band(byte, 0x7F), shift)
				at, shift = at + 1, shift + 7
			until byte < 0x80
			return value, at
		end
		local folds, grown = 0, false
		for _ = 1, 400 do
			local rt = Fakes.Runtime("Server")
			-- Ids 200 and 328 share a first byte. Use few ids per round so runs can
			-- form.
			local ids = { 3, 5, 200, 328 }
			local budget = ({ 953, 953, 400, 30000 })[random:NextInteger(1, 4)]
			local most = ({ 0, 3, 40, 200, 700 })[random:NextInteger(1, if budget > 1000 then 5 else 4)]
			local id, sent, alone = ids[random:NextInteger(1, 4)], {}, 0
			for k = 1, random:NextInteger(1, 40) do
				if random:NextNumber() < 0.2 then
					id = ids[random:NextInteger(1, 4)]
				end
				local body = string.rep(string.char(k), random:NextInteger(0, most))
				local refs = {}
				for r = 1, if random:NextNumber() < 0.15 then random:NextInteger(1, 2) else 0 do
					refs[r] = { k, r }
				end
				alone += bRecord(rt.Sched.VStream, id, body, if refs[1] then refs else nil).N
				table.insert(sent, { Id = id, Body = body, Refs = refs })
			end
			local n, out = pack(rt, nil, 1000, budget)
			expect(n).toBe(#out)
			local got, bytes = {}, 0
			for _, datagram in out do
				local b, refAt = datagram.Bytes, 1
				bytes += #b
				grown = grown or #b > 8192
				expect(#b + 5 * #datagram.Refs <= budget).toBe(true)
				local function refsOf(count: number): { any }
					refAt += count
					return table.move(datagram.Refs, refAt - count, refAt - 1, 1, {})
				end
				local at = 1
				while at <= #b do
					local recordId, lenRefs, count = 0, 0, 0
					recordId, at = varAt(b, at)
					lenRefs, at = varAt(b, at)
					if lenRefs % 2 == 1 then
						count = string.byte(b, at)
						at += 1
					end
					local stop = at + lenRefs // 2
					if recordId ~= 0 then
						table.insert(got, { Id = recordId, Body = string.sub(b, at, stop - 1), Refs = refsOf(count) })
					else
						folds += 1
						expect(string.byte(b, at)).toBe(Const.Ctrl.Batch)
						recordId, at = varAt(b, at + 1)
						local elements = string.byte(b, at)
						at += 1
						local refs = refsOf(count)
						for _ = 1, elements do
							-- Folding omits body lengths. Use the original record for
							-- the length the codec would supply.
							local twin = sent[#got + 1]
							local own = table.move(refs, 1, #twin.Refs, 1, {})
							refs = table.move(refs, #twin.Refs + 1, #refs, 1, {})
							table.insert(
								got,
								{ Id = recordId, Body = string.sub(b, at, at + #twin.Body - 1), Refs = own }
							)
							at += #twin.Body
						end
						expect({ #refs, at }).toEqual({ 0, stop })
					end
					at = stop
				end
			end
			expect(got).toEqual(sent)
			expect(bytes <= alone).toBe(true)
		end
		expect(folds > 100 and grown).toBe(true)
	end)

	it("splits at BatchMax (255) and preserves budget-limited priority packing and Refresh", function()
		local rt = Fakes.Runtime("Server")
		for _ = 1, 260 do
			bRecord(rt.Sched.VStream, 7, "x")
		end
		local n, out = pack(rt, nil, 4, 2000)
		expect(n).toBe(1)
		-- The first 255 bodies give an inner length of 258 and lenRefs of 516. The
		-- remaining 5 give 8 and 16.
		local expected = "\0" .. varBytes(258 * 2) .. "\14\7\255" .. string.rep("x", 255) .. "\0\16\14\7\5xxxxx"
		expect(out[1].Bytes).toBe(expected)
		-- Under a tight budget, VLatest must keep the newest value for each waiting key
		-- and still honour Refresh.
		local ms = Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 9 })
		ms.Record.Options.Refresh = 1
		rt.Frame = 1
		rt.FrameNow = 10
		for k = 1, 10 do
			Datagram.WriteLatest(rt, rt.Sched.VLatest, ms, k, bRecord(nil, 9, string.rep("p", 18)), 1)
		end
		-- With no fixed charge, 6 bodies cost 6 + 6 x 18 = 114 bytes. A seventh would
		-- cost 132, over the 120-byte allowance.
		n, out = pack(rt, nil, 4, 953, 120, 0)
		expect(n).toBe(1)
		expect(#out[1].Bytes).toBe(6 + 6 * 18)
		expect(Datagram.PendingCount(rt, rt.Sched.VLatest)).toBe(4)
		-- The remaining 4 fold into one batch of 6 + 4 x 18 = 78 bytes.
		rt.Frame = 2
		rt.FrameNow = 10.1
		n, out = pack(rt, nil, 4, 953, 120, 0)
		expect(n).toBe(1)
		expect(#out[1].Bytes).toBe(6 + 4 * 18)
		expect(Datagram.PendingCount(rt, rt.Sched.VLatest)).toBe(0)
		-- At 11.2 all 10 keys are due for Refresh and fit in one batch.
		rt.Frame = 3
		rt.FrameNow = 11.2
		Datagram.Refresh(rt, rt.Sched.VLatest, 11.2)
		n, out = pack(rt, nil, 4, 953)
		expect(n).toBe(1)
		expect(#out[1].Bytes).toBe(6 + 10 * 18)
	end)
end)
