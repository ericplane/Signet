--!nonstrict
-- Schema/Faces keeps the first armed send in an empty client stream as a run of one
-- body. FlushClient writes the id ahead of it and seals the same frame as a plain
-- record. A different member's send must restore the record before appending its own.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local beforeEach, afterEach = JestGlobals.beforeEach, JestGlobals.afterEach
local Net = Harness.Net
local Signet = ReplicatedStorage.Packages.Signet
local Flush = require(Signet.Sched.Flush)
local Bucket = require(Signet.Gate.Bucket)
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

local defs = {
	Small = Net.ToServerArgs(function(_a: number, _b: number) end, { RateLimit = raised })(t.U8, t.F32),
	Other = Net.ToServer(t.U16, { RateLimit = raised }),
	Flat = Net.ToServer(t.Struct({ a = t.U16, b = t.F32 }), { RateLimit = raised }),
}
-- With 140 members the last ids need two bytes.
for i = 1, 140 do
	defs[string.format("W%03d", i)] = Net.ToServer(t.U8, { RateLimit = raised })
end
local Bundle = Net.Define("IntegrationFirstBodyRun", defs)

local function setup(mode: string)
	local sim = track.Loopback(Bundle, { Mode = mode, Config = RELAX })
	local alice = sim.Players[1]
	local client = Harness.Client(sim, alice)
	local C = sim.As(alice)
	local got = {}
	sim.Server.Small.On(function(_, a, b)
		table.insert(got, `S{a}:{b}`)
	end)
	sim.Server.Other.On(function(_, v)
		table.insert(got, `O{v}`)
	end)
	sim.Server.Flat.On(function(_, v)
		table.insert(got, `F{v.a}:{v.b}`)
	end)
	sim.Server.W140.On(function(_, v)
		table.insert(got, `W{v}`)
	end)
	-- An ordinary send arms each member.
	C.Small.Fire(0, 0)
	C.Other.Fire(0)
	C.Flat.Fire({ a = 0, b = 0 })
	C.W140.Fire(0)
	sim.Step(3)
	table.clear(got)
	local frames = Harness.CaptureC2S(sim, alice, "R")
	return sim, alice, client, C, got, frames
end

local function hex(b: buffer, from: number, len: number): string
	return (
		string.gsub(buffer.readstring(b, from, len), ".", function(ch)
			return string.format("%02x", string.byte(ch))
		end)
	)
end

local function clean(sim, alice)
	expect(#logs.Find("FLUSH_ERROR")).toBe(0)
	expect(sim.Violations(alice)).toEqual({})
end

local SENDS = {
	{ "Small", { 7, 1.5 }, "<Bf", "S7:1.5" },
	{ "Other", { 513 }, "<H", "O513" },
	{ "Flat", { { a = 9, b = 2.5 } }, "<Hf", "F9:2.5" },
	{ "W140", { 3 }, "<B", "W3" },
}

it("a table leaves on the Heartbeat whose refill just reaches its heap charge", function()
	local sim = track.Loopback(Bundle, {
		Mode = "Off",
		Seed = 7,
		Config = {
			Server = {
				ClientFlush = "Timer",
				Limits = { EventsPerSecond = 65535, EventsBurst = 65535, HeapPerSecond = 1520, HeapBurst = 272 },
			},
		},
	})
	local client, C = Harness.Client(sim, sim.Players[1]), sim.As(sim.Players[1])
	local now, sizes, count = 1, {}, {}
	client.Clock.Now = function()
		return now
	end
	client.Clock.ServerTime = client.Clock.Now
	client.Transport.FireServer = function(lane, b)
		if lane == "R" then
			table.insert(sizes, buffer.len(b))
		end
	end
	C.Flat.Fire({ a = 1, b = 0 })
	C.Flat.Fire({ a = 2, b = 0 })
	Flush.Heartbeat(client, 1 / 60)
	expect(sizes).toEqual({ 14 })
	expect(client.Client.Mirror.Heap.Tokens).toBe(272 * 0.9 - 224)
	C.Flat.Fire({ a = 3, b = 0 })
	-- The first two records leave 20.8 tokens. Four refills of 22.8 reach the 112
	-- needed for the third, subject to rounding.
	for i = 1, 5 do
		now = 1 + i / 60
		if i == 5 then
			C.Other.Fire(4)
		end
		Flush.Heartbeat(client, 1 / 60)
		count[i] = #sizes
	end
	expect(count).toEqual({ 1, 1, 1, 2, 3 })
	expect(sizes).toEqual({ 14, 7, 3 })
end)

for _, mode in { "Off", "Integrity" } do
	describe(`an armed member's first record (Mode {mode})`, function()
		for _, case in SENDS do
			local name, args, fmt, want = case[1], case[2], case[3], case[4]
			it(`{name}: kept as a run of one body, sent as its record`, function()
				local sim, alice, client, C, got, frames = setup(mode)
				local rel = client.Client.Rel
				C[name].Fire(table.unpack(args))
				expect(rel.Count).toBe(1)
				expect(rel._PackMs).never.toBeNil()
				Flush.Heartbeat(client, 1 / 30)
				expect(#frames).toBe(1)
				local frame = frames[1]
				local body = if name == "Flat" then string.pack(fmt, 9, 2.5) else string.pack(fmt, table.unpack(args))
				local at = if mode == "Off" then 0 else 1
				local idLen = if buffer.readu8(frame, at) >= 0x80 then 2 else 1
				expect(buffer.len(frame)).toBe(
					at + idLen + #body + (if mode == "Off" then 0 else client.Profile.TagBytes)
				)
				local bodyHex = (
					string.gsub(body, ".", function(ch)
						return string.format("%02x", string.byte(ch))
					end)
				)
				expect(hex(frame, at + idLen, #body)).toBe(bodyHex)
				expect(rel.Count).toBe(0)
				expect(rel.N).toBe(0)
				expect(rel._PackMs).toBeNil()
				sim.Step(3)
				expect(got).toEqual({ want })
				clean(sim, alice)
			end)
		end

		it("a table kept as a run of one is charged to the heap mirror", function()
			local sim, alice, client, C, got, frames = setup(mode)
			local heap = client.Client.Mirror.Heap
			C.Flat.Fire({ a = 5, b = 0.5 })
			expect(client.Client.Rel._PackMs).never.toBeNil()
			local now = client.Clock.Now()
			local before = Bucket.Available(heap, now)
			Flush.Heartbeat(client, 1 / 30)
			expect(#frames).toBe(1)
			expect(Bucket.Available(heap, now) < before).toBe(true)
			sim.Step(3)
			expect(got).toEqual({ "F5:0.5" })
			clean(sim, alice)
		end)

		it("another member's send writes the run of one back and follows it, in one frame", function()
			local sim, alice, client, C, got, frames = setup(mode)
			local rel = client.Client.Rel
			C.Small.Fire(1, 0.5)
			expect(rel._PackMs).never.toBeNil()
			C.Other.Fire(2)
			expect(rel._PackMs).toBeNil()
			expect(rel.Count).toBe(2)
			C.Small.Fire(3, 0.25)
			C.W140.Fire(4)
			expect(rel.Count).toBe(4)
			sim.Step(3)
			expect(got).toEqual({ "S1:0.5", "O2", "S3:0.25", "W4" })
			expect(#frames).toBe(1)
			clean(sim, alice)
		end)

		it("the same member's second send makes a run of two, then any number", function()
			local sim, alice, client, C, got, frames = setup(mode)
			local rel = client.Client.Rel
			local want = {}
			for i = 1, 9 do
				C.Small.Fire(i, i + 0.5)
				table.insert(want, `S{i}:{i + 0.5}`)
				expect(rel.Count).toBe(i)
				expect(rel._PackMs).never.toBeNil()
			end
			sim.Step(3)
			expect(got).toEqual(want)
			expect(#frames).toBe(1)
			clean(sim, alice)
		end)

		it("lone sends on following Heartbeats each leave alone, in order, across members", function()
			local sim, alice, _, C, got, frames = setup(mode)
			local want = {}
			for i = 1, 8 do
				local case = SENDS[(i - 1) % #SENDS + 1]
				C[case[1]].Fire(table.unpack(case[2]))
				table.insert(want, case[4])
				Harness.Frames(sim, 1)
			end
			sim.Step(3)
			expect(got).toEqual(want)
			expect(#frames).toBe(8)
			clean(sim, alice)
		end)
	end)
end
