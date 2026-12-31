--!nonstrict
-- Specialised codecs must agree with the generic op list on bytes,
-- errors and heap charges.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local Writer = H.Writer
local Reader = H.Reader
local Node = H.Node
local Signet = H.Signet
local Canon = require(Signet.Schema.Canon)
local Size = require(Signet.Schema.Size)
local Analysis = require(Signet.Schema.Analysis)
local Ops = require(Signet.Codec.Ops)
local Utf8 = require(Signet.Codec.Utf8)
local Quant = require(Signet.Codec.Quant)
local Const = require(Signet.Core.Const)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local itLune = if TestHost.IsLune then it else it.skip

-- These Schema/Canon hashes must stay fixed for the life of protocol 1.
local PINNED_HIT = "e854481af72c07dd"
local PINNED_SNAPSHOT = "c68d8d5a1fcd959b"
local PINNED_DEFINE = "f3f592fab487ddb6"

-- Arithmetic on a wrong type can throw before the codec returns a status. Include those
-- inputs alongside range errors.
local PROBES = {
	0,
	1,
	7,
	127,
	128,
	255,
	256,
	-1,
	-128,
	-129,
	32767,
	32768,
	-32768,
	-32769,
	65535,
	65536,
	1.5,
	-0.25,
	2 ^ 31,
	2 ^ 31 - 1,
	-2 ^ 31,
	-2 ^ 31 - 1,
	2 ^ 32,
	3.4e38,
	3.5e38,
	-3.5e38,
	1e-40,
	0 / 0,
	math.huge,
	-math.huge,
	"5",
	true,
	false,
	vector.create(1, 2, 3),
	vector.create(0 / 0, 0, 0),
}

local function probe(rng: Random): any
	if rng:NextNumber() < 0.05 then
		return nil
	end
	return PROBES[rng:NextInteger(1, #PROBES)]
end

-- On a fresh stream, capture success, bytes or error, status
-- and heap charge for one encode.
local function run(encode: (...any) -> ...any, ...: any): (boolean, any, any, number)
	local s = Writer.NewStream(4)
	local ok, b, c, st = pcall(encode, s, s.Buf, 0, ...)
	if not ok then
		return false, "throw", nil, 0
	end
	if st then
		return true, nil, st, s.Heap
	end
	return true, buffer.tostring(b):sub(1, c), nil, s.Heap
end

local function expectSame(label: string, a: { any }, b: { any })
	for i = 1, 4 do
		if a[i] ~= b[i] then
			error(`{label}: result {i} differs: {tostring(a[i])} vs {tostring(b[i])}`)
		end
	end
end

describe("specialised small-struct encoder (Writer.FlatStruct)", function()
	local shapes = {
		{ damage = t.U16, crit = t.Bool, weapon = t.U8 },
		{ a = t.U8 },
		{ a = t.F32, b = t.U16, c = t.U8, d = t.I16 },
		{ x = t.Bool, y = t.Bool, z = t.Bool, w = t.Bool, v = t.F32 },
		{ on = t.Bool, pos = t.Vector3(), speed = t.F32 },
		{ hp = t.Int(-5, 300), charge = t.Float(0, 1, 1 / 255), angle = t.Angle, t1 = t.Bool },
		{ big = t.U32, wide = t.F64, small = t.I8, tiny = t.U24 },
	}

	it("is used for every eligible plan", function()
		for _, shape in shapes do
			local codec = H.Codec(shape, "C2S")
			expect(Writer.FlatStruct(codec.Private.Plan)).never.toBeNil()
		end
		-- A fifth flag, a fifth field, a string or an Instance reference
		-- rules out the flat writer.
		local five = { a = t.Bool, b = t.Bool, c = t.Bool, d = t.Bool, e = t.Bool, f = t.U8 }
		expect(Writer.FlatStruct(H.Codec(five, "C2S").Private.Plan)).toBeNil()
		expect(Writer.FlatStruct(H.Codec({ a = t.U8, b = t.U8, c = t.U8, d = t.U8, e = t.U8 }).Private.Plan)).toBeNil()
		expect(Writer.FlatStruct(H.Codec({ a = t.U8, s = t.String(4) }).Private.Plan)).toBeNil()
		expect(Writer.FlatStruct(H.Codec({ a = t.U8, part = t.Instance.Part }, "C2S").Private.Plan)).toBeNil()
	end)

	it("writes, refuses and throws exactly like the scope writer", function()
		local rng = Random.new(91)
		for _, shape in shapes do
			local codec = H.Codec(shape, "C2S")
			local P = codec.Private.Plan
			local fast = Writer.FlatStruct(P)
			local function generic(s, b, c, v)
				return Writer.WriteScope(P, s, b, c, v)
			end
			for _ = 1, 3000 do
				local value = {}
				for key in shape do
					value[key] = probe(rng)
				end
				expectSame(Node.Describe(P.Node), { run(fast, value) }, { run(generic, value) })
			end
			local valid = {}
			for key, field in shape do
				valid[key] = if field == t.Bool then true elseif field == t.Vector3() then vector.create(1, 2, 3) else 0
			end
			expect(H.DeepEqual(H.RoundTrip(codec, valid), valid)).toBe(true)
		end
	end)

	it(
		"writes a Vector3, an angle and a U32 in each field slot like the scope writer, checked or not",
		-- Codec/Flat writes these types inline only when the value has the expected
		-- type. Try both matching values and stand-ins in every slot.
		function()
			local fake = setmetatable({}, {
				__index = function(_, key)
					return if key == "X" then 1 elseif key == "Y" then 2 else 3
				end,
			})
			local throws = setmetatable({}, {
				__index = function()
					error("no fields")
				end,
			})
			local probes = table.clone(PROBES)
			table.insert(probes, fake)
			table.insert(probes, throws)
			table.insert(probes, vector.create(1, math.huge, 3))
			table.insert(probes, 4294967295)
			local kinds = { t.Vector3(), t.Angle, t.U32, t.U16 }
			local wanted = { Ops.VEC3, Ops.ANGLE, Ops.U32 }
			local slots = {}
			local rng = Random.new(92)
			for r = 0, 3 do
				local shape = { on = t.Bool }
				for i, key in { "a", "b", "c", "d" } do
					shape[key] = kinds[(i + r - 1) % 4 + 1]
				end
				local P = H.Codec(shape, "C2S").Private.Plan
				for i = 1, P.N do
					slots[`{P.Ops[i]} {i}`] = true
				end
				local fast, checked = Writer.FlatStruct(P), Writer.FlatStruct(P, true)
				local function generic(s, b, c, v)
					return Writer.WriteScope(P, s, b, c, v)
				end
				for n = 1, 3000 do
					local value = { on = n % 2 == 0 }
					local typed = true
					for i = 1, P.N do
						local v = probes[rng:NextInteger(1, #probes)]
						value[P.Keys[i]] = v
						typed = typed and type(v) == (if P.Ops[i] == Ops.VEC3 then "vector" else "number")
					end
					local want = { run(generic, value) }
					expectSame(Node.Describe(P.Node), { run(fast, value) }, want)
					local refused = { true, nil, Const.Status.EncodeFail, 0 }
					expectSame(
						`checked {Node.Describe(P.Node)}`,
						{ run(checked, value) },
						if typed then want else refused
					)
				end
			end
			for _, op in wanted do
				for i = 1, 4 do
					expect(slots[`{op} {i}`]).toBe(true)
				end
			end
		end
	)

	it("runs a stand-in Vector3's or U32's metamethods from putPlain, in each field slot", function()
		local seen = {}
		local function note(kind)
			local trace = debug.traceback()
			table.insert(seen, `{kind} {string.find(trace, "putPlain", 1, true) ~= nil}`)
		end
		local vec = setmetatable({}, {
			__index = function()
				note("vector")
				return 1
			end,
		})
		local num = setmetatable({}, {
			__idiv = function()
				note("u32")
				return 0
			end,
		})
		local kinds = { t.Vector3(), t.U32, t.U16, t.U8 }
		for r = 0, 3 do
			local shape = {}
			for i, key in { "a", "b", "c", "d" } do
				shape[key] = kinds[(i + r - 1) % 4 + 1]
			end
			local P = H.Codec(shape, "C2S").Private.Plan
			local fast = Writer.FlatStruct(P)
			local value = {}
			for i = 1, P.N do
				value[P.Keys[i]] = if P.Ops[i] == Ops.VEC3 then vec elseif P.Ops[i] == Ops.U32 then num else 1
			end
			run(fast, value)
		end
		local all = {}
		for _, line in seen do
			all[line] = (all[line] or 0) + 1
		end
		expect(all).toEqual({ ["u32 true"] = 4, ["vector true"] = 9 })
	end)

	-- Codec/Flat writes angles directly, so its rounding and wrap must agree with
	-- Quant.AngleIndex.
	it("writes an angle at the step the scope writer writes, at the wrap too", function()
		local P = H.Codec({ angle = t.Angle, n = t.U8 }, "C2S").Private.Plan
		local fast = Writer.FlatStruct(P)
		local function generic(s, b, c, v)
			return Writer.WriteScope(P, s, b, c, v)
		end
		local turn = 2 * math.pi
		local angles = { 0, -0, 1.5, 7, -0.25, math.pi, turn, turn - 1e-12, turn * 65535.5 / 65536, 1e6, -1e6, 0 / 0 }
		-- For these angles, % can give a remainder below zero or beyond one turn.
		-- Truncation can miss by one step and failing to wrap can miss by more.
		local far = { 59216246609908320, -2.9549679093729075e19, 3.6461084649211986e25, 6.9810826740833484e31, 1e300 }
		table.move(far, 1, #far, #angles + 1, angles)
		for _, angle in angles do
			local value = { angle = angle, n = 1 }
			expectSame(`angle {angle}`, { run(fast, value) }, { run(generic, value) })
		end
	end)
end)

-- Small flat structs can read flags and fields without the scope loop.
describe("specialised small-struct decoder (Reader.Decoder)", function()
	local shapes = {
		{ damage = t.U16, crit = t.Bool, weapon = t.U8 },
		{ a = t.U8 },
		{ a = t.F32, b = t.U16, c = t.U8, d = t.I16 },
		{ x = t.Bool, y = t.Bool, z = t.Bool, w = t.Bool, v = t.F32 },
		{ on = t.Bool, pos = t.Vector3(), speed = t.F32 },
		{ hp = t.Int(-5, 300), charge = t.Float(0, 1, 1 / 255), angle = t.Angle, t1 = t.Bool },
		{ big = t.U32, wide = t.F64, small = t.I8, tiny = t.U24 },
		{ id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle },
		{ lo = t.Float(-1, 1), h = t.F16, q = t.F24, raw = t.Raw.F32 },
		{ at = t.Timestamp, n = t.U8, on = t.Bool },
		-- A fifth flag or field, a string, or header bits for an enum or Optional keep
		-- the scope reader in use.
		{ a = t.Bool, b = t.Bool, c = t.Bool, d = t.Bool, e = t.Bool, f = t.U8 },
		{ a = t.U8, b = t.U8, c = t.U8, d = t.U8, e = t.U8 },
		{ a = t.U8, s = t.String(4) },
		{ kind = t.Enum("a", "b", "c"), n = t.U8 },
		{ a = t.U8, o = t.Optional(t.U8), on = t.Bool },
	}
	-- These f32 patterns represent NaN, positive infinity and negative infinity.
	local WILD32 = { 0x7FC00000, 0x7F800000, 0xFF800000 }

	local function shown(v: any): any
		if type(v) == "number" then
			return if v ~= v then "nan" else v
		elseif type(v) == "vector" then
			return `vector({shown(v.X)}, {shown(v.Y)}, {shown(v.Z)})`
		elseif type(v) == "table" then
			local out = {}
			for key, x in v do
				out[key] = shown(x)
			end
			return out
		end
		return v
	end

	-- Start at byte 1 and write into slot 2 of a marked table to catch misplaced
	-- writes. Leave stale failure fields on the reader to check
	-- that the decoder resets them.
	local function decoded(decode, bytes: buffer, limit: number, skip: boolean): { any }
		local r = Reader.New()
		Reader.Reset(r, bytes, 0, limit, {}, 0, "S2C")
		r.Skip = skip
		r.FailStatus, r.FailPath = 99, "stale"
		local out = { "a", "b", "c" }
		local st, c = decode(r, 1, out, 2)
		return { st, c, out[1], shown(out[2]), out[3], r.FailStatus, r.FailPath or false, r.HeapUsed }
	end

	it("decodes, notes and refuses exactly like the scope reader, at every truncation, read or skipped", function()
		local rng = Random.new(151)
		for _, shape in shapes do
			local codec = H.Codec(shape, "S2C")
			local P = codec.Private.Plan
			-- Use the scope reader as Reader.Decoder does for other plans.
			local function generic(r, c, out, at)
				r.FailStatus = 0
				r.FailPath = nil
				local st, c2, v = Reader.ReadField(P, r, c, 0, 0)
				if st ~= 0 then
					return st, c2
				end
				st = r.FailStatus
				if st == 0 and not r.Skip then
					out[at] = v
				end
				return st, c2
			end
			local size = (codec.Size.MaxSize :: number) + 2
			for _ = 1, 120 do
				local bytes = buffer.create(1 + size)
				for i = 0, size do
					buffer.writeu8(bytes, i, rng:NextInteger(0, 255))
				end
				if rng:NextNumber() < 0.5 then
					-- Clear the high bits so fewer padding bits are set.
					buffer.writeu8(bytes, 1, rng:NextInteger(0, 15))
				end
				for _ = 1, if size >= 4 then rng:NextInteger(0, 2) else 0 do
					local at = rng:NextInteger(1, size - 3)
					buffer.writeu32(bytes, at, WILD32[rng:NextInteger(1, #WILD32)])
				end
				for limit = 0, buffer.len(bytes) do
					for _, skip in { false, true } do
						expect(decoded(codec.Decode, bytes, limit, skip)).toEqual(decoded(generic, bytes, limit, skip))
					end
				end
			end
		end
	end)

	it("gives each decode a table of its own and reads the bench crowd's golden body", function()
		local codec = H.Codec({ id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle }, "S2C")
		local value = { id = 7, seq = 65535, pos = vector.create(1.5, -2, 3), yaw = math.pi }
		local bytes = H.Encode(codec, value)
		local _, _, a = H.Decode(codec, bytes)
		local _, _, b = H.Decode(codec, bytes)
		local first, second = a[1], b[1]
		expect(first == second).toBe(false)
		expect(table.isfrozen(first)).toBe(false)
		expect(first).toEqual(second)
		expect(first.id).toBe(7)
		expect(first.seq).toBe(65535)
		expect(first.pos).toBe(vector.create(1.5, -2, 3))
		expect(math.abs(first.yaw - math.pi) < 1e-4).toBe(true)
		first.id = 8
		local _, _, c = H.Decode(codec, bytes)
		expect(c[1].id).toBe(7)
	end)
end)

describe("UTF-8 ASCII prefix", function()
	it("preserves every byte policy across chunk boundaries and buffer offsets", function()
		local function reference(text, allowControl, noRichText)
			local ok, accepted = pcall(function()
				for _, cp in utf8.codes(text) do
					if cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then
						return false
					end
					if noRichText and cp == 0x3C then
						return false
					end
					if
						not allowControl
						and (
							(cp < 32 and cp ~= 9 and cp ~= 10)
							or (cp >= 0x7F and cp <= 0x9F)
							or (cp >= 0x202A and cp <= 0x202E)
							or (cp >= 0x2066 and cp <= 0x2069)
						)
					then
						return false
					end
				end
				return true
			end)
			return ok and accepted
		end
		for _, allowControl in { false, true } do
			for _, noRichText in { false, true } do
				for byte = 0, 255 do
					for position = 0, 8 do
						local text = string.rep("A", position) .. string.char(byte) .. "       z"
						local b = buffer.fromstring("xxx" .. text .. "\255")
						expect(Utf8.Buffer(b, 3, #text, allowControl, noRichText)).toBe(
							reference(text, allowControl, noRichText)
						)
					end
				end
				for _, tail in
					{
						utf8.char(0x80),
						utf8.char(0x202A),
						utf8.char(0x2069),
						utf8.char(0x10FFFF),
						"\237\160\128",
						"\240\128\128\128",
						"\226\130",
						"\244\144\128\128",
					}
				do
					for position = 0, 8 do
						local text = string.rep("a", position) .. tail .. "suffix"
						expect(Utf8.Buffer(buffer.fromstring(text), 0, #text, allowControl, noRichText)).toBe(
							reference(text, allowControl, noRichText)
						)
					end
				end
			end
		end
	end)
end)

describe("scope strings", function()
	it("matches the field writer across optional values, growth, policies and following fixed fields", function()
		for _, direction in { "S2C", "C2S" } do
			local codec = H.Codec({
				a = t.Optional(t.String(512)),
				b = t.String(512),
				c = t.U16,
				d = t.Optional(t.String(512)),
				e = t.U32,
			}, direction)
			local P = codec.Private.Plan
			local generic = table.clone(P)
			generic.Ops, generic.Subs = table.clone(P.Ops), table.clone(P.Subs)
			for i, plan in P.Subs do
				if plan.Op == Ops.STRING or plan.Op == Ops.OPT then
					-- An identity wrapper routes the same body through
					-- the general field writer.
					generic.Ops[i] = Ops.WRAP
					generic.Subs[i] = {
						Op = Ops.WRAP,
						Inner = plan,
						ToWire = function(v)
							return v
						end,
					}
				end
			end
			local function fast(s, b, c, value)
				return Writer.WriteScope(P, s, b, c, value)
			end
			local function slow(s, b, c, value)
				return Writer.WriteScope(generic, s, b, c, value)
			end
			for _, text in
				{
					"",
					"x",
					string.rep("x", 127),
					string.rep("x", 128),
					string.rep("x", 512),
					string.rep("x", 513),
					"a\0b",
					"\255",
					false,
					9,
					{},
				}
			do
				for _, present in { false, true } do
					local value = {
						a = if present then text else nil,
						b = text,
						c = 65535,
						d = if present then text else nil,
						e = 4294967295,
					}
					expectSame(direction, { run(fast, value) }, { run(slow, value) })
				end
			end
		end
	end)
end)

describe("arrays of fixed-width scalars (one Put / Get loop per array)", function()
	local items = {
		t.U8,
		t.U16,
		t.U24,
		t.U32,
		t.I8,
		t.I16,
		t.I32,
		t.F16,
		t.F32,
		t.F64,
		t.Angle,
		t.Int(-5, 300),
		t.Float(0, 1, 1 / 255),
		t.Float(-10, 10),
	}

	it("write, refuse and throw exactly like the element-by-element field writer", function()
		local rng = Random.new(23)
		for _, item in items do
			local P = H.Codec(t.Array(item, 8), "C2S").Private.Plan
			local I = P.Item
			local function arrayPath(s, b, c, v)
				return Writer.WriteValue(P, s, b, c, v)
			end
			local function elementPath(s, b, c, v)
				local n = #v
				if c + 4 > s.Cap then
					b = Writer.Grow(s, c + 4, c)
				end
				c = Writer.VarUInt(b, c, n)
				for j = 1, n do
					local st
					b, c, st = Writer.WriteValue(I, s, b, c, v[j])
					if st then
						return b, c, st
					end
				end
				return b, c, nil
			end
			for _ = 1, 1500 do
				local value = table.create(8)
				for j = 1, rng:NextInteger(0, 8) do
					local v = probe(rng)
					value[j] = if v == nil then 0 else v
				end
				local a, b = { run(arrayPath, value) }, { run(elementPath, value) }
				for i = 1, 3 do
					if a[i] ~= b[i] then
						error(`{Node.Describe(I.Node)}: result {i} differs: {tostring(a[i])} vs {tostring(b[i])}`)
					end
				end
			end
		end
	end)

	it("refuse a Vector3 with any non-finite component exactly like the element-by-element field writer", function()
		local P = H.Codec(t.Array(t.Vector3(), 8), "C2S").Private.Plan
		local I = P.Item
		local function arrayPath(s, b, c, v)
			return Writer.WriteValue(P, s, b, c, v)
		end
		local function elementPath(s, b, c, v)
			b = Writer.Grow(s, c + 4 + 12 * #v, c)
			c = Writer.VarUInt(b, c, #v)
			for j = 1, #v do
				local st
				b, c, st = Writer.WriteValue(I, s, b, c, v[j])
				if st then
					return b, c, st
				end
			end
			return b, c, nil
		end
		for axis = 1, 3 do
			for _, bad in { 0 / 0, math.huge, -math.huge, 3.5e38 } do
				local xyz = { 1, 2, 3 }
				xyz[axis] = bad
				local value = { vector.create(4, 5, 6), vector.create(xyz[1], xyz[2], xyz[3]) }
				local a, b = { run(arrayPath, value) }, { run(elementPath, value) }
				expect(a[3]).never.toBeNil()
				for i = 1, 3 do
					expect(a[i]).toBe(b[i])
				end
			end
		end
		local fine = { vector.create(1, -2, 3.5), vector.zero }
		local a, b = { run(arrayPath, fine) }, { run(elementPath, fine) }
		expect(a[1] and a[3] == nil).toBe(true)
		expect(a[2] == b[2] and b[3] == nil).toBe(true)
	end)

	it("refuse a non-finite F32 or Vector3 component when decoding, in Skip mode too", function()
		local Status = require(Signet.Core.Const).Status
		local function bytesOf(values: { number }): buffer
			local b = buffer.create(1 + 4 * #values)
			buffer.writeu8(b, 0, #values // (if #values % 3 == 0 and #values > 3 then 3 else 1))
			for i, x in values do
				buffer.writef32(b, 1 + 4 * (i - 1), x)
			end
			return b
		end
		for _, bad in { 0 / 0, math.huge, -math.huge } do
			local floats = H.Codec(t.Array(t.F32, 8), "C2S")
			local vectors = H.Codec(t.Array(t.Vector3(), 8), "C2S")
			for at = 1, 3 do
				local f = { 1, 2, 3 }
				f[at] = bad
				local v = { 1, 2, 3, 4, 5, 6 }
				v[3 + at] = bad
				for _, skip in { false, true } do
					local options = { Skip = skip }
					expect((H.Decode(floats, bytesOf(f), nil, options))).toBe(Status.NonFinite)
					expect((H.Decode(vectors, bytesOf(v), nil, options))).toBe(Status.NonFinite)
				end
			end
		end
	end)

	it("decode what was encoded, in Skip mode too, and refuse a truncated array", function()
		for _, item in items do
			local codec = H.Codec(t.Array(item, 8), "C2S")
			local value = { 0, 0, 0 }
			local bytes = H.Encode(codec, value)
			local status, c, out = H.Decode(codec, bytes)
			expect(status).toBe(0)
			expect(c).toBe(buffer.len(bytes))
			expect(#out[1]).toBe(3)
			local skipStatus, skipC, skipped = H.Decode(codec, bytes, nil, { Skip = true })
			expect(skipStatus).toBe(0)
			expect(skipC).toBe(buffer.len(bytes))
			expect(skipped[1]).toBeNil()
			local short = buffer.create(buffer.len(bytes) - 1)
			buffer.copy(short, 0, bytes, 0, buffer.len(short))
			expect((H.Decode(codec, short))).never.toBe(0)
		end
	end)
end)

describe("bool arrays (row-table kernels)", function()
	-- After the length varint, the writer puts element j in bit (j - 1) % 8 of body
	-- byte (j - 1) // 8.
	local function expected(bytes: buffer, n: number): { boolean }
		local at = buffer.len(bytes) - (n + 7) // 8
		local list = table.create(n)
		for j = 1, n do
			list[j] = buffer.readu8(bytes, at + (j - 1) // 8) // 2 ^ ((j - 1) % 8) % 2 == 1
		end
		return list
	end

	it("encode each flag at its own bit, and refuse anything but a boolean at every position", function()
		local codec = H.Codec(t.Array(t.Bool, 32), "S2C")
		for _, n in { 8, 19 } do
			for k = 1, n do
				local list = table.create(n, false)
				list[k] = true
				local want = table.create(1 + (n + 7) // 8, "00")
				want[1] = string.format("%02x", n)
				want[2 + (k - 1) // 8] = string.format("%02x", 2 ^ ((k - 1) % 8))
				expect(H.Hex(H.Encode(codec, list) :: buffer)).toBe(table.concat(want, " "))
				for _, other in { 1, 0, "true", {} } :: { any } do
					list[k] = other
					expect((select(3, H.Encode(codec, list)))).toBe(H.Status.EncodeFail)
				end
			end
		end
	end)

	it("decode every byte value at every bit position the same way interpreted and native", function()
		local codec = H.Codec(t.Array(t.Bool, 2048), "S2C")
		for _, n in { 0, 1, 7, 8, 9, 15, 16, 17, 2048 } do
			-- At full length, byte x at position x covers all 256 values. Repeat with
			-- the sequence shifted by one byte.
			for shift = 0, 1 do
				local list = table.create(n)
				for j = 1, n do
					local x = ((j - 1) // 8 + shift) % 256
					list[j] = x // 2 ^ ((j - 1) % 8) % 2 == 1
				end
				local bytes = H.Encode(codec, list) :: buffer
				local want = expected(bytes, n)
				for _, interpreted in { false, true } do
					local st, c, out = H.Decode(codec, bytes, nil, { Interpreted = interpreted })
					expect(st).toBe(0)
					expect(c).toBe(buffer.len(bytes))
					expect(out[1]).toEqual(want)
					expect(#out[1]).toBe(n)
				end
			end
		end
	end)

	it("keep the padding check and Skip mode in both kernels", function()
		local codec = H.Codec(t.Array(t.Bool, 64), "S2C")
		-- With n = 9, the first byte is full and bit 1 of the last byte is padding.
		local padded = buffer.create(3)
		buffer.writeu8(padded, 0, 9)
		buffer.writeu8(padded, 1, 0xa5)
		buffer.writeu8(padded, 2, 0x03)
		for _, interpreted in { false, true } do
			for _, skip in { false, true } do
				local st, c, out = H.Decode(codec, padded, nil, { Interpreted = interpreted, Skip = skip })
				expect(st).toBe(H.Status.Padding)
				expect(c).toBe(3)
				expect(out[1]).toBeNil()
			end
			buffer.writeu8(padded, 2, 0x01)
			local st, _, out = H.Decode(codec, padded, nil, { Interpreted = interpreted })
			expect(st).toBe(0)
			expect(out[1]).toEqual({ true, false, true, false, false, true, false, true, true })
			buffer.writeu8(padded, 2, 0x03)
		end
	end)
end)

describe("specialised tuple encoders (Codec/Arity)", function()
	local kinds = { t.U8, t.U16, t.F32 }

	it("shares stateless encoders without sharing stream state", function()
		local function check(nodes)
			local first = H.Args(nodes, "C2S")
			local second = H.Args(nodes, "S2C")
			expect(first.Encode).toBe(second.Encode)
			local bytes = H.Encode(first, 1, 2)
			H.Encode(second, 7, 8)
			expect(buffer.tostring(H.Encode(first, 1, 2))).toBe(buffer.tostring(bytes))
		end
		for _, a in kinds do
			check({ a })
			for _, b in kinds do
				check({ a, b })
			end
		end
	end)

	it("one and two plain arguments match the scope writer", function()
		local rng = Random.new(17)
		local function check(nodes)
			local codec = H.Args(nodes, "C2S")
			local P = codec.Private.Plan
			local function generic(s, b, c, ...)
				return Writer.WriteScope(P, s, b, c, { ... })
			end
			for _ = 1, 2000 do
				local a1, a2 = probe(rng), probe(rng)
				expectSame("tuple", { run(codec.Encode, a1, a2) }, { run(generic, a1, a2) })
			end
		end
		for _, a in kinds do
			check({ a })
			for _, b in kinds do
				check({ a, b })
			end
		end
	end)

	it("keeps the golden 5 B (u8, f32) body", function()
		local bytes = H.Encode(H.Args({ t.U8, t.F32 }, "C2S"), 7, 1.5)
		expect(H.Hex(bytes)).toBe("07 00 00 c0 3f")
	end)
end)

describe("specialised tuple decoders (Codec/Arity)", function()
	local kinds = { t.U8, t.U16, t.F32 }
	local SIZE = { [t.U8] = 1, [t.U16] = 2, [t.F32] = 4 }
	-- These f32 patterns represent NaN, positive infinity and negative infinity.
	local WILD = { 0x7FC00000, 0x7F800000, 0xFF800000 }

	-- Start at byte 1 and write into slots 2 and 3 of a marked table. Leave stale
	-- failures on the reader so both decoders must reset them.
	local function decoded(decode, bytes: buffer, limit: number, skip: boolean): { any }
		local r = Reader.New()
		Reader.Reset(r, bytes, 0, limit, {}, 0, "C2S")
		r.Skip = skip
		r.FailStatus, r.FailPath = 99, "stale"
		local out = { "a", "b", "c", "d" }
		local st, c = decode(r, 1, out, 2)
		local function shown(x: any): any
			return if x ~= x then "nan" else x
		end
		return { st, c, out[1], shown(out[2]), shown(out[3]), out[4], r.FailStatus, r.FailPath or false, r.HeapUsed }
	end

	it("one and two plain arguments match the scope reader, at every truncation, read or skipped", function()
		local rng = Random.new(23)
		local function check(nodes)
			local codec = H.Args(nodes, "C2S")
			local P = codec.Private.Plan
			-- Use the scope reader as Arity.Decoder does for other tuples.
			local function generic(r, c, out, at)
				r.FailStatus = 0
				r.FailPath = nil
				local st, c2 = Reader.ReadScope(P, r, c, if r.Skip then {} else out, at - 1)
				if st ~= 0 then
					return st, c2
				end
				return r.FailStatus, c2
			end
			local total = 0
			for _, node in nodes do
				total += SIZE[node]
			end
			for _ = 1, 150 do
				local bytes = buffer.create(1 + total + 2)
				for i = 0, buffer.len(bytes) - 1 do
					buffer.writeu8(bytes, i, rng:NextInteger(0, 255))
				end
				local at = 1
				for _, node in nodes do
					if node == t.F32 and rng:NextNumber() < 0.3 then
						buffer.writeu32(bytes, at, WILD[rng:NextInteger(1, #WILD)])
					end
					at += SIZE[node]
				end
				for limit = 0, buffer.len(bytes) do
					for _, skip in { false, true } do
						expect(decoded(codec.Decode, bytes, limit, skip)).toEqual(decoded(generic, bytes, limit, skip))
					end
				end
			end
		end
		for _, a in kinds do
			check({ a })
			for _, b in kinds do
				check({ a, b })
			end
		end
	end)

	it("reads what the golden bodies hold, notes a NaN by its argument and writes nothing when skipped", function()
		local pair = H.Args({ t.U16, t.F32 }, "C2S")
		local bytes = buffer.create(7)
		buffer.writeu16(bytes, 1, 0x1234)
		buffer.writef32(bytes, 3, 1.5)
		expect(decoded(pair.Decode, bytes, 7, false)).toEqual({ 0, 7, "a", 0x1234, 1.5, "d", 0, false, 0 })
		expect(decoded(pair.Decode, bytes, 7, true)).toEqual({ 0, 7, "a", "b", "c", "d", 0, false, 0 })
		expect(decoded(pair.Decode, bytes, 6, false)).toEqual({ H.Status.Truncated, 1, "a", "b", "c", "d", 0, false, 0 })
		buffer.writeu32(bytes, 3, 0x7FC00000)
		local st = H.Status.NonFinite
		expect(decoded(pair.Decode, bytes, 7, false)).toEqual({ st, 7, "a", 0x1234, "nan", "d", st, "t.F32", 0 })
		local swapped = H.Args({ t.F32, t.U8 }, "C2S")
		buffer.writeu32(bytes, 1, 0xFF800000)
		buffer.writeu8(bytes, 5, 200)
		expect(decoded(swapped.Decode, bytes, 7, false)).toEqual({ st, 6, "a", -math.huge, 200, "d", st, "t.F32", 0 })
		-- A Bool argument needs a header byte, so this tuple
		-- still uses the scope reader.
		local flagged = H.Args({ t.Bool, t.U8 }, "C2S")
		buffer.writeu8(bytes, 1, 1)
		buffer.writeu8(bytes, 2, 9)
		expect(decoded(flagged.Decode, bytes, 7, false)).toEqual({ 0, 3, "a", true, 9, "d", 0, false, 0 })
	end)
end)

describe("columnar decode with header templates", function()
	local function arrayOf(fields)
		return t.Array(t.Struct(fields), 64)
	end

	local function sample(fields, rng: Random, n: number)
		local list = {}
		for i = 1, n do
			local e = {}
			for key, field in fields do
				e[key] = if field == t.Bool then rng:NextNumber() < 0.5 else rng:NextInteger(0, 255)
			end
			list[i] = e
		end
		return list
	end

	it("decodes exactly what the op-list path decodes, for 0..6 flags", function()
		local rng = Random.new(3)
		for flags = 0, 6 do
			local fields = { hp = t.U8, id = t.U16 }
			for j = 1, flags do
				fields["f" .. j] = t.Bool
			end
			local codec = H.Codec(arrayOf(fields), "S2C")
			local P = codec.Private.Plan
			expect(P.Layout).never.toBeNil()
			expect(P.Layout.Templates ~= nil).toBe(flags >= 1 and flags <= 4)
			local opList = table.clone(P)
			opList.Layout = nil
			local list = sample(fields, rng, 40)
			local bytes = H.Encode(codec, list)
			local function read(plan)
				local r = Reader.New()
				Reader.Reset(r, bytes, 0, buffer.len(bytes), {}, 0, "S2C")
				local st, c, v = Reader.ReadField(plan, r, 0, 0, 0)
				return st, c, v, r
			end
			local stA, cA, a, rA = read(P)
			local stB, cB, b, rB = read(opList)
			expect(stA).toBe(0)
			expect(stB).toBe(0)
			expect(cA).toBe(cB)
			expect(rA.FailStatus).toBe(0)
			expect(rA.HeapUsed).toBe(rB.HeapUsed)
			expect(H.DeepEqual(a, b)).toBe(true)
			expect(H.DeepEqual(a, list)).toBe(true)
		end
	end)

	it("gives every element its own writable table", function()
		local fields = { hp = t.U8, a = t.Bool, b = t.Bool }
		local codec = H.Codec(arrayOf(fields), "S2C")
		local list = { { hp = 1, a = true, b = false }, { hp = 2, a = true, b = false } }
		local out = H.RoundTrip(codec, list)
		expect(table.isfrozen(out[1])).toBe(false)
		expect(out[1] ~= out[2]).toBe(true)
		out[1].a = false
		out[1].extra = 5
		local again = H.RoundTrip(codec, list)
		expect(again[1].a).toBe(true)
		expect(again[1].extra).toBeNil()
	end)

	it("flags non-zero padding bits as a value error and keeps the frame parseable", function()
		local fields = { hp = t.U8, a = t.Bool, b = t.Bool }
		local codec = H.Codec(arrayOf(fields), "S2C")
		local bytes = H.Encode(codec, { { hp = 1, a = true, b = true } })
		buffer.writeu8(bytes, 1, 0xFF) -- set bits 2 through 7 in the first header
		local st, c, _, r = H.Decode(codec, bytes)
		expect(st).toBe(H.Status.Padding)
		expect(c).toBe(buffer.len(bytes))
		expect(r.FailStatus).toBe(H.Status.Padding)
		-- Skip mode must check padding even though it allocates no output.
		local st2 = H.Decode(codec, bytes, nil, { Skip = true })
		expect(st2).toBe(H.Status.Padding)
	end)
end)

describe("lazy compiled codecs", function()
	it("materialise Encode / Decode / Explain / Private on first access, then are plain tables", function()
		local codec = H.Codec({ a = t.U8, b = t.String(8) }, "S2C")
		expect(rawget(codec, "Encode")).toBeNil()
		expect(getmetatable(codec)).never.toBeNil()
		expect(codec.Size.MaxSize).toBe(1 + 1 + 8)
		expect(codec.Explain({ a = 300, b = "x" })).toMatch("data.a")
		expect(rawget(codec, "Encode")).never.toBeNil()
		expect(rawget(codec, "Private").Plan).never.toBeNil()
		expect(getmetatable(codec)).toBeNil()
		expect(codec.Unknown).toBeNil()
	end)

	it("serve a frozen codec from a side table", function()
		local codec = H.Codec({ a = t.U8 }, "S2C")
		table.freeze(codec)
		local bytes = H.Encode(codec, { a = 9 })
		expect(H.Hex(bytes)).toBe("09")
		expect(codec.Private.Plan).never.toBeNil()
		expect(codec.Encode).toBe(codec.Encode)
	end)

	it("check every define-time error eagerly, before any plan exists", function()
		local ok, err = pcall(H.Codec, { a = { b = t.Int(5, 1) } }, "S2C", "Combat.X")
		expect(ok).toBe(false)
		expect(err).toBe(
			"Signet: Combat.X.a.b: t.Int(5, 1) needs whole-number bounds with min <= max and |bound| <= 2^53"
		)
		local okArgs, errArgs = pcall(H.Args, { t.U8, t.Float(0, 1, 0) }, "C2S")
		expect(okArgs).toBe(false)
		expect(errArgs).toMatch("^Signet: Test%.X%[2%]: ")
	end)

	it("refuse a container of zero-size elements in both directions (the checks are direction-free)", function()
		-- A single Instance case needs 0 bytes from server to client because the
		-- reference travels as a vararg. The reverse direction needs 2 bytes.
		local schema = t.Array(t.Variant({ Hit = t.Instance.Part }), 8)
		for _, dir in { "S2C", "C2S" } do
			local ok, err = pcall(H.Codec, schema, dir, "Combat.X")
			expect(ok).toBe(false)
			expect(err).toMatch("has no wire size")
		end
	end)
end)

describe("interned constructors", function()
	it("return one node for identical calls and distinct nodes otherwise", function()
		expect(t.String(32)).toBe(t.String(32))
		expect(t.String(32)).never.toBe(t.String(33))
		expect(t.String()).toBe(t.String())
		-- Studio uses LengthDefaulted for its advisory.
		expect(t.String()).never.toBe(t.String(256))
		expect(t.String(32, { NoRichText = true })).never.toBe(t.String(32))
		expect(t.Optional(t.U8)).toBe(t.Optional(t.U8))
		expect(t.Array(t.U16, 16)).toBe(t.Array(t.U16, 16))
		expect(t.Array(t.U16, 16)).never.toBe(t.Array(t.U16, 17))
		expect(t.Array(t.U16)).never.toBe(t.Array(t.U16, 256))
		expect(t.Float(0, 1, 1 / 255)).toBe(t.Float(0, 1, 1 / 255))
		expect(t.Float(0, 1, 1 / 255)).never.toBe(t.Float(0, 1, 1 / 256))
		expect(t.Float(0, 1)).never.toBe(t.Float(0, 1, nil, { Clamp = true }))
		expect(t.Int(0, 9)).toBe(t.Int(0, 9))
		expect(t.Vector3()).toBe(t.Vector3())
		expect(t.Vector3(t.Angle)).toBe(t.Vector3(t.Angle))
		expect(t.Vector3(t.Angle)).never.toBe(t.Vector3())
		expect(t.Buffer(10)).toBe(t.Buffer(10))
		expect(t.Unknown(10)).toBe(t.Unknown(10))
		-- NaN cannot serve as a cache key. Net.Define must still reject the parameter.
		local nan = t.Float(0 / 0, 1)
		expect(nan).never.toBe(t.Float(0 / 0, 1))
		expect((pcall(H.Codec, nan))).toBe(false)
	end)
end)

describe("schema analysis and canonical digests", function()
	local function member(schema, options)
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
			Options = table.freeze(opts),
		}
	end

	it("pins protocol 1's member and define hashes", function()
		local hit = member({ target = t.Instance.BasePart, damage = t.U16, crit = t.Bool })
		expect(Canon.Hex(Canon.MemberHash(hit))).toBe(PINNED_HIT)
		local snapshot = member(t.Array({ id = t.U16, pos = t.Vector3(), alive = t.Bool }, 128), {
			Delivery = "Unreliable",
		})
		snapshot.Path = "Snapshot"
		snapshot.Kind = "ToClient"
		snapshot.C2S, snapshot.S2C = false, true
		expect(Canon.Hex(Canon.MemberHash(snapshot))).toBe(PINNED_SNAPSHOT)
		expect(Canon.Hex(Canon.DefineHash("Combat", { hit, snapshot }))).toBe(PINNED_DEFINE)
	end)

	it("keeps every intermediate an exact integer below 2^32", function()
		local rng = Random.new(5)
		for _ = 1, 500 do
			local fields = {}
			for _ = 1, rng:NextInteger(1, 6) do
				fields["k" .. rng:NextInteger(1, 1e6)] = t.Float(rng:NextNumber(-1e6, 0), rng:NextNumber(1, 1e6))
			end
			local info = Analysis.Of(Node.Normalize(fields, "X"))
			for _, d in { info.D0, info.D1 } do
				expect(d == d // 1 and d >= 0 and d < 2 ^ 32).toBe(true)
			end
			local h0, h1 = Canon.MemberHash(member(fields, { Cost = rng:NextNumber() }))
			expect(h0 == h0 // 1 and h0 >= 0 and h0 < 2 ^ 32).toBe(true)
			expect(h1 == h1 // 1 and h1 >= 0 and h1 < 2 ^ 32).toBe(true)
		end
	end)

	it("depends on the content only: shared, interned and fresh identical nodes digest the same", function()
		-- Building each field through Node.Make bypasses interning and memoisation for
		-- comparison with the constructors.
		local fresh = Node.Make({
			Kind = "Struct",
			Fields = table.freeze({
				name = Node.Make({ Kind = "String", MaxLength = 32 }),
				hp = Node.Make({ Kind = "Optional", Inner = t.U16 }),
			}),
			FieldOrder = table.freeze({ "hp", "name" }),
		})
		local built = Node.Normalize({ name = t.String(32), hp = t.Optional(t.U16) }, "X")
		expect(fresh).never.toBe(built)
		expect(Canon.Hex(Canon.NodeDigest(fresh))).toBe(Canon.Hex(Canon.NodeDigest(built)))
		-- Clamping affects only the sender, so neither t.Clamp nor the Float option
		-- changes the wire digest.
		expect(Canon.Hex(Canon.NodeDigest(t.Clamp(t.F16)))).toBe(Canon.Hex(Canon.NodeDigest(t.F16)))
		expect(Canon.Hex(Canon.NodeDigest(t.Float(0, 1, 0.5, { Clamp = true })))).toBe(
			Canon.Hex(Canon.NodeDigest(t.Float(0, 1, 0.5)))
		)
		-- Every change to the wire format must change the digest.
		local seen = {}
		for _, schema in
			{
				{ name = t.String(32), hp = t.Optional(t.U16) },
				{ name = t.String(33), hp = t.Optional(t.U16) },
				{ name = t.String(32), hp = t.U16 },
				{ name = t.String(32), hq = t.Optional(t.U16) },
				{ name = t.String(32, { NoRichText = true }), hp = t.Optional(t.U16) },
				{ name = t.String(32), hp = t.Optional(t.U16), extra = t.Bool },
				{ name = t.Buffer(32), hp = t.Optional(t.U16) },
				{ name = t.String(32), hp = t.Optional(t.I16) },
			}
		do
			local hex = Canon.Hex(Canon.NodeDigest(Node.Normalize(schema, "X")))
			expect(seen[hex]).toBeNil()
			seen[hex] = true
		end
	end)

	it("reuses the analysis record as the SizeInfo (frozen, no copy per codec)", function()
		local node = Node.Normalize({ a = t.U8, b = t.U16 }, "X")
		local size = Size.Of(node, "S2C")
		-- Without binding tags, both directions can share one size record.
		expect(size).toBe(Size.Of(node, "C2S"))
		expect(table.isfrozen(size)).toBe(true)
		expect(size.MinSize).toBe(3)
		local refs = Node.Normalize({ a = t.U8, part = t.Instance.Part }, "X")
		expect(Size.Of(refs, "C2S").MaxSize).toBe(Size.Of(refs, "S2C").MaxSize + 2)
		expect(Size.Of(t.Bool, "S2C").MinSize).toBe(1)
		expect(Size.Of(t.Bool, "S2C").MinElemBits).toBe(1)
	end)

	it("bounds containers of zero-byte elements per ref (RefAmp)", function()
		local handles = t.Array(t.Handle(t.Instance.Model), 64)
		-- The array slot costs 16 bytes and the handle wrapper costs 112.
		expect(Size.Of(handles, "S2C").RefAmp).toBe(16 + 112)
		expect(Size.Of(t.Array(t.Instance.Part, 64), "S2C").RefAmp).toBe(16)
		-- Each client reference here has a 2-byte binding tag, so no
		-- element has zero wire size.
		expect(Size.Of(t.Array(t.Instance.Part, 64), "C2S").RefAmp).toBe(0)
		expect(Size.Of(t.Set(t.Handle(t.Instance.Model), 8), "S2C").RefAmp).toBe(2 * 32 + 112)
		expect(Size.Of(t.Array(t.U8, 8), "S2C").RefAmp).toBe(0)
		-- Scopes and wrappers must preserve the same RefAmp.
		expect(Size.Of(t.Struct({ list = handles, n = t.U8 }), "S2C").RefAmp).toBe(128)
		expect(Size.Of(t.Optional(handles), "S2C").RefAmp).toBe(128)
		expect(Size.OfArgs({ t.U8, handles }, "S2C").RefAmp).toBe(128)
	end)
end)

describe("require-time loading", function()
	itLune("leaves the native Quant and Utf8 to the engine: require(Signet) and Net.Define never load them", function()
		local requireFresh, loaded = TestHost.Raw.NewRequireScope()
		local Net = requireFresh(Signet)
		local tt = Net.T
		Net.Define("RequireTime", {
			Move = Net.ToServer(tt.Struct({
				at = tt.Float(0, 1, 1 / 255),
				speed = tt.Float(-10, 10),
				heading = tt.Angle,
				pos = tt.Vector3(tt.F16),
				name = tt.String(16),
			})),
			State = Net.Value(tt.Struct({ label = tt.String(32), hp = tt.F24 }), { Default = { label = "", hp = 0 } }),
			Ask = Net.Call(tt.String(8), tt.Array(tt.Float(0, 100, 0.5), 4)),
		}, { Audience = "Everyone" })
		expect(loaded(Signet.Codec.Ops)).toBe(true)
		expect(loaded(Signet.Codec.Validate)).toBe(true)
		for _, name in { "Quant", "Utf8", "Refs", "Generic", "Writer", "Reader" } do
			expect(`{name}: {loaded(Signet.Codec[name])}`).toBe(`{name}: false`)
		end
	end)

	it("keeps Quant's define-time helpers as Codec/Ops' functions", function()
		expect(Quant.FloatSteps).toBe(Ops.FloatSteps)
		expect(Quant.F24Max).toBe(Ops.F24Max)
		expect(Ops.FloatSteps(0, 1, 1 / 255)).toBe(255)
		expect(Ops.Width(Ops.FloatSteps(0, 100, 0.5))).toBe(1)
		expect(Ops.F32Up(0.1) >= 0.1 and Ops.F32Down(0.1) <= 0.1).toBe(true)
	end)
end)

describe("UDim and UDim2 without a component table", function()
	it("refuse a non-finite scale on either axis, alone and in a struct", function()
		local bad = { 0 / 0, math.huge, -math.huge }
		for _, codec in { H.Codec(t.UDim2), H.Codec(t.Struct({ a = t.U8, size = t.UDim2 })) } do
			local wrap = codec.Private.Plan.Op == Ops.STRUCT
			for _, x in bad do
				for _, v in { UDim2.new(x, 1, 0, 2), UDim2.new(0, 1, x, 2) } do
					local _, _, st = H.Encode(codec, if wrap then { a = 1, size = v } else v)
					expect(st).never.toBeNil()
				end
			end
			local fine = UDim2.new(0.5, -10, 1, 24)
			local got = H.RoundTrip(codec, if wrap then { a = 1, size = fine } else fine)
			expect(if wrap then got.size else got).toEqual(fine)
		end
		for _, x in bad do
			local _, _, st = H.Encode(H.Codec(t.UDim), UDim.new(x, 3))
			expect(st).never.toBeNil()
		end
	end)
end)

describe("a stream made empty", function()
	it("takes a reference as its first write and keeps it when it grows", function()
		local codec = H.Codec(t.Struct({ a = t.Instance.Folder, b = t.String(400) }))
		local state = H.Writer.NewStream(0)
		local folder = Instance.new("Folder")
		local text = string.rep("x", 300)
		local _, at, status = codec.Encode(state, state.Buf, 0, { a = folder, b = text })
		expect({ at > 300, state.RefN, state.Refs[1] == folder, status == nil }).toEqual({ true, 1, true, true })
	end)
end)
