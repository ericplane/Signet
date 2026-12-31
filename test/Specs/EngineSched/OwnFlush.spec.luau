--!nonstrict
-- Check when a resting client's send wakes the flush thread, what leaves together and
-- whether the client can keep resting when other work intervenes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Signet = ReplicatedStorage.Packages.Signet
local Phase = require(Signet.Sched.Phase)
local Tab = require(Signet.Sched.Tab)
local Wake = require(Signet.Sched.Wake)

local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Slot = Harness.Slot
local PERIOD, BANK = 1 / 60, 3 -- seconds per period and periods of banked credit

local raised = { PerSecond = 600, Burst = 600 }
local Bundle = Net.Define("OwnFlush", {
	Press = Net.ToServer(t.U16, { RateLimit = raised }),
	Text = Net.ToServer(t.String(), { RateLimit = raised }),
	Aim = Net.ToServer(t.U16, { Delivery = "Latest", RateLimit = raised }),
	Loose = Net.ToServer(t.U16, { Delivery = "Unreliable", RateLimit = raised }),
	Never = Net.Call(t.U16, t.U16),
	Inbound = Net.CallClient(t.U16, t.U16, { Timeout = 5 }),
}, { Audience = "Everyone" })

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function step(s, n: number)
	for _ = 1, n do
		MockNet.Step(s.Sim._MockNet)
	end
end

-- Sent holds reliable frame times and Datagrams counts other frames. Held delays the
-- flush thread until release runs. Early runs once before Signet's handler and Late
-- once after it. Every runs on each Heartbeat. Looks counts only Heartbeats that check
-- everything.
local function newSim(mode: string, fps: number, clientFlush: string?)
	local config = { Server = { ClientFlush = clientFlush } }
	local sim = track.Loopback(Bundle, { Players = 1, Seed = 5, Mode = mode, Config = config })
	local player = sim.Players[1]
	Harness.ClientFps(sim, player, fps)
	sim._MockNet.SubFrame = true
	local rt = sim._ClientRuntime(player)
	local s: any =
		{ Sim = sim, C = sim.As(player), Rt = rt, T = rt.Tab, Got = {}, Sent = {}, Datagrams = 0, Beats = 0, Looks = 0 }
	for _, name in { "Press", "Text", "Aim", "Loose" } do
		sim.Server[name].On(function(_, v)
			table.insert(s.Got, v)
		end)
	end
	sim.Server.Never.Handle(function()
		coroutine.yield()
	end)
	local transport, defer = rt.Transport, rt.Scheduler.Defer
	rt.Transport = setmetatable({
		FireServer = function(lane, ...)
			local throws = s.Throws
			s.Throws = nil
			if throws then
				error("refused", 0)
			elseif lane == "R" then
				table.insert(s.Sent, rt.Clock.Now())
			else
				s.Datagrams += 1
			end
			return transport.FireServer(lane, ...)
		end,
	}, { __index = transport })
	rt.Scheduler.Defer = function(thread, value, ...)
		if s.Held ~= nil and thread == rt.Sched.Thread then
			table.insert(s.Held, value)
			return thread
		end
		return defer(thread, value, ...)
	end
	local note = 0
	local function listener(slot: string)
		rt.Scheduler.OnHeartbeat(function()
			if slot == "Late" and s.T[Slot.NOTE] <= note then
				s.Looks += 1
			end
			local act = s[slot]
			if act ~= nil then
				s[slot] = nil
				act()
			end
			note = s.T[Slot.NOTE]
		end)
	end
	local Flush = require(Signet.Sched.Flush)
	Flush.Stop(rt)
	listener("Early")
	Flush.Start(rt)
	listener("Late")
	rt.Scheduler.OnHeartbeat(function()
		s.Beats += 1
		s.BeatAt = rt.Clock.Now()
		if s.Every ~= nil then
			s.Every()
		end
	end)
	Harness.Join(sim, player)
	return s
end

local function release(s)
	local held = s.Held
	s.Held = nil
	for _, value in held do
		s.Rt.Scheduler.Spawn(s.Rt.Sched.Thread, value)
	end
end

-- Request a flush through the tab, through Tab.May outside it or through Wake.MarkDirty
-- alone.
local function ask(s, how: string)
	if how == "on the tab" then
		s.C.Press.Fire(7)
	elseif how == "off it" then
		s.C.Text.Fire("a")
	else
		s.Rt.Scheduler.Spawn(s.C.Never.Try, 7, { Timeout = 30 })
	end
end
local WAYS = { "on the tab", "off it", "a call" }

-- Wait for the client to rest with a full bank of timer credit.
local function rest(s)
	local T = s.T
	for _ = 1, 200 do
		if T[Slot.NOTE] - Slot.NOTES >= 3 and Tab.Banked(T) > BANK * PERIOD - 1e-9 then
			return
		end
		step(s, 1)
	end
	error("the client does not rest")
end

-- Two flushes containing only Press records open its tab.
local function open(s)
	for n = 1, 3 do
		s.C.Press.Fire(n)
		step(s, 1)
	end
	rest(s)
	expect(s.T[Slot.OWNER]).never.toBe(false)
	table.clear(s.Got)
	table.clear(s.Sent)
end

-- Send every Heartbeat until the first PHASE_ASK leaves and the client starts measuring
-- the stream.
local function stream(s)
	s.Every = function()
		s.C.Press.Fire(0)
	end
	Harness.StepUntil(s.Sim, function()
		return s.T[Slot.SEQ] > 0
	end, 200, "a PHASE_ASK")
	s.Every = nil
	rest(s)
	s.T[Slot.GATHER], s.T[Slot.NOTEEND] = 0, 0
	rest(s)
end

-- The client owns its realm and refreshes its stamp every second.
local function owned(s)
	local rt, owner = s.Rt, s.Rt.Lifecycle
	owner.Owner, owner.Token, owner.NextRefresh = "Owned", "me", rt.Clock.Now() + 1
	require(Signet.Session.Lifecycle).RefreshOwner(rt, rt.Clock.Now())
end

-- Run a client Heartbeat by hand after dt seconds. The next step runs deferred work
-- apart from the flush kept in Held.
local function beat(s, dt: number)
	local net = s.Sim._MockNet
	net.Now += dt
	for _, handler in net.Conns[s.Sim.Players[1]].Endpoint.Heartbeats do
		handler(dt)
	end
end

-- Run a timer and a later resumption between the same two client Heartbeats, both at
-- the next step's time.
local function cycles(s, first: () -> (), second: (() -> ())?)
	s.Rt.Scheduler.Delay(0, first)
	local off
	off = s.Sim._ServerRuntime.Scheduler.OnHeartbeat(function()
		off()
		if second ~= nil then
			second()
		end
	end)
	step(s, 1)
end

local function clean(s)
	expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
	expect(s.Sim.Violations(s.Sim.Players[1])).toEqual({})
end

for _, mode in { "Integrity", "Off" } do
	for _, fps in { 60.7, 239.7 } do
		describe(`A resting client's send, {mode}, {fps} FPS`, function()
			it(
				"leaves at the end of its resumption cycle, with the others of that cycle, and the rest goes on",
				function()
					local s = newSim(mode, fps)
					open(s)
					for n = 1, 6 do
						rest(s)
						local noted, now, frames = s.T[Slot.NOTE], s.Rt.Clock.Now(), #s.Sent
						s.C.Press.Fire(n)
						s.C.Press.Fire(n + 100)
						expect(#s.Sent).toBe(frames)
						step(s, 1)
						expect(#s.Sent).toBe(frames + 1)
						expect(s.Sent[#s.Sent]).toBe(now)
						expect(s.T[Slot.NOTE] > noted).toBe(true)
					end
					step(s, 3)
					expect(s.Got).toEqual({ 1, 101, 2, 102, 3, 103, 4, 104, 5, 105, 6, 106 })
					clean(s)
				end
			)

			it("does so beside other members' sends and datagrams too", function()
				local s = newSim(mode, fps)
				for n = 1, 6 do
					rest(s)
					local now, frames = s.Rt.Clock.Now(), #s.Sent
					s.C.Press.Fire(n)
					s.C.Text.Fire("a")
					if n % 2 == 0 then
						s.C.Loose.Fire(n + 10)
						s.C.Aim.Fire(n + 20)
					end
					step(s, 1)
					expect(#s.Sent).toBe(frames + 1)
					expect(s.Sent[#s.Sent]).toBe(now)
				end
				step(s, 3)
				expect(#s.Got).toBe(18)
				clean(s)
			end)

			it("takes a datagram along that follows it", function()
				local s = newSim(mode, fps)
				for n = 1, 2 do
					open(s)
					local frames, datagrams = #s.Sent, s.Datagrams
					s.C.Press.Fire(n)
					s.C.Loose.Fire(n + 10)
					step(s, 1)
					expect({ #s.Sent - frames, s.Datagrams - datagrams }).toEqual({ 1, 1 })
				end
				clean(s)
			end)

			it("takes a control record along that follows it", function()
				local s = newSim(mode, fps)
				local token = Net.CancelToken()
				s.Rt.Scheduler.Spawn(s.C.Never.Try, 1, { Timeout = 30, Cancel = token })
				step(s, 1)
				open(s)
				s.C.Press.Fire(1)
				token:Cancel()
				step(s, 1)
				expect(#s.Sent).toBe(1)
				step(s, 3)
				expect({ #s.Sent, s.Got }).toEqual({ 1, { 1 } })
				clean(s)
			end)

			it("is not asked for while the Heartbeat has other work, here a Latest over the event limit", function()
				local s = newSim(mode, fps)
				open(s)
				-- Close the tab to return its share of the allowance.
				Tab.Close(s.Rt)
				local events = s.Rt.Client.Mirror.Events
				local tokens, rate = events.Tokens, events.Rate
				events.Tokens, events.Rate = 0, 0
				s.C.Aim.Fire(1)
				step(s, 5)
				expect(s.Datagrams).toBe(0)
				events.Tokens, events.Rate = tokens, rate
				s.Held = {}
				s.C.Press.Fire(2)
				expect(s.Held).toEqual({})
				s.Held = nil
				step(s, 5)
				expect({ #s.Sent, s.Datagrams, #s.Got }).toEqual({ 1, 1, 2 })
				clean(s)
			end)

			it("takes a burst past the tab's end whole, and leaves nothing for the next Heartbeat", function()
				local s = newSim(mode, fps, "Timer")
				open(s)
				-- Each turn of the watchdog closes the tab.
				for _ = 1, 3 do
					rest(s)
					local frames = #s.Sent
					for n = 1, 250 do
						s.C.Press.Fire(n)
					end
					expect(s.T[Slot.OWNER]).never.toBe(false)
					step(s, 1)
					expect(#s.Sent).toBe(frames + 1)
					s.Held = {}
					beat(s, 1 / fps)
					expect(s.Held).toEqual({})
					release(s)
					step(s, 30) -- allow the rate bucket to refill
				end
				expect(#s.Got).toBe(750)
				clean(s)
			end)

			it("leaves on the Heartbeat whose listener made it, before Signet's handler or after it", function()
				local s = newSim(mode, fps)
				open(s)
				for n = 1, 6 do
					rest(s)
					local frames, now = #s.Sent, nil
					s[if n % 2 == 0 then "Early" else "Late"] = function()
						now = s.Rt.Clock.Now()
						s.C.Press.Fire(n)
					end
					step(s, 1)
					expect(#s.Sent).toBe(frames + 1)
					expect(s.Sent[#s.Sent]).toBe(now)
				end
				step(s, 3)
				expect(s.Got).toEqual({ 1, 2, 3, 4, 5, 6 })
				clean(s)
			end)

			it(
				"waits for the Heartbeat when one of the same frame left before it, and so do the next ten seconds'",
				function()
					local s = newSim(mode, fps)
					open(s)
					local n = 0
					local function press()
						n += 1
						s.C.Press.Fire(n)
					end
					cycles(s, press, press)
					local now = s.Rt.Clock.Now()
					expect(s.Sent).toEqual({ now })
					step(s, 1)
					expect(#s.Sent).toBe(2)
					expect(s.Sent[2] > now).toBe(true)
					for _ = 1, 30 do
						rest(s)
						local frames = #s.Sent
						cycles(s, press, press)
						-- A send within half a frame of a Heartbeat still leaves on
						-- that Heartbeat, as a listener's send would.
						local early = if s.Rt.Clock.Now() - s.BeatAt < 0.5 / fps - 1e-9 then 1 else 0
						expect(#s.Sent).toBe(frames + early)
						step(s, 1)
						expect(#s.Sent).toBe(frames + early + 1)
					end
					while s.T[Slot.GATHER] > s.Rt.Clock.Now() do
						step(s, 1)
					end
					expect(s.Rt.Clock.Now() - now > 9.9).toBe(true)
					step(s, 1)
					rest(s)
					local frames = #s.Sent
					cycles(s, press)
					expect(#s.Sent).toBe(frames + 1)
					expect(s.Sent[#s.Sent]).toBe(s.Rt.Clock.Now())
					step(s, 3)
					expect(#s.Got).toBe(n)
					for i, v in s.Got do
						expect(v).toBe(i)
					end
					clean(s)
				end
			)

			it("spends the timer's credit: no more frames over any stretch than its rate and its bank allow", function()
				local s = newSim(mode, fps, "Timer")
				local random, n = Random.new(7), 0
				open(s)
				local function press()
					n += 1
					s.C.Press.Fire(n)
				end
				for _ = 1, 240 do
					-- Let every send request its own flush.
					s.T[Slot.GATHER] = 0
					if random:NextNumber() < 0.9 then
						cycles(s, press, if random:NextNumber() < 0.5 then press else nil)
						if random:NextNumber() < 0.5 then
							press()
						end
					else
						step(s, random:NextInteger(1, 8))
					end
				end
				-- Credit changes on Heartbeats, so allow one Heartbeat at each end of
				-- the interval. At low rates the last flush can also borrow from the
				-- next Heartbeat when both flush.
				local most = BANK + (if fps < 66 then 3 else 2) / (PERIOD * fps) + 1e-6
				local near = 0
				for i = 1, #s.Sent do
					for j = i + 1, math.min(i + 40, #s.Sent) do
						near = math.max(near, j - i + 1 - (s.Sent[j] - s.Sent[i]) / PERIOD)
					end
				end
				expect(near <= most).toBe(true)
				-- Check that the sends actually approach the limit at higher rates.
				expect(near > BANK - 0.5 or fps < 100).toBe(true)
				step(s, 10)
				expect(#s.Got).toBe(n)
				clean(s)
			end)
		end)

		describe(`Between a resting client's send and its flush, {mode}, {fps} FPS`, function()
			local cases: { [string]: (any) -> () } = {
				["nothing else"] = function() end,
				["a datagram"] = function(s)
					s.C.Loose.Fire(50)
				end,
				["another member's send"] = function(s)
					s.C.Text.Fire("b")
				end,
				["another send of the member"] = function(s)
					s.C.Press.Fire(51)
				end,
				["a read of the counters"] = function(s)
					s.Sim.ClientNet(s.Sim.Players[1]).Stats()
				end,
				["a deadline"] = function(s)
					Wake.At(s.Rt, s.Rt.Clock.Now())
				end,
				["a flush by hand"] = function(s)
					s.Sim.ClientNet(s.Sim.Players[1]).Flush()
				end,
			}
			for what, act in cases do
				for _, slot in { "Early", "Late" } do
					it(
						`a Heartbeat with {what} {if slot == "Early" then "before" else "after"} it: one frame`,
						function()
							for _, how in WAYS do
								local s = newSim(mode, fps)
								open(s)
								local credit = Tab.Banked(s.T)
								s.Held = {}
								ask(s, how)
								expect(s.Held).toEqual({ Wake.RISE })
								s[slot] = function()
									act(s)
								end
								beat(s, 1 / fps)
								-- The handler must leave the flush to the pending RISE.
								expect(s.Held).toEqual({ Wake.RISE })
								expect(#s.Sent).toBe(0)
								release(s)
								expect(#s.Sent).toBe(1)
								expect(Tab.Banked(s.T) <= credit + 1 / fps - PERIOD + 1e-9).toBe(true)
								step(s, 3)
								expect(#s.Sent).toBe(1)
								table.sort(s.Got, function(a, b)
									return tostring(a) < tostring(b)
								end)
								if what == "another member's send" then
									expect(s.Got[#s.Got]).toBe("b")
								elseif how ~= "a call" then
									expect(s.Got[#s.Got]).toBe(if how == "off it" then "a" else 7)
								end
								rest(s)
								clean(s)
							end
						end
					)
				end
			end

			it("a Heartbeat's time is known, noted or not", function()
				for _, member in { "Press", "Text" } do
					local s = newSim(mode, fps)
					-- The first send for a member takes the general path.
					s.C.Text.Fire("a")
					step(s, 1)
					if member == "Press" then
						open(s)
					else
						rest(s)
					end
					s.Sim._MockNet.Now = s.T[Slot.NOTESTOP] - s.T[Slot.NOTELEFT]
					s.Held = {}
					s.C[member].Fire(if member == "Press" then 1 else "a")
					for _ = 1, if member == "Press" then 2 else 1 do
						beat(s, 1 / fps)
						local last = s.T[Slot.NOTESTOP] - s.T[Slot.NOTELEFT]
						expect(math.abs(last - s.Sim._MockNet.Now) < 1e-9).toBe(true)
					end
					release(s)
					clean(s)
				end
			end)

			it("a resume that never comes: the third Heartbeat takes the send", function()
				local s = newSim(mode, fps)
				open(s)
				for n = 1, 4 do
					rest(s)
					local frames = #s.Sent
					s.Held = {}
					s.C.Press.Fire(n)
					for _ = 1, 3 do
						expect(s.Held).toEqual({ Wake.RISE })
						beat(s, 1 / fps)
					end
					expect(s.Held).toEqual({ Wake.RISE, Wake.DECIDED })
					table.remove(s.Held, 1)
					release(s)
					expect(#s.Sent).toBe(frames + 1)
				end
				step(s, 3)
				expect(s.Got).toEqual({ 1, 2, 3, 4 })
				clean(s)
			end)

			it("a resume that the scheduler refuses: the next Heartbeat takes the send", function()
				for _, how in WAYS do
					local s = newSim(mode, fps)
					open(s)
					local defer, refused = s.Rt.Scheduler.Defer, 0
					s.Rt.Scheduler.Defer = function(thread, ...)
						if thread == s.Rt.Sched.Thread then
							refused += 1
							error("refused", 0)
						end
						return defer(thread, ...)
					end
					ask(s, how)
					s.Rt.Scheduler.Defer = defer
					expect(refused).toBe(1)
					s.Held = {}
					beat(s, 1 / fps)
					expect(#s.Held).toBe(1)
					release(s)
					expect(#s.Sent).toBe(1)
					step(s, 3)
					expect(#s.Got).toBe(if how == "a call" then 0 else 1)
					clean(s)
				end
			end)

			it("a flush that stops and starts again: the first Heartbeat takes the send", function()
				local s = newSim(mode, fps)
				local Flush = require(Signet.Sched.Flush)
				open(s)
				s.Held = {}
				s.C.Press.Fire(7)
				Flush.Stop(s.Rt)
				Flush.Start(s.Rt)
				table.clear(s.Held)
				beat(s, 1 / fps)
				expect(#s.Held).toBe(1)
				release(s)
				expect(#s.Sent).toBe(1)
				step(s, 3)
				expect(s.Got).toEqual({ 7 })
				clean(s)
			end)
		end)
	end

	describe(`The timer's credit for a resting client's sends, {mode}`, function()
		it("may be short by what the coming Heartbeat adds, where each may flush, and by a period at most", function()
			for _, case in
				{
					{ 239.7, 1e-6, false },
					{ 60.7, 1 / 61, true },
					{ 60.7, 1 / 60.5, false },
					{ 30, 1 / 61, true },
					{ 30, 1 / 59, false },
				}
			do
				local fps, short, covered = table.unpack(case)
				for _, how in WAYS do
					local s = newSim(mode, fps, "Timer")
					open(s)
					-- At 30 FPS two sends can land in one frame.
					s.T[Slot.GATHER], s.T[Slot.NOTEEND] = 0, 0
					step(s, 2)
					rest(s)
					Tab.CatchUp(s.Rt)
					s.T[Slot.CREDIT] = PERIOD - short
					s.Held = {}
					ask(s, how)
					expect({ case, #s.Held }).toEqual({ case, if covered then 1 else 0 })
					release(s)
					expect({ case, #s.Sent }).toEqual({ case, if covered then 1 else 0 })
					step(s, 4)
					expect(#s.Sent).toBe(1)
					clean(s)
				end
			end
		end)

		it("goes when the server's frame limit has less than a frame left", function()
			for _, member in { "Press", "Text" } do
				local s = newSim(mode, 239.7, "Timer")
				if member == "Press" then
					open(s)
				else
					rest(s)
				end
				Tab.CatchUp(s.Rt)
				local frames = s.Rt.Client.Mirror.RFrames
				s.T[Slot.FRAMESLEFT], s.T[Slot.FRAMESAT] = 1.2, s.Rt.FrameNow
				frames.Tokens, frames.Last = 1.2, s.Rt.FrameNow
				table.clear(s.Sent)
				s.Held = {}
				s.C[member].Fire(if member == "Press" then 1 else "a")
				release(s)
				expect(#s.Sent).toBe(1)
				expect({ member, s.T[Slot.CREDIT] <= 0 }).toEqual({ member, true })
			end
		end)

		for _, member in { "Press", "Text" } do
			it(`is spent ahead by one Heartbeat's at most on a client that sends on each: {member}`, function()
				local fps = 65.9
				local s = newSim(mode, fps, "Timer")
				rest(s)
				local T, rel, late = s.T, s.Rt.Client.Rel, 0
				table.clear(s.Sent)
				s.Every = function()
					-- Count a send as late if the previous record still waits in the
					-- tab or reliable queue.
					late += if T[Slot.AT] > Tab.HEAD or rel.Count >= rel.Head then 1 else 0
					s.C[member].Fire(if member == "Press" then 1 else "a")
				end
				local beats = s.Beats
				step(s, 600)
				beats = s.Beats - beats
				expect(math.abs(beats - 10 * fps) <= 1).toBe(true)
				expect(#s.Sent <= 10 / PERIOD + BANK + 3 / (PERIOD * fps)).toBe(true)
				expect(#s.Sent >= 10 / PERIOD).toBe(true)
				-- Only sends above the timer's rate should have to wait for a
				-- Heartbeat.
				expect(late <= beats - 10 / PERIOD + 1).toBe(true)
				clean(s)
			end)
		end
	end)

	it(`A client that has become slow makes its lone sends' flushes, whatever it streamed before, {mode}`, function()
		local s = newSim(mode, 239.7)
		stream(s)
		expect(s.T[Slot.DENS] > 1.5).toBe(true)
		Harness.ClientFps(s.Sim, s.Sim.Players[1], 59.3)
		Harness.StepUntil(s.Sim, function()
			return s.T[Slot.SLOWED] >= Tab.SLOW_MOST and s.T[Slot.NOTE] > Slot.NOTES
		end, 400, "a slow client")
		for n = 1, 20 do
			rest(s)
			s.Held = {}
			beat(s, 1 / 59.3)
			s.Sim._MockNet.Now += 0.75 / 59.3
			s.C.Press.Fire(n)
			expect(s.Held).toEqual({ Wake.RISE })
			release(s)
			step(s, 3)
		end
		clean(s)
	end)

	describe(`The flush a resting client's send asks for, {mode}`, function()
		it("keeps a frame whose send threw, and the order", function()
			local s = newSim(mode, 239.7)
			local logs = Harness.Logs()
			open(s)
			s.Throws = true
			s.C.Press.Fire(1)
			s.C.Press.Fire(2)
			s.Late = function()
				s.C.Press.Fire(3)
			end
			step(s, 1)
			s.C.Press.Fire(4)
			step(s, 5)
			rest(s)
			s.C.Press.Fire(5)
			step(s, 3)
			expect(s.Got).toEqual({ 1, 2, 3, 4, 5 })
			expect(#logs.Find("FLUSH_ERROR")).toBe(1)
			logs.Stop()
			clean(s)
		end)

		for _, inner in { "Press", "Text" } do
			for _, late in { false, true } do
				it(
					`sends what a transport sends from inside it with a later Heartbeat: {inner}, {if late
						then "the Heartbeat's flush"
						else "its own"}`,
					function()
						local s = newSim(mode, 239.7, "Timer")
						local transport = s.Rt.Transport
						for n = 1, 4 do
							open(s)
							local again = true
							s.Rt.Transport = setmetatable({
								FireServer = function(...)
									if again then
										again = false
										s.C[inner].Fire(if inner == "Press" then n + 10 else "in")
									end
									return transport.FireServer(...)
								end,
							}, { __index = transport })
							if late then
								Tab.CatchUp(s.Rt)
								s.T[Slot.CREDIT] = PERIOD / 2
							end
							local now = s.Rt.Clock.Now()
							s.C.Press.Fire(n)
							step(s, 5)
							s.Rt.Transport = transport
							expect(s.Sent[1] > now).toBe(late)
							expect(s.Got).toEqual({ n, if inner == "Press" then n + 10 else "in" })
							expect(#s.Sent).toBe(2)
						end
						clean(s)
					end
				)
			end
		end

		it("numbers its frames for the phase flush, as the timer's", function()
			local s = newSim(mode, 239.7)
			local T = s.T
			stream(s)
			-- Space the sends until the client no longer sees a steady stream.
			for _ = 1, 40 do
				s.C.Press.Fire(0)
				step(s, 1)
				rest(s)
			end
			for _ = 1, 3 do
				rest(s)
				expect(T[Slot.OWNER]).never.toBe(false)
				local seq, frames = T[Slot.SEQ], #s.Sent
				T[Slot.TARGET][(seq + 1) % 256 + 1], T[Slot.EXTRA][(seq + 1) % 256 + 1] = -1, -1
				s.C.Press.Fire(1)
				step(s, 1)
				expect(#s.Sent).toBe(frames + 1)
				expect(T[Slot.SEQ]).toBe(seq + 1)
				if mode == "Integrity" then
					expect(s.Rt.Client.TxR.Seq).toBe(seq + 1)
				end
				expect(T[Slot.TARGET][(seq + 1) % 256 + 1]).toBe(0)
				expect(T[Slot.EXTRA][(seq + 1) % 256 + 1]).toBe(1)
			end
			clean(s)
		end)

		it("counts each Heartbeat once in Net.Stats().Phase, whatever is sent when", function()
			local s = newSim(mode, 239.7)
			stream(s)
			local function counted(): number
				local state, sum = Harness.SendState(s.Rt), 0
				for _, name in { "Idle", "Wait", "Flush", "Sparse", "Probe", "Second", "Late", "Stale", "Slow" } do
					sum += state[`Count {name}`]
				end
				return sum
			end
			rest(s)
			local random = Random.new(11)
			local acts = {
				function()
					s.C.Press.Fire(1)
				end,
				function()
					s.C.Text.Fire("t")
				end,
				function()
					s.C.Aim.Fire(2)
				end,
				function()
					s.C.Loose.Fire(3)
				end,
			}
			local function act()
				if random:NextNumber() < 0.8 then
					acts[1]()
				else
					acts[random:NextInteger(1, #acts)]()
				end
			end
			for round = 1, 12 do
				local before, beats = counted(), s.Beats
				for _ = 1, 40 do
					if random:NextNumber() < 0.5 then
						s.T[Slot.GATHER] = 0
					end
					local roll = random:NextInteger(1, 6)
					if roll == 1 then
						act()
						step(s, 1)
					elseif roll == 2 then
						cycles(s, act, act)
					elseif roll == 3 then
						s.Early = act
						step(s, 1)
					elseif roll == 4 then
						s.Late = act
						step(s, 1)
					else
						step(s, random:NextInteger(1, 5))
					end
				end
				expect({ round, counted() - before }).toEqual({ round, s.Beats - beats })
			end
			clean(s)
		end)

		it("leaves a deadline where it was: a call times out as soon while lone sends go on", function()
			local s = newSim(mode, 239.7)
			open(s)
			local rt, took = s.Rt, {}
			for round = 1, 2 do
				rt.Scheduler.Spawn(function()
					local from = rt.Clock.Now()
					local reply = s.C.Never.Try(1, { Timeout = 0.5 })
					expect(reply.Error).toBe("Timeout")
					took[round] = rt.Clock.Now() - from
				end)
				for n = 1, 60 do
					if round == 2 and n % 3 == 0 then
						s.C.Press.Fire(n)
					end
					step(s, 1)
				end
			end
			expect(#took).toBe(2)
			expect(math.abs(took[2] - took[1]) <= PERIOD).toBe(true)
			clean(s)
		end)

		it("counts in the stream's density: two a server frame are a steady stream, one is not", function()
			-- Give each send a client frame of its own.
			for _, each in { 1, 2 } do
				local s = newSim(mode, 239.7)
				local T = s.T
				stream(s)
				local function press()
					s.C.Press.Fire(1)
				end
				for _ = 1, 120 do
					if each == 2 then
						press()
					end
					s.Late = press
					step(s, 1)
				end
				expect(T[Slot.GATHER]).toBe(0)
				if each == 2 then
					expect(math.abs(T[Slot.DENS] - 2) < 0.1).toBe(true)
					-- The phase flush accounts for these sends.
					expect(T[Slot.LONES]).toBe(0)
				else
					-- A Heartbeat with records must count the lone sends that earlier
					-- Heartbeats skipped.
					expect(T[Slot.LONES] > 5).toBe(true)
					T[Slot.GATHER], T[Slot.NOTEEND] = math.huge, 0
					step(s, 1)
					press()
					step(s, 1)
					expect(T[Slot.LONES]).toBe(0)
					expect(math.abs(T[Slot.DENS] - 1) < 0.2).toBe(true)
				end
				clean(s)
			end
		end)
	end)
end

-- Send at most once per Heartbeat for n steps, before or after Signet's handler or
-- between Heartbeats. Return the Heartbeat count, the number of full checks and the
-- longest wait for a frame.
local function lone(s, member: string, slot: string, n: number): (number, number, number)
	local every = if s.Fps > 100 then 4 else 1
	local count, asked, beats, looks = 0, {}, s.Beats, s.Looks
	local function send()
		count += 1
		table.insert(asked, s.Rt.Clock.Now())
		s.C[member].Fire(if member == "Press" then #s.Got + 1 else "text")
	end
	local on = true
	local function act()
		s[slot] = if on then act else nil
		if (s.Beats + (if slot == "Early" then 1 else 0)) % every == 0 then
			send()
		end
	end
	if slot ~= "Between" then
		s[slot] = act
	end
	table.clear(s.Sent)
	for _ = 1, n do
		if slot == "Between" then
			send()
		end
		step(s, 1)
	end
	on = false
	step(s, 3)
	local longest, i = 0, 1
	for _, at in asked do
		while s.Sent[i] ~= nil and s.Sent[i] < at do
			i += 1
		end
		longest = math.max(longest, (s.Sent[i] or math.huge) - at)
	end
	return s.Beats - beats, s.Looks - looks, longest
end

for _, mode in { "Integrity", "Off" } do
	for _, fps in { 59.3, 60.7, 239.7 } do
		for _, member in { "Press", "Text" } do
			for _, slot in { "Early", "Late", "Between" } do
				if fps < 60 and slot == "Between" then
					-- Below 60 FPS two sends can fall between Heartbeats, causing later
					-- sends to gather.
					continue
				end
				it(
					`Lone sends one after another keep the client's rest: {member}, {slot}, {mode}, {fps} FPS`,
					function()
						local s = newSim(mode, fps)
						s.Fps = fps
						rest(s)
						lone(s, member, slot, 60)
						local beats, looks, longest = lone(s, member, slot, 300)
						expect(beats > 4.9 * fps).toBe(true)
						-- An early send outside the tab reads the clocks before its
						-- Heartbeat sets them.
						local own = if member == "Text" and slot == "Early"
							then beats / (if fps > 100 then 4 else 1)
							else 0
						-- Allow a full check once a second, the Heartbeat after each
						-- check and any shortfall in timer credit.
						expect(looks >= own + (if own > 0 then -2 else 5)).toBe(true)
						expect(looks <= own + 17).toBe(true)
						-- At 60.7 FPS a send every Heartbeat outruns the timer.
						expect(longest <= (if fps == 60.7 then 1 / fps + 1e-6 else 1e-9)).toBe(true)
						expect(s.T[Slot.OWNER] ~= false).toBe(member == "Press")
						clean(s)
					end
				)
			end
		end
	end
end

describe("A client between Heartbeats", function()
	local function sparse(mode: string?)
		local s = newSim(mode or "Integrity", 239.7)
		stream(s)
		-- Let the stream go quiet without resetting its sequence.
		for _ = 1, 40 do
			s.C.Press.Fire(0)
			step(s, 1)
			rest(s)
		end
		expect(s.T[Slot.OWNER]).never.toBe(false)
		expect(s.T[Slot.EARLY]).toBe(math.huge)
		return s
	end

	it("keeps the previous Idle when the first Slow Heartbeat carries a send", function()
		local s = sparse()
		local T = s.T
		Harness.ClientFps(s.Sim, s.Sim.Players[1], 59.9)
		for _ = 1, 100 do
			Tab.CatchUp(s.Rt)
			step(s, 1)
			if T[Slot.SLOWED] == Tab.SLOW_MOST - 1 then
				break
			end
		end
		expect(T[Slot.SLOWED]).toBe(Tab.SLOW_MOST - 1)
		expect(T[Slot.COUNTED]).toBe(Slot.COUNTS)
		local idle, frames = T[Slot.COUNTS] + 1, #s.Sent
		s.Held = {}
		beat(s, 1 / 59.9)
		expect(T[Slot.NOTE]).toBe(Slot.NOTES + 1)
		s.C.Press.Fire(10)
		release(s)
		local after = s.Sim.ClientNet(s.Sim.Players[1]).Stats().Phase
		expect(#s.Sent).toBe(frames + 1)
		expect(T[Slot.SLOWED]).toBe(Tab.SLOW_MOST)
		expect(after.Idle).toBe(idle)
		clean(s)
	end)

	it("starts the 30-Heartbeat recheck for a waiting inbound handler without a send", function()
		local s = newSim("Off", 240)
		local S, started = s.Rt.Sched, false
		local swept = S.SweptAt
		Harness.StepUntil(s.Sim, function()
			return S.SweptAt > swept
		end, 100, "a look at every queue")
		rest(s)
		s.C.Inbound.Handle(function()
			started = true
			coroutine.yield()
		end)
		s.Sim._ServerRuntime.Scheduler.Spawn(function()
			s.Sim.Server.Inbound.Try(s.Sim.Players[1], 1)
		end)
		step(s, 3)
		expect(started).toBe(true)
		swept = S.SweptAt
		step(s, 8)
		expect(S.SweptAt > swept).toBe(true)
		clean(s)
	end)

	it("sweeps when a delayed resume comes after the next Heartbeat's", function()
		local s = newSim("Off", 239.7)
		stream(s)
		local S, frame = s.Rt.Sched, s.Rt.Frame
		s.Held = {}
		Wake.At(s.Rt, -math.huge)
		beat(s, 1 / 240)
		beat(s, 1 / 144)
		expect(#s.Held).toBe(2)
		release(s)
		expect(S.SweptAt).toBe(s.Rt.FrameNow)
		expect(s.Rt.Frame).toBe(frame + 2)
		clean(s)
	end)

	it("retries a Heartbeat whose accepted resume never arrives, ignoring a stale resume", function()
		local s = newSim("Off", 240, "Timer")
		open(s)
		s.Held = {}
		s.C.Press.Fire(1)
		release(s)
		expect(#s.Sent).toBe(1)
		s.Held = {}
		-- A second resumption leaves the send for the Heartbeat.
		s.C.Press.Fire(2)
		beat(s, 1 / 240)
		expect(s.Held).toEqual({ Wake.DECIDED })
		local missed = table.remove(s.Held)
		beat(s, 1 / 240)
		release(s)
		expect(#s.Sent).toBe(2)
		local frame, credit = s.Rt.Frame, Tab.Banked(s.T)
		s.Rt.Scheduler.Spawn(s.Rt.Sched.Thread, missed)
		expect(s.Rt.Frame).toBe(frame)
		expect(Tab.Banked(s.T)).toBe(credit)
		step(s, 4)
		expect(s.Got).toEqual({ 1, 2 })
		clean(s)
	end)

	it("ignores an old send resume that arrives after recovery and a new send", function()
		local s = newSim("Off", 240, "Timer")
		open(s)
		s.Held = {}
		s.C.Press.Fire(1)
		for _ = 1, 3 do
			beat(s, 1 / 240)
		end
		expect(s.Held).toEqual({ Wake.RISE, Wake.DECIDED })
		local stale = table.remove(s.Held, 1)
		release(s)
		rest(s)
		expect(#s.Sent).toBe(1)
		s.Held = {}
		s.C.Press.Fire(2)
		release(s)
		expect(#s.Sent).toBe(2)
		s.Held = {}
		s.C.Press.Fire(3)
		expect(s.Held).toEqual({})
		s.Rt.Scheduler.Spawn(s.Rt.Sched.Thread, stale)
		expect(#s.Sent).toBe(2)
		release(s)
		step(s, 4)
		expect(s.Got).toEqual({ 1, 2, 3 })
		clean(s)
	end)

	it("keeps the signed sequence when a transport closes the tab during a sparse send", function()
		local s = sparse()
		local T = s.T
		local logs, seq, fire = Harness.Logs(), T[Slot.SEQ], s.Rt.Transport.FireServer
		s.Rt.Transport.FireServer = function(...)
			s.Sim.ClientNet(s.Sim.Players[1]).Stats()
			return fire(...)
		end
		s.Held = {}
		s.C.Press.Fire(5)
		release(s)
		logs.Stop()
		expect(logs.Find("FLUSH_ERROR")).toEqual({})
		expect(T[Slot.SEQ]).toBe(seq + 1)
		expect(T[Slot.SEQ]).toBe(s.Rt.Client.TxR.Seq)
		clean(s)
	end)

	it("charges a listener on either side of a noted Heartbeat at that listener's time", function()
		local s = newSim("Off", 240, "Timer")
		open(s)
		local ms = s.T[Slot.OWNER]
		s.Held = {}
		s.Early = function()
			s.C.Press.Fire(1)
		end
		s.Late = function()
			s.C.Press.Fire(2)
		end
		local before = s.T[Slot.NOTE]
		beat(s, 1 / 240)
		expect(s.T[Slot.NOTE]).toBe(before + 1)
		release(s)
		Tab.Close(s.Rt)
		-- The frame refills more than one token. Only the later listener's token is
		-- still spent.
		expect(ms.RateBucket.Tokens).toBe(ms.RateBucket.Cap - 1)
		expect(math.abs(ms.RateBucket.Last - s.Rt.FrameNow) < 1e-9).toBe(true)
		expect(#s.Sent).toBe(1)
		clean(s)
	end)

	it("keeps the Idle count published inside a sparse send when the transport reads it", function()
		local s = sparse("Off")
		local net = s.Sim.ClientNet(s.Sim.Players[1])
		local published, fire = nil, s.Rt.Transport.FireServer
		s.Rt.Transport.FireServer = function(...)
			published = net.Stats().Phase
			return fire(...)
		end
		local frames = #s.Sent
		s.Held = {}
		s.C.Press.Fire(1)
		release(s)
		expect(#s.Sent).toBe(frames + 1)
		expect(net.Stats().Phase.Idle).toBe(published.Idle)
		expect(net.Stats().Phase.Sparse).toBe(published.Sparse + 1)
		clean(s)
	end)

	for _, fps in { 59.9, 20 } do
		it(`keeps the credit and the frame time of a noted Heartbeat whose send left, {fps} FPS`, function()
			local s = sparse()
			local T, dt = s.T, 1 / fps
			Harness.ClientFps(s.Sim, s.Sim.Players[1], fps)
			Tab.CatchUp(s.Rt)
			step(s, 4)
			rest(s)
			s.Held = {}
			beat(s, dt)
			local noted, frames = T[Slot.NOTE], #s.Sent
			s.C.Press.Fire(1)
			release(s)
			expect({ #s.Sent - frames, T[Slot.NOTE] }).toEqual({ 1, noted })
			Tab.CatchUp(s.Rt)
			expect(T[Slot.NOTE] < noted).toBe(true)
			expect(math.abs(T[Slot.CREDIT] - (BANK * PERIOD + dt - PERIOD)) < 1e-9).toBe(true)
			expect(T[Slot.BEATDT]).toBe(dt)
			clean(s)
		end)
	end

	it("sweeps a long call every 30 Heartbeats even with a nearer owner refresh", function()
		local s = newSim("Off", 240)
		local S = s.Rt.Sched
		owned(s)
		s.Rt.Scheduler.Spawn(s.C.Never.Try, 1, { Timeout = 30 })
		step(s, 10)
		local swept = S.SweptAt
		step(s, 8)
		expect(S.SweptAt > swept).toBe(true)
		clean(s)
	end)
end)

describe("What ends a rest", function()
	local function resting()
		local s = newSim("Off", 239.7)
		local S = s.Rt.Sched
		open(s)
		local swept = S.SweptAt
		Harness.StepUntil(s.Sim, function()
			return S.SweptAt > swept
		end, 100, "a look at every queue")
		-- Leave late sends for the next Heartbeat.
		s.T[Slot.GATHER], s.T[Slot.NOTEEND] = math.huge, 0
		step(s, 3)
		expect(s.T[Slot.NOTE] - Slot.NOTES > 3).toBe(true)
		return s, S
	end

	it("a deadline, at its time", function()
		local s, S = resting()
		local at = s.Rt.Clock.Now() + 0.1
		Wake.At(s.Rt, at)
		step(s, 5)
		expect(S.SweptAt < at).toBe(true)
		step(s, 2)
		expect(S.SweptAt >= at).toBe(true)
		clean(s)
	end)

	it("any deadline, with the next Heartbeat: the owner's, a later one, and a nearer one after that", function()
		local s = resting()
		local now = s.Rt.Clock.Now()
		for i, after in { 20, 30, 10 } do
			Wake.At(s.Rt, now + after, i == 1)
			local looks = s.Looks
			beat(s, 1 / 240)
			expect({ after, s.Looks - looks }).toEqual({ after, 1 })
			step(s, 5)
			expect(s.T[Slot.NOTE] - Slot.NOTES > 3).toBe(true)
		end
		clean(s)
	end)

	it("nothing else but its second under an owner's stamp, also once a call has ended", function()
		local s = newSim("Off", 239.7)
		local S = s.Rt.Sched
		owned(s)
		for _, call in { "none yet", "ended" } do
			rest(s)
			local sweeps, swept = 0, S.SweptAt
			s.Every = function()
				if S.SweptAt ~= swept then
					sweeps, swept = sweeps + 1, S.SweptAt
				end
			end
			step(s, 180)
			expect({ call, sweeps >= 2 and sweeps <= 4 }).toEqual({ call, true })
			s.Every = nil
			s.Rt.Scheduler.Spawn(s.C.Never.Try, 1, { Timeout = 0.2 })
			step(s, 30)
		end
		clean(s)
	end)

	it("nothing else but its second, however few Heartbeats that has", function()
		local s = newSim("Off", 20.3)
		rest(s)
		local looks, beats = s.Looks, s.Beats
		step(s, 600)
		expect(s.Beats - beats > 200).toBe(true)
		expect(s.Looks - looks >= 10).toBe(true)
		-- Allow the Heartbeat after each check as well.
		expect(s.Looks - looks <= 22).toBe(true)
		clean(s)
	end)

	it("while anything is pending, the thirtieth Heartbeat, with lone sends in between or without", function()
		for _, sends in { false, true } do
			local s = newSim("Off", 239.7)
			local S, random = s.Rt.Sched, Random.new(5)
			rest(s)
			s.Rt.Scheduler.Spawn(function()
				s.C.Never.Try(1, { Timeout = 30 })
			end)
			step(s, 10)
			local swept, last, most = S.SweptAt, s.Beats, 0
			s.Every = function()
				if S.SweptAt ~= swept then
					swept, last = S.SweptAt, s.Beats
				end
				most = math.max(most, s.Beats - last)
			end
			for _ = 1, 200 do
				if sends and random:NextNumber() < 0.3 then
					s.C.Text.Fire("a")
				end
				step(s, 1)
			end
			expect({ sends, most }).toEqual({ sends, 29 })
			clean(s)
		end
	end)

	it("the look of each second, but not the gathering of sends", function()
		local s, S = resting()
		while s.Rt.Clock.Now() < S.SweptAt + 1 - 1.5 / 60 do
			step(s, 1)
		end
		s.Held = {}
		while #s.Held == 0 do
			beat(s, 1 / 240)
		end
		release(s)
		s.Held = {}
		s.Sim._MockNet.Now += 0.75 / 240
		s.C.Press.Fire(1)
		expect(s.Held).toEqual({})
		beat(s, 0.25 / 240)
		expect(s.Held).toEqual({ Wake.DECIDED })
		release(s)
		step(s, 3)
		expect(s.Got).toEqual({ 1 })
		clean(s)
	end)

	it("a stir, with the next Heartbeat", function()
		local s = resting()
		for _, act in
			{
				Wake.Stir,
				Wake.MarkDirty,
				function()
					s.C.Press.Fire(1)
				end,
			}
		do
			beat(s, 1 / 240)
			s.Sim._MockNet.Now += 0.75 / 240
			local looks = s.Looks
			act(s.Rt)
			beat(s, 0.25 / 240)
			expect(s.Looks).toBe(looks + 1)
			step(s, 5)
		end
		expect(s.Got).toEqual({ 1 })
		clean(s)
	end)
end)

it("A long rest's frame times count as each would, but for a thousandth", function()
	local random = Random.new(3)
	for _, kind in { "fast", "slow", "a long frame before it", "a long frame in it" } do
		local slow = kind == "slow"
		local long = if kind == "a long frame before it" then -1 elseif kind == "a long frame in it" then 70 else nil
		local s = newSim("Off", 239.7)
		local T = s.T
		stream(s)
		Tab.CatchUp(s.Rt)
		local ph = table.clone(T)
		local frame, now, beats, noted = s.Rt.Frame, s.Rt.FrameNow, 0, 0
		s.Sim._MockNet.Now = now
		-- Disable the once-a-second check because the flush thread does not run here.
		T[Slot.CALMAT] = math.huge
		local dt
		repeat
			dt = if slow then random:NextNumber(0.016, 0.03) else random:NextNumber(0.002, 0.009)
			if long then
				local note = if T[Slot.NOTE] < T[Slot.NOTEEND] then T[Slot.NOTE] - Slot.NOTES else -1
				dt = if note == long then 0.02 else 0.004
			end
			beat(s, dt)
			Phase.Frame(ph, dt)
			frame, now, beats = frame + 1, now + dt, beats + 1
			noted = T[Slot.NOTE] - Slot.NOTES
			assert(beats < 1000, "the client does not rest")
		until beats > 130 and noted >= if slow then 30 else 110
		Tab.CatchUp(s.Rt)
		expect(s.Rt.Frame).toBe(frame)
		expect(math.abs(s.Rt.FrameNow - now) < 1e-9).toBe(true)
		expect(T[Slot.BEATDT]).toBe(dt)
		expect(math.abs(T[Slot.DT] / ph[Slot.DT] - 1) < 2e-3).toBe(true)
		expect(math.abs(T[Slot.DTMAX] / ph[Slot.DTMAX] - 1) < 2e-2).toBe(true)
		expect(T[Slot.SLOWED] >= Tab.SLOW_MOST).toBe(ph[Slot.SLOWED] >= Tab.SLOW_MOST)
		expect(T[Slot.SLOWED] >= Tab.SLOW_MOST).toBe(slow)
	end
end)
