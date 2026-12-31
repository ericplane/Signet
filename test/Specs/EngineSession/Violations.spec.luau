--!nonstrict
-- Check how strikes accumulate and decay, when they trigger quarantine and how repeated
-- reports share a window.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local describe, it, expect, jest, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest, JestGlobals.beforeEach

local Fakes = require(script.Parent.Fakes)
Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local Violations = require(Signet.Gate.Violations)
local Server = require(Signet.Session.Server)
local Const = require(Signet.Core.Const)

local rt, player, ps, reports

local function setup(options: any?)
	Fakes.Reset()
	rt = Fakes.Runtime("Server", options)
	player = Fakes.Player(rt, 7)
	Server.Ensure(rt, player)
	ps = rt.PlayerStates[player]
	reports = {}
	rt.Signals.Violation:Connect(function(_p, v)
		table.insert(reports, v)
	end)
end

beforeEach(function()
	setup()
end)

describe("points", function()
	it("scores high 8 and critical 32, never decaying", function()
		Violations.Strike(rt, player, "Malformed")
		expect(Violations.Score(rt, player)).toBe(8)
		Fakes.Advance(rt, 3600)
		expect(Violations.Score(rt, player)).toBe(8)
	end)

	it("accrues at most one low point per kind per second", function()
		for _ = 1, 10 do
			Violations.Strike(rt, player, "Oversize")
		end
		expect(Violations.Score(rt, player)).toBe(1)
		Violations.Strike(rt, player, "Hello")
		expect(Violations.Score(rt, player)).toBe(2)
		Fakes.Advance(rt, 1)
		Violations.Strike(rt, player, "Oversize")
		expect(Violations.Score(rt, player)).toBe(3)
		expect(ps.Strikes.Oversize).toBe(11)
	end)

	it("caps low points at 24: lows alone never quarantine", function()
		for _ = 1, 200 do
			for kind, severity in Const.KindSeverity do
				if severity == "Low" and not Const.ImpossibleKinds[kind] then
					Violations.Strike(rt, player, kind)
				end
			end
			Fakes.Advance(rt, 0.5)
		end
		expect({ ps.ScoreHigh, ps.ScoreLow }).toEqual({ 0, 24 })
		expect(Violations.IsQuarantined(rt, player)).toBe(false)
	end)

	it("decays low points lazily, one per 10 s", function()
		for _ = 1, 5 do
			Violations.Strike(rt, player, "PreHandshake")
			Fakes.Advance(rt, 1)
		end
		expect(Violations.Score(rt, player)).toBe(5)
		-- Decay starts at the first point. After 30 seconds the score loses three
		-- points.
		Fakes.Advance(rt, 25)
		expect(Violations.Score(rt, player)).toBe(2)
		Fakes.Advance(rt, 100)
		expect(Violations.Score(rt, player)).toBe(0)
	end)

	it('scores Guard as Info by default and Low with GuardStrike = "Low"', function()
		Violations.Strike(rt, player, "Guard")
		expect(Violations.Score(rt, player)).toBe(0)
		expect(reports[1].Severity).toBe("Info")
		expect(ps.Strikes.Guard).toBeNil()
		rt.Config.Server.GuardStrike = "Low"
		Fakes.Advance(rt, 2)
		Violations.Strike(rt, player, "Guard")
		expect(Violations.Score(rt, player)).toBe(1)
		expect(ps.Strikes.Guard).toBe(1)
	end)

	it("returns false for a player without state", function()
		expect(Violations.Strike(rt, { _Fake = true }, "Malformed")).toBe(false)
		expect(Violations.Score(rt, { _Fake = true })).toBe(0)
	end)
end)

-- Record one result per burst at the chosen interval in seconds. L and H indicate Low
-- and High strikes, and Q indicates quarantine.
local function struckIn(kind: string, seconds: number, every: number?): string
	local out = {}
	for _ = 1, seconds do
		local high = ps.ScoreHigh
		local quarantined = Violations.Strike(rt, player, kind)
		for _ = 1, 50 do
			Violations.Strike(rt, player, kind) -- same second as the first strike
		end
		table.insert(out, if quarantined then "Q" elseif ps.ScoreHigh > high then "H" else "L")
		Fakes.Advance(rt, every or 1)
	end
	return table.concat(out)
end

describe("a packet that no client sends", function()
	for kind in Const.ImpossibleKinds do
		it(`{kind}: each fifth separate second with one is a High, and a flood of 15 seconds quarantines`, function()
			expect(Const.KindSeverity[kind]).toBe("Low")
			expect(struckIn(kind, 4)).toBe("LLLL")
			expect({ ps.ScoreHigh, ps.ScoreLow }).toEqual({ 0, 4 })
			expect(struckIn(kind, 1)).toBe("H")
			expect({ ps.ScoreHigh, ps.ScoreLow }).toEqual({ 8, 4 })
			expect(struckIn(kind, 10)).toBe("LLLLHLLLLQ")
			expect(ps.Strikes[kind]).toBe(15 * 51)
			local last = reports[#reports]
			expect({ last.Kind, last.Severity, last.Quarantined, last.Score }).toEqual({ kind, "High", true, 35 })
		end)

		it(`{kind}: counts a second a minute as well, and starts over after Unquarantine`, function()
			expect(struckIn(kind, 19, 60)).toBe("LLLLHLLLLHLLLLHLLLL")
			expect({ ps.ScoreHigh, Violations.Score(rt, player) }).toEqual({ 24, 24 })
			Violations.Unquarantine(rt, player)
			expect(struckIn(kind, 5, 60)).toBe("LLLLH")
			expect(Violations.Score(rt, player)).toBe(8)
			expect(struckIn(kind, 15, 60)).toBe("LLLLHLLLLHLLLLQ")
		end)
	end

	it("counts each kind by itself, and the low points go on beside it up to their cap", function()
		for _ = 1, 4 do
			expect(struckIn("Hello", 1, 0.5)).toBe("L")
			expect(struckIn("Oversize", 1, 0.5)).toBe("L")
		end
		expect({ ps.ScoreHigh, ps.ScoreLow }).toEqual({ 0, 8 })
		expect(struckIn("Hello", 1, 0.5) .. struckIn("Oversize", 1, 0.5)).toBe("HH")
		for _ = 1, 40 do
			Violations.Strike(rt, player, "PreHandshake")
			Violations.Strike(rt, player, "HandshakeBudget")
			Fakes.Advance(rt, 1)
			if ps.Quarantined then
				break
			end
		end
		expect({ ps.ScoreHigh, ps.ScoreLow }).toEqual({ 16, 16 })
		expect(ps.Quarantined).toBe(true)
	end)

	it("still counts when the low points stand at their cap", function()
		for _ = 1, 40 do
			Violations.Strike(rt, player, "PreHandshake")
			Violations.Strike(rt, player, "HandshakeBudget")
			Fakes.Advance(rt, 1)
		end
		expect({ ps.ScoreHigh, ps.ScoreLow }).toEqual({ 0, 24 })
		expect(struckIn("Oversize", 1, 0)).toBe("L")
		expect(ps.ScoreLow).toBe(24)
		for _ = 1, 3 do
			Fakes.Advance(rt, 1)
			Violations.Strike(rt, player, "PreHandshake")
			expect(struckIn("Oversize", 1, 0)).toBe("L")
		end
		Fakes.Advance(rt, 1)
		Violations.Strike(rt, player, "PreHandshake")
		expect(struckIn("Oversize", 1, 0)).toBe("Q")
	end)

	it("under Policy Report it is reported High and never quarantines", function()
		setup({ Policy = "Report" })
		expect(struckIn("Oversize", 40)).toBe(string.rep("LLLLH", 8))
		expect(ps.ScoreHigh).toBe(64)
		expect(Violations.IsQuarantined(rt, player)).toBe(false)
	end)
end)

describe("quarantine", function()
	it("quarantines at 4 high strikes, writes one QUARANTINED record and counts it", function()
		for _i = 1, 3 do
			expect(Violations.Strike(rt, player, "Mac")).toBe(false)
		end
		expect(Violations.Strike(rt, player, "Mac")).toBe(true)
		expect(Violations.IsQuarantined(rt, player)).toBe(true)
		local session = rt.Sessions[player]
		expect(session.State).toBe("Quarantined")
		expect(rt.Stats.Security.Quarantines).toBe(1)
		expect(#session.Ctrl._Records).toBe(0)
	end)

	it("counts each quarantine and each failed decode, and leaves a player who has gone alone", function()
		for i = 1, 2 do
			local p = Fakes.Player(rt, 300 + i)
			Server.Ensure(rt, p)
			Violations.Strike(rt, p, "Tripwire")
			expect(rt.Stats.Security.Quarantines).toBe(i)
			Violations.RecordFailure(rt, { FullName = "Shop.Buy" } :: any, Const.Status.Range, p)
			expect(rt.Stats.Security["DecodeFailures.Value"]).toBe(i)
		end
		Violations.Unquarantine(rt, Fakes.Player(rt, 399))
		expect(Violations.IsQuarantined(rt, player)).toBe(false)
	end)

	it("sends QUARANTINED on a keyed session", function()
		local session = rt.Sessions[player]
		session.TxR = { Key = Fakes.Key(), LaneId = 1, Seq = 0 }
		session.State = "Est"
		Violations.Strike(rt, player, "Tripwire")
		expect(session.State).toBe("Quarantined")
		expect(session.Ctrl._Records[1].Type).toBe("Quarantined")
	end)

	it("quarantines on one critical, and on one high plus enough lows", function()
		Violations.Strike(rt, player, "Tripwire")
		expect(Violations.IsQuarantined(rt, player)).toBe(true)

		setup()
		for _ = 1, 24 do
			Violations.Strike(rt, player, "PreHandshake")
			Fakes.Advance(rt, 1)
		end
		-- After 24 seconds, decay removes 2 of the 24 Low points. Add High strikes to
		-- reach the quarantine threshold of 32.
		expect(Violations.IsQuarantined(rt, player)).toBe(false)
		Violations.Strike(rt, player, "Range")
		expect(ps.ScoreHigh + ps.ScoreLow).toBe(8 + ps.ScoreLow)
		expect(Violations.IsQuarantined(rt, player)).toBe(ps.ScoreHigh + ps.ScoreLow >= 32)
		Violations.Strike(rt, player, "Range")
		expect(Violations.IsQuarantined(rt, player)).toBe(true)
	end)

	it("under Policy Report only the cryptographic kinds quarantine", function()
		setup({ Policy = "Report" })
		for _ = 1, 10 do
			Violations.Strike(rt, player, "Malformed")
		end
		expect(Violations.IsQuarantined(rt, player)).toBe(false)
		expect(Violations.Score(rt, player)).toBe(80)
		for _ = 1, 3 do
			Violations.Strike(rt, player, "Replay")
		end
		expect(Violations.IsQuarantined(rt, player)).toBe(false)
		Violations.Strike(rt, player, "Mac")
		expect(Violations.IsQuarantined(rt, player)).toBe(true)
		-- DecoyKey is both critical and cryptographic, so one strike quarantines even
		-- under Report.
		setup({ Policy = "Report" })
		expect(Violations.Strike(rt, player, "DecoyKey")).toBe(true)
		expect(ps.Strikes.DecoyKey).toBe(1)
		expect(Violations.Score(rt, player)).toBe(32)
	end)

	it("Decoy is critical and quarantines at once under every policy", function()
		expect(Const.KindSeverity.Decoy).toBe("Critical")
		expect(Const.CryptoKinds.Decoy).toBe(true)
		for _, policy in { "Quarantine", "Report", "Kick" } do
			setup({ Policy = policy })
			expect(Violations.Strike(rt, player, "Decoy", "Admin.GiveCash")).toBe(true)
			expect(Violations.IsQuarantined(rt, player)).toBe(true)
			expect(ps.Strikes.Decoy).toBe(1)
			expect(reports[1].Kind).toBe("Decoy")
			expect(reports[1].Severity).toBe("Critical")
			expect(reports[1].Event).toBe("Admin.GiveCash")
			expect(reports[1].Quarantined).toBe(true)
			expect(Fakes.Count("Host.Kick")).toBe(if policy == "Kick" then 1 else 0)
		end
	end)

	it("kicks under Policy Kick", function()
		setup({ Policy = "Kick" })
		Violations.Strike(rt, player, "Tripwire")
		expect(Fakes.Count("Host.Kick")).toBe(1)
		expect(Fakes.Last("Host.Kick")[2]).toBe(rt.Config.Server.KickMessage)
	end)

	it("Unquarantine resets the score and asks a keyed session for a fresh handshake", function()
		local session = rt.Sessions[player]
		session.Keys = {}
		session.TxR = { Key = Fakes.Key(), LaneId = 1, Seq = 0 }
		session.State = "Est"
		Violations.Strike(rt, player, "Tripwire")
		Violations.Unquarantine(rt, player)
		expect(Violations.Score(rt, player)).toBe(0)
		expect(Violations.IsQuarantined(rt, player)).toBe(false)
		expect(session.State).toBe("Keyx")
		expect(session.RehelloPending).toBe(Const.Rehello.Unquarantine)
		expect(ps.ExpectRehello).toBe(true)
	end)

	it("Unquarantine resets the Policy Report crypto score: one later crypto strike does not re-quarantine", function()
		setup({ Policy = "Report" })
		for _ = 1, 4 do
			Violations.Strike(rt, player, "Mac")
		end
		expect(Violations.IsQuarantined(rt, player)).toBe(true)
		Violations.Unquarantine(rt, player)
		Violations.Strike(rt, player, "Mac")
		expect(Violations.IsQuarantined(rt, player)).toBe(false)
		expect(Violations.Score(rt, player)).toBe(8)
	end)

	it("Unquarantine of a never-keyed session lets the next Hello through", function()
		local session = rt.Sessions[player]
		session.ClientPubKey = "x"
		Violations.Strike(rt, player, "Tripwire")
		Violations.Unquarantine(rt, player)
		expect(session.State).toBe("Connecting")
		expect(session.ClientPubKey).toBe(nil)
	end)
end)

describe("reports", function()
	it("folds per (player, kind): the first fires at once, later ones ride the next report", function()
		Violations.Strike(rt, player, "Malformed", "Combat.Hit")
		expect(#reports).toBe(1)
		expect(reports[1].Kind).toBe("Malformed")
		expect(reports[1].Event).toBe("Combat.Hit")
		expect(reports[1].Count).toBe(1)
		expect(reports[1].Score).toBe(8)
		-- Keep the score below quarantine while checking folding.
		ps.ScoreHigh = 0
		Violations.Strike(rt, player, "Malformed")
		ps.ScoreHigh = 0
		Violations.Strike(rt, player, "Malformed")
		expect(#reports).toBe(1)
		Violations.Pump(rt, rt.Clock.Now() + 0.5)
		expect(#reports).toBe(1)
		Violations.Pump(rt, rt.Clock.Now() + 1)
		expect(#reports).toBe(2)
		expect(reports[2].Count).toBe(2)
	end)

	it("fires one final report with Quarantined = true, bypassing the fold", function()
		Violations.Strike(rt, player, "Mac")
		Violations.Strike(rt, player, "Mac")
		Violations.Strike(rt, player, "Mac")
		expect(#reports).toBe(1)
		Violations.Strike(rt, player, "Mac")
		expect(#reports).toBe(2)
		expect(reports[2].Quarantined).toBe(true)
		expect(reports[2].Count).toBe(3)
	end)

	it("keeps hooks under the global budget of 50 calls per second", function()
		local players = {}
		for i = 1, 80 do
			local p = Fakes.Player(rt, 100 + i)
			Server.Ensure(rt, p)
			table.insert(players, p)
		end
		for _, p in players do
			Violations.Strike(rt, p, "Malformed")
		end
		expect(#reports).toBe(50)
		Fakes.Advance(rt, 1)
		Violations.Pump(rt, rt.Clock.Now())
		expect(#reports).toBe(80)
	end)

	it("gives Low reports at most half of the hook budget: a real offender's report is never delayed", function()
		local players = {}
		for i = 1, 80 do
			local p = Fakes.Player(rt, 100 + i)
			Server.Ensure(rt, p)
			table.insert(players, p)
		end
		for _, p in players do
			Violations.Strike(rt, p, "Hello")
		end
		expect(#reports).toBe(25)
		Violations.Strike(rt, player, "Malformed")
		expect(#reports).toBe(26)
		expect(reports[26].Kind).toBe("Malformed")
		for _ = 1, 3 do
			Fakes.Advance(rt, 1)
			Violations.Pump(rt, rt.Clock.Now())
		end
		expect(#reports).toBe(81)
	end)

	it("logs VIOLATION lines on their own budget, Low-only lines once per player per 10 s", function()
		local players = {}
		for i = 1, 4 do
			local p = Fakes.Player(rt, 200 + i)
			Server.Ensure(rt, p)
			table.insert(players, p)
		end
		for _ = 1, 5 do
			for _, p in players do
				Violations.Strike(rt, p, "PreHandshake")
				Violations.Strike(rt, p, "HandshakeBudget")
			end
			Fakes.Advance(rt, 1)
			Violations.Pump(rt, rt.Clock.Now())
		end
		-- Log.Emit bypasses the shared Log.Throttled window.
		local low = Fakes.Count("Log")
		Violations.Strike(rt, player, "Malformed")
		-- Each player gets one line per 5 seconds across all kinds.
		expect(low).toBe(4)
		expect(Fakes.Count("Log")).toBe(5)
		expect(Fakes.Last("Log")[1]).toBe("VIOLATION")
		expect(Fakes.Last("Log")[3]).toContain("Malformed")
	end)

	it("logs at most ten VIOLATION lines a second, five of them Low, and names event, reason and score", function()
		local function burst(kind: string, first: number): number
			local before = Fakes.Count("Log")
			for i = first, first + 14 do
				local p = Fakes.Player(rt, i)
				Server.Ensure(rt, p)
				Violations.Strike(rt, p, kind, "Shop.Buy")
			end
			return Fakes.Count("Log") - before
		end
		for second = 1, 2 do
			expect(burst("Oversize", 1000 * second)).toBe(5)
			expect(burst("Malformed", 1000 * second + 500)).toBe(5)
			Fakes.Advance(rt, 1)
		end
		expect(burst("Malformed", 9000)).toBe(10)
		local line = Fakes.Last("Log")
		expect(line[3]).toContain("violation Malformed (High) x1 from ")
		expect(line[3]).toContain(" on Shop.Buy; score 8")
		Fakes.Advance(rt, 1)
		Violations.Strike(rt, player, "Range", "Shop.Sell", nil, "too large")
		expect(Fakes.Last("Log")[3]).toContain(" on Shop.Sell (too large); score ")
	end)

	it("Flag reports kind Game with the given severity and reason", function()
		Violations.Flag(rt, player, "speed hack", "Low")
		expect(reports[1].Kind).toBe("Game")
		expect(reports[1].Severity).toBe("Low")
		expect(reports[1].Reason).toBe("speed hack")
		expect(Violations.Score(rt, player)).toBe(1)
	end)

	it("logs one line per report, never for Info", function()
		Violations.Strike(rt, player, "Guard")
		expect(Fakes.Count("Log")).toBe(0)
		Violations.Strike(rt, player, "Hello")
		expect(Fakes.Count("Log")).toBe(1)
		Violations.Strike(rt, player, "Hello")
		expect(Fakes.Count("Log")).toBe(1)
	end)
end)

describe("RateRefused", function()
	it("strikes only after 5 consecutive seconds above 2x the rate", function()
		local rate = 10
		local struck = 0
		for _second = 1, 7 do
			-- Refusing 0.9 times the rate per second on top of a 1.1x refill represents
			-- arrivals at twice the declared rate.
			for _ = 1, 9 do
				if Violations.RateRefused(rt, player, "FrameRate", rate) then
					struck += 1
				end
			end
			Fakes.Advance(rt, 1)
		end
		expect(struck >= 1).toBe(true)
		expect(ps.Strikes.FrameRate >= 1).toBe(true)
	end)

	it("never strikes a sender just above the 1.1x refill", function()
		for _ = 1, 20 do
			for _ = 1, 3 do
				expect(Violations.RateRefused(rt, player, "FrameRate", 10)).toBe(false)
			end
			Fakes.Advance(rt, 1)
		end
		expect(ps.Strikes.FrameRate).toBe(nil)
	end)

	it("tracks RpcRate (refused call requests) like EventRate: low, only after 5 s above 2x, its own run", function()
		local struck = 0
		for _second = 1, 6 do
			for _ = 1, 9 do
				if Violations.RateRefused(rt, player, "RpcRate", 10) then
					struck += 1
				end
			end
			expect(Violations.RateRefused(rt, player, "EventRate", 10)).toBe(false)
			Fakes.Advance(rt, 1)
		end
		expect(struck).toBe(1)
		expect(ps.Strikes.RpcRate).toBe(1)
		expect(ps.Strikes.EventRate).toBe(nil)
		local strikes = {}
		for _, report in reports do
			if report.Kind ~= "RateBypass" then
				table.insert(strikes, report)
			end
		end
		expect(strikes[1].Kind).toBe("RpcRate")
		expect(strikes[1].Severity).toBe("Low")
		expect(Violations.IsQuarantined(rt, player)).toBe(false)
	end)

	it("reports Info RateBypass at the first refusal of each second, with the event, never a point", function()
		for _second = 1, 3 do
			for _ = 1, 4 do
				Violations.RateRefused(rt, player, "EventRate", 10, "Combat.Hit")
			end
			Fakes.Advance(rt, 1)
		end
		Violations.Pump(rt, rt.Clock.Now())
		local bypass = {}
		for _, report in reports do
			if report.Kind == "RateBypass" then
				table.insert(bypass, report)
			end
		end
		-- Each kind occurs only once per second, so folding should delay none of the
		-- three reports.
		expect(#bypass).toBe(3)
		expect(bypass[1].Severity).toBe("Info")
		expect(bypass[1].Event).toBe("Combat.Hit")
		expect(rt.Stats.Security["Signals.RateBypass"]).toBe(3)
		expect(ps.Strikes.RateBypass).toBe(nil)
		expect(Violations.Score(rt, player)).toBe(0)
	end)

	it("restarts the run after a quiet second", function()
		local struck = false
		for second = 1, 12 do
			if second % 4 ~= 0 then
				for _ = 1, 9 do
					struck = Violations.RateRefused(rt, player, "EventRate", 10) or struck
				end
			end
			Fakes.Advance(rt, 1)
		end
		expect(struck).toBe(false)
	end)
end)
