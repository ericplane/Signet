--!nonstrict
-- These cases check how the gate charges calls, how sessions handle late records and
-- how flushes recover when sealing or sending fails.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local ServerSession = require(Signet.Session.Server)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function writeVar(b: buffer, c: number, v: number): number
	while v >= 128 do
		buffer.writeu8(b, c, v % 128 + 128)
		v //= 128
		c += 1
	end
	buffer.writeu8(b, c, v)
	return c + 1
end

local function trim(b: buffer, n: number): buffer
	local out = buffer.create(n)
	buffer.copy(out, 0, b, 0, n)
	return out
end

local function seal(sim, player, payload, lane)
	local client = Harness.Client(sim, player)
	local cs = client.Client
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	local dgram = lane == "U"
	local tx = if dgram then cs.TxU else cs.TxR
	return Frame.Seal(client.Crypto, tx, profile, dgram, 0, 0, payload, 0, buffer.len(payload))
end

local function wireId(sim, player, record, path)
	local client = Harness.Client(sim, player)
	local ms = Runtime.Member(client, record.ByPath[path])
	return Ids.Encode(client.Client.IdsC2S, ms.GlobalC2S)
end

local function kinds(list)
	local out = {}
	for _, v in list do
		table.insert(out, v.Kind)
	end
	return out
end

local Calls = Net.Define("RegressionCalls", {
	Ping = Net.Call(t.U8, t.U8, { RateLimit = { PerSecond = 600, Burst = 1200 }, InFlight = 16 }),
	Weighed = Net.Call(t.U8, t.U8, { RateLimit = { PerSecond = 600, Burst = 1200 }, Cost = 3, InFlight = 16 }),
	Heavy = Net.ToServer(t.U8, { RateLimit = { PerSecond = 10, Burst = 20 }, Cost = 5 }),
	Light = Net.ToServer(t.U8, { RateLimit = { PerSecond = 600, Burst = 1200 } }),
})
local callsRecord = Internal.BundleRecord(Calls)

-- Pack n calls to one member into a payload. Each has an ID, a variable-length
-- correlation number and a U8 argument.
local function callPayload(sim, player, path, n, corrBase)
	local id = wireId(sim, player, callsRecord, path)
	local b = buffer.create(n * 8)
	local c = 0
	for i = 1, n do
		c = writeVar(b, c, id)
		c = writeVar(b, c, (corrBase or 0) + i)
		buffer.writeu8(b, c, 1)
		c += 1
	end
	return trim(b, c)
end

describe("call records and the per-frame event cap", function()
	it("drops a frame of more than EventsPerFrame call records whole, with a TooManyEvents strike", function()
		local sim = track.Loopback(Calls, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local ran = 0
		sim.Server.Ping.Handle(function(_, v)
			ran += 1
			return v
		end)
		sim.Inject(alice, "R", seal(sim, alice, callPayload(sim, alice, "Ping", 300)))
		sim.Step()
		expect(ran).toBe(0)
		expect(kinds(sim.Violations(alice))).toEqual({ "TooManyEvents" })
	end)

	it("takes Cost global-event tokens for every call record, as for events", function()
		local sim = track.Loopback(Calls, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local ran = 0
		sim.Server.Weighed.Handle(function(_, v)
			ran += 1
			return v
		end)
		local ps = Harness.PlayerState(sim, alice)
		local before = Buckets(ps).Events.Tokens
		sim.Inject(alice, "R", seal(sim, alice, callPayload(sim, alice, "Weighed", 10, 100)))
		expect(before - Buckets(ps).Events.Tokens).toBe(30)
		sim.Step()
		expect(ran).toBe(10)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("does not stage an unbounded number of rate-refused calls from one frame", function()
		local sim = track.Loopback(Calls, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local ran = 0
		sim.Server.Ping.Handle(function(_, v)
			ran += 1
			return v
		end)
		local ps = Harness.PlayerState(sim, alice)
		local server = Harness.Server(sim)
		local ms = Runtime.Member(server, callsRecord.ByPath.Ping)
		-- Exhaust the per-call bucket before checking the shared budget.
		local bucket = ps.PerMember[ms]
		if bucket == nil then
			sim.Inject(alice, "R", seal(sim, alice, callPayload(sim, alice, "Ping", 1, 9000)))
			sim.Step()
			bucket = ps.PerMember[ms]
		end
		bucket.Tokens = 0
		bucket.Rate = 0
		local replies = 0
		local rel = Harness.Session(sim, alice).Rel
		local before = rel.Count
		sim.Inject(alice, "R", seal(sim, alice, callPayload(sim, alice, "Ping", 250, 1000)))
		replies = rel.Count - before
		expect(replies <= 16).toBe(true)
	end)
end)

describe("Cost is charged to the global events bucket, 1 to the per-event bucket", function()
	it("delivers every Heavy event the client mirror admits", function()
		local sim = track.Loopback(Calls, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Heavy.On(function()
			got += 1
		end)
		local ps = Harness.PlayerState(sim, alice)
		local before = Buckets(ps).Events.Tokens
		for _ = 1, 20 do
			sim.As(alice).Heavy.Fire(1)
		end
		sim.Step()
		expect(got).toBe(20)
		expect(before - Buckets(ps).Events.Tokens).toBe(100)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("the client mirror charges a call's Cost to its global events bucket", function()
		local sim = track.Loopback(Calls, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.Weighed.Handle(function(_, v)
			return v
		end)
		local mirror = Harness.Client(sim, alice).Client.Mirror
		local before = mirror.Events.Tokens
		sim.Spawn(function()
			sim.As(alice).Weighed.Try(1)
		end)
		expect(before - mirror.Events.Tokens).toBe(3)
		sim.Step(3)
	end)
end)

-- Reserved control type 5 must be refused.

local Zip = Net.Define("RegressionZip", {
	Chat = Net.ToServer(t.String(200), { RateLimit = { PerSecond = 600, Burst = 1200 } }),
})
local zipRecord = Internal.BundleRecord(Zip)

-- A ZSTD control record starts with 0x00 and 0x05, then a variable-length raw size of
-- 48 KB and the body. Follow it with a valid Chat record.
local function retiredZstd(sim, player)
	local id = wireId(sim, player, zipRecord, "Chat")
	local payload = buffer.create(64 + 210)
	buffer.writeu8(payload, 0, 0)
	buffer.writeu8(payload, 1, 5)
	local c = writeVar(payload, 2, 48000)
	for _ = 1, 40 do
		buffer.writeu8(payload, c, 0xA5)
		c += 1
	end
	c = writeVar(payload, c, id)
	c = writeVar(payload, c, 200)
	buffer.writestring(payload, c, string.rep("a", 200))
	return trim(payload, c + 200)
end

describe("a C2S ZSTD record, which no client sends", function()
	it("is a high BadControl: nothing is decompressed, dispatched or charged beyond the admitted frame", function()
		local sim = track.Loopback(Zip, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Chat.On(function()
			got += 1
		end)
		local ps = Harness.PlayerState(sim, alice)
		expect(Buckets(ps).Heap.Floor < 0).toBe(true)
		-- Admission is the only R byte charge, so the declared decompressed size
		-- creates no debt.
		expect(Buckets(ps).RBytes.Floor).toBe(0)
		local payload = retiredZstd(sim, alice)
		local frame = seal(sim, alice, payload)
		local before = Buckets(ps).RBytes.Tokens
		sim.Inject(alice, "R", frame)
		expect(got).toBe(0)
		expect(kinds(sim.Violations(alice))).toEqual({ "BadControl" })
		expect(before - Buckets(ps).RBytes.Tokens <= math.max(buffer.len(frame), 64)).toBe(true)
		expect(Buckets(ps).RBytes.Tokens >= 0).toBe(true)
	end)

	it("an honest client's big upload arrives whole and its byte mirror matches the server", function()
		local Up = Net.Define("RegressionZipUpload", {
			Upload = Net.ToServer(t.Buffer(40000), { RateLimit = "Upload" }),
		})
		local sim = track.Loopback(Up, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = {}
		sim.Server.Upload.On(function(_, b)
			table.insert(got, buffer.len(b))
		end)
		for _ = 1, 3 do
			sim.As(alice).Upload.Fire(buffer.create(30000))
		end
		sim.Run(8)
		expect(got).toEqual({ 30000, 30000, 30000 })
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

local Admin = Net.Define("RegressionRevoke", {
	Upload = Net.ToServer(t.String(1000), { RateLimit = { PerSecond = 600, Burst = 1200 } }),
}, { Audience = "Granted" })
local adminRecord = Internal.BundleRecord(Admin)

describe("Revoke with queued records", function()
	it("never strikes an honest client whose outbound queue still held the revoked define's records", function()
		local sim = track.Loopback(Admin, { Mode = "Integrity", Players = 1, Defines = { Admin } })
		local alice = sim.Players[1]
		local server = Internal.Faces.Build(Harness.Server(sim), adminRecord, "Server")
		local got = 0
		server.Upload.On(function()
			got += 1
		end)
		sim.ServerNet.Server.Grant(alice, "RegressionRevoke")
		Harness.StepUntil(sim, function()
			return Harness.Client(sim, alice).DefinesByName.RegressionRevoke.Acked
		end, 120, "ack")
		sim.Step(3)
		local face = Internal.Faces.Build(Harness.Client(sim, alice), adminRecord, "Client")
		local payload = string.rep("x", 1000)
		for _ = 1, 150 do
			face.Upload.Fire(payload)
		end
		sim.Step(1)
		sim.ServerNet.Server.Revoke(alice, "RegressionRevoke")
		sim.Run(10)
		expect(#sim.Violations(alice)).toBe(0)
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(false)
		expect(got < 150).toBe(true)
	end)
end)

local Aim = Net.Define("RegressionAckRace", {
	Aim = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
}, { Audience = "Granted" })
local aimRecord = Internal.BundleRecord(Aim)

describe("U before the DEFINE_ACK", function()
	it("drops an unreliable record of a define whose ACK is still on its way silently", function()
		local sim = track.Loopback(Aim, { Mode = "Integrity", Players = 1, Defines = { Aim } })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local server = Internal.Faces.Build(Harness.Server(sim), aimRecord, "Server")
		local got = {}
		server.Aim.On(function(_, v)
			table.insert(got, v)
		end)
		-- Hold DEFINE_ACK on R while letting the client's U datagrams through.
		local transport = client.Transport
		local fire = transport.FireServer
		local held = {}
		transport.FireServer = function(lane, ...)
			if lane == "R" then
				table.insert(held, table.pack(lane, ...))
				return
			end
			return fire(lane, ...)
		end
		sim.ServerNet.Server.Grant(alice, "RegressionAckRace")
		local face = Internal.Faces.Build(client, aimRecord, "Client")
		Harness.StepUntil(sim, function()
			return client.DefinesByName.RegressionAckRace.Acked
		end, 120, "client ack")
		for i = 1, 3 do
			face.Aim.Fire(i)
			Harness.Frames(sim, 1)
		end
		expect(#held > 0).toBe(true)
		transport.FireServer = fire
		for _, call in held do
			fire(table.unpack(call, 1, call.n))
		end
		sim.Step(3)
		face.Aim.Fire(9)
		sim.Step(2)
		expect(#sim.Violations(alice)).toBe(0)
		expect(got[#got]).toBe(9)
	end)
end)

local Latest = Net.Define("RegressionLatest", {
	Move = Net.ToServer(t.U16, { Delivery = "Latest" }),
	Pos = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Aim = Net.ToServer({ id = t.U8, x = t.F32 }, { Delivery = "Latest", LatestKey = "id" }),
})

for _, mode in Harness.Modes do
	describe(`latest after a re-key in Mode {mode}`, function()
		it("keeps delivering Latest records both ways after REHELLO", function()
			local sim = track.Loopback(Latest, { Mode = mode })
			local alice = sim.Players[1]
			local got, pos, aims = {}, {}, {}
			sim.Server.Move.On(function(_, v)
				table.insert(got, v)
			end)
			sim.Server.Aim.On(function(_, v)
				table.insert(aims, v.x)
			end)
			sim.As(alice).Pos.On(function(v)
				table.insert(pos, v)
			end)
			for i = 1, 50 do
				sim.As(alice).Move.Fire(i)
				sim.As(alice).Aim.Fire({ id = 1, x = i })
				sim.Server.Pos.Fire(alice, i)
				sim.Step()
			end
			local session = Harness.Session(sim, alice)
			local generation = session.Generation
			ServerSession.Rehello(Harness.Server(sim), session, 1)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice) and Harness.Session(sim, alice).Generation > generation
			end, 2000, "re-key")
			sim.Step(5)
			table.clear(got)
			table.clear(pos)
			table.clear(aims)
			for i = 1, 5 do
				sim.As(alice).Move.Fire(1000 + i)
				sim.As(alice).Aim.Fire({ id = 1, x = 1000 + i })
				sim.Server.Pos.Fire(alice, 1000 + i)
				sim.Step()
			end
			expect(got).toEqual({ 1001, 1002, 1003, 1004, 1005 })
			expect(aims).toEqual({ 1001, 1002, 1003, 1004, 1005 })
			expect(pos).toEqual({ 1001, 1002, 1003, 1004, 1005 })
		end)
	end)
end

local Slow = Net.Define("RegressionRekeyReply", {
	Slow = Net.Call(t.U8, t.U8, { Timeout = 30 }),
	Quick = Net.Call(t.U8, t.U8),
	Note = Net.ToClient(t.U8),
	Big = Net.ToClient(t.Buffer(2000)),
})

for _, mode in Harness.Modes do
	describe(`replies across a re-key in Mode {mode}`, function()
		it("a handler that finishes while the session is in Keyx never breaks the new session's drain", function()
			local sim = track.Loopback(Slow, { Mode = mode })
			local alice = sim.Players[1]
			local parked
			sim.Server.Slow.Handle(function(_, v)
				parked = coroutine.running()
				coroutine.yield()
				return v
			end)
			local notes = {}
			sim.As(alice).Note.On(function(v)
				table.insert(notes, v)
			end)
			local result
			sim.Spawn(function()
				result = sim.As(alice).Slow.Try(1)
			end)
			Harness.StepUntil(sim, function()
				return parked ~= nil
			end, 60, "handler parked")
			local server = Harness.Server(sim)
			local session = Harness.Session(sim, alice)
			local generation = session.Generation
			ServerSession.Rehello(server, session, 3)
			Harness.StepUntil(sim, function()
				-- Mode Off skips key exchange and installs the new session in the step
				-- that receives Hello.
				return session.State == "Keyx" or session.Generation > generation
			end, 120, "Keyx")
			coroutine.resume(parked)
			sim.Server.Note.Fire(alice, 7)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice) and session.Generation >= 2
			end, 600, "Ready after the re-key")
			sim.Step(3)
			expect(notes).toEqual({ 7 })
			expect(result).never.toBeNil()
			expect(result.Ok).toBe(false)
			local security = Harness.Client(sim, alice).Stats.Security
			expect(security["DecodeFailures.Structural"] or 0).toBe(0)
		end)

		it(
			"a reply left in the startup FIFO by a re-key during the drain is not carried into the next session",
			function()
				local sim = track.Loopback(Slow, { Mode = mode, Manual = true, Players = 0 })
				local alice = sim.AddPlayer({ LoadDelay = 0.05 })
				sim.Server.Quick.Handle(function(_, v)
					return v
				end)
				local bigs = 0
				sim.As(alice).Big.On(function()
					bigs += 1
				end)
				-- Fill the startup queue beyond what the byte budget can drain in one
				-- frame.
				for _ = 1, 120 do
					sim.Server.Big.Fire(alice, buffer.create(1500))
				end
				local session = Harness.Session(sim, alice)
				Harness.StepUntil(sim, function()
					local client = Harness.Client(sim, alice).Client
					return client ~= nil and client.State == "Keyed" and session.State == "Est"
				end, 600, "Keyed")
				sim.Spawn(function()
					sim.As(alice).Quick.Try(5)
				end)
				Harness.StepUntil(sim, function()
					for k = session.Rel.Head, session.Rel.Count do
						local start = if k == 1 then 0 else session.Rel.Ends[k - 1]
						if buffer.readu8(session.Rel.Buf, start) == 0 then
							return true
						end
					end
					return false
				end, 60, "a reply queued behind the startup records")
				expect(session.DrainComplete).toBe(false)
				ServerSession.Rehello(Harness.Server(sim), session, 3)
				Harness.StepUntil(sim, function()
					return Harness.Ready(sim, alice)
				end, 1200, "Ready after the re-key")
				sim.Run(5)
				expect(bigs).toBe(120)
				local security = Harness.Client(sim, alice).Stats.Security
				expect(security["DecodeFailures.Structural"] or 0).toBe(0)
			end
		)
	end)
end

local Wave = Net.Define("RegressionDrainBoundary", {
	Big = Net.ToClient(t.Buffer(300000), { Broadcast = "Always" }),
	Small = Net.ToClient(t.U16, { Broadcast = "Always" }),
})

for _, mode in Harness.Modes do
	describe(`drain boundary in Mode {mode}`, function()
		it("a broadcast copied into a joiner's startup FIFO is not delivered again from the B lane", function()
			local sim = track.Loopback(Wave, { Mode = mode, Manual = true, Players = 0 })
			local alice = sim.AddPlayer({ LoadDelay = 0.05 })
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 600, "alice Ready")
			sim.Server.Big.FireAll(buffer.create(250000))
			Harness.Frames(sim, 3)
			local joiner = sim.AddPlayer({ LoadDelay = 0.05 })
			local smalls = {}
			sim.As(joiner).Small.On(function(v)
				table.insert(smalls, v)
			end)
			local aliceSmalls = {}
			sim.As(alice).Small.On(function(v)
				table.insert(aliceSmalls, v)
			end)
			sim.Server.Small.FireAll(7)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, joiner)
			end, 2000, "joiner Ready")
			sim.Run(30)
			expect(smalls).toEqual({ 7 })
			expect(aliceSmalls).toEqual({ 7 })
		end)
	end)
end

local Board = Net.Define("RegressionValues", {
	V1 = Net.Value(t.Buffer(10000)),
	V2 = Net.Value(t.Buffer(10000)),
	Huge = Net.Value(t.Buffer(40000)),
	Small = Net.Value(t.U8),
	Note = Net.ToClient(t.U8),
})

for _, mode in Harness.Modes do
	describe(`values before queued events in Mode {mode}`, function()
		it("installs every value before the queued events and Ready, even when they span frames", function()
			local sim = track.Loopback(Board, { Mode = mode, Manual = true, Players = 0 })
			sim.Server.V1.Set(buffer.create(9000))
			sim.Server.V2.Set(buffer.create(9000))
			local alice = sim.AddPlayer({ LoadDelay = 0.2 })
			sim.Step(2)
			sim.Server.Note.Fire(alice, 5)
			local client = sim.As(alice)
			local order = {}
			client.V1.Observe(function(b)
				table.insert(order, "V1:" .. buffer.len(b))
			end)
			client.V2.Observe(function(b)
				table.insert(order, "V2:" .. buffer.len(b))
			end)
			client.Note.On(function()
				table.insert(order, "Note")
			end)
			sim.ClientNet(alice).Client.OnReady(function()
				table.insert(order, "Ready")
			end)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 600, "Ready")
			sim.Step(3)
			expect(order).toEqual({ "V1:0", "V2:0", "V1:9000", "V2:9000", "Note", "Ready" })
		end)
	end)

	describe(`a value larger than one frame in Mode {mode}`, function()
		it("is fragmented, and the values after it still arrive", function()
			local sim = track.Loopback(Board, { Mode = mode })
			local alice = sim.Players[1]
			local huge = Harness.Filled(30000, 3)
			sim.Server.Huge.Set(huge)
			sim.Server.Small.Set(9)
			sim.Run(5)
			local got = sim.As(alice).Huge.Get()
			expect(buffer.len(got)).toBe(30000)
			expect(buffer.tostring(got) == buffer.tostring(huge)).toBe(true)
			expect(sim.As(alice).Small.Get()).toBe(9)
			-- A late joiner gets the record in the first drain before Ready.
			local bob = sim.AddPlayer()
			sim.Step(2)
			expect(buffer.len(sim.As(bob).Huge.Get())).toBe(30000)
			expect(sim.As(bob).Small.Get()).toBe(9)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end)
end

local Shop = Net.Define("RegressionClosing", {
	Buy = Net.Call(t.U8, t.U8),
})

describe("calls during shutdown", function()
	it("answers new client calls CLOSING (Disconnected) without running the handler", function()
		local sim = track.Loopback(Shop, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local ran = 0
		sim.Server.Buy.Handle(function(_, v)
			ran += 1
			return v
		end)
		Harness.MockNet.Close(sim._MockNet)
		local result
		sim.Spawn(function()
			result = sim.As(alice).Buy.Try(1)
		end)
		sim.Step(5)
		expect(ran).toBe(0)
		expect(result).never.toBeNil()
		expect(result.Ok).toBe(false)
		expect(result.Error).toBe("Disconnected")
	end)
end)

local Main = Net.Define("RegressionHeldCallMain", { Note = Net.ToClient(t.U8) })
local Ask = Net.Define("RegressionHeldCall", {
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 10 }),
})
local askRecord = Internal.BundleRecord(Ask)

describe("CallClient before Ready for a define the client does not require", function()
	it("settles NoHandler after min(timeout, 5 s), not Timeout after the deadline", function()
		local sim = track.Loopback(Main, { Mode = "Integrity", Manual = true, Players = 0 })
		Runtime.Register(Harness.Server(sim), askRecord)
		local server = Internal.Faces.Build(Harness.Server(sim), askRecord, "Server")
		local alice = sim.AddPlayer({ LoadDelay = 0.2 })
		local outcome, startedAt, endedAt
		sim.Spawn(function()
			startedAt = Harness.Server(sim).Clock.Now()
			local result = server.Ask.Try(alice, 1)
			endedAt = Harness.Server(sim).Clock.Now()
			outcome = if result.Ok then "Ok" else result.Error
		end)
		sim.Run(9)
		expect(outcome).toBe("NoHandler")
		expect(endedAt - startedAt < 6).toBe(true)
	end)
end)

local Starve = Net.Define("RegressionLogStarve", {
	Ping = Net.Call(t.U8, t.U8),
})

describe("log budget", function()
	it("keeps logging an honest player's handler errors while 10 accounts farm Low strikes", function()
		local sim = track.Loopback(Starve, { Mode = "Integrity", Players = 11 })
		local honest = sim.Players[11]
		sim.Server.Ping.Handle(function()
			error("game bug")
		end)
		local logs = Harness.Logs()
		for _ = 1, 3 do
			for _ = 1, 60 do
				for i = 1, 10 do
					local p = sim.Players[i]
					sim.Inject(p, "H", buffer.create(1))
					sim.Inject(p, "U", buffer.create(2000))
				end
				Harness.Frames(sim, 1)
			end
			sim.Spawn(function()
				sim.As(honest).Ping.Try(1)
			end)
		end
		sim.Step(30)
		local handler = logs.Find("HANDLER_ERROR")
		logs.Stop()
		expect(#handler > 0).toBe(true)
	end)
end)

describe("codec option keys", function()
	it("t.Ref rejects a lower-case policy key instead of dropping the ownership check", function()
		expect(function()
			t.Ref(t.Instance.Tool, { owner = "Self", bind = false })
		end).toThrow("Signet: t.Ref: unknown option 'bind' (did you mean 'Bind'? valid: Within, Owner, Bind)")
	end)

	it("t.CFrame, t.Float and t.String reject unknown option keys with did-you-mean", function()
		expect(function()
			t.CFrame({ rotation = "Quat" })
		end).toThrow(
			"Signet: t.CFrame: unknown option 'rotation' (did you mean 'Rotation'? valid: Rotation, Position, Bits)"
		)
		expect(function()
			t.Float(0, 1, 0.1, { clamp = true })
		end).toThrow("Signet: t.Float: unknown option 'clamp' (did you mean 'Clamp'? valid: Clamp)")
		expect(function()
			t.String(10, { noRichText = true })
		end).toThrow(
			"Signet: t.String: unknown option 'noRichText' (did you mean 'NoRichText'?"
				.. " valid: AllowControl, NoRichText, Min, Compact)"
		)
	end)

	it("still accepts the PascalCase keys", function()
		expect(function()
			t.Ref(t.Instance.Tool, { Owner = "Self", Bind = false })
			t.CFrame({ Rotation = "Quat", Bits = 12 })
			t.Float(0, 1, 0.1, { Clamp = true })
			t.String(10, { NoRichText = true, AllowControl = false })
		end).never.toThrow()
	end)
end)

describe("a flush an error ended midway recovers past the sliced safety pass (31 players)", function()
	local Bundle = Net.Define("RegressionFlushError", {
		Note = Net.ToClient(t.U16),
		Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	})
	-- Use the scheduler's sealer, which comes from Wire/Plain in Mode Off.
	local Sealer = require(Signet.Core.CryptoLink).Frame

	it("a broadcast whose transport call threw once is fired on the next flush", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 31 })
		local server = Harness.Server(sim)
		Harness.Frames(sim, 40)
		local got = 0
		sim.As(sim.Players[1]).Wave.On(function()
			got += 1
		end)
		local fire, failed = server.Transport.FireAllClients, false
		server.Transport.FireAllClients = function(lane, ...)
			if lane == "B" and not failed then
				failed = true
				error("one B transport failure")
			end
			return fire(lane, ...)
		end
		sim.Server.Wave.FireAll(7)
		pcall(Harness.Frames, sim, 4)
		expect(failed).toBe(true)
		expect(got).toBe(1)
	end)

	it("a seal that threw once strands no marked session, and a player who leaves is not kept", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 31 })
		local server = Harness.Server(sim)
		Harness.Frames(sim, 40)
		local alice = sim.Players[1]
		local got = 0
		sim.As(alice).Note.On(function()
			got += 1
		end)
		local original, failed = Sealer.Seal, false
		Sealer.Seal = function(...)
			if not failed then
				failed = true
				error("one seal failure")
			end
			return original(...)
		end
		sim.Server.Note.Fire(alice, 1)
		sim.Server.Wave.FireAll(1)
		pcall(Harness.Frames, sim, 1)
		Sealer.Seal = original
		pcall(Harness.Frames, sim, 4)
		sim.Server.Note.Fire(alice, 2)
		Harness.Frames(sim, 4)
		expect(failed).toBe(true)
		expect(got).toBe(2)
		sim.RemovePlayer(alice)
		expect(Harness.Leaks(server, alice)).toEqual({})
	end)
end)

-- A signed B frame with one record omits lenRefs. Before sealing, the writer moves the
-- ID over those bytes in the stream.
describe("a lone signed B record whose seal threw once", function()
	local Sealer = require(Signet.Core.CryptoLink).Frame
	local few, many = {}, {}
	for _, members in { few, many } do
		members.Part = Net.ToClient(t.Instance.BasePart, { Broadcast = "Always" })
	end
	for i = 1, 24 do
		few["M" .. i] = Net.ToClient(t.U8, { Broadcast = "Always" })
	end
	for i = 1, 140 do -- two-byte IDs beyond the hot block
		many[string.format("M%03d", i)] = Net.ToClient(t.U8, { Broadcast = "Always" })
	end
	local Few, Many = Net.Define("RegressionSealRetry", few), Net.Define("RegressionSealRetryMany", many)
	local part = Instance.new("Part")
	part.Name = "RegressionSealRetryPart"
	part.Parent = workspace

	-- Broadcast in a Heartbeat where the first attempt to seal a B frame throws.
	local function fireFailing(sim, member: string, value: any): boolean
		local original, failed = Sealer.Seal, false
		Sealer.Seal = function(kernels, tx, profile, dgram, prefix, ...)
			if prefix == 1 and not dgram and not failed then
				failed = true
				error("one B seal failure")
			end
			return original(kernels, tx, profile, dgram, prefix, ...)
		end
		sim.Server[member].FireAll(value)
		pcall(Harness.Frames, sim, 1)
		Sealer.Seal = original
		return failed
	end

	for _, case in { { Few, few }, { Many, many } } do
		it(`arrives from the next flush, whatever its id ({#Internal.BundleRecord(case[1]).S2C} members)`, function()
			local sim = track.Loopback(case[1], Harness.SignedS2C({ Mode = "Integrity" }))
			local got, wrong, deliveries, n = {}, {}, 0, 0
			for member in case[2] do
				sim.As(sim.Players[1])[member].On(function(v)
					got[member] = v
					deliveries += 1
				end)
			end
			for member in case[2] do
				n += 1
				local value = if member == "Part" then part else n
				local failed = fireFailing(sim, member, value)
				pcall(Harness.Frames, sim, 3)
				if not failed or got[member] ~= value then
					table.insert(wrong, `{member}: {failed} {got[member]}`)
				end
			end
			expect(wrong).toEqual({})
			expect(deliveries).toBe(n)
			expect(Harness.Security(Harness.Client(sim, sim.Players[1])).DecodeFailures.Structural).toBe(0)
		end)
	end

	it("is copied whole for a player re-handshaken before the next flush", function()
		local cases = { { Few, "Part" }, { Many, "Part" } }
		for i = 1, 6 do
			table.insert(cases, { Few, "M" .. i })
		end
		for _, i in { 1, 2, 139, 140 } do
			table.insert(cases, { Many, string.format("M%03d", i) })
		end
		for n, case in cases do
			local sim = track.Loopback(case[1], Harness.SignedS2C({ Mode = "Integrity" }))
			local alice, got = sim.Players[1], {}
			sim.As(alice)[case[2]].On(function(v)
				table.insert(got, v)
			end)
			local value = if case[2] == "Part" then part else n
			expect(fireFailing(sim, case[2], value)).toBe(true)
			local session = Harness.Session(sim, alice)
			ServerSession.Rehello(Harness.Server(sim), session, Harness.Const.Rehello.InboundOverflow)
			Harness.StepUntil(sim, function()
				return got[1] ~= nil
			end, 900, `{case[2]}, from the new keys' drain`)
			sim.Step(4)
			expect(got).toEqual({ value })
		end
	end)
end)

describe("a B transport call that threw on the second of two frames", function()
	local Two = Net.Define("RegressionTwoFrames", {
		Blob = Net.ToClient(t.Buffer(65536), { Broadcast = "Always" }),
		Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	})
	for _, mode in Harness.Modes do
		it(`leaves the frames behind it listed in order, and later ones follow them (Mode {mode})`, function()
			local sim = track.Loopback(Two, { Mode = mode })
			local server = Harness.Server(sim)
			local heard = {}
			sim.As(sim.Players[1]).Blob.On(function(b)
				table.insert(heard, buffer.len(b))
			end)
			sim.As(sim.Players[1]).Wave.On(function(v)
				table.insert(heard, v)
			end)
			local fire, calls = server.Transport.FireAllClients, 0
			server.Transport.FireAllClients = function(lane, ...)
				if lane == "B" then
					calls += 1
					if calls == 2 then
						error("one B transport failure")
					end
				end
				return fire(lane, ...)
			end
			sim.Server.Blob.FireAll(Harness.Noise(40001, 1))
			sim.Server.Blob.FireAll(Harness.Noise(40002, 2))
			pcall(Harness.Frames, sim, 1)
			expect(calls).toBe(2)
			sim.Server.Wave.FireAll(7)
			pcall(Harness.Frames, sim, 4)
			sim.Server.Wave.FireAll(8)
			Harness.Frames(sim, 4)
			expect(heard).toEqual({ 40001, 40002, 7, 8 })
		end)
	end
end)

-- Sealing spends the sequence number and consumes the records. If transport throws, the
-- client must keep the sealed frame for the next flush.
describe("a client R transport call that threw", function()
	local Held = Net.Define("RegressionHeldFrame", {
		Note = Net.ToServer(t.U16),
		Part = Net.ToServer(t.Instance.BasePart),
	})
	local part = Instance.new("Part")
	part.Name = "RegressionHeldFramePart"
	part.Parent = workspace

	local function failing(sim, player, times: number): (() -> number, () -> ())
		local transport = Harness.Client(sim, player).Transport
		local fire, calls = transport.FireServer, 0
		transport.FireServer = function(lane, ...)
			if lane == "R" then
				calls += 1
				if calls <= times then
					error("an R transport failure")
				end
			end
			return fire(lane, ...)
		end
		return function()
			return calls
		end, function()
			times = 0
		end
	end

	for _, mode in Harness.Modes do
		it(`still confirms the handshake when it was the CONFIRM's (Mode {mode})`, function()
			local logs = Harness.Logs()
			local sim = track.Loopback(Held, { Mode = mode, Manual = true })
			local player = sim.Players[1]
			local calls = failing(sim, player, 1)
			local failures = {}
			Harness.Server(sim).Signals.HandshakeFailed:Connect(function(_, why)
				table.insert(failures, why)
			end)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, player)
			end, 600, "Ready after the CONFIRM's call threw")
			logs.Stop()
			expect(#logs.Find("FLUSH_ERROR")).toBe(1)
			expect(calls() >= 2).toBe(true)
			expect(failures).toEqual({})
			expect(sim.Violations(player)).toEqual({})
		end)

		it(`delivers the frame once, before what was fired after it (Mode {mode})`, function()
			local sim = track.Loopback(Held, { Mode = mode })
			local player = sim.Players[1]
			local as, heard = sim.As(player), {}
			sim.Server.Note.On(function(_, v)
				table.insert(heard, v)
			end)
			sim.Server.Part.On(function(_, v)
				table.insert(heard, v)
			end)
			local expected = {}
			local function note(v: number)
				Harness.Late(Harness.Client(sim, player))
				as.Note.Fire(v)
				table.insert(expected, v)
			end
			-- Try a whole frame from Rel, one with a reference and a general drain with
			-- both a reference and a run long enough to fold.
			for round, held in
				{
					function()
						note(1)
					end,
					function()
						Harness.Late(Harness.Client(sim, player))
						as.Part.Fire(part)
						table.insert(expected, part)
					end,
					function()
						for v = 10, 17 do
							note(v)
						end
						as.Part.Fire(part)
						table.insert(expected, part)
					end,
				}
			do
				local client = Harness.Client(sim, player)
				local sent = client.Stats.Lanes.R.FramesOut
				-- The round number sets how many attempts throw, including retries.
				local calls = failing(sim, player, round)
				held()
				Harness.Frames(sim, 1)
				expect(calls()).toBe(1)
				expect(client.Client.Unsent ~= nil).toBe(true)
				note(100 + round)
				Harness.Frames(sim, 12)
				sim.Step(2)
				expect(heard).toEqual(expected)
				expect(client.Client.Unsent).toBe(nil)
				expect(client.Stats.Lanes.R.FramesOut - sent).toBe(calls() - round)
			end
			expect(sim.Violations(player)).toEqual({})
		end)

		it(`is dropped with the keys it was sealed under (Mode {mode})`, function()
			local sim = track.Loopback(Held, { Mode = mode })
			local player = sim.Players[1]
			local heard = {}
			sim.Server.Note.On(function(_, v)
				table.insert(heard, v)
			end)
			local client = Harness.Client(sim, player)
			local _, heal = failing(sim, player, math.huge)
			sim.As(player).Note.Fire(1)
			Harness.Frames(sim, 1)
			expect(client.Client.Unsent ~= nil).toBe(true)
			ServerSession.Rehello(
				Harness.Server(sim),
				Harness.Session(sim, player),
				Harness.Const.Rehello.InboundOverflow
			)
			Harness.StepUntil(sim, function()
				return client.Client.State ~= "Ready" and client.Client.State ~= "Keyed"
			end, 600, "the client's new key series")
			expect(client.Client.Unsent).toBe(nil)
			heal()
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, player)
			end, 900, "Ready on the new keys")
			sim.As(player).Note.Fire(2)
			sim.Step(4)
			expect(heard).toEqual({ 2 })
			expect(sim.Violations(player)).toEqual({})
		end)
	end
end)
