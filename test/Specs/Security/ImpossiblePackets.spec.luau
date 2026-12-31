--!nonstrict
-- A Signet client cannot send an oversized frame or a malformed Hello. Each scores Low,
-- but every fifth distinct second with one scores High so a sustained
-- flood leads to quarantine.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SessionServer = require(ReplicatedStorage.Packages.Signet.Session.Server)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Game = Net.Define("ImpossiblePackets", { Ping = Net.ToServer(t.U8) })

local BAD_KEY = buffer.create(50)
buffer.writeu8(BAD_KEY, 0, Harness.Const.Msg.Hello)
buffer.fill(BAD_KEY, 10, 255, 32)
local PACKETS = {
	{ Name = "reliable frames above MaxRelFrame", Kind = "Oversize", Lane = "R", Frame = buffer.create(16385) },
	{ Name = "datagrams above MaxUnrel", Kind = "Oversize", Lane = "U", Frame = buffer.create(961) },
	{ Name = "Hellos of the wrong length", Kind = "Hello", Lane = "H", Frame = buffer.create(49) },
	{ Name = "Hellos with an impossible key", Kind = "Hello", Lane = "H", Frame = BAD_KEY },
}

local function start(mode: string, config: any?)
	local sim = track.Loopback(Game, { Mode = mode, Players = 2, Seed = 4, Config = config })
	local heard = {}
	sim.Server.Ping.On(function(player)
		heard[player] = (heard[player] or 0) + 1
	end)
	sim.Step(30)
	return sim, sim.Players[1], sim.Players[2], heard
end

-- Keep the initial of each severity in report order.
local function severities(sim, player, kind: string): string
	local out = {}
	for _, v in sim.Violations(player) do
		expect(v.Kind).toBe(kind)
		table.insert(out, string.sub(v.Severity, 1, 1))
	end
	return table.concat(out)
end

describe("a flood of packets that no client of Signet's sends", function()
	for _, mode in Harness.Modes do
		for _, packet in PACKETS do
			it(`quarantines after 15 separate seconds: {packet.Name} ({mode})`, function()
				local sim, mallory, bob, heard = start(mode)
				local sent = 0
				local function flood(seconds: number)
					for _ = 1, seconds * 60 do
						for _ = 1, 5 do
							sim.Inject(mallory, packet.Lane, packet.Frame)
						end
						sim.As(bob).Ping.Fire(1)
						sent += 1
						Harness.Frames(sim, 1)
					end
				end
				local api = sim.ServerNet.Server
				flood(3.9)
				expect({ severities(sim, mallory, packet.Kind), api.Score(mallory) }).toEqual({ "LLLL", 4 })
				-- Each report covers the previous second, so a High
				-- appears in the next report.
				flood(9.9)
				expect({ severities(sim, mallory, packet.Kind), api.Score(mallory) }).toEqual({ "LLLLLHLLLLHLLL", 27 })
				expect(api.IsQuarantined(mallory)).toBe(false)
				flood(1.3)
				expect(severities(sim, mallory, packet.Kind)).toBe("LLLLLHLLLLHLLLLH")
				expect({ sim.Violations(mallory)[16].Quarantined, api.IsQuarantined(mallory) }).toEqual({ true, true })
				flood(2)
				expect(#sim.Violations(mallory)).toBe(16)
				sim.As(mallory).Ping.Fire(1)
				sim.Step(30)
				expect(heard[mallory]).toBeNil()
				expect(heard[bob]).toBe(sent)
				expect(sim.Violations(bob)).toEqual({})
			end)
		end
	end

	it("counts each kind by itself", function()
		local sim, mallory = start("Integrity")
		for i = 1, 10 do
			local packet = PACKETS[if i % 2 == 0 then 1 else 3]
			sim.Inject(mallory, packet.Lane, packet.Frame)
			Harness.Frames(sim, 66)
		end
		local said, wanted = {}, {}
		for i, v in sim.Violations(mallory) do
			said[i] = `{v.Kind} {v.Severity}`
		end
		for i = 1, 10 do
			wanted[i] = `{if i % 2 == 0 then "Oversize" else "Hello"} {if i > 8 then "High" else "Low"}`
		end
		expect(said).toEqual(wanted)
	end)

	it("only reports under Policy Report, and kicks under Policy Kick", function()
		for policy, wanted in { Report = false, Kick = true } do
			local sim, mallory = start("Integrity", { Server = { Policy = policy } })
			local kicked = false
			Harness.Server(sim).Host.Kick = function(player)
				kicked = player == mallory
			end
			for _ = 1, 40 do
				sim.Inject(mallory, "R", PACKETS[1].Frame)
				Harness.Frames(sim, 66)
			end
			local said = severities(sim, mallory, "Oversize")
			expect(string.sub(said, 1, 15)).toBe("LLLLHLLLLHLLLLH")
			expect({ sim.ServerNet.Server.IsQuarantined(mallory), kicked }).toEqual({ wanted, wanted })
			expect(#said).toBe(if wanted then 15 else 40)
		end
	end)
end)

-- Vary size limits between games and repeat the handshake while
-- an unmodified client sends.
local Play = Net.Define("ImpossiblePacketsPlay", {
	Tiny = Net.ToServer(t.U8, { RateLimit = { PerSecond = 2000, Burst = 4000 } }),
	Point = Net.ToServerArgs(function(_x: number, _y: number, _z: number) end, {
		RateLimit = { PerSecond = 2000, Burst = 4000 },
	})(t.F32, t.F32, t.F32),
	Blob = Net.ToServer(t.Buffer(16000)),
	Words = Net.ToServer(t.Array(t.String(40), 100)),
	Aim = Net.ToServer(t.Buffer(800), { Delivery = "Unreliable" }),
	Look = Net.ToServer(t.Struct({ id = t.U8, at = t.Vector3() }), { Delivery = "Latest", LatestKey = "id" }),
	Ask = Net.Call(t.Buffer(3000), t.U16),
	Question = Net.CallClient(t.U16, t.Buffer(3000)),
})
local bundles = { Play }
for i = 1, 40 do
	bundles[i + 1] = Net.Define(`ImpossiblePacketsMore{i}`, { Up = Net.ToServer(t.U8) })
end

local function dice(seed: number): (number) -> number
	local state = seed * 7919 % 2147483647 + 1
	return function(n)
		state = state * 48271 % 2147483647
		return state // 7 % n + 1
	end
end

-- Returns the largest frame of each lane as a share of its limit.
local function play(seed: number): (number, number)
	local roll = dice(seed)
	local function pick(list)
		return list[roll(#list)]
	end
	-- An empty queue lets the client take the shorter send paths for small events.
	local calm = seed % 2 == 0
	local mode, tag = pick(Harness.Modes), pick({ 4, 8 })
	local over = if mode == "Off" then 0 else 1 + tag
	local hz = pick({ 10, 30, 60, 60, 120 })
	local limits = {
		MaxRelFrame = pick({ 11 + over, 12 + over, 32, 40, 100, 300, if calm then 11 + over else 5000, 16384 }),
		MaxUnrel = pick({ 11, 12, 20, 40, 100, 500, 960 }),
		RelBpsBurst = pick({ 64, 100, 1000, 65536 }),
		RelBps = pick({ 2000, 32768, 500000 }),
		EventsPerFrame = pick({ 1, 3, 20, 256 }),
		EventsPerSecond = 3000,
		EventsBurst = 4000,
		FlushHz = hz,
		RelFps = math.max(hz, pick({ 20, 60, 120 })),
		UnrelFps = 120,
	}
	local sim = track.Loopback(Play, {
		Mode = mode,
		Players = 1,
		Seed = seed,
		Defines = if roll(2) == 1 then bundles else nil,
		Conditions = { Latency = pick({ 0, 0.05 }) },
		Config = {
			Profile = { TagBytes = tag, SaltIds = roll(2) == 1 },
			Server = { Limits = limits, ClientFlush = pick({ "Phase", "Timer" }) },
			Client = { KeyExchange = ({ "X25519", "ServerRandom" })[roll(3)] },
		},
	})
	local alice = sim.Players[1]
	local srt, client = Harness.Server(sim), Harness.Client(sim, alice)
	local most = { R = 0, U = 0 }
	local fire = client.Transport.FireServer
	client.Transport.FireServer = function(lane, frame, ...)
		if most[lane] ~= nil then
			most[lane] = math.max(most[lane], buffer.len(frame))
		end
		return fire(lane, frame, ...)
	end
	sim.Server.Ask.Handle(function()
		return 1
	end)
	sim.As(alice).Question.Handle(function(size)
		return buffer.create(size)
	end)
	Harness.ClientFps(sim, alice, pick({ 20, 60, 75, 144 }))
	local me = sim.As(alice)
	local function tiny()
		me.Tiny.Fire(1)
	end
	local function point()
		me.Point.Fire(1, 2, 3)
	end
	local stream = { Left = 0, Each = 1, Fire = tiny }
	local sends = {
		-- Send the same event every frame without intervening traffic.
		function()
			stream.Fire = pick({ tiny, point })
			stream.Each, stream.Left = pick({ 1, 4, 30, 200 }), 15 + roll(25)
		end,
		-- Send one event large enough to nearly fill a frame.
		function()
			me.Blob.Fire(buffer.create(math.clamp(limits.MaxRelFrame - over - roll(8) + 3, 0, 16000)))
		end,
		function()
			for _ = 1, pick({ 1, 2, 9, if calm then 20 else 300 }) do
				tiny()
			end
		end,
		function()
			for _ = 1, pick({ 1, 5, 60 }) do
				point()
			end
		end,
		function()
			me.Blob.Fire(buffer.create(pick({ 0, 10, 100, 2000, 16000 })))
		end,
		function()
			me.Words.Fire(table.create(roll(100), string.rep("x", roll(40))))
		end,
		function()
			for _ = 1, roll(4) do
				me.Aim.Fire(buffer.create(roll(800)))
			end
		end,
		function()
			for id = 1, roll(100) do
				me.Look.Fire({ id = id, at = Vector3.one })
			end
		end,
		function()
			sim.Spawn(function()
				me.Ask.Try(buffer.create(roll(3000)))
			end)
		end,
		function()
			sim.Spawn(function()
				sim.Server.Question.Try(alice, roll(3000))
			end)
		end,
		function()
			if Harness.Session(sim, alice).State == "Est" then
				SessionServer.Rehello(srt, Harness.Session(sim, alice), Harness.Const.Rehello.InboundOverflow)
			end
		end,
	}
	for _ = 1, 200 do
		local rel = client.Client.Rel
		if stream.Left > 0 then
			stream.Left -= 1
			for _ = 1, stream.Each do
				stream.Fire()
			end
		elseif calm then
			if rel.Count < rel.Head and roll(2) == 1 then
				sends[roll(4)]()
			end
		elseif roll(3) == 1 then
			-- A datagram may exceed the configured limit and make
			-- the send raise an error.
			pcall(pick(sends))
		end
		Harness.Frames(sim, 1)
	end
	Harness.Frames(sim, 60)
	local ps = Harness.PlayerState(sim, alice)
	expect({ Seed = seed, Hello = ps.Strikes.Hello, Oversize = ps.Strikes.Oversize }).toEqual({ Seed = seed })
	return most.R / limits.MaxRelFrame, most.U / limits.MaxUnrel
end

describe("an unmodified client", function()
	it("sends none of them, whatever the size limits", function()
		local full = { R = 0, U = 0 }
		for seed = 1, 24 do
			local r, u = play(seed)
			expect({ r <= 1, u <= 1 }).toEqual({ true, true })
			full.R += if r >= 0.97 then 1 else 0
			full.U += if u >= 0.97 then 1 else 0
			track.Cleanup()
		end
		-- Require frames at least 97% full in 8 reliable and 5 unreliable runs so a
		-- small workload cannot pass by staying well under both limits.
		expect({ full.R >= 8, full.U >= 5 }).toEqual({ true, true })
	end)
end)
