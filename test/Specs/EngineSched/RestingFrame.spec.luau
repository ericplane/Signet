--!nonstrict
-- A calm server Heartbeat can finish without waking the flush thread. A later
-- listener's send must still leave on that Heartbeat, so Wake.Rise requests a flush.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Defaults = require(Signet.Core.Defaults)
local Backlog = require(Signet.Gate.Backlog)
local Runtime = require(Signet.Runtime)
local Stream = require(Signet.Sched.Stream)
local FlushServer = require(Signet.Sched.FlushServer)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local UNANSWERED = 999
local waiting = false
local Bundle = Net.Define("RestingFrame", {
	Note = Net.ToClient(t.U16),
	Hint = Net.ToClient(t.U16, { Priority = "Low" }),
	News = Net.ToClient(t.U16, { Priority = "Low", Broadcast = "Always" }),
	Stuck = Net.ToClient(t.Wrap(t.U8, function(value)
		if waiting then
			coroutine.yield()
		end
		return value
	end, function(value)
		return value
	end)),
	Big = Net.ToClient(t.Buffer(4096), { Broadcast = "Always" }),
	Prop = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Spot = Net.ToClient(t.Struct({ Id = t.U8, X = t.U16 }), { Delivery = "Latest", LatestKey = "Id" }),
	Spark = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Loose = Net.ToClient(t.U16, { Delivery = "Unordered" }),
	Rows = Net.ToClient(t.Array(t.U16, 2000), { Delivery = "Unreliable", Chunk = true }),
	Round = Net.Value(t.U16),
	Map = Net.Value(t.Map(t.U8, t.U16, 64), { Default = {}, Delta = true }),
	Press = Net.ToServer(t.U16),
	Ask = Net.Call(t.U16, t.U16),
	Poke = Net.CallClient(t.U16, t.U16),
}, { Audience = "Everyone" })
local Panel = Net.Define("RestingFramePanel", { Open = Net.ToClient(t.U16) }, { Audience = "Granted" })

local function newSim(mode: string)
	local sim = SignetTest.Loopback(Bundle, { Players = 3, Seed = 5, Mode = mode, Defines = { Bundle, Panel } })
	sim.Server.Ask.Handle(function(_, value)
		return value + 1
	end)
	for _, player in sim.Players do
		sim.As(player).Poke.Handle(function(value)
			if value == UNANSWERED then
				coroutine.yield()
			end
			return value + 1
		end)
	end
	sim.Step(40)
	return sim, sim._ServerRuntime
end

-- Wait for several resting frames with nothing in flight and no work due soon.
local function rested(sim)
	local srt = sim._ServerRuntime
	local S = srt.Sched
	local calm = 0
	for _ = 1, 400 do
		MockNet.Step(sim._MockNet)
		calm = if S.Air[AIR.RESTING] and MockNet.InFlight(sim._MockNet) == 0 then calm + 1 else 0
		if calm >= 8 and S.Air[AIR.CALMFRAME] > srt.Frame + 6 and S.Air[AIR.CALMAT] > srt.FrameNow + 0.1 then
			return
		end
	end
	error("the server does not rest")
end

-- Run the action after Signet's Heartbeat listener. The simulator catches listener
-- errors.
local function beatWith(sim, act)
	local ok, err = false, "the listener did not run"
	local off = sim._ServerRuntime.Scheduler.OnHeartbeat(function()
		ok, err = pcall(act)
	end)
	MockNet.Step(sim._MockNet)
	off()
	if not ok then
		error(err, 0)
	end
end

local function watch(srt)
	local seen = { Beats = 0, Defers = 0, Frames = {} }
	local beat, defer = srt.Sched.Beat, srt.Scheduler.Defer
	srt.Sched.Beat = function(...)
		seen.Beats += 1
		return beat(...)
	end
	local lone = FlushServer.Lone
	-- A lone broadcast can take the place of a Beat.
	FlushServer.Lone = function(rt, ...)
		local sent = lone(rt, ...)
		if sent and rt == srt then
			seen.Beats += 1
		end
		return sent
	end
	srt.Scheduler.Defer = function(th, ...)
		if th == srt.Sched.Thread then
			seen.Defers += 1
		end
		return defer(th, ...)
	end
	for _, verb in { "FireClient", "FireAllClients" } do
		local fire = srt.Transport[verb]
		srt.Transport[verb] = function(...)
			table.insert(seen.Frames, srt.Frame)
			return fire(...)
		end
	end
	return seen
end

local function mapOf(n: number)
	return { [1] = n }
end

local SENDS = {
	Fire = function(sim, n)
		sim.Server.Note.Fire(sim.Players[1], n)
	end,
	FireAll = function(sim, n)
		sim.Server.Note.FireAll(n)
	end,
	FireAllEach = function(sim, n)
		sim.Server.Note.FireAllEach({ n, n + 1 })
	end,
	FireList = function(sim, n)
		sim.Server.Note.FireList({ sim.Players[2], sim.Players[3] }, n)
	end,
	FireExcept = function(sim, n)
		sim.Server.Note.FireExcept(sim.Players[2], n)
	end,
	FireFilter = function(sim, n)
		sim.Server.Note.FireFilter(function(player)
			return player == sim.Players[3]
		end, n)
	end,
	FireGroup = function(sim, n)
		sim.ServerNet.Group("Team"):Add(sim.Players[2])
		sim.Server.Note.FireGroup(sim.ServerNet.Group("Team"), n)
	end,
	["a broadcast"] = function(sim, n)
		sim.Server.Big.FireAll(buffer.create(2000 + n))
	end,
	["Latest Fire"] = function(sim, n)
		sim.Server.Prop.Fire(sim.Players[1], n)
	end,
	["Latest FireAll"] = function(sim, n)
		sim.Server.Prop.FireAll(n)
	end,
	["Latest FireAllEach"] = function(sim, n)
		sim.Server.Prop.FireAllEach({ n, n + 1, n + 2 })
	end,
	["Latest FireAllEach of structs"] = function(sim, n)
		sim.Server.Spot.FireAllEach({ { Id = 1, X = n }, { Id = 2, X = n } })
	end,
	["Unreliable Fire"] = function(sim, n)
		sim.Server.Spark.Fire(sim.Players[1], n)
	end,
	["Unreliable FireAll"] = function(sim, n)
		sim.Server.Spark.FireAll(n)
	end,
	["Unordered Fire"] = function(sim, n)
		sim.Server.Loose.Fire(sim.Players[1], n)
	end,
	["Unordered FireAll"] = function(sim, n)
		sim.Server.Loose.FireAll(n)
	end,
	["Chunk FireAll"] = function(sim, n)
		sim.Server.Rows.FireAll(table.create(600, n))
	end,
	["Value.Set"] = function(sim, n)
		sim.Server.Round.Set(n)
	end,
	["Value.SetFor"] = function(sim, n)
		sim.Server.Round.SetFor(sim.Players[1], n)
	end,
	["Delta Value.Set"] = function(sim, n)
		sim.Server.Map.Set(mapOf(n))
	end,
	["Value.Patch"] = function(sim, n)
		sim.Server.Map.Patch(mapOf(n))
	end,
	["a call"] = function(sim, n)
		sim._ServerRuntime.Scheduler.Spawn(function()
			sim.Server.Poke.Try(sim.Players[1], n)
		end)
	end,
	["a cancelled call"] = function(sim, n)
		local token = Net.CancelToken()
		sim._ServerRuntime.Scheduler.Spawn(function()
			sim.Server.Poke.Try(sim.Players[1], n, { Cancel = token })
		end)
		sim.ServerNet.Flush()
		token:Cancel()
	end,
	["Grant or Revoke"] = function(sim, n)
		sim.ServerNet.Server[if n % 2 == 1 then "Grant" else "Revoke"](sim.Players[2], "RestingFramePanel")
	end,
	["Grant, then Fire"] = function(sim, n)
		sim.ServerNet.Server.Grant(sim.Players[1], "RestingFramePanel")
		sim.ServerOf(Panel).Open.Fire(sim.Players[1], n)
	end,
	["Net.Flush, then Fire"] = function(sim, n)
		sim.ServerNet.Flush()
		sim.Server.Note.Fire(sim.Players[1], n)
	end,
}

for _, mode in { "Integrity", "Off" } do
	describe(`a resting server, {mode}`, function()
		it("does not resume its flush thread on calm Heartbeats, and keeps the frame's clocks", function()
			local sim, srt = newSim(mode)
			rested(sim)
			local seen = watch(srt)
			local frame, heartbeats, clock = srt.Frame, srt.Heartbeats, srt.Clock.ServerTime
			for i = 1, 90 do
				MockNet.Step(sim._MockNet)
				expect(srt.Frame).toBe(frame + i)
				expect(srt.FrameNow).toBe(srt.Clock.Now())
				expect(math.abs(srt.ServerTimeNow - clock()) < 1e-5).toBe(true)
			end
			expect(srt.Heartbeats).toBe(heartbeats + 90)
			expect(seen.Defers).toBe(seen.Beats)
			expect(seen.Beats <= 10).toBe(true) -- safety pass and timers
		end)

		for name, send in SENDS do
			it(`{name} in a Heartbeat listener leaves on that Heartbeat, twice over`, function()
				local sim, srt = newSim(mode)
				local seen = watch(srt)
				-- The first send prepares the member's fast path.
				for n = 1, 3 do
					rested(sim)
					table.clear(seen.Frames)
					local frame, beats, defers = srt.Frame, seen.Beats, seen.Defers
					beatWith(sim, function()
						expect(srt.Sched.Air[AIR.RESTING]).toBe(true)
						expect(srt.Frame).toBe(frame + 1)
						send(sim, n)
						expect(srt.Sched.Air[AIR.RESTING]).toBe(false)
					end)
					expect(srt.Frame).toBe(frame + 1)
					expect({ seen.Beats - beats, seen.Defers - defers }).toEqual({ 1, 1 })
					expect(#seen.Frames > 0).toBe(true)
					for _, at in seen.Frames do
						expect(at).toBe(frame + 1)
					end
				end
			end)
		end

		it("sends everything of one listener in one packet, however long the listener runs", function()
			local sim, srt = newSim(mode)
			local got = {}
			sim.As(sim.Players[1]).Note.On(function(value)
				table.insert(got, value)
			end)
			rested(sim)
			local seen = watch(srt)
			beatWith(sim, function()
				sim.Server.Note.Fire(sim.Players[1], 1)
				sim._MockNet.Now += 0.05
				sim.Server.Note.Fire(sim.Players[1], 2)
				sim.Server.Note.Fire(sim.Players[1], 3)
			end)
			expect(#seen.Frames).toBe(1)
			-- The flush must read the clock again.
			expect(srt.FrameNow).toBe(sim._MockNet.Now)
			sim.Step(2)
			expect(got).toEqual({ 1, 2, 3 })
		end)

		it("runs one Beat when a listener connected before Signet's sends", function()
			local sim, srt = newSim(mode)
			-- An existing listener runs before Signet's callback.
			local act = nil
			local off = srt.Scheduler.OnHeartbeat(function()
				if act ~= nil then
					act()
				end
			end)
			local Flush = require(Signet.Sched.Flush)
			Flush.Stop(srt)
			Flush.Start(srt)
			rested(sim)
			local seen = watch(srt)
			local frame = srt.Frame
			act = function()
				act = nil
				expect(srt.Sched.Air[AIR.RESTING]).toBe(true)
				sim.Server.Note.FireAll(5)
			end
			MockNet.Step(sim._MockNet)
			expect(srt.Frame).toBe(frame + 1)
			expect({ seen.Beats, seen.Defers }).toEqual({ 1, 1 })
			expect(seen.Frames).toEqual({ frame + 1, frame + 1, frame + 1 })
			MockNet.Step(sim._MockNet)
			expect(srt.Frame).toBe(frame + 2)
			off()
		end)

		it("sends a reply when its message is read, before the Heartbeat of that step, in order", function()
			local sim, srt = newSim(mode)
			local got = {}
			sim.As(sim.Players[1]).Note.On(function(value)
				table.insert(got, value)
			end)
			sim.Server.Press.On(function(player, value)
				sim.Server.Note.Fire(player, value)
				sim.Server.Note.Fire(player, value + 1)
			end)
			rested(sim)
			local seen = watch(srt)
			local frame = srt.Frame
			Harness.Late(sim._ClientRuntime(sim.Players[1]))
			sim.As(sim.Players[1]).Press.Fire(10)
			for _ = 1, 10 do
				MockNet.Step(sim._MockNet)
				if seen.Frames[1] ~= nil then
					break
				end
			end
			expect(#seen.Frames).toBe(1)
			expect(seen.Frames[1] >= frame).toBe(true)
			expect(seen.Frames[1]).toBe(srt.Frame - 1)
			expect(seen.Defers).toBe(seen.Beats)
			sim.Step(3)
			expect(got).toEqual({ 10, 11 })
		end)

		it("sends at once until the last fifth of a frame, then with the coming Heartbeat", function()
			local sim, srt = newSim(mode)
			for _, case in
				{
					-- Give the delay since the Heartbeat and the previous frame length
					-- in units of 1/60 second, then whether to send immediately.
					{ 0.5, 1, true },
					{ 0.79, 1, true },
					{ 0.81, 1, false },
					{ 0.99, 3, true },
					{ 2.39, 3, true },
					{ 2.41, 3, false },
					{ 0.79, 0.1, true },
				}
			do
				local after, took, atOnce = table.unpack(case)
				rested(sim)
				expect(math.abs(srt.Sched.Air[AIR.TOOK] - 1 / 60) < 1e-6).toBe(true)
				srt.Sched.Air[AIR.TOOK] = took / 60
				local seen = watch(srt)
				local frame = srt.Frame
				sim._MockNet.Now = srt.FrameNow + after / 60
				sim.Server.Note.FireAll(1)
				expect(srt.Sched.Air[AIR.RESTING]).toBe(false)
				expect(seen.Defers).toBe(if atOnce then 1 else 0)
				MockNet.Step(sim._MockNet)
				expect(srt.Frame).toBe(frame + 1)
				expect(#seen.Frames > 0).toBe(true)
				for _, at in seen.Frames do
					expect(at).toBe(if atOnce then frame else frame + 1)
				end
			end
		end)

		it("goes by the server's whole frame, also after a send that left between two Heartbeats", function()
			local sim, srt = newSim(mode)
			local net = sim._MockNet
			net.Dt = 0.05
			rested(sim)
			local seen = watch(srt)
			net.Now = srt.FrameNow + 0.012
			sim.Server.Note.FireAll(1)
			MockNet.Step(net)
			expect({ #seen.Frames > 0, srt.Sched.Air[AIR.RESTING] }).toEqual({ true, true })
			table.clear(seen.Frames)
			local frame = srt.Frame
			net.Now = srt.FrameNow + 0.035 -- seven tenths of the frame
			sim.Server.Note.FireAll(2)
			MockNet.Step(net)
			expect(seen.Frames[1]).toBe(frame)
		end)

		it("counts the wait for that Heartbeat toward LowMaxAge", function()
			for _, stall in { 0, 90 } do
				local sim = SignetTest.Loopback(
					Bundle,
					{ Players = 1, Seed = 5, Mode = mode, Config = { Server = { LowMaxAge = 1 } } }
				)
				local srt, got = sim._ServerRuntime, {}
				for _, name in { "Hint", "News" } do
					sim.As(sim.Players[1])[name].On(function()
						table.insert(got, name)
					end)
				end
				sim.Step(40)
				rested(sim)
				sim._MockNet.Now = srt.FrameNow + 0.014
				sim.Server.Hint.Fire(sim.Players[1], 1)
				sim.Server.News.FireAll(2)
				MockNet.Stall(sim._MockNet, stall)
				Harness.Frames(sim, stall + 20)
				table.sort(got)
				expect(got).toEqual(if stall == 0 then { "Hint", "News" } else {})
			end
		end)

		it("tells the client on that Heartbeat that a call of earlier frames is cancelled", function()
			local sim, srt = newSim(mode)
			local token = Net.CancelToken()
			srt.Scheduler.Spawn(function()
				sim.Server.Poke.Try(sim.Players[1], UNANSWERED, { Cancel = token })
			end)
			rested(sim)
			local seen = watch(srt)
			local frame = srt.Frame
			beatWith(sim, function()
				token:Cancel()
			end)
			expect(seen.Frames).toEqual({ frame + 1 })
		end)

		it("sends with the next Heartbeat when the scheduler refuses the resume", function()
			local sim, srt = newSim(mode)
			local got = {}
			sim.As(sim.Players[1]).Note.On(function(value)
				table.insert(got, value)
			end)
			rested(sim)
			local defer = srt.Scheduler.Defer
			beatWith(sim, function()
				srt.Scheduler.Defer = function()
					error("refused")
				end
				sim.Server.Note.Fire(sim.Players[1], 8)
				srt.Scheduler.Defer = defer
			end)
			expect(got).toEqual({})
			sim.Step(3)
			expect(got).toEqual({ 8 })
		end)

		it("stops with a resume on its way, and starts again", function()
			local sim, srt = newSim(mode)
			local Flush = require(Signet.Sched.Flush)
			local got = {}
			sim.As(sim.Players[1]).Note.On(function(value)
				table.insert(got, value)
			end)
			rested(sim)
			local cancelled, cancel = {}, srt.Scheduler.Cancel
			srt.Scheduler.Cancel = function(handle)
				table.insert(cancelled, handle)
				cancel(handle)
			end
			local thread = srt.Sched.Thread
			beatWith(sim, function()
				sim.Server.Note.Fire(sim.Players[1], 9)
				Flush.Stop(srt)
			end)
			srt.Scheduler.Cancel = cancel
			expect(cancelled[1]).toBe(thread)
			expect(coroutine.status(thread)).toBe("dead")
			expect(srt.Sched.Air[AIR.RESTING]).toBe(false)
			-- With no flush thread, the send must skip the resume.
			sim.Server.Note.Fire(sim.Players[1], 10)
			Flush.Start(srt)
			sim.Step(3)
			expect(got).toEqual({ 9, 10 })
			rested(sim)
			Flush.Stop(srt)
			expect(srt.Sched.Air[AIR.RESTING]).toBe(false)
		end)

		it("does not rest on a send that waits in its converter", function()
			local sim, srt = newSim(mode)
			rested(sim)
			-- Clients share Stream with the server here. Delay their frames so only the
			-- server can settle the send.
			for _, player in sim.Players do
				local conn = sim._MockNet.Conns[player]
				conn.Fps, conn.Frames = 1, math.floor(MockNet.Now(sim._MockNet) + 1e-6)
			end
			waiting = true
			local thread = task.spawn(function()
				sim.Server.Stuck.Fire(sim.Players[1], 1)
			end)
			waiting = false
			expect(Stream.Encoding()).toBe(1)
			expect(srt.Sched.Air[AIR.RESTING]).toBe(true)
			MockNet.Step(sim._MockNet)
			expect(Stream.Encoding()).toBe(0)
			coroutine.close(thread)
		end)

		it("does not rest after a stall, which the Beat credits once", function()
			local sim, srt = newSim(mode)
			rested(sim)
			local real, credits = Backlog.GapCredit, {}
			Backlog.GapCredit = function(ps, gap, now)
				table.insert(credits, gap)
				return real(ps, gap, now)
			end
			-- A silent player's last frame would set the start of the stall.
			local function noFrameYet()
				for _, ps in srt.PlayerStates do
					ps.LastRAt = 0
				end
			end
			noFrameYet()
			local gap = Defaults.Caps.GapCreditThreshold + 0.05
			local now = srt.Clock.Now
			local ahead = gap
			srt.Clock.Now = function()
				return now() + ahead
			end
			local ok, err = pcall(function()
				MockNet.Step(sim._MockNet)
				expect(srt.Sched.Air[AIR.RESTING]).toBe(false)
				expect(#credits).toBe(#sim.Players)
				rested(sim)
				table.clear(credits)
				noFrameYet()
				-- Put a second stall between a resting Heartbeat and the send that
				-- wakes the server.
				ahead += gap
				sim.Server.Note.FireAll(3)
				MockNet.Step(sim._MockNet)
			end)
			Backlog.GapCredit = real
			if not ok then
				error(err, 0)
			end
			expect(#credits).toBe(#sim.Players)
			expect(math.abs(credits[1] - gap) < 0.02).toBe(true)
		end)

		it("lets a sent record be as young as its Heartbeat", function()
			local sim, srt = newSim(mode)
			rested(sim)
			local stamp
			beatWith(sim, function()
				sim.Server.Note.Fire(sim.Players[1], 1)
				local rel = Runtime.Session(srt, sim.Players[1]).Rel
				stamp = rel.Born[rel.Count]
			end)
			expect(stamp).toBe(srt.Frame)
		end)
	end)
end
