--!nonstrict
-- These sends check which listeners receive each record when a frame carries several
-- events or some players are still loading.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Values = require(ReplicatedStorage.Packages.Signet.Features.Values)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("NeverRunSends", {
	Count = Net.ToClient(t.U32),
	Tagged = Net.ToClient(
		t.Struct({ id = t.U16, pad = t.U32, part = t.Instance.Folder }),
		{ Delivery = "Latest", LatestKey = "id" }
	),
	Fresh = Net.ToClient(
		t.Struct({ id = t.U16, part = t.Instance.Folder }),
		{ Delivery = "Latest", LatestKey = "id", Refresh = 30 }
	),
	Crowd = Net.ToClient(t.Struct({ parts = t.Array(t.Instance.Folder, 8), text = t.String(4000) })),
	Hang = Net.Call(t.U8, t.U8, { Timeout = 1, CancelOnTimeout = true }),
})

local Secret = Net.Define("NeverRunSecret", { Code = Net.Value(t.U8) }, { Audience = "Granted" })

local ManyMembers = {}
for i = 1, 60 do
	ManyMembers[`E{i}`] = Net.ToClient(t.U16)
end
local Many = Net.Define("NeverRunMany", ManyMembers)

local function folders(count: number)
	local list = {}
	for i = 1, count do
		list[i] = Instance.new("Folder")
	end
	return list
end

describe("Sends nobody made", function()
	it("a list verb may be the very first thing a server does", function()
		for _, verb in { "FireList", "FireExcept", "FireFilter", "FireGroup" } do
			local sim = track.Loopback(Bundle, { Mode = "Off", Players = 2 })
			local p1, p2 = sim.Players[1], sim.Players[2]
			local seen = {}
			for i, p in { p1, p2 } do
				sim.As(p).Count.On(function(v)
					table.insert(seen, { i, v })
				end)
			end
			local group = nil
			if verb == "FireGroup" then
				group = sim.ServerNet.Group("First")
				group:Add(p2)
			end
			local first = if verb == "FireList"
				then { p2 }
				elseif verb == "FireExcept" then p1
				elseif verb == "FireGroup" then group
				else function(p)
					return p == p2
				end
			sim.Server.Count[verb](first, 7)
			sim.Run(2)
			expect(seen).toEqual({ { 2, 7 } })
		end
	end)

	it(
		"a client keeps 4,096 events of a member nobody listens to yet, says so once, and hands them on in order",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Off" })
			local p = sim.Players[1]
			local logs = Harness.Logs()
			sim.Run(1)
			for batch = 0, 8 do
				for i = 1, 500 do
					sim.Server.Count.Fire(p, batch * 500 + i)
				end
				sim.Run(0.5)
			end
			local seen, n = true, 0
			sim.As(p).Count.On(function(v)
				n += 1
				seen = seen and v == n
			end)
			sim.Run(0.5)
			expect({ n, seen }).toEqual({ 4096, true })
			sim.Server.Count.Fire(p, 4097)
			sim.Run(0.5)
			expect({ n, seen }).toEqual({ 4097, true })
			expect(#logs.Find("PRELISTENER_OVERFLOW")).toBe(1)
			logs.Stop()
		end
	)

	it("a frame's run of values with an Instance each arrives whole, however long the run", function()
		for _, count in { 2, 3, 4, 5, 9, 12, 20, 40 } do
			local sim = track.Loopback(Bundle, { Mode = "Off", Players = 2 })
			local parts = folders(count)
			local got = { {}, {} }
			for i, p in sim.Players do
				sim.As(p).Tagged.On(function(v)
					got[i][v.id] = v
				end)
			end
			sim.Run(1)
			local want = {}
			for i = 1, count do
				want[i] = { id = i, pad = i * 1000003, part = parts[i] }
				sim.Server.Tagged.FireAll(want[i])
			end
			sim.Run(0.5)
			expect(got[1]).toEqual(want)
			expect(got[2]).toEqual(want)
		end
	end)

	it("a repeated value with another Instance is another value to Refresh", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local p = sim.Players[1]
		local a, b = Instance.new("Folder"), Instance.new("Folder")
		local got = {}
		sim.As(p).Fresh.On(function(v)
			table.insert(got, v.part)
		end)
		sim.Run(1)
		for _, part in { a, a, a, b, b, a } do
			sim.Server.Fresh.Fire(p, { id = 1, part = part })
			sim.Run(0.2)
		end
		expect(got).toEqual({ a, b, a })
	end)

	it("a large broadcast with Instances reaches those who are ready once while others still load", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local first = sim.Players[1]
		local got = {}
		sim.As(first).Crowd.On(function(v)
			table.insert(got, v)
		end)
		sim.Run(1)
		local value = { parts = folders(3), text = string.rep("x", 3000) }
		local late = sim.AddPlayer()
		sim.As(late).Crowd.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.Crowd.FireAll(value)
		sim.Run(2)
		expect(got).toEqual({ value, value })
	end)

	it("broadcasts of sixty like events, next to each other in every order, each reach their own listener", function()
		-- Some frames put two-byte wire IDs with the same first byte side by side. The
		-- second byte decides which listener gets each record.
		local sim = track.Loopback(Many, { Mode = "Integrity" })
		local client, got, want = sim.As(sim.Players[1]), {}, {}
		for name in ManyMembers do
			got[name], want[name] = {}, {}
			client[name].On(function(v)
				table.insert(got[name], v)
			end)
		end
		sim.Run(0.5)
		local rng = Random.new(77)
		for round = 1, 60 do
			for i = 1, 60 do
				local name = `E{rng:NextInteger(1, 60)}`
				sim.Server[name].FireAll(round * 100 + i)
				table.insert(want[name], round * 100 + i)
			end
			sim.Step(2)
		end
		sim.Run(0.5)
		expect(got).toEqual(want)
	end)

	it("a value of a define the player was never granted leaves nothing waiting for them", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Defines = { Secret } })
		local p = sim.Players[1]
		local rt = Harness.Server(sim)
		sim.ServerOf(Secret).Code.Set(41)
		sim.Run(1)
		expect(Values.AnyDirty(rt)).toBe(false)
		sim.ServerOf(Secret).Code.Set(42)
		sim.Run(1)
		expect(Values.AnyDirty(rt)).toBe(false)
		sim.ServerNet.Server.Grant(p, "NeverRunSecret")
		sim.Run(1)
		expect(sim.AsOf(Secret, p).Code.Get()).toBe(42)
	end)

	it("a handler cut off by CancelOnTimeout gives its suspended thread's place back", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local p = sim.Players[1]
		local c = sim.As(p)
		local ran, ended = 0, 0
		sim.Server.Hang.Handle(function(_, v)
			ran += 1
			sim.Wait(20)
			ended += 1
			return v
		end)
		sim.Run(0.5)
		local results = {}
		for i = 1, 3 do
			sim.Spawn(function()
				results[i] = c.Hang.Try(i)
			end)
		end
		sim.Run(0.5)
		local ps = Harness.PlayerState(sim, p)
		expect({ ran, ps.SuspendedListeners }).toEqual({ 3, 3 })
		sim.Run(3)
		expect({ results[1].Error, results[2].Error, results[3].Error }).toEqual({ "Timeout", "Timeout", "Timeout" })
		expect({ ps.SuspendedListeners, ps.RpcInFlight, ps.Zombies }).toEqual({ 0, 0, 0 })
		sim.Run(20)
		expect(ended).toBe(0)
	end)
end)
