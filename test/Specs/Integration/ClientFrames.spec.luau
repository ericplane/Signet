--!nonstrict
-- A single client flush can split its backlog across several reliable frames.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local MockNet = Harness.MockNet
local t = Net.T
local Caps = require(Signet.Core.Defaults).Caps

local Bundle = Net.Define("IntegrationClientFrames", {
	-- Include the burst index in each payload so the receiver can check order.
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
	Burst = Net.ToServerArgs(function(index: number, value: number) end, {
		Hot = true,
		RateLimit = { PerSecond = 600, Burst = 65535 },
	})(t.U16, t.F32),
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
			RpcInFlightTotal = 64,
		},
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
		BacklogSoft = 8388608,
		BacklogHard = 33554432,
		MemoryCeiling = 67108864,
	},
}

local function config(base, limits)
	local out = { Server = {} }
	for key, value in (if base then base.Server else {}) do
		out.Server[key] = value
	end
	if base or limits then
		out.Server.Limits = table.clone(if base then base.Server.Limits else {})
		for key, value in limits or {} do
			out.Server.Limits[key] = value
		end
	end
	return out
end

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- Each MockNet frame covers one client Heartbeat and one flush. Record when each R
-- frame leaves.
local function captureR(sim, player)
	local net = sim._MockNet
	local transport = Harness.Client(sim, player).Transport
	local out = { Frames = {}, At = {} }
	local fire = transport.FireServer
	transport.FireServer = function(lane, frame, ...)
		if lane == "R" and typeof(frame) == "buffer" then
			local copy = buffer.create(buffer.len(frame))
			buffer.copy(copy, 0, frame)
			table.insert(out.Frames, copy)
			table.insert(out.At, MockNet.Frame(net))
		end
		return fire(lane, frame, ...)
	end
	-- Return the number of R frames per flush, indexed by MockNet frame.
	function out.PerFlush()
		local per = {}
		for _, at in out.At do
			per[at] = (per[at] or 0) + 1
		end
		return per
	end
	return out
end

local function received(sim)
	local got = {}
	sim.Server.Burst.On(function(_player, index)
		table.insert(got, index)
	end)
	return got
end

local function security(sim, key)
	return Harness.Security(Harness.Server(sim))[key] or 0
end

local function inOrder(got, n)
	expect(#got).toBe(n)
	for i = 1, n do
		if got[i] ~= i then
			expect(`event {i} arrived as {tostring(got[i])}`).toBe(`event {i} arrived as {i}`)
		end
	end
end

describe("a client backlog leaves in several frames of one flush", function()
	for _, mode in Harness.Modes do
		for _, limits in { "shipped", "raised" } do
			it(
				`a 1,000-event burst leaves in one flush of 4 frames and arrives in order ({limits} limits, Mode {mode})`,
				function()
					local sim = track.Loopback(
						Bundle,
						{ Mode = mode, Config = config(if limits == "raised" then RAISED else nil) }
					)
					local alice = sim.Players[1]
					local up = captureR(sim, alice)
					local got = received(sim)
					local server = Harness.Server(sim)
					local perFrame = server.Config.Server.Limits.EventsPerFrame
					local deferred, drops = security(sim, "InboundDeferred"), security(sim, "GateDrops.R")
					local client = sim.As(alice)
					for i = 1, 1000 do
						client.Burst.Fire(i, i / 8)
					end
					Harness.Frames(sim, 1)
					expect(#up.Frames).toBe(math.ceil(1000 / perFrame))
					expect(up.PerFlush()[up.At[1]]).toBe(#up.Frames)
					if mode == "Integrity" then
						-- The seq8 must advance across frames in the same flush.
						for k = 2, #up.Frames do
							expect(buffer.readu8(up.Frames[k], 0)).toBe((buffer.readu8(up.Frames[1], 0) + k - 1) % 256)
						end
					end
					Harness.Frames(sim, 2)
					inOrder(got, 1000)
					expect(#sim.Violations(alice)).toBe(0)
					expect(security(sim, "InboundDeferred")).toBe(deferred)
					expect(security(sim, "GateDrops.R")).toBe(drops)
				end
			)
		end

		it(`stops a flush at Caps.ClientFramesPerFlush and sends the rest in the next (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Config = config(RAISED, { EventsPerFrame = 8 }) })
			local alice = sim.Players[1]
			local up = captureR(sim, alice)
			local got = received(sim)
			local client = sim.As(alice)
			local n = 8 * Caps.ClientFramesPerFlush + 16
			-- Keep each step to one flush on the Heartbeat.
			Harness.Late(Harness.Client(sim, alice))
			for i = 1, n do
				client.Burst.Fire(i, 0)
			end
			Harness.Frames(sim, 1)
			expect(#up.Frames).toBe(Caps.ClientFramesPerFlush)
			Harness.Frames(sim, 1)
			expect(#up.Frames).toBe(Caps.ClientFramesPerFlush + 2)
			Harness.Frames(sim, 2)
			inOrder(got, n)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it(
			`a sustained flood stays within the frame mirror: the server's frame bucket never runs dry (Mode {mode})`,
			function()
				-- Small frames and a small burst let the flood exhaust the frame budget
				-- within a second.
				local limits = { EventsPerFrame = 8, RelFps = 60, RelFpsBurst = 60 }
				local sim = track.Loopback(Bundle, { Mode = mode, Config = config(RAISED, limits) })
				local alice = sim.Players[1]
				local up = captureR(sim, alice)
				local got = received(sim)
				local ps = Harness.PlayerState(sim, alice)
				local mirror = Harness.Client(sim, alice).Client.Mirror.RFrames
				expect(mirror.Cap).toBeCloseTo(60 * Caps.BucketRefillClientMirror, 6)
				local deferred = security(sim, "InboundDeferred")
				local client = sim.As(alice)
				local fired, flushes, lowest = 0, 0, math.huge
				local first = #up.Frames
				-- For one second each Heartbeat queues enough events for four frames.
				for _ = 1, 60 do
					for _ = 1, 32 do
						fired += 1
						client.Burst.Fire(fired, 0)
					end
					Harness.Frames(sim, 1)
					flushes += 1
					lowest = math.min(lowest, Buckets(ps).RFrames.Tokens)
				end
				local sent = #up.Frames - first
				-- Each frame costs a mirror token. Only the first frame of a flush may
				-- leave with less than a whole token.
				expect(sent <= math.ceil(mirror.Cap) + flushes + 1).toBe(true)
				expect(sent > flushes + 30).toBe(true)
				for _, count in up.PerFlush() do
					expect(count <= Caps.ClientFramesPerFlush).toBe(true)
				end
				expect(lowest >= 1).toBe(true)
				expect(security(sim, "InboundDeferred")).toBe(deferred)
				-- After the flood, the backlog must drain in order without strikes,
				-- drops or deferrals.
				Harness.StepUntil(sim, function()
					lowest = math.min(lowest, Buckets(ps).RFrames.Tokens)
					return #got == fired
				end, 900, "the flood delivered")
				inOrder(got, fired)
				expect(#sim.Violations(alice)).toBe(0)
				expect(security(sim, "InboundDeferred")).toBe(deferred)
				expect(lowest >= 1).toBe(true)
			end
		)

		it(`a steady one-frame-a-flush stream leaves the frame burst for the next backlog (Mode {mode})`, function()
			-- Steady sends at RelFps must not drain the mirror faster than it refills.
			local sim = track.Loopback(Bundle, { Mode = mode, Config = config(RAISED, { RelFpsBurst = 30 }) })
			local alice = sim.Players[1]
			local up = captureR(sim, alice)
			local got = received(sim)
			local client = sim.As(alice)
			local fired = 0
			for _ = 1, 360 do
				fired += 1
				client.Burst.Fire(fired, 0)
				Harness.Frames(sim, 1)
			end
			expect(#up.Frames).toBe(360)
			local before = #up.Frames
			for _ = 1, 1000 do
				fired += 1
				client.Burst.Fire(fired, 0)
			end
			Harness.Frames(sim, 1)
			expect(#up.Frames - before).toBe(4)
			Harness.Frames(sim, 2)
			inOrder(got, fired)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it(`a server whose RelFps is below FlushHz gets one frame a flush (Mode {mode})`, function()
			-- A 60 Hz timer can overrun a server bucket configured for
			-- 30 frames per second.
			local sim = track.Loopback(Bundle, { Mode = mode, Config = config(RAISED, { RelFps = 30 }) })
			local alice = sim.Players[1]
			expect(Harness.Server(sim).Config.Server.Limits.FlushHz).toBe(60)
			local up = captureR(sim, alice)
			local got = received(sim)
			local client = sim.As(alice)
			local first = #up.Frames
			Harness.Late(Harness.Client(sim, alice))
			for i = 1, 1000 do
				client.Burst.Fire(i, 0)
			end
			for k = 1, 4 do
				Harness.Frames(sim, 1)
				expect(#up.Frames - first).toBe(k)
			end
			Harness.Frames(sim, 2)
			expect(#up.Frames - first).toBe(4)
			inOrder(got, 1000)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)
