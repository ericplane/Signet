--!nonstrict
-- A full backlog can lose reliable frames during a stall or a server hold. A Low
-- FrameRate strike requires more losses than a client can send with its burst, saved
-- timer credit and 30 s of silence. Honest losses must go unreported
-- even with custom limits.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Violations = require(ReplicatedStorage.Packages.Signet.Gate.Violations)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Game = Net.Define("FrameFlood", {
	Ping = Net.ToServer(t.U8),
	Many = Net.ToServer(t.U8, { RateLimit = { PerSecond = 500, Burst = 1200 } }),
})

-- In Off mode a copied frame stays valid, so the flood needs no modified client.
local function start(config: any?)
	local sim = track.Loopback(Game, { Mode = "Off", Players = 2, Seed = 4, Config = config })
	local heard = { n = 0 }
	sim.Server.Ping.On(function()
		heard.n += 1
	end)
	sim.Step(30)
	local mallory = sim.Players[1]
	local frames = Harness.CaptureC2S(sim, mallory, "R")
	sim.As(mallory).Ping.Fire(7)
	sim.Step(4)
	return sim, mallory, sim.Players[2], frames[#frames], heard
end

local function struck(sim, player, kind: string): number
	local n = 0
	for _, v in sim.Violations(player) do
		if v.Kind == kind then
			n += v.Count
		end
	end
	return n
end

describe("a flood of reliable frames", function()
	it("at 20 times RelFps strikes FrameRate Low, never quarantines, and costs another player nothing", function()
		local sim, mallory, bob, frame, heard = start()
		local bobSent = 0
		heard.n = 0
		for _ = 1, 14 * 60 do
			for _ = 1, 20 do
				sim.Inject(mallory, "R", frame)
			end
			sim.As(bob).Ping.Fire(1)
			bobSent += 1
			Harness.Frames(sim, 1)
		end
		sim.Step(30)
		local ps = Harness.PlayerState(sim, mallory)
		expect(ps.InboundLost > 1000).toBe(true)
		expect(struck(sim, mallory, "FrameRate") >= 1).toBe(true)
		expect(sim.ServerNet.Server.IsQuarantined(mallory)).toBe(false)
		local score = sim.ServerNet.Server.Score(mallory)
		expect(score >= 1 and score <= 24).toBe(true)
		expect(#sim.Violations(bob)).toBe(0)
		expect(heard.n >= bobSent).toBe(true)
		-- The bound allows 14 s at 66 frames/s, a burst of 300 and a backlog of 600.
		expect(heard.n - bobSent <= 14 * 66 + 300 + 600).toBe(true)
	end)

	it("of 1,500 frames that come in one second is not struck: a stall's frames come at once", function()
		local sim, mallory, _, frame = start()
		Harness.Frames(sim, 600)
		for _ = 1, 60 do
			for _ = 1, 25 do
				sim.Inject(mallory, "R", frame)
			end
			Harness.Frames(sim, 1)
		end
		Harness.Frames(sim, 900)
		expect(Harness.PlayerState(sim, mallory).InboundLost > 0).toBe(true)
		expect(struck(sim, mallory, "FrameRate")).toBe(0)
		expect(sim.ServerNet.Server.Score(mallory)).toBe(0)
	end)

	it("is not one when a player who sends every frame is held back for 25 s: frames lost, nothing reported", function()
		local sim, mallory, _, frame = start({ Server = { HandlerCpu = { PerSecond = 0.002, Burst = 0.05 } } })
		local ps = Harness.PlayerState(sim, mallory)
		-- At 2 ms/s, a handler that exceeds its budget by 50 ms incurs a 25 s hold in
		-- Gate/Shield.Debt.
		Buckets(ps).CpuUntil = Harness.Server(sim).Clock.Now() + 25
		for _ = 1, 20 * 60 do
			sim.Inject(mallory, "R", frame) -- one frame per Heartbeat
			Harness.Frames(sim, 1)
		end
		-- The handshake requested on overflow drops the rest, so fewer than 600 losses
		-- can appear here.
		expect(ps.InboundLost > 0).toBe(true)
		expect(sim.Violations(mallory)).toEqual({})
		expect(sim.ServerNet.Server.Score(mallory)).toBe(0)
	end)

	it("is one from the frame on that no honest client can have sent, and is counted again after as many", function()
		for _, limits in { { RelFps = 60, FlushHz = 60 }, { RelFps = 10, FlushHz = 60 }, { RelFps = 90, FlushHz = 30 } } do
			limits.RelFpsBurst, limits.UnrelFps, limits.UnrelBps = 300, 90, 65536
			local sim, mallory = start({ Server = { Limits = limits } })
			local rt, ps = Harness.Server(sim), Harness.PlayerState(sim, mallory)
			local rate, now = math.max(limits.RelFps, limits.FlushHz), rt.Clock.Now()
			local function lose(n: number)
				for _ = 1, n do
					Violations.FrameLost(rt, ps, now)
				end
				return ps.Strikes.FrameRate or 0
			end
			local most = 300 + 3 * 8 + 30 * rate
			expect(lose(most)).toBe(0)
			-- Allow another second's worth of frames before crossing the limit.
			now += 1
			expect(lose(rate)).toBe(0)
			expect(lose(1)).toBe(1)
			expect(lose(most)).toBe(1)
			expect(lose(1)).toBe(2)
		end
	end)

	for i, case in
		{
			{ Fps = 12, Limits = { RelFps = 12, RelFpsBurst = 1, FlushHz = 12 } },
			{ Fps = 144, Limits = { RelFps = 12, RelFpsBurst = 1, FlushHz = 12 } },
			{ Fps = 240, Limits = { RelFps = 60, RelFpsBurst = 1, FlushHz = 60 } },
			{ Fps = 144, Limits = { RelFps = 10, RelFpsBurst = 4, FlushHz = 60 } },
			{ Fps = 75, Limits = { RelFps = 90, RelFpsBurst = 40, FlushHz = 30 } },
		}
	do
		local limits, mode = case.Limits, Harness.Modes[i % 2 + 1]
		local name =
			`{limits.RelFps} frames, burst {limits.RelFpsBurst}, {limits.FlushHz} flushes, {case.Fps} FPS, {mode}`
		it(`is not one when all that a client may send comes 30 s late, and at once: {name}`, function()
			limits.EventsPerFrame, limits.EventsPerSecond, limits.EventsBurst = 1, 3000, 4000
			local sim =
				track.Loopback(Game, { Mode = mode, Players = 1, Seed = i, Config = { Server = { Limits = limits } } })
			local alice, net = sim.Players[1], sim._MockNet
			local transport = Harness.Client(sim, alice).Transport
			local fire, left = transport.FireServer, {}
			sim.Server.Many.On(function() end)
			sim.Step(60)
			net.SubFrame = true
			Harness.ClientFps(sim, alice, case.Fps)
			transport.FireServer = function(lane, ...)
				if lane == "R" then
					table.insert(left, net.Now)
				end
				return fire(lane, ...)
			end
			for tick = 1, 34 * 60 do
				-- A second of silence lets the timer save up credit.
				if tick % 120 > 62 then
					for v = 1, 3 do
						sim.As(alice).Many.Fire(v)
					end
				end
				Harness.Frames(sim, 1)
			end
			transport.FireServer = fire
			local rt, ps, starts = Harness.Server(sim), Harness.PlayerState(sim, alice), 0
			for k = 1, #left do
				-- Begin each run after a quiet stretch.
				if k == 1 or left[k] - left[k - 1] > 0.3 then
					starts += 1
					ps.LostFrames = nil
					for j = k, #left do
						Violations.FrameLost(rt, ps, math.max(left[j], left[k] + 30))
					end
				end
			end
			expect(left[#left] - left[1]).toBeGreaterThan(31)
			expect({ starts > 0, ps.Strikes.FrameRate or 0 }).toEqual({ true, 0 })
		end)
	end

	for _, mode in Harness.Modes do
		-- Every case loses frames for several seconds even though an unmodified client
		-- sends within its limits.
		it(`is not one when FlushHz lets a client send more frames than RelFps ({mode})`, function()
			local sim = track.Loopback(Game, {
				Mode = mode,
				Players = 1,
				Seed = 17,
				Config = { Server = { Limits = { RelFps = 10, RelFpsBurst = 20 } } },
			})
			local alice = sim.Players[1]
			sim.Step(60)
			for _ = 1, 45 * 60 do
				sim.As(alice).Ping.Fire(1)
				Harness.Frames(sim, 1)
			end
			expect(Harness.PlayerState(sim, alice).InboundLost).toBeGreaterThan(500)
			expect(struck(sim, alice, "FrameRate")).toBe(0)
		end)

		it(`is not one when a client held back spends a large burst its limits allow ({mode})`, function()
			local sim = track.Loopback(Game, {
				Mode = mode,
				Players = 1,
				Seed = 17,
				Config = {
					Server = {
						Limits = { RelFpsBurst = 4000, EventsPerFrame = 1 },
						HandlerCpu = { PerSecond = 0.002, Burst = 0.05 },
					},
				},
			})
			local alice = sim.Players[1]
			sim.Step(60)
			Buckets(Harness.PlayerState(sim, alice)).CpuUntil = Harness.Server(sim).Clock.Now() + 25
			for _ = 1, 18 * 60 do
				for i = 1, 4 do
					sim.As(alice).Many.Fire(i)
				end
				Harness.Frames(sim, 1)
			end
			expect(Harness.PlayerState(sim, alice).InboundLost).toBeGreaterThan(2000)
			expect(struck(sim, alice, "FrameRate")).toBe(0)
		end)

		it(
			`is not one when the frames of 20 s of silence trickle in to a server that holds them back ({mode})`,
			function()
				local sim = track.Loopback(Game, {
					Mode = mode,
					Players = 1,
					Seed = 17,
					Config = { Server = { HandlerCpu = { PerSecond = 0.002, Burst = 0.05 } } },
				})
				local alice = sim.Players[1]
				sim.Step(60)
				local transport = Harness.Client(sim, alice).Transport
				local fire, queue, nextOut = transport.FireServer, {}, 1
				transport.FireServer = function(...)
					table.insert(queue, table.pack(...))
				end
				for _ = 1, 20 * 60 do
					sim.As(alice).Ping.Fire(1)
					Harness.Frames(sim, 1)
				end
				Buckets(Harness.PlayerState(sim, alice)).CpuUntil = Harness.Server(sim).Clock.Now() + 25
				for i = 1, 14 * 60 do
					sim.As(alice).Ping.Fire(1)
					-- Two frames per tick and a third every fourth tick deliver 135 per
					-- second in order.
					for _ = 1, if i % 4 == 0 then 3 else 2 do
						local args = queue[nextOut]
						if args ~= nil then
							fire(table.unpack(args, 1, args.n))
							nextOut += 1
						end
					end
					Harness.Frames(sim, 1)
				end
				transport.FireServer = fire
				expect(Harness.PlayerState(sim, alice).InboundLost).toBeGreaterThan(500)
				expect(struck(sim, alice, "FrameRate")).toBe(0)
			end
		)
	end
end)
