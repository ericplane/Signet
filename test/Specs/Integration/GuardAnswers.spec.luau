--!nonstrict
-- Beside its verdict, a Guard can answer a reason that the server's reports show, and a
-- function that takes its pass back when another Guard refuses the event.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Signal = require(ReplicatedStorage.Packages.Signet.Core.Signal)
local track = Harness.Tracker()
afterEach(track.Cleanup)

local DEFINE = "GuardAnswers"
local Bundle = Net.Define(DEFINE, {
	Hit = Net.ToServer({ n = t.U8 }, { RateLimit = { PerSecond = 100, Burst = 100 } }),
	Pair = Net.ToServerArgs(function(_first: number?, _second: number) end)(t.Optional(t.U8), t.U8),
	Ask = Net.Call({ n = t.U8 }, t.U8, { InFlight = 1 }),
})

local function setup(options)
	local sim = track.Loopback(Bundle, options)
	local alice = sim.Players[1]
	return sim, alice, function(n: number)
		sim.Forge(alice, "Hit", { n = n })
		sim.Step()
	end
end

-- Makes Guards that pass and note when their pass is taken back.
local function passing(log)
	return function(name: string)
		return function()
			return true, nil, function()
				table.insert(log, name)
			end
		end
	end
end

local function reasonOf(sim, player): string?
	for _, violation in sim.Violations(player) do
		if violation.Kind == "Guard" then
			return violation.Reason
		end
	end
	return nil
end

describe("a Guard's pass", function()
	it("is taken back once, from the last Guard to the first, and only for the refused event", function()
		local sim, _, send = setup()
		local log, got = {}, {}
		local pass = passing(log)
		sim.Server.Hit.Guard(pass("a"))
		sim.Server.Hit.Guard(function(_, hit)
			return hit.n ~= 1
		end)
		sim.Server.Hit.Guard(pass("b"))
		sim.Server.Hit.Guard(pass("c"))
		sim.Server.Hit.Guard(function(_, hit)
			return hit.n ~= 2
		end)
		sim.Server.Hit.On(function(_, hit)
			table.insert(got, hit.n)
		end)
		send(9)
		expect(log).toEqual({})
		send(1)
		expect(log).toEqual({ "a" })
		send(2)
		expect(log).toEqual({ "a", "c", "b", "a" })
		send(9)
		expect(#log).toBe(4)
		expect(got).toEqual({ 9, 9 })
	end)

	it("of an earlier event stays, although the same Guard gave nothing to take back this time", function()
		local sim, _, send = setup()
		local log = {}
		local pass = passing(log)("a")
		sim.Server.Hit.Guard(function(_, hit)
			if hit.n == 9 then
				return pass()
			end
			return true
		end)
		sim.Server.Hit.Guard(function(_, hit)
			return hit.n == 9
		end)
		send(9)
		send(1)
		expect(log).toEqual({})
	end)

	it("comes back from every Guard, also when taking one back raises or yields", function()
		local sim, alice, send = setup()
		local log = {}
		sim.Server.Hit.Guard(passing(log)("a"))
		for _, broken in
			{
				function()
					error("broken")
				end,
				coroutine.yield,
			}
		do
			sim.Server.Hit.Guard(function()
				return true, nil, broken
			end)
		end
		sim.Server.Hit.Guard(function(_, hit)
			return hit.n ~= 1, "closed"
		end)
		local got = 0
		sim.Server.Hit.On(function()
			got += 1
		end)
		send(1)
		expect(log).toEqual({ "a" })
		expect(reasonOf(sim, alice)).toBe("closed")
		send(2)
		expect(got).toBe(1)
	end)

	it("comes back from a Guard that a later one disconnects, not from one that was gone before", function()
		local sim, _, send = setup()
		local log = {}
		local pass = passing(log)
		local early = sim.Server.Hit.Guard(pass("early"))
		local late = sim.Server.Hit.Guard(pass("late"))
		sim.Server.Hit.Guard(function()
			late:Disconnect()
			return false
		end)
		send(1)
		expect(log).toEqual({ "late", "early" })
		early:Disconnect()
		send(2)
		expect(#log).toBe(2)
	end)

	it("comes back on a tuple face, whose first argument may be nil", function()
		local sim, alice = setup()
		local log, seen = {}, nil
		sim.Server.Pair.Guard(function(...)
			seen = table.pack(...)
			return true, nil, function()
				table.insert(log, "pair")
			end
		end)
		sim.Server.Pair.Guard(function(_, _, second)
			return second ~= 1, "one"
		end)
		sim.Forge(alice, "Pair", nil, 1)
		sim.Step()
		expect({ seen.n, seen[2], seen[3] }).toEqual({ 3, nil, 1 })
		expect(log).toEqual({ "pair" })
		expect(reasonOf(sim, alice)).toBe("one")
	end)

	it("is kept when the third answer is no function", function()
		local sim, _, send = setup()
		local got = 0
		sim.Server.Hit.Guard(function()
			return true, "fine", 5
		end)
		sim.Server.Hit.Guard(function(_, hit)
			return hit.n ~= 1
		end)
		sim.Server.Hit.On(function()
			got += 1
		end)
		send(1)
		send(2)
		expect(got).toBe(1)
	end)
end)

describe("a Guard's reason", function()
	it("says that the Guard raised, yielded or answered no boolean", function()
		local cases = {
			{
				function()
					error("no inventory", 0)
				end,
				"guard error: no inventory",
			},
			{
				coroutine.yield,
				"guard error: the guard yielded; a guard must return without yielding: ",
			},
			{
				function() end,
				"the guard returned nil instead of a boolean",
			},
			{
				function()
					return 1, "not shown"
				end,
				"the guard returned number instead of a boolean",
			},
		}
		for _, case in cases do
			local sim, alice, send = setup()
			sim.Server.Hit.Guard(case[1])
			send(1)
			expect(reasonOf(sim, alice)).toContain(case[2])
		end
	end)

	it("is left out when the Guard gives none, or something that is no text", function()
		for _, answer in { 5, true, {} } do
			local sim, alice, send = setup()
			sim.Server.Hit.Guard(function(_, hit)
				if hit.n == 1 then
					return false
				end
				return false, answer
			end)
			send(1)
			sim.Run(1)
			send(2)
			local violations = sim.Violations(alice)
			expect(#violations).toBe(2)
			expect({ violations[1].Reason, violations[2].Reason }).toEqual({})
		end
	end)

	it("counts as none when nothing of it can be shown", function()
		for _, text in { "", "\255" } do
			local sim, alice, send = setup()
			sim.Server.Hit.Guard(function()
				return false, text
			end)
			send(1)
			expect(reasonOf(sim, alice)).toBeNil()
			expect(sim.ServerNet.Debug.Why(`{DEFINE}.Hit`, alice)).toContain("a Guard returned false")
		end
	end)

	it("is cut at 200 bytes between two characters, and before a byte that is no UTF-8", function()
		local a198 = string.rep("a", 198)
		expect(Signal.Brief("stunned")).toBe("stunned")
		expect(Signal.Brief("")).toBe("")
		expect(Signal.Brief(a198 .. "bcd")).toBe(a198 .. "bc")
		expect(Signal.Brief(a198 .. "é")).toBe(a198 .. "é")
		expect(Signal.Brief(a198 .. "é!")).toBe(a198 .. "é")
		expect(Signal.Brief(a198 .. "b" .. "é")).toBe(a198 .. "b")
		expect(Signal.Brief("name \255 rest")).toBe("name ")
		local sim, alice, send = setup()
		sim.Server.Hit.Guard(function()
			return false, string.rep("x", 300)
		end)
		send(1)
		expect(reasonOf(sim, alice)).toBe(string.rep("x", 200))
	end)

	it('stands in the log line under GuardStrike = "Low", and not in the client\'s answer', function()
		local sim, alice = setup({ Config = { Server = { GuardStrike = "Low" } } })
		sim.Server.Ask.Guard(function()
			return false, "stunned"
		end)
		local logs = Harness.Logs()
		local reply = sim.Await(function()
			return sim.As(alice).Ask.Try({ n = 1 })
		end)
		logs.Stop()
		expect(reply).toEqual({ Ok = false, Error = "Rejected" })
		local lines = logs.Find("VIOLATION")
		expect(#lines).toBe(1)
		expect(lines[1].Message).toContain("violation Guard (Low) x1 from ")
		expect(lines[1].Message).toContain(` on {DEFINE}.Ask (stunned); score 1`)
	end)
end)

describe("a call without a free slot", function()
	it("is answered Busy before a hook or a Guard sees it", function()
		local sim, alice = setup()
		local hooked, guarded, parked = 0, 0, nil
		sim.ServerNet.Use({
			Name = "GuardAnswersWatch",
			Inbound = function()
				hooked += 1
				return true
			end,
		})
		sim.Server.Ask.Guard(function()
			guarded += 1
			return true
		end)
		sim.Server.Ask.Handle(function(_, ask)
			if parked == nil then
				parked = coroutine.running()
				coroutine.yield()
			end
			return ask.n
		end)
		local first = sim.ForgeCall(alice, "Ask", nil, { n = 1 })
		sim.Step()
		local busy = sim.ForgeCall(alice, "Ask", nil, { n = 2 })
		Harness.StepUntil(sim, busy.Settled, 60, "the Busy answer")
		expect(busy.Result()).toEqual({ Ok = false, Error = "Busy" })
		expect({ hooked, guarded }).toEqual({ 1, 1 })
		coroutine.resume(parked)
		Harness.StepUntil(sim, first.Settled, 60, "the first call")
		expect(first.Result()).toEqual({ Ok = true, Value = 1 })
	end)
end)
