--!nonstrict
-- Compare columnar reads and writes of fixed-size structs with each element's codec.
-- Bytes, charges, values, refusals and the first fault in damaged bytes must agree.
-- Lists of strings or small enums and maps have their own loops to check the same way.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t, Status = H.T, H.Status
local Ops = require(H.Signet.Codec.Ops)

local rng = Random.new(20261229)
local function rand(n: number): number
	return rng:NextInteger(0, n - 1)
end
local function pick(list)
	return list[rand(#list) + 1]
end

local THREE, SIXTEEN, FORTY = { "red", "green", "blue" }, {}, {}
for i = 1, 40 do
	FORTY[i] = `member {i}`
	if i <= 16 then
		SIXTEEN[i] = `m{i}`
	end
end
local NUMBERS = { 0 / 0, math.huge, -1e30, 1e30, -1, 0.5, 70000, "7", {}, true }
local VECTORS = { vector.create(0 / 0, 0, 0), vector.create(0, 1e30, 0), vector.create(1, 2, -math.huge), 5, {}, "x" }
local MEMBERS = { "pink", 1, true, 0 / 0, {} }
local function member(list)
	return function()
		return pick(list)
	end
end
-- Each field supplies a schema, a valid value and invalid examples.
local FIELDS = {
	{ t.U8, member({ 0, 1, 255 }), NUMBERS },
	{ t.F32, member({ 0, -1.5, 3e38 }), NUMBERS },
	{ t.F16, member({ 0, -1.5, 65504, 6e-8, 0.1 }), NUMBERS },
	{ t.F24, member({ 0, -1.5, 1e9, 1e-12, 0.1 }), NUMBERS },
	{ t.U24, member({ 0, 65536, 16777215 }), NUMBERS },
	{ t.I24, member({ 0, -8388608, 8388607 }), NUMBERS },
	{ t.Raw.F32, member({ 0, math.huge, 2 }), { "x", {} } },
	{ t.Angle, member({ 0, 3, -20, 1e6 }), NUMBERS },
	{ t.Int(-5, 1000), member({ -5, 0, 1000 }), NUMBERS },
	{ t.Float(0, 100, 0.5), member({ 0, 0.2, 99.9, 100 }), NUMBERS },
	{ t.Float(-1, 0.3), member({ -1, 0, 0.3 }), NUMBERS },
	{ t.Vector3(), member({ vector.zero, vector.create(1, -2, 3) }), VECTORS },
	{ t.Vector3(t.F24), member({ vector.zero, vector.create(1, -2, 300), vector.create(-0.1, 1e-11, 9) }), VECTORS },
	{ t.Vector3(t.Float(-9, 9, 0.01)), member({ vector.zero, vector.create(1, -2, 9) }), VECTORS },
	{ t.Bool, member({ true, false }), { 1, "true" } },
	{ t.Bool, member({ true, false }), { 0, {} } },
	{ t.Enum(table.unpack(THREE)), member(THREE), MEMBERS },
	{ t.Enum(table.unpack(THREE)), member(THREE), MEMBERS },
	{ t.Enum(table.unpack(SIXTEEN)), member(SIXTEEN), MEMBERS },
	{ t.Enum(table.unpack(FORTY)), member(FORTY), MEMBERS },
	{ t.Literal("one"), member({ "one" }), MEMBERS },
	{ t.Literal(1, 2, 3), member({ 1, 2, 3 }), { 4, "1", {} } },
}

local function reference(codec)
	local plan = codec.Private.Plan
	plan.Layout, plan.ItemsWriter, plan.ItemsReader = nil, false, false
	-- The codec chose columns when it built Encode, so rebuild the writer after
	-- clearing the layout.
	return {
		Encode = H.Writer.Encoder(plan),
		Decode = codec.Decode,
		Direction = codec.Direction,
		Private = codec.Private,
	}
end

local function randomStruct(): (any, any)
	local fields, kinds = {}, {}
	for i = 1, 1 + rand(9) do
		local key = `k{i}`
		kinds[key] = pick(FIELDS)
		fields[key] = kinds[key][1]
	end
	return fields, kinds
end

local function sameEncode(fast, slow, value, where: string): buffer?
	local a, _, sa, wa = H.Encode(fast, value)
	local b, _, sb, wb = H.Encode(slow, value)
	-- One writer may throw where the other returns a refusal. Both senders take the
	-- message from Explain.
	if (sa == nil) ~= (sb == nil) then
		error(`{where}: encode status {tostring(sa)} vs {tostring(sb)}`)
	elseif sa == nil and (buffer.tostring(a) ~= buffer.tostring(b) or wa.Heap ~= wb.Heap) then
		error(`{where}: bytes or heap differ\n{H.Hex(a)} {wa.Heap}\n{H.Hex(b)} {wb.Heap}`)
	end
	return a
end

local function sameDecode(fast, slow, bytes: buffer, where: string): number
	local status = 0
	for _, options in { {}, { Skip = true } } do
		local sa, ca, va, ra = H.Decode(fast, bytes, nil, options)
		local sb, cb, vb, rb = H.Decode(slow, bytes, nil, options)
		status = sa
		if sa ~= sb or ca ~= cb or ra.FailPath ~= rb.FailPath or ra.HeapUsed ~= rb.HeapUsed then
			error(
				`{where}: {sa} at {ca}, {tostring(ra.FailPath)}, heap {ra.HeapUsed} vs {sb} at {cb}, `
					.. `{tostring(rb.FailPath)}, heap {rb.HeapUsed}`
			)
		elseif not H.DeepEqual(va[1], vb[1]) then
			error(`{where}: decoded values differ`)
		end
	end
	return status
end

describe("Codec/WideColumns", function()
	it("writes and reads random lists of structs as the per-element path does", function()
		local laid, faults, members = 0, 0, 0
		for round = 1, 250 do
			local direction = if round % 2 == 0 then "C2S" else "S2C"
			local fields, kinds = randomStruct()
			local ok, fast = pcall(H.Codec, t.Array(t.Struct(fields), 24), direction)
			if not ok or fast.Private.Plan.Layout == nil then
				continue
			end
			laid += 1
			local slow = reference(H.Codec(t.Array(t.Struct(fields), 24), direction))
			for _ = 1, 4 do
				local where = `round {round}, {direction}`
				local value = {}
				for i = 1, rand(20) do
					value[i] = {}
					for key, kind in kinds do
						value[i][key] = kind[2]()
					end
				end
				local bytes = sameEncode(fast, slow, value, where) :: buffer
				assert(bytes, where)
				expect(sameDecode(fast, slow, bytes, where)).toBe(0)
				local len = buffer.len(bytes)
				for _ = 1, 6 do
					local hostile = buffer.create(len)
					buffer.copy(hostile, 0, bytes)
					for _ = 1, 1 + rand(4) do
						buffer.writeu8(hostile, rand(len), pick({ 0, 127, 128, 255, rand(256) }))
					end
					local status = sameDecode(fast, slow, hostile, where .. ", hostile")
					faults += if status ~= 0 then 1 else 0
					members += if status == Status.BadEnum then 1 else 0
				end
				if #value > 0 then
					for key, kind in kinds do
						local bad = table.clone(value)
						local at = rand(#bad) + 1
						bad[at] = table.clone(bad[at])
						bad[at][key] = pick(kind[3])
						sameEncode(fast, slow, bad, `{where}, invalid {key}`)
						bad[at][key] = nil
						sameEncode(fast, slow, bad, `{where}, missing {key}`)
					end
				end
			end
		end
		expect(laid > 150).toBe(true)
		expect(faults > 300).toBe(true)
		expect(members > 20).toBe(true)
	end)

	it("lays out up to 24 header bits, and leaves more to the per-element path", function()
		local function fields(bools: number)
			local out = { e = t.Enum(table.unpack(SIXTEEN)), n = t.F24, m = t.F64 }
			local value = { e = "m16", n = 1.5, m = 2 }
			for i = 1, bools do
				out[`b{i}`] = t.Bool
				value[`b{i}`] = i % 3 == 0
			end
			return t.Array(t.Struct(out), 8), value
		end
		for bools, laid in { [6] = true, [20] = true, [21] = false } do
			local schema, value = fields(bools)
			local codec = H.Codec(schema)
			expect({ bools, codec.Private.Plan.RowBits }).toEqual({ bools, bools + 4 })
			expect({ bools, codec.Private.Plan.Layout ~= nil }).toEqual({ bools, laid })
			local list = { value, value, value, value, value }
			local bytes = sameEncode(codec, reference(H.Codec((fields(bools)))), list, `{bools} bools`) :: buffer
			local _, _, out = H.Decode(codec, bytes)
			expect(out[1]).toEqual(list)
		end
	end)

	it("refuses an element that is no table, though it has the fields", function()
		-- Roblox Instances are userdata, so the stand-in supplies
		-- the names through __index.
		local part = newproxy(true)
		getmetatable(part).__index = { Name = "red", Transparency = 0 }
		local codec = H.Codec(t.Array(t.Struct({ Name = t.Enum(table.unpack(THREE)), Transparency = t.F16 }), 4))
		expect(codec.Private.Plan.Layout).never.toBeNil()
		local _, _, status = H.Encode(codec, { { Name = "red", Transparency = 0 }, part })
		expect(status).toBe(Status.EncodeFail)
	end)

	it("names the fault that comes first in the bytes, whichever column finds one first", function()
		-- The bytes put a (0 to 1000) before b (f24). Break b in the first element and
		-- a in the second to test which failure comes first.
		local codec = H.Codec(t.Array(t.Struct({ a = t.Int(0, 1000), b = t.F24 }), 4), "C2S")
		local bytes = H.Encode(codec, { { a = 1, b = 2 }, { a = 3, b = 4 } }) :: buffer
		buffer.writeu8(bytes, 1 + 4, 127)
		buffer.writeu16(bytes, 1 + 5, 65535)
		local status, cursor, out, r = H.Decode(codec, bytes)
		expect({ status, cursor, out[1] == nil }).toEqual({ Status.NonFinite, 1 + 2 * 5, true })
		expect(r.FailPath).toBe("t.F24")
	end)

	it("keeps a plain column failure on the list without building an item reader", function()
		local codec = H.Codec(t.Array(t.Struct({ a = t.Bool, x = t.F32, z = t.F64 }), 96), "C2S")
		local bytes, _, _, s = H.Encode(codec, table.create(96, { a = false, x = 1, z = 2 }))
		local size = buffer.len(bytes)
		buffer.writef64(bytes, size - 8, math.huge)
		for _, skip in { false, true } do
			local status, cursor, out, r = H.Decode(codec, bytes, nil, { Skip = skip })
			expect({ status, cursor, out[1] == nil }).toEqual({ Status.NonFinite, size, true })
			expect(r.HeapUsed).toBe(if skip then 0 else s.Heap)
			expect(r.FailPath).toBe("t.Array(struct, 96)")
		end
		expect(codec.Private.Plan.ItemsReader).toBeNil()
	end)

	it("orders bad columns by element, then by field, without a second list reader", function()
		local function schema()
			return t.Array(t.Struct({ a = t.F32, b = t.Enum("x", "y", "z"), c = t.Int(3, 5), d = t.F24 }), 9)
		end
		local fast, slow = H.Codec(schema(), "C2S"), reference(H.Codec(schema(), "C2S"))
		local plan = fast.Private.Plan
		expect(plan.RowBits).toBe(2)
		expect(plan.Layout).never.toBeNil()
		local bytes = H.Encode(fast, table.create(9, { a = 0, b = "x", c = 4, d = 0 })) :: buffer
		-- The count and 3 header bytes precede 9 bodies of 8 bytes each.
		local function fault(status: number)
			expect(sameDecode(fast, slow, bytes, "first bad element")).toBe(status)
		end
		buffer.writef32(bytes, 4 + 8 * 8, math.huge)
		fault(Status.NonFinite)
		buffer.writeu8(bytes, 4 + 6 * 8 + 4, 255)
		fault(Status.Range)
		buffer.writeu8(bytes, 4 + 5 * 8 + 7, 127)
		fault(Status.NonFinite)
		buffer.writeu8(bytes, 2, 12) -- sixth element, before c and d
		fault(Status.BadEnum)
		buffer.writef32(bytes, 4 + 5 * 8, math.huge) -- before b in that same element
		fault(Status.NonFinite)
		-- Padding takes precedence over every element's errors.
		buffer.writeu8(bytes, 3, 4)
		fault(Status.Padding)
		expect(plan.ItemsReader).toBeNil()
	end)

	it("formats only the first error when several columns are invalid", function()
		local Validate = require(H.Signet.Codec.Validate)
		local fields = {}
		for i = 1, 12 do
			fields["x" .. i] = t.Int(0, 100)
		end
		local codec = H.Codec(t.Array(t.Struct(fields), 8), "C2S")
		local bytes = buffer.fromstring("\2" .. string.rep("\255", 24))
		local original, calls = Validate.Describe, 0
		Validate.Describe = function(node)
			calls += 1
			return original(node)
		end
		local ok, st, cursor, _, r = pcall(H.Decode, codec, bytes)
		Validate.Describe = original
		expect({ ok, st, cursor }).toEqual({ true, Status.Range, 25 })
		expect(calls).toBe(1)
		expect(r.FailPath).toBe("t.Int(0, 100)")
	end)

	it("keeps the public decode error for a plain column", function()
		local Net = require(H.Signet)
		local schema = t.Array(t.Struct({ ok = t.Bool, x = t.F32 }), 96)
		local bytes = Net.Encode(schema, { { ok = true, x = 1 } })
		buffer.writef32(bytes, buffer.len(bytes) - 4, math.huge)
		expect(Net.Decode(schema, bytes).Error).toBe(
			"the bytes do not decode as this schema (NonFinite at t.Array(struct, 96))"
		)
	end)

	it("reads generated rows once and in the original order for newly columnar lists", function()
		local function schema()
			return t.Array(t.Struct({ a = t.U8, b = t.F24, state = t.Enum("go", "wait") }), 5)
		end
		local codec = H.Codec(schema())
		local reads = 0
		local generated = setmetatable({}, {
			__len = function()
				return 2
			end,
			__index = function()
				reads += 1
				return { a = reads, b = reads, state = "go" }
			end,
		})
		local result = H.RoundTrip(codec, generated)
		expect(reads).toBe(2)
		expect(result).toEqual({ { a = 1, b = 1, state = "go" }, { a = 2, b = 2, state = "go" } })
		local calls = {}
		local function row(id)
			return setmetatable({}, {
				__index = function(_, k)
					table.insert(calls, k .. id)
					return if k == "state" then "wait" else #calls
				end,
			})
		end
		local rows = { row(1), row(2) }
		local a, _, _, sa = H.Encode(codec, rows)
		local trace = table.concat(calls, " ")
		table.clear(calls)
		local b, _, _, sb = H.Encode(reference(H.Codec(schema())), rows)
		expect(trace).toBe(table.concat(calls, " "))
		expect(H.Hex(a)).toBe(H.Hex(b))
		expect(sa.Heap).toBe(sb.Heap)
	end)

	it("keeps component lookups in element order for values that supply vector fields", function()
		for _, field in { t.Vector3(), t.Vector3(t.Angle), t.Vector3(t.F24) } do
			local function schema()
				return t.Array(t.Struct({ a = field, b = field, n = t.U24 }), 4)
			end
			local calls = {}
			local function proxy(id)
				return setmetatable({}, {
					__index = function(_, k)
						table.insert(calls, k .. id)
						return #calls * 0.1
					end,
				})
			end
			local rows = { { a = proxy(1), b = proxy(2), n = 1 }, { a = proxy(3), b = proxy(4), n = 2 } }
			local a = H.Encode(H.Codec(schema()), rows)
			local trace = table.concat(calls, " ")
			table.clear(calls)
			local b = H.Encode(reference(H.Codec(schema())), rows)
			expect(trace).toBe(table.concat(calls, " "))
			expect(H.Hex(a)).toBe(H.Hex(b))
		end
	end)

	it("preserves the buffer a custom field sees after a short string with an enum header", function()
		local custom = t.Custom({
			Id = "ObserveSize",
			MinSize = 1,
			MaxSize = 1,
			Write = function(b, c)
				buffer.writeu8(b, c, buffer.len(b))
				return 1
			end,
			Read = function(b, c)
				return buffer.readu8(b, c), 1
			end,
		})
		local function schema()
			return t.Array(t.Struct({ a = t.Enum("a", "b"), name = t.String(32), z = custom }), 4)
		end
		local fast, slow = H.Codec(schema()), reference(H.Codec(schema()))
		local rows = { { a = "b", name = string.rep("x", 12), z = 1 } }
		-- The 1-byte length brings the total to exactly 16 bytes. Reserving four grows
		-- the buffer before Write runs.
		sameEncode(fast, slow, rows, "custom after string")
	end)

	it("skips column loops for empty lists, including inside another list", function()
		local row = t.Struct({ x = t.F24, kind = t.Enum("a", "b", "c"), ok = t.Bool })
		local codec = H.Codec(t.Array(t.Array(row, 32), 64))
		local layout = codec.Private.Plan.Item.Layout
		local visits = 0
		setmetatable(layout.Cols, {
			__iter = function(cols)
				visits += 1
				return next, cols
			end,
		})
		local empty = table.create(64, {})
		local bytes, _, _, s = H.Encode(codec, empty)
		expect(buffer.tostring(bytes)).toBe("\64" .. string.rep("\0", 64))
		local st, cursor, out, r = H.Decode(codec, bytes)
		expect({ st, cursor, r.HeapUsed }).toEqual({ 0, 65, s.Heap })
		expect(out[1]).toEqual(empty)
		expect(out[1][1] == out[1][2]).toBe(false)
		expect(visits).toBe(0)
		local required = H.Codec(t.Array(row, 32, { Min = 1 }))
		expect((H.Decode(required, buffer.fromstring("\0")))).toBe(Status.Range)
		expect((select(3, H.Encode(required, {})))).toBe(Status.EncodeFail)
	end)

	it("builds the new flag templates only when a read needs element tables", function()
		local row = t.Struct({ id = t.U16, x = t.F24, a = t.Bool, b = t.Bool, c = t.Bool, d = t.Bool })
		local codec = H.Codec(t.Array(row, 12))
		local layout = codec.Private.Plan.Layout
		local value = { { id = 7, x = 1.5, a = true, b = false, c = false, d = true } }
		local bytes = H.Encode(codec, value)
		expect((H.Decode(codec, bytes, nil, { Skip = true }))).toBe(0)
		expect((H.Decode(codec, buffer.fromstring("\0")))).toBe(0)
		expect(layout.Templates).toBeNil()
		local _, _, out = H.Decode(codec, bytes)
		expect(out[1]).toEqual(value)
		expect(#layout.Templates).toBe(16)
		local templates = layout.Templates
		H.Decode(codec, bytes)
		expect(layout.Templates == templates).toBe(true)
	end)

	it("writes lists of texts and of small enums, and maps, as their elements alone", function()
		local texts = { "", "a", "Iron Sword", string.rep("y", 127), string.rep("z", 128), string.rep("w", 300) }
		for _, direction in { "S2C", "C2S" } do
			for _, case in
				{
					{ t.String(300), texts },
					{ t.Enum(table.unpack(THREE)), { "red", "blue", "green", "red" } },
					{ t.Enum(table.unpack(SIXTEEN)), SIXTEEN },
				}
			do
				local one, list = H.Codec(case[1], direction), H.Codec(t.Array(case[1], 16), direction)
				local want, heap = string.char(#case[2]), Ops.ChargeTable + Ops.ChargeSlot * #case[2]
				for _, value in case[2] do
					local body, _, _, s = H.Encode(one, value)
					want ..= buffer.tostring(body :: buffer)
					heap += s.Heap
				end
				local bytes, _, _, s = H.Encode(list, case[2])
				expect(buffer.tostring(bytes :: buffer) == want).toBe(true)
				expect(s.Heap).toBe(heap)
				local status, cursor, out, r = H.Decode(list, bytes :: buffer)
				expect({ status, cursor, r.HeapUsed }).toEqual({ 0, #want, heap })
				expect(out[1]).toEqual(case[2])
			end
			for _, case in
				{
					{ t.String(300), t.U32, "Gem", 70000 },
					{ t.String(300), t.String(300), string.rep("k", 200), string.rep("v", 299) },
					{ t.U16, t.F24, 9, 1.5 },
					{ t.Enum(table.unpack(THREE)), t.Struct({ on = t.Bool }), "blue", { on = true } },
				}
			do
				local key, _, _, ks = H.Encode(H.Codec(case[1], direction), case[3])
				local value, _, _, vs = H.Encode(H.Codec(case[2], direction), case[4])
				local map = H.Codec(t.Map(case[1], case[2], 8), direction)
				local bytes, _, status, s = H.Encode(map, { [case[3]] = case[4] })
				expect(status).toBeNil()
				local want = "\1" .. buffer.tostring(key :: buffer) .. buffer.tostring(value :: buffer)
				expect(buffer.tostring(bytes :: buffer) == want).toBe(true)
				expect(s.Heap - ks.Heap - vs.Heap).toBe(Ops.TableRetained(1, 0))
				local st, cursor, out, r = H.Decode(map, bytes :: buffer)
				expect({ st, cursor, r.HeapUsed }).toEqual({ 0, #want, s.Heap })
				expect(out[1]).toEqual({ [case[3]] = case[4] })
				-- Any cut leaves an incomplete body that the reader must refuse.
				for size = 0, #want - 1 do
					local cut = buffer.create(size)
					buffer.copy(cut, 0, bytes :: buffer, 0, size)
					expect({ size, (H.Decode(map, cut)) ~= 0 }).toEqual({ size, true })
				end
			end
			-- Try an invalid value and enough entries to exhaust
			-- the stream's initial space.
			local prices = H.Codec(t.Map(t.String(8), t.U32, 64), direction)
			expect((select(3, H.Encode(prices, { a = 1, b = -1 })))).toBe(Status.EncodeFail)
			local many = {}
			for i = 1, 60 do
				many[`k{i}`] = i * 100000
			end
			local _, _, out = H.Decode(prices, H.Encode(prices, many) :: buffer)
			expect(out[1]).toEqual(many)
		end
	end)

	it("refuses bad members and texts of those lists with the status they have alone", function()
		local enums = H.Codec(t.Array(t.Enum(table.unpack(THREE)), 8), "C2S")
		local function status(codec, text: string): (number, number)
			local st, cursor = H.Decode(codec, buffer.fromstring(text))
			return st, cursor
		end
		expect({ status(enums, "\3\0\1\2") }).toEqual({ 0, 4 })
		expect({ status(enums, "\3\0\3\2") }).toEqual({ Status.BadEnum, 4 })
		expect({ status(enums, "\3\0\4\3") }).toEqual({ Status.Padding, 4 })
		expect({ status(enums, "\3\3\4\0") }).toEqual({ Status.BadEnum, 4 })
		expect((H.Decode(enums, buffer.fromstring("\2\0\3"), nil, { Skip = true }))).toBe(Status.BadEnum)
		-- The bit row can name a fourth choice even though the enum has only three.
		local rows = H.Codec(t.Array(t.Struct({ e = t.Enum(table.unpack(THREE)), n = t.U8 }), 8), "C2S")
		expect({ status(rows, "\2\6\1\1") }).toEqual({ 0, 4 })
		expect({ status(rows, "\2\7\1\1") }).toEqual({ Status.BadEnum, 4 })
		local _, _, refused = H.Encode(enums, { "red", "pink" })
		expect(refused).toBe(Status.EncodeFail)

		local texts = H.Codec(t.Array(t.String(4, { Min = 1 }), 8), "C2S")
		expect({ status(texts, "\2\1a\2" .. "bc") }).toEqual({ 0, 6 })
		expect({ status(texts, "\2\1a\5" .. "bcdef") }).toEqual({ Status.CountOverMax, 4 })
		expect({ status(texts, "\2\1a\4" .. "bc") }).toEqual({ Status.Truncated, 4 })
		expect({ status(texts, "\2\0\1b") }).toEqual({ Status.Range, 4 })
		expect({ status(texts, "\2\1\255\1b") }).toEqual({ Status.String, 5 })
		for _, bad in { "", "abcde", 5, "\255" } do
			local _, _, why = H.Encode(texts, { "ok", bad })
			expect(why).toBe(Status.EncodeFail)
		end
	end)
end)
