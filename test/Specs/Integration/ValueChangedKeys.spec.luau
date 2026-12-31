--!nonstrict
-- A keyed delta update hands its observers the keys it inserted, changed or removed.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Slot = t.Struct({ kind = t.U16, count = t.U16 })
local Bundle = Net.Define("IntegrationValueChangedKeys", {
	Inv = Net.Value(t.Map(t.U32, Slot, 1024), { Delta = true }),
	Names = Net.Value(t.Map(t.String(8), t.U8, 64), { Delta = true }),
	List = Net.Value(t.Array(Slot, 64), { Delta = true }),
	Plain = Net.Value(t.Map(t.U8, t.U8, 16)),
	Text = Net.Value(t.Map(t.U8, t.String(1100), 32), { Delta = true }),
	Parity = Net.Value(
		t.Map(
			t.U8,
			t.Wrap(t.U8, function(v)
				return v
			end, function(v)
				return v % 2
			end, "ValueChangedKeysParity"),
			32
		),
		{ Delta = true }
	),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function slot(kind: number, count: number)
	return { kind = kind, count = count }
end

local function sorted(list)
	local out = table.clone(list)
	table.sort(out, function(a, b)
		return tostring(a) < tostring(b)
	end)
	return out
end

-- Record the value, previous value, changed keys and argument count on each observer
-- call.
local function watch(value)
	local calls = {}
	value.Observe(function(...)
		local now, previous, changed = ...
		table.insert(calls, { Value = now, Previous = previous, Changed = changed, N = select("#", ...) })
	end)
	return calls
end

describe("the keys a keyed delta update names", function()
	it("reach the observer with the update, and are nil for the first call and for a keyframe", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 4 })
		local alice = sim.Players[1]
		local map = {}
		for id = 1, 300 do
			map[id] = slot(id, 0)
		end
		sim.Server.Inv.Set(map)
		local calls = watch(sim.As(alice).Inv)
		expect(calls[1].Changed).toBe(nil) -- initial Observe call
		sim.Step(2)
		expect(#calls).toBe(2)
		expect(calls[2].Changed).toBe(nil) -- every key can differ in a keyframe
		sim.Server.Inv.Patch({ [7] = slot(7, 1), [120] = slot(120, 1), [299] = slot(299, 1) })
		sim.Step(2)
		expect(#calls).toBe(3)
		expect(sorted(calls[3].Changed)).toEqual(sorted({ 7, 120, 299 }))
		expect(table.isfrozen(calls[3].Changed)).toBe(true)
		expect(calls[3].Previous).toBe(calls[2].Value)
		-- Set must also report both changed entries when given a copy of the map.
		map = table.clone(sim.Server.Inv.Get())
		map[8] = slot(8, 2)
		map[9] = slot(9, 2)
		sim.Server.Inv.Set(map)
		sim.Step(2)
		expect(sorted(calls[4].Changed)).toEqual(sorted({ 8, 9 }))
	end)

	it("name removed and inserted keys beside changed ones", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 6 })
		local alice = sim.Players[1]
		sim.Server.Names.Set({ ann = 1, bob = 2, cy = 3, dee = 4 })
		sim.Step(2)
		local calls = watch(sim.As(alice).Names)
		sim.Server.Names.Patch({ bob = 20, eve = 5 }, { "cy" })
		sim.Step(2)
		local last = calls[#calls]
		expect(sorted(last.Changed)).toEqual(sorted({ "bob", "cy", "eve" }))
		expect(last.Value.cy).toBe(nil)
		expect(last.Value.eve).toBe(5)
		expect(last.Previous.cy).toBe(3)
	end)

	it("cover every key that differs from the previous map, whatever the server did in the frame", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 8 })
		local alice = sim.Players[1]
		local map = {}
		for id = 1, 200 do
			map[id * 2] = slot(id, 0)
		end
		sim.Server.Inv.Set(table.clone(map))
		sim.Step(2)
		local calls = watch(sim.As(alice).Inv)
		local seen = 0
		for round = 1, 30 do
			for part = 1, 1 + round % 3 do
				local changes, removed = {}, {}
				for k = 1, 3 do
					local id = ((round * 37 + part * 11 + k * 5) % 260 + 1) * 2
					changes[id] = slot(round, part * 8 + k)
					map[id] = changes[id]
				end
				if round % 4 == 0 then
					local id = ((round * 13 + part) % 200 + 1) * 2
					if changes[id] == nil and map[id] ~= nil then
						removed[1] = id
						map[id] = nil
					end
				end
				sim.Server.Inv.Patch(changes, removed)
			end
			sim.Step(2)
			local last = calls[#calls]
			expect(last.Value).toEqual(map)
			expect(last.Changed ~= nil).toBe(true)
			local named = {}
			for _, key in last.Changed do
				expect(named[key]).toBe(nil) -- each key once
				named[key] = true
			end
			for key, entry in last.Value do
				if last.Previous[key] ~= entry then
					expect(named[key]).toBe(true)
					seen += 1
				end
			end
			for key in last.Previous do
				if last.Value[key] == nil then
					expect(named[key]).toBe(true)
					seen += 1
				end
			end
		end
		expect(seen > 100).toBe(true)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("are nil when the update started from another map than the one the observers hold", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 12 })
		local alice = sim.Players[1]
		sim.Server.Inv.Set({ [1] = slot(1, 1), [2] = slot(2, 2) })
		sim.Step(2)
		local calls = watch(sim.As(alice).Inv)
		for _, ms in Harness.Client(sim, alice).DefinesByName.IntegrationValueChangedKeys.Members do
			if ms.Record.Path == "Inv" then
				-- Simulate a client that missed the intervening update.
				ms.Value.Current = { [1] = slot(9, 9) }
			end
		end
		sim.Server.Inv.Patch({ [2] = slot(2, 3) })
		sim.Step(2)
		expect(#calls).toBe(2)
		expect(calls[2].Value).toEqual({ [1] = slot(1, 1), [2] = slot(2, 3) })
		expect(calls[2].Changed).toBe(nil)
	end)

	it("belong to their own update when the next one is read before the observers got the first", function()
		for _, mode in Harness.Modes do
			local sim = track.Loopback(Bundle, {
				Mode = mode,
				Seed = 14,
				Config = { Server = { OutboundBurst = 16384, OutboundBytesPerSecond = 500000 } },
			})
			local alice = sim.Players[1]
			sim.Server.Text.Set(table.create(24, "base"))
			sim.Step(3)
			local calls = watch(sim.As(alice).Text)
			local frames = Harness.CaptureS2C(sim, alice, "R")
			-- Leave room for one frame so the large update ends in the next frame
			-- alongside the small update.
			local session, now = Harness.Session(sim, alice), Harness.Server(sim).FrameNow
			session.Bucket.Tokens, session.Bucket.Last = 0, now
			session.Reserve.Tokens, session.Reserve.Last = 16000, now
			sim.Server.Text.Patch(table.create(18, string.rep("x", 1000)))
			sim.ServerNet.Flush()
			expect(session._ValueFrag ~= nil).toBe(true)
			sim.Server.Text.Patch({ [22] = "new" })
			sim.Step(8)
			expect({ #frames, #calls }).toEqual({ 2, 3 })
			expect(#calls[2].Changed).toBe(18)
			expect(table.find(calls[2].Changed, 22)).toBe(nil)
			expect(table.isfrozen(calls[2].Changed)).toBe(true)
			expect(calls[3].Changed).toEqual({ 22 })
		end
	end)

	it("leave out an entry whose new bytes a converter reads as the value it had", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 16 })
		local alice = sim.Players[1]
		sim.Server.Parity.Set(table.create(24, 1))
		sim.Step(3)
		local calls = watch(sim.As(alice).Parity)
		sim.Server.Parity.Patch({ [1] = 3, [5] = 2 })
		sim.Step(3)
		expect(#calls).toBe(2)
		expect(calls[2].Changed).toEqual({ 5 })
		-- Key 1 still has the same parity even when the patch also removes key 9.
		sim.Server.Parity.Patch({ [1] = 5, [5] = 3 }, { 9 })
		sim.Step(3)
		expect(#calls).toBe(3)
		expect(sorted(calls[3].Changed)).toEqual({ 5, 9 })
	end)

	it("are nil for an array, for a value without Delta and after a rejoin's keyframe", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 10 })
		local alice = sim.Players[1]
		sim.Server.List.Set({ slot(1, 1), slot(2, 2) })
		sim.Server.Plain.Set({ [1] = 1 })
		sim.Step(2)
		local list, plain = watch(sim.As(alice).List), watch(sim.As(alice).Plain)
		sim.Server.List.Set({ slot(1, 1), slot(2, 3) })
		sim.Server.Plain.Set({ [1] = 2 })
		sim.Step(2)
		expect(#list).toBe(2)
		expect(list[2].Changed).toBe(nil)
		expect(#plain).toBe(2)
		expect(plain[2].Changed).toBe(nil)
		expect(plain[2].Previous).toEqual({ [1] = 1 })
	end)
end)
