--!nonstrict
-- Check that parsing stops when a delta value exceeds its decode budget or an event run
-- uses an id longer than the writer emits.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)
local H = require(script.Parent.Parent.Codec.CodecHelper)

local Signet = Fixtures.Signet
local Delta = require(Signet.Codec.Delta)
local Dispatch = require(Signet.Sched.Dispatch)
local Ids = require(Signet.Wire.Ids)
local Records = require(Signet.Wire.Records)
local Registry = require(Signet.Schema.Registry)
local Stats = require(Signet.Features.Stats)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local S = H.Status

local function client(name: string, kind: string)
	local rt = Fixtures.Runtime("Client")
	rt.FrameNow = 0
	Registry.Init(rt)
	Stats.Init(rt)
	Dispatch.Init(rt)
	local ds = Fixtures.Define(rt, Fixtures.Record(name, { { Path = "M", Kind = kind } }))
	local ms = Fixtures.MemberState(ds, "M")
	ms.Stats = Stats.Member(rt, ms)
	ms.GlobalS2C = 1
	rt.Registry.S2C[1] = ms
	return rt, ds, ms
end

local function context(rt: any, frame: buffer, extra: { [string]: any }): (any, any)
	local r = H.Reader.New()
	H.Reader.Reset(r, frame, 0, buffer.len(frame), {}, 0, "S2C")
	local ctx =
		{ Runtime = rt, Reader = r, Ids = Ids.New(nil), Direction = "S2C", Nested = { Frag = false }, Events = 0 }
	for key, value in extra do
		ctx[key] = value
	end
	return ctx, r
end

describe("record parsing", function()
	it("ends the frame when a delta Value runs out of decode budget", function()
		local custom = t.Custom({
			Id = "RecordEdgesByte",
			MinSize = 1,
			MaxSize = 64,
			Write = function(b, o, v)
				buffer.writeu8(b, o, v)
				return 1
			end,
			Read = function(b, o)
				return buffer.readu8(b, o), 1
			end,
		})
		local schema = t.Struct({ a = custom, b = custom })
		local plan = Delta.Plan(schema, "RecordEdgesDelta")
		local enc = Delta.Encode(plan, nil, Delta.Image(plan, { a = 7, b = 9 }, H.Writer.NewStream()))
		-- Follow wire id 1 and the keyframe with one invalid byte. The budget failure
		-- must take precedence.
		local frame = buffer.create(2 + enc.N + 1)
		buffer.writeu8(frame, 0, 1)
		buffer.copy(frame, 2, enc.Buf, 0, enc.N)
		buffer.writeu8(frame, 2 + enc.N, 0x7F)
		local rt, _, ms = client("RecordEdgesValue", "Value")
		ms.Record.Delta = plan
		ms.Record.Payload.S2C = H.Codec(schema, "S2C")
		ms.Value = { _DeltaRx = Delta.NewRx() }
		rt.Client = nil
		local ctx, r = context(rt, frame, { Broadcast = false, Lane = "R" })
		r.GenericLeft = 40
		expect(Records.Parse(rt, ctx, 0, buffer.len(frame))).toBe(S.DecodeBudget)
	end)

	it("leaves a run of events whose id is three bytes long to the ordinary parser", function()
		local rt, ds, ms = client("RecordEdgesEvent", "ToClient")
		ms.Record.Payload.S2C = H.Codec(t.U8, "S2C")
		ds.Live = true
		ds.LiveEpoch = 0
		-- Encode id 1 in three bytes with body 07. Only the fast loop would mistake the
		-- following bytes for another id 1.
		local frame = H.Bytes("81 80 00 02 07 81 00 ff 02 2a")
		local ctx = context(rt, frame, { Broadcast = true, Lane = "B", Epoch = 1, Seq = 1 })
		expect(Records.Parse(rt, ctx, 0, buffer.len(frame))).toBe(S.Truncated)
	end)
end)
