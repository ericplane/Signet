--!nonstrict
-- Yielding game callbacks must leave receive and flush free to finish.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Core.CryptoLink).Frame
local Ids = require(Signet.Wire.Ids)
local Log = require(Signet.Features.Log)
local Use = require(Signet.Features.Use)
local Signal = require(Signet.Core.Signal)
local Zero = require(Signet.Codec.Zero)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local MockNet = Harness.MockNet
local t = Net.T

-- The selected server converter logs its call during parsing and then returns, throws
-- or yields.
local conv = { Target = "", Mode = "returns", Log = {} }
local function convert(name: string, v: any): any
	if conv.Target == name then
		table.insert(conv.Log, `{name} {v}`)
		if conv.Mode == "throws" then
			error(`{name} threw`, 0)
		elseif conv.Mode == "yields" then
			coroutine.yield()
			table.insert(conv.Log, `{name} went on`)
		end
	end
	return v
end

local Bundle = Net.Define("YieldingHandlers", {
	Ping = Net.ToServer(t.U8),
	Slow = Net.ToServer(t.U8, { RateLimit = { PerSecond = 5, Burst = 5 } }),
	Ranged = Net.ToServer(t.Int(0, 10)),
	Trap = Net.ToServer(t.U8),
	Guarded = Net.ToServer(t.U8),
	Hooked = Net.ToServer(t.U8),
	Box = Net.Value(t.U8),
	Note = Net.ToClient(t.U8),
	Bulk = Net.ToClient(t.Buffer(60000)),
	Ask = Net.Call(t.U8, t.U8),
	Pair = Net.ToServerArgs(function(_a: number, _b: number) end)(t.U8, t.U8),
	Wrapped = Net.ToServer(t.Wrap(t.U8, function(v)
		return v
	end, function(v)
		return convert("FromWire", v)
	end)),
	Custom = Net.ToServer(
		t.Custom({
			Id = "yielding-handlers",
			MinSize = 1,
			MaxSize = 1,
			Write = function(b, o, v)
				buffer.writeu8(b, o, v)
				return 1
			end,
			Read = function(b, o)
				return convert("Read", buffer.readu8(b, o)), 1
			end,
			Validate = function(v)
				return convert("Validate", v) ~= nil
			end,
		}),
		{ AllowCustom = true }
	),
})
local record = Internal.BundleRecord(Bundle)
local LISTENED = { "Ping", "Slow", "Ranged", "Guarded", "Hooked" }
local FRAMES = 600
local MODES = { Studio = true, live = false }
local mocks = {}
local sinks = {}

afterEach(function()
	for _, connection in sinks do
		connection:Disconnect()
	end
	table.clear(sinks)
	for _, mock in mocks do
		MockNet.Destroy(mock)
	end
	table.clear(mocks)
	if TestHost.IsLune then
		TestHost.Raw.Profile.Enable(false)
		TestHost.Raw.Profile.Clear()
	end
	Log.Reset()
end)

local function steps(mock, n: number)
	for _ = 1, n do
		MockNet.Step(mock)
		local errors = MockNet.TakeErrors(mock)
		if errors[1] ~= nil then
			error(errors[1], 0)
		end
	end
end

local function boot(mock, seams, realm: string, studio: boolean, config)
	local host = table.clone(seams.Host)
	host.IsStudio = studio
	local rt = Runtime.New({
		Realm = realm,
		Name = realm,
		Default = false,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = host,
	})
	Runtime.Register(rt, record)
	if config ~= nil then
		expect(Runtime.Configure(rt, config)).toBeNil()
	end
	local started = false
	MockNet.Spawn(mock, function()
		Runtime.Preload(rt, function()
			return rt.State == "Created"
		end)
		Runtime.Start(rt)
		started = true
	end)
	for _ = 1, FRAMES do
		if started then
			return rt
		end
		steps(mock, 1)
	end
	error(`{realm} did not start`, 0)
end

-- Join a player and wait for both sides to become ready.
local function join(w, studio: boolean)
	local player = MockNet.AddPlayer(w.Mock, { LoadDelay = 0 })
	local client = boot(w.Mock, MockNet.ClientSeams(w.Mock, player), "Client", studio)
	for _ = 1, FRAMES do
		if Runtime.IsReady(client, nil) and Runtime.IsReady(w.Server, player) then
			break
		end
		steps(w.Mock, 1)
	end
	expect(Runtime.IsReady(w.Server, player)).toBe(true)
	table.insert(w.Players, player)
	table.insert(w.Clients, client)
	table.insert(w.C, Internal.Faces.Build(client, record, "Client"))
	return player
end

-- Allow time after the clients become ready for the rate buckets to refill. Both runs
-- start at frame 240.
local START = 240
local function world(studio: boolean, count: number, config)
	local mock =
		MockNet.New({ Seed = 1, FakePlayers = Internal.FakePlayers, Blake3 = Internal.Platform.Roblox.Blake3() })
	table.insert(mocks, mock)
	local server = boot(mock, MockNet.ServerSeams(mock), "Server", studio, config)
	local w = {
		Mock = mock,
		Server = server,
		S = Internal.Faces.Build(server, record, "Server"),
		Players = {},
		Clients = {},
		C = {},
	}
	for _ = 1, count do
		join(w, studio)
	end
	-- Join times depend on machine speed. Allow at least 60 frames after the joins and
	-- start both worlds on the same frame for comparison.
	assert(server.Frame <= START - 60, "the joins took too long")
	steps(mock, START - server.Frame)
	return w
end

local function writeVar(b: buffer, c: number, v: number): number
	while v >= 128 do
		buffer.writeu8(b, c, v % 128 + 128)
		v //= 128
		c += 1
	end
	buffer.writeu8(b, c, v)
	return c + 1
end

-- Forge writes the salted ID and body without correcting out-of-range values.
local function rec(client, path: string, ...): string
	local member = record.ByPath[path]
	local body, len = Forge.Encode(Net, member.Schema, false, "C2S", ...)
	local id = Ids.Encode(client.Client.IdsC2S, Runtime.Member(client, member).GlobalC2S)
	local out = buffer.create(len + 5)
	local c = writeVar(out, 0, id)
	buffer.copy(out, c, body, 0, len)
	return buffer.readstring(out, 0, c + len)
end

-- Seal the next R frame with the client's keys so the server sees authenticated
-- traffic.
local function seal(client, payload: string): buffer
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	local b = buffer.fromstring(payload)
	return Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, b, 0, buffer.len(b))
end

local function fire(w, i: number, frame: buffer)
	MockNet.ClientSeams(w.Mock, w.Players[i]).Transport.FireServer("R", frame)
end

-- A skipped sequence number triggers an Info report for SeqGap while the frame opens,
-- before parsing.
local function seqGap(w, i: number)
	local client = w.Clients[i]
	seal(client, rec(client, "Ping", 1))
	fire(w, i, seal(client, rec(client, "Ping", 2) .. rec(client, "Ping", 3)))
end

-- Send 40 rate-limited events followed by a Ping. Once the burst and gap credit run
-- out, parsing reports RateBypass at Info severity.
local function rate(w, i: number, ping: number?)
	local client = w.Clients[i]
	local payload = {}
	for k = 1, 40 do
		table.insert(payload, rec(client, "Slow", k))
	end
	table.insert(payload, rec(client, "Ping", ping or 1))
	fire(w, i, seal(client, table.concat(payload)))
end

-- Put an out-of-range value before a Ping. Parsing reports a High Range violation and
-- logs a warning.
local function ranged(w, i: number)
	local client = w.Clients[i]
	fire(w, i, seal(client, rec(client, "Ranged", 200) .. rec(client, "Ping", 2)))
end

-- Opening a repeated frame reports a High Replay violation and logs a warning.
local function replay(w, i: number, times: number)
	local client = w.Clients[i]
	local a = seal(client, rec(client, "Ping", 1))
	fire(w, i, a)
	for _ = 1, times do
		fire(w, i, a)
	end
end

-- Put a decoy before a Ping. Parsing reports a Critical Decoy violation, quarantines
-- the player and logs an error.
local function decoy(w, i: number)
	expect(Runtime.MarkDecoy(w.Server, "YieldingHandlers.Trap")).toBeNil()
	local client = w.Clients[i]
	fire(w, i, seal(client, rec(client, "Trap", 1) .. rec(client, "Ping", 2)))
end

-- Simulate a long DataStore call or task.wait by letting only release resume the
-- callback.
local function holder(yields: boolean)
	local h = { Log = {}, Thread = nil :: thread? }
	local held = false
	function h.park(tag: string)
		table.insert(h.Log, tag)
		if yields and h.Thread == nil then
			h.Thread = coroutine.running()
			held = true
			repeat
				coroutine.yield()
			until not held
			table.insert(h.Log, `{tag} resumed`)
			return true
		end
		return false
	end
	function h.release()
		if held then
			held = false
			local ok, err = coroutine.resume(h.Thread :: thread)
			if not ok then
				error(err, 0)
			end
		end
	end
	return h
end

local function points(ps): number
	return ps.ScoreHigh + ps.ScoreLow
end

-- Release the parked callback only after the next frame arrives.
local function run(studio: boolean, yields: boolean, connect, send, options)
	local o = options or {}
	local w = world(studio, 1, o.Config)
	local h = holder(yields)
	for _, path in LISTENED do
		w.S[path].On(function(_, v)
			table.insert(h.Log, `{path} {v}`)
		end)
	end
	connect(w, h)
	local ps = w.Server.PlayerStates[w.Players[1]]
	send(w, 1)
	steps(w.Mock, 2)
	-- The gate returns the unused part of the frame's heap reservation.
	local heap = Buckets(ps).Heap.Tokens
	steps(w.Mock, 8)
	w.C[1].Ping.Fire(100)
	steps(w.Mock, 10)
	local before = table.clone(h.Log)
	if not o.Never then
		h.release()
	end
	steps(w.Mock, 10)
	if o.After then
		o.After(w)
		steps(w.Mock, 10)
	end
	for _, connection in sinks do
		-- Net.OnLog spans the VM, so disconnect before the next run logs anything.
		connection:Disconnect()
	end
	table.clear(sinks)
	return {
		Before = before,
		After = h.Log,
		Heap = heap,
		Malformed = w.Server.Stats.Security["DecodeFailures.Structural"] or 0,
		Strikes = table.clone(ps.Strikes),
		Points = points(ps),
	},
		w
end

-- Compare listener order with and without a yielding callback.
local function same(connect, send, options)
	local got, want = {}, {}
	for mode, studio in MODES do
		local returned = run(studio, false, connect, send, options)
		local yielded = run(studio, true, connect, send, options)
		got[mode] = yielded
		local resumed = table.clone(returned.After)
		for _, tag in (options or {}).Resumed or {} do
			table.insert(resumed, tag)
		end
		want[mode] = {
			Before = returned.After,
			After = resumed,
			Heap = returned.Heap,
			Malformed = 0,
			Strikes = returned.Strikes,
			Points = returned.Points,
		}
	end
	expect(got).toEqual(want)
	return got
end

-- Keep the first matching lines in log order up to the number of tags.
local function firstOf(log, tags)
	local out = {}
	for _, line in log do
		if #out < #tags and table.find(tags, line) then
			table.insert(out, line)
		end
	end
	return out
end

local function onViolation(w, h)
	w.Server.Signals.Violation:Connect(function(_, v)
		h.park(v.Kind)
	end)
end

-- Pause at the first VIOLATION record of the selected level.
local function sinkAt(level: string)
	return function(_, h)
		table.insert(
			sinks,
			Net.OnLog(function(r)
				if r.Code == "VIOLATION" and r.Level == level then
					h.park(`log {level}`)
				end
			end)
		)
	end
end

describe("a Net.Server.OnViolation handler that yields inside the server's receive", function()
	it("a sequence gap struck inside the open: frame A's events come before frame B's", function()
		same(onViolation, seqGap, { Resumed = { "SeqGap resumed" } })
	end)

	it("a rate refusal struck inside the parse: no record is lost and no Malformed strike", function()
		same(onViolation, rate, { Resumed = { "RateBypass resumed" } })
	end)

	it(
		"two players' frames around a suspended handler: each player's events, order and points are their own",
		function()
			local got, want = {}, {}
			for mode, studio in MODES do
				local out = {}
				for _, yields in { false, true } do
					local w = world(studio, 2)
					local h = holder(yields)
					local logs = {}
					for _, player in w.Players do
						logs[player] = {}
						for _, path in LISTENED do
							w.S[path].On(function(p, v)
								table.insert(logs[p], `{path} {v}`)
							end)
						end
					end
					w.Server.Signals.Violation:Connect(function(p, v)
						table.insert(logs[p], v.Kind)
						if p == w.Players[1] then
							h.park("parked")
						end
					end)
					rate(w, 1, 1)
					steps(w.Mock, 1)
					rate(w, 2, 2)
					steps(w.Mock, 5)
					w.C[1].Ping.Fire(100)
					w.C[2].Ping.Fire(200)
					steps(w.Mock, 10)
					h.release()
					steps(w.Mock, 10)
					local each = {}
					for i, player in w.Players do
						local ps = w.Server.PlayerStates[player]
						each[i] = { Log = logs[player], Strikes = table.clone(ps.Strikes), Points = points(ps) }
					end
					each.Malformed = w.Server.Stats.Security["DecodeFailures.Structural"] or 0
					out[yields] = each
				end
				got[mode] = out[true]
				want[mode] = out[false]
			end
			expect(got).toEqual(want)
			for i, pings in { { "Ping 1", "Ping 100" }, { "Ping 2", "Ping 200" } } do
				for _, ping in pings do
					expect(table.find(got.live[i].Log, ping)).never.toBeNil()
				end
			end
		end
	)
end)

describe("the suspended handler", function()
	it("resumed, it runs on with what it was given; a throw after the resume is reported once", function()
		local got = {}
		for mode, studio in MODES do
			local h = holder(true)
			local seen = {}
			local w = world(studio, 1)
			local player = w.Players[1]
			w.S.Ping.On(function(_, v)
				table.insert(h.Log, `Ping {v}`)
			end)
			local logs = Harness.Logs()
			table.insert(sinks, { Disconnect = logs.Stop })
			w.Server.Signals.Violation:Connect(function(p, v)
				if v.Kind ~= "RateBypass" then
					return
				end
				local copy = table.clone(v)
				if h.park(v.Kind) then
					seen.Same = p == player and table.isfrozen(v)
					seen.Equal = table.clone(v)
					seen.Copy = copy
					error("thrown after the resume", 0)
				end
			end)
			rate(w, 1)
			steps(w.Mock, 10)
			-- Allow another second for reports while the first handler waits.
			for _ = 1, 3 do
				steps(w.Mock, 60)
				rate(w, 1)
				steps(w.Mock, 2)
			end
			local before = table.clone(h.Log)
			h.release()
			steps(w.Mock, 5)
			local errors = 0
			for _, r in logs.Find("LISTENER_ERROR") do
				if string.find(r.Message, "thrown after the resume", 1, true) then
					errors += 1
				end
			end
			got[mode] = { Before = before, Same = seen.Same, Report = seen.Equal, Errors = errors }
			expect(seen.Equal).toEqual(seen.Copy)
		end
		local want = {
			Before = { "RateBypass", "Ping 1", "RateBypass", "Ping 1", "RateBypass", "Ping 1", "RateBypass", "Ping 1" },
			Same = true,
			Report = {
				Kind = "RateBypass",
				Severity = "Info",
				Event = "YieldingHandlers.Slow",
				Count = 1,
				Score = 0,
				Quarantined = false,
			},
			Errors = 1,
		}
		expect(got).toEqual({ Studio = want, live = want })
	end)

	it(
		"never resumed, it holds nothing of the library's: the heap is given back, the next frames are handled",
		function()
			local got, want = {}, {}
			for mode, studio in MODES do
				local returned = run(studio, false, onViolation, rate)
				local never = run(studio, true, onViolation, rate, {
					Never = true,
					After = function(w)
						w.C[1].Ping.Fire(101)
					end,
				})
				got[mode] = { never.After, never.Heap }
				local after = table.clone(returned.After)
				table.insert(after, "Ping 101")
				want[mode] = { after, returned.Heap }
			end
			expect(got).toEqual(want)
		end
	)
end)

describe("a Net.OnLog sink that yields inside the server's receive", function()
	it("a Warn record struck inside the open (Replay)", function()
		same(sinkAt("Warn"), function(w, i)
			replay(w, i, 1)
		end, { Resumed = { "log Warn resumed" } })
	end)

	it("an Error record struck inside the open (the fourth Replay quarantines)", function()
		same(sinkAt("Error"), function(w, i)
			replay(w, i, 4)
		end, { Resumed = { "log Error resumed" } })
	end)

	it("a Warn record struck inside the parse (Range)", function()
		same(sinkAt("Warn"), ranged, { Resumed = { "log Warn resumed" } })
	end)

	it("an Error record struck inside the parse (a decoy quarantines)", function()
		same(sinkAt("Error"), decoy, { Resumed = { "log Error resumed" } })
	end)
end)

describe("several callbacks, the first of which yields: the others run, in order, in the same call", function()
	it("Net.Server.OnViolation handlers", function()
		local got = same(function(w, h)
			for k = 1, 3 do
				w.Server.Signals.Violation:Connect(function(_, v)
					if k == 1 then
						h.park(`{v.Kind} 1`)
					else
						table.insert(h.Log, `{v.Kind} {k}`)
					end
				end)
			end
		end, seqGap, { Resumed = { "SeqGap 1 resumed" } })
		local order = { "SeqGap 1", "SeqGap 2", "SeqGap 3" }
		expect({ firstOf(got.Studio.Before, order), firstOf(got.live.Before, order) }).toEqual({ order, order })
	end)

	it("Net.OnLog sinks", function()
		local got = same(function(_, h)
			for k = 1, 3 do
				table.insert(
					sinks,
					Net.OnLog(function(r)
						if r.Code == "VIOLATION" then
							if k == 1 then
								h.park("sink 1")
							else
								table.insert(h.Log, `sink {k}`)
							end
						end
					end)
				)
			end
		end, ranged, { Resumed = { "sink 1 resumed" } })
		local order = { "sink 1", "sink 2", "sink 3" }
		expect({ firstOf(got.Studio.Before, order), firstOf(got.live.Before, order) }).toEqual({ order, order })
	end)

	it("a Value's observers on the client", function()
		local got, want = {}, {}
		for mode, studio in MODES do
			local out = {}
			for _, yields in { false, true } do
				local w = world(studio, 1)
				local h = holder(yields)
				for k = 1, 3 do
					w.C[1].Box.Observe(function(v)
						if k == 1 and v == 1 then
							h.park("observer 1 got 1")
						else
							table.insert(h.Log, `observer {k} got {v}`)
						end
					end)
				end
				w.S.Box.Set(1)
				steps(w.Mock, 5)
				w.S.Box.Set(2)
				steps(w.Mock, 5)
				out[yields] = table.clone(h.Log)
				h.release()
			end
			got[mode] = out[true]
			want[mode] = out[false]
		end
		expect(got).toEqual(want)
	end)
end)

describe("Studio's labels with Debug.ProfileDetail", function()
	itLune("a receive's labels close at its end although a handler it called is suspended", function()
		local got = {}
		for _, send in { seqGap, rate } do
			local w = world(true, 1, { Debug = { ProfileDetail = true } })
			local h = holder(true)
			onViolation(w, h)
			TestHost.Raw.Profile.Clear()
			TestHost.Raw.Profile.Enable(true)
			send(w, 1)
			steps(w.Mock, 5)
			local labels = TestHost.Raw.Profile.Labels()
			local open = 0
			for _, n in labels do
				open += n
			end
			open -= TestHost.Raw.Profile.Ends()
			table.insert(got, { h.Log[1], (labels["Signet:open"] or 0) > 0, open })
			h.release()
			TestHost.Raw.Profile.Enable(false)
		end
		expect(got).toEqual({ { "SeqGap", true, 0 }, { "RateBypass", true, 0 } })
	end)
end)

-- Mark the position of each LISTENER_ERROR in the frame by adding error to the run's
-- log.
local function errorAt(h)
	table.insert(
		sinks,
		Net.OnLog(function(r)
			if r.Code == "LISTENER_ERROR" then
				table.insert(h.Log, "error")
			end
		end)
	)
end

local function errorLines(logs)
	local out = {}
	for _, r in logs.Find("LISTENER_ERROR") do
		table.insert(out, string.match(r.Message, "^[^\n]*"))
	end
	return out
end

describe("a guard or an inbound Net.Use hook is a sealed call: a yield is its error, at the yield", function()
	it(
		"a guard: the event is refused and reported inside its frame; the frame's other records and the next frames are delivered",
		function()
			local got = {}
			for mode, studio in MODES do
				local logs
				local kinds = {}
				local result = run(studio, true, function(w, h)
					logs = Harness.Logs()
					table.insert(sinks, { Disconnect = logs.Stop })
					errorAt(h)
					w.Server.Signals.Violation:Connect(function(_, v)
						table.insert(kinds, v.Kind)
					end)
					w.S.Guarded.Guard(function(_, v)
						h.park(`guard {v}`)
						return true
					end)
				end, function(w, i)
					local client = w.Clients[i]
					fire(w, i, seal(client, rec(client, "Guarded", 1) .. rec(client, "Ping", 2)))
				end, {
					Never = true,
					After = function(w)
						w.C[1].Ping.Fire(101)
						w.C[1].Guarded.Fire(50)
					end,
				})
				got[mode] = { result.After, errorLines(logs), kinds }
			end
			local want = {
				{ "guard 1", "error", "Ping 2", "Ping 100", "Ping 101", "guard 50", "Guarded 50" },
				{
					"Signet: YieldingHandlers.Guarded guard error: the guard yielded; a guard must return without yielding: "
						.. "attempt to yield across metamethod/C-call boundary",
				},
				{ "Guard" },
			}
			expect(got).toEqual({ Studio = want, live = want })
		end
	)

	it("a tuple guard: the event is refused and reported; the next one is delivered", function()
		local got = {}
		for mode, studio in MODES do
			local w = world(studio, 1)
			local logs = Harness.Logs()
			local log = {}
			w.S.Pair.On(function(_, a, b)
				table.insert(log, `Pair {a} {b}`)
			end)
			w.S.Pair.Guard(function(_, a, b)
				table.insert(log, `guard {a} {b}`)
				if a == 1 then
					coroutine.yield()
				end
				return true
			end)
			w.C[1].Pair.Fire(1, 2)
			w.C[1].Pair.Fire(3, 4)
			steps(w.Mock, 10)
			logs.Stop()
			got[mode] = { log, errorLines(logs) }
		end
		local want = {
			{ "guard 1 2", "guard 3 4", "Pair 3 4" },
			{
				"Signet: YieldingHandlers.Pair guard error: the guard yielded; a guard must return without yielding: "
					.. "attempt to yield across metamethod/C-call boundary",
			},
		}
		expect(got).toEqual({ Studio = want, live = want })
	end)

	it("a call whose guard yields is answered Rejected; one it accepts is answered", function()
		local got = {}
		for mode, studio in MODES do
			local w = world(studio, 1)
			w.S.Ask.Handle(function(_, v)
				return v
			end)
			w.S.Ask.Guard(function(_, v)
				if v == 5 then
					coroutine.yield()
				end
				return true
			end)
			local answers = {}
			for _, v in { 5, 6 } do
				MockNet.Spawn(w.Mock, function()
					local r = w.C[1].Ask.Try(v)
					answers[v] = { Ok = r.Ok, Value = r.Value, Error = r.Error }
				end)
			end
			steps(w.Mock, 20)
			got[mode] = answers
		end
		local want = { [5] = { Ok = false, Error = "Rejected" }, [6] = { Ok = true, Value = 6 } }
		expect(got).toEqual({ Studio = want, live = want })
	end)

	it(
		"an inbound hook: reported inside its frame, its event goes on as after its throw; nothing waits, and Use runs on",
		function()
			local got = {}
			for mode, studio in MODES do
				local logs
				local contexts = {}
				local woken = {}
				local result, sim = run(studio, true, function(w, h)
					logs = Harness.Logs()
					table.insert(sinks, { Disconnect = logs.Stop })
					errorAt(h)
					Use.Add(w.Server, {
						Name = "Wait",
						Inbound = function(context, v)
							if context.Event == "YieldingHandlers.Hooked" then
								table.insert(contexts, context)
								h.park(`hook {v}`)
							end
							return true
						end,
						Outbound = function(context)
							if context.Event == "YieldingHandlers.Note" and h.Thread ~= nil then
								table.insert(woken, (coroutine.resume(h.Thread :: thread, "woken")))
							end
							return true
						end,
					})
					w.S.Ranged.On(function()
						-- A listener that yields outside a hook must leave the shared
						-- context intact.
						coroutine.yield()
					end)
				end, function(w, i)
					local client = w.Clients[i]
					fire(w, i, seal(client, rec(client, "Hooked", 1) .. rec(client, "Ping", 2)))
				end, {
					Never = true,
					After = function(w)
						w.S.Note.Fire(w.Players[1], 1)
						steps(w.Mock, 5)
						w.C[1].Ping.Fire(101)
						w.C[1].Hooked.Fire(50)
						steps(w.Mock, 5)
						w.C[1].Ranged.Fire(3)
						steps(w.Mock, 5)
						w.C[1].Hooked.Fire(51)
					end,
				})
				got[mode] = {
					result.After,
					errorLines(logs),
					#woken,
					contexts[1] == contexts[2] and contexts[2] == contexts[3],
					sim.Server.Use.Depth,
				}
			end
			local want = {
				{
					"hook 1",
					"error",
					"Hooked 1",
					"Ping 2",
					"Ping 100",
					"Ping 101",
					"hook 50",
					"Hooked 50",
					"Ranged 3",
					"hook 51",
					"Hooked 51",
				},
				{
					"Signet: Net.Use middleware 'Wait' failed on YieldingHandlers.Hooked (In): inbound hooks must not yield "
						.. "(they run inside the receive, before the guards): attempt to yield across metamethod/C-call boundary",
				},
				1,
				true,
				0,
			}
			expect(got).toEqual({ Studio = want, live = want })
		end
	)
end)

-- Put a target record between two Pings, followed by another frame, to expose
-- interrupted parsing.
local function parse(studio: boolean, path: string, target: string, mode: string)
	local w = world(studio, 1, if studio then { Debug = { ProfileDetail = true } } else nil)
	local log = {}
	for _, p in { "Ping", path } do
		w.S[p].On(function(_, v)
			table.insert(log, `{p} {v}`)
		end)
	end
	local ps = w.Server.PlayerStates[w.Players[1]]
	local client = w.Clients[1]
	if TestHost.IsLune then
		TestHost.Raw.Profile.Clear()
		TestHost.Raw.Profile.Enable(true)
	end
	conv.Target, conv.Mode, conv.Log = target, mode, log
	fire(w, 1, seal(client, rec(client, "Ping", 1) .. rec(client, path, 7) .. rec(client, "Ping", 2)))
	steps(w.Mock, 2)
	local heap = Buckets(ps).Heap.Tokens
	local open = 0
	if TestHost.IsLune then
		for _, n in TestHost.Raw.Profile.Labels() do
			open += n
		end
		open -= TestHost.Raw.Profile.Ends()
		TestHost.Raw.Profile.Enable(false)
	end
	steps(w.Mock, 8)
	w.C[1].Ping.Fire(100)
	steps(w.Mock, 10)
	conv.Target = ""
	return {
		Log = log,
		Heap = heap,
		Open = open,
		Malformed = w.Server.Stats.Security["DecodeFailures.Structural"] or 0,
		Strikes = table.clone(ps.Strikes),
		Points = points(ps),
	}
end

describe("t.Wrap's FromWire and t.Custom's Read and Validate are sealed calls while a frame is parsed", function()
	for _, case in
		{
			{ "FromWire", "Wrapped", { "FromWire 7", "Ping 1", "Ping 2", "Ping 100" } },
			{ "Read", "Custom", { "Read 7", "Ping 100" } },
			{ "Validate", "Custom", { "Validate 7", "Ping 1", "Ping 2", "Ping 100" } },
		}
	do
		local target, path, dropped = case[1], case[2], case[3]
		it(
			`{target} that yields drops what its throw drops; the frame's other records and the next frame are as then`,
			function()
				local got, want = {}, {}
				for mode, studio in MODES do
					got[mode] = parse(studio, path, target, "yields")
					want[mode] = parse(studio, path, target, "throws")
					-- FromWire failures have Info severity like Guard refusals.
					local kind = ({ Read = "Malformed", Validate = "Range" })[target]
					expect({ want[mode].Strikes, want[mode].Points }).toEqual(
						if kind ~= nil then { { [kind] = 1 }, 8 } else { {}, 0 }
					)
					want[mode].Strikes, want[mode].Points = {}, 0
				end
				expect(got).toEqual(want)
				expect({ got.Studio.Log, got.live.Log, got.Studio.Open }).toEqual({ dropped, dropped, 0 })
				local kept = parse(false, path, target, "returns").Log
				expect(table.find(kept, `{path} 7`)).never.toBeNil()
			end
		)
	end
end)

-- Player 2 gets a note every frame. Compare deliveries when a callback during the flush
-- waits and when it returns immediately.
local function flushRun(studio: boolean, yields: boolean, connect, trigger)
	local w = world(studio, 2, { Server = { BacklogSoft = 1000 } })
	local h = holder(yields)
	local notes = 0
	w.C[2].Note.On(function()
		notes += 1
	end)
	connect(w, h)
	trigger(w)
	for k = 1, 120 do
		w.S.Note.Fire(w.Players[2], k)
		steps(w.Mock, 1)
	end
	local held = { Log = table.clone(h.Log), Notes = notes }
	h.release()
	steps(w.Mock, 10)
	return held
end

local function flushSame(connect, trigger)
	local got, want = {}, {}
	for mode, studio in MODES do
		got[mode] = flushRun(studio, true, connect, trigger)
		want[mode] = flushRun(studio, false, connect, trigger)
		expect(#got[mode].Log > 0).toBe(true)
	end
	expect(got).toEqual(want)
end

describe("a handler called inside the server's flush that yields: the flush goes on", function()
	it("Net.Server.OnBacklog", function()
		flushSame(function(w, h)
			w.Server.Signals.Backlog:Connect(function()
				h.park("backlog")
			end)
		end, function(w)
			-- Four sends exceed player 1's allowance for a second and create a backlog.
			for _ = 1, 4 do
				w.S.Bulk.Fire(w.Players[1], buffer.create(50000))
			end
		end)
	end)

	it("Net.Server.OnViolation, a folded report the flush sends on", function()
		flushSame(function(w, h)
			local reports = 0
			w.Server.Signals.Violation:Connect(function()
				reports += 1
				if reports == 2 then
					h.park("second report")
				end
			end)
		end, function(w)
			ranged(w, 1)
			steps(w.Mock, 2)
			ranged(w, 1)
		end)
	end)

	it("Net.Server.OnReady, which the handshake's last step calls", function()
		local got, want = {}, {}
		for mode, studio in MODES do
			local out = {}
			for _, yields in { false, true } do
				local w = world(studio, 1)
				local h = holder(yields)
				local notes = 0
				w.C[1].Note.On(function()
					notes += 1
				end)
				w.Server.Signals.Ready:Connect(function()
					h.park("ready")
				end)
				local player2 = MockNet.AddPlayer(w.Mock, { LoadDelay = 0 })
				boot(w.Mock, MockNet.ClientSeams(w.Mock, player2), "Client", studio)
				for k = 1, 120 do
					w.S.Note.Fire(w.Players[1], k % 200)
					steps(w.Mock, 1)
				end
				out[yields] = { table.clone(h.Log), notes, Runtime.IsReady(w.Server, player2) }
				h.release()
			end
			got[mode] = out[true]
			want[mode] = out[false]
		end
		expect(got).toEqual(want)
	end)
end)

describe("Net.Stop with a Stopped handler that yields", function()
	it("Stop completes: the later handlers run and every handler is disconnected", function()
		local got = {}
		for mode, studio in MODES do
			local w = world(studio, 1)
			local h = holder(true)
			local second = false
			w.Server.Signals.Stopped:Connect(function()
				h.park("stopped")
			end)
			w.Server.Signals.Stopped:Connect(function()
				second = true
			end)
			local stop = coroutine.create(Runtime.Stop)
			coroutine.resume(stop, w.Server)
			got[mode] = { coroutine.status(stop), second, w.Server.Signals.Stopped:Count() }
			h.release()
		end
		expect(got).toEqual({ Studio = { "dead", true, 0 }, live = { "dead", true, 0 } })
	end)
end)

-- Neither host can force collection. Allocate until a fresh weak sentinel clears in
-- each of three cycles.
local function survivors(weak): { string }
	for _ = 1, 3 do
		local sentinel = setmetatable({}, { __mode = "k" })
		sentinel[{}] = true
		local spins = 0
		while next(sentinel) ~= nil do
			local _ = table.create(32)
			spins += 1
			assert(spins < 50000000, "a collection cycle did not end")
		end
	end
	local left = {}
	for _, tag in weak do
		table.insert(left, tag)
	end
	table.sort(left)
	return left
end

-- Run body on a separate coroutine that must end before this function returns.
local function apart(body: () -> ())
	local co = coroutine.create(body)
	local ok, err = coroutine.resume(co)
	assert(ok, err)
	assert(coroutine.status(co) == "dead", "the body yielded")
end

-- Both handlers log their number and tag. The first pauses on the tag "yields".
local function pair(h)
	local signal = Signal.New()
	local log = {}
	for k = 1, 2 do
		signal:Connect(function(tag)
			if k == 1 and tag == "yields" then
				h.park(tag)
			end
			table.insert(log, `{k} {tag}`)
		end)
	end
	return signal, log
end

describe("the runner thread", function()
	it(
		"is reused while handlers return, replaced after one yields, and a nested fire runs in a thread of its own",
		function()
			local signal = Signal.New()
			local inner = Signal.New()
			local threads = {}
			local h = holder(true)
			signal:Connect(function(tag)
				table.insert(threads, { tag, coroutine.running() })
				if tag == "yields" then
					h.park(tag)
				elseif tag == "nests" then
					inner:Fire("inner")
				end
			end)
			inner:Connect(function(tag)
				table.insert(threads, { tag, coroutine.running() })
			end)
			local caller = coroutine.create(function()
				for _, tag in { "a", "b", "yields", "c", "nests", "d" } do
					signal:Fire(tag)
				end
			end)
			coroutine.resume(caller)
			expect(coroutine.status(caller)).toBe("dead")
			local ran = {}
			for _, entry in threads do
				ran[entry[1]] = entry[2]
				expect(entry[2]).never.toBe(caller)
			end
			expect({
				#threads,
				ran.a == ran.b,
				ran.b == ran.yields,
				ran.c ~= ran.yields,
				ran.nests == ran.c,
				ran.inner ~= nil and ran.inner ~= ran.nests,
				ran.d == ran.nests,
				coroutine.status(ran.yields),
			}).toEqual({ 7, true, true, true, true, true, true, "suspended" })
			h.release()
			expect({ h.Log, coroutine.status(ran.yields) }).toEqual({ { "yields", "yields resumed" }, "dead" })
		end
	)

	it("a handler that yielded ends its thread when it returns; the next fire reaches every handler", function()
		local h = holder(true)
		local signal, log = pair(h)
		signal:Fire("yields")
		h.release()
		expect(coroutine.status(h.Thread :: thread)).toBe("dead")
		signal:Fire("after")
		expect(log).toEqual({ "2 yields", "1 yields", "1 after", "2 after" })
	end)

	it(
		"a stale resume or close of that thread disturbs nothing: the next fire reaches every handler with its own value",
		function()
			local got = {}
			for _, stale in { "resume", "close" } do
				local h = holder(true)
				local signal, log = pair(h)
				signal:Fire("yields")
				h.release()
				if stale == "resume" then
					coroutine.resume(h.Thread :: thread, "stale")
				else
					coroutine.close(h.Thread :: thread)
				end
				signal:Fire("after")
				got[stale] = log
			end
			local want = { "2 yields", "1 yields", "1 after", "2 after" }
			expect(got).toEqual({ resume = want, close = want })
		end
	)

	it("a report that throws leaves no runner behind that a later call could reach", function()
		Signal.Run(function()
			error("the callback threw", 0)
		end, function()
			error("the report threw", 0)
		end, nil, nil)
		local signal = Signal.New()
		local log = {}
		signal:Connect(function(v)
			table.insert(log, v)
		end)
		signal:Fire("next")
		expect(log).toEqual({ "next" })
	end)

	it("keeps nothing of the first call on a new runner once it returns", function()
		local h = holder(true)
		Signal.Run(function()
			h.park("holds the parked runner")
		end, function() end, nil, nil)
		local weak = setmetatable({}, { __mode = "k" })
		apart(function()
			local calls = 0
			-- Capture a variable so Luau cannot share one function across calls.
			local function counted()
				return function()
					calls += 1
				end
			end
			local args = { counted(), counted(), {}, {}, {} }
			for _, v in args do
				weak[v] = "the first call's arguments"
			end
			Signal.Run(table.unpack(args))
		end)
		expect(survivors(weak)).toEqual({})
		h.release()
	end)
end)

describe("sealed calls", function()
	it("VM rule: this host refuses a yield across a metamethod call (sealed calls do not hold without it)", function()
		local gate = setmetatable({}, {
			__index = function()
				coroutine.yield()
				return "went on"
			end,
		})
		local co = coroutine.create(function()
			return pcall(function()
				return gate.key
			end)
		end)
		local resumed, ok, err = coroutine.resume(co)
		expect({ resumed, ok, coroutine.status(co) }).toEqual({ true, false, "dead" })
		expect((string.find(tostring(err), "attempt to yield across", 1, true))).never.toBeNil()
	end)

	it("a yield is the callback's error, at the yield, in each form; Refusal puts the rule's words first", function()
		local function yields(...)
			coroutine.yield()
			return ...
		end
		local out
		apart(function()
			local list = { "x", 2, 3 }
			out = {
				{ Signal.Sealed1(yields, 1) },
				{ Signal.Sealed3(yields, 1, 2, 3) },
				{ Signal.SealedRead(yields, 1, 2, 3) },
				{ Signal.SealedList(yields, 1, list, 2, 3) },
				{ Signal.SealedList(yields, 1, list, 2, 3, function(err)
					return `handled: {err}`
				end) },
			}
		end)
		local refused = {}
		for _, r in out do
			table.insert(refused, { r[1], string.find(r[2], "attempt to yield across", 1, true) ~= nil })
		end
		expect(refused).toEqual(table.create(5, { false, true }))
		expect(string.sub(out[5][2], 1, 9)).toBe("handled: ")
		expect(Signal.Refusal(out[2][2], "the rule")).toBe(`the rule: {out[2][2]}`)
		expect(Signal.Refusal("thrown", "the rule")).toBe("thrown")
	end)

	it("the callback's own pcall around a yield gets the error and goes on; a thread it starts may yield", function()
		local ok, value
		apart(function()
			ok, value = Signal.Sealed1(function(v)
				local caught, err = pcall(coroutine.yield)
				local child = coroutine.create(function()
					coroutine.yield("child yielded")
				end)
				local _, first = coroutine.resume(child)
				return {
					v,
					caught,
					string.find(err, "attempt to yield across", 1, true) ~= nil,
					first,
					coroutine.status(child),
				}
			end, "went on")
		end)
		expect({ ok, value }).toEqual({ true, { "went on", false, true, "child yielded", "suspended" } })
	end)

	it("keeps nothing of a call once it returns, throws or yields", function()
		local weak = setmetatable({}, { __mode = "k" })
		apart(function()
			for _, behave in { "returns", "throws", "yields" } do
				local function f(...)
					if behave == "throws" then
						error("thrown", 0)
					elseif behave == "yields" then
						coroutine.yield()
					end
					return { ... }, {}
				end
				local args = {}
				for k = 1, 6 do
					args[k] = {}
					weak[args[k]] = behave
				end
				weak[f] = behave
				local results = {
					{ Signal.Sealed1(f, args[1]) },
					{ Signal.Sealed3(f, args[1], args[2], args[3]) },
					{ Signal.SealedRead(f, args[1], args[2], args[3]) },
					{ Signal.SealedList(f, args[1], { args[4], args[5], args[6] }, 1, 3) },
				}
				for _, r in results do
					for _, v in r do
						if type(v) == "table" then
							weak[v] = `{behave}, a result`
						end
					end
				end
			end
		end)
		expect(survivors(weak)).toEqual({})
	end)

	it("a nested sealed call keeps its own arguments and results", function()
		local function inner(a, b, c)
			return `inner {a}{b}{c}`, 2
		end
		local seen
		local outer = {
			Signal.Sealed3(function(a, b, c)
				seen = {
					{ Signal.Sealed3(inner, "x", "y", "z") },
					{ Signal.SealedRead(inner, "p", "q", "r") },
					{ Signal.SealedList(inner, "l", { "m", "n" }, 1, 2) },
				}
				return `{a}{b}{c}`
			end, "a", "b", "c"),
		}
		local read = {
			Signal.SealedRead(function()
				Signal.SealedRead(inner, 1, 2, 3)
				return "read", 9
			end, nil, nil, nil),
		}
		local threw = {
			Signal.SealedRead(function()
				Signal.SealedRead(inner, 1, 2, 3)
				error("thrown", 0)
			end, nil, nil, nil),
		}
		expect({ outer, seen, read, threw }).toEqual({
			{ true, "abc" },
			{ { true, "inner xyz" }, { true, "inner pqr", 2 }, { true, "inner lmn" } },
			{ true, "read", 9 },
			{ false, "thrown" },
		})
	end)

	it("Zero.Of: a t.Wrap whose FromWire yields has no zero value, and the call returns", function()
		local node = t.Wrap(t.U8, function(v)
			return v
		end, function(v)
			coroutine.yield()
			return v
		end)
		local co = coroutine.create(Zero.Of)
		local resumed, ok = coroutine.resume(co, node)
		expect({ resumed, ok, coroutine.status(co) }).toEqual({ true, false, "dead" })
	end)
end)
