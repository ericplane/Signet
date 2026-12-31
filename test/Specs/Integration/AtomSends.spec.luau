--!nonstrict
-- Codec/Arity.Atom lets the client write a single fixed-size value straight into the
-- stream, a packed run or the tab, just like a struct of numbers. Latest writes into
-- its slot through Sched/Armed. An outbound hook forces the general path in a second
-- simulation so we can compare the results.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local beforeEach, afterEach = JestGlobals.beforeEach, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Signet = ReplicatedStorage.Packages.Signet
local Tab = require(Signet.Sched.Tab)
local Armed = require(Signet.Sched.Armed)
local Slot = Tab.Slots
local t = Net.T

local track = Harness.Tracker()
local logs
beforeEach(function()
	logs = Harness.Logs()
end)
afterEach(function()
	logs.Stop()
	track.Cleanup()
end)

local raised = { PerSecond = 65535, Burst = 65535 }
local RELAX = {
	Server = {
		Limits = {
			RelFps = 60,
			RelFpsBurst = 600,
			RelBps = 4194304,
			RelBpsBurst = 8388608,
			EventsPerFrame = 256,
			EventsPerSecond = 65535,
			EventsBurst = 65535,
			HeapPerSecond = 16777216,
			HeapBurst = 67108864,
		},
		ShieldCpu = math.huge,
	},
}

local MANY = {}
for i = 1, 300 do
	MANY[i] = `n{i}`
end
local KINDS = {
	None = t.None,
	Bool = t.Bool,
	U24 = t.U24,
	U32 = t.U32,
	I8 = t.I8,
	I16 = t.I16,
	I24 = t.I24,
	I32 = t.I32,
	F16 = t.F16,
	F24 = t.F24,
	F64 = t.F64,
	Int = t.Int(-5, 300),
	Range = t.Float(0, 1),
	Angle = t.Angle,
	Vector = t.Vector3(),
	Small = t.Literal("a", "b", "c"),
	Large = t.Enum(table.unpack(MANY, 1, 20)),
	Huge = t.Enum(table.unpack(MANY)),
	Fine = t.Vector3(t.F16),
	Colour = t.Color3,
	Two = t.Struct({ x = t.F32, on = t.Bool }),
}
local defs = {}
for name, node in KINDS do
	defs[name] = Net.ToServer(node, { RateLimit = raised, OnInvalid = "Drop" })
	if name == "U32" or name == "Vector" or name == "Small" or name == "Bool" or name == "Colour" or name == "Two" then
		defs[`{name}U`] = Net.ToServer(node, { RateLimit = raised, OnInvalid = "Drop", Delivery = "Unreliable" })
		defs[`{name}L`] = Net.ToServer(node, { RateLimit = raised, OnInvalid = "Drop", Delivery = "Latest" })
	end
end
-- This pair writes only a header byte but still has two arguments.
defs.Pair = Net.ToServerArgs(function(_: string, _: boolean) end, { RateLimit = raised, OnInvalid = "Drop" })(
	t.Literal("x"),
	t.Bool
)
defs.Down = Net.ToClient(t.U32, { Delivery = "Latest" })
local Bundle = Net.Define("IntegrationAtomSends", defs)
local names = {}
for name in defs do
	if name ~= "Down" then
		table.insert(names, name)
	end
end
table.sort(names)

local nan, inf = 0 / 0, math.huge
local calls = 0
local hostile = setmetatable({}, {
	__idiv = function()
		calls += 1
		return 1
	end,
	__sub = function()
		calls += 1
		return 0
	end,
	__index = function()
		calls += 1
		return 1
	end,
	__lt = function()
		calls += 1
		return false
	end,
})
local VALUES: { any } = {
	0,
	1,
	-1,
	0.5,
	127,
	-128,
	128,
	255,
	256,
	300,
	301,
	32767,
	-32769,
	65504,
	16777215,
	16777216,
	2147483647,
	-2147483648,
	4294967295,
	4294967296,
	1e300,
	nan,
	inf,
	-inf,
	"1",
	"a",
	"c",
	"n1",
	"n20",
	"n300",
	"",
	true,
	false,
	Vector3.new(1, -2, 3.5),
	Vector3.new(0, nan, 0),
	Vector3.new(0, 0, inf),
	Color3.new(0.5, 0, 1),
	{ x = 1.5, on = true },
	{ x = 1.5 },
	{},
}

local function text(v: any): string
	return if type(v) == "table" then `{v.x}|{v.on}` else `{typeof(v)} {tostring(v)}`
end

local function world(general: boolean, mode: string)
	local sim = track.Loopback(Bundle, { Mode = mode, Config = RELAX })
	local alice = sim.Players[1]
	local client = Harness.Client(sim, alice)
	local got = {}
	for _, name in names do
		sim.Server[name].On(function(_, v)
			table.insert(got, `{name} {text(v)}`)
		end)
	end
	if general then
		sim.ClientNet(alice).Use({
			Name = "Pass",
			Outbound = function()
				return true
			end,
		})
	end
	return { Sim = sim, Alice = alice, Client = client, C = sim.As(alice), Got = got }
end

local function member(w, name: string)
	return Internal.Runtime.Member(w.Client, Internal.BundleRecord(Bundle).ByPath[name])
end

-- Count records waiting as bodies alone.
local function packed(client): number
	local T, rel = client.Tab, client.Client.Rel
	if T[Slot.OWNER] then
		return (T[Slot.AT] - Tab.HEAD) / T[Slot.BODY]
	end
	return if rel._PackMs ~= nil then rel.Count else 0
end

describe("a client's bare value", function()
	for _, mode in { "Integrity", "Off" } do
		it(`has the outcome it has on the general path, alone, repeated and mixed ({mode})`, function()
			local fast, general = world(false, mode), world(true, mode)
			local rng = Random.new(1225)
			local function send(name, ...)
				local results = {}
				for i, w in { fast, general } do
					results[i] = { pcall(w.C[name].Fire, ...) }
				end
				expect(results[1]).toEqual(results[2])
			end
			local heard = {}
			local function step(n)
				fast.Sim.Step(n)
				general.Sim.Step(n)
				expect(fast.Got).toEqual(general.Got)
				for _, line in fast.Got do
					heard[string.split(line, " ")[1]] = true
				end
				table.clear(fast.Got)
				table.clear(general.Got)
			end
			for i = 1, 6 do
				send("Pair", "x", i % 2 == 0)
				send("Pair", i % 2 == 0, "x")
				if i > 3 then
					step(1)
				end
			end
			for _, name in names do
				-- Send individual values in separate frames before mixing all values
				-- and some duplicates in one frame.
				for _ = 1, 6 do
					send(name, VALUES[rng:NextInteger(1, #VALUES)])
					step(1)
				end
				for _, v in VALUES do
					send(name, v)
					if rng:NextNumber() < 0.4 then
						send(name, v, "more")
					end
				end
				send(name)
				send(name, hostile)
				step(3)
			end
			for _ = 1, 150 do
				local name = names[rng:NextInteger(1, #names)]
				for _ = 1, rng:NextInteger(1, 12) do
					if rng:NextNumber() < 0.3 then
						name = names[rng:NextInteger(1, #names)]
					end
					send(name, VALUES[rng:NextInteger(1, #VALUES)])
				end
				step(rng:NextInteger(0, 2))
			end
			step(6)
			for _, name in names do
				expect(`{name} {heard[name]}`).toBe(`{name} true`)
				local a, b = member(fast, name).Stats, member(general, name).Stats
				expect({ name, a.Sent, a.BytesOut, a._ByReason }).toEqual({ name, b.Sent, b.BytesOut, b._ByReason })
			end
			expect(fast.Sim.Violations(fast.Alice)).toEqual({})
			expect(general.Sim.Violations(general.Alice)).toEqual({})
			expect(#logs.Find("FLUSH_ERROR")).toBe(0)
		end)
	end

	it("runs no code of the game that the general path does not run", function()
		local fast, general = world(false, "Integrity"), world(true, "Integrity")
		for _, name in names do
			for _, w in { fast, general } do
				w.C[name].Fire(VALUES[1])
			end
		end
		fast.Sim.Step(3)
		general.Sim.Step(3)
		for _, name in names do
			local counts = {}
			for i, w in { fast, general } do
				calls = 0
				w.C[name].Fire(hostile)
				counts[i] = calls
			end
			expect({ name, counts[1] }).toEqual({ name, counts[2] })
		end
	end)

	it("stays packed past the buffer's end and the watchdog's turn, and arrives in order", function()
		local w = world(false, "Integrity")
		local GOOD = {
			Bool = { true, false },
			U32 = { 0, 4294967295, 77 },
			I16 = { -32768, 32767 },
			Vector = { Vector3.new(1, 2, 3), Vector3.new(-4, 0.5, 1e6) },
			Small = { "a", "c", "b" },
			Large = { "n1", "n20" },
		}
		for name, values in GOOD do
			for _, n in { 1, 2, 9, 40, 270 } do
				w.C[name].Fire(values[1])
				w.Sim.Step(6)
				table.clear(w.Got)
				local wanted = {}
				for i = 1, n do
					local v = values[i % #values + 1]
					w.C[name].Fire(v)
					wanted[i] = `{name} {text(v)}`
				end
				expect({ name, packed(w.Client) }).toEqual({ name, n })
				w.Sim.Step(8)
				expect(w.Got).toEqual(wanted)
			end
		end
		expect(w.Sim.Violations(w.Alice)).toEqual({})
	end)

	it("without a payload stays a record of its own, which the next Heartbeat's handler flushes", function()
		local w = world(false, "Integrity")
		w.C.None.Fire()
		w.Sim.Step(4)
		local rel = w.Client.Client.Rel
		local direct = member(w, "None")._Direct
		expect(direct).never.toBeNil()
		expect(direct[2]).toBe(rel)
		w.Client.Sched.Dirty = false
		w.C.None.Fire()
		expect({ rel.Count, rel._PackMs }).toEqual({ 1 })
		expect(w.Client.Sched.Dirty).toBe(false)
		expect(w.Client.Tab[Slot.NEW]).toBe(true)
		table.clear(w.Got)
		w.Sim.Step(2)
		expect(w.Got).toEqual({ "None nil nil" })
	end)
end)

describe("a client's armed Latest send", function()
	local function armed()
		local w = world(false, "Integrity")
		w.C.TwoL.Fire({ x = 1, on = true })
		w.Sim.Step(3)
		-- The first flush creates the bucket.
		w.C.TwoL.Fire({ x = 1, on = true })
		w.Sim.Step(3)
		local ms = member(w, "TwoL")
		expect(ms.Fast).never.toBeNil()
		expect(ms._Direct).toBeNil()
		table.clear(w.Got)
		return w, ms
	end

	it("sends the newest value of a frame, taps and counts each, and pays once, when it leaves", function()
		local w, ms = armed()
		local taps = {}
		w.Client.Debug.Tap = function(direction, player, tapped, lane, bytes, v)
			table.insert(taps, { direction, player == nil, tapped == ms, lane, bytes, v.x })
		end
		local sent, tokens = ms.Stats.Sent, ms.RateBucket.Tokens
		for x = 1, 5 do
			w.C.TwoL.Fire({ x = x, on = false })
		end
		w.Client.Debug.Tap = nil
		expect(ms.RateBucket.Tokens).toBe(tokens)
		expect(ms.Stats.Sent - sent).toBe(5)
		expect(#taps).toBe(5)
		expect(taps[5]).toEqual({ "Out", true, true, "U", 6, 5 })
		w.Sim.Step(3)
		expect(w.Got).toEqual({ "TwoL 5|false" })
	end)

	it("is a client's alone: a server's send to one player keeps the newest value too", function()
		local w = world(false, "Integrity")
		local got = {}
		w.C.Down.On(function(v)
			table.insert(got, v)
		end)
		w.Sim.Step(3)
		for frame = 1, 3 do
			for x = 1, 5 do
				w.Sim.Server.Down.Fire(w.Alice, frame * 10 + x)
			end
			w.Sim.Step(1)
		end
		w.Sim.Step(3)
		expect(got).toEqual({ 15, 25, 35 })
	end)

	it("goes the ordinary way in a resimulation, on the watchdog's turn, with a hook and after a new epoch", function()
		local w, ms = armed()
		local rt = w.Client
		rt.Host.NeverResimulates = nil
		expect(pcall(w.C.TwoL.Fire, { x = 1, on = false })).toBe(true)
		local general = 0
		local fast = ms.Fast
		ms.Fast = function(...)
			local sent = fast(...)
			general += if sent then 0 else 1
			return sent
		end
		local fires = rt._Fires
		w.C.TwoL.Fire({ x = 2, on = false })
		expect({ general, rt._Fires }).toEqual({ 0, fires + 1 })
		rt._Fires = 255
		w.C.TwoL.Fire({ x = 3, on = false })
		expect({ general, rt._Fires }).toEqual({ 1, 0 })
		w.C.TwoL.Fire(hostile)
		expect(general).toBe(2)
		local seen = {}
		local hook = w.Sim.ClientNet(w.Alice).Use({
			Name = "See",
			Outbound = function(ctx)
				table.insert(seen, ctx.Name or true)
				return true
			end,
		})
		w.C.TwoL.Fire({ x = 4, on = false })
		expect(#seen).toBe(1)
		hook:Disconnect()
		w.C.TwoL.Fire({ x = 5, on = false })
		expect(#seen).toBe(1)
		ms.Fast = nil -- discard the wrapper
		w.C.TwoL.Fire({ x = 5, on = false })
		local old = ms.Fast
		expect(old).never.toBeNil()
		Armed.Bump(rt)
		expect(old({ x = 6, on = false })).toBe(false)
		expect(ms.Fast).toBeNil()
		w.Sim.Step(3)
		expect(w.Got).toEqual({ "TwoL 5|false" })
	end)
end)
