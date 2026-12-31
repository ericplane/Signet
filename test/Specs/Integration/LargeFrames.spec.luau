--!nonstrict
-- A flush can send several reliable frames to one player while the budget allows.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local MockNet = Harness.MockNet
local t = Net.T
local Defaults = require(Signet.Core.Defaults)
local Budget = require(Signet.Sched.Budget)
local Caps = Defaults.Caps
local Wire = Harness.Const.Wire

local KB = 1024

local Bundle = Net.Define("IntegrationLargeFrames", {
	Big = Net.ToClient(t.Buffer(1100 * KB)),
	Small = Net.ToClient(t.U16),
	Slots = Net.ToClient(t.Struct({ id = t.U16, data = t.Buffer(200) }), { Delivery = "Latest", LatestKey = "id" }),
	Pos = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
})

-- Match bench/src/Server/SignetConfig.luau with Config.RelaxLimits enabled.
local RAISED = {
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
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
		BacklogSoft = 8388608,
		BacklogHard = 33554432,
		MemoryCeiling = 67108864,
	},
}

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- Each MockNet frame covers one server Heartbeat. Record when each frame leaves on this
-- player's lane.
local function capture(sim, player, lane)
	local net = sim._MockNet
	local transport = Harness.Server(sim).Transport
	local out = { Frames = {}, At = {} }
	local fire = transport.FireClient
	transport.FireClient = function(l, p, frame, ...)
		if l == lane and p == player and typeof(frame) == "buffer" then
			table.insert(out.Frames, buffer.len(frame))
			table.insert(out.At, MockNet.Frame(net))
		end
		return fire(l, p, frame, ...)
	end
	function out.In(frame)
		local n, bytes = 0, 0
		for i, at in out.At do
			if at == frame then
				n += 1
				bytes += out.Frames[i]
			end
		end
		return n, bytes
	end
	return out
end

local function same(a: buffer, b: buffer): boolean
	return buffer.len(a) == buffer.len(b) and buffer.tostring(a) == buffer.tostring(b)
end

describe("a unicast record past one frame leaves in several R frames of one flush", function()
	for _, mode in Harness.Modes do
		it(`a 128 KB Fire arrives one frame after the Heartbeat of its send (raised limits, Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Config = RAISED })
			local alice = sim.Players[1]
			local r = capture(sim, alice, "R")
			local got = {}
			sim.As(alice).Big.On(function(b)
				table.insert(got, b)
			end)
			local sent = Harness.Noise(128 * KB, 1)
			sim.Server.Big.Fire(alice, sent)
			Harness.Frames(sim, 1)
			local frame = MockNet.Frame(sim._MockNet)
			local n = r.In(frame)
			-- The 65,535-byte and 65,532-byte frames and the tail all
			-- leave in this Heartbeat.
			expect(n).toBe(3)
			for _, len in r.Frames do
				expect(len <= Wire.MaxS2CFrame).toBe(true)
			end
			Harness.Frames(sim, 1)
			expect(#got).toBe(1)
			expect(same(got[1], sent)).toBe(true)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it(`a backlog of three 30 KB records leaves whole in one Heartbeat, in order (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Config = RAISED })
			local alice = sim.Players[1]
			local r = capture(sim, alice, "R")
			local got = {}
			sim.As(alice).Big.On(function(b)
				table.insert(got, b)
			end)
			sim.As(alice).Small.On(function(v)
				table.insert(got, v)
			end)
			local a, b, c = Harness.Noise(30 * KB, 1), Harness.Noise(30 * KB, 2), Harness.Noise(30 * KB, 3)
			sim.Server.Big.Fire(alice, a)
			sim.Server.Big.Fire(alice, b)
			sim.Server.Big.Fire(alice, c)
			sim.Server.Small.Fire(alice, 7)
			Harness.Frames(sim, 1)
			expect((r.In(MockNet.Frame(sim._MockNet)))).toBe(2)
			Harness.Frames(sim, 1)
			expect(#got).toBe(4)
			expect(same(got[1], a) and same(got[2], b) and same(got[3], c)).toBe(true)
			expect(got[4]).toBe(7)
		end)
	end

	it("the shipped budget sizes every frame and bounds what one Heartbeat sends", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local r = capture(sim, alice, "R")
		local got = {}
		sim.As(alice).Big.On(function(b)
			table.insert(got, b)
		end)
		local server = Harness.Server(sim).Config.Server
		local sent = Harness.Noise(256 * KB, 4)
		sim.Server.Big.Fire(alice, sent)
		Harness.Frames(sim, 1)
		local _, first = r.In(MockNet.Frame(sim._MockNet))
		-- Budget.Room allows at most one main burst plus the unicast reserve. Allow
		-- another 64 bytes for two frames of overhead.
		expect(first <= server.OutboundBurst + Caps.UnicastReserveBurst + 64).toBe(true)
		expect(first > server.OutboundBurst).toBe(true)
		Harness.StepUntil(sim, function()
			return #got == 1
		end, 900, "the 256 KB record arrives under the shipped budget")
		expect(same(got[1], sent)).toBe(true)
		for _, len in r.Frames do
			expect(len <= Wire.MaxS2CFrame).toBe(true)
		end
	end)

	it("a flush sends a player at most Caps.ServerFramesPerFlush R frames; the rest follows", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RAISED })
		local alice = sim.Players[1]
		local r = capture(sim, alice, "R")
		local got = {}
		sim.As(alice).Big.On(function(b)
			table.insert(got, b)
		end)
		local sent = Harness.Noise(1024 * KB, 5)
		sim.Server.Big.Fire(alice, sent)
		local start = MockNet.Frame(sim._MockNet)
		Harness.Frames(sim, 1)
		expect((r.In(MockNet.Frame(sim._MockNet)))).toBe(Caps.ServerFramesPerFlush)
		Harness.StepUntil(sim, function()
			return #got == 1
		end, 60, "the 1 MB record arrives")
		-- Seventeen frames of up to 64 KB need ceil(17 / ServerFramesPerFlush)
		-- Heartbeats and one more step for delivery.
		local frames = #r.Frames
		expect(MockNet.Frame(sim._MockNet) - start).toBe(math.ceil(frames / Caps.ServerFramesPerFlush) + 1)
		expect(same(got[1], sent)).toBe(true)
	end)

	-- The walk needs an overall limit when many players can each afford several frames.
	it(
		"one flush's extra frames stop at Caps.ServerExtraBytesPerFlush across players; each still gets a frame",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RAISED, Players = 20 })
			local net = sim._MockNet
			local log, doneAt, done = {}, {}, 0 -- R frame lengths by Heartbeat and player
			for _, p in sim.Players do
				sim.As(p).Big.On(function()
					doneAt[p] = MockNet.Frame(net)
					done += 1
				end)
			end
			sim.Step(2)
			local transport = Harness.Server(sim).Transport
			local fire = transport.FireClient
			transport.FireClient = function(l, p, frame, ...)
				if l == "R" and typeof(frame) == "buffer" then
					local at = MockNet.Frame(net)
					log[at] = log[at] or {}
					log[at][p] = log[at][p] or {}
					table.insert(log[at][p], buffer.len(frame))
				end
				return fire(l, p, frame, ...)
			end
			local sent = Harness.Noise(512 * KB, 8)
			for _, p in sim.Players do
				sim.Server.Big.Fire(p, sent)
			end
			local start = MockNet.Frame(net)
			Harness.StepUntil(sim, function()
				return done == 20
			end, 60, "20 x 512 KB")
			local frames, extraFirst = {}, 0
			for at, players in log do
				local extra = 0
				for p, lens in players do
					frames[p] = (frames[p] or 0) + #lens
					for i = 2, #lens do
						extra += lens[i]
					end
				end
				-- The last extra frame can cross the limit by up to one MaxS2CFrame.
				expect(extra <= Caps.ServerExtraBytesPerFlush + Wire.MaxS2CFrame).toBe(true)
				if at == start + 1 then
					extraFirst = extra
				end
			end
			-- The first flush has enough room to reach the limit.
			expect(extraFirst >= Caps.ServerExtraBytesPerFlush).toBe(true)
			for _, p in sim.Players do
				-- At least one frame leaves per Heartbeat until delivery finishes.
				expect(doneAt[p] - start <= frames[p] + 1).toBe(true)
			end
		end
	)

	it("the extra frames of a flush pack no datagrams", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RAISED })
		local alice = sim.Players[1]
		local u = capture(sim, alice, "U")
		local heard = {}
		sim.As(alice).Slots.On(function(slot)
			heard[slot.id] = true
		end)
		-- This Heartbeat sends two R frames of 61 KB and 30 KB. The first leaves some
		-- datagram room and the second leaves more.
		sim.Server.Big.Fire(alice, Harness.Noise(30 * KB, 1))
		sim.Server.Big.Fire(alice, Harness.Noise(30 * KB, 2))
		sim.Server.Big.Fire(alice, Harness.Noise(30 * KB, 3))
		-- About 8 KB of Latest slots needs more datagrams than one flush can pack.
		for id = 1, 40 do
			sim.Server.Slots.Fire(alice, { id = id, data = Harness.Noise(200, id) })
		end
		local seen = 0
		for _ = 1, 8 do
			Harness.Frames(sim, 1)
			local n = u.In(MockNet.Frame(sim._MockNet))
			expect(n <= Caps.DatagramsPerPlayer).toBe(true)
			seen += n
		end
		expect(seen > Caps.DatagramsPerPlayer).toBe(true)
		local count = 0
		for _ in heard do
			count += 1
		end
		expect(count).toBe(40)
	end)
end)

describe("datagrams beside a full R frame (as much as the buckets hold)", function()
	for _, limits in { "shipped", "raised" } do
		it(`unreliable records fired with a 64 KB Fire leave in the same Heartbeat ({limits} limits)`, function()
			local sim =
				track.Loopback(Bundle, { Mode = "Integrity", Config = if limits == "raised" then RAISED else nil })
			local alice = sim.Players[1]
			local u = capture(sim, alice, "U")
			local heard = 0
			sim.As(alice).Pos.On(function()
				heard += 1
			end)
			sim.Server.Big.Fire(alice, Harness.Noise(64 * KB, 7))
			for i = 1, 10 do
				sim.Server.Pos.Fire(alice, i)
			end
			Harness.Frames(sim, 1)
			expect((u.In(MockNet.Frame(sim._MockNet)))).toBe(1)
			Harness.Frames(sim, 1)
			-- Treating the budget as spent would shed all ten records as DgramShed and
			-- leave zero deliveries.
			expect(heard).toBe(10)
		end)
	end
end)

-- Signed Integrity frames on R add seq8 and a four-byte tag. Mode Off and Integrity
-- with PlainS2C add neither.
local FRAMINGS = {
	{ "Integrity", "Integrity", nil, 5 },
	{ "Off", "Off", nil, 0 },
	{ "PlainS2C", "Integrity", { ServerToClient = "Unsigned" }, 0 },
}

local function config(raised: boolean, profile: any?): any
	return { Server = if raised then RAISED.Server else nil, Profile = profile }
end

-- The first two bytes identify each 1 KB record.
local function numbered(i: number): buffer
	local b = Harness.Noise(1024, i)
	buffer.writeu16(b, 0, i)
	return b
end

describe("bounds of the several-frame flush under hostile sizes", function()
	for _, framing in FRAMINGS do
		local name, mode, profile, over = framing[1], framing[2], framing[3], framing[4]

		it(`2,000 whole 1 KB records: at most 8 frames a Heartbeat, in order ({name})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Config = config(true, profile) })
			local alice = sim.Players[1]
			local r = capture(sim, alice, "R")
			local got = {}
			sim.As(alice).Big.On(function(b)
				table.insert(got, buffer.readu16(b, 0))
			end)
			for i = 1, 2000 do
				sim.Server.Big.Fire(alice, numbered(i))
			end
			local start = MockNet.Frame(sim._MockNet)
			Harness.StepUntil(sim, function()
				return #got == 2000
			end, 60, "2,000 records")
			-- With 2 MB available the frame cap binds before the byte budget.
			expect((r.In(start + 1))).toBe(Caps.ServerFramesPerFlush)
			for frame = start + 1, MockNet.Frame(sim._MockNet) do
				expect((r.In(frame)) <= Caps.ServerFramesPerFlush).toBe(true)
			end
			for _, len in r.Frames do
				expect(len <= Wire.MaxS2CFrame).toBe(true)
			end
			for i, v in got do
				expect(v).toBe(i)
			end
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it(`the shipped budget: each Heartbeat's frames within main + reserve, then its rate ({name})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Config = config(false, profile) })
			local alice = sim.Players[1]
			local r = capture(sim, alice, "R")
			local got = {}
			sim.As(alice).Big.On(function(b)
				table.insert(got, buffer.readu16(b, 0))
			end)
			for i = 1, 300 do
				sim.Server.Big.Fire(alice, numbered(i))
			end
			local server = Harness.Server(sim).Config.Server
			local held = server.OutboundBurst + Caps.UnicastReserveBurst
			local sent = 0
			for k = 1, 60 do
				Harness.Frames(sim, 1)
				local n, bytes = r.In(MockNet.Frame(sim._MockNet))
				-- The 80 KB allowance covers a 64 KB frame and one from the reserve.
				expect(n <= 2).toBe(true)
				expect(bytes - n * over <= held).toBe(true)
				sent += bytes - n * over
				if k > 1 then
					-- After the burst each frame gets a share of 32 KB per second plus
					-- the reserve's 25 percent.
					expect(bytes - n * over <= held / 60 + 2048).toBe(true)
				end
			end
			expect(sent <= held + 60 * (server.OutboundBytesPerSecond * 1.25 / 60) + 64).toBe(true)
			Harness.StepUntil(sim, function()
				return #got == 300
			end, 900, "300 records under the shipped budget")
			for i, v in got do
				expect(v).toBe(i)
			end
			for _, len in r.Frames do
				expect(len <= Wire.MaxS2CFrame).toBe(true)
			end
		end)
	end

	for _, delta in { -16, -9, -8, -1, 0, 1, 8, 64 } do
		it(`a record {delta} bytes from one frame's room leaves in one Heartbeat (raised limits)`, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RAISED })
			local alice = sim.Players[1]
			local r = capture(sim, alice, "R")
			local got = {}
			sim.As(alice).Big.On(function(b)
				table.insert(got, b)
			end)
			-- Deducting seq8 and the tag from MaxS2CFrame leaves 65,531 bytes. A
			-- t.Buffer record also needs its id, lenRefs and length.
			local sent = Harness.Noise(Wire.MaxS2CFrame - 5 - 6 + delta, 9)
			sim.Server.Big.Fire(alice, sent)
			sim.Server.Small.Fire(alice, 7)
			Harness.Frames(sim, 1)
			local n = r.In(MockNet.Frame(sim._MockNet))
			expect(n >= 1 and n <= 2).toBe(true)
			Harness.Frames(sim, 1)
			expect(#got).toBe(1)
			expect(same(got[1], sent)).toBe(true)
			for _, len in r.Frames do
				expect(len <= Wire.MaxS2CFrame).toBe(true)
			end
		end)
	end

	it("a frame the budget bounded ends the flush: no further pass while the refill paces a backlog", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.As(alice).Big.On(function()
			got += 1
		end)
		for i = 1, 300 do
			sim.Server.Big.Fire(alice, numbered(i))
		end
		Harness.Frames(sim, 2)
		local passes = 0
		-- One call to Budget.Room per assembleFrame pass lets us count passes.
		local room = Budget.Room
		Budget.Room = function(...)
			passes += 1
			return room(...)
		end
		local ok, err = pcall(Harness.Frames, sim, 30)
		Budget.Room = room
		assert(ok, err)
		-- A second pass would find no budget, so there should be only one per
		-- Heartbeat.
		expect(passes <= 30).toBe(true)
		expect(passes > 0).toBe(true)
		Harness.StepUntil(sim, function()
			return got == 300
		end, 900, "300 records under the shipped budget")
	end)

	it("a broadcast every Heartbeat beside a 1 MB unicast: the lean Heartbeat still walks it (S.Carry)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RAISED })
		local alice = sim.Players[1]
		local r = capture(sim, alice, "R")
		local got, waves = {}, 0
		sim.As(alice).Big.On(function(b)
			table.insert(got, b)
		end)
		sim.As(alice).Wave.On(function()
			waves += 1
		end)
		local sent = Harness.Noise(1024 * KB, 6)
		sim.Server.Big.Fire(alice, sent)
		local start = MockNet.Frame(sim._MockNet)
		local fired = 0
		Harness.StepUntil(sim, function()
			fired += 1
			-- A B broadcast every Heartbeat triggers the lean path.
			sim.Server.Wave.FireAll(fired)
			return #got == 1
		end, 60, "the 1 MB record beside broadcasts")
		-- Matching the delivery time without broadcasts shows that no flush skips the
		-- walk while frames wait.
		expect(MockNet.Frame(sim._MockNet) - start).toBe(math.ceil(#r.Frames / Caps.ServerFramesPerFlush) + 1)
		expect(same(got[1], sent)).toBe(true)
		sim.Step(2)
		expect(waves).toBe(fired)
	end)
end)

describe("one fragmented record per lane, whichever queue it comes from", function()
	local Queues = Net.Define("IntegrationLargeFramesQueues", {
		Big = Net.ToClient(t.Buffer(1100 * KB)),
		Feed = Net.ToClient(t.Buffer(1100 * KB), { Priority = "Bulk" }),
	})
	local Late = Net.Define("IntegrationLargeFramesLate", {
		Big = Net.ToClient(t.Buffer(60000)),
	})

	it("a reliable record past one frame waits for a bulk record's fragments in flight", function()
		local sim = track.Loopback(Queues, { Mode = "Integrity", Config = RAISED })
		local alice = sim.Players[1]
		local big, feed
		sim.As(alice).Big.On(function(b)
			big = b
		end)
		sim.As(alice).Feed.On(function(b)
			feed = b
		end)
		local sentFeed, sentBig = Harness.Noise(700 * KB, 7), Harness.Noise(100 * KB, 8)
		sim.Server.Feed.Fire(alice, sentFeed)
		Harness.Frames(sim, 1)
		sim.Server.Big.Fire(alice, sentBig)
		Harness.StepUntil(sim, function()
			return big ~= nil and feed ~= nil
		end, 120, "both records")
		expect(same(feed, sentFeed)).toBe(true)
		expect(same(big, sentBig)).toBe(true)
		expect(Harness.Security(Harness.Client(sim, alice)).DecodeFailures.Structural).toBe(0)
	end)

	it("a late-acked define's held record waits for a reliable record's fragments in flight", function()
		local sim = track.Loopback(Queues, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server, client = Harness.Server(sim), Harness.Client(sim, alice)
		local record = Harness.Internal.BundleRecord(Late)
		-- The server registers Late first. The client requires and
		-- acknowledges it later.
		Harness.Internal.Runtime.Register(server, record)
		local sentHeld, sentBig = Harness.Noise(30000, 2), Harness.Noise(200000, 3)
		Harness.Internal.Faces.Build(server, record, "Server").Big.Fire(alice, sentHeld)
		local big, held
		sim.As(alice).Big.On(function(b)
			big = b
		end)
		sim.Server.Big.Fire(alice, sentBig)
		-- The default budget leaves fragments in flight.
		Harness.Frames(sim, 1)
		Harness.Internal.Runtime.Register(client, record)
		Harness.Internal.Faces.Build(client, record, "Client").Big.On(function(b)
			held = b
		end)
		Harness.StepUntil(sim, function()
			return big ~= nil and held ~= nil
		end, 900, "both records")
		expect(same(big, sentBig)).toBe(true)
		expect(same(held, sentHeld)).toBe(true)
		expect(Harness.Security(client).DecodeFailures.Structural).toBe(0)
	end)
end)

describe("the extra-frame allowance one walk shares", function()
	local bundle = Net.Define("IntegrationLargeFramesWalk", {
		Big = Net.ToClient(t.Buffer(49152), { Broadcast = "Never" }),
	})
	it.each({ 5, 16 })("reaches the players of a list in its order (%d players)", function(players)
		local sim = track.Loopback(bundle, {
			Players = players,
			Mode = "Off",
			Config = {
				Server = {
					OutboundBurst = 1048576,
					OutboundBytesPerSecond = 1048576,
					BacklogSoft = 65536,
					BacklogHard = 102400,
				},
			},
		})
		sim.Step(4)
		local rt = Harness.Server(sim)
		local p = next(rt.Sessions)
		local q = next(rt.Sessions, p)
		local heard = { [p] = 0, [q] = 0 }
		for _, peer in { p, q } do
			sim.As(peer).Big.On(function()
				heard[peer] += 1
			end)
		end
		local b = buffer.create(49152)
		for _ = 1, 8 do
			sim.Server.Big.FireList({ q, p }, b)
		end
		sim.Step(10)
		expect({ heard[p], heard[q] }).toEqual({ 5, 8 })
	end)
end)
