--!nonstrict
-- Debug taps share a hook while subscribed and render captured values as plain data.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Hook = require(Signet.Debug.Hook)
local Why = require(Signet.Debug.Why)
local Const = require(Signet.Core.Const)
local Stats = require(Signet.Features.Stats)
local Log = require(Signet.Features.Log)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach

beforeEach(function()
	Log.Reset()
end)

afterEach(function()
	Log.Reset()
	TestHost.SetEcho(true)
end)

describe("Debug/Hook taps", function()
	it("installs a multiplexer only while subscribers exist", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		expect(Hook.Tap(rt)).toBeNil()
		local seen = {}
		local first = Hook.Subscribe(rt, function(dir, _player, member, lane, bytes, value)
			table.insert(seen, { "first", dir, member.FullName, lane, bytes, value })
		end)
		local second = Hook.Subscribe(rt, function()
			error("broken subscriber")
		end)
		local third = Hook.Subscribe(rt, function(_, _, _, _, _, value)
			table.insert(seen, { "third", value })
		end)
		TestHost.SetEcho(false)
		rt.Debug.Tap("In", nil, ms, "R", 9, 42)
		expect(seen).toEqual({ { "first", "In", "Fake.Hit", "R", 9, 42 }, { "third", 42 } })
		first()
		second()
		third()
		third()
		expect(rt.Debug.Tap).toBeNil()
	end)

	it("renders values as plain data", function()
		local folder = Instance.new("Folder")
		folder.Name = "Thing"
		local cyclic = { name = "loop" }
		cyclic.self = cyclic
		local rendered = Hook.Render({ part = folder, list = { 1, 2 }, at = Vector3.new(1, 2, 3), fn = print })
		expect(rendered.part).toBe("Folder:Thing")
		expect(rendered.list).toEqual({ 1, 2 })
		expect(type(rendered.at)).toBe("string")
		expect(type(rendered.fn)).toBe("string")
		expect(Hook.Render(cyclic).self).toBe("<cycle>")
	end)

	it("matches FullName globs", function()
		local combat = Hook.Glob("Combat.*")
		expect(combat("Combat.Hit")).toBe(true)
		expect(combat("Combat.Ability.Cast")).toBe(true)
		expect(combat("CombatHit")).toBe(false)
		expect(Hook.Glob("*.Hit")("Game.Hit")).toBe(true)
		expect(Hook.Glob("Shop.Bu?")("Shop.Buy")).toBe(true)
		expect(Hook.Glob("Shop.Buy")("Shop.Buyer")).toBe(false)
	end)
end)

describe("Debug/Why", function()
	it("has a hint for every drop reason", function()
		for _, reason in Const.Drop do
			expect(Why.Hints[reason]).never.toBeNil()
		end
	end)

	it("reports the last drops grouped by reason, newest first, with the rate in the hint", function()
		local rt = Fakes.Runtime({ Studio = true })
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		local untaken = "\n  nothing on this server takes it yet: it waits for On, Once, Wait or Net.Iter"
		expect(Why.Report(rt, "Fake.Hit")).toBe("Signet: Fake.Hit: no drops recorded" .. untaken)
		table.insert(ms.Listeners, {})
		expect(Why.Report(rt, "Fake.Hit")).toBe("Signet: Fake.Hit: no drops recorded")
		Stats.Drop(rt, ms, Const.Drop.RateLocal, Fakes.Player(4))
		Stats.Drop(rt, ms, Const.Drop.RateLocal)
		Stats.Drop(rt, ms, Const.Drop.Guard)
		local lines = string.split(Why.Report(rt, "Fake.Hit"), "\n")
		expect(lines[1]).toBe("Signet: Fake.Hit: the last 3 drops")
		expect(lines[2]).toContain("  Guard x1, last 0.0 s ago: a Guard returned false")
		expect(lines[3]).toBe(
			"  RateLocal x2 (players 4), last 0.0 s ago: fired faster than its RateLimit (10/s, burst 20): raise RateLimit or fire less often"
		)
		expect(Why.Report(rt, "Fake.Hti")).toBe(
			"Signet: Net.Debug.Why: no definition 'Fake.Hti' on this runtime (known: Fake.Hit)"
		)
		expect(Why.Report(Fakes.Runtime(), "Fake.Hit")).toBe(
			"Signet: Net.Debug.Why: no definition 'Fake.Hit' on this runtime (known: none: ask while the game runs)"
		)
	end)

	it("traces nothing outside Studio", function()
		local rt = Fakes.Runtime({ Studio = false })
		expect(Why.Trace(rt, "*").Connected).toBe(false)
		expect(rt.Debug.Tap).toBeNil()
	end)

	it("traces through the tap until disconnected", function()
		local rt = Fakes.Runtime({ Studio = true })
		local _, hit = Fakes.Member(rt, { Path = "Hit" })
		local _, move = Fakes.Member(rt, { Path = "Move" })
		expect(Why.TraceLine(rt, "In", Fakes.Player(2), hit, "R", 3, { damage = 5 })).toBe(
			"Signet trace: In Fake.Hit <- Player2 [R, 3 B]: { damage = 5 }"
		)
		expect(Why.TraceLine(rt, "Out", nil, move, "U", 2)).toBe("Signet trace: Out Fake.Move [U, 2 B]: (no data)")
		local connection = Why.Trace(rt, "Fake.H*")
		expect(rt.Debug.Tap).never.toBeNil()
		TestHost.SetEcho(false)
		rt.Debug.Tap("In", nil, move, "U", 3, 1)
		connection:Disconnect()
		expect(connection.Connected).toBe(false)
		expect(rt.Debug.Tap).toBeNil()
	end)
end)
