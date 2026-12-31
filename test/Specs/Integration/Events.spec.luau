--!nonstrict
-- The delivery modes differ in event ordering and targeting.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationEvents", {
	Seq = Net.ToServer(t.U16),
	Other = Net.ToServer(t.U8),
	Note = Net.ToClient(t.U16),
	Extra = Net.ToClient(t.U8),
	Tick = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Input = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
	Pos = Net.ToClient({ id = t.U8, x = t.F32 }, { Delivery = "Latest", LatestKey = "id" }),
	Aim = Net.ToServer({ x = t.F32 }, { Delivery = "Latest" }),
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
	Move = Net.ToServerArgs(function(position: Vector3, speed: number) end)(t.Vector3(), t.F32),
	-- selene: allow(unused_variable)
	Say = Net.ToClientArgs(function(who: Player, text: string, n: number) end)(t.Player, t.String(64), t.U8),
	Hit = Net.ToServer({ target = t.Instance.BasePart, damage = t.U16, crit = t.Bool }),
	Spot = Net.ToClient({ part = t.Instance.BasePart, label = t.String(16) }),
	Bare = Net.ToClient(t.String(32)),
	Poke = Net.ToClient(t.None),
	Knock = Net.ToServer(t.None),
	Blob = Net.ToClient(t.Buffer(65536)),
	Upload = Net.ToServer(t.Buffer(60000), { RateLimit = "Upload" }),
	Text = Net.ToClient(t.String(60000)),
	Chat = Net.Duplex(t.String(64)),
	Round = Net.ToClient(t.U8),
	Role = Net.ToClient(t.U8),
	Wide = Net.ToClient({ items = t.Array(t.U32, 200) }, { Broadcast = "Auto" }),
	Always = Net.ToClient(t.U8, { Broadcast = "Always" }),
	Mixed = Net.ToClient({ n = t.Optional(t.U8), tag = t.Enum("A", "B"), f = t.Float(0, 1, 1 / 255) }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function collect(face)
	local got = {}
	face.On(function(...)
		table.insert(got, table.pack(...))
	end)
	return got
end

local parts = {}
local function part(name)
	local p = parts[name]
	if p == nil then
		p = Instance.new("Part")
		p.Name = name
		p.Parent = workspace
		parts[name] = p
	end
	return p
end

for _, mode in Harness.Modes do
	describe(`events in Mode {mode}`, function()
		it("keeps reliable C2S order across different events", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local order = {}
			sim.Server.Seq.On(function(_, v)
				table.insert(order, "S" .. v)
			end)
			sim.Server.Other.On(function(_, v)
				table.insert(order, "O" .. v)
			end)
			local client = sim.As(alice)
			for i = 1, 20 do
				client.Seq.Fire(i)
				if i % 3 == 0 then
					client.Other.Fire(i)
				end
			end
			sim.Step(2)
			local expected = {}
			for i = 1, 20 do
				table.insert(expected, "S" .. i)
				if i % 3 == 0 then
					table.insert(expected, "O" .. i)
				end
			end
			expect(order).toEqual(expected)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("keeps reliable S2C order across events and frames", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local order = {}
			sim.As(alice).Note.On(function(v)
				table.insert(order, "N" .. v)
			end)
			sim.As(alice).Extra.On(function(v)
				table.insert(order, "E" .. v)
			end)
			for frame = 1, 3 do
				for i = 1, 5 do
					sim.Server.Note.Fire(alice, frame * 100 + i)
					sim.Server.Extra.Fire(alice, i)
				end
				sim.Step(1)
			end
			sim.Step(2)
			local expected = {}
			for frame = 1, 3 do
				for i = 1, 5 do
					table.insert(expected, "N" .. (frame * 100 + i))
					table.insert(expected, "E" .. i)
				end
			end
			expect(order).toEqual(expected)
		end)

		it("delivers unreliable events both ways", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local ticks = collect(sim.As(alice).Tick)
			local inputs = collect(sim.Server.Input)
			sim.Server.Tick.Fire(alice, 41)
			sim.As(alice).Input.Fire(42)
			sim.Step(2)
			expect(#ticks).toBe(1)
			expect(ticks[1][1]).toBe(41)
			expect(#inputs).toBe(1)
			expect(inputs[1][1]).toBe(alice)
			expect(inputs[1][2]).toBe(42)
		end)

		it("keeps only the newest value per LatestKey within a frame, both ways", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local pos = collect(sim.As(alice).Pos)
			local aims = collect(sim.Server.Aim)
			for i = 1, 5 do
				sim.Server.Pos.Fire(alice, { id = 1, x = i })
				sim.Server.Pos.Fire(alice, { id = 2, x = 10 * i })
				sim.As(alice).Aim.Fire({ x = i })
			end
			sim.Step(2)
			local byId = {}
			for _, entry in pos do
				byId[entry[1].id] = (byId[entry[1].id] or 0) + 1
				expect(entry[1].x).toBe(if entry[1].id == 1 then 5 else 50)
			end
			expect(byId[1]).toBe(1)
			expect(byId[2]).toBe(1)
			expect(#aims).toBe(1)
			expect(aims[1][2].x).toBe(5)
		end)

		it("carries tuple payloads both ways", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local moves = collect(sim.Server.Move)
			local says = collect(sim.As(bob).Say)
			sim.As(alice).Move.Fire(Vector3.new(1, 2, 3), 16.5)
			sim.Server.Say.Fire(bob, alice, "hello", 7)
			sim.Step(2)
			expect(#moves).toBe(1)
			expect(moves[1][1]).toBe(alice)
			expect(moves[1][2]).toEqual(Vector3.new(1, 2, 3))
			expect(moves[1][3]).toBe(16.5)
			expect(#says).toBe(1)
			expect(says[1].n).toBe(3)
			expect(says[1][1]).toBe(alice)
			expect(says[1][2]).toBe("hello")
			expect(says[1][3]).toBe(7)
		end)

		it("carries struct, bare and t.None payloads", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local hits = collect(sim.Server.Hit)
			local bare = collect(sim.As(alice).Bare)
			local pokes = collect(sim.As(alice).Poke)
			local knocks = collect(sim.Server.Knock)
			local mixed = collect(sim.As(alice).Mixed)
			sim.As(alice).Hit.Fire({ target = part("Target"), damage = 300, crit = false })
			sim.As(alice).Knock.Fire()
			sim.Server.Bare.Fire(alice, "plain string")
			sim.Server.Poke.Fire(alice)
			sim.Server.Mixed.Fire(alice, { n = nil, tag = "B", f = 0.5 })
			sim.Server.Mixed.Fire(alice, { n = 9, tag = "A", f = 1 })
			sim.Step(2)
			expect(#hits).toBe(1)
			expect(hits[1][2].target).toBe(part("Target"))
			expect(hits[1][2].damage).toBe(300)
			expect(hits[1][2].crit).toBe(false)
			expect(#knocks).toBe(1)
			expect(knocks[1][1]).toBe(alice)
			expect(knocks[1].n).toBe(1)
			expect(bare[1][1]).toBe("plain string")
			expect(#pokes).toBe(1)
			expect(pokes[1].n).toBe(0)
			expect(#mixed).toBe(2)
			expect(mixed[1][1].n).toBeNil()
			expect(mixed[1][1].tag).toBe("B")
			expect(math.abs(mixed[1][1].f - 0.5) <= 1 / 255).toBe(true)
			expect(mixed[2][1].n).toBe(9)
			expect(mixed[2][1].f).toBe(1)
		end)

		it("carries Duplex events both ways", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local toServer = collect(sim.Server.Chat)
			local toClient = collect(sim.As(alice).Chat)
			sim.As(alice).Chat.Fire("up")
			sim.Server.Chat.Fire(alice, "down")
			sim.Step(2)
			expect(toServer[1][2]).toBe("up")
			expect(toClient[1][1]).toBe("down")
		end)

		it("delivers reliable events fired before Ready once the handshake completes, in order", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
			local alice = sim.AddPlayer({ LoadDelay = 0.2 })
			local up = collect(sim.Server.Seq)
			local down = {}
			local client = sim.As(alice)
			client.Note.On(function(v)
				table.insert(down, v)
			end)
			for i = 1, 10 do
				client.Seq.Fire(i)
				sim.Server.Note.Fire(alice, i)
			end
			sim.Server.Tick.Fire(alice, 1)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")
			sim.Step(3)
			expect(#up).toBe(10)
			for i = 1, 10 do
				expect(up[i][2]).toBe(i)
			end
			expect(down).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 })
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("routes every targeted verb to exactly its targets", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 4 })
			local p = sim.Players
			local got = {}
			for _, player in p do
				got[player] = {}
				sim.As(player).Note.On(function(v)
					table.insert(got[player], v)
				end)
			end
			sim.Server.Note.FireAll(1)
			sim.Server.Note.FireList({ p[1], p[3], p[3] }, 2)
			sim.Server.Note.FireExcept(p[2], 3)
			sim.Server.Note.FireExcept({ p[1], p[4] }, 4)
			sim.Server.Note.FireFilter(function(player)
				return player == p[4]
			end, 5)
			local group = sim.ServerNet.Group("IntegrationEventsTeam")
			group:Add(p[2])
			group:Add(p[4])
			sim.Server.Note.FireGroup(group, 6)
			sim.Step(2)
			expect(got[p[1]]).toEqual({ 1, 2, 3 })
			expect(got[p[2]]).toEqual({ 1, 4, 6 })
			expect(got[p[3]]).toEqual({ 1, 2, 3, 4 })
			expect(got[p[4]]).toEqual({ 1, 3, 5, 6 })
		end)

		it("fires to the players near a point with Net.Near", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 3 })
			local p = sim.Players
			FakePlayer.SetPosition(p[1], Vector3.new(0, 0, 0))
			local character, root = Instance.new("Model"), Instance.new("Part")
			root.Name, root.Position, root.Parent = "HumanoidRootPart", Vector3.new(30, 0, 0), character
			p[2].Character = character
			FakePlayer.SetPosition(p[3], nil)
			local got = {}
			for _, player in p do
				got[player] = 0
				sim.As(player).Note.On(function()
					got[player] += 1
				end)
			end
			sim.Server.Note.FireFilter(sim.ServerNet.Near(Vector3.new(5, 0, 0), 10), 1)
			sim.Server.Note.FireFilter(sim.ServerNet.Near(Vector3.new(5, 0, 0), 100), 2)
			sim.Step(2)
			expect(got[p[1]]).toBe(2)
			expect(got[p[2]]).toBe(1)
			expect(got[p[3]]).toBe(0)
		end)

		it("carries Instance refs both ways, with binding tags, and fake players as t.Player", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local spots = collect(sim.As(bob).Spot)
			local hits = collect(sim.Server.Hit)
			local says = collect(sim.As(alice).Say)
			sim.Server.Spot.FireAll({ part = part("A"), label = "a" })
			sim.Server.Spot.Fire(bob, { part = part("B"), label = "b" })
			sim.As(alice).Hit.Fire({ target = part("B"), damage = 1, crit = true })
			sim.Server.Say.Fire(alice, bob, "hi", 1)
			sim.Step(2)
			expect(#spots).toBe(2)
			expect(spots[1][1].part).toBe(part("A"))
			expect(spots[2][1].part).toBe(part("B"))
			expect(hits[1][2].target).toBe(part("B"))
			expect(says[1][1]).toBe(bob)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("drops an event whose Instance is gone, without a strike", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local doomed = Instance.new("Part")
			doomed.Name = "Doomed"
			doomed.Parent = workspace
			local hits = collect(sim.Server.Hit)
			sim.As(alice).Hit.Fire({ target = doomed, damage = 1, crit = true })
			doomed.Parent = nil
			sim.Step(2)
			expect(#hits).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("fragments and reassembles big records on R (C2S and S2C)", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local up = collect(sim.Server.Upload)
			local down = collect(sim.As(alice).Blob)
			local payloadUp = Harness.Noise(40000, 1)
			local payloadDown = Harness.Noise(50000, 2)
			sim.As(alice).Upload.Fire(payloadUp)
			sim.Server.Blob.Fire(alice, payloadDown)
			sim.Step(20)
			expect(#up).toBe(1)
			expect(buffer.tostring(up[1][2])).toBe(buffer.tostring(payloadUp))
			expect(#down).toBe(1)
			expect(buffer.tostring(down[1][1])).toBe(buffer.tostring(payloadDown))
			expect(Harness.PlayerState(sim, alice).Memory).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("broadcasts a big record once on B through FRAG to every player", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 3 })
			-- The payload alone fills 64 KB. Framing pushes the record over the limit.
			local payload = Harness.Noise(65536, 3)
			local frames = Harness.CaptureS2C(sim, sim.Players[1], "B")
			local got = {}
			for _, player in sim.Players do
				got[player] = collect(sim.As(player).Blob)
			end
			sim.Server.Blob.FireAll(payload)
			sim.Step(20)
			for _, player in sim.Players do
				expect(#got[player]).toBe(1)
				expect(buffer.tostring(got[player][1][1])).toBe(buffer.tostring(payload))
			end
			-- Each B frame needs sealing just once for all players.
			expect(#frames >= 2).toBe(true)
		end)

		it("sends a FireAll of a small record as unicast copies and a big one on B", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice = sim.Players[1]
			local bFrames = Harness.CaptureS2C(sim, alice, "B")
			local notes = collect(sim.As(alice).Note)
			sim.Server.Note.FireAll(5)
			sim.Step(2)
			expect(#notes).toBe(1)
			expect(#bFrames).toBe(0)
			local wide = collect(sim.As(alice).Wide)
			local items = table.create(150, 0)
			for i = 1, 150 do
				items[i] = i * 1000
			end
			sim.Server.Wide.FireAll({ items = items })
			sim.Step(2)
			expect(#wide).toBe(1)
			expect(wide[1][1].items).toEqual(items)
			expect(#bFrames >= 1).toBe(true)
			local always = collect(sim.As(alice).Always)
			local before = #bFrames
			sim.Server.Always.FireAll(3)
			sim.Step(2)
			expect(always[1][1]).toBe(3)
			expect(#bFrames > before).toBe(true)
		end)

		it("orderexact: a FireAll then a unicast in one frame arrive in fire order", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 3 })
			local order = {}
			for _, player in sim.Players do
				order[player] = {}
				sim.As(player).Round.On(function(v)
					table.insert(order[player], "Round" .. v)
				end)
				sim.As(player).Role.On(function(v)
					table.insert(order[player], "Role" .. v)
				end)
			end
			for round = 1, 3 do
				sim.Server.Round.FireAll(round)
				for i, player in sim.Players do
					sim.Server.Role.Fire(player, i)
				end
				sim.Step(1)
			end
			sim.Step(2)
			for i, player in sim.Players do
				expect(order[player]).toEqual({
					"Round1",
					"Role" .. i,
					"Round2",
					"Role" .. i,
					"Round3",
					"Role" .. i,
				})
			end
		end)
	end)
end

describe("namespaces", function()
	local Game = Net.Define("IntegrationEventsGame", {
		Combat = {
			Hit = Net.ToServer({ damage = t.U16 }),
			Effects = { Spark = Net.ToClient(t.Vector3()) },
		},
		Shop = { Buy = Net.Call(t.U8, t.Bool), Stock = Net.Value(t.U16) },
		Hot = Net.ToServer(t.U8, { Hot = true }),
	})

	it("builds nested faces and routes every member of every namespace", function()
		local sim = track.Loopback(Game, { Mode = "Integrity" })
		local alice = sim.Players[1]
		-- Check each direction separately because the first to arrive depends on
		-- whether the server rested in the previous frame.
		local onServer, onClient = {}, {}
		sim.Server.Combat.Hit.On(function(_, hit)
			table.insert(onServer, "hit" .. hit.damage)
		end)
		sim.Server.Hot.On(function(_, v)
			table.insert(onServer, "hot" .. v)
		end)
		sim.Server.Shop.Buy.Handle(function(_, item)
			return item < 10
		end)
		local client = sim.As(alice)
		client.Combat.Effects.Spark.On(function(v)
			table.insert(onClient, "spark" .. v.X)
		end)
		client.Combat.Hit.Fire({ damage = 7 })
		client.Hot.Fire(3)
		sim.Server.Combat.Effects.Spark.Fire(alice, Vector3.new(2, 0, 0))
		sim.Server.Shop.Stock.Set(12)
		sim.Step(2)
		expect(onServer).toEqual({ "hit7", "hot3" })
		expect(onClient).toEqual({ "spark2" })
		expect(client.Shop.Stock.Get()).toBe(12)
		expect(sim.Await(function()
			return client.Shop.Buy.Invoke(4)
		end)).toBe(true)
		sim.Forge(alice, "Combat.Hit", { damage = 9 })
		sim.Step()
		expect(onServer[3]).toBe("hit9")
		expect(#sim.Violations(alice)).toBe(0)
		expect(function()
			local _ = sim.Server.Combat.Hti
		end).toThrow("did you mean 'Hit'")
	end)
end)

describe("rotation with paced broadcasts", function()
	for _, mode in Harness.Modes do
		it(`delivers big paced FireAlls intact when the group key rotates mid-backlog (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local payloads = {}
			for i = 1, 6 do
				payloads[i] = Harness.Noise(50000, 20 + i)
			end
			local got = {}
			for _, player in sim.Players do
				got[player] = {}
				sim.As(player).Blob.On(function(b)
					table.insert(got[player], buffer.tostring(b))
				end)
			end
			for i = 1, 6 do
				-- The 300 KB send spans many Heartbeats.
				sim.Server.Blob.FireAll(payloads[i])
			end
			sim.ServerNet.Server.RotateGroupKey()
			Harness.Frames(sim, 1)
			sim.ServerNet.Server.RotateGroupKey()
			sim.Run(15)
			for _, player in sim.Players do
				expect(#got[player]).toBe(6)
				for i = 1, 6 do
					expect(got[player][i] == buffer.tostring(payloads[i])).toBe(true)
				end
				expect(Harness.Security(Harness.Client(sim, player)).DecodeFailures.Structural).toBe(0)
			end
		end)
	end
end)

describe("big broadcasts in debt and the smaller ones behind them", function()
	for _, mode in Harness.Modes do
		it(`a big FireAll leaves with the smaller one behind it, in fire order (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local order = {}
			for _, player in sim.Players do
				order[player] = {}
				sim.As(player).Blob.On(function(b)
					table.insert(order[player], buffer.len(b))
				end)
				sim.As(player).Always.On(function(n)
					table.insert(order[player], n)
				end)
			end
			-- Two 50 KB broadcasts put the 64 KB burst in debt, so the third waits
			-- about a second for credit.
			for i = 1, 3 do
				sim.Server.Blob.FireAll(Harness.Noise(50000 + i, i))
			end
			Harness.Frames(sim, 3)
			for _, player in sim.Players do
				expect(order[player]).toEqual({ 50001, 50002 })
			end
			sim.Server.Always.FireAll(7)
			Harness.Frames(sim, 2)
			for _, player in sim.Players do
				expect(order[player]).toEqual({ 50001, 50002, 50003, 7 })
			end
		end)
	end

	it("a backlog of big FireAlls ahead of a smaller one leaves a frame a Heartbeat", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local alice = sim.Players[1]
		local order = {}
		sim.As(alice).Blob.On(function(b)
			table.insert(order, buffer.len(b))
		end)
		sim.As(alice).Always.On(function(n)
			table.insert(order, n)
		end)
		local frames = Harness.CaptureS2C(sim, alice, "B")
		-- Of the 300 KB total, the first two broadcasts can leave on the initial burst.
		for i = 1, 6 do
			sim.Server.Blob.FireAll(Harness.Noise(50000 + i, i))
		end
		Harness.Frames(sim, 1)
		sim.Server.Always.FireAll(7)
		local sent = #frames
		for _ = 1, 4 do
			Harness.Frames(sim, 1)
			expect(#frames - sent).toBe(1)
			sent = #frames
		end
		Harness.Frames(sim, 1)
		expect(order).toEqual({ 50001, 50002, 50003, 50004, 50005, 50006, 7 })
	end)

	it("a big record no frame can carry is dropped without taking the flush's frame in debt", function()
		local Mixed = Net.Define("IntegrationEventsUnsendable", {
			Blob = Net.ToClient(t.Buffer(60000), { Broadcast = "Always" }),
			Heavy = Net.ToClient({ pad = t.Buffer(20000), gen = t.Unknown(4096) }, { Broadcast = "Always" }),
		})
		local sim = track.Loopback(Mixed, { Mode = "Off", Config = { Server = { Limits = { MaxRelFrame = 1024 } } } })
		local alice = sim.Players[1]
		local session = Harness.Session(sim, alice)
		local frames = Harness.CaptureS2C(sim, alice, "B")
		session.Bucket.Tokens, session.Bucket.Last = -100, Harness.Server(sim).Clock.Now()
		local gen = {}
		for i = 1, 300 do
			gen[i] = {}
		end
		sim.Server.Blob.FireAll(buffer.create(15000))
		sim.Server.Heavy.FireAll({ pad = buffer.create(20000), gen = gen })
		sim.Server.Blob.FireAll(buffer.create(60000))
		sim.Server.Blob.FireAll(buffer.create(1))
		sim.ServerNet.Flush()
		expect(#frames).toBe(2)
		expect(Harness.Server(sim).Sched.BStream.Count).toBe(0)
	end)
end)

-- Join the captured frames to look for plaintext and count all wire bytes.
local function joined(frames: { buffer }): (string, number)
	local chunks, total = {}, 0
	for _, frame in frames do
		table.insert(chunks, buffer.tostring(frame))
		total += buffer.len(frame)
	end
	return table.concat(chunks), total
end

describe("big records, signed in clear (Mode Integrity)", function()
	it("a big S2C record arrives exactly; its frames carry the text in clear for the engine's zstd", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local text = string.rep("Signet signs repetitive text in clear. ", 1200)
		local got = collect(sim.As(alice).Text)
		local frames = Harness.CaptureS2C(sim, alice, "R")
		sim.Server.Text.Fire(alice, text)
		sim.Step(10)
		expect(#got).toBe(1)
		expect(got[1][1]).toBe(text)
		local bytes, wire = joined(frames)
		-- Signet neither compresses nor encrypts the text. FRAG splits the plaintext
		-- and each frame adds seq16 and a tag.
		expect(wire >= #text).toBe(true)
		expect((string.find(bytes, "Signet signs repetitive text in clear. ", 1, true))).never.toBeNil()
	end)

	it("a big broadcast arrives exactly once at every player, in clear on the B lane", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 3 })
		local text = string.rep("broadcast me ", 4000)
		local got = {}
		for _, player in sim.Players do
			got[player] = collect(sim.As(player).Text)
		end
		local frames = Harness.CaptureS2C(sim, sim.Players[1], "B")
		sim.Server.Text.FireAll(text)
		sim.Step(10)
		for _, player in sim.Players do
			expect(#got[player]).toBe(1)
			expect(got[player][1][1]).toBe(text)
		end
		local bytes, wire = joined(frames)
		expect(wire >= #text).toBe(true)
		expect((string.find(bytes, "broadcast me broadcast me", 1, true))).never.toBeNil()
	end)

	it("paces a backlog of big broadcasts by the budget instead of sending it in one Heartbeat", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local payload = Harness.Noise(50000, 9)
		local got = 0
		sim.As(sim.Players[1]).Blob.On(function()
			got += 1
		end)
		local frames = Harness.CaptureS2C(sim, sim.Players[1], "B")
		-- Together the sends total 300 KB, almost five times the 64 KB burst.
		for _ = 1, 6 do
			sim.Server.Blob.FireAll(payload)
		end
		Harness.Frames(sim, 1)
		local first = 0
		for _, frame in frames do
			first += buffer.len(frame)
		end
		expect(first <= 65536 + 65536).toBe(true)
		Harness.StepUntil(sim, function()
			return got == 6
		end, 60 * 15, "every paced broadcast")
	end)

	it("a big C2S upload arrives exactly in clear frames", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local payload = buffer.fromstring(string.rep("abcdefgh", 4000))
		local up = collect(sim.Server.Upload)
		local frames = Harness.CaptureC2S(sim, alice, "R")
		sim.As(alice).Upload.Fire(payload)
		sim.Step(10)
		expect(#up).toBe(1)
		expect(buffer.tostring(up[1][2])).toBe(buffer.tostring(payload))
		local bytes, wire = joined(frames)
		expect(wire >= buffer.len(payload)).toBe(true)
		expect((string.find(bytes, "abcdefghabcdefgh", 1, true))).never.toBeNil()
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("FireAll of a small Latest struct, encoded straight into its slot", function()
	local Direct = Net.Define("IntegrationEventsDirect", {
		Pair = Net.ToClient({ a = t.U16, b = t.U16 }, { Delivery = "Latest", OnInvalid = "Drop" }),
		Pos = Net.ToClient({ id = t.U16, x = t.U16 }, { Delivery = "Latest", LatestKey = "id", OnInvalid = "Drop" }),
	})

	it("keeps the frame's waiting value whole when a later one fails to encode part way", function()
		local sim = track.Loopback(Direct, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local pairs = collect(sim.As(alice).Pair)
		sim.Step(2)
		sim.Server.Pair.FireAll({ a = 1, b = 1 })
		sim.Server.Pair.FireAll({ a = 2, b = "bad" })
		sim.Server.Pair.FireAll({ a = "bad", b = 2 })
		sim.Step(2)
		expect(#pairs).toBe(1)
		expect(pairs[1][1]).toEqual({ a = 1, b = 1 })
	end)

	it("makes no room for a new key whose value fails to encode", function()
		local sim = track.Loopback(Direct, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = collect(sim.As(alice).Pos)
		sim.Step(2)
		for id = 1, 1024 do -- Caps.LatestKeys
			sim.Server.Pos.FireAll({ id = id, x = id })
		end
		sim.Server.Pos.FireAll({ id = 2000, x = "bad" })
		sim.Step(30)
		local ids = {}
		for _, entry in got do
			ids[entry[1].id] = entry[1].x
		end
		local missing = 0
		for id = 1, 1024 do
			if ids[id] ~= id then
				missing += 1
			end
		end
		expect(missing).toBe(0)
		expect(ids[2000]).toBeNil()
	end)
end)
