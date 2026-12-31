--!nonstrict
-- Large records must still drain under broadcast debt. These cases also check sends
-- during a flush and unreliable members with two-byte IDs.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local MockNet = Harness.MockNet
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Heavy = Net.Define("S1RegHeavy", {
	Snapshot = Net.ToClient(t.Buffer(2400)),
	Big = Net.ToClient(t.Buffer(40000)),
	Small = Net.ToClient(t.U16),
	Fetch = Net.Call(t.U8, t.Buffer(40000)),
	Map = Net.Value(t.Buffer(40000)),
	Round = Net.Value(t.U16),
})

local BLOB = Harness.Noise(2200, 1)
-- A 2.2 KB FireAll every frame costs about 4 times the 32 KB/s budget. After 150 frames
-- the main bucket stays at its floor.
local LOAD_FRAMES = 150

-- Put all four players at the debt floor before a large unicast send.
local function underDebt(act: (sim: any, alice: any) -> (), frames: number): (any, any)
	local sim = track.Loopback(Heavy, { Mode = "Integrity", Players = 4 })
	local logs = Harness.Logs() -- expect BROADCAST_OVER_BUDGET
	local alice = sim.Players[1]
	for frame = 1, LOAD_FRAMES + frames do
		sim.Server.Snapshot.FireAll(BLOB)
		if frame == LOAD_FRAMES then
			local session = Harness.Session(sim, alice)
			expect(session.Bucket.Tokens <= 0).toBe(true)
			act(sim, alice)
		end
		Harness.Frames(sim, 1)
	end
	logs.Stop()
	return sim, alice
end

describe("a unicast record above 16 KB under broadcast debt", function()
	for _, size in { 20000, 30000 } do
		it(`delivers a {size} B Fire and every record behind it`, function()
			local gotBig, smalls, firedAt, gotAt = 0, 0, nil, nil
			local sim, alice
			sim, alice = underDebt(function(s, p)
				s.As(p).Big.On(function(value)
					gotBig += 1
					gotAt = MockNet.Now(s._MockNet)
					expect(buffer.len(value)).toBe(size)
				end)
				s.As(p).Small.On(function()
					smalls += 1
				end)
				firedAt = MockNet.Now(s._MockNet)
				s.Server.Big.Fire(p, Harness.Noise(size, 2))
				for i = 1, 5 do
					s.Server.Small.Fire(p, i)
				end
			end, 300)
			expect(gotBig).toBe(1)
			expect(smalls).toBe(5)
			expect(gotAt - firedAt < 3).toBe(true)
			expect(Harness.Session(sim, alice).BacklogBytes).toBe(0)
		end)
	end

	it("delivers a 20 KB call reply (RPC_RES rides the same reliable FIFO)", function()
		local result
		underDebt(function(s, p)
			s.Server.Fetch.Handle(function()
				return Harness.Noise(20000, 3)
			end)
			local client = s.As(p)
			s.Spawn(function()
				result = client.Fetch.Invoke(1)
			end)
		end, 300)
		expect(result ~= nil and buffer.len(result)).toBe(20000)
	end)
end)

describe("a value above 16 KB under broadcast debt", function()
	it("installs a 20 KB value and the value set after it", function()
		local sim, alice = underDebt(function(s)
			s.Server.Map.Set(Harness.Noise(20000, 4))
			s.Server.Round.Set(7)
		end, 300)
		local map = sim.As(alice).Map.Get()
		expect(map ~= nil and buffer.len(map)).toBe(20000)
		expect(sim.As(alice).Round.Get()).toBe(7)
	end)
end)

local Nested = Net.Define("S1RegNested", {
	Dump = Net.ToClient(t.Buffer(60000)),
	Note = Net.ToClient(t.U16),
})

describe("Net.Flush from user code the flush runs", function()
	for victim = 1, 3 do
		it(`keeps the marks of sends made after it (victim {victim})`, function()
			local sim = track.Loopback(Nested, {
				Mode = "Integrity",
				Players = 3,
				Config = { Server = { BacklogSoft = 65536, BacklogHard = 262144 } },
			})
			local alice = sim.Players[victim]
			local others = {}
			for _, p in sim.Players do
				if p ~= alice then
					table.insert(others, p)
				end
			end
			sim.Step(10)
			local got = {}
			for _, p in others do
				sim.As(p).Note.On(function()
					got[p] = got[p] or MockNet.Now(sim._MockNet)
				end)
			end
			local firedAt = nil
			-- OnResyncNeeded runs inside the player walk, where its handler can send
			-- again.
			sim.ServerNet.Server.OnResyncNeeded(function()
				if firedAt ~= nil then
					return
				end
				sim.ServerNet.Flush()
				firedAt = MockNet.Now(sim._MockNet)
				for _, p in others do
					sim.Server.Note.Fire(p, 5)
				end
			end)
			sim.ServerNet.Server.SetBudget(alice, 1024)
			for i = 1, 8 do
				sim.Server.Dump.Fire(alice, Harness.Noise(50000, i))
			end
			Harness.Frames(sim, 60)
			expect(firedAt).never.toBeNil()
			for _, p in others do
				expect(got[p]).never.toBeNil()
				-- Delivery must follow the next flush, well before the 30-frame safety
				-- pass.
				expect(got[p] - firedAt <= 3 / 60 + 1e-6).toBe(true)
			end
		end)
	end
end)

-- The first 95 reliable members fill automatic hot IDs 1 through 95. The next define
-- has 33 unreliable members, all Hot. They cannot fit the 32 reserved IDs, so the block
-- needs two-byte IDs from the cold pool.
local fill = {}
for i = 1, 95 do
	fill["E" .. i] = Net.ToServer(t.U8)
end
local Fill = Net.Define("S1RegFill", fill)
local move = {}
for i = 1, 32 do
	move["M" .. i] = Net.ToServer(t.U8, { Delivery = "Unreliable" })
end
move.Big = Net.ToServer(t.String(946), { Delivery = "Unreliable" })
local Move = Net.Define("S1RegMove", move)

describe("a max-size unreliable record with a cold id", function()
	it("Net.Define refuses a record that fits one datagram only with a 1-byte id", function()
		expect(function()
			Net.Define("S1RegTight", { Big = Net.ToServer(t.String(947), { Delivery = "Unreliable" }) })
		end).toThrow("must fit one datagram")
	end)

	it("delivers the largest record Net.Define accepts under TagBytes 8 with a 2-byte id", function()
		local sim =
			track.Loopback(Fill, { Mode = "Integrity", Defines = { Move }, Config = { Profile = { TagBytes = 8 } } })
		local alice = sim.Players[1]
		local big
		for _, ms in Harness.Server(sim).Members do
			if ms.FullName == "S1RegMove.Big" then
				big = ms
			end
		end
		expect(big.GlobalC2S >= 128).toBe(true) -- two-byte ID outside the hot pool
		local got = 0
		sim.ServerOf(Move).Big.On(function(_, value)
			got += 1
			expect(#value).toBe(946)
		end)
		for _ = 1, 5 do
			sim.AsOf(Move, alice).Big.Fire(string.rep("x", 946))
			sim.Step(1)
		end
		sim.Step(5)
		expect(got).toBe(5)
		expect(Harness.Client(sim, alice).Stats.Security.DgramShed).toBe(0)
	end)
end)
