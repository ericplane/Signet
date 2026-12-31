--!nonstrict
-- The per-element codec serves as the reference for specialised array loops.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect, afterAll = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterAll
local t = H.T
local Ops = require(H.Signet.Codec.Ops)

-- Disable every specialised array plan to force the reference codec through the
-- per-element path.
local function reference(codec)
	local seen = {}
	local function walk(x)
		if type(x) ~= "table" or seen[x] then
			return
		end
		seen[x] = true
		if x.Op == Ops.ARRAY then
			x.Layout = nil
			x.ItemsWriter = false
			x.ItemsReader = false
		end
		for _, v in x do
			walk(v)
		end
	end
	walk(codec.Private.Plan)
	return codec
end

-- After encoding and decoding, count the array plans with and without
-- a specialised item writer.
local function specialised(codec): (number, number)
	local seen, on, off = {}, 0, 0
	local function walk(x)
		if type(x) ~= "table" or seen[x] then
			return
		end
		seen[x] = true
		if x.Op == Ops.ARRAY and x.ItemsWriter ~= nil then
			if x.ItemsWriter then
				on += 1
			else
				off += 1
			end
		end
		for _, v in x do
			walk(v)
		end
	end
	walk(codec.Private.Plan)
	return on, off
end

-- Multiplying the seed by 1103515245 can exceed 2^53. Use Random because a generator
-- working in doubles would lose the low bits.
local rng = Random.new(20261022)
local function rand(n: number): number
	return rng:NextInteger(0, n - 1)
end
local function chance(p: number): boolean
	return rand(1000) < p * 1000
end

local parts = {}
local folder = Instance.new("Folder")
folder.Name = "ItemsSpec"
folder.Parent = game:GetService("Workspace")
for i = 1, 6 do
	local part = Instance.new("Part")
	part.Name = "P" .. i
	part.Parent = folder
	parts[i] = part
end

local NAMES = { "", "a", "Gem", "\u{e9}t\u{e9}", "Iron Sword", "Phoenix Feather" }

-- Each field supplies a schema, a valid value and an invalid value if available.
local FIELDS = {
	{
		function()
			return t.U8
		end,
		function()
			return rand(256)
		end,
		function()
			return ({ 256, -1, 1.5, 255.5 })[rand(4) + 1]
		end,
	},
	{
		function()
			return t.U16
		end,
		function()
			return rand(65536)
		end,
		function()
			return ({ 65536, -1, 0.25 })[rand(3) + 1]
		end,
	},
	{
		function()
			return t.F32
		end,
		function()
			return H.F32((rand(20001) - 10000) / 7)
		end,
		function()
			return ({ 0 / 0, math.huge, 3.5e38 })[rand(3) + 1]
		end,
	},
	{
		function()
			return t.U32
		end,
		function()
			return rand(2147483647) * 2
		end,
		function()
			return ({ 4294967296, -1, 0.5 })[rand(3) + 1]
		end,
	},
	{
		function()
			return t.I16
		end,
		function()
			return rand(65536) - 32768
		end,
		function()
			return ({ 32768, -32769 })[rand(2) + 1]
		end,
	},
	{
		function()
			return t.Vector3()
		end,
		function()
			return vector.create(H.F32(rand(1000) / 3), H.F32(-rand(100)), 0)
		end,
		function()
			return vector.create(0, math.huge, 0)
		end,
	},
	{
		function()
			return t.Vector3(t.Angle)
		end,
		function()
			return vector.create(rand(100) / 50, 0, -rand(100) / 50)
		end,
		function()
			return vector.create(0 / 0, 0, 0)
		end,
	},
	{
		function()
			return t.String(16)
		end,
		function()
			return NAMES[rand(#NAMES) + 1]
		end,
		function()
			return string.rep("x", 17)
		end,
	},
	{
		function()
			return t.String(200)
		end,
		function()
			return string.rep("y", rand(2) * 150 + rand(3))
		end,
		function()
			return 5
		end,
	},
	{
		function()
			return t.Optional(t.String(8))
		end,
		function()
			return if chance(0.5) then nil else NAMES[rand(4) + 1]
		end,
		function()
			return string.rep("z", 9)
		end,
	},
	{
		function()
			return t.Optional(t.U16)
		end,
		function()
			return if chance(0.5) then nil else rand(65536)
		end,
		function()
			return 70000
		end,
	},
	{
		function()
			return t.Bool
		end,
		function()
			return chance(0.5)
		end,
		function()
			return 1
		end,
	},
	{
		function()
			return t.Bool
		end,
		function()
			return chance(0.3)
		end,
		function()
			return nil
		end,
	},
	{
		function()
			return t.Enum("red", "green", "blue")
		end,
		function()
			return ({ "red", "green", "blue" })[rand(3) + 1]
		end,
		function()
			return "pink"
		end,
	},
	{
		function()
			return t.Struct({ x = t.U8, on = t.Bool })
		end,
		function()
			return { x = rand(256), on = chance(0.5) }
		end,
		function()
			return { x = 1 }
		end,
	},
	{
		function()
			return t.Array(t.U8, 4)
		end,
		function()
			local list = {}
			for i = 1, rand(5) do
				list[i] = rand(256)
			end
			return list
		end,
		function()
			return { 1, 2, 3, 4, 5 }
		end,
	},
	{
		function()
			return t.Instance.BasePart
		end,
		function()
			return parts[rand(#parts) + 1]
		end,
		function()
			return folder
		end,
	},
}

local KEYS = { "a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l" }

-- Build fresh schemas so the reference codec cannot reuse the specialised plan.
local function randomItem(direction: string)
	local count = rand(10) + 1
	local kinds = {}
	for i = 1, count do
		kinds[KEYS[i]] = FIELDS[rand(#FIELDS) + 1]
	end
	if direction == "C2S" then
		-- A client string exercises the UTF-8 policy.
		kinds.zz = {
			function()
				return t.String(4)
			end,
			function()
				return ({ "ab", "", "\u{e9}" })[rand(3) + 1]
			end,
			function()
				return "\255x"
			end,
		}
	end
	local function build()
		local schema = {}
		for key, kind in kinds do
			schema[key] = kind[1]()
		end
		return t.Struct(schema)
	end
	return build, kinds
end

local function randomValue(kinds, n: number)
	local list = table.create(n)
	for i = 1, n do
		local e = {}
		for key, kind in kinds do
			e[key] = kind[2]()
		end
		list[i] = e
	end
	return list
end

local function observe(codec, bytes, refs, options)
	local st, c, out, r = H.Decode(codec, bytes, refs, options)
	return { st, c, r.FailStatus, r.FailPath, r.HeapUsed, r.RefCursor }, out[1]
end

-- Decodes with both codecs in the three reader modes and requires
-- identical observations.
local function sameDecode(fast, slow, bytes, refs, where: string)
	for _, options in { {}, { Interpreted = true }, { Skip = true } } do
		local a, va = observe(fast, bytes, refs, options)
		local b, vb = observe(slow, bytes, refs, options)
		for k = 1, 6 do
			if a[k] ~= b[k] then
				error(`{where}: decode observation {k} differs: {tostring(a[k])} vs {tostring(b[k])}`)
			end
		end
		if not H.DeepEqual(va, vb) then
			error(`{where}: decoded values differ`)
		end
	end
end

local function sameEncode(fast, slow, value, where: string): (buffer?, { any })
	local ba, ra, sa, wa = H.Encode(fast, value)
	local bb, rb, sb, wb = H.Encode(slow, value)
	if sa ~= sb then
		error(`{where}: encode status {tostring(sa)} vs {tostring(sb)}`)
	end
	if sa == nil then
		if buffer.tostring(ba) ~= buffer.tostring(bb) then
			error(`{where}: bytes differ\n{H.Hex(ba)}\n{H.Hex(bb)}`)
		end
		if wa.Heap ~= wb.Heap or wa.RefN ~= wb.RefN or #ra ~= #rb then
			error(`{where}: Heap {wa.Heap} vs {wb.Heap}, refs {wa.RefN} vs {wb.RefN}`)
		end
		for i, ref in ra do
			if rb[i] ~= ref then
				error(`{where}: ref {i} differs`)
			end
		end
	end
	return ba, ra
end

-- For each of six random values, compare both codecs on valid encodings, damaged bytes
-- and invalid inputs.
local function exercise(fast, slow, kinds, max: number, label: string)
	for _ = 1, 6 do
		local value = randomValue(kinds, rand(max + 1))
		local where = `{label}, {#value} elements`
		local bytes, refs = sameEncode(fast, slow, value, where)
		if bytes == nil then
			error(`{where}: a valid value failed to encode: {tostring(fast.Explain(value))}`)
		end
		sameDecode(fast, slow, bytes, refs, where)
		-- Try truncated bodies, corrupted bytes and extra bytes at the end.
		local len = buffer.len(bytes)
		for _ = 1, 8 do
			local cut = buffer.create(len + 2)
			buffer.copy(cut, 0, bytes, 0, len)
			local mode = rand(3)
			local size = len
			if mode == 0 and len > 0 then
				size = rand(len)
			elseif mode == 1 and len > 0 then
				buffer.writeu8(cut, rand(len), rand(256))
			else
				size = len + 1 + rand(2)
				buffer.writeu8(cut, len, rand(256))
			end
			local hostile = buffer.create(size)
			buffer.copy(hostile, 0, cut, 0, math.min(size, len + 2))
			sameDecode(fast, slow, hostile, refs, where .. " (hostile)")
		end
		-- An invalid field or a non-table element must cause both codecs to fail or
		-- throw in the same way.
		if #value > 0 then
			local keyList = {}
			for key in kinds do
				table.insert(keyList, key)
			end
			table.sort(keyList)
			for _, key in keyList do
				local bad = table.clone(value)
				local at = rand(#bad) + 1
				local e = table.clone(bad[at])
				e[key] = kinds[key][3]()
				bad[at] = if chance(0.05) then 7 else e
				sameEncode(fast, slow, bad, `{where} (invalid {key})`)
			end
			-- A proxy throws on the second key. Both paths must agree on refusing it,
			-- but one may reject the first value before it reads on.
			local ap = fast.Private.Plan
			local scope = ap.Row or ap.Item
			local first = scope.FlagKeys[1] or scope.Keys[1]
			local bad = table.clone(value)
			bad[rand(#bad) + 1] = setmetatable({}, {
				__index = function(_, k)
					if k == first then
						return 1
					end
					error(`strict proxy: {tostring(k)}`)
				end,
			})
			local _, _, a = H.Encode(fast, bad)
			local _, _, b = H.Encode(slow, bad)
			if (a == nil) ~= (b == nil) then
				error(`{where} (proxy): encode status {tostring(a)} vs {tostring(b)}`)
			end
		end
	end
end

describe("Codec/Items", function()
	afterAll(function()
		folder:Destroy()
	end)

	it("matches the per-element path on random schemas and values, both directions", function()
		local used, kept = 0, 0
		for round = 1, 160 do
			local direction = if round % 2 == 0 then "C2S" else "S2C"
			local build, kinds = randomItem(direction)
			local max = rand(40) + 1
			local ok, fast = pcall(H.Codec, t.Array(build(), max), direction)
			if not ok then
				-- Client schemas can exceed the retention
				-- or amplification limits at define time.
				continue
			end
			local slow = reference(H.Codec(t.Array(build(), max), direction))
			exercise(fast, slow, kinds, max, `round {round} ({direction})`)
			local on = specialised(fast)
			if on > 0 then
				used += 1
			else
				kept += 1
			end
		end
		expect(used > 60).toBe(true)
		expect(kept > 5).toBe(true)
	end)

	it("matches the per-element path on fixed shapes: many flags, mixed flag kinds, two-byte headers", function()
		local U8, U32, STR, OSTR, OU16, BOOL = FIELDS[1], FIELDS[4], FIELDS[8], FIELDS[10], FIELDS[11], FIELDS[12]
		local shapes = {
			-- Six flags mix Bool and presence bits in a 6-bit row
			-- and exercise the flag loop.
			{ a = BOOL, b = OSTR, c = BOOL, d = OU16, e = BOOL, f = BOOL, n = U32, s = STR },
			-- Nine Bools need a 2-byte header over a 1-byte body,
			-- so no template applies.
			{ a = BOOL, b = BOOL, c = BOOL, d = BOOL, e = BOOL, f = BOOL, g = BOOL, h = BOOL, i = BOOL, n = U8 },
			-- Four mixed flags fit the unrolled checks. A presence bit comes first in
			-- the 4-bit row.
			{ a = OSTR, b = BOOL, c = OU16, d = BOOL, n = U32 },
		}
		-- Each entry gives the shape index, RowBits and the item's HeaderBytes.
		local forms = { { 1, 6, 0 }, { 2, nil, 2 }, { 3, 4, 0 } }
		for index, kinds in shapes do
			local function build()
				local schema = {}
				for key, kind in kinds do
					schema[key] = kind[1]()
				end
				return t.Struct(schema)
			end
			for _, direction in { "S2C", "C2S" } do
				local fast = H.Codec(t.Array(build(), 24), direction)
				local slow = reference(H.Codec(t.Array(build(), 24), direction))
				local ap = fast.Private.Plan
				expect({ index, ap.RowBits, (ap.Row or ap.Item).HeaderBytes }).toEqual(forms[index])
				exercise(fast, slow, kinds, 24, `shape {index} ({direction})`)
				expect((specialised(fast))).toBe(1)
			end
		end
	end)

	it(
		"takes the loops for rows, element headers and fixed-size items, and keeps the path for nested header bits",
		function()
			local cases = {
				-- The S9 item combines a 1-bit row with a string.
				{
					t.Struct({ id = t.U16, count = t.U16, name = t.String(16), rarity = t.U8, equipped = t.Bool }),
					true,
				},
				-- The S10 target has a fixed size, an Instance reference and no header.
				{ t.Struct({ target = t.AnyInstance, hp = t.U8, pos = t.Vector3() }), true },
				-- A shared row would raise the heap bound, so each element gets a
				-- header byte. The next item has only Bools.
				{ t.Struct({ id = t.U8, on = t.Bool, up = t.Bool }), true },
				{ t.Struct({ p = t.Bool, q = t.Bool }), true },
				-- The item has presence bits and nine fields. Four checks run inline
				-- and five run in the loop.
				{
					t.Struct({
						a = t.U8,
						b = t.Optional(t.String(4)),
						c = t.U16,
						d = t.F32,
						e = t.Optional(t.U8),
						f = t.I32,
						g = t.String(3),
						h = t.Vector3(),
						i = t.Bool,
					}),
					true,
				},
				-- An enum shares the header with an item whose
				-- string has variable length.
				{ t.Struct({ n = t.String(8), color = t.Enum("red", "green", "blue") }), true },
				-- An optional enum and a hoisted struct both
				-- require the per-element path.
				{ t.Struct({ n = t.U16, color = t.Optional(t.Enum("red", "green", "blue")) }), false },
				{ t.Struct({ n = t.U16, on = t.Bool, sub = t.Struct({ off = t.Bool, x = t.U8 }) }), false },
				-- Without a parent header, the nested struct keeps its own header byte
				-- and the loops treat it as a generic field.
				{ t.Struct({ n = t.U16, sub = t.Struct({ off = t.Bool, x = t.U8 }) }), true },
			}
			for i, case in cases do
				local codec = H.Codec(t.Array(case[1], 8))
				local value = {}
				local bytes = H.Encode(codec, value)
				expect(bytes).never.toBeNil()
				H.Decode(codec, bytes :: buffer)
				local on, off = specialised(codec)
				expect({ i, on > 0 }).toEqual({ i, case[2] })
				expect({ i, off > 0 }).toEqual({ i, not case[2] })
			end
			-- The S1 columnar layout bypasses the item loops.
			local entity = H.Codec(t.Array(t.Struct({ id = t.U16, x = t.F32, on = t.Bool }), 8))
			H.Encode(entity, { { id = 1, x = 0, on = true } })
			expect(entity.Private.Plan.Layout).never.toBeNil()
			expect(entity.Private.Plan.ItemsWriter).toBeNil()
		end
	)

	it("writes the bench's inventory, target and header-per-element shapes to their golden bytes", function()
		local function inventorySchema()
			return t.Struct({
				rev = t.U16,
				gold = t.U32,
				items = t.Array(
					t.Struct({ id = t.U16, count = t.U16, name = t.String(16), rarity = t.U8, equipped = t.Bool }),
					4096
				),
			})
		end
		local inventory = H.Codec(inventorySchema())
		local value = {
			rev = 7,
			gold = 1000,
			items = {
				{ id = 1, count = 2, name = "Gem", rarity = 3, equipped = true },
				{ id = 300, count = 9999, name = "", rarity = 0, equipped = false },
				{ id = 5, count = 1, name = "Rope", rarity = 5, equipped = true },
			},
		}
		local hex = H.Hex((H.Encode(inventory, value)))
		-- Gold comes first, then the item count of 3 and the flag row 0b101. Each item
		-- follows canonical key order with count, id, name and rarity.
		-- The revision comes last.
		expect(hex).toBe(
			"e8 03 00 00 03 05 02 00 01 00 03 47 65 6d 03 0f 27 2c 01 00 00 01 00 05 00 04 52 6f 70 65 05 07 00"
		)
		expect(H.Hex((H.Encode(reference(H.Codec(inventorySchema())), value)))).toBe(hex)
		expect(H.DeepEqual((H.RoundTrip(inventory, value)), value)).toBe(true)
		local small = H.Codec(t.Array(t.Struct({ id = t.U8, on = t.Bool, up = t.Bool }), 8))
		expect(H.Hex((H.Encode(small, { { id = 1, on = true, up = false }, { id = 2, on = false, up = true } })))).toBe(
			"02 01 01 02 02"
		)
		-- Presence and Boolean bits share a header row across elements.
		local values = { { name = "hi", n = 1, vip = true }, { n = 2, vip = false } }
		local perElement = H.Codec(t.Array(t.Struct({ name = t.Optional(t.String(8)), n = t.U8, vip = t.Bool }), 8))
		expect(perElement.Private.Plan.RowBits).toBeNil()
		expect(H.Hex((H.Encode(perElement, values)))).toBe("02 03 01 02 68 69 00 02")
		local row = H.Codec(t.Array(t.Struct({ name = t.Optional(t.String(8)), n = t.U16, vip = t.Bool }), 8))
		expect(row.Private.Plan.RowBits).toBe(2)
		expect(H.Hex((H.Encode(row, values)))).toBe("02 03 01 00 02 68 69 02 00")
		for _, codec in { perElement, row } do
			expect(H.DeepEqual((H.RoundTrip(codec, values)), values)).toBe(true)
			local on = specialised(codec)
			expect(on).toBe(1)
		end
		-- S10 targets have fixed size. Their Instance reference costs no body bytes
		-- downstream and a binding tag upstream.
		local function targets()
			return t.Array(t.Struct({ target = t.Instance.BasePart, hp = t.U8, pos = t.Vector3() }), 32)
		end
		local list = {
			{ target = parts[1], hp = 5, pos = vector.create(1, 2, 3) },
			{ target = parts[2], hp = 6, pos = vector.zero },
		}
		local down = H.Codec(targets())
		expect(H.Hex((H.Encode(down, list)))).toBe(
			"02 05 00 00 80 3f 00 00 00 40 00 00 40 40 06 00 00 00 00 00 00 00 00 00 00 00 00"
		)
		local up, upRef = H.Codec(targets(), "C2S"), reference(H.Codec(targets(), "C2S"))
		local bytes, refs = sameEncode(up, upRef, list, "targets C2S")
		expect(buffer.len(bytes :: buffer)).toBe(1 + 2 * 15)
		expect(refs).toEqual({ parts[1], parts[2] })
		sameDecode(up, upRef, bytes, refs, "targets C2S")
		expect((specialised(up))).toBe(1)
	end)
end)

describe("string checks in the item loop", function()
	it("refuse over-long strings and apply each field's own policy, as the per-element path does (C2S)", function()
		local function item()
			return t.Array(
				t.Struct({
					a = t.String(4),
					b = t.String(4, { AllowControl = true }),
					c = t.String(4, { NoRichText = true }),
					n = t.U8,
				}),
				8
			)
		end
		local wide = H.Codec(t.Array(t.Struct({ a = t.String(5), b = t.String(5), c = t.String(5), n = t.U8 }), 8))
		local up, upRef = H.Codec(item(), "C2S"), reference(H.Codec(item(), "C2S"))
		local cases = {
			{ { a = "abcde", b = "", c = "" }, false },
			{ { a = "abcd", b = "", c = "" }, true },
			{ { a = "a\1", b = "", c = "" }, false },
			{ { a = "<i>", b = "", c = "" }, true },
			{ { a = "", b = "a\1", c = "" }, true },
			{ { a = "", b = "<b>", c = "" }, true },
			{ { a = "", b = "", c = "<b>" }, false },
			{ { a = "", b = "", c = "a\1" }, false },
		}
		for i, case in cases do
			local value = case[1]
			value.n = i
			local bytes = H.Encode(wide, { { a = "x", b = "y", c = "z", n = 0 }, value })
			expect(bytes).never.toBeNil()
			expect((H.Decode(up, bytes :: buffer)) == 0).toBe(case[2])
			sameDecode(up, upRef, bytes, {}, `case {i}`)
		end
		expect((specialised(H.Codec(item(), "C2S")))).toBe(0)
		H.Encode(up, { { a = "x", b = "y", c = "z", n = 0 } })
		expect((specialised(up))).toBe(1)
	end)
end)
