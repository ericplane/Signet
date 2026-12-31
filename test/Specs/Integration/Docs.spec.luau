--!nonstrict
-- The guide examples run against the definitions in the documentation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Docs = script.Parent.Docs

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("docs/guide/recipes/scribe-transport.md", function()
	it("defines at require time and carries its largest buffers both ways", function()
		local ScribeTransport = require(Docs.ScribeTransport)
		local sim = track.Loopback(ScribeTransport, { Players = 1 })
		local alice = sim.Players[1]
		local up, down = {}, {}
		sim.Server.Up.On(function(player, bytes)
			table.insert(up, { player, buffer.len(bytes) })
		end)
		sim.As(alice).Down.On(function(bytes)
			table.insert(down, buffer.len(bytes))
		end)
		-- MaxFrameBytes is the largest buffer Scribe hands to the transport.
		sim.As(alice).Up.Fire(buffer.create(16382))
		sim.Server.Down.Fire(alice, buffer.create(16382))
		sim.Server.Down.FireAll(buffer.create(16382))
		sim.Run(2)
		expect(up).toEqual({ { alice, 16382 } })
		expect(down).toEqual({ 16382, 16382 })
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("sits exactly at the Upload threshold the recipe documents", function()
		-- One more byte makes the client-to-server event require the Upload rate limit.
		local ok, err = pcall(Net.Define, "IntegrationDocsScribeOver", {
			Up = Net.ToServer(t.Buffer(16383), { RateLimit = { PerSecond = 30, Burst = 60 } }),
		})
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("can encode to 16,385 B; client->server events above 16,384 B need RateLimit")
	end)
end)

describe("docs/guide/recipes/common-cases.md", function()
	local Dungeon = require(Docs.Dungeon)
	local function newSim()
		local sim = track.Loopback(Dungeon.Define, { Players = 1 })
		sim.Step(10)
		local sent = {}
		local transport = sim._ServerRuntime.Transport
		local fire = transport.FireClient
		transport.FireClient = function(lane, player, b, ...)
			table.insert(sent, buffer.len(b))
			return fire(lane, player, b, ...)
		end
		return sim, sim.Players[1], sent
	end

	it("sends the hits of one frame in one remote call of the documented size", function()
		local sim, alice, sent = newSim()
		local got = 0
		sim.As(alice).Damage.On(function()
			got += 1
		end)
		for _, case in { { 1, 5 }, { 10, 44 }, { 50, 204 }, { 200, 804 } } do
			for i = 1, case[1] do
				sim.Server.Damage.Fire(alice, { target = i, amount = 12, crit = i % 5 == 0 })
			end
			sim.Step(2)
			expect(sent).toEqual({ case[2] })
			expect(got).toBe(case[1])
			table.clear(sent)
			got = 0
		end
	end)

	it("sends an item as its id and a color in two bytes", function()
		local sim, alice, sent = newSim()
		local items, colors = {}, {}
		sim.As(alice).Dropped.On(function(item)
			table.insert(items, item)
		end)
		sim.As(alice).Painted.On(function(color)
			table.insert(colors, color)
		end)
		sim.Server.Dropped.Fire(alice, Dungeon.Items.Sword)
		sim.Step(2)
		sim.Server.Painted.Fire(alice, Color3.new(1, 0, 1))
		sim.Step(2)
		expect(sent).toEqual({ 3, 3 })
		expect(items[1]).toBe(Dungeon.Items.Sword) -- same table by identity
		expect(colors[1]).toEqual(Color3.new(1, 0, 1))
	end)

	it("patches one slot of an inventory and sends an enemy that moved twice once", function()
		local sim, alice, sent = newSim()
		local changed, moves = nil, {}
		sim.Server.Inventory.SetFor(alice, { [9] = { kind = 1, count = 1 }, [8] = { kind = 2, count = 5 } })
		sim.Step(2)
		sim.As(alice).Inventory.Observe(function(_, _, keys)
			changed = if keys then table.clone(keys) else nil
		end)
		sim.As(alice).Moved.On(function(state)
			table.insert(moves, state)
		end)
		table.clear(sent)
		sim.Server.Inventory.PatchFor(alice, { [4] = { kind = 3, count = 12 } }, { 9 })
		sim.Step(2)
		table.sort(changed)
		expect(changed).toEqual({ 4, 9 })
		expect(sim.As(alice).Inventory.Get()).toEqual({ [4] = { kind = 3, count = 12 }, [8] = { kind = 2, count = 5 } })
		expect(#sent).toBe(1)
		expect(sent[1] < 24).toBe(true)
		sim.Server.Moved.FireAllEach({ { id = 1, position = Vector3.zero } })
		sim.Server.Moved.FireAllEach({ { id = 1, position = Vector3.one } })
		sim.Step(3)
		expect(#moves).toBe(1)
		expect(moves[1].position).toEqual(Vector3.one)
	end)
end)

describe("docs/guide/recipes/common-cases.md: enemies that move", function()
	local Dungeon, play = require(Docs.Dungeon).Define, require(Docs.Enemies)

	-- Run the drawing recipe for one client with test models, a clock and a
	-- simulated PreRender.
	local function watch(sim, player)
		local screen = { Models = 0, Moves = 0 }
		local function template(kind)
			local function clone()
				local model = { Kind = kind }
				function model.SetAttribute(_, name, value)
					model[name] = value
				end
				function model.PivotTo(_, cframe)
					screen.Moves += 1
					model.At = cframe.Position
				end
				function model.Destroy()
					model.Parent = nil
					screen.Models -= 1
				end
				screen.Models += 1
				return model
			end
			return { Clone = clone }
		end
		local preRender = {}
		function preRender.Connect(_, render)
			screen.Render = render
		end
		local clock = {
			clock = function()
				return Harness.MockNet.Now(sim._MockNet)
			end,
		}
		screen.Enemies = play(
			sim.As(player),
			{ template(1), template(2) },
			{ PreRender = preRender },
			"workspace",
			clock
		)
		return screen
	end

	-- Send positions 20 times a second and draw 60 frames a second.
	local function run(sim, screens, positions, seconds: number, each)
		for frame = 1, seconds * 60 do
			if frame % 3 == 1 then
				for _, state in positions do
					state.position += state.step or Vector3.zero
				end
				sim.Server.Moved.FireAllEach(positions)
			end
			Harness.Frames(sim, 1)
			for _, screen in screens do
				screen.Render()
			end
			if each ~= nil then
				each()
			end
		end
	end

	it("glides from one position to the next through jitter and loss", function()
		local sim = track.Loopback(Dungeon, {
			Players = 1,
			Seed = 5,
			Conditions = { Latency = 0.05, Jitter = 0.03, Loss = 0.05 },
		})
		local positions, list = {}, {}
		for id = 1, 20 do
			positions[id] = { id = id, position = Vector3.new(0, 0, id * 4), step = Vector3.new(16 / 20, 0, 0) }
			list[id] = { kind = 1 + id % 2, health = 100, at = positions[id].position }
		end
		sim.Server.Enemies.Patch(list)
		local screen = watch(sim, sim.Players[1])
		run(sim, { screen }, positions, 1)
		expect(screen.Models).toBe(20)
		local last, steps = {}, {}
		run(sim, { screen }, positions, 10, function()
			for id, enemy in screen.Enemies do
				local x = enemy.model.At.X
				if last[id] ~= nil then
					table.insert(steps, (x - last[id]) / (16 / 60))
				end
				last[id] = x
			end
		end)
		table.sort(steps)
		local n = #steps
		expect(n).toBe(599 * 20)
		-- One unit is the distance travelled in one frame. Snapping to each update
		-- would give two steps of zero followed by a step of three.
		expect(steps[1] >= 0 and steps[n] < 2).toBe(true)
		expect(steps[n // 100] > 0.5 and steps[n * 99 // 100] < 1.5).toBe(true)
		-- Allow for the 0.1 second drawing delay plus network travel time.
		expect(positions[1].position.X - last[1] < 16 * 0.25).toBe(true)
	end)

	it("adds, marks and removes them, also for a player who joins later", function()
		local sim = track.Loopback(Dungeon, { Players = 1, Conditions = { Latency = 0.05 } })
		local function at(x: number)
			return Vector3.new(x, 0, 0)
		end
		local positions = {
			{ id = 1, position = at(0), step = at(0.5) },
			{ id = 2, position = at(40) },
			{ id = 3, position = at(80) },
		}
		for _, enemy in positions do
			sim.Server.Enemies.Patch({ [enemy.id] = { kind = 1, health = 100, at = enemy.position } })
		end
		local first = watch(sim, sim.Players[1])
		run(sim, { first }, positions, 1)
		expect(first.Models).toBe(3)
		expect(first.Enemies[3].model.At).toEqual(at(80))

		-- The second model walks ten studs, takes damage and stops. The third dies.
		positions[2].step = at(1)
		run(sim, { first }, positions, 0.5)
		positions[2].step = nil
		sim.Server.Enemies.Patch({ [2] = { kind = 1, health = 40, at = positions[2].position } })
		positions[2].position += at(5)
		sim.Server.Enemies.Patch({}, { 3 })
		positions[3] = nil
		local third = first.Enemies[3].model
		run(sim, { first }, positions, 4)
		expect({ first.Models, first.Enemies[2].model.Health }).toEqual({ 2, 40 })
		expect(third.Parent).toBe(nil)
		expect(first.Enemies[2].model.At).toEqual(at(55))

		local second = watch(sim, sim.AddPlayer({ UserId = 77 }))
		run(sim, { first, second }, positions, 0.5)
		expect(second.Models).toBe(2)
		expect(second.Enemies[2].model.Health).toBe(40)
		run(sim, { first, second }, positions, 1)
		expect(second.Enemies[2].model.At).toEqual(at(55))
		expect(second.Enemies[1].model.At).toEqual(first.Enemies[1].model.At)
	end)

	it("fits the documented number of them in a player's budget", function()
		local sim = track.Loopback(Dungeon, { Players = 1 })
		local bytes = 0
		local transport = sim._ServerRuntime.Transport
		for _, verb in { "FireClient", "FireAllClients" } do
			local fire = transport[verb]
			transport[verb] = function(lane, a, b, ...)
				bytes += buffer.len(if verb == "FireClient" then b else a)
				return fire(lane, a, b, ...)
			end
		end
		local positions = {}
		for id = 1, 60 do
			positions[id] = { id = id, position = Vector3.new(id, 5, id), step = Vector3.new(0.7, 0, 0.3) }
		end
		run(sim, {}, positions, 1)
		bytes = 0
		run(sim, {}, positions, 4)
		local each = bytes / 4 / #positions
		expect(math.round(32768 / each / 10) * 10).toBe(130)
	end)

	it("leaves models alone that do not move, and takes a list that comes again", function()
		local sim = track.Loopback(Dungeon, { Players = 1 })
		local LAST = 16777215 -- largest t.U24
		local function entry(health: number)
			return { kind = 1, health = health, at = Vector3.new(health, 0, 0) }
		end
		local positions = { { id = 65536, position = Vector3.new(9, 0, 0) }, { id = LAST, position = Vector3.zero } }
		sim.Server.Enemies.Set({ [1] = entry(1), [65536] = entry(9), [LAST] = entry(5) })
		local screen = watch(sim, sim.Players[1])
		run(sim, { screen }, positions, 0.5)
		-- Each model gets one placement. One glides for 0.1 seconds, which takes 6 to 8
		-- frames depending on clock rounding.
		local moves = screen.Moves
		expect(screen.Models).toBe(3)
		expect(moves >= 3 + 6 and moves <= 3 + 8).toBe(true)
		expect(screen.Enemies[LAST].model.At).toEqual(Vector3.zero)
		run(sim, { screen }, positions, 2) -- one refresh per model per second
		expect(screen.Moves).toBe(moves)

		sim.Server.Enemies.Set({ [65536] = entry(8), [LAST] = entry(4) })
		run(sim, { screen }, positions, 0.5)
		expect({ screen.Models, screen.Moves, screen.Enemies[1] }).toEqual({ 2, moves })
		expect({ screen.Enemies[65536].model.Health, screen.Enemies[LAST].model.Health }).toEqual({ 8, 4 })
	end)
end)

describe("docs/guide/recipes/common-cases.md: games", function()
	local Games = require(Docs.Games)
	local shared = { Shared = { Net = {} } }

	it("keeps a leaderboard that costs nothing while nobody's coins change", function()
		local sim = track.Loopback(Games.Board, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local coins, seen = { [alice] = 5, [bob] = 9 }, {}
		sim.As(alice).Top.Observe(function(rows)
			table.insert(seen, rows)
		end)
		local update = Games.PlayBoard(sim.Server, coins)
		update()
		sim.Step(2)
		update()
		sim.Step(2)
		expect(seen).toEqual({ {}, { { name = bob.Name, coins = 9 }, { name = alice.Name, coins = 5 } } })
		for i = 1, 12 do
			coins[{ Name = "P" .. i }] = 100 + i
		end
		update()
		sim.Step(2)
		expect({ #seen[3], seen[3][1].name }).toEqual({ 10, "P12" })
	end)

	it("plays a round: a joiner sees the phase, a player has one vote, the winner is told to all", function()
		local sim = track.Loopback(Games.Round, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local players = {
			GetPlayers = function()
				return sim.Players
			end,
			PlayerRemoving = {
				Connect = function(_, fn)
					sim.OnPlayerRemoving(fn)
				end,
			},
		}
		local rounds, won, played = {}, {}, nil
		function rounds.Winner(list)
			played = list
			return list[1]
		end
		sim.As(bob).Won.On(function(name)
			table.insert(won, name)
		end)
		sim.Spawn(Games.PlayRound, shared, function()
			return sim
		end, sim.ServerNet, players, rounds, { wait = sim.Wait })
		sim.As(alice).Vote.Fire("castle") -- too early in the lobby
		sim.Run(16)
		sim.As(alice).Vote.Fire("castle")
		sim.As(alice).Vote.Fire("forest")
		sim.As(bob).Vote.Fire("forest")
		sim.Run(1)
		expect(sim.As(alice).Votes.Get()).toEqual({ castle = 0, forest = 2 })
		sim.Run(10)
		local carol = sim.AddPlayer()
		sim.Run(1)
		local state = sim.As(carol).State.Get()
		expect(state.phase).toBe("play")
		local left = state.endsAt - sim.ClientNet(carol).Now()
		expect(left > 110 and left < 120).toBe(true)
		sim.Run(120)
		-- Carol must wait for the next round.
		expect(#played).toBe(2)
		expect(won).toEqual({ played[1].Name })
		expect(sim.As(carol).State.Get().phase).toBe("lobby")
	end)

	it("counts ammo on the server, refuses a shot too soon or while reloading, and tells the others", function()
		local sim = track.Loopback(Games.Bow, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local taken, tracers, markers = 0, 0, 0
		sim.Spawn(Games.PlayBow, shared, function()
			return sim
		end, {
			Take = function(player, amount)
				expect(player).toBe(bob)
				taken += amount
			end,
		}, { wait = sim.Wait })
		sim.As(bob).Shot.On(function(shot)
			expect(shot.by).toBe(alice)
			tracers += 1
		end)
		sim.As(alice).Shot.On(function()
			tracers += 100
		end)
		sim.As(alice).Marker.On(function()
			markers += 1
		end)
		local bow = sim.As(alice)
		-- The simulation clock and LastAccepted both start at zero.
		sim.Run(1)
		bow.Shoot.Fire({ target = bob, at = Vector3.one })
		bow.Shoot.Fire({ target = bob, at = Vector3.one }) -- immediate repeat refused
		sim.Run(0.3)
		expect({ bow.Ammo.Get(), taken, tracers, markers }).toEqual({ 5, 34, 1, 1 })
		for _ = 1, 7 do
			bow.Shoot.Fire({ at = Vector3.one })
			sim.Run(0.3)
		end
		expect({ bow.Ammo.Get(), tracers }).toEqual({ 0, 6 })
		bow.Reload.Fire()
		bow.Reload.Fire()
		sim.Run(1)
		bow.Shoot.Fire({ at = Vector3.one }) -- still reloading
		sim.Run(1)
		expect({ bow.Ammo.Get(), tracers }).toEqual({ 6, 6 })
		expect(sim.As(bob).Ammo.Get()).toBe(6)
	end)
end)

describe("docs/guide/calls.md: a purchase that keeps its key", function()
	it("buys once for a key, on any server, and refuses an item it does not know", function()
		local saved = { Coins = 50, Items = { ["12"] = 2 }, Bought = {} }
		local catalog = { [12] = { id = 12, name = "Stone", rarity = "common", price = 3 } }
		local PlayerData, Store = {}, {}
		function PlayerData.Get()
			return saved
		end
		function Store.Describe(id: number)
			return { id = id, name = catalog[id].name, rarity = catalog[id].rarity }
		end
		local function server()
			local sim = track.Loopback(require(Docs.Shop), { Players = 1 })
			local function requireShop()
				return sim
			end
			require(Docs.Purchase)({ Shared = { Net = {} } }, requireShop, Net, catalog, PlayerData, Store)
			return function(item: number, qty: number, key: string)
				return sim.Await(function()
					return sim.As(sim.Players[1]).Buy.Invoke({ item = item, qty = qty }, { Key = key })
				end)
			end
		end
		local buy = server()
		local bought = buy(12, 4, "first")
		expect(bought).toEqual({
			Ok = true,
			Value = { coins = 38, item = { id = 12, name = "Stone", rarity = "common" } },
		})
		-- A lost reply makes the player retry on a different server.
		buy = server()
		expect(buy(12, 4, "first")).toEqual(bought)
		expect({ saved.Coins, saved.Items }).toEqual({ 38, { ["12"] = 6 } })
		expect(buy(13, 1, "second")).toEqual({ Ok = false, Error = "unknown-item" })
		expect(buy(12, 99, "third")).toEqual({ Ok = false, Error = "not-enough-coins" })
		expect(saved).toEqual({ Coins = 38, Items = { ["12"] = 6 }, Bought = { "first" } })
	end)
end)

describe("docs/guide/security.md", function()
	it("runs the decoy members example: decoys quarantine at once, the real member keeps working", function()
		local Admin = require(Docs.Admin)
		local sim = track.Loopback(Admin, { Players = 3, Config = { Server = { Policy = "Report" } } })
		local honest, caller, firer = sim.Players[1], sim.Players[2], sim.Players[3]
		-- Apply the server script's decoy marks to the simulated server.
		sim.ServerNet.Server.MarkDecoy("Admin.GiveCash")
		sim.ServerNet.Server.MarkDecoy("Admin.SetRank")
		local reports = {}
		sim.Server.Report.On(function(player, report)
			table.insert(reports, { player, report.reason })
		end)
		sim.As(honest).Report.Fire({ userId = 1, reason = "spam" })
		sim.Forge(firer, "GiveCash", { amount = 1000000 })
		local forged = sim.Forge(caller, "SetRank", { userId = 1, rank = 255 })
		sim.Run(1)
		expect(reports).toEqual({ { honest, "spam" } })
		expect(#sim.Violations(honest)).toBe(0)
		for player, event in { [firer] = "Admin.GiveCash", [caller] = "Admin.SetRank" } do
			local violations = sim.Violations(player)
			expect(#violations).toBe(1)
			expect(violations[1].Kind).toBe("Decoy")
			expect(violations[1].Severity).toBe("Critical")
			expect(violations[1].Event).toBe(event)
			expect(sim.ServerNet.Server.IsQuarantined(player)).toBe(true)
		end
		expect(forged.Settled()).toBe(false)
		expect(sim.Stats().Security.Decoys).toBe(2)
	end)
end)

describe("docs/guide/testing.md", function()
	-- selene: allow(shadowing)
	do
		-- Give the server logic a simulated face and resolve the example's requires
		-- against these modules.
		local SignetTest = Harness.SignetTest
		local ReplicatedStorage = {
			Shared = {
				Net = {
					Game = Net.Define("IntegrationDocsGame", {
						Coins = Net.Value(t.U32, { Default = 100 }),
						Buy = Net.Call(t.Enum("sword", "bow"), t.Bool),
					}),
				},
			},
		}
		local function same(value)
			return value
		end
		local services = {
			GetService = function()
				return ReplicatedStorage
			end,
		}
		local ServerScriptService = { ShopLogic = require(Docs.ShopLogic)(services, same) }
		local require = same
		-- Run the checks from ShopLogic.spec.luau.
		local Game = require(ReplicatedStorage.Shared.Net.Game)
		local installShop = require(ServerScriptService.ShopLogic)

		it("sells one sword, and no second one", function()
			local sim = SignetTest.Loopback(Game, { Players = 1 })
			installShop(sim.Server)
			local client = sim.As(sim.Players[1])
			local first = sim.Await(function()
				return client.Buy.Invoke("sword")
			end)
			local second = sim.Await(function()
				return client.Buy.Invoke("sword")
			end)
			expect(first).toBe(true)
			expect(second).toBe(false)
			sim.Step()
			expect(client.Coins.Get()).toBe(40)
			sim.Destroy()
		end)
	end

	-- selene: allow(shadowing, unused_variable) -- the docs block verbatim: its requires and its handler's player
	it("runs the soak example", function()
		-- Resolve the example's requires to the Shop define from docs/guide/calls.md.
		local ReplicatedStorage = { Shared = { Net = { Shop = Docs.Shop } } }
		local SignetTest = Harness.SignetTest
		local Shop = require(ReplicatedStorage.Shared.Net.Shop)
		local sim = SignetTest.Loopback(Shop, {
			Players = 4,
			Seed = 42,
			Conditions = { Latency = 0.08, Jitter = 0.02, Loss = 0.05, Duplicate = 0.01, Reorder = 0.02 },
			Config = { Server = { Policy = "Report" } },
		})
		sim.Server.Catalog.Handle(function(player)
			return { { id = 1, name = "Sword", rarity = "rare" } }
		end)
		local bob = sim.AddPlayer({ LoadDelay = 0.5 })
		sim.Run(2)
		local catalog = sim.Await(function()
			-- The simulation thread yields until the reply crosses the network.
			return sim.As(bob).Catalog.Invoke()
		end, 120)
		expect(catalog[1].name).toBe("Sword")
		sim.Destroy()
	end)

	do
		-- Use the same modules for the fuzz example.
		local SignetTest = Harness.SignetTest
		local Shop = require(Docs.Shop)
		-- Shop.spec.luau runs requests allowed by the schema against the real handler.
		it("Buy survives every valid request", function()
			local sim = SignetTest.Loopback(Shop, { Players = 2 })
			local coins: { [Player]: number } = {}
			local function reset()
				for _, player in sim.Players do
					coins[player] = 100
				end
			end
			sim.Server.Buy.Handle(function(player, request)
				local price = 10 * request.qty
				if coins[player] < price then
					return { Ok = false, Error = "not-enough-coins" }
				end
				coins[player] -= price
				return Net.Ok({ coins = coins[player], item = { id = request.item, name = "Sword", rarity = "common" } })
			end)
			SignetTest.Fuzz(sim, "Buy", {
				Cases = 300,
				-- Reset before each case so every case starts from the same state.
				Reset = reset,
				-- Check runs after each case. Returning false or raising an
				-- error fails the case.
				Check = function(case)
					return coins[case.Player] >= 0
				end,
			})
			sim.Destroy()
		end)
	end
end)
