--!nonstrict
-- These checks follow queued records, values and player state through joins, late
-- defines, key changes and departures.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("IntegrationLifecycle", {
	Ping = Net.ToServer(t.U16),
	Note = Net.ToClient(t.U16),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Blob = Net.ToClient(t.Buffer(2048)),
	Ask = Net.Call(t.U8, t.U8),
})

-- Register Late separately so no simulation starts with it.
local Late = Net.Define("IntegrationLifecycleLate", {
	Shout = Net.ToServer(t.U16),
	Tell = Net.ToClient(t.U16),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Level = Net.Value(t.U8, { Default = 1 }),
})

-- Two shapes share a define name to simulate clients with different module versions.
local MismatchServer = Net.Define("IntegrationLifecycleShop", { Price = Net.ToClient(t.U8), Buy = Net.ToServer(t.U8) })
local MismatchClient = Net.Define("IntegrationLifecycleShop", { Price = Net.ToClient(t.U16), Buy = Net.ToServer(t.U8) })

local lateRecord = Internal.BundleRecord(Late)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function frames(sim, n)
	Harness.Frames(sim, n)
end

describe("players leaving and rejoining", function()
	for _, mode in Harness.Modes do
		it(`forgets a player completely and handshakes the rejoin as a fresh session in Mode {mode}`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local server = Harness.Server(sim)
			local group = sim.ServerNet.Group("IntegrationLifecycleRejoin")
			group:Add(alice)
			sim.ServerNet.Server.Grant(alice, "IntegrationLifecycleLate")
			local userId = alice.UserId
			sim.RemovePlayer(alice)
			sim.Step(2)
			expect(server.Sessions[alice]).toBeNil()
			expect(server.PlayerStates[alice]).toBeNil()
			expect(Harness.Leaks(server, alice)).toEqual({})
			local again = sim.AddPlayer({ UserId = userId })
			expect(again).never.toBe(alice)
			expect(sim.ServerNet.Server.IsReady(again)).toBe(true)
			expect(group:Has(again)).toBe(false)
			local got = {}
			sim.Server.Ping.On(function(player, v)
				got[player] = v
			end)
			sim.As(again).Ping.Fire(1)
			sim.As(bob).Ping.Fire(2)
			sim.Step()
			expect(got[again]).toBe(1)
			expect(got[bob]).toBe(2)
			expect(got[alice]).toBeNil()
			expect(#sim.Violations(again)).toBe(0)
		end)
	end

	it("leaves no per-player state behind after many join/leave cycles at random moments", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		sim.Server.Ask.Handle(function(_, v)
			return v
		end)
		local departed = {}
		for cycle = 1, 30 do
			local p = sim.AddPlayer({ LoadDelay = (cycle % 3) * 0.05 })
			sim.Server.Note.Fire(p, cycle)
			sim.Server.Wave.FireAll(cycle)
			local client = sim.As(p)
			sim.Spawn(function()
				client.Ask.Try(1)
			end)
			client.Ping.Fire(cycle)
			-- Vary the departure across the handshake, the drain and normal play.
			frames(sim, cycle % 7)
			sim.RemovePlayer(p)
			table.insert(departed, p)
		end
		sim.Step(10)
		for _, p in departed do
			expect(Harness.Leaks(server, p)).toEqual({})
		end
		expect(next(server.Sessions)).toBeNil()
		expect(next(server.PlayerStates)).toBeNil()
	end)
end)

describe("latedefine: the server registers a define after the handshakes", function()
	for _, mode in Harness.Modes do
		it(`sends DEFINES to every session, releases the client hold queue, exactly once, in Mode {mode}`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local server = Harness.Server(sim)
			-- Both clients require Late before the server, so their sends wait in
			-- client hold queues.
			local clientFaces = {}
			for _, p in sim.Players do
				Runtime.Register(Harness.Client(sim, p), lateRecord)
				clientFaces[p] = Internal.Faces.Build(Harness.Client(sim, p), lateRecord, "Client")
			end
			for i = 1, 3 do
				clientFaces[alice].Shout.Fire(i)
			end
			sim.Step(3)
			Runtime.Register(server, lateRecord)
			local serverFace = Internal.Faces.Build(server, lateRecord, "Server")
			local shouts = {}
			serverFace.Shout.On(function(player, v)
				table.insert(shouts, { player, v })
			end)
			local tells = {}
			for _, p in sim.Players do
				tells[p] = {}
				clientFaces[p].Tell.On(function(v)
					table.insert(tells[p], v)
				end)
			end
			sim.Step(4)
			expect(#shouts).toBe(3)
			for i = 1, 3 do
				expect(shouts[i][1]).toBe(alice)
				expect(shouts[i][2]).toBe(i)
			end
			serverFace.Tell.Fire(bob, 9)
			serverFace.Tell.FireAll(10)
			sim.Step(3)
			expect(tells[alice]).toEqual({ 10 })
			expect(tells[bob]).toEqual({ 9, 10 })
			expect(#sim.Violations(alice)).toBe(0)
			expect(#sim.Violations(bob)).toBe(0)
		end)
	end
end)

describe("lazyrequire: a client requires a define long after Ready", function()
	for _, mode in Harness.Modes do
		it(`holds, installs values first, drains in order, then LIVE: no loss, no duplicate (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2, Defines = {} })
			local alice, bob = sim.Players[1], sim.Players[2]
			local server = Harness.Server(sim)
			Runtime.Register(server, lateRecord)
			-- Bob requires the define immediately. Alice waits.
			Runtime.Register(Harness.Client(sim, bob), lateRecord)
			sim.Step(3)
			local serverFace = Internal.Faces.Build(server, lateRecord, "Server")
			serverFace.Level.Set(7)
			local lateDs = server.DefinesByName.IntegrationLifecycleLate
			local fired = {}
			-- Records fired while Alice has a hold queue must drain in exact send
			-- order.
			local exactUpTo = 0
			local n = 0
			local function fire()
				local held = server.PlayerStates[alice].Holds[lateDs] ~= nil
				n += 1
				serverFace.Wave.FireAll(n)
				n += 1
				serverFace.Tell.Fire(alice, n)
				table.insert(fired, n - 1)
				table.insert(fired, n)
				if held then
					exactUpTo = #fired
				end
			end
			-- Only Bob has acknowledged the define. Alice's records must wait while
			-- Bob's arrive.
			for _ = 1, 10 do
				fire()
				frames(sim, 1)
			end
			local aliceClient = Harness.Client(sim, alice)
			local log = {}
			-- FireAll runs in every frame around Alice's acknowledgement to expose
			-- ordering gaps.
			Runtime.Register(aliceClient, lateRecord)
			local face = Internal.Faces.Build(aliceClient, lateRecord, "Client")
			face.Level.Observe(function(v)
				table.insert(log, "level" .. v)
			end)
			face.Wave.On(function(v)
				table.insert(log, v)
			end)
			face.Tell.On(function(v)
				table.insert(log, v)
			end)
			for _ = 1, 20 do
				fire()
				frames(sim, 1)
			end
			sim.Step(10)
			-- Observe reports the default immediately. The installed value must then
			-- arrive before any held record.
			expect(log[1]).toBe("level1")
			expect(log[2]).toBe("level7")
			local records = table.move(log, 3, #log, 1, {})
			expect(#records).toBe(#fired)
			local seen = {}
			for _, v in records do
				expect(seen[v]).toBeNil()
				seen[v] = true
			end
			-- The hold queue must preserve send order through LIVE.
			expect(exactUpTo >= 20).toBe(true)
			expect(table.move(records, 1, exactUpTo, 1, {})).toEqual(table.move(fired, 1, exactUpTo, 1, {}))
			-- After LIVE, broadcasts and unicasts each keep their own order.
			local lastOdd, lastEven = 0, 0
			for _, v in records do
				if v % 2 == 1 then
					expect(v > lastOdd).toBe(true)
					lastOdd = v
				else
					expect(v > lastEven).toBe(true)
					lastEven = v
				end
			end
			expect(aliceClient.DefinesByName.IntegrationLifecycleLate.Live).toBe(true)
			expect(server.PlayerStates[alice].Holds[lateDs]).toBeNil()
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)

describe("notrequired and ackflood", function()
	it("drops a define's hold queue 30 s after Est without an ACK, then a late ACK re-enables it", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local logs = Harness.Logs()
		Runtime.Register(server, lateRecord)
		sim.Step(2)
		local serverFace = Internal.Faces.Build(server, lateRecord, "Server")
		serverFace.Level.Set(5)
		for i = 1, 3 do
			serverFace.Tell.Fire(alice, i)
		end
		sim.Step(2)
		local ds = server.DefinesByName.IntegrationLifecycleLate
		expect(server.PlayerStates[alice].Holds[ds]).never.toBeNil()
		sim.Run(31)
		logs.Stop()
		expect(server.PlayerStates[alice].Holds[ds]).toBeNil()
		expect(Harness.Session(sim, alice).NotRequired[ds]).toBe(true)
		expect(Harness.Security(server).HoldExpired >= 3).toBe(true)
		expect(#logs.Find("DEFINE_NOT_REQUIRED_BY_CLIENT")).toBe(1)
		serverFace.Tell.Fire(alice, 4) -- skipped while NotRequired
		sim.Step(2)
		-- Requiring the define installs values and starts new deliveries. Events missed
		-- during the gap stay lost.
		local client = Harness.Client(sim, alice)
		Runtime.Register(client, lateRecord)
		local face = Internal.Faces.Build(client, lateRecord, "Client")
		local got = {}
		face.Tell.On(function(v)
			table.insert(got, v)
		end)
		sim.Step(3)
		expect(face.Level.Get()).toBe(5)
		serverFace.Tell.Fire(alice, 5)
		sim.Step(2)
		expect(got).toEqual({ 5 })
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("ackflood: a repeated or flipped DEFINE_ACK is a high BadControl strike and installs values once", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		-- A Studio client would answer again after a hot reload.
		Harness.Server(sim).Studio = false
		local Records = require(ReplicatedStorage.Packages.Signet.Wire.Records)
		local Flush = require(ReplicatedStorage.Packages.Signet.Sched.Flush)
		local slot = client.DefinesByName.IntegrationLifecycle.Slot
		expect(slot).never.toBeNil()
		local function ack(status)
			Records.WriteDefineAck(client.Client.Ctrl, { { Slot = slot, Status = status } })
			client.Client.WantFlush = true
			Flush.MarkDirty(client)
			sim.Step(2)
		end
		ack(0)
		local violations = sim.Violations(alice)
		expect(#violations).toBe(1)
		expect(violations[1].Kind).toBe("BadControl")
		expect(violations[1].Severity).toBe("High")
		ack(1)
		expect(#sim.Violations(alice) >= 1).toBe(true)
		expect(sim.ServerNet.Server.Score(alice)).toBe(16)
	end)
end)

describe("client hold queue", function()
	it("warns once in Studio when the client fires a define the server never registered", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local logs = Harness.Logs()
		Runtime.Register(client, lateRecord)
		local face = Internal.Faces.Build(client, lateRecord, "Client")
		face.Shout.Fire(1)
		sim.Run(11)
		logs.Stop()
		expect(#logs.Find("DEFINE_NOT_REGISTERED")).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("definemismatch: one define differs between server and client", function()
	for _, mode in Harness.Modes do
		it(`fails only that define, on both sides, and reports it once (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, {
				Mode = mode,
				Manual = true,
				Players = 0,
				Defines = { MismatchServer },
			})
			local failures = {}
			sim.ServerNet.Server.OnHandshakeFailed(function(player, reason, define)
				table.insert(failures, { player, reason, define })
			end)
			local alice = sim.AddPlayer({ LoadDelay = 0.05 })
			local client = Harness.Client(sim, alice)
			-- A stale live script gives this client a different layout. Studio would
			-- treat the second shape as a hot reload.
			client.Studio = false
			Runtime.Register(client, Internal.BundleRecord(MismatchClient))
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")
			sim.Step(3)
			expect(#failures).toBe(1)
			expect(failures[1][1]).toBe(alice)
			expect(failures[1][2]).toBe("Schema")
			expect(failures[1][3]).toBe("IntegrationLifecycleShop")
			local shopClient = Internal.Faces.Build(client, Internal.BundleRecord(MismatchClient), "Client")
			expect(function()
				shopClient.Buy.Fire(1)
			end).toThrow("schema differs from the server's")
			expect(function()
				shopClient.Price.On(function() end)
			end).toThrow("schema differs from the server's")
			local shopServer =
				Internal.Faces.Build(Harness.Server(sim), Internal.BundleRecord(MismatchServer), "Server")
			local shopMember = Runtime.Member(client, Internal.BundleRecord(MismatchClient).ByPath.Price)
			local prices = shopMember.Stats.Received
			-- The server must discard this define's records for the mismatched player
			-- before sending.
			shopServer.Price.Fire(alice, 3)
			shopServer.Price.FireAll(4)
			local pings, notes = 0, 0
			sim.Server.Ping.On(function()
				pings += 1
			end)
			sim.As(alice).Note.On(function()
				notes += 1
			end)
			sim.As(alice).Ping.Fire(1)
			sim.Server.Note.Fire(alice, 1)
			sim.Step(3)
			expect(shopMember.Stats.Received).toBe(prices)
			expect(pings).toBe(1)
			expect(notes).toBe(1)
			expect(#sim.Violations(alice)).toBe(0)
			expect(#failures).toBe(1)
		end)
	end
end)

describe("drainboundary: the startup drain and the broadcast boundary", function()
	for _, mode in Harness.Modes do
		for phase = 0, 4 do
			it(`keeps exact fire order with CONFIRM landing {phase} frame(s) into the stream (Mode {mode})`, function()
				local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
				-- A small budget keeps the player's 64 KB startup queue busy.
				local alice = sim.AddPlayer({ LoadDelay = 0.5 + phase / 60 })
				sim.ServerNet.Server.SetBudget(alice, 8192)
				local expected = {}
				local blob = Harness.Noise(2000, phase)
				for i = 1, 32 do
					sim.Server.Blob.Fire(alice, blob)
					table.insert(expected, "blob")
					if i % 8 == 0 then
						sim.Server.Note.Fire(alice, i)
						table.insert(expected, "note" .. i)
					end
				end
				local log = {}
				local client = sim.As(alice)
				client.Blob.On(function(b)
					expect(buffer.len(b)).toBe(2000)
					table.insert(log, "blob")
				end)
				client.Note.On(function(v)
					table.insert(log, "note" .. v)
				end)
				client.Wave.On(function(v)
					table.insert(log, "wave" .. v)
				end)
				local wave = 0
				local readyAt = nil
				local exactUpTo = #expected -- records sent before the startup drain finishes
				for frame = 1, 60 * 12 do
					local draining = not Harness.Session(sim, alice).DrainComplete
					wave += 1
					sim.Server.Wave.FireAll(wave)
					table.insert(expected, "wave" .. wave)
					if frame % 5 == 0 then
						sim.Server.Note.Fire(alice, 1000 + frame)
						table.insert(expected, "note" .. (1000 + frame))
					end
					if draining then
						exactUpTo = #expected
					end
					frames(sim, 1)
					if readyAt == nil and Harness.Ready(sim, alice) then
						readyAt = frame
					end
					if readyAt ~= nil and frame > readyAt + 30 then
						break
					end
				end
				sim.Step(5)
				expect(readyAt).never.toBeNil()
				expect(#log).toBe(#expected)
				local seen = {}
				for _, entry in log do
					if entry ~= "blob" then
						expect(seen[entry]).toBeNil()
						seen[entry] = true
					end
				end
				expect(table.move(log, 1, exactUpTo, 1, {})).toEqual(table.move(expected, 1, exactUpTo, 1, {}))
				-- Once the queue drains, B broadcasts and unicast records each keep
				-- their own order.
				local lastWave, lastNote = 0, 0
				for _, entry in log do
					local w = tonumber(string.match(entry, "^wave(%d+)$"))
					local nn = tonumber(string.match(entry, "^note(%d+)$"))
					if w then
						expect(w).toBe(lastWave + 1)
						lastWave = w
					elseif nn then
						expect(nn > lastNote).toBe(true)
						lastNote = nn
					end
				end
				expect(#sim.Violations(alice)).toBe(0)
			end)
		end
	end

	for _, mode in Harness.Modes do
		it(`Net.Flush in OnReady or a WaitReady waiter sends at once and loses nothing (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
			local alice = sim.AddPlayer({ LoadDelay = 0.2 })
			local server = sim.ServerNet.Server
			local pendingAfter = {}
			local function flushNow(player, v)
				sim.Server.Note.Fire(player, v)
				sim.ServerNet.Flush()
				local rel = Harness.Session(sim, player).Rel
				table.insert(pendingAfter, rel.Count - rel.Head + 1)
			end
			server.OnReady(function(player)
				flushNow(player, 1000)
			end)
			sim.Spawn(function()
				if server.WaitReady(alice, 30) then
					flushNow(alice, 1001)
				end
			end)
			local got = {}
			sim.As(alice).Note.On(function(v)
				table.insert(got, v)
			end)
			local expected = {}
			for i = 1, 12 do
				sim.Server.Note.Fire(alice, i)
				table.insert(expected, i)
			end
			table.insert(expected, 1000)
			table.insert(expected, 1001)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")
			sim.Step(5)
			expect(pendingAfter).toEqual({ 0, 0 })
			expect(got).toEqual(expected)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)

describe("re-key during the startup drain", function()
	local Big = Net.Define("IntegrationLifecycleBig", {
		Chunk = Net.ToClient(t.Buffer(60000)),
		Mark = Net.ToClient(t.U16),
	})

	for _, mode in Harness.Modes do
		it(`delivers the startup queue exactly once when a re-key lands mid-FRAG (Mode {mode})`, function()
			-- A 16 KB burst limits server frames to 16 KB, forcing each 40 KB record
			-- into fragments.
			local config = { Server = { OutboundBurst = 16384 } }
			local sim = track.Loopback(Big, { Mode = mode, Manual = true, Players = 0, Config = config })
			local alice = sim.AddPlayer({ LoadDelay = 0.3 })
			sim.ServerNet.Server.SetBudget(alice, 16384)
			local payloads = {}
			for i = 1, 3 do
				payloads[i] = Harness.Noise(40000, 40 + i)
				sim.Server.Chunk.Fire(alice, payloads[i])
				sim.Server.Mark.Fire(alice, i)
			end
			local log = {}
			local client = sim.As(alice)
			client.Chunk.On(function(b)
				for i, p in payloads do
					if buffer.tostring(p) == buffer.tostring(b) then
						table.insert(log, "chunk" .. i)
					end
				end
			end)
			client.Mark.On(function(v)
				table.insert(log, "mark" .. v)
			end)
			local server = Harness.Server(sim)
			-- Wait for the drain to put the first fragment in flight.
			Harness.StepUntil(sim, function()
				local session = Harness.Session(sim, alice)
				return session ~= nil
					and session.State == "Est"
					and session.Rel.HeadOff
						> require(ReplicatedStorage.Packages.Signet.Sched.Stream).Start(session.Rel, session.Rel.Head)
			end, 600, "a FRAG in flight during the drain")
			require(ReplicatedStorage.Packages.Signet.Session.Server).Rehello(server, Harness.Session(sim, alice), 2)
			Harness.StepUntil(sim, function()
				return #log >= 6
			end, 60 * 30, "the whole startup queue")
			sim.Step(5)
			expect(log).toEqual({ "chunk1", "mark1", "chunk2", "mark2", "chunk3", "mark3" })
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)

describe("rotation: group-key epochs", function()
	for _, mode in Harness.Modes do
		it(`delivers every broadcast exactly once across rotations and mid-epoch joins (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2, Manual = true })
			local logs = {}
			local joinedAt = {}
			local function listen(p)
				logs[p] = {}
				sim.As(p).Wave.On(function(v)
					table.insert(logs[p], v)
				end)
			end
			for _, p in sim.Players do
				listen(p)
				joinedAt[p] = 1
			end
			local epochs = {}
			local server = Harness.Server(sim)
			for i = 1, 60 * 20 do
				sim.Server.Wave.FireAll(i)
				if i % 400 == 0 then
					sim.ServerNet.Server.RotateGroupKey()
				end
				if i == 300 or i == 700 then
					local p = sim.AddPlayer()
					listen(p)
					joinedAt[p] = i + 1
				end
				frames(sim, 1)
				local keys = server.GroupKey.Keys
				if keys ~= nil then
					epochs[keys.Epoch] = true
				end
			end
			sim.Step(10)
			local count = 0
			for _ in epochs do
				count += 1
			end
			-- In Mode Off RotateGroupKey sends nothing and the first
			-- epoch remains in use.
			if mode == "Off" then
				expect(count).toBe(1)
			else
				expect(count >= 3).toBe(true)
			end
			for p, log in logs do
				expect(#log > 0).toBe(true)
				local first = log[1]
				-- Consecutive values through the last send rule out loss, duplication
				-- and reordering.
				for k, v in log do
					expect(v).toBe(first + k - 1)
				end
				expect(log[#log]).toBe(60 * 20)
				expect(first <= joinedAt[p]).toBe(true)
				expect(#sim.Violations(p)).toBe(0)
			end
		end)
	end

	it("rotates automatically every RotateEvery seconds", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Server = { RotateEvery = 2 } } })
		local server = Harness.Server(sim)
		local got = {}
		sim.As(sim.Players[1]).Wave.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.Wave.FireAll(0)
		sim.Step()
		local first = server.GroupKey.Keys.Epoch
		for i = 1, 5 * 60 do
			if i % 30 == 0 then
				sim.Server.Wave.FireAll(i)
			end
			frames(sim, 1)
		end
		sim.Step(3)
		expect(server.GroupKey.Keys.Epoch).never.toBe(first)
		expect(#got).toBe(11)
	end)

	for _, s2c in { "Signed", "Unsigned" } do
		it(`a late-acked define keeps receiving FireAll once the epoch number comes round again ({s2c})`, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Profile = { ServerToClient = s2c } } })
			local alice = sim.Players[1]
			local server = Harness.Server(sim)
			Runtime.Register(server, lateRecord)
			local serverFace = Internal.Faces.Build(server, lateRecord, "Server")
			sim.Step(2)
			for i = 1, 200 do
				sim.Server.Wave.FireAll(i)
				frames(sim, 1)
			end
			local client = Harness.Client(sim, alice)
			Runtime.Register(client, lateRecord)
			local got = {}
			Internal.Faces.Build(client, lateRecord, "Client").Wave.On(function(v)
				table.insert(got, v)
			end)
			frames(sim, 20)
			local epoch = server.GroupKey.Keys.Epoch
			local ds = client.DefinesByName.IntegrationLifecycleLate
			expect(ds.LiveEpoch).toBe(epoch)
			if s2c == "Signed" then
				expect(ds.LiveBSeq >= 200).toBe(true)
			end
			serverFace.Wave.FireAll(1)
			frames(sim, 5)
			for _ = 1, Harness.Const.Wire.EpochMax do
				sim.ServerNet.Server.RotateGroupKey()
				sim.Run(5.1)
			end
			-- The epoch byte repeats but the new epoch starts B sequence numbers at 1.
			expect(server.GroupKey.Keys.Epoch).toBe(epoch)
			serverFace.Wave.FireAll(2)
			frames(sim, 5)
			expect(got).toEqual({ 1, 2 })
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)

describe("re-keys", function()
	it("unquarantine: REHELLO, fresh keys, no replay strike, then Ready with Rekeyed", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local before = Harness.Session(sim, alice).Keys
		sim.ServerNet.Server.Flag(alice, "test", "Critical")
		sim.Run(2)
		local readies = {}
		sim.ServerNet.Server.OnReady(function(_, info)
			table.insert(readies, info)
		end)
		sim.ServerNet.Server.Unquarantine(alice)
		Harness.StepUntil(sim, function()
			return #readies == 1
		end, 300, "Ready after Unquarantine")
		expect(readies[1].Rekeyed).toBe(true)
		expect(Harness.Session(sim, alice).Keys).never.toBe(before)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
		local kinds = {}
		for _, v in sim.Violations(alice) do
			table.insert(kinds, v.Kind)
		end
		expect(kinds).toEqual({ "Game" })
	end)

	it(
		"rekeyclient: a client that starts a new key series settles its calls Disconnected and keeps its counters",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local server = Harness.Server(sim)
			local parked
			sim.Server.Ask.Handle(function(_, v)
				parked = coroutine.running()
				coroutine.yield()
				return v
			end)
			local client = sim.As(alice)
			local result
			sim.Spawn(function()
				result = client.Ask.Try(1)
			end)
			sim.Step(2)
			local ps = server.PlayerStates[alice]
			local readies = {}
			sim.ClientNet(alice).Client.OnReady(function(info)
				table.insert(readies, info)
			end)
			-- REHELLO reason 2 starts the same handshake as
			-- Unquarantine or a backlog loss.
			require(ReplicatedStorage.Packages.Signet.Session.Server).Rehello(server, Harness.Session(sim, alice), 2)
			Harness.StepUntil(sim, function()
				return #readies == 1
			end, 300, "client Ready again")
			expect(readies[1].Rekeyed).toBe(true)
			expect(result).toEqual({ Ok = false, Error = "Disconnected" })
			-- The same PlayerState must survive the rekey.
			expect(server.PlayerStates[alice]).toBe(ps)
			coroutine.resume(parked)
			sim.Step(2)
			local got = 0
			sim.Server.Ping.On(function()
				got += 1
			end)
			client.Ping.Fire(1)
			sim.Step()
			expect(got).toBe(1)
			expect(#sim.Violations(alice)).toBe(0)
		end
	)
end)

describe("OFF_MODE_PUBLISHED: a published server in profile Mode Off", function()
	it("refuses Mode Off without Profile.AllowOffLive, and leaves the server signed", function()
		local sim = track.Loopback(Bundle, { Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		server.Host.IsLive = true
		local ok, err = pcall(sim.ServerNet.Configure, { Profile = { Mode = "Off" } })
		expect(ok).toBe(false)
		expect(tostring(err)).toContain('profile Mode "Off" refuses to start on a published server')
		local alice = sim.AddPlayer()
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 600, "alice Ready")
		expect(server.Profile.Mode).toBe(Internal.Const.Mode.Integrity)
	end)

	it("warns once when a Configure after Start switches it Off (opted in), never for Studio or Integrity", function()
		local Log = require(ReplicatedStorage.Packages.Signet.Features.Log)
		Log.Reset() -- clear once-only logs from earlier simulations
		local logs = Harness.Logs()
		-- Simulations default to Studio, where switching to Off needs no warning.
		local studio = track.Loopback(Bundle, { Manual = true, Players = 0 })
		studio.ServerNet.Configure({ Profile = { Mode = "Off" } })
		-- Start a published server in Integrity and switch to Off
		-- before the first Hello.
		local sim = track.Loopback(Bundle, { Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		server.Host.IsLive = true
		sim.ServerNet.Configure({ Server = { Policy = "Report" } })
		expect(#logs.Find("OFF_MODE_PUBLISHED")).toBe(0)
		sim.ServerNet.Configure({ Profile = { Mode = "Off", AllowOffLive = true } })
		sim.ServerNet.Configure({ Profile = { Mode = "Integrity" } })
		sim.ServerNet.Configure({ Profile = { Mode = "Off", AllowOffLive = true } })
		local found = logs.Find("OFF_MODE_PUBLISHED")
		logs.Stop()
		expect(#found).toBe(1)
		expect(found[1].Level).toBe("Warn")
		expect(found[1].Message).toContain('profile Mode "Off" is running in a published place')
		-- The warning must leave the configured profile in effect for the server and
		-- the next client.
		local alice = sim.AddPlayer()
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 600, "alice Ready")
		expect(server.Profile.Mode).toBe(Internal.Const.Mode.Off)
		expect(Harness.Client(sim, alice).Profile.Mode).toBe(Internal.Const.Mode.Off)
	end)

	it(
		"starts the competitor bench's Off entry on a published server and warns; its Integrity entry stays signed",
		function()
			local Log = require(ReplicatedStorage.Packages.Signet.Features.Log)
			local MockNet = Harness.MockNet
			local entries = {
				{ Mode = "Off", Config = { Profile = { Mode = "Off", AllowOffLive = true } }, Warns = 1 },
				{ Mode = "Integrity", Config = { Profile = { Mode = "Integrity", AllowOffLive = nil } }, Warns = 0 },
				{ Mode = "Integrity", Config = {}, Warns = 0 },
			}
			for _, entry in entries do
				Log.Reset()
				local logs = Harness.Logs()
				local net = MockNet.New({ Seed = 7, FakePlayers = Internal.FakePlayers })
				local seams = MockNet.ServerSeams(net)
				seams.Host.IsLive = true
				local rt = Runtime.New({
					Realm = "Server",
					Name = "Server",
					Default = false,
					Config = entry.Config,
					Transport = seams.Transport,
					Clock = seams.Clock,
					Scheduler = seams.Scheduler,
					Entropy = seams.Entropy,
					Host = seams.Host,
				})
				local ok, err = pcall(Runtime.Start, rt)
				local found = logs.Find("OFF_MODE_PUBLISHED")
				logs.Stop()
				pcall(Runtime.Stop, rt)
				MockNet.Destroy(net)
				expect(ok and true or tostring(err)).toBe(true)
				expect(rt.Profile.Mode).toBe((Internal.Const.Mode :: any)[entry.Mode])
				expect(#found).toBe(entry.Warns)
			end
		end
	)

	it("warns once per runtime: a second published server runtime in the same VM warns too", function()
		local Log = require(ReplicatedStorage.Packages.Signet.Features.Log)
		Log.Reset()
		local logs = Harness.Logs()
		for _ = 1, 2 do
			local sim = track.Loopback(Bundle, { Manual = true, Players = 0 })
			Harness.Server(sim).Host.IsLive = true
			sim.ServerNet.Configure({ Profile = { Mode = "Off", AllowOffLive = true } })
			sim.ServerNet.Configure({ Profile = { Mode = "Integrity" } })
			sim.ServerNet.Configure({ Profile = { Mode = "Off", AllowOffLive = true } })
		end
		local found = logs.Find("OFF_MODE_PUBLISHED")
		logs.Stop()
		expect(#found).toBe(2)
	end)
end)

describe("Net.Stop", function()
	itLune("keeps cold On, Once, Guard and Handle registrations when Boot initializes the engine", function()
		Net.Stop()
		local Faces = require(ReplicatedStorage.Packages.Signet.Schema.Faces)
		local face = Bundle.Server
		local on = face.Ping.On(function() end)
		local once = face.Ping.Once(function() end)
		local guard = face.Ping.Guard(function()
			return true
		end)
		local handler = function(_, value)
			return value
		end
		face.Ask.Handle(handler)
		local rt, event = Faces.Info(face.Ping)
		local _, call = Faces.Info(face.Ask)
		expect(rt._EngineState).toBe("Cold")
		expect(rt.Sched).toBeNil()
		expect(#event.Listeners).toBe(2)
		expect(#event.Guards).toBe(1)
		Net._Start()
		expect(rt._EngineState).toBe("Ready")
		expect(#event.Listeners).toBe(2)
		expect(#event.Guards).toBe(1)
		expect(call.Handler).toBe(handler)
		on:Disconnect()
		once:Disconnect()
		guard:Disconnect()
		expect(#event.Listeners).toBe(0)
		expect(#event.Guards).toBe(0)
		Net.Stop()
	end)

	it("makes the faces of a destroyed sim raise the stopped-runtime error", function()
		local sim = Harness.SignetTest.Loopback(Bundle)
		local face = sim.Server.Note
		local clientFace = sim.As(sim.Players[1]).Ping
		sim.Destroy()
		expect(function()
			face.FireAll(1)
		end).toThrow("this face belongs to a stopped runtime")
		expect(function()
			clientFace.Fire(1)
		end).toThrow("this face belongs to a stopped runtime")
	end)

	itLune("stops the default runtime; the bundle resolves against a fresh one afterwards", function()
		Net._Start()
		local before = Bundle.Server.Ping
		local connection = before.On(function() end)
		expect(connection.Connected).toBe(true)
		Net.Stop()
		expect(function()
			before.On(function() end)
		end).toThrow("this face belongs to a stopped runtime")
		local after = Bundle.Server.Ping
		expect(after).never.toBe(before)
		Net._Start()
		local again = after.On(function() end)
		expect(again.Connected).toBe(true)
		again:Disconnect()
		Net.Stop()
	end)
end)
