--!nonstrict
-- Several field changes between flushes can share one delta from the players' base
-- image. A patch can reuse an image's numeric block once no player holds it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Runtime = Harness.Internal.Runtime
local Values = require(ReplicatedStorage.Packages.Signet.Features.Values)
local Delta = require(ReplicatedStorage.Packages.Signet.Codec.Delta)
local t = Net.T

local Slot = t.Struct({ kind = t.U16, count = t.U16, worn = t.Bool })
local Bundle = Net.Define("IntegrationValuePatchBatch", {
	Inv = Net.Value(t.Map(t.U32, Slot, 1024), { Delta = true }),
	Named = Net.Value(t.Map(t.U16, t.Struct({ title = t.String(16), hp = t.U8 }), 1024), { Delta = true }),
	List = Net.Value(t.Array(Slot, 1024), { Delta = true }),
})
local Record = Harness.Internal.BundleRecord(Bundle)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function member(sim, path: string)
	return Runtime.Member(Harness.Server(sim), Record.ByPath[path])
end

local function line(sim, path: string)
	return member(sim, path).Value._Main
end

local function slot(kind: number, count: number, worn: boolean?)
	return { kind = kind, count = count, worn = worn == true }
end

local function inventory(n: number)
	local inv = {}
	for id = 1, n do
		inv[id * 3] = slot(id, id % 7, id % 4 == 0)
	end
	return inv
end

local function pending(sim, path: string, player): (string?, number?)
	local s, lead = Values.Encoded(Harness.Server(sim), member(sim, path), player)
	if s == nil then
		return nil, nil
	end
	return buffer.readstring(s.Buf, 0, s.N), lead
end

describe("several patches between two flushes", function()
	it("write the record one patch of them all writes, from the change lists alone", function()
		local sims = {}
		for pass = 1, 2 do
			sims[pass] = track.Loopback(Bundle, { Mode = "Integrity", Seed = 3 })
			sims[pass].Server.Inv.Set(inventory(400))
			sims[pass].Step(2)
		end
		local many, once = sims[1], sims[2]
		local alice, bob = many.Players[1], once.Players[1]
		local map = inventory(400)
		for round = 1, 12 do
			local held = line(many, "Inv").Img
			local backId = ((round * 31 + 1 * 7 + 1 * 53) % 400 + 1) * 3
			local before = map[backId]
			local all = {}
			for part = 1, 5 do
				local changes = {}
				for k = 1, 3 do
					local id = ((round * 31 + part * 7 + k * 53) % 400 + 1) * 3
					changes[id] = slot(round, part * 10 + k, k == 2)
					all[id] = changes[id]
					map[id] = changes[id]
				end
				if part == 4 then
					-- Restoring an entry leaves its key in the combined changes but
					-- must keep it out of the delta.
					changes[backId] = slot(before.kind, before.count, before.worn)
					all[backId] = changes[backId]
					map[backId] = changes[backId]
				end
				many.Server.Inv.Patch(changes)
			end
			once.Server.Inv.Patch(all)
			local img = line(many, "Inv").Img
			-- Keeping the players' base ID avoids a walk over every entry.
			expect(img.Root).toBe(held.Id)
			expect(#img.RootChg <= 16).toBe(true)
			local a, leadA = pending(many, "Inv", alice)
			local b, leadB = pending(once, "Inv", bob)
			expect(a).toEqualBytes(b)
			expect(leadA).toBe(leadB)
			many.Step(2)
			once.Step(2)
			expect(many.As(alice).Inv.Get()).toEqual(map)
			expect(once.As(bob).Inv.Get()).toEqual(map)
		end
		expect(#many.Violations(alice)).toBe(0)
	end)

	it("an insertion or a removal ends the chain and the record is still right", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 5 })
		local alice = sim.Players[1]
		local map = inventory(300)
		sim.Server.Inv.Set(map)
		sim.Step(2)
		for round = 1, 8 do
			local function patch(changes, removed)
				for _, k in removed or {} do
					map[k] = nil
				end
				for k, v in changes do
					map[k] = v
				end
				sim.Server.Inv.Patch(changes, removed)
			end
			patch({ [3 * round] = slot(900, round) })
			patch({ [3 * round + 3] = slot(901, round) })
			patch({ [5000 + round] = slot(902, round) }, { 3 * (round + 100) })
			expect(line(sim, "Inv").Img.Root).toBe(nil)
			patch({ [3 * round + 6] = slot(903, round) })
			patch({ [3 * round + 9] = slot(904, round) })
			sim.Step(2)
			expect(sim.As(alice).Inv.Get()).toEqual(map)
		end
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("past the cap the chain ends and the record is still right", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 11 })
		local alice = sim.Players[1]
		local map = inventory(80)
		sim.Server.Inv.Set(map)
		sim.Step(2)
		for round = 1, 3 do
			for part = 1, 30 do
				local id = ((round * 7 + part * 3) % 80 + 1) * 3
				map[id] = slot(round, part)
				sim.Server.Inv.Patch({ [id] = map[id] })
				if part == 5 then
					expect(#line(sim, "Inv").Img.RootChg).toBe(5)
				end
			end
			-- Changing 30 of 80 entries exceeds the one-eighth limit.
			expect(line(sim, "Inv").Img.Root).toBe(nil)
			sim.Step(2)
			expect(sim.As(alice).Inv.Get()).toEqual(map)
		end
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("a player who fell behind still gets the right record after chained patches", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 9, Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local list = {}
		for i = 1, 200 do
			list[i] = slot(i, i % 5)
		end
		sim.Server.List.Set(list)
		local map = inventory(200)
		sim.Server.Inv.Set(map)
		sim.Step(2)
		local away = sim.ServerNet.Group("BatchAway")
		for round = 1, 10 do
			-- Bob takes a group override for a while before returning to the shared
			-- value.
			if round == 3 then
				sim.Server.Inv.SetForGroup(away, {})
				away:Add(bob)
			elseif round == 7 then
				away:Remove(bob)
			end
			for part = 1, 4 do
				local id = ((round * 17 + part * 29) % 200 + 1) * 3
				map[id] = slot(round, part)
				sim.Server.Inv.Patch({ [id] = map[id] })
				list = table.clone(list)
				list[(round * 13 + part * 7) % 200 + 1] = slot(round + 500, part)
				sim.Server.List.Set(list)
			end
			sim.Step(2)
			expect(sim.As(alice).Inv.Get()).toEqual(map)
			expect(sim.As(alice).List.Get()).toEqual(list)
			expect(sim.As(bob).List.Get()).toEqual(list)
			if round < 3 or round >= 7 then
				expect(sim.As(bob).Inv.Get()).toEqual(map)
			else
				expect(sim.As(bob).Inv.Get()).toEqual({})
			end
		end
		expect(#sim.Violations(alice) + #sim.Violations(bob)).toBe(0)
	end)
end)

describe("the numeric block of an image no player holds", function()
	it("stays with the value when a patch changes nothing", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 13 })
		local map = inventory(20)
		sim.Server.Inv.Set(map)
		sim.Server.Inv.Patch({}, { 1 }) -- absent key
		map[3] = slot(9, 9)
		sim.Server.Inv.Patch({ [3] = map[3] })
		sim.Step(2)
		expect(sim.As(sim.Players[1]).Inv.Get()).toEqual(map)
	end)

	it("is given up whole: the image it came from keeps no hold of it", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 17 })
		sim.Server.Inv.Set(inventory(600))
		local old = line(sim, "Inv").Img
		-- Before the first flush no player holds the initial image.
		sim.Server.Inv.Patch({ [3] = slot(9, 9) })
		expect(line(sim, "Inv").Img ~= old).toBe(true)
		expect(old.Num == nil).toBe(true)
	end)

	it("stays where it is for a patch of a few entries", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 19 })
		local map = inventory(80)
		sim.Server.Inv.Set(map)
		sim.Step(2)
		local num = line(sim, "Inv").Img.Num
		for round = 1, 4 do
			local changes = {}
			for id = round, round + 8 do
				map[3 * id] = slot(round, id)
				changes[3 * id] = map[3 * id]
			end
			sim.Server.Inv.Patch(changes)
			expect(line(sim, "Inv").Img.Num == num).toBe(true)
			sim.Step(2)
			expect(sim.As(sim.Players[1]).Inv.Get()).toEqual(map)
		end
	end)

	it("serves one next patch each though the players' inventories have many sizes", function()
		local sim = track.Loopback(Bundle, { Players = 12, Mode = "Integrity", Seed = 109 })
		local inv, mine = sim.Server.Inv, member(sim, "Inv").Value.PerPlayer
		local function size(i: number): number
			-- Most sizes occur twice. The first and last players each have a size of
			-- their own.
			return 310 + i // 2
		end
		for i, player in sim.Players do
			inv.SetFor(player, inventory(size(i)))
		end
		sim.Step(3)
		local seen, again = {}, 0
		for round = 1, 6 do
			for i, player in sim.Players do
				local before = mine[player].Line.Img.Num
				-- Changing more than an eighth of the entries forces a copy.
				local changes = {}
				for id = 1, 45 do
					changes[3 * id] = slot(1000 + i, round)
				end
				inv.PatchFor(player, changes)
				local num = mine[player].Line.Img.Num
				expect({ num ~= before, buffer.len(num) }).toEqual({ true, size(i) * 5 })
				again += if seen[num] then 1 else 0
				seen[num] = true
			end
			sim.Step(2)
			for i, player in sim.Players do
				local got = sim.As(player).Inv.Get()
				expect({ got[3], got[3 * size(i)].kind }).toEqual({ slot(1000 + i, round), size(i) })
			end
			-- Recycle an unrelated block between rounds.
			Delta.Recycle({ Num = buffer.create(250000 + round), Whole = {} })
		end
		-- The first two rounds supply each player's pair of blocks. The remaining 4
		-- rounds can reuse them for all 12 players.
		expect(again >= 4 * 12).toBe(true)
	end)

	it("is let go when nobody takes it while many others come", function()
		local weak = setmetatable({}, { __mode = "v" })
		for i = 1, 400 do
			local num = buffer.create(8000 + i)
			local whole = table.create(100 + i, "")
			weak[i], weak[-i] = num, whole
			Delta.Recycle({ Num = num, Whole = whole })
			expect(next(whole)).toBeNil() -- free list retains no strings
		end
		for _ = 1, 3 do -- full collection cycles as in Collect.spec
			local sentinel = setmetatable({}, { __mode = "k" })
			sentinel[{}] = true
			local spins = 0
			while next(sentinel) ~= nil and spins < 50000000 do
				local _ = table.create(32)
				spins += 1
			end
		end
		local bytes, newest = 0, 0
		for i, block in weak do
			bytes += if i > 0 then buffer.len(block) else (100 - i) * 16
			newest = math.max(newest, i)
		end
		expect({ newest, bytes > 400000, bytes <= 2 * 524288 }).toEqual({ 400, true, true })
	end)

	it("serves the next field-only patch of the same size", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 11 })
		local alice = sim.Players[1]
		local map, named = inventory(600), {}
		for id = 1, 300 do
			named[id] = { title = `item {id}`, hp = id % 200 }
		end
		sim.Server.Inv.Set(map)
		sim.Server.Named.Set(named)
		sim.Step(2)
		local function round(i: number): (buffer, { string })
			-- Both maps change by more than an eighth, forcing copies of both images.
			local changes, renamed = {}, {}
			for id = i, i + 80 do
				map[3 * id] = slot(7000 + id, i)
				changes[3 * id] = map[3 * id]
				named[id] = { title = `renamed {id}`, hp = i }
				renamed[id] = named[id]
			end
			sim.Server.Inv.Patch(changes)
			sim.Server.Named.Patch(renamed)
			local num, whole = line(sim, "Inv").Img.Num, line(sim, "Named").Img.Whole
			sim.Step(2)
			expect(sim.As(alice).Inv.Get()).toEqual(map)
			expect(sim.As(alice).Named.Get()).toEqual(named)
			return num, whole
		end
		local num1, whole1 = round(1)
		local num2, whole2 = round(2)
		local num3, whole3 = round(3)
		local num4, whole4 = round(4)
		expect(buffer.len(num1)).toBe(600 * 5)
		-- Two blocks can alternate because the last flush frees the players' previous
		-- block for the next patch.
		expect(num3 == num1 or num4 == num1 or num4 == num2).toBe(true)
		expect(whole3 == whole1 or whole4 == whole1 or whole4 == whole2).toBe(true)
		expect(num2 ~= num1 and num3 ~= num2 and num4 ~= num3).toBe(true)
		expect(whole2 ~= whole1 and whole3 ~= whole2 and whole4 ~= whole3).toBe(true)
		-- Changing the size prevents reuse of the free block.
		for id = 501, 600 do
			map[3 * id] = nil
		end
		for id = 251, 300 do
			named[id] = nil
		end
		sim.Server.Inv.Set(map)
		sim.Server.Named.Set(named)
		sim.Step(2)
		for i = 5, 6 do
			local num, whole = round(i)
			expect(buffer.len(num)).toBe(500 * 5)
			expect(#whole).toBe(250)
		end
	end)
end)

describe("the line a player is noted to hold", function()
	local Two = Net.Define("IntegrationValueHeldLine", {
		Inv = Net.Value(t.Map(t.U32, Slot, 1024), { Delta = true }),
		Named = Net.Value(t.Map(t.U16, t.Struct({ title = t.String(16), hp = t.U8 }), 1024), { Delta = true }),
		Note = Net.ToClient(t.U8),
	})
	local paths = Harness.Internal.BundleRecord(Two).ByPath

	-- An event in the same frame sends the values the general way.
	for _, way in { "alone", "with an event" } do
		it(`is the one its record came from, {way}`, function()
			local sim = track.Loopback(Two, { Players = 2, Mode = "Integrity", Seed = 5 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local function value(path: string)
				return Runtime.Member(Harness.Server(sim), paths[path]).Value
			end
			local function check()
				local inv, named = value("Inv"), value("Named")
				expect(inv._Held[alice].Line == inv.PerPlayer[alice].Line).toBe(true)
				expect(inv._Held[bob].Line == inv._Main).toBe(true)
				expect(named._Held[alice].Line == named._Main).toBe(true)
				expect(named._Held[bob].Line == named._Main).toBe(true)
			end
			sim.Server.Inv.Set(inventory(100))
			sim.Server.Named.Set({ [1] = { title = "a", hp = 1 }, [2] = { title = "b", hp = 2 } })
			sim.Server.Inv.SetFor(alice, inventory(90))
			sim.Step(2)
			check()
			for round = 1, 3 do
				sim.Server.Inv.PatchFor(alice, { [6] = slot(900 + round, 1) })
				sim.Server.Inv.Patch({ [9] = slot(800 + round, 1) })
				sim.Server.Named.Patch({ [1] = { title = "c", hp = 10 + round } })
				if way ~= "alone" then
					sim.Server.Note.FireAll(round)
				end
				sim.Step(2)
				check()
				expect(sim.As(alice).Inv.Get()[6].kind).toBe(900 + round)
				expect(sim.As(bob).Inv.Get()[9].kind).toBe(800 + round)
				expect(sim.As(alice).Named.Get()[1].hp).toBe(10 + round)
			end
		end)
	end
end)
