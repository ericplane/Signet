--!nonstrict
-- Loopback simulates stale sessions, handshake floods and stalled connections.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local MockNet = Harness.MockNet
local t = Net.T

local Bundle = Net.Define("IntegrationProtocol", {
	Ping = Net.ToServer(t.U16),
	Move = Net.ToServer(t.U16, { RateLimit = "Input" }),
	Note = Net.ToClient(t.U16),
	Upload = Net.ToServer(t.Buffer(30000), { RateLimit = "Upload" }),
	Ask = Net.Call(t.U8, t.U8, { Timeout = 2 }),
	Feed = Net.ToClient(t.Buffer(4096), { Priority = "Bulk" }),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
})

local record = Internal.BundleRecord(Bundle)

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

local function eventPayload(sim, player, path, ...)
	local client = Harness.Client(sim, player)
	local member = record.ByPath[path]
	local body, len = Forge.Encode(Net, member.Schema, false, "C2S", ...)
	local ms = Runtime.Member(client, member)
	local out = buffer.create(len + 5)
	local c = writeVar(out, 0, Ids.Encode(client.Client.IdsC2S, ms.GlobalC2S))
	buffer.copy(out, c, body, 0, len)
	local payload = buffer.create(c + len)
	buffer.copy(payload, 0, out, 0, c + len)
	return payload
end

local function seal(sim, player, payload)
	local client = Harness.Client(sim, player)
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	return Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, payload, 0, buffer.len(payload))
end

local function kinds(list)
	local out = {}
	for _, v in list do
		table.insert(out, v.Kind)
	end
	return out
end

for _, mode in Harness.SignedModes do
	describe(`session isolation in Mode {mode}`, function()
		it("crosssession: a frame sealed for one player and sent by another fails the MAC for the sender", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local got = {}
			sim.Server.Ping.On(function(player, v)
				table.insert(got, { player, v })
			end)
			local frame = seal(sim, alice, eventPayload(sim, alice, "Ping", 5))
			sim.Inject(bob, "R", frame)
			sim.Step()
			expect(#got).toBe(0)
			expect(kinds(sim.Violations(bob))).toEqual({ "Mac" })
			expect(#sim.Violations(alice)).toBe(0)
			-- The original owner can still use the same frame.
			sim.Inject(alice, "R", frame)
			sim.Step()
			expect(#got).toBe(1)
			expect(got[1][1]).toBe(alice)
		end)

		it("stale: an old-key frame is silent within the 2 s re-key grace, a MAC strike after it", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local old1 = seal(sim, alice, eventPayload(sim, alice, "Ping", 1))
			local old2 = seal(sim, alice, eventPayload(sim, alice, "Ping", 2))
			local server = Harness.Server(sim)
			local readies = 0
			sim.ServerNet.Server.OnReady(function()
				readies += 1
			end)
			require(Signet.Session.Server).Rehello(server, Harness.Session(sim, alice), 2)
			Harness.StepUntil(sim, function()
				return readies == 1
			end, 300, "re-key")
			local got = 0
			sim.Server.Ping.On(function()
				got += 1
			end)
			sim.Inject(alice, "R", old1)
			sim.Step()
			expect(got).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
			sim.Run(3)
			sim.Inject(alice, "R", old2)
			sim.Step()
			expect(got).toBe(0)
			expect(kinds(sim.Violations(alice))).toEqual({ "Mac" })
		end)
	end)
end

describe("handshake load", function()
	for _, mode in Harness.Modes do
		it(
			`hsflood: 80 players joining at once all reach Ready; queued Hellos wait their turn, never shed or struck (Mode {mode})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = mode, Players = 0, Manual = true })
				local players = {}
				for _ = 1, 80 do
					table.insert(players, sim.AddPlayer())
				end
				-- Hold the server until all clients finish key generation so machine
				-- speed cannot stagger their requests.
				sim.Stall(30)
				Harness.StepUntil(sim, function()
					for _, p in players do
						if not Harness.Ready(sim, p) then
							return false
						end
					end
					return true
				end, 60 * 30, "every player Ready")
				for _, p in players do
					expect(#sim.Violations(p)).toBe(0)
				end
				local security = Harness.Security(Harness.Server(sim))
				-- Each session has one place in the queue. The Heartbeat slice serves
				-- them in arrival order.
				expect(security.HelloShed).toBe(0)
			end
		)
	end
end)

describe("hitches and stalls", function()
	local function honestStream(sim, alice, seconds, stallAt, stallFrames, path)
		local got = {}
		sim.Server[path].On(function(_, v)
			table.insert(got, v)
		end)
		local sent = 0
		for frame = 1, seconds * 60 do
			if frame == stallAt then
				sim.Stall(stallFrames)
			end
			sent += 1
			sim.As(alice)[path].Fire(sent % 65536)
			Harness.Frames(sim, 1)
		end
		sim.Run(15)
		return got, sent
	end

	for _, mode in Harness.Modes do
		it(
			`ratehitch: an honest client at its declared rate through a 3 s hitch: no drops, no strikes (Mode {mode})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = mode })
				local alice = sim.Players[1]
				local got, sent = honestStream(sim, alice, 8, 120, 180, "Move")
				expect(#got).toBe(sent)
				for i, v in got do
					expect(v).toBe(i)
				end
				expect(#sim.Violations(alice)).toBe(0)
				local stats = sim.Stats().Definitions["IntegrationProtocol.Move"].Dropped
				expect(stats.Rate).toBe(0)
			end
		)

		for _, stall in { { Name = "longhitch", Seconds = 8 }, { Name = "stall10s", Seconds = 10 } } do
			it(
				`{stall.Name}: honest 60 Hz clients through {stall.Seconds} s of server stall: no frame lost, no drop, no strike (Mode {mode})`,
				function()
					local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
					local alice, bob = sim.Players[1], sim.Players[2]
					local bobGot = 0
					sim.Server.Ping.On(function()
						bobGot += 1
					end)
					for _ = 1, 30 do
						sim.As(bob).Ping.Fire(1)
					end
					local got, sent = honestStream(sim, alice, stall.Seconds + 4, 60, stall.Seconds * 60, "Move")
					expect(#got).toBe(sent)
					for i, v in got do
						expect(v).toBe(i)
					end
					expect(bobGot).toBe(30)
					expect(Harness.Security(Harness.Server(sim)).InboundLost).toBe(0)
					expect(#sim.Violations(alice)).toBe(0)
					expect(#sim.Violations(bob)).toBe(0)
					expect(sim.Stats().Definitions["IntegrationProtocol.Move"].Dropped.Rate).toBe(0)
				end
			)
		end
	end

	for _, mode in Harness.Modes do
		it(`uploadhitch: 30 KB C2S uploads through a stall mid-upload are all delivered (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local got = {}
			sim.Server.Upload.On(function(_, data)
				table.insert(got, data)
			end)
			local payloads = {}
			for i = 1, 4 do
				payloads[i] = Harness.Noise(30000, i)
			end
			for i, payload in payloads do
				sim.As(alice).Upload.Fire(payload)
				if i == 2 then
					Harness.Frames(sim, 1)
					sim.Stall(150) -- 2.5 s while the chunks are in flight
				end
				sim.Run(1)
			end
			sim.Run(10)
			expect(#got).toBe(4)
			for i, data in got do
				expect(buffer.tostring(data)).toBe(buffer.tostring(payloads[i]))
			end
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	local Late = Net.Define("IntegrationProtocolAckDrop", { Shout = Net.ToServer(t.U16) })
	local lateRecord = Internal.BundleRecord(Late)
	for _, mode in Harness.Modes do
		it(
			`ackdrop: a DEFINE_ACK lost to a backlog overflow leads to REHELLO, then Ready, with 0 strikes (Mode {mode})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = mode })
				local alice = sim.Players[1]
				local server = Harness.Server(sim)
				Runtime.Register(server, lateRecord)
				sim.Step(2)
				local shouts = 0
				Internal.Faces.Build(server, lateRecord, "Server").Shout.On(function()
					shouts += 1
				end)
				local readies = {}
				sim.ServerNet.Server.OnReady(function(_, info)
					table.insert(readies, info)
				end)
				local client = Harness.Client(sim, alice)
				local face = nil
				-- The stall lasts about 23 seconds. The server admits 630 frames,
				-- defers 600 and loses the rest.
				sim.Stall(1400)
				for frame = 1, 1400 do
					sim.As(alice).Move.Fire(frame)
					if frame == 1350 then
						-- DEFINE_ACK leaves in one of the lost frames.
						Runtime.Register(client, lateRecord)
						face = Internal.Faces.Build(client, lateRecord, "Client")
					end
					if face ~= nil then
						face.Shout.Fire(frame)
					end
					Harness.Frames(sim, 1)
				end
				Harness.StepUntil(sim, function()
					return #readies >= 1
				end, 60 * 30, "Ready after the REHELLO")
				expect(Harness.Security(server).InboundLost > 0).toBe(true)
				expect(readies[1].Rekeyed).toBe(true)
				expect(readies[1].InboundLost > 0).toBe(true)
				-- CONFIRM in the new handshake acknowledges the define, so Shout can
				-- arrive.
				local before = shouts
				face.Shout.Fire(1)
				sim.Step(2)
				expect(shouts).toBe(before + 1)
				expect(#sim.Violations(alice)).toBe(0)
			end
		)
	end

	for _, mode in Harness.Modes do
		it(
			`confirmdrop: a CONFIRM deferred behind an empty bucket and lost to a forced overflow leads to REHELLO, then Ready, with 0 strikes (Mode {mode})`,
			function()
				local Backlog = require(Signet.Gate.Backlog)
				local sim = track.Loopback(Bundle, { Mode = mode, Players = 0, Manual = true })
				local readies = {}
				sim.ServerNet.Server.OnReady(function(player, info)
					table.insert(readies, { player, info })
				end)
				local got = {}
				sim.Server.Ping.On(function(_, v)
					table.insert(got, v)
				end)
				local alice = sim.AddPlayer()
				local session = nil
				Harness.StepUntil(sim, function()
					session = Harness.Session(sim, alice)
					return session ~= nil and session.State == "Await"
				end, 600, "the Welcome is sent")
				local sent = Harness.CaptureC2S(sim, alice, "R")
				local ps = Harness.PlayerState(sim, alice)
				local bucket = Buckets(ps).RFrames
				local tokens = bucket.Tokens
				bucket.Tokens = 0
				bucket.Last = math.huge
				local push = Backlog.Push
				local refused = 0
				local lost = nil
				Backlog.Push = function(_rt, _ps, _session, frame)
					lost = frame
					refused += 1
					Backlog.Push = push
					bucket.Tokens = tokens
					bucket.Last = MockNet.Now(sim._MockNet)
					return false
				end
				local ok, err = pcall(function()
					for frame = 1, 120 do -- client keeps sending at 60 Hz
						sim.As(alice).Move.Fire(frame)
						Harness.Frames(sim, 1)
					end
				end)
				Backlog.Push = push
				if not ok then
					error(err, 0)
				end
				expect(refused).toBe(1)
				expect(buffer.tostring(lost)).toBe(buffer.tostring(sent[1]))
				expect(Harness.Security(Harness.Server(sim)).InboundLost).toBe(1)
				-- Finishing well inside the 30-second ConfirmTimeout shows that REHELLO
				-- restarts the handshake.
				Harness.StepUntil(sim, function()
					return #readies >= 1
				end, 60 * 5, "Ready after the REHELLO")
				expect(readies[1][1]).toBe(alice)
				expect(readies[1][2].InboundLost).toBe(1)
				expect(#readies).toBe(1)
				sim.As(alice).Ping.Fire(7)
				sim.Step(2)
				expect(got).toEqual({ 7 })
				expect(#sim.Violations(alice)).toBe(0)
			end
		)
	end

	for _, mode in Harness.Modes do
		it(
			`enginedrop: one engine-dropped S2C frame loses only its own records; later frames still open (Mode {mode})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = mode })
				local alice = sim.Players[1]
				local got = {}
				sim.As(alice).Note.On(function(v)
					table.insert(got, v)
				end)
				sim.Server.Note.Fire(alice, 1)
				sim.Step()
				MockNet.InjectDrop(sim._MockNet, alice, "R", 1)
				sim.Server.Note.Fire(alice, 2)
				sim.Step()
				sim.Server.Note.Fire(alice, 3)
				sim.Step()
				expect(got).toEqual({ 1, 3 })
				expect(Harness.Security(Harness.Client(sim, alice)).MacFailures.R).toBe(0)
			end
		)
	end
end)

describe("smallstructs: no false positives for honest bursts", function()
	local Burst = Net.Define("IntegrationProtocolBurst", {
		Hit = Net.ToServer({ id = t.U8, x = t.U8, y = t.U8 }, { RateLimit = { PerSecond = 600, Burst = 1200 } }),
		Blip = Net.ToServer(t.U8, { Delivery = "Unreliable", RateLimit = { PerSecond = 600, Burst = 1200 } }),
		Flags = Net.ToServer(t.Array(t.Bool, 1000)),
		Bytes = Net.ToServer(t.Array(t.U8, 1024)),
		Pairs = Net.ToServer(t.Array({ a = t.U8, b = t.U16 }, 256)),
	})

	for _, mode in Harness.Modes do
		it(`delivers 400 three-byte struct events fired in one frame with 0 strikes (Mode {mode})`, function()
			local sim = track.Loopback(Burst, { Mode = mode })
			local alice = sim.Players[1]
			local hits = {}
			sim.Server.Hit.On(function(_, hit)
				-- A Jest assertion per call would exceed the handler CPU budget, so
				-- check the hits afterwards.
				table.insert(hits, hit)
			end)
			for i = 1, 400 do
				sim.As(alice).Hit.Fire({ id = i % 256, x = (i % 256) % 7, y = 1 })
			end
			sim.Step(4)
			expect(#hits).toBe(400)
			for _, hit in hits do
				expect(hit.x).toBe(hit.id % 7)
			end
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	it("never packs more events into one datagram than the server accepts", function()
		local sim = track.Loopback(Burst, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Blip.On(function()
			got += 1
		end)
		for i = 1, 400 do
			sim.As(alice).Blip.Fire(i % 256)
		end
		sim.Step(2)
		-- Only one datagram fits per frame. Unreliable overflow can drop without
		-- costing Alice a strike.
		expect(got > 0).toBe(true)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("accepts maximal honest arrays with 0 strikes", function()
		local sim = track.Loopback(Burst, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = {}
		for _, path in { "Flags", "Bytes", "Pairs" } do
			sim.Server[path].On(function(_, v)
				got[path] = #v
			end)
		end
		local flags, bytes, pairs = table.create(1000, true), table.create(1024, 255), {}
		for i = 1, 256 do
			pairs[i] = { a = 255, b = 65535 }
		end
		sim.As(alice).Flags.Fire(flags)
		sim.As(alice).Bytes.Fire(bytes)
		sim.As(alice).Pairs.Fire(pairs)
		sim.Step(3)
		expect(got).toEqual({ Flags = 1000, Bytes = 1024, Pairs = 256 })
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("queues", function()
	it("iterflood: one player cannot crowd every other player out of a Net.Iter queue", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 3 })
		local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
		local poll = Net.Iter(sim.Server.Move, { Max = 64 })
		expect(poll()).toBeNil()
		for i = 1, 300 do
			sim.Forge(alice, "Move", i)
		end
		for i = 1, 5 do
			sim.As(bob).Move.Fire(i)
			sim.As(carol).Move.Fire(100 + i)
		end
		sim.Step(3)
		local per = {}
		for _, player in poll do
			per[player] = (per[player] or 0) + 1
		end
		expect(per[bob]).toBe(5)
		expect(per[carol]).toBe(5)
		expect(per[alice] <= 64).toBe(true)
	end)

	it("prelistener: events that arrive before the first listener are delivered to it, in order", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		for i = 1, 3 do
			sim.As(alice).Ping.Fire(i)
			sim.Server.Note.Fire(alice, 10 + i)
		end
		sim.Step(3)
		local up, down = {}, {}
		sim.Server.Ping.On(function(_, v)
			table.insert(up, v)
		end)
		sim.As(alice).Note.On(function(v)
			table.insert(down, v)
		end)
		sim.Step()
		expect(up).toEqual({ 1, 2, 3 })
		expect(down).toEqual({ 11, 12, 13 })
	end)

	for _, mode in Harness.Modes do
		it(`bulk: Priority Bulk records arrive in order using spare budget only (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local got = {}
			sim.As(alice).Feed.On(function(b)
				table.insert(got, buffer.readu16(b, 0))
			end)
			local notes = 0
			sim.As(alice).Note.On(function()
				notes += 1
			end)
			for i = 1, 40 do
				local b = Harness.Noise(4096, i)
				buffer.writeu16(b, 0, i)
				sim.Server.Feed.Fire(alice, b)
			end
			sim.Server.Note.Fire(alice, 1)
			sim.Step(2)
			expect(notes).toBe(1)
			Harness.StepUntil(sim, function()
				return #got == 40
			end, 60 * 15, "bulk drained")
			for i = 1, 40 do
				expect(got[i]).toBe(i)
			end
		end)
	end

	it("bulk: a frame's bulk records take what its reliable records and datagrams leave of main", function()
		local Shared = Net.Define("IntegrationProtocolBulkBudget", {
			Note = Net.ToClient(t.Buffer(1024)),
			Feed = Net.ToClient(t.Buffer(4096), { Priority = "Bulk" }),
			Tick = Net.ToClient(t.Buffer(900), { Delivery = "Unreliable" }),
		})
		-- Start with 1,000 main tokens and no reserve. Return the balance after one
		-- flush and whether it sent the bulk record.
		local function flush(note: number, tick: number, feed: number): (number, boolean)
			local sim = track.Loopback(Shared, { Mode = "Off" })
			local alice = sim.Players[1]
			local session = Harness.Session(sim, alice)
			local fed = false
			sim.As(alice).Feed.On(function()
				fed = true
			end)
			local now = Harness.Server(sim).Clock.Now()
			session.Bucket.Tokens, session.Bucket.Last = 1000, now
			session.Reserve.Tokens, session.Reserve.Last = 0, now
			if note > 0 then
				sim.Server.Note.Fire(alice, Harness.Noise(note, 3))
			end
			sim.Server.Feed.Fire(alice, Harness.Noise(feed, 1))
			sim.Server.Tick.Fire(alice, Harness.Noise(tick, 2))
			sim.ServerNet.Flush()
			local left, sent = session.Bucket.Tokens, session.Bulk.Count == 0
			Harness.StepUntil(sim, function()
				return fed
			end, 60, "the bulk record")
			return left, sent
		end
		-- A 900-byte datagram and a 900-byte bulk record each fit alone. Together they
		-- exceed the budget, so bulk waits for a refill.
		local left, sent = flush(0, 900, 900)
		expect(left >= 0).toBe(true)
		expect(sent).toBe(false)
		-- A 400-byte record and a 300-byte datagram leave room for a 100-byte bulk
		-- record in this flush.
		left, sent = flush(400, 300, 100)
		expect(left >= 0).toBe(true)
		expect(sent).toBe(true)
	end)
end)

describe("flushing", function()
	it("flushcap: a client calling Net.Flush every 240 Hz tick still sends at most 60 frames per second", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local frames = Harness.CaptureC2S(sim, alice, "R")
		local got = 0
		sim.Server.Move.On(function()
			got += 1
		end)
		local clientNet = sim.ClientNet(alice)
		for i = 1, 60 do
			for _ = 1, 4 do
				sim.As(alice).Move.Fire(i)
				clientNet.Flush()
			end
			Harness.Frames(sim, 1)
		end
		sim.Step(3)
		expect(#frames <= 62).toBe(true)
		expect(got).toBe(240)
		expect(#sim.Violations(alice)).toBe(0)
		local security = Harness.Security(Harness.Server(sim))
		expect(security.GateDrops.R).toBe(0)
	end)

	it("flushcap: a mid-frame server Net.Flush with FireAll and RotateGroupKey mis-decodes nothing", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local logs = {}
		for _, p in sim.Players do
			logs[p] = {}
			sim.As(p).Wave.On(function(v)
				table.insert(logs[p], v)
			end)
		end
		for i = 1, 30 do
			sim.Server.Wave.FireAll(i * 2 - 1)
			sim.ServerNet.Flush()
			sim.Server.Wave.FireAll(i * 2)
			if i % 10 == 0 then
				sim.ServerNet.Server.RotateGroupKey()
			end
			Harness.Frames(sim, 1)
		end
		sim.Run(7)
		for _, p in sim.Players do
			expect(#logs[p]).toBe(60)
			for k, v in logs[p] do
				expect(v).toBe(k)
			end
			expect(#sim.Violations(p)).toBe(0)
			expect(Harness.Security(Harness.Client(sim, p)).DecodeFailures.Structural).toBe(0)
		end
	end)

	it("flushfault: a throw in one player's flush re-handshakes that player and never stops the others", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local logs = Harness.Logs()
		local readies = {}
		sim.ServerNet.Server.OnReady(function(player)
			table.insert(readies, player)
		end)
		local session = Harness.Session(sim, alice)
		local got = {}
		sim.As(bob).Note.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.Note.Fire(alice, 1)
		-- An impossible end offset makes Alice's queued record throw on every flush
		-- attempt.
		session.Rel.Ends[session.Rel.Count] = 1e9
		sim.Server.Note.Fire(bob, 2)
		sim.Step(2)
		expect(got).toEqual({ 2 })
		expect(#logs.Find("FLUSH_ERROR")).toBe(1)
		Harness.StepUntil(sim, function()
			return table.find(readies, alice) ~= nil
		end, 300, "alice re-handshakes")
		logs.Stop()
		local after = 0
		sim.As(alice).Note.On(function()
			after += 1
		end)
		sim.Server.Note.Fire(alice, 3)
		sim.Step(2)
		expect(after).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("bcastheavy", function()
	local Heavy = Net.Define("IntegrationProtocolHeavy", {
		Snapshot = Net.ToClient(t.Buffer(2400)),
		Ask = Net.Call(t.U16, t.U16, { Timeout = 5 }),
	})

	it("keeps every reply within its timeout under an over-budget 20 Hz broadcast, without resyncs", function()
		local sim = track.Loopback(Heavy, { Mode = "Integrity", Players = 24 })
		local logs = Harness.Logs()
		local resyncs = 0
		sim.ServerNet.Server.OnResyncNeeded(function()
			resyncs += 1
		end)
		sim.Server.Ask.Handle(function(_, v)
			return v
		end)
		local snapshots = {}
		for _, p in sim.Players do
			snapshots[p] = 0
			sim.As(p).Snapshot.On(function()
				snapshots[p] += 1
			end)
		end
		local replies, failures, latest = 0, {}, 0
		local blob = Harness.Noise(2200, 1)
		for frame = 1, 60 * 12 do
			if frame % 3 == 0 then
				-- At 20 Hz, 2.2 KB per send costs 44 KB/s against a 32 KB/s budget.
				sim.Server.Snapshot.FireAll(blob)
			end
			if frame % 60 == 0 then
				for i, p in sim.Players do
					local client = sim.As(p)
					local sent = Harness.MockNet.Now(sim._MockNet)
					sim.Spawn(function()
						local r = client.Ask.Try(i)
						if r.Ok then
							replies += 1
							latest = math.max(latest, Harness.MockNet.Now(sim._MockNet) - sent)
						else
							table.insert(failures, r.Error)
						end
					end)
				end
			end
			Harness.Frames(sim, 1)
		end
		sim.Run(3)
		logs.Stop()
		expect(failures).toEqual({})
		expect(replies).toBe(24 * 12)
		-- On a zero-latency connection the request and reply each take a flush slot.
		expect(latest <= 4 / 60 + 1e-6).toBe(true)
		expect(resyncs).toBe(0)
		local over = logs.Find("BROADCAST_OVER_BUDGET")
		expect(#over >= 1).toBe(true)
		-- Sched/Fanout and Sched/Budget count bytes per send plan. The warning must
		-- name the heaviest definition in this window.
		expect((string.find(over[1].Message, "IntegrationProtocolHeavy.Snapshot", 1, true))).never.toBeNil()
		for _, p in sim.Players do
			expect(snapshots[p] > 100).toBe(true)
			expect(#sim.Violations(p)).toBe(0)
		end
	end)
end)

describe("flushfault in a handshake job", function()
	it("retries a player whose handshake job threw, while every other player's traffic continues", function()
		local Handshake = require(Signet.Wire.Handshake)
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 1 })
		local bob = sim.Players[1]
		local logs = Harness.Logs()
		local welcomeBody = Handshake.WelcomeBody
		local thrown = 0
		Handshake.WelcomeBody = function(...)
			if thrown == 0 then
				thrown += 1
				error("injected handshake fault")
			end
			return welcomeBody(...)
		end
		local ok, err = pcall(function()
			-- AddPlayer waits for Ready through the first job's error and the client's
			-- successful retry.
			local alice = sim.AddPlayer()
			expect(thrown).toBe(1)
			expect(sim.ServerNet.Server.IsReady(alice)).toBe(true)
			expect(#sim.Violations(alice)).toBe(0)
		end)
		Handshake.WelcomeBody = welcomeBody
		logs.Stop()
		if not ok then
			error(err, 0)
		end
		expect(#logs.Find("FLUSH_ERROR")).toBe(1)
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		sim.As(bob).Ping.Fire(1)
		sim.Step()
		expect(got).toBe(1)
	end)
end)

describe("deadlines", function()
	it("pingdeadline: a reply within Timeout arrives under 150 ms one-way latency (allowance from ping)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Conditions = { Latency = 0.15 } })
		local alice = sim.Players[1]
		local deadline
		sim.Server.Ask.Handle(function(_, v, context)
			deadline = context.Deadline
			Harness.Server(sim).Scheduler.Wait(1.8) -- most of the 2-second budget
			return v
		end)
		local client = sim.As(alice)
		local result = sim.Await(function()
			return client.Ask.Try(4)
		end, 60 * 10)
		expect(result).toEqual({ Ok = true, Value = 4 })
		expect(deadline).never.toBeNil()
	end)
end)

describe("hotpool", function()
	it("spills hot members past 127 ids to cold ids with a warning, and both sides agree on them", function()
		local first, second = {}, {}
		for i = 1, 70 do
			first["E" .. i] = Net.ToServer(t.U8, { Delivery = "Unreliable" })
			second["E" .. i] = Net.ToServer(t.U8, { Delivery = "Unreliable" })
		end
		local A = Net.Define("IntegrationProtocolHotA", first)
		local B = Net.Define("IntegrationProtocolHotB", second)
		local logs = Harness.Logs()
		local sim = track.Loopback(A, { Mode = "Integrity", Defines = { B } })
		logs.Stop()
		expect(#logs.Find("HOT_POOL_EXHAUSTED") >= 1).toBe(true)
		local alice = sim.Players[1]
		local recordB = Internal.BundleRecord(B)
		local serverB = Internal.Faces.Build(Harness.Server(sim), recordB, "Server")
		local clientB = Internal.Faces.Build(Harness.Client(sim, alice), recordB, "Client")
		local got = {}
		serverB.E70.On(function(_, v)
			table.insert(got, v)
		end)
		sim.Server.E1.On(function(_, v)
			table.insert(got, v)
		end)
		clientB.E70.Fire(7)
		sim.As(alice).E1.Fire(1)
		sim.Step(2)
		table.sort(got)
		expect(got).toEqual({ 1, 7 })
		local ms = Runtime.Member(Harness.Server(sim), recordB.ByPath.E70)
		expect(ms.GlobalC2S >= 128).toBe(true)
	end)

	it("autohot: a define below the reserve takes 1-byte ids for every member, a larger one splits", function()
		-- The larger define's hot block puts its Hot member first and fills the
		-- remaining IDs through 95.
		local small = Net.Define("IntegrationProtocolAutoSmall", {
			Ping = Net.ToServer(t.U8),
			Ask = Net.Call(t.U8, t.U8),
		})
		local members = { Fast = Net.ToServer(t.U8, { Hot = true }), Ask = Net.Call(t.U8, t.U8) }
		for i = 1, 96 do
			members[string.format("E%02d", i)] = Net.ToServer(t.U8)
		end
		local big = Net.Define("IntegrationProtocolAutoBig", members)
		local logs = Harness.Logs()
		local sim = track.Loopback(small, { Mode = "Integrity", Defines = { big } })
		logs.Stop()
		expect(#logs.Find("HOT_POOL_EXHAUSTED")).toBe(0)
		local alice = sim.Players[1]
		local server, client = Harness.Server(sim), Harness.Client(sim, alice)
		local recordSmall, recordBig = Internal.BundleRecord(small), Internal.BundleRecord(big)
		local function ids(defineRecord, path)
			local s = Runtime.Member(server, defineRecord.ByPath[path]).GlobalC2S
			expect(Runtime.Member(client, defineRecord.ByPath[path]).GlobalC2S).toBe(s)
			return s
		end
		expect(ids(recordSmall, "Ping") < 128).toBe(true)
		expect(ids(recordSmall, "Ask") < 128).toBe(true)
		expect(ids(recordBig, "Fast") < 128).toBe(true)
		expect(ids(recordBig, "Ask") < 128).toBe(true)
		expect(ids(recordBig, "E91")).toBe(95)
		expect(ids(recordBig, "E92") >= 128).toBe(true)
		expect(ids(recordBig, "E96") >= 128).toBe(true)
		local serverBig = Internal.Faces.Build(server, recordBig, "Server")
		local clientBig = Internal.Faces.Build(client, recordBig, "Client")
		local got = {}
		for _, face in { sim.Server.Ping, serverBig.Fast, serverBig.E96 } do
			face.On(function(_, v)
				table.insert(got, v)
			end)
		end
		sim.Server.Ask.Handle(function(_, v)
			return v + 1
		end)
		serverBig.Ask.Handle(function(_, v)
			return v + 2
		end)
		sim.As(alice).Ping.Fire(1)
		clientBig.Fast.Fire(2)
		clientBig.E96.Fire(3)
		sim.Step(2)
		table.sort(got)
		expect(got).toEqual({ 1, 2, 3 })
		local replies = sim.Await(function()
			return { sim.As(alice).Ask.Try(10), clientBig.Ask.Try(20) }
		end)
		expect(replies).toEqual({ { Ok = true, Value = 11 }, { Ok = true, Value = 22 } })
		expect(sim.Violations(alice)).toEqual({})
	end)
end)

describe("memory: the per-player ceiling", function()
	local Store = Net.Define("IntegrationProtocolStore", {
		Push = Net.ToClient(t.Buffer(8192)),
	})

	for _, mode in Harness.Modes do
		it(
			`abandons an upload that would cross MemoryCeiling silently, and accepts uploads once memory is free (Mode {mode})`,
			function()
				local sim = track.Loopback(Bundle, {
					Mode = mode,
					Config = { Server = { MemoryCeiling = 49152 } },
				})
				local alice = sim.Players[1]
				local server = Harness.Server(sim)
				-- Alice has yet to require Store, so its 32 KB of held records count
				-- against her memory limit.
				Runtime.Register(server, Internal.BundleRecord(Store))
				sim.Step(2)
				local store = Internal.Faces.Build(server, Internal.BundleRecord(Store), "Server")
				for i = 1, 4 do
					store.Push.Fire(alice, Harness.Noise(8000, i))
				end
				sim.Step(2)
				local ps = Harness.PlayerState(sim, alice)
				expect(ps.Memory >= 32000).toBe(true)
				local got = 0
				sim.Server.Upload.On(function()
					got += 1
				end)
				-- The 32 KB hold and 30 KB upload exceed the 48 KB limit.
				sim.As(alice).Upload.Fire(Harness.Noise(30000, 9))
				sim.Run(2)
				expect(got).toBe(0)
				local security = Harness.Security(server)
				expect(security.MemoryCeilingHits >= 1).toBe(true)
				expect(#sim.Violations(alice)).toBe(0)
				-- Registering Store drains the hold and releases enough memory for the
				-- next upload.
				Runtime.Register(Harness.Client(sim, alice), Internal.BundleRecord(Store))
				sim.Step(5)
				expect(ps.Memory).toBe(0)
				-- Wait out the FRAG silent window for the abandoned upload's remaining
				-- chunks.
				sim.Run(5)
				sim.As(alice).Upload.Fire(Harness.Noise(30000, 10))
				sim.Run(3)
				expect(got).toBe(1)
				expect(#sim.Violations(alice)).toBe(0)
			end
		)
	end
end)
