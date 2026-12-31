--!nonstrict
-- The server or a game converter can refuse a value sent by an unmodified client. A
-- game error must never count as cheating.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SessionServer = require(ReplicatedStorage.Packages.Signet.Session.Server)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local FAST = { RateLimit = { PerSecond = 500, Burst = 500 } }
local CUSTOM = { RateLimit = FAST.RateLimit, AllowCustom = true }
local function same(v)
	return v
end
local function byte(id: string, read: (v: number) -> number)
	return t.Custom({
		Id = id,
		MinSize = 1,
		MaxSize = 1,
		Write = function(b, o, v)
			buffer.writeu8(b, o, v)
			return 1
		end,
		Read = function(b, o)
			return read(buffer.readu8(b, o)), 1
		end,
	})
end

local stock = { sword = true }
local Item = t.Wrap(t.String(16), same, function(name)
	return if stock[name] then name else error(`no {name} in stock`, 0)
end)
local function known(id: number): any
	return if id == 0 then 0 / 0 elseif id < 5 then `item {id}` else nil
end
local Known = t.Wrap(t.U8, same, known)
local Box = t.Wrap(t.Instance.BasePart, function(box)
	return box.Part
end, function(part)
	return part
end)
local Main = Net.Define("HonestTypes", {
	Stamps = Net.ToServer(t.Map(t.Timestamp, t.U8, 8), FAST),
	StampSet = Net.ToServer(t.Set(t.Either(t.Timestamp, t.String(4)), 8), FAST),
	SetStamp = Net.ToServer(t.Set(t.Either(t.String(4), t.Timestamp), 8), FAST),
	Names = Net.ToServer(t.Map(t.Wrap(t.String(16), string.lower, same), t.U8, 8), FAST),
	NameSet = Net.ToServer(t.Set(byte("HonestTypesPair", same), 8), CUSTOM),
	Teams = Net.ToServer(
		t.Map(
			t.Wrap(t.U8, same, function(v)
				return v // 2
			end),
			t.U8,
			8
		),
		FAST
	),
	Ranks = Net.ToServer(
		t.Set(
			byte("HonestTypesRank", function(v)
				return v // 2
			end),
			8
		),
		CUSTOM
	),
	Bag = Net.ToServer(t.Map(Known, t.U8, 8), FAST),
	Seen = Net.ToServer(t.Set(byte("HonestTypesKnown", known), 8), CUSTOM),
	Boxes = Net.ToServer(t.Map(Box, t.U8, 8), FAST),
	Pick = Net.ToServer(Item, FAST),
	Small = Net.ToServer(
		t.Refine(t.U8, function(v)
			return v <= 10 and not stock.closed
		end),
		FAST
	),
	Choose = Net.Call(Item, t.Bool),
	AskClient = Net.CallClient(t.U8, Item),
	Tell = Net.ToClient(Item),
	Scores = Net.ToClient(t.Map(
		t.Wrap(t.U8, same, function(v)
			return v // 2
		end),
		t.U8,
		8
	)),
	Stock = Net.ToClient(t.Map(Known, t.U8, 8)),
	Mark = Net.ToServer(t.U8, FAST),
	Clamped = Net.ToServer(t.Map(t.Clamp(t.F16), t.U8, 8), FAST),
	Fractions = Net.ToServer(t.Set(t.Clamp(t.Float(0, 0.1)), 8), FAST),
	Angles = Net.ToServer(t.Set(t.Angle, 8), FAST),
	Singles = Net.ToServer(t.Set(t.F32, 8), FAST),
	Say = Net.ToServer(t.String(64), FAST),
	Plain = Net.ToServer(t.String(64, { NoRichText = true }), FAST),
	Stamp = Net.ToServer(t.Timestamp, FAST),
	When = Net.ToServer(t.DateTime, FAST),
	Maybe = Net.ToServer(t.Optional(t.Instance.BasePart), FAST),
	Loose = Net.ToServer(t.Unknown(3000), { AllowUnknown = true, RateLimit = FAST.RateLimit }),
	Choice = Net.ToServer(t.Either(t.F32, t.String(8)), FAST),
	Kind = Net.ToServer(t.Enum("a", "b", "c"), FAST),
	Material = Net.ToServer(t.EnumItem.Material, FAST),
	Buy = Net.ToServer(t.Ticket("HonestTypesShop"), FAST),
	Trade = Net.ToServer(t.Ticket("HonestTypesTrade"), FAST),
})

local EVENTS = string.split(
	"Stamps StampSet SetStamp Names NameSet Teams Ranks Bag Seen Boxes Pick Small Mark Clamped Fractions Angles Singles Say Plain Stamp "
		.. "When Maybe Loose Choice Kind Material Buy Trade",
	" "
)

local arena = Instance.new("Folder")
arena.Name = "HonestTypes"
arena.Parent = game:GetService("Workspace")

local function start(guardStrike: string?, players: number?)
	local sim = track.Loopback(Main, {
		Mode = "Integrity",
		Players = players or 1,
		Seed = 11,
		Config = { Server = { GuardStrike = guardStrike } },
	})
	for _, player in sim.Players do
		Harness.Join(sim, player)
	end
	local heard = {}
	for _, name in EVENTS do
		sim.Server[name].On(function(_, value)
			table.insert(heard, if name == "Mark" then value else name)
		end)
	end
	return sim, sim.Players[1], heard
end

-- Allow time for delivery before collecting the strikes, score and events heard.
local function outcome(sim, player, heard)
	Harness.Frames(sim, 30)
	return { Harness.PlayerState(sim, player).Strikes, sim.ServerNet.Server.Score(player), heard }
end

local function contains(text: string, part: string): boolean
	return string.find(text, part, 1, true) ~= nil
end

describe("keys that only the reader makes one", function()
	for _, case in
		{
			{
				"stamps from before a long stall",
				"Stamps",
				function(now)
					return { [now - 30] = 1, [now - 40] = 2 }
				end,
			},
			{
				"stamps of a clock that runs ahead",
				"Stamps",
				function(now)
					return { [now + 5] = 1, [now + 6] = 2 }
				end,
			},
			{
				"such stamps in a set, beside a string",
				"StampSet",
				function(now)
					return { [now - 30] = true, [now - 40] = true, now = true }
				end,
			},
			{
				"the same, the string's type first",
				"SetStamp",
				function(now)
					return { [now - 30] = true, [now - 40] = true, now = true }
				end,
			},
			{
				"a t.Wrap's",
				"Teams",
				function()
					return { [4] = 1, [5] = 2 }
				end,
			},
			{
				"a t.Custom's",
				"Ranks",
				function()
					return { [4] = true, [5] = true }
				end,
			},
		}
	do
		it(`{case[1]}: the event is dropped, a line says why, and no one is struck`, function()
			local sim, alice, heard = start()
			local logs = Harness.Logs()
			local me = sim.As(alice)
			me.Mark.Fire(1)
			me[case[2]].Fire(case[3](Harness.Server(sim).Clock.ServerTime()))
			me.Mark.Fire(2)
			expect(outcome(sim, alice, heard)).toEqual({ {}, 0, { 1, 2 } })
			logs.Stop()
			local lines = logs.Find("LISTENER_ERROR")
			expect({ #lines, lines[1].Player == alice }).toEqual({ 1, true })
			expect(contains(lines[1].Message, `two keys of a map or set in HonestTypes.{case[2]} from Player1 (1)`)).toBe(
				true
			)
			expect(sim.ServerNet.Stats().Definitions[`HonestTypes.{case[2]}`].Dropped.Invalid).toBe(1)
		end)
	end

	for _, case in
		{
			{ "a t.Wrap's", "Bag", { [3] = 1, [9] = 2 } },
			{ "a t.Wrap's NaN", "Bag", { [0] = 1 } },
			{ "a t.Custom's", "Seen", { [3] = true, [9] = true } },
		} :: { any }
	do
		it(`{case[1]} key that the server's code does not know: a failed Guard, and a line`, function()
			local sim, alice, heard = start("Low")
			local logs = Harness.Logs()
			local me = sim.As(alice)
			me.Mark.Fire(1)
			me[case[2]].Fire(case[3])
			me.Mark.Fire(2)
			expect(outcome(sim, alice, heard)).toEqual({ { Guard = 1 }, 1, { 1, 2 } })
			logs.Stop()
			local lines = logs.Find("LISTENER_ERROR")
			expect({ #lines, lines[1].Message }).toEqual({
				1,
				`Signet: HonestTypes.{case[2]} from Player1 (1) was dropped: a t.Wrap FromWire or t.Custom Read returned nil or NaN for a key of a map or set`,
			})
		end)
	end

	it("such a key from the server: the client drops the event, and says so", function()
		local sim, alice = start()
		local logs, got = Harness.Logs(), {}
		sim.As(alice).Stock.On(function(value)
			table.insert(got, value)
		end)
		sim.Server.Stock.Fire(alice, { [3] = 1, [9] = 2 })
		sim.Server.Stock.Fire(alice, { [4] = 1 })
		Harness.Frames(sim, 30)
		logs.Stop()
		expect(got).toEqual({ { ["item 4"] = 1 } })
		expect(contains(logs.Find("LISTENER_ERROR")[1].Message, "HonestTypes.Stock was dropped: a t.Wrap")).toBe(true)
	end)

	it("keys that stay apart arrive, and so do two Instances of one name", function()
		local sim, alice = start()
		local now = Harness.Server(sim).Clock.ServerTime()
		local a, b = Instance.new("Part"), Instance.new("Part")
		a.Parent, b.Parent = arena, arena
		local got = {}
		for _, name in { "Stamps", "Teams", "Boxes" } do
			sim.Server[name].On(function(_, value)
				got[name] = value
			end)
		end
		local me = sim.As(alice)
		me.Stamps.Fire({ [now - 0.1] = 1, [now - 0.2] = 2 })
		me.Teams.Fire({ [4] = 1, [6] = 2 })
		me.Boxes.Fire({ [{ Part = a }] = 1, [{ Part = b }] = 2 })
		Harness.Frames(sim, 30)
		local stamps = {}
		for _, v in got.Stamps do
			table.insert(stamps, v)
		end
		table.sort(stamps)
		expect({ stamps, got.Teams }).toEqual({ { 1, 2 }, { [2] = 1, [3] = 2 } })
		expect({ got.Boxes[a], got.Boxes[b] }).toEqual({ 1, 2 })
		expect(Harness.PlayerState(sim, alice).Strikes).toEqual({})
	end)

	it("a client drops such an event of the server, and says so", function()
		local sim, alice = start()
		local logs = Harness.Logs()
		local got = {}
		sim.As(alice).Scores.On(function(value)
			table.insert(got, value)
		end)
		sim.Server.Scores.Fire(alice, { [4] = 1, [5] = 2 })
		sim.Server.Scores.Fire(alice, { [4] = 1, [6] = 2 })
		Harness.Frames(sim, 30)
		logs.Stop()
		expect(got).toEqual({ { [2] = 1, [3] = 2 } })
		local lines = logs.Find("LISTENER_ERROR")
		expect(#lines).toBe(1)
		expect(contains(lines[1].Message, "two keys of a map or set in HonestTypes.Scores became one when read")).toBe(
			true
		)
	end)
end)

describe("keys that leave a converter as the same bytes", function()
	it("are refused at the sender, with the reason", function()
		local sim, alice, heard = start()
		local me = sim.As(alice)
		local ok, why = pcall(me.Names.Fire, { Bob = 1, bob = 2 })
		expect(ok).toBe(false)
		expect(contains(why, "HonestTypes.Names.Fire: the encode raised: two keys of a map or set left their")).toBe(
			true
		)
		me.Names.Fire({ Bob = 1, Ann = 2 })
		me.NameSet.Fire({ [1] = true, [2] = true })
		expect(outcome(sim, alice, heard)).toEqual({ {}, 0, { "Names", "NameSet" } })
	end)
end)

describe("a t.Wrap FromWire that refuses a value", function()
	it("is a failed Guard: Info, and Low only where the game asked for that", function()
		for strike, expected in { None = { {}, 0, { 1, 2 } }, Low = { { Guard = 1 }, 1, { 1, 2 } } } do
			local sim, alice, heard = start(strike)
			local logs = Harness.Logs()
			local me = sim.As(alice)
			me.Mark.Fire(1)
			-- The shield can sell out while the event is in flight.
			me.Pick.Fire("shield")
			me.Mark.Fire(2)
			expect(outcome(sim, alice, heard)).toEqual(expected)
			logs.Stop()
			local reports = sim.Violations(alice)
			expect({ #reports, reports[1].Kind, reports[1].Event }).toEqual({ 1, "Guard", "HonestTypes.Pick" })
			local lines = logs.Find("LISTENER_ERROR")
			expect(#lines).toBe(1)
			local why = "HonestTypes.Pick from Player1 (1) was dropped: its t.Wrap FromWire raised: no shield in stock"
			expect(contains(lines[1].Message, why)).toBe(true)
			track.Cleanup()
		end
	end)

	it("gives at most 200 bytes of what it raised", function()
		local Long = Net.Define("HonestTypesLong", {
			Up = Net.ToServer(t.Wrap(t.U8, same, function(): number
				return error(string.rep("x", 5000), 0)
			end)),
		})
		local sim = track.Loopback(Long, { Mode = "Integrity" })
		local logs = Harness.Logs()
		sim.Server.Up.On(function() end)
		sim.As(sim.Players[1]).Up.Fire(1)
		Harness.Frames(sim, 30)
		logs.Stop()
		local message = logs.Find("LISTENER_ERROR")[1].Message
		expect({ contains(message, string.rep("x", 200)), contains(message, string.rep("x", 201)) }).toEqual({
			true,
			false,
		})
	end)

	it("answers a call that carries it, and fails one whose reply does, without a strike", function()
		local sim, alice = start()
		local logs = Harness.Logs()
		local me = sim.As(alice)
		sim.Server.Choose.Handle(function()
			return true
		end)
		me.AskClient.Handle(function(n)
			return if n == 1 then "sword" else "shield"
		end)
		local function answer(face, ...)
			local args = table.pack(...)
			local result = sim.Await(function()
				return face.Try(table.unpack(args, 1, args.n))
			end)
			return if result.Ok then result.Value else result.Error
		end
		expect({ answer(me.Choose, "sword"), answer(me.Choose, "shield") }).toEqual({ true, "Rejected" })
		sim.Run(1.1) -- allow for one log line per second
		expect({ answer(sim.Server.AskClient, alice, 1), answer(sim.Server.AskClient, alice, 2) }).toEqual({
			"sword",
			"BadResponse",
		})
		expect(Harness.PlayerState(sim, alice).Strikes).toEqual({})
		logs.Stop()
		local why = "HonestTypes.AskClient from Player1 (1) was dropped: its t.Wrap FromWire raised: no shield in stock"
		local lines = logs.Find("LISTENER_ERROR")
		expect({ #lines, contains(lines[2].Message, why) }).toEqual({ 2, true })
	end)

	it("drops the event on a client too, and says so", function()
		local sim, alice = start()
		local logs = Harness.Logs()
		local got = {}
		sim.As(alice).Tell.On(function(name)
			table.insert(got, name)
		end)
		sim.Server.Tell.Fire(alice, "shield")
		sim.Server.Tell.Fire(alice, "sword")
		Harness.Frames(sim, 30)
		logs.Stop()
		expect(got).toEqual({ "sword" })
		local lines = logs.Find("LISTENER_ERROR")
		expect(#lines).toBe(1)
		expect(
			contains(lines[1].Message, "HonestTypes.Tell was dropped: its t.Wrap FromWire raised: no shield in stock")
		).toBe(true)
	end)

	it("a t.Refine's check stays a High: the sender ran it too", function()
		local sim, alice, heard = start()
		local me = sim.As(alice)
		expect((pcall(me.Small.Fire, 11))).toBe(false)
		me.Small.Fire(5)
		stock.closed = true
		local result = outcome(sim, alice, heard)
		stock.closed = nil
		expect(result).toEqual({ { Range = 1 }, 8, {} })
	end)
end)

describe("a real ticket in the wrong place", function()
	it("strikes Low, whoever's and whatever it was for, and never cuts a player off", function()
		local sim, alice, heard = start(nil, 2)
		local bob = sim.Players[2]
		local issue = sim.ServerNet.Server.Issue
		local hers = issue(alice, "HonestTypesShop", nil, { Uses = 1000, Expires = 1000 })
		for _ = 1, 60 do
			-- Bob can receive Alice's ticket from the server.
			sim.As(bob).Buy.Fire(hers)
			-- Alice can spend her ticket on the wrong event.
			sim.As(alice).Trade.Fire(hers)
			sim.Run(1.1)
		end
		for _, player in { alice, bob } do
			local state = Harness.PlayerState(sim, player)
			expect({ state.Strikes, state.Quarantined }).toEqual({ { Ticket = 60 }, false })
			expect(sim.ServerNet.Server.Score(player) <= 24).toBe(true)
		end
		expect(heard).toEqual({})
		sim.As(alice).Buy.Fire(hers)
		Harness.Frames(sim, 10)
		expect(heard).toEqual({ "Buy" })
	end)

	it("strikes no one once its player has left", function()
		local sim, alice, heard = start(nil, 2)
		local bob = sim.Players[2]
		-- The server could share Bob's ticket with everyone before he leaves.
		local his = sim.ServerNet.Server.Issue(bob, "HonestTypesShop")
		sim.RemovePlayer(bob)
		sim.As(alice).Buy.Fire(his)
		sim.As(alice).Trade.Fire(his)
		expect(outcome(sim, alice, heard)).toEqual({ {}, 0, {} })
	end)

	it("a made-up one strikes High, also beside a real one", function()
		local sim, alice = start(nil, 2)
		local hers = sim.ServerNet.Server.Issue(alice, "HonestTypesShop")
		local bob = sim.Players[2]
		sim.As(bob).Buy.Fire(hers)
		sim.As(bob).Buy.Fire("ZZZZZZZZ")
		Harness.Frames(sim, 10)
		expect(sim.ServerNet.Server.Score(bob)).toBe(9)
	end)
end)

-- Either side can refuse these values. No player should earn a strike.
describe("values of every sort", function()
	local function sends(list: { { any } })
		local sim, alice, heard = start()
		local me = sim.As(alice)
		local taken = 0
		for _, send in list do
			taken += if pcall(me[send[1]].Fire, send[2]) then 1 else 0
			Harness.Frames(sim, 2)
		end
		local result = outcome(sim, alice, heard)
		expect({ result[1], result[2] }).toEqual({ {}, 0 })
		return taken, #heard
	end

	it("keys that round or clamp to one", function()
		expect({
			sends({
				{ "Clamped", { [70000] = 1, [80000] = 2, [65504] = 3 } },
				{ "Fractions", { [0.1] = true, [5] = true, [0.0999999999] = true } },
				{ "Angles", { [0] = true, [2 * math.pi] = true, [1e-9] = true } },
				{ "Singles", { [16777216] = true, [16777217] = true } },
			}),
		}).toEqual({ 0, 0 })
	end)

	it("text, stamps, dates and an Instance that goes away", function()
		local gone = Instance.new("Part")
		gone.Parent = arena
		local taken = sends({
			{ "Say", "line\nbreak\tand tab" },
			{ "Say", "\255\254 not text" },
			{ "Say", "bell \7 and null \0" },
			{ "Say", string.rep("\u{1F600}", 16) },
			{ "Plain", "<b>bold</b>" },
			{ "Stamp", 0 },
			{ "Stamp", 1e9 },
			{ "When", DateTime.fromUnixTimestampMillis(0) },
			{ "Maybe", nil },
			{ "Maybe", gone },
		})
		expect(taken).toBe(7)
		local sim, alice = start()
		sim.As(alice).Maybe.Fire(gone)
		gone:Destroy()
		Harness.Frames(sim, 30)
		expect(Harness.PlayerState(sim, alice).Strikes).toEqual({})
	end)

	it("loose values and choices", function()
		local part = Instance.new("Part")
		part.Parent = arena
		local deep, loop = {}, {}
		local at = deep
		for _ = 1, 20 do
			at.next = {}
			at = at.next
		end
		loop.self = loop
		local list = {}
		-- selene: allow(mixed_table, divide_by_zero, roblox_incorrect_color3_new_bounds)
		-- selene: allow(roblox_manual_fromscale_or_fromoffset)
		for _, value in
			{
				{ math.huge },
				{ 0 / 0 },
				{ -math.huge, 1e308, -0 },
				deep,
				loop,
				{ 1, 2, 3, x = 4 },
				{ [1.5] = 1, [-1] = 2, [2 ^ 53] = 3 },
				{ [1] = 1, [1000] = 2 },
				{ [true] = 1, [false] = 2 },
				{ Vector3.one, CFrame.identity, Color3.new(2, 2, 2), UDim2.new(1 / 0, 0, 0, 0) },
				{ part },
				{ [part] = 1 },
				{ buffer.create(10), "\255\254", "tab\tnew\nline", "nul\0", "<b>rich</b>" },
				{ ["\255"] = 1, [""] = 2 },
				{},
				{ Enum.Material.Wood, DateTime.fromUnixTimestampMillis(5) },
				0 / 0,
				math.huge,
				string.rep("x", 2990),
				table.create(600, 1),
				{ f = print },
				{ n = 2 ^ 63, m = -2 ^ 63, k = 1e-320 },
			}
		do
			table.insert(list, { "Loose", value })
		end
		for _, value in { 0 / 0, 1e39, -1e39, 3.5e38, "\255", "tab\t", 5, "abcdefgh" } do
			table.insert(list, { "Choice", value })
		end
		for _, send in { { "Kind", "d" }, { "Material", Enum.Material.Wood }, { "Material", Enum.KeyCode.A } } do
			table.insert(list, send)
		end
		local taken, heard = sends(list)
		expect({ taken > 12, heard }).toEqual({ true, taken })
	end)

	it("tickets used twice, expired, voided, forgotten, and kept across a new handshake", function()
		local sim, alice, heard = start()
		local me, issue = sim.As(alice), sim.ServerNet.Server.Issue
		local function ticket(options)
			return issue(alice, "HonestTypesShop", nil, options)
		end
		local twice, short, void, first = ticket(), ticket({ Expires = 0.05 }), ticket(), ticket()
		sim.ServerNet.Server.Void(void)
		me.Buy.Fire(twice)
		me.Buy.Fire(twice)
		Harness.Frames(sim, 30)
		for _ = 1, 300 do
			ticket()
		end
		local kept = ticket()
		for _, spent in { short, void, first } do
			me.Buy.Fire(spent)
		end
		SessionServer.Rehello(Harness.Server(sim), Harness.Session(sim, alice), Harness.Const.Rehello.InboundOverflow)
		me.Buy.Fire(kept)
		Harness.Frames(sim, 60)
		me.Buy.Fire(kept)
		expect(outcome(sim, alice, heard)).toEqual({ {}, 0, { "Buy", "Buy" } })
	end)
end)
