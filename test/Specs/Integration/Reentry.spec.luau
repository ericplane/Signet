--!nonstrict
-- An encoder can call game code that sends another record on the same stream.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Stream = require(ReplicatedStorage.Packages.Signet.Sched.Stream)
local Log = require(ReplicatedStorage.Packages.Signet.Features.Log)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local FAST = { PerSecond = 600, Burst = 1200 }
local NAME = "IntegrationReentry"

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

-- Write both bytes before the hook so a nested send can expose an overwrite.
local function custom(tag: string): any
	return t.Custom({
		Id = NAME .. tag,
		MinSize = 2,
		MaxSize = 2,
		Write = function(b, offset, value)
			buffer.writeu16(b, offset, value)
			run(tag, value)
			return if value == 65535 then 3 else 2
		end,
		Read = function(b, offset)
			return buffer.readu16(b, offset), 2
		end,
	})
end

local Bundle = Net.Define(NAME, {
	Outer = Net.ToClient(wrap("Outer")), -- Auto sends unicast copies for 3 bytes
	Mid = Net.ToClient(wrap("Mid")),
	Custom = Net.ToClient(custom("Custom")),
	OuterU = Net.ToClient(wrap("OuterU"), { Delivery = "Unreliable" }),
	Chunked = Net.ToClient(t.Array(wrap("Chunked"), 64), { Delivery = "Unreliable", Chunk = true }),
	Wide = Net.ToClient(wrap("Wide"), { Broadcast = "Always" }),
	Pos = Net.ToClient(wrap("Pos"), { Delivery = "Latest" }),
	Parts = Net.ToClient(t.Array(wrap("Parts", t.Instance.BasePart), 4)),
	Spot = Net.ToClient(t.Instance.BasePart),
	Plain = Net.ToClient(t.String(32)),
	PlainU = Net.ToClient(t.String(32), { Delivery = "Unreliable" }),
	PlainB = Net.ToClient(t.String(32), { Broadcast = "Always" }),
	Up = Net.ToServer(wrap("Up"), { RateLimit = FAST }),
	UpCustom = Net.ToServer(custom("UpCustom"), { RateLimit = FAST, AllowCustom = true }),
	UpU = Net.ToServer(wrap("UpU"), { Delivery = "Unreliable", RateLimit = FAST }),
	PlainUp = Net.ToServer(t.String(32), { RateLimit = FAST }),
	PlainUpU = Net.ToServer(t.String(32), { Delivery = "Unreliable", RateLimit = FAST }),
	Ask = Net.Call(wrap("Ask"), t.U16, { RateLimit = FAST }),
	Answer = Net.Call(t.U16, wrap("Answer"), { RateLimit = FAST }),
	Park = Net.Call(t.U16, t.U16, { RateLimit = FAST }), -- handler waits for the game to resume it
	Pick = Net.CallClient(wrap("Pick"), t.U16),
	Box = Net.Value(wrap("Box")),
})

local track = Harness.Tracker()
local logs: any = nil
-- A failed flush can re-handshake the session. Record its initial generation to catch
-- that failure.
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
	logs = Harness.Logs()
	local opts = options or {}
	opts.Mode = opts.Mode or "Integrity"
	local s = track.Loopback(Bundle, opts)
	local start = {}
	for _, player in s.Players do
		start[player] = Harness.Session(s, player).Generation
	end
	generations[s] = start
	return s
end

-- Log arrivals as Name:value in dispatch order. Server listeners receive the player
-- before the value.
local function journal(faces: any, names: { string }, server: boolean?): { string }
	local seen = {}
	for _, name in names do
		faces[name].On(function(a, b)
			local value = if server then b else a
			if type(value) == "table" then
				local parts = {}
				for _, v in value do
					table.insert(parts, tostring(v))
				end
				value = table.concat(parts, ",")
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
		expect(Harness.Session(s, player).Generation).toBe(generations[s][player])
		expect(#s.Violations(player)).toBe(0)
		local client = Harness.Security(Harness.Client(s, player))
		expect(client.DecodeFailures).toEqual({ Structural = 0, Budget = 0, Value = 0, Race = 0, Policy = 0 })
	end
	expect(server.DecodeFailures).toEqual({ Structural = 0, Budget = 0, Value = 0, Race = 0, Policy = 0 })
	expect(Stream.Depth()).toBe(0)
end

describe("a nested send to the same player and lane during a direct encode", function()
	for _, mode in Harness.Modes do
		it(`server Fire (t.Wrap): both arrive, the nested one first (Mode {mode})`, function()
			local s = sim({ Mode = mode })
			local alice = s.Players[1]
			local seen = journal(s.As(alice), { "Outer", "Plain" })
			hooks.Outer = function(v)
				s.Server.Plain.Fire(alice, `n{v}`)
			end
			s.Server.Outer.Fire(alice, 7)
			s.Server.Outer.Fire(alice, 8)
			hooks.Outer = nil
			s.Server.Outer.Fire(alice, 9)
			s.Step(3)
			expect(seen).toEqual({ "Plain:n7", "Outer:7", "Plain:n8", "Outer:8", "Outer:9" })
			healthy(s)
		end)
	end

	it("server Fire (t.Custom writer): both arrive, the nested one first, the outer's bytes intact", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Custom", "Plain" })
		hooks.Custom = function(v)
			s.Server.Plain.Fire(alice, `c{v}`)
		end
		s.Server.Custom.Fire(alice, 0xBEEF)
		s.Server.Custom.Fire(alice, 513)
		s.Step(3)
		expect(seen).toEqual({ "Plain:c48879", "Custom:48879", "Plain:c513", "Custom:513" })
		healthy(s)
	end)

	it("client Fire (t.Wrap and t.Custom): both arrive at the server, the nested one first", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local seen = journal(s.Server, { "Up", "UpCustom", "PlainUp" }, true)
		hooks.Up = function(v)
			client.PlainUp.Fire(`u{v}`)
		end
		hooks.UpCustom = function(v)
			client.PlainUp.Fire(`c{v}`)
		end
		client.Up.Fire(3)
		client.UpCustom.Fire(4)
		client.Up.Fire(5)
		s.Step(3)
		expect(seen).toEqual({ "PlainUp:u3", "Up:3", "PlainUp:c4", "UpCustom:4", "PlainUp:u5", "Up:5" })
		healthy(s)
	end)

	it("unreliable Fire both ways (the datagram stream): both arrive intact", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local down = journal(client, { "OuterU", "PlainU", "Plain" })
		local up = journal(s.Server, { "UpU", "PlainUpU" }, true)
		hooks.OuterU = function(v)
			s.Server.PlainU.Fire(alice, `u{v}`)
			s.Server.Plain.Fire(alice, `r{v}`)
		end
		hooks.UpU = function(v)
			client.PlainUpU.Fire(`u{v}`)
		end
		s.Server.OuterU.Fire(alice, 1)
		client.UpU.Fire(2)
		s.Step(3)
		table.sort(down)
		table.sort(up)
		expect(down).toEqual({ "OuterU:1", "Plain:r1", "PlainU:u1" })
		expect(up).toEqual({ "PlainUpU:u2", "UpU:2" })
		healthy(s)
	end)

	it("Chunk = true (sendOne's direct case): every chunk and every nested record arrives", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Chunked", "PlainU" })
		hooks.Chunked = function(v)
			s.Server.PlainU.Fire(alice, `k{v}`)
		end
		s.Server.Chunked.Fire(alice, { 1, 2, 3 })
		s.Step(3)
		table.sort(seen)
		expect(seen).toEqual({ "Chunked:1,2,3", "PlainU:k1", "PlainU:k2", "PlainU:k3" })
		healthy(s)
	end)

	it("Instance refs stay with their records (the outer's refs taken before and after the nested send)", function()
		local s = sim()
		local alice = s.Players[1]
		local parts = {}
		for i = 1, 3 do
			local part = Instance.new("Part")
			part.Name = `ReentryPart{i}`
			part.Parent = workspace
			parts[i] = part
		end
		local got = {}
		s.As(alice).Parts.On(function(list)
			table.insert(got, { "Parts", list })
		end)
		s.As(alice).Spot.On(function(part)
			table.insert(got, { "Spot", part })
		end)
		hooks.Parts = function(part)
			if part == parts[2] then
				s.Server.Spot.Fire(alice, parts[3])
			end
		end
		s.Server.Parts.Fire(alice, { parts[1], parts[2], parts[1] })
		s.Step(3)
		expect(#got).toBe(2)
		expect(got[1][1]).toBe("Spot")
		expect(got[1][2]).toBe(parts[3])
		expect(got[2][1]).toBe("Parts")
		expect(got[2][2][1]).toBe(parts[1])
		expect(got[2][2][2]).toBe(parts[2])
		expect(got[2][2][3]).toBe(parts[1])
		healthy(s)
		for _, part in parts do
			part:Destroy()
		end
	end)

	it("counts each record's own bytes (Sent / BytesOut), not the stream's growth", function()
		local s = sim()
		local alice = s.Players[1]
		s.Server.Outer.Fire(alice, 1)
		s.Server.Plain.Fire(alice, "n1")
		local stats = s.ServerNet.Stats().Definitions
		local outerBytes, plainBytes = stats[`{NAME}.Outer`].BytesOut, stats[`{NAME}.Plain`].BytesOut
		expect(outerBytes).toBeGreaterThan(0)
		hooks.Outer = function(v)
			s.Server.Plain.Fire(alice, `n{v}`)
		end
		s.Server.Outer.Fire(alice, 1)
		s.Step(3)
		stats = s.ServerNet.Stats().Definitions
		expect(stats[`{NAME}.Outer`].Sent).toBe(2)
		expect(stats[`{NAME}.Outer`].BytesOut).toBe(2 * outerBytes)
		expect(stats[`{NAME}.Plain`].Sent).toBe(2)
		expect(stats[`{NAME}.Plain`].BytesOut).toBe(2 * plainBytes)
		healthy(s)
	end)
end)

describe("other entry points", function()
	it("SignetTest.Forge (Runtime.AppendRaw) inside an encode", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local down = journal(client, { "Outer", "Plain" })
		local up = journal(s.Server, { "Up", "PlainUp" }, true)
		hooks.Outer = function(v)
			s.Server.Plain.Fire(alice, `c{v}`)
		end
		hooks.Up = function(v)
			-- Forge appends a body to the same stream while Up is encoding.
			s.Forge(alice, "PlainUp", `f{v}`)
		end
		s.Server.Outer.Fire(alice, 4)
		client.Up.Fire(6)
		s.Step(3)
		expect(down).toEqual({ "Plain:c4", "Outer:4" })
		expect(up).toEqual({ "PlainUp:f6", "Up:6" })
		healthy(s)
	end)
end)

describe("nesting depth", function()
	it("depth 2 and 3 on one stream: records arrive in completion order (innermost first)", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Mid", "Plain" })
		hooks.Outer = function(v)
			s.Server.Mid.Fire(alice, v + 100)
		end
		hooks.Mid = function(v)
			s.Server.Plain.Fire(alice, `p{v}`)
		end
		s.Server.Outer.Fire(alice, 1)
		s.Server.Mid.Fire(alice, 5)
		s.Step(3)
		expect(seen).toEqual({ "Plain:p101", "Mid:101", "Outer:1", "Plain:p5", "Mid:5" })
		healthy(s)
	end)

	it("depth 3 on the client", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local seen = journal(s.Server, { "Up", "UpCustom", "PlainUp" }, true)
		hooks.Up = function(v)
			client.UpCustom.Fire(v + 1)
		end
		hooks.UpCustom = function(v)
			client.PlainUp.Fire(`p{v}`)
		end
		client.Up.Fire(10)
		s.Step(3)
		expect(seen).toEqual({ "PlainUp:p11", "UpCustom:11", "Up:10" })
		healthy(s)
	end)

	it("a nested send to another player whose own nested send targets the outer's stream", function()
		local s = sim({ Players = 2 })
		local alice, bob = s.Players[1], s.Players[2]
		local seenA = journal(s.As(alice), { "Outer", "Mid", "Plain" })
		local seenB = journal(s.As(bob), { "Outer", "Mid", "Plain" })
		hooks.Outer = function(v)
			s.Server.Mid.Fire(bob, v)
		end
		hooks.Mid = function(v)
			s.Server.Plain.Fire(alice, `a{v}`)
			s.Server.Plain.Fire(bob, `b{v}`)
		end
		s.Server.Outer.Fire(alice, 4)
		s.Step(3)
		expect(seenA).toEqual({ "Plain:a4", "Outer:4" })
		expect(seenB).toEqual({ "Plain:b4", "Mid:4" })
		healthy(s)
	end)

	it("nested sends to another player or another lane keep working", function()
		local s = sim({ Players = 2 })
		local alice, bob = s.Players[1], s.Players[2]
		local seenA = journal(s.As(alice), { "Outer", "Plain", "PlainU" })
		local seenB = journal(s.As(bob), { "Plain" })
		hooks.Outer = function(v)
			s.Server.Plain.Fire(bob, `b{v}`)
			s.Server.PlainU.Fire(alice, `u{v}`)
		end
		s.Server.Outer.Fire(alice, 6)
		s.Step(3)
		table.sort(seenA)
		expect(seenA).toEqual({ "Outer:6", "PlainU:u6" })
		expect(seenB).toEqual({ "Plain:b6" })
		healthy(s)
	end)
end)

describe("fan-out verbs", function()
	it("nested FireList / FireAll / FireExcept / FireGroup copies into the stream being encoded", function()
		local s = sim({ Players = 2 })
		local alice, bob = s.Players[1], s.Players[2]
		local seenA = journal(s.As(alice), { "Outer", "Plain", "PlainB" })
		local seenB = journal(s.As(bob), { "Outer", "Plain", "PlainB" })
		local group = s.ServerNet.Group("IntegrationReentryTeam")
		group:Add(alice)
		hooks.Outer = function(v)
			s.Server.Plain.FireList({ alice, bob }, `list{v}`)
			s.Server.Plain.FireAll(`all{v}`) -- t.String(32) fits the 256-byte unicast limit
			s.Server.Plain.FireExcept(bob, `except{v}`)
			s.Server.Plain.FireGroup(group, `group{v}`)
			s.Server.PlainB.FireAll(`b{v}`)
		end
		s.Server.Outer.Fire(alice, 2)
		s.Step(3)
		expect(seenA).toEqual({
			"Plain:list2",
			"Plain:all2",
			"Plain:except2",
			"Plain:group2",
			"Outer:2",
			"PlainB:b2",
		})
		expect(seenB).toEqual({ "Plain:list2", "Plain:all2", "PlainB:b2" })
		healthy(s)
	end)

	it("outer FireAll (unicast copies and the B lane) and FireList with nested Fires", function()
		local s = sim({ Players = 2 })
		local alice, bob = s.Players[1], s.Players[2]
		local seenA = journal(s.As(alice), { "Outer", "Wide", "Plain", "PlainB" })
		local seenB = journal(s.As(bob), { "Outer", "Wide", "Plain", "PlainB" })
		hooks.Outer = function(v)
			s.Server.Plain.Fire(alice, `o{v}`)
		end
		hooks.Wide = function(v)
			s.Server.PlainB.FireAll(`w{v}`)
		end
		s.Server.Outer.FireAll(1)
		s.Server.Outer.FireList({ alice, bob }, 2)
		s.Server.Wide.FireAll(3)
		s.Step(3)
		local unicastA, broadcastA = {}, {}
		for _, entry in seenA do
			local broadcast = string.sub(entry, 1, 4) == "Wide" or string.sub(entry, 1, 6) == "PlainB"
			table.insert(if broadcast then broadcastA else unicastA, entry)
		end
		expect(unicastA).toEqual({ "Plain:o1", "Outer:1", "Plain:o2", "Outer:2" })
		expect(broadcastA).toEqual({ "PlainB:w3", "Wide:3" })
		table.sort(seenB)
		expect(seenB).toEqual({ "Outer:1", "Outer:2", "PlainB:w3", "Wide:3" })
		healthy(s)
	end)
end)

describe("calls", function()
	it("Invoke and Try requests (client): a nested Fire from the request encode goes first", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local seen = {}
		s.Server.PlainUp.On(function(_, v)
			table.insert(seen, `PlainUp:{v}`)
		end)
		s.Server.Ask.Handle(function(_, v)
			table.insert(seen, `Ask:{v}`)
			return v + 1
		end)
		hooks.Ask = function(v)
			client.PlainUp.Fire(`a{v}`)
		end
		expect(s.Await(function()
			return client.Ask.Invoke(7)
		end)).toBe(8)
		expect(s.Await(function()
			return client.Ask.Try(9)
		end)).toEqual({ Ok = true, Value = 10 })
		expect(seen).toEqual({ "PlainUp:a7", "Ask:7", "PlainUp:a9", "Ask:9" })
		healthy(s)
	end)

	it("Invoke requests (server, CallClient): a nested Fire from the request encode goes first", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Plain" })
		s.As(alice).Pick.Handle(function(v)
			table.insert(seen, `Pick:{v}`)
			return v * 2
		end)
		hooks.Pick = function(v)
			s.Server.Plain.Fire(alice, `p{v}`)
		end
		expect(s.Await(function()
			return s.Server.Pick.Invoke(alice, 21)
		end)).toBe(42)
		expect(seen).toEqual({ "Plain:p21", "Pick:21" })
		healthy(s)
	end)

	it("a request sent from inside an encode into the same stream (Invoke both ways)", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local down = journal(client, { "Outer" })
		client.Pick.Handle(function(v)
			table.insert(down, `Pick:{v}`)
			return v + 1
		end)
		local up = journal(s.Server, { "Up" }, true)
		s.Server.Ask.Handle(function(_, v)
			table.insert(up, `Ask:{v}`)
			return v + 2
		end)
		local results = {}
		hooks.Outer = function(v)
			-- The call runs up to its first yield inside the outer encode.
			s.Spawn(function()
				results.Pick = s.Server.Pick.Invoke(alice, v + 10)
			end)
		end
		hooks.Up = function(v)
			s.Spawn(function()
				results.Ask = client.Ask.Invoke(v + 20)
			end)
		end
		s.Server.Outer.Fire(alice, 1)
		client.Up.Fire(2)
		Harness.StepUntil(s, function()
			return results.Pick ~= nil and results.Ask ~= nil
		end, 120, "both calls settle")
		expect(results).toEqual({ Pick = 12, Ask = 24 })
		expect(down).toEqual({ "Pick:11", "Outer:1" })
		expect(up).toEqual({ "Ask:22", "Up:2" })
		healthy(s)
	end)

	it("an RPC reply whose encode fires: the nested record arrives before the reply settles", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local settled = false
		local seen = {}
		client.Plain.On(function(v)
			table.insert(seen, { v, settled })
		end)
		s.Server.Answer.Handle(function(_, v)
			return v * 3
		end)
		hooks.Answer = function(v)
			s.Server.Plain.Fire(alice, `r{v}`)
		end
		local result = s.Await(function()
			local value = client.Answer.Invoke(5)
			settled = true
			return value
		end)
		expect(result).toBe(15)
		expect(seen).toEqual({ { "r15", false } })
		healthy(s)
	end)

	it("a handler resumed from inside an encode into the caller's stream replies through it", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local parked: thread? = nil
		s.Server.Park.Handle(function(_, v)
			parked = coroutine.running()
			coroutine.yield()
			return v + 1
		end)
		local seen = journal(client, { "Outer" })
		local result = nil
		s.Spawn(function()
			result = client.Park.Invoke(40)
		end)
		Harness.StepUntil(s, function()
			return parked ~= nil
		end, 60, "the handler parks")
		hooks.Outer = function()
			local thread = parked
			parked = nil
			if thread ~= nil then
				-- Resuming the handler writes RPC_RES in the middle of the outer
				-- encode.
				coroutine.resume(thread)
			end
		end
		s.Server.Outer.Fire(alice, 3)
		Harness.StepUntil(s, function()
			return result ~= nil
		end, 60, "the reply settles")
		s.Step(2)
		expect(result).toBe(41)
		expect(seen).toEqual({ "Outer:3" })
		healthy(s)
	end)
end)

describe("values and latest slots", function()
	it("Net.Value Set / SetFor with nested Fires and a nested Set of the same value (the outer wins)", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local seen = journal(client, { "Plain" })
		hooks.Box = function(v)
			s.Server.Plain.Fire(alice, `v{v}`)
			if v == 5 then
				s.Server.Box.Set(50)
			end
		end
		s.Server.Box.Set(5)
		s.Step(3)
		expect(s.Server.Box.Get()).toBe(5)
		expect(client.Box.Get()).toBe(5)
		s.Server.Box.SetFor(alice, 6)
		s.Step(3)
		expect(client.Box.Get()).toBe(6)
		expect(seen).toEqual({ "Plain:v5", "Plain:v50", "Plain:v6" })
		-- Set a value while a direct Fire is encoding.
		hooks.Box = nil
		hooks.Outer = function(v)
			s.Server.Box.SetFor(alice, v)
		end
		s.Server.Outer.Fire(alice, 77)
		s.Step(3)
		expect(client.Box.Get()).toBe(77)
		healthy(s)
	end)

	it("Latest: a nested Fire of the same slot is replaced by the outer one; other nested records arrive", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Pos", "PlainU" })
		hooks.Pos = function(v)
			s.Server.PlainU.Fire(alice, `l{v}`)
			if v == 1 then
				s.Server.Pos.Fire(alice, 100)
			end
		end
		s.Server.Pos.Fire(alice, 1)
		s.Step(3)
		table.sort(seen)
		expect(seen).toEqual({ "PlainU:l1", "PlainU:l100", "Pos:1" })
		-- Queue a Latest record while a direct send is encoding into the datagram
		-- stream.
		hooks.Pos = nil
		hooks.OuterU = function(v)
			s.Server.Pos.Fire(alice, v)
		end
		s.Server.OuterU.Fire(alice, 9)
		s.Step(3)
		expect(seen[#seen] == "Pos:9" or seen[#seen - 1] == "Pos:9").toBe(true)
		healthy(s)
	end)
end)

describe("the outer send fails or is vetoed after its nested send", function()
	it("t.Wrap value out of range, a throwing converter and a t.Custom bad length: the nested record alone", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Custom", "Plain" })
		-- Explaining a failure runs the converters again, so fire only once per value.
		local fired = {}
		local function once(v)
			if not fired[v] then
				fired[v] = true
				s.Server.Plain.Fire(alice, `f{v}`)
			end
		end
		hooks.Outer = function(v)
			once(v)
			if v == 70001 then
				error("converter failed")
			end
		end
		hooks.Custom = once
		local ok1, err1 = pcall(s.Server.Outer.Fire, alice, 70000) -- exceeds U16 after conversion
		local ok2, err2 = pcall(s.Server.Outer.Fire, alice, 70001)
		-- The custom writer reports 3 bytes after its nested send.
		local ok3, err3 = pcall(s.Server.Custom.Fire, alice, 65535)
		expect(ok1).toBe(false)
		expect(ok2).toBe(false)
		expect(ok3).toBe(false)
		expect((string.find(tostring(err1), `{NAME}.Outer.Fire`, 1, true))).never.toBeNil()
		expect((string.find(tostring(err2), `{NAME}.Outer.Fire`, 1, true))).never.toBeNil()
		expect((string.find(tostring(err3), `{NAME}.Custom.Fire`, 1, true))).never.toBeNil()
		table.clear(hooks)
		s.Server.Outer.Fire(alice, 2)
		s.Server.Custom.Fire(alice, 3)
		s.Step(3)
		expect(seen).toEqual({ "Plain:f70000", "Plain:f70001", "Plain:f65535", "Outer:2", "Custom:3" })
		local stats = s.ServerNet.Stats().Definitions
		expect(stats[`{NAME}.Outer`].Sent).toBe(1)
		expect(stats[`{NAME}.Custom`].Sent).toBe(1)
		expect(stats[`{NAME}.Plain`].Sent).toBe(3)
		healthy(s)
	end)

	it("the client's outer encode fails after its nested send", function()
		local s = sim()
		local alice = s.Players[1]
		local client = s.As(alice)
		local seen = journal(s.Server, { "Up", "PlainUp" }, true)
		local fired = false
		hooks.Up = function(v)
			if not fired then
				fired = true
				client.PlainUp.Fire(`f{v}`)
			end
		end
		expect((pcall(client.Up.Fire, 70000))).toBe(false)
		client.Up.Fire(1)
		s.Step(3)
		expect(seen).toEqual({ "PlainUp:f70000", "Up:1" })
		healthy(s)
	end)

	it("Net.Use veto of the outer after its nested send (in a converter and in the hook itself)", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Plain" })
		s.ServerNet.Use({
			Name = "IntegrationReentryVeto",
			Outbound = function(context, data)
				if context.Event == `{NAME}.Outer` and data == 13 then
					s.Server.Plain.Fire(alice, "hook13")
					return false
				end
				return true
			end,
		})
		hooks.Outer = function(v)
			s.Server.Plain.Fire(alice, `n{v}`)
		end
		s.Server.Outer.Fire(alice, 13)
		s.Server.Outer.Fire(alice, 14)
		s.Step(3)
		expect(seen).toEqual({ "Plain:n13", "Plain:hook13", "Plain:n14", "Outer:14" })
		expect(s.ServerNet.Stats().Definitions[`{NAME}.Outer`].Dropped.Guard).toBe(1)
		healthy(s)
	end)
end)

describe("a converter that yields mid-encode (unsupported; the stream must not stall)", function()
	local function yieldingFire(s, player, value)
		local result = nil
		hooks.Outer = function()
			coroutine.yield()
		end
		local thread = s.Spawn(function()
			result = table.pack(pcall(s.Server.Outer.Fire, player, value))
		end)
		hooks.Outer = nil
		return thread, function()
			return result
		end
	end

	it("never resumed: the records sent to that player meanwhile and later still go out", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Plain" })
		yieldingFire(s, alice, 1)
		-- The open encode holds this record until the next Heartbeat releases it.
		s.Server.Plain.Fire(alice, "a")
		s.Server.Outer.Fire(alice, 2)
		s.Step(3)
		s.Server.Plain.Fire(alice, "b")
		s.Step(3)
		expect(seen).toEqual({ "Plain:a", "Outer:2", "Plain:b" })
		expect(Stream.Encoding()).toBe(0)
		expect(#logs.Find("SEND_INVALID")).toBe(1)
		healthy(s)
	end)

	it("resumed before the next Heartbeat: it completes after the records sent meanwhile", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Plain" })
		local thread, result = yieldingFire(s, alice, 1)
		s.Server.Plain.Fire(alice, "a")
		coroutine.resume(thread)
		expect(result()[1]).toBe(true)
		s.Step(3)
		expect(seen).toEqual({ "Plain:a", "Outer:1" })
		expect(#logs.Find("SEND_INVALID")).toBe(0)
		healthy(s)
	end)

	it("resumed after a Heartbeat released it: that send fails, and the stream it held is untouched", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Plain" })
		local thread, result = yieldingFire(s, alice, 1)
		s.Server.Plain.Fire(alice, "a")
		s.Step(1)
		s.Server.Plain.Fire(alice, "bb")
		s.Server.Plain.Fire(alice, "cc")
		coroutine.resume(thread)
		expect(result()[1]).toBe(false)
		s.Step(3)
		s.Server.Outer.Fire(alice, 2)
		s.Step(3)
		expect(seen).toEqual({ "Plain:a", "Plain:bb", "Plain:cc", "Outer:2" })
		healthy(s)
	end)

	it("resumed from inside another encode into the same stream, after a Heartbeat released it", function()
		local s = sim()
		local alice = s.Players[1]
		local seen = journal(s.As(alice), { "Outer", "Mid", "Plain" })
		local thread, result = yieldingFire(s, alice, 1)
		s.Step(1)
		hooks.Mid = function(v)
			-- The released encode ends inside another encode and must leave the
			-- latter's nesting level intact.
			coroutine.resume(thread)
			s.Server.Plain.Fire(alice, `m{v}`)
		end
		s.Server.Mid.Fire(alice, 5)
		s.Step(3)
		expect(result()[1]).toBe(false)
		expect(seen).toEqual({ "Plain:m5", "Mid:5" })
		healthy(s)
	end)
end)
