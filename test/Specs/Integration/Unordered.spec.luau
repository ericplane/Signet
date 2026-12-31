--!nonstrict
-- Unordered delivery races a reliable copy against a datagram and dispatches the first
-- arrival once.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Runtime = Harness.Internal.Runtime
local ServerSession = require(ReplicatedStorage.Packages.Signet.Session.Server)
local t = Net.T

local Hit = t.Struct({ n = t.U32, at = t.Vector3() })
local Bundle = Net.Define("IntegrationUnordered", {
	Hit = Net.ToServer(Hit, { Delivery = "Unordered", RateLimit = { PerSecond = 600, Burst = 600 } }),
	Tight = Net.ToServer(t.U32, { Delivery = "Unordered", RateLimit = { PerSecond = 10, Burst = 40 } }),
	Plain = Net.ToServer(Hit, { RateLimit = { PerSecond = 600, Burst = 600 } }),
	Cue = Net.ToClient(Hit, { Delivery = "Unordered" }),
	Slow = Net.ToClient(Hit),
	Tagged = Net.ToClient(t.Struct({ n = t.U32, part = t.Instance.BasePart }), { Delivery = "Unordered" }),
	Pair = Net.ToClientArgs(function(_n: number, _text: string) end, { Delivery = "Unordered" })(t.U32, t.String(16)),
	Both = Net.Duplex(t.U32, { Delivery = "Unordered" }),
	Pass = Net.ToServer(t.Ticket("Gate"), { Delivery = "Unordered", RateLimit = { PerSecond = 10, Burst = 40 } }),
})
local Record = Harness.Internal.BundleRecord(Bundle)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function member(rt, path: string)
	return Runtime.Member(rt, Record.ByPath[path])
end

local function hit(n: number)
	return { n = n, at = Vector3.new(n, 0, -n) }
end

-- Record values in arrival order and count deliveries of each number.
local function collect(face, pick)
	local order, times = {}, {}
	face.On(function(a, b)
		local n = pick(a, b)
		table.insert(order, n)
		times[n] = (times[n] or 0) + 1
	end)
	return order, times
end

local function fromClient(_player, value)
	return if type(value) == "table" then value.n else value
end

local function fromServer(value)
	return if type(value) == "table" then value.n else value
end

-- Count all drops for this member regardless of reason.
local function drops(ms): number
	local n = 0
	for _, count in ms.Stats.Dropped or {} do
		n += count
	end
	return n
end

local function once(times, from: number, to: number)
	for n = from, to do
		if times[n] ~= 1 then
			error(`record {n} was delivered {times[n] or 0} times`, 2)
		end
	end
end

for _, mode in Harness.Modes do
	describe(`Delivery = "Unordered" in Mode {mode}`, function()
		it("delivers every record once in both directions, a copy on each lane", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local server = Harness.Server(sim)
			local up, upTimes = collect(sim.Server.Hit, fromClient)
			local down, downTimes = collect(sim.As(alice).Cue, fromServer)
			local c2sR, c2sU = Harness.CaptureC2S(sim, alice, "R"), Harness.CaptureC2S(sim, alice, "U")
			local s2cR, s2cU = Harness.CaptureS2C(sim, alice, "R"), Harness.CaptureS2C(sim, alice, "U")
			for n = 1, 40 do
				sim.As(alice).Hit.Fire(hit(n))
				sim.Server.Cue.Fire(alice, hit(n))
				if n % 4 == 0 then
					sim.Step()
				end
			end
			sim.Step(3)
			expect(#up).toBe(40)
			expect(#down).toBe(40)
			once(upTimes, 1, 40)
			once(downTimes, 1, 40)
			expect(#c2sR > 0 and #c2sU > 0).toBe(true)
			expect(#s2cR > 0 and #s2cU > 0).toBe(true)
			expect(#sim.Violations(alice)).toBe(0)
			-- Each event counts once, but its datagram copy adds to the bytes sent.
			expect(member(server, "Cue").Stats.Sent).toBe(40)
			expect(member(server, "Cue").Stats.BytesOut).toBe(40 * 2 * 21)
			expect(member(server, "Hit").Stats.Received).toBe(40)
			expect(drops(member(server, "Cue")) + drops(member(server, "Hit"))).toBe(0)
		end)

		it("delivers once when every datagram is lost, and when the reliable lane is the late one", function()
			local lossy = track.Loopback(Bundle, { Mode = mode, Conditions = { Loss = 1 } })
			local alice = lossy.Players[1]
			local up, upTimes = collect(lossy.Server.Hit, fromClient)
			local down, downTimes = collect(lossy.As(alice).Cue, fromServer)
			for n = 1, 20 do
				lossy.As(alice).Hit.Fire(hit(n))
				lossy.Server.Cue.Fire(alice, hit(n))
				lossy.Step()
			end
			lossy.Step(3)
			once(upTimes, 1, 20)
			once(downTimes, 1, 20)
			expect(up).toEqual(table.clone(down))
			expect(drops(member(Harness.Server(lossy), "Cue"))).toBe(0)

			-- Delay resends in both directions so the reliable lanes stall
			-- independently.
			local late = track.Loopback(Bundle, { Mode = mode })
			local bob = late.Players[1]
			local _, lateUp = collect(late.Server.Hit, fromClient)
			local lateDown, lateTimes = collect(late.As(bob).Cue, fromServer)
			local slow = 0
			late.As(bob).Slow.On(function()
				slow += 1
			end)
			late.Step(2)
			Harness.MockNet.SetConditions(late._MockNet, { Latency = 0.02, Loss = 1, Resend = 0.5 })
			late.Server.Slow.Fire(bob, hit(0))
			late.As(bob).Plain.Fire(hit(0))
			-- Run advances simulation time while Step would wait for all frames in
			-- flight.
			late.Run(1 / 60)
			Harness.MockNet.SetConditions(late._MockNet, { Loss = 0 })
			for n = 1, 10 do
				late.Server.Cue.Fire(bob, hit(n))
				late.As(bob).Hit.Fire(hit(n))
				late.Run(1 / 60)
			end
			late.Run(0.1)
			expect(#lateDown).toBe(10) -- datagrams arrive while reliable traffic waits
			once(lateUp, 1, 10)
			expect(slow).toBe(0)
			late.Run(1)
			expect(slow).toBe(1)
			once(lateTimes, 1, 10)
			once(lateUp, 1, 10)
			expect(#late.Violations(bob)).toBe(0)
		end)

		it("keeps exactly once through loss, duplication and reordering of both copies", function()
			local conditions =
				{ Latency = 0.04, Jitter = 0.03, Loss = 0.2, Duplicate = 0.2, Reorder = 0.3, Resend = 0.25 }
			local sim = track.Loopback(Bundle, { Mode = mode, Seed = 11, Conditions = conditions })
			local alice = sim.Players[1]
			local _, upTimes = collect(sim.Server.Hit, fromClient)
			local _, downTimes = collect(sim.As(alice).Cue, fromServer)
			local _, bothUp = collect(sim.Server.Both, fromClient)
			local _, bothDown = collect(sim.As(alice).Both, fromServer)
			for n = 1, 300 do
				sim.As(alice).Hit.Fire(hit(n))
				sim.Server.Cue.Fire(alice, hit(n))
				sim.As(alice).Both.Fire(n)
				sim.Server.Both.Fire(alice, n)
				sim.Run(1 / 60)
			end
			sim.Run(3)
			once(upTimes, 1, 300)
			once(downTimes, 1, 300)
			once(bothUp, 1, 300)
			once(bothDown, 1, 300)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("is held only when its datagram is lost too: one record in 500 is late where one in 8 was", function()
			-- Send 1,200 records at 60 per second with 50 ms of latency each way and 1%
			-- loss. Lost reliable packets wait 300 ms for a retry.
			local conditions = { Latency = 0.05, Jitter = 0.005, Loss = 0.01, Resend = 0.3 }
			local sim = track.Loopback(Bundle, { Mode = mode, Seed = 3, Conditions = conditions })
			local alice = sim.Players[1]
			local clock = Harness.Server(sim).Clock
			local sent, waits = {}, { Cue = {}, Slow = {} }
			for name, list in waits do
				sim.As(alice)[name].On(function(v)
					table.insert(list, clock.Now() - sent[v.n])
				end)
			end
			for n = 1, 1200 do
				sent[n] = clock.Now()
				sim.Server.Cue.Fire(alice, hit(n))
				sim.Server.Slow.Fire(alice, hit(n))
				sim.Run(1 / 60)
			end
			sim.Run(2)
			local function late(list): number
				local over = 0
				for _, wait in list do
					over += if wait > 0.15 then 1 else 0
				end
				return over / #list
			end
			local function at(list, q: number): number
				table.sort(list)
				return list[math.max(1, math.ceil(q * #list))]
			end
			expect(#waits.Cue).toBe(1200)
			expect(#waits.Slow).toBe(1200)
			-- A reliable event waits for its own retry and for earlier retries.
			expect(late(waits.Slow)).toBeGreaterThan(0.05)
			expect(at(waits.Slow, 0.99)).toBeGreaterThan(0.3)
			expect(late(waits.Cue)).toBeLessThan(0.01)
			expect(at(waits.Cue, 0.99)).toBeLessThan(0.1)
		end)

		it("queues its reliable copy before Ready and before a listener, and delivers it once", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			-- The first copy waits for a listener. Its twin must already count as a
			-- duplicate.
			sim.Server.Cue.Fire(alice, hit(1))
			sim.As(alice).Hit.Fire(hit(1))
			sim.Step(3)
			local _, downTimes = collect(sim.As(alice).Cue, fromServer)
			local _, upTimes = collect(sim.Server.Hit, fromClient)
			sim.Step(2)
			once(downTimes, 1, 1)
			once(upTimes, 1, 1)
			-- Before the handshake only the reliable copy queues, and it keeps its
			-- number.
			local bob = sim.AddPlayer({ UserId = 9100, LoadDelay = 0.2 })
			sim.Server.Cue.Fire(bob, hit(7))
			sim.Server.Cue.Fire(bob, hit(8))
			local _, bobTimes = collect(sim.As(bob).Cue, fromServer)
			sim.Run(1)
			sim.Server.Cue.Fire(bob, hit(9))
			sim.Step(3)
			once(bobTimes, 7, 9)
			expect(#sim.Violations(alice) + #sim.Violations(bob)).toBe(0)
		end)

		it("fans out as unicast copies with each player's own numbers, with refs and tuples", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 3 })
			local a, b, c = sim.Players[1], sim.Players[2], sim.Players[3]
			local server = Harness.Server(sim)
			local times = {}
			for i, player in sim.Players do
				local _, seen = collect(sim.As(player).Cue, fromServer)
				times[i] = seen
			end
			sim.Server.Cue.Fire(a, hit(1))
			sim.Server.Cue.Fire(a, hit(2))
			sim.Server.Cue.FireAll(hit(3))
			sim.Server.Cue.FireList({ b, c }, hit(4))
			sim.Server.Cue.FireExcept(a, hit(5))
			sim.Server.Cue.FireFilter(function(player)
				return player ~= b
			end, hit(6))
			local group = sim.ServerNet.Group("unordered")
			group:Add(c)
			sim.Server.Cue.FireGroup(group, hit(7))
			sim.Server.Cue.FireAllEach({ hit(8), hit(9) })
			sim.Step(3)
			expect(times[1]).toEqual({ 1, 1, 1, nil, nil, 1, nil, 1, 1 })
			expect(times[2]).toEqual({ nil, nil, 1, 1, 1, nil, nil, 1, 1 })
			expect(times[3]).toEqual({ nil, nil, 1, 1, 1, 1, 1, 1, 1 })
			expect(server.Sched.BStream.Count).toBe(0)
			local part = Instance.new("Part")
			part.Parent = workspace
			local tagged, tuples = {}, {}
			sim.As(a).Tagged.On(function(v)
				table.insert(tagged, v)
			end)
			sim.As(a).Pair.On(function(n, text)
				table.insert(tuples, { n, text })
			end)
			sim.Server.Tagged.Fire(a, { n = 5, part = part })
			sim.Server.Pair.Fire(a, 6, "six")
			sim.Step(3)
			expect(#tagged).toBe(1)
			expect(tagged[1].part).toBe(part)
			expect(tuples).toEqual({ { 6, "six" } })
			expect(#sim.Violations(a)).toBe(0)
			part:Destroy()
		end)

		it("races every player's copies of a fan-out, and counts no drop when a datagram finds no room", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 3 })
			local server = Harness.Server(sim)
			local seen = {}
			for i, player in sim.Players do
				local order = collect(sim.As(player).Cue, fromServer)
				seen[i] = order
				sim.As(player).Slow.On(function() end)
			end
			sim.Step(2)
			-- A lost packet holds each player's reliable lane for half a second.
			Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.02, Loss = 1, Resend = 0.5 })
			sim.Server.Slow.FireAll(hit(0))
			sim.Run(1 / 60)
			Harness.MockNet.SetConditions(sim._MockNet, { Loss = 0 })
			for n = 1, 60 do
				sim.Server.Cue.FireAll(hit(n))
				if n % 20 == 0 then
					sim.Run(1 / 60)
				end
			end
			sim.Run(0.1)
			for i = 1, 3 do
				expect(#seen[i]).toBe(60)
			end
			sim.Run(1)
			for i = 1, 3 do
				expect(#seen[i]).toBe(60)
			end
			-- Leave no room for datagrams. Reliable delivery alone must still count as
			-- success.
			local alice = sim.Players[1]
			sim.ServerNet.Server.SetBudget(alice, 1)
			for n = 61, 90 do
				sim.Server.Cue.Fire(alice, hit(n))
			end
			sim.Run(2)
			sim.ServerNet.Server.SetBudget(alice, 32768)
			sim.Run(3)
			expect(#seen[1]).toBe(90)
			expect(drops(member(server, "Cue"))).toBe(0)
		end)

		it("charges a record's rate once, and a replayed datagram delivers nothing", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local _, times = collect(sim.Server.Tight, fromClient)
			local datagrams = Harness.CaptureC2S(sim, alice, "U")
			for n = 1, 40 do -- full burst of 40 events yields 80 copies
				sim.As(alice).Tight.Fire(n)
			end
			sim.Step(3)
			once(times, 1, 40)
			expect(#sim.Violations(alice)).toBe(0)
			expect(#datagrams > 0).toBe(true)
			-- Duplicates spend no tokens, so 80 copies cost 40 tokens.
			local bucket = Harness.PlayerState(sim, alice).PerMember[member(Harness.Server(sim), "Tight")]
			expect(bucket.Cap - bucket.Tokens).toBeLessThan(41)
			for _, frame in datagrams do
				sim.Inject(alice, "U", frame)
			end
			sim.Step(2)
			once(times, 1, 40)
			-- Forge sends one copy with the client's next number. It should arrive like
			-- any other record.
			local _, hits = collect(sim.Server.Hit, fromClient)
			sim.Forge(alice, "Hit", hit(7))
			sim.Forge(alice, "Hit", hit(8))
			sim.As(alice).Hit.Fire(hit(9))
			sim.Step(2)
			once(hits, 7, 9)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("records nothing of a datagram refused after its first record: the reliable copies deliver both", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local _, times = collect(sim.Server.Hit, fromClient)
			local datagrams = Harness.CaptureC2S(sim, alice, "U")
			sim.Step(2)
			-- Lose the datagram carrying two records and delay the reliable retry for
			-- half a second.
			Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.02, Loss = 1, Resend = 0.5 })
			sim.As(alice).Hit.Fire(hit(1))
			sim.As(alice).Hit.Fire(hit(2))
			sim.Run(1 / 60)
			Harness.MockNet.SetConditions(sim._MockNet, { Loss = 0 })
			expect(#datagrams).toBe(1)
			-- One byte short, the datagram still contains its first record. The
			-- truncated second must invalidate the entire frame.
			local whole = datagrams[1]
			local cut = buffer.create(buffer.len(whole) - 1)
			buffer.copy(cut, 0, whole, 0, buffer.len(whole) - 1)
			sim.Inject(alice, "U", cut)
			sim.Run(0.1)
			expect(next(times)).toBe(nil)
			sim.Run(1)
			once(times, 1, 2)
		end)

		it("counts a frame's copies in order: a duplicate behind a new record leaves the window whole", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local _, times = collect(sim.Server.Hit, fromClient)
			sim.Step(2)
			-- A lost packet holds the reliable lane for half a second while datagrams
			-- pass.
			Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.02, Loss = 1, Resend = 0.5 })
			sim.As(alice).Plain.Fire(hit(0))
			sim.Run(1 / 60)
			Harness.MockNet.SetConditions(sim._MockNet, { Loss = 0 })
			-- Mix a reliable-only record with one whose datagram has already arrived.
			sim.Forge(alice, "Hit", hit(1))
			sim.As(alice).Hit.Fire(hit(2))
			sim.Run(1 / 60)
			sim.As(alice).Hit.Fire(hit(3))
			sim.Run(0.1)
			expect(times[1]).toBe(nil)
			once(times, 2, 3)
			sim.Run(1)
			once(times, 1, 3)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("asks its guard and its inbound hooks once: the copy they refuse is the event refused", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local _, times = collect(sim.Server.Hit, fromClient)
			local guarded, hooked = {}, {}
			sim.Server.Hit.Guard(function(_player, value)
				table.insert(guarded, value.n)
				return value.n ~= 1
			end)
			sim.ServerNet.Use({
				Name = "IntegrationUnorderedIn",
				Inbound = function(context, value)
					if context.Event == "IntegrationUnordered.Hit" then
						table.insert(hooked, value.n)
						return value.n ~= 2
					end
					return true
				end,
			})
			sim.Step(2)
			-- Give datagrams a half-second lead over the reliable copies.
			Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.02, Loss = 1, Resend = 0.5 })
			sim.As(alice).Plain.Fire(hit(0))
			sim.Run(1 / 60)
			Harness.MockNet.SetConditions(sim._MockNet, { Loss = 0 })
			for n = 1, 3 do
				sim.As(alice).Hit.Fire(hit(n))
			end
			sim.Run(1.5)
			table.sort(guarded)
			table.sort(hooked)
			-- The hook vetoes event 2 before the Guard can see it.
			expect({ guarded, hooked }).toEqual({ { 1, 3 }, { 1, 2, 3 } })
			expect({ times[1], times[2], times[3] }).toEqual({ nil, nil, 1 })
		end)

		it("judges a ticket once: the other copy of a refused event is neither charged nor counted", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local ticket = sim.ServerNet.Server.Issue(alice, "Gate", 1, { Uses = 1 })
			local heard = 0
			sim.Server.Pass.On(function()
				heard += 1
			end)
			for _ = 1, 30 do -- 60 copies use 30 of the 40 burst tokens
				sim.As(alice).Pass.Fire(ticket)
			end
			sim.Step(5)
			expect(heard).toBe(1)
			local ms = member(Harness.Server(sim), "Pass")
			expect({ ms.Stats.Dropped.Ticket, drops(ms) }).toEqual({ 29, 29 })
		end)

		it("takes 128 datagrams ahead of a held reliable lane; the ones past them wait for it, none is lost", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local order, times = collect(sim.As(alice).Cue, fromServer)
			sim.Step(2)
			Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.02, Loss = 1, Resend = 4 })
			sim.Server.Slow.Fire(alice, hit(0))
			sim.Run(1 / 60)
			Harness.MockNet.SetConditions(sim._MockNet, { Loss = 0 })
			for n = 1, 150 do
				sim.Server.Cue.Fire(alice, hit(n))
				sim.Run(1 / 60)
			end
			sim.Run(0.2)
			expect(#order).toBe(128)
			once(times, 1, 128)
			sim.Run(2)
			once(times, 1, 150)
			expect(#order).toBe(150)
		end)

		it("counts a fan-out's bytes once for each lane, whatever the number of players", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 3 })
			local server = Harness.Server(sim)
			local got = {}
			for i, player in sim.Players do
				got[i] = collect(sim.As(player).Cue, fromServer)
			end
			sim.Step(3)
			local cue = member(server, "Cue")
			local sent, bytes = cue.Stats.Sent, cue.Stats.BytesOut
			sim.Server.Cue.FireAll(hit(1))
			sim.Server.Cue.FireList({ sim.Players[1], sim.Players[3] }, hit(2))
			sim.Server.Cue.Fire(sim.Players[2], hit(3))
			sim.Step(3)
			expect(cue.Stats.Sent - sent).toBe(3)
			-- Each of three sends costs 21 bytes on each of two lanes regardless of
			-- recipient count.
			expect(cue.Stats.BytesOut - bytes).toBe(3 * 2 * 21)
			expect({ #got[1], #got[2], #got[3] }).toEqual({ 2, 2, 2 })
		end)

		it("delivers no record twice across a re-key, and every record its Reliable twin delivered", function()
			local sim =
				track.Loopback(Bundle, { Mode = mode, Conditions = { Latency = 0.03, Loss = 0.1, Resend = 0.2 } })
			local alice = sim.Players[1]
			local server = Harness.Server(sim)
			local _, upTimes = collect(sim.Server.Hit, fromClient)
			local _, plainTimes = collect(sim.Server.Plain, fromClient)
			local _, downTimes = collect(sim.As(alice).Cue, fromServer)
			local _, slowTimes = collect(sim.As(alice).Slow, fromServer)
			for n = 1, 160 do
				sim.As(alice).Hit.Fire(hit(n))
				sim.As(alice).Plain.Fire(hit(n))
				sim.Server.Cue.Fire(alice, hit(n))
				sim.Server.Slow.Fire(alice, hit(n))
				if n % 40 == 0 then
					-- A forced REHELLO discards a client frame in flight even on the
					-- reliable lane.
					ServerSession.Rehello(server, Harness.Session(sim, alice), Harness.Const.Rehello.Unquarantine)
				end
				sim.Run(1 / 60)
			end
			sim.Run(3)
			local delivered = 0
			for n = 1, 160 do
				for _, pair in { { upTimes, plainTimes }, { downTimes, slowTimes } } do
					local unordered, reliable = pair[1][n] or 0, pair[2][n] or 0
					if unordered > 1 or unordered < reliable then
						error(`record {n}: delivered {unordered} times, its Reliable twin {reliable}`, 0)
					end
					delivered += unordered
				end
			end
			expect(delivered).toBeGreaterThan(300)
		end)
	end)
end

describe('Delivery = "Unordered" at Net.Define', function()
	local function refused(defs): string
		local ok, err = pcall(Net.Define, "IntegrationUnorderedBad", defs)
		expect(ok).toBe(false)
		return err
	end

	it("must fit one datagram on the unicast lane, with its number", function()
		local err = refused({ Big = Net.ToClient(t.Array(t.U32, 400), { Delivery = "Unordered" }) })
		expect(string.find(err, "an unordered event must fit one datagram", 1, true) ~= nil).toBe(true)
		expect(string.find(err, "on the unicast lane", 1, true) ~= nil).toBe(true)
		-- An Unordered record needs four more bytes than an Unreliable record for its
		-- number.
		local room = Harness.Const.Wire.DatagramCheckU
		Net.Define("IntegrationUnorderedFit", {
			Loose = Net.ToServer(t.Buffer(room - 5), { Delivery = "Unreliable" }),
			Snug = Net.ToServer(t.Buffer(room - 8), { Delivery = "Unordered" }),
			SnugDown = Net.ToClient(t.Buffer(room - 8), { Delivery = "Unordered" }),
		})
		refused({ Over = Net.ToServer(t.Buffer(room - 7), { Delivery = "Unordered" }) })
	end)

	it("takes the options of an event with a reliable copy, and none of a broadcast's", function()
		Net.Define("IntegrationUnorderedOpts", {
			A = Net.ToClient(t.U8, { Delivery = "Unordered", QueueBeforeReady = false }),
			B = Net.ToServer(t.U8, { Delivery = "Unordered", Priority = "Low" }),
		})
		for _, options in
			{
				{ Delivery = "Unordered", Broadcast = "Always" },
				{ Delivery = "Unordered", Priority = "Bulk" },
				-- Datagrams leave in fire order, so priority cannot reorder them.
				{ Delivery = "Unordered", Priority = "High" },
				{ Delivery = "Unordered", Refresh = 1 },
				{ Delivery = "Unordered", Chunk = true },
			}
		do
			refused({ X = Net.ToClient(t.Array(t.U8, 8), options) })
		end
		refused({ X = Net.ToClient({ id = t.U8 }, { Delivery = "Unordered", LatestKey = "id" }) })
	end)
end)
