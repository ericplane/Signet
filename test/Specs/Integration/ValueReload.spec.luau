--!nonstrict
-- A Studio reload that removes a Value from a define unregisters it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("Value removed by a reload", function()
	it("unregisters a removed Value when a Studio reload changes the schema", function()
		local function define(withValue)
			return Net.Define("ValueReload", {
				Gold = if withValue then Net.Value(t.U8, { Default = 1 }) else Net.ToClient(t.U8),
				Keep = Net.ToClient(t.U8),
			})
		end
		local orig = define(true)
		local sim = track.Loopback(orig, { Mode = "Off" })
		local rt = Harness.Server(sim)
		sim.Server.Gold.Set(19)
		expect(rt.Values.PendingN).toBe(1)
		Harness.Internal.Runtime.Register(rt, Harness.Internal.BundleRecord(define(false)))
		expect({ #rt.Values.Members, rt.Values.PendingN }).toEqual({ 0, 0 })
	end)

	it("lets go of what it held, also on a server without players", function()
		local function define(withValue)
			return Net.Define("ValueReloadGone", {
				Text = if withValue then Net.Value(t.String(33000)) else Net.ToClient(t.U8),
			})
		end
		local sim = track.Loopback(define(true), { Players = 1, Mode = "Off" })
		local rt, player = Harness.Server(sim), sim.Players[1]
		sim.Server.Text.Set(string.rep("a", 32000))
		sim.Step(4)
		expect(#sim.As(player).Text.Get()).toBe(32000)
		sim.RemovePlayer(player)
		Harness.Internal.Runtime.Register(rt, Harness.Internal.BundleRecord(define(false)))
		expect({ #rt.Values.Members, #rt.Values.Order }).toEqual({ 0, 0 })
	end)
end)

for _, delta in { false, true } do
	it(`a reload writes one player's and a group's values in the new layout (Delta = {delta})`, function()
		local function define(codec)
			return Net.Define("ValueReloadOwn", {
				Gold = Net.Value({ n = codec }, { Default = { n = 1 }, Delta = delta }),
			})
		end
		local sim = track.Loopback(define(t.U16), { Mode = "Off", Players = 0, Manual = true })
		local players = {}
		for i = 1, 5 do
			players[i] = sim.AddPlayer({ LoadDelay = 0.1 })
		end
		local few, many = sim.ServerNet.Group("ValueReloadFew"), sim.ServerNet.Group("ValueReloadMany")
		few:Add(players[3])
		many:Add(players[4])
		sim.Server.Gold.Set({ n = 2 })
		sim.Server.Gold.SetFor(players[1], { n = 3 })
		sim.Server.Gold.SetFor(players[2], { n = 3000 })
		sim.Server.Gold.SetForGroup(few, { n = 4 })
		sim.Server.Gold.SetForGroup(many, { n = 4000 })
		-- Values above 255 do not fit the new layout, so those two follow everyone's.
		local newer = Harness.Internal.BundleRecord(define(t.U8))
		local register = Harness.Internal.Runtime.Register
		register(Harness.Server(sim), newer)
		local got = {}
		for i, player in players do
			local client = Harness.Client(sim, player)
			register(client, newer)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, player)
			end, 600, "a handshake")
			sim.Step(3)
			got[i] = Harness.Internal.Faces.Build(client, newer, "Client").Gold.Get().n
			expect(#sim.Violations(player)).toBe(0)
		end
		expect(got).toEqual({ 3, 2, 4, 2, 2 })
	end)
end

it("a reload that makes the payload a timestamp ends the equal Set's shortcut", function()
	local function define(node)
		return Net.Define("TimedReload", { At = Net.Value(node, { Default = 0 }) })
	end
	local sim = track.Loopback(define(t.U24), { Mode = "Off" })
	local function sent()
		return sim.Stats().Definitions["TimedReload.At"].Sent
	end
	sim.Server.At.Set(1)
	local first = sent()
	sim.Server.At.Set(1)
	expect(sent()).toBe(first)
	Harness.Internal.Runtime.Register(Harness.Server(sim), Harness.Internal.BundleRecord(define(t.Timestamp)))
	local before = sent()
	sim.Server.At.Set(1)
	expect(sent()).toBe(before + 1)
end)
