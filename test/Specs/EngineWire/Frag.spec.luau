--!nonstrict
-- Fragment refs travel with the last chunk. Reassembly must stay bounded even for
-- malformed input.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)

local Signet = Fixtures.Signet
local Frag = require(Signet.Wire.Frag)
local Const = require(Signet.Core.Const)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Status = Const.Status
local FIRST, LAST, REFS = Const.FragFlags.First, Const.FragFlags.Last, Const.FragFlags.Refs

local function record(len: number, seed: number): buffer
	local b = buffer.create(len)
	for i = 0, len - 1 do
		buffer.writeu8(b, i, (i * 31 + seed) % 251)
	end
	return b
end

local function readVar(b, c)
	local value, shift = 0, 0
	while true do
		local byte = buffer.readu8(b, c)
		c += 1
		value += bit32.band(byte, 0x7F) * 2 ^ shift
		if byte < 0x80 then
			return value, c
		end
		shift += 7
	end
end

-- Feed the parsed fragments to a receiver to check the split and reassembly together.
local function roundTrip(src, room: number, broadcast: boolean, cap: number)
	local re = nil
	local complete = nil
	local refsSeen = {}
	local frames = 0
	while src.HeadOff < src.Ends[1] do
		local dst = Fixtures.Stream(16)
		local used = Frag.Split(dst, src, 1, room, broadcast)
		assert(used > 0, "Split made no progress")
		assert(used <= room, "Split overflowed the room")
		assert(used == dst.N, "Split's return value must be the bytes written")
		assert(dst.Count == 1 and dst.Ends[1] == dst.N, "Split commits exactly one record")
		frames += 1
		for i = 1, dst.RefCommitted do
			table.insert(refsSeen, dst.Refs[i])
		end
		local b = dst.Buf
		local c = 0
		expect(buffer.readu8(b, c)).toBe(0)
		c += 1
		if broadcast then
			local lenRefs, after = readVar(b, c)
			-- Only the chunk declares refs, so the wrapper's lenRefs must be even.
			expect(lenRefs % 2).toBe(0)
			expect(after + lenRefs // 2).toBe(dst.N)
			c = after
		end
		expect(buffer.readu8(b, c)).toBe(Const.Ctrl.Frag)
		c += 1
		local status, flags, total, chunkOff, chunkLen, nextC, refN = Frag.ReadRecord(b, c, dst.N)
		expect(status).toBe(Status.Ok)
		-- The ref count in the chunk must match the refs committed with it.
		expect(refN).toBe(dst.RefCommitted)
		expect(nextC).toBe(dst.N)
		if bit32.band(flags, FIRST) ~= 0 then
			re = Frag.New(total, "R", frames)
		end
		local fed, done = Frag.Feed(re, flags, total, b, chunkOff, chunkLen, frames, cap)
		expect(fed).toBe(Status.Ok)
		if done then
			complete = done
		end
	end
	return complete, refsSeen, frames
end

describe("Frag.WriteRecord", function()
	it("writes [00][04][flags][varint total][varint len][chunk] and commits it", function()
		local s = Fixtures.Stream(4)
		local chunk = Fixtures.Bytes({ 9, 8, 7, 6, 5 })
		Frag.WriteRecord(s, FIRST, 300, chunk, 1, 3)
		expect(Fixtures.Hex(s.Buf, 0, s.N)).toBe("0004" .. "01" .. "ac02" .. "03" .. "080706")
		expect(s.Count).toBe(1)
		expect(s.Ends[1]).toBe(s.N)
		expect(s.Prio[1]).toBe(Const.Prio.High)
		Frag.WriteRecord(s, LAST, nil, chunk, 0, 2)
		expect(Fixtures.Hex(s.Buf, s.Ends[1], s.N - s.Ends[1])).toBe("0004" .. "02" .. "02" .. "0908")
		expect(s.Count).toBe(2)
	end)

	it("writes how many refs come with a last chunk before the lengths, and nothing where none do", function()
		local s = Fixtures.Stream(4)
		local chunk = Fixtures.Bytes({ 9, 8, 7, 6, 5 })
		Frag.WriteRecord(s, LAST, nil, chunk, 0, 2, 3)
		Frag.WriteRecord(s, FIRST + LAST, 2, chunk, 0, 2, 255)
		Frag.WriteRecord(s, LAST, nil, chunk, 0, 2, 0)
		expect(Fixtures.Hex(s.Buf, 0, s.N)).toBe(
			"0004060302" .. "0908" .. "000407ff0202" .. "0908" .. "00040202" .. "0908"
		)
	end)

	it("makes room for all it writes, whatever the length", function()
		for len = 1, 40 do
			for refN = 0, 1 do
				local s = Fixtures.Stream(1)
				Frag.WriteRecord(s, LAST, nil, buffer.create(len), 0, len, refN)
				expect(s.N).toBe(4 + refN + len)
			end
		end
	end)

	it("discards refs of an encode in progress", function()
		local s = Fixtures.Stream(16)
		s.Refs[1] = "stale"
		s.RefN = 1
		Frag.WriteRecord(s, FIRST + LAST, 1, Fixtures.Bytes({ 1 }), 0, 1)
		expect(s.RefN).toBe(0)
		expect(s.RefEnds[1]).toBe(0)
	end)
end)

describe("Frag.ReadRecord", function()
	it("takes a ref count on a last chunk alone, and never none", function()
		local read = Frag.ReadRecord
		local good = Fixtures.Bytes({ LAST + REFS, 3, 2, 9, 8 })
		expect({ read(good, 0, 5) }).toEqual({ Status.Ok, LAST + REFS, nil, 3, 2, 5, 3 })
		for _, flags in { REFS, FIRST + REFS } do
			expect((read(Fixtures.Bytes({ flags, 3, 2, 2, 9, 8 }), 0, 6))).toBe(Status.Malformed)
		end
		expect((read(Fixtures.Bytes({ LAST + REFS, 0, 2, 9, 8 }), 0, 5))).toBe(Status.Malformed)
	end)

	it("refuses one that is cut anywhere", function()
		for _, bytes in { { 7, 200, 200, 2, 2, 9, 8 }, { 6, 1, 2, 9, 8 }, { 2, 2, 9, 8 } } do
			local b = Fixtures.Bytes(bytes)
			expect((Frag.ReadRecord(b, 0, #bytes))).toBe(Status.Ok)
			for limit = 0, #bytes - 1 do
				expect((Frag.ReadRecord(b, 0, limit))).never.toBe(Status.Ok)
				local cut = buffer.create(limit) -- end the frame at the cut too
				buffer.copy(cut, 0, b, 0, limit)
				expect((Frag.ReadRecord(cut, 0, limit))).never.toBe(Status.Ok)
			end
		end
	end)
end)

describe("Frag.Split + Feed", function()
	it("reassembles records of every size class over R frames, refs with the last chunk", function()
		for _, len in { 65, 200, 1000, 4096, 16384, 65536 } do
			for _, room in { 75, 128, 1000, 16384 - 6 } do
				if len > room then
					local src = Fixtures.Stream(16)
					local bytes = record(len, len + room)
					Fixtures.Append(src, bytes, { "refA", "refB" })
					local complete, refs, frames = roundTrip(src, room, false, 65536)
					expect(complete).never.toBeNil()
					expect(buffer.len(complete)).toBe(len)
					expect(complete).toEqualBuffer(bytes)
					expect(refs).toEqual({ "refA", "refB" })
					expect(frames >= math.ceil(len / room)).toBe(true)
				end
			end
		end
	end)

	it("never writes past the room, wherever the last chunk ends", function()
		for len = 76, 230 do
			for _, broadcast in { false, true } do
				local src = Fixtures.Stream(16)
				local bytes = record(len, len)
				Fixtures.Append(src, bytes, { "refA" })
				local complete, refs = roundTrip(src, 78, broadcast, 65536)
				expect(complete).toEqualBuffer(bytes)
				expect(refs).toEqual({ "refA" })
			end
		end
	end)

	it("uses the B framing (12 B worst-case header) for broadcast", function()
		local src = Fixtures.Stream(16)
		local bytes = record(40000, 3)
		Fixtures.Append(src, bytes, { "r" })
		local complete, refs = roundTrip(src, 16384 - 7, true, 4194304)
		expect(complete).toEqualBuffer(bytes)
		expect(refs).toEqual({ "r" })
	end)

	it("headers stay within their reservations (9 B on R, 12 B on B)", function()
		local src = Fixtures.Stream(16)
		Fixtures.Append(src, record(100000, 1))
		local dst = Fixtures.Stream(16)
		local used = Frag.Split(dst, src, 1, 16000, false)
		expect(used - (src.HeadOff - 0)).toBeLessThanOrEqual(9)
		local src2 = Fixtures.Stream(16)
		Fixtures.Append(src2, record(100000, 1))
		local dst2 = Fixtures.Stream(16)
		local used2 = Frag.Split(dst2, src2, 1, 16000, true)
		expect(used2 - src2.HeadOff).toBeLessThanOrEqual(12)
	end)

	it("splits a record that is not the first in the stream", function()
		local src = Fixtures.Stream(16)
		Fixtures.Append(src, record(10, 1), { "first" })
		local bytes = record(500, 2)
		Fixtures.Append(src, bytes, { "second" })
		src.Head = 2
		src.HeadOff = src.Ends[1]
		src.HeadRef = 1
		local got = {}
		local re
		while src.HeadOff < src.Ends[2] do
			local dst = Fixtures.Stream(16)
			expect(Frag.Split(dst, src, 2, 128, false) > 0).toBe(true)
			for i = 1, dst.RefCommitted do
				table.insert(got, dst.Refs[i])
			end
			local status, flags, total, off, len = Frag.ReadRecord(dst.Buf, 2, dst.N)
			expect(status).toBe(Status.Ok)
			if bit32.band(flags, FIRST) ~= 0 then
				expect(total).toBe(500)
				re = Frag.New(total, "R", 0)
			end
			local fed, done = Frag.Feed(re, flags, total, dst.Buf, off, len, 0, 65536)
			expect(fed).toBe(Status.Ok)
			if done then
				expect(done).toEqualBuffer(bytes)
			end
		end
		expect(got).toEqual({ "second" })
	end)

	it("returns 0 and writes nothing when the room cannot hold a 64 B chunk", function()
		local src = Fixtures.Stream(16)
		Fixtures.Append(src, record(1000, 1))
		local dst = Fixtures.Stream(16)
		-- The 6-byte header leaves only 63 bytes for the chunk.
		expect(Frag.Split(dst, src, 1, 69, false)).toBe(0)
		expect(dst.N).toBe(0)
		expect(dst.Count).toBe(0)
		expect(src.HeadOff).toBe(0)
	end)

	it("lets a short final remainder through a small room", function()
		local src = Fixtures.Stream(16)
		Fixtures.Append(src, record(300, 1))
		local dst = Fixtures.Stream(16)
		expect(Frag.Split(dst, src, 1, 290, false) > 0).toBe(true)
		local remaining = src.Ends[1] - src.HeadOff
		expect(remaining < 64).toBe(true)
		local last = Fixtures.Stream(16)
		-- The final chunk needs just 4 header bytes for 00, 04, flags and length.
		expect(Frag.Split(last, src, 1, remaining + 4, false)).toBe(remaining + 4)
		expect(src.HeadOff).toBe(src.Ends[1])
	end)
end)

describe("Frag.Feed refusals", function()
	local function chunk(n)
		return record(n, 7)
	end

	it("refuses a continuation with no reassembly open, and a second First", function()
		local re = Frag.New(100, "R", 0)
		expect((Frag.Feed(re, 0, nil, chunk(10), 0, 10, 0, 65536))).toBe(Status.Frag)
		expect((Frag.Feed(re, FIRST, 100, chunk(10), 0, 10, 0, 65536))).toBe(Status.Ok)
		expect((Frag.Feed(re, FIRST, 100, chunk(10), 0, 10, 0, 65536))).toBe(Status.Frag)
	end)

	it("refuses totals over the cap, zero, or not matching the opened reassembly", function()
		expect((Frag.Feed(Frag.New(65537, "R", 0), FIRST, 65537, chunk(10), 0, 10, 0, 65536))).toBe(Status.Frag)
		expect((Frag.Feed(Frag.New(0, "R", 0), FIRST, 0, chunk(10), 0, 10, 0, 65536))).toBe(Status.Frag)
		expect((Frag.Feed(Frag.New(100, "R", 0), FIRST, 99, chunk(10), 0, 10, 0, 65536))).toBe(Status.Frag)
	end)

	it("refuses overruns, short finals, empty chunks and reserved flag bits", function()
		local function opened()
			local re = Frag.New(100, "R", 0)
			Frag.Feed(re, FIRST, 100, chunk(50), 0, 50, 0, 65536)
			return re
		end
		expect((Frag.Feed(opened(), 0, nil, chunk(60), 0, 60, 0, 65536))).toBe(Status.Malformed)
		expect((Frag.Feed(opened(), 0, nil, chunk(50), 0, 50, 0, 65536))).toBe(Status.Malformed)
		expect((Frag.Feed(opened(), LAST, nil, chunk(40), 0, 40, 0, 65536))).toBe(Status.Malformed)
		expect((Frag.Feed(opened(), LAST, nil, chunk(51), 0, 51, 0, 65536))).toBe(Status.Malformed)
		expect((Frag.Feed(opened(), 0, nil, chunk(1), 0, 0, 0, 65536))).toBe(Status.Malformed)
		expect((Frag.Feed(opened(), 8, nil, chunk(10), 0, 10, 0, 65536))).toBe(Status.Malformed)
		expect((Frag.Feed(opened(), 0, nil, chunk(10), 5, 10, 0, 65536))).toBe(Status.Malformed)
	end)

	it("grows the buffer with the bytes received, never to the declared total up front", function()
		local re = Frag.New(65536, "R", 0)
		expect(buffer.len(re.Buf) <= 256).toBe(true)
		Frag.Feed(re, FIRST, 65536, chunk(100), 0, 100, 0, 65536)
		expect(buffer.len(re.Buf) <= 256).toBe(true)
		Frag.Feed(re, 0, nil, chunk(1000), 0, 1000, 0, 65536)
		expect(buffer.len(re.Buf) <= 2 * 1100).toBe(true)
	end)

	it("ReadRecord bounds every field", function()
		local good = Fixtures.Stream(16)
		Frag.WriteRecord(good, FIRST, 300, record(20, 1), 0, 20)
		for cut = 2, good.N - 1 do
			local status = Frag.ReadRecord(good.Buf, 2, cut)
			expect(status ~= Status.Ok).toBe(true)
		end
		local bad = Fixtures.Bytes({ 0x09, 1, 1 })
		expect((Frag.ReadRecord(bad, 0, 3))).toBe(Status.Malformed)
		local longVar = Fixtures.Bytes({ FIRST, 0xFF, 0xFF, 0xFF, 0xFF, 0x01, 0 })
		expect((Frag.ReadRecord(longVar, 0, 7))).toBe(Status.Malformed)
	end)
end)

describe("Frag.Expired", function()
	it("expires after two minutes without a chunk; every chunk resets the idle clock", function()
		local re = Frag.New(1000, "R", 100)
		expect(Frag.Expired(re, 219.9)).toBe(false)
		expect(Frag.Expired(re, 220)).toBe(true)
		Frag.Feed(re, FIRST, 1000, record(10, 1), 0, 10, 215, 65536)
		expect(Frag.Expired(re, 334)).toBe(false)
		expect(Frag.Expired(re, 335)).toBe(true)
		expect(Frag.IdleSeconds).toBe(120)
	end)
end)

describe("a broadcast record split over several frames", function()
	it("carries its references, in order, on the last chunk only", function()
		local s = Fixtures.Stream(16)
		Fixtures.Append(s, buffer.create(40000), { "platform", "occupant" })
		local finished = false
		for _ = 1, 5 do
			local out = Fixtures.Stream(16)
			assert(Frag.Split(out, s, 1, 16000, true) > 0, "could not split")
			if s.HeadOff == s.Ends[1] then
				finished = true
				expect(out.RefCommitted).toBe(2)
				expect({ out.Refs[1], out.Refs[2] }).toEqual({ "platform", "occupant" })
				break
			end
			expect(out.RefCommitted).toBe(0)
		end
		expect(finished).toBe(true)
	end)
end)
