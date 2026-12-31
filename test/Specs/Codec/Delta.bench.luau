--!strict
-- This benchmark compares delta encoding with encoding the same values in full.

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
		return Compile.Payload(Node.Normalize(schema, "Bench.D"), { Direction = "S2C", Path = "Bench.D" } :: any)
	end

	local f32b = buffer.create(4)
	local function f32(x: number): number
		buffer.writef32(f32b, 0, x)
		return buffer.readf32(f32b, 0)
	end
	local seed = 12345
	local function rand(): number
		seed = (seed * 1664525 + 1013904223) % 4294967296
		return seed / 4294967296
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
	local Item = T.Struct({ id = T.U32, kind = T.U16, count = T.U16 })
	local a, b = table.create(100), table.create(100)
	for i = 1, 100 do
		a[i] = {
			id = i * 7 + 3,
			pos = vector.create(f32(rand() * 1000 - 500), f32(rand() * 200), f32(rand() * 1000 - 500)),
			rot = vector.create(0, f32((rand() * 2 - 1) * 3), 0),
			hp = math.floor(rand() * 101),
			alive = rand() < 0.9,
			crouching = rand() < 0.2,
			sprinting = rand() < 0.4,
			grounded = rand() < 0.7,
		}
		local e = table.clone(a[i])
		e.pos = vector.create(f32(e.pos.X + rand() * 0.8 - 0.4), e.pos.Y, f32(e.pos.Z + rand() * 0.8 - 0.4))
		e.rot = vector.create(0, f32(e.rot.Y + rand() * 0.2 - 0.1), 0)
		b[i] = e
	end
	local inv, inv2 = table.create(4000), nil :: any
	for i = 1, 4000 do
		inv[i] = { id = i, kind = 1 + math.floor(rand() * 500), count = 1 + math.floor(rand() * 99) }
	end
	inv2 = table.clone(inv)
	for _, i in { 10, 1500, 2900 } do
		inv2[i] = { id = inv[i].id, kind = inv[i].kind, count = 1 + (inv[i].count % 99) }
	end
	inv2[3500] = { id = 4001, kind = 7, count = 3 }

	local map, map2 = {}, nil :: any
	for i = 1, 4000 do
		map[i] = { kind = inv[i].kind, count = inv[i].count }
	end
	map2 = table.clone(map)
	for _, i in { 10, 1500, 2900 } do
		map2[i] = { kind = map[i].kind, count = 1 + (map[i].count % 99) }
	end
	map2[3500] = nil
	map2[4001] = { kind = 7, count = 3 }

	local function case(schema: any, from: any, to: any): any
		local codec = compile(schema)
		local plan = Delta.Plan(Node.Normalize(schema, "Bench.D"), "Bench.D")
		local stream = Writer.NewStream(65536)
		local _, size = codec.Encode(stream, stream.Buf, 0, to)
		local wire = buffer.create(size)
		buffer.copy(wire, 0, stream.Buf, 0, size)
		local imgA = Delta.Image(plan, from, stream) :: any
		local imgB = Delta.Image(plan, to, stream, imgA) :: any
		local d = Delta.Encode(plan, imgA, imgB)
		local key = Delta.Encode(plan, nil, imgA)
		local rec = buffer.create(d.N + 1)
		buffer.copy(rec, 1, d.Buf, 0, d.N)
		local keyRec = buffer.create(key.N + 1)
		buffer.copy(keyRec, 1, key.Buf, 0, key.N)
		local r = Reader.New()
		local base = Delta.NewRx()
		Reader.Reset(r, keyRec, 0, buffer.len(keyRec), {}, 0, "S2C")
		assert(Delta.Read(plan, base, r, 0, {}, 1) == 0, "keyframe")
		buffer.writeu8(rec, 0, base.Held)
		-- Reset the client to its keyframe before applying the same delta again.
		local snap = { base.Held, base.Num, base.Vals, base.N, base.Keys, base.LKeys, base.Out }
		return {
			Snap = snap,
			Codec = codec,
			Plan = plan,
			Stream = stream,
			From = from,
			To = to,
			Wire = wire,
			ImgA = imgA,
			ImgB = imgB,
			Rec = rec,
			Base = base,
			Reader = r,
			Out = {},
		}
	end
	return {
		S1 = case(T.Array(Entity, 128), a, b),
		Inv = case(T.Array(Item, 4096), inv, inv2),
		Keyed = case(T.Map(T.U32, T.Struct({ kind = T.U16, count = T.U16 }), 4096), map, map2),
		Reader = Reader,
		Delta = Delta,
	}
end

local function encodeWhole(c: any, n: number)
	local s = c.Stream
	for _ = 1, n do
		c.Codec.Encode(s, s.Buf, 0, c.To)
	end
end

local function image(state: any, c: any, n: number)
	for _ = 1, n do
		-- A second Set lets a map reuse its keys.
		state.Delta.Image(c.Plan, c.To, c.Stream, c.ImgA)
	end
end

local function decodeWhole(state: any, c: any, n: number)
	local r = c.Reader
	for _ = 1, n do
		state.Reader.Reset(r, c.Wire, 0, buffer.len(c.Wire), {}, 0, "S2C")
		c.Codec.Decode(r, 0, c.Out, 1)
	end
end

local function apply(state: any, c: any, n: number)
	local r = c.Reader
	local base = c.Base
	local snap = c.Snap
	local held, num, vals, count, keys, lkeys, mapOut = snap[1], snap[2], snap[3], snap[4], snap[5], snap[6], snap[7]
	local set = base.Set
	for _ = 1, n do
		base.Held, base.Num, base.Vals, base.N = held, num, vals, count
		base.Keys, base.LKeys, base.Out = keys, lkeys, mapOut
		state.Reader.Reset(r, c.Rec, 0, buffer.len(c.Rec), {}, 0, "S2C")
		assert(state.Delta.Read(c.Plan, base, r, 0, c.Out, 1) == 0, "the delta record was refused")
		if c.Plan.Keyed then
			-- Restore the key set so the next round starts before the commit.
			set[3500], set[4001] = true, nil
		end
	end
end

local cases = {}
for _, name in { "S1", "Inv", "Keyed" } do
	local iterations = if name == "S1" then 200 else 20
	table.insert(cases, {
		Name = `{name} Set: whole encode`,
		Iterations = iterations,
		Run = function(state: any, n: number)
			encodeWhole(state[name], n)
		end,
	})
	table.insert(cases, {
		Name = `{name} Set: delta image`,
		Iterations = iterations,
		Run = function(state: any, n: number)
			image(state, state[name], n)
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
		Name = `{name} keyframe (once per version)`,
		Iterations = iterations,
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
			decodeWhole(state, state[name], n)
		end,
	})
	table.insert(cases, {
		Name = `{name} client: delta apply`,
		Iterations = iterations,
		Run = function(state: any, n: number)
			apply(state, state[name], n)
		end,
	})
end

return {
	Name = "Delta",
	Setup = setup,
	Cases = cases,
}
