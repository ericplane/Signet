--!nonstrict
-- Check how much a session can send, how broadcasts spend its credit and when the
-- scheduler reports a backlog.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Budget = Fakes.Sched.Budget
local Stream = Fakes.Sched.Stream
local Bucket = Fakes.Modules.Bucket
local Const = Fakes.Const

Fakes.Hooks(JestGlobals)

local function setup()
	local rt = Fakes.Runtime("Server")
	local player = Fakes.Player()
	local session = Fakes.Session(rt, player)
	return rt, player, session
end

describe("buckets", function()
	it("starts with a 64 KB main bucket (floor -burst) and a 16 KB reserve at max(4 KB/s, 25 %)", function()
		local _, _, session = setup()
		expect(session.Bucket.Cap).toBe(65536)
		expect(session.Bucket.Floor).toBe(-65536)
		expect(session.Bucket.Rate).toBe(32768)
		expect(session.Reserve.Cap).toBe(16384)
		expect(session.Reserve.Rate).toBe(8192)
	end)

	it("Room is max(main, 0) + reserve, capped by one server-to-client frame", function()
		local rt, _, session = setup()
		local now = rt.Clock.Now()
		-- The full buckets hold 64 KB plus 16 KB, but one frame holds only 64 KB
		-- including 5 bytes for the seal.
		expect((Budget.Room(rt, session, now))).toBe(65536 - 5)
		session.Bucket.Tokens = 1000
		session.Reserve.Tokens = 500
		expect((Budget.Room(rt, session, now))).toBe(1500)
		-- Broadcast debt leaves the reserve available for unicast.
		session.Bucket.Tokens = -40000
		expect((Budget.Room(rt, session, now))).toBe(500)
	end)

	it("a record waits whole only up to the room the session can reach: main + a full reserve, one frame", function()
		local rt, _, session = setup()
		local now = rt.Clock.Now()
		local function whole(): number
			local _, w = Budget.Room(rt, session, now)
			return w
		end
		expect(whole()).toBe(65536 - 5)
		session.Bucket.Tokens = 1000
		session.Reserve.Tokens = 500
		-- The reserve can refill to its 16 KB burst even if the main balance never
		-- grows.
		expect(whole()).toBe(1000 + 16384)
		-- At the main bucket's debt limit, only the 16 KB reserve can refill reliably.
		-- Waiting for a full 64 KB frame could stall unicast.
		session.Bucket.Tokens = -65536
		session.Reserve.Tokens = 0
		expect(whole()).toBe(16384)
		expect(whole() >= Const.Wire.MaxRelFrame - 5).toBe(true)
	end)

	it("sizes server-to-client frames at 64 KB, one burst when smaller, never below 16 KB", function()
		local rt, _, session = setup()
		expect(Const.Wire.MaxS2CFrame).toBe(65536)
		expect(Budget.MaxS2CFrame(rt)).toBe(65536)
		rt.Config.Server.OutboundBurst = 32768
		expect(Budget.MaxS2CFrame(rt)).toBe(32768)
		local now = rt.Clock.Now()
		session.Bucket.Tokens = 32768
		expect((Budget.Room(rt, session, now))).toBe(32768 - 5)
		rt.Config.Server.OutboundBurst = 4096
		expect(Budget.MaxS2CFrame(rt)).toBe(16384)
		rt.Config.Server.OutboundBurst = 16777216
		expect(Budget.MaxS2CFrame(rt)).toBe(65536)
		rt.Config.Server.Limits.MaxRelFrame = 1024 -- client-to-server limit at the gate
		expect(Budget.MaxS2CFrame(rt)).toBe(65536)
	end)

	-- Only a signed reliable frame needs room for seq8 and a tag. Mode Off and
	-- ServerToClient = "Unsigned" leave all of MaxS2CFrame for the payload.
	it("keeps room for R's seq8 and tag only in a signed frame (not in Mode Off or under PlainS2C)", function()
		for _, case in
			{
				{ Mode = "Integrity", Tag = 4, Plain = false, Over = 5 },
				{ Mode = "Integrity", Tag = 8, Plain = false, Over = 9 },
				{ Mode = "Integrity", Tag = 4, Plain = true, Over = 0 },
				{ Mode = "Integrity", Tag = 8, Plain = true, Over = 0 },
				{ Mode = "Off", Tag = 4, Plain = false, Over = 0 },
			}
		do
			local rt, _, session = setup()
			rt.Profile.Mode = Const.Mode[case.Mode]
			rt.Profile.TagBytes = case.Tag
			rt.Profile.PlainS2C = case.Plain
			local now = rt.Clock.Now()
			-- The 64 KB frame limit binds before the full buckets of 64 KB and 16 KB.
			local fits = 65536 - case.Over
			local room, whole = Budget.Room(rt, session, now)
			expect({ case.Mode, case.Tag, case.Plain, room, whole }).toEqual({
				case.Mode,
				case.Tag,
				case.Plain,
				fits,
				fits,
			})
			expect((Budget.FrameRoom(rt, session, fits, now))).never.toBeNil()
			expect((Budget.FrameRoom(rt, session, fits + 1, now))).toBeNil()
		end
	end)

	it("charges unicast main first, then the reserve, then debt", function()
		local rt, _, session = setup()
		local now = rt.Clock.Now()
		session.Bucket.Tokens = 100
		session.Reserve.Tokens = 50
		Budget.Charge(rt, session, 120, now)
		expect(session.Bucket.Tokens).toBe(0)
		expect(session.Reserve.Tokens).toBe(30)
		Budget.Charge(rt, session, 80, now)
		expect(session.Reserve.Tokens).toBe(0)
		expect(session.Bucket.Tokens).toBe(-50)
	end)

	it("broadcast charges every est player's main bucket only, never below -burst", function()
		local rt, _, session = setup()
		local other = Fakes.Session(rt, Fakes.Player())
		local loading = Fakes.Session(rt, Fakes.Player(), { State = "Await" })
		local now = rt.Clock.Now()
		Budget.ChargeBroadcast(rt, 100000, now)
		expect(session.Bucket.Tokens).toBe(65536 - 100000)
		expect(other.Bucket.Tokens).toBe(65536 - 100000)
		expect(loading.Bucket.Tokens).toBe(65536)
		expect(session.Reserve.Tokens).toBe(16384)
		Budget.ChargeBroadcast(rt, 100000, now)
		expect(session.Bucket.Tokens).toBe(-65536)
	end)

	it("FrameRoom and Spend are Room's test and Charge's unicast spend, the buckets read once", function()
		local cases = 0
		for _, main in { -70000, -100, 0, 50, 1000, 70000 } do
			for _, reserve in { 0, 30, 16384 } do
				for _, len in { 1, 10, 1050, 20000, 65531, 70000 } do
					for _, dt in { 0, 0.01 } do
						local rt, _, a = setup()
						local b = Fakes.Session(rt, Fakes.Player())
						local now = rt.Clock.Now()
						for _, s in { a, b } do
							s.Bucket.Tokens, s.Reserve.Tokens = main, math.min(reserve, s.Reserve.Cap)
							s.Bucket.Last, s.Reserve.Last = now - dt, now - dt
						end
						local bytes = len + 5 + 12
						local fits = len <= (Budget.Room(rt, a, now))
						if fits then
							Budget.Charge(rt, a, bytes, now)
						end
						local m, r = Budget.FrameRoom(rt, b, len, now)
						expect(m ~= nil).toBe(fits)
						if m ~= nil then
							Budget.Spend(rt, b, bytes, m, r, now)
						end
						expect(b.Bucket.Tokens).toBe(a.Bucket.Tokens)
						expect(b.Bucket.Last).toBe(a.Bucket.Last)
						expect(b.Reserve.Tokens).toBe(a.Reserve.Tokens)
						cases += 1
					end
				end
			end
		end
		expect(cases).toBe(216)
	end)

	it("a whole frame still spends reserve when main covers only its payload", function()
		local rt, _, session = setup()
		local now = rt.Clock.Now()
		for _, balance in { 40, 50, 66, 67, 68 } do
			session.Bucket.Tokens = balance
			session.Reserve.Tokens = 30
			local main, reserve = Budget.FrameRoom(rt, session, 50, now, 67)
			expect(main).toBe(balance)
			Budget.Spend(rt, session, 67, main, reserve, now)
			expect(session.Bucket.Tokens).toBe(math.max(0, balance - 67))
			expect(session.Reserve.Tokens).toBe(30 - math.max(0, 67 - balance))
		end
	end)

	it("the broadcast charge is Bucket.Debit per est player and tells whether one is loading", function()
		local rt, _, est = setup()
		local quarantined = Fakes.Session(rt, Fakes.Player(), { State = "Quarantined" })
		local now = rt.Clock.Now()
		-- The bucket gains 327.68 bytes before the debit.
		est.Bucket.Tokens, est.Bucket.Last = 1000, now - 0.01
		local twin = table.clone(est.Bucket)
		Bucket.Debit(twin, 400, now)
		expect(Budget.ChargeBroadcast(rt, 400, now)).toBe(false)
		expect(est.Bucket.Tokens).toBe(twin.Tokens)
		expect(est.Bucket.Last).toBe(now)
		expect(quarantined.Bucket.Tokens).toBe(65536)
		local joining = Fakes.Session(rt, Fakes.Player(), { State = "Keyx", DrainComplete = false })
		expect(Budget.ChargeBroadcast(rt, 400, now)).toBe(true)
		expect(joining.Bucket.Tokens).toBe(65536)
		joining.State = "Closed"
		Budget.Moved(rt, joining)
		expect(Budget.ChargeBroadcast(rt, 400, now)).toBe(false)
	end)

	it("BROADCAST_OVER_BUDGET names the window's heaviest FireAll definitions from their send plans", function()
		local rt = setup()
		local now = rt.Clock.Now()
		local first = rt.Sched.BWindow
		Budget.ChargeBroadcast(rt, 1, now)
		local window = rt.Sched.BWindow
		expect(window).toBe(first + 1)
		local ds = Fakes.Define(rt)
		-- Fanout counts bytes on each member's send plan. Only this window counts, and
		-- names break the tie at 5000 bytes.
		for name, plan in
			{
				Heavy = { BWindow = window, BBytes = 900000 },
				Stale = { BWindow = first, BBytes = 5000000 },
				A = { BWindow = window, BBytes = 4999 },
				B = { BWindow = window, BBytes = 5000 },
				C = { BWindow = window, BBytes = 5000 },
				D = { BWindow = window, BBytes = 5000 },
				E = { BWindow = window, BBytes = 5000 },
				Quiet = false,
			}
		do
			Fakes.Member(rt, { Name = name, Define = ds }).SendPlan = plan or nil
		end
		Budget.ChargeBroadcast(rt, 10000000, now + 1)
		expect(#Fakes.Called("Log.Emit")).toBe(0)
		-- The warning waits until the window closes over budget.
		Budget.ChargeBroadcast(rt, 1, now + 6)
		local emitted = Fakes.Called("Log.Emit")
		expect(#emitted).toBe(1)
		expect(emitted[1][2]).toBe("BROADCAST_OVER_BUDGET")
		local names = {}
		for name in string.gmatch(string.match(emitted[1][4], "definitions are (.-)%. Quantize"), "%.(%w+)") do
			table.insert(names, name)
		end
		expect(names).toEqual({ "Heavy", "B", "C" })
		-- The next window ignores all these counts.
		expect(rt.Sched.BWindow).toBe(window + 1)
	end)

	it("MedianEstPositive needs more than half of the est players in credit", function()
		local rt, _, a = setup()
		local b = Fakes.Session(rt, Fakes.Player())
		local now = rt.Clock.Now()
		expect(Budget.MedianEstPositive(rt, now)).toBe(true)
		a.Bucket.Tokens = -1
		expect(Budget.MedianEstPositive(rt, now)).toBe(false)
		local c = Fakes.Session(rt, Fakes.Player())
		expect(Budget.MedianEstPositive(rt, now)).toBe(true)
		b.Bucket.Tokens = 0
		expect(Budget.MedianEstPositive(rt, now)).toBe(false)
		local _ = c
	end)

	it("Spare is positive main tokens only (bulk never uses the reserve)", function()
		local rt, _, session = setup()
		session.Bucket.Tokens = -5
		expect(Budget.Spare(rt, session, rt.Clock.Now())).toBe(0)
		session.Bucket.Tokens = 777.5
		expect(Budget.Spare(rt, session, rt.Clock.Now())).toBe(777)
	end)

	it("SetBudget changes the rate and the reserve, and survives in PlayerState", function()
		local rt, player, session = setup()
		Budget.SetBudget(rt, player, 100000)
		expect(rt.PlayerStates[player].BudgetOverride).toBe(100000)
		expect(session.Bucket.Rate).toBe(100000)
		expect(session.Reserve.Rate).toBe(25000)
		Budget.SetBudget(rt, player, 1000)
		expect(session.Reserve.Rate).toBe(4096)
		-- A fresh session must pick up the override after a rekey.
		local again = Fakes.Session(rt, player)
		expect(again.Bucket.Rate).toBe(1000)
	end)

	it("follows the live OutboundBytesPerSecond config", function()
		local rt, _, session = setup()
		rt.Config.Server.OutboundBytesPerSecond = 50000
		Budget.Room(rt, session, rt.Clock.Now())
		expect(session.Bucket.Rate).toBe(50000)
		expect(session.Reserve.Rate).toBe(12500)
	end)

	it("refills lazily", function()
		local rt, _, session = setup()
		session.Bucket.Tokens = 0
		session.Reserve.Tokens = 0
		Fakes.Advance(rt, 0.5)
		expect(Bucket.Available(session.Bucket, rt.Clock.Now())).toBe(16384)
	end)
end)

describe("backlog", function()
	local function fill(rt, session, ms, bytes)
		local codec = ms.Record.Payload.S2C
		local chunk = string.rep("x", 4000)
		local n = 0
		while n < bytes do
			Stream.Append(session.Rel, codec, 5, Const.Prio.Normal, ms, rt.Frame, chunk)
			n += 4003
		end
	end

	local function warnings(): { string }
		local out = {}
		for _, call in Fakes.Called("Log.Emit") do
			if call[2] == "BACKLOG" then
				table.insert(out, call[4])
			end
		end
		return out
	end

	it("fires OnBacklog above BacklogSoft at most once per second", function()
		local rt, player, session = setup()
		local ms = Fakes.Member(rt, { Codec = Fakes.Codec("bytes", 8192), GlobalS2C = 5 })
		local seen = {}
		rt.Signals.Backlog:Connect(function(p, bytes)
			table.insert(seen, { p, bytes })
		end)
		fill(rt, session, ms, 300000)
		Budget.CheckBacklog(rt, session, rt.Clock.Now())
		Budget.CheckBacklog(rt, session, rt.Clock.Now() + 0.5)
		expect(#seen).toBe(1)
		expect(seen[1][1]).toBe(player)
		expect(seen[1][2] > 262144).toBe(true)
		expect(session.BacklogBytes).toBe(seen[1][2])
		Budget.CheckBacklog(rt, session, rt.Clock.Now() + 1.1)
		expect(#seen).toBe(2)
		expect(warnings()).toEqual({
			`Signet: 293 KB wait to be sent to {player.Name}, above Server.BacklogSoft (256 KB): the game sends this `
				.. "player more than their budget of 32 KB/s. Until the queue shrinks, their calls are answered Busy.",
		})
	end)

	it("above BacklogHard drops the reliable queue, resyncs values and signals at most every 10 s", function()
		local rt, player, session = setup()
		local ms = Fakes.Member(rt, { Codec = Fakes.Codec("bytes", 8192), GlobalS2C = 5 })
		local resync = 0
		rt.Signals.ResyncNeeded:Connect(function()
			resync += 1
		end)
		fill(rt, session, ms, 1100000)
		local now = rt.Clock.Now()
		Budget.CheckBacklog(rt, session, now)
		expect(session.Rel.Count).toBe(0)
		expect(session.BacklogBytes).toBe(0)
		expect(resync).toBe(1)
		expect(ms.Stats._Reasons.BacklogDesync > 200).toBe(true)
		local marked = Fakes.Called("Values.MarkPlayer")
		expect(#marked).toBe(1)
		expect(marked[1][2]).toBe(player)
		local told = warnings()
		expect(#told).toBe(2)
		expect(told[2]).toBe(
			`Signet: dropped 275 queued events to {player.Name}: their queue passed Server.BacklogHard (1024 KB). `
				.. "Signet sends every Net.Value again. Send the rest of the game's state from Net.Server.OnResyncNeeded."
		)
		fill(rt, session, ms, 1100000)
		Budget.CheckBacklog(rt, session, now + 5)
		expect(resync).toBe(1)
		expect(#warnings()).toBe(2)
		fill(rt, session, ms, 1100000)
		Budget.CheckBacklog(rt, session, now + 11)
		expect(resync).toBe(2)
		expect(#warnings()).toBe(3)
	end)

	it("keeps a record whose FRAG is in flight", function()
		local rt, _, session = setup()
		local ms = Fakes.Member(rt, { Codec = Fakes.Codec("bytes", 8192), GlobalS2C = 5 })
		fill(rt, session, ms, 1100000)
		session.Rel.HeadOff = 100 -- record 1 is partly on the wire
		Budget.CheckBacklog(rt, session, rt.Clock.Now())
		expect(session.Rel.Count).toBe(1)
		expect(session.Rel.N).toBe(4003)
	end)

	it("never desyncs a session whose startup drain is still running", function()
		local rt, _, session = setup()
		session.DrainComplete = false
		local ms = Fakes.Member(rt, { Codec = Fakes.Codec("bytes", 8192), GlobalS2C = 5 })
		fill(rt, session, ms, 1100000)
		Budget.CheckBacklog(rt, session, rt.Clock.Now())
		expect(session.Rel.Count > 200).toBe(true)
		expect(#warnings()).toBe(0)
	end)
end)
