--!nonstrict
-- A 240 FPS client sends the benchmark's S3 stream of five small reliable events per
-- Heartbeat. MockNet.SubFrame gives each Heartbeat its own time so we can measure when
-- the server receives each flush after the one-way delay.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local MockNet = Harness.MockNet
local t = Net.T
local Slot = Harness.Slot

local Bundle = Net.Define("IntegrationPhaseLoop", {
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
	Small = Net.ToServerArgs(function(id: number, value: number) end, {
		Hot = true,
		RateLimit = { PerSecond = 65535, Burst = 65535 },
	})(t.U8, t.F32),
	Look = Net.ToServer(t.U8, { Delivery = "Unreliable", RateLimit = { PerSecond = 1000, Burst = 1000 } }),
})

local P = 1 / 60
-- Loopback allows 600 frames for the handshake and 8 to settle. Starting after frame
-- 608 makes server times round to the same stamps however many CPU slices the handshake
-- takes.
local START = 620
local MARGIN = 0.0001 -- tolerance above Lo for a retest
local Caps = Harness.Internal.Defaults.Caps
local Phase = require(ReplicatedStorage.Packages.Signet.Sched.Phase)
local Tab = require(ReplicatedStorage.Packages.Signet.Sched.Tab)

-- Use the raised limits from bench/src/Server/SignetConfig without its real-time CPU
-- budgets.
local function config(flush)
	return {
		Server = {
			ClientFlush = flush,
			Limits = {
				RelFps = 120,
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
			ShieldCpu = math.huge,
		},
	}
end

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- At server frame START, wait offset client Heartbeats and send five numbered events
-- per Heartbeat. Measure seconds from the first event.
local function loop(flush, delay, offset)
	local sim = track.Loopback(Bundle, { Config = config(flush), Conditions = { Latency = delay } })
	local net = sim._MockNet
	local player = sim.Players[1]
	local rt = Harness.Client(sim, player)
	local c = {
		Sim = sim,
		Net = net,
		Rt = rt,
		Beat = 0,
		From = math.huge,
		Until = math.huge,
		Fired = {},
		Delay = {},
		Got = {},
		Seen = 0,
		Frames = {},
		Steps = {},
		Samples = 0,
		Records = {},
	}
	local face = sim.As(player)
	local read = 0
	rt.Scheduler.OnHeartbeat(function()
		c.Beat += 1
		-- The rings hold only 256 frames, so read each R frame's target and kind on the
		-- Heartbeat after it leaves.
		local ph = rt.Client.Phase
		while read < #c.Frames do
			read += 1
			local f = c.Frames[read]
			local i = f.Seq % 256 + 1
			if ph ~= nil and ph[Slot.SENTAT][i] == f.At then
				f.Target, f.Kind = ph[Slot.TARGET][i], ph[Slot.EXTRA][i]
			elseif ph == nil or #ph[Slot.SENTAT] == 0 then
				f.Target, f.Kind = 0, -1 -- no ask sent yet
			else
				f.Target, f.Kind = 0, false -- missing from the rings
			end
		end
		-- Record each PHASE received since the last Heartbeat with the Hold it sets.
		if ph ~= nil and ph[Slot.SAMPLES] ~= c.Samples then
			c.Samples = ph[Slot.SAMPLES]
			table.insert(c.Records, { At = MockNet.Now(net), Hold = ph[Slot.HOLD] })
		end
		if c.Beat >= c.From and c.Beat < c.Until then
			local now = MockNet.Now(net)
			c.Start = c.Start or now
			for _ = 1, 5 do
				local k = #c.Fired + 1
				c.Fired[k] = now
				c.Delay[k] = net.Latency
				face.Small.Fire(k % 256, k)
			end
		end
	end)
	sim.Server.Small.On(function(_, id, k)
		if id == k % 256 and c.Fired[k] ~= nil and c.Got[k] == nil then
			c.Got[k] = MockNet.Frame(net)
			c.Seen += 1
		else
			c.Wrong = k
		end
	end)
	local fire = rt.Transport.FireServer
	rt.Transport.FireServer = function(lane, ...)
		if lane == "R" then
			local ph = rt.Client.Phase
			table.insert(c.Frames, {
				At = MockNet.Now(net),
				Seq = rt.Client.TxR.Seq,
				Delay = net.Latency,
				Lo = ph and ph[Slot.LO],
				Retest = ph and ph[Slot.RETESTS],
			})
		end
		return fire(lane, ...)
	end
	-- Reliable frames arrive in order, so the nth arrival belongs to the nth send.
	local slot = net.ServerHandlers.R[1]
	local onR = slot.Fn
	slot.Fn = function(...)
		table.insert(c.Steps, MockNet.Frame(net))
		return onR(...)
	end
	local function window(from, to, at)
		return at >= c.Start + from and at < c.Start + to
	end
	-- The send time plus the delay gives the first reachable server frame. Average the
	-- extra frames each event in [from, to) waits. Call c.Stop first so every event has
	-- arrived.
	function c.Added(from, to)
		local sum, n = 0, 0
		for k, at in c.Fired do
			if window(from, to, at) then
				if c.Got[k] == nil then
					error(`event {k} of [{from}, {to}) never arrived`)
				end
				sum += c.Got[k] - math.ceil((at + c.Delay[k] - 1e-9) / net.Dt)
				n += 1
			end
		end
		if n == 0 then
			error(`no events in [{from}, {to})`)
		end
		return sum / n
	end
	-- Require at least one R frame in [from, to). Compare flushes with their targets
	-- and collect probes separately. Timer frames have no target, so compare them with
	-- the first server frame they can reach.
	function c.Count(from, to)
		local out = { Frames = 0, Judged = 0, Late = 0, Early = 0, Probes = {}, Timer = 0, TimerLate = 0 }
		for k, f in c.Frames do
			if window(from, to, f.At) then
				if c.Steps[k] == nil or f.Target == nil then
					error(`R frame {k} of [{from}, {to}) never arrived`)
				elseif f.Kind == false then
					error(`R frame {k} of [{from}, {to}) is not in the rings`)
				end
				out.Frames += 1
				local landed = c.Steps[k] * net.Dt
				if f.Target == 0 then
					out.Timer += 1
					if c.Steps[k] ~= math.ceil((f.At + f.Delay - 1e-9) / net.Dt) then
						out.TimerLate += 1
					end
				elseif f.Kind == 2 then
					table.insert(out.Probes, {
						At = f.At - c.Start,
						Retest = f.Target - f.At <= f.Lo + MARGIN, -- within the margin above Lo
						Every = f.Retest,
					})
				elseif f.Kind == 0 then
					out.Judged += 1
					if landed > f.Target + P / 2 then
						out.Late += 1
					elseif landed < f.Target - P / 2 then
						out.Early += 1
					end
				end
			end
		end
		if out.Frames == 0 then
			error(`no R frames in [{from}, {to})`)
		end
		return out
	end
	function c.Run(seconds)
		Harness.Frames(sim, math.floor(seconds * 60 + 0.5))
	end
	-- Stop sending and drain every event and R frame before reading the results.
	function c.Stop()
		c.Until = c.Beat + 1
		for _ = 1, 120 do
			if #c.Steps == #c.Frames and read == #c.Frames and c.Seen == #c.Fired then
				break
			end
			Harness.Frames(sim, 1)
		end
		expect(c.Wrong).toBe(nil) -- each delivery matches a single send
		expect(#c.Fired > 0 and c.Seen == #c.Fired).toBe(true)
		expect(read).toBe(#c.Frames)
		expect(#c.Steps).toBe(#c.Frames)
	end
	expect(MockNet.Frame(net) <= START).toBe(true)
	for _ = 1, START do
		if MockNet.Frame(net) >= START then
			break
		end
		Harness.Frames(sim, 1)
	end
	net.SubFrame = true
	Harness.ClientFps(sim, player, 240)
	c.From = c.Beat + 1 + (offset or 0)
	return c
end

-- At 240 FPS the Heartbeats keep their positions. Find the lead time of the last one
-- that can reach the server after this delay.
local function reach(delay: number): number
	return math.ceil(delay * 240 - 1e-6) / 240
end

describe("the phase flush in a closed loop (MockNet SubFrame)", function()
	it(
		"lands each flush in the server frame it aims at, adding less delay than the timer wherever it starts",
		function()
			for _, delay in { 0.003, 0.05 } do
				local phase, timer = 0, 0
				for offset = 0, 3 do
					local c = loop("Phase", delay, offset)
					c.Run(4)
					c.Stop()
					local n = c.Count(2, 4)
					local line = string.format("%.0f ms +%d: late %d, early %d", delay * 1e3, offset, n.Late, n.Early)
					expect(line).toBe(string.format("%.0f ms +%d: late 0, early 0", delay * 1e3, offset))
					expect(n.Judged >= 100).toBe(true)
					-- At 240 FPS, 50 ms spans 12 Heartbeats. A PHASE shifts Grid by
					-- about half a stamp, measured at 44 to 53 microseconds. When Aim
					-- is that close to the last usable Heartbeat's lead, the cutoff can
					-- exclude it. Its frame still arrives on time with target 0, like a
					-- timer frame.
					expect(n.Timer <= (if delay == 0.05 then ({ 0, 2, 2, 1 })[offset + 1] else 0)).toBe(true)
					expect(n.TimerLate).toBe(0)
					local added = c.Added(2, 4)
					local other = loop("Timer", delay, offset)
					other.Run(4)
					other.Stop()
					local was = other.Added(2, 4)
					-- The timer keeps its initial offset of 0 to 3 Heartbeats past the
					-- last one that can reach the server frame. At offset 0 the phase
					-- flush ties it.
					expect(added <= 0.05 and added <= was + 0.01).toBe(true)
					phase += added
					timer += was
				end
				expect(phase / 4 <= 0.03 and timer / 4 >= 0.35).toBe(true)
			end
		end
	)

	it("finds the lead by probes within two seconds, and probes no more once it is found", function()
		for _, delay in { 0.003, 0.05 } do
			local c = loop("Phase", delay)
			c.Run(2)
			local ph = c.Rt.Client.Phase
			local aim, lo = ph[Slot.AIM], ph[Slot.LO]
			c.Run(1)
			c.Stop()
			local first, then_ = c.Count(0, 2), c.Count(2, 3)
			expect(#first.Probes >= 1 and #first.Probes <= 30).toBe(true)
			expect(#then_.Probes).toBe(0)
			-- By 2 seconds Aim must exceed the next Heartbeat's lead because that one
			-- misses. It can exceed the last usable lead by at most PhaseMissStep.
			expect(aim > reach(delay) - 1 / 240 and aim <= reach(delay) + Caps.PhaseMissStep).toBe(true)
			expect(lo < delay).toBe(true)
		end
	end)

	it(
		"after a delay that rose, misses until the next PHASE asked; then holds its probes and retests at or below Lo",
		function()
			for _, delay in { 0.003, 0.05 } do
				local c = loop("Phase", delay)
				c.Run(3)
				local ph = c.Rt.Client.Phase
				local every = ph[Slot.RETESTS]
				MockNet.SetConditions(c.Net, { Latency = delay + 0.002 })
				c.Run(3)
				local retest, hold = ph[Slot.RETESTS], ph[Slot.HOLD] - c.Start
				-- Restore the original delay after 3 seconds of extra latency.
				MockNet.SetConditions(c.Net, { Latency = delay })
				c.Run(19)
				c.Stop()
				-- A steady stream asks once per PhaseEvery and keeps missing until a
				-- PHASE reports the misses. Find the first reply that sets the Hold
				-- seen at 6 seconds. That reply reports the last misses.
				local told = nil
				for _, r in c.Records do
					if told == nil and r.Hold - c.Start == hold then
						told = r.At - c.Start
					end
				end
				expect(hold > 3 and told ~= nil and told > hold and told < 4.2).toBe(true)
				local missed, after = c.Count(3, told), c.Count(told, 6)
				expect(missed.Late > 0 and after.Late == 0 and after.Judged >= 100).toBe(true)
				expect(c.Added(told, 6)).toBe(0)
				expect(retest).toBe(2 * every) -- the report of misses doubles the interval
				-- PROBE_HOLD suppresses probes for 10 seconds after the last miss. A
				-- retest at or below Lo follows immediately. Each later retest must
				-- wait at least Retest after the preceding probe.
				local probes = c.Count(hold, 25).Probes
				expect(#probes >= 2).toBe(true)
				expect(probes[1].At > hold + 10 - 0.01 and probes[1].At < hold + 10 + 0.1).toBe(true)
				expect(probes[1].Retest).toBe(true)
				local retests = 1
				for k = 2, #probes do
					if probes[k].Retest then
						retests += 1
						expect(probes[k].At - probes[k - 1].At > probes[k].Every - 0.01).toBe(true)
					end
				end
				expect(retests >= 2).toBe(true)
			end
		end
	)

	it("tells it in Net.Stats().Phase: each Heartbeat once, asks answered, the probes, misses once it rose", function()
		local stats = Harness.Internal.Runtime.Stats
		local beats = { "Idle", "Wait", "Flush", "Late", "Probe", "Second", "Sparse", "Stale", "Slow" }
		local c = loop("Phase", 0.003)
		c.Run(2)
		local a, beatA = stats(c.Rt).Phase, c.Beat
		c.Run(2)
		local b, beatB = stats(c.Rt).Phase, c.Beat
		MockNet.SetConditions(c.Net, { Latency = 0.005 })
		c.Run(2)
		c.Stop()
		c.Run(0.1) -- allow the last replies to arrive
		local z = stats(c.Rt).Phase
		local ph = c.Rt.Client.Phase
		-- After 2 seconds the stream settles. For the next 2 seconds count each
		-- Heartbeat once. Expect one flush per server frame, with waits or a second
		-- send between flushes. No frame should miss or fall back to the timer.
		local sum, others, steady = 0, {}, { Wait = true, Flush = true, Second = true, Probe = true }
		for _, name in beats do
			sum += b[name] - a[name]
			if b[name] ~= a[name] and not steady[name] then
				table.insert(others, name)
			end
		end
		expect(sum).toBe(beatB - beatA)
		expect(table.concat(others, ", ")).toBe("")
		expect(b.Flush - a.Flush >= 100 and b.Flush - a.Flush <= 121).toBe(true)
		expect(b.Misses - a.Misses).toBe(0)
		expect(z.Misses > b.Misses).toBe(true)
		-- Every ask gets an answer and every answer counts as a sample. The probe count
		-- must match the rings.
		expect(z.Answers).toBe(z.Asks)
		expect(z.Answers).toBe(ph[Slot.SAMPLES])
		expect(z.Probe).toBe(#c.Count(0, math.huge).Probes)
		expect({ z.AimMs, z.LoMs }).toEqual({ ph[Slot.AIM] * 1000, ph[Slot.LO] * 1000 })
		expect(c.Sim.Stats().Phase).toBe(nil)
	end)

	-- Include the decision that the next Heartbeat adds to the counts for Phase.Due.
	local function decided(T): { number }
		local out = {}
		for code = Phase.WAIT, Phase.STALE do
			local slot = Slot.COUNTS + code
			out[code] = T[slot] + (if T[Slot.COUNTED] == slot then 1 else 0)
		end
		return out
	end

	-- Run the client at the requested frame rate. Fires records each frame with its
	-- Heartbeat number and the decision for that Heartbeat.
	local function stream(mode: string, fps: number)
		local sim = track.Loopback(Bundle, { Mode = mode, Config = config("Phase"), Conditions = { Latency = 0.003 } })
		local player = sim.Players[1]
		local rt, face = Harness.Client(sim, player), sim.As(player)
		local s = { Sim = sim, Rt = rt, Face = face, Beats = 0, Fires = {} }
		sim.Server.Small.On(function() end)
		sim.Server.Look.On(function() end)
		Harness.Frames(sim, START - MockNet.Frame(sim._MockNet))
		sim._MockNet.SubFrame = true
		Harness.ClientFps(sim, player, fps)
		local fire = rt.Transport.FireServer
		rt.Transport.FireServer = function(lane, ...)
			local code = nil
			for i, n in decided(rt.Tab) do
				if s.Before ~= nil and n > s.Before[i] then
					code = i
				end
			end
			-- A probe is recorded after it leaves, so its timestamp first appears on
			-- the following datagram.
			local noted = rt.Tab[Slot.PROBED] == rt.ServerTimeNow
			table.insert(s.Fires, { Lane = lane, Beat = s.Beats, Code = code, Noted = noted })
			return fire(lane, ...)
		end
		return s
	end

	-- Queue an event and a datagram before Signet's Heartbeat handler so the same flush
	-- can take both.
	local function both(s, credit: number?)
		table.insert(s.Sim._MockNet.Conns[s.Sim.Players[1]].Endpoint.Heartbeats, 1, function()
			s.Beats += 1
			Tab.CatchUp(s.Rt)
			s.Before = decided(s.Rt.Tab)
			s.Rt.Tab[Slot.CREDIT] = math.min(s.Rt.Tab[Slot.CREDIT], credit or math.huge)
			s.Face.Small.Fire(s.Beats % 256, 1)
			s.Face.Look.Fire(s.Beats % 256)
		end)
	end

	for _, mode in { "Off", "Integrity" } do
		it(`a probe in the place of a flush takes the datagram along ({mode})`, function()
			local s = stream(mode, 70)
			both(s)
			Harness.Frames(s.Sim, 8 * 60)
			local last, apart, with = 0, 0, 0
			for _, f in s.Fires do
				if f.Lane == "U" then
					apart = math.max(apart, f.Beat - last)
					last = f.Beat
					if f.Code == Phase.PROBE then
						with += 1
						expect(f.Noted).toBe(true)
					end
				end
			end
			expect(with).toBeGreaterThan(2)
			-- At 70 Heartbeats and 60 flushes per second, no send waits for a third
			-- Heartbeat.
			expect(apart).toBe(2)
		end)

		it(`a frame beside a flush leaves the datagram to the flush ({mode})`, function()
			local seen = {}
			-- Credit is measured in flushes. A limit of 0.8 leaves too little for an
			-- extra send alongside a flush.
			for _, most in { 2, 0.8 } do
				local s = stream(mode, 240)
				both(s, most * P)
				Harness.Frames(s.Sim, 8 * 60)
				for _, f in s.Fires do
					local key = `{f.Lane} {f.Code}`
					seen[key] = (seen[key] or 0) + 1
				end
			end
			expect(seen[`R {Phase.PROBE}`]).toBeGreaterThan(8)
			expect(seen[`R {Phase.SECOND}`]).toBeGreaterThan(0)
			expect({ seen[`U {Phase.PROBE}`], seen[`U {Phase.SECOND}`] }).toEqual({})
			expect(seen[`U {Phase.FLUSH}`]).toBeGreaterThan(800)
		end)

		it(`counts each Heartbeat once, also when a later listener's datagram ends its wait ({mode})`, function()
			local s = stream(mode, 240)
			table.insert(s.Sim._MockNet.Conns[s.Sim.Players[1]].Endpoint.Heartbeats, 1, function()
				s.Face.Small.Fire(1, 1)
			end)
			s.Rt.Scheduler.OnHeartbeat(function()
				s.Beats += 1
				s.Face.Look.Fire(7)
			end)
			local function counted(): number
				local phase, last = Harness.Internal.Runtime.Stats(s.Rt).Phase, s.Rt.Tab[Slot.COUNTED]
				-- A send can still change the last Heartbeat's decision, so its count
				-- is pending.
				local sum = if last > 0 then 1 else 0
				for _, name in { "Idle", "Wait", "Flush", "Late", "Probe", "Second", "Sparse", "Stale", "Slow" } do
					sum += phase[name]
				end
				return sum
			end
			-- Counting starts only after the server gives the go-ahead.
			Harness.Frames(s.Sim, 120)
			local before, beats = counted(), s.Beats
			Harness.Frames(s.Sim, 120)
			expect(s.Beats - beats).toBe(480)
			expect(counted() - before).toBe(480)
			expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
		end)

		it(`counts a wait that new keys and then a send cut short ({mode})`, function()
			local ClientSession = require(ReplicatedStorage.Packages.Signet.Session.Client)
			local s = stream(mode, 240)
			local T, net, before = s.Rt.Tab, s.Sim._MockNet, nil
			table.insert(net.Conns[s.Sim.Players[1]].Endpoint.Heartbeats, 1, function()
				s.Face.Small.Fire(1, 1)
			end)
			Harness.Frames(s.Sim, 180)
			local function waits(): number
				return Harness.Internal.Runtime.Stats(s.Rt).Phase.Wait
			end
			s.Rt.Scheduler.OnHeartbeat(function()
				if before == nil and T[Slot.COUNTED] == Slot.COUNTS + Phase.WAIT and -T[Slot.EARLY] > net.Now then
					before = waits()
					ClientSession.OnRehello(s.Rt, Harness.Const.Rehello.InboundOverflow)
					s.Face.Small.Fire(2, 1)
				end
			end)
			Harness.Frames(s.Sim, 12)
			expect(waits()).toBe(before + 1)
		end)
	end

	it("keeps its totals across new keys: none count until the next PHASE, then the new keys' Aim and Lo", function()
		local stats = Harness.Internal.Runtime.Stats
		local ClientSession = require(ReplicatedStorage.Packages.Signet.Session.Client)
		local c = loop("Phase", 0.003)
		c.Run(2)
		local samples = c.Rt.Client.Phase[Slot.SAMPLES] -- samples under the previous keys
		ClientSession.OnRehello(c.Rt, 1)
		expect(c.Rt.Client.Phase).toBeNil()
		-- The server waits for PhaseAfter frames under the new keys before sending the
		-- first PHASE.
		local held, quiet = stats(c.Rt).Phase, 0
		expect(held.AimMs).toBe(nil)
		while c.Rt.Client.Phase == nil and quiet < 600 do
			Harness.Frames(c.Sim, 1)
			if c.Rt.Client.Phase == nil then
				quiet += 1
				expect(stats(c.Rt).Phase).toEqual(held)
			end
		end
		expect(quiet > 0).toBe(true)
		c.Run(2)
		local z, new = stats(c.Rt).Phase, c.Rt.Client.Phase
		expect(new[Slot.SAMPLES] > 0).toBe(true)
		expect(z.Answers).toBe(samples + new[Slot.SAMPLES])
		expect({ z.AimMs, z.LoMs }).toEqual({ new[Slot.AIM] * 1000, new[Slot.LO] * 1000 })
	end)
end)
