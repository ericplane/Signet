--!nonstrict
-- A full encode and decode serves as the reference for each delta update.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Delta = require(Signet.Codec.Delta)
local Writer = require(Signet.Codec.Writer)
local Reader = require(Signet.Codec.Reader)
local Compile = require(Signet.Schema.Compile)
local Const = require(Signet.Core.Const)
local Seeded = require(script.Parent.Parent.Parent.Helpers.Seeded)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T
local Status = Const.Status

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

local Mixed = t.Struct({
	n = t.I16,
	big = t.U32,
	q = t.Float(-500, 500, 1 / 64),
	f = t.F64,
	h = t.F16,
	col = t.Color3,
	v2 = t.Vector2(),
	qv = t.Vector3(t.Float(-100, 100, 0.5)),
	on = t.Bool,
	name = t.String(12),
	tag = t.Optional(t.String(6)),
	kind = t.Enum("a", "b", "c"),
	inner = t.Struct({ x = t.U8, y = t.Bool }),
	list = t.Array(t.U8, 4),
	ranged = t.Float(5, 10),
})

local function plain(node)
	return Compile.Payload(node, {
		Direction = "S2C",
		Path = "DeltaSpec",
		AllowUnknown = false,
		AllowCustom = false,
		Studio = false,
		Warn = function() end,
	})
end

local scratch = Writer.NewStream()
local reader = Reader.New()

-- The reference client decodes the whole value without a delta.
local function decodePlain(codec, value)
	local b, c, st = codec.Encode(scratch, scratch.Buf, 0, value)
	scratch.Buf = b
	assert(st == nil, "plain encode failed")
	local bytes = buffer.create(c)
	buffer.copy(bytes, 0, b, 0, c)
	Reader.Reset(reader, bytes, 0, c, {}, 0, "S2C")
	local out = {}
	local status = codec.Decode(reader, 0, out, 1)
	assert(status == 0, "plain decode failed")
	return out[1]
end

-- The lead byte precedes the encoded body.
local function record(lead: number, enc): buffer
	local b = buffer.create(enc.N + 1)
	buffer.writeu8(b, 0, lead)
	buffer.copy(b, 1, enc.Buf, 0, enc.N)
	return b
end

local function read(plan, rx, bytes: buffer)
	Reader.Reset(reader, bytes, 0, buffer.len(bytes), {}, 0, "S2C")
	local out = {}
	local status, c = Delta.Read(plan, rx, reader, 0, out, 1)
	return status, out[1], c
end

local function image(plan, value, prev, own)
	local img = Delta.Image(plan, value, scratch, prev, own)
	assert(img ~= nil, "image failed")
	return img
end

-- Compare the image bytes after key reuse with those of a fresh build.
local function imageText(img)
	return table.concat(
		{ buffer.tostring(img.Num), table.concat(img.Whole, "|"), table.concat(img.Keys or {}, "|") },
		"#"
	)
end

-- Snap compares index values. Both signs of zero count as one value,
-- and two NaNs count as a match.
local function snapsAgree(a, b, n: number)
	for i = 1, n do
		local x, y = a[i], b[i]
		if not (rawequal(x, y) or (x ~= x and y ~= y)) then
			return false
		end
	end
	return true
end

-- Apply the keyframe so the client starts with img as its base.
local function client(plan, img)
	local rx = Delta.NewRx()
	local status = read(plan, rx, record(0, Delta.Encode(plan, nil, img)))
	assert(status == 0, `keyframe refused: {status}`)
	return rx
end

describe("plan", function()
	it("uses Codec/DeltaPlan's field classes (Codec/Delta keeps them as literals for native code)", function()
		local DeltaPlan = require(Signet.Codec.DeltaPlan)
		expect({ Delta.Bool, Delta.Index, Delta.Xor, Delta.Whole }).toEqual({
			DeltaPlan.Bool,
			DeltaPlan.Index,
			DeltaPlan.Xor,
			DeltaPlan.Whole,
		})
	end)

	it("classifies top-level fields by their encoding", function()
		local plan = Delta.Plan(Mixed, "P")
		local classes = {}
		for _, f in plan.Fields do
			classes[f.Key] = f.Class
		end
		expect(classes).toEqual({
			n = Delta.Index,
			big = Delta.Index,
			q = Delta.Index,
			f = Delta.Xor,
			h = Delta.Xor,
			col = Delta.Index,
			v2 = Delta.Xor,
			qv = Delta.Index,
			on = Delta.Bool,
			name = Delta.Whole,
			tag = Delta.Whole,
			kind = Delta.Whole,
			inner = Delta.Whole,
			list = Delta.Whole,
			ranged = Delta.Xor,
		})
		local s1 = Delta.Plan(t.Array(Entity, 128), "S1")
		expect(s1.Array).toBe(true)
		expect(s1.NumW).toBe(2 + 12 + 6 + 1 + 4)
	end)

	it("refuses roots it cannot diff and references or generic data anywhere", function()
		expect(function()
			Delta.Plan(t.U16, "P")
		end).toThrow("needs a struct, an array or a map value")
		expect(function()
			Delta.Plan(t.Optional(Entity), "P")
		end).toThrow("needs a struct, an array or a map value")
		expect(function()
			Delta.Plan(t.Struct({ part = t.Optional(t.Instance.BasePart) }), "P")
		end).toThrow("cannot carry t.Instance")
		expect(function()
			Delta.Plan(t.Array(t.Struct({ who = t.Player }), 4), "P")
		end).toThrow("cannot carry t.Player")
		expect(function()
			Delta.Plan(t.Struct({ blob = t.Unknown() }), "P")
		end).toThrow("cannot carry t.Unknown")
	end)

	it("takes a map of structs or single values, keyed by numbers, strings, enums or Bools", function()
		local inv = Delta.Plan(t.Map(t.U32, t.Struct({ kind = t.U16, count = t.U16 }), 4096), "Inv")
		expect(inv.Keyed).toBe(true)
		expect(inv.Array).toBe(true)
		expect(inv.Max).toBe(4096)
		expect(inv.F).toBe(2)
		expect(Delta.Plan(t.Map(t.String(16), t.U8), "Tags").F).toBe(1)
		expect(Delta.Plan(t.Map(t.Enum("a", "b"), t.Bool), "Flags").Keyed).toBe(true)
		expect(Delta.Plan(t.Map(t.Clamp(t.F16), t.U8), "Clamped").Keyed).toBe(true)
		expect(function()
			Delta.Plan(t.Map(t.Struct({ x = t.U8 }), t.U8), "P")
		end).toThrow("map keys must be numbers, strings, enums or Bools")
		expect(function()
			Delta.Plan(t.Map(t.Vector3(), t.U8), "P")
		end).toThrow("map keys must be numbers, strings, enums or Bools")
		expect(function()
			Delta.Plan(t.Map(t.U8, t.Struct({ owner = t.Player })), "P")
		end).toThrow("cannot carry t.Player")
		expect(function()
			Delta.Plan(t.Set(t.U8), "P")
		end).toThrow("needs a struct, an array or a map value")
	end)

	it("is an option of Net.Value, in the member hash only when set", function()
		local a = Net.Define("DeltaSpecHashA", { V = Net.Value(t.Array(Entity, 8)) })
		local b = Net.Define("DeltaSpecHashA", { V = Net.Value(t.Array(Entity, 8), { Delta = true }) })
		local internal = require(Signet.Debug.Why)
		local _ = internal
		local Define = require(Signet.Schema.Define)
		local ra, rb = Define.Record(a), Define.Record(b)
		expect(ra.Members[1].Hash0 == rb.Members[1].Hash0 and ra.Members[1].Hash1 == rb.Members[1].Hash1).toBe(false)
		expect(rb.Members[1].Delta).never.toBeNil()
		expect(ra.Members[1].Delta).toBeNil()
		expect(function()
			Net.Define("DeltaSpecBad", { V = Net.Value(t.U8, { Delta = true }) })
		end).toThrow("needs a struct, an array or a map value")
		expect(function()
			Net.Define("DeltaSpecBad2", { V = Net.Value(t.Array(Entity, 8), { Deltas = true }) })
		end).toThrow("unknown option")
	end)
end)

-- A seed makes the random values and their small changes repeatable.
local function randomEntity(rng, i)
	return {
		id = i,
		pos = Vector3.new(rng:NextNumber(-500, 500), rng:NextNumber(0, 200), rng:NextNumber(-500, 500)),
		rot = Vector3.new(rng:NextNumber(-3, 3), rng:NextNumber(-3, 3), rng:NextNumber(-0.3, 0.3)),
		hp = rng:NextInteger(0, 100),
		alive = rng:NextNumber() < 0.9,
		crouching = rng:NextNumber() < 0.2,
		sprinting = rng:NextNumber() < 0.4,
		grounded = rng:NextNumber() < 0.7,
	}
end

local function stepEntity(rng, e)
	local n = table.clone(e)
	if rng:NextNumber() < 0.8 then
		n.pos = e.pos + Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(-0.1, 0.1), rng:NextNumber(-1, 1))
	end
	if rng:NextNumber() < 0.6 then
		n.rot = e.rot + Vector3.new(0, rng:NextNumber(-0.2, 0.2), 0)
	end
	if rng:NextNumber() < 0.1 then
		n.hp = rng:NextInteger(0, 100)
	end
	if rng:NextNumber() < 0.05 then
		n.crouching = not e.crouching
	end
	if rng:NextNumber() < 0.01 then
		n.id = rng:NextInteger(0, 65535)
	end
	return n
end

local function randomMixed(rng)
	return {
		n = rng:NextInteger(-32768, 32767),
		big = rng:NextInteger(0, 4294967295),
		q = rng:NextNumber(-500, 500),
		f = rng:NextNumber(-1e6, 1e6),
		h = rng:NextNumber(-60000, 60000),
		col = Color3.new(rng:NextNumber(), rng:NextNumber(), rng:NextNumber()),
		v2 = Vector2.new(rng:NextNumber(-10, 10), rng:NextNumber(-10, 10)),
		qv = Vector3.new(rng:NextNumber(-100, 100), rng:NextNumber(-100, 100), rng:NextNumber(-100, 100)),
		on = rng:NextNumber() < 0.5,
		name = string.rep("x", rng:NextInteger(0, 12)),
		tag = if rng:NextNumber() < 0.5 then "t" .. rng:NextInteger(0, 9) else nil,
		kind = ({ "a", "b", "c" })[rng:NextInteger(1, 3)],
		inner = { x = rng:NextInteger(0, 255), y = rng:NextNumber() < 0.5 },
		list = table.create(rng:NextInteger(0, 4), rng:NextInteger(0, 255)),
		ranged = rng:NextNumber(5, 10),
	}
end

local function stepMixed(rng, v)
	local n = table.clone(v)
	local fresh = randomMixed(rng)
	for key, x in fresh do
		if rng:NextNumber() < 0.3 then
			n[key] = x
		end
	end
	if rng:NextNumber() < 0.3 then
		n.tag = nil
	end
	if rng:NextNumber() < 0.2 then
		n.q = math.clamp(v.q + rng:NextInteger(-3, 3) / 64, -500, 500)
	end
	return n
end

local function rounds(plan, codec, first, step, count: number, seed: number)
	local rng = Random.new(seed)
	local value = first(rng)
	local img = image(plan, value)
	local fast = client(plan, img)
	-- Taking every third update makes deltas span three versions.
	local slow = client(plan, img)
	local slowImg = img
	local deltas, keyframes = 0, 0
	for round = 1, count do
		value = step(rng, value)
		-- Set hands over the newest image's Snap and, for maps, ByKey. The patched
		-- image must match a fresh build and its record must match a comparison of
		-- every element.
		local nextImg = image(plan, value, img, true)
		local scratchImg = image(plan, value)
		expect(imageText(nextImg)).toBe(imageText(scratchImg))
		expect(nextImg.N).toBe(scratchImg.N)
		expect(img.Snap).toBe(nil)
		-- Dense arrays keep no Snap.
		if nextImg.Snap ~= nil then
			expect(snapsAgree(nextImg.Snap, scratchImg.Snap, nextImg.N * plan.F)).toBe(true)
		end
		if plan.Keyed then
			local byKeyCount = 0
			for _ in nextImg.ByKey do
				byKeyCount += 1
			end
			expect(byKeyCount).toBe(nextImg.N)
			for i, key in nextImg.LKeys do
				expect(nextImg.ByKey[key]).toBe(nextImg.Keys[i])
			end
		end
		local want = decodePlain(codec, value)
		local d = Delta.Encode(plan, img, nextImg)
		expect(buffer.tostring(d.Buf)).toBe(buffer.tostring(Delta.Encode(plan, img, scratchImg).Buf))
		local status, got = read(plan, fast, record(fast.Held, d))
		expect(status).toBe(0)
		expect(got).toEqual(want)
		deltas += d.N
		if round % 3 == 0 then
			local status2, got2 = read(plan, slow, record(slow.Held, Delta.Encode(plan, slowImg, nextImg)))
			expect(status2).toBe(0)
			expect(got2).toEqual(want)
			slowImg = nextImg
		end
		if round % 50 == 0 then
			-- A keyframe must replace any state the client holds.
			local key = Delta.Encode(plan, nil, nextImg)
			keyframes += key.N
			local status3, got3 = read(plan, fast, record(0, key))
			expect(status3).toBe(0)
			expect(got3).toEqual(want)
			expect(fast.Held).toBe(1)
		end
		img = nextImg
	end
	return deltas, keyframes
end

describe("random mutate-and-compare rounds", function()
	it("S1-shaped entity arrays: growing, shrinking and moving, 300 rounds", function()
		local schema = t.Array(Entity, 128)
		local plan = Delta.Plan(schema, "S1")
		local codec = plain(schema)
		rounds(plan, codec, function(rng)
			local list = {}
			for i = 1, rng:NextInteger(0, 100) do
				list[i] = randomEntity(rng, i)
			end
			return list
		end, function(rng, list)
			local out = {}
			for i, e in list do
				out[i] = stepEntity(rng, e)
			end
			local r = rng:NextNumber()
			if r < 0.1 and #out < 128 then
				for _ = 1, rng:NextInteger(1, 128 - #out) do
					table.insert(out, randomEntity(rng, #out + 1))
				end
			elseif r < 0.2 then
				for _ = 1, rng:NextInteger(0, #out) do
					table.remove(out)
				end
			end
			return out
		end, 300, 11)
	end)

	it("every field class in a struct root, 2,000 rounds", function()
		local plan = Delta.Plan(Mixed, "Mixed")
		rounds(plan, plain(Mixed), randomMixed, stepMixed, 2000, 12)
	end)

	it("every whole-number and stepped kind, up to its limits, alone and in structs, 300 rounds each", function()
		local kinds = {
			{ t.U8, 0, 255, 1 },
			{ t.I8, -128, 127, 1 },
			{ t.U16, 0, 65535, 1 },
			{ t.I16, -32768, 32767, 1 },
			{ t.U24, 0, 16777215, 1 },
			{ t.I24, -8388608, 8388607, 1 },
			{ t.U32, 0, 4294967295, 1 },
			{ t.I32, -2147483648, 2147483647, 1 },
			{ t.Int(-70000, 70000), -70000, 70000, 1 },
			{ t.Float(-500, 500, 1 / 8192), -500, 500, 1 / 8192 },
			{ t.Int(-5, 5000000), -5, 5000000, 1 },
		}
		local function pick(rng, kind)
			local low, high, step = kind[2], kind[3], kind[4]
			local at = rng:NextInteger(1, 4)
			return if at == 1 then low elseif at == 2 then high else low + step * rng:NextInteger(0, (high - low) / step)
		end
		local fields = {}
		for i, kind in kinds do
			fields[`k{i}`] = kind[1]
			local schema = t.Array(kind[1], 6)
			rounds(Delta.Plan(schema, "Kind"), plain(schema), function(rng)
				return { pick(rng, kind), pick(rng, kind) }
			end, function(rng, list)
				local out = {}
				for j = 1, rng:NextInteger(0, 6) do
					out[j] = if list[j] ~= nil and rng:NextNumber() < 0.5 then list[j] else pick(rng, kind)
				end
				return out
			end, 300, 40 + i)
		end
		local all = t.Struct(fields)
		rounds(Delta.Plan(all, "Kinds"), plain(all), function(rng)
			local value = {}
			for i, kind in kinds do
				value[`k{i}`] = pick(rng, kind)
			end
			return value
		end, function(rng, value)
			local out = table.clone(value)
			for i, kind in kinds do
				if rng:NextNumber() < 0.3 then
					out[`k{i}`] = pick(rng, kind)
				end
			end
			return out
		end, 300, 60)
	end)

	it("a change of nothing but a zero's sign is a change", function()
		local list, struct = t.Array(t.F32, 4), t.Struct({ a = t.F32, b = t.F64, v = t.Vector3() })
		local function zero(rng)
			return if rng:NextNumber() < 0.5 then 0 else -0
		end
		local function first(rng)
			return { zero(rng), zero(rng) }
		end
		rounds(Delta.Plan(list, "Zero"), plain(list), first, first, 100, 70)
		local function value(rng)
			return { a = zero(rng), b = zero(rng), v = Vector3.new(zero(rng), 1, zero(rng)) }
		end
		rounds(Delta.Plan(struct, "Zeros"), plain(struct), value, value, 100, 71)
	end)

	it("arrays of single values, sparse changes in long arrays (list form), 200 rounds", function()
		local schema = t.Array(t.I16, 1200)
		local plan = Delta.Plan(schema, "Ids")
		rounds(plan, plain(schema), function(rng)
			local list = {}
			for i = 1, 1000 do
				list[i] = rng:NextInteger(-32768, 32767)
			end
			return list
		end, function(rng, list)
			local out = table.clone(list)
			for _ = 1, rng:NextInteger(0, 6) do
				out[rng:NextInteger(1, #out)] = rng:NextInteger(-32768, 32767)
			end
			if rng:NextNumber() < 0.05 then
				-- Changing every element exercises the bitmap form.
				for i = 1, #out do
					out[i] = rng:NextInteger(-32768, 32767)
				end
			end
			return out
		end, 200, 13)
	end)
end)

describe("random mutate-and-compare rounds: keyed maps", function()
	local Slot = t.Struct({ kind = t.U16, count = t.U16, f = t.F32, on = t.Bool, tag = t.Optional(t.String(6)) })
	local function randomSlot(rng)
		return {
			kind = rng:NextInteger(0, 600),
			count = rng:NextInteger(0, 99),
			f = rng:NextNumber(-100, 100),
			on = rng:NextNumber() < 0.5,
			tag = if rng:NextNumber() < 0.3 then "t" .. rng:NextInteger(0, 99) else nil,
		}
	end
	local function mapRounds(keyCodec, newKey, seed: number)
		local MAX = 300
		local schema = t.Map(keyCodec, Slot, MAX)
		local plan = Delta.Plan(schema, "Inv")
		local function count(map)
			local n = 0
			for _ in map do
				n += 1
			end
			return n
		end
		return rounds(plan, plain(schema), function(rng)
			local map = {}
			for _ = 1, rng:NextInteger(0, 200) do
				map[newKey(rng)] = randomSlot(rng)
			end
			return map
		end, function(rng, map)
			local r = rng:NextNumber()
			if r < 0.02 then
				return {}
			elseif r < 0.04 then
				local fresh = {}
				for _ = 1, rng:NextInteger(0, MAX) do
					fresh[newKey(rng)] = randomSlot(rng)
				end
				return fresh
			end
			local out = {}
			for key, slot in map do
				local x = rng:NextNumber()
				if x < 0.03 then
					continue
				elseif x < 0.1 then
					local n = table.clone(slot)
					n.count = rng:NextInteger(0, 99)
					if rng:NextNumber() < 0.3 then
						n.f = rng:NextNumber(-100, 100)
					end
					if rng:NextNumber() < 0.2 then
						n.on = not n.on
					end
					out[key] = n
				else
					out[key] = slot
				end
			end
			for _ = 1, rng:NextInteger(0, 6) do
				if count(out) < MAX then
					out[newKey(rng)] = randomSlot(rng)
				end
			end
			return out
		end, 300, seed)
	end

	it("number keys: inserts, removals and per-key updates, 300 rounds", function()
		mapRounds(t.U32, function(rng)
			return rng:NextInteger(0, 4294967295)
		end, 21)
	end)

	it("string keys of varying length, 300 rounds", function()
		mapRounds(t.String(10), function(rng)
			return string.rep("k", rng:NextInteger(0, 3)) .. rng:NextInteger(0, 9999)
		end, 22)
	end)

	it("dense maps: most entries changed every Set, keys inserted and removed, 200 rounds", function()
		local schema = t.Map(t.U16, t.Struct({ x = t.F32, y = t.F32, hp = t.U8 }), 400)
		local plan = Delta.Plan(schema, "Dense")
		local nextKey = 0
		local function shot(rng, map)
			nextKey += 1
			map[nextKey] = { x = rng:NextNumber(-500, 500), y = rng:NextNumber(0, 50), hp = rng:NextInteger(0, 255) }
		end
		rounds(plan, plain(schema), function(rng)
			local map = {}
			for _ = 1, 150 do
				shot(rng, map)
			end
			return map
		end, function(rng, map)
			local out = {}
			-- Density checks resume after 32 Sets. Mix in occasional sparse updates.
			local sparse = rng:NextNumber() < 0.15
			for key, s in map do
				local x = rng:NextNumber()
				if x < 0.04 then
					continue
				elseif sparse and x > 0.05 then
					out[key] = s
				else
					out[key] = { x = s.x + rng:NextNumber(-1, 1), y = s.y, hp = if x < 0.5 then s.hp else 255 - s.hp }
				end
			end
			for _ = 1, rng:NextInteger(0, 6) do
				shot(rng, out)
			end
			return out
		end, 200, 24)
	end)

	it("maps of single values and few keys (bitmap forms), 300 rounds", function()
		local schema = t.Map(t.U8, t.I16, 16)
		local plan = Delta.Plan(schema, "Small")
		rounds(plan, plain(schema), function(rng)
			local map = {}
			for _ = 1, rng:NextInteger(0, 16) do
				map[rng:NextInteger(0, 20)] = rng:NextInteger(-32768, 32767)
			end
			return map
		end, function(rng, map)
			local out = table.clone(map)
			for _ = 1, rng:NextInteger(0, 4) do
				out[rng:NextInteger(0, 20)] = if rng:NextNumber() < 0.4 then nil else rng:NextInteger(-32768, 32767)
			end
			local n = 0
			for key in out do
				n += 1
				if n > 16 then
					out[key] = nil
				end
			end
			return out
		end, 300, 23)
	end)

	it("the same keys every round: per-key updates only, 300 rounds", function()
		local schema = t.Map(t.U16, Slot, 300)
		rounds(Delta.Plan(schema, "SameKeys"), plain(schema), function(rng)
			local map = {}
			for key = 1, 120 do
				map[key * 7] = randomSlot(rng)
			end
			return map
		end, function(rng, map)
			local out = table.clone(map)
			for _ = 1, rng:NextInteger(1, if rng:NextNumber() < 0.1 then 120 else 4) do
				local key = 7 * rng:NextInteger(1, 120)
				local n = table.clone(out[key])
				n.count = (n.count + rng:NextInteger(1, 98)) % 99
				n.on = rng:NextNumber() < 0.5
				out[key] = n
			end
			return out
		end, 300, 25)
	end)
end)

-- When a map keeps all its keys, the client stages the listed entries until the whole
-- record passes. The commit updates the image in place and leaves the caller's earlier
-- value unchanged.
describe("a map's same-keys update", function()
	local Wide = t.Struct({ big = t.U32, n = t.I16, f = t.F64, on = t.Bool, name = t.String(4) })
	local schema = t.Map(t.U16, Wide, 400)
	local plan = Delta.Plan(schema, "Stage")
	local codec = plain(schema)
	local function wide(key: number, salt: number)
		return {
			big = (key * 2654435761 + salt) % 4294967296,
			n = key - 200,
			f = key / 3 + salt,
			on = key % 2 == 0,
			name = "k",
		}
	end
	local function map(n: number, salt: number)
		local m = {}
		for key = 1, n do
			m[key] = wide(key, salt)
		end
		return m
	end
	-- The client's bytes, values and keys must match a client that receives the value
	-- as a keyframe.
	local function sameAsKeyframe(rx, value)
		local ref = client(plan, image(plan, value))
		expect(rx.N).toBe(ref.N)
		expect(buffer.tostring(rx.Num):sub(1, ref.N * plan.NumW)).toBe(buffer.tostring(ref.Num))
		expect(rx.Vals).toEqual(ref.Vals)
		expect(rx.LKeys).toEqual(ref.LKeys)
	end

	it("changes the first, a middle and the last key: the earlier value untouched, unchanged entries shared", function()
		local a = map(9, 0)
		local rx = client(plan, image(plan, a))
		local before = rx.Out
		local b = table.clone(a)
		b[1], b[5], b[9] = wide(1, 7), wide(5, 7), wide(9, 7)
		local status, got = read(plan, rx, record(rx.Held, Delta.Encode(plan, image(plan, a), image(plan, b))))
		expect(status).toBe(0)
		expect(got).toEqual(decodePlain(codec, b))
		expect(before).toEqual(decodePlain(codec, a))
		expect(table.isfrozen(got)).toBe(true)
		for key = 1, 9 do
			expect(got[key] == before[key]).toBe(key ~= 1 and key ~= 5 and key ~= 9)
			expect(table.isfrozen(got[key])).toBe(true)
		end
		expect(rx.Out).toBe(got)
		sameAsKeyframe(rx, b)
	end)

	it("one entry, then every entry at the codec's widest values, then one again", function()
		local a = map(400, 0)
		local ia = image(plan, a)
		local rx = client(plan, ia)
		local b = table.clone(a)
		b[400] = wide(400, 1)
		local ib = image(plan, b)
		local status, got = read(plan, rx, record(rx.Held, Delta.Encode(plan, ia, ib)))
		expect(status).toBe(0)
		expect(got).toEqual(decodePlain(codec, b))
		local c = {}
		for key = 1, 400 do
			local hi = key % 2 == 0
			c[key] = {
				big = if hi then 4294967295 else 0,
				n = if hi then 32767 else -32768,
				f = if hi then 1.7976931348623157e308 else -1.7976931348623157e308,
				on = hi,
				name = if hi then "wxyz" else "",
			}
		end
		local ic = image(plan, c)
		status, got = read(plan, rx, record(rx.Held, Delta.Encode(plan, ib, ic)))
		expect(status).toBe(0)
		expect(got).toEqual(decodePlain(codec, c))
		sameAsKeyframe(rx, c)
		local d = table.clone(c)
		d[1] = wide(1, 3)
		status, got = read(plan, rx, record(rx.Held, Delta.Encode(plan, ic, image(plan, d))))
		expect(status).toBe(0)
		expect(got).toEqual(decodePlain(codec, d))
		sameAsKeyframe(rx, d)
	end)

	it("maps of single values and of strings only (no image bytes)", function()
		for _, node in { t.Map(t.U8, t.U32, 16), t.Map(t.U8, t.String(8), 16) } do
			local p, cd = Delta.Plan(node, "StageSingle"), plain(node)
			local strings = p.NumW == 0
			local function v(key: number, salt: number): any
				return if strings then string.rep("s", (key + salt) % 9) else (key * 1000003 + salt) % 4294967296
			end
			local a, b = {}, {}
			for key = 1, 16 do
				a[key], b[key] = v(key, 0), v(key, if key % 3 == 0 then 5 else 0)
			end
			local ia = image(p, a)
			local rx = Delta.NewRx()
			expect((read(p, rx, record(0, Delta.Encode(p, nil, ia))))).toBe(0)
			local status, got = read(p, rx, record(rx.Held, Delta.Encode(p, ia, image(p, b))))
			expect(status).toBe(0)
			expect(got).toEqual(decodePlain(cd, b))
		end
	end)

	it("refused at the first, a middle or the last listed entry: nothing applied, the next records exact", function()
		local small = Delta.Plan(t.Map(t.U8, t.U8, 16), "StageRefused")
		local a = { [1] = 10, [2] = 20, [3] = 30 }
		local ia = image(small, a)
		local d = Delta.Encode(small, ia, image(small, { [1] = 11, [2] = 21, [3] = 31 }))
		for entry = 1, 3 do
			local bad = record(1, d)
			-- The last bytes hold each entry's zigzag delta. A zero
			-- delta must fail with Range.
			buffer.writeu8(bad, buffer.len(bad) - 4 + entry, 0)
			local rx = Delta.NewRx()
			local _, first = read(small, rx, record(0, Delta.Encode(small, nil, ia)))
			local vals = table.clone(rx.Vals)
			local status = read(small, rx, bad)
			expect(status).toBe(Status.Range)
			expect(rx.Held).toBe(0)
			expect(rx.Out).toBe(first)
			expect(rx.Vals).toEqual(vals)
			expect(first).toEqual(a)
			expect(buffer.readu8(rx.Num, 0) + buffer.readu8(rx.Num, 1) + buffer.readu8(rx.Num, 2)).toBe(60)
			-- After a keyframe restores the client, update the same keys and then
			-- another map to catch any entries still staged.
			local want = { [1] = 12, [2] = 22, [3] = 32 }
			local ib = image(small, { [1] = 11, [2] = 21, [3] = 31 })
			expect((read(small, rx, record(0, Delta.Encode(small, nil, ib))))).toBe(0)
			local status2, got = read(small, rx, record(rx.Held, Delta.Encode(small, ib, image(small, want))))
			expect(status2).toBe(0)
			expect(got).toEqual(want)
			local other = client(plan, image(plan, map(3, 0)))
			local b = map(3, 0)
			b[2] = wide(2, 9)
			local status3, got3 =
				read(plan, other, record(other.Held, Delta.Encode(plan, image(plan, map(3, 0)), image(plan, b))))
			expect(status3).toBe(0)
			expect(got3).toEqual(decodePlain(codec, b))
		end
	end)

	it("holds no staged element once the record is applied: an element replaced since is collectable", function()
		local small = Delta.Plan(t.Map(t.U8, t.Struct({ n = t.U16 }), 16), "StageHeld")
		local alive = setmetatable({}, { __mode = "v" })
		local rx = Delta.NewRx()
		do
			local ia = image(small, { [1] = { n = 1 }, [2] = { n = 2 }, [3] = { n = 3 } })
			local ib = image(small, { [1] = { n = 11 }, [2] = { n = 12 }, [3] = { n = 13 } })
			read(small, rx, record(0, Delta.Encode(small, nil, ia)))
			local _, got = read(small, rx, record(rx.Held, Delta.Encode(small, ia, ib)))
			alive.Elem = got[3]
			-- A keyframe with different values clears the updated entries from the
			-- client's state.
			read(small, rx, record(0, Delta.Encode(small, nil, image(small, { [1] = { n = 5 } }))))
		end
		-- As in Records.spec, allocate until the collector reclaims several weakly held
		-- markers in succession.
		for _ = 1, 3 do
			local canary = setmetatable({ {} }, { __mode = "v" })
			local n = 0
			while canary[1] ~= nil and n < 5e7 do
				local _ = table.create(256)
				n += 1
			end
			expect(canary[1]).toBeNil()
		end
		expect(alive.Elem).toBeNil()
	end)

	it("two maps' updates in turn share no staged element", function()
		local small = Delta.Plan(t.Map(t.U8, t.U8, 16), "StageTurns")
		local wa, sa = map(50, 0), { [1] = 1, [2] = 2 }
		local iwa, isa = image(plan, wa), image(small, sa)
		local rw, rs = client(plan, iwa), client(small, isa)
		for round = 1, 20 do
			local wb = table.clone(wa)
			for key = round, 50, 7 do
				wb[key] = wide(key, round)
			end
			local sb = { [1] = round + 1, [2] = if round % 2 == 0 then 2 else 3 }
			local iwb, isb = image(plan, wb), image(small, sb)
			local s1, g1 = read(plan, rw, record(rw.Held, Delta.Encode(plan, iwa, iwb)))
			local s2, g2 = read(small, rs, record(rs.Held, Delta.Encode(small, isa, isb)))
			expect(s1).toBe(0)
			expect(s2).toBe(0)
			expect(g1).toEqual(decodePlain(codec, wb))
			expect(g2).toEqual(sb)
			wa, sa, iwa, isa = wb, sb, iwb, isb
		end
	end)
end)

describe("patched images", function()
	-- Compare a Set that reuses the previous image with a fresh build and with the
	-- value the client applies.
	local function step(plan, codec, img, value, rx)
		local nextImg = image(plan, value, img, true)
		local ref = image(plan, value)
		expect(imageText(nextImg)).toBe(imageText(ref))
		-- Dense arrays keep no Snap.
		if nextImg.Snap ~= nil then
			expect(snapsAgree(nextImg.Snap, ref.Snap, nextImg.N * plan.F)).toBe(true)
		end
		expect(img.Snap).toBe(nil)
		local d = Delta.Encode(plan, img, nextImg)
		expect(buffer.tostring(d.Buf)).toBe(buffer.tostring(Delta.Encode(plan, img, ref).Buf))
		local status, got = read(plan, rx, record(rx.Held, d))
		expect(status).toBe(0)
		expect(got).toEqual(decodePlain(codec, value))
		return nextImg
	end

	it("finds every change in a map changed in place and Set again, as the bench and most games do", function()
		local schema = t.Map(t.U16, t.Struct({ count = t.U16, level = t.U8, equipped = t.Bool }), 4096)
		local plan, codec = Delta.Plan(schema, "Records"), plain(schema)
		local rng = Random.new(31)
		local records = {}
		for id = 1, 2000 do
			records[id] = { count = rng:NextInteger(0, 999), level = rng:NextInteger(1, 99), equipped = false }
		end
		local img = image(plan, records)
		local rx = client(plan, img)
		for round = 1, 60 do
			for _ = 1, 20 do
				local rec = records[rng:NextInteger(1, 2000)]
				if rec ~= nil then
					local which = rng:NextInteger(1, 3)
					if which == 1 then
						rec.count = (rec.count + rng:NextInteger(1, 50)) % 65536
					elseif which == 2 then
						rec.level = rec.level % 99 + 1
					else
						rec.equipped = not rec.equipped
					end
				end
			end
			if round % 7 == 0 then
				records[rng:NextInteger(1, 2000)] = nil
				records[2000 + round] = { count = round, level = 1, equipped = true }
			end
			img = step(plan, codec, img, records, rx)
			expect(img.From ~= nil).toBe(true)
		end
		local same = image(plan, records, img, true)
		expect(same.Chg).toEqual({})
		expect(Delta.Encode(plan, img, same).N).toBe(6)
	end)

	it("treats -0 and 0 as different where their bytes differ, and never trusts tables or userdata", function()
		local schema = t.Struct({
			f = t.F32,
			v = t.Vector3(),
			q = t.Float(-1, 1, 0.5),
			opt = t.Optional(t.F64),
			inner = t.Struct({ x = t.U8 }),
			name = t.String(8),
			col = t.Color3,
		})
		local plan, codec = Delta.Plan(schema, "Signs"), plain(schema)
		local value = {
			f = 0,
			v = Vector3.new(0, 1, 0),
			q = 0,
			opt = 0,
			inner = { x = 1 },
			name = "a",
			col = Color3.new(0, 0, 0),
		}
		local img = image(plan, value)
		local rx = client(plan, img)
		local edits = {
			function()
				value.f = -0
			end,
			function()
				value.v = Vector3.new(-0, 1, 0)
			end,
			function()
				value.opt = -0
			end,
			function()
				value.q = -0
			end,
			function()
				value.inner.x = 2
			end,
			function()
				value.name = "b"
				value.opt = nil
			end,
			function()
				value.col = Color3.new(1, 0, 0)
			end,
			function()
				value.f = 0
				value.v = Vector3.new(0, 1, -0)
				value.opt = 1.5
			end,
		}
		for _, edit in edits do
			edit()
			img = step(plan, codec, img, value, rx)
		end
		expect(Delta.Same(0 / 0, 0 / 0)).toBe(false)
		expect(Delta.Same(0, -0)).toBe(false)
		expect(Delta.Same(Vector3.new(0, 1, 2), Vector3.new(-0, 1, 2))).toBe(false)
		expect(Delta.Same("x", "x")).toBe(true)
		local t1 = {}
		expect(Delta.Same(t1, t1)).toBe(false)
	end)

	it("leaves the newest image as it was when a Set is refused", function()
		local schema = t.Map(t.F16, t.Struct({ a = t.U8, b = t.String(4) }), 64)
		local plan, codec = Delta.Plan(schema, "Refused")
		codec = plain(schema)
		local map = { [1] = { a = 1, b = "x" }, [2] = { a = 2, b = "y" }, [3] = { a = 3, b = "z" } }
		local img = image(plan, map)
		local rx = client(plan, img)
		local before = imageText(img)
		local snap = img.Snap
		local function refused(value)
			local ok, got = pcall(Delta.Image, plan, value, scratch, img, true)
			expect(ok and got ~= nil).toBe(false)
			expect(img.Snap).toBe(snap)
			expect(imageText(img)).toBe(before)
		end
		refused({ [1] = { a = 1, b = "x" }, [2] = { a = 300, b = "y" }, [3] = { a = 3, b = "z" } })
		refused({ [1] = { a = 1, b = "x" }, [2] = { a = 2, b = "toolong" }, [3] = { a = 3, b = "z" } })
		refused({ [1] = { a = 1, b = "x" }, [2] = 5, [3] = { a = 3, b = "z" } })
		refused({
			[1] = { a = 1, b = "x" },
			[2] = { a = 2, b = "y" },
			[3] = { a = 3, b = "z" },
			[1e9] = { a = 1, b = "" },
		})
		refused({
			[1] = { a = 1, b = "x" },
			[2] = { a = 2, b = "y" },
			[3] = { a = 3, b = "z" },
			[1.0001] = { a = 1, b = "" },
		})
		local big = table.clone(map)
		for k = 10, 80 do
			big[k] = { a = 0, b = "" }
		end
		refused(big)
		-- The new key quantises to the removed key's bytes. A fresh build counts the
		-- entry as kept.
		img = step(
			plan,
			codec,
			img,
			{ [1.0001] = { a = 9, b = "x" }, [2] = { a = 2, b = "y" }, [3] = { a = 3, b = "z" } },
			rx
		)
		expect(img.From).toBe(nil)
		img = step(
			plan,
			codec,
			img,
			{ [1.0001] = { a = 9, b = "w" }, [3] = { a = 4, b = "z" }, [4] = { a = 1, b = "" } },
			rx
		)
		expect(img.From ~= nil).toBe(true)
	end)

	it("skips the compare for a number of Sets after one that changed most elements, then compares again", function()
		for _, schema in { t.Array(t.U16, 64), t.Map(t.U8, t.U16, 64) } do
			local plan, codec = Delta.Plan(schema, "Dense"), plain(schema)
			local list = {}
			for i = 1, 40 do
				list[i] = i
			end
			local img = image(plan, list)
			local rx = client(plan, img)
			local function set(mutate)
				list = table.clone(list)
				mutate(list)
				img = step(plan, codec, img, list, rx)
			end
			set(function(l)
				for i = 1, 40 do
					l[i] += 1
				end
			end)
			-- Changing all 40 entries changes the first 16 sampled, which selects the
			-- dense encoding path.
			expect(img.From).toBe(nil)
			local sets = Delta.DenseSets
			expect(img.Dense).toBe(sets)
			for k = 1, sets do
				local keys = img.Keys
				set(function(l)
					l[k] += 1
					if plan.Keyed and k == 5 then
						-- When keys change in a dense map, the merge
						-- must preserve byte order.
						l[50], l[2] = 7, nil
					end
				end)
				expect(img.From).toBe(nil)
				expect(img.Snap == nil).toBe(k < sets)
				if plan.Keyed and k ~= 5 then
					expect(img.Keys).toBe(keys)
				end
				expect(img.Dense).toBe(sets - k)
			end
			set(function(l)
				l[1] += 1
			end)
			expect(img.Chg).toEqual({ 1 })
			expect(img.Dense).toBe(nil)
		end
	end)

	it("keeps the hint's Snap when the image is for another line, and only the newest image holds one", function()
		local schema = t.Array(t.Struct({ id = t.U32, count = t.U16 }), 100)
		local plan = Delta.Plan(schema, "Lines")
		local list = {}
		for i = 1, 50 do
			list[i] = { id = i, count = i }
		end
		local main = image(plan, list)
		local snap = main.Snap
		local other = table.clone(list)
		other[3] = { id = 3, count = 99 }
		-- The first SetFor takes the shared image as a hint.
		local override = image(plan, other, main)
		expect(main.Snap).toBe(snap)
		expect(override.Snap ~= snap).toBe(true)
		expect(imageText(override)).toBe(imageText(image(plan, other)))
		local nextMain = image(plan, list, main, true)
		expect(main.Snap).toBe(nil)
		expect(nextMain.Snap).toBe(snap)
		expect(override.Snap ~= nil).toBe(true)
		-- The override starts with the shared map's keys. A Set on either map must
		-- leave the other's keys alone.
		local mplan = Delta.Plan(t.Map(t.U16, t.U8, 64), "LinesMap")
		local mainMap = image(mplan, { [1] = 1, [2] = 2 })
		local overMap = image(mplan, { [1] = 1, [2] = 3 }, mainMap)
		local mainNext = image(mplan, { [1] = 1, [2] = 2, [3] = 3 }, mainMap, true)
		local overNext = image(mplan, { [1] = 1, [2] = 3, [3] = 4 }, overMap, true)
		expect(imageText(mainNext)).toBe(imageText(image(mplan, { [1] = 1, [2] = 2, [3] = 3 })))
		expect(imageText(overNext)).toBe(imageText(image(mplan, { [1] = 1, [2] = 3, [3] = 4 })))
		local overLast = image(mplan, { [2] = 3, [3] = 5 }, overNext, true)
		expect(imageText(overLast)).toBe(imageText(image(mplan, { [2] = 3, [3] = 5 })))
	end)
end)

-- A converter or table metamethod can reenter Set while the outer image is being built.
describe("nested Sets and lengths", function()
	local hook: (() -> ())? = nil
	local function fire()
		local f = hook
		if f ~= nil then
			hook = nil
			f()
		end
	end
	-- Like Features/Values, each Set uses its own stream and hands over the latest
	-- image as a hint.
	local function set(plan, value, img)
		local nextImg = Delta.Image(plan, value, Writer.NewStream(), img, true)
		assert(nextImg ~= nil, "image refused")
		return nextImg
	end
	local function same(plan, img, value)
		local ref = image(plan, value)
		return imageText(img) == imageText(ref) and (img.Snap == nil or snapsAgree(img.Snap, ref.Snap, img.N * plan.F))
	end
	local function exact(plan, img, value, rx, base, want)
		expect(same(plan, img, value)).toBe(true)
		local status, got = read(plan, rx, record(rx.Held, Delta.Encode(plan, base, img)))
		expect(status).toBe(0)
		expect(got).toEqual(want)
	end

	it("a Set nested in a t.Wrap's toWire leaves both values exact, another value's or its own", function()
		local W = t.Wrap(t.U8, function(v)
			fire()
			return v
		end, function(v)
			return v
		end)
		local schemaA, schemaB = t.Array(t.Struct({ a = t.U8, w = W }), 64), t.Array(t.U16, 64)
		local planA, planB = Delta.Plan(schemaA, "NestA"), Delta.Plan(schemaB, "NestB")
		local codecA, codecB = plain(schemaA), plain(schemaB)
		local listA, listB = {}, {}
		for i = 1, 30 do
			listA[i] = { a = i, w = i }
		end
		for i = 1, 40 do
			listB[i] = i
		end
		local imgA, imgB = image(planA, listA), image(planB, listB)
		local rxA, rxB = client(planA, imgA), client(planB, imgB)
		local newA, newB = table.clone(listA), table.clone(listB)
		newA[1] = { a = 100, w = 1 }
		-- The converter's toWire runs a nested Set between two patched elements.
		newA[5] = { a = 5, w = 50 }
		newA[10] = { a = 77, w = 10 }
		newB[1], newB[2] = 999, 998
		table.insert(newB, 7)
		local nestedB
		hook = function()
			nestedB = set(planB, newB, imgB)
		end
		local nextA = set(planA, newA, imgA)
		expect(hook).toBe(nil)
		exact(planA, nextA, newA, rxA, imgA, decodePlain(codecA, newA))
		exact(planB, nestedB, newB, rxB, imgB, decodePlain(codecB, newB))
		local inner = table.clone(newA)
		inner[2] = { a = 2, w = 20 }
		local outer = table.clone(newA)
		outer[3] = { a = 3, w = 30 }
		outer[4] = { a = 44, w = 4 }
		local nestedA
		hook = function()
			nestedA = set(planA, inner, nextA)
		end
		local outerA = set(planA, outer, nextA)
		expect(same(planA, nestedA, inner)).toBe(true)
		exact(planA, outerA, outer, rxA, nextA, decodePlain(codecA, outer))
		expect(nextA.Snap).toBe(nil)
		local last = table.clone(outer)
		-- Reuse the nested Set's value so an incorrect Snap changes the encoding.
		last[2], last[4] = inner[2], { a = 4, w = 4 }
		exact(planA, set(planA, last, outerA), last, rxA, outerA, decodePlain(codecA, last))
	end)

	it("a Set nested in an element's __index or a map's __iter leaves both maps exact", function()
		local schemaM, schemaN = t.Map(t.U16, t.Struct({ a = t.U8, b = t.U16 }), 64), t.Map(t.U16, t.U8, 64)
		local planM, planN = Delta.Plan(schemaM, "NestM"), Delta.Plan(schemaN, "NestN")
		local codecM, codecN = plain(schemaM), plain(schemaN)
		local mapM, mapN = {}, {}
		for k = 1, 20 do
			mapM[k] = { a = k, b = k }
			mapN[k] = k
		end
		local imgM, imgN = image(planM, mapM), image(planN, mapN)
		local rxM, rxN = client(planM, imgM), client(planN, imgN)
		local newM, newN = table.clone(mapM), table.clone(mapN)
		local real = { a = 33, b = 3 }
		newM[3] = setmetatable({}, {
			__index = function(_, key)
				fire()
				return real[key]
			end,
		})
		newM[7], newM[9], newM[30] = { a = 70, b = 7 }, nil, { a = 1, b = 300 }
		newN[2], newN[4], newN[40], newN[41], newN[6] = nil, nil, 4, 41, 66
		local nestedN
		hook = function()
			nestedN = set(planN, newN, imgN)
		end
		local nextM = set(planM, newM, imgM)
		local plainM = table.clone(newM)
		plainM[3] = real
		exact(planM, nextM, newM, rxM, imgM, decodePlain(codecM, plainM))
		exact(planN, nestedN, newN, rxN, imgN, decodePlain(codecN, newN))
		-- The map's __iter calls Set on the same map while the outer Set
		-- is collecting added keys.
		local inner, outerReal = table.clone(plainM), table.clone(plainM)
		inner[50], inner[1] = { a = 5, b = 50 }, nil
		outerReal[51], outerReal[52], outerReal[8] = { a = 1, b = 51 }, { a = 2, b = 52 }, nil
		local loops = 0
		local outer = setmetatable({}, {
			__index = outerReal,
			__iter = function()
				loops += 1
				local key, steps = nil, 0
				return function()
					steps += 1
					if loops == 2 and steps == 3 then
						fire()
					end
					local v
					key, v = next(outerReal, key)
					return key, v
				end
			end,
		})
		local nestedM
		hook = function()
			nestedM = set(planM, inner, nextM)
		end
		local outerM = set(planM, outer, nextM)
		expect(hook).toBe(nil)
		expect(same(planM, nestedM, inner)).toBe(true)
		exact(planM, outerM, outerReal, rxM, nextM, decodePlain(codecM, outerReal))
		expect(nextM.Snap).toBe(nil)
		local last = table.clone(outerReal)
		last[52], last[60] = nil, { a = 6, b = 60 }
		exact(planM, set(planM, last, outerM), last, rxM, outerM, decodePlain(codecM, last))
	end)

	it("refuses an __len that is not a whole number from 0 to the maximum, with or without a hint", function()
		local schema = t.Array(t.U8, 64)
		local plan, codec = Delta.Plan(schema, "Len"), plain(schema)
		local img = image(plan, { 5, 6, 7, 8 })
		local rx = client(plan, img)
		local snap, before = img.Snap, imageText(img)
		for _, len in { 2.5, 0 / 0, -1, 65, math.huge } do
			local proxy = setmetatable({ 1, 2, 3 }, {
				__len = function()
					return len
				end,
			})
			for _, hinted in { false, true } do
				local ok, got = pcall(Delta.Image, plan, proxy, scratch, if hinted then img else nil, hinted)
				expect(ok).toBe(true)
				expect(got == nil).toBe(true)
			end
			expect(img.Snap).toBe(snap)
			expect(imageText(img) == before).toBe(true)
		end
		local value = { 11, 20, 30, 40, 50 }
		exact(plan, set(plan, value, img), value, rx, img, decodePlain(codec, value))
	end)
end)

local function body(lead: number, parts: { number }): buffer
	local b = buffer.create(#parts + 1)
	buffer.writeu8(b, 0, lead)
	for i, x in parts do
		buffer.writeu8(b, i, x)
	end
	return b
end

describe("canonical checks", function()
	it("refuses padding bits, an index difference of zero, over-long varints", function()
		local plan = Delta.Plan(t.Struct({ a = t.U16 }), "A")
		local rx = client(plan, image(plan, { a = 5 }))
		-- Changing a from 5 to 6 sets the change bit and writes zigzag(1) = 2.
		local held = rx.Held
		expect((read(plan, rx, body(held, { 0x01, 0x02 })))).toBe(0)
		expect(rx.Vals.a).toBe(6)
		local function refused(parts, want)
			local probe = client(plan, image(plan, { a = 6 }))
			local status = read(plan, probe, body(probe.Held, parts))
			expect(status).toBe(want)
			expect(probe.Held).toBe(0)
			expect(probe.Vals.a).toBe(6)
		end
		refused({ 0x03, 0x02 }, Status.Padding)
		refused({ 0x01, 0x00 }, Status.Range)
		refused({ 0x01, 0x82, 0x00 }, Status.VarIntTooLong)
		-- A 16-bit difference fits in 3 groups.
		refused({ 0x01, 0xFF, 0xFF, 0xFF, 0x01 }, Status.VarIntTooLong)
		-- The difference fits in 3 groups but exceeds the limit of 2^16 - 1.
		refused({ 0x01, 0xFF, 0xFF, 0x7F }, Status.Range)
		-- The difference is exactly 2^16, the first value outside the range.
		refused({ 0x01, 0x80, 0x80, 0x04 }, Status.Range)
		refused({ 0x01 }, Status.Truncated)
		-- Resending an unchanged value gives a valid empty delta.
		local probe = client(plan, image(plan, { a = 9 }))
		expect((read(plan, probe, body(probe.Held, { 0x00 })))).toBe(0)
		expect(probe.Held).toBe(2)
	end)

	it("refuses XOR lengths past the width, a zero top byte and all-zero lengths", function()
		local plan = Delta.Plan(t.Struct({ f = t.F32 }), "F")
		-- The XOR of 1.0 and 1.5 is 0x00400000. The bytes 00 00 40 00 need length 3, so
		-- the header bits are 1
		--  (3 << 1).
		local function refused(parts, want)
			local probe = client(plan, image(plan, { f = 1 }))
			local status = read(plan, probe, body(probe.Held, parts))
			expect(status).toBe(want)
			expect(probe.Vals.f).toBe(1)
		end
		local probe = client(plan, image(plan, { f = 1 }))
		expect((read(plan, probe, body(probe.Held, { 0x07, 0x00, 0x00, 0x40 })))).toBe(0)
		expect(probe.Vals.f).toBe(1.5)
		refused({ 0x09, 0x00, 0x00, 0x40, 0x00 }, Status.Range) -- length 4, top byte zero
		refused({ 0x0B, 0x00, 0x00, 0x40, 0x00, 0x00 }, Status.Range) -- length 5 > 4
		refused({ 0x01 }, Status.Range) -- marked changed, length 0
		-- An exponent of all ones makes the f32 decoder refuse the value.
		refused({ 0x09, 0x00, 0x00, 0x00, 0x40 }, Status.NonFinite)
		local half = client(plan, image(plan, { f = 1 }))
		-- The change from 0x3F800000 to 0x3F000000 needs three XOR bytes.
		expect((read(plan, half, body(half.Held, { 0x07, 0x00, 0x00, 0x80 })))).toBe(0)
		expect(half.Vals.f).toBe(0.5)
	end)

	it("checks array lengths, kept elements without a field, fields without a zero and the list form", function()
		local Pair = t.Struct({ a = t.U8, b = t.U8 })
		local plan = Delta.Plan(t.Array(Pair, 8), "Pairs")
		local function refused(rx, parts, want)
			local status = read(plan, rx, body(rx.Held, parts))
			expect(status).toBe(want)
		end
		local base = image(plan, { { a = 1, b = 1 }, { a = 2, b = 2 } })
		-- Both counts are 2 and h is 0. Element 1 changes (1) with a = 1 and b = 0 for
		-- the field bits. Element 2 stays unchanged (0), giving
		-- 0b0011 followed by zigzag(1).
		local rx = client(plan, base)
		expect((read(plan, rx, body(rx.Held, { 2, 2, 0, 0x03, 0x02 })))).toBe(0)
		expect(rx.Vals[1]).toEqual({ a = 2, b = 1 })
		-- Element 1 is marked as changed but has no field bit set.
		refused(client(plan, base), { 2, 2, 0, 0x01 }, Status.Range)
		refused(client(plan, base), { 3, 2, 0, 0x00 }, Status.DeltaBase)
		refused(client(plan, base), { 2, 9, 0, 0x00 }, Status.CountOverMax)
		-- A list is invalid when the bitmap is no larger.
		refused(client(plan, base), { 2, 2, 2, 1, 0x01, 0x02 }, Status.Range)
		-- With ten kept pairs, a list of one is smaller. The listed pair must still
		-- have a field bit set.
		local Pairs = Delta.Plan(t.Array(Pair, 16), "Pairs16")
		local ten = table.create(10, { a = 1, b = 1 })
		local one = client(Pairs, image(Pairs, ten))
		-- Element 5 increases a by 1.
		expect((read(Pairs, one, body(one.Held, { 10, 10, 2, 5, 0x01, 0x02 })))).toBe(0)
		expect(one.Vals[5]).toEqual({ a = 2, b = 1 })
		local bare = client(Pairs, image(Pairs, ten))
		expect((read(Pairs, bare, body(bare.Held, { 10, 10, 2, 5, 0x00 })))).toBe(Status.Range)
		expect(bare.Held).toBe(0)
		-- Of 100 kept elements with one field each, only element 5 changes by +1. The
		-- list is the smaller of the two forms.
		local Bytes = Delta.Plan(t.Array(t.U8, 128), "Bytes")
		local hundred = table.create(100, 3)
		local function bytesClient()
			return client(Bytes, image(Bytes, hundred))
		end
		local listed = bytesClient()
		expect((read(Bytes, listed, body(listed.Held, { 100, 100, 2, 5, 0x02 })))).toBe(0)
		expect(listed.Vals[5]).toBe(4)
		local bitmap = { 100, 100, 0, 0x10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x02 }
		local probe = bytesClient()
		expect((read(Bytes, probe, body(probe.Held, bitmap)))).toBe(Status.Range)
		probe = bytesClient()
		expect((read(Bytes, probe, body(probe.Held, { 100, 100, 2, 0, 0x02 })))).toBe(Status.Range)
		probe = bytesClient()
		expect((read(Bytes, probe, body(probe.Held, { 100, 100, 2, 101, 0x02 })))).toBe(Status.Range)
		-- An appended element has no previous value, so a field without a zero value
		-- must be marked.
		local NoZero = Delta.Plan(t.Array(t.Struct({ a = t.U8, v = t.Float(5, 10) }), 4), "NoZero")
		local nz = Delta.NewRx()
		local status = read(NoZero, nz, body(0, { 0, 1, 0, 0x01, 0x02 }))
		expect(status).toBe(Status.Range)
		expect(nz.N).toBe(0)
	end)

	it("maps: removals, kept changes and inserted keys in their canonical forms", function()
		local plan = Delta.Plan(t.Map(t.U8, t.U8, 16), "Map")
		local base = image(plan, { [1] = 10, [2] = 20, [3] = 30 })
		-- The bitmap removes key 2, updates key 3 and inserts key 5.
		local good = { 3, 3, 0, 0, 0x32, 0x02, 0x05, 0x64 }
		local d = Delta.Encode(plan, base, image(plan, { [1] = 10, [3] = 31, [5] = 50 }))
		local bytes = {}
		for i = 0, d.N - 1 do
			bytes[i + 1] = buffer.readu8(d.Buf, i)
		end
		expect(bytes).toEqual(good)
		local rx = client(plan, base)
		local status, got = read(plan, rx, body(rx.Held, good))
		expect(status).toBe(0)
		expect(got).toEqual({ [1] = 10, [3] = 31, [5] = 50 })
		expect(rx.Keys).toEqual({ "\1", "\3", "\5" })
		local function refused(parts, want)
			local probe = client(plan, base)
			local before = probe.Vals
			expect((read(plan, probe, body(probe.Held, parts)))).toBe(want)
			expect(probe.Held).toBe(0)
			expect(probe.Vals).toBe(before)
			expect(probe.N).toBe(3)
		end
		-- Nothing is removed or changed. Two empty lists (hr = 1, h = 1) need less
		-- space than a 3-bit bitmap.
		expect((read(plan, client(plan, base), body(1, { 3, 3, 1, 1 })))).toBe(0)
		-- The empty removal list is smaller than the bitmap.
		refused({ 3, 3, 0, 1, 0x00 }, Status.Range)
		-- The two insertions bring nNew to 5 and set both field bits to 1. The keys
		-- arrive out of order, 5 before 4.
		refused({ 3, 5, 1, 1, 0x03, 0x05, 0x02, 0x04, 0x02 }, Status.Range)
		-- Key 1 is already kept, so inserting it must give DuplicateKey as in any map.
		refused({ 3, 4, 1, 1, 0x01, 0x01, 0x02 }, Status.DuplicateKey)
		-- A key removed and reinserted with the same bytes uses the kept-key form.
		refused({ 3, 3, 0, 1, 0x0A, 0x02, 0x02 }, Status.Range)
		-- The removal list has hr = 2 and gap = 2, but the bitmap is no larger. The
		-- header h = 1 says nothing else changes.
		refused({ 3, 2, 2, 2, 1 }, Status.Range)
		-- The reader cannot remove more entries than the base contains or keep more
		-- than the new map holds.
		refused({ 3, 2, 5, 1, 1, 1, 1, 0, 0x00 }, Status.CountOverMax)
		refused({ 3, 2, 1, 1 }, Status.CountOverMax)
		-- The client's count disagrees with nOld.
		refused({ 4, 4, 1, 1 }, Status.DeltaBase)
		-- A long map lets the list encode both a removal gap of 0 and a gap past the
		-- last base element.
		local long = {}
		for i = 1, 100 do
			long[i] = i
		end
		local Long = Delta.Plan(t.Map(t.U8, t.U8, 128), "Long")
		local longBase = image(Long, long)
		local function longRefused(parts, want)
			local probe = client(Long, longBase)
			expect((read(Long, probe, body(probe.Held, parts)))).toBe(want)
		end
		local ok = client(Long, longBase)
		expect((read(Long, ok, body(ok.Held, { 100, 99, 2, 7, 1 })))).toBe(0)
		expect(ok.N).toBe(99)
		expect(ok.Set[7]).toBeNil()
		expect(ok.Set[8]).toBe(true)
		longRefused({ 100, 99, 2, 0, 1 }, Status.Range)
		longRefused({ 100, 99, 2, 101, 1 }, Status.Range)
	end)

	it("maps: keys whose bytes differ but whose values collide are refused", function()
		local plan = Delta.Plan(t.Map(t.F32, t.U8, 4), "Floats")
		-- The keyframe inserts 0 and -0 with value 1 each. Their bytes differ (00000000
		-- and 00000080), but the keys compare equal.
		local rx = Delta.NewRx()
		local status = read(plan, rx, body(0, { 0, 2, 0, 0, 0x03, 0, 0, 0, 0, 0x02, 0, 0, 0, 0x80, 0x02 }))
		expect(status).toBe(Status.DuplicateKey)
		expect(rx.N).toBe(0)
		-- Two distinct keys can quantise to the same bytes. The
		-- server must refuse that map.
		local q = Delta.Plan(t.Map(t.Float(0, 10, 1), t.U8, 4), "Quantised")
		expect(function()
			Delta.Image(q, { [1.1] = 1, [1.2] = 2 }, scratch)
		end).toThrow("two keys encode to the same bytes")
		local earlier = image(q, { [1.1] = 1 })
		expect(function()
			Delta.Image(q, { [1.1] = 1, [1.2] = 2 }, scratch, earlier)
		end).toThrow("two keys encode to the same bytes")
	end)

	it("refuses a delta whose base the client does not hold, then every delta until a keyframe", function()
		local plan = Delta.Plan(t.Struct({ a = t.U16, b = t.Bool }), "Base")
		local rx = client(plan, image(plan, { a = 1, b = false }))
		expect(rx.Held).toBe(1)
		local d = Delta.Encode(plan, image(plan, { a = 1, b = false }), image(plan, { a = 2, b = true }))
		local status, _, c = read(plan, rx, record(7, d))
		expect(status).toBe(Status.DeltaBase)
		expect(c).toBe(d.N + 1)
		expect(rx.Held).toBe(0)
		expect(rx.Vals.a).toBe(1)
		-- Once the client forgets the base, only a keyframe can restore it.
		expect((read(plan, rx, record(1, d)))).toBe(Status.DeltaBase)
		local key = Delta.Encode(plan, nil, image(plan, { a = 2, b = true }))
		expect((read(plan, rx, record(0, key)))).toBe(0)
		expect(rx.Vals).toEqual({ a = 2, b = true })
	end)
end)

describe("hostile records", function()
	it("never throws: every truncation is refused, random byte flips change nothing on refusal", function()
		local schema = t.Array(Mixed, 6)
		local plan = Delta.Plan(schema, "Hostile")
		local rng = Random.new(77)
		local a, b = {}, {}
		for i = 1, 5 do
			a[i] = randomMixed(rng)
			b[i] = if i <= 3 then stepMixed(rng, a[i]) else randomMixed(rng)
		end
		table.remove(b)
		local ia, ib = image(plan, a), image(plan, b)
		local d = record(1, Delta.Encode(plan, ia, ib))
		local n = buffer.len(d)
		for cut = 1, n - 1 do
			local part = buffer.create(cut)
			buffer.copy(part, 0, d, 0, cut)
			local rx = client(plan, ia)
			local ok, status = pcall(read, plan, rx, part)
			expect(ok).toBe(true)
			-- A cut soon after a count fails the check of that count.
			expect(status == Status.Truncated or status == Status.CountOverRemaining).toBe(true)
			expect(rx.N).toBe(5)
		end
		local accepted = 0
		for _ = 1, 2000 do
			local m = buffer.create(n)
			buffer.copy(m, 0, d)
			for _ = 1, rng:NextInteger(1, 3) do
				local at = rng:NextInteger(1, n - 1)
				buffer.writeu8(m, at, bit32.bxor(buffer.readu8(m, at), bit32.lshift(1, rng:NextInteger(0, 7))))
			end
			local rx = client(plan, ia)
			local before = rx.Vals
			local ok, status = pcall(read, plan, rx, m)
			expect(ok).toBe(true)
			if status == 0 then
				accepted += 1
			else
				expect(rx.Vals).toBe(before)
				expect(rx.N).toBe(5)
			end
		end
		expect(accepted < 2000).toBe(true)
	end)

	it("maps: every truncation refused, random byte flips never throw or touch a refused state", function()
		local Slot = t.Struct({ kind = t.U16, count = t.U16, name = t.String(8), f = t.F32 })
		local plan = Delta.Plan(t.Map(t.String(8), Slot, 64), "HostileMap")
		local rng = Random.new(78)
		local a, b = {}, {}
		for i = 1, 40 do
			a["k" .. i] = { kind = i, count = i % 7, name = "n" .. i, f = i / 3 }
		end
		for key, slot in a do
			local x = rng:NextNumber()
			if x < 0.1 then
				continue
			elseif x < 0.3 then
				b[key] = { kind = slot.kind + 1, count = slot.count, name = slot.name, f = slot.f * 2 }
			else
				b[key] = slot
			end
		end
		for i = 41, 46 do
			b["k" .. i] = { kind = i, count = 1, name = "x", f = -i }
		end
		local ia, ib = image(plan, a), image(plan, b)
		local d = record(1, Delta.Encode(plan, ia, ib))
		local n = buffer.len(d)
		local whole = client(plan, ia)
		expect((read(plan, whole, d))).toBe(0)
		expect(whole.N).toBe(ib.N)
		for cut = 1, n - 1 do
			local part = buffer.create(cut)
			buffer.copy(part, 0, d, 0, cut)
			local rx = client(plan, ia)
			local ok, status = pcall(read, plan, rx, part)
			expect(ok).toBe(true)
			expect(status).toBe(Status.Truncated)
			expect(rx.N).toBe(40)
		end
		for _ = 1, 2000 do
			local m = buffer.create(n)
			buffer.copy(m, 0, d)
			for _ = 1, rng:NextInteger(1, 3) do
				local at = rng:NextInteger(1, n - 1)
				buffer.writeu8(m, at, bit32.bxor(buffer.readu8(m, at), bit32.lshift(1, rng:NextInteger(0, 7))))
			end
			local rx = client(plan, ia)
			local before, keys = rx.Vals, rx.Keys
			local ok, status = pcall(read, plan, rx, m)
			expect(ok).toBe(true)
			if status ~= 0 then
				expect(rx.Vals).toBe(before)
				expect(rx.Keys).toBe(keys)
				expect(rx.N).toBe(40)
			else
				-- An accepted map must still have sorted, distinct keys and one decoded
				-- key per entry.
				local count = 0
				for i = 2, rx.N do
					expect(rx.Keys[i - 1] < rx.Keys[i]).toBe(true)
				end
				for _ in rx.Set do
					count += 1
				end
				expect(count).toBe(rx.N)
			end
		end
	end)
end)

describe("bytes", function()
	local function world(rng, n)
		local list = {}
		for i = 1, n do
			list[i] = randomEntity(rng, i)
		end
		return list
	end

	it("S1-shaped table: the keyframe and a 20 Hz delta (goldens)", function()
		local schema = t.Array(Entity, 128)
		local plan = Delta.Plan(schema, "S1")
		local rng = Seeded.new(5)
		local a = world(rng, 100)
		local b = {}
		for i, e in a do
			local n = table.clone(e)
			n.pos = e.pos + Vector3.new(rng:NextNumber(-0.8, 0.8), rng:NextNumber(-0.1, 0.1), rng:NextNumber(-0.8, 0.8))
			n.rot = e.rot + Vector3.new(0, rng:NextNumber(-0.15, 0.15), 0)
			if rng:NextNumber() < 0.05 then
				n.hp = rng:NextInteger(0, 100)
			end
			b[i] = n
		end
		local codec = plain(schema)
		local whole = codec.Encode(scratch, scratch.Buf, 0, b)
		local _, wholeN = codec.Encode(scratch, scratch.Buf, 0, b)
		local _ = whole
		local key = Delta.Encode(plan, nil, image(plan, b))
		local d = Delta.Encode(plan, image(plan, a), image(plan, b))
		expect(wholeN).toBe(2151)
		-- The keyframe starts from zero, so the random angles and positions cost their
		-- varints and lengths.
		expect(key.N).toBe(2432)
		expect(d.N).toBe(1316)
	end)

	it("a 4,000-item inventory with four changed items is a few bytes", function()
		local Item = t.Struct({ id = t.U32, kind = t.U16, count = t.U16 })
		local plan = Delta.Plan(t.Array(Item, 4096), "Inv")
		local a = {}
		for i = 1, 4000 do
			a[i] = { id = i, kind = 1 + i % 500, count = 1 + i % 99 }
		end
		local b = table.clone(a)
		b[10] = { id = 10, kind = a[10].kind, count = 5 }
		b[2000] = { id = 2000, kind = a[2000].kind, count = 7 }
		b[3000] = { id = 3000, kind = a[3000].kind, count = 9 }
		b[3500] = { id = 4001, kind = 7, count = 3 }
		local d = Delta.Encode(plan, image(plan, a), image(plan, b))
		expect(d.N).toBe(21)
		expect(Delta.Encode(plan, nil, image(plan, b)).N).toBe(22377)
	end)

	it("the same inventory keyed by id: three updates, a removal and an insert", function()
		local Slot = t.Struct({ kind = t.U16, count = t.U16 })
		local schema = t.Map(t.U32, Slot, 4096)
		local plan = Delta.Plan(schema, "InvKeyed")
		local a = {}
		for i = 1, 4000 do
			a[i] = { kind = 1 + i % 500, count = 1 + i % 99 }
		end
		local b = table.clone(a)
		b[10] = { kind = a[10].kind, count = 5 }
		b[2000] = { kind = a[2000].kind, count = 7 }
		b[3000] = { kind = a[3000].kind, count = 9 }
		b[3500] = nil
		b[4001] = { kind = 7, count = 3 }
		local _, wholeN = plain(schema).Encode(scratch, scratch.Buf, 0, b)
		local d = Delta.Encode(plan, image(plan, a), image(plan, b))
		local key = Delta.Encode(plan, nil, image(plan, b))
		expect(wholeN).toBe(32002)
		expect(d.N).toBe(24)
		-- The keyframe writes 4 bytes per key and encodes the fields from zero.
		expect(key.N).toBe(29941)
		local rx = client(plan, image(plan, a))
		local status, got = read(plan, rx, record(rx.Held, d))
		expect(status).toBe(0)
		expect(got).toEqual(b)
	end)

	-- Golden bytes catch changes that leave record sizes intact.
	it("every field class's records are byte for byte the same (digests)", function()
		local function digest(parts)
			local h = 2166136261
			for _, b in parts do
				for i = 0, buffer.len(b) - 1 do
					h = bit32.bxor(h, buffer.readu8(b, i))
					h = (h * 16777619) % 4294967296
				end
			end
			return string.format("%08x", h)
		end
		local function records(plan, first, step, count, seed)
			local rng = Seeded.new(seed)
			local value = first(rng)
			local img = image(plan, value)
			local parts = { Delta.Encode(plan, nil, img).Buf }
			for _ = 1, count do
				value = step(rng, value)
				local nextImg = image(plan, value, img, true)
				table.insert(parts, Delta.Encode(plan, img, nextImg).Buf)
				img = nextImg
			end
			table.insert(parts, Delta.Encode(plan, nil, img).Buf)
			return digest(parts)
		end
		local s1 = records(Delta.Plan(t.Array(Entity, 128), "S1"), function(rng)
			local list = {}
			for i = 1, 100 do
				list[i] = randomEntity(rng, i)
			end
			return list
		end, function(rng, list)
			local out = {}
			for i, e in list do
				out[i] = stepEntity(rng, e)
			end
			return out
		end, 40, 41)
		local mixed = records(Delta.Plan(Mixed, "Mixed"), randomMixed, stepMixed, 200, 42)
		local keyed = records(
			Delta.Plan(t.Map(t.U32, t.Struct({ kind = t.U16, count = t.U16, f = t.F32, on = t.Bool }), 512), "K"),
			function(rng)
				local map = {}
				for _ = 1, 300 do
					map[rng:NextInteger(0, 4294967295)] = {
						kind = rng:NextInteger(0, 600),
						count = rng:NextInteger(0, 99),
						f = rng:NextNumber(-9, 9),
						on = false,
					}
				end
				return map
			end,
			function(rng, map)
				local out = table.clone(map)
				local keys = {}
				for key in map do
					table.insert(keys, key)
				end
				table.sort(keys)
				for _, key in keys do
					local slot = map[key]
					if rng:NextNumber() < 0.05 then
						out[key] = {
							kind = slot.kind,
							count = rng:NextInteger(0, 99),
							f = rng:NextNumber(-9, 9),
							on = not slot.on,
						}
					elseif rng:NextNumber() < 0.01 then
						out[key] = nil
					end
				end
				out[rng:NextInteger(0, 4294967295)] = { kind = 1, count = 2, f = 0.5, on = true }
				return out
			end,
			40,
			43
		)
		expect({ s1, mixed, keyed }).toEqual({ "bc040800", "8c3909e0", "8369e3ce" })
	end)
end)

describe("history kept as reverse patches", function()
	-- One seeded sequence drives two copies of the value. One hands over its newest
	-- image on Set and the other copies it. Every image and every record between
	-- retained images must match byte for byte and agree with the digests.
	local NAMES = { "", "a", "bb", "ccc", "dddddddddd" }
	local ZEROS = { 0, -0, 1.5, -2 }
	local Flat = t.Struct({ name = t.String(10), hp = t.U16, f = t.F32 })
	local Nested = t.Struct({
		name = t.String(10),
		hp = t.U16,
		f = t.F32,
		inner = t.Struct({ x = t.U8, tag = t.String(4) }),
		list = t.Array(t.U8, 3),
	})

	local function flat(rng)
		return {
			name = NAMES[rng:NextInteger(1, #NAMES)],
			hp = rng:NextInteger(0, 3) * 21845,
			f = ZEROS[rng:NextInteger(1, #ZEROS)],
		}
	end
	local function nested(rng)
		local e = flat(rng)
		e.inner = { x = rng:NextInteger(0, 2), tag = NAMES[rng:NextInteger(1, 3)] }
		e.list = {}
		for i = 1, rng:NextInteger(0, 3) do
			e.list[i] = rng:NextInteger(0, 3)
		end
		return e
	end
	local function short(rng)
		return { name = NAMES[rng:NextInteger(1, 4)], n = rng:NextInteger(0, 2) }
	end
	local function u32(rng)
		return rng:NextInteger(0, 2) * 2147483647
	end

	local function digest(parts)
		local h = 2166136261
		for _, s in parts do
			for i = 1, #s do
				h = bit32.bxor(h, string.byte(s, i))
				h = (h * 16777619) % 4294967296
			end
		end
		return string.format("%08x", h)
	end

	local function sortedKeys(map)
		local keys = {}
		for k in map do
			table.insert(keys, k)
		end
		table.sort(keys)
		return keys
	end

	local function walk(plan, keyed: boolean, elem, size: number, steps: number, seed: number, patchy: boolean?)
		local rng = Seeded.new(seed)
		-- A separate random stream keeps dropped images from changing
		-- the values behind the digests.
		local drops = Seeded.new(seed + 1000)
		local value = {}
		for i = 1, size do
			value[if keyed then `k{rng:NextInteger(1, 90)}` else i] = elem(rng)
		end
		local values = { value }
		local own, copy = { image(plan, value) }, { image(plan, value) }
		local bad, parts = {}, {}
		local chained, deep = 0, 0
		local dropped = false
		local function check(i: number, j: number?)
			local a = Delta.Encode(plan, if j then own[j] else nil, own[i])
			local b = Delta.Encode(plan, if j then copy[j] else nil, copy[i])
			local text = buffer.tostring(a.Buf)
			if text ~= buffer.tostring(b.Buf) then
				table.insert(bad, `seed {seed}: record {j or 0} -> {i}`)
			end
			table.insert(parts, text)
			return a
		end
		local function lagged(i: number, j: number)
			if own[j].Undo ~= nil then
				chained += 1
				if i - j > 32 then
					deep += 1
				end
			end
			return check(i, j)
		end
		for _ = 1, steps do
			local kind = if patchy then 10 else rng:NextInteger(1, 10)
			local keys = if keyed then sortedKeys(value) else nil
			local n = if keyed then #keys else #value
			local nextValue = table.clone(value)
			local changes, removed = nil, nil
			local function pick(): any
				return if keyed then keys[rng:NextInteger(1, n)] else rng:NextInteger(1, n)
			end
			if kind == 1 then
				nextValue = values[rng:NextInteger(1, #values)]
			elseif kind <= 6 or kind == 10 and not keyed then
				for _ = 1, rng:NextInteger(0, math.max(1, n // 4)) do
					nextValue[pick()] = elem(rng)
				end
			elseif kind == 7 then
				for _ = 1, n // 2 do
					nextValue[pick()] = elem(rng)
				end
			elseif kind == 8 then
				if keyed then
					for _ = 1, rng:NextInteger(0, 3) do
						if n > 2 then
							nextValue[pick()] = nil
						end
					end
					for _ = 1, rng:NextInteger(0, 3) do
						if n < 60 then
							nextValue[`k{rng:NextInteger(1, 90)}`] = elem(rng)
						end
					end
				elseif n > size + 3 or rng:NextNumber() < 0.5 and n > 2 then
					nextValue[n] = nil
				else
					nextValue[n + 1] = elem(rng)
				end
			elseif kind == 10 then
				changes, removed = {}, {}
				for _ = 1, rng:NextInteger(0, math.max(1, n // 4)) do
					local k = pick()
					local e = elem(rng)
					changes[k], nextValue[k] = e, e
				end
				if rng:NextNumber() < 0.2 and n > 2 then
					local k = pick()
					if changes[k] == nil then
						table.insert(removed, k)
						nextValue[k] = nil
					end
				end
				if patchy and rng:NextNumber() < 0.15 and n < 60 then
					local k, e = `k{rng:NextInteger(1, 90)}`, elem(rng)
					changes[k], nextValue[k] = e, e
				end
			end
			local prevOwn, prevCopy = own[#own], copy[#copy]
			if drops:NextNumber() < 0.1 then
				-- A SetFor can lose its player before the caller keeps the image. The
				-- owner must retain a base for encoding, but may lose the base for a
				-- patch that the copying version can still apply.
				dropped = true
				Delta.Image(plan, nextValue, scratch, prevOwn, true)
			end
			local a, b
			if changes ~= nil then
				a = Delta.Image(plan, changes, scratch, prevOwn, true, removed)
				b = Delta.Image(plan, changes, scratch, prevCopy, false, removed)
				if (a == false) ~= (b == false) and not dropped then
					table.insert(bad, `seed {seed}: patch base {a} {b}`)
				end
			end
			if changes == nil or a == false or b == false then
				a = Delta.Image(plan, nextValue, scratch, prevOwn, true)
				b = Delta.Image(plan, nextValue, scratch, prevCopy, false)
			end
			assert(a and b, "image failed")
			value = nextValue
			table.insert(values, value)
			table.insert(own, a)
			table.insert(copy, b)
			local i = #own
			check(i, i - 1)
			local lag = rng:NextInteger(2, 45)
			if lag < i then
				local rec = lagged(i, i - lag)
				if i % 4 == 0 then
					local rx = client(plan, copy[i - lag])
					local status = read(plan, rx, record(rx.Held, rec))
					local ref = client(plan, copy[i])
					local nw = rx.N * plan.NumW
					if
						status ~= 0
						or rx.N ~= ref.N
						or buffer.tostring(rx.Num):sub(1, nw) ~= buffer.tostring(ref.Num)
					then
						table.insert(bad, `seed {seed}: client {i - lag} -> {i}`)
					end
				end
			end
			if i % 5 == 0 and i > 3 then
				local k = rng:NextInteger(2, i - 1)
				lagged(k, rng:NextInteger(1, k - 1))
			end
			if i % 9 == 0 then
				check(rng:NextInteger(1, i))
			end
		end
		for j = #own - 1, 1, -1 do
			lagged(#own, j)
		end
		for j = 1, #own do
			check(j)
			if own[j].Undo ~= nil then
				table.insert(bad, `seed {seed}: image {j} kept its undo chain after rebuilding`)
			end
		end
		return { bad = bad, digest = digest(parts) }, chained, deep
	end

	local walks: any = nil
	local function run()
		if walks == nil then
			walks = { got = {} }
			local function add(name: string, ...)
				walks.got[name] = walk(...)
			end
			add("flatMap", Delta.Plan(t.Map(t.String(8), Flat, 64), "CowFlat"), true, flat, 40, 160, 91)
			add("nestedMap", Delta.Plan(t.Map(t.String(8), Nested, 64), "CowNested"), true, nested, 40, 160, 92, true)
			add("structs", Delta.Plan(t.Array(Flat, 64), "CowArr"), false, flat, 48, 160, 93)
			local Short = t.Array(t.Struct({ name = t.String(6), n = t.U8 }), 64)
			add("short", Delta.Plan(Short, "CowShort"), false, short, 48, 160, 94)
			add("numbers", Delta.Plan(t.Array(t.U32, 700), "CowNum"), false, u32, 640, 160, 95)
		end
		return walks
	end

	it("records and images match an owner line and a copying line across random lags (seeded)", function()
		local got = run().got
		expect(got).toEqual({
			flatMap = { bad = {}, digest = "1e6fd548" },
			nestedMap = { bad = {}, digest = "277804dc" },
			structs = { bad = {}, digest = "1b35a97e" },
			short = { bad = {}, digest = "711617b8" },
			numbers = { bad = {}, digest = "0a7e0e4c" },
		})
	end)
end)
