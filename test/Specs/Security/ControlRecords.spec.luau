--!nonstrict
-- Control records count against the frame's event budget unless PHASE_ASK
-- comes first in the frame.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Defaults = require(Signet.Core.Defaults)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local FAST = { RateLimit = { PerSecond = 600, Burst = 1200 } }
local Bundle = Net.Define("ControlRecords", {
	Ping = Net.ToServer(t.U8, FAST),
	Big = Net.ToServer(t.Buffer(40000), { RateLimit = "Upload" }),
	Echo = Net.CallClient(t.U8, t.U8, { InFlight = 16 }),
	Slow = Net.Call(t.U8, t.U8, { InFlight = 16 }),
})

local record = Internal.BundleRecord(Bundle)
local track = Harness.Tracker()
afterEach(track.Cleanup)

local CAP = Defaults.Config.Server.Limits.EventsPerFrame

local function seal(sim, player, payload)
	local client = Harness.Client(sim, player)
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	return Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, payload, 0, buffer.len(payload))
end

-- The small bundle gives Ping a 1-byte salted id followed by its U8 value.
local function ping(sim, player, v: number): string
	local client = Harness.Client(sim, player)
	local ms = Runtime.Member(client, record.ByPath.Ping)
	local id = Ids.Encode(client.Client.IdsC2S, ms.GlobalC2S)
	expect(id < 128).toBe(true)
	return string.char(id, v)
end

local function kinds(sim, player)
	local out = {}
	for _, v in sim.Violations(player) do
		table.insert(out, v.Kind)
	end
	return out
end

local function inject(sim, player, payload: string)
	sim.Inject(player, "R", seal(sim, player, buffer.fromstring(payload)))
	sim.Step()
end

-- FRAG carries all 3 bytes of a cancel, so both First and Last are set.
local CANCEL, RES, FRAG = "\0\6\1", "\0\3\1\0", "\0\4\3\3\3\0\6\1"

describe("a sealed frame of control records", function()
	for _, case in { { "RPC_CANCEL", CANCEL }, { "RPC_RES for no call", RES }, { "one-chunk FRAG", FRAG } } do
		it(`300 x {case[1]}: refused TooManyEvents`, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			sim.Step(5)
			inject(sim, alice, string.rep(case[2], 300))
			expect(kinds(sim, alice)).toEqual({ "TooManyEvents" })
		end)
	end

	it("16 cancels: accepted, no violation", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Step(5)
		inject(sim, alice, string.rep(CANCEL, 16))
		expect(#sim.Violations(alice)).toBe(0)
	end)

	for _, case in { { "RPC_CANCEL", CANCEL }, { "one-chunk FRAG", FRAG } } do
		it(`{case[1]}: EventsPerFrame of them are accepted, one more is refused`, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			sim.Step(5)
			inject(sim, alice, string.rep(case[2], CAP))
			expect(#sim.Violations(alice)).toBe(0)
			inject(sim, alice, string.rep(case[2], CAP + 1))
			expect(kinds(sim, alice)).toEqual({ "TooManyEvents" })
		end)
	end

	it("a PHASE_ASK first in a frame of EventsPerFrame events is outside the cap", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		sim.Step(5)
		inject(sim, alice, "\0\18" .. string.rep(ping(sim, alice, 1), CAP))
		expect({ got, #sim.Violations(alice) }).toEqual({ CAP, 0 })
	end)

	it("a PHASE_ASK after another record: refused BadControl", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Step(5)
		inject(sim, alice, ping(sim, alice, 1) .. "\0\18")
		expect(kinds(sim, alice)).toEqual({ "BadControl" })
	end)

	it("events and control records share the cap", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		sim.Step(5)
		local half = CAP // 2
		inject(sim, alice, string.rep(ping(sim, alice, 1), half) .. string.rep(CANCEL, CAP - half))
		expect({ got, #sim.Violations(alice) }).toEqual({ half, 0 })
		inject(sim, alice, string.rep(CANCEL, CAP - half) .. string.rep(ping(sim, alice, 2), half + 1))
		expect({ got, kinds(sim, alice) }).toEqual({ half, { "TooManyEvents" } })
	end)
end)

describe("the client's flush keeps an honest frame within EventsPerFrame", function()
	local function capture(sim, player)
		local frames = Harness.CaptureC2S(sim, player, "R")
		local pings = 0
		sim.Server.Ping.On(function()
			pings += 1
		end)
		return frames, function()
			return pings
		end
	end

	it("replies to the server's calls count: 16 replies and 300 events in one Heartbeat", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = sim.As(alice)
		local frames, pings = capture(sim, alice)
		local answered = 0
		client.Echo.Handle(function(v)
			answered += 1
			if answered == 16 then
				for i = 1, 300 do
					client.Ping.Fire(i % 256)
				end
			end
			return v
		end)
		local results = {}
		for i = 1, 16 do
			sim.Spawn(function()
				results[i] = sim.Server.Echo.Try(alice, i)
			end)
		end
		local before = #frames
		sim.Step(8)
		local ok = 0
		for i = 1, 16 do
			ok += if results[i] and results[i].Ok and results[i].Value == i then 1 else 0
		end
		expect({ pings(), ok, #sim.Violations(alice) }).toEqual({ 300, 16, 0 })
		-- The 300 events and 16 calls make 316 records, which need at least two frames.
		expect(#frames - before >= 2).toBe(true)
	end)

	it("cancels count: 16 cancels and 300 events in one Heartbeat", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = sim.As(alice)
		local frames, pings = capture(sim, alice)
		local parked = {}
		sim.Server.Slow.Handle(function(_, v)
			table.insert(parked, coroutine.running())
			coroutine.yield()
			return v
		end)
		local token = Net.CancelToken()
		local results = {}
		for i = 1, 16 do
			sim.Spawn(function()
				results[i] = client.Slow.Try(i, { Cancel = token })
			end)
		end
		sim.Step(4)
		expect(#parked).toBe(16)
		local before = #frames
		token:Cancel()
		for i = 1, 300 do
			client.Ping.Fire(i % 256)
		end
		sim.Step(6)
		local cancelled = 0
		for i = 1, 16 do
			cancelled += if results[i] and results[i].Error == "Cancelled" then 1 else 0
		end
		expect({ pings(), cancelled, #sim.Violations(alice) }).toEqual({ 300, 16, 0 })
		expect(#frames - before >= 2).toBe(true)
	end)

	it("more cancels than EventsPerFrame at once: spread over frames", function()
		local sim =
			track.Loopback(Bundle, { Mode = "Integrity", Config = { Server = { Limits = { EventsPerFrame = 8 } } } })
		local alice = sim.Players[1]
		local client = sim.As(alice)
		local parked = 0
		sim.Server.Slow.Handle(function(_, v)
			parked += 1
			coroutine.yield()
			return v
		end)
		local token = Net.CancelToken()
		local results = {}
		for i = 1, 16 do
			sim.Spawn(function()
				results[i] = client.Slow.Try(i, { Cancel = token })
			end)
		end
		sim.Step(6)
		expect(parked).toBe(16)
		token:Cancel()
		sim.Step(6)
		local cancelled = 0
		for i = 1, 16 do
			cancelled += if results[i] and results[i].Error == "Cancelled" then 1 else 0
		end
		expect({ cancelled, #sim.Violations(alice) }).toEqual({ 16, 0 })
	end)

	it("a fragment counts: a record larger than a frame between 300 events", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = sim.As(alice)
		local _, pings = capture(sim, alice)
		local big = 0
		sim.Server.Big.On(function(_, b)
			big = buffer.len(b)
		end)
		sim.Step(4)
		for i = 1, 200 do
			client.Ping.Fire(i % 256)
		end
		client.Big.Fire(buffer.create(30000))
		for i = 1, 300 do
			client.Ping.Fire(i % 256)
		end
		sim.Step(12)
		expect({ pings(), big, #sim.Violations(alice) }).toEqual({ 500, 30000, 0 })
	end)
end)

describe("the smallest caps", function()
	-- The loopback server counts Pings under the supplied limits.
	local function world(limits)
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Server = { Limits = limits } } })
		local got = {}
		sim.Server.Ping.On(function(_, v)
			table.insert(got, v)
		end)
		return sim, sim.Players[1], got
	end

	for _, case in { { 1, 60 }, { 2, 240 }, { 255, 240 } } do
		it(`EventsPerFrame {case[1]}, FlushHz {case[2]}: a burst of 2 x cap + 1 events is delivered`, function()
			local cap, hz = case[1], case[2]
			local sim, alice, got =
				world({ EventsPerFrame = cap, FlushHz = hz, RelFps = hz, UnrelFps = hz, UnrelBps = 32768 })
			Harness.ClientFps(sim, alice, 240)
			for i = 1, 2 * cap + 1 do
				sim.As(alice).Ping.Fire(i % 256)
			end
			sim.Step(30)
			expect({ #got, #sim.Violations(alice) }).toEqual({ 2 * cap + 1, 0 })
		end)
	end

	it("EventsPerFrame 1: a join that acknowledges 13 definitions in one record", function()
		local defines = {}
		for i = 1, 12 do
			table.insert(defines, Net.Define(`ControlRecordsExtra{i}`, { X = Net.ToServer(t.U8) }))
		end
		local config = { Server = { Limits = { EventsPerFrame = 1 } } }
		local sim = track.Loopback(Bundle, { Defines = defines, Mode = "Integrity", Config = config })
		local alice = sim.Players[1]
		local acked = 0
		for _, status in Harness.Session(sim, alice).Acks do
			acked += if status == 0 then 1 else 0
		end
		expect({ acked, #sim.Violations(alice) }).toEqual({ 13, 0 })
	end)

	it("EventsPerFrame 1: an event, a 30,000-byte record and an event arrive in order", function()
		local sim, alice, got = world({ EventsPerFrame = 1 })
		local client = sim.As(alice)
		sim.Server.Big.On(function(_, b)
			table.insert(got, buffer.len(b))
		end)
		client.Ping.Fire(1)
		client.Big.Fire(buffer.create(30000))
		client.Ping.Fire(2)
		sim.Step(30)
		expect({ got, #sim.Violations(alice) }).toEqual({ { 1, 30000, 2 }, 0 })
	end)

	it("EventsPerFrame 1: a client at 240 FPS that asks each phase delivers every event", function()
		local sim, alice, got =
			world({ EventsPerFrame = 1, RelFps = 360, RelFpsBurst = 1000, RelBps = 1000000, RelBpsBurst = 2000000 })
		Harness.ClientFps(sim, alice, 240)
		local client, rt = sim.As(alice), Harness.Client(sim, alice)
		local sent, asks = 0, 0
		local fire = rt.Transport.FireServer
		rt.Transport.FireServer = function(lane, ...)
			asks += if lane == "R" and rt.Client.Phase and rt.Tab[Harness.Slot.WROTE] then 1 else 0
			return fire(lane, ...)
		end
		local disconnect = rt.Scheduler.OnHeartbeat(function()
			sent += 1
			client.Ping.Fire(sent % 256)
		end)
		Harness.Frames(sim, 240)
		disconnect()
		sim.Step(60)
		expect(asks > 0).toBe(true)
		expect({ #got, #sim.Violations(alice) }).toEqual({ sent, 0 })
	end)
end)
