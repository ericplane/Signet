--!nonstrict
-- A client that loses the reliable sequence window can request a fresh handshake.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local MockNet = Harness.MockNet
local t = Net.T
local Caps = require(Signet.Core.Defaults).Caps
local Stream = require(Signet.Sched.Stream)
local Flush = require(Signet.Sched.Flush)
local ClientSession = require(Signet.Session.Client)

local Bundle = Net.Define("IntegrationSelfHeal", {
	Ping = Net.ToServer(t.U16),
	Blip = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
	Note = Net.ToClient(t.U16),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Shout = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
})

-- Only signed server frames can fall outside the sequence window.
local track = Harness.Tracker(true)
afterEach(track.Cleanup)

local DEAF = 1200 -- consecutive losses beyond the 1,151-frame window

local function collect(face): { number }
	local got = {}
	face.On(function(...)
		local v = select(select("#", ...), ...)
		table.insert(got, v)
	end)
	return got
end

local function range(a: number, b: number): { number }
	local out = {}
	for i = a, b do
		table.insert(out, i)
	end
	return out
end

local function kinds(sim, player): { string }
	local out = {}
	for _, v in sim.Violations(player) do
		table.insert(out, v.Kind)
	end
	return out
end

local function resyncs(rt)
	return Harness.Security(rt).Resync
end

-- Send one Note on R to a single player or one Wave on B to everyone.
local function sender(sim, player, laneName: string)
	return function(v: number)
		if laneName == "R" then
			sim.Server.Note.Fire(player, v)
		else
			sim.Server.Wave.FireAll(v)
		end
	end
end

-- Append RESYNC to the client's control stream so it carries the proper session
-- authentication.
local function forgeResync(sim, player, laneId: number)
	local client = Harness.Client(sim, player)
	local cs = client.Client
	Stream.AppendRaw(cs.Ctrl, buffer.fromstring(`\0\16{string.char(laneId)}`), 0, 3, nil, 0, 0, nil, 0)
	cs.WantFlush = true
	Flush.MarkDirty(client)
end

describe("a deaf S2C lane heals", function()
	for _, case in { { "R", "Hybrid" }, { "R", "Poly1305" }, { "B", "Hybrid" }, { "B", "Poly1305" } } do
		local laneName, mac = case[1], case[2]
		it(
			`{DEAF} S2C {laneName} frames lost in a row: RESYNC after {Caps.ResyncFrames} more, fresh keys, receives again (Mac {mac})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Profile = { Mac = mac } } })
				local alice = sim.Players[1]
				local client = Harness.Client(sim, alice)
				local server = Harness.Server(sim)
				local send = sender(sim, alice, laneName)
				local got = collect(if laneName == "R" then sim.As(alice).Note else sim.As(alice).Wave)
				local pings = collect(sim.Server.Ping)
				local readies, clientReadies = {}, {}
				sim.ServerNet.Server.OnReady(function(_, info)
					table.insert(readies, info)
				end)
				client.Signals.Ready:Connect(function(info)
					table.insert(clientReadies, info)
				end)
				for i = 1, 3 do
					send(i)
					Harness.Frames(sim, 1)
				end
				sim.Step(2)
				expect(got).toEqual({ 1, 2, 3 })
				local profile = table.clone(client.Profile)
				local oldS2C = buffer.tostring(Harness.Session(sim, alice).Keys.S2C_R)
				local oldNonce = buffer.tostring(client.Client.Nonce)
				local oldGeneration = Harness.Session(sim, alice).Generation

				MockNet.InjectDrop(sim._MockNet, alice, laneName, DEAF)
				for i = 1, DEAF do
					send(100 + i)
					Harness.Frames(sim, 1)
				end
				-- Later frames on this lane keep failing. After Caps.ResyncFrames
				-- consecutive failures the client asks for fresh keys.
				local failed = Harness.Security(client).GateDrops[laneName]
				expect(failed).toBe(0)
				local v = 2000
				while resyncs(client).Sent == 0 do
					expect(failed < Caps.ResyncFrames and v < 2000 + 2 * Caps.ResyncFrames).toBe(true)
					v += 1
					send(v)
					Harness.Frames(sim, 1)
					failed = Harness.Security(client).GateDrops[laneName]
				end
				expect(failed).toBe(Caps.ResyncFrames)
				expect(got).toEqual({ 1, 2, 3 })
				Harness.StepUntil(sim, function()
					return resyncs(server).Honoured == 1
				end, 10, "the server honours the RESYNC")
				-- Everything sent during recovery must wait for the new keys and arrive
				-- in order.
				table.clear(got)
				for i = 1, 40 do
					send(5000 + i)
					sim.As(alice).Ping.Fire(i)
					Harness.Frames(sim, 1)
				end
				Harness.StepUntil(sim, function()
					return #got >= 40 and Harness.Ready(sim, alice)
				end, 600, "records after the RESYNC")
				sim.Step(2)
				expect(got).toEqual(range(5001, 5040))
				-- Check both lanes under the new keys.
				local notes, waves = collect(sim.As(alice).Note), collect(sim.As(alice).Wave)
				for i = 1, 20 do
					sim.Server.Note.Fire(alice, 6000 + i)
					sim.Server.Wave.FireAll(7000 + i)
					Harness.Frames(sim, 1)
				end
				sim.Step(2)
				expect(notes).toEqual(range(6001, 6020))
				expect(waves).toEqual(range(7001, 7020))
				expect(#pings >= 40).toBe(true)

				-- A free handshake replaces keys and nonces but keeps the profile. Each
				-- side must receive one Ready with Rekeyed set.
				local session = Harness.Session(sim, alice)
				expect(session.Generation).toBe(oldGeneration + 1)
				expect(buffer.tostring(session.Keys.S2C_R) ~= oldS2C).toBe(true)
				expect(buffer.tostring(client.Client.Nonce) ~= oldNonce).toBe(true)
				for key, value in profile do
					expect(`{key} {tostring(client.Profile[key])}`).toBe(`{key} {tostring(value)}`)
				end
				expect(#readies).toBe(1)
				expect(readies[1].Rekeyed).toBe(true)
				expect(#clientReadies).toBe(1)
				expect(clientReadies[1].Rekeyed).toBe(true)
				expect(Harness.PlayerState(sim, alice).Rekeys).toBe(0)
				expect(resyncs(client)).toEqual({ Sent = 1, Honoured = 0, Throttled = 0 })
				expect(resyncs(server)).toEqual({ Sent = 0, Honoured = 1, Throttled = 0 })
				expect(kinds(sim, alice)).toEqual({})
			end
		)
	end

	for _, laneName in { "R", "B" } do
		it(`records sent while a slow client's Hello is still on its way wait for the new keys ({laneName})`, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			local server = Harness.Server(sim)
			local send = sender(sim, alice, laneName)
			local got = collect(if laneName == "R" then sim.As(alice).Note else sim.As(alice).Wave)
			-- Hold the handshake lane for 30 frames after RESYNC to simulate key
			-- generation across several Heartbeats.
			local transport = client.Transport
			local fire = transport.FireServer
			local held = {}
			transport.FireServer = function(lane, ...)
				if lane == "H" then
					table.insert(held, table.pack(...))
					return
				end
				return fire(lane, ...)
			end
			-- B counts failures only after a frame opens in the epoch announced by
			-- REKEY.
			send(1)
			sim.Step(2)
			expect(got).toEqual({ 1 })
			MockNet.InjectDrop(sim._MockNet, alice, laneName, DEAF)
			local v = 1
			while resyncs(client).Sent == 0 do
				v += 1
				send(v)
				Harness.Frames(sim, 1)
			end
			Harness.StepUntil(sim, function()
				return resyncs(server).Honoured == 1
			end, 10, "the server honours the RESYNC")
			table.clear(got)
			for i = 1, 30 do
				send(5000 + i)
				Harness.Frames(sim, 1)
			end
			expect(#held).toBe(1)
			transport.FireServer = fire
			fire("H", table.unpack(held[1], 1, held[1].n))
			for i = 31, 60 do
				send(5000 + i)
				Harness.Frames(sim, 1)
			end
			Harness.StepUntil(sim, function()
				return #got >= 60 and Harness.Ready(sim, alice)
			end, 600, "every record after the RESYNC")
			sim.Step(2)
			expect(got).toEqual(range(5001, 5060))
			expect(Harness.PlayerState(sim, alice).Rekeys).toBe(0)
			expect(kinds(sim, alice)).toEqual({})
		end)
	end
end)

-- Hold a reliable frame in the backlog while the handshake lane processes a Hello.
describe("a RESYNC the server holds back still heals an honest client", function()
	local HOLD = 12 -- seconds the server holds the RESYNC frame back

	-- Drop enough reliable frames to trigger recovery and observe the resulting
	-- request.
	local function deafen(sim, alice, state, expected: number, hold: number?): number
		local client = Harness.Client(sim, alice)
		MockNet.InjectDrop(sim._MockNet, alice, "R", DEAF)
		for _ = 1, DEAF do
			state.V += 1
			sim.Server.Note.Fire(alice, state.V)
			Harness.Frames(sim, 1)
		end
		local base = Harness.Security(client).GateDrops.R
		while resyncs(client).Sent < expected do
			if hold ~= nil and Harness.Security(client).GateDrops.R - base == Caps.ResyncFrames - 1 then
				local ps = Harness.PlayerState(sim, alice)
				Buckets(ps).CpuUntil = Harness.Server(sim).Clock.Now() + hold
				hold = nil
			end
			state.V += 1
			sim.Server.Note.Fire(alice, state.V)
			Harness.Frames(sim, 1)
		end
		return MockNet.Now(sim._MockNet)
	end

	local function ready(sim, alice, frames: number, what: string)
		local client = Harness.Client(sim, alice)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice) and client.Client.State == "Ready"
		end, frames, what)
	end

	it(`re-key budget spent, deaf twice, the first RESYNC held {HOLD} s: never struck, honoured both times`, function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		-- Studio exempts hot reloads from the per-player limit on key changes.
		server.Studio = false
		local ps = Harness.PlayerState(sim, alice)
		-- Charging this Hello would cause a HandshakeBudget strike.
		ps.Rekeys = Caps.ClientRekeysPerPlayer
		local notes = collect(sim.As(alice).Note)
		local state = { V = 0 }
		local generation = Harness.Session(sim, alice).Generation
		local first = deafen(sim, alice, state, 1, HOLD)
		ready(sim, alice, (HOLD + 15) * 60, "Ready after the held RESYNC")
		expect(resyncs(server)).toEqual({ Sent = 0, Honoured = 1, Throttled = 0 })
		expect(Harness.Session(sim, alice).Generation).toBe(generation + 1)
		expect(kinds(sim, alice)).toEqual({})
		-- The server starts its cooldown when RESYNC arrives. The client starts its own
		-- when RESYNC leaves.
		local second = deafen(sim, alice, state, 2)
		expect(second - first < Caps.ResyncClientCooldown + 1).toBe(true)
		ready(sim, alice, 600, "Ready after the second RESYNC")
		expect(resyncs(server)).toEqual({ Sent = 0, Honoured = 2, Throttled = 0 })
		expect(Harness.Session(sim, alice).Generation).toBe(generation + 2)
		table.clear(notes)
		sim.Server.Note.Fire(alice, 1)
		sim.Step(2)
		expect(notes).toEqual({ 1 })
		expect(ps.Rekeys).toBe(Caps.ClientRekeysPerPlayer)
		expect(kinds(sim, alice)).toEqual({})
	end)

	it("with re-keys left, the Hello behind a held RESYNC is free and the RESYNC is not discarded", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		server.Studio = false
		local ps = Harness.PlayerState(sim, alice)
		deafen(sim, alice, { V = 0 }, 1, HOLD)
		Harness.Frames(sim, 30)
		expect(Harness.Session(sim, alice).State).toBe("Est")
		expect(resyncs(server).Honoured).toBe(0)
		ready(sim, alice, (HOLD + 15) * 60, "Ready after the held RESYNC")
		expect(resyncs(server)).toEqual({ Sent = 0, Honoured = 1, Throttled = 0 })
		expect(Harness.Security(server).RehandshakeDropped).toBe(0)
		expect(Harness.Security(server).HelloCooldown).toBe(0)
		expect(ps.Rekeys).toBe(0)
		expect(kinds(sim, alice)).toEqual({})
	end)
end)

describe("honest loss and reordering never send a RESYNC", function()
	for _, laneName in { "R", "B" } do
		it(`1,151 S2C {laneName} frames lost in a row, three times: the gap windows map each, no RESYNC`, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			local send = sender(sim, alice, laneName)
			local got = collect(if laneName == "R" then sim.As(alice).Note else sim.As(alice).Wave)
			local v = 0
			for _ = 1, 3 do
				for _ = 1, 3 do
					v += 1
					send(v)
					Harness.Frames(sim, 1)
				end
				sim.Step(2)
				MockNet.InjectDrop(sim._MockNet, alice, laneName, 1151)
				local before = client.Stats.Lanes[laneName].FramesIn
				for _ = 1, 1151 do
					send(65535)
					Harness.Frames(sim, 1)
				end
				sim.Step(2)
				expect(client.Stats.Lanes[laneName].FramesIn).toBe(before)
				expect(Harness.Security(client).Resync.Sent).toBe(0)
			end
			for _ = 1, 5 do
				v += 1
				send(v)
				Harness.Frames(sim, 1)
			end
			sim.Step(2)
			local kept = {}
			for _, x in got do
				if x ~= 65535 then
					table.insert(kept, x)
				end
			end
			expect(kept).toEqual(range(1, v))
			local security = Harness.Security(client)
			expect(security.MacFailures[laneName]).toBe(0)
			expect(security.Resync.Sent).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	it("a B lane deaf from its REKEY on (no frame opened yet) heals at the next rotation instead", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Server = { RotateEvery = 30 } } })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local waves = collect(sim.As(alice).Wave)
		local epoch = Harness.Server(sim).GroupKey.Keys.Epoch
		MockNet.InjectDrop(sim._MockNet, alice, "B", DEAF)
		local v = 0
		while Harness.Server(sim).GroupKey.Keys.Epoch == epoch do
			v += 1
			sim.Server.Wave.FireAll(v)
			Harness.Frames(sim, 1)
		end
		-- Before rotation, failures must already exceed Caps.ResyncFrames after the
		-- initial losses.
		expect(v > DEAF + Caps.ResyncFrames).toBe(true)
		expect(#waves).toBe(0)
		local rotatedAt = v
		for _ = 1, 60 do
			v += 1
			sim.Server.Wave.FireAll(v)
			Harness.Frames(sim, 1)
		end
		sim.Step(2)
		expect(#waves > 0).toBe(true)
		expect(waves[1] > rotatedAt - 3).toBe(true)
		expect(waves[#waves]).toBe(v)
		expect(Harness.Security(client).Resync.Sent).toBe(0)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("30 s of lossy, jittery, reordering traffic with rotations and a server REHELLO: no RESYNC", function()
		local sim = track.Loopback(Bundle, {
			Mode = "Integrity",
			Players = 2,
			Conditions = { Latency = 0.08, Jitter = 0.05, Loss = 0.3, Duplicate = 0.1, Reorder = 0.3 },
			Config = { Server = { RotateEvery = 5 } },
		})
		local alice, bob = sim.Players[1], sim.Players[2]
		local server = Harness.Server(sim)
		local notes, waves = collect(sim.As(alice).Note), collect(sim.As(alice).Wave)
		local bobWaves = collect(sim.As(bob).Wave)
		local pings = collect(sim.Server.Ping)
		for i = 1, 1800 do
			sim.Server.Note.Fire(alice, i)
			sim.Server.Wave.FireAll(i)
			sim.Server.Shout.FireAll(i)
			sim.As(alice).Ping.Fire(i)
			sim.As(alice).Blip.Fire(i)
			if i == 900 then
				require(Signet.Session.Server).Rehello(server, Harness.Session(sim, alice), 1)
			end
			Harness.Frames(sim, 1)
		end
		Harness.StepUntil(sim, function()
			return #notes >= 1800 and #waves >= 1800 and #bobWaves >= 1800
		end, 600, "every reliable record")
		expect(notes).toEqual(range(1, 1800))
		expect(waves).toEqual(range(1, 1800))
		expect(bobWaves).toEqual(range(1, 1800))
		for k = 2, #pings do
			expect(pings[k] > pings[k - 1]).toBe(true)
		end
		for _, player in { alice, bob } do
			local security = Harness.Security(Harness.Client(sim, player))
			expect(security.Resync.Sent).toBe(0)
			expect(security.MacFailures.R + security.MacFailures.B).toBe(0)
		end
		expect(Harness.Security(server).Resync).toEqual({ Sent = 0, Honoured = 0, Throttled = 0 })
		expect(#sim.Violations(alice)).toBe(0)
		expect(#sim.Violations(bob)).toBe(0)
	end)
end)

describe("Mode Off", function()
	for _, laneName in { "R", "B" } do
		it(`{DEAF} S2C {laneName} frames lost in a row: the next frames arrive at once, nothing to heal`, function()
			local sim = track.Loopback(Bundle, { Mode = "Off" })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			local send = sender(sim, alice, laneName)
			local got = collect(if laneName == "R" then sim.As(alice).Note else sim.As(alice).Wave)
			MockNet.InjectDrop(sim._MockNet, alice, laneName, DEAF)
			for i = 1, DEAF do
				send(i)
				Harness.Frames(sim, 1)
			end
			sim.Step(2)
			local lost = #got
			for i = 1, 300 do
				send(5000 + i)
				Harness.Frames(sim, 1)
			end
			sim.Step(2)
			expect(#got - lost).toBe(300)
			expect(got[#got]).toBe(5300)
			expect(Harness.Security(client).Resync.Sent).toBe(0)
			expect(Harness.Security(client).GateDrops[laneName]).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	it("an Off server honours a RESYNC once per key series, like an Integrity one", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local client = Harness.Client(sim, alice)
		local notes = collect(sim.As(alice).Note)
		forgeResync(sim, alice, 1)
		Harness.StepUntil(sim, function()
			return resyncs(server).Honoured == 1
		end, 10, "honoured")
		ClientSession.OnRehello(client, 1)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice) and client.Client.State == "Ready"
		end, 600, "Ready again")
		sim.Server.Note.Fire(alice, 7)
		sim.Step(2)
		expect(notes).toEqual({ 7 })
		expect(Harness.PlayerState(sim, alice).Rekeys).toBe(0)
		expect(kinds(sim, alice)).toEqual({})
	end)
end)

describe("a spammed, forged or replayed RESYNC buys nothing", function()
	it("a second RESYNC under the same keys, or one naming another lane, is a BadControl strike", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		forgeResync(sim, alice, 1)
		Harness.StepUntil(sim, function()
			return resyncs(server).Honoured == 1
		end, 10, "honoured")
		forgeResync(sim, alice, 4)
		Harness.StepUntil(sim, function()
			return #sim.Violations(alice) > 0
		end, 10, "a strike")
		expect(kinds(sim, alice)).toEqual({ "BadControl" })
		expect(resyncs(server)).toEqual({ Sent = 0, Honoured = 1, Throttled = 0 })
		local other = track.Loopback(Bundle, { Mode = "Integrity" })
		local bob = other.Players[1]
		forgeResync(other, bob, 2) -- U uses seq16 and needs no recovery
		Harness.StepUntil(other, function()
			return #other.Violations(bob) > 0
		end, 10, "a strike")
		expect(kinds(other, bob)).toEqual({ "BadControl" })
		expect(resyncs(Harness.Server(other)).Honoured).toBe(0)
	end)

	it("one free re-handshake per REHELLO cooldown; inside it the Hello is a charged client re-key", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local client = Harness.Client(sim, alice)
		-- Studio exempts hot reloads from the per-player limit on key changes.
		server.Studio = false
		local ps = Harness.PlayerState(sim, alice)
		local function cycle(what: string)
			-- Discard the client's keys and send a new Hello.
			ClientSession.OnRehello(client, 1)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice) and client.Client.State == "Ready"
			end, 1200, what)
		end
		-- The first RESYNC is free.
		forgeResync(sim, alice, 1)
		Harness.StepUntil(sim, function()
			return resyncs(server).Honoured == 1
		end, 10, "honoured")
		cycle("the free re-handshake")
		expect(ps.Rekeys).toBe(0)
		-- The second RESYNC falls inside the cooldown. Its Hello waits out
		-- NewKeyCooldown and counts against the budget.
		forgeResync(sim, alice, 1)
		Harness.StepUntil(sim, function()
			return resyncs(server).Throttled == 1
		end, 10, "throttled")
		cycle("the charged re-key")
		expect(ps.Rekeys).toBe(1)
		expect(Harness.Security(server).HelloCooldown >= 1).toBe(true)
		-- The third RESYNC is throttled too. With the budget spent, its Hello earns a
		-- HandshakeBudget strike.
		ps.Rekeys = Caps.ClientRekeysPerPlayer
		local generation = Harness.Session(sim, alice).Generation
		forgeResync(sim, alice, 4)
		Harness.StepUntil(sim, function()
			return resyncs(server).Throttled == 2
		end, 10, "throttled again")
		ClientSession.OnRehello(client, 1)
		Harness.StepUntil(sim, function()
			return table.find(kinds(sim, alice), "HandshakeBudget") ~= nil
		end, 1200, "HandshakeBudget")
		expect(Harness.Session(sim, alice).Generation).toBe(generation)
		expect(resyncs(server)).toEqual({ Sent = 0, Honoured = 1, Throttled = 2 })
	end)

	it("an honest client deaf twice within 65 s asks again only after its own cooldown, honoured both times", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local client = Harness.Client(sim, alice)
		local notes = collect(sim.As(alice).Note)
		local v = 0
		local function deaf(expected: number): number
			MockNet.InjectDrop(sim._MockNet, alice, "R", DEAF)
			for _ = 1, DEAF do
				v += 1
				sim.Server.Note.Fire(alice, v)
				Harness.Frames(sim, 1)
			end
			while resyncs(client).Sent < expected do
				v += 1
				sim.Server.Note.Fire(alice, v)
				Harness.Frames(sim, 1)
			end
			local at = MockNet.Now(sim._MockNet)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice) and client.Client.State == "Ready"
			end, 600, "Ready again")
			return at
		end
		local first = deaf(1)
		local second = deaf(2)
		expect(second - first >= Caps.ResyncClientCooldown).toBe(true)
		expect(second - first < Caps.ResyncClientCooldown + 1).toBe(true)
		table.clear(notes)
		sim.Server.Note.Fire(alice, 1)
		sim.Step(2)
		expect(notes).toEqual({ 1 })
		expect(resyncs(server)).toEqual({ Sent = 0, Honoured = 2, Throttled = 0 })
		expect(Harness.PlayerState(sim, alice).Rekeys).toBe(0)
		expect(kinds(sim, alice)).toEqual({})
	end)

	it("a forged RESYNC (wrong tag) is a Mac strike; a replayed one never opens", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local client = Harness.Client(sim, alice)
		local tag = server.Profile.TagBytes
		local forged = buffer.create(1 + 3 + tag)
		-- Use the next sequence number so only the tag fails.
		buffer.writeu8(forged, 0, (Harness.Session(sim, alice).RxR.Last + 1) % 256)
		buffer.writestring(forged, 1, "\0\16\1")
		sim.Inject(alice, "R", forged)
		expect(kinds(sim, alice)).toEqual({ "Mac" })
		expect(resyncs(server).Honoured).toBe(0)

		-- Capture RESYNC during an ordinary recovery.
		local up = Harness.CaptureC2S(sim, alice, "R")
		local pings = collect(sim.Server.Ping)
		sim.As(alice).Ping.Fire(1)
		sim.Step(2)
		local oldPing = up[#up]
		MockNet.InjectDrop(sim._MockNet, alice, "R", DEAF)
		local v = 0
		while resyncs(client).Sent == 0 do
			v += 1
			sim.Server.Note.Fire(alice, v)
			Harness.Frames(sim, 1)
		end
		local resyncFrame = up[#up]
		expect(buffer.len(resyncFrame)).toBe(1 + 3 + tag)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice) and client.Client.State == "Ready"
		end, 600, "Ready again")
		local generation = Harness.Session(sim, alice).Generation
		-- Neither a repeated RESYNC nor an old Ping may open during the key grace
		-- period or after it.
		sim.Inject(alice, "R", resyncFrame)
		sim.Inject(alice, "R", oldPing)
		sim.Run(3)
		sim.Inject(alice, "R", resyncFrame)
		sim.Step(2)
		expect(kinds(sim, alice)).toEqual({ "Mac", "Mac", "Mac", "Mac" })
		expect(pings).toEqual({ 1 })
		expect(Harness.Session(sim, alice).Generation).toBe(generation)
		expect(resyncs(server)).toEqual({ Sent = 0, Honoured = 1, Throttled = 0 })
	end)
end)

-- Once the client spends its budget, the server allows one exchange per
-- RehelloCooldown.
describe("a spent re-key budget", function()
	it("Welcomes that never open spend the re-key budget; once they open the client is Ready in a cooldown", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		server.Studio = false
		local fire, corrupt = server.Transport.FireClient, true
		server.Transport.FireClient = function(lane, player, frame, ...)
			-- Flip the last byte of a Welcome.
			if corrupt and lane == "H" and buffer.readu8(frame, 0) == 2 then
				local copy = buffer.create(buffer.len(frame))
				buffer.copy(copy, 0, frame)
				local last = buffer.len(copy) - 1
				buffer.writeu8(copy, last, bit32.bxor(buffer.readu8(copy, last), 1))
				frame = copy
			end
			return fire(lane, player, frame, ...)
		end
		Harness.StepUntil(sim, function()
			return table.find(kinds(sim, alice), "HandshakeBudget") ~= nil
		end, 120 * 60, "the re-key budget spent")
		local ps = Harness.PlayerState(sim, alice)
		expect(ps.Rekeys).toBe(Caps.ClientRekeysPerPlayer)
		corrupt = false
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, (Caps.RehelloCooldown + 15) * 60, "Ready once the Welcomes open")
		expect(ps.Rekeys).toBe(Caps.ClientRekeysPerPlayer + 1)
		local notes = collect(sim.As(alice).Note)
		sim.Server.Note.Fire(alice, 1)
		sim.Step(2)
		expect(notes).toEqual({ 1 })
		for _, kind in kinds(sim, alice) do
			expect(kind).toBe("HandshakeBudget")
		end
	end)
end)
