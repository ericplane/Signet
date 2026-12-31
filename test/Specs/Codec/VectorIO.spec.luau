--!nonstrict
-- Require scopes supply vector buffer operations so Lune can exercise the engine path
-- and its fallback.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local StandIns = require(script.Parent.Parent.Parent.Helpers.VectorStandIns)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local itLune = if TestHost.IsLune then it else it.skip
local Signet = ReplicatedStorage.Packages.Signet

local F32_MAX = 3.4028234663852886e38
local TINY, SUB_MAX = 1.401298464324817e-45, 1.1754942106924411e-38
local NAN, INF = 0 / 0, math.huge
local MARK = vector.create(1.5, -2.5, 3.25)

-- Load the codec and its dependencies with lib standing in for buffer.
local function graph(lib: any)
	local requireFresh = TestHost.Raw.NewRequireScope({ buffer = lib })
	local g = {
		T = requireFresh(Signet.Schema.T),
		Node = requireFresh(Signet.Schema.Node),
		Compile = requireFresh(Signet.Schema.Compile),
		Writer = requireFresh(Signet.Codec.Writer),
		Reader = requireFresh(Signet.Codec.Reader),
		Ops = requireFresh(Signet.Codec.Ops),
	}
	function g.Codec(shape: string): any
		local t = g.T
		local opts = { Direction = "S2C", Path = "Test.X" }
		if shape == "args" then
			local nodes = { g.Node.Normalize(t.Vector3(), "Test.X[1]"), g.Node.Normalize(t.U8, "Test.X[2]") }
			return g.Compile.Args(nodes, opts)
		end
		local schema = if shape == "value"
			then t.Vector3()
			elseif shape == "struct" then t.Struct({ p = t.Vector3(), name = t.String(8) })
			elseif shape == "flat" then t.Struct({ p = t.Vector3(), n = t.U8 })
			elseif shape == "columnar" then t.Array(t.Struct({ p = t.Vector3(), n = t.U8 }), 4)
			elseif shape == "items" then t.Array(t.Struct({ p = t.Vector3(), name = t.String(8) }), 4)
			else t.Unknown()
		return g.Compile.Payload(g.Node.Normalize(schema, "Test.X"), opts)
	end
	return g
end

local SHAPES = { "value", "struct", "flat", "columnar", "items", "args", "unknown" }

-- Wrap the test value in the payload shape the codec expects.
local function wrap(shape: string, v: any): any
	if shape == "struct" or shape == "items" then
		local e = { p = v, name = "ab" }
		return if shape == "items" then { e, { p = MARK, name = "" } } else e
	elseif shape == "flat" or shape == "columnar" then
		local e = { p = v, n = 7 }
		return if shape == "columnar" then { { p = MARK, n = 1 }, e } else e
	end
	return v
end

local function hex(bytes: string): string
	return (string.gsub(bytes, ".", function(ch)
		return string.format("%02x", string.byte(ch))
	end))
end

local function encode(g: any, codec: any, shape: string, v: any, cap: number?): string
	local s = g.Writer.NewStream(cap or 16)
	local ok, b, c, st
	if shape == "args" then
		ok, b, c, st = pcall(codec.Encode, s, s.Buf, 0, v, 9)
	else
		ok, b, c, st = pcall(codec.Encode, s, s.Buf, 0, wrap(shape, v))
	end
	if not ok then
		return "throw"
	elseif st then
		return `status {st}`
	end
	return `{hex(buffer.readstring(b, 0, c))} heap {s.Heap}`
end

-- Compare vector components by their f32 bytes to distinguish
-- signed zeroes and handle NaN.
local function canon(v: any): string
	if type(v) == "vector" then
		local b = buffer.create(12)
		buffer.writef32(b, 0, v.X)
		buffer.writef32(b, 4, v.Y)
		buffer.writef32(b, 8, v.Z)
		return "v" .. hex(buffer.tostring(b))
	elseif type(v) == "table" then
		local parts = {}
		for k, x in v do
			table.insert(parts, tostring(k) .. "=" .. canon(x))
		end
		table.sort(parts)
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return tostring(v)
end

local function decode(g: any, codec: any, frame: string, limit: number): string
	local bytes = string.gsub(frame, "%x%x", function(byte)
		return string.char(tonumber(byte, 16) :: number)
	end)
	local b = buffer.fromstring(string.sub(bytes, 1, limit))
	local r = g.Reader.New()
	g.Reader.Reset(r, b, 0, limit, {}, 0, codec.Direction)
	local out = {}
	local ok, st, c = pcall(codec.Decode, r, 0, out, 1)
	if not ok then
		return "throw"
	end
	return `{st} {c} {r.FailStatus} {tostring(r.FailPath)} {canon(out)}`
end

local function f32s(x: number, y: number, z: number): string
	local b = buffer.create(12)
	buffer.writef32(b, 0, x)
	buffer.writef32(b, 4, y)
	buffer.writef32(b, 8, z)
	return buffer.tostring(b)
end

local function u32s(x: number, y: number, z: number): string
	local b = buffer.create(12)
	buffer.writeu32(b, 0, x)
	buffer.writeu32(b, 4, y)
	buffer.writeu32(b, 8, z)
	return buffer.tostring(b)
end

describe("t.Vector3() through buffer.writevectorf32x3 / readvectorf32x3", function()
	itLune("keeps the f32 calls without the functions and takes the vector path with them", function()
		expect(graph(StandIns("absent")).Ops.VectorIO).toBe(false)
		expect(graph((StandIns())).Ops.VectorIO).toBe(true)
	end)

	itLune("keeps the f32 calls when a function writes or reads other bytes or types, or throws", function()
		local old = graph(StandIns("absent"))
		local a = old.Codec("value")
		local v = vector.create(-0, TINY, SUB_MAX)
		local bytes = hex(f32s(-0, TINY, -SUB_MAX))
		for _, fault in { "throw", "order", "flush", "zero", "limits", "wide", "table" } do
			local lib, calls = StandIns(fault)
			local g = graph(lib)
			expect(`{fault}: {g.Ops.VectorIO}`).toBe(`{fault}: false`)
			local writes, reads = calls.Write, calls.Read
			local codec = g.Codec("value")
			expect(encode(g, codec, "value", v)).toBe(encode(old, a, "value", v))
			expect(decode(g, codec, bytes, 12)).toBe(decode(old, a, bytes, 12))
			expect(`{fault}: {calls.Write - writes} {calls.Read - reads}`).toBe(`{fault}: 0 0`)
		end
	end)

	itLune("encodes every input as the f32 calls do, at every site", function()
		local inputs = table.pack(
			vector.create(1, 2, 3),
			MARK,
			vector.create(-0, 0, -0),
			vector.create(TINY, -TINY, SUB_MAX),
			vector.create(F32_MAX, -F32_MAX, 0.1),
			vector.create(1e39, 0, 0),
			vector.create(NAN, 0, 0),
			vector.create(0, NAN, 0),
			vector.create(0, 0, NAN),
			vector.create(INF, 0, 0),
			vector.create(0, -INF, 0),
			vector.create(0, 0, INF),
			{ X = 1, Y = 2, Z = 3 },
			{ X = 1e39, Y = 0, Z = 0 },
			{ X = NAN, Y = 0, Z = 0 },
			{ X = 1 },
			CFrame.new(1, 2, 3),
			Vector2.new(1, 2),
			5,
			"xyz",
			true,
			nil
		)
		local lib, calls = StandIns()
		local old, new = graph(StandIns("absent")), graph(lib)
		for _, shape in SHAPES do
			local writes = calls.Write
			local a, b = old.Codec(shape), new.Codec(shape)
			for i = 1, inputs.n do
				local v = inputs[i]
				expect(`{shape} {i}: {encode(new, b, shape, v)}`).toBe(`{shape} {i}: {encode(old, a, shape, v)}`)
			end
			expect(`{shape}: {calls.Write > writes}`).toBe(`{shape}: true`)
		end
	end)

	itLune("grows a stream of every size up to 16 bytes before a single value's vector write", function()
		local lib, calls = StandIns()
		local old, new = graph(StandIns("absent")), graph(lib)
		local a, b = old.Codec("value"), new.Codec("value")
		for cap = 0, 16 do
			local writes = calls.Write
			expect(`{cap}: {encode(new, b, "value", MARK, cap)}`).toBe(`{cap}: {encode(old, a, "value", MARK, cap)}`)
			expect(`{cap}: {calls.Write - writes}`).toBe(`{cap}: 1`)
		end
	end)

	itLune("decodes every f32 pattern and every cut of the frame as the f32 calls do, at every site", function()
		local patterns = {
			f32s(1.5, -2.5, 3.25),
			f32s(-0, 0, -0),
			f32s(TINY, -SUB_MAX, SUB_MAX),
			f32s(F32_MAX, -F32_MAX, 0.1),
			u32s(0x7FC00000, 0, 0),
			u32s(0, 0xFFC00000, 0),
			u32s(0, 0, 0x7F800001),
			u32s(0x7F800000, 0, 0),
			u32s(0, 0xFF800000, 0),
			u32s(0, 0, 0x7F800000),
		}
		local mark = hex(f32s(MARK.X, MARK.Y, MARK.Z))
		local lib, calls = StandIns()
		local old, new = graph(StandIns("absent")), graph(lib)
		for _, shape in SHAPES do
			local reads = calls.Read
			local a, b = old.Codec(shape), new.Codec(shape)
			local frame = string.match(encode(old, a, shape, MARK), "^(.*) heap %d+$")
			local at = string.find(frame, mark, 1, true)
			expect(`{shape}: {at ~= nil and at % 2 == 1}`).toBe(`{shape}: true`)
			for p, pattern in patterns do
				local bytes = string.sub(frame, 1, at - 1) .. hex(pattern) .. string.sub(frame, at + 24)
				for limit = 0, #bytes // 2 do
					local want = decode(old, a, bytes, limit)
					expect(`{shape} {p} {limit}: {decode(new, b, bytes, limit)}`).toBe(`{shape} {p} {limit}: {want}`)
				end
			end
			expect(`{shape}: {calls.Read > reads}`).toBe(`{shape}: true`)
		end
	end)
end)
