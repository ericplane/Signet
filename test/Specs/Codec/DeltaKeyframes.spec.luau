--!nonstrict
-- A delta keyframe takes its own arrival time as the zero for t.Timestamp. Collections
-- must still meet their Min.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Delta = require(Signet.Codec.Delta)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

-- A t.Timestamp wraps every 2^24 milliseconds. The test clock counts seconds.
local PERIOD = 16777216 / 1000

-- Read one keyframe at the supplied server time.
local function keyframe(plan: any, rx: any, value: any, now: number): (number, any)
	local image = Delta.Image(plan, value, H.Writer.NewStream())
	local enc = Delta.Encode(plan, nil, image)
	local b = buffer.create(enc.N + 1)
	buffer.copy(b, 1, enc.Buf, 0, enc.N)
	local r, out = H.Reader.New(), {}
	H.Reader.Reset(r, b, 0, buffer.len(b), {}, 0, "S2C")
	r.ServerTime = now
	local st = Delta.Read(plan, rx, r, 0, out, 1)
	return st, out[1]
end

describe("a delta keyframe", function()
	it("reads a t.Timestamp against its own arrival, one wrap later too", function()
		local plan = Delta.Plan(t.Struct({ endTime = t.Timestamp }), "Round")
		local rx = Delta.NewRx()
		for _, now in { 0, PERIOD, 3 * PERIOD } do
			local st, got = keyframe(plan, rx, { endTime = now }, now)
			expect(st).toBe(0)
			expect(got.endTime).toBe(now)
		end
	end)

	it("does the same for a t.Timestamp inside a collection's entries", function()
		local plan = Delta.Plan(t.Array({ endTime = t.Timestamp }, 8), "Timers")
		local rx = Delta.NewRx()
		for _, now in { 0, PERIOD } do
			local st, got = keyframe(plan, rx, { { endTime = now } }, now)
			expect(st).toBe(0)
			expect(got[1].endTime).toBe(now)
		end
	end)

	it("uses the current time for insertions after a keyframe", function()
		for _, schema in { t.Array(t.Timestamp, 4), t.Map(t.U8, t.Timestamp, 4) } do
			local plan = Delta.Plan(schema, "Timers")
			local rx = Delta.NewRx()
			local old = Delta.Image(plan, { 0 }, H.Writer.NewStream())
			expect((keyframe(plan, rx, { 0 }, 0))).toBe(0)
			local cur = Delta.Image(plan, { 0, PERIOD }, H.Writer.NewStream())
			local enc = Delta.Encode(plan, old, cur)
			local b = buffer.create(enc.N + 1)
			buffer.writeu8(b, 0, rx.Held)
			buffer.copy(b, 1, enc.Buf, 0, enc.N)
			local r, out = H.Reader.New(), {}
			H.Reader.Reset(r, b, 0, buffer.len(b), {}, 0, "S2C")
			r.ServerTime = PERIOD
			expect((Delta.Read(plan, rx, r, 0, out, 1))).toBe(0)
			expect(out[1]).toEqual({ 0, PERIOD })
		end
	end)

	it("refuses fewer entries than the collection's Min", function()
		local r = H.Reader.New()
		local array = Delta.Plan(t.Array({ a = t.U8 }, 8, { Min = 2 }), "MinArray")
		local empty = H.Bytes("00 00 00 00")
		H.Reader.Reset(r, empty, 0, buffer.len(empty), {}, 0, "S2C")
		expect((Delta.Read(array, Delta.NewRx(), r, 0, {}, 1))).toBe(H.Status.Range)
		local map = Delta.Plan(t.Map(t.U8, { a = t.U8 }, 8, { Min = 2 }), "MinMap")
		local emptyMap = H.Bytes("00 00 00 00 00")
		H.Reader.Reset(r, emptyMap, 0, buffer.len(emptyMap), {}, 0, "S2C")
		expect((Delta.Read(map, Delta.NewRx(), r, 0, {}, 1))).toBe(H.Status.Range)
		local st, got = keyframe(array, Delta.NewRx(), { { a = 1 }, { a = 2 } }, 0)
		expect(st).toBe(0)
		expect(got).toEqual({ { a = 1 }, { a = 2 } })
	end)
end)
