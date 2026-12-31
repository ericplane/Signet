--!nonstrict
-- After an idle Beat the server can skip Beats until a deadline or a call to Wake.Stir.
-- Compare each Heartbeat against a server that always runs its Beat.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Backlog = require(Signet.Gate.Backlog)
local Shield = require(Signet.Gate.Shield)
local ServerSession = require(Signet.Session.Server)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local Bundle = Net.Define("CalmFrame", {
	Note = Net.ToClient(t.U16),
	Low = Net.ToClient(t.U16, { Priority = "Low" }),
	Prop = Net.ToClient(t.U16, { Delivery = "Latest", Refresh = 0.1 }),
	Round = Net.Value(t.U16),
	Map = Net.Value(t.Buffer(65536)),
	Blob = Net.ToClient(t.Buffer(65536)),
	Press = Net.ToServer(t.U16),
	Ask = Net.Call(t.U16, t.U16),
}, { Audience = "Everyone" })

-- The reference server runs a Beat on every Heartbeat.
local function everyBeat(srt)
	local beat = srt.Sched.Beat
	srt.Sched.Beat = function(rt, dt, now)
		local busy = beat(rt, dt, now)
		rt.Sched.Air[AIR.CALMFRAME], rt.Sched.Air[AIR.CALMAT] = 0, -math.huge
		return busy
	end
end

local function newSim(mode: string)
	local sim = SignetTest.Loopback(Bundle, { Players = 2, Seed = 5, Mode = mode })
	sim.Server.Ask.Handle(function(_, value)
		return value + 1
	end)
	local log = {}
	for i, player in sim.Players do
		local client = sim.As(player)
		for _, name in { "Note", "Low", "Prop" } do
			client[name].On(function(value)
				table.insert(log, `{name} {i} {value} at {sim._ServerRuntime.Frame}`)
			end)
		end
		for _, name in { "Map", "Blob" } do
			client[name][if name == "Map" then "Observe" else "On"](function(value)
				table.insert(log, `{name} {i} {if value then buffer.len(value) else nil} at {sim._ServerRuntime.Frame}`)
			end)
		end
		client.Round.Observe(function(value)
			table.insert(log, `Round {i} {value} at {sim._ServerRuntime.Frame}`)
		end)
	end
	sim.Server.Press.On(function(_, value)
		table.insert(log, `Press {value} at {sim._ServerRuntime.Frame}`)
	end)
	sim.Step(40)
	return sim, log
end

-- A game connects after Signet, so run the action in a later Heartbeat listener.
local function beatWith(sim, act)
	local off = sim._ServerRuntime.Scheduler.OnHeartbeat(act)
	MockNet.Step(sim._MockNet)
	off()
end

-- A silent player's last frame sets the start of a stall. Without a frame only the
-- server's own gap counts.
local function noFrameYet(srt)
	for _, ps in srt.PlayerStates do
		ps.LastRAt = 0
	end
end

-- Just after a sweep, no other work is due for a while.
local function swept(sim)
	local srt = sim._ServerRuntime
	for _ = 1, 60 do
		MockNet.Step(sim._MockNet)
		if srt.Sched.RecheckAt == srt.Frame + 29 then
			return
		end
	end
	error("no sweep in 60 Heartbeats")
end

-- These records take several flushes to send.
local function blobs(sim)
	for k = 1, 8 do
		sim.Server.Blob.Fire(sim.Players[1], buffer.create(60000 + k))
	end
end

for _, mode in { "Integrity", "Off" } do
	describe(`The server's calm Heartbeats, {mode}`, function()
		it("skip the Beat while nothing changes, and keep the frame's clocks", function()
			local sim = newSim(mode)
			local srt = sim._ServerRuntime
			local real, beats = srt.Sched.Beat, 0
			srt.Sched.Beat = function(...)
				beats += 1
				return real(...)
			end
			local reads, clock = 0, srt.Clock.ServerTime
			srt.Clock.ServerTime = function()
				reads += 1
				return clock()
			end
			local frame, heartbeats = srt.Frame, srt.Heartbeats
			for _ = 1, 90 do
				MockNet.Step(sim._MockNet)
				expect(srt.FrameNow).toBe(srt.Clock.Now())
				expect(math.abs(srt.ServerTimeNow - clock()) < 1e-5).toBe(true)
			end
			expect(srt.Frame - frame).toBe(90)
			expect(srt.Heartbeats - heartbeats).toBe(90)
			expect(beats <= 10).toBe(true) -- safety pass and timers
			-- The server reads the clock once in 30 Heartbeats and advances the reading
			-- with os.clock in between.
			expect(reads).toBe(3)
		end)

		it("end at the Heartbeat that has work, whatever brought it", function()
			local fast, fastLog = newSim(mode)
			local full, fullLog = newSim(mode)
			-- Handshake jobs use CPU time. Pick two simulations that reach Ready on the
			-- same Heartbeat.
			for _ = 1, 50 do
				if table.concat(fullLog) == table.concat(fastLog) then
					break
				end
				-- Either simulation may be the one that differs.
				fast, fastLog = full, fullLog
				full, fullLog = newSim(mode)
			end
			everyBeat(full._ServerRuntime)
			local rng = Random.new(11)
			local acts = {
				function(sim, n)
					sim.Server.Note.Fire(sim.Players[1 + n % 2], n)
				end,
				function(sim, n)
					sim.Server.Note.FireAll(n)
				end,
				function(sim, n)
					sim.Server.Low.Fire(sim.Players[1 + n % 2], n)
				end,
				function(sim, n)
					sim.Server.Prop.FireAll(n)
				end,
				function(sim, n)
					sim.Server.Round.Set(n)
				end,
				function(sim, n)
					sim.Server.Round.SetFor(sim.Players[1 + n % 2], n)
				end,
				function(sim, n)
					sim.As(sim.Players[1 + n % 2]).Press.Fire(n)
				end,
				function(sim, n)
					sim._ServerRuntime.Scheduler.Spawn(function()
						sim.As(sim.Players[1 + n % 2]).Ask.TryCall(n)
					end)
				end,
				function(sim, n)
					sim.Server.Note.FireAll(n)
					sim.ServerNet.Flush()
				end,
				function(sim, n) -- paced over many Heartbeats
					sim.Server.Map.Set(buffer.create(9000 + n))
				end,
				function(sim, n)
					sim.Server.Blob.Fire(sim.Players[1 + n % 2], buffer.create(30000 + n))
				end,
				function(sim, n) -- a frame waiting in the backlog
					local srt, player = sim._ServerRuntime, sim.Players[1 + n % 2]
					Buckets(srt.PlayerStates[player]).CpuUntil = srt.Clock.Now() + 0.07
					sim.As(player).Press.Fire(n)
				end,
			}
			for n = 1, 120 do
				local act = acts[rng:NextInteger(1, #acts)]
				for _, sim in { fast, full } do
					beatWith(sim, function()
						act(sim, n)
					end)
				end
				for _ = 1, rng:NextInteger(0, 44) do
					MockNet.Step(fast._MockNet)
					MockNet.Step(full._MockNet)
					expect(fast._ServerRuntime.Gate.Shield.Used == 0).toBe(full._ServerRuntime.Gate.Shield.Used == 0)
				end
			end
			expect(#fastLog > 100).toBe(true)
			expect(fastLog).toEqual(fullLog)
			local a, b = fast._ServerRuntime, full._ServerRuntime
			expect(a.Stats.Lanes).toEqual(b.Stats.Lanes)
			expect(a.Sched.SafetyAt).toBe(b.Sched.SafetyAt)
			expect(a.Sched.RecheckAt).toBe(b.Sched.RecheckAt)
		end)

		it("never start while a value is pending or a flush left work over", function()
			local sim = newSim(mode)
			local srt = sim._ServerRuntime
			local S, real, beats = srt.Sched, srt.Sched.Beat, 0
			S.Beat = function(...)
				beats += 1
				return real(...)
			end
			local function count(n)
				beats = 0
				for _ = 1, n do
					MockNet.Step(sim._MockNet)
				end
				return beats
			end
			expect(count(20) <= 4).toBe(true)
			-- A value that its player cannot receive yet keeps every Beat active.
			srt.Values.PendingN += 1
			S.Air[AIR.CALMAT] = -math.huge
			expect(count(20)).toBe(20)
			srt.Values.PendingN -= 1
			count(2)
			expect(count(20) <= 4).toBe(true)
			-- The server must run a Beat on every Heartbeat until the last blob leaves.
			blobs(sim)
			beats = 0
			local carried = 0
			for _ = 1, 60 do
				local carry, before = S.Carry, beats
				MockNet.Step(sim._MockNet)
				if carry then
					carried += 1
					expect(beats).toBe(before + 1)
				end
			end
			expect(carried > 0).toBe(true)
		end)

		it("end at a manual flush that leaves work over", function()
			local frames = {}
			for k = 1, 2 do
				local sim, log = newSim(mode)
				local srt = sim._ServerRuntime
				if k == 2 then
					everyBeat(srt)
				end
				swept(sim)
				local at = srt.Frame
				table.clear(log)
				blobs(sim)
				sim.ServerNet.Flush()
				expect(srt.Sched.Carry).toBe(true)
				while #log < 3 and srt.Frame < at + 200 do
					MockNet.Step(sim._MockNet)
				end
				expect(#log).toBe(3)
				frames[k] = srt.Frame - at
			end
			expect(frames[1]).toBe(frames[2])
		end)

		it("keep rt.Sched within 64 hash slots on a server and 32 on a client", function()
			local sim = newSim(mode)
			local function keys(S, transient)
				local set = table.clone(S)
				for _, name in transient do
					set[name] = true
				end
				local n = 0
				for _ in set do
					n += 1
				end
				return n
			end
			-- Populate all the optional fields at once.
			local server = { "Lean", "BEditAt", "BEditOld", "Loading", "EmitTx", "EmitProfile", "ProfileRef" }
			expect(keys(sim._ServerRuntime.Sched, server) <= 64).toBe(true)
			local client = { "EmitTx", "EmitProfile", "ProfileRef" }
			expect(keys(sim._ClientRuntime(sim.Players[1]).Sched, client) <= 32).toBe(true)
		end)

		it("run every window of an engaged shield", function()
			local frames = {}
			for k = 1, 4 do
				local sim = newSim(mode)
				local srt = sim._ServerRuntime
				if k % 2 == 0 then
					everyBeat(srt)
				end
				swept(sim)
				local sh = srt.Gate.Shield
				local function engage()
					local now = srt.FrameNow
					Shield.Handshakes(srt, now - 6, 1)
					Shield.Handshakes(srt, now, 1)
					sh.LastSpentAt = now - 4.9
					Shield.Handshakes(srt, now, 0)
				end
				-- Handshake jobs can engage the shield after the backlog drain has
				-- already checked it.
				if k > 2 then
					local jobs = ServerSession.RunJobs
					ServerSession.RunJobs = function()
						engage()
					end
					srt.Sched.WakeAt, srt.Sched.Air[AIR.CALMAT] = -math.huge, -math.huge
					MockNet.Step(sim._MockNet)
					ServerSession.RunJobs = jobs
				else
					engage()
				end
				expect(sh.Engaged).toBe(true)
				local n = 0
				while sh.Engaged and n < 60 do
					MockNet.Step(sim._MockNet)
					n += 1
				end
				frames[k] = n
			end
			expect(frames[1]).toBe(frames[2])
			expect(frames[3]).toBe(frames[4])
		end)

		it("give a new handler budget to the players at the next Heartbeat", function()
			local sim = newSim(mode)
			local srt = sim._ServerRuntime
			swept(sim)
			sim.ServerNet.Configure({ Server = { HandlerCpu = { PerSecond = 0.5, Burst = 0.25 } } })
			MockNet.Step(sim._MockNet)
			expect(Buckets(srt.PlayerStates[sim.Players[1]]).Cpu.Rate).toBe(0.5)
		end)

		it("close a hot window before the next one counts", function()
			local sim = newSim(mode)
			local srt = sim._ServerRuntime
			local sh = srt.Gate.Shield
			-- Three consecutive busy Heartbeats engage the shield. Separate these with
			-- calm ones.
			for _ = 1, 4 do
				swept(sim)
				sh.Used = srt.Config.Server.ShieldCpu
				srt.Sched.Air[AIR.CALMAT] = -math.huge
				MockNet.Step(sim._MockNet)
				expect(sh.Hot).toBe(1)
				MockNet.Step(sim._MockNet)
				expect(sh.Hot).toBe(0)
			end
		end)

		it("last until the first of the sweep, the safety pass and its next slice", function()
			local sim = newSim(mode)
			local srt = sim._ServerRuntime
			local S, real, beats = srt.Sched, srt.Sched.Beat, {}
			S.Beat = function(rt, ...)
				table.insert(beats, rt.Frame)
				return real(rt, ...)
			end
			for _, first in { "RecheckAt", "SafetyAt", "SliceAt" } do
				local at = srt.Frame
				for _, name in { "RecheckAt", "SafetyAt", "SliceAt" } do
					S[name] = at + if name == first then 6 else 1000
				end
				S.WakeAt, S.Air[AIR.CALMAT] = math.huge, -math.huge
				table.clear(beats)
				for _ = 1, 6 do
					MockNet.Step(sim._MockNet)
				end
				expect(beats).toEqual({ at + 1, at + 6 })
			end
		end)

		it("drain the backlog at a sweep, and not at a send between calm Heartbeats", function()
			local sim = newSim(mode)
			local srt = sim._ServerRuntime
			swept(sim)
			local real, drains, credits = Backlog.DrainAll, 0, 0
			local credit = Backlog.GapCredit
			Backlog.DrainAll = function(...)
				drains += 1
				return real(...)
			end
			Backlog.GapCredit = function()
				credits += 1
			end
			local S = srt.Sched
			local function beat()
				drains = 0
				MockNet.Step(sim._MockNet)
				return drains
			end
			-- A resting server would flush twice in this step.
			S.Air[AIR.RESTING] = false
			sim.Server.Note.FireAll(1)
			local sent = beat()
			S.Air[AIR.RESTING] = false
			blobs(sim)
			-- Leave work for the next Beat to drain.
			local carried = beat()
			expect(S.Carry).toBe(true)
			local clock = srt.Clock.Now
			srt.Clock.Now = function()
				return clock() + 0.25 - 1 / 60 - 1e-3 -- just short of a stall
			end
			local after = beat()
			srt.Clock.Now = clock
			swept(sim)
			MockNet.Step(sim._MockNet)
			S.RecheckAt, S.Air[AIR.CALMFRAME], S.Air[AIR.CALMAT] = srt.Frame + 1, srt.Frame + 1, math.huge
			-- Records queued by the sweep's timers must leave at once.
			local sweep = beat()
			Backlog.DrainAll, Backlog.GapCredit = real, credit
			expect(`{sent} {carried} {after} {sweep}`).toBe("0 0 1 1")
			expect(credits).toBe(0)
		end)

		it("stamp a record made just before a manual flush with its own Heartbeat's time", function()
			local sim, log = newSim(mode)
			local srt = sim._ServerRuntime
			local real, beatAt = srt.Sched.Beat, 0
			srt.Sched.Beat = function(rt, ...)
				beatAt = rt.Frame
				return real(rt, ...)
			end
			-- Wait past LowMaxAge so a missing timestamp makes a fresh record look
			-- expired.
			for _ = 1, 60 do
				MockNet.Step(sim._MockNet)
			end
			for _ = 1, 4 do
				swept(sim)
				for _ = 1, 20 do
					MockNet.Step(sim._MockNet)
					if beatAt < srt.Frame then
						break
					end
				end
				-- Verify that this Heartbeat skips the Beat before sending.
				expect(beatAt < srt.Frame).toBe(true)
				table.clear(log)
				sim.Server.Low.Fire(sim.Players[1], 14)
				sim.ServerNet.Flush()
				for _ = 1, 4 do
					MockNet.Step(sim._MockNet)
				end
				expect(#log).toBe(1)
			end
			expect(srt.Stats.Security.LowShed).toBe(0)
		end)

		it("credit a stall whose first Heartbeat fails", function()
			local sim = newSim(mode)
			local srt = sim._ServerRuntime
			local S = srt.Sched
			for _ = 1, 400 do
				MockNet.Step(sim._MockNet)
				if srt.Frame % 30 == 29 and S.Air[AIR.CALMFRAME] > srt.Frame + 1 then
					break
				end
			end
			expect(srt.Frame % 30 == 29 and S.Air[AIR.CALMFRAME] > srt.Frame + 1).toBe(true)
			noFrameYet(srt)
			local credits, credit = {}, Backlog.GapCredit
			Backlog.GapCredit = function(_, gap)
				table.insert(credits, gap)
			end
			local now, serverTime = srt.Clock.Now, srt.Clock.ServerTime
			srt.Clock.Now = function()
				return now() + 0.3
			end
			srt.Clock.ServerTime = function()
				error("no time")
			end
			MockNet.Step(sim._MockNet)
			srt.Clock.ServerTime = serverTime
			MockNet.Step(sim._MockNet)
			Backlog.GapCredit = credit
			expect(#credits).toBe(#sim.Players)
			expect(math.abs(credits[1] - 0.3 - 2 / 60) < 1e-6).toBe(true)
		end)

		it("credit a stall once, from the last Heartbeat and not the last Beat", function()
			local sim = newSim(mode)
			local srt = sim._ServerRuntime
			local real, credits = Backlog.GapCredit, {}
			Backlog.GapCredit = function(ps, gap, now)
				table.insert(credits, gap)
				return real(ps, gap, now)
			end
			-- Let more than 0.25 seconds pass, mostly without a Beat.
			for _ = 1, 25 do
				MockNet.Step(sim._MockNet)
			end
			expect(#credits).toBe(0)
			local S = srt.Sched
			for _ = 1, 200 do
				MockNet.Step(sim._MockNet)
				if S.Air[AIR.CALMAT] > srt.FrameNow + 0.4 and S.Air[AIR.CALMFRAME] > srt.Frame + 3 then
					break -- no other work due during the stall
				end
			end
			noFrameYet(srt)
			local clock = srt.Clock.Now
			srt.Clock.Now = function()
				return clock() + 0.3
			end
			MockNet.Step(sim._MockNet)
			Backlog.GapCredit = real
			expect(#credits).toBe(#sim.Players)
			expect(math.abs(credits[1] - 0.3 - 1 / 60) < 1e-6).toBe(true)
		end)
	end)
end
