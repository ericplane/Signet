--!nonstrict
-- Nested sends can fail or outlive the outer encode. Check their limits and completion
-- order and ensure diagnostics do not repeat callbacks.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Stream = require(Signet.Sched.Stream)
local Writer = require(Signet.Codec.Writer)
local Log = require(Signet.Features.Log)
local ServerSession = require(Signet.Session.Server)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local FAST = { PerSecond = 600, Burst = 1200 }
local NAME = "IntegrationReentryEdges"
local MAX = Stream.MaxNested

-- Each encoder calls hooks[tag] with the value when the game supplies a hook.
local hooks: { [string]: (any) -> () } = {}
local function run(tag: string, value: any)
	local fn = hooks[tag]
	if fn ~= nil then
		fn(value)
	end
end

local function wrap(tag: string, inner: any?): any
	return t.Wrap(inner or t.U16, function(value)
		run(tag, value)
		return value
	end, function(wire)
		return wire
	end)
end

local Bundle = Net.Define(NAME, {
	Outer = Net.ToClient(wrap("Outer")),
	OuterDrop = Net.ToClient(wrap("OuterDrop"), { OnInvalid = "Drop" }),
	Self = Net.ToClient(wrap("Self")),
	SelfDrop = Net.ToClient(wrap("SelfDrop"), { OnInvalid = "Drop" }),
	Big = Net.ToClient(wrap("Big", t.String(60000))),
	Plain = Net.ToClient(t.String(32)),
	Strict = Net.ToClient(t.U8),
	Box = Net.Value(wrap("Box")),
	Ask = Net.Call(wrap("Ask"), t.U8),
	Reply = Net.Call(t.None, wrap("Reply")),
	Up = Net.ToServer(wrap("Up"), { RateLimit = FAST }),
	PlainUp = Net.ToServer(t.String(32), { RateLimit = FAST }),
})

local track = Harness.Tracker()
local logs: any = nil
local generations: { [any]: { [any]: number } } = {}
afterEach(function()
	table.clear(hooks)
	if logs ~= nil then
		logs.Stop()
		logs = nil
	end
	table.clear(generations)
	track.Cleanup()
end)

local function sim(options: any?): any
	-- Simulations reuse player IDs, so clear the keys that suppress repeated logs.
	Log.Reset()
	if logs ~= nil then
		logs.Stop()
	end
	logs = Harness.Logs()
	local opts = options or {}
	opts.Mode = opts.Mode or "Integrity"
	local s = track.Loopback(Bundle, opts)
	local start = {}
	for _, player in s.Players do
		start[player] = if opts.Manual then nil else Harness.Session(s, player).Generation
	end
	generations[s] = start
	return s
end

-- Record arrivals in dispatch order as Name:value. Use Name:#length for long strings.
local function journal(faces: any, names: { string }, server: boolean?): { string }
	local seen = {}
	for _, name in names do
		faces[name].On(function(a, b)
			local value = if server then b else a
			if type(value) == "string" and #value > 40 then
				value = `#{#value}`
			end
			table.insert(seen, `{name}:{tostring(value)}`)
		end)
	end
	return seen
end

local function healthy(s: any)
	local failed = logs.Find("FLUSH_ERROR")
	expect(#failed == 0 and "" or tostring(failed[1].Message)).toBe("")
	local server = Harness.Security(Harness.Server(s))
	for _, player in s.Players do
		local generation = generations[s][player]
		if generation ~= nil then
			expect(Harness.Session(s, player).Generation).toBe(generation)
		end
		expect(#s.Violations(player)).toBe(0)
		local client = Harness.Security(Harness.Client(s, player))
		expect(client.DecodeFailures).toEqual({ Structural = 0, Budget = 0, Value = 0, Race = 0, Policy = 0 })
	end
	expect(server.DecodeFailures).toEqual({ Structural = 0, Budget = 0, Value = 0, Race = 0, Policy = 0 })
	expect(Stream.Depth()).toBe(0)
	expect(Stream.Encoding()).toBe(0)
end

local function contains(text: any, fragment: string): boolean
	return string.find(tostring(text), fragment, 1, true) ~= nil
end

describe("explain passes never send again", function()
	it("a nested send that raises out of the converter: the record sent before it goes out once", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Plain", "Strict" })
		local runs = 0
		hooks.Outer = function(v)
			runs += 1
			s.Server.Plain.Fire(alice, `first{v}`)
			s.Server.Strict.Fire(alice, 300)
		end
		local ok, err = pcall(s.Server.Outer.Fire, alice, 2)
		expect(ok).toBe(false)
		expect(runs).toBe(1)
		expect(contains(err, `{NAME}.Outer.Fire`)).toBe(true)
		expect(contains(err, `{NAME}.Strict.Fire`)).toBe(true)
		expect(contains(err, "t.U8")).toBe(true)
		-- Catch the nested error so the outer send and later sends can complete.
		hooks.Outer = function(v)
			expect((pcall(s.Server.Strict.Fire, alice, 300))).toBe(false)
			s.Server.Plain.Fire(alice, `after{v}`)
		end
		s.Server.Outer.Fire(alice, 3)
		s.Step(3)
		expect(seen).toEqual({ "Plain:first2", "Plain:after3", "Outer:3" })
		local stats = s.ServerNet.Stats().Definitions
		expect(stats[`{NAME}.Plain`].Sent).toBe(2)
		healthy(s)
	end)

	it('OnInvalid "Drop": diagnostics do not replay the converter', function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "OuterDrop", "Plain" })
		local runs = 0
		hooks.OuterDrop = function(v)
			runs += 1
			s.Server.Plain.Fire(alice, `n{v}`)
		end
		expect(s.Server.OuterDrop.Fire(alice, 70000)).toBeNil()
		expect(runs).toBe(1)
		s.Step(3)
		expect(seen).toEqual({ "Plain:n70000" })
		expect(s.ServerNet.Stats().Definitions[`{NAME}.Plain`].Sent).toBe(1)
		expect(#logs.Find("SEND_INVALID")).toBe(1)
		healthy(s)
	end)
end)

describe("explain passes of Values", function()
	it("does not format a thrown Value converter object with user code", function()
		local s = sim()
		local calls = 0
		hooks.Box = function()
			error(setmetatable({}, {
				__tostring = function()
					calls += 1
					return "unexpected callback"
				end,
			}))
		end
		local ok, err = pcall(s.Server.Box.Set, 1)
		expect(ok).toBe(false)
		expect(contains(err, "could not be encoded")).toBe(true)
		expect(calls).toBe(0)
		healthy(s)
	end)

	it("a failing Value Set whose converter Sets and fires: both side effects happen once", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Plain" })
		local runs, sets = 0, 0
		hooks.Box = function(v)
			runs += 1
			if v == 70000 then
				local ok = pcall(s.Server.Box.SetFor, alice, 7)
				if ok then
					sets += 1
				end
				s.Server.Plain.Fire(alice, `v{runs}`)
			end
		end
		local ok, err = pcall(s.Server.Box.SetFor, alice, 70000) -- exceeds U16 after conversion
		expect(ok).toBe(false)
		expect(contains(err, "could not be encoded")).toBe(true)
		expect(runs).toBe(2)
		expect(sets).toBe(1)
		hooks.Box = nil
		s.Step(3)
		expect(s.As(alice).Box.Get()).toBe(7)
		expect(seen).toEqual({ "Plain:v2" })
		healthy(s)
	end)
end)

describe("RPC encode diagnostics", function()
	it("does not replay request or reply converters or format thrown objects", function()
		local s = sim()
		local alice = s.Players[1]
		local requests, replies, formatted = 0, 0, 0
		hooks.Ask = function()
			requests += 1
			error(setmetatable({}, {
				__tostring = function()
					formatted += 1
					return "unexpected callback"
				end,
			}))
		end
		local ok, err = pcall(s.As(alice).Ask.Invoke, 1)
		expect(ok).toBe(false)
		expect(contains(err, "request could not be encoded")).toBe(true)
		hooks.Reply = function()
			replies += 1
		end
		s.Server.Reply.Handle(function()
			return 70000
		end)
		local result = s.Await(function()
			return s.As(alice).Reply.Try()
		end)
		expect(result.Error).toBe("HandlerError")
		expect(requests).toBe(1)
		expect(replies).toBe(1)
		expect(formatted).toBe(0)
		healthy(s)
	end)
end)

describe("nesting limits", function()
	it(`a converter that fires itself {MAX} deep: every level goes out, innermost first`, function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Self" })
		hooks.Self = function(v)
			if v < MAX then
				s.Server.Self.Fire(alice, v + 1)
			end
		end
		s.Server.Self.Fire(alice, 1)
		s.Step(3)
		local want = {}
		for v = MAX, 1, -1 do
			table.insert(want, `Self:{v}`)
		end
		expect(seen).toEqual(want)
		healthy(s)
	end)

	it('a converter that fires itself forever (Studio "Error"): one error naming the cause, quickly', function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Self", "Plain" })
		local runs = 0
		hooks.Self = function(v)
			runs += 1
			s.Server.Self.Fire(alice, v)
		end
		local started = os.clock()
		local ok, err = pcall(s.Server.Self.Fire, alice, 1)
		local elapsed = os.clock() - started
		hooks.Self = nil
		expect(ok).toBe(false)
		expect(contains(err, `sends nested more than {MAX} deep`)).toBe(true)
		expect(runs).toBe(MAX)
		expect(elapsed < 1).toBe(true)
		s.Server.Plain.Fire(alice, "after")
		s.Step(3)
		expect(seen).toEqual({ "Plain:after" })
		healthy(s)
	end)

	it('a converter that fires itself forever (OnInvalid "Drop"): the levels above the limit go out', function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "SelfDrop" })
		local runs = 0
		hooks.SelfDrop = function(v)
			runs += 1
			s.Server.SelfDrop.Fire(alice, v + 1)
		end
		expect(s.Server.SelfDrop.Fire(alice, 1)).toBeNil()
		expect(runs).toBe(MAX)
		s.Step(3)
		local want = {}
		for v = MAX, 1, -1 do
			table.insert(want, `SelfDrop:{v}`)
		end
		expect(seen).toEqual(want)
		local invalid = logs.Find("SEND_INVALID")
		expect(#invalid).toBe(1)
		expect(contains(invalid[1].Message, `sends nested more than {MAX} deep`)).toBe(true)
		expect(s.ServerNet.Stats().Definitions[`{NAME}.SelfDrop`].Dropped.Invalid).toBe(1)
		healthy(s)
	end)

	it("an outbound hook stops recursively sending at the configured limit", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Plain" })
		local runs = 0
		s.ServerNet.Use({
			Name = "IntegrationReentryEdgesLoop",
			Outbound = function(context, data)
				if context.Event == `{NAME}.Outer` then
					runs += 1
					s.Server.Outer.Fire(alice, data)
				end
				return true
			end,
		})
		local started = os.clock()
		s.Server.Outer.Fire(alice, 1)
		expect(os.clock() - started < 1).toBe(true)
		expect(runs).toBe(MAX)
		local failures = logs.Find("LISTENER_ERROR")
		expect(#failures).toBe(1)
		expect(contains(failures[1].Message, `nested more than {MAX} deep`)).toBe(true)
		s.Server.Plain.Fire(alice, "after")
		s.Step(3)
		expect(seen[#seen]).toBe("Plain:after")
		expect(#seen).toBe(runs + 1)
		healthy(s)
	end)

	it("a Value whose converter Sets itself stops at the configured limit and recovers", function()
		local s = sim()
		local alice = s.Players[1]
		local runs = 0
		hooks.Box = function(v)
			runs += 1
			s.Server.Box.SetFor(alice, v)
		end
		local started = os.clock()
		local ok, err = pcall(s.Server.Box.SetFor, alice, 1)
		expect(os.clock() - started < 1).toBe(true)
		expect(ok).toBe(false)
		expect(contains(err, `value Sets nested more than {MAX} deep`)).toBe(true)
		expect(runs).toBe(MAX)
		hooks.Box = nil
		s.Server.Box.SetFor(alice, 9)
		s.Step(3)
		expect(s.As(alice).Box.Get()).toBe(9)
		healthy(s)
	end)
end)

describe("Net.Flush from inside an encode", function()
	it("waits for the next Heartbeat: nothing is sent twice, completion order holds", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Plain" })
		s.Server.Plain.Fire(alice, "before")
		hooks.Outer = function(v)
			s.Server.Plain.Fire(alice, `n{v}`)
			s.ServerNet.Flush()
		end
		s.Server.Outer.Fire(alice, 1)
		hooks.Outer = function()
			s.ServerNet.Flush()
		end
		s.Server.Outer.Fire(alice, 2)
		hooks.Outer = nil
		s.ServerNet.Flush()
		s.Step(3)
		expect(seen).toEqual({ "Plain:before", "Plain:n1", "Outer:1", "Outer:2" })
		healthy(s)
	end)
end)

describe("yields (unsupported): an abandoned encode never corrupts a stream", function()
	local function spawnFire(s, face, player, value)
		local result = nil
		local thread = s.Spawn(function()
			result = table.pack(pcall(face.Fire, player, value))
		end)
		return thread, function()
			return result
		end
	end

	it("two encodes that yield and resume out of order (two players)", function()
		local s = sim({ Players = 2 })
		local alice, bob = s.Players[1], s.Players[2]
		local seenA = journal(s.As(alice), { "Outer", "Plain" })
		local seenB = journal(s.As(bob), { "Outer", "Plain" })
		hooks.Outer = function()
			coroutine.yield()
		end
		local first, firstResult = spawnFire(s, s.Server.Outer, alice, 1)
		local second, secondResult = spawnFire(s, s.Server.Outer, bob, 2)
		hooks.Outer = nil
		coroutine.resume(first)
		s.Server.Plain.Fire(bob, "w1")
		s.Server.Plain.Fire(bob, "w2")
		coroutine.resume(second)
		s.Server.Plain.Fire(bob, "w3")
		s.Step(3)
		expect(firstResult()[1]).toBe(true)
		expect(secondResult()[1]).toBe(false)
		expect(contains(secondResult()[2], "yielded inside its encode")).toBe(true)
		expect(seenA).toEqual({ "Outer:1" })
		expect(seenB).toEqual({ "Plain:w1", "Plain:w2", "Plain:w3" })
		healthy(s)
	end)

	it("a spawned send that yields in the side stream of an encode that then ends", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Self", "Plain" })
		local spawned, spawnedResult
		hooks.Self = function()
			coroutine.yield()
		end
		hooks.Outer = function(v)
			spawned, spawnedResult = spawnFire(s, s.Server.Self, alice, v + 100)
		end
		s.Server.Outer.Fire(alice, 1)
		hooks.Self = nil
		hooks.Outer = function(v)
			s.Server.Plain.Fire(alice, `x{v}`)
		end
		s.Server.Outer.Fire(alice, 2)
		hooks.Outer = nil
		coroutine.resume(spawned)
		s.Server.Plain.Fire(alice, "z")
		s.Step(3)
		expect(spawnedResult()[1]).toBe(false)
		expect(seen).toEqual({ "Outer:1", "Plain:x2", "Outer:2", "Plain:z" })
		healthy(s)
	end)

	it("resumed after a Heartbeat released it, it grows its buffer: the stream's buffer is left alone", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Big", "Plain" })
		hooks.Big = function()
			coroutine.yield() -- before writing the 5,000-byte string
		end
		local thread, result = spawnFire(s, s.Server.Big, alice, string.rep("x", 5000))
		hooks.Big = nil
		s.Step(1)
		for i = 1, 8 do
			s.Server.Plain.Fire(alice, `p{i}`)
		end
		local rel = Harness.Session(s, alice).Rel
		local buf = rel.Buf
		-- Writing the string makes Codec/Writer.Grow expand the buffer held by the
		-- encoder.
		coroutine.resume(thread)
		expect(rel.Buf == buf).toBe(true)
		expect(result()[1]).toBe(false)
		s.Step(3)
		expect(seen).toEqual({
			"Plain:p1",
			"Plain:p2",
			"Plain:p3",
			"Plain:p4",
			"Plain:p5",
			"Plain:p6",
			"Plain:p7",
			"Plain:p8",
		})
		healthy(s)
		-- Writer.Grow must use the buffer the encoder holds.
		local probe = Writer.NewStream(16)
		local held = probe.Buf
		local grown = Writer.Grow(probe, 64, 0, held)
		expect(probe.Buf == grown).toBe(true)
		local private = Writer.Grow(probe, 256, 0, held)
		expect(probe.Buf == grown).toBe(true)
		expect(buffer.len(private) >= 256).toBe(true)
	end)

	it("diagnostics do not invoke a converter that would yield on a second call", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Plain" })
		local runs = 0
		hooks.Outer = function()
			runs += 1
			if runs == 2 then
				coroutine.yield()
			end
		end
		local _, result = spawnFire(s, s.Server.Outer, alice, 70000)
		expect(runs).toBe(1)
		s.Server.Plain.Fire(alice, "m")
		s.Step(3)
		hooks.Outer = nil
		expect(result()[1]).toBe(false)
		expect(contains(result()[2], "could not be encoded")).toBe(true)
		expect(seen).toEqual({ "Plain:m" })
		healthy(s)
	end)

	it("REHELLO while an encode is open (a re-key): the encode is abandoned, the new session is clean", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Plain" })
		hooks.Outer = function()
			coroutine.yield()
		end
		local thread, result = spawnFire(s, s.Server.Outer, alice, 1)
		hooks.Outer = nil
		s.Server.Plain.Fire(alice, "a")
		local session = Harness.Session(s, alice)
		local generation = session.Generation
		ServerSession.Rehello(Harness.Server(s), session, 1)
		Harness.StepUntil(s, function()
			return Harness.Ready(s, alice) and Harness.Session(s, alice).Generation > generation
		end, 2000, "re-key")
		generations[s][alice] = Harness.Session(s, alice).Generation
		coroutine.resume(thread)
		expect(result()[1]).toBe(false)
		s.Server.Plain.Fire(alice, "b")
		s.Step(3)
		expect(seen[#seen]).toBe("Plain:b")
		expect(table.find(seen, "Outer:1")).toBeNil()
		expect(seen).toEqual({ "Plain:a", "Plain:b" })
		healthy(s)
	end)
end)

describe("queues and fragments", function()
	it("a player not ready yet: nested and outer records queue in completion order", function()
		local s = sim({ Manual = true })
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Plain" })
		hooks.Outer = function(v)
			s.Server.Plain.Fire(alice, `n{v}`)
		end
		s.Server.Outer.Fire(alice, 1)
		s.Server.Outer.Fire(alice, 2)
		hooks.Outer = nil
		Harness.StepUntil(s, function()
			return Harness.Ready(s, alice)
		end, 600, "ready")
		s.Step(3)
		expect(seen).toEqual({ "Plain:n1", "Outer:1", "Plain:n2", "Outer:2" })
	end)

	for _, mode in Harness.Modes do
		it(`a fragmented outer record with nested sends, one of them fragmented too (Mode {mode})`, function()
			local s = sim({ Mode = mode })
			local alice = s.Players[1]
			local seen = journal(s.As(alice), { "Big", "Plain" })
			hooks.Big = function(v)
				if #v == 50000 then
					s.Server.Plain.Fire(alice, `n{#v}`)
					s.Server.Big.Fire(alice, string.rep("ab", 10000))
				end
			end
			s.Server.Big.Fire(alice, string.rep("x", 50000))
			hooks.Big = nil
			s.Server.Big.Fire(alice, string.rep("y", 30000))
			Harness.StepUntil(s, function()
				return #seen >= 4
			end, 1200, "every record arrives")
			s.Step(3)
			expect(seen).toEqual({ "Plain:n50000", "Big:#20000", "Big:#50000", "Big:#30000" })
			healthy(s)
		end)
	end
end)
