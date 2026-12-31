--!nonstrict
-- A broadcast alone can skip the player walk. Timers and the safety pass must still
-- run.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Shield = require(Signet.Gate.Shield)
local Backlog = require(Signet.Gate.Backlog)
local Hold = require(Signet.Sched.Hold)
local Budget = require(Signet.Sched.Budget)
local Wake = require(Signet.Sched.Wake)
local Flush = require(Signet.Sched.Flush)
local FlushServer = require(Signet.Sched.FlushServer)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local Bundle = Net.Define("FlushLeanSpec", {
	Snap = Net.ToClient(t.Array(t.U16, 64), { Broadcast = "Always" }),
	Note = Net.ToClient(t.U8),
}, { Audience = "Everyone" })

-- Queue other work alongside a broadcast to catch delays when the flush skips the walk.
local Work = Net.Define("FlushLeanWork", {
	Snap = Net.ToClient(t.Array(t.U16, 64), { Broadcast = "Always" }),
	-- FireAll makes unicast copies here and sets only S.Dirty.
	Note = Net.ToClient(t.U8),
	Blob = Net.ToClient(t.Buffer(65536)),
	Prop = Net.ToClient({ id = t.U16, x = t.U16 }, { Delivery = "Latest", LatestKey = "id", Refresh = 0.5 }),
	Round = Net.Value(t.U16),
}, { Audience = "Everyone" })

local waiting: thread? = nil
local function wait(v)
	waiting = coroutine.running()
	coroutine.yield()
	return v
end
local function same(v)
	return v
end
local Held = Net.Define("FlushLeanHeld", {
	Snap = Net.ToClient(t.Array(t.U16, 64), { Broadcast = "Always" }),
	Odd = Net.ToClient(t.Wrap(t.U16, wait, same), { Broadcast = "Always" }),
}, { Audience = "Everyone" })

local function newSim(players: number?, bundle: any?)
	local sim = SignetTest.Loopback(bundle or Bundle, { Players = players or 1, Seed = 7, Mode = "Integrity" })
	sim.Step(10)
	return sim, sim._ServerRuntime
end

local function snapshot(i: number): { number }
	local list = table.create(64)
	for k = 1, 64 do
		list[k] = (i * 64 + k) % 65536
	end
	return list
end

-- Collect the server's B frames as strings in send order.
local function captureB(srt): { string }
	local frames = {}
	local transport = srt.Transport
	local real = transport.FireAllClients
	transport.FireAllClients = function(lane, frame, ...)
		if lane == "B" then
			table.insert(frames, buffer.tostring(frame))
		end
		return real(lane, frame, ...)
	end
	return frames
end

-- MockNet.Step advances exactly one server Heartbeat. The higher-level step also
-- settles traffic.
local function broadcastFrame(sim, i: number, full: boolean?): boolean
	local S = sim._ServerRuntime.Sched
	local active = S.Active
	sim.Server.Snap.FireAll(snapshot(i))
	if full then
		S.Dirty = true
	end
	MockNet.Step(sim._MockNet)
	return rawequal(S.Active, active)
end

-- Run both simulations in lockstep. The reference server visits every session.
local function twins(players: number)
	local sims = { (newSim(players, Work)), (newSim(players, Work)) }
	local i = 0
	local carried = 0
	local function step(): boolean
		i += 1
		local lean = broadcastFrame(sims[1], i)
		broadcastFrame(sims[2], i, true)
		if sims[1]._ServerRuntime.Sched.Carry then
			carried += 1
		end
		return lean
	end
	local function run(trials: number, send: (any, number) -> (), arrived: (any, number) -> boolean): { { number } }
		local out = {}
		for trial = 1, trials do
			local waited = 0
			while not step() do
				waited += 1
				assert(waited < 60, "no lean Heartbeat in 60 frames")
			end
			send(sims[1], trial)
			send(sims[2], trial)
			local at = {}
			-- Allow for a send that takes about 130 frames under the byte budget.
			for n = 1, 600 do
				step()
				for k, sim in sims do
					if at[k] == nil and arrived(sim, trial) then
						at[k] = n
					end
				end
				if at[1] ~= nil and at[2] ~= nil then
					break
				end
			end
			out[trial] = at
		end
		return out
	end
	return sims, run, function()
		return carried
	end
end

-- Check that each trial delivers in both simulations and that skipping the walk never
-- changes the frame of arrival.
local function expectSameFrames(out: { { number } })
	for _, at in out do
		expect(at[1] ~= nil and at[2] ~= nil).toBe(true)
		expect(at[1]).toBe(at[2])
	end
end

local function shieldFields(sh)
	return {
		Used = sh.Used,
		Hot = sh.Hot,
		Engaged = sh.Engaged,
		Reason = sh.Reason,
		EngagedAt = sh.EngagedAt,
		LastSpentAt = sh.LastSpentAt,
		Engagements = sh.Engagements,
		Waited = sh.Waited,
		Shed = sh.Shed,
		HelloSince = sh.HelloSince,
		CpuConfig = sh.CpuConfig,
		CpuCount = sh.CpuCount,
		CpuAt = sh.CpuAt,
		CpuUser = sh.CpuUser,
	}
end

describe("broadcast-only frames", function()
	it("send the frames the full walk sends: one B frame a send, the same sizes, every value in order", function()
		local simA, srtA = newSim(2)
		local simB, srtB = newSim(2)
		local framesA, framesB = captureB(srtA), captureB(srtB)
		local gotA, gotB = {}, {}
		simA.As(simA.Players[2]).Snap.On(function(list)
			table.insert(gotA, list[1])
		end)
		simB.As(simB.Players[2]).Snap.On(function(list)
			table.insert(gotB, list[1])
		end)
		for i = 1, 70 do
			simA.Server.Snap.FireAll(snapshot(i))
			simB.Server.Snap.FireAll(snapshot(i))
			-- Force B to visit every session on each frame.
			srtB.Sched.Dirty = true
			simA.Step()
			simB.Step()
		end
		expect(#framesA).toBe(70)
		expect(#framesB).toBe(70)
		for i = 1, 70 do
			expect(#framesA[i]).toBe(#framesB[i])
		end
		expect(#gotA).toBe(70)
		expect(gotA).toEqual(gotB)
	end)

	it("still runs the timers on their Heartbeats and the 30-frame safety pass", function()
		local sim, srt = newSim(1)
		local expires = 0
		local real = Hold.Expire
		Hold.Expire = function(...)
			expires += 1
			return real(...)
		end
		local S = srt.Sched
		local passes, last = 0, S.SafetyAt
		for i = 1, 95 do
			sim.Server.Snap.FireAll(snapshot(i))
			sim.Step()
			expect(S.SafetyAt - srt.Frame <= 30).toBe(true)
			if S.SafetyAt ~= last then
				passes += 1
				last = S.SafetyAt
			end
		end
		Hold.Expire = real
		-- Wake.Recheck limits the gap between timer runs to 30 Heartbeats.
		expect(expires >= 3).toBe(true)
		expect(passes >= 3).toBe(true)
	end)

	it("an unmarked record still leaves at the safety pass while every frame broadcasts", function()
		local sim, srt = newSim(1)
		local player = sim.Players[1]
		local notes = {}
		sim.As(player).Note.On(function(v)
			table.insert(notes, v)
		end)
		sim.Server.Note.Fire(player, 9)
		-- Remove the mark so only a full walk can find the record.
		local S = srt.Sched
		table.clear(S.Active)
		srt.Sessions[player]._Marked = false
		local frames = 0
		while #notes == 0 and frames < 40 do
			frames += 1
			sim.Server.Snap.FireAll(snapshot(frames))
			sim.Step()
		end
		expect(notes).toEqual({ 9 })
		expect(frames <= 31).toBe(true)
	end)

	it("samples FlushMs and GcKb on one busy frame in 4 to 8, the first one included", function()
		local sim, srt = newSim(1)
		local flush, gc = srt.Stats.Samples.FlushMs, srt.Stats.Samples.GcKb
		local before = flush.Count
		sim.Server.Snap.FireAll(snapshot(1))
		sim.Step()
		expect(flush.Count >= before).toBe(true)
		local start = flush.Count
		for i = 1, 240 do
			sim.Server.Snap.FireAll(snapshot(i))
			sim.Step()
		end
		local taken = flush.Count - start
		expect(taken >= 240 // 8 - 1).toBe(true)
		expect(taken <= 240 // 4 + 2).toBe(true)
		expect(gc.Count).toBe(flush.Count)
	end)
end)

describe("work beside a broadcast leaves on the Heartbeat the full walk sends it", function()
	it("a FireAll sent as unicast copies (S.Dirty only)", function()
		local sims, run = twins(2)
		local got = { {}, {} }
		for k, sim in sims do
			sim.As(sim.Players[2]).Note.On(function(v)
				got[k][v] = true
			end)
		end
		local out = run(6, function(sim, trial)
			sim.Server.Note.FireAll(trial)
		end, function(sim, trial)
			return got[if sim == sims[1] then 1 else 2][trial] == true
		end)
		expectSameFrames(out)
		expect(out[1][1] <= 3).toBe(true)
	end)

	it("a unicast that more than one frame holds (S.Carry)", function()
		local sims, run, carried = twins(1)
		local got = { 0, 0 }
		for k, sim in sims do
			sim.As(sim.Players[1]).Blob.On(function(_b)
				got[k] += 1
			end)
		end
		local out = run(3, function(sim)
			sim.Server.Blob.Fire(sim.Players[1], buffer.create(65536))
		end, function(sim, trial)
			return got[if sim == sims[1] then 1 else 2] >= trial
		end)
		expectSameFrames(out)
		expect(carried() >= 3).toBe(true)
	end)

	it("the time of its Heartbeats: broadcasts in all of them are no stall (S.LastBeat)", function()
		local sim, srt = newSim(1)
		local real, gaps = Backlog.GapCredit, 0
		Backlog.GapCredit = function(...)
			gaps += 1
			return real(...)
		end
		local lean = 0
		for i = 1, 120 do
			if srt.Sched.Air[AIR.CALMFRAME] > srt.Frame + 1 then
				lean += 1
			end
			broadcastFrame(sim, i)
			-- Make the backlog drain due every 30 frames.
			srt.Sched.WakeAt = if i % 30 == 0 then -math.huge else srt.Sched.WakeAt
			srt.Sched.Air[AIR.CALMAT] = if i % 30 == 0 then -math.huge else srt.Sched.Air[AIR.CALMAT]
		end
		Backlog.GapCredit = real
		expect(lean > 90).toBe(true)
		expect(gaps).toBe(0)
	end)

	it("what a flush inside the broadcast's own fire leaves over (S.Carry)", function()
		local took = {}
		for k = 1, 2 do
			local sim, srt = newSim(1, Work)
			local player = sim.Players[1]
			local got = false
			sim.As(player).Blob.On(function()
				got = true
			end)
			while srt.Sched.Air[AIR.CALMFRAME] < srt.Frame + 25 do
				MockNet.Step(sim._MockNet)
			end
			local real, nested = srt.Transport.FireAllClients, false
			srt.Transport.FireAllClients = function(...)
				if not nested then
					nested = true
					sim.Server.Blob.Fire(player, buffer.create(65536))
					Flush.Now(srt)
				end
				return real(...)
			end
			sim.Server.Snap.FireAll(snapshot(1))
			if k == 2 then
				srt.Sched.Dirty = true -- force a full walk
			end
			local n = 0
			while not got and n < 600 do
				MockNet.Step(sim._MockNet)
				n += 1
			end
			expect(got and nested).toBe(true)
			took[k] = n
		end
		expect(took[1]).toBe(took[2])
	end)

	it("a Net.Value Set (values pending, nothing else)", function()
		local _, run = twins(1)
		local out = run(6, function(sim, trial)
			sim.Server.Round.Set(100 + trial)
		end, function(sim, trial)
			return sim.As(sim.Players[1]).Round.Get() == 100 + trial
		end)
		expectSameFrames(out)
	end)

	it("a Latest key's Refresh sweep runs on the first Heartbeat it is due", function()
		local sim, srt = newSim(1, Work)
		local player = sim.Players[1]
		local dg = srt.Sched.Datagram
		local got = 0
		sim.As(player).Prop.On(function()
			got += 1
		end)
		-- Fire once so only the sweeps can resend the value.
		sim.Server.Prop.Fire(player, { id = 1, x = 5 })
		local sweeps, i = 0, 0
		while i < 240 do
			i += 1
			local due = dg.FreshAt
			broadcastFrame(sim, i)
			if srt.FrameNow >= due then
				sweeps += 1
				expect(dg.FreshAt > due).toBe(true)
			end
		end
		expect(sweeps >= 3).toBe(true)
		-- Expect one Fire and the 3 resends allowed by Caps.RefreshResends.
		expect(got).toBe(4)
	end)

	it("the timers run on the Wake.Recheck-th Heartbeat with nothing registered", function()
		assert(Wake.Recheck <= 120, "Wake.Recheck is not its default (a spec left it changed)")
		local sim, srt = newSim(1)
		local S = srt.Sched
		local runs = {}
		local realExpire, realAt = Hold.Expire, Wake.At
		Hold.Expire = function(rt, ...)
			if rt == srt then
				table.insert(runs, rt.Frame)
			end
			return realExpire(rt, ...)
		end
		-- Suppress every registration so only Recheck can run the timers.
		Wake.At = function() end
		S.WakeAt = math.huge
		local first = S.RecheckAt
		local ok, err = pcall(function()
			for i = 1, 3 * Wake.Recheck + 1 do
				broadcastFrame(sim, i)
			end
		end)
		Hold.Expire, Wake.At = realExpire, realAt
		assert(ok, err)
		expect(#runs >= 3).toBe(true)
		expect(runs[1]).toBe(first)
		for k = 2, #runs do
			expect(runs[k] - runs[k - 1]).toBe(Wake.Recheck)
		end
	end)

	it("a Heartbeat begun inside a walk takes the full path and leaves the walk its flag", function()
		local sim, srt = newSim(1)
		local S = srt.Sched
		local i = 0
		-- Wait for a Heartbeat that skips the walk.
		repeat
			i += 1
		until broadcastFrame(sim, i) or i > 60
		expect(i <= 60).toBe(true)
		local seen: boolean? = nil
		-- Use a call made for every flushed session to observe the player walk.
		local realRoom = Budget.FrameRoom
		local inside = false
		Budget.FrameRoom = function(rt, ...)
			if rt == srt and S.Walking and not inside and seen == nil then
				inside = true
				sim.Server.Snap.FireAll(snapshot(1))
				FlushServer.Beat(srt, 0, srt.FrameNow)
				seen = S.Walking
				inside = false
			end
			return realRoom(rt, ...)
		end
		sim.Server.Note.Fire(sim.Players[1], 1)
		local ok, err = pcall(MockNet.Step, sim._MockNet)
		Budget.FrameRoom = realRoom
		assert(ok, err)
		expect(seen).toBe(true)
	end)

	it("a send that a handler of the same Beat left waiting in its converter gets no place in the frame", function()
		local sim, srt = newSim(1, Held)
		local frames = captureB(srt)
		local heard = {}
		sim.As(sim.Players[1]).Snap.On(function(list)
			table.insert(heard, list[1])
		end)
		local i = 0
		-- Wait for a Heartbeat that skips the walk.
		repeat
			i += 1
		until broadcastFrame(sim, i) or i > 60
		expect(i <= 60).toBe(true)
		local realDrain, lean = Backlog.DrainAll, false
		-- Queued packets run their handlers just before the flush.
		Backlog.DrainAll = function(rt, now)
			if rt == srt then
				task.spawn(sim.Server.Odd.FireAll, 7)
			end
			return realDrain(rt, now)
		end
		-- Simulate the deadline left by a queued packet.
		srt.Sched.Air[AIR.CALMAT] = 0
		local ok, err = pcall(function()
			lean = broadcastFrame(sim, i + 1)
		end)
		Backlog.DrainAll = realDrain
		assert(ok, err)
		expect(lean).toBe(true)
		expect(#frames).toBe(i + 1)
		-- Resume the waiting thread before the next Heartbeat.
		task.spawn(waiting :: thread)
		sim.Step(5)
		expect(#frames).toBe(i + 1)
		expect(#heard).toBe(i + 1)
		expect(heard[i + 1]).toBe(snapshot(i + 1)[1])
	end)
end)

describe("Backlog.DrainAll's shield test", function()
	it("skips exactly Shield.Window's no-op case: an idle window leaves the shield unchanged", function()
		local _, srt = newSim(1)
		local sh = srt.Gate.Shield
		sh.Used, sh.Hot, sh.Engaged, sh.Waited, sh.Shed = 0, 0, false, 0, 0
		sh.CpuConfig = srt.Config.Server.HandlerCpu
		local before = shieldFields(sh)
		Shield.Window(srt, srt.Clock.Now() + 100)
		expect(shieldFields(sh)).toEqual(before)
	end)

	it("closes a spent window, resets an episode's counts, disengages and retunes as before", function()
		local _, srt = newSim(1)
		local sh = srt.Gate.Shield
		local now = srt.Clock.Now()
		sh.Used = srt.Config.Server.ShieldCpu * 2
		Backlog.DrainAll(srt, now)
		expect(sh.Used).toBe(0)
		expect(sh.Hot).toBe(1)
		Backlog.DrainAll(srt, now)
		expect(sh.Hot).toBe(0)
		-- Either Waited or Shed alone keeps the window from counting as idle.
		sh.Waited = 3
		Backlog.DrainAll(srt, now)
		expect(sh.Waited).toBe(0)
		sh.Shed = 2
		Backlog.DrainAll(srt, now)
		expect(sh.Shed).toBe(0)
		sh.Engaged, sh.LastSpentAt, sh.HelloSince = true, now - 60, nil
		Backlog.DrainAll(srt, now)
		expect(sh.Engaged).toBe(false)
		local config = { PerSecond = 0.5, Burst = 0.25 }
		srt.Config.Server.HandlerCpu = config
		Backlog.DrainAll(srt, now)
		expect(sh.CpuConfig).toBe(config)
	end)
end)
