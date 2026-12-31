--!nonstrict
-- Abandoned encoders and closed hook coroutines must release only their own state. A
-- later send may already hold new resources.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Stream = require(Signet.Sched.Stream)
local Fanout = require(Signet.Sched.Fanout)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local hooks = {}
local function wrap(name, inner)
	return t.Wrap(inner, function(value)
		if hooks[name] then
			hooks[name]()
		end
		return value
	end, function(value)
		return value
	end)
end
local Bundle = Net.Define("EncodeOwnership", {
	Abandoned = Net.ToClient(wrap("Abandoned", t.Instance.BasePart)),
	Current = Net.ToClient(wrap("Current", t.Instance.BasePart)),
	Plain = Net.ToClient(t.U8),
	Yielding = Net.ToClient(wrap("Yielding", t.U8)),
})
local track = Harness.Tracker()
local parts = {}
afterEach(function()
	table.clear(hooks)
	for _, part in parts do
		part:Destroy()
	end
	table.clear(parts)
	track.Cleanup()
end)
local function part()
	local p = Instance.new("Part")
	p.Parent = workspace
	table.insert(parts, p)
	return p
end

it("an abandoned ref encoder resumed inside a new encode cannot change its refs or budgets", function()
	local sim = track.Loopback(Bundle, { Mode = "Integrity" })
	local alice = sim.Players[1]
	local stale, current = part(), part()
	local got = {}
	sim.As(alice).Current.On(function(value)
		table.insert(got, value)
	end)
	hooks.Abandoned = coroutine.yield
	local result
	local thread = sim.Spawn(function()
		result = table.pack(pcall(sim.Server.Abandoned.Fire, alice, stale))
	end)
	hooks.Abandoned = nil
	sim.Step(1)
	hooks.Current = function()
		coroutine.resume(thread)
	end
	sim.Server.Current.Fire(alice, current)
	local rel = Harness.Session(sim, alice).Rel
	expect(rel.RefCommitted).toBe(1)
	expect(rel.Refs[1]).toBe(current)
	expect(result[1]).toBe(false)
	sim.Step(3)
	expect(got).toEqual({ current })
	expect(Harness.Security(Harness.Client(sim, alice)).DecodeFailures.Structural).toBe(0)
end)

it("an abandoned fan-out resumed inside another cannot release the new send's recipients", function()
	local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
	local alice, bob = sim.Players[1], sim.Players[2]
	local stale, current = part(), part()
	local got = {}
	sim.As(bob).Current.On(function(value)
		table.insert(got, value)
	end)
	hooks.Abandoned = coroutine.yield
	local result
	local thread = sim.Spawn(function()
		result = table.pack(pcall(sim.Server.Abandoned.FireList, { alice }, stale))
	end)
	hooks.Abandoned = nil
	sim.Step(1)
	hooks.Current = function()
		coroutine.resume(thread)
	end
	sim.Server.Current.FireList({ bob }, current)
	expect(result[1]).toBe(false)
	sim.Step(3)
	expect(got).toEqual({ current })
	expect(Fanout.TargetDepth()).toBe(0)
end)

it("closing a yielding outbound hook returns its scratch and recipient leases every time", function()
	local sim = track.Loopback(Bundle, { Mode = "Integrity" })
	local alice = sim.Players[1]
	local got = {}
	sim.As(alice).Plain.On(function(value)
		table.insert(got, value)
	end)
	hooks.Yielding = coroutine.yield
	local mode = 0
	sim.ServerNet.Use({
		Name = "CancelNestedEncode",
		Outbound = function(context)
			if context.Event == "EncodeOwnership.Plain" then
				if mode == 0 then
					sim.Server.Yielding.Fire(alice, 9)
				elseif mode == 1 then
					sim.Server.Yielding.FireList({ alice }, 9)
				elseif mode == 2 then
					sim.Server.Yielding.FireFilter(function()
						return true
					end, 9)
				else
					sim.Server.Plain.FireFilter(function()
						coroutine.yield()
						return true
					end, 9)
				end
			end
		end,
	})
	for i = 1, 8 do
		mode = i % 4
		sim.Server.Plain.FireList({ alice }, i)
		expect(Stream.Depth()).toBe(0)
		expect(Stream.Encoding()).toBe(0)
		expect(Fanout.TargetDepth()).toBe(0)
	end
	sim.Step(3)
	expect(got).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8 })
end)
