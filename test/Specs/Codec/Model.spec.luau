--!nonstrict
-- The columnar and op-list encoders must produce identical bytes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local itLune = if TestHost.IsLune then it else it.skip
local t = H.T
local Signet = H.Signet
local Size = require(Signet.Schema.Size)
local Canon = require(Signet.Schema.Canon)
local Ops = require(Signet.Codec.Ops)
local Quant = require(Signet.Codec.Quant)
local memberText = require(script.Parent.Parent.Parent.Helpers.MemberText)
local Writer = H.Writer
local Reader = H.Reader
local Node = H.Node

local Entity = t.Struct({
	id = t.U16,
	pos = t.Vector3(),
	rot = t.Vector3(t.Angle),
	hp = t.U8,
	alive = t.Bool,
	crouching = t.Bool,
	sprinting = t.Bool,
	grounded = t.Bool,
})

local function sizeOf(schema, dir)
	return Size.Of(Node.Normalize(schema, "X"), dir or "S2C")
end

describe("static sizes", function()
	it("computes min / max / fixed sizes", function()
		local e = sizeOf(Entity)
		expect(e.Fixed).toBe(22)
		expect(e.MinSize).toBe(22)
		local snapshot = sizeOf(t.Array(Entity, 128))
		expect(snapshot.MinSize).toBe(1)
		-- The four flags of every element share one bit row (64 B for 128 elements).
		expect(snapshot.MaxSize).toBe(2 + 64 + 128 * 21)
		expect(snapshot.Fixed).toBeNil()
		expect(sizeOf(t.Array(t.Bool, 1000)).MaxSize).toBe(127)
		expect(sizeOf(t.String(300)).MaxSize).toBe(302)
		expect(sizeOf(t.Optional(t.U32)).MaxSize).toBe(5) -- 1 header byte and 4 for the U32
		expect(sizeOf(t.Variant({ A = t.U8, B = t.U32 })).MaxSize).toBe(5)
		expect(sizeOf(t.CFrame()).MaxSize).toBe(19)
		expect(sizeOf(t.CFrame()).MinSize).toBe(13)
		expect(sizeOf(t.Unknown(64)).MaxSize).toBe(64)
	end)

	it("counts refs and C2S binding tags", function()
		local hit = { target = t.Instance.BasePart, damage = t.U16, crit = t.Bool }
		expect(sizeOf(hit, "S2C").MaxSize).toBe(3)
		expect(sizeOf(hit, "C2S").MaxSize).toBe(5)
		expect(sizeOf(hit, "C2S").Refs).toBe(1)
		expect(sizeOf(t.Array(t.Instance.Model, 40)).Refs).toBe(40)
		expect(sizeOf(t.Ref(t.Instance.Tool, { Bind = false }), "C2S").MaxSize).toBe(0)
	end)

	it("gives the minimum element bits used by the count check", function()
		expect(sizeOf(t.Bool).MinElemBits).toBe(1)
		expect(sizeOf(t.Optional(t.U8)).MinElemBits).toBe(1)
		expect(sizeOf(t.U16).MinElemBits).toBe(16)
		expect(sizeOf(t.String()).MinElemBits).toBe(8)
	end)

	it("sizes tuples with one shared header", function()
		local args = Size.OfArgs({ t.Vector3(), t.F32, t.Bool }, "C2S")
		expect(args.Fixed).toBe(17)
	end)
end)

describe("retained-heap model", function()
	it("matches the measured table sizes", function()
		expect(Size.TableRetained(2, 0)).toBe(112)
		expect(Size.TableRetained(3, 0)).toBe(176)
		expect(Size.TableRetained(5, 0)).toBe(304)
		expect(Size.TableRetained(8, 0)).toBe(304)
		expect(sizeOf(t.Array(t.Bool, 1000)).MaxRetained).toBe(48 + 16 * 1000)
		expect(sizeOf(t.String(10)).MaxRetained).toBe(34)
	end)

	it("bounds retained bytes per wire byte for whole records", function()
		expect(sizeOf(t.Array(t.Bool, 1000), "C2S").Amp).toBe(128)
		expect(sizeOf({ a = t.U8, b = t.U16 }, "C2S").Amp).toBe(112 / 4)
		expect(sizeOf({ open = t.Bool }, "C2S").Amp).toBe(80 / 2)
		expect(sizeOf({ text = t.String() }, "C2S").Amp <= 64).toBe(true)
		expect(sizeOf(t.Unknown(), "C2S").Amp).toBe(0)
	end)

	it("the decoder never retains more than the static bound per record", function()
		local schema =
			{ names = t.Array(t.String(8), 16), flags = t.Array(t.Bool, 64), point = t.Optional({ x = t.U8 }) }
		local codec = H.Codec(schema, "C2S")
		local value = { names = { "", "a", "" }, flags = { true }, point = { x = 1 } }
		local bytes, refs, st, s = H.Encode(codec, value)
		expect(st).toBeNil()
		local _, _, _, r = H.Decode(codec, bytes, refs)
		expect(r.HeapUsed).toBe(s.Heap)
		expect(r.HeapUsed <= codec.Size.MaxRetained).toBe(true)
		expect(r.HeapUsed <= (buffer.len(bytes) + 1) * codec.Size.Amp).toBe(true)
	end)
end)

describe("canonical hashes", function()
	local function bytesOf(s)
		local b = buffer.create(#s)
		buffer.writestring(b, 0, s)
		return b, #s
	end

	it("lane 0 is MurmurHash3_x86_32 (seed 0)", function()
		local cases = {
			{ "", 0 },
			{ "hello", 0x248BFA47 },
			{ "The quick brown fox jumps over the lazy dog", 0x2E4FF723 },
		}
		for _, case in cases do
			local b, n = bytesOf(case[1])
			local h0 = Canon.Hash(b, 0, n)
			expect(h0).toBe(case[2])
		end
	end)

	it("is stable (golden, part of the wire contract) and formats 16 hex chars", function()
		local h0, h1 = Canon.HashString("Signet")
		local hex = Canon.Hex(h0, h1)
		expect(#hex).toBe(16)
		expect(string.match(hex, "^[0-9a-f]+$")).never.toBeNil()
		local again0, again1 = Canon.HashString("Signet")
		expect(again0).toBe(h0)
		expect(again1).toBe(h1)
		local o0, o1 = Canon.HashString("Signes")
		expect(o0 ~= h0 and o1 ~= h1).toBe(true)
	end)

	local function memberOf(schema, options)
		local opts = {
			Delivery = "Reliable",
			Priority = "Normal",
			Broadcast = "Auto",
			Hot = false,
			Chunk = false,
			Cost = 1,
			AllowUnknown = false,
			AllowCustom = false,
			Idempotent = false,
			InFlight = 4,
			RateLimit = { PerSecond = 60, Burst = 120 },
			OnInvalid = nil,
			QueueBeforeReady = true,
			Timeout = 10,
		}
		for k, v in options or {} do
			opts[k] = v
		end
		return {
			Path = "Hit",
			Kind = "ToServer",
			C2S = true,
			S2C = false,
			Tuple = false,
			Schema = Node.Normalize(schema, "X"),
			Options = opts,
		}
	end

	it("hashes every wire-relevant parameter and nothing sender-side", function()
		local base = Canon.Hex(Canon.MemberHash(memberOf({ charge = t.Float(0, 1, 1 / 255) })))
		expect(Canon.Hex(Canon.MemberHash(memberOf({ charge = t.Float(0, 1, 1 / 255) })))).toBe(base)
		expect(Canon.Hex(Canon.MemberHash(memberOf({ charge = t.Float(0, 1, 1 / 256) })))).never.toBe(base)
		expect(Canon.Hex(Canon.MemberHash(memberOf({ charge = t.Float(0, 1, 1 / 255) }, { Delivery = "Unreliable" })))).never.toBe(
			base
		)
		expect(Canon.Hex(Canon.MemberHash(memberOf({ charge = t.Float(0, 1, 1 / 255) }, { Cost = 2 })))).never.toBe(
			base
		)
		-- Each delivery mode needs a distinct hash.
		local seen = {}
		for _, delivery in { "Reliable", "Unreliable", "Latest", "Unordered" } do
			local hex = Canon.Hex(Canon.MemberHash(memberOf({ charge = t.U8 }, { Delivery = delivery })))
			expect(seen[hex]).toBeNil()
			seen[hex] = delivery
		end
		expect(Canon.Hex(Canon.MemberHash(memberOf({ charge = t.Float(0, 1, 1 / 255, { Clamp = true }) })))).toBe(base)
		expect(
			Canon.Hex(
				Canon.MemberHash(
					memberOf(
						{ charge = t.Float(0, 1, 1 / 255) },
						{ OnInvalid = "Error", QueueBeforeReady = false, Timeout = 3 }
					)
				)
			)
		).toBe(base)
		-- The hash uses only the name for t.EnumItem. For t.Ref, Bind affects the hash
		-- and Within does not.
		local a = Canon.MemberHash(memberOf({ tool = t.Ref(t.Instance.Tool, { Bind = false }) }))
		local b = Canon.MemberHash(memberOf({ tool = t.Ref(t.Instance.Tool) }))
		expect(a ~= b).toBe(true)
	end)

	it("define hashes ignore member order", function()
		local m1, m2 = memberOf({ a = t.U8 }), memberOf({ b = t.U16 })
		m2.Path = "Zap"
		local h1a, h1b = Canon.DefineHash("Combat", { m1, m2 })
		local h2a, h2b = Canon.DefineHash("Combat", { m2, m1 })
		expect(h1a).toBe(h2a)
		expect(h1b).toBe(h2b)
		local other = Canon.DefineHash("Combat2", { m1, m2 })
		expect(other ~= h1a).toBe(true)
	end)

	it("renders readable canonical text", function()
		local node = Node.Normalize({
			charge = t.Float(0, 1, 1 / 255),
			crit = t.Bool,
			target = t.Instance.BasePart,
			weapon = t.Enum("sword", "bow", "staff"),
		}, "X")
		expect(Canon.Text(node)).toBe(
			"struct{charge:float(0,1,1/255),crit:bool,target:inst(BasePart),weapon:enum(sword,bow,staff)}"
		)
		expect(Canon.Text(t.Map(t.String(8), t.Optional(t.U8), 4))).toBe("map(string(8),optional(u8),4)")
		local text = memberText(memberOf({ a = t.U8 }, { Hot = true }))
		expect(text).toBe("ToServer Reliable hot rate=60/120 payload=struct{a:u8}")
	end)
end)

describe("columnar crosscheck", function()
	-- Extreme angles can round to a negative step after modulo reduction. Exercise both
	-- sides of the wrap.
	local turn = Quant.TwoPi
	local tick = turn / 65536
	local below, huge, vast = 434561253376, 1.811035151484846e18, 9.0582430079859523e30
	local angles = {
		-tick * 0.75,
		-tick * 0.25,
		0,
		tick * 0.5,
		below,
		vast / 4096,
		vast / 512,
		turn - tick * 0.75,
		turn - tick * 0.25,
		turn,
		turn + tick * 0.75,
		59216246609908320,
		6.9810826740833484e31,
	}
	local angleVectors = {
		vector.create(-tick * 0.75, turn - tick * 0.25, turn + tick * 0.75),
		vector.create(below, below, below),
		vector.create(vast / 4096, vast / 4096, vast / 4096),
		vector.create(huge, 0, -huge),
		vector.create(-huge, huge, 0),
		vector.create(0, -huge, huge),
		vector.create(vast, 0, 0),
		vector.create(0, -vast, 0),
		vector.create(0, 0, vast),
		vector.create(vast, -vast, 0),
		vector.create(0, vast, -vast),
		vector.create(-vast, 0, vast),
		vector.create(vast, below, 0),
		vector.create(0, vast, below),
		vector.create(below, 0, vast),
		vector.create(0, vast / 512, 0),
	}

	-- The same angle passes through scalar and vector writers in columnar, flat and
	-- op-list layouts.
	local function writers(tt: any, vectors: boolean): { { any } }
		local angle = if vectors then tt.Vector3(tt.Angle) else tt.Angle
		return {
			{ tt.Array(tt.Struct({ a = angle }), 1), "column", 1 },
			{ { a = angle, b = tt.String(8) }, "struct", 0 },
			if vectors then { angle, "whole", 0 } else { { a = angle }, "flat", 0 },
		}
	end
	local function payload(shape: string, v: any): any
		if shape == "column" then
			return { { a = v } }
		elseif shape == "struct" then
			return { a = v, b = "" }
		end
		return if shape == "flat" then { a = v } else v
	end
	local function status(w: { any }, v: any): string
		return `{w[2]} {v}: {(select(3, H.Encode(H.Codec(w[1]), payload(w[2], v))))}`
	end
	-- The arithmetic metamethods control the remainder and make x - x zero.
	local function odd(r: number): any
		return setmetatable({}, {
			__mod = function()
				return r
			end,
			__sub = function()
				return 0
			end,
		})
	end
	local function lanes(v: any): { any }
		return { { X = v, Y = 0, Z = 0 }, { X = 0, Y = v, Z = 0 }, { X = 0, Y = 0, Z = v } }
	end

	it("writes a scalar angle at AngleIndex's step in a column, an op-list struct and a flat struct", function()
		for _, w in writers(t, false) do
			local codec = H.Codec(w[1])
			if w[2] == "column" then
				expect(codec.Private.Plan.Layout).never.toBeNil()
			end
			for _, v in angles do
				local bytes = assert(H.Encode(codec, payload(w[2], v)))
				expect(`{w[2]} {v}: {buffer.readu16(bytes, w[3])}`).toBe(`{w[2]} {v}: {Quant.AngleIndex(v)}`)
			end
		end
	end)

	it("writes each vector component at AngleIndex's step in a column, an op-list struct and a whole value", function()
		for _, w in writers(t, true) do
			local codec = H.Codec(w[1])
			if w[2] == "column" then
				expect(codec.Private.Plan.Layout).never.toBeNil()
			end
			for _, v in angleVectors do
				local b, at = assert(H.Encode(codec, payload(w[2], v))), w[3]
				local got = `{buffer.readu16(b, at)} {buffer.readu16(b, at + 2)} {buffer.readu16(b, at + 4)}`
				local want = `{Quant.AngleIndex(v.X)} {Quant.AngleIndex(v.Y)} {Quant.AngleIndex(v.Z)}`
				expect(`{w[2]} {v}: {got}`).toBe(`{w[2]} {v}: {want}`)
			end
		end
	end)

	it("refuses a non-finite angle or component at all six writers", function()
		local FAIL = H.Status.EncodeFail
		for _, w in writers(t, false) do
			for _, v in { 0 / 0, math.huge, -math.huge } do
				expect(status(w, v)).toBe(`{w[2]} {v}: {FAIL}`)
			end
		end
		for _, w in writers(t, true) do
			for _, v in { vector.create(0 / 0, 0, 0), vector.create(0, math.huge, 0), vector.create(0, 0, -math.huge) } do
				expect(status(w, v)).toBe(`{w[2]} {v}: {FAIL}`)
			end
		end
	end)

	it("checks the step it writes, not the value: arithmetic that answers no finite step fails", function()
		local FAIL = H.Status.EncodeFail
		for _, r in { math.huge, -math.huge, 0 / 0 } do
			local v = odd(r)
			for _, w in writers(t, false) do
				expect(status(w, v)).toBe(`{w[2]} {v}: {FAIL}`)
			end
			for _, w in writers(t, true) do
				for _, lane in lanes(v) do
					expect(status(w, lane)).toBe(`{w[2]} {lane}: {FAIL}`)
				end
			end
		end
	end)

	itLune("passes writeu16 only integers below 2^53 in magnitude at the six writers", function()
		local stores, bad = 0, {}
		local requireFresh = TestHost.Raw.NewRequireScope({
			buffer = setmetatable({
				writeu16 = function(b: buffer, c: number, q: number)
					stores += 1
					if not (type(q) == "number" and q // 1 == q and math.abs(q) < 2 ^ 53) then
						table.insert(bad, tostring(q))
					end
					buffer.writeu16(b, c, q)
				end,
			}, { __index = buffer }),
		})
		local tt, writer = requireFresh(Signet.Schema.T), requireFresh(Signet.Codec.Writer)
		local node, compile = requireFresh(Signet.Schema.Node), requireFresh(Signet.Schema.Compile)
		-- Force (v % 2π) * steps + 0.5 to equal exactly 2^53 or -2^53.
		local edges = {}
		for _, q in { 2 ^ 53, -2 ^ 53 } do
			local sum = setmetatable({}, {
				__add = function()
					return q
				end,
			})
			local product = setmetatable({}, {
				__mul = function()
					return sum
				end,
			})
			table.insert(edges, odd(product :: any))
		end
		for _, vectors in { false, true } do
			for _, w in writers(tt, vectors) do
				local codec = compile.Payload(node.Normalize(w[1], "Test.X"), { Direction = "S2C", Path = "Test.X" })
				local values = table.clone(if vectors then angleVectors else angles)
				for _, e in edges do
					for _, v in if vectors then lanes(e) else { e } do
						table.insert(values, v)
					end
				end
				for _, v in values do
					local s = writer.NewStream(16)
					pcall(codec.Encode, s, s.Buf, 0, payload(w[2], v))
				end
			end
		end
		expect(stores > 200).toBe(true)
		expect(table.concat(bad, ", ")).toBe("")
	end)

	it("op-list and columnar paths write and read identical bytes", function()
		local codec = H.Codec(t.Array(Entity, 128), "C2S")
		local P = codec.Private.Plan
		expect(P.Layout).never.toBeNil()
		local opList = table.clone(P)
		opList.Layout = nil
		local rng = Random.new(7)
		local list = {}
		for i = 1, 100 do
			list[i] = {
				id = rng:NextInteger(0, 65535),
				pos = vector.create(H.F32(rng:NextNumber(-500, 500)), H.F32(rng:NextNumber(0, 200)), 3),
				rot = vector.create(rng:NextNumber(-3, 3), rng:NextNumber(-3, 3), rng:NextNumber(-3, 3)),
				hp = rng:NextInteger(0, 255),
				alive = rng:NextNumber() < 0.5,
				crouching = rng:NextNumber() < 0.5,
				sprinting = rng:NextNumber() < 0.5,
				grounded = rng:NextNumber() < 0.5,
			}
		end
		local s1, s2 = Writer.NewStream(64), Writer.NewStream(64)
		local _, c1, st1 = Writer.WriteValue(P, s1, s1.Buf, 0, list)
		local _, c2, st2 = Writer.WriteValue(opList, s2, s2.Buf, 0, list)
		expect(st1).toBeNil()
		expect(st2).toBeNil()
		expect(c1).toBe(c2)
		-- Raw bytes in a failure message can break Jest's
		-- formatter. Report them in hex.
		local function written(s, c)
			return H.Hex(buffer.fromstring(buffer.readstring(s.Buf, 0, c)))
		end
		expect(written(s1, c1)).toBe(written(s2, c2))
		expect(s1.Heap).toBe(s2.Heap)
		local function read(plan)
			local r = Reader.New()
			Reader.Reset(r, s1.Buf, 0, c1, {}, 0, "C2S")
			local st, c, v = Reader.ReadField(plan, r, 0, 0, 0)
			return st, c, v, r
		end
		local stA, cA, a, rA = read(P)
		local stB, cB, b, rB = read(opList)
		expect(stA).toBe(0)
		expect(stB).toBe(0)
		expect(cA).toBe(cB)
		expect(H.DeepEqual(a, b)).toBe(true)
		expect(rA.HeapUsed).toBe(rB.HeapUsed)
	end)
end)

describe("CFrame rotations", function()
	it("has 24 distinct proper axis-aligned orientations, each recognised", function()
		local seen = {}
		for i, m in Quant.Orientations do
			local det = m[1] * (m[5] * m[9] - m[6] * m[8])
				- m[2] * (m[4] * m[9] - m[6] * m[7])
				+ m[3] * (m[4] * m[8] - m[5] * m[7])
			expect(det).toBe(1)
			local key = table.concat(m, ",")
			expect(seen[key]).toBeNil()
			seen[key] = true
			local cf = CFrame.new(1, 2, 3, m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9])
			expect(Quant.AlignedTag(cf)).toBe(i - 1)
			local back = H.RoundTrip(H.Codec(t.CFrame()), cf)
			expect(back:FuzzyEq(cf, 1e-6)).toBe(true)
		end
		expect(#Quant.Orientations).toBe(24)
	end)

	local function angleBetween(a, b)
		local _, _, _, a00, a01, a02, a10, a11, a12, a20, a21, a22 = a:GetComponents()
		local _, _, _, b00, b01, b02, b10, b11, b12, b20, b21, b22 = b:GetComponents()
		local x1, y1, z1, w1 = Quant.MatrixToQuat(a00, a01, a02, a10, a11, a12, a20, a21, a22)
		local x2, y2, z2, w2 = Quant.MatrixToQuat(b00, b01, b02, b10, b11, b12, b20, b21, b22)
		local dot = math.min(1, math.abs(x1 * x2 + y1 * y2 + z1 * z2 + w1 * w2))
		return math.deg(2 * math.acos(dot))
	end

	it("meets the documented error bounds", function()
		local rng = Random.new(11)
		local worst: { [string]: number } = { Auto = 0, Q15 = 0, Q10 = 0 }
		local codecs = {
			Auto = H.Codec(t.CFrame()),
			Q15 = H.Codec(t.CFrame({ Rotation = "Quat" })),
			Q10 = H.Codec(t.CFrame({ Rotation = "Quat", Bits = 10 })),
		}
		for _ = 1, 200 do
			local cf = CFrame.new(rng:NextNumber(-100, 100), 5, 7)
				* CFrame.Angles(rng:NextNumber(-3, 3), rng:NextNumber(-3, 3), rng:NextNumber(-3, 3))
			for name, codec in codecs do
				local back = H.RoundTrip(codec, cf)
				worst[name] = math.max(worst[name], angleBetween(cf, back))
				expect((back.Position - cf.Position).X).toBe(0)
			end
		end
		expect(worst.Auto < 0.005).toBe(true)
		expect(worst.Q15 < 0.009).toBe(true)
		expect(worst.Q10 < 0.28).toBe(true)
	end)
end)

describe("float robustness", function()
	it("snaps step counts within 2^-40 of an integer", function()
		expect(Quant.FloatSteps(0, 1, 1 / 255)).toBe(255)
		expect(Quant.FloatSteps(0, 1, 1 / 65535)).toBe(65535)
		expect(Quant.FloatSteps(-2040, 2040, 1 / 16)).toBe(65280)
		expect(Quant.FloatSteps(0, 255 * (1 + 2 ^ -52), 1)).toBe(255)
		expect(Quant.FloatSteps(0, 254.6, 1)).toBe(255)
	end)

	it("ranged f32 receivers accept either rounding of the bounds", function()
		local codec = H.Codec(t.Float(0, 0.1), "C2S")
		local up = Ops.F32Up(0.1)
		local b = buffer.create(4)
		buffer.writef32(b, 0, up)
		expect((H.Decode(codec, b))).toBe(0)
		local bits = buffer.readu32(b, 0) + 1
		buffer.writeu32(b, 0, bits)
		expect((H.Decode(codec, b))).toBe(H.Status.Range)
		expect(Ops.F32Down(0.1) <= 0.1).toBe(true)
		expect(Ops.F32Up(0.1) >= 0.1).toBe(true)
	end)

	it("never sends a quantized index past the receiver's steps", function()
		-- With 4 steps, ordinary rounding puts 1 at index 3. The shorter final step
		-- makes index 4 legal.
		local codec = H.Codec(t.Float(0, 1, 0.3), "C2S")
		for _, v in { 0, 0.15, 0.299999, 0.5, 0.9, 1 } do
			local bytes = H.Encode(codec, v)
			expect(buffer.readu8(bytes, 0) <= 4).toBe(true)
			expect((H.Decode(codec, bytes))).toBe(0)
		end
	end)

	it("refuses doubles beyond the f32 range on t.F32 (they would arrive as inf)", function()
		local _, _, st = H.Encode(H.Codec(t.F32), 1e39)
		expect(st).toBe(H.Status.EncodeFail)
		local _, _, st2 = H.Encode(H.Args({ t.U8, t.F32 }), 1, 1e39)
		expect(st2).toBe(H.Status.EncodeFail)
		expect(H.Codec(t.F32).Explain(1e39)).toBe(
			"data: expected finite number within the f32 range (t.F32), got 1e+39"
		)
	end)
end)
