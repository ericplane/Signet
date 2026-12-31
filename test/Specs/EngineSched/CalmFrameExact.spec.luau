--!nonstrict
-- Check what calm Heartbeats still have to update when the flush thread sleeps.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Backlog = require(Signet.Gate.Backlog)
local ClientSession = require(Signet.Session.Client)
local Wake = require(Signet.Sched.Wake)
local Harness = require(script.Parent.Parent.Integration.Harness)

local Slot = Harness.Slot

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local Bundle = Net.Define("CalmFrameExact", {
	-- selene: allow(unused_variable)
	Small = Net.ToServerArgs(function(code: number, value: number) end, { Hot = true })(t.U8, t.F32),
	Note = Net.ToClient(t.U16),
	Low = Net.ToClient(t.U16, { Priority = "Low" }),
	LowAll = Net.ToClient(t.U16, { Priority = "Low", Broadcast = "Always" }),
}, { Audience = "Everyone" })

for _, mode in { "Integrity", "Off" } do
	describe(`The calm frame's exact rules, {mode}`, function()
		it("rests on idle client Heartbeats between 60 Hz sends at 240 FPS", function()
			local sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 19, Mode = mode })
			local player = sim.Players[1]
			Harness.ClientFps(sim, player, 240)
			sim._MockNet.SubFrame = true
			sim.Step(35)
			local crt = sim._ClientRuntime(player)
			if crt.Client.Phase == nil then
				ClientSession.OnPhase(crt, 0, 0, 0)
				sim.Step(5)
			end
			local beats, realBeat = 0, crt.Sched.Beat
			crt.Sched.Beat = function(rt, dt, now)
				beats += 1
				return realBeat(rt, dt, now)
			end
			local got = 0
			sim.Server.Small.On(function()
				got += 1
			end)
			local face = sim.As(player).Small
			local startFrame = crt.Frame
			for k = 1, 30 do
				face.Fire(k % 256, 1.5)
				MockNet.Step(sim._MockNet)
			end
			sim.Step(3)
			local clientFrames = crt.Frame - startFrame
			expect(got).toBe(30)
			expect(clientFrames >= 120).toBe(true)
			-- At 240 FPS, 30 sends at 60 Hz span 120 client frames. Allow an idle Beat
			-- after each send and about 4 timer Beats. The other idle frames should
			-- skip clientBeat.
			expect(beats < clientFrames * 0.6).toBe(true)
			sim.Destroy()
		end)

		it("matches clientBeat credit banking through large dt hitches and credit below zero", function()
			local a, b = Harness.Twins(function()
				local sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 23, Mode = mode })
				local player = sim.Players[1]
				Harness.ClientFps(sim, player, 240)
				sim._MockNet.SubFrame = true
				return { Sim = sim, Rt = sim._ClientRuntime(player), Joined = Harness.Join(sim, player) }
			end)
			local fast, full, cFast, cFull = a.Sim, b.Sim, a.Rt, b.Rt
			local pFast, pFull = fast.Players[1], full.Players[1]
			for _, rt in { cFast, cFull } do
				if rt.Client.Phase == nil then
					ClientSession.OnPhase(rt, 0, 0, 0)
				end
			end
			Harness.PlainClient(cFull)
			-- A phase flush can leave the timer below zero.
			for _, rt in { cFast, cFull } do
				rt.Tab[Slot.CREDIT] = -0.008
				rt.Sched.RecheckAt = rt.Frame + 30
				-- Apply the limits on the next Heartbeat.
				Wake.MarkDirty(rt)
			end
			for k = 1, 20 do
				if k == 5 or k == 12 then
					Harness.Late(cFast)
					Harness.Late(cFull)
					fast.As(pFast).Small.Fire(k, 0.5)
					full.As(pFull).Small.Fire(k, 0.5)
				end
				MockNet.Step(fast._MockNet)
				MockNet.Step(full._MockNet)
				expect(Harness.SendState(cFast)).toEqual(Harness.SendState(cFull))
			end
			fast.Destroy()
			full.Destroy()
		end)

		it("keeps Low records fresh after calm and non-Low frames", function()
			local sim = SignetTest.Loopback(
				Bundle,
				{ Players = 1, Seed = 29, Mode = mode, Config = { Server = { LowMaxAge = 0.025 } } }
			)
			local player = sim.Players[1]
			sim.Step(35)
			local srt = sim._ServerRuntime
			sim.Step(10)
			sim.Server.Note.Fire(player, 42)
			sim.Step(5)
			-- Check that both unicast and broadcast Low records get a fresh timestamp
			-- after calm frames.
			local heard = {}
			sim.As(player).Low.On(function(v)
				table.insert(heard, v)
			end)
			sim.As(player).LowAll.On(function(v)
				table.insert(heard, v)
			end)
			sim.Server.Low.Fire(player, 7)
			sim.Server.LowAll.FireAll(8)
			sim.ServerNet.Flush()
			sim.Step(4)
			expect(heard).toEqual({ 7, 8 })
			-- LowAll is already ready for broadcast. Prime FireAll for unicast copies
			-- too.
			sim.Server.Low.FireAll(9)
			sim.Step(4)
			sim.Server.Low.FireAll(10)
			sim.ServerNet.Flush()
			sim.Step(4)
			sim.Server.LowAll.FireAll(11)
			sim.ServerNet.Flush()
			sim.Step(4)
			expect(heard).toEqual({ 7, 8, 9, 10, 11 })
			expect(srt.Stats.Security.LowShed).toBe(0)
			sim.Destroy()
		end)

		it("tracks calm server LastBeat on rt.Sched without touching rt.Gate.LastBeat", function()
			local sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 31, Mode = mode })
			sim.Step(40)
			local srt = sim._ServerRuntime
			local S = srt.Sched
			for _ = 1, 60 do
				MockNet.Step(sim._MockNet)
				if S.Air[AIR.CALMFRAME] > srt.Frame + 5 then
					break
				end
			end
			expect(S.Air[AIR.CALMFRAME] > srt.Frame + 5).toBe(true)
			srt.Gate.LastBeat = -123
			MockNet.Step(sim._MockNet)
			expect(srt.Gate.LastBeat).toBe(-123)
			expect(S.Air[AIR.LASTBEAT]).toBe(srt.FrameNow)
			-- Stall detection must use LASTBEAT in the scheduler's Air array.
			local credits, real = 0, Backlog.GapCredit
			Backlog.GapCredit = function(...)
				credits += 1
				return real(...)
			end
			local clock = srt.Clock.Now
			srt.Clock.Now = function()
				return clock() + 0.35
			end
			MockNet.Step(sim._MockNet)
			srt.Clock.Now = clock
			Backlog.GapCredit = real
			expect(credits).toBe(1)
			sim.Destroy()
		end)
	end)
end
