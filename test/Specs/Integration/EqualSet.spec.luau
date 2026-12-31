--!nonstrict
-- Setting a plain Value to the value it already has sends nothing and calls no
-- observer.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local Harness = require(script.Parent.Harness)

local it, expect = JestGlobals.it, JestGlobals.expect
local t = Net.T

local during: (() -> ())? = nil
local Bundle = Net.Define("EqualSet", {
	Leaderboard = Net.Value(t.Array(t.Struct({ userId = t.UserId, cash = t.U32 }), 10)),
	Round = Net.Value({ phase = t.Enum("lobby", "play", "end"), endsAt = t.F64 }),
	Target = Net.Value(t.Optional(t.Instance.BasePart)),
	Mate = Net.Value(t.Optional(t.Player)),
	Bonus = Net.Value(t.U8),
	Wrapped = Net.Value(
		t.Wrap(t.U8, function(v)
			local fn = during
			during = nil
			if fn ~= nil then
				fn()
			end
			return v
		end, function(v)
			return v
		end),
		{ Default = 0 }
	),
	Stamp = Net.Value({ at = t.Timestamp }),
})

local function board(first)
	local rows = {}
	for i = 1, 10 do
		rows[i] = { userId = 1000 + i, cash = i * 100 }
	end
	rows[1].cash = first
	return rows
end

it("a leaderboard set every second costs bytes only when it changed", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 4 })
	local alice = sim.Players[1]
	local calls = 0
	sim.As(alice).Leaderboard.Observe(function()
		calls += 1
	end)
	local function bytes(name)
		return sim.Stats().Definitions["EqualSet." .. name].BytesOut
	end
	sim.Server.Leaderboard.Set(board(100))
	sim.Step(3)
	local first = bytes("Leaderboard")
	for _ = 1, 10 do
		sim.Server.Leaderboard.Set(board(100)) -- fresh table with identical content
		sim.Run(1)
	end
	expect(bytes("Leaderboard")).toBe(first)
	-- Observe calls once on registration and once for the change.
	expect(calls).toBe(2)
	sim.Server.Leaderboard.Set(board(101))
	sim.Step(3)
	expect(calls).toBe(3)
	expect(sim.As(alice).Leaderboard.Get()[1].cash).toBe(101)
	expect(sim.Server.Leaderboard.Get()[1].cash).toBe(101)
	sim.Destroy()
end)

it("an equal SetFor is quiet too; a different Instance with equal bytes is a change; a joiner still gets it", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 2 })
	local alice = sim.Players[1]
	local a, b = Instance.new("Part"), Instance.new("Part")
	a.Name, b.Name = "A", "B"
	a.Parent, b.Parent = workspace, workspace
	local seen = {}
	sim.As(alice).Target.Observe(function(part)
		table.insert(seen, if part then part.Name else "none")
	end)
	local bonus = 0
	sim.As(alice).Bonus.Observe(function()
		bonus += 1
	end)
	sim.Server.Target.Set(a)
	sim.Step(3)
	sim.Server.Target.Set(a)
	sim.Step(3)
	sim.Server.Target.Set(b)
	sim.Step(3)
	expect(seen).toEqual({ "none", "A", "B" })
	sim.Server.Bonus.SetFor(alice, 5)
	sim.Step(3)
	local before = sim.Stats().Definitions["EqualSet.Bonus"].BytesOut
	sim.Server.Bonus.SetFor(alice, 5)
	sim.Step(3)
	expect(sim.Stats().Definitions["EqualSet.Bonus"].BytesOut).toBe(before)
	expect(bonus).toBe(2)
	sim.Server.Round.Set({ phase = "play", endsAt = 9 })
	sim.Server.Round.Set({ phase = "play", endsAt = 9 })
	local carol = sim.AddPlayer({})
	sim.Run(1)
	expect(sim.As(carol).Round.Get()).toEqual({ phase = "play", endsAt = 9 })
	expect(sim.As(carol).Target.Get()).toBe(b)
	sim.Destroy()
end)

it("an equal SetFor holds although its converter cleared the override it was compared with", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 1 })
	local alice = sim.Players[1]
	sim.Server.Wrapped.SetFor(alice, 14)
	sim.Step(3)
	during = function()
		sim.Server.Wrapped.ClearFor(alice)
	end
	sim.Server.Wrapped.SetFor(alice, 14)
	sim.Step(3)
	expect(sim.Server.Wrapped.GetFor(alice)).toBe(14)
	expect(sim.As(alice).Wrapped.Get()).toBe(14)
	sim.Destroy()
end)

it("an equal SetFor keeps no hold of the Instance it was given", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 2 })
	local bob = sim.Players[2]
	for _ = 1, 2 do
		sim.Server.Mate.SetFor(bob, bob)
		sim.Step(2)
	end
	sim.RemovePlayer(bob)
	sim.Run(31)
	expect(Harness.Leaks(Harness.Server(sim).Values, bob)).toEqual({})
	sim.Destroy()
end)

it("a timestamp whose bytes came round is a later time, not an equal one", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 2 })
	-- Alice and Bob let us compare a private value with the shared one.
	local alice, bob = sim.Players[1], sim.Players[2]
	sim.Server.Stamp.Set({ at = 1 })
	sim.Server.Stamp.SetFor(alice, { at = 1 })
	sim.Step(3)
	-- The wire stores milliseconds modulo 2^24, so this is one full cycle in seconds.
	local cycle = 2 ^ 24 / 1000
	for _, rt in { Harness.Server(sim), Harness.Client(sim, alice), Harness.Client(sim, bob) } do
		local before = rt.Clock.ServerTime
		rt.Clock.ServerTime = function()
			return before() + cycle
		end
		rt.ServerTimeNow += cycle
	end
	expect(sim.As(bob).Stamp.Get().at).toBeCloseTo(1, 2)
	sim.Server.Stamp.Set({ at = 1 + cycle })
	sim.Server.Stamp.SetFor(alice, { at = 1 + cycle })
	sim.Step(3)
	expect(sim.As(bob).Stamp.Get().at).toBeCloseTo(1 + cycle, 2)
	expect(sim.As(alice).Stamp.Get().at).toBeCloseTo(1 + cycle, 2)
	sim.Destroy()
end)
