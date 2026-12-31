--!nonstrict
-- Generic allocations share one receive budget across all records in a frame.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

-- The default generic allowance per frame is max(4096, 16 x 16384) bytes.
local CEILING = 262144
local FAST = { PerSecond = 600, Burst = 1200 }

-- An array of n empty tables takes 1 + varint(n) + 3n + 1 bytes on the
-- wire. Codec/Generic charges 64 bytes per table and 16 per array slot, or
-- 64 + 16n + 64n bytes.
local function dense(n: number): { any }
	local v = table.create(n)
	for i = 1, n do
		v[i] = {}
	end
	return v
end
local function charge(n: number): number
	return 64 + 80 * n
end

-- Each t.Custom value reads one byte but costs 64 bytes plus the byte read. An array
-- quickly consumes the budget.
local Tiny = t.Custom({
	Id = "GenericBudgetTiny",
	MinSize = 1,
	MaxSize = 1,
	Write = function(b, offset, value)
		buffer.writeu8(b, offset, value)
		return 1
	end,
	Read = function(b, offset)
		return buffer.readu8(b, offset), 1
	end,
})

local Bundle = Net.Define("GenericBudget", {
	Down = Net.ToClient(t.Unknown(1024)),
	Up = Net.ToServer(t.Unknown(1024), { AllowUnknown = true, RateLimit = FAST }),
	Wide = Net.ToClient(t.Unknown(4096)),
	WideUp = Net.ToServer(t.Unknown(4096), { AllowUnknown = true, RateLimit = FAST }),
	Bcast = Net.ToClient(t.Unknown(4096), { Broadcast = "Always" }),
	Tiny = Net.Duplex(t.Array(Tiny, 255), { AllowCustom = true, RateLimit = FAST }),
	Big = Net.ToClient(t.Unknown(30000)),
	BigBcast = Net.ToClient(t.Unknown(30000), { Broadcast = "Always" }),
	BigUp = Net.ToServer(t.Unknown(30000), { AllowUnknown = true, RateLimit = "Upload" }),
	OverError = Net.ToClient(t.Unknown(16000), { OnInvalid = "Error" }),
	OverDrop = Net.ToClient(t.Unknown(16000), { OnInvalid = "Drop" }),
	OverUp = Net.ToServer(t.Unknown(16000), { AllowUnknown = true, RateLimit = "Upload", OnInvalid = "Error" }),
	Strict = Net.ToClient({ blob = t.Unknown(4096), n = t.U8 }),
	Fetch = Net.Call(t.U8, t.Unknown(4096), { InFlight = 8 }),
	Once = Net.Call(t.U8, t.Unknown(4096), { InFlight = 8, Idempotent = true }),
	BoxA = Net.Value(t.Unknown(4096)),
	BoxB = Net.Value(t.Unknown(4096)),
	BoxC = Net.Value(t.Unknown(4096)),
	BoxBig = Net.Value(t.Unknown(30000)),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- This 25.4 KB record needs two fragments and costs 241,104 bytes of budget. Adding a
-- record charged at 104,064 bytes exceeds the ceiling.
local function bigValue(): { any }
	local big = dense(2801)
	big[1] = string.rep("x", 17000)
	return big
end
local BIG_CHARGE = 64 + 16 * 2801 + 24 + 17000 + 64 * 2800

local function counter(list)
	return function(v)
		table.insert(list, v)
	end
end

local function noBudgetFailures(sim, player)
	expect(Harness.Security(Harness.Client(sim, player)).DecodeFailures.Budget).toBe(0)
	expect(Harness.Security(Harness.Server(sim)).DecodeFailures.Budget).toBe(0)
	expect(#sim.Violations(player)).toBe(0)
end

local function dropped(sim, name)
	return sim.Stats().Definitions["GenericBudget." .. name].Dropped
end

describe("(a) t.Unknown through reused streams, cumulative charge far above the ceiling", function()
	for _, mode in Harness.Modes do
		it(`Fire, FireList and FireAll keep sending and arriving over many Heartbeats ({mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local down, wide = {}, {}
			sim.As(alice).Down.On(counter(down))
			sim.As(alice).Bcast.On(counter(wide))
			-- Three sends per round cost 3 x 30 x 24,064 bytes, about eight times the
			-- ceiling through the unicast stream, scratch pool and B stream.
			local rounds = 30
			expect(3 * rounds * charge(300)).toBeGreaterThan(8 * CEILING)
			for i = 1, rounds do
				sim.Server.Down.Fire(alice, dense(300))
				sim.Server.Down.FireList({ alice }, dense(300))
				sim.Server.Bcast.FireAll(dense(300))
				Harness.Frames(sim, 1)
				expect(#down).toBeLessThanOrEqual(2 * i)
			end
			Harness.StepUntil(sim, function()
				return #down == 2 * rounds and #wide == rounds
			end, 600, "every record arrives")
			expect(#down[2 * rounds]).toBe(300)
			noBudgetFailures(sim, alice)
		end)
	end

	it("client Fire (C2S, AllowUnknown) keeps sending and arriving over many Heartbeats", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = {}
		sim.Server.Up.On(function(_, v)
			table.insert(got, v)
		end)
		local rounds = 40
		expect(rounds * charge(300)).toBeGreaterThan(3 * CEILING)
		for _ = 1, rounds do
			sim.As(alice).Up.Fire(dense(300))
			Harness.Frames(sim, 1)
		end
		Harness.StepUntil(sim, function()
			return #got == rounds
		end, 600, "every C2S record arrives")
		noBudgetFailures(sim, alice)
	end)
end)

describe("(b) t.Custom through reused streams", function()
	it("both directions keep sending and arriving over many Heartbeats", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local up, down = {}, {}
		sim.Server.Tiny.On(function(_, v)
			table.insert(up, v)
		end)
		sim.As(alice).Tiny.On(counter(down))
		local value = table.create(255, 7)
		local rounds = 60
		-- Each value costs 64 bytes plus the one byte read.
		expect(rounds * 255 * 65).toBeGreaterThan(3 * CEILING)
		for _ = 1, rounds do
			sim.As(alice).Tiny.Fire(value)
			sim.Server.Tiny.Fire(alice, value)
			Harness.Frames(sim, 1)
		end
		Harness.StepUntil(sim, function()
			return #up == rounds and #down == rounds
		end, 600, "every t.Custom record arrives")
		expect(down[rounds]).toEqual(value)
		noBudgetFailures(sim, alice)
	end)
end)

describe("(c) the flush never packs more generic charge into one frame than the receiver's ceiling", function()
	-- Three records of 3,904 bytes fit one 16 KB frame. Their charges of 104,064 bytes
	-- each exceed its budget.
	local N = 1300
	it("several records fired in one Heartbeat, unicast both ways", function()
		expect(3 * charge(N)).toBeGreaterThan(CEILING)
		expect(2 * charge(N)).toBeLessThanOrEqual(CEILING)
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local down, up = {}, {}
		sim.As(alice).Wide.On(counter(down))
		sim.Server.WideUp.On(function(_, v)
			table.insert(up, v)
		end)
		local frames = Harness.CaptureS2C(sim, alice, "R")
		for _ = 1, 3 do
			sim.Server.Wide.Fire(alice, dense(N))
			sim.As(alice).WideUp.Fire(dense(N))
		end
		sim.Step(4)
		expect(#down).toBe(3)
		expect(#up).toBe(3)
		expect(#frames).toBeGreaterThanOrEqual(2)
		noBudgetFailures(sim, alice)
	end)

	for _, mode in Harness.Modes do
		it(`several broadcast records fired in one Heartbeat (B lane, {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local got = {}
			for _, player in sim.Players do
				got[player] = {}
				sim.As(player).Bcast.On(counter(got[player]))
			end
			for _ = 1, 3 do
				sim.Server.Bcast.FireAll(dense(N))
			end
			sim.Step(4)
			for _, player in sim.Players do
				expect(#got[player]).toBe(3)
				noBudgetFailures(sim, player)
			end
		end)
	end

	it("records encoded across several Heartbeats while the stream is paced leave in more than one frame", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local down = {}
		sim.As(alice).Down.On(counter(down))
		local session = Harness.Session(sim, alice)
		-- About a second without byte credit makes records queue in the session's
		-- reliable stream.
		session.Bucket.Tokens = -session.Bucket.Cap
		session.Reserve.Tokens = -session.Reserve.Cap
		-- Twelve records at 906 bytes fit one frame, but twelve charges of 24,064 bytes
		-- exceed the ceiling.
		local count = 12
		expect(count * charge(300)).toBeGreaterThan(CEILING)
		for _ = 1, count do
			sim.Server.Down.Fire(alice, dense(300))
			Harness.Frames(sim, 1)
		end
		expect(#down).toBe(0)
		local frames = Harness.CaptureS2C(sim, alice, "R")
		session.Bucket.Tokens = session.Bucket.Cap
		session.Reserve.Tokens = session.Reserve.Cap
		sim.Step(4)
		expect(#down).toBe(count)
		expect(#frames).toBeGreaterThanOrEqual(2)
		noBudgetFailures(sim, alice)
	end)

	it("records queued before Ready (startup FIFO, staged broadcast copies, client startup queue)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.2 })
		local down, up = {}, {}
		local client = sim.As(alice)
		client.Wide.On(counter(down))
		client.Bcast.On(counter(down))
		sim.Server.WideUp.On(function(_, v)
			table.insert(up, v)
		end)
		for _ = 1, 3 do
			sim.Server.Wide.Fire(alice, dense(N))
			sim.Server.Bcast.FireAll(dense(N))
			client.WideUp.Fire(dense(N))
		end
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 300, "Ready")
		sim.Step(8)
		expect(#down).toBe(6)
		expect(#up).toBe(3)
		noBudgetFailures(sim, alice)
	end)

	it("a fragmented record and the record behind it never share the frame that completes it", function()
		-- The receiver parses the whole record in the final fragment's frame. Another
		-- 3,904 bytes fit there but the extra charge does not.
		local big = bigValue()
		expect(BIG_CHARGE).toBeLessThanOrEqual(CEILING)
		expect(BIG_CHARGE + charge(N)).toBeGreaterThan(CEILING)
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local down, up = {}, {}
		sim.As(alice).Big.On(counter(down))
		sim.As(alice).Wide.On(counter(down))
		sim.Server.BigUp.On(function(_, v)
			table.insert(up, v)
		end)
		sim.Server.WideUp.On(function(_, v)
			table.insert(up, v)
		end)
		sim.Server.Big.Fire(alice, big)
		sim.Server.Wide.Fire(alice, dense(N))
		sim.As(alice).BigUp.Fire(big)
		sim.As(alice).WideUp.Fire(dense(N))
		sim.Step(8)
		expect(#down).toBe(2)
		expect(#down[1]).toBe(2801)
		expect(down[1][1]).toBe(big[1])
		expect(#up).toBe(2)
		noBudgetFailures(sim, alice)
	end)

	it("the chunk that completes a fragmented record waits when a value spent the frame's budget first", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local down = {}
		sim.As(alice).Big.On(counter(down))
		sim.Server.Big.Fire(alice, bigValue())
		Harness.Frames(sim, 1)
		-- Values lead the frame, spending 104,064 bytes before the last fragment.
		sim.Server.BoxA.Set(dense(N))
		sim.Step(6)
		expect(#down).toBe(1)
		expect(#down[1]).toBe(2801)
		expect(#sim.As(alice).BoxA.Get()).toBe(N)
		noBudgetFailures(sim, alice)
	end)

	it("a fragmented broadcast record and the broadcast record behind it (B lane)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local got = {}
		for _, player in sim.Players do
			got[player] = {}
			sim.As(player).BigBcast.On(counter(got[player]))
			sim.As(player).Bcast.On(counter(got[player]))
		end
		sim.Server.BigBcast.FireAll(bigValue())
		sim.Server.Bcast.FireAll(dense(N))
		sim.Step(8)
		for _, player in sim.Players do
			expect(#got[player]).toBe(2)
			expect(#got[player][1]).toBe(2801)
			noBudgetFailures(sim, player)
		end
	end)

	it("RPC replies: sequential calls through the reply scratch, and concurrent replies in one Heartbeat", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.Fetch.Handle(function(_, n)
			return dense(n * 100)
		end)
		local client = sim.As(alice)
		-- Five charges of 104,064 bytes pass through the same scratch stream.
		for _ = 1, 5 do
			local result = sim.Await(function()
				return client.Fetch.Invoke(13)
			end)
			expect(#result).toBe(N)
		end
		local results = {}
		for i = 1, 3 do
			sim.Spawn(function()
				results[i] = client.Fetch.Invoke(13)
			end)
		end
		sim.Step(6)
		for i = 1, 3 do
			expect(#results[i]).toBe(N)
		end
		noBudgetFailures(sim, alice)
	end)

	it("idempotent replies replayed from the cache carry their charge", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local runs = 0
		sim.Server.Once.Handle(function(_, n)
			runs += 1
			return dense(n * 100)
		end)
		local client = sim.As(alice)
		local results = {}
		-- One handler runs. The other two calls get the stored reply in
		-- the same Heartbeat.
		for i = 1, 3 do
			sim.Spawn(function()
				results[i] = client.Once.Invoke(13, { Key = "same" })
			end)
		end
		sim.Step(6)
		expect(runs).toBe(1)
		for i = 1, 3 do
			expect(#results[i]).toBe(N)
		end
		noBudgetFailures(sim, alice)
	end)

	it("values set in one Heartbeat are spread over frames at the frame head", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.BoxA.Set(dense(N))
		sim.Server.BoxB.Set(dense(N))
		sim.Server.BoxC.Set(dense(N))
		sim.Step(6)
		local client = sim.As(alice)
		expect(#client.BoxA.Get()).toBe(N)
		expect(#client.BoxB.Get()).toBe(N)
		expect(#client.BoxC.Get()).toBe(N)
		noBudgetFailures(sim, alice)
	end)

	it("a value larger than a frame completes, and the value behind it waits for the next frame", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.BoxBig.Set(bigValue())
		Harness.Frames(sim, 1)
		sim.Server.BoxA.Set(dense(N))
		sim.Step(6)
		local client = sim.As(alice)
		expect(#client.BoxBig.Get()).toBe(2801)
		expect(#client.BoxA.Get()).toBe(N)
		noBudgetFailures(sim, alice)
	end)
end)

describe("(d) one record above the ceiling is still refused at send", function()
	-- A 9,904-byte value costs 264,064 bytes of budget.
	local OVER = 3300
	it("Studio error (OnInvalid Error), live drop (OnInvalid Drop), both directions; later sends still work", function()
		expect(charge(OVER)).toBeGreaterThan(CEILING)
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local errs, drops, ups = {}, {}, {}
		sim.As(alice).OverError.On(counter(errs))
		sim.As(alice).OverDrop.On(counter(drops))
		sim.Server.OverUp.On(function(_, v)
			table.insert(ups, v)
		end)
		expect(function()
			sim.Server.OverError.Fire(alice, dense(OVER))
		end).toThrow("GenericBudget.OverError.Fire: the value could not be encoded")
		sim.Server.OverDrop.Fire(alice, dense(OVER))
		expect(dropped(sim, "OverDrop").Invalid).toBe(1)
		expect(function()
			sim.As(alice).OverUp.Fire(dense(OVER))
		end).toThrow("GenericBudget.OverUp.Fire: the value could not be encoded")
		sim.Step(2)
		expect(#errs + #drops + #ups).toBe(0)
		sim.Server.OverError.Fire(alice, dense(OVER - 100))
		sim.Server.OverDrop.Fire(alice, dense(OVER - 100))
		sim.As(alice).OverUp.Fire(dense(OVER - 100))
		sim.Step(4)
		expect(#errs).toBe(1)
		expect(#drops).toBe(1)
		expect(#ups).toBe(1)
		noBudgetFailures(sim, alice)
	end)
end)

describe("(e) a failed encode leaves the generic budget intact", function()
	it("a struct that fails after its t.Unknown field charged rolls back (direct and scratch pool)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = {}
		sim.As(alice).Strict.On(counter(got))
		-- Each attempt spends 104,064 bytes before n fails. Five attempts cost about
		-- twice the ceiling.
		for _ = 1, 5 do
			expect(function()
				sim.Server.Strict.Fire(alice, { blob = dense(1300), n = 300 })
			end).toThrow("GenericBudget.Strict.Fire")
			expect(function()
				sim.Server.Strict.FireList({ alice }, { blob = dense(1300), n = 300 })
			end).toThrow("GenericBudget.Strict.FireList")
		end
		sim.Server.Strict.Fire(alice, { blob = dense(1300), n = 1 })
		sim.Server.Strict.FireList({ alice }, { blob = dense(1300), n = 2 })
		sim.Step(4)
		expect(#got).toBe(2)
		expect(got[2].n).toBe(2)
		noBudgetFailures(sim, alice)
	end)
end)

-- With MaxRelFrame set to 1,024 the budget is max(4096, 16 x 1024), or 16,384 bytes per
-- frame, including datagrams.
local Low = Net.Define("GenericBudgetLow", {
	Rel = Net.ToClient(t.Unknown(4096)),
	Bcast = Net.ToClient(t.Unknown(4096), { Broadcast = "Always" }),
	Box = Net.Value(t.Unknown(1024)),
	Dgram = Net.ToClient(t.Unknown(900), { Delivery = "Unreliable" }),
	RelUp = Net.ToServer(t.Unknown(1024), { AllowUnknown = true, RateLimit = FAST }),
	DgramUp = Net.ToServer(t.Unknown(900), { AllowUnknown = true, RateLimit = FAST, Delivery = "Unreliable" }),
})
local LOW = { Server = { Limits = { MaxRelFrame = 1024 } } }
local LOW_CEILING = 16384

describe("a lowered Limits.MaxRelFrame lowers the per-frame ceiling", function()
	it("records that fit a frame by bytes but not by charge are split over frames and datagrams", function()
		-- Two 454-byte records fit a 1 KB frame or a datagram, but two charges of
		-- 12,064 bytes exceed the budget.
		expect(2 * charge(150)).toBeGreaterThan(LOW_CEILING)
		local sim = track.Loopback(Low, { Mode = "Integrity", Config = LOW })
		local alice = sim.Players[1]
		local rel, dgram, relUp, dgramUp = {}, {}, {}, {}
		local client = sim.As(alice)
		client.Rel.On(counter(rel))
		client.Dgram.On(counter(dgram))
		sim.Server.RelUp.On(function(_, v)
			table.insert(relUp, v)
		end)
		sim.Server.DgramUp.On(function(_, v)
			table.insert(dgramUp, v)
		end)
		for _ = 1, 2 do
			sim.Server.Rel.Fire(alice, dense(150))
			client.RelUp.Fire(dense(150))
		end
		sim.Step(4)
		-- With no other traffic this Heartbeat has 1,018 bytes of room for two
		-- datagrams.
		sim.Server.Dgram.Fire(alice, dense(150))
		sim.Server.Dgram.Fire(alice, dense(150))
		-- The client sends one datagram per flush, so give each record its own
		-- Heartbeat.
		client.DgramUp.Fire(dense(150))
		Harness.Frames(sim, 1)
		client.DgramUp.Fire(dense(150))
		sim.Step(4)
		expect(#rel).toBe(2)
		expect(#dgram).toBe(2)
		expect(#relUp).toBe(2)
		expect(#dgramUp).toBe(2)
		noBudgetFailures(sim, alice)
	end)

	it("a record that can never fit one frame is dropped by the flush, counted, and does not block the lane", function()
		-- The 904-byte and 874-byte records cost 24,064 and 23,264 bytes respectively.
		-- Both pass the protocol's per-record limit but exceed this frame's budget.
		expect(charge(290)).toBeGreaterThan(LOW_CEILING)
		local sim = track.Loopback(Low, { Mode = "Integrity", Config = LOW })
		local alice = sim.Players[1]
		local rel, bcast, dgram = {}, {}, {}
		local client = sim.As(alice)
		client.Rel.On(counter(rel))
		client.Bcast.On(counter(bcast))
		client.Dgram.On(counter(dgram))
		-- Send both whole and fragmented records by unicast and broadcast. The
		-- 904-byte record fits whole. The 3,904-byte record costs 104,064 bytes
		-- and needs fragments.
		sim.Server.Rel.Fire(alice, dense(300))
		sim.Server.Rel.Fire(alice, dense(1300))
		sim.Server.Rel.Fire(alice, dense(10))
		sim.Server.Bcast.FireAll(dense(300))
		sim.Server.Bcast.FireAll(dense(1300))
		sim.Server.Bcast.FireAll(dense(10))
		sim.Server.Dgram.Fire(alice, dense(290))
		sim.Server.Dgram.Fire(alice, dense(10))
		sim.Server.Box.Set(dense(300))
		sim.Step(6)
		expect(#rel).toBe(1)
		expect(#rel[1]).toBe(10)
		expect(#bcast).toBe(1)
		expect(#bcast[1]).toBe(10)
		expect(#dgram).toBe(1)
		expect(#dgram[1]).toBe(10)
		expect(client.Box.Get()).toBeNil()
		sim.Server.Box.Set(dense(10))
		sim.Step(4)
		expect(#client.Box.Get()).toBe(10)
		local stats = sim.Stats().Definitions
		expect(stats["GenericBudgetLow.Rel"].Dropped.Invalid).toBe(2)
		expect(stats["GenericBudgetLow.Bcast"].Dropped.Invalid).toBe(2)
		expect(stats["GenericBudgetLow.Dgram"].Dropped.Shed).toBe(1)
		expect(stats["GenericBudgetLow.Box"].Dropped.Invalid).toBe(1)
		noBudgetFailures(sim, alice)
	end)
end)
