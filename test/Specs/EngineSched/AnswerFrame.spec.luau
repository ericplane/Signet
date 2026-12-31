--!nonstrict
-- FlushServer.Answer sends a player's replies as soon as the frame's listeners finish.
-- With nothing else to send, the server can rest on the next Heartbeat.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Harness = require(script.Parent.Parent.Integration.Harness)
local Armed = require(Signet.Sched.Armed)
local Wake = require(Signet.Sched.Wake)
local Bank = require(Signet.Gate.Bank)
local AIR = require(Signet.Sched.Stream).Air
local FlushServer = require(Signet.Sched.FlushServer)
local Fanout = require(Signet.Sched.Fanout)
local Shield = require(Signet.Gate.Shield)
local ServerSession = require(Signet.Session.Server)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local converting: (() -> ())? = nil -- action inside Odd's converter

local Bundle = Net.Define("AnswerFrame", {
	Ask = Net.Call(t.U16, t.U16),
	Brief = Net.Call(t.U16, t.U16, { Timeout = 1 }),
	Text = Net.Call(t.U16, t.String(40000)),
	Blob = Net.Call(t.U16, t.Buffer(140000)),
	Press = Net.ToServer(t.U16, { RateLimit = { PerSecond = 200, Burst = 200 } }),
	Nudge = Net.ToServer(t.U16, { Delivery = "Unreliable", RateLimit = { PerSecond = 200, Burst = 200 } }),
	Note = Net.ToClient(t.U16),
	Spark = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Prop = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Beacon = Net.ToClient(t.U16, { Delivery = "Latest", Refresh = 0.105 }),
	Unit = Net.ToClient(t.Struct({ id = t.U8, body = t.Buffer(700) }), { Delivery = "Latest", LatestKey = "id" }),
	Loose = Net.ToClient(t.U16, { Delivery = "Unordered" }),
	Odd = Net.ToClient(t.Wrap(t.U16, function(v: number): number
		if converting ~= nil then
			converting()
		end
		return v
	end, function(v: number): number
		return v
	end)),
	Gold = Net.Value(t.U16),
	Bag = Net.Value(t.Map(t.U8, t.U16, 64), { Default = {}, Delta = true }),
	Page = Net.Value(t.String(30000)),
}, { Audience = "Everyone" })

local sims = {}
afterEach(function()
	converting = nil
	for _, sim in sims do
		sim.Destroy()
	end
	table.clear(sims)
end)

-- Live servers run listeners on the gate's thread. Studio runs every check.
local function world(mode: string, live: boolean, config: any, lag: number?)
	local conditions = if lag ~= nil then { Latency = lag } else nil
	local sim =
		SignetTest.Loopback(Bundle, { Players = 2, Seed = 3, Mode = mode, Config = config, Conditions = conditions })
	table.insert(sims, sim)
	local srt = sim._ServerRuntime
	if live then
		srt.Studio = false
		Armed.Bump(srt)
	end
	local w = { Sim = sim, Rt = srt, S = sim.Server, Alice = sim.Players[1], Bob = sim.Players[2], Out = {}, Beats = 0 }
	w.C, w.Air = sim.As(w.Alice), srt.Sched.Air
	local send = srt.Transport.FireClient
	srt.Transport.FireClient = function(lane, player, frame, ...)
		-- The Heartbeat counter advances at the start of each Heartbeat and keeps that
		-- value until the next one.
		local at = sim._MockNet.Now
		table.insert(w.Out, { Beat = srt.Heartbeats, Player = player, Lane = lane, In = w.InBeat == true, At = at })
		return send(lane, player, frame, ...)
	end
	local beat = srt.Sched.Beat
	srt.Sched.Beat = function(...)
		w.Beats += 1
		w.InBeat = true
		beat(...)
		w.InBeat = false
	end
	function w.Try(name: string, ...)
		local args, result = table.pack(...), nil
		sim.Spawn(function()
			result = w.C[name].Try(table.unpack(args, 1, args.n))
		end)
		return function()
			return result
		end
	end
	-- Each entry tells whether the player's frame left during a Heartbeat since the
	-- last call to Rest.
	function w.To(player: any): { boolean }
		local list = {}
		for _, out in w.Out do
			if out.Player == player then
				table.insert(list, out.In)
			end
		end
		return list
	end
	function w.Wait(seconds: number)
		local co = coroutine.running()
		srt.Scheduler.Delay(seconds, function()
			srt.Scheduler.Spawn(co)
		end)
		coroutine.yield()
	end
	-- Start recording again once the server can rest for at least the requested number
	-- of Heartbeats.
	function w.Rest(more: number?)
		local calm, left = 0, more or 15
		for _ = 1, 600 do
			MockNet.Step(sim._MockNet)
			calm = if w.Air[AIR.RESTING] and MockNet.InFlight(sim._MockNet) == 0 then calm + 1 else 0
			local free = w.Air[AIR.CALMAT] > srt.FrameNow + left / 50 and w.Air[AIR.CALMFRAME] > srt.Frame + left
			if calm >= math.min(8, 27 - left) and free then
				table.clear(w.Out)
				w.Beats = 0
				return
			end
		end
		error("the server does not rest")
	end
	sim.Step(30)
	return w
end

-- Send each kind of request once so later answers take the fast path.
local function warm(w)
	w.Try("Ask", 1)
	w.C.Press.Fire(1)
	w.C.Nudge.Fire(1)
	w.Sim.Step(6)
	w.Rest()
end

for _, live in { true, false } do
	for _, mode in { "Off", "Integrity" } do
		describe(`An answer ({if live then "live" else "Studio"}, {mode})`, function()
			it("leaves when its frame is read, and the Heartbeat after it rests", function()
				local w = world(mode, live)
				w.S.Ask.Handle(function(_, v)
					return v + 1
				end)
				w.S.Press.On(function(p, v)
					w.S.Note.Fire(p, v)
				end)
				w.S.Nudge.On(function(p, v)
					w.S.Note.Fire(p, v)
				end)
				local got = {}
				w.C.Note.On(function(v)
					table.insert(got, v)
				end)
				warm(w)
				table.clear(got)
				local calm = w.Air[AIR.CALMAT]
				local answer = w.Try("Ask", 41)
				w.Sim.Step(3)
				expect(answer()).toEqual({ Ok = true, Value = 42 })
				w.C.Press.Fire(7)
				w.Sim.Step(3)
				w.C.Nudge.Fire(8)
				w.Sim.Step(3)
				expect(got).toEqual({ 7, 8 })
				expect(#w.Out).toBe(3)
				for _, out in w.Out do
					expect(out.In).toBe(false)
				end
				expect({ w.Beats, w.Air[AIR.CALMAT] == calm }).toEqual({ 0, true })
			end)

			it("comes after what its handler sent before it", function()
				local w = world(mode, live)
				w.S.Ask.Handle(function(p, v)
					w.S.Note.Fire(p, v)
					w.S.Gold.SetFor(p, v)
					w.S.Spark.Fire(p, v)
					w.S.Note.Fire(p, v + 1)
					w.S.Prop.Fire(p, v)
					return v + 2
				end)
				local got = {}
				for _, name in { "Note", "Spark", "Prop" } do
					w.C[name].On(function(v)
						table.insert(got, `{name} {v}`)
					end)
				end
				warm(w)
				table.clear(got)
				w.Sim.Spawn(function()
					table.insert(got, `got {w.C.Ask.Try(10).Value}`)
				end)
				w.Sim.Step(5)
				expect(w.C.Gold.Get()).toBe(10)
				local order = table.concat(got, ",")
				expect(string.find(order, "Note 10,.*Note 11,.*got 12") ~= nil or order).toBe(true)
				table.sort(got)
				expect(got).toEqual({ "Note 10", "Note 11", "Prop 10", "Spark 10", "got 12" })
				expect(w.Beats).toBe(0)
			end)

			it("takes along whatever its handler sent to its player", function()
				local w = world(mode, live)
				local act
				w.S.Ask.Handle(function(p, v)
					act(p, v)
					return v
				end)
				local heard
				for _, name in { "Note", "Spark", "Prop", "Loose" } do
					w.C[name].On(function(v)
						heard = v
					end)
				end
				for _, name in { "Gold", "Bag", "Page" } do
					w.C[name].Observe(function(v)
						heard = v
					end)
				end
				local kinds = {
					Note = function(p, v)
						w.S.Note.Fire(p, v)
						return v
					end,
					Spark = function(p, v)
						w.S.Spark.Fire(p, v)
						return v
					end,
					Prop = function(p, v)
						w.S.Prop.Fire(p, v - 1)
						w.S.Prop.Fire(p, v)
						return v
					end,
					Loose = function(p, v)
						w.S.Loose.Fire(p, v)
						return v
					end,
					Gold = function(p, v)
						w.S.Gold.SetFor(p, v)
						return v
					end,
					Bag = function(p, v)
						w.S.Bag.PatchFor(p, { [v % 8] = v })
						return nil
					end,
					Page = function(p, v)
						w.S.Page.SetFor(p, string.rep("p", v))
						return string.rep("p", v)
					end,
				}
				for name, send in kinds do
					for v = 101, 103 do
						local sent
						act = function(p, value)
							sent = send(p, value)
						end
						heard = nil
						if v > 101 then
							w.Rest()
						end
						local answer = w.Try("Ask", v)
						w.Sim.Step(3)
						expect(answer().Value).toBe(v)
						if name == "Bag" then
							expect(heard[v % 8]).toBe(v)
						else
							expect(heard).toBe(sent)
						end
						if v > 101 then
							expect({ name, w.Beats, w.Out[1].In } :: { any }).toEqual({ name, 0, false })
						end
					end
				end
			end)

			it("with a value of many frames goes on with the Heartbeats", function()
				local w = world(mode, live)
				w.S.Ask.Handle(function(p, v)
					w.S.Page.SetFor(p, string.rep("p", v))
					w.S.Note.Fire(p, v)
					return v
				end)
				local got = {}
				w.C.Note.On(function(v)
					table.insert(got, v)
				end)
				warm(w)
				table.clear(got)
				local answers = { w.Try("Ask", 29000), w.Try("Ask", 28000) }
				w.Sim.Run(3)
				expect({ answers[1]().Value, answers[2]().Value, #w.C.Page.Get() }).toEqual({ 29000, 28000, 28000 })
				expect(got).toEqual({ 29000, 28000 })
			end)

			it("waits like any other send when the player's bytes are used up", function()
				local w = world(mode, live)
				w.S.Text.Handle(function(p, v)
					w.S.Note.Fire(p, v)
					w.S.Gold.SetFor(p, v)
					return string.rep("a", v)
				end)
				local got = {}
				w.C.Note.On(function(v)
					table.insert(got, v)
				end)
				w.Rest()
				w.Sim.ServerNet.Server.SetBudget(w.Alice, 6000)
				local answers = {}
				for i = 1, 24 do
					answers[i] = w.Try("Text", 900 + i)
					w.Sim.Run(0.1)
				end
				w.Sim.Run(8)
				local want = {}
				for i, answer in answers do
					expect({ i, #answer().Value }).toEqual({ i, 900 + i })
					want[i] = 900 + i
				end
				expect(got).toEqual(want)
				expect(w.C.Gold.Get()).toBe(924)
			end)

			it("leaves alone when an event of its player's asked for nothing but a value", function()
				local w = world(mode, live)
				w.S.Press.On(function(p, v)
					w.S.Gold.SetFor(p, v)
				end)
				warm(w)
				w.C.Press.Fire(7)
				w.Sim.Step(3)
				expect({ w.C.Gold.Get(), w.Beats, w.To(w.Alice) }).toEqual({ 7, 0, { false } })
			end)

			it("is one frame, whatever its handler tells others, and leaves at once each time", function()
				-- A broadcast makes the next flush visit every player, so the caller
				-- gets a copy in that frame.
				local w = world(mode, live)
				local tell: any
				w.S.Ask.Handle(function(p, v)
					tell(p, v)
					return v
				end)
				local heard = {}
				for _, p in w.Sim.Players do
					local C = w.Sim.As(p)
					for _, name in { "Note", "Spark" } do
						C[name].On(function(v)
							heard[p] = v
						end)
					end
					C.Gold.Observe(function(v)
						heard[p] = v
					end)
				end
				tell = function(_, _) end
				warm(w)
				for i, how in
					{
						function(_, v)
							w.S.Note.Fire(w.Bob, v)
						end,
						function(_, v)
							w.S.Note.FireList({ w.Bob }, v)
						end,
						function(p, v)
							w.S.Spark.FireExcept(p, v)
						end,
						function(_, v)
							w.S.Gold.SetFor(w.Bob, v)
						end,
						function(_, v)
							w.S.Note.FireAll(v)
						end,
					}
				do
					tell = how
					for v = 1, 5 do
						w.Rest()
						table.clear(heard)
						local answer = w.Try("Ask", v)
						w.Sim.Step(3)
						local late = w.To(w.Alice)
						expect({ i, answer().Value, heard[w.Bob], #late } :: { any }).toEqual({ i, v, v, 1 })
						expect({ i, late[1] and i < 5 } :: { any }).toEqual({ i, false })
						expect(w.Rt.PlayerStates[w.Alice][Bank.Slots.TWICE]).toBeLessThanOrEqual(w.Rt.FrameNow)
					end
				end
			end)

			it("leaves what goes to other players to the Heartbeat", function()
				local w = world(mode, live)
				w.S.Press.On(function(p, v)
					w.S.Note.Fire(w.Bob, v)
					w.S.Note.Fire(p, v + 1)
				end)
				local got = {}
				for _, p in w.Sim.Players do
					w.Sim.As(p).Note.On(function(v)
						table.insert(got, `{p.Name} {v}`)
					end)
				end
				warm(w)
				table.clear(got)
				w.C.Press.Fire(5)
				w.Sim.Step(4)
				table.sort(got)
				expect(got).toEqual({ "Player1 6", "Player2 5" })
				local first, second = w.Out[1], w.Out[2]
				expect({ #w.Out, first.Player == w.Alice, first.In, second.Player == w.Bob, second.In }).toEqual({
					2,
					true,
					false,
					true,
					true,
				})
				expect(w.Beats).toBe(1)
			end)

			it("of a handler that waits goes with a Heartbeat; what it sent before the wait does not wait", function()
				local w = world(mode, live)
				local wait = false
				w.S.Ask.Handle(function(p, v)
					w.S.Note.Fire(p, v)
					if wait then
						w.Wait(0.2)
						w.S.Note.Fire(p, v + 1)
					end
					return v + 2
				end)
				local got = {}
				w.C.Note.On(function(v)
					table.insert(got, v)
				end)
				warm(w)
				table.clear(got)
				wait = true
				w.Sim.Spawn(function()
					table.insert(got, w.C.Ask.Try(20).Value)
				end)
				w.Sim.Step(4)
				expect(got).toEqual({ 20 })
				expect({ #w.Out, w.Out[1].In, w.Beats }).toEqual({ 1, false, 0 })
				w.Sim.Run(0.4)
				expect(got).toEqual({ 20, 21, 22 })
				expect({ #w.Out, w.Out[2].In }).toEqual({ 2, true })
				expect(w.Air[AIR.SERVING]).toBe(false)
			end)

			it("goes on after a Net.Flush of its own handler", function()
				local w = world(mode, live)
				w.S.Ask.Handle(function(p, v)
					w.S.Note.Fire(p, v)
					w.Sim.ServerNet.Flush()
					w.S.Note.Fire(p, v + 1)
					return v + 2
				end)
				local got = {}
				w.C.Note.On(function(v)
					table.insert(got, v)
				end)
				warm(w)
				table.clear(got)
				w.Sim.Spawn(function()
					table.insert(got, w.C.Ask.Try(30).Value)
				end)
				w.Sim.Step(5)
				expect(got).toEqual({ 30, 31, 32 })
				expect({ #w.Out, w.Out[1].In }).toEqual({ 2, false })
				expect({ w.Air[AIR.SERVING], w.Air[AIR.ANSWER] }).toEqual({ false, false })
				local asked, answer = 0, FlushServer.Answer
				w.S.Press.On(function(p, v)
					w.S.Note.Fire(p, v)
					w.Sim.ServerNet.Flush()
				end)
				w.Rest()
				table.clear(got)
				FlushServer.Answer = function(...)
					asked += 1
					return answer(...)
				end
				w.C.Press.Fire(40)
				w.Sim.Step(4)
				FlushServer.Answer = answer
				-- Nothing else leaves after the explicit flush.
				expect({ got, asked, #w.Out } :: { any }).toEqual({ { 40 }, 0, 1 })
			end)

			it("is not sent to a player whom the handler kicked", function()
				local w = world(mode, live)
				local kick = false
				w.S.Ask.Handle(function(p, v)
					w.S.Note.Fire(p, v)
					if kick then
						w.Sim.RemovePlayer(p)
					end
					return v
				end)
				warm(w)
				kick = true
				w.Try("Ask", 1)
				w.Sim.Step(5)
				expect(w.Rt.PlayerStates[w.Alice]).toBeNil()
				expect(#w.Out).toBe(0)
				expect({ w.Air[AIR.SERVING], w.Air[AIR.ANSWER] }).toEqual({ false, false })
				w.S.Note.Fire(w.Bob, 1)
				w.Sim.Step(3)
				expect(#w.Out).toBe(1)
			end)

			it("joins what already waits for the Heartbeat", function()
				local w = world(mode, live)
				w.S.Ask.Handle(function(_, v)
					return v
				end)
				local got = {}
				w.C.Note.On(function(v)
					table.insert(got, v)
				end)
				warm(w)
				for i, waiting in
					{
						function()
							w.S.Note.Fire(w.Alice, 8)
						end,
						function()
							-- The next flush must visit every session.
							Wake.MarkDirty(w.Rt)
						end,
					}
				do
					w.Rest()
					table.clear(got)
					-- Bob's send gets its own flush. Later sends wait for the
					-- Heartbeat.
					w.S.Note.Fire(w.Bob, 1)
					w.Rt.Scheduler.Defer(coroutine.create(waiting))
					w.Sim.Spawn(function()
						table.insert(got, w.C.Ask.Try(9).Value)
					end)
					w.Sim.Step(5)
					expect(got).toEqual(if i == 1 then { 8, 9 } else { 9 })
					expect(w.To(w.Alice)).toEqual({ true })
				end
			end)

			it("waits for the Heartbeat with a refusal, which goes ahead of what is queued", function()
				local w = world(mode, live)
				local slow = false
				w.S.Brief.Handle(function(_, v)
					if slow then
						w.Sim._MockNet.Now += 1.5 -- seconds spent in the handler
					end
					return v
				end)
				w.Try("Brief", 1)
				w.Sim.Step(6)
				w.Rest()
				slow = true
				w.Try("Brief", 2)
				w.Try("Brief", 3)
				w.Sim.Step(6)
				expect(w.Rt.Stats.Security.RpcBusy).toBe(1)
				expect(w.To(w.Alice)).toEqual({ true })
			end)

			it("waits for the Heartbeat while a send has not ended, whose converter waits", function()
				local w = world(mode, live)
				local open, ends = nil, false
				w.S.Press.On(function(p, v)
					if v > 1 then
						converting = function()
							open = coroutine.running()
							coroutine.yield()
						end
						w.Rt.Scheduler.Spawn(function()
							w.S.Odd.Fire(p, v)
						end)
						converting = nil
					end
				end)
				w.S.Ask.Handle(function(_, v)
					if ends then
						w.Rt.Scheduler.Defer(open)
					end
					return v
				end)
				local odd = {}
				w.C.Odd.On(function(v)
					table.insert(odd, v)
				end)
				warm(w)
				for v = 5, 8 do
					-- For values 5 and 6 the converter stays suspended, so the
					-- Heartbeat abandons the send.
					ends = v > 6
					w.C.Press.Fire(v)
					local answer = w.Try("Ask", v)
					w.Sim.Step(5)
					expect({ answer(), w.To(w.Alice) } :: { any }).toEqual({ { Ok = true, Value = v }, { true } })
					w.Rest()
				end
				expect(odd).toEqual({ 7, 8 })
				expect(#w.Sim.Violations(w.Alice)).toBe(0)
			end)

			it("that cannot leave has the keys renewed, as a Heartbeat's frame has", function()
				local w = world(mode, live)
				local renewed = Harness.Session(w.Sim, w.Alice).Generation + 1
				w.S.Ask.Handle(function(_, v)
					return v
				end)
				warm(w)
				local transport, failed = w.Rt.Transport, 0
				local send = transport.FireClient
				transport.FireClient = function(...)
					if failed == 0 then
						failed += 1
						error("no way out", 0)
					end
					return send(...)
				end
				local lost = w.Try("Ask", 3)
				w.Sim.Run(3)
				expect({ lost().Error, Harness.Session(w.Sim, w.Alice).Generation }).toEqual({ "Disconnected", renewed })
				local answer = w.Try("Ask", 4)
				w.Sim.Step(5)
				expect({ failed, answer().Value }).toEqual({ 1, 4 })
			end)

			it("goes to its own player though another's frame is read inside its handler", function()
				local w = world(mode, live)
				local frame
				local more = true
				w.S.Press.On(function(p, v)
					w.S.Note.Fire(p, v)
					if frame ~= nil then
						local bobs = frame
						frame = nil
						MockNet.Deliver(w.Sim._MockNet, w.Bob, "R", bobs)
						if more then
							w.S.Note.Fire(p, v + 1)
						end
					end
				end)
				local got = {}
				for _, p in w.Sim.Players do
					w.Sim.As(p).Note.On(function(v)
						table.insert(got, `{p.Name} {v}`)
					end)
				end
				warm(w)
				w.Sim.As(w.Bob).Press.Fire(1)
				w.Sim.Step(6)
				local up = Harness.Client(w.Sim, w.Bob).Transport
				local fire = up.FireServer
				for _, again in { true, false } do
					more = again
					w.Rest()
					table.clear(got)
					up.FireServer = function(lane, sent, ...)
						if lane ~= "R" then
							return fire(lane, sent, ...)
						end
						frame = sent
					end
					w.Sim.As(w.Bob).Press.Fire(20)
					w.Sim.Step(3)
					up.FireServer = fire
					expect(frame).never.toBeNil()
					w.C.Press.Fire(10)
					w.Sim.Step(3)
					table.sort(got)
					expect(got).toEqual(
						if again then { "Player1 10", "Player1 11", "Player2 20" } else { "Player1 10", "Player2 20" }
					)
					expect({ w.Air[AIR.SERVING], w.Air[AIR.ANSWER] }).toEqual({ false, false })
				end
			end)

			it("that is too big for one frame arrives whole, with the Heartbeats", function()
				local w = world(mode, live)
				w.S.Text.Handle(function(p, v)
					w.S.Note.Fire(p, v)
					return string.rep("a", v)
				end)
				local got = {}
				w.C.Note.On(function(v)
					table.insert(got, v)
				end)
				w.Rest()
				local small = w.Try("Text", 10)
				w.Sim.Step(5)
				w.Rest()
				local big, steps = w.Try("Text", 39000), 0
				while big() == nil and steps < 100 do
					MockNet.Step(w.Sim._MockNet)
					steps += 1
				end
				expect({ #small().Value, #big().Value }).toEqual({ 10, 39000 })
				-- Even after a rest, the next Heartbeat must pick up the rest of the
				-- large answer.
				expect(steps).toBeLessThan(10)
				expect(got).toEqual({ 10, 39000 })
			end)
		end)
	end
end

for _, mode in { "Off", "Integrity" } do
	it(`An answer waits for the new keys of a session that renews them ({mode})`, function()
		local w = world(mode, true, nil, 0.04)
		local told, got = {}, {}
		w.S.Press.On(function(p, v)
			w.S.Note.Fire(p, v)
		end)
		w.C.Note.On(function(v)
			table.insert(got, v)
		end)
		w.Sim.Run(1)
		local session, generation = Harness.Session(w.Sim, w.Alice), 0
		for round = 1, 3 do
			generation = session.Generation
			for i = 1, 24 do
				if i == 8 then
					ServerSession.Rehello(w.Rt, session, 2)
				end
				table.insert(told, round * 100 + i)
				w.C.Press.Fire(round * 100 + i)
				MockNet.Step(w.Sim._MockNet)
				local waits = w.Rt.PlayerStates[w.Alice].ExpectRehello and not w.Rt.Sched.Dirty
				w.Waited = w.Waited or waits and w.Air[AIR.RESTING] == false
			end
			w.Sim.Run(2)
			session = Harness.Session(w.Sim, w.Alice)
			expect(session.Generation).toBeGreaterThan(generation)
		end
		expect(got).toEqual(told)
		expect(w.Waited).toBe(true)
	end)
end

describe("Two frames of a player in one Heartbeat", function()
	-- Alice sends a reliable frame and a datagram each Heartbeat. Both get replies.
	local function twoAFrame(mode: string)
		local w = world(mode, true)
		local got = {}
		for _, name in { "Press", "Nudge" } do
			w.S[name].On(function(p, v)
				w.S.Note.Fire(p, v)
			end)
		end
		w.C.Note.On(function(v)
			table.insert(got, v)
		end)
		warm(w)
		local net, sent = w.Sim._MockNet, 0
		function w.Twice(seconds: number)
			table.clear(w.Out)
			for _ = 1, math.round(seconds * 60) do
				sent += 1
				w.C.Press.Fire(sent)
				w.C.Nudge.Fire(sent + 30000)
				MockNet.Step(net)
			end
		end
		-- Count Heartbeats in which Alice receives one frame or two.
		function w.Counted()
			local by = {}
			for _, out in w.Out do
				local beat = if out.In then out.Beat - 1 else out.Beat
				by[beat] = (by[beat] or 0) + 1
			end
			local n = { 0, 0 }
			for _, count in by do
				n[count] = (n[count] or 0) + 1
			end
			return n
		end
		-- Check for exactly one answer per event and for order within each lane.
		function w.Check()
			w.Sim.Step(10)
			local last = { 0, 0 }
			for _, v in got do
				local lane, n = if v > 30000 then 2 else 1, v % 30000
				expect(n).toBe(last[lane] + 1)
				last[lane] = n
			end
			expect(last).toEqual({ sent, sent })
		end
		table.clear(got)
		return w
	end

	it("are counted too when the second leaves with a flush of its own", function()
		local w = world("Integrity", true)
		local more = false
		w.S.Ask.Handle(function(p, v)
			if more then
				w.Rt.Scheduler.Defer(coroutine.create(function()
					-- The deferred send runs after the answer leaves.
					w.S.Note.Fire(p, v)
				end))
			end
			return v
		end)
		warm(w)
		more = true
		for i = 1, 4 do
			-- One pair per second costs nothing, so keep the pairs close together.
			for _ = 1, 10 do
				MockNet.Step(w.Sim._MockNet)
				if w.Air[AIR.RESTING] then
					break
				end
			end
			table.clear(w.Out)
			w.Try("Ask", i)
			w.Sim.Step(3)
			expect({ i, w.To(w.Alice) } :: { any }).toEqual({ i, if i < 4 then { false, true } else { true } })
		end
	end)

	it("are none where the Heartbeat has nothing for the player", function()
		local w = world("Integrity", true)
		w.S.Ask.Handle(function(p, v)
			w.Rt.Scheduler.Defer(coroutine.create(function()
				Fanout.Mark(w.Rt, p, "R")
			end))
			return v
		end)
		warm(w)
		for i = 1, 5 do
			table.clear(w.Out)
			w.Try("Ask", i)
			w.Sim.Step(4)
			expect({ i, w.To(w.Alice) } :: { any }).toEqual({ i, { false } })
		end
	end)

	it("are none where the first had nothing to send after all", function()
		local w = world("Integrity", true)
		warm(w)
		local ps, session, now = w.Rt.PlayerStates[w.Alice], Harness.Session(w.Sim, w.Alice), w.Rt.Clock.Now()
		FlushServer.Answer(w.Rt, ps, session, now)
		expect({ #w.Out, ps[Bank.Slots.ANSWERED] } :: { any }).toEqual({ 0, false })
		w.S.Note.Fire(w.Alice, 1)
		-- Clear the mark to simulate a send from a listener.
		session._Marked = false
		FlushServer.Answer(w.Rt, ps, session, now)
		expect({ #w.Out, ps[Bank.Slots.ANSWERED] } :: { any }).toEqual({ 1, w.Rt.Heartbeats })
	end)

	for _, mode in { "Off", "Integrity" } do
		it(`have their answers in two at first, and in one once that goes on ({mode})`, function()
			local w = twoAFrame(mode)
			w.Twice(9)
			expect(w.Counted()).toEqual({ 537, 3 })
			w.Twice(20)
			-- The server tries a second frame once every ten seconds.
			expect(w.Counted()).toEqual({ 1198, 2 })
			w.Check()
			w.Sim.Run(14)
			table.clear(w.Out)
			w.C.Press.Fire(0)
			w.Sim.Step(3)
			expect({ #w.Out, w.Out[1].In }).toEqual({ 1, false })
		end)

		it(`may each have a frame of their own once a second ({mode})`, function()
			local w = twoAFrame(mode)
			for _ = 1, 15 do
				w.Twice(1 / 60)
				w.Sim.Run(1.05)
				expect(w.Counted()[2]).toBe(1)
			end
			w.Check()
		end)
	end
end)

describe("What an answer leaves over, on a server that rests,", function()
	local function pressed(mode: string, on: (any, any, number) -> (), config: any?)
		local w = world(mode, true, config)
		w.S.Press.On(function(p, v)
			if v > 1 then
				on(w, p, v)
			end
		end)
		warm(w)
		return w
	end

	for _, mode in { "Off", "Integrity" } do
		it(`goes with the next Heartbeat, and so does what others get meanwhile ({mode})`, function()
			local w = pressed(mode, function(at, p)
				-- Five datagrams exceed the player's allowance for one flush.
				for i = 1, 5 do
					at.S.Unit.Fire(p, { id = i, body = buffer.create(700) })
				end
			end)
			local got, bobs = 0, 0
			w.C.Unit.On(function()
				got += 1
			end)
			w.Sim.As(w.Bob).Note.On(function()
				bobs += 1
			end)
			w.C.Press.Fire(2)
			while #w.Out == 0 do
				MockNet.Step(w.Sim._MockNet)
			end
			w.S.Note.Fire(w.Bob, 1)
			w.Sim.Step(4)
			expect({ got, bobs }).toEqual({ 5, 1 })
			expect(w.To(w.Alice)).toEqual({ false, false, false, false, true })
		end)

		it(`is not the value another player got after its own ({mode})`, function()
			for i, set in
				{
					function(w, v)
						w.S.Gold.SetFor(w.Bob, v)
					end,
					function(w, v)
						w.S.Bag.PatchFor(w.Bob, { [1] = v })
					end,
				}
			do
				local w = pressed(mode, function(at, p, v)
					at.S.Gold.SetFor(p, v)
					at.S.Bag.PatchFor(p, { [2] = v })
					set(at, v + 1)
				end)
				local bob = w.Sim.As(w.Bob)
				w.C.Press.Fire(7)
				w.Sim.Step(4)
				expect({ w.C.Gold.Get(), if i == 1 then bob.Gold.Get() else bob.Bag.Get()[1] }).toEqual({ 7, 8 })
				expect({ w.To(w.Alice), w.To(w.Bob) }).toEqual({ { false }, { true } })
			end
		end)

		it(`is sent again when its Refresh is due ({mode})`, function()
			local w = pressed(mode, function(at, p, v)
				at.S.Beacon.Fire(p, v)
			end)
			w.Rest(24)
			w.C.Press.Fire(3)
			while #w.Out == 0 do
				MockNet.Step(w.Sim._MockNet)
			end
			local due = w.Rt.Sched.Datagram.FreshAt
			w.Sim.Run(0.3)
			expect(w.Out[1].In).toBe(false)
			expect(w.Out[2].At - due).toBeLessThan(0.04)
		end)

		it(`is all but one reliable frame, whatever the player's budget ({mode})`, function()
			local w = world(mode, true, { Server = { OutboundBurst = 500000, OutboundBytesPerSecond = 500000 } })
			w.S.Blob.Handle(function(_, v)
				return buffer.create(v * 1000)
			end)
			w.Try("Blob", 1)
			w.Sim.Step(6)
			w.Rest()
			local answer = w.Try("Blob", 140)
			w.Sim.Run(1)
			expect(buffer.len(answer().Value)).toBe(140000)
			local first, second = w.Out[1], w.Out[2]
			expect({ first.In, second.In, second.Beat - first.Beat }).toEqual({ false, true, 1 })
		end)
	end
end)

describe("The shield's window of a server that rests", function()
	local function busyWorld()
		local w = world("Integrity", true, { Server = { ShieldCpu = 0.004 } })
		local spent, cost = 100, 0
		w.Rt.Clock.Cpu = function()
			spent += 1e-8
			return spent
		end
		w.S.Ask.Handle(function(_, v)
			spent += cost
			return v
		end)
		warm(w)
		function w.Costly(seconds: number, steps: number?)
			cost = seconds
			w.Try("Ask", 1)
			if steps ~= 0 then
				w.Sim.Step(1)
			end
		end
		return w
	end

	it("costs it no Heartbeat below the budget, and is closed by the next one past it", function()
		local w = busyWorld()
		local sh, budget = w.Rt.Gate.Shield, w.Rt.Config.Server.ShieldCpu
		for _ = 1, 3 do
			w.Rest()
			for _ = 1, 4 do
				w.Costly(budget * 0.5)
			end
			expect({ sh.Hot, w.Beats }).toEqual({ 0, 0 })
			w.Rest()
			local ran = sh.Used
			w.Costly(budget * 1.5, 0)
			for _ = 1, 4 do
				MockNet.Step(w.Sim._MockNet)
				if sh.Hot > 0 then
					break
				end
			end
			expect({ sh.Hot, w.Beats, sh.Used, ran > 0 } :: { any }).toEqual({ 1, 1, 0, true })
			w.Costly(0)
		end
	end)

	it("sums the frames of one Heartbeat, and no two Heartbeats' together", function()
		local w = busyWorld()
		local g = w.Rt.Gate
		local sh, budget = g.Shield, w.Rt.Config.Server.ShieldCpu
		w.Costly(budget * 0.6)
		w.Sim.Step(1)
		local first = sh.Used
		expect(first).toBeGreaterThanOrEqual(budget * 0.6)
		w.Sim.Step(3)
		w.Costly(budget * 0.6)
		w.Sim.Step(1)
		expect(sh.Used).toBeLessThan(budget)
		expect({ sh.Hot, w.Beats }).toEqual({ 0, 0 })
	end)

	it("is held to the budget it had, or a lower one of its own time", function()
		for _, ended in { true, false } do
			local w = busyWorld()
			local sh, budget = w.Rt.Gate.Shield, w.Rt.Config.Server.ShieldCpu
			local hot, window = 0, Shield.Window
			Shield.Window = function(...)
				window(...)
				hot = math.max(hot, sh.Hot)
			end
			local function lower()
				w.Sim.ServerNet.Configure({ Server = { ShieldCpu = budget * 0.5 } })
			end
			if ended then
				w.Costly(budget * 0.9)
				w.Sim.Step(3)
				expect(sh.Used).toBeGreaterThan(budget * 0.8)
				lower()
			else
				w.S.Nudge.On(lower)
				w.Costly(budget * 0.9, 0)
				-- Nudge arrives in a separate frame before the same Heartbeat.
				w.C.Nudge.Fire(1)
				w.Sim.Step(3)
			end
			w.Costly(0)
			w.Sim.Step(3)
			Shield.Window = window
			expect({ ended, hot, sh.Engaged } :: { any }).toEqual({ ended, if ended then 0 else 1, false })
			expect(w.Rt.Config.Server.ShieldCpu).toBe(budget * 0.5)
		end
	end)
end)

it("is asked for once a frame, and only by what goes back to its player", function()
	local w = world("Integrity", true)
	local asked, answer = 0, FlushServer.Answer
	FlushServer.Answer = function(...)
		asked += 1
		return answer(...)
	end
	local ok, err = pcall(function()
		w.S.Press.On(function(p, v)
			if v == 1 then
				w.S.Note.Fire(p, v)
				w.S.Note.Fire(p, v)
				w.S.Gold.SetFor(p, v)
			elseif v == 2 then
				w.S.Note.Fire(w.Bob, v)
			end
		end)
		warm(w)
		for v, times in { 1, 0, 0 } do
			asked = 0
			w.C.Press.Fire(v)
			w.Sim.Step(4)
			expect({ v, asked }).toEqual({ v, times })
		end
	end)
	FlushServer.Answer = answer
	if not ok then
		error(err, 0)
	end
end)
