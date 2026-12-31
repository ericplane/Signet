--!nonstrict
-- Under load the shield must share server time across players. A failed crypto check
-- must refuse traffic that depends on it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Shield = require(Signet.Gate.Shield)
local Why = require(Signet.Debug.Why)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)

local DEFINE = "IntegrationShield"
local Bundle = Net.Define(DEFINE, {
	Ping = Net.ToServer(t.U8),
	Fast = Net.ToServer(t.U8, { Delivery = "Unreliable" }),
	Costly = Net.ToServer(t.U8, { HandlerCpu = { PerSecond = 0.001, Burst = 0.02 } }),
	Work = Net.Call(t.U8, t.U8),
	Spike = Net.ToServer(t.U8), -- value in milliseconds on the fake CPU clock
	Action = Net.ToServer(t.U8, { RateLimit = "Action" }),
	Stream = Net.ToServer(t.U8, { RateLimit = { PerSecond = 70, Burst = 60 } }),
	Grant = Net.Call(t.U8, t.U8, { Idempotent = true }),
	Trade = Net.ToServer(t.U8),
	Confirm = Net.CallClient(t.U8, t.Bool),
	Late = Net.ToServer(t.U8), -- first listener connects inside Ping
	Notice = Net.ToClient(t.U8),
	Swing = Net.ToServer({ n = t.U8 }),
	Stamp = Net.ToServer({ at = t.Timestamp, n = t.U8 }),
})
local bundleRecord = Internal.BundleRecord(Bundle)
-- Startup rejects explicit rates above the global limit. Define Ping and Spike
-- separately so the server can set a limit below Stream's 70/s.
local LowGlobal = Net.Define("IntegrationShieldLowGlobal", {
	Ping = Net.ToServer(t.U8),
	Spike = Net.ToServer(t.U8),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)
-- Give every simulation the shipped handler budget through Harness.WithHandlerCpu.
local function loopback(bundle, options)
	return track.Loopback(bundle, Harness.WithHandlerCpu(options))
end

local function ofKind(list, kind)
	local out = {}
	for _, v in list do
		if v.Kind == kind then
			table.insert(out, v)
		end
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

-- Seal the supplied records as one R frame with the client's current keys.
local function sealR(sim, player, body: buffer, len: number): buffer
	local client = Harness.Client(sim, player)
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	return Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, body, 0, len)
end

-- A client Ping carries the salted wire ID followed by the U8.
local function pingRecord(sim, player, value: number): (buffer, number)
	local client = Harness.Client(sim, player)
	local id = Ids.Encode(client.Client.IdsC2S, Runtime.Member(client, bundleRecord.ByPath.Ping).GlobalC2S)
	local b = buffer.create(8)
	local c = writeVar(b, 0, id)
	buffer.writeu8(b, c, value)
	return b, c + 1
end

-- Handlers advance this server CPU clock by their simulated cost.
local function fakeCpu(sim)
	local clock = { Now = 0 }
	Harness.Server(sim).Clock.Cpu = function()
		return clock.Now
	end
	return clock
end

describe("fail closed", function()
	it("a server whose crypto self-test failed refuses every handshake (Reject Crypto), never runs unsigned", function()
		local sim = loopback(Bundle, { Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		server.Crypto.SelfTest = table.freeze({ Ok = false, Flags = 128, Field = true })
		local logs = Harness.Logs()
		local failures = {}
		sim.ServerNet.Server.OnHandshakeFailed(function(_, reason, what)
			table.insert(failures, `{reason} {what}`)
		end)
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local rejected, ok, reason
		sim.ClientNet(alice).Client.OnRejected(function(why)
			rejected = why
		end)
		sim.Spawn(function()
			ok, reason = sim.ClientNet(alice).Client.WaitReady(5)
		end)
		Harness.StepUntil(sim, function()
			return rejected ~= nil and ok ~= nil
		end, 300, "Reject")
		logs.Stop()
		expect(rejected).toBe("Crypto")
		expect(ok).toBe(false)
		expect(reason).toBe("Crypto")
		expect(failures).toEqual({ "Crypto Server" })
		expect(server.Profile.Mode).toBe(Internal.Const.Mode.Integrity)
		expect(Harness.Session(sim, alice).Keys).toBe(nil)
		local found = logs.Find("CRYPTO_UNAVAILABLE")
		expect(#found).toBe(1)
		expect(found[1].Level).toBe("Error")
		expect(found[1].Message).toContain('refused (Reject "Crypto")')
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("a server whose X25519 field failed refuses X25519 Hellos and still serves KeyExchange ServerRandom", function()
		local sim = loopback(Bundle, { Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		server.Crypto.SelfTest = table.freeze({ Ok = true, Flags = 4, Field = false })
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local bob = sim.AddPlayer({ LoadDelay = 0.05 })
		sim.ClientNet(bob).Configure({ Client = { KeyExchange = "ServerRandom" } })
		local rejected
		sim.ClientNet(alice).Client.OnRejected(function(why)
			rejected = why
		end)
		Harness.StepUntil(sim, function()
			return rejected ~= nil and Harness.Ready(sim, bob)
		end, 600, "alice refused, bob Ready")
		expect(rejected).toBe("Crypto")
		expect(server.ServerHandshake.Public).toBeNil()
		expect(server.Host.ServerKey(nil)).toBeNil()
		local got
		sim.Server.Ping.On(function(_, v)
			got = v
		end)
		sim.As(bob).Ping.Fire(3)
		sim.Step()
		expect(got).toBe(3)
	end)

	it("an explicit Mode Off server has nothing to sign: a failed self-test refuses nothing", function()
		local sim = loopback(Bundle, { Mode = "Off", Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		-- Mode Off normally loads no crypto and has no self-test to fail.
		expect(server.Crypto).toBeNil()
		-- A server that issues tickets loads crypto even in Mode Off. A failed
		-- self-test must still allow unsigned traffic.
		require(Signet.Core.CryptoLink).Ensure(server)
		server.Crypto.SelfTest = table.freeze({ Ok = false, Flags = 2, Field = true })
		local alice = sim.AddPlayer()
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 300, "Ready")
	end)
end)

describe("suspicion signals", function()
	it("SeqGap: an authenticated R frame that skips sequence numbers is reported Info, and still processed", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local got = {}
		sim.Server.Ping.On(function(_, v)
			table.insert(got, v)
		end)
		local body, len = pingRecord(sim, alice, 5)
		sealR(sim, alice, body, len)
		sim.Inject(alice, "R", sealR(sim, alice, body, len))
		sim.Step()
		expect(got).toEqual({ 5 })
		local reports = ofKind(sim.Violations(alice), "SeqGap")
		expect(#reports).toBe(1)
		expect(reports[1].Severity).toBe("Info")
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
		expect(sim.ServerNet.Server.StatsFor(alice).Strikes.SeqGap).toBe(nil)
		expect(sim.Stats().Security.Signals.SeqGap).toBe(1)
		-- The next honest frames must cause no further report.
		sim.As(alice).Ping.Fire(6)
		sim.Step()
		expect(got).toEqual({ 5, 6 })
		expect(#ofKind(sim.Violations(alice), "SeqGap")).toBe(1)
	end)

	it(
		"SeqGap looks past the frames the server's own overflow dropped (seq8's skip count), quiet while Lossy",
		function()
			local sim = loopback(Bundle)
			local alice = sim.Players[1]
			local got = {}
			sim.Server.Ping.On(function(_, v)
				table.insert(got, v)
			end)
			local session = Harness.Session(sim, alice)
			local ps = Harness.PlayerState(sim, alice)
			local server = Harness.Server(sim)
			ps.LastRehelloAt = server.Clock.Now()
			-- Empty the frame bucket and make the backlog refuse three frames to
			-- simulate overflow.
			local Backlog = require(Signet.Gate.Backlog)
			local bucket = Buckets(ps).RFrames
			local tokens = bucket.Tokens
			bucket.Tokens = 0
			bucket.Last = math.huge
			local push = Backlog.Push
			Backlog.Push = function()
				return false
			end
			local ok, err = pcall(function()
				for i = 1, 3 do
					sim.As(alice).Ping.Fire(i)
					Harness.Frames(sim, 1)
				end
				Harness.Frames(sim, 2)
			end)
			Backlog.Push = push
			bucket.Tokens = tokens
			bucket.Last = server.Clock.Now()
			if not ok then
				error(err, 0)
			end
			expect(sim.Stats().Security.InboundLost).toBe(3)
			-- Check the gap alone. The server lost those three sequence numbers itself.
			session.Lossy = false
			sim.As(alice).Ping.Fire(4)
			sim.Step()
			expect(got).toEqual({ 4 })
			expect(#ofKind(sim.Violations(alice), "SeqGap")).toBe(0)
			-- A frame the client seals but never sends still creates a gap after the
			-- server's own losses.
			local body, len = pingRecord(sim, alice, 5)
			sealR(sim, alice, body, len)
			sim.Inject(alice, "R", sealR(sim, alice, body, len))
			sim.Step()
			expect(got).toEqual({ 4, 5 })
			expect(#ofKind(sim.Violations(alice), "SeqGap")).toBe(1)
			session.Lossy = true
			sealR(sim, alice, body, len)
			sim.Inject(alice, "R", sealR(sim, alice, body, len))
			sim.Step()
			expect(got).toEqual({ 4, 5, 5 })
			expect(#ofKind(sim.Violations(alice), "SeqGap")).toBe(1)
			expect(sim.ServerNet.Server.Score(alice)).toBe(0)
		end
	)

	it("honest traffic at its limits raises no signal", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice = sim.Players[1]
		for _ = 1, 120 do
			sim.As(alice).Ping.Fire(1)
			sim.As(alice).Fast.Fire(1)
			Harness.Frames(sim, 1)
		end
		sim.Step(5)
		expect(#sim.Violations(alice)).toBe(0)
		local signals = sim.Stats().Security.Signals
		expect(signals).toEqual({ RateBypass = 0, SeqGap = 0, HandlerCpu = 0 })
	end)
end)

describe("the server-wide shield", function()
	it(
		"queues inbound work past Server.ShieldCpu and serves the queued players round-robin, dropping nothing",
		function()
			local sim = loopback(Bundle, { Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local got = {}
			sim.Server.Ping.On(function(player, v)
				table.insert(got, { player, v })
			end)
			local logs = Harness.Logs()
			sim.ServerNet.Configure({ Server = { ShieldCpu = 1e-9 } })
			for i = 1, 30 do
				local body, len = pingRecord(sim, alice, i)
				sim.Inject(alice, "R", sealR(sim, alice, body, len))
			end
			sim.As(bob).Ping.Fire(99)
			Harness.Frames(sim, 1)
			-- Each round puts at most one of Alice's 29 queued frames ahead of Bob.
			Harness.StepUntil(sim, function()
				for _, entry in got do
					if entry[1] == bob then
						return true
					end
				end
				return false
			end, 10, "bob served")
			local bobAt = 0
			for index, entry in got do
				if entry[1] == bob then
					bobAt = index
				end
			end
			-- Bob normally comes fourth. A flush that wakes a resting server can serve
			-- one extra frame and put him fifth.
			expect(bobAt <= 5).toBe(true)
			Harness.StepUntil(sim, function()
				return #got == 31
			end, 120, "every frame delivered")
			local mine = {}
			for _, entry in got do
				if entry[1] == alice then
					table.insert(mine, entry[2])
				end
			end
			for i = 1, 30 do
				expect(mine[i]).toBe(i)
			end
			sim.Step()
			local gate = Harness.Server(sim).Gate
			-- An empty round-robin queue must release all player references.
			expect(#gate.Ring).toBe(0)
			expect(next(gate.InRing)).toBe(nil)
			local security = sim.Stats().Security
			expect(security.Shield.Deferred > 0).toBe(true)
			expect(security.InboundLost).toBe(0)
			expect(security.Shield.Engaged).toBe(1)
			expect(#logs.Find("SHIELD_ON")).toBe(1)
			expect(logs.Find("SHIELD_ON")[1].Message).toContain("served in turn")
			expect(#sim.Violations(alice)).toBe(0)
			expect(#sim.Violations(bob)).toBe(0)
			-- Why must report a delay rather than a drop.
			local report = Why.Report(Harness.Server(sim), `{DEFINE}.Ping`)
			expect(report).toContain("(server) shield: engaged")
			expect(report).toContain("none dropped")
			-- Five calm seconds should produce SHIELD_OFF.
			sim.ServerNet.Configure({ Server = { ShieldCpu = 0.008 } })
			sim.Run(6)
			logs.Stop()
			expect(#logs.Find("SHIELD_OFF")).toBe(1)
			expect(logs.Find("SHIELD_OFF")[1].Message).toMatch("[1-9]%d* reliable frames waited")
		end
	)

	it("sheds datagrams while the window is spent (unreliable by contract), never a strike", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local fast = 0
		sim.Server.Fast.On(function()
			fast += 1
		end)
		sim.ServerNet.Configure({ Server = { ShieldCpu = 1e-9 } })
		for i = 1, 20 do
			local body, len = pingRecord(sim, alice, i)
			sim.Inject(alice, "R", sealR(sim, alice, body, len))
		end
		for _ = 1, 10 do
			sim.As(bob).Fast.Fire(1)
			Harness.Frames(sim, 1)
		end
		local security = sim.Stats().Security
		expect(security.Shield.Shed > 0).toBe(true)
		expect(fast < 10).toBe(true)
		expect(#sim.Violations(bob)).toBe(0)
	end)

	it("engages for handshakes queued 5 s (a join flood) and disengages once the queue is empty", function()
		local sim = loopback(Bundle)
		local server = Harness.Server(sim)
		local logs = Harness.Logs()
		for second = 0, 5 do
			Shield.Handshakes(server, 100 + second, 7)
		end
		expect(server.Gate.Shield.Engaged).toBe(true)
		expect(server.Gate.Shield.Reason).toBe("Handshakes")
		Shield.Handshakes(server, 106, 0)
		logs.Stop()
		expect(server.Gate.Shield.Engaged).toBe(false)
		expect(#logs.Find("SHIELD_ON")).toBe(1)
		expect(logs.Find("SHIELD_ON")[1].Message).toContain("join flood")
		expect(#logs.Find("SHIELD_OFF")).toBe(1)
		expect(sim.Stats().Security.Shield.Engaged).toBe(1)
	end)
end)

describe("handler CPU accounting", function()
	it("defers a player whose handlers pass Server.HandlerCpu, reports Info once, then delivers in order", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local clock = fakeCpu(sim)
		local got = {}
		sim.Server.Ping.On(function(player, v)
			table.insert(got, { player, v })
			-- At 30 ms per call the second call exceeds the 50 ms burst.
			clock.Now += 0.03
		end)
		for i = 1, 4 do
			sim.As(alice).Ping.Fire(i)
			sim.As(bob).Ping.Fire(10 + i)
			sim.Step()
		end
		local fromAlice = {}
		for _, entry in got do
			if entry[1] == alice then
				table.insert(fromAlice, entry[2])
			end
		end
		expect(fromAlice).toEqual({ 1, 2 })
		local reports = ofKind(sim.Violations(alice), "HandlerCpu")
		expect(#reports).toBe(1)
		expect(reports[1].Severity).toBe("Info")
		expect(reports[1].Event).toBe(nil) -- player-wide budget
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
		expect(sim.Stats().Security.Signals.HandlerCpu >= 1).toBe(true)
		-- Bob waits only for his own debt. His handlers cost as much as Alice's, so
		-- both players must wait.
		local ps = Harness.PlayerState(sim, alice)
		expect(ps.CpuUntil > Harness.Server(sim).Clock.Now()).toBe(true)
		expect(ps.Inbound.Count > 0).toBe(true)
		local report = Why.Report(Harness.Server(sim), `{DEFINE}.Ping`)
		expect(report).toContain("(server) handler CPU")
		-- Each player needs their own wait time regardless of who last exceeded the
		-- budget.
		for _, player in { alice, bob } do
			local text = Why.Report(Harness.Server(sim), `{DEFINE}.Ping`, player)
			expect(text).toMatch("what they send has waited 0.%d s since they joined and waits 0.%d s more: ")
			expect(text).toContain("handlers ran past Server.HandlerCpu for them")
			expect(text).never.toContain("(server) handler CPU")
			expect(Why.Report(Harness.Server(sim), `{DEFINE}.Notice`, player)).never.toContain("has waited")
		end
		-- A calm player's first debt costs at most 0.5 seconds. The next can reach the
		-- negative burst limit and costs 15 seconds here.
		sim.Run(30)
		fromAlice = {}
		for _, entry in got do
			if entry[1] == alice then
				table.insert(fromAlice, entry[2])
			end
		end
		expect(fromAlice).toEqual({ 1, 2, 3, 4 })
		expect(sim.Stats().Security.InboundLost).toBe(0)
	end)

	it("never holds back another player, and sheds the indebted player's datagrams", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local clock = fakeCpu(sim)
		local got, fast = {}, 0
		sim.Server.Ping.On(function(player, v)
			table.insert(got, { player, v })
			if player == alice then
				clock.Now += 0.06
			end
		end)
		sim.Server.Fast.On(function()
			fast += 1
		end)
		sim.As(alice).Ping.Fire(1)
		sim.Step()
		sim.Run(1)
		-- A second spike within one burst refill can reach the full debt limit of 25
		-- seconds.
		sim.As(alice).Ping.Fire(1)
		sim.Step()
		for i = 1, 5 do
			sim.As(alice).Ping.Fire(1 + i)
			sim.As(alice).Fast.Fire(1)
			sim.As(bob).Ping.Fire(10 + i)
			sim.Step()
		end
		local bobs, alices = 0, 0
		for _, entry in got do
			if entry[1] == bob then
				bobs += 1
			else
				alices += 1
			end
		end
		expect(bobs).toBe(5)
		expect(alices).toBe(2)
		expect(fast).toBe(0)
		expect(#sim.Violations(bob)).toBe(0)
	end)

	it("charges a member with its own HandlerCpu to that budget, not the player's", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local clock = fakeCpu(sim)
		local costly = 0
		sim.Server.Costly.On(function()
			costly += 1
			clock.Now += 0.03 -- exceeds the member's 20 ms burst
		end)
		local ps = Harness.PlayerState(sim, alice)
		local tokens = Buckets(ps).Cpu.Tokens
		sim.As(alice).Costly.Fire(1)
		sim.Step()
		expect(costly).toBe(1)
		expect(Buckets(ps).Cpu.Tokens >= tokens).toBe(true) -- no charge to the player's budget
		local reports = ofKind(sim.Violations(alice), "HandlerCpu")
		expect(#reports).toBe(1)
		expect(reports[1].Event).toBe(`{DEFINE}.Costly`)
		local report = Why.Report(Harness.Server(sim), `{DEFINE}.Costly`)
		expect(report).toContain("HandlerCpu x1")
		local forAlice = Why.Report(Harness.Server(sim), `{DEFINE}.Costly`, alice)
		expect(forAlice).toContain(`handlers ran past {DEFINE}.Costly's HandlerCpu for them`)
		expect(forAlice).never.toContain("HandlerCpu x1")
		expect(Why.Report(Harness.Server(sim), `{DEFINE}.Costly`, bob)).never.toContain("HandlerCpu")
		-- Server.HandlerCpu stays out of debt.
		expect(report).never.toContain("(server) handler CPU")
		-- A calm player's first debt on the member delays subsequent frames by 0.5
		-- seconds.
		sim.As(alice).Ping.Fire(1)
		sim.Step()
		expect(ps.Inbound.Count).toBe(1)
		sim.Run(11)
		expect(ps.Inbound.Count).toBe(0)
	end)

	it("charges a call handler until its first yield only", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		local server = Harness.Server(sim)
		sim.Server.Work.Handle(function(_, v)
			clock.Now += 0.01
			server.Scheduler.Wait(0.1)
			clock.Now += 5
			return v + 1
		end)
		local client = sim.As(alice)
		local result = sim.Await(function()
			return client.Work.Try(4)
		end, 120)
		expect(result).toEqual({ Ok = true, Value = 5 })
		local ps = Harness.PlayerState(sim, alice)
		expect(ps.CpuUntil).toBe(-math.huge)
		-- Only the 10 ms of work counts against the budget. The 5-second wait is free.
		expect(math.abs(Buckets(ps).Cpu.Tokens - (Buckets(ps).Cpu.Cap - 0.01)) < 1e-3).toBe(true)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(0)
	end)

	it("never charges the replying player for the server code its CallClient reply resumes", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local clock = fakeCpu(sim)
		sim.As(alice).Confirm.Handle(function()
			return false
		end)
		local answered = 0
		sim.Server.Trade.On(function()
			-- Bob's request calls Alice and continues after her reply.
			sim.Server.Confirm.Try(alice, 1)
			answered += 1
			clock.Now += 0.03
		end)
		local pings = 0
		sim.Server.Ping.On(function(player)
			if player == alice then
				pings += 1
			end
		end)
		for _ = 1, 3 do
			sim.As(bob).Trade.Fire(1)
			sim.Step(20)
		end
		expect(answered).toBe(3)
		for i = 1, 30 do
			sim.As(alice).Ping.Fire(i)
			sim.Step()
		end
		expect(pings).toBe(30)
		local ps = Harness.PlayerState(sim, alice)
		expect(ps.CpuUntil).toBe(-math.huge)
		expect(Buckets(ps).Cpu.Tokens > Buckets(ps).Cpu.Cap - 1e-3).toBe(true)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(0)
		expect(#ofKind(sim.Violations(bob), "HandlerCpu")).toBe(0)
	end)

	it("never charges the sender for another player's queued events its handler's Connect drains", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local clock = fakeCpu(sim)
		sim.As(bob).Late.Fire(1)
		sim.As(bob).Late.Fire(2)
		sim.Step()
		local late = {}
		sim.Server.Ping.On(function(player)
			if player == alice and #late == 0 then
				clock.Now += 0.01
				sim.Server.Late.On(function(from, v)
					table.insert(late, { from, v })
					-- Two queued events for Bob cost 100 ms inside Alice's frame.
					clock.Now += 0.05
				end)
			end
		end)
		sim.As(alice).Ping.Fire(1)
		sim.Step()
		expect(late).toEqual({ { bob, 1 }, { bob, 2 } })
		local ps = Harness.PlayerState(sim, alice)
		expect(ps.CpuUntil).toBe(-math.huge)
		-- Only Alice's own 10 ms belongs on her account.
		expect(math.abs(Buckets(ps).Cpu.Tokens - (Buckets(ps).Cpu.Cap - 0.01)) < 1e-3).toBe(true)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(0)
	end)

	it("never charges the sender for the server threads its event resumes from Wait", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local clock = fakeCpu(sim)
		local resumed = 0
		sim.Server.Trade.On(function()
			-- Bob's handler waits for Alice to fire Ping and then works for 20 ms.
			sim.Server.Ping.Wait()
			resumed += 1
			clock.Now += 0.02
		end)
		for _ = 1, 5 do
			sim.As(bob).Trade.Fire(1)
		end
		sim.Step(3)
		local pings = 0
		sim.Server.Ping.On(function(player)
			if player == alice then
				pings += 1
			end
		end)
		sim.As(alice).Ping.Fire(1)
		sim.Step(2)
		expect(resumed).toBe(5)
		for i = 2, 10 do
			sim.As(alice).Ping.Fire(i)
			sim.Step()
		end
		expect(pings).toBe(10)
		local ps = Harness.PlayerState(sim, alice)
		expect(ps.CpuUntil).toBe(-math.huge)
		expect(Buckets(ps).Cpu.Tokens > Buckets(ps).Cpu.Cap - 1e-3).toBe(true)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(0)
		expect(#ofKind(sim.Violations(bob), "HandlerCpu")).toBe(0)
	end)

	it("never charges the sender for another player's Ready its handler's Net.Flush fires", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local clock = fakeCpu(sim)
		local readies = {}
		sim.ServerNet.Server.OnReady(function(player)
			table.insert(readies, player)
			clock.Now += 0.05
		end)
		sim.Server.Ping.On(function(player)
			if player == alice then
				clock.Now += 0.01
				Harness.Session(sim, bob).ReadyFired = false
				sim.Server.Notice.Fire(bob, 1)
				sim.ServerNet.Flush()
			end
		end)
		sim.As(alice).Ping.Fire(1)
		sim.Step()
		expect(readies).toEqual({ bob })
		local ps = Harness.PlayerState(sim, alice)
		expect(ps.CpuUntil).toBe(-math.huge)
		expect(math.abs(Buckets(ps).Cpu.Tokens - (Buckets(ps).Cpu.Cap - 0.01)) < 1e-3).toBe(true)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(0)
	end)

	it("never charges a member's own HandlerCpu for another player's Ready its handler's Net.Flush fires", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local clock = fakeCpu(sim)
		local readies = 0
		sim.ServerNet.Server.OnReady(function()
			readies += 1
			clock.Now += 0.05 -- exceeds Costly's 20 ms burst
		end)
		sim.Server.Costly.On(function()
			clock.Now += 0.01
			Harness.Session(sim, bob).ReadyFired = false
			sim.Server.Notice.Fire(bob, 1)
			sim.ServerNet.Flush()
		end)
		sim.As(alice).Costly.Fire(1)
		sim.Step()
		expect(readies).toBe(1)
		local ps = Harness.PlayerState(sim, alice)
		local _, own = next(ps.CpuMember)
		expect(own.Tokens).toBeCloseTo(0.01, 5)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(0)
	end)

	it("applies a live Server.HandlerCpu change to every player's bucket", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		sim.ServerNet.Configure({ Server = { HandlerCpu = { PerSecond = 0.01, Burst = 0.2 } } })
		sim.Step()
		local ps = Harness.PlayerState(sim, alice)
		expect(Buckets(ps).Cpu.Rate).toBe(0.01)
		expect(Buckets(ps).Cpu.Cap).toBe(0.2)
		expect(Buckets(ps).Cpu.Floor).toBe(-0.2)
		local ok, err = pcall(sim.ServerNet.Configure, { Server = { HandlerCpu = { PerSecond = 0 } } })
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("Config.Server.HandlerCpu.PerSecond must be CPU seconds per second in (0, 1]")
		local bad = pcall(Net.Define, "IntegrationShieldBad", {
			Snap = Net.ToClient(t.U8, { HandlerCpu = { PerSecond = 0.01 } }),
		})
		expect(bad).toBe(false)
	end)
end)

describe("handler CPU accounting inside RUN records", function()
	-- Skip seq8 to compare the first three payload bytes of the client's R frame with
	-- the expected RUN header.
	local function head(frame: buffer): string
		local out = {}
		for i = 1, 3 do
			table.insert(out, string.format("%02x", buffer.readu8(frame, i)))
		end
		return table.concat(out, " ")
	end
	local function runOf(sim, player, path: string): string
		local client = Harness.Client(sim, player)
		local id = Ids.Encode(client.Client.IdsC2S, Runtime.Member(client, bundleRecord.ByPath[path]).GlobalC2S)
		expect(id < 128).toBe(true)
		return string.format("00 13 %02x", id)
	end

	it("charges a RUN's elements to the player, and a member's own HandlerCpu per element", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		local spikes, costly = 0, 0
		sim.Server.Spike.On(function(_, ms)
			spikes += 1
			clock.Now += ms / 1000
		end)
		sim.Server.Costly.On(function()
			costly += 1
			clock.Now += 0.005
		end)
		local ps = Harness.PlayerState(sim, alice)
		local up = Harness.CaptureC2S(sim, alice, "R")
		for _ = 1, 6 do
			-- Six elements at 5 ms each use 30 ms of the player's 50 ms burst.
			sim.As(alice).Spike.Fire(5)
		end
		sim.Step()
		expect(spikes).toBe(6)
		expect(head(up[#up])).toBe(runOf(sim, alice, "Spike"))
		expect(math.abs(Buckets(ps).Cpu.Tokens - (Buckets(ps).Cpu.Cap - 0.03)) < 1e-3).toBe(true)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(0)
		-- Five elements at 5 ms each exhaust the member's own 20 ms burst.
		local tokens = Buckets(ps).Cpu.Tokens
		for _ = 1, 5 do
			sim.As(alice).Costly.Fire(1)
		end
		sim.Step()
		expect(costly).toBe(5)
		expect(head(up[#up])).toBe(runOf(sim, alice, "Costly"))
		expect(Buckets(ps).Cpu.Tokens >= tokens - 1e-9).toBe(true) -- player budget untouched
		local reports = ofKind(sim.Violations(alice), "HandlerCpu")
		expect(#reports).toBe(1)
		expect(reports[1].Event).toBe(`{DEFINE}.Costly`)
		expect(ps.CpuUntil > Harness.Server(sim).Clock.Now()).toBe(true)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)
end)

describe("held frames lose nothing", function()
	local spikes = 0
	local function spikeOn(sim, clock)
		spikes = 0
		sim.Server.Spike.On(function(_, ms)
			spikes += 1
			clock.Now += ms / 1000
		end)
	end

	local function spike(sim, player, ms)
		local before = spikes
		sim.As(player).Spike.Fire(ms)
		Harness.StepUntil(sim, function()
			return spikes > before
		end, 60, "the spike ran")
		Harness.Frames(sim, 1) -- gate charges after dispatch
	end

	-- A second spike within one burst refill lets a calm player reach the full debt
	-- limit of 25 seconds at default rates.
	local function holdLong(sim, player)
		spike(sim, player, 100)
		sim.Run(1)
		spike(sim, player, 100)
		local ps = Harness.PlayerState(sim, player)
		expect(ps.CpuUntil - Harness.Server(sim).Clock.Now() > 20).toBe(true)
	end

	it("warns once (HANDLER_CPU) when a hold passes the forgiven spike, naming the budget and the fix", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		spikeOn(sim, clock)
		local logs = Harness.Logs()
		spike(sim, alice, 100)
		expect(#logs.Find("HANDLER_CPU")).toBe(0)
		sim.Run(1)
		spike(sim, alice, 100)
		local found = logs.Find("HANDLER_CPU")
		expect(#found).toBe(1)
		expect(found[1].Level).toBe("Warn")
		expect(found[1].Player).toBe(alice)
		expect(found[1].Event).toBe(nil)
		expect(found[1].Message).toContain("ran past Server.HandlerCpu (2 ms/s, burst 50 ms): its frames wait 25.0 s")
		expect(found[1].Message).toContain(
			"Net.Debug.Why and Net.Server.OnViolation (HandlerCpu, Info) show every hold"
		)
		expect(found[1].Message).toContain("give a costly member its own HandlerCpu")
		sim.Run(30)
		-- Five seconds after the hold ends, another spike costs 25 seconds.
		spike(sim, alice, 100)
		local ps = Harness.PlayerState(sim, alice)
		expect(ps.CpuUntil - Harness.Server(sim).Clock.Now() > 20).toBe(true)
		expect(#logs.Find("HANDLER_CPU")).toBe(1) -- once per budget and server
		logs.Stop()
	end)

	it("holds a calm player's single handler spike at most 0.5 s, and its stream loses nothing", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		spikeOn(sim, clock)
		local logs = Harness.Logs()
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		spike(sim, alice, 100) -- 100 ms against a 50 ms burst
		local ps = Harness.PlayerState(sim, alice)
		local wait = ps.CpuUntil - Harness.Server(sim).Clock.Now()
		expect(wait > 0).toBe(true)
		expect(wait <= 0.5 + 1e-9).toBe(true)
		-- At 30 frames per second the 600-frame backlog fills in 20 seconds. A
		-- 25-second hold would exceed that capacity at this rate.
		for _ = 1, 600 do
			sim.As(alice).Ping.Fire(1)
			Harness.Frames(sim, 2)
		end
		sim.Run(2)
		expect(got).toBe(600)
		local security = sim.Stats().Security
		expect(security.InboundLost).toBe(0)
		expect(security.Signals.RateBypass).toBe(0)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(1)
		-- A single forgiven spike keeps the stream waiting less than 1 second.
		expect(#logs.Find("HANDLER_CPU")).toBe(0)
		logs.Stop()
	end)

	-- Each small overrun holds the player for less than 0.5 seconds, below the warning
	-- threshold for one hold. Together the holds can keep the oldest frame waiting for
	-- seconds.
	local function chain(sim, players, member: string, frames: number)
		for _ = 1, frames do
			for _, player in players do
				sim.As(player)[member].Fire(1)
			end
			sim.Step()
		end
	end

	it("warns once (HANDLER_CPU) when a chain of short holds keeps a player's frames waiting 1 s", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local clock = fakeCpu(sim)
		sim.Server.Ping.On(function()
			-- One call per frame costs 30 ms/s against 2 ms/s. Each debt lasts 0.25
			-- seconds.
			clock.Now += 0.0005
		end)
		local logs = Harness.Logs()
		local server = Harness.Server(sim)
		local ps = Harness.PlayerState(sim, alice)
		local longest, steps = 0, 0
		-- Holds begin to run together once the 50 ms burst runs out.
		while #logs.Find("HANDLER_CPU") == 0 and steps < 600 do
			chain(sim, { alice }, "Ping", 1)
			steps += 1
			longest = math.max(longest, ps.CpuUntil - server.Clock.Now())
		end
		expect(longest > 0).toBe(true)
		-- No single hold reaches the warning threshold.
		expect(longest <= 0.5).toBe(true)
		local found = logs.Find("HANDLER_CPU")
		expect(#found).toBe(1)
		expect(found[1].Level).toBe("Warn")
		expect(found[1].Player).toBe(alice)
		expect(found[1].Event).toBe(nil) -- player-wide budget
		expect(found[1].Message).toContain(
			"ran past Server.HandlerCpu (2 ms/s, burst 50 ms): a chain of short holds has kept its oldest frame waiting 1.0 s ("
		)
		expect(found[1].Message).toContain("frames queued) (delayed, not dropped")
		expect(found[1].Message).toContain("raise Server.HandlerCpu")
		-- Keep the chain going for 5 seconds and add a second player. The server must
		-- still log only once for this budget.
		chain(sim, { alice, bob }, "Ping", 300)
		expect(#logs.Find("HANDLER_CPU")).toBe(1)
		expect(Harness.PlayerState(sim, bob).Inbound.Count > 0).toBe(true)
		expect(sim.Stats().Security.InboundLost).toBe(0)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
		logs.Stop()
	end)

	it("names a member's own HandlerCpu when its chain holds the player, once for that budget", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		sim.Server.Costly.On(function()
			-- One call per frame costs 18 ms/s against the member's 1 ms/s. Each debt
			-- lasts 0.3 seconds.
			clock.Now += 0.0003
		end)
		local logs = Harness.Logs()
		chain(sim, { alice }, "Costly", 180)
		local found = logs.Find("HANDLER_CPU")
		expect(#found).toBe(1)
		expect(found[1].Event).toBe(`{DEFINE}.Costly`)
		expect(found[1].Message).toContain(
			`ran past {DEFINE}.Costly's HandlerCpu (1 ms/s, burst 20 ms): a chain of short holds has kept its oldest frame waiting`
		)
		chain(sim, { alice }, "Costly", 120)
		expect(#logs.Find("HANDLER_CPU")).toBe(1)
		logs.Stop()
	end)

	-- Time spent waiting behind the shield must not count toward CPU-held seconds.
	it("stays silent for a calm player's single forgiven spike while the shield holds its backlog", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local clock = fakeCpu(sim)
		local server = Harness.Server(sim)
		local ps = Harness.PlayerState(sim, alice)
		local pings = 0
		sim.Server.Ping.On(function(player)
			-- At 60 microseconds per second each player stays below 2 ms/s, but one
			-- call exceeds the shield's 1 ns window.
			clock.Now += 1e-6
			if player == alice then
				pings += 1
				if pings == 70 then
					-- A 60 ms spike exceeds the 50 ms burst and creates a calm player's
					-- first debt.
					clock.Now += 0.06
				end
			end
		end)
		local logs = Harness.Logs()
		-- Allow one frame per Heartbeat across all players.
		sim.ServerNet.Configure({ Server = { ShieldCpu = 1e-9 } })
		local holds, wasHeld, longest, waited = 0, false, 0, 0
		for _ = 1, 400 do
			sim.As(alice).Ping.Fire(1)
			sim.As(bob).Ping.Fire(2)
			Harness.Frames(sim, 1)
			local now = server.Clock.Now()
			local held = ps.CpuUntil > now
			if held then
				if not wasHeld then
					holds += 1
				end
				longest = math.max(longest, ps.CpuUntil - now)
				local q = ps.Inbound
				if q.Count > 0 then
					waited = math.max(waited, now - q.Entries[q.Head].At)
				end
			end
			wasHeld = held
		end
		expect(pings >= 70).toBe(true)
		expect(holds).toBe(1)
		expect(longest > 0 and longest <= 0.5 + 1e-9).toBe(true)
		-- The shield keeps the oldest frame waiting for at least 1 second.
		expect(waited >= 1).toBe(true)
		sim.ServerNet.Configure({ Server = { ShieldCpu = 0.008 } })
		sim.Run(3)
		expect(#logs.Find("HANDLER_CPU")).toBe(0)
		expect(ps.Inbound.Count).toBe(0)
		expect(sim.Stats().Security.InboundLost).toBe(0)
		logs.Stop()
	end)

	it("warns once (HANDLER_CPU) when a chain of short holds sheds a player's datagrams for 1 s", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		local server = Harness.Server(sim)
		local ps = Harness.PlayerState(sim, alice)
		local got = 0
		sim.Server.Fast.On(function()
			got += 1
			-- One call per frame costs 30 ms/s against 2 ms/s. Each debt lasts 0.25
			-- seconds.
			clock.Now += 0.0005
		end)
		local logs = Harness.Logs()
		local longest, steps = 0, 0
		-- Holds begin to run together once the 50 ms burst runs out.
		while #logs.Find("HANDLER_CPU") == 0 and steps < 600 do
			chain(sim, { alice }, "Fast", 1)
			steps += 1
			longest = math.max(longest, ps.CpuUntil - server.Clock.Now())
		end
		expect(longest > 0 and longest <= 0.5).toBe(true)
		expect(got < steps).toBe(true) -- datagrams dropped during holds
		local found = logs.Find("HANDLER_CPU")
		expect(#found).toBe(1)
		expect(found[1].Level).toBe("Warn")
		expect(found[1].Player).toBe(alice)
		expect(found[1].Event).toBe(nil)
		expect(found[1].Message).toContain(
			"ran past Server.HandlerCpu (2 ms/s, burst 50 ms): a chain of short holds has shed its datagrams for 1.0 s (dropped: unreliable"
		)
		-- Continuing the chain must leave just one log entry per budget and server.
		chain(sim, { alice }, "Fast", 300)
		expect(#logs.Find("HANDLER_CPU")).toBe(1)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
		logs.Stop()
	end)

	it("counts holds more than 0.5 s apart as separate chains: short holds with gaps never log", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		spikeOn(sim, clock)
		local server = Harness.Server(sim)
		local ps = Harness.PlayerState(sim, alice)
		local got, pings = 0, 0
		sim.Server.Fast.On(function()
			got += 1
		end)
		sim.Server.Ping.On(function()
			pings += 1
		end)
		local logs = Harness.Logs()
		-- The spike drains a calm player's burst and starts a 0.5-second hold.
		spike(sim, alice, 60)
		local holds, wasHeld, longest, endedAt, pending = 1, true, 0, ps.CpuUntil, false
		for _ = 1, 360 do -- one datagram per frame for 6 seconds
			local now = server.Clock.Now()
			if not pending and ps.CpuUntil <= now and now - endedAt >= 0.6 then
				-- A 0.6-second refill restores 1.2 ms. Paying 2 ms leaves 0.8 ms of
				-- debt and a 0.4-second hold.
				sim.As(alice).Spike.Fire(2)
				pending = true
			end
			sim.As(alice).Ping.Fire(1)
			chain(sim, { alice }, "Fast", 1)
			now = server.Clock.Now()
			local held = ps.CpuUntil > now
			if held then
				if not wasHeld then
					holds += 1
					pending = false
				end
				longest = math.max(longest, ps.CpuUntil - now)
				endedAt = ps.CpuUntil
			end
			wasHeld = held
		end
		expect(holds >= 5).toBe(true)
		expect(longest <= 0.5 + 1e-9).toBe(true)
		-- The holds total at least 2 seconds but each starts a separate chain.
		expect(Shield.Held(ps, server.Clock.Now()) >= 2).toBe(true)
		expect(got < 360).toBe(true)
		sim.Run(1)
		expect(pings).toBe(360)
		expect(#logs.Find("HANDLER_CPU")).toBe(0)
		logs.Stop()
	end)

	it("counts only a frame's own held time: a chain whose frames start to queue logs once one was held 1 s", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		spikeOn(sim, clock)
		local server = Harness.Server(sim)
		local ps = Harness.PlayerState(sim, alice)
		sim.Server.Ping.On(function()
			-- Four calls per second at 0.55 ms cost 2.2 ms/s against 2 ms/s. Each hold
			-- lasts under 0.5 seconds.
			clock.Now += 0.00055
		end)
		local logs = Harness.Logs()
		-- The spike drains a calm player's burst and starts a 0.5-second hold.
		spike(sim, alice, 60)
		-- Lengthening adjacent holds must count as continuous CPU debt.
		local longest, frames, queued, headWait = 0, 0, false, 0
		while #logs.Find("HANDLER_CPU") == 0 and frames < 3600 do
			if frames % 15 == 0 then
				sim.As(alice).Ping.Fire(1)
			end
			Harness.Frames(sim, 1)
			frames += 1
			local now = server.Clock.Now()
			longest = math.max(longest, ps.CpuUntil - now)
			local q = ps.Inbound
			if q.Count > 0 then
				queued = true
				headWait = now - q.Entries[q.Head].At
			end
		end
		expect(queued).toBe(true)
		expect(longest > 0 and longest <= 0.5).toBe(true)
		local found = logs.Find("HANDLER_CPU")
		expect(#found).toBe(1)
		expect(found[1].Message).toContain("a chain of short holds has kept its oldest frame waiting 1.0 s (")
		-- The oldest frame itself must wait 1 second even if the chain starts before
		-- frames begin to queue.
		expect(headWait >= 1).toBe(true)
		logs.Stop()
	end)

	it("forgives a debt under a nanosecond of CPU at the instant a hold ends: no new hold, no signal", function()
		-- Floating-point refill can fall just short of the debt. The next frame must
		-- not start another hold.
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local ps = Harness.PlayerState(sim, alice)
		local b = Buckets(ps).Cpu
		local signals = sim.Stats().Security.Signals.HandlerCpu
		local now = server.Clock.Now()
		local residue = (0.7 - 0.2) * 0.002 - 0.001
		expect(residue < 0 and residue > -1e-18).toBe(true)
		ps.CpuUntil = now
		b.Tokens = residue
		Shield.Debt(server, ps, b, nil, now)
		expect(b.Tokens).toBe(0)
		expect(ps.CpuUntil).toBe(now)
		Harness.Frames(sim, 1)
		expect(sim.Stats().Security.Signals.HandlerCpu).toBe(signals)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(0)
		-- A microsecond of CPU debt still triggers a hold.
		now = server.Clock.Now()
		ps.CpuUntil = now
		b.Tokens = -1e-6
		Shield.Debt(server, ps, b, nil, now)
		expect(ps.CpuUntil).toBeCloseTo(now + 1e-6 / b.Rate, 12)
		-- More debt extends the current hold, so the player still gets just one report.
		b.Tokens = -2e-6
		Shield.Debt(server, ps, b, nil, now)
		expect(ps.CpuUntil).toBeCloseTo(now + 2e-6 / b.Rate, 12)
		expect(server.Gate.Shield.CpuUser).toBe(ps.UserId)
		Harness.Frames(sim, 1)
		expect(sim.Stats().Security.Signals.HandlerCpu).toBe(signals + 1)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(1)
	end)

	it(
		"judges records released from a CPU hold at their arrival: none dropped at the rate limit, no RateBypass",
		function()
			local sim = loopback(Bundle)
			local alice = sim.Players[1]
			local clock = fakeCpu(sim)
			spikeOn(sim, clock)
			local got = {}
			sim.Server.Action.On(function(_, v)
				table.insert(got, v)
			end)
			holdLong(sim, alice)
			-- For 26 seconds send 8 per second against Action's rate of 10 per second
			-- and burst of 20.
			for i = 1, 208 do
				sim.As(alice).Action.Fire(i % 256)
				sim.Run(0.125)
			end
			sim.Run(2)
			expect(#got).toBe(208)
			for i = 1, 208 do
				expect(got[i]).toBe(i % 256)
			end
			local stats = sim.Stats()
			expect(stats.Definitions[`{DEFINE}.Action`].Dropped.Rate).toBe(0)
			expect(stats.Security.InboundLost).toBe(0)
			expect(#ofKind(sim.Violations(alice), "RateBypass")).toBe(0)
		end
	)

	it("judges records released from a CPU hold by their guards at arrival: a cooldown passes them", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		spikeOn(sim, clock)
		local got = {}
		local seen = {}
		sim.Server.Swing.Guard(function(_, _data, context)
			table.insert(seen, context.Now)
			return true
		end)
		sim.Server.Swing.Guard(Guards.Cooldown(0.5))
		sim.Server.Swing.On(function(_, data)
			table.insert(got, data.n)
		end)
		holdLong(sim, alice)
		for i = 1, 5 do
			sim.As(alice).Swing.Fire({ n = i })
			sim.Run(1)
		end
		sim.Run(30)
		expect(got).toEqual({ 1, 2, 3, 4, 5 })
		for i = 2, 5 do
			expect(math.abs(seen[i] - seen[i - 1] - 1) < 0.1).toBe(true) -- 1 second apart as sent
		end
		expect(sim.Stats().Definitions[`{DEFINE}.Swing`].Dropped.Guard).toBe(0)
		expect(#ofKind(sim.Violations(alice), "Guard")).toBe(0)
	end)

	it("decodes a held frame's t.Timestamp around its arrival, not the drain", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		spikeOn(sim, clock)
		local got = {}
		sim.Server.Stamp.On(function(_, data)
			got[data.n] = data.at
		end)
		holdLong(sim, alice)
		local sent = {}
		for i = 1, 5 do
			sent[i] = sim.ClientNet(alice).Now()
			sim.As(alice).Stamp.Fire({ at = sent[i], n = i })
			sim.Run(1)
		end
		sim.Run(30)
		for i = 1, 5 do
			expect(got[i]).never.toBe(nil)
			expect(math.abs(got[i] - sent[i]) < 0.05).toBe(true)
		end
	end)

	it("judges the player's global events budget at arrival too: a released backlog drains at once", function()
		local sim = loopback(LowGlobal, {
			Config = { Server = { Limits = { EventsPerSecond = 20, EventsBurst = 20 } } },
		})
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		spikeOn(sim, clock)
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		holdLong(sim, alice)
		local fired = 0
		-- Send 15 per second for 26.7 seconds, mostly during the hold. The limit is 20
		-- per second.
		for _ = 1, 400 do
			sim.As(alice).Ping.Fire(1)
			fired += 1
			sim.Run(1 / 15)
		end
		expect(Harness.PlayerState(sim, alice).CpuUntil < Harness.Server(sim).Clock.Now()).toBe(true)
		-- Charging at drain time would limit delivery to 22 per second after the burst.
		-- Two seconds would be too short to clear the queue.
		sim.Run(2)
		expect(got).toBe(fired)
		expect(sim.Stats().Definitions["IntegrationShieldLowGlobal.Ping"].Dropped.Rate).toBe(0)
		expect(#ofKind(sim.Violations(alice), "RateBypass")).toBe(0)
	end)

	it("judges records released by the shield at their arrival when other players' load held them", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local got = { [alice] = 0, [bob] = 0 }
		sim.Server.Stream.On(function(player)
			got[player] += 1
		end)
		sim.ServerNet.Configure({ Server = { ShieldCpu = 1e-9 } })
		-- Both players send 60 per second for 8 seconds but share one frame of service
		-- per Heartbeat.
		for _ = 1, 480 do
			sim.As(alice).Stream.Fire(1)
			sim.As(bob).Stream.Fire(2)
			Harness.Frames(sim, 1)
		end
		local ps = Harness.PlayerState(sim, alice)
		expect(ps.Inbound.Count > 150).toBe(true)
		sim.ServerNet.Configure({ Server = { ShieldCpu = 0.008 } })
		sim.Run(3)
		expect(got[alice]).toBe(480)
		expect(got[bob]).toBe(480)
		local stats = sim.Stats()
		expect(stats.Definitions[`{DEFINE}.Stream`].Dropped.Rate).toBe(0)
		expect(stats.Security.InboundLost).toBe(0)
		expect(#sim.Violations(alice)).toBe(0)
		expect(#sim.Violations(bob)).toBe(0)
	end)

	it("settles the CPU refill on every charge: idle time at capacity is not counted twice", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		spikeOn(sim, clock)
		sim.Run(30)
		spike(sim, alice, 49) -- 1 ms left of the 50 ms burst
		local ps = Harness.PlayerState(sim, alice)
		expect(ps.CpuUntil).toBe(-math.huge)
		spike(sim, alice, 49) -- 98 ms in two frames exceeds the burst
		expect(ps.CpuUntil > Harness.Server(sim).Clock.Now()).toBe(true)
		expect(#ofKind(sim.Violations(alice), "HandlerCpu")).toBe(1)
	end)

	it("answers Busy, without running its handler, a call that waited in the backlog past its Timeout", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		spikeOn(sim, clock)
		local ran = {}
		sim.Server.Work.Handle(function(_, v)
			table.insert(ran, v)
			return v + 1
		end)
		holdLong(sim, alice)
		local client = sim.As(alice)
		local result = sim.Await(function()
			return client.Work.Try(4)
		end, 60 * 20)
		expect(result).toEqual({ Ok = false, Error = "Timeout" })
		-- The call is 25 seconds old when the hold ends.
		sim.Run(20)
		expect(ran).toEqual({})
		expect(sim.Stats().Definitions[`{DEFINE}.Work`].Dropped.Shed).toBe(1)
		local report = Why.Report(Harness.Server(sim), `{DEFINE}.Work`)
		expect(report).toContain("past its Timeout")
		-- After one full burst refill without a hold, a spike costs only 0.5 seconds. A
		-- call delayed that long still runs.
		sim.Run(26)
		spike(sim, alice, 100)
		expect(Harness.PlayerState(sim, alice).CpuUntil > Harness.Server(sim).Clock.Now()).toBe(true)
		local again = sim.Await(function()
			return client.Work.Try(5)
		end, 60 * 20)
		expect(again).toEqual({ Ok = true, Value = 6 })
		expect(ran).toEqual({ 5 })
	end)

	it("answers a stale idempotent retry with the stored result of its finished original, never Busy", function()
		local sim = loopback(Bundle)
		local alice = sim.Players[1]
		local clock = fakeCpu(sim)
		spikeOn(sim, clock)
		local runs = 0
		sim.Server.Grant.Handle(function(_, v)
			runs += 1
			return v + 10
		end)
		local client = sim.As(alice)
		local first = sim.Await(function()
			return client.Grant.Try(1, { Key = "order-1" })
		end)
		expect(first).toEqual({ Ok = true, Value = 11 })
		holdLong(sim, alice)
		local retry = sim.Await(function()
			return client.Grant.Try(1, { Key = "order-1" })
		end, 60 * 20)
		expect(retry).toEqual({ Ok = false, Error = "Timeout" })
		local fresh = sim.Await(function()
			return client.Grant.Try(2, { Key = "order-2" })
		end, 60 * 30)
		expect(fresh).toEqual({ Ok = false, Error = "Timeout" })
		sim.Run(20) -- both calls stale when the hold ends
		expect(runs).toBe(1)
		local dropped = sim.Stats().Definitions[`{DEFINE}.Grant`].Dropped
		expect(dropped.Shed).toBe(1)
	end)

	it("releases a departed player's state from the round-robin ring when its queue empties without a drain", function()
		local sim = loopback(Bundle, { Players = 2 })
		local alice = sim.Players[1]
		sim.Step(3)
		local server = Harness.Server(sim)
		local ps = Harness.PlayerState(sim, alice)
		local Backlog = require(Signet.Gate.Backlog)
		Backlog.Push(server, ps, Harness.Session(sim, alice), buffer.create(40), {}, 0, server.Clock.Now())
		Backlog.Clear(server, ps)
		sim.Step(5)
		sim.RemovePlayer(alice)
		sim.Step(5)
		expect(#server.Gate.Ring).toBe(0)
		expect(server.Gate.InRing[ps]).toBe(nil)
	end)
end)
