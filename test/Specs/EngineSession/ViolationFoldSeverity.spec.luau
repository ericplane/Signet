--!nonstrict
-- When violations of one kind fold together, keep the highest severity and its reason.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local describe, it, expect, jest, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest, JestGlobals.beforeEach

local Fakes = require(script.Parent.Fakes)
Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local Violations = require(Signet.Gate.Violations)
local Server = require(Signet.Session.Server)

local rt, player, reports

local function violationLogs(): { any }
	local out = {}
	for _, call in Fakes.Calls.Log or {} do
		if call[1] == "VIOLATION" then
			table.insert(out, call)
		end
	end
	return out
end

beforeEach(function()
	Fakes.Reset()
	rt = Fakes.Runtime("Server")
	player = Fakes.Player(rt, 17)
	Server.Ensure(rt, player)
	reports = {}
	rt.Signals.Violation:Connect(function(_p, v)
		table.insert(reports, v)
	end)
end)

describe("folded violation severity", function()
	it("does not downgrade a folded High Game flag to Info when an Info flag follows", function()
		Violations.Flag(rt, player, "first-info", "Info")
		expect(#reports).toBe(1)
		expect(reports[1].Severity).toBe("Info")

		Fakes.Advance(rt, 0.1)
		Violations.Flag(rt, player, "teleport", "High")
		Fakes.Advance(rt, 0.1)
		Violations.Flag(rt, player, "minor-note", "Info")

		Fakes.Advance(rt, 1.0)
		Violations.Pump(rt, rt.Clock.Now())

		expect(#reports).toBe(2)
		expect(reports[2].Count).toBe(2)
		expect(reports[2].Severity).toBe("High")
		expect(reports[2].Reason).toBe("teleport")
		expect(#violationLogs()).toBe(1)
	end)

	it("does not downgrade a folded High Game flag to Low when a Low flag follows", function()
		Violations.Flag(rt, player, "first", "Low")
		Fakes.Advance(rt, 0.1)
		Violations.Flag(rt, player, "speedhack", "High")
		Fakes.Advance(rt, 0.1)
		Violations.Flag(rt, player, "jitter", "Low")

		Fakes.Advance(rt, 1.0)
		Violations.Pump(rt, rt.Clock.Now())

		expect(#reports).toBe(2)
		expect(reports[2].Severity).toBe("High")
		expect(reports[2].Reason).toBe("speedhack")
	end)

	it("keeps high-severity hook budget priority when a folded High flag is followed by Info", function()
		Violations.Flag(rt, player, "seed", "Info")
		Fakes.Advance(rt, 0.1)
		Violations.Flag(rt, player, "fly", "High")
		Fakes.Advance(rt, 0.1)
		Violations.Flag(rt, player, "noise", "Info")

		-- Let the 1-second fold window end, then use other players to spend the Low
		-- hook allowance of half of HookBudgetPerSecond.
		Fakes.Advance(rt, 1.0)
		for id = 100, 160 do
			local other = Fakes.Player(rt, id)
			Server.Ensure(rt, other)
			Violations.Flag(rt, other, "spam", "Info")
		end

		local before = #reports
		Violations.Pump(rt, rt.Clock.Now())
		expect(#reports).toBe(before + 1)
		expect(reports[#reports].Severity).toBe("High")
		expect(reports[#reports].Reason).toBe("fly")
	end)
end)
