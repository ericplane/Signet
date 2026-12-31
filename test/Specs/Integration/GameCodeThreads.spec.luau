--!nonstrict
-- Game callbacks can yield during delta setup or delivery without
-- suspending the engine thread.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Delta = require(Signet.Codec.Delta)
local Signal = require(Signet.Core.Signal)
local Hook = require(Signet.Debug.Hook)
local Writer = require(Signet.Codec.Writer)
local Reader = require(Signet.Codec.Reader)
local Const = require(Signet.Core.Const)
local Frames = require(Signet.Sched.Frames)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Runtime = Harness.Internal.Runtime
local t = Net.T

-- Converting this error to a string runs game code.
local function object(text: any)
	return setmetatable({}, {
		__tostring = function()
			if text == "throws" then
				error("tostring threw", 0)
			end
			return text
		end,
	})
end
local PLACEHOLDER = "(a table error that tostring could not format)"

-- With Watch set, ToWire records whether it can yield before Mode makes it return,
-- throw or yield.
local conv = { Mode = "returns", Watch = false, Fresh = false, Calls = {} }
local function toWire(v)
	if conv.Watch then
		table.insert(conv.Calls, coroutine.isyieldable())
		if conv.Mode == "throws" then
			error("ToWire threw", 0)
		elseif conv.Mode == "throws once" then
			conv.Mode = "returns"
			error("ToWire threw", 0)
		elseif conv.Mode == "yields" then
			coroutine.yield()
		elseif conv.Mode == "an object" then
			error(object("throws"), 0)
		end
	end
	return v
end
local Wrapped = t.Wrap(t.U8, toWire, function(v)
	return v
end)

-- The sender runs Validate at Fire. Set checks.Mode afterwards to affect only the
-- server's FromWire and Validate.
local checks = { Mode = "returns" }
local function check(v)
	local mode = checks.Mode
	if mode == "yields" then
		coroutine.yield()
	elseif mode == "throws" then
		error("bad value", 0)
	elseif mode == "mentions a yield" then
		error("not a yield: attempt to yield across metamethod/C-call boundary", 0)
	elseif mode == "returns false" then
		return false
	end
	return v
end

-- A client also runs Read at Fire. Enable Fail only when the value should
-- choose how Read fails.
local reads = { Fail = false }

local Bundle = Net.Define("GameCodeThreads", {
	Stats = Net.Value(t.Struct({ count = t.U8, tag = Wrapped }), { Delta = true }),
	Note = Net.ToClient(t.U8),
	Ping = Net.ToServer(t.U8),
	Guarded = Net.ToServer(t.U8),
	Converted = Net.ToServer(t.Wrap(t.U8, function(v)
		return v
	end, check)),
	Checked = Net.ToServer(
		t.Custom({
			Id = "game-code-checked",
			MinSize = 1,
			MaxSize = 1,
			Write = function(b, o, v)
				buffer.writeu8(b, o, v)
				return 1
			end,
			Read = function(b, o)
				return buffer.readu8(b, o), 1
			end,
			Validate = function(v)
				return check(v) == v
			end,
		}),
		{ AllowCustom = true }
	),
	Custom = Net.ToServer(
		t.Custom({
			Id = "game-code",
			MinSize = 1,
			MaxSize = 1,
			Write = function(b, o, v)
				buffer.writeu8(b, o, v)
				return 1
			end,
			Read = function(b, o)
				local v = buffer.readu8(b, o)
				if not reads.Fail then
					return v, 1
				elseif v == 1 then
					error("bad bytes", 0)
				elseif v == 2 then
					coroutine.yield()
				elseif v == 3 then
					error(object("throws"), 0)
				elseif v == 4 then
					error(string.rep("x", 500), 0)
				elseif v == 5 then
					error("not a yield: attempt to yield across metamethod/C-call boundary", 0)
				elseif v == 6 then
					-- Claiming more bytes than are available gives Malformed without a
					-- separate error.
					return v, 2
				end
				return v, 1
			end,
		}),
		{ AllowCustom = true }
	),
})
-- Even converting this error to a string raises an error.
local function raises()
	error(object("throws"), 0)
end
local Raising = Net.Define("GameCodeThreadsRaising", {
	Boom = Net.Call(t.U8, t.U8),
})
local Late = Net.Define("GameCodeThreadsLate", {
	Level = Net.Value(t.Struct({ tag = Wrapped }), { Delta = true, Default = { tag = 4 } }),
})
local Plain = Net.Define("GameCodeThreadsPlain", {
	Mark = Net.Value(Wrapped, { Default = 4 }),
})
local record = Harness.Internal.BundleRecord(Bundle)
local lateRecord = Harness.Internal.BundleRecord(Late)
local plainRecord = Harness.Internal.BundleRecord(Plain)

local track = Harness.Tracker()
local realRead = Delta.Read
local warnEnv = getfenv(Signal.New)
local realWarn = warnEnv.warn

-- A client in its own VM compiles a plan on the first record. Fresh reproduces that
-- setup and Watch covers the client applying the Delta.
Delta.Read = function(plan, rx, r, c, out, at)
	if conv.Fresh then
		conv.Fresh = false
		plan.Ready, plan.Zeros = false, nil
	end
	conv.Watch = true
	local status, nextC = realRead(plan, rx, r, c, out, at)
	conv.Watch = false
	return status, nextC
end

afterEach(function()
	conv.Mode, conv.Watch, conv.Fresh = "returns", false, false
	checks.Mode = "returns"
	reads.Fail = false
	table.clear(conv.Calls)
	warnEnv.warn = realWarn
	track.Cleanup()
end)

local MODES = { "returns", "yields", "throws" }

local function has(text: string, part: string): boolean
	return string.find(text, part, 1, true) ~= nil
end

-- Give the next client update a fresh plan with ToWire in the chosen mode.
local function fresh(mode: string)
	conv.Mode, conv.Fresh = mode, true
	table.clear(conv.Calls)
end

local function notes(face)
	local got = {}
	face.Note.On(function(v)
		table.insert(got, v)
	end)
	return got
end

describe("a delta value's plan compiled on the client inside its receive: ToWire is a sealed call", function()
	for _, mode in MODES do
		it(`a fresh client plan, ToWire {mode}: the value and the frame's next event arrive`, function()
			local sim = track.Loopback(Bundle)
			local alice = sim.Players[1]
			local got = notes(sim.As(alice))
			fresh(mode)
			sim.Server.Stats.Set({ count = 3, tag = 5 })
			sim.Server.Note.Fire(alice, 7)
			sim.Step(4)
			expect({ sim.As(alice).Stats.Get(), got, conv.Calls }).toEqual({ { count = 3, tag = 5 }, { 7 }, { false } })
		end)

		it(`a player joining late, ToWire {mode}: its keyframe installs the value`, function()
			local sim = track.Loopback(Bundle)
			sim.Server.Stats.Set({ count = 3, tag = 5 })
			sim.Step(4)
			fresh(mode)
			local bob = sim.AddPlayer()
			sim.Step(4)
			expect({ sim.As(bob).Stats.Get(), conv.Calls }).toEqual({ { count = 3, tag = 5 }, { false } })
		end)

		it(`a resync, ToWire {mode}: the keyframe that heals it installs the value`, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			sim.Server.Stats.Set({ count = 3, tag = 5 })
			sim.Step(2)
			Runtime.Member(client, record.ByPath.Stats).Value._DeltaRx.Held = 77
			sim.Server.Stats.Set({ count = 4, tag = 5 })
			Harness.StepUntil(sim, function()
				return Harness.Security(client).Resync.Sent == 1
			end, 10, "the RESYNC")
			fresh(mode)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice) and #conv.Calls > 0
			end, 600, "a keyframe")
			sim.Step(4)
			expect({ sim.As(alice).Stats.Get(), conv.Calls }).toEqual({ { count = 4, tag = 5 }, { false } })
		end)
	end

	-- Separate plans simulate two VMs so the receiver compiles its own plan on the
	-- first record.
	for _, mode in MODES do
		it(
			`two plans, the receiver's ToWire {mode}: a field off its zero is applied, one left at it refused`,
			function()
				local node = t.Struct({ count = t.U8, tag = Wrapped })
				local sender = Delta.Plan(node, "Sender")
				local scratch = Writer.NewStream()
				local reader = Reader.New()
				local out = {}
				for _, tag in { 5, 0 } do
					local img = Delta.Image(sender, { count = 3, tag = tag }, scratch)
					local enc = Delta.Encode(sender, nil, img)
					local bytes = buffer.create(enc.N + 1)
					buffer.copy(bytes, 1, enc.Buf, 0, enc.N)
					local receiver = Delta.Plan(node, "Receiver")
					conv.Mode = mode
					table.clear(conv.Calls)
					local co = coroutine.create(function()
						Reader.Reset(reader, bytes, 0, buffer.len(bytes), {}, 0, "S2C")
						local values = {}
						local status = Delta.Read(receiver, Delta.NewRx(), reader, 0, values, 1)
						return status, values[1]
					end)
					local _, status, value = coroutine.resume(co)
					table.insert(out, { coroutine.status(co), status, value, table.clone(conv.Calls) })
				end
				local refused = if mode == "returns"
					then { "dead", 0, { count = 3, tag = 0 }, { false } }
					else {
						"dead",
						Const.Status.Range,
						nil,
						{ false, false },
					}
				expect(out).toEqual({ { "dead", 0, { count = 3, tag = 5 }, { false } }, refused })
			end
		)
	end

	for _, mode in { "yields", "throws" } do
		it(`one receiver plan, ToWire {mode} twice, then returning: its keyframe at the zero is applied`, function()
			local node = t.Struct({ count = t.U8, tag = Wrapped })
			local sender = Delta.Plan(node, "Sender")
			local enc = Delta.Encode(sender, nil, Delta.Image(sender, { count = 3, tag = 0 }, Writer.NewStream()))
			local bytes = buffer.create(enc.N + 1)
			buffer.copy(bytes, 1, enc.Buf, 0, enc.N)
			local receiver = Delta.Plan(node, "Receiver")
			local reader = Reader.New()
			local out = {}
			for _, now in { mode, mode, "returns" } do
				conv.Mode = now
				local values = {}
				local co = coroutine.create(function()
					Reader.Reset(reader, bytes, 0, buffer.len(bytes), {}, 0, "S2C")
					return Delta.Read(receiver, Delta.NewRx(), reader, 0, values, 1)
				end)
				local _, status = coroutine.resume(co)
				table.insert(out, { coroutine.status(co), status, values[1] })
			end
			local range = Const.Status.Range
			expect({ out, #conv.Calls }).toEqual({
				{ { "dead", range, nil }, { "dead", range, nil }, { "dead", 0, { count = 3, tag = 0 } } },
				4,
			})
		end)
	end

	it("a late joiner, ToWire throwing once: its keyframe at the zero installs the value, no RESYNC", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local plan = record.ByPath.Stats.Delta
		-- Earlier cases share this plan. Reset it so the server encodes its own zero.
		plan.Ready, plan.Zeros = false, nil
		sim.Server.Stats.Set({ count = 3, tag = 0 })
		sim.Step(4)
		fresh("throws once")
		local bob = sim.AddPlayer()
		sim.Step(4)
		local resyncs = Harness.Security(Harness.Client(sim, bob)).Resync.Sent
		expect({ sim.As(bob).Stats.Get(), conv.Calls, resyncs }).toEqual({
			{ count = 3, tag = 0 },
			{ false, false },
			0,
		})
	end)
end)

describe("a server's delta value defined once it has started: its line is built at the define", function()
	it("ToWire runs on the definer's thread, sealed, and none runs in the flush", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		conv.Watch = true
		Runtime.Register(Harness.Server(sim), lateRecord)
		local atDefine = #conv.Calls
		Runtime.Register(Harness.Client(sim, alice), lateRecord)
		sim.Step(10)
		conv.Watch = false
		local face = Harness.Internal.Faces.Build(Harness.Client(sim, alice), lateRecord, "Client")
		expect({ face.Level.Get(), atDefine, conv.Calls }).toEqual({ { tag = 4 }, 2, { false, false } })
	end)

	for _, mode in { "yields", "throws", "an object" } do
		it(`ToWire {mode} imaging the default: the define raises, with the converter's error`, function()
			local sim = track.Loopback(Bundle)
			conv.Mode, conv.Watch = mode, true
			local ok, err = pcall(Runtime.Register, Harness.Server(sim), lateRecord)
			conv.Watch = false
			expect(ok).toBe(false)
			expect(has(err, "the default value failed to encode")).toBe(true)
			local words = if mode == "throws"
				then "ToWire threw"
				elseif mode == "an object" then "(a table error that tostring could not format)"
				else "a converter must return without yielding: attempt to yield across"
			expect(has(err, words)).toBe(true)
		end)
	end

	it("a value without Delta whose ToWire throws an object: the define raises, with a placeholder text", function()
		local sim = track.Loopback(Bundle)
		conv.Mode, conv.Watch = "an object", true
		local ok, err = pcall(Runtime.Register, Harness.Server(sim), plainRecord)
		conv.Watch = false
		expect(ok).toBe(false)
		expect(has(err, "(a table error that tostring could not format)")).toBe(true)
	end)
end)

describe("a game's error object turned into text", function()
	it("Signal.Text: a string as it is, a __tostring's text, and a placeholder when tostring fails", function()
		local yields = setmetatable({}, {
			__tostring = function()
				coroutine.yield()
				return "never"
			end,
		})
		local out
		local co = coroutine.create(function()
			out = {
				Signal.Text("plain"),
				Signal.Text(object("its text")),
				Signal.Text(object("throws")),
				Signal.Text(yields),
			}
		end)
		expect(coroutine.resume(co)).toBe(true)
		local placeholder = "(a table error that tostring could not format)"
		expect({ coroutine.status(co), out }).toEqual({
			"dead",
			{ "plain", "its text", placeholder, placeholder },
		})
	end)

	it("Signal.Text: a __tostring's number as text, and a placeholder when it returns an object", function()
		expect({ Signal.Text(object(5)), Signal.Text(object(object("its text"))) }).toEqual({ "5", PLACEHOLDER })
	end)

	for _, case in { { "throws", "(a table error that tostring could not format)" }, { "custom text", "custom text" } } do
		local kind, text = case[1], case[2]
		it(`a guard whose error's tostring {kind}: reported, and the frame's next event delivered`, function()
			local sim = track.Loopback(Bundle)
			local alice = sim.Players[1]
			local logs = Harness.Logs()
			local pings = {}
			sim.Server.Guarded.Guard(function()
				error(object(kind), 0)
			end)
			sim.Server.Ping.On(function(_, v)
				table.insert(pings, v)
			end)
			local client = sim.As(alice)
			client.Guarded.Fire(1)
			client.Ping.Fire(1)
			sim.Step(4)
			logs.Stop()
			local found = logs.Find("LISTENER_ERROR")
			expect({ pings, #found }).toEqual({ { 1 }, 1 })
			expect(has(found[1].Message, `guard error: {text}`)).toBe(true)
		end)
	end

	it("a signal handler whose error's tostring throws: its reporter gets a placeholder text", function()
		local got = nil
		local signal = Signal.New(function(err)
			got = err
		end)
		signal:Connect(function()
			error(object("throws"), 0)
		end)
		signal:Fire()
		expect(has(got, "(a table error that tostring could not format)")).toBe(true)
	end)

	it("Frames.Traceback, a flush's error handler: a placeholder text with the traceback", function()
		local text = Frames.Traceback(object("throws"))
		expect(string.sub(text, 1, #PLACEHOLDER + 1)).toBe(PLACEHOLDER .. "\n")
	end)

	it("a call handler's error: logged, and the caller answered HandlerError", function()
		local sim = track.Loopback(Raising)
		local logs = Harness.Logs()
		sim.Server.Boom.Handle(raises)
		local client = sim.As(sim.Players[1])
		local answer = sim.Await(function()
			return client.Boom.Try(1)
		end)
		logs.Stop()
		local found = logs.Find("HANDLER_ERROR")
		expect({ answer, #found }).toEqual({ { Ok = false, Error = "HandlerError" }, 1 })
		expect(has(found[1].Message, `Boom handler error: {PLACEHOLDER}`)).toBe(true)
	end)

	local RAISING_CUSTOM = t.Custom({ Id = "raising", MinSize = 1, MaxSize = 1, Write = raises, Read = raises })
	for i, case in
		{
			{ "t.Wrap's ToWire", t.Wrap(t.U8, raises, raises), "it raised: " },
			{ "t.Custom's Write", RAISING_CUSTOM, "Write raised: " },
		}
	do
		local what, schema, words = case[1], case[2], case[3]
		it(`a Value's default checked by {what}, which raises: the define's error has a placeholder`, function()
			local ok, err = pcall(Net.Define, `GameCodeThreadsDefault{i}`, {
				Mark = Net.Value(schema, { Default = 1 }),
			})
			expect(ok).toBe(false)
			expect(has(err, `({words}{PLACEHOLDER})`)).toBe(true)
		end)
	end

	it("Config.Server.PlayerPosition's error: logged, and the player is not near", function()
		local sim = track.Loopback(Bundle, { Config = { Server = { PlayerPosition = raises } } })
		local logs = Harness.Logs()
		local got = notes(sim.As(sim.Players[1]))
		sim.Server.Note.FireFilter(sim.ServerNet.Near(Vector3.zero, 10), 1)
		sim.Step(4)
		logs.Stop()
		local found = logs.Find("LISTENER_ERROR")
		expect({ got, #found }).toEqual({ {}, 1 })
		expect(has(found[1].Message, `PlayerPosition failed: {PLACEHOLDER}`)).toBe(true)
	end)

	it("a guard's own message that mentions a yield is not reported as one", function()
		local sim = track.Loopback(Bundle)
		local logs = Harness.Logs()
		sim.Server.Guarded.Guard(function()
			error("not a yield: attempt to yield across metamethod/C-call boundary", 0)
		end)
		sim.As(sim.Players[1]).Guarded.Fire(1)
		sim.Step(4)
		logs.Stop()
		local message = logs.Find("LISTENER_ERROR")[1].Message
		expect(has(message, "guard error: not a yield")).toBe(true)
	end)
end)

describe("the runner thread, kept by game code", function()
	it("resumed after its callback returned: it runs nothing, and the next fire reaches each handler", function()
		local signal = Signal.New()
		local log, kept = {}, nil
		signal:Connect(function(v)
			kept = kept or coroutine.running()
			table.insert(log, v)
		end)
		signal:Fire("first")
		local resumed = table.pack(coroutine.resume(kept, "stray", "values"))
		signal:Fire("second")
		expect({ log, resumed.n, resumed[1], coroutine.status(kept) }).toEqual({
			{ "first", "second" },
			1,
			true,
			"suspended",
		})
	end)

	it("closed after its callback returned: the next fire reaches each handler", function()
		local signal = Signal.New()
		local log, kept = {}, nil
		signal:Connect(function(v)
			kept = kept or coroutine.running()
			table.insert(log, v)
		end)
		signal:Fire("first")
		coroutine.close(kept)
		signal:Fire("second")
		signal:Fire("third")
		expect(log).toEqual({ "first", "second", "third" })
	end)

	it(
		"closed, then a handler that yields, then another fire: each call runs once, a resume reaches the yielded one",
		function()
			local signal = Signal.New()
			local log, kept, parked = {}, nil, nil
			signal:Connect(function(v)
				kept = kept or coroutine.running()
				table.insert(log, v .. ":start")
				if v == "second" then
					parked = coroutine.running()
					table.insert(log, "second:resumed:" .. tostring(coroutine.yield()))
				end
				table.insert(log, v .. ":end")
			end)
			signal:Fire("first")
			coroutine.close(kept)
			signal:Fire("second")
			signal:Fire("third")
			coroutine.resume(parked, "late")
			signal:Fire("fourth")
			expect(log).toEqual({
				"first:start",
				"first:end",
				"second:start",
				"third:start",
				"third:end",
				"second:resumed:late",
				"second:end",
				"fourth:start",
				"fourth:end",
			})
		end
	)

	it("a reporter that throws: warned of with the error it reported, and the next handler runs", function()
		local warned = {}
		warnEnv.warn = function(...)
			table.insert(warned, table.concat({ ... }, " "))
		end
		local signal = Signal.New(function()
			error("the reporter threw", 0)
		end)
		local after = {}
		signal:Connect(function()
			error("the handler threw", 0)
		end)
		signal:Connect(function()
			table.insert(after, "second")
		end)
		signal:Fire()
		signal:Fire()
		warnEnv.warn = realWarn
		expect(after).toEqual({ "second", "second" })
		expect(#warned).toBe(2)
		expect(has(warned[1], "the reporter threw")).toBe(true)
		expect(has(warned[1], "the handler threw")).toBe(true)
	end)
end)

describe("a t.Custom Read that fails on the server", function()
	for _, case in
		{
			{ 1, "a t.Custom Read raised: bad bytes" },
			{ 3, "a t.Custom Read raised: (a table error that tostring could not format)" },
			{ 4, "a t.Custom Read raised: xxxxxxxxxx" },
			{ 5, "a t.Custom Read raised: not a yield: attempt to yield across" },
		}
	do
		local value, reason = case[1], case[2]
		it(`value {value}: the Malformed strike and its log carry the Read's error`, function()
			local sim = track.Loopback(Bundle)
			local alice = sim.Players[1]
			local logs = Harness.Logs()
			sim.As(alice).Custom.Fire(value)
			reads.Fail = true
			sim.Step(4)
			logs.Stop()
			local report = sim.Violations(alice)[1]
			local line = logs.Find("VIOLATION")[1]
			expect({ report.Kind, report.Severity }).toEqual({ "Malformed", "High" })
			expect(string.sub(report.Reason, 1, #reason)).toBe(reason)
			expect(#report.Reason <= #"a t.Custom Read raised: " + 200).toBe(true)
			expect(has(line.Message, reason)).toBe(true)
		end)
	end

	it("a later Malformed strike that no Read's error caused carries no text of the earlier one", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local client = sim.As(alice)
		client.Custom.Fire(1)
		reads.Fail = true
		sim.Step(4)
		sim.Run(1.5) -- past the report's fold window
		reads.Fail = false
		client.Custom.Fire(6)
		reads.Fail = true
		sim.Step(4)
		local reports = sim.Violations(alice)
		expect({ #reports, reports[1].Reason, reports[2].Kind, reports[2].Reason }).toEqual({
			2,
			"a t.Custom Read raised: bad bytes",
			"Malformed",
			nil,
		})
	end)

	it("that yields: each frame is dropped without a strike, and the game's error logged once a second", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local logs = Harness.Logs()
		local pings = {}
		sim.Server.Ping.On(function(_, v)
			table.insert(pings, v)
		end)
		local client = sim.As(alice)
		for i = 1, 5 do
			reads.Fail = false
			client.Custom.Fire(2)
			client.Ping.Fire(i)
			reads.Fail = true
			sim.Step(4)
		end
		client.Ping.Fire(9)
		sim.Step(4)
		local first = #logs.Find("LISTENER_ERROR")
		sim.Run(1.5)
		reads.Fail = false
		client.Custom.Fire(2)
		reads.Fail = true
		sim.Step(4)
		logs.Stop()
		local lines = logs.Find("LISTENER_ERROR")
		expect({ pings, #sim.Violations(alice), sim.ServerNet.Server.Score(alice), #logs.Find("VIOLATION") }).toEqual({
			{ 9 },
			0,
			0,
			0,
		})
		expect({ first, #lines, lines[1].Player }).toEqual({ 1, 2, alice })
		expect(has(lines[1].Message, "a t.Custom Read yielded reading a frame from")).toBe(true)
	end)

	for _, case in
		{
			{ 1, "Read raised: bad bytes" },
			{ 2, "Read raised: it must not yield: attempt to yield across metamethod/C-call boundary" },
			{ 3, "Read raised: (a table error that tostring could not format)" },
			{ 5, "Read raised: not a yield: attempt to yield across metamethod/C-call boundary" },
			{ 6, "Read took 2 bytes where Write wrote 1" },
		}
	do
		local value, reason = case[1], case[2]
		it(`value {value}: a client's own send tries the Read first, and its Fire raises the reason`, function()
			local sim = track.Loopback(Bundle)
			local alice = sim.Players[1]
			local client = sim.As(alice)
			local got = {}
			sim.Server.Custom.On(function(_, v)
				table.insert(got, v)
			end)
			reads.Fail = true
			local ok, err = pcall(client.Custom.Fire, value)
			reads.Fail = false
			client.Custom.Fire(7)
			sim.Step(4)
			expect({ ok, err }).toEqual({
				false,
				`Signet: GameCodeThreads.Custom.Fire: the encode raised: t.Custom("game-code"): {reason}`,
			})
			expect({ got, #sim.Violations(alice) }).toEqual({ { 7 }, 0 })
		end)
	end
end)

describe("a t.Wrap FromWire or t.Custom Validate that fails on the server", function()
	-- Put the event between two Pings in one frame. Compare deliveries, reports and log
	-- lines for each server check mode.
	local function run(path: string, mode: string)
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local logs = Harness.Logs()
		local got = {}
		for _, name in { "Ping", path } do
			sim.Server[name].On(function(_, v)
				table.insert(got, `{name} {v}`)
			end)
		end
		local client = sim.As(alice)
		client.Ping.Fire(1)
		client[path].Fire(7)
		client.Ping.Fire(2)
		checks.Mode = mode
		sim.Step(4)
		checks.Mode = "returns"
		logs.Stop()
		local kinds = {}
		for _, v in sim.Violations(alice) do
			table.insert(kinds, `{v.Kind} {v.Severity}`)
		end
		return got, kinds, sim.ServerNet.Server.Score(alice), logs.Find("LISTENER_ERROR"), alice
	end

	for _, path in { "Converted", "Checked" } do
		it(`{path}: a yield drops the event without a strike, and the line names the event and the player`, function()
			local got, kinds, score, lines, alice = run(path, "yields")
			expect({ got, kinds, score, #lines }).toEqual({ { "Ping 1", "Ping 2" }, {}, 0, 1 })
			expect(lines[1].Player).toBe(alice)
			expect(
				has(
					lines[1].Message,
					`yielded reading GameCodeThreads.{path} from Player1 (1); the event was dropped without a strike`
				)
			).toBe(true)
		end)
	end

	for mode, message in { throws = "bad value", ["mentions a yield"] = "not a yield: " } do
		-- The sender runs the same Validate, so a normal client cannot send a value
		-- that fails it.
		it(`Checked: one that {mode} is struck Range, with no line`, function()
			local got, kinds, score, lines = run("Checked", mode)
			expect({ got, kinds, score, #lines }).toEqual({ { "Ping 1", "Ping 2" }, { "Range High" }, 8, 0 })
		end)

		it(`Converted: one that {mode} is reported as a failed Guard, and the line gives its message`, function()
			local got, kinds, score, lines, alice = run("Converted", mode)
			expect({ got, kinds, score, #lines }).toEqual({ { "Ping 1", "Ping 2" }, { "Guard Info" }, 0, 1 })
			expect(lines[1].Player).toBe(alice)
			expect(
				has(
					lines[1].Message,
					`GameCodeThreads.Converted from Player1 (1) was dropped: its t.Wrap FromWire raised: {message}`
				)
			).toBe(true)
		end)
	end

	it("Checked: a Validate that returns false is struck Range", function()
		local got, kinds, score = run("Checked", "returns false")
		expect({ got, kinds, score }).toEqual({ { "Ping 1", "Ping 2" }, { "Range High" }, 8 })
	end)

	it("a yield on every frame: no strike, one line a second", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local logs = Harness.Logs()
		local client = sim.As(alice)
		for i = 1, 5 do
			client.Converted.Fire(i)
			checks.Mode = "yields"
			sim.Step(2)
			checks.Mode = "returns"
		end
		local first = #logs.Find("LISTENER_ERROR")
		sim.Run(1.5)
		client.Checked.Fire(1)
		checks.Mode = "yields"
		sim.Step(2)
		checks.Mode = "returns"
		logs.Stop()
		expect({ first, #logs.Find("LISTENER_ERROR"), sim.ServerNet.Server.Score(alice) }).toEqual({ 1, 2, 0 })
	end)
end)

describe("a t.Wrap FromWire that yields reading a call's reply", function()
	local Yielding = t.Wrap(t.U8, function(v)
		return v
	end, check)
	local Replies = Net.Define("GameCodeReplies", {
		AskServer = Net.Call(t.U8, Yielding),
		AskClient = Net.CallClient(t.U8, Yielding),
	})

	for _, path in { "AskServer", "AskClient" } do
		it(`{path}: the call fails BadResponse once, no strike and no line, and the next call is answered`, function()
			local sim = track.Loopback(Replies, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local client = sim.As(alice)
			local toClient = path == "AskClient"
			if toClient then
				client[path].Handle(function(v)
					return v
				end)
			else
				sim.Server[path].Handle(function(_, v)
					return v
				end)
			end
			local function call(v: number)
				return if toClient then sim.Server[path].Try(alice, v) else client[path].Try(v)
			end
			local logs = Harness.Logs()
			local results = {}
			checks.Mode = "yields"
			sim.Spawn(function()
				table.insert(results, call(7))
			end)
			sim.Step(8)
			checks.Mode = "returns"
			logs.Stop()
			expect({ results, #sim.Violations(alice), #logs.Find("LISTENER_ERROR") }).toEqual({
				{ { Ok = false, Error = "BadResponse" } },
				0,
				0,
			})
			expect(sim.Await(function()
				return call(9)
			end)).toEqual({ Ok = true, Value = 9 })
			-- Run past Timeout to check that the waiter resumes only once.
			sim.Run(12)
			expect(#results).toBe(1)
		end)
	end
end)

describe("a debug tap subscriber", function()
	it("that yields on a received event: the frame's next events are delivered", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local parked = {}
		local disconnect = Hook.Subscribe(Harness.Server(sim), function(dir)
			if dir == "In" then
				table.insert(parked, coroutine.running())
				coroutine.yield()
			end
		end)
		local pings = {}
		sim.Server.Ping.On(function(_, v)
			table.insert(pings, v)
		end)
		local client = sim.As(alice)
		client.Ping.Fire(1)
		client.Ping.Fire(2)
		sim.Step(4)
		disconnect()
		expect({ pings, #parked }).toEqual({ { 1, 2 }, 2 })
	end)
end)
