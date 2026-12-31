--!nonstrict
-- Check Heartbeat order, budget pacing and whether a failure for one player affects
-- another.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Flush = Fakes.Sched.Flush
local Fanout = Fakes.Sched.Fanout
local Stream = Fakes.Sched.Stream
local Const = Fakes.Const
local Slot = Fakes.Sched.Tab.Slots

Fakes.Hooks(JestGlobals)

local function lanes(rt)
	local list = {}
	for _, call in rt.Transport.Fired do
		table.insert(list, call.Lane .. (if call.All then "*" else ""))
	end
	return table.concat(list, ",")
end

local function setup(opts)
	opts = opts or {}
	local rt = Fakes.Runtime("Server")
	if opts.Burst then
		-- A burst below 64 KB can reduce the server's frame size.
		rt.Config.Server.OutboundBurst = opts.Burst
	end
	local player = Fakes.Player()
	local session, ps = Fakes.Session(rt, player, { Salt = opts.Salt })
	local ds = Fakes.Define(rt)
	Fakes.Ack(session, ds)
	return rt, player, session, ps, ds
end

local function beat(rt, dt)
	dt = dt or 1 / 60
	if rt.Realm == "Client" then
		Fakes.ClientBeat(rt, dt)
	else
		Fakes.Advance(rt, dt)
		Flush.Heartbeat(rt, dt)
	end
end

describe("server Heartbeat", function()
	it("writes control first, then values, then the reliable FIFO, in one R frame", function()
		local rt, player, session, _, ds = setup()
		local event = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		local value = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Kind = "Value" })
		Fanout.Fire(rt, event, player, 7)
		Stream.AppendRaw(session.Ctrl, buffer.fromstring("\0\10\1"), 0, 3, nil, 0, 0, nil, 0)
		local enc = { Buf = buffer.fromstring("\9"), N = 1 }
		Fakes.Set("Values.Collect", function()
			return 1, { value }
		end)
		Fakes.Set("Values.Encoded", function()
			return enc
		end)
		beat(rt)
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(1)
		expect(fired[1].Player).toBe(player)
		local records = Fakes.Records(fired[1].Frame, { [3] = 1, [4] = 1 })
		expect(records[1].Type).toBe(Const.Ctrl.Rehello)
		expect(records[2].Id).toBe(4)
		expect(records[2].Body).toBe("\9")
		expect(records[3].Id).toBe(3)
		expect(records[3].Body).toBe("\7")
		expect(#Fakes.Called("Values.Sent")).toBe(1)
		expect(rt.Stats.Lanes.R.FramesOut).toBe(1)
		expect(session.Rel.Count).toBe(0)
	end)

	it("a value the player holds already is done with, though nothing is written", function()
		local rt, player, session, _, ds = setup()
		local value = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Kind = "Value" })
		Fanout.Fire(rt, Fakes.Member(rt, { Define = ds, GlobalS2C = 3 }), player, 7)
		Stream.AppendRaw(session.Ctrl, buffer.fromstring("\0\10\1"), 0, 3, nil, 0, 0, nil, 0)
		Fakes.Set("Values.Collect", function()
			return 1, { value }
		end)
		Fakes.Set("Values.Encoded", function()
			return nil
		end)
		beat(rt)
		local records = Fakes.Records(Fakes.Fired(rt, "R")[1].Frame, { [3] = 1, [4] = 1 })
		expect({ #records, records[2].Id }).toEqual({ 2, 3 })
		local sent = Fakes.Called("Values.Sent")
		expect({ #sent, sent[1][2] == value, sent[1][3] == player }).toEqual({ 1, true, true })
	end)

	it("folds a run of one member's records into a BATCH after the control records", function()
		local rt, player, session, _, ds = setup()
		local event = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		local other = Fakes.Member(rt, { Define = ds, GlobalS2C = 4 })
		Stream.AppendRaw(session.Ctrl, buffer.fromstring("\0\10\1"), 0, 3, nil, 0, 0, nil, 0)
		for i = 1, 6 do
			Fanout.Fire(rt, event, player, i)
		end
		Fanout.Fire(rt, other, player, 9)
		for i = 7, 8 do
			Fanout.Fire(rt, event, player, i)
		end
		beat(rt)
		local frame = Fakes.Fired(rt, "R")[1].Frame
		expect(Fakes.Hex(frame, 3, 4)).toBe("00 0e 03 06")
		expect(buffer.len(frame)).toBe(3 + 4 + 6 + 2 + 2 + 2)
		local records = Fakes.Records(frame, { [3] = 1, [4] = 1 })
		local got = {}
		for _, rec in records do
			table.insert(got, if rec.Id == 0 then "ctrl" else rec.Id .. ":" .. string.byte(rec.Body))
		end
		expect(got).toEqual({ "ctrl", "3:1", "3:2", "3:3", "3:4", "3:5", "3:6", "4:9", "3:7", "3:8" })
		expect(records[2].Batch).toBe(true)
		expect(records[9].Batch).toBeNil()
	end)

	it("fires unicast R and U before the B and V broadcast frames", function()
		local rt, player, _, _, ds = setup()
		local big = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 1000) })
		local unrel = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Delivery = "Unreliable" })
		local small = Fakes.Member(rt, { Define = ds, GlobalS2C = 5 })
		Fanout.FireAll(rt, big, "snapshot")
		Fanout.FireAll(rt, unrel, 1)
		Fanout.Fire(rt, small, player, 1)
		Fanout.Fire(rt, unrel, player, 2)
		beat(rt)
		expect(lanes(rt)).toBe("R,U,B*,V*")
		expect(rt._Group.Tx.B.Seq).toBe(1)
	end)

	it("stays idle when nothing is dirty", function()
		local rt, player, _, _, ds = setup()
		-- The first Heartbeat always checks for sends as a safeguard.
		beat(rt)
		local before = #rt.Transport.Fired
		for _ = 1, 5 do
			beat(rt)
		end
		expect(#rt.Transport.Fired).toBe(before)
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		Fanout.Fire(rt, ms, player, 1)
		beat(rt)
		expect(#rt.Transport.Fired).toBe(before + 1)
	end)

	it("paces the FIFO by the byte budget and charges actual wire bytes plus 12 B per call", function()
		local rt, player, session, _, ds = setup()
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 8000) })
		Fanout.Fire(rt, ms, player, string.rep("a", 1000))
		Fanout.Fire(rt, ms, player, string.rep("b", 1000))
		session.Bucket.Tokens = 0
		session.Reserve.Tokens = 1200
		session.Reserve.Rate = 0
		session.Bucket.Rate = 0
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		expect(session.Rel.Count).toBe(2)
		expect(session.Rel.Head).toBe(2)
		expect(session.Reserve.Tokens).toBe(1200 - (1003 + 12))
		session.Bucket.Tokens = 5000
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(2)
		expect(session.Rel.Count).toBe(0)
	end)

	it("sheds Low records older than LowMaxAge at the head", function()
		local rt, player, session, _, ds = setup()
		local low = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Priority = "Low" })
		local normal = Fakes.Member(rt, { Define = ds, GlobalS2C = 4 })
		beat(rt)
		Fanout.Fire(rt, low, player, 1)
		Fanout.Fire(rt, normal, player, 2)
		session.Bucket.Tokens = 0
		session.Reserve.Tokens = 0
		session.Bucket.Rate = 0
		session.Reserve.Rate = 0
		for _ = 1, 70 do
			beat(rt)
		end
		session.Bucket.Tokens = 5000
		beat(rt)
		expect(low.Stats._Reasons.LowShed).toBe(1)
		expect(rt.Stats.Security.LowShed).toBe(1)
		local records = Fakes.Records(Fakes.Fired(rt, "R")[1].Frame, { [3] = 1, [4] = 1 })
		expect(#records).toBe(1)
		expect(records[1].Id).toBe(4)
	end)

	local function fragmentsUnicast(burst: number?, chars: number, frameRoom: number): number
		local rt, player, session, _, ds = setup({ Burst = burst })
		local codec = Fakes.Codec("bytes", 65535)
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = codec })
		Fanout.Fire(rt, ms, player, string.rep("z", chars))
		local ref = {}
		session.Rel.Refs[1] = ref
		session.Rel.RefN = 1
		session.Rel.RefCommitted = 1
		session.Rel.RefEnds[1] = 1
		local frames = {}
		for _ = 1, 4 do
			beat(rt)
		end
		for _, call in Fakes.Fired(rt, "R") do
			table.insert(frames, call)
		end
		expect(#frames).toBe(2)
		local first = Fakes.Records(frames[1].Frame, {})
		local last = Fakes.Records(frames[2].Frame, {})
		expect(first[1].Type).toBe(Const.Ctrl.Frag)
		expect(first[1].Flags).toBe(Const.FragFlags.First)
		expect(first[1].Total).toBe(chars + 3)
		expect(last[1].Flags).toBe(Const.FragFlags.Last + Const.FragFlags.Refs)
		expect(last[1].RefCount).toBe(1)
		expect(first[1].Len + last[1].Len).toBe(chars + 3)
		expect(frames[1].Refs.n).toBe(0)
		expect(frames[2].Refs[1]).toBe(ref)
		expect(buffer.len(frames[1].Frame) <= frameRoom).toBe(true)
		return first[1].Len
	end

	it("fragments a record larger than one frame across Heartbeats, refs on the last chunk", function()
		expect(fragmentsUnicast(16384, 30000, 16384 - 6)).toBeLessThan(16384)
		-- In a 64 KB frame, the first chunk can reach 16 KB and need a 3-byte length.
		-- Include all three bytes when checking the fit.
		expect(fragmentsUnicast(nil, 65535, 65536 - 6)).toBeGreaterThan(65536 - 6 - 16)
	end)

	it("sends a record of up to 64 KB whole: one R frame, one B frame", function()
		local rt, player, _, _, ds = setup()
		local codec = Fakes.Codec("bytes", 65535)
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = codec })
		local wide = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Codec = codec })
		Fanout.Fire(rt, ms, player, string.rep("u", 40000))
		Fanout.FireAll(rt, wide, string.rep("b", 40000))
		beat(rt)
		local r, b = Fakes.Fired(rt, "R"), Fakes.Fired(rt, "B")
		expect(#r).toBe(1)
		expect(#b).toBe(1)
		local records = Fakes.Records(r[1].Frame, { [3] = 40002 })
		expect(#records).toBe(1)
		expect(buffer.len(r[1].Frame)).toBe(1 + 40002)
		local _, c = Fakes.ReadVar(b[1].Frame, 0) -- one-byte group-salted wire id
		expect(c).toBe(1)
		-- Bit 7 of the epoch byte marks a single record with no length prefix.
		expect(buffer.len(b[1].Frame)).toBe(1 + 40002)
		expect(Fakes.SealedEpoch[b[1].Frame]).toBe(rt._Group.Epoch + 128)
	end)

	it(
		"seals a lone B record as [id][body] with its refs: a two-byte id moves over lenRefs and the ref count",
		function()
			local rt, _, _, _, ds = setup()
			local ms =
				Fakes.Member(rt, { Define = ds, GlobalS2C = 300, Codec = Fakes.Codec("ref"), Broadcast = "Always" })
			local inst = { "inst" }
			Fanout.FireAll(rt, ms, { Ref = inst, V = 7 })
			beat(rt)
			local b = Fakes.Fired(rt, "B")
			expect(#b).toBe(1)
			local _, c = Fakes.ReadVar(b[1].Frame, 0)
			-- The body follows the two-byte group-salted id directly. There is no
			-- lenRefs or ref count.
			expect(c).toBe(2)
			expect(buffer.len(b[1].Frame)).toBe(3)
			expect(Fakes.Hex(b[1].Frame, 2, 1)).toBe("07")
			expect(Fakes.SealedEpoch[b[1].Frame]).toBe(rt._Group.Epoch + 128)
			expect(b[1].Refs.n).toBe(1)
			expect(b[1].Refs[1]).toBe(inst)
		end
	)

	it("drains a startup record of up to 64 KB whole once the budget has room for it", function()
		local rt, player, session, _, ds = setup()
		session.DrainComplete = false
		session.ReadyFired = false
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 65535) })
		Fanout.Fire(rt, ms, player, string.rep("d", 40000))
		expect(session.Rel.Count).toBe(1)
		session.Bucket.Tokens = 30000
		session.Bucket.Rate = 0
		session.Reserve.Tokens = 0
		session.Reserve.Rate = 0
		beat(rt)
		-- The reserve refill raises the available space from 30 KB to 46 KB, so the
		-- record can wait and leave whole.
		expect(#Fakes.Fired(rt, "R")).toBe(0)
		session.Bucket.Tokens = 100000
		beat(rt)
		local r = Fakes.Fired(rt, "R")
		expect(#r).toBe(1)
		local records = Fakes.Records(r[1].Frame, { [3] = 40002 })
		expect(records[1].Id).toBe(3)
		expect(#records[1].Body).toBe(40002)
		expect(session.DrainComplete).toBe(true)
	end)

	it("fragments a record above 16 KB under broadcast debt instead of waiting for a 64 KB room", function()
		local rt, player, session, _, ds = setup()
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 65535) })
		local small = Fakes.Member(rt, { Define = ds, GlobalS2C = 4 })
		-- With the main bucket at its floor, only the 16 KB reserve can pay for
		-- unicast.
		session.Bucket.Tokens = -65536
		session.Bucket.Rate = 0
		Fanout.Fire(rt, ms, player, string.rep("d", 20000))
		Fanout.Fire(rt, small, player, 1)
		beat(rt)
		local r = Fakes.Fired(rt, "R")
		expect(#r).toBe(1)
		expect(buffer.len(r[1].Frame) < 20000).toBe(true)
		expect(session.Rel.HeadOff > 0).toBe(true)
		local frames = 1
		while session.Rel.Count >= session.Rel.Head and frames < 300 do
			beat(rt)
			frames += 1
		end
		expect(session.Rel.Count < session.Rel.Head).toBe(true)
		-- At 8 KB/s the reserve needs about 0.5 seconds for the last 4 KB.
		expect(frames < 120).toBe(true)
	end)

	it("paces a big B record that fits one frame like FRAG chunks; small records never wait", function()
		local rt, _, session, _, ds = setup()
		local codec = Fakes.Codec("bytes", 65535)
		local big = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = codec })
		local small = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Codec = codec, Broadcast = "Always" })
		session.Bucket.Tokens = -10
		session.Bucket.Rate = 0
		-- Ten 2 KB records total 20 KB but each is below 16 KB. Even in debt the server
		-- can seal one frame straight from the B stream without checking the budget.
		for _ = 1, 10 do
			Fanout.FireAll(rt, small, string.rep("s", 2000))
		end
		local Budget = Fakes.Sched.Budget
		local median = Budget.MedianEstPositive
		local asked = 0
		Budget.MedianEstPositive = function(...)
			asked += 1
			return median(...)
		end
		local ok, err = pcall(beat, rt)
		Budget.MedianEstPositive = median
		assert(ok, err)
		expect(asked).toBe(0)
		local frames = Fakes.Fired(rt, "B")
		expect(#frames).toBe(1)
		expect(buffer.len(frames[1].Frame)).toBe(10 * (1 + 2 + 2002))
		expect(Fakes.SealedEpoch[frames[1].Frame]).toBe(rt._Group.Epoch)
		-- The small record can leave immediately. The 20 KB record exceeds 16 KB and
		-- waits for credit.
		rt.Transport.Fired = {}
		session.Bucket.Tokens = -10
		Fanout.FireAll(rt, small, "x")
		Fanout.FireAll(rt, big, string.rep("q", 20000))
		beat(rt)
		frames = Fakes.Fired(rt, "B")
		expect(#frames).toBe(1)
		expect(buffer.len(frames[1].Frame)).toBe(1 + 3)
		expect(rt.Sched.BStream.Count >= rt.Sched.BStream.Head).toBe(true)
		beat(rt)
		expect(#Fakes.Fired(rt, "B")).toBe(1)
		session.Bucket.Tokens = 100000
		beat(rt)
		frames = Fakes.Fired(rt, "B")
		expect(#frames).toBe(2)
		expect(buffer.len(frames[2].Frame)).toBe(1 + 20002)
		expect(rt.Sched.BStream.Count).toBe(0)
	end)

	it("in debt a big B record leaves while a smaller one waits behind it, one frame a flush", function()
		local rt, _, session, _, ds = setup()
		local codec = Fakes.Codec("bytes", 65535)
		local big = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = codec })
		local small = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Codec = codec, Broadcast = "Always" })
		local bs = rt.Sched.BStream
		session.Bucket.Tokens = -10
		session.Bucket.Rate = 0
		local function flushes(...)
			rt.Transport.Fired = {}
			for _, member in { ... } do
				Fanout.FireAll(rt, member[1], member[2])
			end
			local sizes = {}
			while #sizes < 8 do
				local before = #Fakes.Fired(rt, "B")
				beat(rt)
				local frames = Fakes.Fired(rt, "B")
				if #frames == before then
					break
				end
				local bytes = 0
				for i = before + 1, #frames do
					bytes += buffer.len(frames[i].Frame)
				end
				table.insert(sizes, bytes)
			end
			return sizes
		end
		expect(flushes({ big, string.rep("q", 20000) }, { small, "x" })).toEqual({ (1 + 3 + 20002) + (1 + 1 + 3) })
		expect(bs.Count).toBe(0)
		-- Two 60 KB records need separate flushes. The small record waits one Heartbeat
		-- for space even without a budget delay.
		local a, b = string.rep("a", 60000), string.rep("b", 60000)
		expect(flushes({ big, a }, { big, b }, { small, "y" })).toEqual({ 1 + 60002, (1 + 3 + 60002) + (1 + 1 + 3) })
		expect(bs.Count).toBe(0)
		-- A record larger than one frame leaves one FRAG chunk per flush.
		local sizes = flushes({ big, string.rep("f", 65535) }, { small, "z" })
		expect(#sizes).toBe(2)
		expect(sizes[1] <= 65536 - 6).toBe(true)
		expect(bs.Count).toBe(0)
		-- Only large records ahead of the small one can go with it. The two behind it
		-- still need credit.
		local c = string.rep("c", 20000)
		expect(flushes({ big, c }, { small, "w" }, { big, c }, { big, a })).toEqual({ (1 + 3 + 20002) + (1 + 1 + 3) })
		expect(bs.Count - bs.Head + 1).toBe(2)
	end)

	it("drains the startup FIFO with salted ids, diverts unacked defines, then REKEY and Ready", function()
		local rt, player, session, ps, ds = setup({ Salt = 5 })
		session.DrainComplete = false
		session.ReadyFired = false
		local acked = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		local otherDs = Fakes.Define(rt)
		local unacked = Fakes.Member(rt, { Define = otherDs, GlobalS2C = 4 })
		Fanout.Fire(rt, acked, player, 1)
		Fanout.Fire(rt, unacked, player, 2)
		Fanout.Fire(rt, acked, player, 3)
		rt._Group.Tx.B.Seq = 41
		beat(rt)
		local salted = Fakes.SaltEncode(session.IdsS2C, 3)
		local records = Fakes.Records(Fakes.Fired(rt, "R")[1].Frame, { [salted] = 1 })
		expect(#records).toBe(3)
		expect(records[1].Id).toBe(salted)
		expect(records[1].Body).toBe("\1")
		expect(records[2].Body).toBe("\3")
		expect(records[3].Type).toBe(Const.Ctrl.Rekey)
		expect(records[3].BStart).toBe(41)
		expect(session.DrainComplete).toBe(true)
		expect(session.ReadyFired).toBe(true)
		expect(ps.Holds[otherDs].Records.Count).toBe(1)
		expect(#Fakes.Called("Values.MarkPlayer")).toBe(1)
	end)

	it("isolates a failing player: the others still flush, the broken session is re-handshaked", function()
		local rt = Fakes.Runtime("Server")
		local ds = Fakes.Define(rt)
		local bad, good = Fakes.Player(), Fakes.Player()
		local badSession = Fakes.Session(rt, bad)
		local goodSession = Fakes.Session(rt, good)
		Fakes.Ack(badSession, ds)
		Fakes.Ack(goodSession, ds)
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		Fanout.Fire(rt, ms, bad, 1)
		Fanout.Fire(rt, ms, good, 2)
		Fakes.Set("Frame.Seal", function(_kernels, tx, ...)
			if tx == badSession.TxR then
				error("seal exploded")
			end
			local out = { ... }
			local src, off, len = out[5], out[6], out[7]
			tx.Seq += 1
			local b = buffer.create(len)
			buffer.copy(b, 0, src, off, len)
			return b
		end)
		beat(rt)
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(1)
		expect(fired[1].Player).toBe(good)
		local rehello = Fakes.Called("Server.Rehello")
		expect(#rehello).toBe(1)
		expect(rehello[1][2]).toBe(badSession)
		expect(rehello[1][3]).toBe(Const.Rehello.FlushError)
		expect(Fakes.Called("Log.Once")[1][3]).toBe("FLUSH_ERROR")
		expect(Stream.Depth()).toBe(0)
	end)

	it("sends B frames >= 1 KB only to est players while others are loading", function()
		local rt = Fakes.Runtime("Server")
		local ds = Fakes.Define(rt)
		local est = Fakes.Session(rt, Fakes.Player())
		Fakes.Ack(est, ds)
		Fakes.Session(rt, Fakes.Player(), { State = "Keyx", DrainComplete = false })
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 4000) })
		Fanout.FireAll(rt, ms, string.rep("q", 2000))
		Fanout.FireAll(rt, Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Broadcast = "Always" }), 1)
		beat(rt)
		local b = Fakes.Fired(rt, "B")
		expect(#b).toBe(1)
		expect(b[1].All).toBe(false)
		expect(b[1].Player).toBe(est.Player)
		-- A small frame must still reach everyone.
		rt.Transport.Fired = {}
		Fanout.FireAll(rt, Fakes.Member(rt, { Define = ds, GlobalS2C = 5, Broadcast = "Always" }), 1)
		beat(rt)
		expect(Fakes.Fired(rt, "B")[1].All).toBe(true)
	end)

	it("skips V datagrams (BcastShed) while the median est bucket is in debt", function()
		local rt = Fakes.Runtime("Server")
		local ds = Fakes.Define(rt)
		for _ = 1, 3 do
			local s = Fakes.Session(rt, Fakes.Player())
			Fakes.Ack(s, ds)
			s.Bucket.Tokens = -100
			s.Bucket.Rate = 0
		end
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Delivery = "Unreliable" })
		Fanout.FireAll(rt, ms, 1)
		beat(rt)
		expect(#Fakes.Fired(rt, "V")).toBe(0)
		expect(ms.Stats._Reasons.BcastShed).toBe(1)
		expect(rt.Stats.Security.BcastShed).toBe(1)
	end)

	it("fragments an oversized B record in bRecord framing, paced by the median est bucket", function()
		local rt, _, session, _, ds = setup()
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 65535) })
		Fanout.FireAll(rt, ms, string.rep("s", 65535))
		session.Bucket.Tokens = -10
		session.Bucket.Rate = 0
		beat(rt)
		expect(#Fakes.Fired(rt, "B")).toBe(0)
		session.Bucket.Tokens = 100000
		beat(rt)
		expect(#Fakes.Fired(rt, "B")).toBe(1)
		session.Bucket.Tokens = 100000
		beat(rt)
		local frames = Fakes.Fired(rt, "B")
		expect(#frames).toBe(2)
		local total = 0
		for _, call in frames do
			local f = call.Frame
			-- The epoch, seq8 and tag take 6 bytes outside the payload.
			expect(buffer.len(f) <= 65536 - 6).toBe(true)
			local id, c = Fakes.ReadVar(f, 0)
			expect(id).toBe(0)
			local lenRefs
			lenRefs, c = Fakes.ReadVar(f, c)
			expect(lenRefs % 2).toBe(0)
			expect(buffer.readu8(f, c)).toBe(Const.Ctrl.Frag)
			local flags = buffer.readu8(f, c + 1)
			c += 2
			if bit32.band(flags, Const.FragFlags.First) ~= 0 then
				local whole
				whole, c = Fakes.ReadVar(f, c)
				expect(whole).toBe(65541)
			end
			local len
			len, c = Fakes.ReadVar(f, c)
			expect(c + len).toBe(buffer.len(f))
			total += len
		end
		expect(total).toBe(65541)
		expect(rt.Sched.BStream.Count).toBe(0)
	end)

	it("sends a control-only REHELLO frame to a session that is not Est, once", function()
		local rt, _, session = setup()
		session.State = "Await"
		session.RehelloPending = Const.Rehello.FlushError
		beat(rt)
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(1)
		local records = Fakes.Records(fired[1].Frame, {})
		expect(records[1].Type).toBe(Const.Ctrl.Rehello)
		expect(records[1].Reason).toBe(Const.Rehello.FlushError)
		expect(session.RehelloPending).toBeNil()
		rt.Sched.Dirty = true
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
	end)

	it("keeps flushing a quarantined session", function()
		local rt, player, session, _, ds = setup()
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		session.State = "Quarantined"
		Fanout.Fire(rt, ms, player, 1)
		beat(rt)
		local records = Fakes.Records(Fakes.Fired(rt, "R")[1].Frame, { [3] = 1 })
		expect(records[1].Body).toBe("")
	end)

	it("runs rotation last and clears the broadcast latest slots", function()
		local rt, _, _, _, ds = setup()
		local latest = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Delivery = "Latest" })
		local order = {}
		Fakes.Set("GroupKey.MaybeRotate", function()
			table.insert(order, "rotate")
			return true
		end)
		Fakes.Set("Server.RunJobs", function()
			table.insert(order, "jobs")
		end)
		Fakes.Set("Server.Timers", function()
			table.insert(order, "timers")
		end)
		Fanout.FireAll(rt, latest, 1)
		beat(rt)
		expect(table.concat(order, ",")).toBe("timers,jobs,rotate")
		expect(next(rt.Sched.VLatest)).toBeNil()
		-- The V frame must be sealed and sent before rotation.
		expect(#Fakes.Fired(rt, "V")).toBe(1)
	end)
end)

describe("unreliable and Latest traffic within the byte budget", function()
	-- Count charges on this lane since from. Budget adds 12 bytes per call to the frame
	-- size.
	local function charged(rt, lane, from)
		local total = 0
		for i = (from or 0) + 1, #rt.Transport.Fired do
			local call = rt.Transport.Fired[i]
			if call.Lane == lane then
				total += buffer.len(call.Frame) + 12
			end
		end
		return total
	end

	it("spends at most the tokens the buckets hold on U datagrams; a Latest slot left over goes next", function()
		local rt, player, session, _, ds = setup()
		local units = {}
		for i = 1, 6 do
			units[i] = Fakes.Member(rt, {
				Define = ds,
				GlobalS2C = 10 + i,
				Delivery = "Latest",
				Codec = Fakes.Codec("bytes", 200),
			})
			Fanout.Fire(rt, units[i], player, string.rep("u", 100))
		end
		session.Bucket.Tokens, session.Bucket.Rate = 0, 0
		session.Reserve.Tokens, session.Reserve.Rate = 400, 0
		beat(rt)
		local spent = charged(rt, "U")
		expect(spent > 0).toBe(true)
		expect(spent <= 400).toBe(true)
		expect(session.Bucket.Tokens >= 0).toBe(true)
		local left = Fakes.Sched.Datagram.PendingCount(rt, session.Latest)
		expect(left > 0).toBe(true)
		expect(rt.Stats.Security.DgramShed).toBe(0)
		local mark = #rt.Transport.Fired
		session.Bucket.Tokens = 5000
		beat(rt)
		expect(charged(rt, "U", mark) > 0).toBe(true)
		expect(Fakes.Sched.Datagram.PendingCount(rt, session.Latest)).toBe(0)
	end)

	it("sends V datagrams within the median established player's main tokens; Latest slots wait out a debt", function()
		local rt = Fakes.Runtime("Server")
		local ds = Fakes.Define(rt)
		local sessions = {}
		for i = 1, 3 do
			local s = Fakes.Session(rt, Fakes.Player())
			Fakes.Ack(s, ds)
			s.Bucket.Rate = 0
			s.Bucket.Tokens = ({ -100, -100, 5000 })[i]
			sessions[i] = s
		end
		local latest = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Delivery = "Latest" })
		local plain = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Delivery = "Unreliable" })
		Fanout.FireAll(rt, latest, 7)
		Fanout.FireAll(rt, plain, 1)
		beat(rt)
		expect(#Fakes.Fired(rt, "V")).toBe(0)
		expect(plain.Stats._Reasons.BcastShed).toBe(1)
		expect(latest.Stats._Reasons == nil or latest.Stats._Reasons.BcastShed == nil).toBe(true)
		expect(Fakes.Sched.Datagram.PendingCount(rt, rt.Sched.VLatest)).toBe(1)
		-- Once the median balance turns positive, the waiting slot can leave within
		-- that budget.
		sessions[1].Bucket.Tokens = 30
		sessions[2].Bucket.Tokens = 30
		beat(rt)
		local v = Fakes.Fired(rt, "V")
		expect(#v).toBe(1)
		expect(buffer.len(v[1].Frame) + 12 <= 30).toBe(true)
		expect(Fakes.Sched.Datagram.PendingCount(rt, rt.Sched.VLatest)).toBe(0)
	end)

	it("sends an idle Refresh key again after its Refresh seconds, with no other traffic", function()
		local rt, player, session, _, ds = setup()
		local unit = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Delivery = "Latest" })
		unit.Record.Options.Refresh = 0.5
		Fanout.Fire(rt, unit, player, 9)
		beat(rt)
		expect(#Fakes.Fired(rt, "U")).toBe(1)
		-- Identical bytes within the refresh interval should send nothing.
		Fanout.Fire(rt, unit, player, 9)
		beat(rt)
		expect(#Fakes.Fired(rt, "U")).toBe(1)
		-- Refresh is due after 0.5 seconds. The first 0.1-second sweep after that puts
		-- idle resends 0.5 to 0.6 seconds apart.
		local at = { rt._Clock.T }
		for _ = 1, 150 do
			local before = #Fakes.Fired(rt, "U")
			beat(rt)
			if #Fakes.Fired(rt, "U") > before then
				table.insert(at, rt._Clock.T)
			end
		end
		expect(#at >= 4).toBe(true)
		for i = 2, #at do
			local gap = at[i] - at[i - 1]
			expect(gap >= 0.5 - 1e-9 and gap <= 0.6 + 1 / 60 + 1e-9).toBe(true)
		end
		expect(session.Bucket.Tokens > 0).toBe(true)
	end)
end)

describe("which sessions the walk visits", function()
	-- Start with two ready players and a full walk that finds both sessions steady.
	local function two()
		local rt = Fakes.Runtime("Server")
		local ds = Fakes.Define(rt)
		local a, b = Fakes.Player(), Fakes.Player()
		local sa, sb = Fakes.Session(rt, a), Fakes.Session(rt, b)
		Fakes.Ack(sa, ds)
		Fakes.Ack(sb, ds)
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		local all = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Broadcast = "Always" })
		beat(rt)
		rt.Transport.Fired = {}
		return rt, a, b, sa, sb, ms, all, ds
	end

	-- An unmarked control record reveals whether the flush visits a session whose
	-- writer skipped Flush.MarkDirty.
	local function unmarked(session)
		Stream.AppendRaw(session.Ctrl, buffer.fromstring("\0\10\1"), 0, 3, nil, 0, 0, nil, 0)
	end

	local function players(rt)
		local list = {}
		for _, call in Fakes.Fired(rt, "R") do
			table.insert(list, call.Player)
		end
		return list
	end

	it("visits only the players a send marked; a dirty mark visits every session", function()
		local rt, a, b, _, sb, ms, all = two()
		expect(rt.Sched.Steady).toBe(true)
		unmarked(sb)
		expect(Flush.Pending(rt)).toBe(false)
		Fanout.Fire(rt, ms, a, 1)
		-- SignetTest must keep stepping while a player is marked.
		expect(Flush.Pending(rt)).toBe(true)
		beat(rt)
		expect(players(rt)).toEqual({ a })
		Fanout.FireAll(rt, all, 1)
		beat(rt)
		expect(players(rt)).toEqual({ a })
		expect(sb.Ctrl.Count >= sb.Ctrl.Head).toBe(true)
		Flush.MarkDirty(rt)
		beat(rt)
		expect(players(rt)).toEqual({ a, b })
	end)

	it("an unmarked record still leaves at the 30-frame safety pass", function()
		local rt, _, b, _, sb, _, all = two()
		unmarked(sb)
		local frames = 0
		while #Fakes.Fired(rt, "R") == 0 and frames < 40 do
			Fanout.FireAll(rt, all, frames % 200)
			beat(rt)
			frames += 1
		end
		expect(players(rt)).toEqual({ b })
		expect(frames <= 30).toBe(true)
		expect(frames > 1).toBe(true)
	end)

	it("keeps a keyed session that is not Est and drained marked, and leaves the others unvisited", function()
		local rt, _, _, _, sb, _, all = two()
		local joining = Fakes.Session(rt, Fakes.Player(), { State = "Await", DrainComplete = false })
		Flush.MarkDirty(rt)
		beat(rt)
		expect({ rt.Sched.Steady, rt.Sched.Active[1] == joining }).toEqual({ false, true })
		unmarked(sb)
		Fanout.FireAll(rt, all, 1)
		beat(rt)
		expect(players(rt)).toEqual({})
		expect({ rt.Sched.Steady, #rt.Sched.Active, rt.Sched.Active[1] == joining }).toEqual({ false, 1, true })
		joining.State, joining.DrainComplete = "Est", true
		Fanout.FireAll(rt, all, 1)
		beat(rt)
		expect({ rt.Sched.Steady, #rt.Sched.Active }).toEqual({ true, 0 })
		expect(sb.Ctrl.Count).toBe(1)
	end)

	it("a send made during the walk (a signal handler) marks the next flush", function()
		local rt, a, b, _, sb, ms = two()
		local fire = rt.Transport.FireClient
		local sent = false
		rt.Transport.FireClient = function(lane, player, ...)
			fire(lane, player, ...)
			if not sent and player == a then
				sent = true
				Fanout.Fire(rt, ms, b, 2)
			end
		end
		Fanout.Fire(rt, ms, a, 1)
		beat(rt)
		expect(players(rt)).toEqual({ a })
		expect(sb.Rel.Count).toBe(1)
		expect(table.find(rt.Sched.Active, sb)).never.toBeNil()
		expect(rt.Sched.Hot).toBe(true)
		beat(rt)
		expect(players(rt)).toEqual({ a, b })
		expect(next(rt.Sched.Active)).toBeNil()
	end)

	it("lists a session once however often it is sent to, and a send after its visit lists it again", function()
		local rt, a, _, sa, sb, ms = two()
		for i = 1, 5 do
			Fanout.Fire(rt, ms, a, i)
		end
		expect(#rt.Sched.Active).toBe(1)
		local fire = rt.Transport.FireClient
		local again = false
		rt.Transport.FireClient = function(lane, player, ...)
			fire(lane, player, ...)
			if not again and player == a then
				again = true
				-- The flush clears a's mark before building the frame, so this send
				-- must mark a again.
				Fanout.Fire(rt, ms, a, 9)
			end
		end
		beat(rt)
		expect(players(rt)).toEqual({ a })
		expect(#rt.Sched.Active).toBe(1)
		expect(rt.Sched.Active[1]).toBe(sa)
		expect(sa._Marked).toBe(true)
		beat(rt)
		expect(players(rt)).toEqual({ a, a })
		expect(sb._Marked).never.toBe(true)
		expect(next(rt.Sched.Active)).toBeNil()
	end)

	it("Net.Flush from user code the walk runs walks every session and keeps the marks made after it", function()
		local rt, a, b, sa, sb, ms = two()
		local c = Fakes.Player()
		local sc = Fakes.Session(rt, c)
		Fakes.Ack(sc, ms.Define)
		Flush.MarkDirty(rt)
		beat(rt)
		rt.Transport.Fired = {}
		-- With no main tokens for a's Bulk record, the backlog check fires
		-- Signals.Backlog after a's frame.
		rt.Config.Server.BacklogSoft = 1
		sa.Bucket.Tokens, sa.Bucket.Rate = 0, 0
		Stream.AppendRaw(sa.Bulk, buffer.fromstring("\3\1"), 0, 2, nil, 0, 0, nil, 0)
		local nested = false
		rt.Signals.Backlog:Connect(function(player)
			if not nested and player == a then
				nested = true
				-- Mark c before the nested flush so that flush sends the record.
				Fanout.Fire(rt, ms, c, 1)
				-- Without a parked thread the nested flush runs inside this walk.
				Flush.Now(rt)
				-- Only the next flush can visit b for this send.
				Fanout.Fire(rt, ms, b, 2)
			end
		end)
		Fanout.Fire(rt, ms, a, 1)
		beat(rt)
		expect(players(rt)).toEqual({ a, c })
		expect(rt.Sched.Walking).toBe(false)
		expect(table.find(rt.Sched.Active, sb)).never.toBeNil()
		expect(rt.Sched.Hot).toBe(true)
		beat(rt)
		expect(players(rt)).toEqual({ a, c, b })
	end)

	it("Net.Flush while a frame is being assembled defers to the next flush and leaves that frame alone", function()
		local rt, a, _, _, _, ms = two()
		Fanout.Fire(rt, ms, a, 1)
		local pay = rt.Sched.Pay
		pay.N = 3
		Flush.Now(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(0)
		expect(pay.N).toBe(3)
		expect(rt.Sched.Dirty).toBe(true)
		Stream.Clear(pay)
		beat(rt)
		expect(players(rt)).toEqual({ a })
	end)

	it("a full walk sends a marked player's latest slot and refreshes an idle session's live rate", function()
		local rt, a, _, sa, sb, _, _, ds = two()
		local latest = Fakes.Member(rt, { Define = ds, GlobalS2C = 5, Delivery = "Latest" })
		rt.Config.Server.OutboundBytesPerSecond = 50000
		sb.BacklogBytes = 99
		Fanout.Fire(rt, latest, a, 1)
		Flush.MarkDirty(rt)
		beat(rt)
		local u = Fakes.Fired(rt, "U")
		expect(#u).toBe(1)
		expect(u[1].Player).toBe(a)
		expect(sb.Bucket.Rate).toBe(50000)
		expect(sb.BacklogBytes).toBe(0)
		expect(sa.Bucket.Rate).toBe(50000)
		expect(#Fakes.Fired(rt, "R")).toBe(0)
	end)

	it("a flush reports the bytes Bulk has left, and none once they are out", function()
		local rt, a, _, sa, _, ms = two()
		local heard = {}
		rt.Signals.Backlog:Connect(function(_, bytes)
			table.insert(heard, bytes)
		end)
		rt.Config.Server.BacklogSoft = 1000
		local tokens, rate = sa.Bucket.Tokens, sa.Bucket.Rate
		-- The reserve pays for reliable records while Bulk waits for main tokens.
		sa.Bucket.Tokens, sa.Bucket.Rate = 0, 0
		Stream.AppendRaw(sa.Bulk, buffer.create(3000), 0, 3000, nil, 0, 0, nil, 0)
		Fanout.Fire(rt, ms, a, 1)
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		expect(sa.BacklogBytes).toBe(3000)
		expect(heard).toEqual({ 3000 })
		sa.Bucket.Tokens, sa.Bucket.Rate = tokens, rate
		Fanout.Fire(rt, ms, a, 2)
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(2)
		expect(sa.BacklogBytes).toBe(0)
		expect(heard).toEqual({ 3000 })
	end)

	it("a flush that empties Rel and Bulk gives back the room of a large send two windows later", function()
		local rt, a, _, sa, _, ms = two()
		for _, s in { sa.Rel, sa.Bulk } do
			Stream.AppendRaw(s, buffer.create(20000), 0, 20000, nil, 0, 0, nil, 0)
		end
		local caps = {}
		for i = 1, 3 do
			Fanout.Fire(rt, ms, a, i)
			beat(rt, 11)
			caps[i] = { sa.Rel.N + sa.Bulk.N, sa.Rel.Cap >= 20000, sa.Bulk.Cap >= 20000 }
		end
		expect(caps).toEqual({ { 0, true, true }, { 0, false, false }, { 0, false, false } })
	end)

	it("a full walk takes the full path for a session with a pending value or REHELLO", function()
		local rt, _, b, _, sb, _, _, ds = two()
		local value = Fakes.Member(rt, { Define = ds, GlobalS2C = 7, Kind = "Value" })
		local enc = { Buf = buffer.fromstring("\9"), N = 1 }
		Fakes.Set("Values.AnyDirty", function()
			return #Fakes.Called("Values.Sent") == 0
		end)
		Fakes.Set("Values.Collect", function(_rt, player)
			if player ~= b or #Fakes.Called("Values.Sent") > 0 then
				return 0, {}
			end
			return 1, { value }
		end)
		Fakes.Set("Values.Encoded", function()
			return enc
		end)
		Flush.MarkDirty(rt)
		beat(rt)
		expect(players(rt)).toEqual({ b })
		expect(#Fakes.Called("Values.Sent")).toBe(1)
		sb.State = "Quarantined"
		sb.RehelloPending = Const.Rehello.FlushError
		Flush.MarkDirty(rt)
		beat(rt)
		expect(sb.RehelloPending).toBeNil()
	end)

	it("a player who still loads stays marked, and a send to them wakes the next Heartbeat", function()
		local rt, a, b, _, sb, ms = two()
		sb.DrainComplete = false
		-- Nothing drains until b's next Hello.
		Fakes.PlayerState(rt, b).ExpectRehello = true
		Flush.MarkDirty(rt)
		beat(rt)
		expect(rt.Sched.Active[1]).toBe(sb)
		Fanout.Fire(rt, ms, a, 1)
		beat(rt)
		expect(players(rt)).toEqual({ a })
		expect({ #rt.Sched.Active, rt.Sched.Active[1] == sb, rt.Sched.Hot }).toEqual({ 1, true, false })
		Fanout.Fire(rt, ms, b, 1)
		expect(rt.Sched.Hot).toBe(true)
		rt.Sched.Hot = false
		Fanout.Mark(rt, b, "R") -- a reply
		expect(rt.Sched.Hot).toBe(true)
	end)

	it("forgets the mark of a player who leaves, and a walk skips a session no longer in rt.Sessions", function()
		local rt, a, b, sa, sb, ms = two()
		Fanout.Fire(rt, ms, a, 1)
		Fanout.Fire(rt, ms, b, 1)
		expect(#rt.Sched.Active).toBe(2)
		Fakes.Sched.Hold.PlayerRemoving(rt, a)
		expect(#rt.Sched.Active).toBe(1)
		expect(rt.Sched.Active[1]).toBe(sb)
		expect(sa._Marked).toBe(false)
		rt.Sessions[a] = nil
		-- Closing without Hold.PlayerRemoving leaves a listed session that the flush
		-- must skip.
		rt.Sessions[b] = nil
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(0)
		expect(next(rt.Sched.Active)).toBeNil()
	end)
end)

describe("flush thread and Net.Flush", function()
	it("runs the Heartbeat on the parked thread through Scheduler.Defer", function()
		local rt, player, _, _, ds = setup()
		Flush.Start(rt)
		-- A new flush owner starts a new server frame.
		expect({ Flush.Alive(rt), rt.Heartbeats }).toEqual({ true, 1 })
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		Fanout.Fire(rt, ms, player, 1)
		rt._Heartbeats[1](1 / 60)
		rt._Heartbeats[1](1 / 60)
		expect(#rt._Sched.Deferred).toBe(1)
		expect(#Fakes.Fired(rt, "R")).toBe(0)
		Fakes.RunDeferred(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		-- Count both Heartbeats even though only one flush runs.
		expect({ rt.Frame, rt.Heartbeats }).toEqual({ 1, 3 })
		Flush.Start(rt)
		-- Starting again with a live owner must leave the count alone.
		expect(rt.Heartbeats).toBe(3)
		Flush.Stop(rt)
		expect(Flush.Alive(rt)).toBe(false)
	end)

	it("Net.Flush sends now on the flush thread without timers or jobs", function()
		local rt, player, _, _, ds = setup()
		Flush.Start(rt)
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		Fanout.Fire(rt, ms, player, 1)
		Flush.Now(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		expect(#Fakes.Called("Server.Timers")).toBe(0)
		expect(#Fakes.Called("Server.RunJobs")).toBe(0)
		expect(#Fakes.Called("GroupKey.MaybeRotate")).toBe(0)
		Flush.Stop(rt)
	end)

	it("Start replaces a dead thread", function()
		local rt = setup()
		Flush.Start(rt)
		rt._Heartbeats[1](1 / 60)
		Fakes.RunDeferred(rt)
		local thread, beats = rt.Sched.Thread, rt.Heartbeats
		coroutine.close(thread)
		expect(Flush.Alive(rt)).toBe(false)
		Flush.Start(rt)
		expect(Flush.Alive(rt)).toBe(true)
		expect(rt.Sched.Thread).never.toBe(thread)
		-- Frames received after restart must get a different stamp from the dead
		-- owner's frames.
		expect(rt.Heartbeats).toBe(beats + 1)
		Flush.Stop(rt)
	end)

	it("counts a new owner after Stop too, once Heartbeats have flushed", function()
		local rt = setup()
		Flush.Start(rt)
		rt._Heartbeats[1](1 / 60)
		Fakes.RunDeferred(rt)
		local beats = rt.Heartbeats
		Flush.Stop(rt)
		Flush.Start(rt)
		expect({ rt.Frame, rt.Heartbeats }).toEqual({ 1, beats + 1 })
		Flush.Stop(rt)
	end)
end)

describe("client flush", function()
	local function client()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt)
		local ds = Fakes.Define(rt)
		local ms = Fakes.Member(rt, { Define = ds, Kind = "ToServer", GlobalC2S = 3 })
		return rt, cs, ms
	end

	it("coalesces to 60 Hz at 240 FPS: at most one R frame per slot", function()
		local rt, _, ms = client()
		for _ = 1, 240 do
			Fanout.Fire(rt, ms, nil, 1)
			beat(rt, 1 / 240)
		end
		local frames = #Fakes.Fired(rt, "R")
		expect(frames >= 59 and frames <= 61).toBe(true)
	end)

	it("clamps the accumulator so a long frame releases no burst", function()
		local rt, _, ms = client()
		Fanout.Fire(rt, ms, nil, 1)
		beat(rt, 5)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		expect(rt.Tab[Slot.CREDIT] <= 1 / 60 + 1e-9).toBe(true)
		Fanout.Fire(rt, ms, nil, 1)
		beat(rt, 0)
		Fanout.Fire(rt, ms, nil, 1)
		beat(rt, 0)
		expect(#Fakes.Fired(rt, "R")).toBe(2)
	end)

	it("puts CONFIRM first, then the startup queue, then later records", function()
		local rt, cs, ms = client()
		cs.State = "Hello"
		Fanout.Fire(rt, ms, nil, 1)
		Fanout.Fire(rt, ms, nil, 2)
		cs.State = "Keyed"
		Fanout.Fire(rt, ms, nil, 3)
		Stream.AppendRaw(cs.Ctrl, buffer.fromstring("\0\1confirm!\0"), 0, 11, nil, 0, 0, nil, 0)
		beat(rt, 1 / 60)
		local frame = Fakes.Fired(rt, "R")[1].Frame
		expect(buffer.readu8(frame, 1)).toBe(Const.Ctrl.Confirm)
		expect(Fakes.Hex(frame, 11, 6)).toBe("03 01 03 02 03 03")
		expect(cs.Startup.Count).toBe(0)
	end)

	it("sends at most one U datagram per Heartbeat", function()
		local rt, _, _ = client()
		local unrel = Fakes.Member(
			rt,
			{ Kind = "ToServer", GlobalC2S = 4, Delivery = "Unreliable", Codec = Fakes.Codec("bytes", 900) }
		)
		Fanout.Fire(rt, unrel, nil, string.rep("a", 600))
		Fanout.Fire(rt, unrel, nil, string.rep("b", 600))
		beat(rt, 1 / 60)
		expect(#Fakes.Fired(rt, "U")).toBe(1)
		expect(unrel.Stats._Reasons.DgramShed).toBe(1)
	end)

	it("charges the heap mirror for an RPC reply it sends, as the server charges its decode", function()
		local rt, cs = client()
		local Bucket = Fakes.Modules.Bucket
		local now = rt.Clock.Now()
		cs.Mirror = {
			RBytes = Bucket.New(1e6, 1e6, now),
			UBytes = Bucket.New(1e6, 1e6, now),
			Heap = Bucket.New(0, 100, now), -- no refill to hide a charge
			Events = Bucket.New(1e6, 1e6, now),
		}
		local ask = Fakes.Member(rt, { Name = "Ask", Kind = "CallClient", GlobalS2C = 9 })
		local Dispatch, Rpc = Fakes.Sched.Dispatch, Fakes.Sched.Rpc
		Rpc.Handle(rt, ask, function(request)
			if request == 0 then
				error("refused")
			end
			return request + 1
		end)
		local function serverAsks(corr, arg)
			local s, at = Dispatch.StageCall(rt, ask, nil, corr, 1, nil, 0)
			s[at] = arg
			Dispatch.Run(rt)
		end
		-- An Ok reply carries its member's body and costs the Response.C2S heap charge.
		serverAsks(1, 5)
		expect(cs.Rel.Member[cs.Rel.Count]).toBe(ask)
		beat(rt, 1 / 60)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		expect(cs.Mirror.Heap.Tokens).toBe(100 - ask.Record.Response.C2S.HeapCharge)
		-- An ERROR reply has no body for the server to decode, so the mirror charges
		-- nothing.
		serverAsks(2, 0)
		expect(cs.Rel.Member[cs.Rel.Count]).toBe(nil)
		beat(rt, 1 / 60)
		expect(cs.Mirror.Heap.Tokens).toBe(100 - ask.Record.Response.C2S.HeapCharge)
	end)

	it("Net.Flush on the client waits for the next allowed slot", function()
		local rt, cs, ms = client()
		Fanout.Fire(rt, ms, nil, 1)
		Flush.Now(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(0)
		expect(cs.WantFlush).toBe(true)
		beat(rt, 1 / 60)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
	end)
end)

describe("whole-frame seals", function()
	-- The general drain uses Hold.EmitRecord for single records and Frames.CopyRunMany
	-- for runs of one member. A whole-frame seal bypasses both.
	local Hold, Frames = Fakes.Sched.Hold, require(ReplicatedStorage.Packages.Signet.Sched.Frames)
	local realEmit, realRun = Hold.EmitRecord, Frames.CopyRunMany
	local emits = 0
	JestGlobals.beforeEach(function()
		emits = 0
		Hold.EmitRecord = function(...)
			emits += 1
			return realEmit(...)
		end
		Frames.CopyRunMany = function(...)
			local n, bytes = realRun(...)
			emits += n
			return n, bytes
		end
	end)
	JestGlobals.afterEach(function()
		Hold.EmitRecord, Frames.CopyRunMany = realEmit, realRun
	end)

	local function ref(s, k, value)
		-- Attach one Instance ref to record k as the encoder would.
		s.Refs[s.RefCommitted + 1] = value
		s.RefCommitted += 1
		s.RefN = s.RefCommitted
		for j = k, s.Count do
			s.RefEnds[j] = s.RefCommitted
		end
	end

	it("seals a Ready player's records from Rel: the general drain's bytes, refs, seq and charge", function()
		local rt, player, session, ps, ds = setup()
		local a = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		local b = Fakes.Member(rt, { Define = ds, GlobalS2C = 4 })
		Fanout.Fire(rt, a, player, 1)
		Fanout.Fire(rt, b, player, 2)
		local part = {}
		ref(session.Rel, 2, part)
		Fanout.Fire(rt, a, player, 3)
		session.Bucket.Rate, session.Reserve.Rate = 0, 0
		local tokens = session.Bucket.Tokens
		beat(rt)
		expect(emits).toBe(0)
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(1)
		expect(Fakes.Hex(fired[1].Frame, 0, buffer.len(fired[1].Frame))).toBe("03 01 04 02 03 03")
		expect(fired[1].Refs.n).toBe(1)
		expect(fired[1].Refs[1]).toBe(part)
		expect(session.TxR.Seq).toBe(1)
		expect(session.Rel.Count).toBe(0)
		expect(session.Rel.Refs[1]).toBeNil()
		expect(session.Bucket.Tokens).toBe(tokens - (6 + 12 + Const.Wire.RefReserve))
		expect(rt.Stats.Lanes.R.FramesOut).toBe(1)
		expect(rt.Stats.Lanes.R.BytesOut).toBe(6)
		expect(ps.BytesOut).toBe(6)
		expect(rt.Sched.Carry).toBe(false)
	end)

	it("leaves a run of BATCH length to the general drain (5 of a 1-byte id, 3 of a 2-byte id)", function()
		local rt, player, _, _, ds = setup()
		local one = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		local two = Fakes.Member(rt, { Define = ds, GlobalS2C = 200 }) -- varint c8 01
		for i = 1, 4 do
			Fanout.Fire(rt, one, player, i)
		end
		beat(rt)
		expect(emits).toBe(0)
		expect(Fakes.Hex(Fakes.Fired(rt, "R")[1].Frame, 0, 8)).toBe("03 01 03 02 03 03 03 04")
		for i = 1, 5 do
			Fanout.Fire(rt, one, player, i)
		end
		beat(rt)
		expect(emits).toBe(5)
		expect(Fakes.Hex(Fakes.Fired(rt, "R")[2].Frame, 0, 4)).toBe("00 0e 03 05")
		emits = 0
		for i = 1, 2 do
			Fanout.Fire(rt, two, player, i)
		end
		beat(rt)
		expect(emits).toBe(0)
		expect(Fakes.Hex(Fakes.Fired(rt, "R")[3].Frame, 0, 6)).toBe("c8 01 01 c8 01 02")
		for i = 1, 3 do
			Fanout.Fire(rt, two, player, i)
		end
		beat(rt)
		expect(emits).toBe(3)
		expect(Fakes.Hex(Fakes.Fired(rt, "R")[4].Frame, 0, 5)).toBe("00 0e c8 01 03")
	end)

	it("leaves the frame to the general drain while control, a value, a datagram or stale Low waits", function()
		local rt, player, session, _, ds = setup()
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		Fanout.Fire(rt, ms, player, 1)
		Stream.AppendRaw(session.Ctrl, buffer.fromstring("\0\10\1"), 0, 3, nil, 0, 0, nil, 0)
		beat(rt)
		expect(emits).toBe(1)
		emits = 0
		Fakes.Set("Values.AnyDirty", function()
			return true
		end)
		Fanout.Fire(rt, ms, player, 2)
		beat(rt)
		expect(emits).toBe(1)
		Fakes.Set("Values.AnyDirty", function()
			return false
		end)
		emits = 0
		Fanout.Fire(rt, ms, player, 3)
		Fanout.Fire(rt, Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Delivery = "Unreliable" }), player, 4)
		beat(rt)
		expect(emits).toBe(1)
		expect(#Fakes.Fired(rt, "U")).toBe(1)
		emits = 0
		local low = Fakes.Member(rt, { Define = ds, GlobalS2C = 5, Priority = "Low" })
		Fanout.Fire(rt, low, player, 5)
		Fanout.Fire(rt, ms, player, 6)
		Fakes.Advance(rt, 10)
		emits = 0
		beat(rt)
		-- Shedding the Low record before copying leaves one call.
		expect(emits).toBe(1)
		expect(rt.Stats.Security.LowShed).toBe(1)
		local last = Fakes.Fired(rt, "R")
		expect(Fakes.Hex(last[#last].Frame, 0, 2)).toBe("03 06")
	end)

	it("keeps a record appended while the frame is fired queued for the next frame", function()
		local rt, player, session, _, ds = setup()
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		Fanout.Fire(rt, ms, player, 1)
		local fire = rt.Transport.FireClient
		local again = false
		rt.Transport.FireClient = function(lane, p, ...)
			fire(lane, p, ...)
			if not again then
				again = true
				Fanout.Fire(rt, ms, player, 2)
			end
		end
		beat(rt)
		expect(emits).toBe(0)
		expect(session.Rel.Count - session.Rel.Head + 1).toBe(1)
		expect(rt.Sched.Carry).toBe(true)
		beat(rt)
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(2)
		expect(Fakes.Hex(fired[2].Frame, 0, 2)).toBe("03 02")
		expect(session.Rel.Count).toBe(0)
	end)

	it("seals the client's records from Rel with one heap Take of their summed charges", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt)
		local ds = Fakes.Define(rt)
		local a = Fakes.Member(rt, { Define = ds, Kind = "ToServer", GlobalC2S = 3 })
		local b = Fakes.Member(rt, { Define = ds, Kind = "ToServer", GlobalC2S = 4 })
		local Bucket = Fakes.Modules.Bucket
		local now = rt.Clock.Now()
		cs.Mirror = {
			RBytes = Bucket.New(0, 1e6, now),
			UBytes = Bucket.New(1e6, 1e6, now),
			Heap = Bucket.New(0, 100, now), -- no refill to hide a charge
			Events = Bucket.New(1e6, 1e6, now),
		}
		local charge = a.Record.Payload.C2S.HeapCharge
		Fanout.Fire(rt, a, nil, 1)
		Fanout.Fire(rt, b, nil, 2)
		Fanout.Fire(rt, a, nil, 3)
		beat(rt, 1 / 60)
		expect(emits).toBe(0)
		local fired = Fakes.Fired(rt, "R")
		expect(Fakes.Hex(fired[1].Frame, 0, buffer.len(fired[1].Frame))).toBe("03 01 04 02 03 03")
		expect(cs.Mirror.Heap.Tokens).toBe(100 - 3 * charge)
		expect(cs.Mirror.RBytes.Tokens).toBe(1e6 - math.max(Fakes.Defaults.Caps.MinFrameCharge, 6))
		expect(cs.Rel.Count).toBe(0)
		-- Allow enough heap for only one record. The general drain must leave the other
		-- queued.
		cs.Mirror.Heap.Tokens = charge + 1
		Fanout.Fire(rt, a, nil, 4)
		Fanout.Fire(rt, b, nil, 5)
		beat(rt, 1 / 60)
		expect(emits).toBe(1)
		expect(Fakes.Hex(Fakes.Fired(rt, "R")[2].Frame, 0, 2)).toBe("03 04")
		expect(cs.Mirror.Heap.Tokens).toBe(1)
		expect(cs.Rel.Count - cs.Rel.Head + 1).toBe(1)
	end)

	it("keeps EventsPerFrame: a client frame with more events takes the general drain", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt)
		cs.Limits.EventsPerFrame = 2
		local ds = Fakes.Define(rt)
		local a = Fakes.Member(rt, { Define = ds, Kind = "ToServer", GlobalC2S = 3 })
		local b = Fakes.Member(rt, { Define = ds, Kind = "ToServer", GlobalC2S = 4 })
		Fanout.Fire(rt, a, nil, 1)
		Fanout.Fire(rt, b, nil, 2)
		beat(rt, 1 / 60)
		expect(emits).toBe(0)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		Fanout.Fire(rt, a, nil, 3)
		Fanout.Fire(rt, b, nil, 4)
		Fanout.Fire(rt, a, nil, 5)
		beat(rt, 1 / 60)
		expect(emits).toBe(2)
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(3)
		expect(Fakes.Hex(fired[2].Frame, 0, 4)).toBe("03 03 04 04")
		expect(Fakes.Hex(fired[3].Frame, 0, 2)).toBe("03 05")
		expect(cs.Rel.Count).toBe(0)
		expect(rt.Sched.Carry).toBe(false)
		beat(rt, 1 / 60)
		expect(#Fakes.Fired(rt, "R")).toBe(3)
	end)
end)

describe("a client backlog leaves in several frames of one flush", function()
	local Bucket = Fakes.Modules.Bucket
	local Caps = Fakes.Defaults.Caps

	-- Give the byte, heap and event mirrors spare capacity to isolate the frame mirror.
	local function client(tokens)
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt)
		cs.Limits.EventsPerFrame = 1
		local now = rt.Clock.Now()
		cs.Mirror = {
			RBytes = Bucket.New(1e6, 1e6, now),
			UBytes = Bucket.New(1e6, 1e6, now),
			Heap = Bucket.New(0, 1e6, now),
			Events = Bucket.New(1e6, 1e6, now),
			RFrames = Bucket.New(0, tokens, now),
		}
		local ms = Fakes.Member(rt, { Define = Fakes.Define(rt), Kind = "ToServer", GlobalC2S = 3 })
		return rt, cs, ms
	end

	local function fire(rt, ms, n)
		for i = 1, n do
			Fanout.Fire(rt, ms, nil, i)
		end
	end

	it("seals at most Caps.ClientFramesPerFlush frames a flush, in order; the rest is carried", function()
		local rt, cs, ms = client(1e6)
		fire(rt, ms, 2 * Caps.ClientFramesPerFlush + 3)
		beat(rt)
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(Caps.ClientFramesPerFlush)
		for k, call in fired do
			expect(Fakes.Hex(call.Frame, 0, 2)).toBe(string.format("03 %02x", k))
		end
		expect(cs.Mirror.RFrames.Tokens).toBe(1e6 - Caps.ClientFramesPerFlush)
		expect(rt.Sched.Carry).toBe(true)
		beat(rt)
		beat(rt)
		fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(2 * Caps.ClientFramesPerFlush + 3)
		expect(Fakes.Hex(fired[#fired].Frame, 0, 2)).toBe(string.format("03 %02x", #fired))
		expect(cs.Rel.Count).toBe(0)
	end)

	it("charges every frame to the frame mirror; a frame past the first needs a whole token", function()
		local rt, cs, ms = client(3)
		fire(rt, ms, 10)
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(3) -- three tokens pay for three frames
		expect(cs.Mirror.RFrames.Tokens).toBe(0)
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(4)
		expect(cs.Mirror.RFrames.Tokens).toBe(0)
		cs.Mirror.RFrames.Tokens = 1.5
		beat(rt)
		-- The first frame leaves only 0.5 tokens, too little for a second.
		expect(#Fakes.Fired(rt, "R")).toBe(5)
		expect(cs.Mirror.RFrames.Tokens).toBe(0.5)
		cs.Mirror.RFrames.Tokens = 2
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(7)
		expect(cs.Rel.Count - cs.Rel.Head + 1).toBe(3)
		expect(rt.Sched.Carry).toBe(true)
	end)

	it("stops when a frame seals nothing: the heap mirror refuses the next record", function()
		local rt, cs, ms = client(1e6)
		cs.Mirror.Heap.Tokens = 2 * ms.Record.Payload.C2S.HeapCharge
		fire(rt, ms, 5)
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(2)
		-- The empty third attempt must cost no token.
		expect(cs.Mirror.RFrames.Tokens).toBe(1e6 - 2)
		expect(cs.Rel.Count - cs.Rel.Head + 1).toBe(3)
		expect(rt.Sched.Carry).toBe(true)
	end)

	it("sends one frame a flush without a backlog, and none from an idle flush", function()
		local rt, cs, ms = client(1e6)
		fire(rt, ms, 1)
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		expect(cs.Mirror.RFrames.Tokens).toBe(1e6 - 1)
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		expect(cs.Mirror.RFrames.Tokens).toBe(1e6 - 1)
	end)

	it("sends one frame a flush while FlushHz is above RelFps; extra frames from FlushHz = RelFps", function()
		-- Above RelFps, even the timer's first frames can exhaust a server bucket that
		-- refills at 1.1 x RelFps.
		local rt, cs, ms = client(1e6)
		cs.Limits.FlushHz, cs.Limits.RelFps = 60, 59
		fire(rt, ms, 6)
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		expect(cs.Mirror.RFrames.Tokens).toBe(1e6 - 1)
		expect(rt.Sched.Carry).toBe(true)
		beat(rt)
		expect(#Fakes.Fired(rt, "R")).toBe(2)
		cs.Limits.FlushHz, cs.Limits.RelFps = 30, 30
		beat(rt, 1 / 30)
		expect(#Fakes.Fired(rt, "R")).toBe(6)
		expect(rt.Sched.Carry).toBe(false)
	end)
end)

describe("the client's flush timer after a quiet stretch", function()
	local P = 1 / 60

	local function client()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt)
		local ms = Fakes.Member(rt, { Define = Fakes.Define(rt), Kind = "ToServer", GlobalC2S = 3 })
		return rt, cs, ms
	end

	-- Return the Heartbeat numbers on which the client actually sends.
	local function run(rt, ms, dts, send)
		local out = {}
		for k, dt in dts do
			if send(k) then
				Fanout.Fire(rt, ms, nil, 1)
			end
			local before = #Fakes.Fired(rt, "R")
			beat(rt, dt)
			if #Fakes.Fired(rt, "R") > before then
				table.insert(out, k)
			end
		end
		return out
	end

	local function steady(dt, n)
		local list = table.create(n, dt)
		return list
	end

	-- An always-running timer provides a reference schedule for comparison.
	local function before(dts, send)
		local acc, out, waiting = 0, {}, false
		for k, dt in dts do
			waiting = waiting or send(k)
			acc = math.min(acc + dt, 2 * P)
			if acc + 1e-9 >= P then
				acc = math.max(0, acc - P)
				if waiting then
					table.insert(out, k)
					waiting = false
				end
			end
		end
		return out
	end

	it("a record after a quiet stretch leaves on the next Heartbeat at 240 FPS, at every phase", function()
		for phase = 0, 7 do
			local rt, _, ms = client()
			local at = run(rt, ms, steady(1 / 240, 40), function(k)
				return k == 30 + phase
			end)
			expect(at).toEqual({ 30 + phase })
		end
	end)

	it("a quiet stretch banks three periods, never more: then one frame a period", function()
		local rt, _, ms = client()
		local at = run(rt, ms, steady(1 / 240, 46), function(k)
			return k >= 30
		end)
		expect(at).toEqual({ 30, 31, 32, 33, 37, 41, 45 })
		expect(rt.Tab[Slot.CREDIT] <= P + 1e-9).toBe(true)
	end)

	it("the flush that spends a banked period keeps no credit when the frame mirror is left without a token", function()
		-- The next frame is due a full period later.
		local Bucket = Fakes.Modules.Bucket
		local rt, cs, ms = client()
		local now = rt.Clock.Now()
		cs.Mirror = {
			RBytes = Bucket.New(1e6, 1e6, now),
			UBytes = Bucket.New(1e6, 1e6, now),
			Heap = Bucket.New(0, 1e9, now),
			Events = Bucket.New(1e6, 1e6, now),
			-- An empty bucket with no refill keeps every first frame below one token.
			RFrames = Bucket.New(0, 0, now),
		}
		local at = run(rt, ms, steady(1 / 240, 46), function(k)
			return k >= 30
		end)
		expect(at).toEqual({ 30, 34, 38, 42, 46 })
	end)

	it("keeps the client's frame budget at exactly 120 FPS: the server's frame bucket never runs dry", function()
		-- Compare the client frame mirror with the server bucket after a flood and
		-- periodic bursts.
		local Bucket = Fakes.Modules.Bucket
		local rt, cs, ms = client()
		cs.Limits.EventsPerFrame = 1
		local start = rt.Clock.Now()
		cs.Mirror = {
			RBytes = Bucket.New(1e6, 1e6, start),
			UBytes = Bucket.New(1e6, 1e6, start),
			Heap = Bucket.New(0, 1e9, start),
			Events = Bucket.New(1e6, 1e6, start),
			RFrames = Bucket.New(60, 0.9 * 300, start),
		}
		local server = Bucket.New(60, 300, start, 1.1)
		local sent, lowest = 0, math.huge
		for k = 1, 1800 do
			local n = if k == 10 then 278 elseif k >= 46 and k % 5 == 1 then 3 else 0
			for i = 1, n do
				Fanout.Fire(rt, ms, nil, i)
			end
			beat(rt, 1 / 120)
			local fired = #Fakes.Fired(rt, "R")
			local now = rt.Clock.Now()
			while sent < fired do
				sent += 1
				lowest = math.min(lowest, Bucket.Available(server, now))
				Bucket.Debit(server, 1, now)
			end
		end
		-- With a token available for every frame, none should enter the server backlog.
		expect(lowest >= 1).toBe(true)
		expect(sent <= 270 + 60 * (rt.Clock.Now() - start) + 1).toBe(true)
	end)

	it("keeps the old rule's flushes while a record always waits, hitches and their catch-up included", function()
		-- Every due Heartbeat sends, so no idle credit accumulates. A catch-up flush
		-- after a long frame keeps that Heartbeat's credit.
		local seed = 5
		local dts = {}
		for k = 1, 1200 do
			seed = (seed * 1103515245 + 12345) % 2147483648
			dts[k] = if seed / 2147483648 < 1 / 30 then 0.02 + 0.06 * (seed % 1000) / 1000 else 1 / 240
		end
		local function send()
			return true
		end
		local rt, _, ms = client()
		expect(run(rt, ms, dts, send)).toEqual(before(dts, send))
	end)

	it("a quiet stretch banks its time, in long frames as in short ones: three periods at most", function()
		for _, dts in { { 1.5 * P }, { 5 }, { 1.5 * P, 1.5 * P }, { P, 5, 0.1 }, steady(1 / 240, 12) } do
			local rt, _, ms = client()
			local quiet = 0
			for _, dt in dts do
				beat(rt, dt)
				quiet += dt
			end
			local bank = math.min(quiet, 3 * P)
			-- Apply the cap where the next read would.
			expect(math.min(rt.Tab[Slot.CREDIT], 3 * P)).toBeCloseTo(bank, 9)
			local flushes = (bank + 1e-9) // P
			for _ = 1, 4 do
				Fanout.Fire(rt, ms, nil, 1)
				beat(rt, 0)
			end
			expect(#Fakes.Fired(rt, "R")).toBe(flushes)
			beat(rt, P)
			expect(#Fakes.Fired(rt, "R")).toBe(flushes + 1)
		end
	end)

	it("a 60 FPS client flushes on exactly the Heartbeats it did before", function()
		local seed = 7
		local function nextRandom()
			seed = (seed * 1103515245 + 12345) % 2147483648
			return seed / 2147483648
		end
		for _, density in { 0.1, 0.5, 0.9 } do
			local sends = {}
			for k = 1, 600 do
				sends[k] = nextRandom() < density
			end
			local function send(k)
				return sends[k] == true
			end
			local rt, _, ms = client()
			local dts = steady(1 / 60, 600)
			local at = run(rt, ms, dts, send)
			expect(at).toEqual(before(dts, send))
			expect(#at).toBe(#before(dts, send))
		end
	end)

	it("sustained and intermittent traffic at 240 FPS stays at or under FlushHz frames a second", function()
		-- Double every twenty-fourth frame to model an uneven client clock.
		local seed = 3
		local dts = {}
		for k = 1, 2400 do
			seed = (seed * 1103515245 + 12345) % 2147483648
			dts[k] = if seed / 2147483648 < 1 / 24 then 0.008 else 0.004
		end
		for _, every in { 1, 2, 3, 5 } do
			local rt, _, ms = client()
			local at = run(rt, ms, dts, function(k)
				return k % every == 0
			end)
			-- Start a one-second window at each sending Heartbeat. Each window allows
			-- at most FlushHz frames plus the banked credit.
			local times, t = {}, 0
			for k, dt in dts do
				t += dt
				times[k] = t
			end
			local from = 1
			for i, k in at do
				while times[at[from]] <= times[k] - 1 do
					from += 1
				end
				expect(i - from + 1 <= 63).toBe(true)
			end
		end
	end)

	it("keeps the burst on the next Heartbeat after a quiet stretch", function()
		local Bucket = Fakes.Modules.Bucket
		local rt, cs, ms = client()
		cs.Limits.EventsPerFrame = 1
		local now = rt.Clock.Now()
		cs.Mirror = {
			RBytes = Bucket.New(1e6, 1e6, now),
			UBytes = Bucket.New(1e6, 1e6, now),
			Heap = Bucket.New(0, 1e6, now),
			Events = Bucket.New(1e6, 1e6, now),
			RFrames = Bucket.New(0, 100, now),
		}
		for _ = 1, 30 do
			beat(rt, 1 / 240)
		end
		for i = 1, 5 do
			Fanout.Fire(rt, ms, nil, i)
		end
		beat(rt, 1 / 240)
		expect(#Fakes.Fired(rt, "R")).toBe(5)
		expect(cs.Mirror.RFrames.Tokens).toBe(95)
	end)

	describe("the bank of Caps.ClientFlushBank periods", function()
		local Bucket = Fakes.Modules.Bucket

		-- Start with the requested token balance, capacity and refill rate in frames
		-- per second.
		local function mirrored(tokens, rate, cap)
			local rt, cs, ms = client()
			local now = rt.Clock.Now()
			cs.Mirror = {
				RBytes = Bucket.New(1e6, 1e6, now),
				UBytes = Bucket.New(1e6, 1e6, now),
				Heap = Bucket.New(0, 1e9, now),
				Events = Bucket.New(1e6, 1e6, now),
				RFrames = Bucket.New(rate, cap, now),
			}
			cs.Mirror.RFrames.Tokens = tokens
			return rt, cs, ms
		end

		it("spends the bank only against whole tokens of the frame mirror", function()
			-- Spending the last token before refill lets the third banked period
			-- expire.
			local rt, _, ms = mirrored(2, 0, 270)
			local at = run(rt, ms, steady(1 / 240, 46), function(k)
				return k >= 30
			end)
			expect(at).toEqual({ 30, 31, 35, 39, 43 })
		end)

		it("an uneven stream of FlushHz records a second leaves each record on its own Heartbeat", function()
			-- Vary send times within a server frame so two records can land in one
			-- slot.
			local rt, cs, ms = mirrored(270, 60, 270)
			for _ = 1, 60 do
				beat(rt, 1 / 240)
			end
			local t, k, n, waited, seed = 0, 0, 600, 0, 1
			while k < n do
				seed = (seed * 1103515245 + 12345) % 2147483648
				local dt = 0.004 + 0.0004 * (seed / 2147483648 - 0.5)
				t += dt
				while k < n and (k + 0.5) / 60 + ((k * 0.6180339887498949) % 1 - 0.5) / 60 <= t do
					k += 1
					Fanout.Fire(rt, ms, nil, k % 200)
				end
				beat(rt, dt)
				if cs.Rel.Count >= cs.Rel.Head then
					waited += 1
				end
			end
			expect(waited).toBe(0)
			expect(#Fakes.Fired(rt, "R")).toBe(n)
			expect(Bucket.Available(cs.Mirror.RFrames, rt.Clock.Now()) > 265).toBe(true)
		end)

		it("paces a client with a record always waiting as before while its mirror holds a token", function()
			local seed = 5
			local dts = {}
			for k = 1, 1200 do
				seed = (seed * 1103515245 + 12345) % 2147483648
				dts[k] = if seed / 2147483648 < 1 / 30 then 0.02 + 0.06 * (seed % 1000) / 1000 else 1 / 240
			end
			local function send()
				return true
			end
			local rt, _, ms = mirrored(270, 60, 270)
			expect(run(rt, ms, dts, send)).toEqual(before(dts, send))
		end)

		it("with the mirror spent sends what the mirror refills: a long frame earns no frame over it", function()
			-- A periodic long Heartbeat tests whether the flush can catch up while the
			-- frame budget limits the backlog.
			local rt, cs, ms = mirrored(270, 60, 270)
			cs.Limits.EventsPerFrame = 1
			local start = rt.Clock.Now()
			for k = 1, 2000 do
				for i = 1, 4 do
					Fanout.Fire(rt, ms, nil, i)
				end
				beat(rt, if k % 31 == 0 then 0.033 else 1 / 240)
			end
			local sent, refilled = #Fakes.Fired(rt, "R"), 270 + 60 * (rt.Clock.Now() - start)
			expect(`{sent} frames`).toBe("879 frames")
			expect(sent <= refilled and sent > refilled - 2).toBe(true)
		end)

		it("keeps the client's frame budget: bursts with quiet gaps never run the server's frame bucket dry", function()
			-- Drain the mirror first so only refill can fund later bursts.
			for _, burst in { 60, 300 } do
				for _, fps in { 60, 87, 115, 120, 144, 240 } do
					for _, shape in { { 3, 5 }, { 2, 4 }, { 4, 9 }, { 1, 3 }, { 6, 12 } } do
						local rt, cs, ms = mirrored(0.9 * burst, 60, 0.9 * burst)
						cs.Limits.EventsPerFrame = 1
						local start = rt.Clock.Now()
						local server = Bucket.New(60, burst, start, 1.1)
						local sent, lowest = 0, math.huge
						for k = 1, 10 * fps do
							local n = if k == 10 then burst elseif k >= 46 and k % shape[2] == 1 then shape[1] else 0
							for i = 1, n do
								Fanout.Fire(rt, ms, nil, i % 200)
							end
							beat(rt, 1 / fps)
							local fired = #Fakes.Fired(rt, "R")
							local now = rt.Clock.Now()
							while sent < fired do
								sent += 1
								lowest = math.min(lowest, Bucket.Available(server, now))
								Bucket.Debit(server, 1, now)
							end
						end
						if lowest < 1 or sent > 0.9 * burst + 60 * (rt.Clock.Now() - start) + 3 then
							expect(
								`burst {burst}, {fps} FPS, {shape[1]} every {shape[2]}: lowest {lowest}, sent {sent}`
							).toBe("the server's frame bucket never under a token")
						end
					end
				end
			end
		end)
	end)
end)

describe("the phase-aligned flush and the timer's credit", function()
	-- Advance the clock every Heartbeat to check when FlushClient uses Phase or the
	-- timer. Track the credit each flush needs and spends, the floor with an empty
	-- frame mirror and the PHASE samples, asks and probes each frame produces.
	local Phase = require(ReplicatedStorage.Packages.Signet.Sched.Phase)
	local Bucket = Fakes.Modules.Bucket
	local Caps = Fakes.Defaults.Caps
	local P = 1 / 60

	local function client(state)
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt, { State = state })
		local ms = Fakes.Member(rt, { Define = Fakes.Define(rt), Kind = "ToServer", GlobalC2S = 3 })
		return rt, cs, ms
	end

	-- Model a 60 Hz receive grid where a 3 ms lead reaches the step. By default the
	-- longest known miss falls just short of that lead. The first flush asks to start
	-- the sample rings. Probes wait until the case clears HOLD.
	local function phased(rt, cs, lo)
		local ph = Phase.New(rt.Tab)
		ph[Slot.SAMPLES], ph[Slot.AIM], ph[Slot.LO] = 1, 0.003, lo or 0.003 - Caps.PhaseMissStep
		ph[Slot.GRID], ph[Slot.ANSWERED] = rt.Clock.ServerTime() + 0.0071, rt.Clock.Now()
		ph[Slot.ASKDUE], ph[Slot.HOLD] = true, math.huge
		cs.Phase = ph
		return ph
	end

	local function mirror(rt, frameTokens, frameRate)
		local now = rt.Clock.Now()
		return {
			RBytes = Bucket.New(1e6, 1e6, now),
			UBytes = Bucket.New(1e6, 1e6, now),
			Heap = Bucket.New(0, 1e9, now),
			Events = Bucket.New(1e6, 1e6, now),
			RFrames = Bucket.New(frameRate or 0, frameTokens, now),
		}
	end

	-- Model a measured client with 4.0 ms frames and an 8.0 ms frame in 24. Add a 20 to
	-- 60 ms frame in 150.
	local function pilot(n, seed)
		local dts = table.create(n, 0)
		for k = 1, n do
			seed = (seed * 1103515245 + 12345) % 2147483648
			local r = seed / 2147483648
			dts[k] = if r < 1 / 150 then 0.02 + 0.04 * (seed % 997) / 997 elseif r < 1 / 24 then 0.008 else 0.004
		end
		return dts
	end

	-- Supply PHASE once a second while fresh allows it. Before Heartbeat k, queue
	-- send(k) reliable records through Fakes.Press as a member on the fast path would.
	-- Afterwards check receives k, the reliable frame count and credit before payment.
	-- Return each reliable frame's time and sequence.
	local function run(rt, cs, ms, dts, send, check, fresh)
		local ph = cs.Phase
		local fired = {}
		local lastPhase = rt.Clock.Now()
		local hz = if cs.Limits.FlushHz > 0 then cs.Limits.FlushHz else Caps.ClientFlushHz
		for k, dt in dts do
			for i = 1, send(k) do
				Fakes.Press(rt, ms, i)
			end
			local credit = math.min(rt.Tab[Slot.CREDIT] + dt, math.max(rt.Tab[Slot.CREDIT], 1 / hz) + 1 / hz)
			local before = #Fakes.Fired(rt, "R")
			beat(rt, dt)
			local now = rt.Clock.Now()
			local frames = #Fakes.Fired(rt, "R") - before
			for _ = 1, frames do
				-- The fake seal numbers TxR frames from 1.
				table.insert(fired, { At = now, Seq = #fired + 1 })
			end
			if check then
				check(k, frames, credit)
			end
			if ph ~= nil and now - lastPhase >= 1 and (fresh == nil or fresh(now)) then
				ph[Slot.ANSWERED], lastPhase = now, now
			end
		end
		return fired
	end

	local function aimedAt(ph, seq)
		return ph[Slot.TARGET][seq % 256 + 1]
	end

	-- FlushClient writes PHASE_ASK first, so count leading pairs of 0 and
	-- Ctrl.PhaseAsk.
	local function asksIn(frame)
		local n = 0
		while 2 * n + 2 <= buffer.len(frame) and Fakes.Hex(frame, 2 * n, 2) == "00 12" do
			n += 1
		end
		return n
	end

	-- Simulate a missing remote until the remaining failure count reaches zero.
	local function throwing(rt, throws)
		local fire = rt.Transport.FireServer
		local left = { N = throws }
		rt.Transport.FireServer = function(...)
			if left.N > 0 then
				left.N -= 1
				error("the remote is gone", 0)
			end
			return fire(...)
		end
		return left
	end

	-- Report the first Heartbeat where the runs differ, with both values, or nil if
	-- they agree.
	local function firstDiff(a, b)
		for k = 1, math.max(#a, #b) do
			if a[k] ~= b[k] then
				return `{k}: {tostring(a[k])} vs {tostring(b[k])}`
			end
		end
		return nil
	end

	it("takes a period a flush: at most FlushHz x T + 2.5 flushes in any T seconds, credit never under -P/2", function()
		-- Run 30 seconds with server time advancing 3% fast as GetServerTimeNow
		-- resynchronises. Receive steps come faster than FlushHz, so only credit limits
		-- sends. Most Heartbeats queue a record, including late flushes after long
		-- frames. Sparse stretches use the timer, whose bank phase flushes leave alone.
		local rt, cs, ms = client()
		local t0 = rt.Clock.Now()
		rt.Clock.ServerTime = function()
			return 1000 + t0 + (rt.Clock.Now() - t0) * 1.03
		end
		local ph = phased(rt, cs)
		local flushes, byPhase, aimed = {}, {}, 0
		local dts = pilot(7200, 11)
		run(rt, cs, ms, dts, function(k)
			return if k % 7 == 0 or ((k // 600) % 4 == 3 and k % 12 ~= 0) then 0 else 1
		end, function(k, frames, credit)
			if rt.Tab[Slot.CREDIT] < -P / 2 - 1e-9 then
				expect(`Heartbeat {k} ends with credit {rt.Tab[Slot.CREDIT]}`).toBe(
					`Heartbeat {k} ends with credit >= {-P / 2}`
				)
			end
			if frames > 0 then
				local byAim = aimedAt(ph, cs.TxR.Seq) ~= 0
				table.insert(flushes, rt.Clock.Now())
				table.insert(byPhase, byAim)
				if byAim then
					credit = math.min(credit, 2 * P)
					aimed += 1
				end
				if rt.Tab[Slot.CREDIT] > credit - P + 1e-9 then
					expect(`Heartbeat {k} flushed with {credit} and kept {rt.Tab[Slot.CREDIT]}`).toBe(
						`Heartbeat {k} flushed with {credit} and kept at most {credit - P}`
					)
				end
			end
		end)
		-- Check that most flushes use Phase and some use the timer.
		expect(aimed > 0.8 * #flushes and aimed < #flushes).toBe(true)
		-- Over t_j - t_i seconds, allow 60 x (t_j - t_i) + 2.5 flushes for Phase alone.
		-- With timer flushes, the bank of three periods raises the allowance to 60 x
		-- (t_j - t_i) + 4.5.
		for i = 1, #flushes do
			local most = 2.5
			for j = i + 1, #flushes do
				if not (byPhase[i] and byPhase[j]) then
					most = 4.5
				end
				if j - i + 1 > 60 * (flushes[j] - flushes[i]) + most + 1e-6 then
					expect(`{j - i + 1} flushes in {flushes[j] - flushes[i]} s`).toBe(
						`at most {60 * (flushes[j] - flushes[i]) + most}`
					)
				end
			end
		end
	end)

	it(
		"flushes for nearly every server frame on uneven frames: half a period of credit is enough for the aimed one",
		function()
			-- Uneven frames move the target Heartbeat, often less than a period after
			-- the last flush. An empty mirror leaves no credit to carry over. Waiting a
			-- whole period would miss that server frame.
			local rt, cs, ms = client()
			local ph = phased(rt, cs)
			cs.Mirror = mirror(rt, 0)
			local targets, short = {}, 0
			run(rt, cs, ms, pilot(1200, 3), function()
				return 1
			end, function(_, frames, credit)
				local target = if frames > 0 then aimedAt(ph, cs.TxR.Seq) else 0
				if target ~= 0 and target ~= targets[#targets] then
					table.insert(targets, target)
					if credit < P - 1e-9 then
						short += 1
					end
				end
			end)
			local skipped = 0
			for k = 2, #targets do
				if math.abs(targets[k] - targets[k - 1] - P) > 1e-6 then
					skipped += 1
				end
			end
			-- In 4.9 seconds there are about 290 server frames. Long frames of 20 to 60
			-- ms, one in 150, leave 12 gaps. Count each gap once regardless of how many
			-- frames it spans.
			expect(#targets >= 280 and skipped <= 15).toBe(true)
			expect(short > #targets / 2).toBe(true)
		end
	)

	it("keeps no credit after a phase flush that leaves the frame mirror below a token", function()
		local rt, cs, ms = client()
		local ph = phased(rt, cs)
		-- With no refill, every flush leaves less than a token.
		cs.Mirror = mirror(rt, 0)
		local aimed = 0
		run(rt, cs, ms, pilot(1200, 5), function()
			return 1
		end, function(k, frames)
			if frames > 0 and aimedAt(ph, cs.TxR.Seq) ~= 0 then
				aimed += 1
				if rt.Tab[Slot.CREDIT] > 1e-9 then
					expect(`Heartbeat {k} kept credit {rt.Tab[Slot.CREDIT]}`).toBe(`Heartbeat {k} kept no credit`)
				end
			end
		end)
		expect(aimed > 200).toBe(true)
	end)

	it("keeps the client's frame budget at 120 FPS: the server's frame bucket never runs dry", function()
		-- Repeat the timer case with phase flushes. A flood spends the mirror at RelFps
		-- 60 and 0.9 times a RelFpsBurst of 300. For 15 seconds queue one record per
		-- Heartbeat, one event per frame, against a copy of the server bucket.
		local rt, cs, ms = client()
		cs.Limits.EventsPerFrame = 1
		local ph = phased(rt, cs)
		local start = rt.Clock.Now()
		cs.Mirror = mirror(rt, 0.9 * 300, 60)
		local server = Bucket.New(60, 300, start, 1.1)
		local sent, lowest, aimed = 0, math.huge, 0
		run(rt, cs, ms, table.create(1800, 1 / 120), function(k)
			return if k == 10 then 278 else 1
		end, function()
			local count = #Fakes.Fired(rt, "R")
			local now = rt.Clock.Now()
			while sent < count do
				sent += 1
				lowest = math.min(lowest, Bucket.Available(server, now))
				Bucket.Debit(server, 1, now)
				if aimedAt(ph, sent) ~= 0 then
					aimed += 1
				end
			end
		end)
		expect(aimed > 100).toBe(true)
		-- With a token available for every frame, none should enter the server backlog.
		expect(lowest >= 1).toBe(true)
		expect(sent <= 270 + 60 * (rt.Clock.Now() - start) + 2.5).toBe(true)
	end)

	it("records each frame for the PHASE samples: its aim (0 from the timer), whether it is an extra frame", function()
		local rt, cs, ms = client()
		cs.Limits.EventsPerFrame = 1
		cs.Mirror = mirror(rt, 1000)
		local ph = phased(rt, cs)
		-- Send every 0.1 seconds for one second to use the timer. Then send every
		-- Heartbeat for a second, with three records at Heartbeat 400.
		local fired = run(rt, cs, ms, table.create(480, 1 / 240), function(k)
			return if k <= 240 then (if k % 24 == 0 then 1 else 0) elseif k == 400 then 3 else 1
		end)
		local timer, aimed, extra = 0, 0, 0
		local prevAt = nil
		for _, f in fired do
			local i = f.Seq % 256 + 1
			-- Advancing the fake server clock between reads can change the last bit.
			expect(math.abs(ph[Slot.SENTAT][i] - (f.At + 1000)) < 1e-9).toBe(true)
			local first = f.At ~= prevAt
			prevAt = f.At
			if f.Seq <= 10 then
				-- The timer handles sparse sends, so every frame counts as extra.
				expect(`frame {f.Seq}: {ph[Slot.TARGET][i]} {ph[Slot.EXTRA][i]}`).toBe(`frame {f.Seq}: 0 1`)
				timer += 1
			elseif ph[Slot.TARGET][i] ~= 0 then
				-- Only the first frame of an aimed flush is judged. The rest count as
				-- extra.
				expect(`frame {f.Seq}: {ph[Slot.EXTRA][i]}`).toBe(`frame {f.Seq}: {if first then 0 else 1}`)
				if first then
					aimed += 1
				else
					extra += 1
				end
			else
				expect(`frame {f.Seq}: {ph[Slot.EXTRA][i]}`).toBe(`frame {f.Seq}: 1`)
			end
		end
		expect(timer).toBe(10)
		expect(aimed > 40).toBe(true)
		expect(extra >= 2).toBe(true)
	end)

	it("runs the timer exactly as without a PHASE: FlushHz 120, before Ready, a stale PHASE, 60 FPS", function()
		for _, case in { "FlushHz", "Keyed", "Stale", "Slow" } do
			local runs = {}
			for twin = 1, 2 do
				local rt, cs, ms = client(if case == "Keyed" then "Keyed" else nil)
				if case == "FlushHz" then
					cs.Limits.FlushHz = 120
				end
				if twin == 1 then
					local ph = phased(rt, cs)
					if case == "Stale" then
						ph[Slot.ANSWERED] = rt.Clock.Now() - Caps.PhaseStale
					end
				end
				local out = {}
				run(rt, cs, ms, if case == "Slow" then table.create(1200, 1 / 60) else pilot(1200, 3), function(k)
					return if k % 3 == 0 then 0 else 1
				end, function(k, frames)
					out[k] = `{frames} {string.format("%.9f", rt.Tab[Slot.CREDIT])}`
				end, function()
					return case ~= "Stale"
				end)
				runs[twin] = out
			end
			expect(`{case}: {firstDiff(runs[1], runs[2]) or "same"}`).toBe(`{case}: same`)
		end
	end)

	it("a Heartbeat that ends in its handler leaves the state the full Beat leaves", function()
		-- Give both clients the same sends and Heartbeats. The second checks every
		-- queue and calls Phase.Due each time. Compare phase state, credit, counters,
		-- flush marks and timers after each Heartbeat, including sparse sends, probes,
		-- second frames, mismatched FlushHz, timers due during waits, revocations and
		-- Net.Flush().
		local Wake = Fakes.Sched.Wake
		local kept = { "CREDIT", "TIMER", "DT", "DTMAX", "DTQ", "SLOWED", "WINN", "SOME", "NEW" }
		for name, slot in Slot do
			if slot >= Slot.SAMPLES and slot <= Slot.OWED then
				table.insert(kept, name)
			end
		end
		table.sort(kept)
		local function state(rt, cs, frames)
			local S, T = rt.Sched, rt.Tab
			Fakes.Sched.Tab.CatchUp(rt)
			local parts = {}
			for _, name in kept do
				local value = T[Slot[name]]
				if name == "CREDIT" then
					-- The next Heartbeat discards credit above the bank limit.
					value = math.min(value, 3 * T[Slot.TIMER])
				end
				if type(value) ~= "table" then
					-- Advancing the last server time can differ from a fresh reading in
					-- the last digits.
					table.insert(
						parts,
						`{name}={if type(value) == "number" then string.format("%.9f", value) else value}`
					)
				end
			end
			for i in Const.PhaseCounts do
				local slot = Slot.COUNTS + i - 1
				-- Include the current Heartbeat before the next one adds it.
				table.insert(parts, T[slot] + (if T[Slot.COUNTED] == slot then 1 else 0))
			end
			return `{frames} queued={cs.Rel.Count - cs.Rel.Head + 1} dirty={S.Dirty} want={cs.WantFlush} `
				.. `wake={S.WakeAt} recheck={S.RecheckAt} {table.concat(parts, " ")}`
		end
		-- Report the first Heartbeat where the states differ and which fields disagree.
		local function apart(a, b)
			for k = 1, #a do
				if a[k] ~= b[k] then
					local x, y, out = string.split(a[k], " "), string.split(b[k], " "), {}
					for i, part in x do
						if part ~= y[i] then
							table.insert(out, `{part} vs {y[i]}`)
						end
					end
					return `{k}: {table.concat(out, ", ")}`
				end
			end
			return nil
		end
		local real, beats = Fakes.Runtime("Client").Sched.Beat, {}
		for _, case in
			{ "Stream", "Probes", "FlushHz 120", "FlushHz 30", "FlushHz changes", "Timers", "Revoked", "Flush" }
		do
			local runs = {}
			for twin = 1, 2 do
				local rt, cs, ms = client()
				local ph = phased(rt, cs, 0.001)
				if case == "Probes" then
					cs.Mirror = mirror(rt, 270, 120)
					ph[Slot.AIM], ph[Slot.HOLD] = 0.006, -math.huge
				end
				if case == "FlushHz 120" or case == "FlushHz 30" then
					cs.Limits.FlushHz = if case == "FlushHz 120" then 120 else 30
				end
				local out, woken = {}, 0
				rt.Sched.Beat = function(...)
					woken += 1
					return real(...)
				end
				run(rt, cs, ms, pilot(2400, 11), function(k)
					if case == "FlushHz changes" and k == 700 then
						cs.Limits.FlushHz = 120 -- midway through dense traffic
						-- WELCOME wakes the scheduler when the limit changes.
						Wake.Stir(rt)
					end
					if case == "Timers" and k % 9 == 0 then
						Wake.At(rt, rt.Clock.Now() + 0.005 * (k % 4))
					end
					if case == "Revoked" and k % 37 == 0 then
						Stream.Clear(cs.Rel)
						Wake.MarkDirty(rt)
						rt.Sched.Dirty = false
					end
					local n = if k % 7 == 0 or ((k // 400) % 3 == 2 and k % 12 ~= 0) then 0 else 1
					if case == "Flush" and k % 41 == 0 and n > 0 then
						Flush.Now(rt)
						-- Only the tab marks the twin's new records.
						rt.Sched.Dirty = false
					end
					if twin == 2 then
						rt.Tab[Slot.CALMFRAME], rt.Tab[Slot.QUIET] = 0, 0
					end
					return n
				end, function(k, frames)
					out[k] = state(rt, cs, frames)
				end)
				runs[twin], beats[twin] = out, woken
			end
			expect(`{case}: {apart(runs[1], runs[2]) or "same"}`).toBe(`{case}: same`)
			-- The first client's flush thread should run only for flushes, timers and
			-- occasional waits.
			expect(`{case}: {beats[1]} of {beats[2]}`).toBe(`{case}: {math.min(beats[1], 0.55 * 2400)} of 2400`)
		end
	end)

	it("asks Sched/Phase for the frame time alone once a client stays at one Heartbeat a frame or fewer", function()
		-- A slow client uses the timer without consulting Phase.Due, regardless of
		-- samples. A single 60 ms frame on a fast client leaves the average over the
		-- limit for only two Heartbeats, too briefly to stop Phase.
		local due, calls = Phase.Due, 0
		Phase.Due = function(...)
			calls += 1
			return due(...)
		end
		local counts = {}
		local ok, err = pcall(function()
			for _, fps in { 60, 250 } do
				local rt, cs, ms = client()
				phased(rt, cs)
				rt.Tab[Slot.CREDIT] = 3 * P -- full credit after an idle stretch
				local dts = table.create(500, 1 / fps)
				dts[300] = 0.06
				run(rt, cs, ms, dts, function(k)
					if k == 101 then
						calls = 0
					end
					return 1
				end)
				counts[fps] = calls
			end
		end)
		Phase.Due = due
		if not ok then
			error(err, 0)
		end
		-- A wait tells later Heartbeats when to check again. Expect two or three checks
		-- per server frame, fewer than one per Heartbeat over 400 Heartbeats.
		expect({ counts[60], counts[250] >= 190 and counts[250] <= 340 }).toEqual({ 0, true })
	end)

	it(
		"a flush that asks carries a PHASE_ASK first: a steady stream's once a PhaseEvery, the timer's without a PHASE",
		function()
			local rt, cs, ms = client()
			local ph = phased(rt, cs)
			local start = rt.Clock.Now()
			local asked = {}
			run(rt, cs, ms, pilot(1700, 9), function()
				return 1
			end, function(_, frames)
				local fired = Fakes.Fired(rt, "R")
				for k = #fired - frames + 1, #fired do
					-- The first two bytes are 0 and Ctrl.PhaseAsk.
					if Fakes.Hex(fired[k].Frame, 0, 2) == "00 12" then
						table.insert(asked, { At = rt.Clock.Now() - start, Aimed = aimedAt(ph, k) ~= 0 })
					end
				end
			end, function(now)
				return now - start < 3 -- no PHASE after 3 seconds
			end)
			expect(Const.Ctrl.PhaseAsk).toBe(0x12)
			local steady, timer = 0, 0
			for k, ask in asked do
				if k == 1 then
					-- The first flush asks because phased sets ASKDUE.
					expect(ask.At < 0.1).toBe(true)
				elseif ask.Aimed then
					-- A steady stream asks once per PhaseEvery.
					steady += 1
					expect(timer).toBe(0)
					expect(ask.At - asked[k - 1].At >= Caps.PhaseEvery - 1e-9).toBe(true)
				else
					-- After PhaseStale seconds without PHASE, timer flushes ask a
					-- quarter of a second apart.
					timer += 1
					expect(ask.At - asked[k - 1].At >= 0.25 - 1e-9).toBe(true)
				end
			end
			expect(steady).toBe(4)
			expect(timer >= 8).toBe(true)
		end
	)

	it("a probe is one R frame beside a server frame's flush: no period of the timer's, no datagram", function()
		local rt, cs, ms = client()
		local unrel = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 4, Delivery = "Unreliable" })
		cs.Mirror = mirror(rt, 270, 60)
		-- LO is 2 ms below AIM, leaving room to probe intermediate leads.
		local ph = phased(rt, cs, 0.001)
		ph[Slot.AIM], ph[Slot.HOLD] = 0.006, -math.huge
		local probes, flushes = 0, 0
		run(rt, cs, ms, table.create(500, 1 / 250), function()
			Fanout.Fire(rt, unrel, nil, 1)
			return 1
		end, function(k, frames, credit)
			if frames == 0 then
				return
			end
			local i = cs.TxR.Seq % 256 + 1
			local u = #Fakes.Fired(rt, "U")
			if ph[Slot.EXTRA][i] == 2 then
				probes += 1
				expect(`probe at Heartbeat {k}: {frames} frame, credit {rt.Tab[Slot.CREDIT]}`).toBe(
					`probe at Heartbeat {k}: 1 frame, credit {credit}`
				)
				-- The datagram waits for the next flush.
				expect(u).toBe(flushes)
				expect(Fakes.Hex(Fakes.Fired(rt, "R")[cs.TxR.Seq].Frame, 0, 2)).toBe("00 12")
				expect(
					ph[Slot.TARGET][i] - ph[Slot.SENTAT][i] < 0.006 and ph[Slot.TARGET][i] - ph[Slot.SENTAT][i] > 0.001
				).toBe(true)
			else
				flushes += 1
				expect(u).toBe(flushes)
			end
		end)
		-- With no replies, a probe must wait PROBE_WAIT before another can leave. Each
		-- costs a frame token.
		expect(probes >= 2 and probes <= 4).toBe(true)
		expect(flushes >= 119 and flushes <= 122).toBe(true)
	end)

	it("a probe is one frame however many records wait: the rest go with the next flush", function()
		local rt, cs, ms = client()
		cs.Limits.EventsPerFrame = 1
		cs.Mirror = mirror(rt, 270, 60)
		local ph = phased(rt, cs, 0.001)
		ph[Slot.AIM], ph[Slot.HOLD], ph[Slot.DENS] = 0.006, -math.huge, 4
		Phase.Frame(ph, 1 / 250)
		-- The server step 3 ms after the next Heartbeat already has its flush, so that
		-- Heartbeat can probe it.
		ph[Slot.LASTTARGET] = rt.Clock.ServerTime() + 1 / 250 + 0.003
		-- Count a steady stream through that step.
		ph[Slot.GRID], ph[Slot.WINB] = ph[Slot.LASTTARGET], ph[Slot.LASTTARGET] + P
		for i = 1, 3 do
			Fanout.Fire(rt, ms, nil, i)
		end
		beat(rt, 1 / 250)
		expect(#Fakes.Fired(rt, "R")).toBe(1)
		expect(ph[Slot.EXTRA][cs.TxR.Seq % 256 + 1]).toBe(2)
		expect(cs.Rel.Count - cs.Rel.Head + 1).toBe(2)
		expect(cs.Mirror.RFrames.Tokens).toBe(269)
	end)

	it(
		"an empty Net.Flush() is an idle Heartbeat: no frame, no ask, and its server frame's flush stays free",
		function()
			local rt, cs, ms = client()
			local ph = phased(rt, cs) -- ask due on the first flush
			-- Place the receive step within reach of the next three Heartbeats.
			ph[Slot.GRID] = rt.Clock.ServerTime() + 0.0151
			-- Count a steady stream through the preceding step.
			ph[Slot.DENS], ph[Slot.WINB] = 4, ph[Slot.GRID] - P
			rt.Tab[Slot.CREDIT] = P
			Flush.Now(rt)
			beat(rt, 1 / 250)
			expect({ #Fakes.Fired(rt, "R"), ph[Slot.LASTTARGET], cs.WantFlush, rt.Sched.Dirty }).toEqual({
				0,
				0,
				false,
				false,
			})
			expect(rt.Tab[Slot.CREDIT] > P).toBe(true) -- no credit spent
			-- A record queued on the next Heartbeat should leave on the last Heartbeat
			-- before the cutoff for that step.
			Fanout.Fire(rt, ms, nil, 1)
			for _ = 1, 3 do
				beat(rt, 1 / 250)
			end
			local fired = Fakes.Fired(rt, "R")
			expect(#fired).toBe(1)
			expect({ asksIn(fired[1].Frame), aimedAt(ph, cs.TxR.Seq) }).toEqual({ 1, ph[Slot.GRID] })
		end
	)

	it("is not idle with only a frame kept from a send that threw, or only a control record, to send", function()
		local rt, cs, ms = client()
		local ph = phased(rt, cs)
		ph[Slot.DENS], ph[Slot.WINB] = 4, ph[Slot.GRID]
		throwing(rt, 1)
		Fanout.Fire(rt, ms, nil, 1)
		local threw = false
		for _ = 1, 12 do
			threw = not pcall(beat, rt, 1 / 250) or threw
		end
		expect({ threw, #Fakes.Fired(rt, "R"), cs.Unsent == nil }).toEqual({ true, 1, true })
		Stream.AppendRaw(cs.Ctrl, buffer.fromstring("\0\10\1"), 0, 3, nil, 0, 0, nil, 0)
		Fakes.Sched.Wake.MarkDirty(rt)
		for _ = 1, 12 do
			beat(rt, 1 / 250)
		end
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(2)
		expect(Fakes.Hex(fired[2].Frame, 0, 3)).toBe("00 0a 01")
	end)

	it(
		"an ask leaves alone when the byte mirror holds a frame's charge; records it has no room for carry it",
		function()
			-- With only datagrams queued or held in Latest slots, each ask needs its
			-- own reliable frame to keep the stream aimed.
			for _, delivery in { "Unreliable", "Latest" } do
				local rt, cs = client()
				local unrel = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 4, Delivery = delivery })
				local ph = phased(rt, cs)
				ph[Slot.DENS], ph[Slot.WINB] = 4, ph[Slot.GRID]
				for _ = 1, 30 do
					Fanout.Fire(rt, unrel, nil, 1)
					beat(rt, 1 / 250)
				end
				local fired = Fakes.Fired(rt, "R")
				expect({ delivery, #fired, #Fakes.Fired(rt, "U") >= 6 }).toEqual({ delivery, 1, true })
				expect({ asksIn(fired[1].Frame), buffer.len(fired[1].Frame) }).toEqual({ 1, 2 })
			end
			-- Try one byte below the minimum frame charge, then exactly that charge.
			for _, tokens in { Caps.MinFrameCharge - 1, Caps.MinFrameCharge } do
				local rt, cs = client()
				local unrel = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 4, Delivery = "Unreliable" })
				cs.Mirror = mirror(rt, 270, 60)
				cs.Mirror.RBytes = Bucket.New(0, tokens, rt.Clock.Now())
				local ph = phased(rt, cs)
				ph[Slot.DENS], ph[Slot.WINB] = 4, ph[Slot.GRID]
				for _ = 1, 30 do
					Fanout.Fire(rt, unrel, nil, 1)
					beat(rt, 1 / 250)
				end
				local want = if tokens < Caps.MinFrameCharge then 0 else 1
				expect(`{tokens} B: {#Fakes.Fired(rt, "R")}`).toBe(`{tokens} B: {want}`)
			end
			-- A full-width record leaves no room for an ask. The next record must carry
			-- it.
			local rt1, cs1, ms1 = client()
			local whole = cs1.Limits.MaxRelFrame - 1 - rt1.Profile.TagBytes
			local bytes = Fakes.Member(rt1, { Kind = "ToServer", GlobalC2S = 3, Codec = Fakes.Codec("bytes", whole) })
			cs1.Mirror = mirror(rt1, 270, 60)
			local ph1 = phased(rt1, cs1)
			ph1[Slot.DENS], ph1[Slot.WINB] = 4, ph1[Slot.GRID]
			Fanout.Fire(rt1, bytes, nil, string.rep("a", whole - 3))
			expect(cs1.Rel.N).toBe(whole)
			for _ = 1, 30 do
				beat(rt1, 1 / 250)
			end
			local sent = Fakes.Fired(rt1, "R")
			expect(#sent).toBe(1)
			expect({ buffer.len(sent[1].Frame), asksIn(sent[1].Frame), ph1[Slot.ASKDUE] }).toEqual({ whole, 0, true })
			expect(cs1.Rel.Count < cs1.Rel.Head).toBe(true)
			Fanout.Fire(rt1, ms1, nil, 1)
			for _ = 1, 30 do
				beat(rt1, 1 / 250)
			end
			sent = Fakes.Fired(rt1, "R")
			expect(#sent).toBe(2)
			expect({ asksIn(sent[2].Frame), ph1[Slot.ASKDUE] }).toEqual({ 1, false })
			-- While a reliable record waits for byte credit, even a datagram must not
			-- trigger a frame for the ask alone. The ask stays due until the record can
			-- carry it.
			local rt2, cs2, ms2 = client()
			local unrel2 = Fakes.Member(rt2, { Kind = "ToServer", GlobalC2S = 4, Delivery = "Unreliable" })
			cs2.Mirror = mirror(rt2, 270, 60)
			cs2.Mirror.RBytes = Bucket.New(0, 0, rt2.Clock.Now())
			local ph2 = phased(rt2, cs2)
			ph2[Slot.DENS], ph2[Slot.WINB] = 4, ph2[Slot.GRID]
			Fanout.Fire(rt2, ms2, nil, 1)
			Fanout.Fire(rt2, unrel2, nil, 1)
			for _ = 1, 30 do
				beat(rt2, 1 / 250)
			end
			expect({ #Fakes.Fired(rt2, "R"), #Fakes.Fired(rt2, "U"), ph2[Slot.ASKDUE], ph2[Slot.WROTE] }).toEqual({
				0,
				1,
				true,
				false,
			})
			expect(cs2.Rel.Count - cs2.Rel.Head + 1).toBe(1)
			cs2.Mirror.RBytes = Bucket.New(1e6, 1e6, rt2.Clock.Now())
			for _ = 1, 30 do
				beat(rt2, 1 / 250)
			end
			local carried = Fakes.Fired(rt2, "R")
			expect({ #carried, asksIn(carried[1].Frame), cs2.Rel.Count < cs2.Rel.Head }).toEqual({ 1, 1, true })
		end
	)

	it("an ask takes no frame of its own while a reliable record waits for a refill slower than the asks", function()
		-- At 54 bytes per second an ask alone every 1.2 seconds would spend the credit
		-- needed for a 100-byte record. Even with steady datagrams, the ask must wait
		-- until both fit.
		local rt, cs = client()
		local unrel = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 4, Delivery = "Unreliable" })
		local bytes = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 3, Codec = Fakes.Codec("bytes", 100) })
		cs.Mirror = mirror(rt, 270, 60)
		cs.Mirror.RBytes = Bucket.New(54, 16000, rt.Clock.Now())
		Bucket.Debit(cs.Mirror.RBytes, 16000 - 30, rt.Clock.Now())
		local ph = phased(rt, cs)
		ph[Slot.DENS], ph[Slot.WINB] = 4, ph[Slot.GRID]
		Fanout.Fire(rt, bytes, nil, string.rep("a", 97))
		for _ = 1, 1000 do
			Fanout.Fire(rt, unrel, nil, 1)
			beat(rt, 1 / 250)
		end
		local sent = Fakes.Fired(rt, "R")
		expect(#sent > 0).toBe(true)
		expect({ asksIn(sent[1].Frame), buffer.len(sent[1].Frame), cs.Rel.Count < cs.Rel.Head }).toEqual({
			1,
			102,
			true,
		})
	end)

	-- Give the mirror cap bytes and fill a 60-byte frame with one reliable or control
	-- record. Neither leaves room for an ask.
	local function fullWidth(control: boolean, cap: number)
		local rt, cs = client()
		cs.Limits.MaxRelFrame = 60
		local whole = 60 - 1 - rt.Profile.TagBytes
		local full = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 3, Codec = Fakes.Codec("bytes", whole) })
		cs.Mirror = mirror(rt, 270, 60)
		cs.Mirror.RBytes = Bucket.New(32768, cap, rt.Clock.Now())
		local ph = phased(rt, cs)
		ph[Slot.DENS], ph[Slot.WINB] = 4, ph[Slot.GRID]
		if control then
			Stream.AppendRaw(cs.Ctrl, buffer.fromstring(string.rep("\9", whole)), 0, whole, nil, 0, 0, nil, 0)
			rt.Sched.Dirty = true
		else
			Fanout.Fire(rt, full, nil, string.rep("a", whole - 3))
		end
		for _ = 1, 30 do
			beat(rt, 1 / 250)
		end
		local sent = Fakes.Fired(rt, "R")
		expect(#sent).toBe(1)
		local queued = if control then cs.Ctrl.Count >= cs.Ctrl.Head else cs.Rel.Count >= cs.Rel.Head
		expect({ asksIn(sent[1].Frame), buffer.len(sent[1].Frame), ph[Slot.ASKDUE], queued }).toEqual({
			0,
			whole,
			true,
			false,
		})
	end

	it("an ask takes no frame of its own while a reliable record waits under a frame's charge", function()
		-- A 63-byte mirror cannot pay for an ask alone. The record must leave without
		-- it.
		fullWidth(false, Caps.MinFrameCharge - 1)
	end)

	it("an ask takes no frame of its own while a control record waits under a frame's charge", function()
		fullWidth(true, Caps.MinFrameCharge - 1)
	end)

	it(
		"an ask takes no frame of its own while a control record waits, though the mirror holds a frame's charge",
		function()
			-- The control record leaves first without the ask. With no other work
			-- queued, later Heartbeats stay idle.
			fullWidth(true, Caps.MinFrameCharge)
		end
	)

	it("keeps a trial's ask due while the byte mirror has no room: the record after the refill carries it", function()
		local rt, cs, ms = client()
		local ph = phased(rt, cs)
		ph[Slot.WROTE] = true
		Phase.Sent(ph, 1, rt.Clock.ServerTime() - 0.1, 0, true, false) -- last ask 100 ms ago
		cs.TxR.Seq = 1
		ph[Slot.DENS], ph[Slot.WINB], ph[Slot.TRIALS] = 4, ph[Slot.GRID], 1
		rt.Tab[Slot.CREDIT] = P
		cs.Mirror = mirror(rt, 270, 60)
		cs.Mirror.RBytes = Bucket.New(0, 0, rt.Clock.Now())
		Fanout.Fire(rt, ms, nil, 1)
		for _ = 1, 12 do
			beat(rt, 1 / 250)
		end
		expect({ #Fakes.Fired(rt, "R"), ph[Slot.TRIALS], ph[Slot.ASKDUE] }).toEqual({ 0, 0, true })
		cs.Mirror.RBytes = Bucket.New(1e6, 1e6, rt.Clock.Now())
		for _ = 1, 12 do
			beat(rt, 1 / 250)
		end
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(1)
		expect({ asksIn(fired[1].Frame), cs.Rel.Count < cs.Rel.Head }).toEqual({ 1, true })
	end)

	it("is idle once a second frame sent the backlog a flush carried: nothing stays pending", function()
		local rt, cs, ms = client()
		local ph = phased(rt, cs)
		ph[Slot.GRID] = rt.Clock.ServerTime() + 0.013
		ph[Slot.DENS], ph[Slot.WINB] = 4, ph[Slot.GRID]
		cs.Limits.EventsPerFrame, cs.Limits.RelFps = 1, 3000
		cs.Mirror = mirror(rt, 270, cs.Limits.RelFps)
		rt.Tab[Slot.CREDIT] = P
		for i = 1, Caps.ClientFramesPerFlush + 1 do
			Fanout.Fire(rt, ms, nil, i)
		end
		Flush.Now(rt)
		beat(rt, 1 / 250)
		expect({ cs.Rel.Count - cs.Rel.Head + 1, rt.Sched.Carry }).toEqual({ 1, true })
		beat(rt, 1 / 250)
		expect({ cs.Rel.Count < cs.Rel.Head, ph[Slot.SECONDED] == ph[Slot.GRID] }).toEqual({ true, true })
		beat(rt, 1 / 250)
		expect({ rt.Sched.Carry, Flush.Pending(rt) }).toEqual({ false, false })
	end)

	it("an idle Heartbeat leaves no cutoff behind for records revoked while they waited for it", function()
		local rt, cs = client()
		local ph = phased(rt, cs)
		ph[Slot.DENS], ph[Slot.WINB] = 4, ph[Slot.GRID]
		-- Simulate a Heartbeat whose records have left after waiting for this step's
		-- cutoff.
		ph[Slot.WAITING] = ph[Slot.GRID]
		beat(rt, 1 / 250)
		expect(ph[Slot.WAITING]).toBe(0)
	end)

	it("keeps the ask with the frame whose send threw, once or twice over: one PHASE_ASK a frame", function()
		-- During a trial every flush asks. FlushHz exceeds RelFps, so only one frame
		-- can leave per flush. A failed send keeps the first frame and its ask
		-- together. Writing another ask during retries would put two in a later frame.
		for _, throws in { 1, 2 } do
			local rt, cs, ms = client()
			cs.Limits.RelFps = 30
			local ph = phased(rt, cs)
			-- Keep the stream steady so every flush is aimed and asks.
			ph[Slot.TRIALS], ph[Slot.DENS], ph[Slot.WINB] = 1000, 4, ph[Slot.GRID]
			throwing(rt, throws)
			for _ = 1, 60 do
				Fanout.Fire(rt, ms, nil, 1)
				pcall(beat, rt, 1 / 250)
			end
			local fired = Fakes.Fired(rt, "R")
			expect(#fired >= 10).toBe(true)
			expect(cs.Unsent).toBeNil()
			for seq, call in fired do
				expect(`{throws} throws, frame {seq}: {asksIn(call.Frame)}`).toBe(`{throws} throws, frame {seq}: 1`)
				-- The estimator must identify the frame that carries the ask.
				expect(ph[Slot.ASKED][seq % 256 + 1]).toBe(seq)
			end
			-- Net.Stats().Phase counts each ask once, including the retained frame's
			-- ask when it leaves.
			expect(rt.Tab[Slot.COUNTS - 1 + table.find(Const.PhaseCounts, "Asks")]).toBe(#fired)
		end
	end)

	it("leaves the ask to the next frame when a kept frame goes first", function()
		-- Fail the first send before the trial starts. The retained frame has no ask
		-- and must leave as sealed. With only one frame per flush, a new ask must
		-- neither disappear into that frame nor join the next flush's ask.
		local rt, cs, ms = client()
		cs.Limits.RelFps = 30
		local ph = phased(rt, cs)
		ph[Slot.ASKDUE], ph[Slot.ASKAT], ph[Slot.DENS], ph[Slot.WINB] = false, rt.Clock.ServerTime(), 4, ph[Slot.GRID]
		local fire, thrown = rt.Transport.FireServer, false
		rt.Transport.FireServer = function(...)
			if not thrown then
				thrown = true
				ph[Slot.TRIALS] = 1000
				error("the remote is gone", 0)
			end
			return fire(...)
		end
		for _ = 1, 60 do
			Fanout.Fire(rt, ms, nil, 1)
			pcall(beat, rt, 1 / 250)
		end
		local fired = Fakes.Fired(rt, "R")
		expect(#fired >= 10).toBe(true)
		for seq, call in fired do
			local asks = if seq == 1 then 0 else 1
			expect(`frame {seq}: {asksIn(call.Frame)}`).toBe(`frame {seq}: {asks}`)
			expect(ph[Slot.ASKED][seq % 256 + 1] == seq).toBe(asks == 1)
		end
	end)

	it("a probe whose send threw leaves nothing of a probe: its frame goes first with the next flush", function()
		local rt, cs, ms = client()
		local unrel = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 4, Delivery = "Unreliable" })
		cs.Limits.EventsPerFrame = 1
		cs.Mirror = mirror(rt, 270, 60)
		local ph = phased(rt, cs, 0.001)
		ph[Slot.AIM], ph[Slot.HOLD], ph[Slot.DENS] = 0.006, -math.huge, 4
		Phase.Frame(ph, 1 / 250)
		-- The server step 3 ms after the next Heartbeat already has its flush, so that
		-- Heartbeat can probe it.
		ph[Slot.LASTTARGET] = rt.Clock.ServerTime() + 1 / 250 + 0.003
		ph[Slot.GRID], ph[Slot.WINB] = ph[Slot.LASTTARGET], ph[Slot.LASTTARGET] + P
		throwing(rt, 1)
		for i = 1, 3 do
			Fanout.Fire(rt, ms, nil, i)
		end
		Fanout.Fire(rt, unrel, nil, 1)
		local sent = pcall(beat, rt, 1 / 250)
		expect(sent).toBe(false)
		expect(cs.Unsent).never.toBeNil()
		expect({ ph[Slot.PROBING], #Fakes.Fired(rt, "R"), #Fakes.Fired(rt, "U") }).toEqual({ false, 0, 0 })
		-- The next flush targets the following server frame. Judge the retained frame
		-- first, then send the records behind the probe and the datagram.
		for _ = 1, 10 do
			if #Fakes.Fired(rt, "R") > 0 then
				break
			end
			beat(rt, 1 / 250)
		end
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(3)
		expect(#Fakes.Fired(rt, "U")).toBe(1)
		expect({ asksIn(fired[1].Frame), asksIn(fired[2].Frame), asksIn(fired[3].Frame) }).toEqual({ 1, 0, 0 })
		expect({ ph[Slot.EXTRA][2], ph[Slot.EXTRA][3], ph[Slot.EXTRA][4], ph[Slot.PROBING] }).toEqual({ 0, 1, 1, false })
		expect({ ph[Slot.TARGET][2], ph[Slot.ASKED][2] }).toEqual({ ph[Slot.LASTTARGET], 1 })
		-- The mirror pays for three frames just as in an ordinary flush.
		expect(cs.Mirror.RFrames.Tokens < 268).toBe(true)
	end)

	it("asks in no frame whose seq8 has an ask out, and in the next one instead", function()
		-- Every trial flush asks. Frame 1 gets no PHASE reply. After 255 more frames,
		-- which the mirror allows in half a second, frame 257 reuses its seq8. A reply
		-- could name either frame.
		local rt, cs, ms = client()
		local ph = phased(rt, cs)
		ph[Slot.TRIALS], ph[Slot.DENS], ph[Slot.WINB] = 1000, 4, ph[Slot.GRID]
		local function flush()
			local before = #Fakes.Fired(rt, "R")
			for _ = 1, 20 do
				Fanout.Fire(rt, ms, nil, 1)
				beat(rt, 1 / 250)
				if #Fakes.Fired(rt, "R") > before then
					return
				end
			end
		end
		flush()
		cs.TxR.Seq = 256
		flush()
		flush()
		local fired = Fakes.Fired(rt, "R")
		expect({ asksIn(fired[1].Frame), asksIn(fired[2].Frame), asksIn(fired[3].Frame) }).toEqual({ 1, 0, 1 })
		expect({ ph[Slot.ASKED][2], ph[Slot.ASKED][3], cs.TxR.Seq }).toEqual({ 1, 258, 258 })
	end)

	it("puts the ask first though control records fill the frame: the last of them goes with the next", function()
		-- A 20-byte payload holds the ask and three of the four 5-byte control records.
		local rt, cs = client()
		cs.Limits.MaxRelFrame = 26
		phased(rt, cs)
		for slot = 1, 4 do
			Fakes.Modules.Records.WriteDefineAck(cs.Ctrl, { { Slot = slot, Status = 0 } })
		end
		expect(cs.Ctrl.N).toBe(20)
		rt.Sched.Dirty = true
		beat(rt, P)
		local fired = Fakes.Fired(rt, "R")
		expect(#fired).toBe(2)
		expect({ asksIn(fired[1].Frame), asksIn(fired[2].Frame) }).toEqual({ 1, 0 })
		expect({ buffer.len(fired[1].Frame), buffer.len(fired[2].Frame) }).toEqual({ 17, 5 })
		expect(cs.Ctrl.Count < cs.Ctrl.Head).toBe(true)
	end)

	it("a probe's frame that may not ask is one more frame for its server frame, and no PHASE is awaited", function()
		local rt, cs, ms = client()
		cs.Mirror = mirror(rt, 270, 60)
		local ph = phased(rt, cs, 0.001)
		ph[Slot.AIM], ph[Slot.HOLD], ph[Slot.DENS] = 0.006, -math.huge, 4
		Phase.Frame(ph, 1 / 250)
		ph[Slot.WROTE] = true
		-- Frame 1 asks and gets no PHASE reply.
		Phase.Sent(ph, 1, rt.Clock.ServerTime(), 0, true, false)
		cs.TxR.Seq = 256
		ph[Slot.LASTTARGET] = rt.Clock.ServerTime() + 1 / 250 + 0.003
		ph[Slot.GRID], ph[Slot.WINB] = ph[Slot.LASTTARGET], ph[Slot.LASTTARGET] + P
		Fanout.Fire(rt, ms, nil, 1)
		beat(rt, 1 / 250)
		local fired = Fakes.Fired(rt, "R")
		expect({ #fired, asksIn(fired[1].Frame) }).toEqual({ 1, 0 })
		expect({ ph[Slot.EXTRA][2], ph[Slot.TARGET][2], ph[Slot.ASKED][2], ph[Slot.PROBING] }).toEqual({
			1,
			ph[Slot.LASTTARGET],
			1,
			false,
		})
	end)

	it(
		"a second frame is one R frame beside its server frame's flush: counted extra, no period of the timer's",
		function()
			-- At 250 FPS and 1,250 records per second, one long frame in 25 makes
			-- flushes leave early. Refilling at 120 frames per second keeps the mirror
			-- full, so later records can use a second paid frame for the same receive
			-- step without a datagram. One token short of full must prevent it even
			-- above the probe floor.
			local dts = table.create(750, 1 / 250)
			for k = 25, 750, 25 do
				dts[k] = 2 / 250
			end
			for _, case in { { 120, 270, true }, { 60, 250, false } } do
				local rt, cs, ms = client()
				local unrel = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 4, Delivery = "Unreliable" })
				cs.Mirror = mirror(rt, 270, case[1])
				cs.Mirror.RFrames.Tokens = case[2]
				local ph = phased(rt, cs)
				local seconds, second, datagrams = 0, ph[Slot.SECONDED], 0
				run(rt, cs, ms, dts, function()
					Fanout.Fire(rt, unrel, nil, 1)
					return 5
				end, function(k, frames, credit)
					local u = #Fakes.Fired(rt, "U")
					local before = datagrams
					datagrams = u
					if ph[Slot.SECONDED] == second then
						return
					end
					expect(u).toBe(before)
					second = ph[Slot.SECONDED]
					seconds += 1
					local i = cs.TxR.Seq % 256 + 1
					expect(
						`second at Heartbeat {k}: {frames} frame, credit {rt.Tab[Slot.CREDIT]}, extra {ph[Slot.EXTRA][i]}`
					).toBe(`second at Heartbeat {k}: 1 frame, credit {credit}, extra 1`)
					expect(ph[Slot.TARGET][i]).toBe(ph[Slot.LASTTARGET])
				end)
				expect(`refill {case[1]}: {if case[3] then seconds > 100 else seconds}`).toBe(
					`refill {case[1]}: {if case[3] then true else 0}`
				)
				expect(cs.Rel.Count < cs.Rel.Head).toBe(true)
			end
		end
	)

	it("a second frame is one frame, and one that carries the PHASE_ASK is no probe", function()
		local rt, cs, ms = client()
		cs.Limits.EventsPerFrame = 1
		cs.Mirror = mirror(rt, 270, 60)
		local ph = phased(rt, cs) -- ask due on the first flush
		ph[Slot.DENS] = 4
		Phase.Frame(ph, 1 / 250)
		-- The server step 1 ms past the next Heartbeat's cutoff already has its flush.
		-- The following Heartbeat would miss it.
		ph[Slot.LASTTARGET] = rt.Clock.ServerTime() + 1 / 250 + 0.004
		ph[Slot.FLUSHING], ph[Slot.GRID], ph[Slot.WINB] =
			ph[Slot.LASTTARGET], ph[Slot.LASTTARGET], ph[Slot.LASTTARGET] + P
		for i = 1, 3 do
			Fanout.Fire(rt, ms, nil, i)
		end
		beat(rt, 1 / 250)
		local fired = Fakes.Fired(rt, "R")
		expect({ #fired, asksIn(fired[1].Frame), ph[Slot.SECONDED] }).toEqual({ 1, 1, ph[Slot.LASTTARGET] })
		expect(cs.Rel.Count - cs.Rel.Head + 1).toBe(2) -- two records left for the next flush
		expect({ ph[Slot.EXTRA][2], ph[Slot.TARGET][2], ph[Slot.ASKED][2], ph[Slot.PROBING] }).toEqual({
			1,
			ph[Slot.LASTTARGET],
			1,
			false,
		})
	end)

	-- Queue three records at one per frame. Give the 270-frame mirror a fixed balance
	-- without refill and stop at the Heartbeat that can send a second frame.
	local function secondDue(tokens)
		local rt, cs, ms = client()
		cs.Limits.EventsPerFrame = 1
		cs.Mirror = mirror(rt, 270, 0)
		cs.Mirror.RFrames.Tokens = tokens
		local ph = phased(rt, cs)
		ph[Slot.DENS] = 4
		Phase.Frame(ph, 1 / 250)
		ph[Slot.LASTTARGET] = rt.Clock.ServerTime() + 1 / 250 + 0.004
		ph[Slot.FLUSHING], ph[Slot.GRID], ph[Slot.WINB] =
			ph[Slot.LASTTARGET], ph[Slot.LASTTARGET], ph[Slot.LASTTARGET] + P
		for i = 1, 3 do
			Fanout.Fire(rt, ms, nil, i)
		end
		return rt, cs
	end

	it("sends a second frame only while the frame mirror is within one token of full", function()
		for _, case in { { 269, 1 }, { 268.99, 0 } } do
			local rt = secondDue(case[1])
			beat(rt, 1 / 250)
			expect(`{case[1]} tokens: {#Fakes.Fired(rt, "R")} frames`).toBe(`{case[1]} tokens: {case[2]} frames`)
		end
	end)

	it("a second frame is not the flush Net.Flush() asked for: the rest leaves on the next Heartbeat", function()
		local rt, cs = secondDue(270)
		cs.WantFlush, rt.Tab[Slot.CREDIT] = true, P
		beat(rt, 1 / 250)
		expect({ #Fakes.Fired(rt, "R"), cs.WantFlush }).toEqual({ 1, true })
		-- Aim at the next server frame a dozen Heartbeats before the last chance to
		-- reach it.
		beat(rt, 1 / 250)
		expect({ #Fakes.Fired(rt, "R"), cs.WantFlush, cs.Rel.Count < cs.Rel.Head }).toEqual({ 3, false, true })
	end)

	it("sends no probe while the frame mirror holds less than 90 % of its capacity (PhaseProbeFloor)", function()
		-- The floor is 243 of 270 tokens. With one frame spent per refill, 241 stays
		-- below it and 246 stays above.
		for _, case in { { 241, false }, { 246, true } } do
			local rt, cs, ms = client()
			cs.Mirror = mirror(rt, 270, 60)
			cs.Mirror.RFrames.Tokens = case[1]
			local ph = phased(rt, cs, 0.001)
			ph[Slot.AIM], ph[Slot.HOLD] = 0.006, -math.huge
			local probes = 0
			run(rt, cs, ms, table.create(500, 1 / 250), function()
				return 1
			end, function(_, frames)
				if frames > 0 and ph[Slot.EXTRA][cs.TxR.Seq % 256 + 1] == 2 then
					probes += 1
				end
			end)
			expect(`{case[1]} tokens: {probes > 0}`).toBe(`{case[1]} tokens: {case[2]}`)
		end
	end)

	it("hands a steady stream back to the timer PhaseStale seconds after the last PHASE", function()
		local rt, cs, ms = client()
		local ph = phased(rt, cs)
		local start = rt.Clock.Now()
		local fresh, aimed, stale, aimedStale = 0, 0, 0, 0
		run(rt, cs, ms, pilot(1700, 9), function()
			return 1
		end, function(_, frames)
			for seq = cs.TxR.Seq - frames + 1, cs.TxR.Seq do
				local target = aimedAt(ph, seq)
				if rt.Clock.Now() - ph[Slot.ANSWERED] < Caps.PhaseStale then
					fresh += 1
					aimed += if target ~= 0 then 1 else 0
				else
					stale += 1
					aimedStale += if target ~= 0 then 1 else 0
				end
			end
		end, function(now)
			return now - start < 2 -- no PHASE after 2 seconds
		end)
		expect(fresh > 100 and aimed > 0.8 * fresh).toBe(true)
		expect(stale > 100).toBe(true)
		expect(aimedStale).toBe(0)
	end)

	-- Read Net.Stats().Phase counters by their Const.PhaseCounts indices.
	local function counts(rt)
		local out = {}
		for i, name in Const.PhaseCounts do
			local slot = Slot.COUNTS + i - 1
			-- Include this Heartbeat before the next one counts it.
			out[name] = rt.Tab[slot] + (if rt.Tab[Slot.COUNTED] == slot then 1 else 0)
		end
		return out
	end
	local BEATS = { "Idle", "Wait", "Flush", "Late", "Probe", "Second", "Sparse", "Stale", "Slow" }

	it("counts each Heartbeat once in Net.Stats().Phase, as its decision and its frames say, and each ask", function()
		-- Mix late flushes after long frames with sparse stretches, probes with LO
		-- below AIM and second frames funded at 120 per second. Stop PHASE after 16
		-- seconds so samples go stale, then run 300 slow Heartbeats at 60 FPS. A busy
		-- Heartbeat that skips Phase.Due relies on its earlier QUIET deadline.
		local rt, cs, ms = client()
		cs.Mirror = mirror(rt, 270, 120)
		local ph = phased(rt, cs, 0.001)
		ph[Slot.AIM], ph[Slot.HOLD] = 0.006, -math.huge
		local due, decided, pending = Phase.Due, nil, nil
		Phase.Due = function(...)
			decided = due(...)
			return decided
		end
		-- Classify each decision by the frames it sends. Only the first aimed frame is
		-- judged. Timer and late flushes are unaimed. A probe asks, while a second
		-- frame shares a server step with its flush.
		local SENT = {
			Idle = { none = true },
			Wait = { none = true },
			Flush = { aimed = true },
			Late = { unaimed = true },
			Probe = { probe = true },
			Second = { beside = true },
			Sparse = { none = true, unaimed = true },
			Stale = { none = true, unaimed = true },
			Slow = { none = true, unaimed = true },
		}
		local dts = pilot(4800, 5)
		for k = 4801, 5100 do
			dts[k] = 1 / 60
		end
		local start = rt.Clock.Now()
		local before, asks = counts(rt), 0
		local ok, err = pcall(run, rt, cs, ms, dts, function(k)
			decided = nil
			local n = if k % 7 == 0 or ((k // 600) % 4 == 3 and k % 12 ~= 0) then 0 else 1
			pending = n > 0 or cs.Rel.Count >= cs.Rel.Head or cs.Ctrl.Count >= cs.Ctrl.Head
			return n
		end, function(k, frames)
			local want = if ph[Slot.SLOWED] >= 64
				then "Slow"
				elseif not pending then "Idle"
				else Const.PhaseCounts[(decided or Phase.WAIT) + 1]
			local first = cs.TxR.Seq - frames + 1
			local i = first % 256 + 1
			local sent = if frames == 0
				then "none"
				elseif ph[Slot.TARGET][i] == 0 then "unaimed"
				elseif ph[Slot.EXTRA][i] == 0 then "aimed"
				elseif ph[Slot.EXTRA][i] == 2 then "probe"
				else "beside"
			local asked = 0
			for seq = first, cs.TxR.Seq do
				asked += if asksIn(Fakes.Fired(rt, "R")[seq].Frame) > 0 then 1 else 0
			end
			asks += asked
			local now = counts(rt)
			local rose = {}
			for _, name in BEATS do
				if now[name] ~= before[name] then
					table.insert(rose, `{name} +{now[name] - before[name]}`)
				end
			end
			-- No ask gets a reply here. A probe whose seq8 already has an outstanding
			-- ask can only send an extra frame.
			local fits = SENT[want][sent] or (want == "Probe" and sent == "beside" and asked == 0)
			local line = `Heartbeat {k}: {table.concat(rose, ", ")}, sent {sent}, asks +{now.Asks - before.Asks}`
			if line ~= `Heartbeat {k}: {want} +1, sent {sent}, asks +{asked}` or not fits then
				expect(line).toBe(`Heartbeat {k}: {want} +1, sent {next(SENT[want])}, asks +{asked}`)
			end
			before = now
		end, function(now)
			return now - start < 16
		end)
		Phase.Due = due
		if not ok then
			error(err, 0)
		end
		-- All nine decisions must occur, exactly one per Heartbeat. With no PHASE
		-- replies there are no answers or misses.
		local total, sum, none = counts(rt), 0, {}
		for _, name in BEATS do
			sum += total[name]
			if total[name] == 0 then
				table.insert(none, name)
			end
		end
		expect(table.concat(none, ", ")).toBe("")
		expect(sum).toBe(#dts)
		expect({ total.Asks, total.Answers, total.Misses }).toEqual({ asks, 0, 0 })
	end)

	it("counts the timer's Heartbeats apart: Slow (60 FPS, FlushHz 120, before Ready), Stale and Sparse", function()
		-- Send every Heartbeat or at the chosen interval. At 60 FPS long frames count
		-- as stale until the client becomes slow on Heartbeat 64. At 90 FPS it stays
		-- fast. FlushHz 120 or Keyed makes every Heartbeat slow, even idle ones.
		local function counted(case, fps, beats, every)
			local rt, cs, ms = client(if case == "Keyed" then "Keyed" else nil)
			if case == "FlushHz" then
				cs.Limits.FlushHz = 120
			end
			local ph = phased(rt, cs)
			if case == "Stale" then
				ph[Slot.ANSWERED] = rt.Clock.Now() - Caps.PhaseStale
			end
			local function send(k)
				return if k % every == 0 then 1 else 0
			end
			local function fresh()
				return case ~= "Stale"
			end
			run(rt, cs, ms, table.create(beats, 1 / fps), send, nil, fresh)
			local out = {}
			for name, n in counts(rt) do
				if n ~= 0 then
					table.insert(out, `{name} {n}`)
				end
			end
			table.sort(out)
			return `{case}: {table.concat(out, ", ")}`
		end
		-- The first flush asks.
		expect(counted("60 FPS", 60, 500, 1)).toBe("60 FPS: Asks 1, Slow 437, Stale 63")
		local at90 = counted("90 FPS", 90, 500, 1)
		expect({ string.find(at90, "Slow") == nil, string.find(at90, "Flush %d") ~= nil }).toEqual({ true, true })
		expect(counted("FlushHz", 240, 240, 2)).toBe("FlushHz: Asks 1, Slow 240")
		expect(counted("Keyed", 240, 240, 2)).toBe("Keyed: Asks 1, Slow 240")
		-- At one record in 8 or 24 Heartbeats the timer can pay immediately. All other
		-- Heartbeats are idle.
		expect(counted("Stale", 240, 240, 8)).toBe("Stale: Asks 1, Idle 210, Stale 30")
		expect(counted("Sparse", 240, 240, 24)).toBe("Sparse: Asks 1, Idle 230, Sparse 10")
	end)

	it("counts nothing without a PHASE state, and keeps Wait to Stale at Phase.Due's code + 1", function()
		local rt, cs, ms = client()
		run(rt, cs, ms, table.create(240, 1 / 240), function(k)
			return if k % 2 == 0 then 1 else 0
		end)
		expect(#Fakes.Fired(rt, "R") > 0).toBe(true)
		for name, n in counts(rt) do
			expect(`{name} {n}`).toBe(`{name} 0`)
		end
		local names = {}
		for _, name in { "WAIT", "FLUSH", "SPARSE", "PROBE", "SECOND", "LATE", "STALE" } do
			table.insert(names, string.upper(Const.PhaseCounts[Phase[name] + 1]) == name)
		end
		expect(names).toEqual({ true, true, true, true, true, true, true })
	end)

	it("counts an ask once its frame has left: not when its send threw, not for a frame whose seal threw", function()
		-- A failed send keeps the sealed frame and its ask. Count the ask only when the
		-- frame leaves.
		local rt, cs, ms = client()
		local ph = phased(rt, cs)
		ph[Slot.DENS], ph[Slot.WINB] = 4, ph[Slot.GRID]
		cs.WantFlush, rt.Tab[Slot.CREDIT] = true, P
		Fanout.Fire(rt, ms, nil, 1)
		throwing(rt, 1)
		expect((pcall(beat, rt, 1 / 250))).toBe(false)
		expect(cs.Unsent).never.toBeNil()
		expect(counts(rt).Asks).toBe(0)
		for _ = 1, 30 do
			beat(rt, 1 / 250)
		end
		local sent = Fakes.Fired(rt, "R")
		expect({ #sent, asksIn(sent[1].Frame), counts(rt).Asks }).toEqual({ 1, 1, 1 })
		-- A failed seal leaves the ask due. A control record that fills a frame must
		-- then leave without it.
		rt, cs, ms = client()
		cs.Limits.MaxRelFrame = 60
		local whole = 60 - 1 - rt.Profile.TagBytes
		cs.Mirror = mirror(rt, 270, 60)
		ph = phased(rt, cs)
		ph[Slot.DENS], ph[Slot.WINB] = 4, ph[Slot.GRID]
		cs.WantFlush, rt.Tab[Slot.CREDIT] = true, P
		Fanout.Fire(rt, ms, nil, 1)
		Fakes.Set("Frame.Seal", function()
			error("the seal failed", 0)
		end)
		local ok, err = pcall(beat, rt, 1 / 250)
		Fakes.Set("Frame.Seal", nil)
		expect({ ok, err, ph[Slot.WROTE], ph[Slot.ASKDUE] }).toEqual({ false, "the seal failed", false, true })
		Stream.AppendRaw(cs.Ctrl, buffer.fromstring(string.rep("\9", whole)), 0, whole, nil, 0, 0, nil, 0)
		rt.Sched.Dirty = true
		for _ = 1, 30 do
			beat(rt, 1 / 250)
		end
		sent = Fakes.Fired(rt, "R")
		expect({ #sent, buffer.len(sent[1].Frame), asksIn(sent[1].Frame) }).toEqual({ 1, whole, 0 })
		expect({ counts(rt).Asks, ph[Slot.ASKDUE] }).toEqual({ 0, true })
	end)
end)

describe("broadcast frames and loading players", function()
	it("a player whose flush fails starts loading: a big B frame then goes to est players only", function()
		local rt = Fakes.Runtime("Server")
		local ds = Fakes.Define(rt)
		local good, bad = Fakes.Session(rt, Fakes.Player()), Fakes.Session(rt, Fakes.Player())
		Fakes.Ack(good, ds)
		Fakes.Ack(bad, ds)
		local big = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 4000) })
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 4 })
		Fanout.FireAll(rt, big, string.rep("q", 2000))
		Fanout.Fire(rt, ms, bad.Player, 1)
		bad.Rel.Ends[bad.Rel.Count] = 1e9
		Fakes.Set("Server.Rehello", function(_rt, session)
			session.State = "Keyx"
		end)
		beat(rt)
		expect(bad.State).toBe("Keyx")
		local frames = Fakes.Fired(rt, "B")
		expect(#frames).toBe(1)
		expect(frames[1].All).toBe(false)
		expect(frames[1].Player).toBe(good.Player)
	end)

	it("a player unquarantined during the walk (a Ready handler) loads: a big B frame skips it", function()
		local rt = Fakes.Runtime("Server")
		local ds = Fakes.Define(rt)
		local good, q = Fakes.Session(rt, Fakes.Player()), Fakes.Session(rt, Fakes.Player())
		Fakes.Ack(good, ds)
		Fakes.Ack(q, ds)
		q.State = "Quarantined"
		local big = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 4000) })
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 4 })
		Fanout.FireAll(rt, big, string.rep("q", 2000))
		Fanout.Fire(rt, ms, good.Player, 1)
		local fire = rt.Transport.FireClient
		rt.Transport.FireClient = function(lane, p, ...)
			fire(lane, p, ...)
			if lane == "R" and q.State == "Quarantined" then
				Fakes.Modules.Server.Unquarantine(rt, q)
			end
		end
		beat(rt)
		expect(q.State).never.toBe("Quarantined")
		local frames = Fakes.Fired(rt, "B")
		expect(#frames).toBe(1)
		expect(frames[1].All).toBe(false)
		expect(frames[1].Player).toBe(good.Player)
	end)
end)
