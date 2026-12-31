--!strict
-- Successive Sets on the same delta value give each update a previous image.

local function setup(require: any, _mode: string): any
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Signet = ReplicatedStorage.Packages.Signet
	local T = require(Signet.Schema.T)
	local Node = require(Signet.Schema.Node)
	local Compile = require(Signet.Schema.Compile)
	local Writer = require(Signet.Codec.Writer)
	local Reader = require(Signet.Codec.Reader)
	local Delta = require(Signet.Codec.Delta)

	local function compile(schema: any): any
		return Compile.Payload(Node.Normalize(schema, "Bench.K"), { Direction = "S2C", Path = "Bench.K" } :: any)
	end

	local seed = 777
	local function rand(): number
		seed = (seed * 1664525 + 1013904223) % 4294967296
		return seed / 4294967296
	end
	local function int(lo: number, hi: number): number
		return lo + math.floor(rand() * (hi - lo + 1))
	end

	-- In S12, 20 of the 2,000 records change one field each.
	local s12a = {}
	for id = 1, 2000 do
		s12a[id] = { count = int(0, 999), level = int(1, 99), equipped = rand() < 0.2 }
	end
	local s12b = table.clone(s12a)
	local picked = {}
	for _ = 1, 20 do
		local id = int(1, 2000)
		while picked[id] do
			id = id % 2000 + 1
		end
		picked[id] = true
		local old = s12a[id]
		local rec = { count = old.count, level = old.level, equipped = old.equipped }
		local which = int(1, 3)
		if which == 1 then
			rec.count = (old.count + int(1, 50)) % 65536
		elseif which == 2 then
			rec.level = old.level % 99 + 1
		else
			rec.equipped = not old.equipped
		end
		s12b[id] = rec
	end

	-- The inventory holds 4,000 items.
	local items = table.create(4000)
	for i = 1, 4000 do
		items[i] = { id = i, kind = int(1, 500), count = int(1, 99) }
	end
	local changedAt = {}
	picked = {}
	for k = 1, 40 do
		local i = int(1, 4000)
		while picked[i] do
			i = i % 4000 + 1
		end
		picked[i] = true
		changedAt[k] = i
	end
	-- The map changes 38 counts, removes the 39th selected id and adds id 4001.
	local mapA, mapB = {}, {}
	for i = 1, 4000 do
		mapA[i] = { kind = items[i].kind, count = items[i].count }
	end
	mapB = table.clone(mapA)
	for k = 1, 38 do
		local i = changedAt[k]
		mapB[i] = { kind = mapA[i].kind, count = mapA[i].count % 99 + 1 }
	end
	mapB[changedAt[39]] = nil
	mapB[4001] = { kind = 7, count = 3 }
	-- All 100 entities move in S1, as in Delta.bench.
	local f32b = buffer.create(4)
	local function f32(x: number): number
		buffer.writef32(f32b, 0, x)
		return buffer.readf32(f32b, 0)
	end
	local s1a, s1b = table.create(100), table.create(100)
	for i = 1, 100 do
		s1a[i] = {
			id = i * 7 + 3,
			pos = vector.create(f32(rand() * 1000 - 500), f32(rand() * 200), f32(rand() * 1000 - 500)),
			rot = vector.create(0, f32((rand() * 2 - 1) * 3), 0),
			hp = math.floor(rand() * 101),
			alive = rand() < 0.9,
			crouching = rand() < 0.2,
			sprinting = rand() < 0.4,
			grounded = rand() < 0.7,
		}
		local e = table.clone(s1a[i])
		e.pos = vector.create(f32(e.pos.X + rand() * 0.8 - 0.4), e.pos.Y, f32(e.pos.Z + rand() * 0.8 - 0.4))
		e.rot = vector.create(0, f32(e.rot.Y + rand() * 0.2 - 0.1), 0)
		s1b[i] = e
	end
	local Entity = T.Struct({
		id = T.U16,
		pos = T.Vector3(),
		rot = T.Vector3(T.Angle),
		hp = T.U8,
		alive = T.Bool,
		crouching = T.Bool,
		sprinting = T.Bool,
		grounded = T.Bool,
	})
	-- S12Dense changes every record.
	local denseB = {}
	for id, rec in s12a do
		denseB[id] = { count = (rec.count + 1) % 65536, level = rec.level, equipped = rec.equipped }
	end
	-- All 500 projectiles move in Shots, with 5 removals and 5 insertions.
	local shotsA, shotsB = {}, {}
	for id = 1, 500 do
		shotsA[id] = { pos = vector.create(f32(rand() * 1000), f32(rand() * 50), f32(rand() * 1000)), hp = int(1, 9) }
	end
	for id, shot in shotsA do
		if id % 100 ~= 0 then
			shotsB[id] = { pos = vector.create(f32(shot.pos.X + 3), shot.pos.Y, f32(shot.pos.Z - 2)), hp = shot.hp }
		end
	end
	for id = 501, 505 do
		shotsB[id] = { pos = vector.create(1, 2, 3), hp = 9 }
	end
	-- The array changes 40 items.
	local arrA = table.clone(items)
	local arrB = table.clone(items)
	for k = 1, 40 do
		local i = changedAt[k]
		arrB[i] = { id = arrA[i].id, kind = arrA[i].kind, count = arrA[i].count % 99 + 1 }
	end

	local function case(schema: any, a: any, b: any): any
		local codec = compile(schema)
		local plan = Delta.Plan(Node.Normalize(schema, "Bench.K"), "Bench.K")
		local stream = Writer.NewStream(65536)
		local _, size = codec.Encode(stream, stream.Buf, 0, b)
		local wire = buffer.create(size)
		buffer.copy(wire, 0, stream.Buf, 0, size)
		-- Features/Values gives each Set the current image as a hint.
		local img0 = Delta.Image(plan, a, stream) :: any
		local imgB = Delta.Image(plan, b, stream, img0, true) :: any
		local imgA = Delta.Image(plan, a, stream, imgB, true) :: any
		local imgB2 = Delta.Image(plan, b, stream, imgA, true) :: any
		local function record(base: any, cur: any): buffer
			local d = Delta.Encode(plan, base, cur)
			local rec = buffer.create(d.N + 1)
			buffer.copy(rec, 1, d.Buf, 0, d.N)
			return rec
		end
		local recAB, recBA = record(imgA, imgB2), record(imgB, imgA)
		local key = record(nil, imgA)
		local r = Reader.New()
		local rx = Delta.NewRx()
		Reader.Reset(r, key, 0, buffer.len(key), {}, 0, "S2C")
		assert(Delta.Read(plan, rx, r, 0, {}, 1) == 0, "keyframe")
		return {
			Codec = codec,
			Plan = plan,
			Stream = stream,
			A = a,
			B = b,
			Wire = wire,
			Cur = imgB2, -- hint for the next Set
			Next = a,
			ImgA = imgA,
			ImgB = imgB2,
			RecAB = recAB,
			RecBA = recBA,
			Rx = rx,
			AtA = true,
			Reader = r,
			Out = {},
		}
	end
	return {
		S12 = case(T.Map(T.U16, T.Struct({ count = T.U16, level = T.U8, equipped = T.Bool }), 4096), s12a, s12b),
		KeyedInv = case(T.Map(T.U32, T.Struct({ kind = T.U16, count = T.U16 }), 4096), mapA, mapB),
		ArrayInv = case(T.Array(T.Struct({ id = T.U32, kind = T.U16, count = T.U16 }), 4096), arrA, arrB),
		S1 = case(T.Array(Entity, 128), s1a, s1b),
		S12Dense = case(T.Map(T.U16, T.Struct({ count = T.U16, level = T.U8, equipped = T.Bool }), 4096), s12a, denseB),
		Shots = case(T.Map(T.U32, T.Struct({ pos = T.Vector3(), hp = T.U8 }), 1024), shotsA, shotsB),
		Reader = Reader,
		Delta = Delta,
	}
end

local cases = {}
for _, name in { "S12", "KeyedInv", "ArrayInv", "S1", "S12Dense", "Shots" } do
	local iterations = if name == "S1" then 200 elseif name == "Shots" then 50 else 20
	table.insert(cases, {
		Name = `{name} Set: whole encode`,
		Iterations = iterations,
		Run = function(state: any, n: number)
			local c = state[name]
			local s = c.Stream
			for i = 1, n do
				c.Codec.Encode(s, s.Buf, 0, if i % 2 == 0 then c.A else c.B)
			end
		end,
	})
	table.insert(cases, {
		Name = `{name} Set: delta image`,
		Iterations = iterations,
		Run = function(state: any, n: number)
			local c = state[name]
			local Delta = state.Delta
			for _ = 1, n do
				local value = c.Next
				local img = Delta.Image(c.Plan, value, c.Stream, c.Cur, true)
				assert(img ~= nil, "image")
				c.Cur = img
				c.Next = if value == c.A then c.B else c.A
			end
		end,
	})
	table.insert(cases, {
		-- The first Set has no image to reuse, so it encodes every field and key.
		Name = `{name} Set: from scratch`,
		Iterations = iterations,
		Run = function(state: any, n: number)
			local c = state[name]
			local Delta = state.Delta
			for _ = 1, n do
				assert(Delta.Image(c.Plan, c.B, c.Stream) ~= nil, "image")
			end
		end,
	})
	table.insert(cases, {
		Name = `{name} delta (once per transition)`,
		Iterations = iterations,
		Run = function(state: any, n: number)
			local c = state[name]
			for _ = 1, n do
				state.Delta.Encode(c.Plan, c.ImgA, c.ImgB)
			end
		end,
	})
	table.insert(cases, {
		Name = `{name} Set + delta (1 % step)`,
		Iterations = iterations,
		Run = function(state: any, n: number)
			local c = state[name]
			local Delta = state.Delta
			for _ = 1, n do
				local value = c.Next
				local base = c.Cur
				local img = Delta.Image(c.Plan, value, c.Stream, base, true)
				Delta.Encode(c.Plan, base, img)
				c.Cur = img
				c.Next = if value == c.A then c.B else c.A
			end
		end,
	})
	table.insert(cases, {
		Name = `{name} keyframe`,
		Iterations = iterations // 2,
		Run = function(state: any, n: number)
			local c = state[name]
			for _ = 1, n do
				state.Delta.Encode(c.Plan, nil, c.ImgB)
			end
		end,
	})
	table.insert(cases, {
		Name = `{name} client: whole decode`,
		Iterations = iterations,
		Run = function(state: any, n: number)
			local c = state[name]
			local r = c.Reader
			for _ = 1, n do
				state.Reader.Reset(r, c.Wire, 0, buffer.len(c.Wire), {}, 0, "S2C")
				c.Codec.Decode(r, 0, c.Out, 1)
			end
		end,
	})
	table.insert(cases, {
		Name = `{name} client: delta apply`,
		Iterations = iterations,
		Run = function(state: any, n: number)
			local c = state[name]
			local r = c.Reader
			local rx = c.Rx
			for _ = 1, n do
				local rec = if c.AtA then c.RecAB else c.RecBA
				buffer.writeu8(rec, 0, rx.Held)
				state.Reader.Reset(r, rec, 0, buffer.len(rec), {}, 0, "S2C")
				assert(state.Delta.Read(c.Plan, rx, r, 0, c.Out, 1) == 0, "the delta record was refused")
				c.AtA = not c.AtA
			end
		end,
	})
end

return {
	Name = "DeltaSteady",
	Setup = setup,
	Cases = cases,
}
