--!nonstrict
-- The same promise on real faces: whichever Guard of an event or a call refuses it, the
-- others have used up nothing.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Harness = require(script.Parent.Parent.Integration.Harness)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local S = Support.new(Guards)
local expect = S.expect
local track = Harness.Tracker()
afterEach(function()
	track.Cleanup()
	S.Cleanup()
end)

local DEFINE = "GuardsGiveBack"
local LOOSE = { PerSecond = 100, Burst = 100 }
local PAYLOAD = { id = t.U8, n = t.U8, at = t.Vector3(), ok = t.Bool }
local Bundle = Net.Define(DEFINE, {
	Act = Net.ToServer(PAYLOAD, { RateLimit = LOOSE }),
	Other = Net.ToServer(PAYLOAD, { RateLimit = LOOSE }),
	ActArgs = Net.ToServerArgs(function(_id: number, _n: number, _at: Vector3, _ok: boolean) end)(
		t.U8,
		t.U8,
		t.Vector3(),
		t.Bool
	),
	Ask = Net.Call(PAYLOAD, t.Bool, { RateLimit = LOOSE, InFlight = 1 }),
})

local EAST, WEST = Vector3.new(11, 0, 0), Vector3.new(-11, 0, 0)

-- Getters that read a struct payload or the same values as separate arguments.
local function reader(field: string, index: number)
	return function(_, ...)
		local first = ...
		return if type(first) == "table" then first[field] else (select(index, ...))
	end
end
local idOf, amountOf, placeOf, okOf = reader("id", 1), reader("n", 2), reader("at", 3), reader("ok", 4)

-- Each guard with a first event that is refused later, one that passes only if the
-- first used up nothing, and one that proves the second was remembered.
local MEMORY = {
	{
		Name = "Cooldown",
		Make = function()
			return Guards.Cooldown(60)
		end,
		Events = { {}, {}, {} },
	},
	{
		Name = "MaxSpeed",
		Make = function()
			return Guards.MaxSpeed(placeOf, 10)
		end,
		Events = { { at = EAST }, { at = WEST }, { at = EAST } },
	},
	{
		Name = "Rate",
		Make = function()
			return Guards.Rate(1, 60)
		end,
		Events = { {}, {}, {} },
	},
	{
		Name = "Budget",
		Make = function()
			return Guards.Budget(amountOf, 0.01, { Burst = 10 })
		end,
		Events = { { n = 10 }, { n = 10 }, { n = 5 } },
	},
	{
		Name = "Unique",
		Make = function()
			return Guards.Unique(idOf, 60)
		end,
		Events = { { id = 7 }, { id = 7 }, { id = 7 } },
	},
	{
		Name = "Increasing",
		Make = function()
			return Guards.Increasing(amountOf)
		end,
		Events = { { n = 5 }, { n = 4 }, { n = 4 } },
	},
}

local function payload(event, ok: boolean)
	return { id = event.id or 1, n = event.n or 1, at = event.at or Vector3.zero, ok = ok }
end

local function simulation()
	TestHost.Pause()
	local sim = track.Loopback(Bundle)
	local alice = sim.Players[1]
	alice.Character = S.character(Vector3.zero)
	return sim, alice
end

-- Sends the three events of a guard, the first refused by `ok = false`, and returns
-- which of them the server accepted.
local send = {
	Act = function(sim, alice, events)
		local got = {}
		local count = 0
		sim.Server.Act.On(function()
			count += 1
		end)
		for i, event in events do
			local before = count
			sim.Forge(alice, "Act", payload(event, i > 1))
			sim.Step()
			got[i] = count > before
		end
		return got
	end,
	ActArgs = function(sim, alice, events)
		local got = {}
		local count = 0
		sim.Server.ActArgs.On(function()
			count += 1
		end)
		for i, event in events do
			local before, value = count, payload(event, i > 1)
			sim.Forge(alice, "ActArgs", value.id, value.n, value.at, value.ok)
			sim.Step()
			got[i] = count > before
		end
		return got
	end,
	Ask = function(sim, alice, events)
		local got = {}
		sim.Server.Ask.Handle(function()
			return true
		end)
		for i, event in events do
			local reply = sim.Await(function()
				return sim.As(alice).Ask.Try(payload(event, i > 1))
			end)
			got[i] = reply.Ok
			expect(reply.Ok or reply.Error == "Rejected").toBe(true)
		end
		return got
	end,
}

for _, face in { "Act", "ActArgs", "Ask" } do
	local label = ({ Act = "a struct face", ActArgs = "a tuple face", Ask = "a call" })[face]

	describe(`{label} with two Guards`, function()
		it("a refusal by the second gives back what the first took", function()
			for _, kind in MEMORY do
				local sim, alice = simulation()
				sim.Server[face].Guard(kind.Make())
				sim.Server[face].Guard(okOf)
				local got = send[face](sim, alice, kind.Events)
				expect({ kind.Name, got }).toEqual({ kind.Name, { false, true, false } })
			end
		end)

		it("a refusal by the first asks nothing of the second", function()
			for _, kind in MEMORY do
				local sim, alice = simulation()
				sim.Server[face].Guard(okOf)
				sim.Server[face].Guard(kind.Make())
				local got = send[face](sim, alice, kind.Events)
				expect({ kind.Name, got }).toEqual({ kind.Name, { false, true, false } })
			end
		end)

		it("gives back through a function around the guard, and through All", function()
			for _, wrap in
				{
					function(guard)
						return function(...)
							return guard(...)
						end
					end,
					function(guard)
						return Guards.All(Guards.Custom("Ready", guard), Guards.Range(idOf, 0, 255))
					end,
				}
			do
				for _, kind in MEMORY do
					local sim, alice = simulation()
					sim.Server[face].Guard(wrap(kind.Make()))
					sim.Server[face].Guard(okOf)
					expect({ kind.Name, send[face](sim, alice, kind.Events) }).toEqual({
						kind.Name,
						{ false, true, false },
					})
				end
			end
		end)

		it("gives back when the second raises or answers no boolean", function()
			for _, broken in
				{
					function(...)
						if not okOf(...) then
							error("no inventory")
						end
						return true
					end,
					function(...)
						return if okOf(...) then true else nil
					end,
				}
			do
				for _, kind in MEMORY do
					local sim, alice = simulation()
					sim.Server[face].Guard(kind.Make())
					sim.Server[face].Guard(broken)
					expect({ kind.Name, send[face](sim, alice, kind.Events) }).toEqual({
						kind.Name,
						{ false, true, false },
					})
				end
			end
		end)
	end)
end

describe("a function of the game that raises inside All on a face", function()
	it("drops the event and gives back", function()
		local sim, alice = simulation()
		sim.Server.Act.Guard(Guards.All(Guards.Cooldown(60), function(_, act)
			if not act.ok then
				error("no inventory")
			end
			return true
		end))
		expect(send.Act(sim, alice, { {}, {}, {} })).toEqual({ false, true, false })
	end)
end)

describe("one guard on two events", function()
	it("shares one cooldown between two struct events", function()
		local sim, alice = simulation()
		local shared = Guards.Cooldown(1)
		local got = {}
		for _, name in { "Act", "Other" } do
			sim.Server[name].Guard(shared)
			sim.Server[name].On(function()
				table.insert(got, name)
			end)
		end
		sim.Forge(alice, "Act", payload({}, true))
		sim.Step()
		sim.Forge(alice, "Other", payload({}, true))
		sim.Step()
		expect(got).toEqual({ "Act" })
		sim.Run(1)
		sim.Forge(alice, "Other", payload({}, true))
		sim.Step()
		expect(got).toEqual({ "Act", "Other" })
	end)
end)

describe("a call that is answered Busy", function()
	it("has not run its guards, so it cost the player nothing", function()
		local sim, alice = simulation()
		local asked = 0
		sim.Server.Ask.Guard(function()
			asked += 1
			return true
		end)
		sim.Server.Ask.Guard(Guards.Unique(idOf, 60))
		local release = false
		sim.Server.Ask.Handle(function()
			while not release do
				sim.Wait()
			end
			return true
		end)
		local function ask(id: number)
			return sim.Forge(alice, "Ask", payload({ id = id }, true))
		end
		local first = ask(1)
		sim.Step(3)
		local busy = ask(2)
		sim.Step(3)
		expect(first.Settled()).toBe(false)
		expect(busy.Result().Error).toBe("Busy")
		expect(asked).toBe(1)
		release = true
		sim.Step(5)
		expect(first.Result().Ok).toBe(true)
		local again = ask(2)
		sim.Step(5)
		expect(again.Result().Ok).toBe(true)
	end)
end)

describe("a rate and a budget on one call", function()
	it("a trade the budget refuses does not count for the rate", function()
		local sim, alice = simulation()
		sim.Server.Ask.Handle(function()
			return true
		end)
		sim.Server.Ask.Guard(
			Guards.All(Guards.Rate(2, 60, { Key = idOf }), Guards.Budget(amountOf, 10 / 60, { Burst = 10 }))
		)
		local function trade(id: number, n: number)
			return sim.Await(function()
				return sim.As(alice).Ask.Try(payload({ id = id, n = n }, true))
			end)
		end
		expect(trade(1, 8).Ok).toBe(true)
		expect(trade(2, 3).Error).toBe("Rejected")
		expect(trade(2, 2).Ok).toBe(true)
		-- 30 s refill 5 items. One trade of item 2 was accepted, so a second is left.
		sim.Run(30)
		expect(trade(2, 1).Ok).toBe(true)
		expect(trade(2, 1).Error).toBe("Rejected")
	end)
end)

describe("Teleported on a face", function()
	it("counts for the next claim although the simulation has its own clock", function()
		local sim, alice = simulation()
		sim.Server.Act.Guard(Guards.MaxSpeed(placeOf, 60))
		local got = 0
		sim.Server.Act.On(function()
			got += 1
		end)
		local function claim(place: number): boolean
			local before = got
			sim.Forge(alice, "Act", payload({ at = Vector3.new(place, 0, 0) }, true))
			sim.Step()
			return got > before
		end
		expect(claim(10)).toBe(true)
		Guards.Teleported(alice, Vector3.new(2000, 0, 0))
		expect(claim(12)).toBe(false)
		expect(claim(2050)).toBe(true)
	end)
end)

describe("the reason of a violation", function()
	local function reasons(sim, player)
		local out = {}
		for _, violation in sim.Violations(player) do
			if violation.Kind == "Guard" then
				table.insert(out, violation.Reason)
			end
		end
		return out
	end

	it("is the guard's text on a struct face, a tuple face and a call", function()
		for _, face in { "Act", "ActArgs", "Ask" } do
			local sim, alice = simulation()
			sim.Server[face].Guard(Guards.All(Guards.Cooldown(1), Guards.Range(amountOf, 0, 64)))
			send[face](sim, alice, { { n = 70 } })
			expect({ face, reasons(sim, alice) }).toEqual({ face, { "Range: 70 is not in 0 to 64" } })
		end
	end)

	it("is the text of the game's own guard", function()
		local sim, alice = simulation()
		sim.Server.Act.Guard(function()
			return false, "stunned"
		end)
		send.Act(sim, alice, { {} })
		expect(reasons(sim, alice)).toEqual({ "stunned" })
		expect(sim.ServerNet.Debug.Why(`{DEFINE}.Act`)).toContain("stunned")
	end)

	it("never reaches the client: a refused call answers only Rejected", function()
		local sim, alice = simulation()
		sim.Server.Ask.Handle(function()
			return true
		end)
		sim.Server.Ask.Guard(function()
			return false, "the secret rule"
		end)
		local reply = sim.Await(function()
			return sim.As(alice).Ask.Try(payload({}, true))
		end)
		expect(reply.Error).toBe("Rejected")
		for _, value in reply do
			expect(string.find(tostring(value), "secret", 1, true)).toBeNil()
		end
	end)
end)
