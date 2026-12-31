--!nonstrict
-- An Integrity session can send unsigned server frames while authenticating client
-- frames.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Budget = require(Signet.Sched.Budget)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Const = Harness.Const
local Runtime = Internal.Runtime
local t = Net.T

local UNSIGNED = { Profile = { ServerToClient = "Unsigned" } }
local SIGNED = { Profile = { ServerToClient = "Signed" } }
local PLAIN_BIT = Const.ProfileBits.PlainS2C

local Bundle = Net.Define("IntegrationPlainS2C", {
	Ping = Net.ToServer(t.U16),
	Move = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
	Upload = Net.ToServer(t.Buffer(1024)),
	Note = Net.ToClient(t.U16),
	Tick = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Pos = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Drift = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Up = Net.ToServer(t.Buffer(30000), { RateLimit = "Upload" }),
	Down = Net.ToClient(t.Buffer(60000)),
	Ask = Net.Call(t.U8, t.U8),
	Back = Net.CallClient(t.U8, t.U8),
	Level = Net.Value(t.U8, { Default = 3 }),
})
local record = Internal.BundleRecord(Bundle)

local Secret = Net.Define("IntegrationPlainS2CSecret", {
	Peek = Net.ToClient(t.U8),
}, { Audience = "Granted" })

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function collect(face): { any }
	local got = {}
	face.On(function(...)
		local n = select("#", ...)
		table.insert(got, if n == 1 then ... else { ... })
	end)
	return got
end

local function kinds(list): { string }
	local out = {}
	for _, v in list do
		table.insert(out, v.Kind)
	end
	return out
end

local function writeVar(b: buffer, c: number, v: number): number
	while v >= 128 do
		buffer.writeu8(b, c, v % 128 + 128)
		v //= 128
		c += 1
	end
	buffer.writeu8(b, c, v)
	return c + 1
end

-- Forge encodes one event for this client with the salted wire ID before the body, as
-- in DecoyKey.spec.
local function eventPayload(sim, player, path, ...)
	local client = Harness.Client(sim, player)
	local member = record.ByPath[path]
	local body, len = Forge.Encode(Net, member.Schema, member.Tuple, "C2S", ...)
	local id = Ids.Encode(client.Client.IdsC2S, Runtime.Member(client, member).GlobalC2S)
	local out = buffer.create(len + 5)
	local c = writeVar(out, 0, id)
	buffer.copy(out, c, body, 0, len)
	local exact = buffer.create(c + len)
	buffer.copy(exact, 0, out, 0, c + len)
	return exact
end

-- Use the session profile the client seals its frames with.
local function c2sProfile(client)
	return { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
end

-- Keep separate lists of frames the server sends this player on the selected lane and
-- frames the player sends back.
local function capture(sim, player)
	return {
		R = Harness.CaptureS2C(sim, player, "R"),
		U = Harness.CaptureS2C(sim, player, "U"),
		B = Harness.CaptureS2C(sim, player, "B"),
		V = Harness.CaptureS2C(sim, player, "V"),
		UpR = Harness.CaptureC2S(sim, player, "R"),
		UpU = Harness.CaptureC2S(sim, player, "U"),
	}
end

-- Send one record per frame on each lane in both directions and measure each frame's
-- length.
local function oneOfEach(sim, player): { [string]: number }
	sim.Step(3)
	local frames = capture(sim, player)
	local function last(list)
		local f = list[#list]
		return if f then buffer.len(f) else -1
	end
	local lengths = {}
	sim.Server.Note.Fire(player, 0x1234)
	sim.Step(2)
	lengths.R = last(frames.R)
	sim.Server.Tick.Fire(player, 0x1234)
	sim.Step(2)
	lengths.U = last(frames.U)
	sim.Server.Wave.FireAll(0x1234)
	sim.Step(2)
	lengths.B = last(frames.B)
	sim.Server.Drift.FireAll(0x1234)
	sim.Step(2)
	lengths.V = last(frames.V)
	sim.As(player).Ping.Fire(0x1234)
	sim.Step(2)
	lengths.UpR = last(frames.UpR)
	sim.As(player).Move.Fire(0x1234)
	sim.Step(2)
	lengths.UpU = last(frames.UpU)
	lengths.Epoch = buffer.readu8(frames.B[#frames.B], 0)
	return lengths
end

describe("Profile.ServerToClient", function()
	it('defaults to "Unsigned", accepts "Signed" and "Unsigned" only, and means nothing in Mode Off', function()
		local Options = Internal.Options
		expect(Options.Config({}).Profile.ServerToClient).toBe("Unsigned")
		expect(Options.Config(SIGNED).Profile.ServerToClient).toBe("Signed")
		for _, bad in { "unsigned", "Off", true, 1 } do
			expect(function()
				Options.Config({ Profile = { ServerToClient = bad } })
			end).toThrow("Config.Profile.ServerToClient")
		end
		local default = Harness.Server(track.Loopback(Bundle, { Players = 0 })).Profile
		expect(default.PlainS2C).toBe(true)
		expect(bit32.band(default.Byte, PLAIN_BIT)).toBe(PLAIN_BIT)
		local signed = Harness.Server(track.Loopback(Bundle, { Players = 0, Config = SIGNED })).Profile
		expect(signed.PlainS2C).toBe(false)
		expect(bit32.band(signed.Byte, PLAIN_BIT)).toBe(0)
		local off = track.Loopback(Bundle, { Mode = "Off", Players = 1, Config = UNSIGNED })
		expect(Harness.Server(off).Profile.PlainS2C).toBe(false)
		expect(Harness.Server(off).Profile.Byte).toBe(0)
		expect(Harness.Client(off, off.Players[1]).Profile.Byte).toBe(0)
	end)

	for _, case in { { "Signed", UNSIGNED, true }, { "the default", SIGNED, false } } do
		local from, switch, plain = case[1], case[2], case[3]
		it(
			`is fixed once the first player handshakes, and a Configure before that switches it (from {from})`,
			function()
				local sim =
					track.Loopback(Bundle, { Manual = true, Players = 0, Config = if plain then SIGNED else nil })
				local server = Harness.Server(sim)
				-- Broadcast before anyone joins so the group key predates the switch.
				sim.Server.Wave.FireAll(1)
				sim.Step()
				expect(server.GroupKey.Keys).never.toBeNil()
				sim.ServerNet.Configure(switch)
				expect(server.Profile.PlainS2C).toBe(plain)
				expect(server.Profile.Mode).toBe(Const.Mode.Integrity)
				expect(server.Host.ServerMode(nil)).toBe("Integrity")
				local alice = sim.AddPlayer()
				Harness.StepUntil(sim, function()
					return Harness.Ready(sim, alice)
				end, 600, "Ready")
				local client = Harness.Client(sim, alice)
				expect(client.Profile.PlainS2C).toBe(plain)
				expect(client.Profile.Byte).toBe(server.Profile.Byte)
				local waves = collect(sim.As(alice).Wave)
				for i = 1, 5 do
					sim.Server.Wave.FireAll(10 + i)
					sim.Step()
				end
				sim.Step(2)
				expect(waves).toEqual({ 11, 12, 13, 14, 15 })
				expect(function()
					sim.ServerNet.Configure(if plain then SIGNED else UNSIGNED)
				end).toThrow("profile and limits are fixed once the first player handshakes")
				expect(#sim.Violations(alice)).toBe(0)
			end
		)
	end

	it("drops the tag and the reliable sequence from server-to-client frames only", function()
		local signed = track.Loopback(Bundle, { Players = 1, Config = SIGNED })
		local plain = track.Loopback(Bundle, { Players = 1, Config = UNSIGNED })
		local server, client = Harness.Server(plain), Harness.Client(plain, plain.Players[1])
		expect(server.Profile.PlainS2C).toBe(true)
		expect(client.Profile.PlainS2C).toBe(true)
		expect(client.Profile.Mode).toBe(Const.Mode.Integrity)
		expect(client.Profile.Byte).toBe(server.Profile.Byte)
		expect(client.Profile.Byte).toBe(Harness.Server(signed).Profile.Byte + PLAIN_BIT)
		expect(client.Crypto).never.toBeNil()
		local a = oneOfEach(signed, signed.Players[1])
		local b = oneOfEach(plain, plain.Players[1])
		local tag = server.Profile.TagBytes
		-- R carries just the ID and U16. B prefixes them with an epoch byte that
		-- includes the single-record flag. U and V keep seq16, after the epoch byte on
		-- V.
		expect(b.R).toBe(1 + 2)
		expect(b.B).toBe(1 + 1 + 2)
		expect(a.R - b.R).toBe(1 + tag)
		expect(a.B - b.B).toBe(1 + tag)
		expect(a.U - b.U).toBe(tag)
		expect(a.V - b.V).toBe(tag)
		expect(b.Epoch).toBe(Const.Wire.SingleRecord + client.GroupKey.Current)
		-- Client frames keep Integrity's lengths. The ID and U16 follow seq8 on R or
		-- seq16 on U, with a tag at the end.
		expect(b.UpR).toBe(1 + 1 + 2 + tag)
		expect(b.UpR).toBe(a.UpR)
		expect(b.UpU).toBe(a.UpU)
		expect(#plain.Violations(plain.Players[1])).toBe(0)
	end)

	-- A frame exactly at the byte limit must fit when no tag or sequence is sent.
	for _, general in { false, true } do
		local path = if general then "the general frame" else "the whole-frame seal"
		it(`fills an R frame to Budget.MaxS2CFrame with no room kept for a seq8 or tag ({path})`, function()
			for _, setting in { "Signed", "Unsigned" } do
				local config = { Profile = { ServerToClient = setting }, Server = { OutboundBurst = 16384 } }
				local sim = track.Loopback(Bundle, { Players = 1, Config = config })
				local player = sim.Players[1]
				local server = Harness.Server(sim)
				local max = Budget.MaxS2CFrame(server)
				expect(max).toBe(16384)
				local over = if setting == "Unsigned" then 0 else 1 + server.Profile.TagBytes
				local downs = collect(sim.As(player).Down)
				local frames = Harness.CaptureS2C(sim, player, "R")
				sim.Step(3)
				sim.Server.Down.Fire(player, Harness.Noise(1000, 1))
				sim.Step(3)
				local header = buffer.len(frames[#frames]) - over - 1000
				local before = #frames
				sim.Server.Down.Fire(player, Harness.Noise(max - header, 2))
				if general then
					sim.Server.Pos.Fire(player, 1)
				end
				sim.Step(4)
				expect(#downs).toBe(2)
				expect(buffer.len(downs[2])).toBe(max - header)
				if setting == "Unsigned" then
					expect(#frames - before).toBe(1)
					expect(buffer.len(frames[#frames])).toBe(max)
				else
					expect(#frames - before > 1).toBe(true)
				end
				expect(#sim.Violations(player)).toBe(0)
			end
		end)
	end

	-- Run every feature end to end with signed and unsigned server frames.
	for _, setting in { "Unsigned", "Signed" } do
		it(
			`carries every lane both ways, calls, values, fragments, grants, rotation, re-keys, joins ({setting})`,
			function()
				local config = { Profile = { ServerToClient = setting } }
				local sim = track.Loopback(Bundle, { Players = 3, Config = config, Defines = { Secret } })
				local alice, bob = sim.Players[1], sim.Players[2]
				local server = sim.ServerNet.Server
				local pings, moves = collect(sim.Server.Ping), collect(sim.Server.Move)
				local notes, ticks = collect(sim.As(alice).Note), collect(sim.As(alice).Tick)
				local poses, waves, drifts =
					collect(sim.As(bob).Pos), collect(sim.As(bob).Wave), collect(sim.As(bob).Drift)
				local aliceWaves, aliceDrifts = collect(sim.As(alice).Wave), collect(sim.As(alice).Drift)
				for i = 1, 20 do
					sim.As(alice).Ping.Fire(i)
					sim.As(alice).Move.Fire(i)
					sim.Server.Note.Fire(alice, i)
					sim.Server.Tick.Fire(alice, i)
					sim.Server.Pos.Fire(bob, i)
					sim.Server.Wave.FireAll(i)
					sim.Server.Drift.FireAll(i)
					sim.Step()
				end
				sim.Step(2)
				expect(#pings).toBe(20)
				expect(pings[20][2]).toBe(20)
				expect(#moves).toBe(20)
				expect(notes[20]).toBe(20)
				expect(#ticks).toBe(20)
				expect(poses[#poses]).toBe(20)
				expect(#waves).toBe(20)
				expect(waves[20]).toBe(20)
				expect(#drifts).toBe(20)

				sim.Server.Ask.Handle(function(_, v)
					return v + 1
				end)
				sim.As(alice).Back.Handle(function(v)
					return v * 2
				end)
				expect(sim.Await(function()
					return sim.As(alice).Ask.Invoke(41)
				end)).toBe(42)
				expect(sim.Await(function()
					return sim.Server.Back.Invoke(alice, 21)
				end)).toBe(42)

				-- Include values and fragmented records in both directions.
				sim.Server.Level.Set(9)
				sim.Step(2)
				expect(sim.As(bob).Level.Get()).toBe(9)
				local ups, downs = collect(sim.Server.Up), collect(sim.As(bob).Down)
				sim.As(alice).Up.Fire(Harness.Noise(24000, 1))
				sim.Server.Down.Fire(bob, Harness.Noise(50000, 2))
				Harness.StepUntil(sim, function()
					return #ups == 1 and #downs == 1
				end, 300, "fragments")
				expect(buffer.len(ups[1][2])).toBe(24000)
				expect(buffer.len(downs[1])).toBe(50000)

				local peeks = collect(sim.AsOf(Secret, bob).Peek)
				server.Grant(bob, "IntegrationPlainS2CSecret")
				sim.Step(2)
				sim.ServerOf(Secret).Peek.Fire(bob, 7)
				sim.Step(2)
				expect(peeks).toEqual({ 7 })
				server.Revoke(bob, "IntegrationPlainS2CSecret")
				sim.Step(2)

				-- Rotation changes the salt for IDs on both broadcast lanes. Both lanes
				-- must keep delivering in the new epoch.
				expect(#aliceWaves).toBe(20)
				expect(#aliceDrifts).toBe(20)
				table.clear(aliceWaves)
				table.clear(aliceDrifts)
				local epoch = Harness.Client(sim, alice).GroupKey.Current
				sim.Run(6)
				server.RotateGroupKey()
				for i = 1, 10 do
					sim.Server.Wave.FireAll(i)
					sim.Server.Drift.FireAll(i)
					sim.Step()
				end
				sim.Step(2)
				expect(Harness.Client(sim, alice).GroupKey.Current).never.toBe(epoch)
				expect(Harness.Client(sim, alice).GroupKey.Epochs[epoch]).never.toBeNil()
				expect(aliceWaves).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 })
				expect(#aliceDrifts).toBe(10)

				-- Unquarantine sends REHELLO and negotiates keys again. When traffic
				-- resumes the session must keep the selected signing policy.
				local readies = {}
				server.OnReady(function(player, info)
					table.insert(readies, { player, info.Rekeyed })
				end)
				server.Flag(alice, "PlainS2C", "Critical")
				expect(server.IsQuarantined(alice)).toBe(true)
				server.Unquarantine(alice)
				Harness.StepUntil(sim, function()
					return #readies > 0 and Harness.Ready(sim, alice)
				end, 600, "Ready after Unquarantine")
				expect(readies[1][2]).toBe(true)
				expect(Harness.Client(sim, alice).Profile.PlainS2C).toBe(setting == "Unsigned")
				local again = collect(sim.As(alice).Note)
				sim.Server.Note.Fire(alice, 5)
				sim.As(alice).Ping.Fire(6)
				sim.Step(2)
				expect(again).toEqual({ 5 })
				expect(pings[#pings][2]).toBe(6)

				local carol = sim.AddPlayer()
				expect(Harness.Ready(sim, carol)).toBe(true)
				local carolNotes = collect(sim.As(carol).Note)
				sim.Server.Note.Fire(carol, 11)
				sim.Step(2)
				expect(carolNotes).toEqual({ 11 })
				sim.RemovePlayer(bob)
				sim.Step(2)
				expect(Runtime.Session(Harness.Server(sim), bob)).toBeNil()
				expect(kinds(sim.Violations(alice))).toEqual({ "Game" })
				expect(#sim.Violations(carol)).toBe(0)
				expect(#sim.Violations(sim.Players[2])).toBe(0)
			end
		)
	end

	-- The unsigned boundary must follow the broadcast frames so a joining client cannot
	-- replay its drain copies.
	for _, setting in { "Signed", "Unsigned" } do
		it(`gives a player who joins during a broadcast stream every record once, in order ({setting})`, function()
			local config = { Profile = { ServerToClient = setting } }
			local sim = track.Loopback(Bundle, { Manual = true, Players = 0, Config = config })
			local alice = sim.AddPlayer()
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 600, "alice Ready")
			local aliceWaves = collect(sim.As(alice).Wave)
			local carol = sim.AddPlayer({ LoadDelay = 0.05 })
			local carolWaves = collect(sim.As(carol).Wave)
			local sent = 0
			local after = 0
			while after < 10 do
				sent += 1
				sim.Server.Wave.FireAll(sent)
				Harness.Frames(sim, 1)
				if Harness.Ready(sim, carol) then
					after += 1
				end
				expect(sent < 600).toBe(true)
			end
			sim.Step(3)
			expect(#aliceWaves).toBe(sent)
			expect(#carolWaves > 10).toBe(true)
			for i = 2, #carolWaves do
				expect(carolWaves[i]).toBe(carolWaves[i - 1] + 1)
			end
			expect(carolWaves[#carolWaves]).toBe(sent)
			expect(Harness.Client(sim, carol).Profile.PlainS2C).toBe(setting == "Unsigned")
			expect(#sim.Violations(carol)).toBe(0)
		end)
	end
end)

describe("client-to-server signing under PlainS2C", function()
	it("strikes a client frame without its tag, a replay and an edit, as Integrity does", function()
		local sim = track.Loopback(Bundle, { Players = 1, Config = UNSIGNED })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local strikes = Harness.PlayerState(sim, alice).Strikes
		local got = 0
		sim.Server.Upload.On(function()
			got += 1
		end)
		sim.Server.Ping.On(function()
			got += 1
		end)
		-- A frame with the next seq8 and a valid payload still needs its tag.
		local payload = eventPayload(sim, alice, "Upload", Harness.Filled(40, 1))
		local bare = buffer.create(1 + buffer.len(payload))
		buffer.writeu8(bare, 0, (client.Client.TxR.Seq + 1) % 256)
		buffer.copy(bare, 1, payload)
		sim.Inject(alice, "R", bare)
		sim.Step()
		expect(got).toBe(0)
		expect(strikes.Mac).toBe(1)
		-- The same record in Mode Off framing must also be refused.
		local off = { Mode = Const.Mode.Off, TagBytes = 4, Blake3 = false }
		local offTx = { Key = buffer.create(32), LaneId = Const.LaneId.R, Seq = 0 }
		sim.Inject(alice, "R", Frame.Seal(nil, offTx, off, false, 0, 0, payload, 0, buffer.len(payload)))
		sim.Step()
		expect(got).toBe(0)
		expect((strikes.Mac or 0) + (strikes.Replay or 0)).toBe(2)
		-- Neither a replay nor an edit may cause a second delivery.
		local before = { Mac = strikes.Mac or 0, Replay = strikes.Replay or 0 }
		local frames = Harness.CaptureC2S(sim, alice, "R")
		sim.As(alice).Ping.Fire(7)
		sim.Step()
		expect(got).toBe(1)
		local captured = frames[#frames]
		sim.Inject(alice, "R", captured)
		sim.Step()
		expect(strikes.Replay).toBe(before.Replay + 1)
		local edited = buffer.create(buffer.len(captured))
		buffer.copy(edited, 0, captured)
		-- A fresh seq8 leaves the MAC to detect the edit.
		buffer.writeu8(edited, 0, (buffer.readu8(edited, 0) + 1) % 256)
		buffer.writeu8(edited, 2, bit32.bxor(buffer.readu8(edited, 2), 1))
		sim.Inject(alice, "R", edited)
		sim.Step()
		expect(strikes.Mac).toBe(before.Mac + 1)
		expect(got).toBe(1)
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
	end)

	it("keeps the decoy key: a frame sealed with the key the client state shows quarantines at once", function()
		local sim = track.Loopback(Bundle, { Players = 1, Config = UNSIGNED })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local live = client.Client.TxR
		local dumped = { Key = live.Key, LaneId = live.LaneId, Seq = live.Seq }
		local payload = eventPayload(sim, alice, "Ping", 1)
		local frame =
			Frame.Seal(client.Crypto, dumped, c2sProfile(client), false, 0, 0, payload, 0, buffer.len(payload))
		sim.Inject(alice, "R", frame)
		sim.Step()
		local reports = sim.Violations(alice)
		expect(kinds(reports)).toEqual({ "DecoyKey" })
		expect(reports[1].Quarantined).toBe(true)
	end)

	-- The profile byte is authenticated as part of the Welcome transcript.
	for _, setting in { "Signed", "Unsigned" } do
		it(`installs only the authenticated profile when the Welcome's bit 6 is flipped ({setting})`, function()
			local config = { Profile = { ServerToClient = setting } }
			local sim = track.Loopback(Bundle, { Manual = true, Players = 0, Config = config })
			local alice = sim.AddPlayer()
			local flipped = 0
			Harness.MockNet.InjectCorrupt(sim._MockNet, alice, "H", function(f)
				if buffer.readu8(f, 0) == Const.Msg.Welcome then
					buffer.writeu8(f, 1, bit32.bxor(buffer.readu8(f, 1), PLAIN_BIT))
					flipped += 1
				end
			end)
			local client = Harness.Client(sim, alice)
			local wrong = 0
			local failures = 0
			for _ = 1, 900 do
				local profile = client.Profile
				if profile.Mode == Const.Mode.Integrity and profile.PlainS2C ~= (setting == "Unsigned") then
					wrong += 1
				end
				local cs = client.Client
				if cs ~= nil and cs.WelcomeFailures > failures then
					failures = cs.WelcomeFailures
				end
				if Harness.Ready(sim, alice) then
					break
				end
				Harness.Frames(sim, 1)
			end
			expect(flipped).toBe(1)
			expect(failures >= 1).toBe(true)
			expect(wrong).toBe(0)
			expect(Harness.Ready(sim, alice)).toBe(true)
			expect(client.Profile.Byte).toBe(Harness.Server(sim).Profile.Byte)
			expect(client.Profile.PlainS2C).toBe(setting == "Unsigned")
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)

describe("what PlainS2C gives up", function()
	it("a captured server-to-client frame fired again, or edited, reaches the listener", function()
		local sim = track.Loopback(Bundle, { Players = 2, Config = UNSIGNED })
		local alice = sim.Players[1]
		local frames = Harness.CaptureS2C(sim, alice, "R")
		local got = collect(sim.As(alice).Note)
		sim.Server.Note.Fire(alice, 0xA7)
		sim.Step(2)
		expect(got).toEqual({ 0xA7 })
		local genuine = frames[#frames]
		local raw = Harness.MockNet.ServerSeams(sim._MockNet).Transport
		local function copy()
			local c = buffer.create(buffer.len(genuine))
			buffer.copy(c, 0, genuine)
			return c
		end
		raw.FireClient("R", alice, copy())
		sim.Step(2)
		local edited = copy()
		local at = nil
		for i = 0, buffer.len(edited) - 1 do
			if buffer.readu8(edited, i) == 0xA7 then
				at = i
			end
		end
		expect(at).never.toBeNil()
		buffer.writeu8(edited, at :: number, 0x01)
		raw.FireClient("R", alice, edited)
		sim.Step(2)
		expect(got).toEqual({ 0xA7, 0xA7, 0x01 })
		expect(Harness.Client(sim, alice).Stats.Security["MacFailures.R"] or 0).toBe(0)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)
