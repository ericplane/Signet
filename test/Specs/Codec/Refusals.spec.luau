--!nonstrict
-- Each malformed input isolates one check in the decoder or parser.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local H = require(script.Parent.CodecHelper)
local WireFixtures = require(script.Parent.Parent.EngineWire.Fixtures)

local Const = require(Signet.Core.Const)
local Delta = require(Signet.Codec.Delta)
local Dispatch = require(Signet.Sched.Dispatch)
local Reader = require(Signet.Codec.Reader)
local Records = require(Signet.Wire.Records)
local Registry = require(Signet.Schema.Registry)
local Stats = require(Signet.Features.Stats)
local Ids = require(Signet.Wire.Ids)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T
local S = Const.Status

local function writeF32s(values: { number }): buffer
	local b = buffer.create(4 * #values)
	for i = 1, #values do
		buffer.writef32(b, 4 * (i - 1), values[i])
	end
	return b
end

describe("refusals with no other spec", function()
	it("CFrame Exact rejects reflection and non-orthonormal rotation matrices on decode", function()
		local codec = H.Codec(t.CFrame({ Rotation = "Exact" }), "C2S")
		-- The reflection diag(-1, 1, 1) has determinant -1.
		local reflected = writeF32s({ 0, 0, 0, -1, 0, 0, 0, 1, 0, 0, 0, 1 })
		expect((H.Decode(codec, reflected))).toBe(S.Range)
		-- The matrix diag(2, 2, 2) doubles the scale.
		local scaled = writeF32s({ 0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0, 2 })
		expect((H.Decode(codec, scaled))).toBe(S.Range)
	end)

	it("NumberSequence and ColorSequence reject unordered or non-0/1 endpoint times on decode", function()
		for _, case in { { t.NumberSequence(4), 12 }, { t.ColorSequence(4), 7 } } do
			local codec = H.Codec(case[1], "C2S")
			for _, times in { { 0.2, 1 }, { 0, 0.8 }, { 0, 0.7, 0.3, 1 } } do
				local bad = buffer.create(1 + #times * case[2])
				buffer.writeu8(bad, 0, #times)
				for i, time in times do
					buffer.writef32(bad, 1 + (i - 1) * case[2], time)
				end
				expect((H.Decode(codec, bad))).toBe(S.Range)
				expect((H.Decode(codec, bad, nil, { Skip = true }))).toBe(S.Range)
			end
		end
	end)

	it("NumberSequence rejects non-finite value and negative envelope on decode", function()
		local ns = H.Codec(t.NumberSequence(4), "C2S")
		local nanVal = buffer.create(1 + 24)
		buffer.writeu8(nanVal, 0, 2)
		buffer.writef32(nanVal, 1, 0.0)
		buffer.writef32(nanVal, 5, 0 / 0)
		buffer.writef32(nanVal, 13, 1.0)
		expect((H.Decode(ns, nanVal))).toBe(S.Range)

		local negEnv = buffer.create(1 + 24)
		buffer.writeu8(negEnv, 0, 2)
		buffer.writef32(negEnv, 1, 0.0)
		buffer.writef32(negEnv, 9, -0.5)
		buffer.writef32(negEnv, 13, 1.0)
		expect((H.Decode(ns, negEnv))).toBe(S.Range)
	end)

	it("UDim, UDim2 and NumberRange reject non-finite f32 components on decode", function()
		local udim = H.Codec(t.UDim, "C2S")
		local badUdim = buffer.create(8)
		buffer.writef32(badUdim, 0, 0 / 0)
		expect((H.Decode(udim, badUdim))).toBe(S.NonFinite)

		local udim2 = H.Codec(t.UDim2, "C2S")
		local badUdim2 = buffer.create(16)
		buffer.writef32(badUdim2, 8, math.huge)
		expect((H.Decode(udim2, badUdim2))).toBe(S.NonFinite)

		local nr = H.Codec(t.NumberRange, "C2S")
		local badNr = buffer.create(8)
		buffer.writef32(badNr, 0, -math.huge)
		buffer.writef32(badNr, 4, 1)
		expect((H.Decode(nr, badNr))).toBe(S.NonFinite)
	end)

	it("BrickColor rejects invalid BrickColor number on decode", function()
		local bc = H.Codec(t.BrickColor, "C2S")
		local bad = buffer.create(2)
		buffer.writeu16(bad, 0, 65535)
		expect((H.Decode(bc, bad))).toBe(S.Range)
	end)

	it("NumberRange rejects Min > Max on decode", function()
		local nr = H.Codec(t.NumberRange, "C2S")
		local bad = writeF32s({ 5.0, 1.0 })
		expect((H.Decode(nr, bad))).toBe(S.Range)
	end)

	it("Color3Hdr rejects non-finite f16 channels on decode", function()
		local c3h = H.Codec(t.Color3Hdr, "C2S")
		local bad = buffer.create(6)
		buffer.writeu16(bad, 0, 0x7C00) -- f16 positive infinity
		expect((H.Decode(c3h, bad))).toBe(S.NonFinite)
		buffer.writeu16(bad, 0, 0x7E00) -- f16 NaN
		expect((H.Decode(c3h, bad))).toBe(S.NonFinite)
	end)

	it("Result rejects non-zero header padding bits in the inactive branch", function()
		local res = H.Codec(t.Result(t.Bool, t.Bool), "C2S")
		-- Bit 0 selects Ok when set. Bit 1 holds Ok.Bool and the inactive Err.Bool in
		-- bit 2 must be zero.
		expect((H.Decode(res, H.Bytes("05")))).toBe(S.Padding)
		-- A clear bit 0 selects Err. Bit 2 holds Err.Bool and the inactive Ok.Bool in
		-- bit 1 must be zero.
		expect((H.Decode(res, H.Bytes("02")))).toBe(S.Padding)
	end)

	it("VarInt rejects non-minimal LEB128 (trailing zero high group)", function()
		local vi = H.Codec(t.VarInt, "C2S")
		expect((H.Decode(vi, H.Bytes("80 00")))).toBe(S.VarIntTooLong)
		expect((H.Decode(vi, H.Bytes("81 00")))).toBe(S.VarIntTooLong)
	end)

	it("Handle rejects non-InstanceHandle ref on decode", function()
		local handleCodec = H.Codec(t.Handle(t.Instance.Part), "S2C")
		local part = Instance.new("Part")
		local st = H.Decode(handleCodec, buffer.create(0), { part })
		part:Destroy()
		expect(st).toBe(S.InstanceType)
	end)

	it("Custom Read rejects returned byte counts outside MinSize..available or non-integer", function()
		local retVal: number = 0
		local custom = t.Custom({
			Id = "Refusal11",
			MinSize = 2,
			MaxSize = 4,
			Write = function(b, o)
				buffer.writeu16(b, o, 0)
				return 2
			end,
			Read = function()
				return 1, retVal
			end,
		})
		local codec = H.Codec(custom, "C2S")
		for _, bad in { 0, 1, 2.5, 5, -1 } do
			retVal = bad
			expect((H.Decode(codec, H.Bytes("01 02 03")))).toBe(S.Malformed)
		end
	end)

	it("Items.Reader rejects non-zero struct header padding bits when RowBits is disabled", function()
		-- With a 1-byte empty string and 2 Bools, the heap bound rules out RowBits. The
		-- string prevents columns, so Items.Reader reads a header per item.
		local codec = H.Codec(t.Array({ s = t.String(4), b1 = t.Bool, b2 = t.Bool }, 8), "S2C")
		expect(codec.Private.Plan.RowBits).toBeNil()
		expect(codec.Private.Plan.Layout).toBeNil()
		-- The single item has an empty string of length 0. Header 0x04 sets bit 2,
		-- which is padding after the two flags.
		expect((H.Decode(codec, H.Bytes("01 04 00")))).toBe(S.Padding)
	end)

	it("Items.Reader enforces String MinLength inside struct arrays", function()
		local codec = H.Codec(t.Array({ s = t.String(8, { Min = 3 }), n = t.U8 }, 4), "S2C")
		-- The one item has n = 7 and s = "a". Its length of 1 is below Min = 3.
		local bytes = H.Bytes("01 07 01 61")
		expect((H.Decode(codec, bytes))).toBe(S.Range)
	end)

	it("DeltaApply rejects non-minimal XOR length with trailing zero byte", function()
		local plan = Delta.Plan(t.Struct({ x = t.F32 }), "Refusal14")
		local rx = Delta.NewRx()
		local r = Reader.New()
		-- Lead 0 starts a keyframe. Bit 0 marks x changed and the 3 length bits give 2
		-- (010). Together the 4 bits give 0b0101 or 0x05, followed by XOR bytes 01 00.
		local bad = H.Bytes("00 05 01 00")
		Reader.Reset(r, bad, 0, buffer.len(bad), {}, 0, "S2C")
		local out = {}
		local st = Delta.Read(plan, rx, r, 0, out, 1)
		expect(st).toBe(S.Range)
	end)

	it("DeltaApply rejects non-canonical bitmap when gap list is strictly shorter", function()
		local plan = Delta.Plan(t.Array({ a = t.U8 }, 32), "Refusal15")
		local rx = Delta.NewRx()
		local scratch = H.Writer.NewStream()
		local baseList = {}
		for i = 1, 17 do
			baseList[i] = { a = 0 }
		end
		local img0 = Delta.Image(plan, baseList, scratch)
		local key = Delta.Encode(plan, nil, img0)
		local keyBuf = buffer.create(1 + key.N)
		buffer.writeu8(keyBuf, 0, 0)
		buffer.copy(keyBuf, 1, key.Buf, 0, key.N)
		local r = Reader.New()
		Reader.Reset(r, keyBuf, 0, buffer.len(keyBuf), {}, 0, "S2C")
		local out = {}
		expect((Delta.Read(plan, rx, r, 0, out, 1))).toBe(S.Ok)

		-- Only element 1 of 17 changes, so a gap list costs 8 * (1 + 1 - 1) = 8 bits,
		-- less than 17. Lead 1 and both counts of 17 precede h = 0 and the bitmap 01 00
		-- 00. The change to a is +1, which zigzag encodes as 02.
		local badDelta = H.Bytes("01 11 11 00 01 00 00 02")
		Reader.Reset(r, badDelta, 0, buffer.len(badDelta), {}, 0, "S2C")
		expect((Delta.Read(plan, rx, r, 0, out, 1))).toBe(S.Range)
	end)

	it("DeltaApply rejects a map delta that both removes and reinserts the same key", function()
		local plan = Delta.Plan(t.Map(t.U8, { a = t.U8 }, 8), "Refusal16")
		local rx = Delta.NewRx()
		local scratch = H.Writer.NewStream()
		local img0 = Delta.Image(plan, { [1] = { a = 10 }, [2] = { a = 20 } }, scratch)
		local key = Delta.Encode(plan, nil, img0)
		local keyBuf = buffer.create(1 + key.N)
		buffer.writeu8(keyBuf, 0, 0)
		buffer.copy(keyBuf, 1, key.Buf, 0, key.N)
		local r = Reader.New()
		Reader.Reset(r, keyBuf, 0, buffer.len(keyBuf), {}, 0, "S2C")
		local out = {}
		expect((Delta.Read(plan, rx, r, 0, out, 1))).toBe(S.Ok)

		-- The bitmap (hr = 0) removes index 1, key 1, with bits [1, 0]. No kept entry
		-- changes (h = 1). The insertion adds a clear field bit for a = 0. Those 3 bits
		-- give 0x01, followed by the same key 0x01.
		local bad = H.Bytes("01 02 02 00 01 01 01")
		Reader.Reset(r, bad, 0, buffer.len(bad), {}, 0, "S2C")
		expect((Delta.Read(plan, rx, r, 0, out, 1))).toBe(S.Range)
	end)

	it("Wire/Records rejects broadcast record with hasRefs=1 and refCount=0", function()
		local rt = WireFixtures.Runtime("Client")
		rt.FrameNow = 0
		Registry.Init(rt)
		Stats.Init(rt)
		Dispatch.Init(rt)
		local rec = WireFixtures.Record("Refusal18", { { Path = "E", Kind = "ToClient" } })
		local ds = WireFixtures.Define(rt, rec)
		local ms = WireFixtures.MemberState(ds, "E")
		ms.Stats = Stats.Member(rt, ms)
		ms.Record.Payload.S2C = H.Codec(t.U8, "S2C")
		ms.GlobalS2C = 1
		rt.Registry.S2C[1] = ms
		ds.Live = true
		ds.LiveEpoch = 0
		-- For wireId 1, lenRefs = 3 declares a 1-byte body (0x2a) and sets hasRefs to
		-- 1. A reference count of 0 contradicts that flag.
		local buf = H.Bytes("01 03 00 2a")
		local r = Reader.New()
		Reader.Reset(r, buf, 0, buffer.len(buf), {}, 0, "S2C")
		local ctx = {
			Runtime = rt,
			Broadcast = true,
			Reader = r,
			Ids = Ids.New(nil),
			Direction = "S2C",
			Lane = "B",
			Epoch = 1,
			Seq = 1,
			Nested = { Frag = false },
			Events = 0,
		}
		expect(Records.Parse(rt, ctx, 0, buffer.len(buf))).toBe(S.Malformed)
	end)

	it("Schema/Registry rejects overlapping wire ID blocks across defines in a manifest", function()
		local srv = WireFixtures.Runtime("Server")
		local cli = WireFixtures.Runtime("Client")
		Registry.Init(srv)
		Registry.Init(cli)
		srv.Profile.Mode, cli.Profile.Mode = 0, 0
		local recA =
			WireFixtures.Record("Refusal19A", { { Path = "A", Kind = "ToClient" }, { Path = "B", Kind = "ToClient" } })
		local recB = WireFixtures.Record("Refusal19B", { { Path = "C", Kind = "ToClient" } })
		local sA = WireFixtures.Define(srv, recA)
		local sB = WireFixtures.Define(srv, recB)
		Registry.Allocate(srv, sA)
		Registry.Allocate(srv, sB)
		local session = WireFixtures.Session({}, buffer.create(32))
		local entries = Registry.ManifestEntries(srv, session)
		local cA = WireFixtures.Define(cli, recA)
		local cB = WireFixtures.Define(cli, recB)
		-- A occupies slots 1 and 2. Give B the same slot 2 to force an overlap.
		entries[2].S2CHotBase = 2
		Registry.MatchManifest(cli, entries, session.KManifest or buffer.create(32), 1)
		expect(cA.Mismatch).toBe(false)
		expect(cB.Mismatch).toBe(true)
	end)

	it("SignetGuards.LineOfSight accepts a ray hit on the target or its descendant", function()
		local model = Instance.new("Model")
		model.Parent = Workspace
		local part = Instance.new("Part")
		part.Position = Vector3.new(20, 0, 0)
		part.Parent = model
		model.PrimaryPart = part
		local p = { UserId = 12345, Character = nil }
		local los = Guards.LineOfSight(function()
			return model
		end, {
			From = function()
				return Vector3.new(0, 0, 0)
			end,
			Raycast = function()
				-- The hit lies beyond the pivot slack but belongs to a descendant of
				-- the target model.
				return { Instance = part, Position = Vector3.new(5, 0, 0) } :: any
			end,
		})
		local accepted = los(p :: any, nil)
		model:Destroy()
		expect(accepted).toBe(true)
	end)
end)
