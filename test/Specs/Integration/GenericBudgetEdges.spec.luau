--!nonstrict
-- Reused streams must start each encode with the right generic budget,
-- including nested sends.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

-- The default generic allowance per frame is max(4096, 16 x 16384) bytes.
local CEILING = 262144
local FAST = { PerSecond = 600, Burst = 1200 }

-- An array of n empty tables takes 1 + varint(n) + 3n + 1 wire bytes. Codec/Generic
-- charges 64 + 80n bytes.
local function dense(n: number): { any }
	local v = table.create(n)
	for i = 1, n do
		v[i] = {}
	end
	return v
end
local function charge(n: number): number
	return 64 + 80 * n
end

-- When a t.Wrap converter sends during an encode, the nested send needs the next
-- scratch stream.
local reentry = { Fire = nil :: (() -> ())? }
local function nestedFire(value: any): any
	local fire = reentry.Fire
	if fire ~= nil then
		fire()
	end
	return value
end
local function identity(wire: any): any
	return wire
end

-- Each value costs 65 bytes of budget for the 64-byte charge plus one byte read.
local Tiny = t.Custom({
	Id = "GenericEdgesTiny",
	MinSize = 1,
	MaxSize = 1,
	Write = function(b, offset, value)
		buffer.writeu8(b, offset, value)
		return 1
	end,
	Read = function(b, offset)
		return buffer.readu8(b, offset), 1
	end,
})

local Bundle = Net.Define("GenericEdges", {
	Down = Net.ToClient(t.Unknown(4096)),
	Up = Net.ToServer(t.Unknown(4096), { AllowUnknown = true, RateLimit = FAST }),
	Bcast = Net.ToClient(t.Unknown(4096), { Broadcast = "Always" }),
	Outer = Net.ToClient(t.Wrap(t.Unknown(1024), nestedFire, identity)),
	-- With Auto and a maximum size of 256 bytes or less, FireAll sends unicast copies.
	Copies = Net.ToClient(t.Array(Tiny, 200)),
	Bulk = Net.ToClient(t.Unknown(4096), { Priority = "Bulk" }),
	Shout = Net.ToClient(t.Unknown(900), { Delivery = "Unreliable" }),
	Pos = Net.ToClient(t.Unknown(900), { Delivery = "Latest" }),
	ShoutUp = Net.ToServer(t.Unknown(900), { Delivery = "Unreliable", AllowUnknown = true, RateLimit = FAST }),
	PosUp = Net.ToServer(t.Unknown(900), { Delivery = "Latest", AllowUnknown = true, RateLimit = FAST }),
	Ask = Net.Call(t.Unknown(4096), t.Unknown(4096), { AllowUnknown = true, InFlight = 8, RateLimit = FAST }),
	-- The request and reply are both generic. Only the client sends the reply, so
	-- AllowUnknown applies to it.
	Pick = Net.CallClient(t.Unknown(4096), t.Unknown(4096), { AllowUnknown = true, InFlight = 8 }),
	Box = Net.Value(t.Unknown(4096)),
	Big = Net.ToClient(t.Unknown(30000)),
})

-- The client requires this define after Ready so its records have to
-- wait in a hold queue.
local Late = Net.Define("GenericEdgesLate", {
	Tell = Net.ToClient(t.Unknown(4096)),
	Wave = Net.ToClient(t.Unknown(4096), { Broadcast = "Always" }),
	Level = Net.Value(t.Unknown(4096)),
})
local lateRecord = Internal.BundleRecord(Late)

local track = Harness.Tracker()
afterEach(function()
	reentry.Fire = nil
	track.Cleanup()
end)

local function counter(list)
	return function(v)
		table.insert(list, v)
	end
end

local function noBudgetFailures(sim, player)
	expect(Harness.Security(Harness.Client(sim, player)).DecodeFailures.Budget).toBe(0)
	expect(Harness.Security(Harness.Server(sim)).DecodeFailures.Budget).toBe(0)
	expect(#sim.Violations(player)).toBe(0)
end

describe("every reused stream keeps the whole per-record budget", function()
	it("nested sends from a t.Wrap converter (scratch depth 2), FireList and the B fast path", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local outer, down, bcast = {}, {}, {}
		for _, p in sim.Players do
			outer[p], down[p], bcast[p] = {}, {}, {}
			sim.As(p).Outer.On(counter(outer[p]))
			sim.As(p).Down.On(counter(down[p]))
			sim.As(p).Bcast.On(counter(bcast[p]))
		end
		reentry.Fire = function()
			-- The outer FireList or B fast path still holds the first scratch stream
			-- when these sends run.
			sim.Server.Down.FireList({ alice, bob }, dense(300))
			sim.Server.Bcast.FireAll(dense(300))
		end
		-- Each scratch depth carries 2 x 30 x 24,064 bytes, about 5.5 times the
		-- ceiling.
		local rounds = 30
		expect(2 * rounds * charge(300)).toBeGreaterThan(5 * CEILING)
		for _ = 1, rounds do
			sim.Server.Outer.FireList({ alice, bob }, dense(300))
			sim.Server.Outer.FireAll(dense(300))
			Harness.Frames(sim, 1)
		end
		reentry.Fire = nil
		Harness.StepUntil(sim, function()
			for _, p in sim.Players do
				if #outer[p] < 2 * rounds or #down[p] < 2 * rounds or #bcast[p] < 2 * rounds then
					return false
				end
			end
			return true
		end, 600, "every outer and nested record arrives")
		for _, p in sim.Players do
			expect(#outer[p]).toBe(2 * rounds)
			expect(#down[p]).toBe(2 * rounds)
			expect(#bcast[p]).toBe(2 * rounds)
			noBudgetFailures(sim, p)
		end
	end)

	it("nested Fires into the very stream a direct Fire is encoding into (spliced ahead of it), many rounds", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local outer, down = {}, {}
		sim.As(alice).Outer.On(counter(outer))
		sim.As(alice).Down.On(counter(down))
		reentry.Fire = function()
			-- Both sends use the same player and lane. Each record must keep its own
			-- charge so the flush budgets for both.
			sim.Server.Down.Fire(alice, dense(300))
		end
		local rounds = 30
		for _ = 1, rounds do
			sim.Server.Outer.Fire(alice, dense(300))
			Harness.Frames(sim, 1)
		end
		reentry.Fire = nil
		Harness.StepUntil(sim, function()
			return #outer >= rounds and #down >= rounds
		end, 600, "every outer and nested record arrives")
		expect(#outer).toBe(rounds)
		expect(#down).toBe(rounds)
		noBudgetFailures(sim, alice)
	end)

	it("Net.Use hooks (every send through the scratch pool) on both realms, over many rounds", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local hooked = 0
		local function allow()
			hooked += 1
			return true
		end
		sim.ServerNet.Use({ Name = "GenericEdgesServerHook", Outbound = allow })
		sim.ClientNet(alice).Use({ Name = "GenericEdgesClientHook", Outbound = allow })
		local down, bcast, up = {}, {}, {}
		sim.As(alice).Down.On(counter(down))
		sim.As(alice).Bcast.On(counter(bcast))
		sim.Server.Up.On(function(_, v)
			table.insert(up, v)
		end)
		local rounds = 30
		expect(rounds * charge(300)).toBeGreaterThan(2 * CEILING)
		for _ = 1, rounds do
			sim.Server.Down.Fire(alice, dense(300))
			sim.Server.Bcast.FireAll(dense(300))
			sim.As(alice).Up.Fire(dense(300))
			Harness.Frames(sim, 1)
		end
		Harness.StepUntil(sim, function()
			return #down == rounds and #bcast == rounds and #up == rounds
		end, 600, "every hooked record arrives")
		expect(hooked).toBe(3 * rounds)
		noBudgetFailures(sim, alice)
	end)

	it("unicast FireAll copies (Broadcast Auto, MaxSize <= 256 B) of t.Custom content, over many rounds", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local got = {}
		for _, p in sim.Players do
			got[p] = {}
			sim.As(p).Copies.On(counter(got[p]))
		end
		local value = table.create(200, 9)
		-- The scratch pool handles 70 x 13,000 bytes, about 3.5 times the ceiling.
		local rounds = 70
		expect(rounds * 200 * 65).toBeGreaterThan(3 * CEILING)
		for _ = 1, rounds do
			sim.Server.Copies.FireAll(value)
			Harness.Frames(sim, 1)
		end
		Harness.StepUntil(sim, function()
			for _, p in sim.Players do
				if #got[p] < rounds then
					return false
				end
			end
			return true
		end, 600, "every unicast copy arrives")
		for _, p in sim.Players do
			expect(#got[p]).toBe(rounds)
			expect(got[p][rounds]).toEqual(value)
			noBudgetFailures(sim, p)
		end
	end)

	it("unreliable and latest records both ways and on the V lane, over many rounds", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = sim.As(alice)
		local shout, pos, shoutUp, posUp = {}, {}, {}, {}
		client.Shout.On(counter(shout))
		client.Pos.On(counter(pos))
		sim.Server.ShoutUp.On(function(_, v)
			table.insert(shoutUp, v)
		end)
		sim.Server.PosUp.On(function(_, v)
			table.insert(posUp, v)
		end)
		-- Each 754-byte record costs 20,064 bytes. Forty per stream cost about three
		-- times the ceiling.
		local rounds = 40
		expect(rounds * charge(250)).toBeGreaterThan(3 * CEILING)
		for _ = 1, rounds do
			sim.Server.Shout.Fire(alice, dense(250))
			sim.Server.Shout.FireAll(dense(250)) -- via scratch into the V stream
			sim.Server.Pos.Fire(alice, dense(250)) -- via scratch into a U Latest slot
			sim.Server.Pos.FireAll(dense(250))
			-- Two records cannot share a datagram. Space the client's flushes to send
			-- one each within UnrelBps of 16 KB per second.
			client.ShoutUp.Fire(dense(250))
			Harness.Frames(sim, 4)
			client.PosUp.Fire(dense(250))
			Harness.Frames(sim, 4)
		end
		sim.Step(3)
		expect(#shout).toBe(2 * rounds)
		expect(#pos).toBe(2 * rounds)
		expect(#shoutUp).toBe(rounds)
		expect(#posUp).toBe(rounds)
		noBudgetFailures(sim, alice)
	end)

	it("RPC requests both ways and replies, sequential and concurrent", function()
		-- Each 3,904-byte record costs 104,064 bytes. One frame can afford two but
		-- cannot afford three.
		local N = 1300
		expect(3 * charge(N)).toBeGreaterThan(CEILING)
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = sim.As(alice)
		sim.Server.Ask.Handle(function(_, v)
			return dense(#v)
		end)
		client.Pick.Handle(function(v)
			-- The client's RPC_RES carries the reply's generic charge.
			return dense(#v)
		end)
		-- Five requests through the client's Rel and five replies through the server's
		-- each cost 104,064 bytes per record.
		for _ = 1, 5 do
			local result = sim.Await(function()
				return client.Ask.Invoke(dense(N))
			end)
			expect(#result).toBe(N)
		end
		local asked, picked = {}, {}
		-- One client flush sends three requests and one server flush sends three
		-- replies. Repeat in the other direction for three client replies.
		for i = 1, 3 do
			sim.Spawn(function()
				asked[i] = client.Ask.Invoke(dense(N))
			end)
			sim.Spawn(function()
				picked[i] = sim.Server.Pick.Invoke(alice, dense(N))
			end)
		end
		sim.Step(8)
		for i = 1, 3 do
			expect(#asked[i]).toBe(N)
			expect(#picked[i]).toBe(N)
		end
		noBudgetFailures(sim, alice)
	end)
end)

describe("records that share a frame stay within the receiver's ceiling", function()
	it("Bulk, Rel and a value fired in one Heartbeat", function()
		local N = 1300
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local bulk, down = {}, {}
		local client = sim.As(alice)
		client.Bulk.On(counter(bulk))
		client.Down.On(counter(down))
		for _ = 1, 3 do
			sim.Server.Bulk.Fire(alice, dense(N))
			sim.Server.Down.Fire(alice, dense(N))
		end
		sim.Server.Box.Set(dense(N))
		-- Seven charges of 104,064 bytes need at least four frames.
		Harness.StepUntil(sim, function()
			return #bulk == 3 and #down == 3 and client.Box.Get() ~= nil
		end, 300, "every record and the value arrive")
		expect(#client.Box.Get()).toBe(N)
		noBudgetFailures(sim, alice)
	end)

	it("a late-acked define: its value, held records and held broadcast copies drain", function()
		local N = 1300
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 1, Defines = {} })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		Runtime.Register(server, lateRecord)
		sim.Step(3)
		local serverFace = Internal.Faces.Build(server, lateRecord, "Server")
		serverFace.Level.Set(dense(N))
		local lateDs = server.DefinesByName.GenericEdgesLate
		for _ = 1, 3 do
			serverFace.Tell.Fire(alice, dense(N))
			serverFace.Wave.FireAll(dense(N))
			Harness.Frames(sim, 1)
		end
		expect(server.PlayerStates[alice].Holds[lateDs]).never.toBeNil()
		local aliceClient = Harness.Client(sim, alice)
		Runtime.Register(aliceClient, lateRecord)
		local face = Internal.Faces.Build(aliceClient, lateRecord, "Client")
		local tell, wave = {}, {}
		face.Tell.On(counter(tell))
		face.Wave.On(counter(wave))
		Harness.StepUntil(sim, function()
			return #tell == 3 and #wave == 3
		end, 300, "the held records drain")
		expect(#face.Level.Get()).toBe(N)
		expect(server.PlayerStates[alice].Holds[lateDs]).toBeNil()
		noBudgetFailures(sim, alice)
	end)

	it("a startup FIFO FRAG rewound by a REHELLO restarts whole within the ceiling", function()
		-- A 16 KB burst limits server frames to 16 KB, forcing the 25.4 KB
		-- record into fragments.
		local config = { Server = { OutboundBurst = 16384 } }
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0, Config = config })
		local alice = sim.AddPlayer({ LoadDelay = 0.2 })
		local got = {}
		sim.As(alice).Big.On(counter(got))
		sim.As(alice).Down.On(counter(got))
		local server = Harness.Server(sim)
		local readies = 0
		sim.ServerNet.Server.OnReady(function()
			readies += 1
		end)
		local big = dense(2801)
		big[1] = string.rep("x", 17000)
		expect(64 + 16 * 2801 + 24 + 17000 + 64 * 2800 + charge(1300)).toBeGreaterThan(CEILING)
		sim.Server.Big.Fire(alice, big)
		sim.Server.Down.Fire(alice, dense(1300))
		sim.Server.Down.Fire(alice, dense(1300))
		local session = nil
		for _ = 1, 600 do
			Harness.Frames(sim, 1)
			local s = Runtime.Session(server, alice)
			if s ~= nil and s.State == "Est" and not s.DrainComplete and s.Rel.Count >= s.Rel.Head then
				local head = s.Rel.Head
				local start = if head == 1 then 0 else s.Rel.Ends[head - 1]
				if s.Rel.HeadOff > start then
					-- The first fragment has left. The second still holds the charge.
					session = s
					break
				end
			end
		end
		expect(session).never.toBeNil()
		expect(#got).toBe(0)
		require(ReplicatedStorage.Packages.Signet.Session.Server).Rehello(server, session, 2)
		Harness.StepUntil(sim, function()
			return readies >= 1 and #got >= 3
		end, 60 * 10, "Ready after the REHELLO and every record")
		sim.Step(4)
		expect(#got).toBe(3)
		expect(#got[1]).toBe(2801)
		expect(got[1][1]).toBe(big[1])
		noBudgetFailures(sim, alice)
	end)
end)

-- With MaxRelFrame set to 1,024 the budget is max(4096, 16 x 1024), or
-- 16,384 bytes per frame.
local Low = Net.Define("GenericEdgesLow", {
	RelUp = Net.ToServer(t.Unknown(1024), { AllowUnknown = true, RateLimit = FAST }),
	Ask = Net.Call(t.U8, t.Unknown(1024), { Timeout = 1 }),
	Pick = Net.CallClient(t.U8, t.Unknown(1024), { AllowUnknown = true, Timeout = 1 }),
})
local LOW = { Server = { Limits = { MaxRelFrame = 1024 } } }
local LOW_CEILING = 16384

describe("a lowered Limits.MaxRelFrame on the client and on RPC replies", function()
	it("a client record no frame can carry is dropped and counted; the lane keeps flowing", function()
		expect(charge(290)).toBeGreaterThan(LOW_CEILING)
		local sim = track.Loopback(Low, { Mode = "Integrity", Config = LOW })
		local alice = sim.Players[1]
		local up = {}
		sim.Server.RelUp.On(function(_, v)
			table.insert(up, v)
		end)
		local client = sim.As(alice)
		-- The 874 bytes fit a 1 KB frame but the charge of 23,264 bytes
		-- exceeds its budget.
		client.RelUp.Fire(dense(290))
		client.RelUp.Fire(dense(10))
		sim.Step(4)
		expect(#up).toBe(1)
		expect(#up[1]).toBe(10)
		local stats = Runtime.Stats(Harness.Client(sim, alice)).Definitions
		expect(stats["GenericEdgesLow.RelUp"].Dropped.Invalid).toBe(1)
		noBudgetFailures(sim, alice)
	end)

	it("an RPC reply no frame can carry fails the call at once instead of timing out", function()
		local sim = track.Loopback(Low, { Mode = "Integrity", Config = LOW })
		local alice = sim.Players[1]
		sim.Server.Ask.Handle(function(_, n)
			return dense(n)
		end)
		local client = sim.As(alice)
		local clock = Harness.Server(sim).Clock
		local started = clock.Now()
		local result = sim.Await(function()
			-- A 754-byte reply costs 20,064 bytes.
			return client.Ask.Try(250)
		end)
		expect(result.Ok).toBe(false)
		expect(result.Error).toBe("HandlerError")
		expect(clock.Now() - started).toBeLessThan(0.5)
		expect(#sim.Await(function()
			return client.Ask.Invoke(10)
		end)).toBe(10)
		noBudgetFailures(sim, alice)
	end)

	it("a CallClient reply no frame can carry fails at once on the client (its ceiling from the Welcome)", function()
		local sim = track.Loopback(Low, { Mode = "Integrity", Config = LOW })
		local alice = sim.Players[1]
		sim.As(alice).Pick.Handle(function(n)
			return dense(n)
		end)
		local clock = Harness.Server(sim).Clock
		local started = clock.Now()
		local result = sim.Await(function()
			-- The 754-byte reply costs 20,064 bytes, above the client's
			-- 16,384-byte budget.
			return sim.Server.Pick.Try(alice, 250)
		end)
		expect(result.Ok).toBe(false)
		expect(result.Error).toBe("HandlerError")
		expect(clock.Now() - started).toBeLessThan(0.5)
		expect(#sim.Await(function()
			return sim.Server.Pick.Invoke(alice, 10)
		end)).toBe(10)
		noBudgetFailures(sim, alice)
	end)
end)

describe("the receiver's bound is unchanged", function()
	it("a sender that ignores the frame budget still has its whole frame refused (DecodeBudget, low strike)", function()
		local N = 1300
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local up = {}
		sim.Server.Up.On(function(_, v)
			table.insert(up, v)
		end)
		local Stream = require(ReplicatedStorage.Packages.Signet.Sched.Stream)
		local frameCeiling = Stream.FrameCeiling
		Stream.FrameCeiling = function(rt)
			-- Leave only the server enforcing the frame budget.
			return if rt.Realm == "Client" then math.huge else frameCeiling(rt)
		end
		local ok, err = pcall(function()
			for _ = 1, 3 do
				-- The 16 KB frame carries three charges of 104,064 bytes.
				sim.As(alice).Up.Fire(dense(N))
			end
			sim.Step(3)
		end)
		Stream.FrameCeiling = frameCeiling
		assert(ok, err)
		expect(#up).toBe(0)
		expect(Harness.Security(Harness.Server(sim)).DecodeFailures.Budget).toBe(1)
		local kinds = {}
		for _, v in sim.Violations(alice) do
			table.insert(kinds, v.Kind)
		end
		expect(kinds).toEqual({ "DecodeBudget" })
	end)
end)
