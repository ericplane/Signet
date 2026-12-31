--!nonstrict
-- Check each token the gate charges for a datagram and follow the shield from the first
-- full Heartbeat until it disengages.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local describe, it, expect, jest, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest, JestGlobals.beforeEach

local Fakes = require(script.Parent.Fakes)
local F = Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local Gate = require(Signet.Gate.Gate)
local Shield = require(Signet.Gate.Shield)
local Server = require(Signet.Session.Server)
local Const = require(Signet.Core.Const)

local GATE = Const.Gate
local BUCKETS = { "UFrames", "UBytes", "Heap", "Events" }
local rt, player, session, ps, keyU

beforeEach(function()
	Fakes.Reset()
	rt = Fakes.Runtime("Server")
	player = Fakes.Player(rt, 21)
	session = Server.Ensure(rt, player)
	ps = rt.PlayerStates[player]
	session.State = "Est"
	keyU = Fakes.Key()
	session.RxR = F.Frame.NewRx(Fakes.Key(), 1, 64)
	session.RxU = F.Frame.NewRx(keyU, 2, 64)
	session.TxR = F.Frame.NewTx(Fakes.Key(), 1)
	session.IdsC2S = { Identity = true }
	session.Generation = 1
	for _, name in BUCKETS do
		Buckets(ps)[name].Rate = 0
	end
end)

local function tokens(): { number }
	local out = {}
	for i, name in BUCKETS do
		out[i] = Buckets(ps)[name].Tokens
	end
	return out
end

local function fill(values: { number })
	for i, name in BUCKETS do
		Buckets(ps)[name].Tokens = values[i]
	end
end

describe("a datagram's price", function()
	local LENGTH = 100
	local reserve

	local function datagram(seq: number, key: buffer?): buffer
		return Fakes.Seal(key or keyU, seq, string.rep("x", LENGTH - 6))
	end

	beforeEach(function()
		session.AmpMax, session.RefAmpMax = 10, 7
		reserve = LENGTH * 10
	end)

	it("takes one frame, its bytes and the heap it retained, and counts itself", function()
		fill({ 5, 1000, 5000, 9 })
		Fakes.OnParse = function(_, ctx)
			expect(tokens()).toEqual({ 4, 1000 - LENGTH, 5000 - reserve, 9 })
			ctx.Reader.HeapUsed = 30
			return Const.Status.Ok
		end
		expect(Gate.OnU(rt, player, datagram(1))).toBe(GATE.Accept)
		expect(tokens()).toEqual({ 4, 1000 - LENGTH, 5000 - 30, 9 })
		local lane = rt.Stats.Lanes.U
		expect({ lane.FramesIn, lane.BytesIn, ps.BytesIn }).toEqual({ 1, LENGTH, LENGTH })
	end)

	it("passes with exactly enough of everything, and with anything less takes nothing and strikes nothing", function()
		local exact = { 1, LENGTH, reserve, 1 }
		fill(exact)
		expect(Gate.OnU(rt, player, datagram(1))).toBe(GATE.Accept)
		for i in BUCKETS do
			local short = table.clone(exact)
			short[i] -= 0.5
			fill(short)
			expect(Gate.OnU(rt, player, datagram(1 + i))).toBe(GATE.Silent)
			expect(tokens()).toEqual(short)
		end
		expect(next(ps.Strikes)).toBeNil()
		expect(rt.Stats.Security["GateDrops.U"]).toBe(4)
		expect(Fakes.Count("Records.Parse")).toBe(1)
	end)

	it("spends the credit of a gap when the tokens are gone, and gives it back when one kind is missing", function()
		local soon = rt.Clock.Now() + 5
		for _, name in BUCKETS do
			Buckets(ps)[name].CreditUntil = soon
		end
		local function credit(values: { number })
			for i, name in BUCKETS do
				Buckets(ps)[name].Credit = values[i]
			end
		end
		fill({ 0, 0, 0, 0 })
		credit({ 1, LENGTH, reserve, 1 })
		Fakes.OnParse = function(_, ctx)
			ctx.Reader.HeapUsed = reserve
			return Const.Status.Ok
		end
		expect(Gate.OnU(rt, player, datagram(1))).toBe(GATE.Accept)
		expect(tokens()).toEqual({ 0, 0, 0, 0 })
		expect({
			Buckets(ps).UFrames.Credit,
			Buckets(ps).UBytes.Credit,
			Buckets(ps).Heap.Credit,
			Buckets(ps).Events.Credit,
		}).toEqual({ 0, 0, 0, 1 })
		for i in BUCKETS do
			local values = { 1, LENGTH, reserve, 1 }
			values[i] = 0
			fill({ 0, 0, 0, 0 })
			credit(values)
			expect(Gate.OnU(rt, player, datagram(1 + i))).toBe(GATE.Silent)
			-- Refunds turn spent credit into tokens, so compare the combined balance.
			local left = {}
			for j, name in BUCKETS do
				left[j] = Buckets(ps)[name].Tokens + Buckets(ps)[name].Credit
			end
			expect(left).toEqual(values)
		end
	end)

	it("gives the heap back when the datagram is old, forged or came under the last key", function()
		fill({ 9, 5000, 5000, 9 })
		expect(Gate.OnU(rt, player, datagram(3))).toBe(GATE.Accept)
		for _, frame in { datagram(3), datagram(4, Fakes.Key()) } do
			Gate.OnU(rt, player, frame)
			expect(Buckets(ps).Heap.Tokens).toBe(5000)
		end
		expect(ps.Strikes).toEqual({ Mac = 1 })
		local last = keyU
		session.PrevRxU, session.PrevUntil = F.Frame.NewRx(last, 2, 64), rt.Clock.Now() + 2
		session.RxU = F.Frame.NewRx(Fakes.Key(), 2, 64)
		expect(Gate.OnU(rt, player, datagram(5, last))).toBe(GATE.Silent)
		expect(Buckets(ps).Heap.Tokens).toBe(5000)
	end)

	it("is read at the largest size a datagram can have, and at the smallest", function()
		fill({ 9, 5000, 50000, 9 })
		session.AmpMax = 1
		local most = Const.Wire.MaxDatagram
		expect(Gate.OnU(rt, player, Fakes.Seal(keyU, 1, string.rep("x", most - 6)))).toBe(GATE.Accept)
		expect(Gate.OnU(rt, player, Fakes.Seal(keyU, 2, string.rep("x", most - 5)))).toBe(GATE.Strike)
		expect(ps.Strikes).toEqual({ Oversize = 1 })
		local least = rt.Gate.OverheadU
		expect(Gate.OnU(rt, player, buffer.create(least - 1))).toBe(GATE.Strike)
		expect(ps.Strikes.Short).toBe(1)
		expect(Gate.OnU(rt, player, Fakes.Seal(keyU, 3, string.rep("x", least - 6)))).toBe(GATE.Accept)
	end)

	it("is shed without a charge or a strike while the player's handlers owe time, or the window is spent", function()
		fill({ 9, 5000, 5000, 9 })
		local before, sh = tokens(), rt.Gate.Shield
		Buckets(ps).CpuUntil = rt.Clock.Now() + 1
		expect(Gate.OnU(rt, player, datagram(1))).toBe(GATE.Silent)
		expect({ sh.Shed, rt.Stats.Security["Shield.Shed"] or 0 }).toEqual({ 0, 0 })
		ps.CpuUntil = rt.Clock.Now()
		sh.Used = rt.Config.Server.ShieldCpu
		expect(Gate.OnU(rt, player, datagram(1))).toBe(GATE.Silent)
		expect(Gate.OnU(rt, player, datagram(1))).toBe(GATE.Silent)
		expect({ sh.Shed, rt.Stats.Security["Shield.Shed"] }).toEqual({ 2, 2 })
		expect(tokens()).toEqual(before)
		expect(next(ps.Strikes)).toBeNil()
		sh.Used = 0
		expect(Gate.OnU(rt, player, datagram(1))).toBe(GATE.Accept)
	end)
end)

describe("the shield", function()
	local sh, budget

	beforeEach(function()
		sh, budget = rt.Gate.Shield, rt.Config.Server.ShieldCpu
	end)

	local function window(used: number)
		sh.Used = used
		Shield.Window(rt, rt.Clock.Now())
		expect(sh.Used).toBe(0)
	end

	local function report(): string
		return table.concat(Shield.Report(rt), "\n")
	end

	it("engages at the third Heartbeat in a row that spends the whole budget, never at the second", function()
		for _ = 1, 3 do
			window(budget)
			window(budget)
			window(budget * 0.99)
			expect({ sh.Engaged, sh.Hot }).toEqual({ false, 0 })
		end
		expect(report()).toBe("")
		window(budget)
		window(budget)
		window(budget)
		expect({ sh.Engaged, sh.Reason, sh.Engagements }).toEqual({ true, "Inbound", 1 })
		window(budget)
		expect({ sh.Engagements, rt.Stats.Security["Shield.Engaged"] }).toEqual({ 1, 1 })
		expect(Fakes.Last("Log")[1]).toBe("SHIELD_ON")
		expect(report()).toContain("engaged now (Inbound)")
	end)

	it("ends after five calm seconds, says how long it held and what waited, and counts anew", function()
		sh.Waited, sh.Shed = 3, 4
		-- A burst before the shield engages must stay out of the episode totals.
		window(0)
		for _ = 1, 3 do
			window(budget)
		end
		sh.Waited, sh.Shed = 7, 2
		Fakes.Advance(rt, 4.5)
		window(0)
		expect(sh.Engaged).toBe(true)
		Fakes.Advance(rt, 0.5)
		window(0)
		expect(sh.Engaged).toBe(false)
		local line = Fakes.Last("Log")
		expect(line[1]).toBe("SHIELD_OFF")
		expect(line[3]).toContain("after 5.0 s (Inbound): 7 reliable frames waited, 2 datagrams were shed")
		expect({ sh.Waited, sh.Shed }).toEqual({ 0, 0 })
		expect(report()).toContain("engaged 1x, last Inbound")
		for _ = 1, 3 do
			window(budget)
		end
		expect(sh.Engagements).toBe(2)
	end)

	it("engages for handshakes that queued five seconds, and holds for as long as one does or work is heavy", function()
		local function queued(n: number)
			Shield.Handshakes(rt, rt.Clock.Now(), n)
		end
		queued(1)
		Fakes.Advance(rt, 4.9)
		queued(2)
		expect(sh.Engaged).toBe(false)
		-- An empty queue resets the wait.
		queued(0)
		queued(1)
		Fakes.Advance(rt, 4.9)
		queued(1)
		expect(sh.Engaged).toBe(false)
		Fakes.Advance(rt, 0.1)
		queued(1)
		expect({ sh.Engaged, sh.Reason }).toEqual({ true, "Handshakes" })
		window(0)
		expect(sh.Engaged).toBe(true)
		window(budget)
		queued(0)
		-- A recent full Heartbeat keeps the shield engaged.
		expect(sh.Engaged).toBe(true)
		Fakes.Advance(rt, 5)
		queued(1)
		queued(0)
		expect(sh.Engaged).toBe(false)
	end)

	it("counts the holds of a member's own budget on that member alone", function()
		local member = {
			FullName = "Shop.Buy",
			Record = { Options = { HandlerCpu = { PerSecond = 0.01, Burst = 0.02 } }, C2S = true },
			Stats = {},
		}
		-- Spending the entire 0.02-second burst still leaves no debt.
		Shield.ChargeMember(rt, ps, member, 0.02, rt.Clock.Now())
		expect(member.Stats._Cpu).toBeNil()
		expect(ps.CpuUntil <= rt.Clock.Now()).toBe(true)
		Shield.ChargeMember(rt, ps, member, 0.001, rt.Clock.Now())
		expect(member.Stats._Cpu).toEqual({ Count = 1, At = rt.Clock.Now(), UserId = 21 })
		expect(ps.CpuUntil).toBeCloseTo(rt.Clock.Now() + 0.1, 6)
		Fakes.Advance(rt, 1)
		Shield.ChargeMember(rt, ps, member, 0.02, rt.Clock.Now())
		expect(member.Stats._Cpu).toEqual({ Count = 2, At = rt.Clock.Now(), UserId = 21 })
		expect(sh.CpuCount).toBe(0)
		Fakes.Advance(rt, 1)
		rt.FrameNow = rt.Clock.Now()
		local lines = Shield.Report(rt, member)
		expect(#lines).toBe(1)
		expect(lines[1]).toContain("HandlerCpu x2 (player 21), last 1.0 s ago")
	end)
end)
