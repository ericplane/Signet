--!nonstrict
-- When nothing can leave yet, FlushClient.Callback can finish a Heartbeat without
-- waking the flush thread. Compare each Heartbeat with a client whose flush thread
-- always runs.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Net = require(ReplicatedStorage.Packages.Signet)
local ServerSession = require(ReplicatedStorage.Packages.Signet.Session.Server)
local Phase = require(ReplicatedStorage.Packages.Signet.Sched.Phase)
local Wake = require(ReplicatedStorage.Packages.Signet.Sched.Wake)
local Tab = require(ReplicatedStorage.Packages.Signet.Sched.Tab)
local ClientSession = require(ReplicatedStorage.Packages.Signet.Session.Client)
local Const = require(ReplicatedStorage.Packages.Signet.Core.Const)

local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T
local Slot = Harness.Slot
local CALMFRAME = Slot.CALMFRAME

local Bundle = Net.Define("CalmClient", {
	Press = Net.ToServer(t.U16),
	Aim = Net.ToServer(t.U16, { Delivery = "Latest" }),
	Loose = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
	Blob = Net.ToServer(t.Buffer(12000)),
	Note = Net.ToClient(t.U16),
	Ask = Net.Call(t.U16, t.U16),
}, { Audience = "Everyone" })

local function newSim(mode: string, fps: number)
	local sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 5, Mode = mode })
	local player = sim.Players[1]
	Harness.ClientFps(sim, player, fps)
	-- Give the client its own Heartbeat schedule, independent of the server's.
	sim._MockNet.SubFrame = true
	local client, crt, srt = sim.As(player), sim._ClientRuntime(player), sim._ServerRuntime
	local log = {}
	sim.Server.Ask.Handle(function(_, value)
		return value + 1
	end)
	for _, name in { "Press", "Aim", "Loose", "Blob" } do
		sim.Server[name].On(function(_, value)
			local shown = if name == "Blob" then buffer.len(value) else value
			table.insert(log, `{name} {shown} at {srt.Frame}, client {crt.Frame}`)
		end)
	end
	client.Note.On(function(value)
		table.insert(log, `Note {value} at {crt.Frame}`)
	end)
	return {
		Sim = sim,
		Client = client,
		Rt = crt,
		Log = log,
		Player = player,
		Joined = Harness.Join(sim, player),
	}
end

local function twins(mode: string, fps: number)
	return Harness.Twins(function()
		return newSim(mode, fps)
	end)
end

local function rekey(s)
	local srt = s.Sim._ServerRuntime
	ServerSession.Rehello(srt, srt.Sessions[s.Player], 1)
end

local acts = {
	function(s, n)
		s.Client.Press.Fire(n)
	end,
	function(s, n)
		s.Client.Aim.Fire(n)
	end,
	function(s, n)
		s.Client.Loose.Fire(n)
	end,
	function(s, n)
		s.Client.Blob.Fire(buffer.create(9000 + n))
	end,
	function(s, n)
		s.Sim.Server.Note.Fire(s.Player, n)
	end,
	function(s, n)
		s.Rt.Scheduler.Spawn(function()
			local reply = s.Client.Ask.Try(n)
			table.insert(s.Log, `Ask {reply.Ok} {reply.Value or reply.Error} at {s.Rt.Frame}`)
		end)
	end,
	function(s, n) -- a steady stream, then silence
		for k = 1, 20 do
			Harness.Late(s.Rt)
			s.Client.Press.Fire(n + k)
			MockNet.Step(s.Sim._MockNet)
		end
	end,
	-- A rekey takes the session out of Ready and back again.
	function(s)
		rekey(s)
	end,
}

for _, mode in { "Integrity", "Off" } do
	for _, fps in { 60, 240, 45 } do
		describe(`The client's calm Heartbeats, {mode}, {fps} FPS`, function()
			it("end in the handler while nothing changes, and keep the frame's clocks and counts", function()
				local s = newSim(mode, fps)
				local crt = s.Rt
				local real, beats = crt.Sched.Beat, 0
				crt.Sched.Beat = function(...)
					beats += 1
					return real(...)
				end
				local reads, clock = 0, crt.Clock.ServerTime
				crt.Clock.ServerTime = function()
					reads += 1
					return clock()
				end
				local frame = crt.Frame
				for _ = 1, 90 do
					MockNet.Step(s.Sim._MockNet)
				end
				local ran = crt.Frame - frame
				expect(ran >= 90 * fps / 60 - 1).toBe(true)
				-- A Beat reads server time from the engine. A calm Heartbeat advances
				-- the last reading.
				expect(reads).toBe(beats)
				expect(math.abs(crt.ServerTimeNow - crt.FrameNow - (clock() - crt.Clock.Now())) < 1e-6).toBe(true)
				-- Only the timers need a Beat while the client is idle.
				expect(beats > 0 and beats <= ran / 10 + 4).toBe(true)
			end)

			it(
				"take a jump of the engine's server time at the next Beat, that of a flush that asks included",
				function()
					local s = newSim(mode, fps)
					local crt = s.Rt
					local jump, clock = 0, crt.Clock.ServerTime
					crt.Clock.ServerTime = function()
						return clock() + jump
					end
					-- Measure how far the client's estimate runs ahead of the engine
					-- clock without the jump.
					local function ahead()
						return crt.ServerTimeNow - crt.FrameNow - (clock() - crt.Clock.Now())
					end
					local function settle(n)
						for _ = 1, n do
							MockNet.Step(s.Sim._MockNet)
						end
					end
					settle(4)
					expect(crt.Tab[CALMFRAME] > crt.Frame).toBe(true)
					jump = 0.25
					local from = crt.FrameNow
					-- The safety pass reads the clock once a second. Until then the
					-- client advances the last reading.
					while math.abs(ahead()) < 1e-6 do
						expect(crt.FrameNow - from < 1 + 2 / math.min(fps, 60)).toBe(true)
						MockNet.Step(s.Sim._MockNet)
					end
					expect(math.abs(ahead() - jump) < 1e-6).toBe(true)
					-- The first PHASE creates the client's phase state.
					ClientSession.OnPhase(crt, 0, 0, 0)
					settle(4)
					expect(crt.Tab[CALMFRAME] > crt.Frame).toBe(true)
					jump = 0.5
					-- Phase.Sent needs an accurate frame time to compare with the
					-- reply.
					crt.Tab[Slot.ASKDUE] = true
					Harness.Late(crt)
					s.Client.Press.Fire(1)
					local frame = crt.Frame
					Harness.StepUntil(s.Sim, function()
						return crt.Frame > frame
					end, 10, "the next client Heartbeat")
					expect(crt.Tab[Slot.ASKDUE]).toBe(false)
					expect(math.abs(ahead() - jump) < 1e-6).toBe(true)
				end
			)

			it("stop when the session leaves Ready, and start again after it", function()
				local s = newSim(mode, fps)
				local T = s.Rt.Tab
				expect(T[CALMFRAME] > s.Rt.Frame).toBe(true)
				rekey(s)
				Harness.StepUntil(s.Sim, function()
					return s.Rt.Client.State ~= "Ready"
				end, 10, "the REHELLO")
				s.Client.Press.Fire(7)
				for _ = 1, 200 do
					MockNet.Step(s.Sim._MockNet)
				end
				expect(s.Rt.Client.State).toBe("Ready")
				expect(#s.Log).toBe(1)
				expect(T[CALMFRAME] > 0).toBe(true)
			end)

			it("do what a client does whose flush thread runs on every Heartbeat", function()
				local fast, full = twins(mode, fps)
				Harness.PlainClient(full.Rt)
				Harness.ShortRests(fast.Rt)
				local beats, beat = 0, fast.Rt.Sched.Beat
				fast.Rt.Sched.Beat = function(...)
					beats += 1
					return beat(...)
				end
				local rng, frame = Random.new(3), fast.Rt.Frame
				for n = 1, 120 do
					-- Integrity schedules key generation by CPU time, so only the Off
					-- case can rekey both clients in lockstep.
					local act = acts[if mode == "Off" and n == 60 then #acts else rng:NextInteger(1, #acts - 1)]
					for _, s in { fast, full } do
						Harness.Late(s.Rt)
						act(s, n)
					end
					for _ = 1, rng:NextInteger(1, 30) do
						MockNet.Step(fast.Sim._MockNet)
						MockNet.Step(full.Sim._MockNet)
						local a, b = fast.Rt, full.Rt
						local same = math.abs(a.ServerTimeNow - b.ServerTimeNow) < 1e-9
							and math.abs(a.FrameNow - b.FrameNow) < 1e-9
							and a.Client.State == b.Client.State
						if not same then
							error(
								`act {n}, frame {a.Frame}: {a.Client.State} at {a.FrameNow}, {b.Client.State} at {b.FrameNow}`
							)
						end
						expect(Harness.SendState(a)).toEqual(Harness.SendState(b))
					end
				end
				expect(MockNet.TakeErrors(fast.Sim._MockNet)).toEqual({})
				expect(MockNet.TakeErrors(full.Sim._MockNet)).toEqual({})
				expect(#fast.Log > 100).toBe(true)
				expect(beats < (fast.Rt.Frame - frame) / 2).toBe(true)
				expect(fast.Log).toEqual(full.Log)
				expect(Harness.SendState(fast.Rt, true)).toEqual(Harness.SendState(full.Rt, true))
				expect(Harness.Balances(fast.Rt)).toEqual(Harness.Balances(full.Rt))
			end)
		end)
	end
end

-- A slow client or one with a different FlushHz still uses the timer after PHASE, even
-- on idle Heartbeats.
describe("The client's calm Heartbeats on the timer's path", function()
	local function compare(prepare, after)
		local fast, full = twins("Off", 45)
		Harness.PlainClient(full.Rt)
		for _, s in { fast, full } do
			local phase = s.Rt.Client.Phase or Phase.New(s.Rt.Tab)
			s.Rt.Client.Phase = phase
			prepare(s.Rt, phase)
			Wake.MarkDirty(s.Rt)
		end
		for step = 1, 200 do
			if step == 100 and after then
				after(fast)
				after(full)
			end
			MockNet.Step(fast.Sim._MockNet)
			MockNet.Step(full.Sim._MockNet)
			expect(Harness.SendState(fast.Rt)).toEqual(Harness.SendState(full.Rt))
		end
	end

	it("count a slow client's Slow, and Idle from its first fast Heartbeat on", function()
		compare(function(_, phase)
			phase[Slot.SLOWED] = 64
			phase[Slot.DT], phase[Slot.DTMAX] = 1 / 45, 1 / 45
			phase[Slot.WAITING] = 5 -- a cutoff with no sends waiting
		end, function(s)
			expect(s.Rt.Tab[Slot.WAITING]).toBe(0)
			Harness.ClientFps(s.Sim, s.Player, 240)
		end)
	end)

	it("go on through the first PHASE: at a FlushHz other than 60 the timer still serves the client", function()
		local s = newSim("Off", 240)
		local crt = s.Rt
		local T = crt.Tab
		crt.Client.Phase, T[Slot.DT] = nil, false
		crt.Client.Limits = table.clone(crt.Client.Limits)
		crt.Client.Limits.FlushHz = 20
		Wake.MarkDirty(crt)
		for _ = 1, 30 do
			MockNet.Step(s.Sim._MockNet)
		end
		expect(crt.Client.Phase).toBeNil()
		expect(T[CALMFRAME] > crt.Frame + 1).toBe(true)
		local first = Slot.COUNTS - 1
		local idle, slow = first + table.find(Const.PhaseCounts, "Idle"), first + table.find(Const.PhaseCounts, "Slow")
		local wasIdle, wasSlow, frame = T[idle], T[slow], crt.Frame
		ClientSession.OnPhase(crt, 0, 0, 0)
		MockNet.Step(s.Sim._MockNet)
		Tab.CatchUp(crt)
		expect(T[idle] - wasIdle).toBe(0)
		-- The next Heartbeat counts the last frame, so the total is one short.
		expect(T[Slot.COUNTED]).toBe(slow)
		expect(T[slow] - wasSlow).toBe(crt.Frame - frame - 1)
		expect(T[CALMFRAME] > crt.Frame).toBe(true)
	end)

	it("count every Heartbeat Slow at a FlushHz other than 60", function()
		compare(function(rt, phase)
			rt.Client.Limits = table.clone(rt.Client.Limits)
			rt.Client.Limits.FlushHz = 30
			phase[Slot.SLOWED] = 0
			phase[Slot.DT], phase[Slot.DTMAX] = 1 / 240, 1 / 240
		end, function(s)
			Harness.ClientFps(s.Sim, s.Player, 240)
		end)
	end)
end)

-- Even across uneven frames as long as a stall, the handler must bank the same timer
-- credit and compute the same frame averages as a Beat.
describe("The client's calm Heartbeats over hitches", function()
	it("read the engine's server time at most once a server frame while a steady stream runs", function()
		local s = newSim("Integrity", 240)
		local crt = s.Rt
		local reads, clock, beats, real = 0, crt.Clock.ServerTime, 0, crt.Sched.Beat
		crt.Clock.ServerTime = function()
			reads += 1
			return clock()
		end
		crt.Sched.Beat = function(...)
			beats += 1
			return real(...)
		end
		for n = 1, 60 do
			s.Client.Press.Fire(n)
			s.Client.Press.Fire(n)
			MockNet.Step(s.Sim._MockNet)
		end
		-- Allow one flush per server frame and a few Beats for the first waits.
		expect(beats >= 55 and beats <= 130).toBe(true)
		expect(reads >= 2 and reads <= 61).toBe(true)
	end)

	it("bank the credit and average the frames as the Beat does", function()
		local fast, full = twins("Off", 240)
		Harness.PlainClient(full.Rt)
		local rng, lengths = Random.new(11), { 1 / 240, 1 / 240, 1 / 144, 1 / 60, 0.03, 0.06, 0.2 }
		local at, calm = fast.Rt.FrameNow, 0
		for _, s in { fast, full } do
			s.Rt.Client.Phase = s.Rt.Client.Phase or Phase.New(s.Rt.Tab)
			s.Rt.Clock.Now = function()
				return at
			end
		end
		for n = 1, 600 do
			local dt = lengths[rng:NextInteger(1, #lengths)]
			at += dt
			-- Vary the credit a send or flush can leave behind.
			if n % 5 == 0 then
				local acc = rng:NextNumber(-0.01, 0.04)
				fast.Rt.Tab[Slot.CREDIT], full.Rt.Tab[Slot.CREDIT] = acc, acc
			end
			if fast.Rt.Tab[CALMFRAME] > fast.Rt.Frame + 1 then
				calm += 1
			end
			Harness.ClientBeat(fast.Rt, dt)
			Harness.ClientBeat(full.Rt, dt)
			expect(Harness.SendState(fast.Rt)).toEqual(Harness.SendState(full.Rt))
		end
		expect(calm > 400).toBe(true)
	end)
end)
