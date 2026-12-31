--!nonstrict
-- A client sees the latest value available to it through its grants and overrides.
-- Several changes before one flush can reach the client as a single update.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationValues", {
	Round = Net.Value(t.U16),
	Phase = Net.Value(t.Enum("Lobby", "Playing", "Ended"), { Default = "Lobby" }),
	Coins = Net.Value(t.U32, { Default = 10 }),
	Board = Net.Value({ leader = t.Optional(t.String(16)), scores = t.Array(t.U16, 8) }),
	Spot = Net.Value(t.Optional(t.Instance.BasePart)),
	Note = Net.ToClient(t.U8),
})

local Private = Net.Define("IntegrationValuesPrivate", {
	Secret = Net.Value(t.U16, { Default = 1 }),
}, { Audience = "Granted" })

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("values of a Granted define", function()
	it("installs the current value only for players granted the define, when they are granted", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2, Defines = { Private } })
		local alice, bob = sim.Players[1], sim.Players[2]
		local record = Harness.Internal.BundleRecord(Private)
		local server = Harness.Internal.Faces.Build(Harness.Server(sim), record, "Server")
		local function face(player)
			return Harness.Internal.Faces.Build(Harness.Client(sim, player), record, "Client")
		end
		server.Secret.Set(99)
		sim.Step(3)
		expect(face(alice).Secret.Get()).toBe(1)
		sim.ServerNet.Server.Grant(alice, "IntegrationValuesPrivate")
		sim.Step(4)
		expect(face(alice).Secret.Get()).toBe(99)
		expect(face(bob).Secret.Get()).toBe(1)
		server.Secret.Set(100)
		sim.Step(3)
		expect(face(alice).Secret.Get()).toBe(100)
		expect(face(bob).Secret.Get()).toBe(1)
		expect(#sim.Violations(bob)).toBe(0)
	end)
end)

local function observe(face)
	local seen = {}
	face.Observe(function(value)
		table.insert(seen, value)
	end)
	return seen
end

for _, mode in Harness.Modes do
	describe(`values in Mode {mode}`, function()
		it("starts at the Default or the zero value and follows Set", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local client = sim.As(alice)
			expect(client.Round.Get()).toBe(0)
			expect(client.Phase.Get()).toBe("Lobby")
			expect(client.Coins.Get()).toBe(10)
			local rounds = observe(client.Round)
			-- Observe immediately reports the current value.
			expect(rounds).toEqual({ 0 })
			sim.Server.Round.Set(3)
			sim.Server.Phase.Set("Playing")
			sim.Step(2)
			expect(client.Round.Get()).toBe(3)
			expect(client.Phase.Get()).toBe("Playing")
			expect(rounds).toEqual({ 0, 3 })
			expect(sim.Server.Round.Get()).toBe(3)
		end)

		it("coalesces many Sets between flushes into the last value", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local client = sim.As(sim.Players[1])
			local rounds = observe(client.Round)
			for i = 1, 40 do
				sim.Server.Round.Set(i)
			end
			sim.Step(2)
			expect(rounds).toEqual({ 0, 40 })
		end)

		it("applies player > group > everyone precedence, and ClearFor falls back", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 3 })
			local a, b, c = sim.Players[1], sim.Players[2], sim.Players[3]
			local team = sim.ServerNet.Group("IntegrationValuesTeam")
			team:Add(b)
			team:Add(c)
			sim.Server.Coins.Set(100)
			sim.Server.Coins.SetForGroup(team, 200)
			sim.Server.Coins.SetFor(c, 300)
			sim.Step(2)
			expect(sim.As(a).Coins.Get()).toBe(100)
			expect(sim.As(b).Coins.Get()).toBe(200)
			expect(sim.As(c).Coins.Get()).toBe(300)
			expect(sim.Server.Coins.GetFor(c)).toBe(300)
			sim.Server.Coins.ClearFor(c)
			sim.Step(2)
			expect(sim.As(c).Coins.Get()).toBe(200)
			sim.Server.Coins.ClearForGroup(team)
			sim.Step(2)
			expect(sim.As(b).Coins.Get()).toBe(100)
			expect(sim.As(c).Coins.Get()).toBe(100)
			-- Leaving the group must remove its override for that player.
			sim.Server.Coins.SetForGroup(team, 7)
			sim.Step(2)
			team:Remove(b)
			sim.Step(2)
			expect(sim.As(b).Coins.Get()).toBe(100)
			expect(sim.As(c).Coins.Get()).toBe(7)
		end)

		it("replicates struct values and Instance references", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local client = sim.As(sim.Players[1])
			local part = Instance.new("Part")
			part.Name = "ValueSpot"
			part.Parent = workspace
			sim.Server.Board.Set({ leader = "alice", scores = { 3, 2, 1 } })
			sim.Server.Spot.Set(part)
			sim.Step(2)
			expect(client.Board.Get()).toEqual({ leader = "alice", scores = { 3, 2, 1 } })
			expect(client.Spot.Get()).toBe(part)
			sim.Server.Spot.Set(nil)
			sim.Step(2)
			expect(client.Spot.Get()).toBeNil()
		end)

		it("valuejoin: 40 Sets before join install the last value before queued events and OnReady", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
			for i = 1, 40 do
				sim.Server.Round.Set(i)
			end
			local alice = sim.AddPlayer({ LoadDelay = 0.2 })
			sim.Step(2)
			sim.Server.Note.Fire(alice, 1)
			local client = sim.As(alice)
			local order = {}
			client.Round.Observe(function(value)
				table.insert(order, "round" .. value)
			end)
			client.Note.On(function(v)
				table.insert(order, "note" .. v)
			end)
			sim.ClientNet(alice).Client.OnReady(function()
				table.insert(order, "ready")
			end)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")
			sim.Step(2)
			expect(order).toEqual({ "round0", "round40", "note1", "ready" })
		end)

		it("installs the current value for a player who joins later, and Observe sees it", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			sim.Server.Phase.Set("Ended")
			sim.Server.Coins.Set(55)
			sim.Step(2)
			local bob = sim.AddPlayer()
			sim.Step(2)
			expect(sim.As(bob).Phase.Get()).toBe("Ended")
			expect(sim.As(bob).Coins.Get()).toBe(55)
		end)

		it("raises the schema error on an invalid Set and keeps the previous value", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			sim.Server.Round.Set(5)
			expect(function()
				sim.Server.Round.Set(70000)
			end).toThrow("IntegrationValues.Round.Set")
			sim.Step(2)
			expect(sim.As(sim.Players[1]).Round.Get()).toBe(5)
			expect(sim.Server.Round.Get()).toBe(5)
		end)
	end)
end
