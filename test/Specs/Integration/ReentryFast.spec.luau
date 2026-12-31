--!nonstrict
-- Nested sends must preserve record order even when the outer send uses an armed fast
-- path.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Stream = require(ReplicatedStorage.Packages.Signet.Sched.Stream)
local Log = require(ReplicatedStorage.Packages.Signet.Features.Log)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local FAST = { PerSecond = 600, Burst = 1200 }
local NAME = "IntegrationReentryFast"

local hooks: { [string]: (any) -> () } = {}
local function run(tag: string, value: any)
	local fn = hooks[tag]
	if fn ~= nil then
		fn(value)
	end
end

local function wrap(tag: string): any
	return t.Wrap(t.U16, function(value)
		run(tag, value)
		return value
	end, function(wire)
		return wire
	end)
end

-- Write both bytes before the hook so a nested send can expose an overwrite.
local function custom(tag: string): any
	return t.Custom({
		Id = NAME .. tag,
		MinSize = 2,
		MaxSize = 2,
		Write = function(b, offset, value)
			buffer.writeu16(b, offset, value)
			run(tag, value)
			return 2
		end,
		Read = function(b, offset)
			return buffer.readu16(b, offset), 2
		end,
	})
end

local Bundle = Net.Define(NAME, {
	Outer = Net.ToClient(wrap("Outer")),
	Cust = Net.ToClient(custom("Cust")),
	Num = Net.ToClient(t.U8), -- uses Stream.AppendNumeric once armed
	Plain = Net.ToClient(t.String(32)),
	Wide = Net.ToClient(wrap("Wide"), { Broadcast = "Always" }),
	WideCust = Net.ToClient(custom("WideCust"), { Broadcast = "Always" }),
	NumB = Net.ToClient(t.U8, { Broadcast = "Always" }),
	PlainB = Net.ToClient(t.String(32), { Broadcast = "Always" }),
	Up = Net.ToServer(wrap("Up"), { RateLimit = FAST }),
	UpCust = Net.ToServer(custom("UpCust"), { RateLimit = FAST, AllowCustom = true }),
	UpNum = Net.ToServer(t.U8, { RateLimit = FAST }),
	UpPlain = Net.ToServer(t.String(32), { RateLimit = FAST }),
})
local Paths = Internal.BundleRecord(Bundle).ByPath

local track = Harness.Tracker()
local logs: any = nil
afterEach(function()
	table.clear(hooks)
	if logs ~= nil then
		logs.Stop()
		logs = nil
	end
	track.Cleanup()
end)

local function sim(options: any?): any
	Log.Reset()
	logs = Harness.Logs()
	local opts = options or {}
	opts.Mode = opts.Mode or "Integrity"
	return track.Loopback(Bundle, opts)
end

local function journal(faces: any, names: { string }, server: boolean?): { string }
	local seen = {}
	for _, name in names do
		faces[name].On(function(a, b)
			table.insert(seen, `{name}:{tostring(if server then b else a)}`)
		end)
	end
	return seen
end

local function healthy(s: any)
	local failed = logs.Find("FLUSH_ERROR")
	expect(#failed == 0 and "" or tostring(failed[1].Message)).toBe("")
	local server = Harness.Security(Harness.Server(s))
	local clean = { Structural = 0, Budget = 0, Value = 0, Race = 0, Policy = 0 }
	for _, player in s.Players do
		expect(#s.Violations(player)).toBe(0)
		expect(Harness.Security(Harness.Client(s, player)).DecodeFailures).toEqual(clean)
	end
	expect(server.DecodeFailures).toEqual(clean)
	expect(Stream.Depth()).toBe(0)
	expect(Stream.Encoding()).toBe(0)
end

local function forceGeneral(rt, on: boolean)
	rt.Use.Active = on
	rt._UseOutbound = on
	require(ReplicatedStorage.Packages.Signet.Sched.Armed).Open(rt)
end

-- Return the bytes of each record starting at index k.
local function records(s, k: number): { string }
	local list = {}
	for i = k, s.Count do
		local start = if i == 1 then 0 else s.Ends[i - 1]
		table.insert(list, buffer.readstring(s.Buf, start, s.Ends[i] - start))
	end
	return list
end

-- Compare the records and hook observations from the fast and general paths.
local function compare(rt, getStream: () -> any, send: () -> ()): ({ string }, { string }, number)
	local lists = {}
	local port = 0
	local fire = Runtime.Fire
	Runtime.Fire = function(r, ...)
		if r == rt then
			port += 1
		end
		return fire(r, ...)
	end
	local fastPort = 0
	local ok, err = pcall(function()
		for pass = 1, 2 do
			forceGeneral(rt, pass == 2)
			local s = getStream()
			local k = s.Count + 1
			send()
			lists[pass] = records(s, k)
			if pass == 1 then
				fastPort = port
			end
		end
	end)
	forceGeneral(rt, false)
	Runtime.Fire = fire
	assert(ok, err)
	return lists[1], lists[2], fastPort
end

local function expectArmed(rt, names: { string })
	for _, name in names do
		local ms = Runtime.Member(rt, Paths[name])
		expect(name .. (if ms.Fast ~= nil then " armed" else " not armed")).toBe(name .. " armed")
	end
end

describe("nested sends inside an armed server Fire (ms.Fast, Stream.Append / AppendNumeric)", function()
	for _, mode in Harness.Modes do
		it(`same player and lane at depth 2 and 3, another player meanwhile ({mode})`, function()
			local s = sim({ Mode = mode, Players = 2 })
			local alice, bob = s.Players[1], s.Players[2]
			local server = Harness.Server(s)
			local seenA = journal(s.As(alice), { "Outer", "Cust", "Num", "Plain" })
			local seenB = journal(s.As(bob), { "Num" })
			s.Server.Outer.Fire(alice, 1)
			s.Server.Cust.Fire(alice, 2)
			s.Server.Num.Fire(alice, 3)
			s.Server.Num.Fire(bob, 4)
			s.Server.Plain.Fire(alice, "p")
			expectArmed(server, { "Outer", "Cust", "Num", "Plain" })
			hooks.Outer = function(v)
				-- AppendNumeric writes into the stream the outer encoder is using.
				s.Server.Num.Fire(alice, v % 256)
				s.Server.Cust.Fire(alice, v + 1)
				s.Server.Num.Fire(bob, v % 256)
				s.Server.Plain.Fire(alice, `o{v}`)
			end
			hooks.Cust = function(v)
				s.Server.Num.Fire(alice, (v + 50) % 256)
			end
			local fast, general, port = compare(server, function()
				return Harness.Session(s, alice).Rel
			end, function()
				s.Server.Outer.Fire(alice, 10)
			end)
			expect(port).toBe(0)
			expect(#fast).toBe(5)
			expect(fast).toEqual(general)
			s.Step(3)
			local round = { "Num:10", "Num:61", "Cust:11", "Plain:o10", "Outer:10" }
			expect(seenA).toEqual({
				"Outer:1",
				"Cust:2",
				"Num:3",
				"Plain:p",
				round[1],
				round[2],
				round[3],
				round[4],
				round[5],
				round[1],
				round[2],
				round[3],
				round[4],
				round[5],
			})
			expect(seenB).toEqual({ "Num:4", "Num:10", "Num:10" })
			local stats = s.ServerNet.Stats().Definitions
			expect(stats[`{NAME}.Outer`].Sent).toBe(3)
			expect(stats[`{NAME}.Num`].Sent).toBe(8)
			healthy(s)
		end)
	end

	it("the outer encode fails after its nested send: the nested record alone, the error names the Fire", function()
		local s = sim()
		local alice = s.Players[1]
		local server = Harness.Server(s)
		local seen = journal(s.As(alice), { "Outer", "Num" })
		s.Server.Outer.Fire(alice, 1)
		s.Server.Num.Fire(alice, 2)
		expectArmed(server, { "Outer", "Num" })
		local fired = {}
		hooks.Outer = function(v)
			-- Explaining the failure runs the converter again.
			if not fired[v] then
				fired[v] = true
				s.Server.Num.Fire(alice, v % 256)
			end
		end
		local ok, err = pcall(s.Server.Outer.Fire, alice, 70000) -- exceeds U16 after conversion
		expect(ok).toBe(false)
		expect((string.find(tostring(err), `{NAME}.Outer.Fire`, 1, true))).never.toBeNil()
		hooks.Outer = nil
		s.Server.Outer.Fire(alice, 5)
		s.Step(3)
		expect(seen).toEqual({ "Outer:1", "Num:2", `Num:{70000 % 256}`, "Outer:5" })
		expect(s.ServerNet.Stats().Definitions[`{NAME}.Outer`].Sent).toBe(2)
		healthy(s)
	end)

	it("a converter that yields inside an armed Fire: released at the Heartbeat, the stream keeps flowing", function()
		local s = sim()
		local alice = s.Players[1]
		local server = Harness.Server(s)
		local seen = journal(s.As(alice), { "Outer", "Plain" })
		s.Server.Outer.Fire(alice, 1)
		s.Server.Plain.Fire(alice, "a")
		expectArmed(server, { "Outer", "Plain" })
		hooks.Outer = function()
			coroutine.yield()
		end
		local result = nil
		local thread = s.Spawn(function()
			result = table.pack(pcall(s.Server.Outer.Fire, alice, 2))
		end)
		hooks.Outer = nil
		s.Server.Plain.Fire(alice, "b")
		s.Step(1)
		s.Server.Plain.Fire(alice, "c")
		coroutine.resume(thread)
		expect(result[1]).toBe(false)
		s.Server.Outer.Fire(alice, 3)
		s.Step(3)
		expect(seen).toEqual({ "Outer:1", "Plain:a", "Plain:b", "Plain:c", "Outer:3" })
		healthy(s)
	end)
end)

describe("nested sends inside an armed client Fire (ms.Fast, Stream.Append / AppendNumeric)", function()
	it("same lane at depth 2 and 3", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local rt = Harness.Client(s, alice)
		local seen = journal(s.Server, { "Up", "UpCust", "UpNum", "UpPlain" }, true)
		client.Up.Fire(1)
		client.UpCust.Fire(2)
		client.UpNum.Fire(3)
		client.UpPlain.Fire("p")
		expectArmed(rt, { "Up", "UpCust", "UpNum", "UpPlain" })
		hooks.Up = function(v)
			client.UpNum.Fire(v % 256)
			client.UpCust.Fire(v + 1)
			client.UpPlain.Fire(`u{v}`)
		end
		hooks.UpCust = function(v)
			client.UpNum.Fire((v + 50) % 256)
		end
		local fast, general, port = compare(rt, function()
			return rt.Client.Rel
		end, function()
			client.Up.Fire(20)
		end)
		expect(port).toBe(0)
		expect(#fast).toBe(5)
		expect(fast).toEqual(general)
		s.Step(3)
		local round = { "UpNum:20", "UpNum:71", "UpCust:21", "UpPlain:u20", "Up:20" }
		local expected = { "Up:1", "UpCust:2", "UpNum:3", "UpPlain:p" }
		for _ = 1, 2 do
			table.move(round, 1, #round, #expected + 1, expected)
		end
		expect(seen).toEqual(expected)
		healthy(s)
	end)

	it("the outer encode fails after its nested send", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local seen = journal(s.Server, { "Up", "UpNum" }, true)
		client.Up.Fire(1)
		client.UpNum.Fire(2)
		expectArmed(Harness.Client(s, alice), { "Up", "UpNum" })
		local fired = false
		hooks.Up = function(v)
			if not fired then
				fired = true
				client.UpNum.Fire(v % 256)
			end
		end
		expect((pcall(client.Up.Fire, 70000))).toBe(false)
		client.Up.Fire(4)
		s.Step(3)
		expect(seen).toEqual({ "Up:1", "UpNum:2", `UpNum:{70000 % 256}`, "Up:4" })
		healthy(s)
	end)
end)

describe("nested sends inside FireAll's direct B encode (broadcastDirect, Stream.AppendB)", function()
	it("nested FireAlls into the B stream at depth 2 and 3, a unicast Fire, and a player still loading", function()
		local s = sim({ Players = 2, Manual = true })
		local alice, bob = s.Players[1], s.Players[2]
		Harness.StepUntil(s, function()
			return Harness.Ready(s, alice) and Harness.Ready(s, bob)
		end, 600, "both Ready")
		-- The joining player gets canonical copies staged by Hold.StageBroadcast.
		local carol = s.AddPlayer({ LoadDelay = 0.3 })
		local server = Harness.Server(s)
		local bs = server.Sched.BStream
		local names = { "Wide", "WideCust", "NumB", "PlainB" }
		local seen = {}
		for _, player in { alice, bob, carol } do
			seen[player] = journal(s.As(player), names)
		end
		local unicast = journal(s.As(alice), { "Num" })
		-- The first FireAll of each member takes the general path to create the epoch's
		-- IDs.
		s.Server.Wide.FireAll(1)
		s.Server.WideCust.FireAll(2)
		s.Server.NumB.FireAll(3)
		s.Server.PlainB.FireAll("p")
		s.Server.Num.Fire(alice, 9)
		expectArmed(server, { "Num" })
		expect(Harness.Session(s, carol).DrainComplete).never.toBe(true)
		hooks.Wide = function(v)
			s.Server.NumB.FireAll(v % 256)
			s.Server.WideCust.FireAll(v + 1)
			s.Server.Num.Fire(alice, v % 256)
			s.Server.PlainB.FireAll(`w{v}`)
		end
		hooks.WideCust = function(v)
			s.Server.PlainB.FireAll(`c{v}`)
		end
		local appendB = Stream.AppendB
		-- Count B records written by broadcastDirect. The general path wraps a scratch
		-- copy.
		local direct = 0
		Stream.AppendB = function(...)
			direct += 1
			return appendB(...)
		end
		local ok, fast, general, port = pcall(compare, server, function()
			return bs
		end, function()
			s.Server.Wide.FireAll(20)
		end)
		Stream.AppendB = appendB
		assert(ok, fast)
		expect(direct).toBe(5)
		expect(port).toBe(0)
		expect(#fast).toBe(5)
		expect(fast).toEqual(general)
		Harness.StepUntil(s, function()
			return Harness.Ready(s, carol)
		end, 600, "carol Ready")
		s.Step(3)
		local round = { "NumB:20", "PlainB:c21", "WideCust:21", "PlainB:w20", "Wide:20" }
		local expected = { "Wide:1", "WideCust:2", "NumB:3", "PlainB:p" }
		for _ = 1, 2 do
			table.move(round, 1, #round, #expected + 1, expected)
		end
		for _, player in { alice, bob, carol } do
			expect(seen[player]).toEqual(expected)
		end
		expect(unicast).toEqual({ "Num:9", "Num:20", "Num:20" })
		healthy(s)
	end)
end)

describe("user code that changes the send's own targets", function()
	local action: (() -> ())? = nil
	local bundle = Net.Define("IntegrationReentryFastTargets", {
		Small = Net.ToClient(
			t.Wrap(t.U8, function(v)
				local current = action
				action = nil
				if current ~= nil then
					current()
				end
				return v
			end, function(v)
				return v
			end),
			{ Broadcast = "Auto" }
		),
		Keyed = Net.ToClient(t.Struct({ id = t.U8, x = t.U8 }), { Delivery = "Latest", LatestKey = "id" }),
	})
	local paths = Internal.BundleRecord(bundle).ByPath
	afterEach(function()
		action = nil
	end)

	it("sends an Auto record to the player left after the first one leaves in its converter", function()
		local loop = track.Loopback(bundle, { Players = 2, Mode = "Integrity" })
		local rt = Harness.Server(loop)
		local first = next(rt.Sessions)
		local other = if loop.Players[1] == first then loop.Players[2] else loop.Players[1]
		local got = {}
		loop.As(other).Small.On(function(v)
			table.insert(got, v)
		end)
		loop.Server.Small.FireAll(1)
		loop.Step(3)
		expect(Runtime.Member(rt, paths.Small).FastAll).never.toBeNil()
		action = function()
			loop.RemovePlayer(first)
		end
		loop.Server.Small.FireAll(2)
		loop.Step(3)
		expect(got).toEqual({ 1, 2 })
	end)

	it("flushes a scoped Latest record when reading its key ran another flush", function()
		local loop = track.Loopback(bundle, { Mode = "Off", Players = 3 })
		loop.Step(4)
		local peer = loop.Players[1]
		local frames = Harness.CaptureS2C(loop, peer, "U")
		local heard = {}
		loop.As(peer).Keyed.On(function(v)
			table.insert(heard, v.x)
		end)
		local reads = 0
		local v = setmetatable({ x = 9 }, {
			__index = function(_, k)
				if k == "id" then
					reads += 1
					if reads == 2 then
						loop.ServerNet.Flush()
					end
					return 1
				end
				return nil
			end,
		})
		loop.Server.Keyed.FireList({ peer }, v)
		loop.ServerNet.Flush()
		local firstFrames = #frames
		loop.Server.Keyed.FireList({ peer }, { id = 1, x = 10 })
		loop.ServerNet.Flush()
		loop.Step(3)
		expect({ reads, firstFrames, heard }).toEqual({ 2, 1, { 9, 10 } })
	end)
end)
