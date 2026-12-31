--!nonstrict
-- Patching a delta map must agree with setting the complete updated value.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Runtime = Harness.Internal.Runtime
local Values = require(ReplicatedStorage.Packages.Signet.Features.Values)
local t = Net.T

local Slot = t.Struct({ kind = t.U16, count = t.U16, worn = t.Bool })
local Bundle = Net.Define("IntegrationValuePatch", {
	Inv = Net.Value(t.Map(t.U32, Slot, 64), { Delta = true }),
	Named = Net.Value(
		t.Map(t.String(12), t.Struct({ title = t.String(16), hp = t.Optional(t.U8), at = t.Vector3() }), 32),
		{ Delta = true }
	),
	Tags = Net.Value(t.Map(t.String(12), t.U8, 32), { Delta = true }),
	Strict = Net.Value(t.Map(t.U8, Slot, 8), { Delta = true, OnInvalid = "Error" }),
	Loose = Net.Value(t.Map(t.U8, Slot, 8), { Delta = true, OnInvalid = "Drop" }),
	Plain = Net.Value(t.Map(t.U8, t.U8, 8)),
	List = Net.Value(t.Array(Slot, 8), { Delta = true }),
	Hud = Net.Value({ score = t.U32 }, { Delta = true }),
	Least = Net.Value(t.Map(t.U8, t.U8, 8, { Min = 1 }), { Delta = true, OnInvalid = "Error", Default = { [1] = 1 } }),
})
local Record = Harness.Internal.BundleRecord(Bundle)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function member(sim, path: string)
	return Runtime.Member(Harness.Server(sim), Record.ByPath[path])
end

local function waits(sim, ms, player): boolean
	local set = Harness.Server(sim).Values.Pending[player]
	return set ~= nil and set[ms] == true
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

-- Return the bytes and lead of the record the server would send this player.
local function pending(sim, path: string, player): (string?, number?)
	local s, lead = Values.Encoded(Harness.Server(sim), member(sim, path), player)
	if s == nil then
		return nil, nil
	end
	return buffer.readstring(s.Buf, 0, s.N), lead
end

-- Read the image as plain data for comparison.
local function imageOf(sim, path: string)
	local img = member(sim, path).Value._Main.Img
	return {
		N = img.N,
		Num = buffer.tostring(img.Num),
		Whole = img.Whole,
		Keys = img.Keys,
		LKeys = img.LKeys,
		Snap = img.Snap,
		Chg = img.Chg,
		Rm = img.Rm,
		Ins = img.Ins,
	}
end

local function apply(map, changes, removed)
	local out = table.clone(map)
	for _, k in removed or {} do
		out[k] = nil
	end
	for k, v in changes do
		out[k] = v
	end
	return out
end

describe("Net.Value's Patch", function()
	it("leaves the image, the record and the client's value a Set of the patched map leaves", function()
		local steps = {
			{ { [6] = slot(2, 9) }, nil },
			{ { [3] = slot(1, 1, true), [30] = slot(99, 5) }, nil },
			{ { [100] = slot(7, 7), [1] = slot(8, 8) }, nil }, -- new keys at both ends of the order
			{ {}, { 6, 9 } },
			{ { [12] = slot(4, 40), [200] = slot(5, 5) }, { 15, 100 } },
			-- A key in both lists stays and removing an absent key has no effect.
			{ { [18] = slot(6, 60) }, { 18, 999 } },
			{ { [200] = slot(5, 6) }, { 200, 200 } },
			{
				{
					[36] = slot(1, 1),
					[3] = slot(2, 2),
					[27] = slot(3, 3),
					[12] = slot(4, 4),
					[33] = slot(5, 5),
					[1] = slot(6, 6),
					[21] = slot(7, 7),
					[24] = slot(8, 8),
					[30] = slot(9, 9),
					[500] = slot(10, 10),
					[18] = slot(11, 11),
				},
				{ 12, 33, 3, 27, 36, 1 },
			},
			-- Key 21 stays unchanged and the removal list is unsorted.
			{ { [21] = slot(7, 7), [24] = slot(8, 80) }, { 30, 18, 500 } },
			{ {}, { 24, 21, 24 } },
		}
		local sims = {}
		for pass = 1, 2 do
			sims[pass] = track.Loopback(Bundle, { Mode = "Integrity", Seed = 3 })
			sims[pass].Server.Inv.Set(inventory(12))
			sims[pass].Step(2)
		end
		local patched, set = sims[1], sims[2]
		local alice, bob = patched.Players[1], set.Players[1]
		local map = inventory(12)
		for _, step in steps do
			local changes, removed = step[1], step[2]
			map = apply(map, changes, removed)
			patched.Server.Inv.Patch(changes, removed)
			set.Server.Inv.Set(map)
			local ia, ib = imageOf(patched, "Inv"), imageOf(set, "Inv")
			-- After a Set changes most entries, the next Set encodes the whole map
			-- without keeping change lists. Compare the encoded bytes in that case.
			local fields = if ib.Snap ~= nil and ib.Chg ~= nil
				then { "N", "Num", "Whole", "Keys", "LKeys", "Snap", "Chg", "Rm", "Ins" }
				else { "N", "Num", "Whole", "Keys", "LKeys" }
			for _, field in fields do
				local same = ia[field] == ib[field]
				if not same and type(ia[field]) == "table" and type(ib[field]) == "table" then
					same = #ia[field] == #ib[field]
					for i, v in ia[field] do
						same = same and ib[field][i] == v
					end
				end
				if not same then
					error(`step {table.find(steps, step)}: the images differ in {field}`, 0)
				end
			end
			local a, leadA = pending(patched, "Inv", alice)
			local b, leadB = pending(set, "Inv", bob)
			expect(a).toBe(b)
			expect(leadA).toBe(leadB)
			expect(patched.Server.Inv.Get()).toEqual(map)
			patched.Step(2)
			set.Step(2)
			expect(patched.As(alice).Inv.Get()).toEqual(map)
			expect(set.As(bob).Inv.Get()).toEqual(map)
		end
		expect(#patched.Violations(alice)).toBe(0)
	end)

	it("patches string keys, whole fields and a map of plain values", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = sim.As(alice)
		local named = {
			ada = { title = "Scout", hp = 9, at = Vector3.new(1, 2, 3) },
			bo = { title = "Medic", at = Vector3.zero },
		}
		sim.Server.Named.Set(named)
		sim.Server.Tags.Set({ red = 1, blue = 2 })
		sim.Step(2)
		sim.Server.Named.Patch({
			bo = { title = "Chief", hp = 3, at = Vector3.zero },
			cy = { title = "", at = Vector3.one },
		})
		sim.Server.Tags.Patch({ red = 5, green = 7 }, { "blue" })
		sim.Step(2)
		expect(client.Named.Get()).toEqual({
			ada = { title = "Scout", hp = 9, at = Vector3.new(1, 2, 3) },
			bo = { title = "Chief", hp = 3, at = Vector3.zero },
			cy = { title = "", at = Vector3.one },
		})
		expect(client.Tags.Get()).toEqual({ red = 5, green = 7 })
		sim.Server.Named.Patch({}, { "ada", "cy" })
		sim.Step(2)
		expect(client.Named.Get()).toEqual({ bo = { title = "Chief", hp = 3, at = Vector3.zero } })
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("reads only the entries it names, and sends nothing when none differs", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local ms = member(sim, "Inv")
		local map = inventory(20)
		sim.Server.Inv.Set(map)
		sim.Step(2)
		-- Clients keep the previous entry because the patch omits the row edited in
		-- place.
		map[3] = slot(77, 77)
		local reads = 0
		local watched = setmetatable({}, {
			__index = function(_, key)
				reads += 1
				return if key == 6 then slot(2, 50) else nil
			end,
			__iter = function()
				return next, { [6] = slot(2, 50) }
			end,
		})
		sim.Server.Inv.Patch(watched)
		expect(reads).toBe(0)
		sim.Step(2)
		local got = sim.As(alice).Inv.Get()
		expect(got[6]).toEqual(slot(2, 50))
		expect(got[3]).toEqual(slot(1, 1))
		local ver, sent = ms.Value._Main.Ver, ms.Stats.Sent
		sim.Server.Inv.Patch({ [6] = slot(2, 50) })
		sim.Server.Inv.Patch({})
		sim.Server.Inv.Patch({}, { 5000 })
		expect(ms.Value._Main.Ver).toBe(ver)
		expect(ms.Stats.Sent).toBe(sent)
		expect(Harness.Server(sim).Values.PendingN).toBe(0)
		-- Set checks every entry and picks up the edit that Patch skips.
		sim.Server.Inv.Set(map)
		sim.Step(2)
		expect(sim.As(alice).Inv.Get()[3]).toEqual(slot(77, 77))
	end)

	it("writes into the value the server holds, on a copy of the default or of a frozen table", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local default = Record.ByPath.Inv.Default
		expect(sim.Server.Inv.Get()).toBe(default)
		sim.Server.Inv.Patch({ [4] = slot(1, 2) })
		expect(next(default)).toBeNil()
		local own = sim.Server.Inv.Get()
		expect(own).never.toBe(default)
		expect(own).toEqual({ [4] = slot(1, 2) })
		sim.Server.Inv.Patch({ [5] = slot(3, 4) })
		expect(sim.Server.Inv.Get()).toBe(own)
		local mine = { [9] = slot(9, 9) }
		sim.Server.Inv.Set(mine)
		sim.Server.Inv.Patch({ [10] = slot(1, 1) }, { 9 })
		expect(sim.Server.Inv.Get()).toBe(mine)
		expect(mine).toEqual({ [10] = slot(1, 1) })
		local frozen = table.freeze({ [1] = slot(1, 1) })
		sim.Server.Inv.Set(frozen)
		sim.Server.Inv.Patch({ [2] = slot(2, 2) })
		expect(frozen).toEqual({ [1] = slot(1, 1) })
		expect(sim.Server.Inv.Get()).toEqual({ [1] = slot(1, 1), [2] = slot(2, 2) })
		sim.Step(2)
		expect(sim.As(alice).Inv.Get()).toEqual({ [1] = slot(1, 1), [2] = slot(2, 2) })
	end)

	it("refuses a Set or a Patch that would leave a map below its Min", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		expect(sim.Server.Least.Get()).toEqual({ [1] = 1 })
		-- Values.refuse checks the size of the resulting map regardless of how many
		-- entries Patch names.
		local ok, err = pcall(sim.Server.Least.Patch, { [1] = 5 }, { 1, 2 })
		expect(ok).toBe(true)
		ok, err = pcall(sim.Server.Least.Patch, {}, { 1 })
		expect(ok).toBe(false)
		expect(err).toMatch(
			"IntegrationValuePatch.Least.Patch: the patched map would hold 0 entries, fewer than its Min"
		)
		ok, err = pcall(sim.Server.Least.Set, {})
		expect(ok).toBe(false)
		expect(err).toMatch("data: expected at least 1 entry %(t.Map%), got 0 entries")
		expect(sim.Server.Least.Get()).toEqual({ [1] = 5 })
		sim.Server.Least.Patch({ [2] = 2, [3] = 3 }, { 1 })
		ok, err = pcall(sim.Server.Least.Patch, { [2] = 4 }, { 3 })
		expect(ok).toBe(true)
		sim.Step(2)
		expect(sim.As(alice).Least.Get()).toEqual({ [2] = 4 })
	end)

	it("changes nothing when an entry does not fit: the error names it, a drop is counted", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local start = { [1] = slot(1, 1), [2] = slot(2, 2) }
		sim.Server.Strict.Set(start)
		sim.Server.Loose.Set(table.clone(start))
		sim.Step(2)
		local strict, loose = member(sim, "Strict"), member(sim, "Loose")
		local ver = strict.Value._Main.Ver
		local bad = {
			{ { [1] = slot(5, 5), [2] = { kind = "x", count = 1, worn = false } }, nil, "[2]" },
			{ { [3] = 7 }, nil, "[3]" },
			-- Even for an existing key, a non-struct value must fail at the entry
			-- before any field is read.
			{ { [1] = 7 }, nil, "[1]" },
			{ { [2] = "worn" }, nil, "[2]" },
			{ { [1] = slot(5, 5), [2] = true }, nil, "[2]" },
			{ { [300] = slot(1, 1) }, nil, "300" },
			{
				{
					[3] = slot(1, 1),
					[4] = slot(1, 1),
					[5] = slot(1, 1),
					[6] = slot(1, 1),
					[7] = slot(1, 1),
					[8] = slot(1, 1),
					[9] = slot(1, 1),
				},
				nil,
				"the patched map would hold more than 8 entries",
			},
		}
		for _, case in bad do
			local ok, err = pcall(sim.Server.Strict.Patch, case[1], case[2])
			expect(ok).toBe(false)
			expect((string.find(err, "Signet: IntegrationValuePatch.Strict.Patch: ", 1, true))).toBe(1)
			expect(string.find(err, case[3], 1, true) ~= nil).toBe(true)
			expect(strict.Value._Main.Ver).toBe(ver)
			expect(sim.Server.Strict.Get()).toEqual(start)
		end
		local logs = Harness.Logs()
		sim.Server.Loose.Patch({ [1] = slot(9, 9), [2] = { kind = -1, count = 1, worn = false } })
		logs.Stop()
		expect(logs.Find("SEND_INVALID")).never.toBeNil()
		expect(sim.Server.Loose.Get()).toEqual(start)
		expect(loose.Stats.Dropped.Invalid).toBe(1)
		sim.Step(2)
		expect(sim.As(alice).Strict.Get()).toEqual(start)
		expect(sim.As(alice).Loose.Get()).toEqual(start)
		-- The eighth entry fits by Patch and the ninth must fail.
		sim.Server.Strict.Patch({
			[3] = slot(1, 1),
			[4] = slot(1, 1),
			[5] = slot(1, 1),
			[6] = slot(1, 1),
			[7] = slot(1, 1),
			[8] = slot(1, 1),
		})
		local fits = pcall(sim.Server.Strict.Patch, { [9] = slot(1, 1) })
		expect(fits).toBe(false)
		sim.Server.Strict.Patch({ [9] = slot(1, 1) }, { 3 })
		sim.Step(2)
		expect(sim.As(alice).Strict.Get()[9]).toEqual(slot(1, 1))
		expect(sim.As(alice).Strict.Get()[3]).toBeNil()
	end)

	it("falls back to the whole value while a map is dense, and for a first image", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local ms = member(sim, "Inv")
		-- Before the first Set the line holds the default image.
		sim.Server.Inv.Patch({ [3] = slot(1, 1) })
		sim.Step(2)
		expect(sim.As(alice).Inv.Get()).toEqual({ [3] = slot(1, 1) })
		local map = inventory(40)
		sim.Server.Inv.Set(map)
		sim.Step(2)
		for id, e in map do
			map[id] = slot(e.kind + 1, e.count, e.worn)
		end
		sim.Server.Inv.Set(map)
		expect(ms.Value._Main.Img.Snap).toBeNil()
		-- An empty patch must leave the version and send count unchanged.
		local version, sent = ms.Value._Main.Ver, ms.Stats.Sent
		sim.Server.Inv.Patch({})
		expect({ ms.Value._Main.Ver, ms.Stats.Sent }).toEqual({ version, sent })
		sim.Server.Inv.Patch({ [6] = slot(500, 1), [7] = slot(7, 7) }, { 9 })
		map = apply(map, { [6] = slot(500, 1), [7] = slot(7, 7) }, { 9 })
		expect(sim.Server.Inv.Get()).toEqual(map)
		sim.Step(2)
		expect(sim.As(alice).Inv.Get()).toEqual(map)
		expect(#sim.Violations(alice)).toBe(0)
		-- Later patches read only named rows. An equal patch sends nothing and an
		-- unnamed edit waits.
		version, sent = ms.Value._Main.Ver, ms.Stats.Sent
		sim.Server.Inv.Patch({ [7] = slot(7, 7) })
		expect({ ms.Value._Main.Ver, ms.Stats.Sent }).toEqual({ version, sent })
		local old = map[12]
		sim.Server.Inv.Get()[12] = slot(60000, 9)
		sim.Server.Inv.Patch({ [6] = slot(501, 1) })
		sim.Step(2)
		expect(sim.As(alice).Inv.Get()[12]).toEqual(old)
		sim.Server.Inv.Set(sim.Server.Inv.Get())
		sim.Step(2)
		expect(sim.As(alice).Inv.Get()).toEqual(apply(map, { [6] = slot(501, 1), [12] = slot(60000, 9) }, {}))
	end)

	it("reads the whole map once for a first PatchFor of a map that changed throughout", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local ms = member(sim, "Inv")
		sim.Server.Inv.Set(inventory(40))
		local map = inventory(40)
		for _, e in map do
			e.kind += 1
		end
		sim.Server.Inv.Set(map)
		expect(ms.Value._Main.Img.Snap).toBeNil()
		sim.Server.Inv.PatchFor(alice, { [6] = slot(500, 1) })
		local line = ms.Value.PerPlayer[alice].Line
		expect(line.Img.Snap).never.toBeNil()
		local version = line.Ver
		sim.Server.Inv.PatchFor(alice, { [6] = slot(500, 1) })
		expect(line.Ver).toBe(version)
		sim.Step(2)
		expect(sim.As(alice).Inv.Get()).toEqual(apply(map, { [6] = slot(500, 1) }, {}))
	end)

	it("gives a late joiner the patched map, and leaves an override's player alone", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local ms = member(sim, "Inv")
		local map = inventory(10)
		sim.Server.Inv.Set(map)
		sim.Server.Inv.SetFor(bob, { [1] = slot(1, 1) })
		sim.Step(2)
		sim.Server.Inv.Patch({ [3] = slot(42, 42) }, { 6 })
		expect(waits(sim, ms, alice)).toBe(true)
		expect(waits(sim, ms, bob)).toBe(false)
		map = apply(map, { [3] = slot(42, 42) }, { 6 })
		sim.Step(2)
		expect(sim.As(alice).Inv.Get()).toEqual(map)
		expect(sim.As(bob).Inv.Get()).toEqual({ [1] = slot(1, 1) })
		local carol = sim.AddPlayer({ UserId = 9003 })
		Harness.Ready(sim, carol)
		sim.Step(3)
		expect(sim.As(carol).Inv.Get()).toEqual(map)
		sim.Server.Inv.ClearFor(bob)
		sim.Step(2)
		expect(sim.As(bob).Inv.Get()).toEqual(map)
	end)

	it("reads its arguments once: what is encoded is what the held map takes", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local S = sim.Server
		local function agree(expected)
			sim.Step(3)
			expect(S.Tags.Get()).toEqual(expected)
			expect(sim.As(alice).Tags.Get()).toEqual(expected)
		end
		-- Even when changes is the held map itself, a key in both lists stays.
		local held = { a = 1, b = 2 }
		S.Tags.Set(held)
		S.Tags.Patch(held, { "a" })
		agree({ a = 1, b = 2 })
		-- A second call to __iter would give different results, so the patch must
		-- iterate only once.
		local calls = 0
		S.Tags.Patch(setmetatable({}, {
			__iter = function()
				calls += 1
				return next, { a = if calls == 1 then 10 else 99 }
			end,
		}))
		expect(calls).toBe(1)
		agree({ a = 10, b = 2 })
		-- The removal list must also be read only once.
		local asked = 0
		S.Tags.Patch(
			{ c = 3 },
			setmetatable({}, {
				__iter = function()
					asked += 1
					return next, { if asked == 1 then "c" else "b" }
				end,
			})
		)
		expect(asked).toBe(1)
		agree({ a = 10, b = 2, c = 3 })
		S.Tags.Patch({}, { "c" })
		agree({ a = 10, b = 2 })
		local ok, why = pcall(
			S.Tags.Patch,
			setmetatable({}, {
				__iter = function()
					error("no entries today", 0)
				end,
			}),
			{ "b" }
		)
		expect({ ok, why }).toEqual({ false, "Signet: IntegrationValuePatch.Tags.Patch: no entries today" })
		agree({ a = 10, b = 2 })
		S.Tags.Patch(setmetatable({}, {
			__iter = function()
				S.Tags.Patch({ b = 20 })
				return next, { a = 11 }
			end,
		}))
		agree({ a = 11, b = 20 })
		-- An empty patch must leave the version unchanged even for a dense map.
		local version = member(sim, "Tags").Value._Main.Ver
		S.Tags.Patch({})
		S.Tags.Patch({}, {})
		expect(member(sim, "Tags").Value._Main.Ver).toBe(version)
	end)

	it(
		"takes a plain table of entries as it was when Patch was called, whatever an entry's own code does to it",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			sim.Server.Inv.Set(inventory(6))
			sim.Step(2)
			local changes = {}
			local reads = 0
			changes[6] = setmetatable({}, {
				__index = function(_, field)
					reads += 1
					changes[9] = slot(7, 7) -- caller mutates the table during encoding
					changes[12] = nil
					return (slot(2, 9) :: any)[field]
				end,
			})
			changes[9] = slot(4, 4)
			changes[12] = slot(5, 5)
			sim.Server.Inv.Patch(changes)
			sim.Step(2)
			expect(reads > 0).toBe(true)
			-- The server and client must both keep the values actually encoded.
			local held, seen = sim.Server.Inv.Get(), sim.As(alice).Inv.Get()
			expect({ held[9], held[12] }).toEqual({ slot(4, 4), slot(5, 5) })
			expect({ seen[6], seen[9], seen[12] }).toEqual({ slot(2, 9), slot(4, 4), slot(5, 5) })
		end
	)

	it("patches on what the value is now when an entry's own code set it inside the build", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local S = sim.Server
		S.Inv.Set({ [1] = slot(1, 1), [2] = slot(2, 2) })
		sim.Step(2)
		local nested = false
		S.Inv.Patch({
			[1] = setmetatable({}, {
				__index = function(_, field)
					if not nested then
						nested = true
						S.Inv.Patch({ [2] = slot(2, 20) })
					end
					return ({ kind = 1, count = 10, worn = false })[field]
				end,
			}),
		})
		sim.Step(3)
		local got = sim.As(alice).Inv.Get()
		expect({ got[1].count, got[2].count }).toEqual({ 10, 20 })
		expect({ S.Inv.Get()[1].count, S.Inv.Get()[2].count }).toEqual({ 10, 20 })
	end)

	it("leaves an image its Snap when a Patch of nothing runs inside another value's Set", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local S = sim.Server
		S.Tags.Set({ a = 1 })
		local entries = { [1] = slot(1, 1) }
		local patched = false
		S.Inv.Set(setmetatable({}, {
			__index = entries,
			__iter = function()
				-- A second Patch could rebuild the missing Snap and hide the failure.
				if not patched then
					patched = true
					S.Tags.Patch({ a = 1 })
				end
				return next, entries
			end,
		}))
		expect(patched).toBe(true)
		local img = member(sim, "Tags").Value._Main.Img
		expect({ img.Snap ~= nil, img.ByKey ~= nil }).toEqual({ true, true })
	end)

	it("is built at a face's first use and refuses a value that is no Delta = true map", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local S = sim.Server
		expect(rawget(S.Inv, "Patch")).toBeNil()
		local function refused(fn, ...): string
			local ok, err = pcall(fn, ...)
			expect(ok).toBe(false)
			return err
		end
		local needs = "needs a Delta = true value whose schema is a t.Map (Set takes any other)"
		expect(refused(S.Plain.Patch, { [1] = 1 })).toBe(`Signet: IntegrationValuePatch.Plain.Patch: {needs}`)
		expect(refused(S.List.Patch, { [1] = slot(1, 1) })).toBe(`Signet: IntegrationValuePatch.List.Patch: {needs}`)
		expect(refused(S.Hud.Patch, { score = 1 })).toBe(`Signet: IntegrationValuePatch.Hud.Patch: {needs}`)
		local expects = "expected a table of entries and an optional list of keys to remove"
		expect(refused(S.Inv.Patch, 5)).toBe(`Signet: IntegrationValuePatch.Inv.Patch: {expects}`)
		expect(refused(S.Inv.Patch, {}, 5)).toBe(`Signet: IntegrationValuePatch.Inv.Patch: {expects}`)
		expect(refused(S.Inv.Patch, S.Inv)).toBe(
			"Signet: IntegrationValuePatch.Inv.Patch: data is the event object itself; call it with '.' not ':'"
		)
		local client = sim.As(sim.Players[1])
		expect(string.find(
			refused(function()
				return client.Inv.Patch
			end),
			"is a replicated value; clients can Get/Observe it (only the server sets it).",
			1,
			true
		) ~= nil).toBe(true)
		Runtime.Stop(Harness.Server(sim))
		expect(string.find(refused(S.Inv.Patch, {}), "stopped runtime", 1, true) ~= nil).toBe(true)
	end)
end)

describe("PatchFor and PatchForGroup", function()
	it(
		"patches a player's override as SetFor of the patched map would, made first from what the player sees",
		function()
			local sims = {}
			for pass = 1, 2 do
				sims[pass] = track.Loopback(Bundle, { Mode = "Integrity", Players = 2, Seed = 5 })
				sims[pass].Server.Inv.Set(inventory(12))
				sims[pass].Step(2)
			end
			local patched, set = sims[1], sims[2]
			local alice, bob = patched.Players[1], patched.Players[2]
			local everyone = inventory(12)
			local mine = everyone
			local steps = {
				-- The first override copies and patches the shared value.
				{ { [6] = slot(2, 9) }, { 9 } },
				{ { [100] = slot(7, 7) }, nil },
				{ {}, { 3, 12 } },
				{ { [15] = slot(1, 1), [200] = slot(2, 2) }, { 36, 999 } },
			}
			for i, step in steps do
				mine = apply(mine, step[1], step[2])
				patched.Server.Inv.PatchFor(bob, step[1], step[2])
				set.Server.Inv.SetFor(set.Players[2], mine)
				local a, leadA = pending(patched, "Inv", bob)
				local b, leadB = pending(set, "Inv", set.Players[2])
				if a ~= b or leadA ~= leadB then
					error(`step {i}: PatchFor's record differs from SetFor's`, 0)
				end
				expect(patched.Server.Inv.GetFor(bob)).toEqual(mine)
				expect(patched.Server.Inv.Get()).toEqual(everyone)
				patched.Step(2)
				set.Step(2)
				expect(patched.As(bob).Inv.Get()).toEqual(mine)
				expect(patched.As(alice).Inv.Get()).toEqual(everyone)
			end
			-- A patch that changes nothing must leave the send count unchanged.
			local ms = member(patched, "Inv")
			local line = ms.Value.PerPlayer[bob].Line
			local version, sent = line.Ver, ms.Stats.Sent
			patched.Server.Inv.PatchFor(bob, { [15] = slot(1, 1) })
			patched.Server.Inv.PatchFor(bob, {})
			expect({ line.Ver, ms.Stats.Sent, waits(patched, ms, bob) }).toEqual({ version, sent, false })
			expect(#patched.Violations(bob)).toBe(0)
		end
	)

	it("patches a group's override, made first from everyone's value, under a member's own", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 3 })
		local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
		local S = sim.Server
		local ms = member(sim, "Inv")
		local vs = ms.Value
		local team = sim.ServerNet.Group("IntegrationValuePatchTeam")
		team:Add(bob)
		team:Add(carol)
		local everyone = inventory(6)
		S.Inv.Set(everyone)
		sim.Step(2)
		S.Inv.PatchForGroup(team, { [3] = slot(30, 3) }, { 18 })
		local teamMap = apply(everyone, { [3] = slot(30, 3) }, { 18 })
		expect(S.Inv.Get()).toEqual(everyone)
		expect(S.Inv.GetFor(bob)).toEqual(teamMap)
		sim.Step(2)
		expect(sim.As(alice).Inv.Get()).toEqual(everyone)
		expect(sim.As(bob).Inv.Get()).toEqual(teamMap)
		-- Carol's first override starts from her group's value.
		S.Inv.PatchFor(carol, { [6] = slot(60, 6) })
		local carolMap = apply(teamMap, { [6] = slot(60, 6) })
		sim.Step(2)
		expect(sim.As(carol).Inv.Get()).toEqual(carolMap)
		-- Only group members without a personal override see the patch.
		local version = vs.PerGroup[team].Line.Ver
		S.Inv.PatchForGroup(team, { [9] = slot(90, 9) })
		teamMap = apply(teamMap, { [9] = slot(90, 9) })
		expect(vs.PerGroup[team].Line.Ver).toBe(version + 1)
		expect(waits(sim, ms, alice)).toBe(false)
		expect(waits(sim, ms, bob)).toBe(true)
		expect(waits(sim, ms, carol)).toBe(false)
		sim.Step(2)
		expect(sim.As(bob).Inv.Get()).toEqual(teamMap)
		expect(sim.As(carol).Inv.Get()).toEqual(carolMap)
		S.Inv.PatchForGroup(team, { [9] = slot(90, 9) })
		expect(vs.PerGroup[team].Line.Ver).toBe(version + 1)
		expect(waits(sim, ms, bob)).toBe(false)
		S.Inv.ClearFor(carol)
		sim.Step(2)
		expect(sim.As(carol).Inv.Get()).toEqual(teamMap)
		for _, player in sim.Players do
			expect(#sim.Violations(player)).toBe(0)
		end
	end)

	it("refuses what Patch refuses, naming its verb, and a player or group it cannot take", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local S = sim.Server
		local alice = sim.Players[1]
		local team = sim.ServerNet.Group("IntegrationValuePatchRefused")
		local function refused(fn, ...): string
			local ok, err = pcall(fn, ...)
			expect(ok).toBe(false)
			return err
		end
		local prefix = "Signet: IntegrationValuePatch."
		local needs = "needs a Delta = true value whose schema is a t.Map (Set takes any other)"
		expect(refused(S.Plain.PatchFor, alice, { [1] = 1 })).toBe(`{prefix}Plain.PatchFor: {needs}`)
		expect(refused(S.Hud.PatchForGroup, team, { score = 1 })).toBe(`{prefix}Hud.PatchForGroup: {needs}`)
		local expects = "expected a table of entries and an optional list of keys to remove"
		expect(refused(S.Inv.PatchFor, alice, 5)).toBe(`{prefix}Inv.PatchFor: {expects}`)
		expect(refused(S.Inv.PatchForGroup, team, {}, 5)).toBe(`{prefix}Inv.PatchForGroup: {expects}`)
		expect(refused(S.Inv.PatchFor, 5, {})).toBe(`{prefix}Inv.PatchFor: expected a Player, got number 5`)
		expect(refused(S.Inv.PatchFor, S.Inv, {})).toBe(
			`{prefix}Inv.PatchFor: called with ':'; call it with '.' not ':'`
		)
		expect(refused(S.Inv.PatchForGroup, S.Inv, {})).toBe(
			`{prefix}Inv.PatchForGroup: called with ':'; call it with '.' not ':'`
		)
		expect(refused(S.Inv.PatchForGroup, "Red", {})).toBe(
			`{prefix}Inv.PatchForGroup: expected a Net.Group of this runtime, got string`
		)
		local gone = sim.ServerNet.Group("IntegrationValuePatchGone")
		gone:Destroy()
		expect(refused(S.Inv.PatchForGroup, gone, {})).toBe("Signet: group 'IntegrationValuePatchGone' was destroyed")
		-- An invalid entry must leave both override tables untouched.
		local strict = member(sim, "Strict").Value
		local unfit = refused(S.Strict.PatchFor, alice, { [1] = slot(-1, 1) })
		expect(unfit).toBe(
			`{prefix}Strict.PatchFor: data[1].kind: map value: expected integer 0..65535 (t.U16), got -1`
		)
		expect(strict.PerPlayer[alice]).toBeNil()
		unfit = refused(S.Strict.PatchForGroup, team, { [1] = slot(-1, 1) })
		expect(unfit).toBe(
			`{prefix}Strict.PatchForGroup: data[1].kind: map value: expected integer 0..65535 (t.U16), got -1`
		)
		expect(strict.PerGroup[team]).toBeNil()
		-- Min applies to the size of the resulting map.
		S.Least.PatchFor(alice, { [2] = 2 })
		expect(S.Least.GetFor(alice)).toEqual({ [1] = 1, [2] = 2 })
		local fewer = refused(S.Least.PatchFor, alice, {}, { 1, 2 })
		expect(fewer).toBe(`{prefix}Least.PatchFor: the patched map would hold 0 entries, fewer than its Min (1)`)
		expect(S.Least.GetFor(alice)).toEqual({ [1] = 1, [2] = 2 })
		expect(refused(S.Least.PatchForGroup, team, {}, { 1 })).toBe(
			`{prefix}Least.PatchForGroup: data: expected at least 1 entry (t.Map), got 0 entries`
		)
		expect(member(sim, "Least").Value.PerGroup[team]).toBeNil()
	end)

	it("gives a client's Observe the value each one replaced, as it was", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.Inv.Set(inventory(3))
		sim.Step(2)
		local seen = {}
		sim.As(alice).Inv.Observe(function(value, previous)
			table.insert(seen, { value, previous })
		end)
		sim.Server.Inv.Patch({ [6] = slot(60, 6) }, { 3 })
		sim.Step(2)
		sim.Server.Inv.PatchFor(alice, { [12] = slot(12, 12) })
		sim.Step(2)
		local first, second = inventory(3), apply(inventory(3), { [6] = slot(60, 6) }, { 3 })
		local third = apply(second, { [12] = slot(12, 12) })
		expect(#seen).toBe(3)
		expect(seen[1][1]).toEqual(first)
		expect(seen[1][2]).toBeNil()
		expect({ seen[2][1], seen[2][2] }).toEqual({ second, first })
		expect({ seen[3][1], seen[3][2] }).toEqual({ third, second })
		expect(seen[3][2]).toBe(seen[2][1])
	end)
end)

describe("Patches nested in a Set of the same line", function()
	it("completes the Set after two Patches its value's metatable ran", function()
		local entry = t.Struct({ name = t.String(8), points = t.U8 })
		local bundle = Net.Define("IntegrationValuePatchNested", {
			Map = Net.Value(t.Map(t.U8, entry, 64), { Delta = true, OnInvalid = "Error" }),
		})
		local sim = track.Loopback(bundle, { Mode = "Off" })
		local map = sim.Server.Map
		local orig = {}
		for i = 1, 16 do
			orig[i] = { name = "old", points = i }
		end
		map.Set(orig)
		sim.Step(3)
		local fresh = { name = "outer", points = 20 }
		local once = true
		local value = setmetatable({}, {
			__index = function(_, k)
				if once then
					once = false
					map.Patch({ [3] = orig[3] })
					map.Patch({ [1] = { name = "inner", points = 30 } })
				end
				return fresh[k]
			end,
		})
		local outer = table.clone(orig)
		outer[2] = value
		local ok, problem = pcall(map.Set, outer)
		sim.Step(3)
		local got = sim.As(sim.Players[1]).Map.Get()
		expect({ ok, if ok then "" else tostring(problem), got[1].name, got[2].name }).toEqual({
			true,
			"",
			"old",
			"outer",
		})
	end)
end)
