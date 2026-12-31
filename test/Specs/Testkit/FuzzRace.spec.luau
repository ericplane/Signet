--!nonstrict
-- Yielding between a check and a grant makes the planted purchase race reproducible.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local START, PRICE = 100, 60
-- A busy machine can hold up a frame for longer than the default budget of 50 ms.
local PATIENT = { Server = { HandlerCpu = { PerSecond = 1, Burst = 1 } } }

local Race = Net.Define("TestkitFuzzRace", {
	Buy = Net.Call({ item = t.U8 }, t.Bool), -- default InFlight of 4 and Rpc rate
	Solo = Net.Call({ item = t.U8 }, t.Bool, { InFlight = 1 }),
	Withdraw = Net.Call({ amount = t.Int(1, 100) }, t.Bool),
	Transfer = Net.ToServer({ amount = t.Int(1, 100) }),
	-- Economy allows 2/s with a burst of 4, so the server can take 6 at once.
	Claim = Net.ToServer({ day = t.U8 }, { RateLimit = "Economy" }),
	-- The tuple lists its response first. InFlight = 8 lets the server take all 6
	-- copies even though the client's mirror allows a burst of 4.
	Pay = Net.CallArgs(function(_a: number, _b: number) end, { RateLimit = "Economy", InFlight = 8 })(
		t.U16,
		t.U8,
		t.U8
	),
	Tip = Net.ToServerArgs(function(_a: number, _b: boolean) end)(t.U8, t.Bool),
	Notice = Net.ToClient(t.U8),
})

local sims = {}
afterEach(function()
	for _, sim in sims do
		pcall(sim.Destroy)
	end
	table.clear(sims)
end)

-- A profile stored by UserId stands in for the DataStore. Each player loads a session
-- on join and saves it on leave.
local function game(players: number?)
	local sim = SignetTest.Loopback(Race, { Players = players or 1, Config = PATIENT })
	table.insert(sims, sim)
	local saved, sessions = {}, {}
	sim.OnPlayerAdded(function(player)
		sessions[player] = table.clone(saved[player.UserId] or { coins = START, swords = 0 })
	end)
	sim.OnPlayerRemoving(function(player)
		saved[player.UserId] = table.clone(sessions[player])
		sessions[player] = nil
	end)
	local g = { Sim = sim, Sessions = sessions, Bank = 100, Given = 0 }
	function g.Reset()
		table.clear(saved)
		for _, player in sim.Players do
			sessions[player] = { coins = START, swords = 0 }
		end
		g.Bank, g.Given = 100, 0
	end
	--- Checks that every sword is paid for and the balance never goes negative.
	function g.Check(case)
		local s = sessions[case.Player]
		return s.coins >= 0 and s.coins + s.swords * PRICE == START
	end
	g.Reset()
	return g
end

-- Yielding between the balance check and the charge lets both copies pass the check.
local function nonAtomic(g)
	return function(player, _request)
		local session = g.Sessions[player]
		if session.coins < PRICE then
			return false
		end
		g.Sim.Wait(0.2) -- the DataStore round trip
		session.coins -= PRICE
		session.swords += 1
		return true
	end
end

-- A player can leave after the grant but before the charge. The saved session then
-- includes the sword without its cost.
local function grantThenCharge(g)
	return function(player, _request)
		local session = g.Sessions[player]
		if session.coins < PRICE then
			return false
		end
		session.swords += 1
		g.Sim.Wait(0.2)
		session.coins -= PRICE
		return true
	end
end

-- Charge and grant together before yielding for the slow work.
local function atomic(g)
	return function(player, _request)
		local session = g.Sessions[player]
		if session.coins < PRICE then
			return false
		end
		session.coins -= PRICE
		session.swords += 1
		g.Sim.Wait(0.2)
		return true
	end
end

local function options(g, race, extra)
	local o = { Race = race, Reset = g.Reset, Check = g.Check, Raise = false }
	for key, value in extra or {} do
		o[key] = value
	end
	return o
end

local function outcomes(interleaving)
	local list = {}
	for _, copy in interleaving.Copies do
		table.insert(list, `{copy.Sent}:{copy.Outcome}`)
	end
	return table.concat(list, " ")
end

describe("SignetTest.Fuzz Race", function()
	it("finds a non-atomic Buy (check, yield, grant) with Copies = 2", function()
		local g = game()
		g.Sim.Server.Buy.Handle(nonAtomic(g))
		local report = SignetTest.Fuzz(g.Sim, "Buy", options(g, { Copies = 2 }))
		local failure = report.Failure
		expect(failure).never.toBeNil()
		expect(failure.Kind).toBe("Race")
		expect(failure.Cause).toBe("Invariant")
		expect(failure.Message).toBe("Check returned false")
		expect(failure.Case).toBe(1)
		expect(failure.Reproduced).toBe(true)
		expect(report.Copies).toBe(2)
		local race = failure.Race
		expect(outcomes(race)).toBe("Face:Ran Face:Ran")
		expect(race.Overlap).toBe(2)
		expect(race.Leave).toBeNil()
		expect(#race.With).toBe(0)
		expect(race.Text).toBe("2 copies at once: 2 ran; 2 handlers suspended at once")
		expect(failure.Shrunk).toEqual({ item = 0 })
		expect(#g.Sim.Violations(g.Sim.Players[1])).toBe(0)
	end)

	it("finds a grant-after-leave with Leave = MidHandler, and rejoins with the same UserId", function()
		local g = game()
		local userId = g.Sim.Players[1].UserId
		g.Sim.Server.Buy.Handle(grantThenCharge(g))
		expect(SignetTest.Fuzz(g.Sim, "Buy", options(g, nil, { Cases = 40 })).Failure).toBeNil()
		local report = SignetTest.Fuzz(g.Sim, "Buy", options(g, { Copies = 1, Leave = "MidHandler" }))
		local failure = report.Failure
		expect(failure.Kind).toBe("Race")
		expect(failure.Cause).toBe("Invariant")
		expect(failure.Case).toBe(1)
		local race = failure.Race
		expect(outcomes(race)).toBe("Face:Left")
		expect(race.Leave).toEqual({ Frame = race.Leave.Frame, Suspended = 1 })
		expect(race.Leave.Frame >= 1).toBe(true)
		expect(race.Text).toContain("the player left at frame")
		expect(race.Text).toContain("with 1 handler suspended and rejoined")
		expect(#g.Sim.Players).toBe(1)
		expect(g.Sim.Players[1].UserId).toBe(userId)
		-- The saved session includes a sword without its charge.
		local session = g.Sessions[g.Sim.Players[1]]
		expect(session).toEqual({ coins = START, swords = 1 })
	end)

	it("finds a check that a With member drains while the handler is suspended", function()
		local g = game()
		local sim = g.Sim
		sim.Server.Withdraw.Handle(function(player, request)
			if g.Bank < request.amount then
				return false
			end
			-- Transfer can run after the check while Withdraw waits.
			sim.Wait(0.2)
			g.Bank -= request.amount
			g.Sessions[player].coins += request.amount
			return true
		end)
		sim.Server.Transfer.On(function(_player, request)
			if g.Bank >= request.amount then
				g.Bank -= request.amount
				g.Given += request.amount
			end
		end)
		local report = SignetTest.Fuzz(sim, "Withdraw", {
			Race = { Copies = 1, With = { "Transfer" } },
			Reset = g.Reset,
			Check = function()
				return g.Bank >= 0
			end,
			Raise = false,
		})
		local failure = report.Failure
		expect(failure.Kind).toBe("Race")
		expect(failure.Cause).toBe("Invariant")
		local race = failure.Race
		expect(#race.With).toBe(1)
		expect(race.With[1].Path).toBe("TestkitFuzzRace.Transfer")
		expect(race.With[1].Frame >= 1).toBe(true)
		expect(failure.Shrunk.amount + race.With[1].Value.amount > 100).toBe(true)
		expect(failure.Spec).toContain(
			`Race = \{ Copies = 1, With = \{ Transfer = \{ \{ amount = {race.With[1].Value.amount} \} \} \} \},`
		)
		expect(SignetTest.Fuzz(sim, "Withdraw", {
			Cases = 60,
			Reset = g.Reset,
			Check = function()
				return g.Bank >= 0
			end,
		}).Failure).toBeNil()
	end)

	it("reports a handler that raises in a race, also after its player left", function()
		local g = game()
		g.Sim.Server.Buy.Handle(function(player, _request)
			local session = g.Sessions[player]
			if session.coins < PRICE then
				return false
			end
			g.Sim.Wait(0.2)
			session.coins -= PRICE
			session.swords += 1
			assert(session.coins >= 0, "negative coins")
			return true
		end)
		local report = SignetTest.Fuzz(g.Sim, "Buy", options(g, { Copies = 2 }))
		expect(report.Failure.Kind).toBe("Race")
		expect(report.Failure.Cause).toBe("HandlerError")
		expect(report.Failure.Message).toContain("negative coins")
		expect(outcomes(report.Failure.Race)).toBe("Face:Ran Face:Ran")

		-- When the handler resumes, the session is gone. Only the server's error
		-- counter records the failure.
		local h = game()
		h.Sim.Server.Buy.Handle(function(player, _request)
			if h.Sessions[player].coins < PRICE then
				return false
			end
			h.Sim.Wait(0.2)
			h.Sessions[player].coins -= PRICE
			h.Sessions[player].swords += 1
			return true
		end)
		local left = SignetTest.Fuzz(h.Sim, "Buy", options(h, { Copies = 1, Leave = "MidHandler" }))
		expect(left.Failure.Kind).toBe("Race")
		expect(left.Failure.Cause).toBe("HandlerError")
		expect(left.Failure.Message).toBe(
			"a handler raised after its player left (the server counted the error; no reply reached anyone)"
		)
		expect(outcomes(left.Failure.Race)).toBe("Face:Left")
		expect(left.Failure.Case).toBe(1)
		expect(left.Failure.Reproduced).toBe(true)
	end)

	it("passes an atomic handler for 200 race cases", function()
		local g = game()
		g.Sim.Server.Buy.Handle(atomic(g))
		local report = SignetTest.Fuzz(g.Sim, "Buy", options(g, { Copies = 4, Leave = "MidHandler" }))
		expect(report.Failure).toBeNil()
		expect(report.Cases).toBe(200)
		expect(report.Accepted).toBe(200)
		expect(report.Copies).toBe(4)
		expect(#g.Sim.Players).toBe(1)
		expect(#g.Sim.Violations(g.Sim.Players[1])).toBe(0)
	end)

	it("prints a spec that replays the failure on the sim's scheduler", function()
		local g = game()
		g.Sim.Server.Buy.Handle(nonAtomic(g))
		local first = SignetTest.Fuzz(g.Sim, "Buy", options(g, { Copies = 4, Leave = "MidHandler" }))
		local failure = first.Failure
		local spec = failure.Spec
		-- Odd cases leave. Case 1 saves before either copy charges, but
		-- case 2 stays connected.
		expect(failure.Case).toBe(2)
		expect(spec).toContain(
			"-- SignetTest.Fuzz: TestkitFuzzRace.Buy failed (Race) on case 2 of 200, seed 1; shrunk in"
		)
		expect(spec).toContain("-- Check returned false")
		expect(spec).toContain(`-- {failure.Race.Text}`)
		expect(spec).toContain('it("TestkitFuzzRace.Buy: race case 2, seed 1", function()')
		expect(spec).toContain("local player = sim.Players[1]")
		expect(spec).toContain('SignetTest.Fuzz(sim, "Buy", {')
		expect(spec).toContain("Cases = { { item = 0 } },")
		expect(spec).toContain("From = player,")
		expect(spec).toContain("Race = { Copies = 2 },")
		expect(spec).toContain("Check = check,")
		expect(spec).toContain("Reset = reset,")
		expect(outcomes(failure.Race)).toBe("Face:Ran Face:Ran")
		-- Replay the call exactly as the generated spec prints it.
		local check, reset = g.Check, g.Reset
		local sim = g.Sim
		local player = sim.Players[1]
		local replay = SignetTest.Fuzz(sim, "Buy", {
			Cases = { { item = 0 } },
			From = player,
			Race = { Copies = 2 },
			Check = check,
			Reset = reset,
			Raise = false,
		})
		expect(replay.Failure.Kind).toBe("Race")
		expect(replay.Failure.Cause).toBe("Invariant")
		expect(replay.Failure.Case).toBe(1)
		expect(replay.Failure.Race).toEqual(failure.Race)
		expect(replay.Failure.Spec).toBeNil()
		-- By default Raise includes the generated spec in the error.
		local ok, err = pcall(SignetTest.Fuzz, sim, "Buy", { Race = { Copies = 2 }, Check = check, Reset = reset })
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("TestkitFuzzRace.Buy failed (Race) on case 1 of 200, seed 1")
		expect(tostring(err)).toContain("2 copies at once: 2 ran; 2 handlers suspended at once")
		expect(tostring(err)).toContain("ready to paste")
	end)

	it("gives the same report for the same seed", function()
		local function run(seed)
			local g = game(2)
			g.Sim.Server.Buy.Handle(grantThenCharge(g))
			return SignetTest.Fuzz(g.Sim, "Buy", options(g, { Copies = 3, Leave = "MidHandler" }, { Seed = seed }))
		end
		local a, b = run(7), run(7)
		expect(a.Failure).never.toBeNil()
		expect(a).toEqual(b)
		expect(a.Seed).toBe(7)
	end)

	it("sends the copies the honest client's limiter refuses directly, inside the server's limits", function()
		local g = game()
		local sim = g.Sim
		local claims = 0
		sim.Server.Claim.On(function()
			claims += 1
		end)
		local report = SignetTest.Fuzz(sim, "Claim", {
			Cases = 5,
			Race = { Copies = 16 },
			Check = function(case)
				return #case.Race.Copies == 6
			end,
			Raise = false,
		})
		expect(report.Failure).toBeNil()
		-- The server allows the Economy burst of 4 plus 1 s at 2/s, giving 6 copies.
		expect(report.Copies).toBe(6)
		expect(claims).toBe(30)
		expect(#sim.Violations(sim.Players[1])).toBe(0)
		local seen
		SignetTest.Fuzz(sim, "Claim", {
			Cases = 1,
			Race = { Copies = 6 },
			Check = function(case)
				seen = case.Race
			end,
		})
		expect(outcomes(seen)).toBe("Face:Ran Face:Ran Face:Ran Face:Ran Direct:Ran Direct:Ran")
		-- Tuple members can race too. Copies beyond the client's mirror go through
		-- sim.ForgeCall for calls.
		local paid, tips = 0, 0
		sim.Server.Pay.Handle(function(_player, a, b)
			paid += 1
			return a + b
		end)
		sim.Server.Tip.On(function()
			tips += 1
		end)
		local pay = SignetTest.Fuzz(sim, "Pay", {
			Cases = 3,
			Race = { Copies = 6 },
			Check = function(case)
				seen = case.Race
				return case.Result.Ok and case.Result.Value == case.Value[1] + case.Value[2]
			end,
			Raise = false,
		})
		expect(pay.Failure).toBeNil()
		expect(pay.Copies).toBe(6)
		expect(paid).toBe(18)
		expect(outcomes(seen)).toBe("Face:Ran Face:Ran Face:Ran Face:Ran Direct:Ran Direct:Ran")
		expect(SignetTest.Fuzz(sim, "Tip", { Cases = 3, Race = { Copies = 3 }, Raise = false }).Failure).toBeNil()
		expect(tips).toBe(9)
		-- The call's InFlight limit caps the number of copies.
		sim.Server.Solo.Handle(atomic(g))
		expect(SignetTest.Fuzz(sim, "Solo", options(g, { Copies = 4, Leave = "MidHandler" }, { Cases = 3 })).Copies).toBe(
			1
		)
		expect(#sim.Violations(sim.Players[1])).toBe(0)
	end)

	it("refuses misuse with a clear message", function()
		local g = game()
		local sim = g.Sim
		sim.Server.Buy.Handle(atomic(g))
		local function fails(race, pattern, extra)
			local o = { Race = race }
			for key, value in extra or {} do
				o[key] = value
			end
			local ok, err = pcall(SignetTest.Fuzz, sim, "Buy", o)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain(pattern)
		end
		fails(5, "Race must be a table, got number")
		fails({ Copise = 2 }, "unknown Race option 'Copise' (valid: Copies, Leave, With)")
		fails({ Copies = 0 }, "Race.Copies must be a whole number in 1..16, got 0")
		fails({ Copies = 17 }, "Race.Copies must be a whole number in 1..16, got 17")
		fails({ Leave = "Now" }, 'Race.Leave must be "MidHandler", got Now')
		fails({ With = { 5 } }, "Race.With must list member paths")
		fails(
			{ With = { "Transfer", "Transfer" } },
			'Race.With lists "Transfer" twice; each member is sent once per case'
		)
		fails({ With = { Transfer = { { amount = 1 } } } }, "Race.With values by path replay a Cases list")
		fails(
			{ With = { Transfer = {} } },
			'Race.With["Transfer"] must list one value per case (1)',
			{ Cases = { { item = 1 } } }
		)
		fails({ Copies = 1 }, "Race with Copies = 1 needs With or Leave")
		fails({ With = { "Nope" } }, "Race.With: no member 'Nope' in this sim")
		fails({ With = { "Notice" } }, "Race.With: TestkitFuzzRace.Notice is a ToClient")
	end)
end)
