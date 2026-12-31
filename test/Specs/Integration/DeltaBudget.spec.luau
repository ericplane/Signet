--!nonstrict
-- A late joiner needs the whole Delta value in one image. Even when it grows one change
-- at a time, its custom codec data must fit the frame's generic budget.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Delta = require(Signet.Codec.Delta)
local Writer = require(Signet.Codec.Writer)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

-- Each wire byte costs 65 bytes of budget, so 4,032 values fit.
local function byte(id: string)
	return t.Custom({
		Id = id,
		MinSize = 1,
		MaxSize = 1,
		Write = function(b, c, v)
			buffer.writeu8(b, c, v)
			return 1
		end,
		Read = function(b, c)
			return buffer.readu8(b, c), 1
		end,
	})
end

local A = byte("DeltaBudgetA")
local Bundle = Net.Define("IntegrationDeltaBudget", {
	List = Net.Value(t.Array(A, 5000), { Delta = true, OnInvalid = "Error" }),
	Parts = Net.Value(t.Map(t.U16, t.Struct({ turn = A, hp = t.U8 }), 5000), { Delta = true, OnInvalid = "Error" }),
	Flat = Net.Value(t.Map(t.U16, A, 5000), { Delta = true, OnInvalid = "Error" }),
	Quiet = Net.Value(t.Array(A, 5000), { Delta = true, OnInvalid = "Drop" }),
	Nested = Net.Value(t.Map(t.U16, t.Struct({ turn = t.Optional(A) }), 5000), { Delta = true, OnInvalid = "Error" }),
	One = Net.Value(
		t.Struct({ turn = A, hp = t.U8 }),
		{ Delta = true, OnInvalid = "Error", Default = { turn = 0, hp = 0 } }
	),
})

local function joins(sim)
	local late = sim.AddPlayer()
	sim.Step(12)
	return sim.As(late)
end

describe("Delta values with custom data", function()
	it("refuse a list that grew past the ceiling step by step", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 301 })
		local list = {}
		local function grow(n: number)
			for i = #list + 1, n do
				list[i] = i % 256
			end
			sim.Server.List.Set(list)
			sim.Step(2)
		end
		for step = 1, 8 do
			grow(500 * step)
		end
		expect(function()
			grow(4500)
		end).toThrow("IntegrationDeltaBudget.List.Set")
		expect(#sim.As(sim.Players[1]).List.Get()).toBe(4000)
		expect(#joins(sim).List.Get()).toBe(4000)
	end)

	it("refuse a map that grew past it patch by patch, and keep taking patches below it", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 302 })
		local alice = sim.Players[1]
		local map = {}
		local function patch(from: number, to: number, turn: number)
			local changes = {}
			for id = from, to do
				changes[id] = { turn = turn, hp = id % 200 }
			end
			sim.Server.Parts.Patch(changes)
			for id, v in changes do
				map[id] = v
			end
			sim.Step(2)
		end
		for step = 1, 8 do
			patch(500 * step - 499, 500 * step, step)
		end
		expect(function()
			patch(4001, 4500, 9)
		end).toThrow("IntegrationDeltaBudget.Parts.Patch")
		-- Replacing a row frees its previous charge. These 30 patches together carry
		-- nearly three times the ceiling.
		for round = 1, 30 do
			patch(100 * round, 100 * round + 399, 100 + round)
		end
		sim.Server.Parts.Set(map)
		sim.Step(2)
		expect(sim.As(alice).Parts.Get()).toEqual(map)
		expect(joins(sim).Parts.Get()).toEqual(map)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("near the ceiling a patch still reads the named keys only, and keeps the table it was given", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Seed = 305 })
		local rows = {}
		for id = 1, 4032 do -- maximum number of whole rows
			rows[id] = { turn = 1, hp = 1 }
		end
		sim.Server.Parts.Set(rows)
		sim.Step(3)
		local client = sim.As(sim.Players[1]).Parts
		-- The change waits for a Set or a Patch that names this row.
		rows[2].turn = 9
		for turn = 1, 3 do
			sim.Server.Parts.Patch({ [1] = { turn = turn, hp = 1 } })
		end
		sim.Server.Parts.Patch({ [5000] = { turn = 7, hp = 7 } }, { 3 })
		sim.Step(3)
		expect(client.Get()[1]).toEqual({ turn = 3, hp = 1 })
		expect(client.Get()[2]).toEqual({ turn = 1, hp = 1 })
		expect(client.Get()[3]).toBeNil()
		expect(client.Get()[5000]).toEqual({ turn = 7, hp = 7 })
		expect(sim.Server.Parts.Get()).toBe(rows)
		expect(function()
			sim.Server.Parts.Patch({ [5001] = { turn = 7, hp = 7 } })
		end).toThrow("IntegrationDeltaBudget.Parts.Patch")
		expect(sim.Server.Parts.Get()).toBe(rows)
	end)

	it("a patch over the ceiling is refused at once: nothing it did not name is sent", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Seed = 306 })
		local map = table.create(4032, 1)
		sim.Server.Flat.Set(map)
		sim.Step(4)
		-- The removal waits for a Set or a Patch that names this key.
		map[2] = nil
		expect(function()
			sim.Server.Flat.Patch({ [5000] = 7 })
		end).toThrow("IntegrationDeltaBudget.Flat.Patch: its t.Custom content needs 262145 B of the generic budget")
		sim.Step(3)
		local seen = sim.As(sim.Players[1]).Flat.Get()
		expect(seen[2]).toBe(1)
		expect(seen[5000]).toBeNil()
	end)

	it("a live server's log says why the value was dropped", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Seed = 309 })
		local logs = Harness.Logs()
		sim.Server.Quiet.Set(table.create(4033, 1))
		logs.Stop()
		local lines = logs.Find("SEND_INVALID")
		expect(#lines).toBe(1)
		expect(lines[1].Message).toContain("IntegrationDeltaBudget.Quiet.Set: its t.Custom content needs 262145 B")
		expect(sim.Server.Quiet.Get()).toEqual({})
	end)

	it("custom data inside another type counts too, however often it is replaced", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Seed = 307 })
		local map = {}
		local function patch(from: number, to: number, turn: number)
			local changes = {}
			for id = from, to do
				changes[id] = { turn = turn }
				map[id] = changes[id]
			end
			sim.Server.Nested.Patch(changes)
			sim.Step(2)
		end
		for step = 1, 40 do
			patch(100 * step - 99, 100 * step, step)
		end
		-- Together these patches carry nearly three times the ceiling.
		for round = 1, 30 do
			patch(100 * round, 100 * round + 399, 100 + round)
		end
		expect(joins(sim).Nested.Get()).toEqual(map)
		expect(function()
			patch(4001, 4100, 9)
		end).toThrow("IntegrationDeltaBudget.Nested.Patch")
	end)

	it("follow a lower Limits.MaxRelFrame: what no joiner could be sent is refused", function()
		-- A 1,024-byte frame allows 16,384 bytes of generic data.
		local limits = { MaxRelFrame = 1024 }
		local sim = track.Loopback(Bundle, { Mode = "Off", Seed = 308, Config = { Server = { Limits = limits } } })
		sim.Server.List.Set(table.create(252, 1))
		sim.Step(3)
		expect(function()
			sim.Server.List.Set(table.create(253, 1))
		end).toThrow("needs 16445 B of the generic budget, more than one frame may carry (16384 B)")
		expect(#sim.As(sim.Players[1]).List.Get()).toBe(252)
		expect(#joins(sim).List.Get()).toBe(252)
	end)

	it("give back what a shorter list no longer holds", function()
		local plan = Delta.Plan(t.Array(A, 5000), "IntegrationDeltaBudget")
		local image = Delta.Image(plan, table.create(3000, 7), Writer.NewStream())
		image = Delta.Image(plan, table.create(1000, 7), Writer.NewStream(), image)
		expect(image.Gen).toBe(1000 * 65)
		image = Delta.Image(plan, table.create(1010, 8), Writer.NewStream(), image)
		expect(image.Gen).toBe(1010 * 65)
	end)

	it("give back what a smaller map no longer holds, whichever stream the encode writes to", function()
		local plan = Delta.Plan(t.Map(t.U16, A, 5000), "IntegrationDeltaBudget")
		local s, map = Writer.NewStream(), table.create(1000, 7)
		local image = Delta.Image(plan, map, s)
		expect(image.Gen).toBe(1000 * 65)
		for id = 501, 1000 do
			map[id] = nil
		end
		map[1] = 8
		image = Delta.Image(plan, map, s, image)
		expect(image.Gen).toBe(500 * 65)
	end)

	it("take any number of changes of one struct", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Seed = 303 })
		for i = 1, 4200 do
			sim.Server.One.Set({ turn = i % 256, hp = i % 7 })
		end
		sim.Step(2)
		expect(sim.As(sim.Players[1]).One.Get()).toEqual({ turn = 4200 % 256, hp = 0 })
	end)

	it("charge a frame for what a record carries, so two heavy keyframes take two frames", function()
		local plan = Delta.Plan(t.Array(A, 5000), "IntegrationDeltaBudget")
		local list = table.create(2500, 7)
		local first = Delta.Image(plan, list, Writer.NewStream())
		expect(Delta.Encode(plan, nil, first).Gen).toBe(2500 * 65)
		list[10], list[20] = 8, 9
		local second = Delta.Image(plan, list, Writer.NewStream(), first)
		expect(second.Gen).toBe(2500 * 65)
		expect(Delta.Encode(plan, first, second).Gen).toBe(2 * 65)

		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 0, Seed = 304 })
		local map = {}
		for id = 1, 2500 do
			map[id] = { turn = id % 256, hp = 1 }
		end
		sim.Server.List.Set(list)
		sim.Server.Parts.Set(map)
		local late = joins(sim)
		expect(late.List.Get()).toEqual(list)
		expect(late.Parts.Get()).toEqual(map)
	end)
end)
