--!nonstrict
-- These checks locate run boundaries as the client packs consecutive records into
-- reliable frames.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Const = require(Signet.Core.Const)
local Stats = require(Signet.Features.Stats)
local Bucket = require(Signet.Gate.Bucket)
local Stream = require(Signet.Sched.Stream)
local Hold = require(Signet.Sched.Hold)
local Fanout = require(Signet.Sched.Fanout)
local Frames = require(Signet.Sched.Frames)
local Ids = require(Signet.Wire.Ids)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local LOOSE = { PerSecond = 600, Burst = 1200 }
local Bundle = Net.Define("IntegrationDrainRun", {
	Tap = Net.ToServer(t.U8, { RateLimit = LOOSE }),
	Note = Net.ToServer(t.U16, { RateLimit = LOOSE }),
	Say = Net.ToServer(t.String(16), { RateLimit = LOOSE }),
	Ask = Net.Call(t.U8, t.U8, { RateLimit = LOOSE }),
	Reply = Net.CallClient(t.U8, t.String(8)),
	Down = Net.ToClient(t.U8),
	Bulk = Net.ToClient(t.U8, { Priority = "Bulk" }),
	Low = Net.ToClient(t.U8, { Priority = "Low" }),
})
local record = Internal.BundleRecord(Bundle)
local wideDefs = {}
for i = 1, 130 do
	wideDefs[string.format("W%03d", i)] = Net.ToServer(t.U8, { RateLimit = LOOSE })
end
local Wide = Net.Define("IntegrationDrainRunWide", wideDefs)
local wideRecord = Internal.BundleRecord(Wide)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local PRIO_LOW = Const.Prio.Low

-- The reference drain handles records individually. Fragments and replies count towards
-- the event cap.
local heapCharge = Frames.HeapCharge
local function perRecord(rt, s, room, frameMax, maxRefs, now, session, translateUpTo, heap, maxEvents): number
	local pay = rt.Sched.Pay
	local server = rt.Realm == "Server"
	local lowMaxAge = rt.Config.Server.LowMaxAge
	local written = 0
	local events = 0
	while s.Head <= s.Count do
		local k = s.Head
		local fresh = s.HeadOff <= Stream.Start(s, k)
		local ms = s.Member[k]
		if maxEvents ~= nil and events >= maxEvents then
			break
		end
		if fresh and server and s.Prio[k] == PRIO_LOW and now - s.Born[k] > lowMaxAge then
			rt.Stats.Security.LowShed += 1
			if ms ~= nil then
				Stats.Drop(rt, ms, Const.Drop.LowShed, if session then session.Player else nil)
			end
			Stream.Consume(s, k)
			continue
		end
		local ids = nil
		if session ~= nil and k <= translateUpTo then
			if fresh and ms ~= nil and not Fanout.Acked(rt, session, ms.Define) then
				Hold.ServerQueue(rt, session, ms, s, k)
				Stream.Consume(s, k)
				continue
			end
			ids = session.IdsS2C
		end
		local charged = 0
		if heap ~= nil and fresh and ms ~= nil then
			local charge = heapCharge(ms)
			if charge > 0 then
				if not Bucket.Take(heap, charge, now) then
					break
				end
				charged = charge
			end
		end
		local n, finished = Hold.EmitRecord(rt, pay, s, k, room - written, ids, maxRefs, frameMax)
		if n == 0 then
			if charged > 0 then
				Bucket.Refund(heap, charged)
			end
			if not finished then
				break
			end
			Stream.Consume(s, k)
			continue
		end
		written += n
		events += 1
		if not finished then
			break
		end
		Stream.Consume(s, k)
	end
	return written
end

-- Use a fixed sequence so the host's random seed cannot affect the comparison.
local function rng(seed: number)
	local state = seed * 7919 + 17
	return function(lo: number, hi: number): number
		state = (state * 1103515245 + 12345) % 2147483648
		return lo + state % (hi - lo + 1)
	end
end

-- Look up each member's salted wire id on the client.
local function members(sim, player)
	local client = Harness.Client(sim, player)
	local out = {}
	local function add(rec, path)
		local ms = Runtime.Member(client, rec.ByPath[path])
		if path == "Reply" then
			-- A CallClient reply uses RPC_RES and keeps its member.
			out[path] = { Ms = ms, Id = { 0, Const.Ctrl.RpcRes } }
			return
		end
		local wire = Ids.Encode(client.Client.IdsC2S, ms.GlobalC2S)
		out[path] = { Ms = ms, Id = if wire < 128 then { wire } else { wire % 128 + 128, wire // 128 } }
	end
	for _, path in { "Tap", "Note", "Say", "Ask", "Reply" } do
		add(record, path)
	end
	add(wideRecord, "W130")
	return out
end

-- Build n records for one member with one-byte bodies unless overridden. A nil member
-- with Ctrl set gives control records.
local function recs(m, n: number, fields: { [string]: any }?)
	local out = {}
	for _ = 1, n do
		local r = { Member = m, Body = 1, Refs = 0, Gen = 0, Prio = Const.Prio.Normal }
		for key, value in fields or {} do
			r[key] = value
		end
		table.insert(out, r)
	end
	return out
end

local function concat(...)
	local out = {}
	for _, list in { ... } do
		table.move(list, 1, #list, #out + 1, out)
	end
	return out
end

local function build(rt, rec, seed: number)
	local roll = rng(seed)
	local q = Stream.New()
	local tmp = buffer.create(4096)
	for _, r in rec do
		local c = 0
		if r.Ctrl then
			buffer.writeu8(tmp, 0, 0)
			buffer.writeu8(tmp, 1, Const.Ctrl.Live)
			c = 2
		else
			for _, byte in r.Member.Id do
				buffer.writeu8(tmp, c, byte)
				c += 1
			end
		end
		for _ = 1, r.Body do
			buffer.writeu8(tmp, c, roll(0, 255))
			c += 1
		end
		local refs = {}
		for i = 1, r.Refs do
			refs[i] = { Ref = i }
		end
		Stream.AppendRaw(
			q,
			tmp,
			0,
			c,
			refs,
			r.Refs,
			r.Prio,
			if r.Ctrl then nil else r.Member.Ms,
			r.Born or if r.Prio == PRIO_LOW then rt.FrameNow else rt.Frame,
			r.Gen
		)
	end
	return q
end

local DEFAULT = { Room = 1285, FrameMax = 1285, MaxRefs = Const.Wire.RefsC2S, MaxEvents = 256 }

-- Take a snapshot after each frame until the queue empties or the head has to wait.
local function flush(rt, drain, rec, seed: number, options)
	local limits = setmetatable(options or {}, { __index = DEFAULT })
	local q = build(rt, rec, seed)
	local pay, run = rt.Sched.Pay, rt.Sched.Run
	local heap = nil
	if limits.Heap then
		heap = Bucket.New(limits.Heap.Rate, limits.Heap.Cap, 0)
		heap.Tokens = limits.Heap.Tokens or heap.Tokens
		if limits.Heap.Credit then
			heap.Credit = limits.Heap.Credit
			heap.CreditUntil = 1e9
		end
	end
	-- Start both drains alike. A frame resets only N because the other run fields
	-- matter only while N is positive.
	run.N, run.At, run.Id, run.Id2, run.Last, run.CountAt = 0, 0, 0, 0, 0, 0
	local shots = {}
	local now, idle = 1, 0
	for f = 1, 80 do
		Stream.Clear(pay)
		pay.GenericLeft = Stream.FrameCeiling(rt)
		run.On = not limits.NoBatch
		run.N = 0
		local prefill = if limits.PrefillRefs then limits.PrefillRefs[(f - 1) % #limits.PrefillRefs + 1] else -1
		if prefill >= 0 then
			local b = buffer.create(3)
			buffer.writeu8(b, 1, Const.Ctrl.Live)
			local refs = {}
			for i = 1, prefill do
				refs[i] = { Ctrl = i }
			end
			Stream.AppendRaw(pay, b, 0, 3, refs, prefill, Const.Prio.Normal, nil, rt.Frame, 0)
		end
		local head, off = q.Head, q.HeadOff
		local written = drain(
			rt,
			q,
			limits.Room,
			limits.FrameMax,
			limits.MaxRefs,
			now,
			limits.Session,
			limits.Canonical or 0,
			heap,
			limits.MaxEvents or nil
		)
		local shot = {
			Bytes = buffer.readstring(pay.Buf, 0, pay.N),
			Written = written,
			Count = pay.Count,
			RefCommitted = pay.RefCommitted,
			RefN = pay.RefN,
			GenericLeft = pay.GenericLeft,
			Run = { run.N, run.At, run.Id, run.Id2, run.Last, run.CountAt },
			Queue = { q.Head, q.HeadOff, q.HeadRef, q.Count, q.N },
			Partial = q.Head <= q.Count and q.HeadOff > Stream.Start(q, q.Head),
			Heap = if heap then { heap.Tokens, heap.Last, heap.Credit } else nil,
			Records = {},
			Refs = {},
		}
		for k = 1, pay.Count do
			shot.Records[k] = { pay.Ends[k], pay.RefEnds[k], pay.Prio[k], pay.Born[k], pay.Member[k], pay.Gen[k] }
		end
		for i = 1, pay.RefCommitted do
			shot.Refs[i] = pay.Refs[i]
		end
		table.insert(shots, shot)
		Stream.Clear(pay)
		idle = if q.Head == head and q.HeadOff == off then idle + 1 else 0
		if q.Count < q.Head or idle == 2 then
			-- Both drains stop on an empty queue or after two frames blocked by the
			-- heap or another limit.
			break
		end
		now += 1 / 60
	end
	run.N = 0
	return shots
end

-- Flatten each snapshot for a quick comparison. Preserve every bit of numbers and the
-- identities of members and refs.
local function flat(shot): string
	local out = { shot.Bytes }
	local function put(v)
		if type(v) == "table" then
			table.insert(out, if v.Record ~= nil then v.FullName else tostring(v.Ref or -v.Ctrl))
		else
			table.insert(out, if type(v) == "number" then string.format("%.17g", v) else tostring(v))
		end
	end
	for _, key in { "Written", "Count", "RefCommitted", "RefN", "GenericLeft", "Partial" } do
		put(shot[key])
	end
	for _, list in { shot.Run, shot.Queue, shot.Heap or {}, shot.Refs } do
		for _, v in list do
			put(v)
		end
	end
	for _, r in shot.Records do
		for i = 1, 6 do
			put(r[i])
		end
	end
	return table.concat(out, "|")
end

-- Both realms use this drain with the run step enabled.
local withRuns = Frames.DrainReliable

-- Both drains get the same queue and limits. Compare every snapshot and return the
-- reference snapshots.
local function same(rt, rec, seed: number, options, label: string)
	local want = flush(rt, perRecord, rec, seed, options and table.clone(options))
	local got = flush(rt, withRuns, rec, seed, options and table.clone(options))
	if #got ~= #want then
		expect(`{label}: {#got} frames`).toBe(`{label}: {#want} frames`)
	end
	for f, shot in want do
		if flat(got[f]) ~= flat(shot) then
			if got[f].Bytes ~= shot.Bytes then
				expect(`{label}, frame {f}: other bytes`).toBe(`{label}, frame {f}: the same bytes`)
			end
			expect(got[f]).toEqual(shot)
			expect(`{label}, frame {f}: {flat(got[f])}`).toBe(`{label}, frame {f}: {flat(shot)}`)
		end
	end
	return want
end

-- A BATCH header starts with 0 and 14, followed by the member id bytes
-- and the record count.
local function batchOf(bytes: string, id: { number }, count: number): boolean
	local header = "\0\14" .. string.char(table.unpack(id)) .. string.char(count)
	return string.find(bytes, header, 1, true) ~= nil
end

describe("the client drain's run path", function()
	local sim, rt, m
	local function setup()
		sim = track.Loopback(Bundle, { Mode = "Integrity", Defines = { Wide } })
		rt = Harness.Client(sim, sim.Players[1])
		m = members(sim, sim.Players[1])
	end

	it("matches the per-record drain on each edge of a run", function()
		setup()
		expect(#m.W130.Id).toBe(2)
		local say = heapCharge(m.Say.Ms)
		expect(say > 0).toBe(true)
		expect(heapCharge(m.Reply.Ms) > 0).toBe(true)

		local shots = same(rt, recs(m.Tap, 600), 1, nil, "the 255 split")
		expect(#shots).toBe(3)
		expect(shots[1].Count).toBe(256)
		expect(batchOf(shots[1].Bytes, m.Tap.Id, 255)).toBe(true)
		-- Two-byte ids start folding at three records and one-byte ids at five.
		shots = same(rt, concat(recs(m.W130, 300), recs(m.Note, 4), recs(m.Tap, 5), recs(m.W130, 3)), 2, {
			MaxEvents = 400,
		}, "2-byte ids")
		expect(batchOf(shots[1].Bytes, m.W130.Id, 255)).toBe(true)
		expect(batchOf(shots[1].Bytes, m.W130.Id, 45)).toBe(true)
		expect(batchOf(shots[1].Bytes, m.Tap.Id, 5)).toBe(true)
		expect(batchOf(shots[1].Bytes, m.W130.Id, 3)).toBe(true)
		expect(batchOf(shots[1].Bytes, m.Note.Id, 4)).toBe(false)
		-- Alternating members keeps every run to one record.
		local turns = {}
		for i = 1, 40 do
			table.insert(turns, recs(if i % 2 == 0 then m.Tap else m.Note, 1)[1])
		end
		same(rt, turns, 3, nil, "members in turn")
		-- CallClient replies count towards the seven records allowed in each frame.
		shots = same(rt, concat(recs(m.Tap, 20), recs(m.Reply, 9), recs(m.Ask, 10)), 4, { MaxEvents = 7 }, "event cap")
		expect(shots[1].Count).toBe(7)
		expect(shots[3].Count).toBe(6 + 1)
		expect(shots[5].Count).toBe(1 + 6)
		-- With 7.5 records of credit and no refill, seven records
		-- leave and the rest wait.
		shots = same(rt, recs(m.Say, 20, { Body = 3 }), 5, { Heap = { Rate = 0, Cap = 7.5 * say } }, "heap refusal")
		expect(#shots).toBe(3)
		expect(shots[1].Count).toBe(7)
		expect(shots[2].Count).toBe(0)
		-- Test both refill between frames and gap credit. The run itself must never
		-- spend the bucket's credit.
		same(rt, recs(m.Say, 40), 6, { Heap = { Rate = 60 * 3 * say, Cap = 10 * say, Tokens = 2.25 * say } }, "refill")
		shots = same(rt, recs(m.Say, 40), 7, { Heap = { Rate = 0, Cap = 5 * say, Credit = 9.5 * say } }, "credit")
		expect(shots[1].Count).toBe(14)
		-- Charging fractional credit for a whole run can round differently from
		-- charging its records individually.
		expect(say).toBe(40)
		local rounding = { Heap = { Rate = 0, Cap = 1e6, Tokens = 110.91, Credit = 298.63 } }
		shots = same(rt, recs(m.Say, 9), 16, rounding, "credit rounding")
		expect(shots[1].Count).toBe(9)
		expect(shots[1].Heap[3]).toBe(49.539999999999964)
		-- Refs can interrupt a run. If a frame already exceeds its ref limit,
		-- no record may follow.
		local refs = concat(recs(m.Tap, 6), recs(m.Tap, 1, { Refs = 2 }), recs(m.Tap, 6), recs(m.Tap, 1, { Refs = 3 }))
		same(rt, refs, 8, { MaxRefs = 4 }, "refs")
		shots = same(rt, recs(m.Tap, 10), 9, { MaxRefs = 4, PrefillRefs = { 5, -1 } }, "refs over the cap")
		expect(shots[1].Count).toBe(1) -- the prefilled control record alone
		expect(shots[2].Count).toBe(10)
		-- A generic charge interrupts a run. A charge too large for
		-- any frame must drop.
		same(rt, concat(recs(m.Tap, 6), recs(m.Tap, 1, { Gen = 30 }), recs(m.Tap, 6)), 10, nil, "generic charge")
		same(rt, concat(recs(m.Tap, 6), recs(m.Tap, 1, { Gen = 1e7 }), recs(m.Tap, 6)), 11, nil, "unsendable")
		-- Low priority can change within a run or between runs.
		same(rt, concat(recs(m.Tap, 6), recs(m.Tap, 6, { Prio = PRIO_LOW }), recs(m.Note, 6)), 12, nil, "Low")
		-- A 3,000-byte record between runs needs fragments across successive frames.
		shots = same(rt, concat(recs(m.Tap, 8), recs(m.Say, 1, { Body = 3000 }), recs(m.Tap, 8)), 13, nil, "FRAG")
		expect(shots[1].Partial).toBe(true)
		expect(#shots >= 3).toBe(true)
		same(rt, recs(m.Tap, 50, { Body = 6 }), 14, { Room = 100 }, "room")
		same(rt, concat(recs(m.Tap, 6), recs(nil, 2, { Ctrl = true }), recs(m.Tap, 6)), 15, nil, "control")
		-- With Sched.Run off each record keeps its own header.
		shots = same(rt, recs(m.Tap, 20), 17, { NoBatch = true }, "no BATCH")
		expect(batchOf(shots[1].Bytes, m.Tap.Id, 20)).toBe(false)
		expect(#shots[1].Bytes).toBe(40)
	end)

	it("calls the run step only where it takes two records, and takes what the heap pays for", function()
		setup()
		local say = heapCharge(m.Say.Ms)
		local calls = 0
		local takeRun = Frames.TakeRun
		local function counted(...): number
			Frames.TakeRun = function(...)
				calls += 1
				return takeRun(...)
			end
			local ok, written = pcall(Frames.DrainReliable, ...)
			Frames.TakeRun = takeRun
			assert(ok, written)
			return written
		end
		-- Count step calls across the queue while checking every frame against the
		-- reference drain.
		local function steps(rec, seed: number, options, label: string): number
			local want = flush(rt, perRecord, rec, seed, options and table.clone(options))
			calls = 0
			local got = flush(rt, counted, rec, seed, options and table.clone(options))
			expect(#got).toBe(#want)
			for f, shot in want do
				expect(`{label}, frame {f}: {flat(got[f])}`).toBe(`{label}, frame {f}: {flat(shot)}`)
			end
			return calls
		end
		expect(steps(recs(m.Tap, 20), 31, nil, "plain")).toBe(1)
		-- An Instance ref or generic charge on every record forces individual handling,
		-- so the step never runs.
		expect(steps(recs(m.Tap, 20, { Refs = 1 }), 32, nil, "refs")).toBe(0)
		expect(steps(recs(m.Tap, 20, { Gen = 5 }), 33, nil, "generic")).toBe(0)
		expect(steps(recs(m.Say, 20), 34, { Heap = { Rate = 0, Cap = 1.5 * say } }, "heap short")).toBe(0)
		-- The first step spends seven records of a 7.5-record allowance. The remaining
		-- half cannot pay for another scan.
		expect(steps(recs(m.Say, 20), 35, { Heap = { Rate = 0, Cap = 7.5 * say } }, "heap bound")).toBe(1)

		-- Credit for 3.5 records admits three of ten. The balance must match three
		-- separate Take calls.
		local q = build(rt, recs(m.Say, 10), 36)
		local pay, run = rt.Sched.Pay, rt.Sched.Run
		Stream.Clear(pay)
		pay.GenericLeft = Stream.FrameCeiling(rt)
		run.On, run.N = true, 0
		local heap = Bucket.New(0, 3.5 * say, 0)
		local taken, bytes = Frames.TakeRun(rt, q, 1, 1285, Const.Wire.RefsC2S, 1, heap, 256)
		expect(taken).toBe(3)
		expect(bytes).toBe(q.Ends[3])
		expect(heap.Tokens).toBe(0.5 * say)
		expect(q.Head).toBe(4)
		-- The remaining half cannot pay for one record, so the step
		-- must stop immediately.
		expect((Frames.TakeRun(rt, q, 4, 1285 - bytes, Const.Wire.RefsC2S, 1, heap, 253))).toBe(0)
		expect(q.Head).toBe(4)
		expect(pay.Count).toBe(3)
		Stream.Clear(pay)
		run.N = 0
	end)

	-- The step scans while it copies, so it pays the heap before it knows
	-- where the run ends.
	it("pays the heap up front and refunds what the room leaves, to the bit; copies nothing it may not take", function()
		setup()
		local say = heapCharge(m.Say.Ms)
		local pay, run = rt.Sched.Pay, rt.Sched.Run
		local function fresh(rec, seed: number)
			Stream.Clear(pay)
			pay.GenericLeft = Stream.FrameCeiling(rt)
			run.On, run.N = true, 0
			return build(rt, rec, seed)
		end
		local function untouched(label: string, q, got: { any }, bucket, tokens: number, last: number)
			expect(`{label}: {got[1]}, {got[2]} B; frame {pay.Count}, {pay.N} B; head {q.Head}, {q.HeadOff}`).toBe(
				`{label}: 0, 0 B; frame 0, 0 B; head 1, 0`
			)
			if bucket ~= nil then
				expect({ bucket.Tokens, bucket.Last }).toEqual({ tokens, last })
			end
		end
		-- Fractional refill must leave the same balance as charging
		-- each record separately.
		local q
		local rate, now = 1000.37, 9.3 * say / 1000.37
		for r = 1, 10 do
			q = fresh(recs(m.Say, 10), 37)
			local heap, want = Bucket.New(rate, 20 * say + 0.5, 0), Bucket.New(rate, 20 * say + 0.5, 0)
			heap.Tokens, want.Tokens = 0.31, 0.31
			local taken, bytes = Frames.TakeRun(rt, q, 1, q.Ends[r], Const.Wire.RefsC2S, now, heap, 256)
			local n = math.min(r, 9)
			for _ = 1, n do
				Bucket.Take(want, say, now)
			end
			expect({ r, taken, bytes, q.Head, pay.Count }).toEqual({ r, n, q.Ends[n], n + 1, n })
			expect(`room {r}: {string.format("%.17g %.17g", heap.Tokens, heap.Last)}`).toBe(
				`room {r}: {string.format("%.17g %.17g", want.Tokens, want.Last)}`
			)
			expect(heap.Tokens > (9 - n) * say).toBe(true)
		end
		-- Overstate the refill to force a failed bulk charge. It must leave the stream
		-- and budget untouched.
		q = fresh(recs(m.Say, 10), 38)
		local tight = Bucket.New(0, 2.5 * say, 0)
		local available = Bucket.Available
		Bucket.Available = function(bucket, at)
			return available(bucket, at) + 5 * say
		end
		local ok, got = pcall(function()
			return table.pack(Frames.TakeRun(rt, q, 1, 1285, Const.Wire.RefsC2S, 1, tight, 256))
		end)
		Bucket.Available = available
		expect(ok).toBe(true)
		expect({ got[1], got[2], pay.Count, pay.N, q.Head, tight.Tokens }).toEqual({ -1, 0, 0, 0, 1, 2.5 * say })
		-- With no events left, no Take runs and even the heap refill must wait.
		q = fresh(recs(m.Say, 10), 39)
		local idle = Bucket.New(rate, 20 * say + 0.5, 0)
		untouched("events spent", q, { Frames.TakeRun(rt, q, 1, 1285, 64, 0.5, idle, 0) }, idle, 20 * say + 0.5, 0)
		q = fresh(recs(m.Tap, 10), 40)
		untouched("events spent, no charge", q, { Frames.TakeRun(rt, q, 1, 1285, 64, 0.5, nil, 0) })
		-- A head too large for the available room must leave the queue
		-- and bucket untouched.
		q = fresh(recs(m.Say, 10, { Body = 5 }), 41)
		untouched("no room", q, { Frames.TakeRun(rt, q, 1, 3, 64, 0.5, idle, 256) }, idle, 20 * say + 0.5, 0)
		-- An encode still in progress must divert the drain to a different stream.
		q = fresh(recs(m.Say, 10), 42)
		local encoding = Stream.Encoding
		Stream.Encoding = function()
			return 1
		end
		ok, got = pcall(function()
			return table.pack(Frames.TakeRun(rt, q, 1, 1285, 64, 0.5, idle, 256))
		end)
		Stream.Encoding = encoding
		expect(ok).toBe(true)
		untouched("diverted", q, got, idle, 20 * say + 0.5, 0)
		Stream.Clear(pay)
		run.N = 0
	end)

	it("matches the per-record drain over 240 seeded random queues and limits", function()
		setup()
		local list = { m.Tap, m.Note, m.Say, m.Ask, m.Reply, m.W130 }
		for seed = 1, 240 do
			local roll = rng(seed + 1000)
			local rec = {}
			local n = roll(20, 900)
			while #rec < n do
				local member = list[roll(1, #list)]
				for _ = 1, if roll(1, 6) == 1 then roll(200, 320) else roll(1, 12) do
					local r = { Member = member, Body = roll(0, 6), Refs = 0, Gen = 0, Prio = Const.Prio.Normal }
					local pick = roll(1, 40)
					if pick == 1 then
						r.Refs = roll(1, 3)
					elseif pick == 2 then
						r.Gen = roll(1, 40)
					elseif pick == 3 then
						r.Gen = 1e7
					elseif pick == 4 then
						r.Body = roll(1300, 3000)
					elseif pick == 5 then
						r.Prio = PRIO_LOW
					elseif pick == 6 then
						r.Ctrl = true
					end
					table.insert(rec, r)
				end
			end
			local options = {
				Room = if roll(1, 3) == 1 then roll(40, 600) else 1285,
				MaxRefs = if roll(1, 3) == 1 then roll(1, 6) else Const.Wire.RefsC2S,
				MaxEvents = if roll(1, 5) == 1 then nil else (if roll(1, 2) == 1 then roll(1, 20) else 256),
			}
			if roll(1, 4) > 1 then
				options.Heap = { Rate = roll(0, 2000), Cap = roll(0, 3000) + 0.5 }
				if roll(1, 8) == 1 then
					options.Heap.Credit = roll(1, 500) + 0.25
				end
			end
			if roll(1, 6) == 1 then
				options.PrefillRefs = { roll(0, 8), -1, roll(0, 3) }
			end
			same(rt, rec, seed, options, `seed {seed}`)
		end
	end)

	it("sends a 1,000-record burst as a RUN of 256 a frame, every value in order", function()
		setup()
		local alice = sim.Players[1]
		local got = {}
		sim.Server.Tap.On(function(_, v)
			table.insert(got, v)
		end)
		local up = Harness.CaptureC2S(sim, alice, "R")
		local tap = sim.As(alice).Tap
		for i = 1, 1000 do
			tap.Fire(i % 256)
		end
		sim.Step(3)
		local id = m.Tap.Id[1]
		local tag = rt.Profile.TagBytes
		local seen = 0
		for _, frame in up do
			if buffer.len(frame) > 1 + tag and buffer.readu8(frame, 2) == Const.Ctrl.Run then
				seen += 1
				local n = if seen < 4 then 256 else 1000 - 3 * 256
				expect(buffer.readu8(frame, 1)).toBe(0)
				expect(buffer.readu8(frame, 3)).toBe(id)
				expect(buffer.len(frame)).toBe(1 + 3 + n + tag)
			end
		end
		expect(seen).toBe(4)
		expect(#got).toBe(1000)
		for i = 1, 1000 do
			if got[i] ~= i % 256 then
				expect(`value {i}: {got[i]}`).toBe(`value {i}: {i % 256}`)
			end
		end
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("the server drain's run path", function()
	local function setup()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		sim.Step(3)
		local rt = Harness.Server(sim)
		local session = Harness.Session(sim, sim.Players[1])
		local m = {}
		for _, path in { "Down", "Bulk", "Low" } do
			local ms = Runtime.Member(rt, record.ByPath[path])
			m[path] = { Ms = ms, Id = { Ids.Encode(session.IdsS2C, ms.GlobalS2C) } }
			m[path .. "Canonical"] = { Ms = ms, Id = { ms.GlobalS2C } }
		end
		return rt, session, m
	end
	local function limits(session, more: { [string]: any }?)
		local out: { [string]: any } = { Session = session, MaxEvents = false, MaxRefs = Const.Wire.RefsS2C }
		for key, value in more or {} do
			out[key] = value
		end
		return out
	end

	it("matches the per-record drain, and takes a run in one step", function()
		local rt, session, m = setup()
		local takeRun, taken = Frames.TakeRun, {}
		Frames.TakeRun = function(...)
			local n, bytes = takeRun(...)
			table.insert(taken, n)
			return n, bytes
		end
		local ok, err = pcall(function()
			local shots = same(rt, recs(m.Down, 600), 51, limits(session, { Room = 5000, FrameMax = 5000 }), "one run")
			expect(#shots).toBe(1)
			expect(batchOf(shots[1].Bytes, m.Down.Id, 255)).toBe(true)
			expect(taken).toEqual({ 600 })
		end)
		Frames.TakeRun = takeRun
		assert(ok, err)
		same(rt, recs(m.Down, 600), 52, limits(session, { Room = 100 }), "cut by the room")
		same(rt, concat(recs(m.Down, 6), recs(m.Down, 2, { Refs = 1 }), recs(m.Down, 6)), 53, limits(session), "refs")
		same(
			rt,
			concat(recs(m.Down, 6), recs(m.Down, 1, { Body = 3000 }), recs(m.Down, 6)),
			54,
			limits(session),
			"FRAG"
		)
	end)

	it("sheds each stale Low record of a run", function()
		local rt, session, m = setup()
		local low = { Prio = PRIO_LOW }
		local stale = { Prio = PRIO_LOW, Born = -1000 }
		local before = rt.Stats.Security.LowShed
		local shots =
			same(rt, concat(recs(m.Down, 6), recs(m.Low, 5, stale), recs(m.Low, 6, low)), 61, limits(session), "Low")
		expect(shots[1].Count).toBe(12)
		-- Each drain sheds five Low records.
		expect(rt.Stats.Security.LowShed - before).toBe(2 * 5)
	end)

	it("salts each canonical id of a run, and holds the records of a definition not acknowledged", function()
		local rt, session, m = setup()
		local queue = concat(recs(m.BulkCanonical, 9), recs(m.Bulk, 9))
		local shots = same(rt, queue, 71, limits(session, { Canonical = 9 }), "canonical")
		expect(shots[1].Count).toBe(18)
		expect(batchOf(shots[1].Bytes, m.Bulk.Id, 18)).toBe(true)
		local ds = m.Bulk.Ms.Define
		local slot = session.SlotOf[ds]
		local acks = session.Acks[slot]
		session.Acks[slot] = 1
		shots = same(rt, queue, 72, limits(session, { Canonical = 9 }), "held")
		session.Acks[slot] = acks
		expect(shots[1].Count).toBe(9)
	end)
end)
