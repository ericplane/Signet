--!nonstrict
-- Delta replication must preserve the value across precedence changes, late joins and
-- fragmented keyframes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Runtime = Harness.Internal.Runtime
local t = Net.T

local Entity = t.Struct({
	id = t.U16,
	pos = t.Vector3(),
	rot = t.Vector3(t.Angle),
	hp = t.U8,
	alive = t.Bool,
	crouching = t.Bool,
	name = t.String(16),
	tag = t.Optional(t.String(8)),
})
local Item = t.Struct({ id = t.U32, kind = t.U16, count = t.U16 })
local Slot = t.Struct({ kind = t.U16, count = t.U16 })

local Bundle = Net.Define("IntegrationDeltaValues", {
	World = Net.Value(t.Array(Entity, 128), { Delta = true }),
	Hud = Net.Value({
		score = t.U32,
		speed = t.F32,
		heading = t.Angle,
		zone = t.Enum("Lobby", "Arena", "End"),
		ready = t.Bool,
		title = t.Optional(t.String(24)),
		gear = t.Array(t.U8, 8),
	}, { Delta = true, Default = { score = 1, speed = 0, heading = 0, zone = "Lobby", ready = false, gear = {} } }),
	Bag = Net.Value(t.Array(Item, 4096), { Delta = true }),
	Plain = Net.Value(t.Array(Entity, 128)),
	Ids = Net.Value(t.Array(t.U16, 64), { Delta = true }),
	Inv = Net.Value(t.Map(t.U32, Slot, 4096), { Delta = true }),
	Tags = Net.Value(t.Map(t.String(12), t.U8, 32), { Delta = true }),
	Note = Net.ToClient(t.U8),
	Dump = Net.ToClient(t.Buffer(60000)),
})
local Record = Harness.Internal.BundleRecord(Bundle)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function observe(face)
	local seen = {}
	face.Observe(function(value)
		table.insert(seen, value)
	end)
	return seen
end

local function entity(i: number, x: number)
	return {
		id = i,
		pos = Vector3.new(x, 2 * i, -x),
		rot = Vector3.new(0.5, x / 100, 0),
		hp = 100 - i,
		alive = i % 2 == 0,
		crouching = false,
		name = `e{i}`,
		tag = if i % 3 == 0 then "red" else nil,
	}
end

local function world(n: number, x: number)
	local list = table.create(n)
	for i = 1, n do
		list[i] = entity(i, x + i)
	end
	return list
end

local function bag(n: number, seed: number)
	local list = table.create(n)
	for i = 1, n do
		list[i] = { id = i, kind = 1 + (i * seed) % 500, count = 1 + (i + seed) % 99 }
	end
	return list
end

-- A plain Net.Value gives the client's view after positions round to f32 and
-- angles are quantised.
local function decoded(sim, value)
	sim.Server.Plain.Set(value)
	sim.Step(2)
	return sim.As(sim.Players[1]).Plain.Get()
end

-- The count starts at one for a keyframe. A missing count means the next record
-- must be a keyframe.
local function held(sim, path: string, player)
	local ms = Runtime.Member(Harness.Server(sim), Record.ByPath[path])
	local h = ms.Value._Held[player]
	return if h ~= nil and h.Line ~= nil then h.Ctr else nil
end

local function rx(sim, path: string, player)
	return Runtime.Member(Harness.Client(sim, player), Record.ByPath[path]).Value._DeltaRx
end

for _, mode in Harness.Modes do
	describe(`Delta = true values in Mode {mode}`, function()
		it("installs a keyframe on join and follows Set with deltas, equal to a plain value", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local client = sim.As(alice)
			expect(client.World.Get()).toEqual({})
			expect(client.Hud.Get().score).toBe(1)
			expect(held(sim, "World", alice)).toBe(1)
			local seen = observe(client.World)
			for step = 1, 6 do
				local value = world(10 + step, step * 3)
				sim.Server.World.Set(value)
				sim.Step(2)
				expect(client.World.Get()).toEqual(decoded(sim, value))
				expect(held(sim, "World", alice)).toBe(step)
			end
			expect(#seen).toBe(7)
			local hud =
				{ score = 99, speed = 1.5, heading = 1, zone = "Arena", ready = true, title = "x", gear = { 1, 2 } }
			sim.Server.Hud.Set(hud)
			sim.Step(2)
			expect(client.Hud.Get().score).toBe(99)
			expect(client.Hud.Get().zone).toBe("Arena")
			expect(client.Hud.Get().ready).toBe(true)
			expect(client.Hud.Get().gear).toEqual({ 1, 2 })
			hud.title = nil
			hud.ready = false
			sim.Server.Hud.Set(hud)
			sim.Server.Ids.Set({ 5, 6, 7 })
			sim.Step(2)
			expect(client.Hud.Get().title).toBeNil()
			expect(client.Hud.Get().ready).toBe(false)
			expect(client.Ids.Get()).toEqual({ 5, 6, 7 })
			sim.Server.Ids.Set({ 5, 9 })
			sim.Step(2)
			expect(client.Ids.Get()).toEqual({ 5, 9 })
			local count = #seen
			sim.Server.World.Set(sim.Server.World.Get())
			sim.Step(2)
			-- An equal Set must leave observers quiet.
			expect(#seen).toBe(count)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("gives a late joiner the exact current state, and Sets coalesced across versions", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			for step = 1, 5 do
				sim.Server.World.Set(world(20, step))
				sim.Step(1)
			end
			for step = 6, 9 do
				sim.Server.World.Set(world(20 + step, step))
			end
			sim.Step(2)
			local bob = sim.AddPlayer()
			sim.Step(4)
			local want = decoded(sim, world(29, 9))
			expect(sim.As(alice).World.Get()).toEqual(want)
			expect(sim.As(bob).World.Get()).toEqual(want)
			expect(held(sim, "World", bob)).toBe(1)
			sim.Server.World.Set(world(12, 40))
			sim.Step(2)
			want = decoded(sim, world(12, 40))
			expect(sim.As(alice).World.Get()).toEqual(want)
			expect(sim.As(bob).World.Get()).toEqual(want)
			expect(held(sim, "World", bob)).toBe(2)
		end)

		it("switches lines: a first SetFor or SetForGroup as a delta, ClearFor and membership a keyframe", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 3 })
			local a, b, c = sim.Players[1], sim.Players[2], sim.Players[3]
			local team = sim.ServerNet.Group("IntegrationDeltaTeam")
			team:Add(b)
			team:Add(c)
			local function hud(score)
				return { score = score, speed = score / 2, heading = 0, zone = "Arena", ready = false, gear = {} }
			end
			sim.Server.Hud.Set(hud(100))
			sim.Step(2)
			sim.Server.Hud.Set(hud(101))
			sim.Step(2)
			expect(held(sim, "Hud", c)).toBe(2)
			sim.Server.Hud.SetForGroup(team, hud(200))
			sim.Server.Hud.SetFor(c, hud(300))
			sim.Step(2)
			expect(sim.As(a).Hud.Get().score).toBe(101)
			expect(sim.As(b).Hud.Get().score).toBe(200)
			expect(sim.As(c).Hud.Get().score).toBe(300)
			expect(held(sim, "Hud", b)).toBe(3)
			expect(held(sim, "Hud", c)).toBe(3)
			sim.Server.Hud.SetFor(c, hud(301))
			sim.Server.Hud.SetForGroup(team, hud(201))
			sim.Step(2)
			expect(held(sim, "Hud", c)).toBe(4)
			expect(held(sim, "Hud", b)).toBe(4)
			expect(sim.As(c).Hud.Get().score).toBe(301)
			sim.Server.Hud.ClearFor(c)
			sim.Step(2)
			expect(sim.As(c).Hud.Get().score).toBe(201)
			expect(held(sim, "Hud", c)).toBe(1)
			team:Remove(b)
			sim.Step(2)
			expect(sim.As(b).Hud.Get().score).toBe(101)
			expect(sim.As(b).Hud.Get().speed).toBe(50.5)
			-- Changing membership sends nothing when the player still
			-- sees the same line.
			local other = sim.ServerNet.Group("IntegrationDeltaOther")
			sim.Server.Hud.SetForGroup(other, hud(7))
			local seen = observe(sim.As(c).Hud)
			sim.Server.Hud.SetForGroup(team, hud(202))
			sim.Step(2)
			local before = #seen
			local ctr = held(sim, "Hud", c)
			other:Add(c)
			sim.Step(2)
			expect(#seen).toBe(before)
			expect(held(sim, "Hud", c)).toBe(ctr)
			expect(sim.As(c).Hud.Get().score).toBe(202)
		end)

		it("sends a fragmented keyframe of a 4,000-item array and then deltas of a few bytes", function()
			-- With a 16 KB burst no frame can hold the 22 KB keyframe, so it must
			-- arrive in fragments.
			local sim = track.Loopback(Bundle, { Mode = mode, Config = { Server = { OutboundBurst = 16384 } } })
			local alice = sim.Players[1]
			local items = bag(4000, 3)
			local session = Harness.Session(sim, alice)
			expect(session._ValueStream).toBeNil()
			sim.Server.Bag.Set(items)
			Harness.StepUntil(sim, function()
				return #sim.As(alice).Bag.Get() == 4000
			end, 60, "the fragmented keyframe")
			expect(session._ValueStream).never.toBeNil()
			expect(sim.As(alice).Bag.Get()).toEqual(items)
			expect(held(sim, "Bag", alice)).toBe(1)
			sim.Run(1)
			local frames = Harness.CaptureS2C(sim, alice, "R")
			local changed = table.clone(items)
			changed[17] = { id = 17, kind = 9, count = 1 }
			changed[3999] = { id = 5000, kind = 2, count = 2 }
			sim.Server.Bag.Set(changed)
			sim.Step(2)
			expect(sim.As(alice).Bag.Get()).toEqual(changed)
			local bytes = 0
			for _, f in frames do
				bytes += buffer.len(f)
			end
			-- Only two changed items travel with the frame header, id and lead byte.
			expect(bytes < 80).toBe(true)
			expect(held(sim, "Bag", alice)).toBe(2)
			local bob = sim.AddPlayer()
			sim.Run(3)
			expect(sim.As(bob).Bag.Get()).toEqual(changed)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("releases the versions a departed player held", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local line = Runtime.Member(Harness.Server(sim), Record.ByPath.World).Value._Main
			sim.Server.World.Set(world(6, 1))
			sim.Step(2)
			local ver = line.Ver
			expect(line.Holders[ver]).toBe(2)
			sim.RemovePlayer(bob)
			expect(line.Holders[ver]).toBe(1)
			sim.Server.World.Set(world(6, 2))
			sim.Step(2)
			expect(held(sim, "World", alice)).toBe(2)
			expect(line.Holders[ver]).toBeNil()
			expect(next(line.Imgs)).toBeNil()
			expect(line.Holders[line.Ver]).toBe(1)
		end)

		it("keeps no reference to a departed player", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 1 })
			local bob = sim.Players[1]
			sim.Server.World.Set(world(6, 1))
			sim.Step(2)
			sim.Server.World.Set(world(6, 2)) -- one more update waiting
			local seen, found = {}, 0
			local function walk(at)
				if at == bob then
					found += 1
				elseif type(at) == "table" and not seen[at] then
					seen[at] = true
					for k, v in at do
						walk(k)
						walk(v)
					end
				end
			end
			local state = Harness.Server(sim).Values
			local function count()
				table.clear(seen)
				found = 0
				for _, ms in state.Members do
					walk(ms.Value)
				end
				walk(state.Pending)
				return found
			end
			expect(count() > 0).toBe(true)
			sim.RemovePlayer(bob)
			expect(count()).toBe(0)
			expect(state.PendingN).toBe(0)
		end)

		it(
			"keyed maps: inserts, removals and per-key updates, line switches and a late joiner's exact state",
			function()
				local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
				local alice, bob = sim.Players[1], sim.Players[2]
				local client = sim.As(alice)
				expect(client.Inv.Get()).toEqual({})
				local seen = observe(client.Inv)
				local inv = {}
				for id = 1, 50 do
					inv[id * 7] = { kind = id, count = id % 9 }
				end
				sim.Server.Inv.Set(inv)
				sim.Step(2)
				expect(client.Inv.Get()).toEqual(inv)
				expect(held(sim, "Inv", alice)).toBe(1)
				local function update(mutate)
					local nextInv = table.clone(inv)
					mutate(nextInv)
					inv = nextInv
					sim.Server.Inv.Set(inv)
					sim.Step(2)
					expect(client.Inv.Get()).toEqual(inv)
					expect(sim.As(bob).Inv.Get()).toEqual(inv)
				end
				update(function(n)
					n[14] = { kind = 2, count = 8 }
				end)
				update(function(n)
					n[21] = nil
				end)
				update(function(n)
					n[1000] = { kind = 9, count = 9 }
				end)
				update(function(n)
					n[7] = nil
					n[8] = { kind = 1, count = 1 }
					n[350] = { kind = 50, count = 0 }
				end)
				expect(held(sim, "Inv", alice)).toBe(5)
				expect(#seen).toBe(6)
				local carol = sim.AddPlayer()
				sim.Step(4)
				expect(sim.As(carol).Inv.Get()).toEqual(inv)
				expect(held(sim, "Inv", carol)).toBe(1)
				-- SetFor moves Bob to his own line and ClearFor returns him to the
				-- shared line. Each switch needs a keyframe.
				sim.Server.Inv.SetFor(bob, { [1] = { kind = 1, count = 1 } })
				sim.Step(2)
				expect(sim.As(bob).Inv.Get()).toEqual({ [1] = { kind = 1, count = 1 } })
				expect(held(sim, "Inv", bob)).toBe(1)
				sim.Server.Inv.SetFor(bob, { [1] = { kind = 1, count = 2 }, [2] = { kind = 2, count = 2 } })
				sim.Step(2)
				expect(held(sim, "Inv", bob)).toBe(2)
				sim.Server.Inv.ClearFor(bob)
				sim.Step(2)
				expect(sim.As(bob).Inv.Get()).toEqual(inv)
				expect(held(sim, "Inv", bob)).toBe(1)
				-- A read-only map can reuse the same table for an unchanged entry.
				local got = client.Inv.Get()
				expect(table.isfrozen(got)).toBe(true)
				expect(table.isfrozen(got[14])).toBe(true)
				update(function(n)
					n[14] = { kind = 2, count = 9 }
				end)
				local now = client.Inv.Get()
				expect(now[350]).toBe(got[350])
				expect(now[14] == got[14]).toBe(false)
				expect(got[14].count).toBe(8)
				-- String keys travel as their encoded bytes.
				sim.Server.Tags.Set({ red = 1, blue = 2, ["a longer key"] = 3 })
				sim.Step(2)
				sim.Server.Tags.Set({ red = 1, green = 4, ["a longer key"] = 5 })
				sim.Step(2)
				expect(client.Tags.Get()).toEqual({ red = 1, green = 4, ["a longer key"] = 5 })
				expect(held(sim, "Tags", alice)).toBe(2)
				for _, player in { alice, bob, carol } do
					expect(#sim.Violations(player)).toBe(0)
				end
			end
		)

		it(
			"a map changed in place and Set again reaches every player exactly; an override leaves the line's Snap",
			function()
				local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
				local alice, bob = sim.Players[1], sim.Players[2]
				local inv = {}
				for id = 1, 300 do
					inv[id] = { kind = id, count = id % 50 }
				end
				sim.Server.Inv.Set(inv)
				sim.Step(2)
				local vs = Runtime.Member(Harness.Server(sim), Record.ByPath.Inv).Value
				for round = 1, 10 do
					inv[200 + round].count += 1
					inv[round * 7] = nil
					inv[1000 + round] = { kind = 1, count = round }
					sim.Server.Inv.Set(inv)
					sim.Step(2)
					expect(sim.As(alice).Inv.Get()).toEqual(inv)
					expect(sim.As(bob).Inv.Get()).toEqual(inv)
					expect(held(sim, "Inv", alice)).toBe(round + 1)
					expect(vs._Main.Img.Snap).never.toBeNil()
					expect(vs._Main.Img.From).never.toBeNil() -- patched from the previous image
				end
				-- The first override uses the latest shared image as a hint. That image
				-- must keep its Snap.
				local snap = vs._Main.Img.Snap
				sim.Server.Inv.SetFor(bob, { [2] = { kind = 2, count = 9 } })
				expect(vs._Main.Img.Snap).toBe(snap)
				sim.Step(2)
				expect(sim.As(bob).Inv.Get()).toEqual({ [2] = { kind = 2, count = 9 } })
				inv[2].count = 40
				sim.Server.Inv.Set(inv)
				sim.Step(2)
				expect(sim.As(alice).Inv.Get()).toEqual(inv)
				sim.Server.Inv.ClearFor(bob)
				sim.Step(2)
				expect(sim.As(bob).Inv.Get()).toEqual(inv)
				local carol = sim.AddPlayer()
				sim.Step(4)
				expect(sim.As(carol).Inv.Get()).toEqual(inv)
				for _, player in { alice, bob, carol } do
					expect(#sim.Violations(player)).toBe(0)
				end
			end
		)

		it("a 4,000-entry map: a fragmented keyframe, then a delta of a few bytes", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Config = { Server = { OutboundBurst = 16384 } } })
			local alice = sim.Players[1]
			local items = {}
			for id = 1, 4000 do
				items[id] = { kind = 1 + (id * 3) % 500, count = 1 + id % 99 }
			end
			local session = Harness.Session(sim, alice)
			expect(session._ValueStream).toBeNil()
			sim.Server.Inv.Set(items)
			sim.Run(3)
			expect(session._ValueStream).never.toBeNil()
			expect(sim.As(alice).Inv.Get()).toEqual(items)
			expect(held(sim, "Inv", alice)).toBe(1)
			local frames = Harness.CaptureS2C(sim, alice, "R")
			local changed = table.clone(items)
			changed[17] = { kind = 9, count = 1 }
			changed[2500] = { kind = changed[2500].kind, count = 3 }
			changed[3999] = nil
			changed[5000] = { kind = 2, count = 2 }
			sim.Server.Inv.Set(changed)
			sim.Step(2)
			expect(sim.As(alice).Inv.Get()).toEqual(changed)
			local bytes = 0
			for _, f in frames do
				bytes += buffer.len(f)
			end
			-- The frame includes the id and lead byte, two updates, one
			-- removal and one insertion.
			expect(bytes < 80).toBe(true)
			expect(held(sim, "Inv", alice)).toBe(2)
			local bob = sim.AddPlayer()
			sim.Run(3)
			expect(sim.As(bob).Inv.Get()).toEqual(changed)
			-- A large removal list can cost more bytes than a fresh keyframe.
			local function shrinkTo(map)
				table.clear(frames)
				sim.Server.Inv.Set(map)
				sim.Step(2)
				expect(sim.As(alice).Inv.Get()).toEqual(map)
				expect(sim.As(bob).Inv.Get()).toEqual(map)
				local sent = 0
				for _, f in frames do
					sent += buffer.len(f)
				end
				return sent
			end
			expect(shrinkTo({ [9] = { kind = 1, count = 1 } }) < 60).toBe(true)
			expect(held(sim, "Inv", alice)).toBe(1)
			sim.Server.Inv.Set(items)
			sim.Run(3)
			expect(shrinkTo({}) < 60).toBe(true)
			expect(held(sim, "Inv", alice)).toBe(1)
			expect(held(sim, "Inv", bob)).toBe(1)
		end)

		it("hands out read-only values: unchanged elements are the same tables, nested tables are frozen", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local client = sim.As(sim.Players[1])
			sim.Server.World.Set(world(4, 1))
			sim.Step(2)
			local got = client.World.Get()
			expect(table.isfrozen(got)).toBe(true)
			expect(function()
				got[1].hp = 0
			end).toThrow()
			expect(function()
				got[2] = nil
			end).toThrow()
			local nextValue = world(4, 1)
			nextValue[3].hp = 7
			sim.Server.World.Set(nextValue)
			sim.Step(2)
			local now = client.World.Get()
			expect(now).toEqual(decoded(sim, nextValue))
			expect(now[1]).toBe(got[1])
			expect(now[3] == got[3]).toBe(false)
			expect(got[3].hp).toBe(97)
			local hud = { score = 5, speed = 0, heading = 0, zone = "Lobby", ready = false, gear = { 4, 5 } }
			sim.Server.Hud.Set(hud)
			sim.Step(2)
			expect(table.isfrozen(client.Hud.Get())).toBe(true)
			expect(table.isfrozen(client.Hud.Get().gear)).toBe(true)
			local copy = table.clone(client.Hud.Get())
			copy.score = 6
			expect(client.Hud.Get().score).toBe(5)
		end)

		-- Keeping all keys allows an update in place. Earlier values
		-- must still be readable.
		it("two maps' same-keys updates in one frame, two players: exact, earlier values untouched", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local bob = sim.AddPlayer()
			local inv, tags = {}, {}
			for id = 1, 300 do
				inv[id] = { kind = id, count = id % 99 }
			end
			for i = 1, 20 do
				tags[`t{i}`] = i
			end
			sim.Server.Inv.Set(inv)
			sim.Server.Tags.Set(tags)
			sim.Run(3)
			for round = 1, 6 do
				local seenInv, seenTags = {}, {}
				for p, player in { sim.Players[1], bob } do
					seenInv[p], seenTags[p] = sim.As(player).Inv.Get(), sim.As(player).Tags.Get()
				end
				local nextInv, nextTags = table.clone(inv), table.clone(tags)
				for id = round, 300, 37 do
					nextInv[id] = { kind = inv[id].kind, count = (inv[id].count + round) % 65536 }
				end
				nextTags[`t{round}`] = (tags[`t{round}`] + 100) % 256
				sim.Server.Inv.Set(nextInv)
				sim.Server.Tags.Set(nextTags)
				sim.Step(2)
				for p, player in { sim.Players[1], bob } do
					local gotInv = sim.As(player).Inv.Get()
					expect(gotInv).toEqual(nextInv)
					expect(sim.As(player).Tags.Get()).toEqual(nextTags)
					expect(seenInv[p]).toEqual(inv)
					expect(seenTags[p]).toEqual(tags)
					expect(gotInv[round + 1]).toBe(seenInv[p][round + 1])
					expect(gotInv[round] == seenInv[p][round]).toBe(false)
					expect(held(sim, "Inv", player)).toBe(round + 1)
				end
				inv, tags = nextInv, nextTags
			end
		end)
	end)
end

describe("refusal and keyframes after a resync", function()
	it("refuses a delta whose base the client does not hold, asks for fresh keys and heals with keyframes", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		sim.Server.World.Set(world(8, 0))
		sim.Step(2)
		sim.Server.World.Set(world(8, 1))
		sim.Step(2)
		local state = rx(sim, "World", alice)
		expect(state.Held).toBe(2)
		local one, two, three = decoded(sim, world(8, 1)), decoded(sim, world(8, 2)), decoded(sim, world(8, 3))
		-- Simulate a client that loses the image the server believes it holds.
		state.Held = 77
		sim.Server.World.Set(world(8, 2))
		Harness.StepUntil(sim, function()
			return Harness.Security(client).Resync.Sent == 1
		end, 10, "the RESYNC")
		expect(sim.As(alice).World.Get()).toEqual(one)
		expect(rx(sim, "World", alice).Held).toBe(0)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice) and client.Client.State == "Ready" and held(sim, "World", alice) == 1
		end, 600, "fresh keys and a keyframe")
		sim.Step(4)
		expect(sim.As(alice).World.Get()).toEqual(two)
		expect(held(sim, "World", alice)).toBe(1)
		sim.Server.World.Set(world(8, 3))
		sim.Step(2)
		expect(sim.As(alice).World.Get()).toEqual(three)
		expect(held(sim, "World", alice)).toBe(2)
		expect(Harness.Security(Harness.Server(sim)).Resync.Honoured).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("a refusal inside the RESYNC cooldown asks again when it ends, with no further Set", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		sim.Server.World.Set(world(8, 0))
		sim.Step(2)
		sim.Server.World.Set(world(8, 1))
		sim.Step(2)
		-- The first fault triggers an immediate resync.
		rx(sim, "World", alice).Held = 77
		sim.Server.World.Set(world(8, 2))
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice) and client.Client.State == "Ready" and held(sim, "World", alice) == 1
		end, 600, "fresh keys and a keyframe")
		expect(Harness.Security(client).Resync.Sent).toBe(1)
		-- Ten seconds puts the second fault inside the client's 65-second cooldown.
		sim.Run(10)
		rx(sim, "World", alice).Held = 77
		sim.Server.World.Set(world(8, 3))
		sim.Step(2)
		expect(Harness.Security(client).Resync.Sent).toBe(1) -- still in cooldown
		expect(sim.As(alice).World.Get()).toEqual(decoded(sim, world(8, 2)))
		-- No further Set prompts a retry. The request must leave when the cooldown
		-- ends.
		sim.Run(60)
		expect(Harness.Security(client).Resync.Sent).toBe(2)
		expect(client.Client.State).toBe("Ready")
		expect(sim.As(alice).World.Get()).toEqual(decoded(sim, world(8, 3)))
		expect(held(sim, "World", alice)).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("re-installs with keyframes after BacklogHard", function()
		local sim = track.Loopback(Bundle, {
			Mode = "Integrity",
			Config = { Server = { BacklogSoft = 65536, BacklogHard = 262144 } },
		})
		local alice = sim.Players[1]
		sim.Server.World.Set(world(6, 0))
		sim.Step(2)
		sim.Server.World.Set(world(6, 1))
		sim.Step(2)
		expect(held(sim, "World", alice)).toBe(2)
		sim.ServerNet.Server.SetBudget(alice, 1024)
		for i = 1, 8 do
			-- These sends queue 400 KB behind a budget of 1 KB per second.
			sim.Server.Dump.Fire(alice, Harness.Noise(50000, i))
		end
		sim.Step(3)
		expect(held(sim, "World", alice)).toBe(1)
		sim.ServerNet.Server.SetBudget(alice, 65536)
		sim.Server.World.Set(world(6, 2))
		sim.Run(4)
		expect(sim.As(alice).World.Get()).toEqual(decoded(sim, world(6, 2)))
		expect(held(sim, "World", alice)).toBe(2)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("hot reload", function()
	-- Runtime.rebind keeps the MemberState and replaces its record. When the member
	-- hash changes, Values.Rebind must encode the stored values again so nobody gets
	-- the previous layout.
	local A = t.Struct({ a = t.U8 })
	local AB = t.Struct({ a = t.U8, b = t.U16 })
	local function define(shape, options)
		return Net.Define("IntegrationDeltaHot", { V = Net.Value(shape, options), Mark = Net.Value(t.U8) })
	end
	for _, case in
		{
			{ "the schema changes", A, { Delta = true }, AB, { Delta = true }, { a = 0, b = 0 }, { a = 7, b = 300 } },
			{ "Delta is turned on", A, nil, A, { Delta = true }, { a = 5 }, { a = 7 } },
			{ "Delta is turned off", A, { Delta = true }, A, nil, { a = 5 }, { a = 7 } },
		}
	do
		it(`gives a player who joins after a reload where {case[1]} the new layout`, function()
			local sim = track.Loopback(define(case[2], case[3]), { Mode = "Integrity", Players = 0, Manual = true })
			sim.Server.V.Set({ a = 5 })
			sim.Step(1)
			local newer = Harness.Internal.BundleRecord(define(case[4], case[5]))
			local server = Harness.Server(sim)
			Runtime.Register(server, newer)
			local faces = Harness.Internal.Faces.Build(server, newer, "Server")
			expect(faces.V.Get()).toEqual(case[6])
			local bob = sim.AddPlayer({ LoadDelay = 0.1 })
			local client = Harness.Client(sim, bob)
			Runtime.Register(client, newer)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, bob)
			end, 600, "bob's handshake")
			sim.Step(2)
			local mine = Harness.Internal.Faces.Build(client, newer, "Client")
			expect(mine.V.Get()).toEqual(case[6])
			faces.V.Set(case[7])
			sim.Step(2)
			expect(mine.V.Get()).toEqual(case[7])
			expect(#sim.Violations(bob)).toBe(0)
		end)
	end

	it("keeps a delta value's line when the reloaded member is unchanged", function()
		local Wide = t.Struct({ a = t.U8, b = t.U32, c = t.U32 })
		local sim = track.Loopback(define(Wide, { Delta = true }), { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.V.Set({ a = 5, b = 1e6, c = 2e6 })
		sim.Step(2)
		sim.Server.V.Set({ a = 6, b = 1e6, c = 2e6 })
		sim.Step(2)
		local newer = Harness.Internal.BundleRecord(define(Wide, { Delta = true }))
		local server = Harness.Server(sim)
		Runtime.Register(server, newer)
		local ms = Runtime.Member(server, newer.ByPath.V)
		expect(ms.Value._Held[alice].Ctr).toBe(2)
		-- An unchanged hash leaves nothing to resend.
		expect((server.Values.Pending[alice] or {})[ms]).toBeNil()
		Harness.Internal.Faces.Build(server, newer, "Server").V.Set({ a = 9, b = 1e6, c = 2e6 })
		sim.Step(2)
		expect(ms.Value._Held[alice].Ctr).toBe(3)
		expect(sim.As(alice).V.Get()).toEqual({ a = 9, b = 1e6, c = 2e6 })
	end)
end)

-- A converter can call Set again while the outer delta is still encoding.
describe("a Set nested in a delta value's Set", function()
	local nested: (() -> ())? = nil
	local W = t.Wrap(t.U8, function(v)
		local f = nested
		if f ~= nil then
			nested = nil
			f()
		end
		return v
	end, function(v)
		return v
	end)
	local Nest = Net.Define("IntegrationDeltaNested", {
		A = Net.Value(t.Array(t.Struct({ a = t.U8, w = W }), 64), { Delta = true }),
		B = Net.Value(t.Array(t.U16, 64), { Delta = true }),
	})

	it("leaves every client and a late joiner exact, for another value or the same one", function()
		local sim = track.Loopback(Nest, { Mode = Harness.Modes[1] })
		local alice = sim.Players[1]
		local listA, listB = {}, {}
		for i = 1, 30 do
			listA[i] = { a = i, w = i }
		end
		for i = 1, 40 do
			listB[i] = i
		end
		sim.Server.A.Set(listA)
		sim.Server.B.Set(listB)
		sim.Step(3)
		local newA, newB = table.clone(listA), table.clone(listB)
		newA[1] = { a = 100, w = 1 }
		-- Its toWire calls Set on B between two patched elements.
		newA[5] = { a = 5, w = 50 }
		newA[10] = { a = 77, w = 10 }
		newB[1], newB[2] = 999, 998
		nested = function()
			sim.Server.B.Set(newB)
		end
		sim.Server.A.Set(newA)
		sim.Step(3)
		expect(nested).toBe(nil)
		expect(sim.As(alice).A.Get()).toEqual(newA)
		expect(sim.As(alice).B.Get()).toEqual(newB)
		-- When toWire calls Set on the same value, the outer Set finishes last.
		local inner, outer = table.clone(newA), table.clone(newA)
		inner[2] = { a = 2, w = 20 }
		outer[3], outer[4] = { a = 3, w = 30 }, { a = 44, w = 4 }
		nested = function()
			sim.Server.A.Set(inner)
		end
		sim.Server.A.Set(outer)
		sim.Step(3)
		local bob = sim.AddPlayer()
		sim.Step(4)
		for _, player in { alice, bob } do
			expect(sim.As(player).A.Get()).toEqual(outer)
			expect(sim.As(player).B.Get()).toEqual(newB)
			expect(#sim.Violations(player)).toBe(0)
		end
		local last = table.clone(outer)
		last[4] = { a = 4, w = 4 }
		sim.Server.A.Set(last)
		sim.Step(3)
		expect(sim.As(alice).A.Get()).toEqual(last)
		expect(sim.As(bob).A.Get()).toEqual(last)
	end)
end)
