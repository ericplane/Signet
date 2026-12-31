--!nonstrict
-- Direct struct sends must produce the same bytes as ordinary encoding in both realms.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Stream = require(ReplicatedStorage.Packages.Signet.Sched.Stream)
local Refs = require(ReplicatedStorage.Packages.Signet.Codec.Refs)
local Log = require(ReplicatedStorage.Packages.Signet.Features.Log)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local t = Net.T
local NAME = "IntegrationStructDirect"

local SHAPE = { a = t.U16, b = t.F32, name = t.Optional(t.String(8)), on = t.Bool }
local FAST = { RateLimit = { PerSecond = 600, Burst = 1200 } }
local Bundle = Net.Define(NAME, {
	Fast = Net.Duplex(SHAPE, FAST),
	Slow = Net.Duplex(SHAPE, FAST),
	FastB = Net.ToClient(SHAPE, { Broadcast = "Always" }),
	SlowB = Net.ToClient(SHAPE, { Broadcast = "Always" }),
})
local Paths = Internal.BundleRecord(Bundle).ByPath
-- Remove the encode mode from an otherwise identical schema to force the protected
-- path.
for _, path in { "Slow", "SlowB" } do
	for _, codec in Paths[path].Payload do
		rawset(codec, "_EncodeMode", nil)
	end
end

local track = Harness.Tracker()
afterEach(function()
	track.Cleanup()
end)

local function values(nested: () -> ()): { any }
	local valid = { a = 1, b = 0.5, on = true }
	local function with(key, value)
		local v = table.clone(valid)
		v[key] = value
		return v
	end
	local sent = false
	return {
		valid,
		with("name", "Ada"),
		with("a", 65536),
		with("a", -1),
		with("a", 1.5),
		with("b", 0 / 0),
		with("b", math.huge),
		with("a", "5"),
		with("b", "0.5"),
		with("a", nil),
		with("on", nil),
		with("on", 1),
		with("name", 5),
		with("name", "too long!"),
		with("a", {}),
		setmetatable({}, { __index = valid }),
		setmetatable(table.clone(valid), {}),
		setmetatable(table.clone(valid), { __metatable = false }),
		setmetatable({}, {
			__index = function(_, key)
				if not sent then
					sent = true
					nested()
				end
				return valid[key]
			end,
		}),
		5,
		"text",
		{},
	}
end

-- Compare bytes for the same values through the armed and general send paths.
local function run(sim, verb: string, twin: string): ({ string }, { string })
	local player = sim.Players[1]
	local server, client = sim.Server, sim.As(player)
	local got = {}
	local function journal(v)
		table.insert(got, `{v.a},{v.b},{tostring(v.name)},{tostring(v.on)}`)
	end
	local member = if verb == "FireAllB" then twin .. "B" else twin
	if verb == "Up" then
		server[member].On(function(_, v)
			journal(v)
		end)
	else
		client[member].On(journal)
	end
	local function send(v)
		if verb == "Fire" then
			return pcall(server[member].Fire, player, v)
		elseif verb == "Up" then
			return pcall(client[member].Fire, v)
		end
		return pcall(server[member].FireAll, v)
	end
	local texts = {}
	for _ = 1, 2 do
		local list = values(function()
			assert(send({ a = 9, b = 1, on = false }))
		end)
		for i, v in list do
			local ok, err = send(v)
			sim.Step()
			local text = string.gsub(tostring(err), twin, "Twin")
			table.insert(texts, `{i}: {ok} {text}`)
		end
	end
	sim.Step(3)
	expect(Stream.Encoding()).toBe(0)
	return texts, got
end

describe("Struct mode through the faces", function()
	for _, verb in { "Fire", "FireAll", "FireAllB", "Up" } do
		it(`{verb}: the same deliveries and texts as the protected twin`, function()
			local results = {}
			for _, twin in { "Fast", "Slow" } do
				local sim = track.Loopback(Bundle, { Mode = "Integrity" })
				local texts, got = run(sim, verb, twin)
				results[twin] = { texts, got }
				expect(#sim.Violations(sim.Players[1])).toBe(0)
			end
			expect(results.Fast[1]).toEqual(results.Slow[1])
			expect(results.Fast[2]).toEqual(results.Slow[2])
			expect(#results.Fast[2]).toBeGreaterThan(4)
		end)
	end
end)

describe("armed appends", function()
	it("send a Struct codec through Stream.AppendStruct, so AppendNumeric only ever sees Numeric codecs", function()
		local calls = { Struct = 0, Numeric = 0 }
		local struct, numeric = Stream.AppendStruct, Stream.AppendNumeric
		Stream.AppendStruct = function(...)
			calls.Struct += 1
			return struct(...)
		end
		Stream.AppendNumeric = function(...)
			calls.Numeric += 1
			return numeric(...)
		end
		local ok, err = pcall(function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local player = sim.Players[1]
			for _ = 1, 3 do
				sim.Server.Fast.Fire(player, { a = 1, b = 0.5, on = true })
				sim.Server.Fast.FireAll({ a = 2, b = 0.5, on = true })
				sim.As(player).Fast.Fire({ a = 3, b = 0.5, on = true })
				sim.Step()
			end
		end)
		Stream.AppendStruct, Stream.AppendNumeric = struct, numeric
		assert(ok, err)
		expect(calls).toEqual({ Struct = 6, Numeric = 0 })
	end)
end)

describe("Studio FireAll advisory (on the member)", function()
	it("counts unicast FireAlls per 1 s window and warns once per member", function()
		Log.Reset()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local logs = Harness.Logs()
		local function rate(member: string): number
			return Internal.Runtime.Member(Harness.Server(sim), Paths[member]).FireAllCount
		end
		for _ = 1, 25 do
			sim.Server.Fast.FireAll({ a = 1, b = 0.5, on = true })
		end
		expect(rate("Fast")).toBe(25)
		expect(#logs.Find("FIREALL_UNICAST_RATE")).toBe(1)
		-- The first call after a second starts a new window.
		sim.Run(1.5)
		for _ = 1, 25 do
			sim.Server.Fast.FireAll({ a = 1, b = 0.5, on = true })
		end
		expect(rate("Fast")).toBe(25)
		for _ = 1, 3 do
			sim.Server.Slow.FireAll({ a = 1, b = 0.5, on = true })
		end
		expect(rate("Slow")).toBe(3)
		for _ = 1, 30 do
			sim.Server.Slow.FireAll({ a = 1, b = 0.5, on = true })
		end
		logs.Stop()
		expect(#logs.Find("FIREALL_UNICAST_RATE")).toBe(2)
		local server = Harness.Server(sim)
		server.Studio = false
		sim.Run(1.5)
		for _ = 1, 2 do
			sim.Server.Slow.FireAll({ a = 1, b = 0.5, on = true })
		end
		server.Studio = true
		expect(rate("Slow")).toBe(33)
	end)
end)

describe("t.AnyInstance class test", function()
	it("accepts any Instance as an Instance without asking the engine, and keeps every other test", function()
		local part = Instance.new("Part")
		expect(Refs.CheckClass(part, "Instance")).toBe(true)
		expect(Refs.CheckClass(part, "BasePart")).toBe(true)
		expect(Refs.CheckClass(part, "Model")).toBe(false)
		expect(Refs.CheckClass({}, "Instance")).toBe(false)
		expect(Refs.CheckClass(nil, "Instance")).toBe(false)
		expect(Refs.CheckClass(Vector3.new(1, 2, 3), "Instance")).toBe(false)
		local fakePlayer = newproxy(false)
		Refs.FakePlayers[fakePlayer] = true
		expect(Refs.CheckClass(fakePlayer, "Instance")).toBe(true)
		expect(Refs.CheckClass(fakePlayer, "Player")).toBe(true)
		expect(Refs.CheckClass(fakePlayer, "Part")).toBe(false)
		Refs.FakePlayers[fakePlayer] = nil
		part:Destroy()
	end)
end)
