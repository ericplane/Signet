--!nonstrict
-- The handshake must leave both sides ready with matching keys and working traffic in
-- both directions.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local X25519 = require(ReplicatedStorage.Packages.Signet.Security.X25519)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Const = Harness.Const
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("IntegrationHandshake", {
	Ping = Net.ToServer(t.U8),
	Note = Net.ToClient(t.U16),
	Ask = Net.Call(t.U8, t.U8),
	Level = Net.Value(t.U8, { Default = 3 }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local MODE_NUMBER = { Off = Const.Mode.Off, Integrity = Const.Mode.Integrity }

describe("lifecycle: Hello -> Welcome -> CONFIRM -> drain -> REKEY -> Ready", function()
	for _, mode in Harness.Modes do
		it(`reaches Ready on both sides in Mode {mode}`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
			local server = Harness.Server(sim)
			local serverReady, clientReady = {}, {}
			sim.ServerNet.Server.OnReady(function(player, info)
				table.insert(serverReady, { player, info })
			end)
			local alice = sim.AddPlayer({ LoadDelay = 0.05 })
			local hello = Harness.CaptureC2S(sim, alice, "H")
			sim.ClientNet(alice).Client.OnReady(function(info)
				table.insert(clientReady, info)
			end)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")

			-- Hello includes the self-test and capability flags, reserved bytes and the
			-- client's key material.
			expect(#hello).toBe(1)
			local h = hello[1]
			expect(buffer.len(h)).toBe(50)
			expect(buffer.readu8(h, 0)).toBe(Const.Msg.Hello)
			expect(buffer.readu8(h, 1)).toBe(Internal.Version.Protocol)
			local client = Harness.Client(sim, alice)
			if mode == "Off" then
				expect(client.Crypto).toBeNil()
				expect(buffer.readu8(h, 2)).toBe(0)
				expect(client.Host.Blake3).never.toBeNil()
				expect(buffer.readstring(h, 10, 32)).toBe(string.rep("\0", 32))
			else
				expect(buffer.readu8(h, 2)).toBe(client.Crypto.SelfTest.Flags)
				expect(client.Crypto.Blake3).never.toBeNil()
				expect(buffer.readu8(h, 41) < 128).toBe(true) -- bit 255 clear
			end
			expect(buffer.readu8(h, 3)).toBe(Const.HelloCaps.Blake3)
			for i = 4, 9 do
				expect(buffer.readu8(h, i)).toBe(0)
			end

			expect(client.Profile.Mode).toBe(MODE_NUMBER[mode])
			expect(client.Profile.Byte).toBe(server.Profile.Byte)
			expect(client.Profile.Blake3).toBe(mode == "Integrity")
			local session = Harness.Session(sim, alice)
			expect(session.State).toBe("Est")
			expect(session.ReadyFired).toBe(true)
			expect(session.DrainComplete).toBe(true)
			expect(client.Client.State).toBe("Ready")

			-- An assigned slot shows that the Welcome manifest matches the client
			-- bundle.
			local ds = client.DefinesByName.IntegrationHandshake
			expect(ds.Slot).never.toBeNil()
			expect(ds.Mismatch).toBe(false)

			-- Each side must report exactly one Ready with first-handshake information.
			expect(#serverReady).toBe(1)
			expect(serverReady[1][1]).toBe(alice)
			local info = serverReady[1][2]
			expect(info.Rekeyed).toBe(false)
			expect(info.StartupDropped).toBe(0)
			expect(info.InboundLost).toBe(0)
			expect(info.HandshakeSeconds >= 0).toBe(true)
			expect(#clientReady).toBe(1)
			expect(clientReady[1].Rekeyed).toBe(false)

			local pings, notes = 0, 0
			sim.Server.Ping.On(function(player, value)
				expect(player).toBe(alice)
				pings += value
			end)
			sim.As(alice).Note.On(function(value)
				notes += value
			end)
			sim.As(alice).Ping.Fire(5)
			sim.Server.Note.Fire(alice, 700)
			sim.Step(2)
			expect(pings).toBe(5)
			expect(notes).toBe(700)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	it("returns from WaitReady on both sides once the drain completes", function()
		local sim = track.Loopback(Bundle, { Manual = true, Players = 0 })
		local alice = sim.AddPlayer()
		local serverResult, clientResult, clientReason
		sim.Spawn(function()
			serverResult = sim.ServerNet.Server.WaitReady(alice, 5)
		end)
		sim.Spawn(function()
			clientResult, clientReason = sim.ClientNet(alice).Client.WaitReady(5)
		end)
		expect(serverResult).toBeNil()
		expect(clientResult).toBeNil()
		Harness.StepUntil(sim, function()
			return serverResult ~= nil and clientResult ~= nil
		end, 300, "WaitReady")
		expect(serverResult).toBe(true)
		expect(clientResult).toBe(true)
		expect(clientReason).toBeNil()
		expect(sim.ServerNet.Server.IsReady(alice)).toBe(true)
		expect(sim.ClientNet(alice).Client.IsReady()).toBe(true)
	end)

	it("times out a client WaitReady when the server never answers", function()
		local sim = track.Loopback(Bundle, { Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		Harness.MockNet.InjectDrop(sim._MockNet, alice, "H", 1000)
		local ok, reason
		sim.Spawn(function()
			ok, reason = sim.ClientNet(alice).Client.WaitReady(1)
		end)
		Harness.StepUntil(sim, function()
			return ok ~= nil
		end, 120, "WaitReady timeout")
		expect(ok).toBe(false)
		expect(reason).toBe("Timeout")
	end)
end)

describe("key exchange", function()
	for _, mode in Harness.SignedModes do
		it(`completes with KeyExchange "ServerRandom" (all-zero Hello key) in Mode {mode}`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
			local alice = sim.AddPlayer({ LoadDelay = 0.05 })
			sim.ClientNet(alice).Configure({ Client = { KeyExchange = "ServerRandom" } })
			local hello = Harness.CaptureC2S(sim, alice, "H")
			local welcome = Harness.CaptureS2C(sim, alice, "H")
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")
			expect(#hello).toBe(1)
			for i = 10, 41 do
				expect(buffer.readu8(hello[1], i)).toBe(0)
			end
			-- The 32 random bytes from the server occupy the Welcome's key slot.
			expect(#welcome).toBe(1)
			local nonzero = 0
			for i = 2, 33 do
				if buffer.readu8(welcome[1], i) ~= 0 then
					nonzero += 1
				end
			end
			expect(nonzero > 0).toBe(true)
			local got = 0
			sim.Server.Ping.On(function(_, v)
				got = v
			end)
			sim.As(alice).Ping.Fire(9)
			sim.Step()
			expect(got).toBe(9)
		end)
	end

	it("keeps sessions of X25519 and ServerRandom clients apart", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local bob = sim.AddPlayer({ LoadDelay = 0.05 })
		sim.ClientNet(bob).Configure({ Client = { KeyExchange = "ServerRandom" } })
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice) and Harness.Ready(sim, bob)
		end, 300, "Ready")
		local a, b = Harness.Session(sim, alice), Harness.Session(sim, bob)
		expect(buffer.tostring(a.Keys.C2S_R)).never.toBe(buffer.tostring(b.Keys.C2S_R))
		local got = {}
		sim.Server.Ping.On(function(player, v)
			got[player] = v
		end)
		sim.As(alice).Ping.Fire(1)
		sim.As(bob).Ping.Fire(2)
		sim.Step()
		expect(got[alice]).toBe(1)
		expect(got[bob]).toBe(2)
	end)

	it("joins with the server's random where a device's arithmetic ends in a key that no server reads", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		-- Allow time for the server to make its own key.
		Harness.Frames(sim, 120)
		local newJob, step, keys = X25519.NewJob, X25519.Step, {}
		X25519.NewJob = function(secret, peer, kind)
			local job = newJob(secret, peer, kind)
			keys[job] = peer == nil
			return job
		end
		X25519.Step = function(job, ...)
			local done = step(job, ...)
			if done and keys[job] then
				buffer.fill(job.Result, 0, 255)
			end
			return done
		end
		local ok, problem = pcall(function()
			local alice = sim.AddPlayer({ LoadDelay = 0.05 })
			local hello = Harness.CaptureC2S(sim, alice, "H")
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")
			expect((next(keys))).never.toBeNil()
			expect(#hello).toBe(1)
			expect(string.sub(buffer.tostring(hello[1]), 11, 42)).toBe(string.rep("\0", 32))
			expect(sim.Violations(alice)).toEqual({})
		end)
		X25519.NewJob, X25519.Step = newJob, step
		expect(problem).toBeNil()
		expect(ok).toBe(true)
	end)

	it("refuses a Hello whose key is not canonical with a low Hello strike and no job", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local hello = buffer.create(50)
		buffer.writeu8(hello, 0, Const.Msg.Hello)
		buffer.writeu8(hello, 1, Internal.Version.Protocol)
		buffer.fill(hello, 10, 0xFF, 32) -- u >= p and bit 255 set
		buffer.fill(hello, 42, 7, 8)
		local before = Harness.Session(sim, alice).Keys
		sim.Inject(alice, "H", hello)
		sim.Step(2)
		local violations = sim.Violations(alice)
		expect(#violations).toBe(1)
		expect(violations[1].Kind).toBe("Hello")
		expect(violations[1].Severity).toBe("Low")
		local session = Harness.Session(sim, alice)
		expect(session.State).toBe("Est")
		expect(session.Keys).toBe(before)
	end)

	it("accepts any self-test flag byte without a strike, but rejects a device that cannot seal (Reject 4)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local client = Harness.Client(sim, alice)
		-- LoadDelay postpones startup, so create the engine state before setting the
		-- self-test result.
		Runtime.Engine(client)
		-- Bit 7 records failure in both implementations of ChaCha or BLAKE2s. The
		-- device cannot seal frames.
		client.Crypto.SelfTest = table.freeze({ Ok = false, Flags = 128 + 4 })
		local rejected, failure
		sim.ClientNet(alice).Client.OnRejected(function(reason)
			rejected = reason
		end)
		sim.ServerNet.Server.OnHandshakeFailed(function(_, reason, what)
			failure = `{reason} {what}`
		end)
		local ok, reason
		sim.Spawn(function()
			ok, reason = sim.ClientNet(alice).Client.WaitReady(5)
		end)
		Harness.StepUntil(sim, function()
			return rejected ~= nil and ok ~= nil
		end, 120, "Reject")
		expect(rejected).toBe("Crypto")
		expect(ok).toBe(false)
		expect(reason).toBe("Crypto")
		expect(#sim.Violations(alice)).toBe(0)
		expect(Harness.Security(Harness.Server(sim)).CryptoSelfTestFailed).toBe(1)
		-- OnHandshakeFailed must report Crypto once per player and name the failure.
		expect(failure).toBe("Crypto SelfTest")
	end)

	it("does not count an honest device's telemetry bits as a failed self-test (Studio smoke E#2)", function()
		-- Windows x64 Studio uses flush-to-zero in every context. Its clients report
		-- 0x20 in byte 2.
		for _, mode in Harness.Modes do
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
			local alice = sim.AddPlayer({ LoadDelay = 0.05 })
			local client = Harness.Client(sim, alice)
			-- Without the server mode the client self-tests even in Mode Off.
			client.Host.ServerMode = nil
			-- LoadDelay leaves the engine state to be created here.
			Runtime.Engine(client)
			client.Crypto.SelfTest = table.freeze({ Ok = true, Flags = 0x20 })
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")
			expect(Harness.Security(Harness.Server(sim)).CryptoSelfTestFailed or 0).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
		end
	end)

	it("lets a device without a MAC kernel play in Mode Off", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local client = Harness.Client(sim, alice)
		-- Without the server mode the client loads and tests the kernels.
		client.Host.ServerMode = nil
		-- LoadDelay leaves the engine state to be created here.
		Runtime.Engine(client)
		client.Crypto.SelfTest = table.freeze({ Ok = false, Flags = 2 })
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 300, "Ready")
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("runs the client's exchange with the published server key; a changed client copy falls back", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		-- The first Heartbeats publish the server key before any Hello. Work runs in 2
		-- ms of CPU time per slice, so the frame count can vary.
		Harness.StepUntil(sim, function()
			return server.ServerHandshake.Public ~= nil
		end, 120, "static key")
		local public = server.ServerHandshake.Public
		expect(buffer.tostring(server.Host.ServerKey(nil))).toBe(buffer.tostring(public))
		local bogus = X25519.PublicKey(X25519.SecretFromSeed(Harness.Filled(32, 9)))
		-- Count NewJob slices and synchronous Shared exchanges by peer key. The
		-- server's exchanges use client keys.
		local exchanges: { [string]: number } = {}
		local synchronous: { [string]: number } = {}
		local function note(peer: buffer, into: { [string]: number })
			local key = buffer.tostring(peer)
			into[key] = (into[key] or 0) + 1
		end
		local shared, newJob = X25519.Shared, X25519.NewJob
		X25519.Shared = function(secret, peer, ...)
			note(peer, exchanges)
			note(peer, synchronous)
			return shared(secret, peer, ...)
		end
		X25519.NewJob = function(secret, peer, ...)
			if peer ~= nil then
				note(peer, exchanges)
			end
			return newJob(secret, peer, ...)
		end
		local ok, problem = pcall(function()
			local alice = sim.AddPlayer({ LoadDelay = 0.05 })
			local welcome = Harness.CaptureS2C(sim, alice, "H")
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")
			expect(buffer.readstring(welcome[1], 2, 32)).toBe(buffer.tostring(public))
			expect(exchanges[buffer.tostring(public)]).toBe(1)
			expect(synchronous[buffer.tostring(public)]).toBeNil()

			local bob = sim.AddPlayer({ LoadDelay = 0.05 })
			Harness.Client(sim, bob).Host.ServerKey(bogus) -- stale or modified client copy
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, bob)
			end, 300, "Ready")
			expect(exchanges[buffer.tostring(bogus)]).toBe(1)
			expect(exchanges[buffer.tostring(public)]).toBe(2)
			local got = {}
			sim.Server.Ping.On(function(player, v)
				got[player] = v
			end)
			sim.As(alice).Ping.Fire(1)
			sim.As(bob).Ping.Fire(2)
			sim.Step()
			expect(got[alice]).toBe(1)
			expect(got[bob]).toBe(2)
			expect(#sim.Violations(alice) + #sim.Violations(bob)).toBe(0)
		end)
		X25519.Shared, X25519.NewJob = shared, newJob
		if not ok then
			error(problem, 0)
		end
	end)

	it("publishes nothing in Mode Off", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Manual = true, Players = 0 })
		Harness.Frames(sim, 2)
		expect(Harness.Server(sim).Host.ServerKey(nil)).toBeNil()
	end)
end)

describe("refusals and recovery", function()
	it(
		"rejects a client of another protocol version: OnRejected and WaitReady say Version, the server is told once",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
			local alice = sim.AddPlayer({ LoadDelay = 0.05 })
			local transport = Harness.Client(sim, alice).Transport
			local fire = transport.FireServer
			transport.FireServer = function(lane, frame, ...)
				if lane == "H" then
					buffer.writeu8(frame, 1, (Internal.Version.Protocol + 1) % 256)
				end
				return fire(lane, frame, ...)
			end
			local rejected, failures = nil, {}
			sim.ClientNet(alice).Client.OnRejected(function(reason)
				rejected = reason
			end)
			sim.ServerNet.Server.OnHandshakeFailed(function(player, reason)
				table.insert(failures, { player, reason })
			end)
			local ok, reason
			sim.Spawn(function()
				ok, reason = sim.ClientNet(alice).Client.WaitReady(5)
			end)
			sim.Run(1)
			expect(rejected).toBe("Version")
			expect(ok).toBe(false)
			expect(reason).toBe("Version")
			expect(#failures).toBe(1)
			expect(failures[1][1]).toBe(alice)
			expect(failures[1][2]).toBe("Version")
			expect(#sim.Violations(alice)).toBe(0)
		end
	)

	for _, mode in Harness.SignedModes do
		it(
			`answers a CONFIRM that fails its MAC with REHELLO 4, never a strike, then completes (Mode {mode})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
				local alice = sim.AddPlayer({ LoadDelay = 0.05 })
				local transport = Harness.Client(sim, alice).Transport
				local fire = transport.FireServer
				local corrupted = false
				transport.FireServer = function(lane, frame, ...)
					if lane == "R" and not corrupted then
						-- The first frame the device seals is CONFIRM. Its tag is
						-- invalid here.
						corrupted = true
						local last = buffer.len(frame) - 1
						buffer.writeu8(frame, last, bit32.bxor(buffer.readu8(frame, last), 0x80))
					end
					return fire(lane, frame, ...)
				end
				local failures = {}
				sim.ServerNet.Server.OnHandshakeFailed(function(_, reason)
					table.insert(failures, reason)
				end)
				Harness.StepUntil(sim, function()
					return Harness.Ready(sim, alice)
				end, 60 * 15, "Ready after a crypto REHELLO")
				expect(corrupted).toBe(true)
				expect(#sim.Violations(alice)).toBe(0)
				expect(failures).toEqual({})
				expect(Harness.Security(Harness.Client(sim, alice)).MacKernelSwitch).toBe(1)
				local got = 0
				sim.Server.Ping.On(function()
					got += 1
				end)
				sim.As(alice).Ping.Fire(1)
				sim.Step()
				expect(got).toBe(1)
			end
		)
	end
end)

describe("lateclient: clients that load late", function()
	it("handshakes a client whose Boot runs 2 s after PlayerAdded", function()
		local sim = track.Loopback(Bundle, { Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 2 })
		sim.Run(1.5)
		expect(Harness.Session(sim, alice).State).toBe("Connecting")
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 120, "Ready")
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("delivers server events fired before the client loaded, in order, after Ready", function()
		local sim = track.Loopback(Bundle, { Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 1 })
		sim.Step(2)
		for i = 1, 5 do
			sim.Server.Note.Fire(alice, i)
		end
		local got = {}
		sim.As(alice).Note.On(function(v)
			table.insert(got, v)
		end)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 200, "Ready")
		sim.Step(2)
		expect(got).toEqual({ 1, 2, 3, 4, 5 })
	end)
end)

describe("welcomefail: a damaged Welcome", function()
	for _, mode in Harness.SignedModes do
		it(`recovers from one flipped Welcome tag bit within a retry in Mode {mode}`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
			local alice = sim.AddPlayer({ LoadDelay = 0.05 })
			Harness.MockNet.InjectCorrupt(sim._MockNet, alice, "H", function(frame)
				local last = buffer.len(frame) - 1
				buffer.writeu8(frame, last, bit32.bxor(buffer.readu8(frame, last), 1))
			end)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 60 * 6, "Ready after a corrupt Welcome")
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	-- Mode Off leaves the manifest in plaintext with no MAC, so this case isolates
	-- parsing of the define count.
	local function breakManifest(frame)
		-- The count promises another byte without a valid continuation.
		buffer.writeu8(frame, 52 + 2 + 46, 0xFF)
		buffer.writeu8(frame, 52 + 2 + 46 + 1, 0xFF)
	end

	it("recovers from a Welcome whose manifest fails to parse once (cached Welcome re-fired)", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local hellos = Harness.CaptureC2S(sim, alice, "H")
		Harness.MockNet.InjectCorrupt(sim._MockNet, alice, "H", breakManifest)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 60 * 15, "Ready after a bad manifest")
		expect(#hellos >= 2).toBe(true)
		for _, h in hellos do
			expect(buffer.tostring(h)).toBe(buffer.tostring(hellos[1]))
		end
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("starts a new key series after 3 Welcome failures for one key, and still reaches Ready", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local hellos = Harness.CaptureC2S(sim, alice, "H")
		for _ = 1, 3 do
			Harness.MockNet.InjectCorrupt(sim._MockNet, alice, "H", breakManifest)
		end
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 60 * 60, "Ready after a new key series")
		local distinct = {}
		for _, h in hellos do
			-- Each key series needs a fresh client nonce.
			distinct[buffer.readstring(h, 42, 8)] = true
		end
		local n = 0
		for _ in distinct do
			n += 1
		end
		expect(n >= 2).toBe(true)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("recovers from a lost Welcome through the Hello retry", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		Harness.MockNet.InjectDrop(sim._MockNet, alice, "H", 1)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 60 * 6, "Ready after a lost Welcome")
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("lateserver: players present before the server starts", function()
	local MockNet = Harness.MockNet
	local record = Internal.BundleRecord(Bundle)

	local function runtimeOn(seams, realm, name)
		local rt = Runtime.New({
			Realm = realm,
			Name = name,
			Default = false,
			Transport = seams.Transport,
			Clock = seams.Clock,
			Scheduler = seams.Scheduler,
			Entropy = seams.Entropy,
			Host = seams.Host,
		})
		Runtime.Register(rt, record)
		return rt
	end

	local function step(net, frames)
		for _ = 1, frames do
			MockNet.Step(net)
			local errors = MockNet.TakeErrors(net)
			if errors[1] ~= nil then
				error(errors[1], 0)
			end
		end
	end

	it("handshakes players who joined and sent Hellos before the server runtime started", function()
		local net = MockNet.New({ FakePlayers = Internal.FakePlayers, Blake3 = Internal.Platform.Roblox.Blake3() })
		local runtimes = {}
		local ok, err = pcall(function()
			-- Both players join and start their clients before the server exists.
			local alice = MockNet.AddPlayer(net)
			local bob = MockNet.AddPlayer(net)
			for _, p in { alice, bob } do
				local rt = runtimeOn(MockNet.ClientSeams(net, p), "Client", "Client:" .. p.Name)
				runtimes[p] = rt
				Runtime.Start(rt)
			end
			-- Hello messages wait on the handshake lane for a listener.
			step(net, 3)
			local server = runtimeOn(MockNet.ServerSeams(net), "Server", "Server")
			runtimes.server = server
			local readies = 0
			server.Signals.Ready:Connect(function()
				readies += 1
			end)
			Runtime.Start(server)
			local frames = 0
			while not (Runtime.IsReady(server, alice) and Runtime.IsReady(server, bob)) do
				step(net, 1)
				frames += 1
				assert(frames < 300, "not Ready within 300 frames")
			end
			-- Allow for the key exchange to span more Heartbeats on a slower host.
			expect(frames < 90).toBe(true)
			step(net, 2)
			expect(Runtime.IsReady(runtimes[alice], nil)).toBe(true)
			expect(Runtime.IsReady(runtimes[bob], nil)).toBe(true)
			expect(readies).toBe(2)
		end)
		for _, rt in runtimes do
			pcall(Runtime.Stop, rt)
		end
		MockNet.Destroy(net)
		if not ok then
			error(err, 0)
		end
	end)

	it("handshakes a player whose Hello arrives before PlayerAdded, and tombstones stop resurrection", function()
		local net = MockNet.New({ FakePlayers = Internal.FakePlayers, Blake3 = Internal.Platform.Roblox.Blake3() })
		local runtimes = {}
		local ok, err = pcall(function()
			local server = runtimeOn(MockNet.ServerSeams(net), "Server", "Server")
			runtimes.server = server
			Runtime.Start(server)
			local carol = MockNet.AddPlayer(net, { AnnounceDelay = 1.2 })
			local client = runtimeOn(MockNet.ClientSeams(net, carol), "Client", "Client:carol")
			runtimes.carol = client
			Runtime.Start(client)
			step(net, 2)
			-- A Hello on lane H lets ensureSession create the session
			-- before PlayerAdded.
			expect(Runtime.Session(server, carol)).never.toBeNil()
			local frames = 0
			while not (Runtime.IsReady(server, carol) and Runtime.IsReady(client, nil)) do
				step(net, 1)
				frames += 1
				assert(frames < 300, "not Ready within 300 frames")
			end
			-- PlayerAdded takes 72 frames. Even with about five idle frames the join
			-- should finish well before it arrives.
			expect(frames < 60).toBe(true)
			-- The late PlayerAdded must keep the existing session.
			step(net, 80)
			expect(Runtime.IsReady(server, carol)).toBe(true)
			-- A late Hello must leave a departed player without a session.
			local hello = buffer.create(50)
			buffer.writeu8(hello, 0, Const.Msg.Hello)
			buffer.writeu8(hello, 1, Internal.Version.Protocol)
			MockNet.RemovePlayer(net, carol)
			step(net, 2)
			expect(Runtime.Session(server, carol)).toBeNil()
			expect(server.PlayerStates[carol]).toBeNil()
		end)
		for _, rt in runtimes do
			pcall(Runtime.Stop, rt)
		end
		MockNet.Destroy(net)
		if not ok then
			error(err, 0)
		end
	end)
end)
