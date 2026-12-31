--!nonstrict
-- These codec and delta benchmarks cover shapes outside the 121 core cases.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local function setup(require, _mode)
	local Signet = ReplicatedStorage.Packages.Signet
	local T = require(Signet.Schema.T)
	local Node = require(Signet.Schema.Node)
	local Compile = require(Signet.Schema.Compile)
	local Writer = require(Signet.Codec.Writer)
	local Reader = require(Signet.Codec.Reader)
	local Delta = require(Signet.Codec.Delta)

	local function compile(schema, dir)
		return Compile.Payload(Node.Normalize(schema, "Audit.X"), { Direction = dir, Path = "Audit.X" })
	end

	local seed = 424242
	local function rand()
		seed = (seed * 1664525 + 1013904223) % 4294967296
		return seed / 4294967296
	end
	local function int(lo, hi)
		return lo + math.floor(rand() * (hi - lo + 1))
	end

	local stream = Writer.NewStream(65536)
	local reader = Reader.New()
	local out = {}

	local function encodeWire(codec, value)
		stream.Heap = 0
		stream.RefN = 0
		stream.GenericLeft = 262144
		local b, c, st = codec.Encode(stream, stream.Buf, 0, value)
		assert(st == nil, "encode failed: " .. tostring(st))
		local wire = buffer.create(c)
		buffer.copy(wire, 0, b, 0, c)
		local refs = {}
		for i = 1, stream.RefN do
			refs[i] = stream.Refs[i]
		end
		return wire, refs, stream.RefN
	end

	-- The S8 inventory sends 1,000 items through Items.Writer and Items.Reader.
	local Item = T.Struct({
		id = T.U16,
		count = T.U16,
		name = T.String(16),
		rarity = T.U8,
		equipped = T.Bool,
	})
	local InvSchema = T.Struct({ rev = T.U16, gold = T.U32, items = T.Array(Item, 4096) })
	local invCodec = compile(InvSchema, "S2C")
	local NAMES =
		{ "Wooden Sword", "Iron Sword", "Steel Axe", "Health Potion", "Dragon Scale", "Gem", "Pickaxe", "Longbow" }
	local invItems = table.create(1000)
	for i = 1, 1000 do
		invItems[i] = {
			id = int(1, 5000),
			count = int(1, 99),
			name = NAMES[i % #NAMES + 1],
			rarity = i % 6,
			equipped = i % 10 == 0,
		}
	end
	local invValue = { rev = 7, gold = 123456, items = invItems }
	local invWire = encodeWire(invCodec, invValue)

	-- The S9 targets exercise the same item loops with 30 Instance references.
	local folder = Instance.new("Folder")
	folder.Name = "AuditTargets"
	folder.Parent = game:GetService("Workspace")
	local parts = table.create(30)
	for i = 1, 30 do
		local p = Instance.new("Part")
		p.Name = string.format("Target%02d", i)
		p.Parent = folder
		parts[i] = p
	end
	local targetCodec = compile(T.Array(T.Struct({ target = T.AnyInstance, hp = T.U8, pos = T.Vector3() }), 32), "S2C")
	local targets = table.create(30)
	for i = 1, 30 do
		targets[i] = { target = parts[i], hp = int(0, 100), pos = vector.create(i * 3.5, 10, -i * 2.25) }
	end
	local targetWire, targetRefs, targetRefN = encodeWire(targetCodec, targets)

	-- A client Hit carries an AnyInstance, two Vector3s and a U8, so the reader also
	-- runs BindTag and CheckInbound.
	local hitCodec = Compile.Args(
		{ T.AnyInstance, T.Vector3(), T.Vector3(), T.U8 },
		{ Direction = "C2S", Path = "Audit.Hit" }
	)
	local hitPos = vector.create(12.5, 4.0, -33.25)
	local hitNorm = vector.create(0, 1, 0)
	stream.Heap, stream.RefN = 0, 0
	local hb, hc, hst = hitCodec.Encode(stream, stream.Buf, 0, parts[1], hitPos, hitNorm, 5)
	assert(hst == nil, "hit encode failed")
	local hitWire = buffer.create(hc)
	buffer.copy(hitWire, 0, hb, 0, hc)
	local hitRefs = { parts[1] }

	local u16Codec = compile(T.Array(T.U16, 300), "S2C")
	local u16Vals = table.create(300)
	for i = 1, 300 do
		u16Vals[i] = i * 37 % 65536
	end

	local u32Codec = compile(T.Array(T.U32, 300), "S2C")
	local u32Vals = table.create(300, 123456)

	local f32Codec = compile(T.Array(T.F32, 300), "S2C")
	local f32Vals = table.create(300)
	for i = 1, 300 do
		f32Vals[i] = (i - 150) * 0.25
	end
	local f32Wire = encodeWire(f32Codec, f32Vals)

	local vec3Codec = compile(T.Array(T.Vector3(), 100), "S2C")
	local vec3Vals = table.create(100)
	for i = 1, 100 do
		vec3Vals[i] = vector.create(i * 1.5, -i * 0.5, i * 2.25)
	end
	local vec3Wire = encodeWire(vec3Codec, vec3Vals)

	-- A string gives the delta map a Whole field. Each patch
	-- changes 20 of 2,000 entries.
	local deltaStrSchema =
		T.Map(T.U16, T.Struct({ name = T.String(24), count = T.U16, level = T.U8, equipped = T.Bool }), 4096)
	local deltaStrPlan = Delta.Plan(Node.Normalize(deltaStrSchema, "Audit.DeltaStr"), "Audit.DeltaStr")
	local strMap = {}
	for id = 1, 2000 do
		strMap[id] = {
			name = NAMES[id % #NAMES + 1],
			count = int(1, 500),
			level = int(1, 99),
			equipped = id % 5 == 0,
		}
	end
	local strImg = Delta.Image(deltaStrPlan, strMap, stream)
	local strKeyD = Delta.Encode(deltaStrPlan, nil, strImg)
	local strKeyBuf = buffer.create(strKeyD.N + 1)
	buffer.copy(strKeyBuf, 1, strKeyD.Buf, 0, strKeyD.N)
	local strRx = Delta.NewRx()
	Reader.Reset(reader, strKeyBuf, 0, buffer.len(strKeyBuf), {}, 0, "S2C")
	assert(Delta.Read(deltaStrPlan, strRx, reader, 0, out, 1) == 0, "str keyframe")

	-- Alternate two patches so each pass changes the same 20 keys.
	local patchA, patchB = {}, {}
	for k = 1, 20 do
		local id = k * 97
		local old = strMap[id]
		patchA[id] =
			{ name = old.name, count = (old.count + 1) % 65536, level = old.level, equipped = not old.equipped }
		patchB[id] = { name = old.name, count = old.count, level = old.level, equipped = old.equipped }
	end
	local imgStrA = Delta.Image(deltaStrPlan, patchA, stream, strImg, false, {})
	local dStrAB = Delta.Encode(deltaStrPlan, strImg, imgStrA)
	local recStrAB = buffer.create(dStrAB.N + 1)
	buffer.copy(recStrAB, 1, dStrAB.Buf, 0, dStrAB.N)
	local dStrBA = Delta.Encode(deltaStrPlan, imgStrA, strImg)
	local recStrBA = buffer.create(dStrBA.N + 1)
	buffer.copy(recStrBA, 1, dStrBA.Buf, 0, dStrBA.N)

	return {
		Stream = stream,
		Reader = reader,
		ReaderMod = Reader,
		Delta = Delta,
		Out = out,
		InvCodec = invCodec,
		InvValue = invValue,
		InvWire = invWire,
		TargetCodec = targetCodec,
		Targets = targets,
		TargetWire = targetWire,
		TargetRefs = targetRefs,
		TargetRefN = targetRefN,
		HitCodec = hitCodec,
		HitWire = hitWire,
		HitRefs = hitRefs,
		U16Codec = u16Codec,
		U16Vals = u16Vals,
		U32Codec = u32Codec,
		U32Vals = u32Vals,
		F32Codec = f32Codec,
		F32Wire = f32Wire,
		Vec3Codec = vec3Codec,
		Vec3Vals = vec3Vals,
		Vec3Wire = vec3Wire,
		DeltaStrPlan = deltaStrPlan,
		DeltaStrCur = strImg,
		DeltaStrPatchA = patchA,
		DeltaStrPatchB = patchB,
		DeltaStrUseA = true,
		DeltaStrRx = strRx,
		RecStrAB = recStrAB,
		RecStrBA = recStrBA,
		RecStrAtA = true,
	}
end

return {
	Name = "Arrays",
	Setup = setup,
	Cases = {
		{
			Name = "S8 Inventory 1000 items encode (Items.Writer)",
			Iterations = 120,
			Run = function(st, n)
				local s, codec, v = st.Stream, st.InvCodec, st.InvValue
				for _ = 1, n do
					s.Heap = 0
					codec.Encode(s, s.Buf, 0, v)
				end
			end,
		},
		{
			Name = "S8 Inventory 1000 items decode (Items.Reader)",
			Iterations = 120,
			Run = function(st, n)
				local r, RM, wire, out, codec = st.Reader, st.ReaderMod, st.InvWire, st.Out, st.InvCodec
				local len = buffer.len(wire)
				for _ = 1, n do
					RM.Reset(r, wire, 0, len, out, 0, "S2C")
					codec.Decode(r, 0, out, 1)
				end
			end,
		},
		{
			Name = "S9 Targets 30 refs encode (Items.Writer)",
			Iterations = 1000,
			Run = function(st, n)
				local s, codec, v = st.Stream, st.TargetCodec, st.Targets
				for _ = 1, n do
					s.Heap, s.RefN = 0, 0
					codec.Encode(s, s.Buf, 0, v)
				end
			end,
		},
		{
			Name = "S9 Targets 30 refs decode (Items.Reader)",
			Iterations = 1000,
			Run = function(st, n)
				local r, RM, wire, refs, refN, out, codec =
					st.Reader, st.ReaderMod, st.TargetWire, st.TargetRefs, st.TargetRefN, st.Out, st.TargetCodec
				local len = buffer.len(wire)
				for _ = 1, n do
					RM.Reset(r, wire, 0, len, refs, refN, "S2C")
					codec.Decode(r, 0, out, 1)
				end
			end,
		},
		{
			Name = "S9 Hit C2S tuple decode (ref + CheckInbound + BindTag)",
			Iterations = 20000,
			Run = function(st, n)
				local r, RM, wire, refs, out, codec =
					st.Reader, st.ReaderMod, st.HitWire, st.HitRefs, st.Out, st.HitCodec
				local len = buffer.len(wire)
				for _ = 1, n do
					RM.Reset(r, wire, 0, len, refs, 1, "C2S")
					codec.Decode(r, 0, out, 1)
				end
			end,
		},
		{
			Name = "t.Array(t.U32, 300) encode",
			Iterations = 4000,
			Run = function(st, n)
				local s, codec, v = st.Stream, st.U32Codec, st.U32Vals
				for _ = 1, n do
					s.Heap = 0
					codec.Encode(s, s.Buf, 0, v)
				end
			end,
		},
		{
			Name = "t.Array(t.U16, 300) encode",
			Iterations = 4000,
			Run = function(st, n)
				local s, codec, v = st.Stream, st.U16Codec, st.U16Vals
				for _ = 1, n do
					s.Heap = 0
					codec.Encode(s, s.Buf, 0, v)
				end
			end,
		},
		{
			Name = "t.Array(t.F32, 300) decode",
			Iterations = 4000,
			Run = function(st, n)
				local r, RM, wire, out, codec = st.Reader, st.ReaderMod, st.F32Wire, st.Out, st.F32Codec
				local len = buffer.len(wire)
				for _ = 1, n do
					RM.Reset(r, wire, 0, len, out, 0, "S2C")
					codec.Decode(r, 0, out, 1)
				end
			end,
		},
		{
			Name = "t.Array(t.Vector3, 100) encode",
			Iterations = 4000,
			Run = function(st, n)
				local s, codec, v = st.Stream, st.Vec3Codec, st.Vec3Vals
				for _ = 1, n do
					s.Heap = 0
					codec.Encode(s, s.Buf, 0, v)
				end
			end,
		},
		{
			Name = "t.Array(t.Vector3, 100) decode",
			Iterations = 4000,
			Run = function(st, n)
				local r, RM, wire, out, codec = st.Reader, st.ReaderMod, st.Vec3Wire, st.Out, st.Vec3Codec
				local len = buffer.len(wire)
				for _ = 1, n do
					RM.Reset(r, wire, 0, len, out, 0, "S2C")
					codec.Decode(r, 0, out, 1)
				end
			end,
		},
		{
			Name = "Delta.Patch + Encode: 20/2000 map w/ String (Whole)",
			Iterations = 120,
			Run = function(st, n)
				local Delta, plan, s = st.Delta, st.DeltaStrPlan, st.Stream
				local empty = {}
				for _ = 1, n do
					local base = st.DeltaStrCur
					local patch = if st.DeltaStrUseA then st.DeltaStrPatchA else st.DeltaStrPatchB
					local img = Delta.Image(plan, patch, s, base, true, empty)
					Delta.Encode(plan, base, img)
					st.DeltaStrCur = img
					st.DeltaStrUseA = not st.DeltaStrUseA
				end
			end,
		},
		{
			Name = "Delta.Read: 20/2000 map w/ String (Whole) client apply",
			Iterations = 120,
			Run = function(st, n)
				local Delta, plan, r, RM, rx, out =
					st.Delta, st.DeltaStrPlan, st.Reader, st.ReaderMod, st.DeltaStrRx, st.Out
				for _ = 1, n do
					local rec = if st.RecStrAtA then st.RecStrAB else st.RecStrBA
					buffer.writeu8(rec, 0, rx.Held)
					RM.Reset(r, rec, 0, buffer.len(rec), {}, 0, "S2C")
					assert(Delta.Read(plan, rx, r, 0, out, 1) == 0, "Delta.Read failed")
					st.RecStrAtA = not st.RecStrAtA
				end
			end,
		},
	},
}
