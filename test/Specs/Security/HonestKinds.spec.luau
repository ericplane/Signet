--!nonstrict
-- Two or three unmodified clients send handles, tickets, maps and sets of Instances
-- through converters and policies. The game moves and removes Instances, vetoes
-- records, raises conversion errors and pauses the server. Only the game's own
-- reference changes may earn Low strikes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SessionServer = require(ReplicatedStorage.Packages.Signet.Session.Server)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Workspace = game:GetService("Workspace")
local arena = Instance.new("Folder")
arena.Name = "HonestKinds"
arena.Parent = Workspace

local Part = t.Instance.BasePart
local FAST = { PerSecond = 150, Burst = 300 }
-- The game's converter can raise an error during a send.
local raising = false
local Coin = t.Custom({
	Id = "HonestKindsCoin",
	MinSize = 2,
	MaxSize = 2,
	Write = function(b, o, v)
		if raising and v == 13 then
			error("unlucky")
		end
		buffer.writeu16(b, o, v)
		return 2
	end,
	Read = function(b, o)
		return buffer.readu16(b, o), 2
	end,
	Validate = function(v)
		return v < 60000
	end,
})
local Money = t.Wrap(t.U32, function(money)
	if raising and money.Cents == 13 then
		error("unlucky")
	end
	return money.Cents
end, function(cents)
	return if cents == 666 then error("not this one") else { Cents = cents }
end)
-- A rule can depend on a value that rounds on the wire or changes
-- in the game before delivery.
local function light(v)
	return v <= 0.1
end
local Weight = t.Custom({
	Id = "HonestKindsWeight",
	MinSize = 4,
	MaxSize = 4,
	Write = function(b, o, v)
		buffer.writef32(b, o, v)
		return 4
	end,
	Read = function(b, o)
		return buffer.readf32(b, o), 4
	end,
	Validate = light,
})
local Seen = t.Refine(Part, function(part)
	return part.Transparency < 1
end)
local Tool = t.Enum("sword", "bow", "staff", "wand")
local Zone = t.Ref(Part, { Within = arena })
local Main = Net.Define("HonestKinds", {
	Offer = Net.ToClient({ ticket = t.Ticket("HonestKinds"), n = t.U8 }),
	Echo = Net.ToClient({ who = Part, on = t.Handle(Part) }),
	Claim = Net.ToServer({ ticket = t.Ticket("HonestKinds"), item = Tool }, { RateLimit = FAST }),
	Claims = Net.ToServer(t.Array(t.Ticket("HonestKinds"), 8), { RateLimit = FAST }),
	Pay = Net.ToServer({ who = Part, coin = Coin, money = Money }, { AllowCustom = true, RateLimit = FAST }),
	Tip = Net.ToServer(
		{ who = Part, coin = Coin, money = Money },
		{ AllowCustom = true, Delivery = "Unreliable", RateLimit = FAST }
	),
	Bag = Net.ToServer({ items = t.Map(Part, Tool, 30), seen = t.Set(Part, 30) }, { RateLimit = FAST }),
	Crate = Net.ToServer({ items = t.Map(t.U8, Part, 30), seen = t.Set(Part, 30) }, { Delivery = "Unordered" }),
	Near = Net.ToServer({ id = t.U8, who = Part, m = Money }, { Delivery = "Latest", LatestKey = "id" }),
	Enter = Net.ToServer(Zone, { RateLimit = FAST }),
	Sweep = Net.ToServer(t.Array(Zone, 40), { Delivery = "Unreliable" }),
	Hold = Net.ToServer(t.Array(t.Handle(Part), 64), { RateLimit = FAST }),
	Point = Net.ToServer({ at = t.Handle(Part) }, { Delivery = "Unreliable", RateLimit = FAST }),
	Inputs = Net.ToServer(t.Map(t.Timestamp, t.U8, 20), { RateLimit = FAST }),
	Mood = Net.ToServer(t.Variant({ a = t.U8, b = Part, c = t.Array(Part, 20) }), { RateLimit = FAST }),
	Lift = Net.ToServer({
		kg = Weight,
		shares = t.Refine(t.Array(t.Refine(t.F16, light), 3), function(list)
			return #list < 2 or list[1] ~= list[2]
		end),
		who = Seen,
	}, { AllowCustom = true, RateLimit = FAST }),
	Pick = Net.Call({ who = Part, coin = Coin }, t.Optional(Part), { AllowCustom = true }),
	Ask = Net.CallClient(t.U8, { map = t.Map(t.U8, Part, 40), on = t.Handle(Part), pay = Money }),
})
local EVENTS = string.split("Claim Claims Pay Tip Bag Crate Near Enter Sweep Hold Point Inputs Mood Lift", " ")
-- Moving or removing Instances in flight can cause these two violations.
local GAMES_OWN = { InstancePolicy = true, RefMismatch = true }

local function dice(seed: number): (number) -> number
	local state = seed * 104729 % 2147483647 + 1
	return function(n)
		state = state * 48271 % 2147483647
		return state // 7 % n + 1
	end
end

-- Returns the strike counts by kind and adds deliveries of each event to tally.
local function play(seed: number, tally: { [string]: number }): { [string]: number }
	local roll = dice(seed)
	local function pick(list)
		return list[roll(#list)]
	end
	local parts = {}
	for i = 1, 90 do
		parts[i] = Instance.new("Part")
		parts[i].Name = `K{i}`
		parts[i].Parent = arena
	end
	local mode, tag, hz = pick({ "Off", "Integrity", "Integrity" }), pick({ 4, 8 }), pick({ 10, 30, 60, 60, 120 })
	local over = if mode == "Off" then 0 else 1 + tag
	local sim = track.Loopback(Main, {
		Mode = mode,
		Players = pick({ 2, 3 }),
		Seed = seed,
		Conditions = pick({
			{ Latency = 0 },
			{ Latency = 0.05, Jitter = 0.03, Loss = 0.05 },
			{ Latency = 0.08, Jitter = 0.02, Loss = 0.05, Duplicate = 0.01, Reorder = 0.02 },
		}),
		Config = {
			Profile = {
				TagBytes = tag,
				Mac = pick({ "Hybrid", "Poly1305", "Blake3" }),
				ServerToClient = pick({ "Signed", "Unsigned" }),
			},
			Server = {
				Limits = {
					MaxRelFrame = pick({ 51 + over, 100, 300, 5000, 16384 }),
					MaxUnrel = pick({ 40, 200, 960, 960 }),
					RelBpsBurst = pick({ 1000, 65536 }),
					RelBps = pick({ 32768, 500000 }),
					EventsPerFrame = pick({ 1, 3, 20, 256, 256 }),
					EventsPerSecond = 600,
					EventsBurst = 1200,
					FlushHz = hz,
					RelFps = math.max(hz, pick({ 20, 60, 120 })),
					UnrelFps = 120,
				},
				ClientFlush = pick({ "Phase", "Timer" }),
				Policy = "Report",
			},
			Client = { KeyExchange = ({ "X25519", "ServerRandom" })[roll(3)] },
		},
	})
	raising = roll(2) == 1
	local server, players, held = sim.Server, table.clone(sim.Players), {}
	local function some(): BasePart
		return parts[roll(#parts)]
	end
	local function money()
		return { Cents = pick({ 1, 13, 500, 666 }) }
	end
	local function set(): { [BasePart]: boolean }
		local out = {}
		for _ = 1, roll(30) do
			out[some()] = true
		end
		return out
	end
	for _, player in players do
		local me = sim.As(player)
		held[player] = {}
		me.Offer.On(function(offer)
			table.insert(held[player], offer.ticket)
			-- Spend the ticket in the handler as soon as the offer arrives.
			if roll(3) == 1 then
				me.Claim.Fire({ ticket = offer.ticket, item = "bow" })
			end
		end)
		me.Echo.On(function(echo)
			if roll(2) == 1 then
				me.Enter.Fire(echo.who)
				me.Point.Fire({ at = echo.on })
			end
		end)
		me.Ask.Handle(function(n)
			return { map = table.move(parts, 1, math.min(n, 40), 1, {}), on = some(), pay = money() }
		end)
		if roll(3) == 1 then
			sim.ClientNet(player).Use({
				Name = "veto",
				Outbound = function()
					return roll(4) ~= 1
				end,
			})
		end
	end
	if roll(2) == 1 then
		sim.ServerNet.Use({
			Name = "veto",
			Inbound = function()
				return roll(8) ~= 1
			end,
		})
	end
	for _, name in EVENTS do
		server[name].On(function(player)
			tally[name] = (tally[name] or 0) + 1
			if roll(4) == 1 then
				server.Echo.Fire(player, { who = some(), on = some() })
			end
		end)
	end
	server.Pick.Handle(function(_, request)
		return request.who
	end)
	local function offer(player)
		local options = pick({ {}, { Expires = 0.3 }, { Uses = 2 }, { Uses = math.huge }, { Uses = math.huge } })
		local ticket = sim.ServerNet.Server.Issue(player, "HonestKinds", roll(9), options)
		server.Offer.Fire(player, { ticket = ticket, n = 1 })
	end
	local sends = {
		offer,
		offer,
		function(player, me)
			local list = held[player]
			if #list > 0 then
				me.Claims.Fire(table.move(list, #list - math.min(#list, roll(8)) + 1, #list, 1, {}))
				me.Claim.Fire({ ticket = pick(list), item = "wand" })
			end
		end,
		function(_, me)
			me.Pay.Fire({ who = some(), coin = pick({ 1, 13, 400 }), money = money() })
		end,
		function(_, me)
			for _ = 1, roll(5) do
				me.Tip.Fire({ who = some(), coin = pick({ 1, 13, 400 }), money = money() })
			end
		end,
		function(_, me)
			local items = {}
			for part in set() do
				items[part] = pick({ "sword", "bow", "staff", "wand" })
			end
			me.Bag.Fire({ items = items, seen = set() })
		end,
		function(_, me)
			me.Crate.Fire({ items = table.move(parts, 1, roll(30), 1, {}), seen = set() })
		end,
		function(_, me)
			for id = 1, roll(40) do
				me.Near.Fire({ id = id, who = some(), m = money() })
			end
		end,
		function(_, me)
			local inside = {}
			for _, part in parts do
				if part.Parent == arena and #inside < 40 then
					table.insert(inside, part)
				end
			end
			me.Enter.Fire(some())
			me.Sweep.Fire(table.move(inside, 1, roll(40), 1, {}))
		end,
		function(_, me)
			for _ = 1, roll(3) do
				me.Hold.Fire(table.move(parts, 1, roll(64), 1, {}))
			end
		end,
		function(_, me)
			for _ = 1, roll(90) do
				me.Point.Fire({ at = InstanceHandle.new(some()) })
			end
		end,
		function(_, me)
			local now, inputs = Harness.Server(sim).Clock.ServerTime(), {}
			for i = 1, roll(20) do
				inputs[now - i / pick({ 60, 60, 8, 2 })] = i
			end
			me.Inputs.Fire(inputs)
		end,
		function(_, me)
			me.Mood.Fire(pick({
				{ Type = "a", Value = 3 },
				{ Type = "b", Value = some() },
				{ Type = "c", Value = table.move(parts, 1, roll(20), 1, {}) },
			}))
		end,
		function(_, me)
			local near = { 0.05, 0.1, 0.0999999, 0.09997, 0.0999 }
			for _ = 1, 3 do
				me.Lift.Fire({ kg = pick(near), shares = { pick(near), pick(near) }, who = some() })
			end
		end,
		function(_, me)
			me.Pick.Try({ who = some(), coin = pick({ 2, 13 }) })
		end,
		function(player)
			server.Ask.Try(player, roll(40))
		end,
		function()
			local part, what = some(), roll(4)
			some().Transparency = roll(2) - 1
			if what == 1 then
				part:Destroy()
			elseif what == 2 then
				part.Name = `Renamed{roll(999)}`
			else
				pcall(function()
					part.Parent = if what == 3 then Workspace else nil
				end)
			end
		end,
		function(player)
			local session = Harness.Session(sim, player)
			if session ~= nil and session.State == "Est" then
				SessionServer.Rehello(Harness.Server(sim), session, Harness.Const.Rehello.InboundOverflow)
			end
		end,
		function(player)
			Harness.ClientFps(sim, player, pick({ 5, 15, 30, 60, 144, 240 }))
		end,
		function()
			if roll(4) == 1 then
				sim.Stall(pick({ 10, 30, 90 }))
			end
		end,
	}
	local busy = pick({ 1, 2, 6 })
	for _ = 1, 150 do
		for _, player in players do
			if roll(busy) == 1 then
				-- A converter error belongs to the game and must leave
				-- the simulation running.
				sim.Spawn(pcall, pick(sends), player, sim.As(player))
			end
		end
		Harness.Frames(sim, 1)
	end
	Harness.Frames(sim, 90)
	local struck = {}
	for _, player in players do
		for kind, n in Harness.PlayerState(sim, player).Strikes do
			struck[kind] = (struck[kind] or 0) + n
		end
	end
	for _, part in parts do
		part:Destroy()
	end
	return struck
end

describe("unmodified clients in games of every kind of value", function()
	it("earn no strike but the Lows of a game that moves its Instances", function()
		local tally, bad = {}, {}
		for seed = 1, 16 do
			for kind, n in play(seed, tally) do
				if not GAMES_OWN[kind] then
					bad[`{kind}, seed {seed}`] = n
				end
			end
			track.Cleanup()
		end
		expect(bad).toEqual({})
		-- Enough deliveries of every event must reach the server for the strike check
		-- to mean anything.
		for _, name in EVENTS do
			expect({ name, (tally[name] or 0) > 5 }).toEqual({ name, true })
		end
	end)
end)
