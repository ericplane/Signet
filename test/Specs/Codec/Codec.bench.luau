--!strict
-- This benchmark measures codec throughput with fastcalls enabled.

local function setup(require: any, _mode: string): any
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Signet = ReplicatedStorage.Packages.Signet
	local T = require(Signet.Schema.T)
	local Node = require(Signet.Schema.Node)
	local Compile = require(Signet.Schema.Compile)
	local Canon = require(Signet.Schema.Canon)
	local Writer = require(Signet.Codec.Writer)
	local Reader = require(Signet.Codec.Reader)
	local Refs = require(Signet.Codec.Refs)

	local function compile(schema: any, direction: string): any
		return Compile.Payload(Node.Normalize(schema, "Bench.X"), { Direction = direction, Path = "Bench.X" } :: any)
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
	local entities = table.create(100)
	for i = 1, 100 do
		entities[i] = {
			id = i * 7 + 3,
			pos = vector.create(f32(rand() * 1000 - 500), f32(rand() * 200), f32(rand() * 1000 - 500)),
			rot = vector.create(f32((rand() * 2 - 1) * 1.5), f32((rand() * 2 - 1) * 3), f32((rand() * 2 - 1) * 0.3)),
			hp = math.floor(rand() * 101),
			alive = rand() < 0.9,
			crouching = rand() < 0.2,
			sprinting = rand() < 0.4,
			grounded = rand() < 0.7,
		}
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
	local snapshot = compile(T.Array(Entity, 128), "S2C")
	local stream = Writer.NewStream(4096)
	local _, size = snapshot.Encode(stream, stream.Buf, 0, entities)
	local wire = buffer.create(size)
	buffer.copy(wire, 0, stream.Buf, 0, size)

	-- Both references omit validation. One reads flags by constant keys and the other
	-- uses the runtime layout.
	local layout = snapshot.Private.Plan.Layout
	local scale = 65536 / (2 * math.pi)
	local function columns(b: buffer, list: { any }, n: number, c: number)
		local stride = layout.Size
		local p
		for _, col in layout.Cols do
			local key, op, off = col[1], col[2], col[3]
			p = c + off
			if op == 1 then
				for i = 1, n do
					buffer.writeu8(b, p, list[i][key])
					p += stride
				end
			elseif op == 2 then
				for i = 1, n do
					buffer.writeu16(b, p, list[i][key])
					p += stride
				end
			elseif op == 4 then
				for i = 1, n do
					local v = list[i][key]
					buffer.writef32(b, p, v.X)
					buffer.writef32(b, p + 4, v.Y)
					buffer.writef32(b, p + 8, v.Z)
					p += stride
				end
			else
				for i = 1, n do
					local v = list[i][key]
					buffer.writeu16(b, p, (v.X % (2 * math.pi)) * scale + 0.5)
					buffer.writeu16(b, p + 2, (v.Y % (2 * math.pi)) * scale + 0.5)
					buffer.writeu16(b, p + 4, (v.Z % (2 * math.pi)) * scale + 0.5)
					p += stride
				end
			end
		end
	end

	-- Four flags per element fit two elements in a byte. Their row follows the count
	-- and precedes the columns.
	local function bits(e: any): number
		return (if e.alive then 1 else 0)
			+ (if e.crouching then 2 else 0)
			+ (if e.grounded then 4 else 0)
			+ (if e.sprinting then 8 else 0)
	end
	local function unvalidated(b: buffer, list: { any }, n: number)
		buffer.writeu8(b, 0, n)
		local p = 1
		for i = 1, n, 2 do
			local f = list[i + 1]
			buffer.writeu8(b, p, bits(list[i]) + (if f then bits(f) * 16 else 0))
			p += 1
		end
		columns(b, list, n, p)
	end
	local flags = layout.Flags :: { string }
	local function unvalidatedShaped(b: buffer, list: { any }, n: number)
		buffer.writeu8(b, 0, n)
		local p = 1
		local k1, k2, k3, k4 = flags[1], flags[2], flags[3], flags[4]
		local acc, pos = 0, 0
		for i = 1, n do
			local e = list[i]
			acc += ((if e[k1] then 1 else 0) + (if e[k2] then 2 else 0) + (if e[k3] then 4 else 0) + (if e[k4]
				then 8
				else 0)) * (if pos == 0 then 1 else 16)
			if pos == 0 then
				pos = 4
			else
				buffer.writeu8(b, p, acc)
				p += 1
				acc, pos = 0, 0
			end
		end
		if pos > 0 then
			buffer.writeu8(b, p, acc)
			p += 1
		end
		columns(b, list, n, p)
	end

	local small = Compile.Args({ T.U8, T.F32 }, { Direction = "C2S", Path = "Bench.Small" } :: any)
	local part = Instance.new("Part")
	part.Name = "Head"
	local model = Instance.new("Model")
	model.Name = "Dummy"
	part.Parent = model
	model.Parent = game:GetService("Workspace")
	local hitC2S = compile({ target = T.Instance.BasePart, damage = T.U16, crit = T.Bool }, "C2S")
	local hitS2C = compile({ target = T.Instance.BasePart, damage = T.U16, crit = T.Bool }, "S2C")
	local hitPlain = compile({ damage = T.U16, crit = T.Bool, weapon = T.U8 }, "C2S")

	local reader = Reader.New()
	local out = {}
	local defs = 0

	local bomb = compile(T.Array(T.U8, 268435455), "C2S")
	local bombBytes = buffer.create(5)
	for i, byte in { 0x80, 0x80, 0x80, 0x40, 0 } do
		buffer.writeu8(bombBytes, i - 1, byte)
	end
	local deep = compile(T.Unknown(), "S2C")
	local deepBytes = buffer.create(17 * 2 + 1 + 17)
	for i = 0, 16 do
		buffer.writeu8(deepBytes, i * 2, 10)
		buffer.writeu8(deepBytes, i * 2 + 1, 1)
	end
	local nanWire = buffer.create(size)
	buffer.copy(nanWire, 0, wire, 0, size)
	-- The last element's position follows hp and id, 18 bytes from the end.
	buffer.writef32(nanWire, size - 18, 0 / 0)

	-- An array of 300 scalars (1.2 KB) exercises the scalar loops
	-- in Codec/Writer and Codec/Reader.
	local u32s = compile(T.Array(T.U32, 300), "S2C")
	local u32Values = table.create(300, 123456)
	local u32Stream = Writer.NewStream(2048)
	local _, u32Cursor = u32s.Encode(u32Stream, u32Stream.Buf, 0, u32Values)
	local u32Wire = buffer.create(u32Cursor)
	buffer.copy(u32Wire, 0, u32Stream.Buf, 0, u32Cursor)

	return {
		U32s = u32s,
		U32Values = u32Values,
		U32Stream = u32Stream,
		U32Wire = u32Wire,
		Bomb = bomb,
		BombBytes = bombBytes,
		Deep = deep,
		DeepBytes = deepBytes,
		NanWire = nanWire,
		Snapshot = snapshot,
		Entities = entities,
		Stream = stream,
		Wire = wire,
		Unvalidated = unvalidated,
		UnvalidatedShaped = unvalidatedShaped,
		Small = small,
		HitC2S = hitC2S,
		HitS2C = hitS2C,
		HitPlain = hitPlain,
		Part = part,
		Reader = reader,
		ReaderModule = Reader,
		Out = out,
		Refs = Refs,
		T = T,
		Node = Node,
		Compile = Compile,
		Canon = Canon,
		NextDef = function(): number
			defs += 1
			return defs
		end,
	}
end

return {
	Name = "Codec",
	Setup = setup,
	Cases = {
		{
			Name = "snapshot encode, validated (2151 B)",
			Iterations = 2000,
			Run = function(state: any, n: number)
				local s, codec, list = state.Stream, state.Snapshot, state.Entities
				for _ = 1, n do
					s.Heap = 0
					codec.Encode(s, s.Buf, 0, list)
				end
			end,
		},
		{
			Name = "snapshot encode, unvalidated hand-written",
			Iterations = 2000,
			Run = function(state: any, n: number)
				local s, list, f = state.Stream, state.Entities, state.Unvalidated
				for _ = 1, n do
					f(s.Buf, list, 100)
				end
			end,
		},
		{
			Name = "snapshot encode, unvalidated runtime-shaped",
			Iterations = 2000,
			Run = function(state: any, n: number)
				local s, list, f = state.Stream, state.Entities, state.UnvalidatedShaped
				for _ = 1, n do
					f(s.Buf, list, 100)
				end
			end,
		},
		{
			Name = "snapshot decode, inbound checks",
			Iterations = 2000,
			Run = function(state: any, n: number)
				local r, wire, out, codec, ReaderModule =
					state.Reader, state.Wire, state.Out, state.Snapshot, state.ReaderModule
				local len = buffer.len(wire)
				for _ = 1, n do
					ReaderModule.Reset(r, wire, 0, len, out, 0, "S2C")
					codec.Decode(r, 0, out, 1)
				end
			end,
		},
		{
			Name = "t.Array(t.U32, 300) encode (1.2 KB)",
			Iterations = 20000,
			Run = function(state: any, n: number)
				local s, codec, values = state.U32Stream, state.U32s, state.U32Values
				for _ = 1, n do
					s.Heap = 0
					codec.Encode(s, s.Buf, 0, values)
				end
			end,
		},
		{
			Name = "t.Array(t.U32, 300) decode",
			Iterations = 20000,
			Run = function(state: any, n: number)
				local r, wire, out, codec, ReaderModule =
					state.Reader, state.U32Wire, state.Out, state.U32s, state.ReaderModule
				local len = buffer.len(wire)
				for _ = 1, n do
					ReaderModule.Reset(r, wire, 0, len, out, 0, "S2C")
					codec.Decode(r, 0, out, 1)
				end
			end,
		},
		{
			Name = "(u8, f32) C2S encode (codec Encode)",
			Iterations = 200000,
			Run = function(state: any, n: number)
				local s, encode = state.Stream, state.Small.Encode
				for i = 1, n do
					encode(s, s.Buf, 0, 7, i)
				end
			end,
		},
		{
			Name = "Hit-sized struct C2S encode (no ref)",
			Iterations = 200000,
			Run = function(state: any, n: number)
				local s, encode = state.Stream, state.HitPlain.Encode
				local v = { damage = 25, crit = true, weapon = 3 }
				for _ = 1, n do
					encode(s, s.Buf, 0, v)
				end
			end,
		},
		{
			Name = "Hit S2C encode (ref, IsA, no tag)",
			Iterations = 100000,
			Run = function(state: any, n: number)
				local s, encode = state.Stream, state.HitS2C.Encode
				local v = { target = state.Part, damage = 25, crit = true }
				for _ = 1, n do
					s.RefN = 0
					encode(s, s.Buf, 0, v)
				end
			end,
		},
		{
			Name = "Hit C2S encode (with binding tag)",
			Iterations = 100000,
			Run = function(state: any, n: number)
				local s, encode = state.Stream, state.HitC2S.Encode
				local v = { target = state.Part, damage = 25, crit = true }
				for _ = 1, n do
					s.RefN = 0
					encode(s, s.Buf, 0, v)
				end
			end,
		},
		{
			Name = "binding tag alone (Refs.BindTag)",
			Iterations = 100000,
			Run = function(state: any, n: number)
				local bindTag, part = state.Refs.BindTag, state.Part
				local acc = 0
				for _ = 1, n do
					acc += bindTag(part)
				end
				state.Sink = acc
			end,
		},
		{
			Name = "hostile: 2^27-element count bomb refused",
			Iterations = 100000,
			Run = function(state: any, n: number)
				local r, ReaderModule, codec, bytes = state.Reader, state.ReaderModule, state.Bomb, state.BombBytes
				local out = state.Out
				for _ = 1, n do
					ReaderModule.Reset(r, bytes, 0, 5, out, 0, "C2S")
					codec.Decode(r, 0, out, 1)
				end
			end,
		},
		{
			Name = "hostile: 17-deep t.Unknown refused",
			Iterations = 20000,
			Run = function(state: any, n: number)
				local r, ReaderModule, codec, bytes = state.Reader, state.ReaderModule, state.Deep, state.DeepBytes
				local out = state.Out
				local len = buffer.len(bytes)
				for _ = 1, n do
					ReaderModule.Reset(r, bytes, 0, len, out, 0, "S2C")
					r.GenericLeft = 262144
					codec.Decode(r, 0, out, 1)
				end
			end,
		},
		{
			Name = "hostile: NaN snapshot element (value error)",
			Iterations = 2000,
			Run = function(state: any, n: number)
				local r, ReaderModule, codec, bytes = state.Reader, state.ReaderModule, state.Snapshot, state.NanWire
				local out = state.Out
				local len = buffer.len(bytes)
				for _ = 1, n do
					ReaderModule.Reset(r, bytes, 0, len, out, 0, "C2S")
					codec.Decode(r, 0, out, 1)
				end
			end,
		},
		{
			Name = "define-time (eager): normalise + 2 dirs + hash",
			Iterations = 800,
			Run = function(state: any, n: number)
				local T, Node, Compile, Canon = state.T, state.Node, state.Compile, state.Canon
				for _ = 1, n do
					local id = state.NextDef()
					local schema = { a = T.U8, b = T.F32, c = T.String(16), d = T.Bool, e = T.Optional(T.U16) }
					local node = Node.Normalize(schema, "Bench.D" .. id)
					local c2s = Compile.Payload(node, { Direction = "C2S", Path = "Bench.D" } :: any)
					local s2c = Compile.Payload(node, { Direction = "S2C", Path = "Bench.D" } :: any)
					local member: any = {
						Path = "D" .. id,
						Kind = "Duplex",
						C2S = true,
						S2C = true,
						Tuple = false,
						Schema = node,
						Payload = { C2S = c2s, S2C = s2c },
						Options = {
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
						},
					}
					Canon.MemberHash(member)
					state.LastCodecs = { c2s, s2c }
				end
			end,
		},
		{
			Name = "eager + first-use plans, 2 dirs (no hash)",
			Iterations = 800,
			Run = function(state: any, n: number)
				local T, Node, Compile = state.T, state.Node, state.Compile
				for _ = 1, n do
					local id = state.NextDef()
					local schema = { a = T.U8, b = T.F32, c = T.String(16), d = T.Bool, e = T.Optional(T.U16) }
					local node = Node.Normalize(schema, "Bench.D" .. id)
					local c2s = Compile.Payload(node, { Direction = "C2S", Path = "Bench.D" } :: any)
					local s2c = Compile.Payload(node, { Direction = "S2C", Path = "Bench.D" } :: any)
					state.Sink = { c2s.Encode, s2c.Encode }
				end
			end,
		},
	},
}
