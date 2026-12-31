--!nonstrict
-- A queue that never empties cannot rely on a reset. After 64 KB leave, the unsent
-- records move to the front to release sent bytes, references and per-record entries.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Const = Harness.Const
local Stream = require(Signet.Sched.Stream)

local RECORD = 1024
local member = { FullName = "StreamCompact.Event" }

local function append(s, i: number, ref: any)
	local payload = buffer.create(RECORD)
	buffer.writeu32(payload, 0, i)
	Stream.AppendRaw(s, payload, 0, RECORD, { ref }, 1, Const.Prio.Normal, member, i)
end

-- Keep one record queued throughout while 200 KB pass through the queue.
local function steady(pinned: boolean?)
	local s = Stream.New(256)
	local first = { tag = "first" }
	append(s, 1, first)
	for i = 2, 200 do
		append(s, i, { tag = i })
		Stream.Consume(s, s.Head)
		Stream.Shrink(s, 1, pinned)
	end
	return s, first
end

describe("Stream compaction", function()
	it("keeps a queue that never empties near the size of what is unsent", function()
		local s, first = steady()
		local bytes, count = Stream.Pending(s)
		expect({ bytes, count }).toEqual({ RECORD, 1 })
		expect(s.N <= 65536 + 2 * RECORD).toBe(true)
		expect(s.Head <= 66).toBe(true)
		expect(buffer.readu32(s.Buf, Stream.Start(s, s.Head))).toBe(200)
		local refAt = s.RefEnds[s.Head]
		expect(s.Refs[refAt].tag).toBe(200)
		for _, ref in s.Refs do
			expect(ref == first).toBe(false)
		end
	end)

	it("leaves the record numbers alone while the owner keeps one", function()
		local s = steady(true)
		expect(s.Head).toBe(200)
		expect(buffer.readu32(s.Buf, Stream.Start(s, s.Head))).toBe(200)
	end)

	it("keeps the offset of a head record sent in part", function()
		local s = Stream.New(256)
		for i = 1, 70 do
			append(s, i, { tag = i })
		end
		for _ = 1, 66 do
			Stream.Consume(s, s.Head)
		end
		s.HeadOff = Stream.Start(s, s.Head) + 100 -- a FRAG in flight
		Stream.Shrink(s, 1)
		expect({ s.Head, s.Count, s.N }).toEqual({ 1, 4, 4 * RECORD })
		expect(s.HeadOff - Stream.Start(s, 1)).toBe(100)
		for k = 1, 4 do
			expect(buffer.readu32(s.Buf, Stream.Start(s, k))).toBe(66 + k)
			expect(s.Refs[s.RefEnds[k]].tag).toBe(66 + k)
		end
	end)
end)
