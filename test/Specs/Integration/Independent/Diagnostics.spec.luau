--!nonstrict
-- Checks public diagnostics against traffic observed by three players.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Kit = require(script.Parent.Kit)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Kit.Net
local t = Net.T

local Diag = Net.Define("Diag", {
	Hit = Net.ToServer({ damage = t.U16 }, { RateLimit = "Action" }),
	Level = Net.ToServer(t.Int(1, 10), { OnInvalid = "Drop" }),
	Twitch = Net.ToServer(t.U8, { Delivery = "Unreliable" }),
	Note = Net.ToClient(t.String(32)),
	Poll = Net.ToServer(t.U16),
	Echo = Net.Call(t.U8, t.U8),
})

local track = Kit.Tracker()
afterEach(track.Cleanup)

local N = "number"
local DROPPED = {
	Rate = N,
	Invalid = N,
	Guard = N,
	Shed = N,
	Late = N,
	InstanceMissing = N,
	InstanceGone = N,
	RefMismatch = N,
	EnumSkew = N,
	PreListener = N,
	Iter = N,
	Held = N,
	HoldExpired = N,
	Suspended = N,
	Startup = N,
}
local RPC = { Ok = N, Err = N, Timeout = N, Busy = N, Rejected = N, NoHandler = N, Disconnected = N }
local DEFINITION = { Sent = N, Received = N, BytesOut = N, BytesIn = N, Dropped = DROPPED, Rpc = RPC }
local LANE = { FramesIn = N, FramesOut = N, BytesIn = N, BytesOut = N }
local PER_LANE = { H = N, R = N, B = N, U = N, V = N }
local NET_STATS = {
	Realm = "string",
	Definitions = {},
	Frames = { FlushP50 = N, FlushP95 = N, FlushP99 = N, DecodeP50 = N, DecodeP95 = N, GcP99 = N },
	Security = {
		FramesIn = N,
		GateDrops = PER_LANE,
		InboundDeferred = N,
		InboundLost = N,
		Replays = N,
		MacFailures = PER_LANE,
		DecodeFailures = { Structural = N, Budget = N, Value = N, Race = N, Policy = N },
		Quarantines = N,
		X25519Ops = N,
		HelloShed = N,
		HelloCooldown = N,
		HelloTimeouts = N,
		HelloLate = N,
		ConfirmTimeouts = N,
		WelcomeResent = N,
		StartupOverflow = N,
		HoldOverflow = N,
		HoldExpired = N,
		PreReadyDrops = N,
		StaleEpoch = N,
		RehandshakeDropped = N,
		RpcBusy = N,
		RpcTimeouts = N,
		RpcRejected = N,
		LowShed = N,
		DgramShed = N,
		BcastShed = N,
		FragAbandoned = N,
		MemoryCeilingHits = N,
		CryptoSelfTestFailed = N,
		MacKernelSwitch = N,
		DecoyKeys = N,
		Decoys = N,
	},
	Lanes = { H = LANE, R = LANE, B = LANE, U = LANE, V = LANE },
}
local PLAYER_STATS = {
	BytesInPerSecond = N,
	BytesOutPerSecond = N,
	Score = N,
	Strikes = {},
	Quarantined = "boolean",
	Queues = { Startup = N, Hold = N, PreListener = N, Iter = N, BacklogBytes = N, InboundBacklog = N },
	MemoryBytes = N,
	RpcInFlight = N,
	Zombies = N,
	SuspendedListeners = N,
	Rekeys = N,
	InboundLost = N,
	StartupDroppedByDefinition = {},
}

describe("Net.Stats and StatsFor", function()
	for _, mode in Kit.Modes do
		it(`have the documented shape and count real traffic exactly (Mode {mode})`, function()
			local sim = track.Loopback(Diag, { Mode = mode, Players = 3, Conditions = Kit.Realistic })
			local alice, bob = sim.Players[1], sim.Players[2]
			local hits, notes = 0, 0
			sim.Server.Hit.On(function()
				hits += 1
			end)
			sim.Server.Echo.Handle(function(_player, n)
				return n + 1
			end)
			sim.As(bob).Note.On(function()
				notes += 1
			end)
			for i = 1, 12 do
				sim.As(alice).Hit.Fire({ damage = i })
				sim.Server.Note.Fire(bob, `note {i}`)
				sim.Run(0.15)
			end
			local echoed
			sim.Spawn(function()
				echoed = sim.As(alice).Echo.Try(4)
			end)
			Kit.Until(sim, function()
				return echoed ~= nil and hits == 12 and notes == 12
			end, 5, "traffic settled")
			expect(echoed).toEqual({ Ok = true, Value = 5 })

			local server = sim.ServerNet.Stats()
			expect(Kit.ShapeProblems(server, NET_STATS, "Stats()")).toEqual({})
			expect(server.Realm).toBe("Server")
			for path in { ["Diag.Hit"] = true, ["Diag.Note"] = true, ["Diag.Echo"] = true, ["Diag.Poll"] = true } do
				expect(Kit.ShapeProblems(server.Definitions[path], DEFINITION, path)).toEqual({})
			end
			expect(server.Definitions["Diag.Hit"].Received).toBe(12)
			expect(server.Definitions["Diag.Hit"].BytesIn > 0).toBe(true)
			expect(server.Definitions["Diag.Note"].Sent).toBe(12)
			expect(server.Definitions["Diag.Echo"].Rpc.Ok).toBe(1)
			expect(server.Lanes.R.FramesIn > 0).toBe(true)
			expect(server.Lanes.R.BytesOut > 0).toBe(true)
			expect(server.Security.FramesIn > 0).toBe(true)
			expect(server.Security.MacFailures.R).toBe(0)
			expect(server.Security.Replays).toBe(0)
			expect(server.Security.X25519Ops >= if mode == "Off" then 0 else 3).toBe(true)

			local client = sim.ClientNet(bob).Stats()
			expect(Kit.ShapeProblems(client, NET_STATS, "client Stats()")).toEqual({})
			expect(client.Realm).toBe("Client")
			expect(client.Definitions["Diag.Note"].Received).toBe(12)
			local aliceStats = sim.ClientNet(alice).Stats()
			expect(aliceStats.Definitions["Diag.Hit"].Sent).toBe(12)
			expect(aliceStats.Definitions["Diag.Echo"].Rpc.Ok).toBe(1)

			for _, player in sim.Players do
				local stats = sim.ServerNet.Server.StatsFor(player)
				expect(Kit.ShapeProblems(stats, PLAYER_STATS, `StatsFor({player.Name})`)).toEqual({})
				expect(stats.Score).toBe(0)
				expect(stats.Quarantined).toBe(false)
				expect(next(stats.Strikes)).toBeNil()
				expect(stats.Queues.Startup).toBe(0)
				expect(stats.Queues.BacklogBytes).toBe(0)
				expect(stats.RpcInFlight).toBe(0)
				expect(stats.Rekeys).toBe(0)
			end
			expect(sim.ServerNet.Server.StatsFor(alice).BytesInPerSecond > 0).toBe(true)
		end)
	end
end)

describe("Net.Debug.Why after deliberate drops", function()
	it("explains client-side drops: the local rate limit, unreliable before Ready, an invalid value", function()
		local sim = track.Loopback(Diag, { Mode = "Integrity", Players = 2, Manual = true, Conditions = Kit.Realistic })
		local alice = sim.Players[1]
		local client = sim.As(alice)
		client.Twitch.Fire(1) -- unreliable before the handshake: dropped, never queued
		Kit.Until(sim, function()
			return sim.ClientNet(alice).Client.IsReady() and sim.ServerNet.Server.IsReady(alice)
		end, 5, "alice ready")
		local hits = 0
		sim.Server.Hit.On(function()
			hits += 1
		end)
		for i = 1, 30 do -- Action is 10/s, burst 20: ten of these are refused locally
			client.Hit.Fire({ damage = i })
		end
		client.Level.Fire(11)
		sim.Run(Kit.RoundTrip * 2)
		expect(hits).toBe(20)

		local rt = sim._ClientRuntime(alice)
		local hitReport = Kit.WhyReport(rt, "Diag.Hit")
		expect(hitReport).toContain("RateLocal x10")
		expect(hitReport).toContain("fired faster than its RateLimit (10/s, burst 20)")
		expect(Kit.WhyReport(rt, "Diag.Twitch")).toContain("PreHandshake x1")
		local levelReport = Kit.WhyReport(rt, "Diag.Level")
		expect(levelReport).toContain("Invalid x1")
		expect(levelReport).toContain("SEND_INVALID")
		expect(Kit.WhyReport(rt, "Diag.Note")).toContain("no drops recorded")
		expect(Kit.WhyReport(rt, "Diag.Nope")).toContain("no definition 'Diag.Nope'")
		local stats = sim.ClientNet(alice).Stats().Definitions
		expect(stats["Diag.Hit"].Dropped.Rate).toBe(10)
		expect(stats["Diag.Level"].Dropped.Invalid).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("explains server-side drops: a Guard, a forged value and a Net.Iter overflow, with the player", function()
		local sim = track.Loopback(Diag, { Mode = "Integrity", Players = 3, Conditions = Kit.Realistic })
		local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
		sim.Server.Hit.Guard(function(_player, hit)
			return hit.damage < 100
		end)
		sim.Server.Hit.On(function() end)
		sim.As(alice).Hit.Fire({ damage = 500 })
		sim.As(alice).Hit.Fire({ damage = 5 })
		sim.Forge(bob, "Level", 42) -- out of t.Int(1, 10): a T2 attacker's value
		local drained = 0
		local function drain()
			for _ in Net.Iter(sim.Server.Poll, { Max = 8 }) do
				drained += 1
			end
		end
		drain()
		for i = 1, 20 do
			sim.As(carol).Poll.Fire(i)
		end
		sim.Run(Kit.RoundTrip * 2)
		drain()
		expect(drained).toBe(8)

		local rt = sim._ServerRuntime
		local guard = Kit.WhyReport(rt, "Diag.Hit")
		expect(guard).toContain("Guard x1")
		expect(guard).toContain(`players {alice.UserId}`)
		expect(guard).toContain("a Guard returned false")
		local value = Kit.WhyReport(rt, "Diag.Level")
		expect(value).toContain("Value x1")
		expect(value).toContain(`players {bob.UserId}`)
		local iter = Kit.WhyReport(rt, "Diag.Poll")
		expect(iter).toContain("Iter x12")
		expect(iter).toContain("raise { Max } or drain more often")

		local stats = sim.Stats().Definitions
		expect(stats["Diag.Hit"].Dropped.Guard).toBe(1)
		expect(stats["Diag.Poll"].Dropped.Iter).toBe(12)
		local forged = sim.Violations(bob)
		expect(#forged).toBe(1)
		expect(forged[1].Kind).toBe("Range")
		expect(sim.ServerNet.Server.StatsFor(bob).Strikes.Range).toBe(1)
		expect(next(sim.ServerNet.Server.StatsFor(alice).Strikes)).toBeNil()
		expect(#sim.Violations(carol)).toBe(0)
	end)

	it("is callable through the public Net.Debug surface and checks its argument", function()
		expect(function()
			Net.Debug.Why("Diag.Hit")
		end).never.toThrow()
		expect(function()
			Net.Debug.Why(42 :: any)
		end).toThrow("Net.Debug.Why expects a definition path")
		local connection = Net.Debug.Trace("Diag.*")
		expect(connection).never.toBeNil()
		connection:Disconnect()
	end)
end)
