--!nonstrict
-- Both peers must agree on the hybrid MAC and fall back when either lacks Blake3.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Log = require(Signet.Features.Log)
local KeySchedule = require(Signet.Security.KeySchedule)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Const = Harness.Const
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("IntegrationHybridMac", {
	Upload = Net.ToServer(t.Buffer(4096)),
	-- MaxSize exceeds 256 bytes, so FireAll uses broadcast lane B.
	Download = Net.ToClient(t.Buffer(4096)),
	Blip = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Ping = Net.ToServer(t.U8),
	Nudge = Net.ToServer(t.U8, { Delivery = "Unreliable" }),
})
local record = Internal.BundleRecord(Bundle)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local BLAKE3_BIT = Const.ProfileBits.Blake3

-- Frame looks up rt.Crypto.Blake3 for every Blake3 tag, so this wrapper counts the
-- runtime's hash calls.
local function countHash(rt): () -> number
	local inner = rt.Crypto.Blake3
	local calls = 0
	rt.Crypto.Blake3 = function(b)
		calls += 1
		return inner(b)
	end
	return function()
		return calls
	end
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

-- Forge encodes the client's salted wire id followed by the event body.
local function eventPayload(sim, player, path, ...)
	local client = Harness.Client(sim, player)
	local member = record.ByPath[path]
	local body, len = Forge.Encode(Net, member.Schema, member.Tuple, "C2S", ...)
	local id = Ids.Encode(client.Client.IdsC2S, Runtime.Member(client, member).GlobalC2S)
	local payload = buffer.create(len + 5)
	local c = writeVar(payload, 0, id)
	buffer.copy(payload, c, body, 0, len)
	local out = buffer.create(c + len)
	buffer.copy(out, 0, payload, 0, c + len)
	return out
end

-- Use the client's next R frame and its own keys with the chosen
-- Blake3 profile setting.
local function seal(sim, player, payload, blake3)
	local client = Harness.Client(sim, player)
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = blake3 }
	return Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, payload, 0, buffer.len(payload))
end

local function kinds(list)
	local out = {}
	for _, v in list do
		table.insert(out, v.Kind)
	end
	return out
end

describe("hybrid MAC", function()
	it("is the default in Integrity: both sides adopt it and large and broadcast frames arrive", function()
		local sim = track.Loopback(Bundle, Harness.SignedS2C({ Players = 2 }))
		local alice, bob = sim.Players[1], sim.Players[2]
		local server, client = Harness.Server(sim), Harness.Client(sim, alice)
		expect(server.Profile.Blake3).toBe(true)
		expect(bit32.band(server.Profile.Byte, BLAKE3_BIT)).toBe(BLAKE3_BIT)
		expect(client.Profile.Blake3).toBe(true)
		expect(client.Profile.Byte).toBe(server.Profile.Byte)
		local serverHashes, clientHashes = countHash(server), countHash(client)

		local uploads, downloads, blips = {}, {}, {}
		sim.Server.Upload.On(function(player, b)
			table.insert(uploads, { player, buffer.len(b) })
		end)
		sim.As(alice).Download.On(function(b)
			table.insert(downloads, buffer.tostring(b))
		end)
		sim.As(bob).Blip.On(function(v)
			table.insert(blips, v)
		end)
		local big = Harness.Noise(2048, 7)
		sim.As(alice).Upload.Fire(big) -- 2 KB on client lane R with Blake3
		sim.Step()
		expect(#uploads).toBe(1)
		expect(uploads[1][2]).toBe(2048)
		sim.Server.Download.Fire(alice, big) -- 2 KB on server lane R with Blake3
		sim.Step(2)
		sim.Server.Download.FireAll(Harness.Noise(1500, 9))
		sim.Server.Blip.FireAll(5) -- one byte on V with Blake3
		sim.Step(2)
		expect(downloads).toEqual({ buffer.tostring(big), buffer.tostring(Harness.Noise(1500, 9)) })
		expect(blips).toEqual({ 5 })
		-- Each tag takes two calls. The server receives on R and sends on R, B and V.
		expect(serverHashes() >= 2 * 4).toBe(true)
		expect(clientHashes() >= 2 * 4).toBe(true)
		expect(#sim.Violations(alice)).toBe(0)
		expect(Harness.Security(server).MacFailures.R).toBe(0)
		expect(client.Stats.Security["MacFailures.B"] or 0).toBe(0)
	end)

	it("small R/U frames keep the Poly1305 tag (no hash call)", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local hashes = countHash(Harness.Server(sim))
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		sim.As(alice).Ping.Fire(1)
		sim.Step()
		expect(got).toBe(1)
		expect(hashes()).toBe(0)
	end)

	it("refuses an edited >= 512 B frame and a Poly1305 tag where Blake3 is due (Mac, nothing committed)", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Upload.On(function()
			got += 1
		end)
		local payload = eventPayload(sim, alice, "Upload", Harness.Filled(600, 3))
		expect(buffer.len(payload) >= Const.Wire.Blake3MinPayload).toBe(true)
		local frame = seal(sim, alice, payload, true)
		local edited = buffer.create(buffer.len(frame))
		buffer.copy(edited, 0, frame)
		buffer.writeu8(edited, 300, bit32.bxor(buffer.readu8(edited, 300), 0x01))
		sim.Inject(alice, "R", edited)
		sim.Step()
		expect(got).toBe(0)
		expect(kinds(sim.Violations(alice))).toEqual({ "Mac" })
		-- The intact frame must still open. A failed MAC must leave the buffer restored
		-- and the receive state unchanged.
		sim.Inject(alice, "R", frame)
		sim.Step()
		expect(got).toBe(1)
		-- A Poly1305 tag on this frame size must fail under the negotiated profile.
		sim.Inject(alice, "R", seal(sim, alice, eventPayload(sim, alice, "Upload", Harness.Filled(600, 4)), false))
		sim.Step()
		expect(got).toBe(1)
		-- The second strike shares the first report.
		expect(Harness.PlayerState(sim, alice).Strikes.Mac).toBe(2)
		expect(Harness.Security(Harness.Server(sim)).MacFailures.R).toBe(2)
	end)

	it("answers a client without Blake3 with Reject 4 (no per-client fallback), never a strike", function()
		local sim = track.Loopback(Bundle, { Manual = true, Players = 0 })
		local failures = {}
		sim.ServerNet.Server.OnHandshakeFailed(function(_, reason, what)
			table.insert(failures, `{reason} {what}`)
		end)
		local alice = sim.AddPlayer({ Blake3 = false, LoadDelay = 0.05 })
		local rejected
		sim.ClientNet(alice).Client.OnRejected(function(reason)
			rejected = reason
		end)
		local hellos = Harness.CaptureC2S(sim, alice, "H")
		Harness.StepUntil(sim, function()
			return rejected ~= nil
		end, 120, "Reject")
		expect(Harness.Client(sim, alice).Crypto.Blake3).toBeNil()
		expect(rejected).toBe("Crypto")
		expect(failures).toEqual({ "Crypto Blake3" })
		expect(#sim.Violations(alice)).toBe(0)
		expect(Harness.Security(Harness.Server(sim)).CryptoSelfTestFailed).toBe(1)
		expect(#hellos >= 1).toBe(true)
		for _, h in hellos do
			expect(buffer.readu8(h, 3)).toBe(0)
		end
		local bob = sim.AddPlayer()
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, bob)
		end, 300, "Ready")
	end)

	it("names the missing Blake3 in that client's HelloTimeout line", function()
		local sim = track.Loopback(Bundle, { Manual = true, Players = 0 })
		local logs = Harness.Logs()
		local failures = {}
		sim.ServerNet.Server.OnHandshakeFailed(function(_player, reason, detail)
			table.insert(failures, `{reason}: {tostring(detail)}`)
		end)
		local alice = sim.AddPlayer({ Blake3 = false })
		sim.Run(Harness.Server(sim).Config.Server.HelloTimeout + 1)
		logs.Stop()
		local lines = logs.Find("HANDSHAKE_TIMEOUT")
		expect(#lines).toBe(1)
		expect(lines[1].Level).toBe("Warn")
		expect(lines[1].Message).toContain("none accepted (last refusal: Crypto, Blake3)")
		expect(Harness.Session(sim, alice).State).toBe("Connecting")
		expect(failures).toEqual({ "Crypto: Blake3", "HelloTimeout: Crypto, Blake3" })
		local stats = sim.ServerNet.Server.StatsFor(alice)
		expect({ stats.Session, stats.LastRefusal }).toEqual({ "Joining", "Crypto, Blake3" })
		expect(stats.Hellos >= 1).toBe(true)
	end)

	it("treats a client whose Blake3 is wrong only above one chunk as without Blake3: Reject 4, no strike", function()
		-- A single-chunk self-test cannot detect a hash failure that affects only
		-- longer frames.
		local sim = track.Loopback(Bundle, { Manual = true, Players = 0, Config = { Server = { Policy = "Report" } } })
		local good = sim._MockNet.Blake3
		sim._MockNet.Blake3 = function(b)
			local d = good(b)
			if buffer.len(b) > 1024 then
				buffer.writeu8(d, 0, bit32.bxor(buffer.readu8(d, 0), 1))
			end
			return d
		end
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local rejected
		sim.ClientNet(alice).Client.OnRejected(function(reason)
			rejected = reason
		end)
		Harness.StepUntil(sim, function()
			return rejected ~= nil
		end, 120, "Reject")
		expect(Harness.Client(sim, alice).Crypto.Blake3).toBeNil()
		expect(rejected).toBe("Crypto")
		expect(#sim.Violations(alice)).toBe(0)
		-- The server keeps the function it received before the swap.
		expect(Harness.Server(sim).Crypto.Blake3).toBe(good)
	end)

	it('Profile.Mac = "Poly1305" signs every frame with Poly1305, and a client without Blake3 connects', function()
		local sim = track.Loopback(Bundle, { Config = { Profile = { Mac = "Poly1305" } }, Players = 0 })
		local alice = sim.AddPlayer({ Blake3 = false })
		local bob = sim.AddPlayer()
		local server = Harness.Server(sim)
		expect(server.Profile.Blake3).toBe(false)
		expect(bit32.band(server.Profile.Byte, BLAKE3_BIT)).toBe(0)
		expect(Harness.Client(sim, bob).Profile.Blake3).toBe(false)
		local hashes = countHash(server)
		local got = {}
		sim.As(alice).Download.On(function(b)
			table.insert(got, buffer.len(b))
		end)
		sim.Server.Download.FireAll(Harness.Noise(2048, 1))
		sim.Step(2)
		expect(got).toEqual({ 2048 })
		expect(hashes()).toBe(0)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("Net.Stats().Kernel names the MAC of the frames on both sides: Blake3, Poly1305 or None", function()
		local function kernels(sim, player)
			return { sim.Stats().Kernel, Runtime.Stats(Harness.Client(sim, player)).Kernel }
		end
		local hybrid = track.Loopback(Bundle, { Players = 1 })
		expect(kernels(hybrid, hybrid.Players[1])).toEqual({ "Blake3", "Blake3" })
		local poly = track.Loopback(Bundle, { Config = { Profile = { Mac = "Poly1305" } }, Players = 1 })
		expect(kernels(poly, poly.Players[1])).toEqual({ "Poly1305", "Poly1305" })
		Log.Reset()
		local logs = Harness.Logs()
		local noBlake3 = track.Loopback(Bundle, { Blake3 = false, Players = 1 })
		logs.Stop()
		expect(kernels(noBlake3, noBlake3.Players[1])).toEqual({ "Poly1305", "Poly1305" })
		local off = track.Loopback(Bundle, { Mode = "Off", Players = 1 })
		expect(kernels(off, off.Players[1])).toEqual({ "None", "None" })
		-- The client reports None until the handshake completes, then reports the
		-- server's suite.
		local manual = track.Loopback(Bundle, { Manual = true, Players = 0 })
		local alice = manual.AddPlayer({ LoadDelay = 0.05 })
		expect(Runtime.Stats(Harness.Client(manual, alice)).Kernel).toBe("None")
		Harness.StepUntil(manual, function()
			return Harness.Ready(manual, alice)
		end, 300, "Ready")
		expect(kernels(manual, alice)).toEqual({ "Blake3", "Blake3" })
	end)

	it("a server without Blake3 runs pure EP4 for everyone and logs BLAKE3_UNAVAILABLE once", function()
		Log.Reset() -- clear once-only logs from earlier simulations
		local logs = Harness.Logs()
		local sim = track.Loopback(Bundle, { Blake3 = false, Players = 2 })
		local server = Harness.Server(sim)
		expect(server.Crypto.Blake3).toBeNil()
		expect(server.Profile.Blake3).toBe(false)
		local alice = sim.Players[1]
		expect(Harness.Client(sim, alice).Crypto.Blake3).never.toBeNil()
		expect(Harness.Client(sim, alice).Profile.Blake3).toBe(false)
		local uploads = 0
		sim.Server.Upload.On(function()
			uploads += 1
		end)
		sim.As(alice).Upload.Fire(Harness.Noise(2048, 2))
		sim.Step()
		expect(uploads).toBe(1)
		local found = logs.Find("BLAKE3_UNAVAILABLE")
		logs.Stop()
		expect(#found).toBe(1)
		expect(found[1].Level).toBe("Warn")
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

-- Check the tag independently. The final hash covers the HChaCha20 output for "blake3",
-- the little-endian 64-bit sequence, the lane and the Blake3 hash of the frame with its
-- tag zeroed. Its first four bytes form the tag.
local function blake3Tag(kernels, key: buffer, laneId: number, seq: number, f: buffer, tagOff: number): number
	local copy = buffer.create(buffer.len(f))
	buffer.copy(copy, 0, f)
	buffer.writeu32(copy, tagOff, 0)
	local m = buffer.create(73)
	kernels.ChaCha.HChaCha(key, 0, KeySchedule.Label(Const.Kdf.Blake3), 0, m, 0, 20)
	buffer.writeu32(m, 32, seq % 2 ^ 32)
	buffer.writeu32(m, 36, seq // 2 ^ 32)
	buffer.writeu8(m, 40, laneId)
	buffer.copy(m, 41, kernels.Blake3(copy), 0, 32)
	return buffer.readu32(kernels.Blake3(m), 0)
end

local BLAKE3_ALL = { Config = { Profile = { Mac = "Blake3" } } }

describe('every frame Blake3 (Profile.Mac = "Blake3")', function()
	it("tags R and U frames of 1, 511 and 512 B with Blake3; Hybrid's frames are unchanged byte for byte", function()
		local sim = track.Loopback(Bundle, { Players = 1 })
		local kernels = Harness.Client(sim, sim.Players[1]).Crypto
		local key = Harness.Noise(32, 5)
		for _, lane in { "R", "U" } do
			local dgram = lane == "U"
			local laneId = Const.LaneId[lane]
			for _, n in { 1, 511, 512 } do
				local payload = Harness.Noise(n, n)
				local function sealed(blake3)
					local tx = Frame.NewTx(key, laneId)
					-- Sealing takes the next sequence number. Make sure its
					-- high word is nonzero.
					tx.Seq = 2 ^ 32 + 6
					return Frame.Seal(
						kernels,
						tx,
						{ Mode = 1, TagBytes = 4, Blake3 = blake3 },
						dgram,
						0,
						0,
						payload,
						0,
						n
					)
				end
				local all, hybrid, poly = sealed("All"), sealed(true), sealed(false)
				local tagOff = buffer.len(all) - 4
				local want = blake3Tag(kernels, key, laneId, 2 ^ 32 + 7, all, tagOff)
				expect(`{lane} {n}: {buffer.readu32(all, tagOff)}`).toBe(`{lane} {n}: {want}`)
				expect(buffer.readstring(all, 0, tagOff)).toBe(buffer.readstring(poly, 0, tagOff))
				local same = if n >= Const.Wire.Blake3MinPayload then all else poly
				expect(`{lane} {n}: {buffer.tostring(hybrid) == buffer.tostring(same)}`).toBe(`{lane} {n}: true`)
				expect(Frame.UsesBlake3({ Mode = 1, TagBytes = 4, Blake3 = "All" }, 0, n)).toBe(true)
			end
		end
	end)

	it("is carried by the handshake: both sides adopt it, and small R and U frames take the hash", function()
		local sim = track.Loopback(Bundle, BLAKE3_ALL)
		local alice = sim.Players[1]
		local server, client = Harness.Server(sim), Harness.Client(sim, alice)
		expect(server.Profile.Blake3).toBe("All")
		expect(bit32.band(server.Profile.Byte, Const.ProfileBits.Blake3All)).toBe(Const.ProfileBits.Blake3All)
		expect(client.Profile.Blake3).toBe("All")
		expect(client.Profile.Byte).toBe(server.Profile.Byte)
		expect({ sim.Stats().Kernel, Runtime.Stats(client).Kernel }).toEqual({ "Blake3All", "Blake3All" })
		local hashes = countHash(server)
		local pings, nudges = 0, 0
		sim.Server.Ping.On(function()
			pings += 1
		end)
		sim.Server.Nudge.On(function()
			nudges += 1
		end)
		sim.As(alice).Ping.Fire(1)
		sim.As(alice).Nudge.Fire(2)
		sim.Step()
		expect({ pings, nudges }).toEqual({ 1, 1 })
		-- The R and U frames each need two hash calls per tag.
		expect(hashes() >= 2 * 2).toBe(true)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it(
		'signs small server frames with Blake3 too under ServerToClient = "Signed", and the client opens them',
		function()
			local sim = track.Loopback(Bundle, Harness.SignedS2C({ Config = { Profile = { Mac = "Blake3" } } }))
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			expect(client.Profile.PlainS2C).toBe(false)
			local serverHashes, clientHashes = countHash(Harness.Server(sim)), countHash(client)
			local downloads, blips = {}, {}
			sim.As(alice).Download.On(function(b)
				table.insert(downloads, buffer.len(b))
			end)
			sim.As(alice).Blip.On(function(v)
				table.insert(blips, v)
			end)
			sim.Server.Download.Fire(alice, Harness.Noise(3, 1)) -- a few bytes on server lane R
			sim.Server.Blip.Fire(alice, 9) -- server lane U
			sim.Step(2)
			expect({ downloads, blips }).toEqual({ { 3 }, { 9 } })
			expect(serverHashes() >= 2 * 2).toBe(true)
			expect(clientHashes() >= 2 * 2).toBe(true)
			expect(client.Stats.Security["MacFailures.R"] or 0).toBe(0)
			expect(client.Stats.Security["MacFailures.U"] or 0).toBe(0)
		end
	)

	it("refuses a small frame with one byte changed, and a Poly1305 tag in its place (Mac)", function()
		local sim = track.Loopback(Bundle, BLAKE3_ALL)
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		local payload = eventPayload(sim, alice, "Ping", 7)
		expect(buffer.len(payload) < Const.Wire.Blake3MinPayload).toBe(true)
		local frame = seal(sim, alice, payload, "All")
		local edited = buffer.create(buffer.len(frame))
		buffer.copy(edited, 0, frame)
		buffer.writeu8(edited, 1, bit32.bxor(buffer.readu8(edited, 1), 0x01))
		sim.Inject(alice, "R", edited)
		sim.Step()
		expect(got).toBe(0)
		expect(kinds(sim.Violations(alice))).toEqual({ "Mac" })
		sim.Inject(alice, "R", frame)
		sim.Step()
		expect(got).toBe(1)
		-- Hybrid uses the client's Poly1305 tag for this frame size.
		sim.Inject(alice, "R", seal(sim, alice, eventPayload(sim, alice, "Ping", 8), true))
		sim.Step()
		expect(got).toBe(1)
		expect(Harness.Security(Harness.Server(sim)).MacFailures.R).toBe(2)
	end)

	it("answers a client without Blake3 as the hybrid does: Reject 4, never a strike", function()
		local sim = track.Loopback(Bundle, { Manual = true, Players = 0, Config = BLAKE3_ALL.Config })
		local failures = {}
		sim.ServerNet.Server.OnHandshakeFailed(function(_, reason, what)
			table.insert(failures, `{reason} {what}`)
		end)
		local alice = sim.AddPlayer({ Blake3 = false, LoadDelay = 0.05 })
		local rejected, args
		sim.ClientNet(alice).Client.OnRejected(function(...)
			rejected, args = ..., select("#", ...)
		end)
		Harness.StepUntil(sim, function()
			return rejected ~= nil
		end, 120, "Reject")
		-- Reject carries only the reason to the client. The server callback
		-- must also name Blake3.
		expect(rejected).toBe("Crypto")
		expect(args).toBe(1)
		expect(failures).toEqual({ "Crypto Blake3" })
		expect(#sim.Violations(alice)).toBe(0)
		local bob = sim.AddPlayer()
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, bob)
		end, 300, "Ready")
		expect(Runtime.Stats(Harness.Client(sim, bob)).Kernel).toBe("Blake3All")
	end)

	it("a server without Blake3 signs every frame with Poly1305 and logs BLAKE3_UNAVAILABLE, as the hybrid", function()
		Log.Reset()
		local logs = Harness.Logs()
		local sim = track.Loopback(Bundle, { Blake3 = false, Players = 1, Config = BLAKE3_ALL.Config })
		local found = logs.Find("BLAKE3_UNAVAILABLE")
		logs.Stop()
		expect(#found).toBe(1)
		local alice = sim.Players[1]
		expect(Harness.Server(sim).Profile.Blake3).toBe(false)
		expect(Harness.Client(sim, alice).Profile.Blake3).toBe(false)
		expect({ sim.Stats().Kernel, Runtime.Stats(Harness.Client(sim, alice)).Kernel }).toEqual({
			"Poly1305",
			"Poly1305",
		})
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		sim.As(alice).Ping.Fire(1)
		sim.Step()
		expect(got).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)
