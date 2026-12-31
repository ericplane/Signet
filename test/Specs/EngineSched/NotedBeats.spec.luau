--!nonstrict
-- A resting client can note idle Heartbeats and let Tab.CatchUp account for them on the
-- next read. Compare its actions and timing with a client that checks everything every
-- Heartbeat. CalmClient checks that reference against the flush thread. Reading state
-- between actions here would force a catch-up and hide missed work.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Net = require(ReplicatedStorage.Packages.Signet)
local Signet = ReplicatedStorage.Packages.Signet
local ServerSession = require(Signet.Session.Server)
local Why = require(Signet.Debug.Why)
local Intake = require(Signet.Features.ActorIntake)
local Outbox = require(Signet.Features.ActorOutbox)
local Sweeper = require(Signet.Rpc.Rpc)
local Flush = require(Signet.Sched.Flush)
local Tab = require(Signet.Sched.Tab)
local Wake = require(Signet.Sched.Wake)

local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T
local Slot = Harness.Slot

local Bundle = Net.Define("NotedBeats", {
	Press = Net.ToServer(t.U16),
	Hot = Net.ToServerArgs(function(_v: number) end, { Hot = true })(t.U16),
	Aim = Net.ToServer(t.U16, { Delivery = "Latest" }),
	Loose = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
	Slow = Net.ToServer(t.U16, { RateLimit = { PerSecond = 5, Burst = 2 } }),
	Note = Net.ToClient(t.U16),
	Queued = Net.ToClient(t.U16),
	Ask = Net.Call(t.U16, t.U16),
	Never = Net.Call(t.U16, t.U16),
}, { Audience = "Everyone" })
local Granted = Net.Define("NotedBeatsGranted", { Secret = Net.ToServer(t.U16) }, { Audience = "Granted" })

-- Run early and late once each, before and after Signet's Heartbeat handler.
local function newSim(mode: string, fps: number, options: { [string]: any }?)
	local all = { Players = 1, Seed = 5, Mode = mode }
	for name, value in options or {} do
		all[name] = value
	end
	local sim = SignetTest.Loopback(Bundle, all)
	local player = sim.Players[1]
	Harness.ClientFps(sim, player, fps)
	sim._MockNet.SubFrame = true
	local rt, srt = sim._ClientRuntime(player), sim._ServerRuntime
	local s = { Sim = sim, C = sim.As(player), Rt = rt, T = rt.Tab, Player = player, Log = {}, Sweeps = {}, Beats = 0 }
	local function log(text: string)
		table.insert(s.Log, text)
	end
	sim.Server.Ask.Handle(function(_, v)
		return v + 1
	end)
	sim.Server.Never.Handle(function()
		coroutine.yield()
	end)
	for _, name in { "Press", "Hot", "Aim", "Loose", "Slow" } do
		sim.Server[name].On(function(_, v)
			log(`{name} {v} at {srt.Frame}`)
		end)
	end
	s.C.Note.On(function(v)
		log(`Note {v} at {string.format("%.9f", rt.Clock.Now())}`)
	end)
	function s.Call(name: string, v: number, cancel)
		rt.Scheduler.Spawn(function()
			local reply = s.C[name].Try(v, { Timeout = if cancel then 3 else 0.21, Cancel = cancel })
			log(`{name} {v}: {reply.Value or reply.Error} at {string.format("%.9f", rt.Clock.Now())}`)
		end)
	end
	local function listener(slot: string)
		rt.Scheduler.OnHeartbeat(function()
			if s.Looks then
				rt.Tab[Slot.NOTEEND] = 0
			end
			local act = s[slot]
			if act ~= nil then
				s[slot] = nil
				act()
			end
		end)
	end
	Flush.Stop(rt)
	listener("Early")
	Flush.Start(rt)
	listener("Late")
	s.Joined = Harness.Join(sim, player)
	for _, lane in { "R", "U" } do
		local fire = rt.Transport.FireServer
		rt.Transport.FireServer = function(l, frame, ...)
			if l == lane then
				log(`{l} {buffer.len(frame)} B at {string.format("%.9f", rt.Clock.Now())}`)
			end
			return fire(l, frame, ...)
		end
	end
	return s
end

local function step(s, n: number)
	for _ = 1, n do
		MockNet.Step(s.Sim._MockNet)
	end
end

-- Only the first client can postpone accounting for idle Heartbeats.
local function twins(mode: string, fps: number, options: { [string]: any }?)
	local noted, looks = Harness.Twins(function()
		return newSim(mode, fps, options)
	end)
	looks.Looks = true
	Tab.CatchUp(looks.Rt)
	Harness.ShortRests(noted.Rt)
	return noted, looks
end

local function same(a, b, rings: boolean?)
	for _, s in { a, b } do
		Tab.CatchUp(s.Rt)
	end
	expect(a.Rt.Frame).toBe(b.Rt.Frame)
	-- Summing noted frame times can change the last digits.
	expect(math.abs(a.Rt.FrameNow - b.Rt.FrameNow) < 1e-9).toBe(true)
	expect(math.abs(a.Rt.ServerTimeNow - b.Rt.ServerTimeNow) < 1e-9).toBe(true)
	expect(a.Log).toEqual(b.Log)
	expect(Harness.SendState(a.Rt, rings)).toEqual(Harness.SendState(b.Rt, rings))
end

-- Count steps until the client notes n consecutive Heartbeats, or three by default.
local function rest(s, n: number?): number
	for k = 0, 400 do
		if s.T[Slot.NOTE] - Slot.NOTES >= (n or 3) then
			return k
		end
		step(s, 1)
	end
	error("the client never rests")
end

-- Step both clients together while the first rests.
local function restBoth(a, b, n: number)
	step(b, rest(a, n))
end

local acts: { [string]: (any, number) -> () } = {
	Press = function(s, n)
		s.C.Press.Fire(n)
	end,
	["a send on the hot path"] = function(s, n)
		s.C.Hot.Fire(n)
	end,
	Latest = function(s, n)
		s.C.Aim.Fire(n)
	end,
	Unreliable = function(s, n)
		s.C.Loose.Fire(n)
	end,
	["a call"] = function(s, n)
		s.Call("Ask", n)
	end,
	["a call that times out"] = function(s, n)
		s.Call("Never", n)
	end,
	["a message from the server"] = function(s, n)
		s.Sim.Server.Note.Fire(s.Player, n)
	end,
	["a send and a flush"] = function(s, n)
		s.C.Press.Fire(n)
		Harness.Internal.Runtime.Flush(s.Rt)
	end,
	["a send from a listener before the handler"] = function(s, n)
		s.Early = function()
			s.C.Press.Fire(n)
		end
	end,
	["a send from a listener after the handler"] = function(s, n)
		s.Late = function()
			s.C.Press.Fire(n)
		end
	end,
	["a send, and one after its flush"] = function(s, n)
		s.C.Press.Fire(n)
		s.Late = function()
			-- The flush thread resumes at the end of the Heartbeat, before this
			-- deferred work.
			s.Rt.Scheduler.Defer(function()
				s.Rt.Scheduler.Defer(s.C.Press.Fire, 100 + n)
			end)
		end
	end,
	["a send, and a timer after its flush"] = function(s, n)
		s.C.Press.Fire(n)
		s.Late = function()
			s.Rt.Scheduler.Defer(function()
				s.Rt.Scheduler.Defer(s.Call, "Never", n)
			end)
		end
	end,
	["a Latest from a listener after the handler"] = function(s, n)
		s.Late = function()
			s.C.Aim.Fire(n)
		end
	end,
	["a call from a listener after the handler"] = function(s, n)
		s.Late = function()
			s.Call("Ask", n)
		end
	end,
}
local names = {}
for name in acts do
	table.insert(names, name)
end
table.sort(names)

describe("A client's noted Heartbeats", function()
	afterEach(function()
		-- Harness records stale clock reads even if library code catches the error.
		expect(Harness.Behind).toEqual({})
	end)

	for _, pending in { true, false } do
		local when = if pending
			then "every 30 Heartbeats beside a call that waits"
			else "once a second with nothing pending"
		it(`are all but two or three between two safety passes, which come {when}`, function()
			local s = newSim("Integrity", 60)
			if pending then
				s.Call("Never", 1, Net.CancelToken()) -- 3-second timeout
			end
			local sweep, beats, passes = Sweeper.Sweep, 0, {}
			Sweeper.Sweep = function(rt, now)
				if rt == s.Rt then
					table.insert(passes, rt.Frame)
				end
				return sweep(rt, now)
			end
			rest(s)
			local noted, last = 0, s.T[Slot.NOTE]
			table.clear(passes)
			while #passes < 5 do
				step(s, 1)
				local note = s.T[Slot.NOTE]
				noted = if #passes == 0 then 0 elseif note > last then noted + 1 else noted
				last = note
				beats += 1
				assert(beats < 400, "no safety pass")
			end
			Sweeper.Sweep = sweep
			local least, most = Wake.Recheck, Wake.Recheck
			if not pending then
				least, most = 60, 62
			end
			for i = 2, #passes do
				local gap = passes[i] - passes[i - 1]
				expect(`{gap} {gap >= least and gap <= most}`).toBe(`{gap} true`)
			end
			expect(noted >= 4 * (least - 3)).toBe(true)
		end)
	end

	it("catch up once, before a read, and the next Heartbeat looks at everything", function()
		local s = newSim("Integrity", 60)
		local T = s.T
		while T[Slot.NOTE] - Slot.NOTES < 5 or T[Slot.NOTELEFT] < 0.5 do
			step(s, 1)
		end
		local noted = T[Slot.NOTE] - Slot.NOTES
		-- A raw lookup bypasses the harness read that catches up the clock.
		expect(rawget(s.Rt, "Frame")).toBeNil()
		Tab.CatchUp(s.Rt)
		local frame, now, credit = s.Rt.Frame, s.Rt.FrameNow, T[Slot.CREDIT]
		expect(T[Slot.NOTE]).toBe(Slot.NOTES)
		expect(T[Slot.NOTEEND]).toBe(0)
		Tab.CatchUp(s.Rt)
		expect({ s.Rt.Frame, s.Rt.FrameNow, T[Slot.CREDIT] }).toEqual({ frame, now, credit })
		step(s, 1)
		expect(T[Slot.NOTE]).toBe(Slot.NOTES)
		expect(s.Rt.Frame).toBe(frame + 1)
		step(s, noted)
		expect(T[Slot.NOTE] - Slot.NOTES).toBe(noted)
	end)

	it("are counted before Net.Why says how long ago a drop was", function()
		local s = newSim("Integrity", 60)
		for n = 1, 200 do
			s.C.Press.Fire(n)
		end
		rest(s, 20)
		local text = Why.Report(s.Rt, "NotedBeats.Press")
		expect(string.find(text, "last 0%.[3-9] s ago") ~= nil or string.find(text, "last [1-9]%.%d s ago") ~= nil).toBe(
			true
		)
		expect(s.T[Slot.NOTE]).toBe(Slot.NOTES)
	end)

	it("are counted before a drop that game code causes is timed", function()
		local a, b = twins("Integrity", 60)
		local drops = {}
		for _, s in { a, b } do
			for n = 1, 5 do
				s.Sim.Server.Queued.Fire(s.Player, n)
			end
			step(s, 50)
		end
		expect(a.T[Slot.NOTE] > Slot.NOTES).toBe(true)
		for i, s in { a, b } do
			Net.Iter(s.C.Queued, { Max = 2 })
			local stats = s.Rt.Stats.Members["NotedBeats.Queued"]
			expect(stats._ByReason).toEqual({ Iter = 3 })
			drops[i] = stats.Why[stats.WhyHead].At
		end
		expect(math.abs(drops[1] - drops[2]) < 1e-9).toBe(true)
		same(a, b)
	end)

	it("are counted before sends that come from an Actor", function()
		local schedule = Outbox.Schedule
		Outbox.Schedule = function() end -- flush by hand
		local a, b = twins("Integrity", 60)
		for _, s in { a, b } do
			s.C.Slow.Fire(1)
			s.C.Slow.Fire(2) -- burst already spent
			step(s, 2)
		end
		restBoth(a, b, 20)
		for _, s in { a, b } do
			local rt, members = s.Rt, {}
			for _, ds in rt.DefineList do
				for _, ms in ds.Members do
					members[ms.FullName] = ms
				end
			end
			rt.Host.OwnerStamp = function()
				return `sim|{rt.Clock.Cpu()}`
			end
			rt.Host.ActorBridgeSend = function(_owner, ...)
				Intake.Accept(rt, ...)
				return true
			end
			expect(Outbox.Fire(rt, members["NotedBeats.Slow"], nil, 3)).toBeNil()
			expect(Outbox.Fire(rt, members["NotedBeats.Aim"], nil, 4)).toBeNil()
			Outbox.Flush(rt)
			step(s, 4)
		end
		Outbox.Schedule = schedule
		same(a, b)
		local log = table.concat(a.Log, "\n")
		expect(string.find(log, "Slow 3 at", 1, true) ~= nil).toBe(true)
		expect(string.find(log, "Aim 4 at", 1, true) ~= nil).toBe(true)
	end)

	it("are counted in the arithmetic of a resting Heartbeat, whatever its frame time", function()
		local a, b = twins("Integrity", 120)
		local function each(run: (any) -> ())
			run(a)
			run(b)
		end
		local function beat(dt: number)
			each(function(s)
				local net = s.Sim._MockNet
				net.Now += dt
				for _, handler in net.Conns[s.Player].Endpoint.Heartbeats do
					handler(dt)
				end
			end)
		end
		each(function(s)
			-- Send until the first PHASE arrives and frame times start counting.
			for n = 1, 150 do
				s.C.Press.Fire(n)
				step(s, 2)
			end
		end)
		expect(type(a.T[Slot.DT])).toBe("number")
		-- Slow the resting client down to switch to the timer, then speed it up again.
		for _, fps in { 30, 120 } do
			each(function(s)
				Harness.ClientFps(s.Sim, s.Player, fps)
				step(s, 180)
			end)
			same(a, b)
			expect(a.T[Slot.SLOWED] >= Tab.SLOW_MOST).toBe(fps == 30)
			restBoth(a, b, 3)
			-- Leave room for the rest to finish before the safety pass.
			while a.T[Slot.NOTEEND] - a.T[Slot.NOTE] < 9 or a.T[Slot.NOTELEFT] < 0.6 do
				each(function(s)
					step(s, 1)
				end)
			end
			local noted = a.T[Slot.NOTE]
			for _, dt in { 0, 0, 0.3, 1e-6, 0.004, 0.2, 0.008 } do
				beat(dt)
			end
			expect(a.T[Slot.NOTE] - noted).toBe(7)
			same(a, b)
			restBoth(a, b, 3)
			beat(5) -- stall ends the rest
			expect(a.T[Slot.NOTE]).toBe(Slot.NOTES)
			same(a, b)
			each(function(s)
				-- Restore the clock before measuring at the next rate.
				step(s, 1)
			end)
		end
	end)

	it("are counted alike under the timer, and under a faster flush", function()
		for _, server in
			{
				{ ClientFlush = "Timer" },
				{ Limits = { FlushHz = 120, RelFps = 120, UnrelFps = 120, UnrelBps = 20000 } },
			}
		do
			local a, b = twins("Integrity", 240, { Config = { Server = server } })
			for n = 1, 5 do
				for _, s in { a, b } do
					s.C.Press.Fire(n)
					step(s, n)
				end
				restBoth(a, b, 4 * n)
				same(a, b)
			end
		end
	end)

	it("are counted beside an open tab, for a send during a resimulation and for Net.Stats", function()
		local a, b = twins("Integrity", 120)
		for _, s in { a, b } do
			s.Rt.Host.NeverResimulates = false
			s.T[Slot.PROBE], s.T[Slot.ASK] = true, true
		end
		for n = 1, 3 do
			for _, s in { a, b } do
				for _ = 1, 6 do
					s.C.Press.Fire(n)
					step(s, 4)
				end
			end
			restBoth(a, b, 5 * n)
			expect(a.T[Slot.OWNER]).never.toBe(false)
			for _, s in { a, b } do
				s.Rt.Host.IsResimulating = function()
					return n == 1
				end
				-- Move the third send past the half-frame window in which it wakes the
				-- flush.
				s.Sim._MockNet.Now += if n == 3 then 0.01 else 0
				s.C.Press.Fire(100 + n)
				s.Rt.Host.IsResimulating = function()
					return false
				end
			end
			expect(Harness.Internal.Runtime.Stats(a.Rt).Phase).toEqual(Harness.Internal.Runtime.Stats(b.Rt).Phase)
			for _, s in { a, b } do
				step(s, 5)
			end
			same(a, b)
		end
		local log = table.concat(a.Log, "\n")
		expect(string.find(log, "Press 101 at", 1, true) ~= nil).toBe(false)
		expect(string.find(log, "Press 103 at", 1, true) ~= nil).toBe(true)
	end)

	it("end for a cancelled call, and for an event that waited too long for its grant", function()
		local a, b = twins("Off", 60, { Defines = { Granted } })
		for _, s in { a, b } do
			s.Cancel = Net.CancelToken()
			s.Call("Never", 1, s.Cancel)
			s.Sim.AsOf(Granted, s.Player).Secret.Fire(2)
			step(s, 4)
		end
		restBoth(a, b, 9)
		a.Cancel:Cancel()
		b.Cancel:Cancel()
		for _, s in { a, b } do
			step(s, 1900) -- past the 30-second hold limit
			expect(Harness.Internal.Runtime.Stats(s.Rt).Security.HoldExpired).toBe(1)
		end
		same(a, b)
		expect(string.find(table.concat(a.Log, "\n"), "Never 1: Cancelled at", 1, true) ~= nil).toBe(true)
	end)

	it("let no library code read a clock behind (the check in Harness)", function()
		local s = newSim("Integrity", 60)
		rest(s)
		local ok, problem = pcall(Wake.Due, s.Rt, 0)
		expect(ok).toBe(false)
		expect(string.find(problem, "rt.Frame read behind", 1, true) ~= nil).toBe(true)
		expect(#Harness.Behind).toBe(1)
		table.clear(Harness.Behind)
		-- Reading Frame from the test must catch up the client.
		expect(s.Rt.Frame > 0).toBe(true)
		expect(s.T[Slot.NOTE]).toBe(Slot.NOTES)
	end)
end)

-- Use Off because Integrity splits key generation into jobs by CPU time.
describe("A client's noted Heartbeats and a new handshake", function()
	it("end for the server's REHELLO, as on a client that notes none", function()
		local a, b = twins("Off", 240)
		for _ = 1, 3 do
			for _, s in { a, b } do
				local srt = s.Sim._ServerRuntime
				step(s, 38)
				ServerSession.Rehello(srt, srt.Sessions[s.Player], 1)
				step(s, 40)
				s.C.Press.Fire(1)
				step(s, 9)
			end
			same(a, b)
		end
		expect(a.Rt.Client.State).toBe("Ready")
	end)
end)

-- Odd rates keep sends and the end of a rest away from boundaries where rounding could
-- decide whether a send is in time.
for _, mode in { "Integrity", "Off" } do
	for _, fps in { 60.7, 143.9, 239.7 } do
		describe(`A client's noted Heartbeats, {mode}, {fps} FPS`, function()
			for _, name in names do
				it(`end for {name}, as on a client that notes none`, function()
					local a, b = twins(mode, fps)
					local noted = 0
					for n = 1, 6 do
						-- Vary how many Heartbeats the client has noted before the
						-- action.
						for _, s in { a, b } do
							step(s, 31 + 5 * n)
						end
						noted += if a.T[Slot.NOTE] > Slot.NOTES then 1 else 0
						acts[name](a, n)
						acts[name](b, n)
						for _, s in { a, b } do
							step(s, n)
						end
						same(a, b)
					end
					expect(noted >= 4).toBe(true)
					expect(#a.Log >= 6).toBe(true)
				end)
			end

			it("do what a client does that notes none, over uneven frames", function()
				local a, b = twins(mode, fps)
				local noted, rng = 0, Random.new(11)
				for n = 1, 150 do
					local act = acts[names[rng:NextInteger(1, #names)]]
					local count = if rng:NextInteger(1, 4) == 1 then rng:NextInteger(20, 90) else rng:NextInteger(1, 12)
					local rate = if rng:NextInteger(1, 6) == 1
						then ({ 25.3, 45.7, 61.3, 91.1, 143.9, 233.7 })[rng:NextInteger(1, 6)]
						else nil
					for _, s in { a, b } do
						if rate ~= nil then
							Harness.ClientFps(s.Sim, s.Player, rate)
							-- Catch up before changing rates. The simulator's first dt
							-- at the new rate differs from the time since the last
							-- frame.
							Tab.CatchUp(s.Rt)
							step(s, 3)
						end
						act(s, n)
						step(s, count)
					end
					noted = math.max(noted, a.T[Slot.NOTE] - Slot.NOTES)
					if rng:NextInteger(1, 3) == 1 then
						same(a, b)
					end
				end
				same(a, b, true)
				expect(noted > 20).toBe(true)
				expect(#a.Log > 200).toBe(true)
				expect(Harness.Balances(a.Rt)).toEqual(Harness.Balances(b.Rt))
			end)
		end)
	end
end
