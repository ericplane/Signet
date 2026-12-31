--!nonstrict
-- A typed array element can run a metamethod that observes its caller. Expect one call
-- to the kind's unnamed writer in Codec/Put. Compare stack depth, error text, bytes,
-- cursor and heap while ignoring source line numbers.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local C = require(script.Parent.Parent.Codec.CodecHelper)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Net, t = H.Net, H.Net.T
local it, expect, tracker = Jest.it, Jest.expect, H.Tracker()
Jest.afterEach(tracker.Cleanup)

local function normalize(s: string): string
	-- A ModuleScript's own chunk uses the bare name.
	s = string.gsub(s, '%[string "([^"]*)"%]', "%1")
	s = string.gsub(s, "(ReplicatedStorage%.[%w%.]+):%d+", "%1")
	s = string.gsub(s, "ReplicatedStorage%.[%w%.]+%.spec", "SPEC")
	s = string.gsub(s, "ReplicatedStorage%.Packages%.Signet%.([%w%.]+)", "%1")
	return s
end

local function fail()
	error(debug.traceback("component unavailable"), 0)
end

local function blame()
	error("component unavailable", 4)
end

local METHODS = { "__index", "__idiv", "__lt", "__le", "__sub", "__eq", "__unm" }
local function standIn(fn)
	local mt = {}
	for _, name in METHODS do
		mt[name] = fn
	end
	return setmetatable({}, mt)
end

local KINDS = {
	{ "U8", t.U8, 2, true },
	{ "U16", t.U16, 300, true },
	{ "U32", t.U32, 70000, true },
	{ "F32", t.F32, 1.5, false },
	{ "I16", t.I16, -5, true },
	{ "I32", t.I32, -70000, true },
	{ "Vector3", t.Vector3(), vector.create(1, 2, 3), true },
	{ "Vector3 (host userdata)", t.Vector3(), Ray.new(Vector3.new(1, 2, 3), Vector3.one).Origin, true },
}
local COMPARE = "SPEC: Signet: Net.Encode: Codec.Put: attempt to compare number <= table"
local FRAMES = "Codec.Put\nCodec.Writer function writeArray\n"

local itLune = if TestHost.IsLune then it else it.skip
itLune("tests both a native vector and the host's userdata Vector3", function()
	local native, host = KINDS[7][3], KINDS[8][3]
	expect({ type(native), type(host), typeof(host) }).toEqual({ "vector", "userdata", "Vector3" })
end)

local function withAt(plain, odd, at: number)
	local value = { plain, plain, plain }
	value[at] = odd
	return value
end

for _, row in KINDS do
	local kind, item, plain, called = row[1], row[2], row[3], row[4]
	local schema = t.Array(item, 4)
	for at = 1, 3 do
		local where = `{kind} at {at} of 3`
		it("keeps the element frame of a game-built traceback, " .. where, function()
			local ok, why = pcall(Net.Encode, schema, withAt(plain, standIn(fail), at))
			expect(ok).toBe(false)
			local reason = normalize(tostring(why))
			if called then
				expect(reason).toContain("component unavailable\nSPEC function fail\n" .. FRAMES)
			else
				expect(reason).toBe(COMPARE)
			end
		end)
		it("keeps the blame of a levelled error, " .. where, function()
			local ok, why = pcall(Net.Encode, schema, withAt(plain, standIn(blame), at))
			expect(ok).toBe(false)
			expect(normalize(tostring(why))).toBe(
				if called then "SPEC: Signet: Net.Encode: Codec.Writer: component unavailable" else COMPARE
			)
		end)
		it("leaves the same destination, cursor and heap, " .. where, function()
			local codec = C.Codec(schema, "C2S")
			local one = C.Writer.NewStream(64)
			local _, oneAt = codec.Encode(one, one.Buf, 0, { plain })
			local size = oneAt - 1
			local full = C.Writer.NewStream(64)
			codec.Encode(full, full.Buf, 0, { plain, plain, plain })
			local stream = C.Writer.NewStream(96)
			buffer.fill(stream.Buf, 0, 0xA5, 96)
			local ok = pcall(codec.Encode, stream, stream.Buf, 3, withAt(plain, standIn(fail), at))
			expect(ok).toBe(false)
			local expected = buffer.create(96)
			buffer.fill(expected, 0, 0xA5, 96)
			buffer.writeu8(expected, 3, 3)
			for k = 0, at - 2 do
				buffer.copy(expected, 4 + k * size, one.Buf, 1, size)
			end
			expect(C.Hex(stream.Buf)).toBe(C.Hex(expected))
			expect({ stream.Heap, stream.RefN }).toEqual({ full.Heap, full.RefN })
		end)
	end
end

for _, row in KINDS do
	local kind, item, plain = row[1], row[2], row[3]
	it(`reads each element of a proxied {kind} array once, as an element encoded alone`, function()
		local reads = 0
		local proxy = setmetatable({}, {
			__index = function(_, k)
				reads += 1
				return if k <= 3 then plain else nil
			end,
			__len = function()
				return 3
			end,
		})
		local schema = t.Array(item, 4)
		local bytes = Net.Encode(schema, proxy)
		expect(reads).toBe(3)
		expect(buffer.tostring(bytes)).toBe(buffer.tostring(Net.Encode(schema, { plain, plain, plain })))
	end)
end

for at = 1, 3 do
	it(`encodes a table standing in for a Vector3 at {at} of 3 by one call`, function()
		local trace = ""
		local v = setmetatable({}, {
			__index = function(_, k)
				if k == "X" then
					trace = normalize(debug.traceback())
				end
				return ({ X = 4, Y = 5, Z = 6 })[k]
			end,
		})
		local schema = t.Array(t.Vector3(), 4)
		local real = vector.create(1, 2, 3)
		local bytes = Net.Encode(schema, withAt(real, v, at))
		local same = Net.Encode(schema, withAt(real, vector.create(4, 5, 6), at))
		expect(buffer.tostring(bytes)).toBe(buffer.tostring(same))
		expect(trace).toContain(FRAMES)
		expect(Net.Decode(schema, bytes)).toEqual({ Ok = true, Value = withAt(real, vector.create(4, 5, 6), at) })
	end)
end

for _, kind in { "U8", "Vector3" } do
	local schema = t.Array(if kind == "U8" then t.U8 else t.Vector3(), 4)
	local def = Net.Define("TypedArrayTrace" .. kind, {
		E = Net.ToClient(schema, { OnInvalid = "Error", Broadcast = "Never" }),
		Up = Net.ToServer(schema, { OnInvalid = "Error" }),
	})
	for _, action in { "up", "down" } do
		it(`keeps the {kind} metamethod's frame in a {action} send and delivers the next value`, function()
			local sim = tracker.Loopback(def, { Mode = "Off" })
			local p = sim.Players[1]
			local got = 0
			local client = sim.As(p)
			client.E.On(function()
				got += 1
			end)
			sim.Server.Up.On(function()
				got += 1
			end)
			sim.Step(3)
			local good = if kind == "U8" then { 1 } else { vector.create(1, 2, 3) }
			local ok, why
			if action == "down" then
				ok, why = pcall(sim.Server.E.Fire, p, { standIn(fail) })
				sim.Server.E.Fire(p, good)
			else
				ok, why = pcall(client.Up.Fire, { standIn(fail) })
				client.Up.Fire(good)
			end
			sim.Step(4)
			expect({ ok, got }).toEqual({ false, 1 })
			expect(normalize(tostring(why))).toContain(FRAMES)
		end)
	end
end
