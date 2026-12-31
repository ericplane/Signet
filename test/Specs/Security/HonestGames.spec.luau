--!nonstrict
-- Random games vary how an unmodified client sends, how tight its limits are and how
-- poor the connection is. The server must find no violations.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SessionServer = require(ReplicatedStorage.Packages.Signet.Session.Server)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Part = t.Instance.BasePart
local FAST = { PerSecond = 2000, Burst = 4000 }
local Main = Net.Define("HonestGames", {
	Spot = Net.ToServer(Part, { RateLimit = FAST }),
	Two = Net.ToServerArgs(function(_a: BasePart, _b: number) end, { RateLimit = FAST })(Part, t.U8),
	Spots = Net.ToServer(t.Array(Part, 60)),
	Loose = Net.ToServer(t.Unknown(3000), { AllowUnknown = true }),
	Slow = Net.ToServer(t.Buffer(3000), { Priority = "Low" }),
	Race = Net.ToServer(t.Buffer(900), { Delivery = "Unordered" }),
	Quick = Net.ToServer(t.U32, { Delivery = "Unreliable", Priority = "High", RateLimit = FAST }),
	Hit = Net.ToServer({ who = Part, at = t.Vector3() }, { Delivery = "Unreliable", RateLimit = FAST }),
	Near = Net.ToServer({ id = t.U8, who = Part }, { Delivery = "Latest", LatestKey = "id" }),
	Turn = Net.ToServer({ x = t.F32, y = t.F32 }, { Delivery = "Latest" }),
	Save = Net.Call(t.Buffer(3000), t.U8, { Idempotent = true }),
	Ask = Net.Call(t.Buffer(3000), t.U16, { CancelOnTimeout = true, Timeout = 0.2 }),
	Which = Net.CallClient(t.U8, t.Array(Part, 60)),
	Question = Net.CallClient(t.U16, t.Buffer(3000), { Timeout = 0.3 }),
})
local Extra = Net.Define("HonestGamesExtra", {
	Up = Net.ToServer(t.String(200), { RateLimit = FAST }),
}, { Audience = "Granted" })

local arena = Instance.new("Folder")
arena.Name = "HonestGames"
arena.Parent = game:GetService("Workspace")
local parts = {}
for i = 1, 120 do
	parts[i] = Instance.new("Part")
	parts[i].Name = `P{i}`
	parts[i].Parent = arena
end

local function dice(seed: number): (number) -> number
	local state = seed * 7919 % 2147483647 + 1
	return function(n)
		state = state * 48271 % 2147483647
		return state // 7 % n + 1
	end
end

-- Returns the most Instances in one frame of each lane, and the events heard.
local function play(seed: number): ({ [string]: number }, number)
	local roll = dice(seed)
	local function pick(list)
		return list[roll(#list)]
	end
	local mode, tag = pick({ "Off", "Integrity", "Integrity" }), pick({ 4, 8 })
	local over = if mode == "Off" then 0 else 1 + tag
	local hz = pick({ 10, 30, 60, 60, 120 })
	local limits = {
		MaxRelFrame = pick({ 11 + over, 40, 100, 300, 5000, 16384 }),
		MaxUnrel = pick({ 11, 40, 200, 960, 960 }),
		RelBpsBurst = pick({ 64, 1000, 65536 }),
		RelBps = pick({ 2000, 32768, 500000 }),
		EventsPerFrame = pick({ 1, 3, 20, 256, 256 }),
		EventsPerSecond = 3000,
		EventsBurst = 4000,
		FlushHz = hz,
		RelFps = math.max(hz, pick({ 20, 60, 120 })),
		UnrelFps = 120,
	}
	local sim = track.Loopback(Main, {
		Mode = mode,
		Players = 1,
		Seed = seed,
		Manual = roll(2) == 1, -- first sends wait for the handshake
		Defines = { Extra },
		Conditions = pick({
			{ Latency = 0 },
			{ Latency = 0.05, Jitter = 0.03, Loss = 0.05 },
			{ Latency = 0.08, Jitter = 0.02, Loss = 0.05, Duplicate = 0.01, Reorder = 0.02 },
		}),
		Config = {
			Profile = {
				TagBytes = tag,
				SaltIds = roll(2) == 1,
				Mac = pick({ "Hybrid", "Poly1305", "Blake3" }),
				ServerToClient = pick({ "Signed", "Unsigned" }),
			},
			Server = { Limits = limits, ClientFlush = pick({ "Phase", "Timer" }), Policy = "Report" },
			Client = { KeyExchange = ({ "X25519", "ServerRandom" })[roll(3)] },
		},
	})
	local alice = sim.Players[1]
	local me, server, client = sim.As(alice), sim.Server, Harness.Client(sim, alice)
	local most = { R = 0, U = 0, H = 0 }
	local fire = client.Transport.FireServer
	client.Transport.FireServer = function(lane, frame, ...)
		most[lane] = math.max(most[lane], select("#", ...))
		return fire(lane, frame, ...)
	end
	local heard = 0
	local function count()
		heard += 1
	end
	for _, name in { "Spot", "Two", "Spots", "Loose", "Slow", "Race", "Quick", "Hit", "Near", "Turn" } do
		server[name].On(count)
	end
	sim.ServerOf(Extra).Up.On(count)
	server.Save.Handle(function()
		return 1
	end)
	server.Ask.Handle(function(_, body)
		task.wait(buffer.len(body) % 5 / 10)
		return 1
	end)
	me.Which.Handle(function(n)
		return table.move(parts, 1, n, 1, {})
	end)
	me.Question.Handle(function(size)
		if size % 7 == 0 then
			error("no answer")
		end
		return buffer.create(size)
	end)
	local function some(): BasePart
		return parts[roll(120)]
	end
	local function data(): buffer
		return buffer.create(
			pick({ 0, 3, roll(300), roll(3000), math.clamp(limits.MaxRelFrame - over - roll(8), 0, 3000) })
		)
	end
	local function call(face, ...)
		sim.Spawn(face.Try, ...)
	end
	local sends = {
		function()
			for _ = 1, pick({ 1, 2, 90 }) do
				me.Spot.Fire(some())
			end
		end,
		function()
			for _ = 1, pick({ 1, 2, 90 }) do
				me.Two.Fire(some(), roll(200))
			end
		end,
		function()
			me.Spots.Fire(table.move(parts, 1, roll(60), 1, {}))
		end,
		function()
			me.Loose.Fire({ a = roll(99), b = string.rep("y", roll(400)), c = { "z", true, 1.5 } })
		end,
		function()
			me.Slow.Fire(data())
		end,
		function()
			me.Race.Fire(buffer.create(roll(900)))
		end,
		function()
			for _ = 1, pick({ 1, 3, 90 }) do
				me.Quick.Fire(roll(1000))
			end
		end,
		function()
			for _ = 1, roll(6) do
				me.Hit.Fire({ who = some(), at = Vector3.one })
			end
		end,
		function()
			-- A part sent twice in one frame takes only one reference slot.
			local apart = roll(2) == 1
			for id = 1, roll(120) do
				me.Near.Fire({ id = id, who = if apart then parts[id] else some() })
			end
		end,
		function()
			me.Turn.Fire({ x = roll(9), y = 1 })
		end,
		function()
			call(me.Save, data(), { Key = string.rep("k", roll(64)) })
		end,
		function()
			call(me.Ask, data())
		end,
		function()
			for _ = 1, roll(3) do
				call(server.Which, alice, roll(60))
			end
		end,
		function()
			call(server.Question, alice, roll(3000))
		end,
		function()
			sim.ServerNet.Server[pick({ "Grant", "Revoke" })](alice, "HonestGamesExtra")
		end,
		function()
			-- The client may have no grant for this define.
			pcall(sim.AsOf(Extra, alice).Up.Fire, string.rep("z", roll(200)))
		end,
		function()
			local session = Harness.Session(sim, alice)
			if session ~= nil and session.State == "Est" then
				SessionServer.Rehello(Harness.Server(sim), session, Harness.Const.Rehello.InboundOverflow)
			end
		end,
		function()
			Harness.ClientFps(sim, alice, pick({ 15, 30, 60, 75, 144, 240 }))
		end,
	}
	local busy = pick({ 1, 3, 12 })
	for _ = 1, 200 do
		if roll(busy) == 1 then
			pick(sends)()
		end
		Harness.Frames(sim, 1)
	end
	Harness.Frames(sim, 60)
	expect({ Seed = seed, Strikes = Harness.PlayerState(sim, alice).Strikes }).toEqual({ Seed = seed, Strikes = {} })
	return most, heard
end

describe("an unmodified client that sends in every way there is", function()
	it("earns no strike of any kind", function()
		local most, heard = { R = 0, U = 0, H = 0 }, 0
		for seed = 1, 24 do
			local refs, n = play(seed)
			for lane, count in refs do
				most[lane] = math.max(most[lane], count)
			end
			heard += n
			track.Cleanup()
		end
		-- Join times vary with machine speed and affect how sends share frames. Both
		-- lanes must come within 8 references of the limit without exceeding it.
		local cap = Harness.Const.Wire.RefsC2S
		expect(most.R <= cap and most.U <= cap and math.min(most.R, most.U) >= cap - 8).toBe(true)
		expect(most.H).toBe(0)
		expect(heard > 1000).toBe(true)
	end)
end)
