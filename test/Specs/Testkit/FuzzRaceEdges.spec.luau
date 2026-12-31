--!nonstrict
-- A race can lose a reply or a player while a call is in progress. These cases check
-- how Fuzz reports the failure and replays it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local Defs = Net.Define("TestkitFuzzRaceEdges", {
	Withdraw = Net.Call({ amount = t.Int(1, 100) }, t.Bool),
	SellCall = Net.Call({ n = t.U8 }, t.Bool),
	SlowSell = Net.Call({ n = t.U8 }, t.Bool, { Timeout = 2 }),
	Alpha = Net.ToServer({ n = t.U8 }),
	Zeta = Net.ToServer({ n = t.U8 }),
	Buy = Net.Call({ item = t.U8 }, t.Bool),
	Gift = Net.ToServer({ ticket = t.Ticket("Gift"), n = t.U8 }),
	Aim = Net.ToServer(t.U8, { Delivery = "Latest" }),
})

-- A busy machine can hold up a frame for longer than the default budget of 50 ms.
local PATIENT = { Server = { HandlerCpu = { PerSecond = 1, Burst = 1 } } }

local sims = {}
afterEach(function()
	for _, sim in sims do
		pcall(sim.Destroy)
	end
	table.clear(sims)
end)

local function newSim()
	local sim = SignetTest.Loopback(Defs, { Players = 1, Config = PATIENT })
	table.insert(sims, sim)
	return sim
end

local function outcomes(interleaving)
	local list = {}
	for _, copy in interleaving.Copies do
		table.insert(list, `{copy.Sent}:{copy.Outcome}`)
	end
	return table.concat(list, " ")
end

-- Withdraw stays pending while it waits for the DataStore.
local function pendingWithdraw(sim, state)
	sim.Server.Withdraw.Handle(function()
		state.Pending = true
		sim.Wait(0.2)
		state.Pending = false
		return true
	end)
end

-- Two overlapping purchases fail at the same assertion as item 0
-- alone when zeroFails is set.
local function overlapBuy(sim, state, zeroFails)
	sim.Server.Buy.Handle(function(_player, request)
		state.Active += 1
		local fine = state.Active == 1 and not (zeroFails and request.item == 0)
		if fine then
			sim.Wait(0.2)
		end
		state.Active -= 1
		assert(fine, "overlapping buy")
		return true
	end)
end

describe("SignetTest.Fuzz Race edges", function()
	it("fails the case when a With member that is a Call raises mid-handler", function()
		local sim = newSim()
		local state = { Pending = false, Sells = 0 }
		pendingWithdraw(sim, state)
		sim.Server.SellCall.Handle(function()
			state.Sells += 1
			assert(not state.Pending, "Sell ran during a pending withdrawal")
			return true
		end)
		local reset = function()
			state.Pending = false
		end
		local report = SignetTest.Fuzz(sim, "Withdraw", {
			Cases = 30,
			Race = { Copies = 1, With = { "SellCall" } },
			Reset = reset,
			Raise = false,
		})
		local failure = report.Failure
		expect(failure).never.toBeNil()
		expect(failure.Kind).toBe("Race")
		expect(failure.Cause).toBe("HandlerError")
		expect(failure.Message).toContain("Sell ran during a pending withdrawal")
		expect(failure.Case).toBe(1)
		expect(failure.Reproduced).toBe(true)
		expect(#failure.Race.With).toBe(1)
		expect(failure.Race.With[1].Path).toBe("TestkitFuzzRaceEdges.SellCall")
		expect(failure.Spec).toContain(`With = \{ SellCall = \{ \{ n = {failure.Race.With[1].Value.n} \} \} \}`)
		expect(SignetTest.Fuzz(sim, "Withdraw", { Cases = 20, Reset = reset, Raise = false }).Failure).toBeNil()
	end)

	it("counts a With call's handler that raises after its player left", function()
		local sim = newSim()
		local saved, sessions = {}, {}
		sim.OnPlayerAdded(function(player)
			sessions[player] = table.clone(saved[player.UserId] or { coins = 100 })
		end)
		sim.OnPlayerRemoving(function(player)
			saved[player.UserId] = sessions[player]
			sessions[player] = nil
		end)
		local function reset()
			table.clear(saved)
			for _, player in sim.Players do
				sessions[player] = { coins = 100 }
			end
		end
		reset()
		sim.Server.Withdraw.Handle(function()
			sim.Wait(0.2)
			return true
		end)
		sim.Server.SellCall.Handle(function(player)
			sim.Wait(0.4)
			sessions[player].coins += 1
			return true
		end)
		local report = SignetTest.Fuzz(sim, "Withdraw", {
			Race = { Copies = 1, With = { "SellCall" }, Leave = "MidHandler" },
			Reset = reset,
			Raise = false,
		})
		local failure = report.Failure
		expect(failure).never.toBeNil()
		expect(failure.Kind).toBe("Race")
		expect(failure.Cause).toBe("HandlerError")
		expect(failure.Message).toBe(
			"a Race.With TestkitFuzzRaceEdges.SellCall handler raised after its player left (the server counted the error; no reply reached anyone)"
		)
		expect(failure.Case).toBe(1)
		expect(failure.Race.Leave).never.toBeNil()
		expect(failure.Spec).toContain('Leave = "MidHandler"')
		expect(failure.Spec).toContain("With = { SellCall = {")
	end)

	it("reports a With call that never answers", function()
		local sim = newSim()
		local state = { Pending = false }
		pendingWithdraw(sim, state)
		sim.Server.SlowSell.Handle(function()
			sim.Wait(4) -- past its Timeout of 2 s
			return true
		end)
		local report = SignetTest.Fuzz(sim, "Withdraw", {
			Cases = 1,
			Race = { Copies = 1, With = { "SlowSell" } },
			Shrinks = 0,
			Raise = false,
		})
		local failure = report.Failure
		expect(failure).never.toBeNil()
		expect(failure.Kind).toBe("Race")
		expect(failure.Cause).toBe("Unanswered")
		expect(failure.Message).toBe(
			"the Race.With call TestkitFuzzRaceEdges.SlowSell timed out (its handler did not return)"
		)
	end)

	it("sends With members in path order, so a printed spec of two order-dependent members replays", function()
		local sim = newSim()
		local bank, flag = 100, false
		local order = {}
		local function reset()
			bank, flag = 100, false
		end
		local function check()
			return bank >= 0
		end
		sim.Server.Withdraw.Handle(function(_player, request)
			if bank < request.amount then
				return false
			end
			sim.Wait(0.2)
			bank -= request.amount
			return true
		end)
		sim.Server.Alpha.On(function()
			table.insert(order, "Alpha")
			flag = true
		end)
		sim.Server.Zeta.On(function()
			table.insert(order, "Zeta")
			if flag then
				bank -= 100
			end
		end)
		-- List Zeta first. The replay printed as a map sends Alpha first, so the
		-- original race must do the same.
		local report = SignetTest.Fuzz(sim, "Withdraw", {
			Race = { Copies = 1, With = { "Zeta", "Alpha" } },
			Reset = reset,
			Check = check,
			Raise = false,
		})
		local failure = report.Failure
		expect(failure).never.toBeNil()
		expect(failure.Kind).toBe("Race")
		expect(failure.Cause).toBe("Invariant")
		expect(failure.Case).toBe(1)
		expect(`{order[1]} {order[2]}`).toBe("Alpha Zeta")
		local withs = failure.Race.With
		expect(#withs).toBe(2)
		expect(withs[1].Path).toBe("TestkitFuzzRaceEdges.Alpha")
		expect(withs[2].Path).toBe("TestkitFuzzRaceEdges.Zeta")
		local alpha, zeta = withs[1].Value.n, withs[2].Value.n
		expect(failure.Spec).toContain(
			`Race = \{ Copies = 1, With = \{ Alpha = \{ \{ n = {alpha} \} \}, Zeta = \{ \{ n = {zeta} \} \} \} \},`
		)
		-- Replay the call as the generated spec prints it.
		table.clear(order)
		local player = sim.Players[1]
		local replay = SignetTest.Fuzz(sim, "Withdraw", {
			Cases = { failure.Shrunk },
			From = player,
			Race = { Copies = 1, With = { Alpha = { { n = alpha } }, Zeta = { { n = zeta } } } },
			Check = check,
			Reset = reset,
			Raise = false,
		})
		expect(replay.Failure).never.toBeNil()
		expect(replay.Failure.Kind).toBe("Race")
		expect(replay.Failure.Race).toEqual(failure.Race)
		-- The solo replay runs without Alpha and Zeta, so each appears only once.
		expect(order).toEqual({ "Alpha", "Zeta" })
	end)

	it("reports a value that fails alone too as a plain failure", function()
		local sim = newSim()
		sim.Server.Buy.Handle(function(_player, request)
			sim.Wait(0.2)
			assert(request.item ~= 0, "item zero")
			return true
		end)
		local report = SignetTest.Fuzz(sim, "Buy", { Race = { Copies = 2 }, Raise = false })
		local failure = report.Failure
		expect(failure.Kind).toBe("HandlerError")
		expect(failure.Cause).toBeNil()
		expect(failure.Race).toBeNil()
		expect(failure.Message).toContain("item zero")
		expect(failure.Case).toBe(1)
		expect(failure.Reproduced).toBe(true)
		expect(failure.Spec).toContain("failed (HandlerError) on case 1 of 200, seed 1; shrunk in")
		expect(failure.Spec).never.toContain("Race =")
		-- With Shrinks = 0 the solo replay already fails without any simplification.
		local quick = SignetTest.Fuzz(sim, "Buy", { Race = { Copies = 2 }, Shrinks = 0, Raise = false }).Failure
		expect(quick.Kind).toBe("HandlerError")
		expect(quick.Replays).toBe(1)
		expect(quick.Reproduced).toBe(true)
		expect(quick.Spec).toContain(
			"failed (HandlerError) on case 1 of 200, seed 1; it failed again when sent alone; not shrunk (Shrinks = 0)."
		)
	end)

	it("shrinks away the leave and With members a race does not need", function()
		local sim = newSim()
		local state = { Active = 0 }
		overlapBuy(sim, state, false)
		local zetas = 0
		sim.Server.Zeta.On(function()
			zetas += 1
		end)
		local report = SignetTest.Fuzz(sim, "Buy", {
			Race = { Copies = 2, With = { "Zeta" }, Leave = "MidHandler" },
			Reset = function()
				state.Active = 0
			end,
			Raise = false,
		})
		local failure = report.Failure
		expect(failure.Kind).toBe("Race")
		expect(failure.Cause).toBe("HandlerError")
		expect(failure.Message).toContain("overlapping buy")
		expect(failure.Case).toBe(1)
		expect(failure.Reproduced).toBe(true)
		expect(zetas > 0).toBe(true)
		expect(failure.Spec).toContain("Race = { Copies = 2 },")
		expect(failure.Race.Leave).toBeNil()
		expect(#failure.Race.With).toBe(0)
		expect(outcomes(failure.Race)).toBe("Face:Ran Face:Ran")
	end)

	it("keeps no smaller value that fails alone", function()
		local sim = newSim()
		local state = { Active = 0 }
		-- Item 0 alone fails at the same assertion.
		overlapBuy(sim, state, true)
		local reset = function()
			state.Active = 0
		end
		local report = SignetTest.Fuzz(sim, "Buy", { Race = { Copies = 2 }, Edge = 0, Reset = reset, Raise = false })
		local failure = report.Failure
		expect(failure.Kind).toBe("Race")
		expect(failure.Case).toBe(1)
		expect(failure.Value.item ~= 0).toBe(true)
		expect(failure.Shrunk).toEqual({ item = 1 })
		expect(SignetTest.Fuzz(sim, "Buy", { Cases = { { item = 1 } }, Reset = reset, Raise = false }).Failure).toBeNil()
		expect(SignetTest.Fuzz(sim, "Buy", { Cases = { { item = 0 } }, Reset = reset, Raise = false }).Failure).never.toBeNil()
	end)

	it("sends With members only while a handler is suspended", function()
		local sim = newSim()
		sim.Server.Buy.Handle(function()
			-- The handler never yields, so no other call can overlap it.
			return true
		end)
		local zetas = 0
		sim.Server.Zeta.On(function()
			zetas += 1
		end)
		local seen
		local report = SignetTest.Fuzz(sim, "Buy", {
			Cases = 3,
			Race = { Copies = 2, With = { "Zeta" } },
			Check = function(case)
				seen = case.Race
			end,
			Raise = false,
		})
		expect(report.Failure).toBeNil()
		expect(zetas).toBe(0)
		expect(#seen.With).toBe(0)
		expect(seen.Text).toBe("2 copies at once: 2 ran; no handler suspended")
	end)

	it("sends the With members before the leave and lets them arrive", function()
		local sim = newSim()
		local state = { Pending = false }
		pendingWithdraw(sim, state)
		local arrived = 0
		sim.Server.Zeta.On(function()
			arrived += 1
		end)
		local races = {}
		local report = SignetTest.Fuzz(sim, "Withdraw", {
			Cases = 3,
			Race = { Copies = 1, With = { "Zeta" }, Leave = "MidHandler" },
			Check = function(case)
				table.insert(races, case.Race)
			end,
			Raise = false,
		})
		expect(report.Failure).toBeNil()
		expect(arrived).toBe(3)
		expect(#races).toBe(3)
		expect(races[1].Leave).never.toBeNil()
		expect(races[2].Leave).toBeNil()
		expect(races[3].Leave).never.toBeNil()
		expect(races[1].With[1].Frame < races[1].Leave.Frame).toBe(true)
	end)

	it("reads refused event copies as Refused, and sends a Latest member's later copies directly", function()
		local sim = newSim()
		local gifts = 0
		sim.Server.Gift.On(function()
			gifts += 1
		end)
		local seen
		local gift = SignetTest.Fuzz(sim, "Gift", {
			Cases = 2,
			Race = { Copies = 3 },
			Check = function(case)
				seen = case.Race
			end,
			Raise = false,
		})
		expect(gift.Failure).toBeNil()
		expect(gifts).toBe(2)
		expect(outcomes(seen)).toBe("Face:Ran Face:Refused Face:Refused")
		expect(seen.Text).toBe("3 copies at once: 1 ran, 2 refused; no handler suspended")
		local aims = 0
		sim.Server.Aim.On(function()
			aims += 1
		end)
		local aim = SignetTest.Fuzz(sim, "Aim", {
			Cases = 2,
			Race = { Copies = 3 },
			Check = function(case)
				seen = case.Race
			end,
			Raise = false,
		})
		expect(aim.Failure).toBeNil()
		-- Direct sends bypass client coalescing so the server receives competing latest
		-- values within one frame.
		expect(outcomes(seen)).toBe("Face:Ran Direct:Refused Direct:Refused")
		expect(aims).toBe(2)
		-- Only reused tickets should produce violations. A double click can cause one,
		-- so the severity is Info.
		for _, violation in sim.Violations(sim.Players[1]) do
			expect(`{violation.Kind} {violation.Severity}`).toBe("TicketReused Info")
		end
	end)

	it("prints a race's own header when it is not shrunk", function()
		local sim = newSim()
		local coins = 100
		sim.Server.Buy.Handle(function()
			if coins < 60 then
				return false
			end
			sim.Wait(0.2)
			coins -= 60
			return true
		end)
		local report = SignetTest.Fuzz(sim, "Buy", {
			Race = { Copies = 2 },
			Shrinks = 0,
			Reset = function()
				coins = 100
			end,
			Check = function()
				return coins >= 0
			end,
			Raise = false,
		})
		local failure = report.Failure
		expect(failure.Kind).toBe("Race")
		expect(failure.Replays).toBe(1)
		expect(failure.Reproduced).toBe(false)
		expect(failure.Spec).toContain(
			"failed (Race) on case 1 of 200, seed 1; it passed when sent alone; not shrunk (Shrinks = 0).\n"
		)
		-- Without Reset the oversold stock stays gone and a replay can pass.
		local other = newSim()
		local stock, grants = 1, 0
		other.Server.Buy.Handle(function()
			if stock < 1 then
				return false
			end
			other.Wait(0.2)
			stock -= 1
			grants += 1
			return true
		end)
		local stale = SignetTest.Fuzz(other, "Buy", {
			Race = { Copies = 2 },
			Check = function()
				local fine = grants <= 1
				grants = 0
				return fine
			end,
			Raise = false,
		}).Failure
		expect(stale.Kind).toBe("Race")
		expect(stale.Replays).toBe(2)
		expect(stale.Reproduced).toBe(false)
		expect(stale.Spec).toContain(
			"failed (Race) on case 1 of 200, seed 1; it passed when sent alone and its race did not fail again when replayed (it depends on earlier cases: pass Reset), so it was not shrunk.\n"
		)
	end)

	it("waits for the server's threads parked on a sim timer only (MockNet.Parked)", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local client = MockNet.ClientSeams(net, MockNet.AddPlayer(net))
		MockNet.Spawn(net, function()
			client.Scheduler.Wait(0.5)
		end)
		expect(MockNet.Parked(net)).toBe(0)
		MockNet.Spawn(net, function()
			server.Scheduler.Wait(0.5)
		end)
		expect(MockNet.Parked(net)).toBe(1)
		MockNet.Run(net, 1)
		expect(MockNet.Parked(net)).toBe(0)
		MockNet.Destroy(net)
	end)

	it("disconnects the player hooks and refuses sim.Wait misuse", function()
		local sim = newSim()
		local added, removed = 0, 0
		local a = sim.OnPlayerAdded(function()
			added += 1
		end)
		local r = sim.OnPlayerRemoving(function()
			removed += 1
		end)
		sim.RemovePlayer(sim.AddPlayer())
		expect(added).toBe(1)
		expect(removed).toBe(1)
		expect(a.Connected).toBe(true)
		a:Disconnect()
		r.Destroy()
		expect(a.Connected).toBe(false)
		expect(r.Connected).toBe(false)
		sim.RemovePlayer(sim.AddPlayer())
		expect(added).toBe(1)
		expect(removed).toBe(1)
		local function fails(pattern, fn, ...)
			local ok, err = pcall(fn, ...)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain(pattern)
		end
		fails("sim.Wait: seconds must be a finite number >= 0, got -1", sim.Wait, -1)
		fails("sim.Wait: seconds must be a finite number >= 0, got inf", sim.Wait, math.huge)
		fails("sim.Wait: seconds must be a finite number >= 0, got soon", sim.Wait, "soon")
		fails("sim.OnPlayerAdded: expected a function, got number", sim.OnPlayerAdded, 5)
		fails("sim.OnPlayerRemoving: expected a function, got nil", sim.OnPlayerRemoving)
		fails("needs a sim thread", sim.Wait, 0.1)
		-- The wait ends on the first frame at or after 0.5 s of simulated time. Allow
		-- for rounding in the clock.
		local waited = sim.Await(function()
			return sim.Wait(0.5)
		end)
		expect(waited > 0.5 - 1e-9 and waited < 0.5 + 1 / 30).toBe(true)
	end)
end)
