--!nonstrict
-- Setting an equal value must leave observers and the network quiet for groups and
-- every form of Delta value.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Row = t.Struct({ kind = t.U16, count = t.F16, note = t.Optional(t.Struct({ text = t.String(20) })) })
local Bundle = Net.Define("EqualValues", {
	Score = Net.Value(t.Struct({ points = t.U16 })),
	Stamp = Net.Value({ at = t.Timestamp }),
	Bag = Net.Value(t.Map(t.U16, Row, 64), { Delta = true }),
	List = Net.Value(t.Array(Row, 64), { Delta = true }),
	One = Net.Value(Row, { Delta = true }),
	Plain = Net.Value(t.Map(t.U16, t.Struct({ kind = t.U16, count = t.F32 }), 64), { Delta = true }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function setup(players)
	local sim = track.Loopback(Bundle, { Players = players })
	local calls, frames = {}, 0
	for i, player in sim.Players do
		for _, name in { "Score", "Stamp", "Bag", "List", "One", "Plain" } do
			sim.As(player)[name].Observe(function()
				calls[`{name}{i}`] = (calls[`{name}{i}`] or 0) + 1
			end)
		end
	end
	local transport = Harness.Server(sim).Transport
	local fire = transport.FireClient
	transport.FireClient = function(...)
		frames += 1
		return fire(...)
	end
	-- Count observer calls per player for this member and the frames the action sends.
	local function during(name, act)
		sim.Step(5)
		table.clear(calls)
		frames = 0
		act()
		sim.Step(5)
		local list = {}
		for i in sim.Players do
			list[i] = calls[`{name}{i}`] or 0
		end
		return table.concat(list, " "), frames
	end
	return sim, during
end

local function shop(rows)
	local map = {}
	for i = 1, rows do
		map[i] = { kind = i * 37 % 1000, count = i % 9 }
	end
	return map
end

describe("a first override of a Delta value", function()
	-- Measure the bytes the action sends for Bag.
	local function cost(sim, act)
		local stats = Harness.Server(sim).Values.ByName["EqualValues.Bag"].Stats
		sim.Step(5)
		local before = stats.BytesOut
		act()
		sim.Step(5)
		return stats.BytesOut - before
	end

	local function agree(sim)
		for _, player in sim.Players do
			expect(sim.As(player).Bag.Get()).toEqual(sim.Server.Bag.GetFor(player))
			expect(#sim.Violations(player)).toBe(0)
		end
	end

	it("goes as the difference, and names the changed keys", function()
		local sim = setup(3)
		local a, b = sim.Players[1], sim.Players[2]
		sim.Server.Bag.Set(shop(60))
		sim.Step(5)
		local named
		sim.As(a).Bag.Observe(function(_, _, changed)
			named = table.clone(changed or {})
		end)
		expect(cost(sim, function()
			sim.Server.Bag.PatchFor(a, { [7] = { kind = 1, count = 1 }, [99] = { kind = 2, count = 2 } }, { 8 })
		end) < 40).toBe(true)
		table.sort(named)
		expect(named).toEqual({ 7, 8, 99 })
		agree(sim)
		-- Both patches land before the next flush.
		sim.Server.Bag.ClearFor(a)
		expect(cost(sim, function()
			local session, now = Harness.Session(sim, a), Harness.Server(sim).Clock.Now()
			session.Bucket.Tokens, session.Bucket.Last = -10000, now
			session.Reserve.Tokens, session.Reserve.Last = 0, now + 1
			sim.Server.Bag.PatchFor(a, { [7] = { kind = 1, count = 1 } })
			sim.Server.Bag.PatchFor(a, { [9] = { kind = 2, count = 2 } })
			sim.Step(120)
		end) < 40).toBe(true)
		agree(sim)
		-- Compare the cost of a changed copy for one player and for a group.
		local mine = shop(60)
		mine[3] = { kind = 5, count = 5 }
		expect(cost(sim, function()
			sim.Server.Bag.SetFor(b, mine)
		end) < 20).toBe(true)
		agree(sim)
		local red = sim.ServerNet.Group("Red")
		red:Add(sim.Players[3])
		expect(cost(sim, function()
			sim.Server.Bag.PatchForGroup(red, { [9] = { kind = 9, count = 1 } })
		end) < 20).toBe(true)
		agree(sim)
		-- Returning to the shared value needs the whole map.
		expect(cost(sim, function()
			sim.Server.Bag.ClearFor(a)
		end) > 100).toBe(true)
		agree(sim)
	end)

	it("is right for a player who is behind, and when everyone's value moves on in the same frame", function()
		local sim = setup(3)
		local a, b, c = sim.Players[1], sim.Players[2], sim.Players[3]
		sim.Server.Bag.Set(shop(60))
		sim.Step(5)
		local bag = sim.Server.Bag
		bag.Patch({ [1] = { kind = 11, count = 1 } })
		bag.PatchFor(a, { [2] = { kind = 12, count = 1 } })
		bag.PatchFor(a, { [4] = { kind = 14, count = 1 } })
		bag.Patch({ [3] = { kind = 13, count = 1 } }, { 60 })
		bag.PatchFor(b, { [5] = { kind = 15, count = 1 } })
		sim.Step(5)
		agree(sim)
		expect(sim.As(a).Bag.Get()[3].kind).toBe(shop(3)[3].kind)
		expect(sim.As(b).Bag.Get()[3].kind).toBe(13)
		-- With no room for a frame this player keeps the previous map while the shared
		-- value advances.
		local session, now = Harness.Session(sim, c), Harness.Server(sim).Clock.Now()
		session.Bucket.Tokens, session.Reserve.Tokens = -60000, 0
		session.Bucket.Last, session.Reserve.Last = now + 1, now + 1
		bag.Patch({ [20] = { kind = 21, count = 1 } })
		sim.Step(2)
		expect(sim.As(c).Bag.Get()[20].kind).toBe(shop(20)[20].kind) -- still behind
		bag.PatchFor(c, { [22] = { kind = 23, count = 1 } })
		sim.Step(300)
		expect(sim.As(c).Bag.Get()[20].kind).toBe(21)
		agree(sim)
		bag.ClearFor(c)
		-- The same group can include players holding different versions of the map.
		local red = sim.ServerNet.Group("Red")
		red:Add(b)
		red:Add(c)
		bag.ClearFor(b)
		bag.PatchForGroup(red, { [6] = { kind = 16, count = 1 } })
		sim.Step(5)
		agree(sim)
	end)

	it("equal to what the player sees is sent all the same", function()
		local sim, during = setup(2)
		for _, name in { "Bag", "List", "One" } do
			local value = if name == "One" then { kind = 1, count = 1 } else shop(20)
			sim.Server[name].Set(value)
			local calls = during(name, function()
				sim.Server[name].SetFor(sim.Players[1], table.clone(value))
			end)
			expect(calls).toBe("1 0")
		end
	end)

	it("of other content costs no more than the whole map", function()
		local sim = setup(1)
		local rng = Random.new(5)
		local function other(from)
			local map = {}
			for i = from, from + 29 do
				map[i] = { kind = rng:NextInteger(0, 65535), count = rng:NextInteger(0, 900) }
			end
			return map
		end
		local whole = cost(sim, function()
			sim.Server.Bag.Set(other(1))
		end)
		expect(cost(sim, function()
			sim.Server.Bag.SetFor(sim.Players[1], other(300))
		end) <= whole + 8).toBe(true)
		agree(sim)
	end)

	it("agrees with GetFor through random sets, patches, clears and group moves", function()
		local sim = setup(4)
		local rng = Random.new(1229)
		local groups = { sim.ServerNet.Group("Red"), sim.ServerNet.Group("Blue") }
		local bag = sim.Server.Bag
		bag.Set(shop(40))
		local function patch()
			return { [rng:NextInteger(1, 60)] = { kind = rng:NextInteger(0, 9), count = rng:NextInteger(0, 9) } }, {
				rng:NextInteger(1, 60),
			}
		end
		for _ = 1, 250 do
			local player, group = sim.Players[rng:NextInteger(1, 4)], groups[rng:NextInteger(1, 2)]
			local pick = rng:NextInteger(1, 10)
			if pick <= 2 then
				bag.Patch(patch())
			elseif pick <= 4 then
				bag.PatchFor(player, patch())
			elseif pick == 5 then
				bag.PatchForGroup(group, patch())
			elseif pick == 6 then
				bag.ClearFor(player)
			elseif pick == 7 then
				bag.ClearForGroup(group)
			elseif pick == 8 then
				if group:Has(player) then
					group:Remove(player)
				else
					group:Add(player)
				end
			elseif pick == 9 then
				local map = table.clone(bag.GetFor(player))
				map[rng:NextInteger(1, 60)] = { kind = 77, count = 1 }
				bag.SetFor(player, map)
			else
				sim.Step(1)
			end
			if rng:NextNumber() < 0.3 then
				sim.Step(3)
				agree(sim)
			end
		end
	end)
end)

describe("a group's equal value", function()
	it("sends nothing to those who see it", function()
		local sim, during = setup(3)
		local red = sim.ServerNet.Group("Red")
		red:Add(sim.Players[1])
		red:Add(sim.Players[2])
		local function set(points)
			return function()
				sim.Server.Score.SetForGroup(red, { points = points })
			end
		end
		expect({ during("Score", set(5)) }).toEqual({ "1 1 0", 2 })
		expect({ during("Score", set(5)) }).toEqual({ "0 0 0", 0 })
		expect({ during("Score", set(6)) }).toEqual({ "1 1 0", 2 })
		red:Add(sim.Players[3])
		sim.Step(3)
		expect(sim.As(sim.Players[3]).Score.Get().points).toBe(6)
	end)

	it("is the last written: a player of two groups sees it, and one with an override does not", function()
		local sim, during = setup(3)
		local red, blue = sim.ServerNet.Group("Red"), sim.ServerNet.Group("Blue")
		for _, player in sim.Players do
			red:Add(player)
		end
		blue:Add(sim.Players[1])
		blue:Add(sim.Players[2])
		sim.Server.Score.SetForGroup(red, { points = 1 })
		sim.Server.Score.SetForGroup(blue, { points = 2 })
		sim.Server.Score.SetFor(sim.Players[2], { points = 9 })
		sim.Step(3)
		local got = { during("Score", function()
			sim.Server.Score.SetForGroup(red, { points = 1 })
		end) }
		expect(got).toEqual({ "1 0 0", 1 })
		expect(sim.As(sim.Players[1]).Score.Get().points).toBe(1)
		expect(sim.Server.Score.GetFor(sim.Players[1]).points).toBe(1)
		expect(sim.As(sim.Players[2]).Score.Get().points).toBe(9)
	end)

	it("with a timestamp is always sent", function()
		local sim, during = setup(1)
		local red = sim.ServerNet.Group("Red")
		red:Add(sim.Players[1])
		local at = Harness.Server(sim).Clock.ServerTime()
		local function set()
			sim.Server.Stamp.SetForGroup(red, { at = at })
		end
		during("Stamp", set)
		expect(select(2, during("Stamp", set))).toBe(1)
	end)
end)

describe("an equal Delta value", function()
	local function rows(count)
		local out = {}
		for i = 1, 20 do
			out[i] = { kind = i, count = count, note = { text = `row {i}` } }
		end
		return out
	end
	local FORMS = {
		Bag = rows,
		List = rows,
		One = function(count)
			return rows(count)[1]
		end,
	}
	for name, make in FORMS do
		it(`{name}: sends nothing, also when it was changed and changed back`, function()
			local sim, during = setup(2)
			local face = sim.Server[name]
			face.Set(make(1))
			local set = function(...)
				local counts = { ... }
				return function()
					for _, count in counts do
						face.Set(make(count))
					end
				end
			end
			for _ = 1, 3 do
				expect({ during(name, set(1)) }).toEqual({ "0 0", 0 })
			end
			expect({ during(name, set(2, 1)) }).toEqual({ "0 0", 0 })
			expect({ during(name, set(2)) }).toEqual({ "1 1", 2 })
			expect(sim.As(sim.Players[2])[name].Get()).toEqual(make(2))
			expect(face.Get()).toEqual(make(2))
			-- Versions skipped by a quiet Set can no longer serve as a base.
			expect({ during(name, set(2)) }).toEqual({ "0 0", 0 })
			expect({ during(name, set(3)) }).toEqual({ "1 1", 2 })
			expect(sim.As(sim.Players[1])[name].Get()).toEqual(make(3))
			local late = sim.AddPlayer()
			sim.Step(30)
			expect(sim.As(late)[name].Get()).toEqual(make(3))
		end)
	end

	it("reaches a player who holds something else, and an empty map one who has nothing yet", function()
		local sim, during = setup(2)
		local bag = sim.Server.Bag
		bag.Set(rows(1))
		sim.Step(3)
		-- The first override must reach the player even if it matches the shared value.
		-- Repeating the override should send nothing.
		local own = function()
			bag.SetFor(sim.Players[1], rows(1))
		end
		expect({ during("Bag", own) }).toEqual({ "1 0", 1 })
		expect({ during("Bag", own) }).toEqual({ "0 0", 0 })
		bag.ClearFor(sim.Players[1])
		bag.Set({})
		sim.Step(3)
		expect(sim.As(sim.Players[1]).Bag.Get()).toEqual({})
		expect(sim.As(sim.Players[2]).Bag.Get()).toEqual({})
	end)

	it("tells apart what looks alike: another key with the same row, one row more, one row less", function()
		local sim, during = setup(1)
		local mine = sim.As(sim.Players[1])
		local function row(kind)
			return { kind = kind, count = 1 }
		end
		for _, map in { { [1] = row(1), [2] = row(2) }, { [1] = row(1), [3] = row(2) }, { [1] = row(1) } } do
			expect({ during("Bag", function()
				sim.Server.Bag.Set(map)
			end) }).toEqual({ "1", 1 })
			expect(mine.Bag.Get()).toEqual(map)
		end
		for _, list in { { row(1), row(2) }, { row(1), row(2), row(0) }, { row(1), row(2) } } do
			expect({ during("List", function()
				sim.Server.List.Set(list)
			end) }).toEqual({ "1", 1 })
			expect(mine.List.Get()).toEqual(list)
		end
	end)

	it("a number that rounds to the one that is there sends nothing", function()
		local sim, during = setup(1)
		for _, name in { "Bag", "Plain" } do
			local face = sim.Server[name]
			face.Set(shop(20))
			-- The next Patch can compare against this one.
			face.Patch({ [3] = { kind = 3, count = 2 } })
			local function patch(count)
				return function()
					face.Patch({ [3] = { kind = 3, count = count } })
				end
			end
			expect({ during(name, patch(2 + 1e-9)) }).toEqual({ "0", 0 })
			expect({ during(name, patch(3)) }).toEqual({ "1", 1 })
			expect(sim.As(sim.Players[1])[name].Get()[3].count).toBe(3)
			local map = table.clone(face.Get())
			map[3] = { kind = 3, count = 3 + 1e-9 }
			expect({ during(name, function()
				face.Set(map)
			end) }).toEqual({ "0", 0 })
		end
	end)

	it("is quiet where the whole value costs no more than a note that nothing changed", function()
		local sim, during = setup(1)
		for _, map in { {}, { [0] = { kind = 0, count = 0 } } } do
			sim.Server.Bag.Set({ [1] = { kind = 1, count = 1 } })
			sim.Step(3)
			sim.Server.Bag.Set(map)
			for _ = 1, 2 do
				expect({ during("Bag", function()
					sim.Server.Bag.Set(table.clone(map))
				end) }).toEqual({ "0", 0 })
			end
		end
	end)

	it("keeps no version that nobody holds", function()
		local sim, during = setup(2)
		for i = 1, 12 do
			during("Bag", function()
				sim.Server.Bag.Set(rows(1 + i // 5))
			end)
		end
		for _, ms in Harness.Server(sim).Values.Members do
			if ms.FullName == "EqualValues.Bag" then
				local line = ms.Value._Main
				expect(next(line.Imgs)).toBe(nil)
				expect(line.Holders).toEqual({ [line.Ver] = 2 })
			end
		end
	end)
end)
