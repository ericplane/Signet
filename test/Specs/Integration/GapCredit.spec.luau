--!nonstrict
-- After a stall the player gets credit for refill that spilled from full buckets. Each
-- token counts once. Datagrams that keep arriving while the reliable remote stalls must
-- leave its credit intact.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local PLENTY = { RateLimit = { PerSecond = 600, Burst = 1200 } }
local Game = Net.Define("GapCreditGame", {
	Blob = Net.ToServer(t.Buffer(4000), PLENTY),
	Hit = Net.ToServer(t.U8, PLENTY),
	Tap = Net.ToServer(t.U8, { Delivery = "Unreliable", RateLimit = PLENTY.RateLimit }),
	Move = Net.ToServer(t.U32, { Delivery = "Latest" }),
	Race = Net.ToServer(t.U32, { Delivery = "Unordered", RateLimit = { PerSecond = 60, Burst = 120 } }),
})

local Defaults = Harness.Internal.Defaults
local LIMITS, CAPS = Defaults.Config.Server.Limits, Defaults.Caps
local BYTES, EVENTS = LIMITS.RelBps * CAPS.BucketRefillServer, LIMITS.EventsPerSecond * CAPS.BucketRefillServer

local function start()
	local sim = track.Loopback(Game, {
		Mode = "Integrity",
		Players = 1,
		Manual = true,
		Seed = 5,
	})
	local alice = sim.Players[1]
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, alice)
	end, 600, "Ready")
	-- Release the entire backlog at once.
	sim._MockNet.C2SRate, sim._MockNet.C2SBurst = 1e6, 1e6
	Harness.Frames(sim, 120)
	return sim, alice
end

-- The test supplies the client's frames directly and leaves its local limits
-- out of the comparison.
local function modified(sim, player)
	for _, bucket in Harness.Client(sim, player).Client.Mirror do
		bucket.Rate, bucket.Cap, bucket.Tokens = 1e9, 1e9, 1e9
	end
end

-- Hold client sends on the chosen lane or on all lanes. The returned function releases
-- them with datagrams first.
local function hold(sim, player, only): (boolean?) -> ()
	local transport = Harness.Client(sim, player).Transport
	local fire, held = transport.FireServer, { U = {}, R = {} }
	transport.FireServer = function(lane, ...)
		if held[lane] == nil or (only ~= nil and lane ~= only) then
			return fire(lane, ...)
		end
		table.insert(held[lane], table.pack(lane, ...))
	end
	return function(over)
		if over then
			transport.FireServer = fire
		end
		for _, lane in { "U", "R" } do
			local frames = held[lane]
			held[lane] = {}
			for _, args in frames do
				fire(table.unpack(args, 1, args.n))
			end
		end
	end
end

describe("a client that does not keep the limits", function()
	it("gets no more bytes a second through with silences between its bursts", function()
		local sim, alice = start()
		modified(sim, alice)
		local heard = 0
		sim.Server.Blob.On(function(_, b)
			heard += buffer.len(b)
		end)
		local release = hold(sim, alice)
		local CYCLE = 320
		-- Each cycle sends 280,000 bytes in 5.33 seconds, or 52,500 bytes per second.
		local function cycle()
			for _ = 1, 14 do
				for _ = 1, 5 do
					sim.Forge(alice, "GapCreditGame.Blob", buffer.create(4000))
				end
				Harness.Frames(sim, 1)
			end
			release()
			Harness.Frames(sim, CYCLE - 14)
		end
		cycle()
		local before = heard
		for _ = 1, 8 do
			cycle()
		end
		expect(heard - before <= BYTES * (8 * CYCLE / 60 + CAPS.GapCreditMaxSeconds) + LIMITS.RelBpsBurst).toBe(true)
	end)

	it("gets no more events a second through with datagrams between its reliable bursts", function()
		local sim, alice = start()
		modified(sim, alice)
		local heard = 0
		local function on()
			heard += 1
		end
		sim.Server.Hit.On(on)
		sim.Server.Tap.On(on)
		local release = hold(sim, alice, "R")
		local CYCLE = 330
		local function cycle()
			for frame = 1, CYCLE do
				if frame <= 180 then
					-- Send a datagram with each frame's refill.
					for i = 1, 11 do
						sim.Forge(alice, "GapCreditGame.Tap", i % 256)
					end
				elseif frame <= 200 then
					for i = 1, 225 do
						sim.Forge(alice, "GapCreditGame.Hit", i)
					end
				elseif frame == 325 then
					release()
				end
				Harness.Frames(sim, 1)
			end
		end
		cycle()
		local before = heard
		for _ = 1, 6 do
			cycle()
		end
		local most = EVENTS * (6 * CYCLE / 60 + CAPS.GapCreditMaxSeconds) + LIMITS.EventsBurst
		expect(heard - before <= most).toBe(true)
		expect(heard - before > most / 2).toBe(true)
	end)

	it("gets five seconds' worth out of a server hitch inside its silence, not more", function()
		local sim, alice = start()
		modified(sim, alice)
		local heard = 0
		local function on()
			heard += 1
		end
		sim.Server.Hit.On(on)
		sim.Server.Tap.On(on)
		-- Wait for credit from the handshake gap to expire.
		Harness.Frames(sim, 720)
		sim.Stall(20)
		Harness.Frames(sim, 22)
		-- Send datagrams first so they can spend the stall credit while the reliable
		-- remote stays quiet.
		for i = 1, 200 do
			sim.Forge(alice, "GapCreditGame.Tap", i)
		end
		Harness.Frames(sim, 1)
		for _ = 1, 40 do
			for i = 1, 225 do
				sim.Forge(alice, "GapCreditGame.Hit", i)
			end
			Harness.Frames(sim, 1)
		end
		Harness.Frames(sim, 30)
		local most = EVENTS * (CAPS.GapCreditMaxSeconds + 72 / 60) + LIMITS.EventsBurst
		expect(heard <= most).toBe(true)
		expect(heard > most * 0.8).toBe(true)
	end)

	for _, kind in { "bytes", "events" } do
		it(`has one server stall's credit once: {kind}`, function()
			local sim, alice = start()
			modified(sim, alice)
			local heard = 0
			sim.Server.Blob.On(function(_, b)
				heard += buffer.len(b)
			end)
			sim.Server.Hit.On(function()
				heard += 1
			end)
			sim.Stall(320)
			for _ = 1, 40 do
				for i = 1, if kind == "bytes" then 2 else 225 do
					if kind == "bytes" then
						sim.Forge(alice, "GapCreditGame.Blob", buffer.create(4000))
					else
						sim.Forge(alice, "GapCreditGame.Hit", i)
					end
				end
				Harness.Frames(sim, 1)
			end
			Harness.Frames(sim, 280 + 6)
			local rate = if kind == "bytes" then BYTES else EVENTS
			local burst = if kind == "bytes" then LIMITS.RelBpsBurst else LIMITS.EventsBurst
			local most = rate * (CAPS.GapCreditMaxSeconds + 0.2) + burst
			expect(heard <= most).toBe(true)
			expect(heard > most * 0.8).toBe(true)
		end)
	end
end)

describe("a player whose reliable remote stood still for eight seconds", function()
	it("has all events taken though datagrams went on meanwhile", function()
		local sim, alice = start()
		local heard, sent, moves = 0, 0, 0
		sim.Server.Hit.On(function()
			heard += 1
		end)
		sim.Server.Move.On(function()
			moves += 1
		end)
		local release = hold(sim, alice, "R")
		for frame = 1, 480 do
			sim.As(alice).Move.Fire(frame)
			for i = 1, 6 do
				sim.As(alice).Hit.Fire(i)
				sent += 1
			end
			Harness.Frames(sim, 1)
		end
		expect(moves > 400).toBe(true)
		release(true)
		Harness.Frames(sim, 30)
		expect(heard).toBe(sent)
		expect(sim.Violations(alice)).toEqual({})
	end)

	it("loses no Unordered event when the late datagrams come first", function()
		local sim, alice = start()
		local heard, sent = {}, 0
		sim.Server.Race.On(function(_, i)
			heard[i] = (heard[i] or 0) + 1
		end)
		local release = hold(sim, alice)
		for _ = 1, 480 do
			sent += 1
			sim.As(alice).Race.Fire(sent)
			Harness.Frames(sim, 1)
		end
		release(true)
		Harness.Frames(sim, 30)
		expect(#heard).toBe(sent)
		for _, n in heard do
			expect(n).toBe(1)
		end
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)
end)
