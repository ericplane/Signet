--!nonstrict
-- Flat structs in an array travel column by column. These cases cover each column's
-- range, the values it refuses and the bit row for each flag count.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local FAIL = H.Status.EncodeFail

local INTEGERS = {
	{ "U8", t.U8, 0, 255 },
	{ "U16", t.U16, 0, 65535 },
	{ "U32", t.U32, 0, 4294967295 },
	{ "I8", t.I8, -128, 127 },
	{ "I16", t.I16, -32768, 32767 },
	{ "I32", t.I32, -2147483648, 2147483647 },
}
local NAMES = { "alive", "blocking", "crouching", "dashing", "emoting", "falling", "grounded", "hidden" }

local function columnar(fields, max: number)
	local codec = H.Codec(t.Array(t.Struct(fields), max))
	expect(codec.Private.Plan.Layout).never.toBeNil()
	return codec
end

describe("integer columns", function()
	it("write their whole range", function()
		for _, kind in INTEGERS do
			local name, schema, lo, hi = table.unpack(kind)
			local codec = columnar({ a = schema, b = t.U8 }, 4)
			for _, v in { lo, lo + 1, 0, 1, hi - 1, hi } do
				local got = H.RoundTrip(codec, { { a = v, b = 7 }, { a = hi, b = 8 }, { a = lo, b = 9 } })
				expect(`{name}: {got[1].a} {got[2].a} {got[3].a}`).toBe(`{name}: {v} {hi} {lo}`)
				expect({ got[1].b, got[2].b, got[3].b }).toEqual({ 7, 8, 9 })
			end
		end
	end)

	it("refuse every other number, in any row", function()
		for _, kind in INTEGERS do
			local name, schema, lo, hi = table.unpack(kind)
			local codec = columnar({ a = schema }, 4)
			local bad = { lo - 1, hi + 1, lo - 2 ^ 32, hi + 2 ^ 32, 2 ^ 53, -2 ^ 53, 2 ^ 64, 1e300 }
			for _, v in { lo + 0.5, hi + 0.5, hi - 0.5, 0.5, 1e-9, -1e-9, math.huge, -math.huge, 0 / 0 } do
				table.insert(bad, v)
			end
			for _, v in bad do
				for at = 1, 3 do
					local list = { { a = lo }, { a = hi }, { a = 1 } }
					list[at].a = v
					local _, _, status = H.Encode(codec, list)
					expect(`{name} {v} in row {at}: {status}`).toBe(`{name} {v} in row {at}: {FAIL}`)
				end
			end
		end
	end)

	it("refuse a value that is not a number", function()
		for _, kind in INTEGERS do
			local codec = columnar({ a = kind[2] }, 4)
			for _, v in { "5", true, {}, "nil" } do
				local _, _, status = H.Encode(codec, { { a = 1 }, { a = if v == "nil" then nil else v } })
				expect(status).never.toBeNil()
			end
		end
	end)
end)

describe("the flag row", function()
	for count = 1, 8 do
		local fields = { x = t.U32, y = t.U16 }
		for j = 1, count do
			fields[NAMES[j]] = t.Bool
		end
		local function rows(n: number)
			local list = table.create(n)
			for i = 1, n do
				local e: any = { x = i * 7919, y = i }
				for j = 1, count do
					e[NAMES[j]] = (i * i + 3 * j * i + j) % 7 < 3
				end
				list[i] = e
			end
			return list
		end

		it(`holds {count} flags an element, element by element, low bit first`, function()
			local codec = columnar(fields, 64)
			local flags = codec.Private.Plan.Layout.Flags
			expect(#flags).toBe(count)
			for n = 0, 34 do
				local list = rows(n)
				local want = buffer.create((n * count + 7) // 8)
				for i, e in list do
					for j, name in flags do
						local bit = (i - 1) * count + j - 1
						if e[name] then
							local at = bit // 8
							buffer.writeu8(want, at, buffer.readu8(want, at) + 2 ^ (bit % 8))
						end
					end
				end
				local got, bytes = H.RoundTrip(codec, list)
				expect(got).toEqual(list)
				expect(buffer.readu8(bytes, 0)).toBe(n)
				local row = buffer.create(buffer.len(want))
				buffer.copy(row, 0, bytes, 1, buffer.len(want))
				expect(H.Hex(row)).toBe(H.Hex(want))
			end
		end)

		it(`refuses one of {count} flags that is missing or not a boolean`, function()
			local codec = columnar(fields, 64)
			for _, n in { 1, 2, 3, 8, 9 } do
				for i = 1, n do
					for j = 1, count do
						for _, v in { 1, 0, "true", "nil" } do
							local list = rows(n)
							list[i][NAMES[j]] = if v == "nil" then nil else v
							local _, _, status = H.Encode(codec, list)
							expect(`{n} {i} {j} {v}: {status}`).toBe(`{n} {i} {j} {v}: {FAIL}`)
						end
					end
				end
			end
		end)
	end

	it("fits a stream that is exactly full", function()
		local codec = columnar({ a = t.Bool, b = t.Bool, c = t.Bool, d = t.Bool, x = t.U32 }, 64)
		for n = 1, 64 do
			local list = table.create(n)
			for i = 1, n do
				list[i] = { a = i % 2 == 0, b = true, c = false, d = i % 3 == 0, x = i }
			end
			expect((H.RoundTrip(codec, list))).toEqual(list)
		end
	end)
end)

it("reads each component of a stand-in Vector3 once", function()
	local reads
	local function standIn()
		reads = 0
		return setmetatable({}, {
			__index = function(_, key)
				reads += 1
				return if reads > 3 then math.pi elseif key == "Y" then 1.5 else 0
			end,
		})
	end
	for _, component in { false, t.Angle } do
		local schema = if component then t.Vector3(component) else t.Vector3()
		local codec = columnar({ a = schema, b = t.U8 }, 4)
		local got = H.Encode(codec, { { a = standIn(), b = 3 } })
		expect(reads).toBe(3)
		local want = H.Encode(codec, { { a = vector.create(0, 1.5, 0), b = 3 } })
		expect(buffer.tostring(got)).toEqualBytes(buffer.tostring(want))
	end
end)
