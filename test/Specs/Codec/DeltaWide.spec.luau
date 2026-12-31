--!nonstrict
-- Compare in-place updates with fresh records for rows of 6 to 50 fields. The cases
-- include every numeric class, rows wider than 24 fields and index gaps of three bytes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local t = require(Signet.Schema.T)
local Delta = require(Signet.Codec.Delta)
local Writer = require(Signet.Codec.Writer)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local function wild(rng)
	local k = rng:NextInteger(1, 6)
	if k == 1 then
		return 0
	elseif k == 2 then
		return -0
	elseif k == 3 then
		return rng:NextInteger(-3, 3)
	elseif k == 4 then
		return rng:NextInteger(-100000, 100000) / 7
	end
	return (rng:NextInteger(0, 1) * 2 - 1)
		* 2 ^ rng:NextInteger(-100, 100)
		* (1 + rng:NextInteger(0, 8388607) / 8388608)
end

local function ends(lo, hi)
	return function(rng)
		local k = rng:NextInteger(1, 6)
		return if k == 1
			then lo
			elseif k == 2 then hi
			elseif k == 3 then lo + 1
			elseif k == 4 then hi - 1
			else rng:NextInteger(lo, hi)
	end
end

local KINDS = {
	{ t.U8, ends(0, 255) },
	{ t.I8, ends(-128, 127) },
	{ t.U16, ends(0, 65535) },
	{ t.I16, ends(-32768, 32767) },
	{ t.U24, ends(0, 16777215) },
	{ t.I24, ends(-8388608, 8388607) },
	{ t.U32, ends(0, 4294967295) },
	{ t.I32, ends(-2147483648, 2147483647) },
	{ t.Int(0, 1000), ends(0, 1000) },
	{ t.Int(-70000, 70000), ends(-70000, 70000) },
	{
		t.Float(0, 100, 0.01),
		function(rng)
			return rng:NextInteger(0, 10000) / 100
		end,
	},
	{
		t.Bool,
		function(rng)
			return rng:NextInteger(0, 1) == 1
		end,
	},
	{ t.F32, wild },
	{
		t.Angle,
		function(rng)
			return rng:NextInteger(-314, 314) / 100
		end,
	},
	{
		t.Vector3(),
		function(rng)
			return Vector3.new(wild(rng), wild(rng), wild(rng))
		end,
	},
	{
		t.Vector3(t.I16),
		function(rng)
			return Vector3.new(ends(-32768, 32767)(rng), rng:NextInteger(-2, 2), 0)
		end,
	},
	{
		t.Vector2(),
		function(rng)
			return Vector2.new(wild(rng), wild(rng))
		end,
	},
	{
		t.Vector2(t.U8),
		function(rng)
			return Vector2.new(ends(0, 255)(rng), rng:NextInteger(0, 3))
		end,
	},
	{
		t.Color3,
		function(rng)
			return Color3.fromRGB(ends(0, 255)(rng), rng:NextInteger(0, 2), 255)
		end,
	},
	{
		t.String(400),
		function(rng)
			return string.rep("s", rng:NextInteger(0, if rng:NextInteger(1, 9) == 1 then 400 else 3))
		end,
	},
	{
		t.Optional(t.U16),
		function(rng)
			return if rng:NextInteger(1, 3) == 1 then nil else rng:NextInteger(0, 3)
		end,
	},
	{
		t.Enum("x", "y", "z"),
		function(rng)
			return ({ "x", "y", "z" })[rng:NextInteger(1, 3)]
		end,
	},
	{
		t.F64,
		function(rng)
			return wild(rng) * 1e60
		end,
	},
	{
		t.F24,
		function(rng)
			return rng:NextInteger(-400, 400) / 4
		end,
	},
}
local BOOL, F32, VEC = KINDS[12], KINDS[13], KINDS[15]

local function repeated(...)
	local list = {}
	local parts = { ... }
	for x = 1, #parts, 2 do
		for _ = 1, parts[x + 1] do
			table.insert(list, parts[x])
		end
	end
	return list
end

-- DeltaRecord.Patch accepts up to 40 bits per row. Count one bit per field and three
-- length bits per 4-byte float to test both 40 and 41 bits.
local CRAFTED = {
	repeated(F32, 10), -- 40
	repeated(VEC, 4), -- 40
	repeated(BOOL, 40), -- 40
	repeated(BOOL, 28, F32, 3), -- 40 bits across more than 24 fields
	repeated(BOOL, 27, VEC, 1, F32, 1), -- 41
	repeated(F32, 9, BOOL, 4), -- 40
	repeated(BOOL, 41), -- 41
	repeated(VEC, 3, F32, 2, BOOL, 2), -- 38
}

local function text(img)
	return table.concat(
		{ buffer.tostring(img.Num), table.concat(img.Whole, "|"), table.concat(img.Keys or {}, "|") },
		"#"
	)
end

local function record(r)
	return buffer.readstring(r.Buf, 0, r.N)
end

local function play(seed: number, steps: number, seen)
	local rng = Random.new(seed)
	local kinds
	if seed % 2 == 0 then
		kinds = CRAFTED[seed // 2 % #CRAFTED + 1]
	else
		kinds = {}
		for _ = 1, ({ 6, 10, 13, 24, 25, 31, 40, 50 })[rng:NextInteger(1, 8)] do
			table.insert(kinds, KINDS[rng:NextInteger(1, #KINDS)])
		end
	end
	local shape, makers = {}, {}
	for f, kind in kinds do
		local name = string.format("f%02d", f)
		shape[name], makers[name] = kind[1], kind[2]
	end
	local function row(old)
		local r = if old ~= nil and rng:NextInteger(1, 2) == 1 then table.clone(old) else {}
		local fresh = next(r) == nil
		for key, make in makers do
			if fresh or rng:NextInteger(1, 4) == 1 then
				r[key] = make(rng)
			end
		end
		return r
	end
	local keyed = seed % 3 ~= 0
	local item = t.Struct(shape)
	local schema = if keyed then t.Map(t.U16, item, 4096) else t.Array(item, 4096)
	local plan, twin = Delta.Plan(schema, "Wide"), Delta.Plan(schema, "WideTwin")
	local scratch = Writer.NewStream()
	local data, ids = {}, {}
	for n = 1, ({ 9, 40, 150, 700 })[rng:NextInteger(1, 4)] do
		local id = if keyed then n * 7 else n
		data[id] = row()
		table.insert(ids, id)
	end
	local img = assert(Delta.Image(plan, table.clone(data), scratch), "first image")
	local bits = plan.F
	for _, f in plan.Fields do
		bits += f.Comps * f.LBits
	end
	assert(plan.Quick ~= nil, "no plan.Quick")
	local held = {}
	for step = 1, steps do
		local before, hold = img, rng:NextInteger(1, 4) > 1
		local copy = table.clone(data)
		before.Held = hold or nil
		local changes = {}
		for _ = 1, rng:NextInteger(0, if rng:NextInteger(1, 8) == 1 then #ids else 6) do
			local id = ids[rng:NextInteger(1, #ids)]
			changes[id] = row(data[id])
		end
		for id, value in changes do
			data[id] = value
		end
		if keyed and rng:NextInteger(1, 5) > 1 then
			img = Delta.Image(plan, changes, scratch, before, true, {})
			if img == false then
				img = Delta.Image(plan, table.clone(data), scratch, before, true, false)
			end
		else
			img = Delta.Image(plan, table.clone(data), scratch, before, true)
		end
		assert(img, "image failed")
		if img ~= before and img.Rec ~= nil then
			seen.Written += 1
			seen.Bits[bits] = (seen.Bits[bits] or 0) + 1
			assert(plan.Quick, "a record of a plan that is not Quick")
			assert(bits <= 40, "a record of a row over 40 bits")
		end
		seen.Lent += if before.Next ~= nil then 1 else 0
		if img ~= before then
			if hold then
				table.insert(held, { Img = before, Data = copy })
			else
				Delta.Recycle(before)
			end
		end
		local fresh = assert(Delta.Image(twin, table.clone(data), scratch), "fresh image")
		assert(text(img) == text(fresh), `seed {seed} step {step}: another image`)
		while #held > 0 and rng:NextInteger(1, 3) > 1 do
			local at = if rng:NextInteger(1, 2) == 1 then #held else rng:NextInteger(1, #held)
			local base = held[at]
			local old = assert(Delta.Image(twin, base.Data, scratch), "old image")
			local got, want = Delta.Encode(plan, base.Img, img), Delta.Encode(twin, old, fresh)
			assert(
				record(got) == record(want),
				`seed {seed} step {step} ({bits} bits, {plan.F} fields): another record`
			)
			assert(got.Gen == want.Gen, `seed {seed} step {step}: another Gen`)
			if base.Img.Next == nil then
				assert(text(base.Img) == text(old), `seed {seed} step {step}: another base`)
			end
			if rng:NextInteger(1, 4) == 1 then
				break
			end
			table.remove(held, at)
			Delta.Recycle(base.Img)
		end
	end
end

describe("A patch in place, wide rows", function()
	for part = 0, 1 do
		it(`gives the records of a build from scratch, part {part + 1}`, function()
			local seen = { Lent = 0, Written = 0, Bits = {} }
			for seed = part * 16 + 1, part * 16 + 16 do
				play(seed, 24, seen)
			end
			expect(seen.Lent).toBeGreaterThan(40)
			expect(seen.Written).toBeGreaterThan(15)
			-- The comparison must include rows that Patch itself
			-- writes at the 40-bit limit.
			expect(seen.Bits[40] or 0).toBeGreaterThan(5)
			expect(seen.Bits[41]).toBeNil()
		end)
	end

	it("asks a changed row's first field twice when the patch names an eighth of the map", function()
		local plan = Delta.Plan(t.Map(t.U8, t.Struct({ a = t.U8, b = t.U16 }), 64), "Twice")
		local scratch = Writer.NewStream()
		local data = {}
		for id = 1, 20 do
			data[id] = { a = id, b = id }
		end
		local img = Delta.Image(plan, data, scratch)
		local function lazy(asked)
			return setmetatable({}, {
				__index = function(_, key)
					asked[key] = (asked[key] or 0) + 1
					return 7
				end,
			})
		end
		local few, much = {}, {}
		-- A patch naming 2 of 20 entries stays below one eighth of the map.
		img = Delta.Image(plan, { [3] = lazy(few), [4] = { a = 4, b = 4 } }, scratch, img, true, {})
		expect(few).toEqual({ a = 1, b = 1 })
		-- Naming 3 of 20 crosses that threshold, so the first field is read twice.
		expect(
			Delta.Image(
				plan,
				{ [5] = lazy(much), [6] = { a = 6, b = 6 }, [8] = { a = 8, b = 8 } },
				scratch,
				img,
				true,
				{}
			)
		).toBeTruthy()
		expect(much).toEqual({ a = 2, b = 1 })
	end)

	it("writes index gaps of three bytes, and every length of four bytes, as a build from scratch does", function()
		local item = t.Struct({ p = t.Vector3(), q = t.Vector3(), r = t.Vector3(), v = t.Vector3() })
		local schema = t.Array(item, 60000)
		local plan, twin = Delta.Plan(schema, "Far"), Delta.Plan(schema, "FarTwin")
		local scratch = Writer.NewStream()
		local data = {}
		local zero = { p = Vector3.zero, q = Vector3.zero, r = Vector3.zero, v = Vector3.zero }
		for i = 1, 50000 do
			data[i] = zero
		end
		local base = Delta.Image(plan, table.clone(data), scratch)
		base.Held = true
		local after = table.clone(data)
		-- Each component differs from zero in its top byte.
		local far = Vector3.new(-1.2345678e30, 9.87654e-20, -3.3333e10)
		for _, i in { 17000, 34000, 34001, 50000 } do -- gaps of 3, 3, 1 and 2 bytes
			after[i] = { p = far, q = far, r = far, v = far }
		end
		local img = Delta.Image(plan, table.clone(after), scratch, base, true)
		expect(base.Next).toBe(img)
		expect(img.Rec).toBeTruthy()
		local old, fresh = Delta.Image(twin, data, scratch), Delta.Image(twin, after, scratch)
		expect(record(Delta.Encode(plan, base, img)) == record(Delta.Encode(twin, old, fresh))).toBe(true)
	end)
end)
