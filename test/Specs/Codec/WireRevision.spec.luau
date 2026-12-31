--!nonstrict
-- Array elements share a header row. Nested structs can share their enclosing header.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local Status = H.Status

local function hex(codec, ...)
	local bytes, _, st = H.Encode(codec, ...)
	assert(st == nil, `encode failed: {tostring(st)}`)
	return H.Hex(bytes)
end

local function plan(codec)
	return codec.Private.Plan
end

-- Native, interpreted and skipped reads must agree on the status.
local function status(codec, text: string): number
	local bytes = H.Bytes(text)
	local st = H.Decode(codec, bytes)
	local interpreted = H.Decode(codec, bytes, nil, { Interpreted = true })
	local skipped = H.Decode(codec, bytes, nil, { Skip = true })
	assert(st == interpreted and st == skipped, `statuses differ: {st} / {interpreted} / {skipped}`)
	return st
end

-- Check the decoded value in both readers and the final cursor when
-- skipping. Return the bytes.
local function roundTrip(codec, value): buffer
	local decoded, bytes = H.RoundTrip(codec, value)
	expect(H.DeepEqual(decoded, value)).toBe(true)
	local st, c, out = H.Decode(codec, bytes, nil, { Interpreted = true })
	expect(st).toBe(0)
	expect(c).toBe(buffer.len(bytes))
	expect(H.DeepEqual(out[1], value)).toBe(true)
	local st2, c2 = H.Decode(codec, bytes, nil, { Skip = true })
	expect(st2).toBe(0)
	expect(c2).toBe(buffer.len(bytes))
	return bytes
end

local Columnar = t.Struct({ id = t.U16, x = t.F32, on = t.Bool, up = t.Bool })
local Generic = t.Struct({ name = t.String(8), score = t.U32, on = t.Bool })

describe("bit rows", function()
	it("writes a columnar array's flags as one row after the count, then the fields", function()
		local codec = H.Codec(t.Array(Columnar, 8))
		expect(plan(codec).RowBits).toBe(2)
		expect(plan(codec).MinElemBits).toBe(6 * 8 + 2)
		-- Each element puts on in bit 0 and up in bit 1. The pairs 01, 10
		-- and 11 give 0b11_10_01.
		expect(hex(codec, {
			{ id = 10, x = 0, on = true, up = false },
			{ id = 11, x = 0, on = false, up = true },
			{ id = 12, x = 0, on = true, up = true },
		})).toBe("03 39 0a 00 00 00 00 00 0b 00 00 00 00 00 0c 00 00 00 00 00")
		expect(hex(codec, {})).toBe("00")
	end)

	it("writes a generic struct array's header bits as one row, then each element's body", function()
		local codec = H.Codec(t.Array(Generic, 8))
		expect(plan(codec).RowBits).toBe(1)
		expect(plan(codec).Layout).toBeNil()
		expect(hex(codec, {
			{ name = "a", score = 1, on = true },
			{ name = "", score = 2, on = false },
			{ name = "bc", score = 3, on = true },
		})).toBe("03 05 01 61 01 00 00 00 00 02 00 00 00 02 62 63 03 00 00 00")
	end)

	it("keeps a header per element where the row would raise the heap bound or the body is empty", function()
		-- A struct of Bools has no body bytes to cover the cost of its table. Each
		-- element keeps its header byte.
		local bools = H.Codec(t.Array(t.Struct({ p = t.Bool, q = t.Bool }), 4))
		expect(plan(bools).RowBits).toBeNil()
		expect(hex(bools, { { p = true, q = false }, { p = false, q = true } })).toBe("02 01 02")
		-- With a 1-byte body and two flags in a shared row, each 176-byte table would
		-- cost just 1.25 wire bytes. That ratio exceeds half the limit.
		local small = H.Codec(t.Array(t.Struct({ id = t.U8, on = t.Bool, up = t.Bool }), 8))
		expect(plan(small).RowBits).toBeNil()
		expect(hex(small, { { id = 1, on = true, up = false } })).toBe("01 01 01")
		-- A single flag with a 1-byte body stays within the limit.
		local one = H.Codec(t.Array(t.Struct({ id = t.U8, on = t.Bool }), 8))
		expect(plan(one).RowBits).toBe(1)
		expect(hex(one, { { id = 1, on = true }, { id = 2, on = false } })).toBe("02 01 01 02")
	end)

	it("round trips rows whose elements straddle bytes, wide rows and nested hoisted structs", function()
		local three = H.Codec(t.Array(t.Struct({ id = t.U16, x = t.F32, a = t.Bool, b = t.Bool, c = t.Bool }), 32))
		expect(plan(three).RowBits).toBe(3)
		local tenFields = { n = t.U32 }
		for i = 1, 10 do
			tenFields[string.format("b%02d", i)] = t.Bool
		end
		local ten = H.Codec(t.Array(t.Struct(tenFields), 16))
		expect(plan(ten).RowBits).toBe(10)
		local sixteen = {}
		for i = 1, 16 do
			sixteen[i] = string.format("v%02d", i)
		end
		local wideFields = { n = t.U32 }
		for i = 1, 10 do
			wideFields[string.format("e%02d", i)] = t.Enum(table.unpack(sixteen))
		end
		local wide = H.Codec(t.Array(t.Struct(wideFields), 8))
		expect(plan(wide).RowBits).toBe(40)
		local nested = H.Codec(t.Array(t.Struct({ on = t.Bool, sub = t.Struct({ off = t.Bool, n = t.U16 }) }), 32))
		expect(plan(nested).RowBits).toBe(2)
		-- A generator that loses its low bits in double precision makes every flag
		-- false and always chooses the first enum value. Random varies both.
		local rng = Random.new(7)
		local function rand(n: number): number
			return rng:NextInteger(0, n - 1)
		end
		for n = 0, 17 do
			local a, b, c = {}, {}, {}
			for i = 1, n do
				a[i] = { id = rand(65536), x = rand(1000), a = rand(2) == 1, b = rand(2) == 1, c = rand(2) == 1 }
				local row = { n = rand(4294967296) }
				for k = 1, 10 do
					row[string.format("b%02d", k)] = rand(2) == 1
				end
				b[i] = row
				c[i] = { on = rand(2) == 1, sub = { off = rand(2) == 1, n = rand(65536) } }
			end
			local bytes = roundTrip(three, a)
			expect(buffer.len(bytes)).toBe((if n < 128 then 1 else 2) + (n * 3 + 7) // 8 + n * 6)
			roundTrip(nested, c)
			if n <= 16 then
				bytes = roundTrip(ten, b)
				expect(buffer.len(bytes)).toBe(1 + (n * 10 + 7) // 8 + n * 4)
			end
			if n <= 8 then
				local w = {}
				for i = 1, n do
					local row = { n = rand(4294967296) }
					for k = 1, 10 do
						row[string.format("e%02d", k)] = sixteen[rand(16) + 1]
					end
					w[i] = row
				end
				bytes = roundTrip(wide, w)
				expect(buffer.len(bytes)).toBe(1 + n * 5 + n * 4)
			end
		end
	end)

	it("packs and reads a columnar row for every flag count and length", function()
		-- With three flags, an element's bits can cross a byte boundary.
		local rng = Random.new(11)
		for nflags = 1, 8 do
			local fields = { id = t.U16, x = t.F32 }
			local keys = {}
			for j = 1, nflags do
				keys[j] = string.format("f%d", j)
				fields[keys[j]] = t.Bool
			end
			local codec = H.Codec(t.Array(t.Struct(fields), 40))
			expect(plan(codec).RowBits).toBe(nflags)
			expect(plan(codec).Layout).never.toBeNil()
			for _, n in { 0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 33, 40 } do
				local list, row = {}, buffer.create((n * nflags + 7) // 8)
				for i = 1, n do
					local e = { id = i, x = 0 }
					for j = 1, nflags do
						local on = rng:NextInteger(0, 1) == 1
						e[keys[j]] = on
						if on then
							local k = (i - 1) * nflags + j - 1
							local at = k // 8
							buffer.writeu8(row, at, buffer.readu8(row, at) + 2 ^ (k % 8))
						end
					end
					list[i] = e
				end
				local bytes = roundTrip(codec, list)
				expect(buffer.len(bytes)).toBe(1 + buffer.len(row) + 6 * n)
				local got = buffer.create(buffer.len(row))
				buffer.copy(got, 0, bytes, 1, buffer.len(row))
				expect(H.Hex(got)).toBe(H.Hex(row))
			end
		end
	end)

	it("writes the per-element row path into a reused stream whose buffer holds old bytes", function()
		-- Unsupported item shapes exercise the fallback header writer.
		local sixteen = {}
		for i = 1, 16 do
			sixteen[i] = string.format("v%02d", i)
		end
		local wideFields, wideValue = { n = t.U32 }, { n = 7 }
		-- The 28 bits exceed what the loops and columns accept.
		for i = 1, 7 do
			wideFields[string.format("e%02d", i)] = t.Enum(table.unpack(sixteen))
			wideValue[string.format("e%02d", i)] = sixteen[i * 2]
		end
		local cases = {
			{
				t.Struct({ on = t.Bool, sub = t.Struct({ off = t.Bool, n = t.U16 }) }),
				{ on = true, sub = { off = false, n = 1 } },
				{ on = false, sub = { off = true, n = 2 } },
			},
			{
				t.Struct({ n = t.U16, e = t.Optional(t.Enum("a", "b", "c")), on = t.Bool }),
				{ n = 1, e = "b", on = true },
				{ n = 2, on = false },
			},
			{ t.Struct(wideFields), wideValue, wideValue },
		}
		for _, case in cases do
			local codec = H.Codec(t.Array(case[1], 16))
			expect(plan(codec).RowBits).never.toBeNil()
			local value = { case[2], case[3], case[2] }
			local fresh = hex(codec, value)
			expect(plan(codec).ItemsWriter).toBe(false)
			local s = H.Writer.NewStream(256)
			buffer.fill(s.Buf, 0, 255)
			for _ = 1, 2 do
				s.Heap, s.RefN = 0, 0
				local b, c, st = codec.Encode(s, s.Buf, 0, value)
				expect(st).toBeNil()
				local bytes = buffer.create(c)
				buffer.copy(bytes, 0, b, 0, c)
				expect(H.Hex(bytes)).toBe(fresh)
			end
		end
	end)

	it("refuses non-zero padding bits at the end of a row (canonical encoding)", function()
		local codec = H.Codec(t.Array(Columnar, 8))
		local body = " 0a 00 00 00 00 00 0b 00 00 00 00 00 0c 00 00 00 00 00"
		expect(status(codec, "03 39" .. body)).toBe(0)
		-- Bit 6 follows the 3 pairs of bits and must be clear.
		expect(status(codec, "03 79" .. body)).toBe(Status.Padding)
		expect(status(codec, "03 b9" .. body)).toBe(Status.Padding)
		local generic = H.Codec(t.Array(Generic, 8))
		local tail = " 01 61 01 00 00 00 00 02 00 00 00 02 62 63 03 00 00 00"
		expect(status(generic, "03 05" .. tail)).toBe(0)
		-- Bit 3 follows the 3 single bits and must be clear.
		expect(status(generic, "03 0d" .. tail)).toBe(Status.Padding)
		-- A full last byte has no padding.
		local eight = H.Codec(t.Array(t.Struct({ id = t.U16, x = t.F32, on = t.Bool }), 8))
		local list = {}
		for i = 1, 8 do
			list[i] = { id = i, x = 0, on = true }
		end
		expect(string.sub(hex(eight, list), 1, 5)).toBe("08 ff")
	end)

	it("rejects malformed rows: counts the bytes cannot hold, truncated bodies", function()
		local codec = H.Codec(t.Array(Columnar, 8))
		expect(status(codec, "05 39 0a")).toBe(Status.CountOverRemaining)
		expect(status(codec, "03 39 0a 00 00 00 00 00 0b 00 00 00 00 00 0c 00 00 00 00")).toBe(
			Status.CountOverRemaining
		)
		expect(status(codec, "09 00 00 00 00 00 00 00 00 00 00")).toBe(Status.CountOverMax)
		local generic = H.Codec(t.Array(Generic, 8))
		expect(status(generic, "03 05 01 61 01 00 00 00 00 02 00 00 00 07 62 63 03 00 00 00")).toBe(Status.Truncated)
		expect(status(generic, "02 01 01 61")).toBe(Status.CountOverRemaining)
	end)
end)

describe("hoisted struct headers", function()
	it("puts a nested struct's header bits in the enclosing header's spare bits", function()
		local codec = H.Codec({ flag = t.Bool, inner = { on = t.Bool, v = t.U16 } })
		expect(plan(codec).HeaderBytes).toBe(1)
		expect(plan(codec).Subs[1].Inline).toBe(true)
		expect(hex(codec, { flag = true, inner = { on = true, v = 9 } })).toBe("03 09 00")
		expect(hex(codec, { flag = false, inner = { on = true, v = 9 } })).toBe("02 09 00")
		roundTrip(codec, { flag = true, inner = { on = false, v = 300 } })
	end)

	it("puts an optional struct's bits after its presence bit, zero while it is absent", function()
		local codec = H.Codec({ a = t.Bool, o = t.Optional({ b = t.Bool, n = t.U16 }) })
		expect(hex(codec, { a = false, o = { b = true, n = 5 } })).toBe("06 05 00")
		expect(hex(codec, { a = true })).toBe("01")
		roundTrip(codec, { a = true, o = { b = false, n = 7 } })
		roundTrip(codec, { a = false })
	end)

	it("hoists through two levels and in tuples", function()
		local codec = H.Codec({ flag = t.Bool, opt = t.Optional({ a = t.Bool, deep = { b = t.Bool, n = t.U8 } }) })
		-- Bit 0 holds flag and bit 1 marks opt present. Bits 2 and 3
		-- hold opt.a and opt.deep.b.
		expect(hex(codec, { flag = true, opt = { a = false, deep = { b = true, n = 3 } } })).toBe("0b 03")
		expect(hex(codec, { flag = true })).toBe("01")
		roundTrip(codec, { flag = false, opt = { a = true, deep = { b = false, n = 200 } } })
		local args = H.Args({ t.Bool, t.Struct({ x = t.Bool, y = t.U16 }) })
		expect(hex(args, true, { x = true, y = 4 })).toBe("03 04 00")
		local st, c, out = H.Decode(args, H.Bytes("02 04 00"))
		expect(st).toBe(0)
		expect(c).toBe(3)
		expect(out[1]).toBe(false)
		expect(out[2]).toEqual({ x = true, y = 4 })
	end)

	it("keeps a nested struct's own header without spare bits or a body", function()
		local fields = { s = { x = t.Bool, n = t.U16 } }
		local value = { s = { x = true, n = 1 } }
		for i = 1, 8 do
			fields[string.format("b%d", i)] = t.Bool
			value[string.format("b%d", i)] = true
		end
		expect(hex(H.Codec(fields), value)).toBe("ff 01 01 00")
		expect(hex(H.Codec({ a = t.Bool, s = { b = t.Bool } }), { a = true, s = { b = true } })).toBe("01 01")
		-- A struct containing only flags keeps its own header because
		-- inlining needs a body byte.
		local bools = H.Codec({ a = t.Bool, n = t.U32, s = { b = t.Bool } })
		expect(plan(bools).Subs[2].Inline).toBeNil()
		expect(hex(bools, { a = true, n = 1, s = { b = true } })).toBe("01 01 00 00 00 01")
		-- Moving a field's header into a parent that has no header saves nothing, so
		-- the field keeps its own.
		expect(hex(H.Codec({ n = t.U8, s = { b = t.Bool, m = t.U8 } }), { n = 1, s = { b = true, m = 2 } })).toBe(
			"01 01 02"
		)
	end)

	it("refuses non-zero bits of an absent optional struct and bits past the header", function()
		local codec = H.Codec({ a = t.Bool, o = t.Optional({ b = t.Bool, n = t.U16 }) })
		expect(status(codec, "01")).toBe(0)
		expect(status(codec, "05")).toBe(Status.Padding)
		-- Bit 3 is padding after the 3 header bits.
		expect(status(codec, "09")).toBe(Status.Padding)
		expect(status(codec, "06 05")).toBe(Status.Truncated)
		local deep = H.Codec({ flag = t.Bool, opt = t.Optional({ a = t.Bool, deep = { b = t.Bool, n = t.U8 } }) })
		expect(status(deep, "09")).toBe(Status.Padding)
	end)

	it("sizes hoisted structs and rows exactly", function()
		local function size(schema)
			return H.Codec(schema).Size
		end
		local s = size({ flag = t.Bool, inner = { on = t.Bool, v = t.U16 } })
		expect(s.MinSize).toBe(3)
		expect(s.MaxSize).toBe(3)
		expect(s.HeaderBits).toBe(2)
		local o = size({ a = t.Bool, o = t.Optional({ b = t.Bool, n = t.U16 }) })
		expect(o.MinSize).toBe(1)
		expect(o.MaxSize).toBe(3)
		expect(size(t.Array(Columnar, 8)).MaxSize).toBe(1 + 2 + 8 * 6)
	end)
end)

describe("client-to-server heap bound", function()
	-- Minimal encodings maximise the ratio of retained heap to wire bytes.
	local function check(schema, value, want: { Row: number?, Hoist: boolean? })
		local codec = H.Codec(schema, "C2S")
		local p = plan(codec)
		if want.Row then
			expect(p.RowBits).toBe(want.Row)
		end
		if want.Hoist then
			local any = false
			for _, sub in (p.Item or p).Subs do
				if sub.Inline or (sub.Inner and sub.Inner.Inline) then
					any = true
				end
			end
			expect(any).toBe(true)
		end
		local bytes, refs, st, s = H.Encode(codec, value)
		expect(st).toBeNil()
		local dst, _, _, r = H.Decode(codec, bytes, refs)
		expect(dst).toBe(0)
		expect(r.HeapUsed).toBe(s.Heap)
		expect(r.HeapUsed <= codec.Size.MaxRetained).toBe(true)
		local len = buffer.len(bytes)
		if r.HeapUsed > (len + 1) * codec.Size.Amp then
			error(`{len} B retained {r.HeapUsed} B, above (len + 1) x Amp = {(len + 1) * codec.Size.Amp}`)
		end
	end

	local function many(max: number, element: any): { any }
		local list = table.create(max)
		for i = 1, max do
			list[i] = table.clone(element)
		end
		return list
	end

	it("holds for row arrays at their maximum length", function()
		for _, max in { 16, 255, 1000 } do
			check(t.Array({ id = t.U8, on = t.Bool }, max), many(max, { id = 0, on = false }), { Row = 1 })
			check(
				t.Array({ s = t.String(4), n = t.U16, b = t.Bool }, max),
				many(max, { s = "", n = 0, b = false }),
				{ Row = 1 }
			)
			check(t.Array({ s = t.String(4), b = t.Bool }, max), many(max, { s = "", b = false }), {})
			check(t.Array({ a = t.U8, b = t.Optional(t.U8) }, max), many(max, { a = 0 }), { Row = 1 })
			check(
				t.Array({ id = t.U16, x = t.F32, on = t.Bool, up = t.Bool }, max),
				many(max, { id = 0, x = 0, on = false, up = false }),
				{ Row = 2 }
			)
			-- Each element's nested struct shares the header. Its body and row bit
			-- cover its table.
			check(
				t.Array({ on = t.Bool, sub = { off = t.Bool, n = t.U16 } }, max),
				many(max, { on = false, sub = { off = false, n = 0 } }),
				{ Row = 2, Hoist = true }
			)
		end
	end)

	it("holds for hoisted structs and present or absent hoisted optional structs", function()
		check({ b = t.Bool, inner = { x = t.U8, on = t.Bool } }, { b = false, inner = { x = 0, on = false } }, {
			Hoist = true,
		})
		local opt = { n = t.U8, o = t.Optional({ x = t.U8, on = t.Bool }) }
		check(opt, { n = 0, o = { x = 0, on = false } }, { Hoist = true })
		check(opt, { n = 0 }, { Hoist = true })
		local bare = { o = t.Optional({ x = t.U8, on = t.Bool }) }
		check(bare, { o = { x = 0, on = false } }, { Hoist = true })
		check(bare, {}, { Hoist = true })
		local deep = { b = t.Bool, p = t.Optional({ a = t.Bool, q = { x = t.U8, on = t.Bool } }) }
		check(deep, { b = false, p = { a = false, q = { x = 0, on = false } } }, { Hoist = true })
		check(deep, { b = false }, { Hoist = true })
		local strings = { s = t.String(8), on = t.Bool, inner = { t = t.String(8), up = t.Bool } }
		check(strings, { s = "", on = false, inner = { t = "", up = false } }, { Hoist = true })
		local rows = t.Array({ on = t.Bool, o = t.Optional({ x = t.U8, up = t.Bool }) }, 255)
		check(rows, many(255, { on = false }), {})
		check(rows, many(255, { on = false, o = { x = 0, up = false } }), {})
	end)
end)
