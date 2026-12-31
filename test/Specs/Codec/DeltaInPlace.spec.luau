--!nonstrict
-- A small patch updates blocks in place and writes its record immediately. Older images
-- still need the rows it replaces. Every image and record must match a fresh build
-- after further updates.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local t = require(Signet.Schema.T)
local Delta = require(Signet.Codec.Delta)
local Writer = require(Signet.Codec.Writer)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

-- Differences can wrap at the ends of each range, so sample those values often.
local KINDS = {
	{ t.U8, { 0, 1, 127, 128, 129, 255 } },
	{ t.I8, { -128, -1, 0, 1, 127 } },
	{ t.U16, { 0, 1, 255, 32767, 32768, 32769, 65535 } },
	{ t.I16, { -32768, -1, 0, 32767 } },
	{ t.U24, { 0, 8388607, 8388608, 16777215 } },
	{ t.U32, { 0, 5, 2147483647, 2147483648, 4294967295 } },
	{ t.Bool, { true, false } },
	{ t.F32, { 0, -0, 1, 1.5, -2.25, 1e30 } },
	{ t.F64, { 0, -0, 1, 1e300 } },
	{ t.Angle, { 0, 1e-9, 3.14, -3.14 } },
	{ t.Vector3(), { Vector3.zero, Vector3.new(1, 0, -7), Vector3.new(1, 900.5, 3) } },
	{ t.Color3, { Color3.fromRGB(0, 255, 2), Color3.fromRGB(1, 0, 2), Color3.fromRGB(130, 1, 2) } },
	{ t.String(400), { "", "a", "bc", string.rep("ab", 200) } },
	{ t.Optional(t.U16), { 1, 2, 3 } },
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

-- Each run changes one value repeatedly while players fall behind
-- and catch up at random.
local function play(seed: number, steps: number, seen)
	local rng = Random.new(seed)
	local function pick(list)
		return list[rng:NextInteger(1, #list)]
	end
	local shape, makers = {}, {}
	local bare = seed % 7 == 0
	for f = 1, if bare then 1 else rng:NextInteger(1, 5) do
		local kind = pick(KINDS)
		shape["f" .. f], makers["f" .. f] = kind[1], kind[2]
	end
	local function row()
		if bare then
			return pick(makers.f1)
		end
		local r = {}
		for key, values in makers do
			r[key] = pick(values)
		end
		return r
	end
	local keyed = seed % 3 ~= 0
	if bare and shape.f1 == KINDS[14][1] then
		shape.f1, makers.f1 = t.U16, KINDS[3][2]
	end
	local item = if bare then shape.f1 else t.Struct(shape)
	local schema = if keyed then t.Map(t.U16, item, 4096) else t.Array(item, 4096)
	local plan, twin = Delta.Plan(schema, "InPlace"), Delta.Plan(schema, "InPlaceTwin")
	local scratch = Writer.NewStream()
	local data, ids = {}, {}
	for n = 1, pick({ 9, 40, 150 }) do
		local id = if keyed then n * 7 else n
		data[id] = row()
		table.insert(ids, id)
	end
	local nextId = 10000
	local img = assert(Delta.Image(plan, table.clone(data), scratch), "first image")
	-- Keep the corresponding map with each older image so it can be checked later.
	local held = {}
	for step = 1, steps do
		local before, hold = img, rng:NextInteger(1, 4) > 1
		local copy = table.clone(data)
		before.Held = hold or nil
		local changes, removed = {}, {}
		for _ = 1, rng:NextInteger(0, if rng:NextInteger(1, 8) == 1 then #ids else 4) do
			changes[pick(ids)] = row()
		end
		if keyed and rng:NextInteger(1, 6) == 1 then
			local at = rng:NextInteger(1, #ids)
			if changes[ids[at]] == nil and #ids > 2 then
				removed[1] = table.remove(ids, at)
			end
			nextId += 1
			changes[nextId] = row()
			table.insert(ids, nextId)
		end
		for id, value in changes do
			data[id] = value
		end
		for _, id in removed do
			data[id] = nil
		end
		if keyed and rng:NextInteger(1, 5) > 1 then
			img = Delta.Image(plan, changes, scratch, before, true, removed)
			if img == false then
				img = Delta.Image(plan, table.clone(data), scratch, before, true, false)
			end
		else
			img = Delta.Image(plan, table.clone(data), scratch, before, true)
		end
		assert(img, "image failed")
		seen.Lent += if before.Next ~= nil then 1 else 0
		seen.Written += if img ~= before and img.Rec ~= nil then 1 else 0
		if img ~= before then
			if hold then
				table.insert(held, { Img = before, Data = copy })
			else
				Delta.Recycle(before)
			end
		end
		local fresh = assert(Delta.Image(twin, table.clone(data), scratch), "fresh image")
		assert(text(img) == text(fresh), `seed {seed} step {step}: another image`)
		-- Serve players in any order. Some release their images and others keep them.
		while #held > 0 and rng:NextInteger(1, 3) > 1 do
			local at = if rng:NextInteger(1, 2) == 1 then #held else rng:NextInteger(1, #held)
			local base = held[at]
			local lent = base.Img.Next ~= nil
			local old = assert(Delta.Image(twin, base.Data, scratch), "old image")
			local got, want = Delta.Encode(plan, base.Img, img), Delta.Encode(twin, old, fresh)
			assert(record(got) == record(want), `seed {seed} step {step}: another record`)
			if base.Img.Next == nil then
				assert(text(base.Img) == text(old), `seed {seed} step {step}: another base`)
				seen.Rebuilt += if lent then 1 else 0
			end
			if rng:NextInteger(1, 4) == 1 then
				break
			end
			table.remove(held, at)
			Delta.Recycle(base.Img)
		end
	end
end

describe("a patch of a few entries, in place", function()
	for part = 0, 3 do
		it(`leaves the images and records of a build from scratch, part {part + 1}`, function()
			local seen = { Lent = 0, Written = 0, Rebuilt = 0 }
			for seed = part * 60 + 1, part * 60 + 60 do
				play(seed, 40, seen)
			end
			-- The comparisons mean little unless each path runs often.
			expect(seen.Lent).toBeGreaterThan(300)
			expect(seen.Written).toBeGreaterThan(100)
			expect(seen.Rebuilt).toBeGreaterThan(20)
		end)
	end

	-- Returns the record written during the patch and the record from a fresh build.
	local function both(item, data, changes)
		local schema = t.Map(t.U16, item, 4096)
		local plan, twin = Delta.Plan(schema, "Both"), Delta.Plan(schema, "BothTwin")
		local scratch = Writer.NewStream()
		local base = Delta.Image(plan, table.clone(data), scratch)
		base.Held = true
		local img = Delta.Image(plan, changes, scratch, base, true, {})
		expect(base.Next).toBe(img)
		local after = table.clone(data)
		for id, value in changes do
			after[id] = value
		end
		local old, fresh = Delta.Image(twin, data, scratch), Delta.Image(twin, after, scratch)
		return Delta.Encode(plan, base, img), Delta.Encode(twin, old, fresh), img
	end

	it("lists its rows as a build from scratch does, on both sides of the bitmap's size", function()
		local written = 0
		for _, case in { { 1016, 126 }, { 1017, 127 }, { 1024, 127 }, { 1025, 127 }, { 1025, 128 }, { 2000, 249 } } do
			local n, count = case[1], case[2]
			for _, first in { 1, n - count + 1 } do -- the second range starts with a wide gap
				local data, changes = {}, {}
				for id = 1, n do
					data[id] = { a = id % 200, b = true }
				end
				for id = first, first + count - 1 do
					changes[id] = { a = data[id].a + 1, b = true }
				end
				local got, want, img = both(t.Struct({ a = t.U8, b = t.Bool }), data, changes)
				expect(record(got) == record(want)).toBe(true)
				written += if img.Rec ~= nil then 1 else 0
			end
		end
		-- Only 2 cases use the list because a bitmap is shorter for the others.
		expect(written).toBe(2)
	end)

	it("has room for long strings", function()
		local data, changes = {}, {}
		for id = 1, 40 do
			data[id] = { a = id, b = "x" }
		end
		for id = 1, 4 do
			changes[id * 9] = { a = 200, b = string.rep("s", 60000 * id) }
		end
		local got, want, img = both(t.Struct({ a = t.U8, b = t.String(300000) }), data, changes)
		expect(img.Rec).toBeTruthy()
		expect(record(got) == record(want)).toBe(true)
	end)

	it("counts what custom fields cost the reader, as a build from scratch does", function()
		local custom = t.Custom({
			Id = "DeltaInPlace",
			MinSize = 1,
			MaxSize = 1,
			Write = function(b, c, v)
				buffer.writeu8(b, c, v)
				return 1
			end,
			Read = function(b, c)
				return buffer.readu8(b, c), 1
			end,
		})
		local data = {}
		for id = 1, 40 do
			data[id] = { a = id, b = 1 }
		end
		local got, want =
			both(t.Struct({ a = t.U8, b = custom }), data, { [3] = { a = 9, b = 2 }, [30] = { a = 1, b = 3 } })
		expect(want.Gen).toBeGreaterThan(0)
		expect(got.Gen).toBe(want.Gen)
		expect(record(got) == record(want)).toBe(true)
	end)

	it("asks a row's fields once each", function()
		local plan = Delta.Plan(t.Map(t.U8, t.Struct({ a = t.U8, b = t.U16 }), 64), "Once")
		local scratch = Writer.NewStream()
		local data = {}
		for id = 1, 20 do
			data[id] = { a = id, b = id }
		end
		local img = Delta.Image(plan, data, scratch)
		local asked = {}
		local lazy = setmetatable({}, {
			__index = function(_, key)
				asked[key] = (asked[key] or 0) + 1
				return 7
			end,
		})
		expect(Delta.Image(plan, { [3] = lazy }, scratch, img, true, {})).toBeTruthy()
		expect(asked).toEqual({ a = 1, b = 1 })
	end)

	it("leaves the image alone when a later row is not valid", function()
		local plan = Delta.Plan(t.Map(t.U8, t.Struct({ a = t.U8, b = t.String(4) }), 64), "Invalid")
		local scratch = Writer.NewStream()
		local data = {}
		for id = 1, 40 do
			data[id] = { a = id, b = "x" }
		end
		local img = Delta.Image(plan, data, scratch)
		local before = text(img)
		for _, bad in { { a = 256, b = "x" }, { a = 1.5, b = "x" }, { a = 1, b = "too long" }, 5 } :: { any } do
			expect(Delta.Image(plan, { [2] = { a = 200, b = "y" }, [9] = bad }, scratch, img, true, {})).toBeNil()
			expect(text(img)).toBe(before)
			expect(img.Next).toBeNil()
		end
		local after = Delta.Image(plan, { [2] = { a = 200, b = "y" } }, scratch, img, true, {})
		data[2] = { a = 200, b = "y" }
		expect(text(after)).toBe(text(Delta.Image(plan, data, scratch)))
	end)
end)
