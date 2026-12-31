--!nonstrict
-- Check how the client retries the handshake, adopts the server's profile and installs
-- matching keys.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local describe, it, expect, jest, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest, JestGlobals.beforeEach

local Fakes = require(script.Parent.Fakes)
local F = Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local Client = require(Signet.Session.Client)
local Server = require(Signet.Session.Server)
local GroupKey = require(Signet.Session.GroupKey)
local Const = require(Signet.Core.Const)
local Defaults = require(Signet.Core.Defaults)

local Caps = Defaults.Caps
local rt, server, serverPlayer, cs

local function hellos(): { buffer }
	local out = {}
	for _, f in Fakes.Fires(rt, "H") do
		table.insert(out, f.Frame)
	end
	return out
end

local function lastHello(): buffer
	local list = hellos()
	return list[#list]
end

local function makeClient(options: any?)
	rt = Fakes.Runtime("Client", options)
	rt.Host.LocalPlayer = { UserId = serverPlayer.UserId }
	cs = rt.Client
end

-- Answer the client's latest Hello on the server and return the Welcome bytes.
local function serverWelcome(): buffer
	Server.OnHello(server, serverPlayer, lastHello())
	Server.RunJobs(server, 1)
	local fires = Fakes.Fires(server, "H", serverPlayer)
	return fires[#fires].Frame
end

local function keyed()
	Client.Start(rt)
	Client.OnH(rt, serverWelcome())
end

beforeEach(function()
	Fakes.Reset()
	server = Fakes.Runtime("Server")
	serverPlayer = Fakes.Player(server, 77)
	makeClient({ CpuStep = 0.00001 })
end)

describe("start and key exchange", function()
	it("connects all five lanes before sending the first Hello", function()
		Client.Start(rt)
		for _, lane in { "H", "R", "B", "U", "V" } do
			expect(type(rt._Handlers[lane])).toBe("function")
		end
		expect(cs.State).toBe("Hello")
		local hello = lastHello()
		expect(buffer.len(hello)).toBe(Const.HelloLength)
		expect(buffer.tostring(hello):sub(11, 42)).toBe(buffer.tostring(cs.Pub))
	end)

	it("slices a slow keygen across Heartbeats under the per-frame budget", function()
		makeClient({ CpuStep = 0.0001 })
		-- A 20 ms ladder exceeds the 6 ms join budget.
		Fakes.JobSteps = 200
		Client.Start(rt)
		expect(cs.State).toBe("Init")
		expect(#hellos()).toBe(0)
		local beats = 0
		while cs.State == "Init" and beats < 100 do
			Client.Step(rt, 1 / 60)
			beats += 1
		end
		expect(cs.State).toBe("Hello")
		expect(beats > 1).toBe(true)
	end)

	it("slices under the join budget until the first Ready or while loading, 2 ms after", function()
		makeClient({ CpuStep = 0.0001 })
		Fakes.JobSteps = 40
		local slices = {}
		local step = F.X25519.Step
		F.X25519.Step = function(job, deadline, cpu)
			-- Count only timed client slices. Exclude Start's initial measurement,
			-- synchronous completion and server jobs.
			if cpu == rt.Clock.Cpu and deadline > 0 and deadline < math.huge then
				table.insert(slices, deadline - cpu())
			end
			return step(job, deadline, cpu)
		end
		local function sliced(expected: number)
			expect(#slices > 0).toBe(true)
			for _, slice in slices do
				expect(math.abs(slice - expected) < 0.0005).toBe(true)
			end
			table.clear(slices)
		end
		Client.Start(rt)
		while cs.State == "Init" do
			Client.Step(rt, 1 / 60)
		end
		sliced(Caps.ClientKeygenSliceLoading)
		Client.OnH(rt, serverWelcome())
		Client.OnRekey(rt, 3, Fakes.Key(5000), 0, 0)
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "x"))
		expect(cs.State).toBe("Ready")
		table.clear(slices)
		Client.OnRehello(rt, Const.Rehello.InboundOverflow)
		while cs.State == "Init" do
			Client.Step(rt, 1 / 60)
		end
		sliced(Caps.ClientKeygenSliceDesktop)
		Server.Rehello(server, server.Sessions[serverPlayer], 1)
		Client.OnH(rt, serverWelcome())
		rt.Host.IsLoaded = function()
			return false
		end
		Client.OnRehello(rt, Const.Rehello.InboundOverflow)
		while cs.State == "Init" do
			Client.Step(rt, 1 / 60)
		end
		-- During loading no other work competes for the slice.
		sliced(Caps.ClientKeygenSliceLoading)
	end)

	it("a joining client's slice is a third of a slow frame, of a quarter second at most", function()
		makeClient({ CpuStep = 0.0001 })
		Fakes.JobSteps = 5000
		local slices = {}
		local step = F.X25519.Step
		F.X25519.Step = function(job, deadline, cpu)
			if cpu == rt.Clock.Cpu and deadline > 0 and deadline < math.huge then
				table.insert(slices, deadline - cpu())
			end
			return step(job, deadline, cpu)
		end
		Client.Start(rt)
		-- One third of a 1/60-second frame falls below the join budget, so the budget
		-- sets the slice.
		Client.Step(rt, 1 / 60)
		Client.Step(rt, 0.09)
		Client.Step(rt, 30)
		expect(cs.State).toBe("Init")
		expect(math.abs(slices[1] - Caps.ClientKeygenSliceLoading) < 0.0005).toBe(true)
		expect(math.abs(slices[2] - 0.03) < 0.0005).toBe(true)
		expect(math.abs(slices[3] - 0.25 / 3) < 0.0005).toBe(true)
	end)

	it('"Auto" picks ServerRandom when the projected keygen exceeds 2 s', function()
		makeClient({ CpuStep = 0.005 })
		Client.Start(rt)
		expect(cs.State).toBe("Hello")
		expect(buffer.tostring(lastHello()):sub(11, 42)).toBe(string.rep("\0", 32))
	end)

	it('honours a forced "X25519" even on a slow device', function()
		makeClient({ CpuStep = 0.005 })
		rt.Config.Client.KeyExchange = "X25519"
		Client.Start(rt)
		expect(cs.KeygenJob).never.toBe(nil)
	end)

	it("reports the self-test flags in Hello byte 2 and uses ServerRandom after a failed X25519 KAT", function()
		makeClient({ CpuStep = 0.00001, SelfTestFlags = 4 + 8 })
		Client.Start(rt)
		local hello = lastHello()
		expect(buffer.readu8(hello, 2)).toBe(12)
		expect(buffer.tostring(hello):sub(11, 42)).toBe(string.rep("\0", 32))
	end)

	it("sets Hello caps bit 0 (byte 3) only when rt.Crypto.Blake3 passed its KAT", function()
		Client.Start(rt)
		expect(buffer.readu8(lastHello(), 3)).toBe(0)
		makeClient({ CpuStep = 0.00001, Blake3 = buffer.create })
		Client.Start(rt)
		expect(buffer.readu8(lastHello(), 3)).toBe(Const.HelloCaps.Blake3)
	end)

	it("retries the SAME Hello with backoff 2 s x 1.5, capped at 10 s", function()
		Client.Start(rt)
		local first = buffer.tostring(lastHello())
		local expected = { 2, 3, 4.5, 6.75, 10, 10 }
		for i, delay in expected do
			Fakes.Advance(rt, delay - 0.01)
			Client.Step(rt, 0)
			expect(#hellos()).toBe(i)
			Fakes.Advance(rt, 0.01)
			Client.Step(rt, 0)
			expect(#hellos()).toBe(i + 1)
		end
		expect(buffer.tostring(lastHello())).toBe(first)
	end)
end)

describe("Welcome", function()
	it("acknowledges local matches in Welcome order without rescanning the local list", function()
		local a, b = Fakes.Define("Combat"), Fakes.Define("Shop")
		local scans = 0
		rt.DefineList = setmetatable({ b, a }, {
			__iter = function(members)
				scans += 1
				return ipairs(members)
			end,
		})
		Fakes.Entries = {
			{ Define = Fakes.Define("Combat"), _Local = a },
			{ Define = Fakes.Define("RemoteOnly") },
			{ Define = Fakes.Define("Shop"), _Local = b, _Mismatch = true },
		}
		keyed()
		expect(cs.Ctrl._Records[2].Acks).toEqual({ { Slot = 1, Status = 0 }, { Slot = 3, Status = 1 } })
		expect(scans).toBe(1)
	end)

	it("derives the same keys as the server, adopts the profile and queues CONFIRM + DEFINE_ACK", function()
		local local1, local2 = Fakes.Define("Combat"), Fakes.Define("Shop")
		rt.DefineList = { local1, local2 }
		Fakes.Entries = {
			{ Define = Fakes.Define("Combat"), _Local = local1 },
			{ Define = Fakes.Define("Shop"), _Local = local2, _Mismatch = true },
		}
		keyed()
		local session = server.Sessions[serverPlayer]
		expect(cs.State).toBe("Keyed")
		-- Frame keeps the real C2S keys behind the transmit states. Visible fields must
		-- show decoys, and neither the master key nor the X25519 secret may survive
		-- installation.
		expect(Fakes.KeyId(Fakes.Hidden[cs.TxR])).toBe(Fakes.KeyId(session.Keys.C2S_R))
		expect(Fakes.KeyId(Fakes.Hidden[cs.TxU])).toBe(Fakes.KeyId(session.Keys.C2S_U))
		expect(Fakes.KeyId(cs.Keys.C2S_R)).toBe(Fakes.DecoyId(session.Keys.C2S_R))
		expect(Fakes.KeyId(cs.Keys.C2S_U)).toBe(Fakes.DecoyId(session.Keys.C2S_U))
		expect(cs.TxR.Key).toBe(cs.Keys.C2S_R)
		expect(cs.TxU.Key).toBe(cs.Keys.C2S_U)
		expect(Fakes.Hidden[cs.RxR]).toBeNil() -- visible server-to-client key
		expect(cs.Keys.Master).toBeNil()
		expect(cs.Secret).toBeNil()
		expect(Fakes.KeyId(cs.Keys.S2C_R)).toBe(Fakes.KeyId(session.Keys.S2C_R))
		expect(rt.Profile.Byte).toBe(server.Profile.Byte)
		expect(cs.Limits).toBe(server.Config.Server.Limits)
		local records = cs.Ctrl._Records
		expect(records[1].Type).toBe("Confirm")
		expect(records[1].Nonce).toBe(buffer.tostring(session.ServerNonce):sub(1, 8))
		-- Only the MAC capability bit is defined.
		expect(records[1].Flags).toBe(0)
		expect(records[2].Type).toBe("DefineAck")
		expect(records[2].Acks).toEqual({ { Slot = 1, Status = 0 }, { Slot = 2, Status = 1 } })
		-- Both defines must wait for LIVE from the server.
		expect(local1.Live).toBe(false)
		expect(local2.Live).toBe(false)
		-- Give the server the exact CONFIRM the client queued.
		local nonce = buffer.fromstring(records[1].Nonce)
		expect(Server.OnConfirm(server, session, nonce, records[1].Flags)).toBe(Const.Status.Ok)
	end)

	it("mirrors the limits at 0.9x", function()
		keyed()
		local limits = cs.Limits
		expect(cs.Mirror.RBytes.Rate).toBeCloseTo(limits.RelBps * 0.9, 6)
		expect(cs.Mirror.RBytes.Cap).toBeCloseTo(limits.RelBpsBurst * 0.9, 6)
		expect(cs.Mirror.Heap.Rate).toBeCloseTo(limits.HeapPerSecond * 0.9, 6)
		expect(cs.Mirror.RFrames.Rate).toBe(limits.RelFps)
		expect(cs.Mirror.RFrames.Cap).toBeCloseTo(limits.RelFpsBurst * 0.9, 6)
		expect(cs.Mirror.RFrames.Tokens).toBeCloseTo(limits.RelFpsBurst * 0.9, 6)
	end)

	it("treats a Welcome that does not open as a failure, and a new key after three", function()
		Client.Start(rt)
		local welcome = serverWelcome()
		-- The wrong S2C_H id makes the body MAC fail.
		buffer.writeu32(welcome, 50, 1)
		local firstPub = buffer.tostring(cs.Pub)
		Client.OnH(rt, welcome)
		expect(cs.State).toBe("Hello")
		expect(cs.WelcomeFailures).toBe(1)
		Client.OnH(rt, welcome)
		Client.OnH(rt, welcome)
		expect(cs.WelcomeFailures).toBe(0)
		expect(buffer.tostring(cs.Pub)).never.toBe(firstPub)
		expect(cs.Attempt).toBe(1)
	end)

	it("adopts the hybrid MAC from the Welcome's profile bit 5", function()
		server = Fakes.Runtime("Server", { Mode = 1 + 16 + 32 })
		serverPlayer = Fakes.Player(server, 77)
		makeClient({ CpuStep = 0.00001, Blake3 = buffer.create })
		keyed()
		expect(cs.State).toBe("Keyed")
		expect(rt.Profile.Blake3).toBe(true)
	end)

	it("fails a Welcome that sets bit 5 for a client without Blake3 (an honest server answers Reject 4)", function()
		server = Fakes.Runtime("Server", { Mode = 1 + 16 + 32 })
		serverPlayer = Fakes.Player(server, 77)
		Client.Start(rt)
		buffer.writeu8(lastHello(), 3, Const.HelloCaps.Blake3)
		Client.OnH(rt, serverWelcome())
		expect(cs.State).toBe("Hello")
		expect(cs.WelcomeFailures).toBe(1)
		expect(rt.Profile.Blake3).toBe(false)
	end)

	it("re-verifies a failed Welcome once with the next MAC kernel and adopts it (CONFIRM bit 1)", function()
		Client.Start(rt)
		rt.Crypto.Poly1305 = { Broken = true }
		local good = { Name = "Fallback" }
		Fakes.NextMac = good
		Client.OnH(rt, serverWelcome())
		expect(cs.State).toBe("Keyed")
		expect(rt.Crypto.Poly1305).toBe(good)
		expect(cs.Ctrl._Records[1].Flags).toBe(Const.ConfirmFlags.MacSwitched)
	end)

	it("restarts at once with ServerRandom when the X25519 diagnosis fails", function()
		Client.Start(rt)
		local welcome = serverWelcome()
		buffer.writeu32(welcome, 50, 1)
		Fakes.X25519Broken = true
		Client.OnH(rt, welcome)
		expect(cs.State).toBe("Hello")
		local hello = lastHello()
		expect(buffer.tostring(hello):sub(11, 42)).toBe(string.rep("\0", 32))
		expect(bit32.band(buffer.readu8(hello, 2), 4)).toBe(4)
	end)

	it("refuses a non-canonical server key without crashing", function()
		Client.Start(rt)
		local welcome = serverWelcome()
		for i = 3, 32 do
			buffer.writeu8(welcome, i, 0xFF)
		end
		buffer.writeu8(welcome, 33, 0x7F)
		Client.OnH(rt, welcome)
		expect(cs.State).toBe("Hello")
		expect(cs.WelcomeFailures).toBe(1)
	end)

	it("ignores a Welcome when no Hello is in flight", function()
		keyed()
		local before = cs.Keys
		Client.OnH(rt, serverWelcome())
		expect(cs.Keys).toBe(before)
	end)
end)

describe("the published server key", function()
	local function exchanges(): { any }
		local out = {}
		for _, call in Fakes.Calls["X25519.NewJob"] or {} do
			if call[2] ~= nil and call[1] ~= server.ServerHandshake.Secret then
				-- Client exchanges have a peer key and use a different secret from the
				-- server's.
				table.insert(out, call)
			end
		end
		return out
	end

	local function countShared(): () -> number
		local n = 0
		local shared = F.X25519.Shared
		F.X25519.Shared = function(...)
			n += 1
			return shared(...)
		end
		return function()
			return n
		end
	end

	local function sameKeys()
		local session = server.Sessions[serverPlayer]
		expect(cs.State).toBe("Keyed")
		expect(Fakes.KeyId(cs.Keys.S2C_R)).toBe(Fakes.KeyId(session.Keys.S2C_R))
		expect(Fakes.KeyId(Fakes.Hidden[cs.TxR])).toBe(Fakes.KeyId(session.Keys.C2S_R))
		local nonce = buffer.fromstring(cs.Ctrl._Records[1].Nonce)
		expect(Server.OnConfirm(server, session, nonce, 0)).toBe(Const.Status.Ok)
	end

	it("runs the exchange while the Hello is in flight and installs the Welcome without another one", function()
		-- The first server Heartbeat publishes the static key.
		Server.RunJobs(server, 1)
		local published = Fakes.Published
		expect(published).toBe(server.ServerHandshake.Public)
		local shared = countShared()
		Client.Start(rt)
		expect(cs.State).toBe("Hello")
		local pre = exchanges()
		expect(#pre).toBe(1)
		expect(pre[1][1] == cs.Secret).toBe(true)
		expect(buffer.tostring(pre[1][2])).toBe(buffer.tostring(published))
		local job = (cs :: any)._P.PreJob
		expect(job.Done).toBe(false)
		Client.Step(rt, 1 / 60)
		expect(job.Done).toBe(true)
		Client.OnH(rt, serverWelcome())
		sameKeys()
		expect(#exchanges()).toBe(1)
		expect(shared()).toBe(0)
		expect(cs.Secret).toBeNil()
		expect((cs :: any)._P.PreJob).toBeNil()
	end)

	it("finishes an unfinished job at the Welcome on a fast device, and keeps slicing it on a slow one", function()
		Server.RunJobs(server, 1)
		Fakes.JobSteps = 5
		Client.Start(rt)
		local job = (cs :: any)._P.PreJob
		expect(job.Done).toBe(false)
		Client.OnH(rt, serverWelcome())
		sameKeys()
		expect(job.Done).toBe(true)

		Fakes.Reset()
		server = Fakes.Runtime("Server")
		serverPlayer = Fakes.Player(server, 77)
		makeClient({ CpuStep = 0.0001 })
		Server.RunJobs(server, 1)
		-- At 20 ms per job, key generation exceeds the synchronous limit and must run
		-- in slices.
		Fakes.JobSteps = 200
		Client.Start(rt)
		while cs.State == "Init" do
			Client.Step(rt, 1 / 60)
		end
		job = (cs :: any)._P.PreJob
		Client.Step(rt, 1 / 60)
		expect(job.Done).toBe(false)
		Client.OnH(rt, serverWelcome())
		expect(cs.State).toBe("Deriving")
		expect(cs.ExchangeJob).toBe(job)
		while cs.State == "Deriving" do
			Client.Step(rt, 1 / 60)
		end
		sameKeys()
		expect(#exchanges()).toBe(1)
	end)

	it("drops the job when the Welcome carries another key (a changed or stale published key)", function()
		Server.RunJobs(server, 1)
		local real = Fakes.Published
		-- The published key is canonical but belongs to another server.
		Fakes.Published = Fakes.PubOf(Fakes.Key(4242))
		local shared = countShared()
		Client.Start(rt)
		expect(#exchanges()).toBe(1)
		Fakes.Published = real
		Client.OnH(rt, serverWelcome())
		sameKeys()
		expect(shared()).toBe(1)
	end)

	it("keeps the job across a failed Welcome: the retry in the same key series reuses it", function()
		Server.RunJobs(server, 1)
		local shared = countShared()
		Client.Start(rt)
		local job = (cs :: any)._P.PreJob
		Client.Step(rt, 1 / 60)
		expect(job.Done).toBe(true)
		local welcome = serverWelcome()
		local bad = buffer.create(buffer.len(welcome))
		buffer.copy(bad, 0, welcome)
		-- A wrong S2C_H id fails the body MAC without starting a new key series.
		buffer.writeu32(bad, 50, 1)
		Client.OnH(rt, bad)
		expect(cs.State).toBe("Hello")
		expect(cs.WelcomeFailures).toBe(1)
		expect((cs :: any)._P.PreJob).toBe(job)
		Fakes.Advance(rt, 2)
		Client.Step(rt, 0)
		expect(#hellos()).toBe(2)
		expect((cs :: any)._P.PreJob).toBe(job)
		Client.OnH(rt, welcome)
		sameKeys()
		expect(#exchanges()).toBe(1)
		expect(shared()).toBe(0)
		expect((cs :: any)._P.PreJob).toBeNil()
		expect((cs :: any)._P.PrePub).toBeNil()
	end)

	it("ignores a missing, malformed or non-canonical published key", function()
		Server.RunJobs(server, 1)
		local bad = buffer.create(32)
		buffer.fill(bad, 0, 0xFF)
		for _, value in { false, buffer.create(31), bad } do
			Fakes.Reset()
			makeClient({ CpuStep = 0.00001 })
			Fakes.Published = if value == false then nil else value
			Client.Start(rt)
			expect(cs.State).toBe("Hello")
			expect(#exchanges()).toBe(0)
		end
		Fakes.Reset()
		makeClient({ CpuStep = 0.00001 })
		rt.Host.ServerKey = function()
			error("engine error")
		end
		Client.Start(rt)
		expect(cs.State).toBe("Hello")
		expect(#exchanges()).toBe(0)
	end)

	it("never starts one for ServerRandom, and starts a fresh one for every new key series", function()
		Server.RunJobs(server, 1)
		rt.Config.Client.KeyExchange = "ServerRandom"
		Client.Start(rt)
		expect(#exchanges()).toBe(0)

		Fakes.Reset()
		server = Fakes.Runtime("Server")
		serverPlayer = Fakes.Player(server, 77)
		makeClient({ CpuStep = 0.00001 })
		Server.RunJobs(server, 1)
		keyed()
		local first = exchanges()[1]
		Client.OnRekey(rt, 3, Fakes.Key(5000), 0, 0)
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "x"))
		Client.OnRehello(rt, Const.Rehello.InboundOverflow)
		local second = exchanges()[2]
		expect(second).never.toBeNil()
		expect(second[1] == cs.Secret).toBe(true)
		expect(buffer.tostring(second[1])).never.toBe(buffer.tostring(first[1]))
		Server.Rehello(server, server.Sessions[serverPlayer], 1)
		Client.OnH(rt, serverWelcome())
		sameKeys()
	end)

	it("a Reject discards the job", function()
		Server.RunJobs(server, 1)
		Client.Start(rt)
		expect((cs :: any)._P.PreJob).never.toBeNil()
		Client.OnH(rt, F.Handshake.WriteReject(Const.RejectReason.Version))
		expect((cs :: any)._P.PreJob).toBeNil()
		expect((cs :: any)._P.PrePub).toBeNil()
	end)
end)

describe("Reject", function()
	it("makes the client inert, drops queued fires and fails WaitReady", function()
		Client.Start(rt)
		local ms = { FullName = "A.B" }
		Fakes.PushRecord(cs.Startup, { Type = "Event" }, ms)
		local rejected, waited
		rt.Signals.Rejected:Connect(function(reason)
			rejected = reason
		end)
		rt.Scheduler.Spawn(function()
			waited = table.pack(Client.WaitReady(rt, nil))
		end)
		Client.OnH(rt, F.Handshake.WriteReject(Const.RejectReason.Version))
		expect(cs.State).toBe("Rejected")
		expect(rejected).toBe("Version")
		expect(waited[1]).toBe(false)
		expect(waited[2]).toBe("Version")
		expect(Fakes.Last("Stats.Drop")[2]).toBe(Const.Drop.Rejected)
		expect(cs.Startup.Count).toBe(0)
		Fakes.Advance(rt, 60)
		Client.Step(rt, 0)
		expect(#hellos()).toBe(1)
	end)

	it('maps reason 4 to "Crypto"', function()
		Client.Start(rt)
		Client.OnH(rt, F.Handshake.WriteReject(4))
		expect(cs.Rejected).toBe("Crypto")
	end)
end)

describe("receive", function()
	it("drops frames that arrive before the keys", function()
		Client.Start(rt)
		Client.OnR(rt, Fakes.Seal(Fakes.Key(), 1, "x"))
		Client.OnB(rt, Fakes.Seal(Fakes.Key(), 1, "x", 1))
		expect(rt.Stats.Security.PreReadyDrops).toBe(2)
	end)

	it("survives anything on any lane, before the keys and after: nothing is parsed, nothing raises", function()
		local many = table.create(Const.Wire.RefsS2C + 1, workspace)
		local empty = buffer.create(0)
		local welcome = buffer.fromstring(string.char(Const.Msg.Welcome))
		local reject = buffer.fromstring(string.char(Const.Msg.Reject))
		local function pour()
			for _, on in { Client.OnH, Client.OnR, Client.OnU, Client.OnB, Client.OnV } do
				on(rt)
				for _, junk in
					{ false, 0 / 0, "text", {}, workspace, empty, welcome, reject, buffer.create(8) } :: { any }
				do
					on(rt, junk)
				end
				on(rt, buffer.create(64), table.unpack(many))
				on(rt, buffer.create(20000))
			end
		end
		Client.Start(rt)
		pour()
		expect(cs.State).toBe("Hello")
		-- Only the six buffers on each of four data lanes count as frames.
		expect(rt.Stats.Security.PreReadyDrops).toBe(4 * 6)
		makeClient({ CpuStep = 0.00001 })
		keyed()
		Client.OnRekey(rt, 3, Fakes.Key(5000), 0, 0)
		local state, keys = cs.State, cs.Keys
		pour()
		expect({ cs.State, cs.Keys == keys }).toEqual({ state, true })
		expect(Fakes.Count("Records.Parse")).toBe(0)
		for _, lane in { "R", "U", "B", "V" } do
			expect({ lane, rt.Stats.Security[`GateDrops.{lane}`] }).toEqual({ lane, 6 })
		end
		-- A valid tag must not excuse more refs than a frame can carry.
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "abc"), table.unpack(many))
		expect(Fakes.Count("Records.Parse")).toBe(0)
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "abc"), table.unpack(many, 1, Const.Wire.RefsS2C))
		expect(Fakes.Count("Records.Parse")).toBe(1)
	end)

	it("a Reject or a Welcome that answers no Hello of this client changes nothing", function()
		keyed()
		local keys = cs.Keys
		Client.OnH(rt, F.Handshake.WriteReject(Const.RejectReason.Version))
		expect({ cs.State, cs.Rejected == nil, cs.Keys == keys }).toEqual({ "Keyed", true, true })
		makeClient({ CpuStep = 0.00001 })
		Client.Start(rt)
		Client.OnH(rt, F.Handshake.WriteReject(200)) -- unknown reason in this version
		expect({ cs.State, cs.Rejected == nil }).toEqual({ "Hello", true })
	end)

	it("opens R with the session key and parses it into dispatch", function()
		keyed()
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "abc"))
		local parse = Fakes.Last("Records.Parse")
		expect(parse[1]).toBe("R")
		expect(parse[2]).toBe("S2C")
		expect(Fakes.Count("Dispatch.Run")).toBe(1)
	end)

	it("gives each frame a reader and a context as new, whatever the last one left in them", function()
		keyed()
		rt.Config.Server.MaxRewind = 0.7
		local seen, reader = {}, nil
		Fakes.OnParse = function(_, ctx)
			reader = ctx.Reader
			table.insert(seen, {
				reader.GenericLeft,
				reader.MaxRewind,
				reader.RefCursor,
				reader.HeapUsed,
				reader.FailStatus,
				reader.TicketN,
				reader.Skip,
				ctx.Events,
				ctx.Nested.Frag,
			})
			reader.GenericLeft, reader.MaxRewind, reader.RefCursor, reader.HeapUsed = 5, 5, 5, 5
			reader.FailStatus, reader.TicketN, reader.Skip = 5, 5, true
			ctx.Events, ctx.Nested.Frag = 5, true
			return Const.Status.Ok
		end
		for seq = 1, 2 do
			Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, seq, "abc"))
			expect({ #reader.Refs, reader.RefCount, buffer.len(reader.Buf) }).toEqual({ 0, 0, 0 })
		end
		expect(seen[1][2]).toBe(0.7)
		expect(seen[2]).toEqual(seen[1])
	end)

	it("counts a MAC failure or a replay and never resyncs", function()
		keyed()
		local f = Fakes.Seal(cs.Keys.S2C_R, 1, "abc")
		Client.OnR(rt, f)
		Client.OnR(rt, f)
		Client.OnR(rt, Fakes.Seal(Fakes.Key(), 2, "abc"))
		expect(rt.Stats.Security.Replays).toBe(1)
		expect(rt.Stats.Security["MacFailures.R"]).toBe(1)
		expect(Fakes.Count("Records.Parse")).toBe(1)
		expect(cs.State).toBe("Keyed")
	end)

	it("never parses a B or V frame whose tag fails (firesignal injection on the broadcast lanes)", function()
		keyed()
		Client.OnRekey(rt, 3, Fakes.Key(5000), 0, 0)
		Client.OnB(rt, Fakes.Seal(Fakes.Key(), 11, "x", 3))
		Client.OnV(rt, Fakes.Seal(Fakes.Key(), 1, "x", 3))
		expect(rt.Stats.Security["MacFailures.B"]).toBe(1)
		expect(rt.Stats.Security["MacFailures.V"]).toBe(1)
		expect(Fakes.Count("Records.Parse")).toBe(0)
		expect(Fakes.Count("Dispatch.Run")).toBe(0)
	end)

	it("the canary re-verifies a failing S2C tag with the next kernel at most once per second", function()
		keyed()
		rt.Crypto.Poly1305 = { Broken = true }
		Fakes.NextMac = { Name = "Fallback" }
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "abc"))
		expect(rt.Crypto.Poly1305).toBe(Fakes.NextMac)
		expect(Fakes.Count("Records.Parse")).toBe(1)
		rt.Crypto.Poly1305 = { Broken = true }
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 2, "abc"))
		expect(Fakes.Count("Records.Parse")).toBe(1)
	end)

	it("never runs the canary on a frame whose tag is Blake3: it is just a MAC failure", function()
		server = Fakes.Runtime("Server", { Mode = 1 + 16 + 32 })
		serverPlayer = Fakes.Player(server, 77)
		makeClient({ CpuStep = 0.00001, Blake3 = buffer.create })
		keyed()
		local broken = { Broken = true }
		rt.Crypto.Poly1305 = broken
		Fakes.NextMac = { Name = "Fallback" }
		Client.OnRekey(rt, 3, Fakes.Key(5000), 0, 0)
		-- This profile uses Blake3 on B and on R from 512 bytes upwards.
		Client.OnB(rt, Fakes.Seal(Fakes.Key(), 11, "x", 3))
		Client.OnR(rt, Fakes.Seal(Fakes.Key(), 1, string.rep("x", 512)))
		expect(Fakes.Count("Select.NextMac")).toBe(0)
		expect(rt.Crypto.Poly1305).toBe(broken)
		expect(rt.Stats.Security["MacFailures.B"]).toBe(1)
		expect(rt.Stats.Security["MacFailures.R"]).toBe(1)
		-- Small R frames still use Poly1305, so the canary must verify this one again.
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 2, "abc"))
		expect(Fakes.Count("Select.NextMac")).toBe(1)
		expect(rt.Crypto.Poly1305).toBe(Fakes.NextMac)
	end)

	it("becomes Ready after the frame carrying the drain-completing REKEY is dispatched", function()
		keyed()
		local ready, waited
		rt.Signals.Ready:Connect(function(info)
			ready = info
		end)
		rt.Scheduler.Spawn(function()
			waited = Client.WaitReady(rt, nil)
		end)
		Fakes.OnParse = function()
			expect(ready).toBe(nil)
			Client.OnRekey(rt, 3, Fakes.Key(5000), 10, 0)
			return Const.Status.Ok
		end
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "x"))
		expect(cs.State).toBe("Ready")
		expect(ready.Rekeyed).toBe(false)
		expect(waited).toBe(true)
		expect(Client.WaitReady(rt, nil)).toBe(true)
		-- The next set of keys needs its own REKEY.
		Fakes.OnParse = nil
		Client.OnRehello(rt, Const.Rehello.InboundOverflow)
		Server.Rehello(server, server.Sessions[serverPlayer], 1)
		Client.OnH(rt, serverWelcome())
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "x"))
		expect(cs.State).toBe("Keyed")
		Client.OnRekey(rt, 4, Fakes.Key(6000), 0, 0)
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 2, "x"))
		expect(cs.State).toBe("Ready")
		expect(ready.Rekeyed).toBe(true)
	end)

	it("opens B with the epoch keys, skipping drain copies up to bStart, and rejects retired B frames", function()
		keyed()
		Client.OnRekey(rt, 3, Fakes.Key(5000), 10, 0)
		local keys = GroupKey.ForEpoch(rt, 3, "B", rt.Clock.Now())
		Client.OnB(rt, Fakes.Seal(keys.B, 10, "x", 3))
		expect(Fakes.Count("Records.Parse")).toBe(0)
		Client.OnB(rt, Fakes.Seal(keys.B, 11, "x", 3))
		local parse = Fakes.Last("Records.Parse")
		expect(parse[3]).toBe(true)
		expect(parse[4]).toBe(3)
		Client.OnRekey(rt, 4, Fakes.Key(6000), 0, 0)
		Client.OnB(rt, Fakes.Seal(keys.B, 12, "x", 3))
		expect(rt.Stats.Security.StaleEpoch).toBe(1)
		-- A retired epoch's V datagrams stay valid for 2 seconds.
		Client.OnV(rt, Fakes.Seal(keys.V, 1, "x", 3))
		expect(Fakes.Last("Records.Parse")[1]).toBe("V")
		Fakes.Advance(rt, 3)
		Client.OnV(rt, Fakes.Seal(keys.V, 2, "x", 3))
		expect(rt.Stats.Security.StaleEpoch).toBe(2)
	end)

	it("rolls back a structural parse failure and counts it", function()
		keyed()
		Fakes.OnParse = function()
			return Const.Status.Truncated
		end
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "x"))
		expect(Fakes.Count("Dispatch.Rollback")).toBe(1)
		expect(rt.Stats.Security["DecodeFailures.Structural"]).toBe(1)
	end)
end)

describe("the client's watchdog", function()
	it("restarts a dead flush at every H frame, and at the first and every 32nd frame of the other lanes", function()
		keyed()
		local function starts(): number
			return Fakes.Count("Flush.Start")
		end
		Fakes.FlushAlive = false
		rt._Ways[5] = 1
		local before = starts()
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "x"))
		expect(starts()).toBe(before + 1)
		for seq = 1, 31 do
			Client.OnU(rt, Fakes.Seal(cs.Keys.S2C_U, seq, "x"))
		end
		expect(starts()).toBe(before + 1)
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 2, "x"))
		expect(starts()).toBe(before + 2)
		local lane = rt.Stats.Lanes.H
		local bytesIn, bytesOut = lane.BytesIn, lane.BytesOut
		Client.OnH(rt, buffer.create(5))
		expect({ starts() - before, lane.BytesIn - bytesIn, lane.BytesOut - bytesOut }).toEqual({ 3, 5, 0 })
	end)
end)

describe("RESYNC after a deaf reliable lane", function()
	local function failR(n: number)
		for _ = 1, n do
			-- No key on this client can verify the tag.
			Client.OnR(rt, Fakes.Seal(Fakes.Key(), 2, "x"))
		end
	end
	local function sent(): number
		return rt.Stats.Security["Resync.Sent"] or 0
	end

	it("the ResyncFrames-th R frame in a row that fails sends RESYNC under the old keys, then a new Hello", function()
		keyed()
		cs.TxR.Seq = 1
		local oldTx = cs.TxR
		local hellosBefore = #hellos()
		failR(Caps.ResyncFrames - 1)
		expect(sent()).toBe(0)
		expect(cs.State).toBe("Keyed")
		failR(1)
		expect(sent()).toBe(1)
		expect(Fakes.Last("Records.WriteResync")[1]).toBe(Const.LaneId.R)
		expect(Fakes.Last("Frame.Seal")[1]).toBe(oldTx)
		local fires = rt._Fires
		expect(fires[#fires - 1].Lane).toBe("R")
		expect(fires[#fires].Lane).toBe("H")
		expect(#hellos()).toBe(hellosBefore + 1)
		expect(cs.Keys).toBe(nil)
		expect(cs.State).toBe("Hello")
	end)

	it("a frame that opens restarts the count; short frames and datagrams never count", function()
		keyed()
		cs.TxR.Seq = 1
		failR(Caps.ResyncFrames - 1)
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "x"))
		failR(Caps.ResyncFrames - 1)
		for _ = 1, Caps.ResyncFrames do
			Client.OnR(rt, buffer.create(3))
			Client.OnU(rt, Fakes.Seal(Fakes.Key(), 2, "x"))
		end
		expect(sent()).toBe(0)
		failR(1)
		expect(sent()).toBe(1)
	end)

	it("waits for the CONFIRM frame (TxR.Seq 0) and for its own cooldown after a REHELLO or a RESYNC", function()
		keyed()
		failR(Caps.ResyncFrames + 10)
		expect(sent()).toBe(0)
		cs.TxR.Seq = 1
		failR(1)
		expect(sent()).toBe(1)
		-- After the server honours the request, another failure must wait for
		-- ResyncClientCooldown even with fresh keys.
		Server.Rehello(server, server.Sessions[serverPlayer], 1)
		Client.OnH(rt, serverWelcome())
		cs.TxR.Seq = 1
		failR(Caps.ResyncFrames * 2)
		expect(sent()).toBe(1)
		Fakes.Advance(rt, Caps.ResyncClientCooldown)
		failR(1)
		expect(sent()).toBe(2)
		-- A server-initiated REHELLO starts the same cooldown.
		Server.Rehello(server, server.Sessions[serverPlayer], 1)
		Client.OnH(rt, serverWelcome())
		Fakes.Advance(rt, Caps.ResyncClientCooldown)
		Client.OnRehello(rt, Const.Rehello.InboundOverflow)
		Server.Rehello(server, server.Sessions[serverPlayer], 1)
		Client.OnH(rt, serverWelcome())
		cs.TxR.Seq = 1
		failR(Caps.ResyncFrames)
		expect(sent()).toBe(2)
		Fakes.Advance(rt, Caps.ResyncClientCooldown)
		failR(1)
		expect(sent()).toBe(3)
	end)

	it("waits while a frame sealed before it is unsent (its transport call threw)", function()
		keyed()
		cs.TxR.Seq = 1
		cs.Unsent = table.pack(buffer.create(1))
		failR(Caps.ResyncFrames + 10)
		expect(sent()).toBe(0)
		cs.Unsent = nil
		failR(1)
		expect(sent()).toBe(1)
	end)

	it("Mode Off: waits until the control stream with the CONFIRM is empty, or the client is Ready", function()
		server = Fakes.Runtime("Server", { Mode = 0 })
		serverPlayer = Fakes.Player(server, 77)
		makeClient({ CpuStep = 0.00001 })
		rt.Profile = server.Profile
		keyed()
		local function ask(): number
			Client.WantKeyframes(rt)
			Client.Keyframes(rt)
			return sent()
		end
		cs.Ctrl.Count, cs.Ctrl.Head = 1, 1
		expect(ask()).toBe(0)
		cs.Ctrl.Count = 0
		expect(ask()).toBe(1)
		Server.Rehello(server, server.Sessions[serverPlayer], 1)
		Client.OnH(rt, serverWelcome())
		Fakes.Advance(rt, Caps.ResyncClientCooldown)
		cs.State = "Ready"
		cs.Ctrl.Count, cs.Ctrl.Head = 1, 1
		expect(ask()).toBe(2)
	end)

	it("a wanted keyframe is asked for once the cooldown ends: the client wakes for it", function()
		keyed()
		cs.TxR.Seq = 1
		rt.Sched = rt.Sched or {}
		rt.Sched.WakeAt = math.huge
		Client.OnRehello(rt, Const.Rehello.InboundOverflow) -- start the cooldown
		local from = rt.Clock.Now()
		Server.Rehello(server, server.Sessions[serverPlayer], 1)
		Client.OnH(rt, serverWelcome())
		cs.TxR.Seq = 1
		rt.Sched.WakeAt = math.huge
		Client.WantKeyframes(rt)
		Client.Keyframes(rt)
		expect({ sent(), rt.Sched.WakeAt }).toEqual({ 0, from + Caps.ResyncClientCooldown })
		Fakes.Advance(rt, Caps.ResyncClientCooldown)
		Client.Keyframes(rt)
		expect(sent()).toBe(1)
	end)

	it("B: drain copies at or below a REKEY's bStart never count; failures after its first open do", function()
		keyed()
		cs.TxR.Seq = 1
		Client.OnRekey(rt, 3, Fakes.Key(5000), 1000, 0)
		local keys = GroupKey.ForEpoch(rt, 3, "B", rt.Clock.Now())
		for seq = 1000 - Caps.ResyncFrames * 2 + 1, 1000 do
			Client.OnB(rt, Fakes.Seal(keys.B, seq, "x", 3))
		end
		-- The wrong key leaves the client waiting for its first successful open.
		Client.OnB(rt, Fakes.Seal(Fakes.Key(), 1001, "x", 3))
		expect(rt.Stats.Security["GateDrops.B"]).toBe(Caps.ResyncFrames * 2 + 1)
		expect(sent()).toBe(0)
		Client.OnB(rt, Fakes.Seal(keys.B, 1001, "x", 3))
		expect(Fakes.Count("Records.Parse")).toBe(1)
		for _ = 1, Caps.ResyncFrames - 1 do
			Client.OnB(rt, Fakes.Seal(Fakes.Key(), 1002, "x", 3))
		end
		expect(sent()).toBe(0)
		Client.OnB(rt, Fakes.Seal(Fakes.Key(), 1002, "x", 3))
		expect(sent()).toBe(1)
		expect(Fakes.Last("Records.WriteResync")[1]).toBe(Const.LaneId.B)
		expect(GroupKey.CurrentEpoch(rt)).toBe(nil)
	end)

	it("a group key that never came: asks once nothing else was broadcast for LostKeySeconds", function()
		local LOST = Caps.LostKeySeconds
		local function under(epoch: number, lane: "OnB" | "OnV")
			(Client :: any)[lane](rt, Fakes.Seal(Fakes.Key(), 1, "x", epoch))
		end
		keyed()
		cs.TxR.Seq = 1
		Client.OnRekey(rt, 3, Fakes.Key(5000), 0, 0)
		-- Installing a new key restarts the wait even if its number differs from the
		-- missing epoch.
		under(5, "OnV")
		Fakes.Advance(rt, LOST)
		Client.OnRekey(rt, 4, Fakes.Key(6000), 0, 0)
		under(5, "OnV")
		Fakes.Advance(rt, Caps.RetiredEpochSeconds + 1)
		under(3, "OnV") -- late datagram from the preceding epoch
		Fakes.Advance(rt, LOST)
		under(3, "OnV")
		expect(sent()).toBe(0)
		-- A different unknown epoch restarts the wait too.
		under(7, "OnV")
		Fakes.Advance(rt, LOST - 0.1)
		under(6, "OnV")
		Fakes.Advance(rt, LOST - 0.1)
		under(6, "OnV")
		local keys = GroupKey.ForEpoch(rt, 4, "V", rt.Clock.Now())
		-- A datagram under the current key also interrupts the wait.
		Client.OnV(rt, Fakes.Seal(keys.V, 1, "x", 4))
		Fakes.Advance(rt, 0.2)
		under(6, "OnB")
		Fakes.Advance(rt, LOST - 0.1)
		under(6, "OnB")
		expect(sent()).toBe(0)
		Fakes.Advance(rt, 0.2)
		under(6, "OnB")
		expect(sent()).toBe(1)
		expect(Fakes.Last("Records.WriteResync")[1]).toBe(Const.LaneId.B)
		expect(cs.State).toBe("Hello")
	end)
end)

describe("REHELLO, DEFINES, LIVE, QUARANTINED", function()
	it("REHELLO drops the old session and starts a new key series; the next Ready is Rekeyed", function()
		keyed()
		Client.OnRekey(rt, 3, Fakes.Key(5000), 0, 0)
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "x"))
		expect(cs.State).toBe("Ready")
		local ms = { FullName = "A.B" }
		Fakes.PushRecord(cs.Rel, { Type = "Event" }, ms)
		local oldPub = buffer.tostring(cs.Pub)
		local frames = cs.Mirror.RFrames
		frames.Tokens = 3
		local spentAt = rt.Clock.Now()
		frames.Last = spentAt
		Client.OnRehello(rt, Const.Rehello.InboundOverflow)
		expect(cs.State).toBe("Hello")
		expect(buffer.tostring(cs.Pub)).never.toBe(oldPub)
		-- Keep the new series' secret until the client installs its Welcome.
		expect(cs.Secret).never.toBeNil()
		expect(cs.Keys).toBe(nil)
		expect(GroupKey.CurrentEpoch(rt)).toBe(nil)
		expect(Fakes.Last("Stats.Drop")[2]).toBe(Const.Drop.Rehandshake)
		expect(Fakes.Count("Rpc.Rekeyed")).toBe(1)
		local infos = {}
		rt.Signals.Ready:Connect(function(info)
			table.insert(infos, info)
		end)
		Server.Rehello(server, server.Sessions[serverPlayer], 1)
		Client.OnH(rt, serverWelcome())
		expect(cs.Mirror.RFrames).toBe(frames)
		expect(frames.Tokens).toBeCloseTo(math.min(frames.Cap, 3 + (rt.Clock.Now() - spentAt) * frames.Rate), 6)
		-- The new series must hide its C2S states too.
		local newKeys = server.Sessions[serverPlayer].Keys
		expect(Fakes.KeyId(Fakes.Hidden[cs.TxR])).toBe(Fakes.KeyId(newKeys.C2S_R))
		expect(Fakes.KeyId(cs.TxR.Key)).toBe(Fakes.DecoyId(newKeys.C2S_R))
		expect(cs.Secret).toBeNil()
		Fakes.OnParse = function()
			Client.OnRekey(rt, 3, Fakes.Key(5000), 0, 0)
			return Const.Status.Ok
		end
		Client.OnR(rt, Fakes.Seal(cs.Keys.S2C_R, 1, "x"))
		expect(infos[1].Rekeyed).toBe(true)
	end)

	it("the new keys forget which defines were refused, revoked or live before", function()
		local again, refused, live = Fakes.Define("Combat"), Fakes.Define("Shop"), Fakes.Define("Arena")
		rt.DefineList = { again, refused, live }
		Fakes.Entries = {
			{ Define = Fakes.Define("Combat"), _Local = again, _Mismatch = true },
			{ Define = Fakes.Define("Shop"), _Local = refused, _Mismatch = true },
			{ Define = Fakes.Define("Arena"), _Local = live },
		}
		keyed()
		Client.OnLive(rt, 3, 0, 0, 0)
		Client.OnRevoke(rt, { 1 })
		expect({ again._Revoked, refused.Mismatch, live.Live }).toEqual({ true, true, true })
		Client.OnRehello(rt, Const.Rehello.InboundOverflow)
		Fakes.Entries = {
			{ Define = Fakes.Define("Combat"), _Local = again },
			{ Define = Fakes.Define("Arena"), _Local = live },
		}
		Server.Rehello(server, server.Sessions[serverPlayer], 1)
		Client.OnH(rt, serverWelcome())
		expect({ again._Revoked, again.Mismatch, again.Acked, again.Live }).toEqual({ nil, false, true, false })
		-- Acknowledgement still leaves the define waiting for LIVE.
		expect({ live.Slot, live.Acked, live.Live }).toEqual({ 2, true, false })
		expect({ refused.Slot, refused.Mismatch, refused.Acked, refused.Live }).toEqual({ nil, false, false, false })
	end)

	it("REHELLO reason 4 switches MAC kernel and diagnoses X25519 before the new Hello", function()
		keyed()
		Fakes.NextMac = { Name = "Fallback" }
		Fakes.X25519Broken = true
		Client.OnRehello(rt, 4)
		expect(rt.Crypto.Poly1305).toBe(Fakes.NextMac)
		local hello = lastHello()
		expect(buffer.readu8(hello, 2)).toBe(1 + 4)
		expect(buffer.tostring(hello):sub(11, 42)).toBe(string.rep("\0", 32))
	end)

	it("DEFINES matches late defines from the next slot, acks them and releases their hold queue", function()
		local first = Fakes.Define("Combat")
		rt.DefineList = { first }
		Fakes.Entries = { { Define = Fakes.Define("Combat"), _Local = first } }
		keyed()
		local late = Fakes.Define("Shop")
		table.insert(rt.DefineList, late)
		Client.OnDefines(rt, { { _Local = late } })
		expect(late.Slot).toBe(2)
		expect(late.Acked).toBe(true)
		expect(late.Live).toBe(false)
		expect(Fakes.Last("Registry.MatchManifest")[3]).toBe(2)
		local last = cs.Ctrl._Records[#cs.Ctrl._Records]
		expect(last.Type).toBe("DefineAck")
		expect(last.Acks).toEqual({ { Slot = 2, Status = 0 } })
		expect(Fakes.Last("Hold.ClientRelease")[1]).toBe(late)
		Client.OnLive(rt, 2, 3, 40, 7)
		expect(late.Live).toBe(true)
		expect(late.LiveEpoch).toBe(3)
		expect(late.LiveBSeq).toBe(40)
		expect(late.LiveVSeq).toBe(7)
	end)

	it("REVOKE makes a define not granted, retires its slot, and a later DEFINES grants it again", function()
		local first = Fakes.Define("Combat")
		local admin = Fakes.Define("Admin")
		rt.DefineList = { first, admin }
		Fakes.Entries = {
			{ Define = Fakes.Define("Combat"), _Local = first, NameTag = 11 },
			{ Define = Fakes.Define("Admin"), _Local = admin, NameTag = 22 },
		}
		keyed()
		expect(admin.Slot).toBe(2)
		expect(admin.Acked).toBe(true)
		Client.OnRevoke(rt, { 2, 99 })
		expect(admin.Slot).toBe(nil)
		expect(admin.Acked).toBe(false)
		expect(admin.Live).toBe(false)
		expect(admin._Revoked).toBe(true)
		expect(first.Slot).toBe(1)
		expect(first._Revoked).toBe(nil)
		expect(Fakes.Last("Rpc.Revoked")[1]).toBe(admin)
		-- A name tag of -1 cannot match any define, so the retired slot stays unused.
		expect(cs.Manifest[2].NameTag).toBe(-1)
		expect(cs.Manifest[2].Define).toBe(nil)
		-- A new grant supplies a fresh slot in DEFINES that the client can match and
		-- acknowledge.
		Client.OnDefines(rt, { { _Local = admin } })
		expect(admin.Slot).toBe(3)
		expect(admin.Acked).toBe(true)
		expect(admin._Revoked).toBe(nil)
		local last = cs.Ctrl._Records[#cs.Ctrl._Records]
		expect(last.Acks).toEqual({ { Slot = 3, Status = 0 } })
	end)

	it("QueueAck waits for the CONFIRM frame before the client is keyed", function()
		local ds = Fakes.Define("X")
		ds.Slot = 1
		Client.QueueAck(rt, ds)
		expect(ds.Acked).toBe(false)
		expect(#cs.Ctrl._Records).toBe(0)
	end)

	it("QUARANTINED fires OnQuarantined", function()
		local fired = false
		rt.Signals.Quarantined:Connect(function()
			fired = true
		end)
		Client.OnQuarantined(rt)
		expect(fired).toBe(true)
	end)

	it("WaitReady times out after 30 s by default", function()
		Client.Start(rt)
		local result
		rt.Scheduler.Spawn(function()
			result = table.pack(Client.WaitReady(rt, nil))
		end)
		Fakes.Advance(rt, Caps.ClientWaitReadyTimeout)
		expect(result[1]).toBe(false)
		expect(result[2]).toBe("Timeout")
		expect(Client.State(rt)).toBe("Hello")
	end)

	it("WaitReady answers at once where nothing can wait, and a stopped runtime's Step does nothing", function()
		Client.Start(rt)
		local answer
		-- A sort callback cannot yield across the C call.
		table.sort({ 2, 1 }, function(a, b)
			answer = answer or table.pack(Client.WaitReady(rt, nil))
			return a < b
		end)
		expect({ answer[1], answer[2] }).toEqual({ false, "Timeout" })
		rt.Client = nil
		Client.Stop(rt)
		Client.Step(rt, 0)
		expect(Client.Prestep(rt, 0)).toBe(false)
		expect(#hellos()).toBe(1)
	end)
end)
