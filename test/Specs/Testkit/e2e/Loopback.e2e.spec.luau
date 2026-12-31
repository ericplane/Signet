--!nonstrict
-- The real engine runs both sides of the loopback so these cases can check delivery,
-- calls and runtime isolation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Gate = require(script.Parent.Gate)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach

Gate.Describe("Loopback end to end", function()
	local Net, SignetTest = Gate.Modules()
	local t = Net.T
	local Combat = Net.Define("TestkitE2ECombat", {
		Hit = Net.ToServer({ target = t.Instance.BasePart, damage = t.U16, crit = t.Bool }),
		Aim = Net.ToServer(t.Vector3(t.Float(-1, 1, 1 / 1024))),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
		Move = Net.ToServerArgs(function(position: Vector3, speed: number) end)(t.Vector3(), t.F32),
		Score = Net.ToClient({ who = t.Player, points = t.U16 }),
		Buy = Net.Call({ item = t.String(32) }, t.Result(t.U32, t.Enum("Poor", "SoldOut"))),
		Claim = Net.Call({ amount = t.U16 }, t.U32, { Idempotent = true }),
	})
	-- A second define in options.Defines exercises sim.ServerOf, sim.AsOf and
	-- define-prefixed Forge paths.
	local Extra = Net.Define("TestkitE2EExtra", {
		Ping = Net.ToServer(t.Int(0, 10)),
		Note = Net.ToClient(t.U8),
		Echo = Net.Call(t.U8, t.U8),
	})
	local Outside = Net.Define("TestkitE2EOutside", { Ping = Net.ToServer(t.U8) })

	local sims = {}
	local function loopback(options)
		local sim = SignetTest.Loopback(Combat, options)
		table.insert(sims, sim)
		return sim
	end
	afterEach(function()
		for _, sim in sims do
			sim.Destroy()
		end
		table.clear(sims)
	end)

	local part
	local function target()
		if part == nil then
			part = Instance.new("Part")
			part.Name = "TestkitTarget"
			part.Parent = workspace
		end
		return part
	end

	it("delivers a client fire to the server listener within one Step", function()
		local sim = loopback({ Players = 2, Seed = 7 })
		local alice = sim.Players[1]
		local got = {}
		sim.Server.Hit.On(function(player, hit)
			table.insert(got, { player, hit.damage, hit.crit, hit.target })
		end)
		sim.As(alice).Hit.Fire({ target = target(), damage = 25, crit = true })
		sim.Step()
		expect(#got).toBe(1)
		expect(got[1][1]).toBe(alice)
		expect(got[1][2]).toBe(25)
		expect(got[1][3]).toBe(true)
		expect(got[1][4]).toBe(target())
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("delivers server fires carrying fake players as t.Player values", function()
		local sim = loopback({ Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local got
		sim.As(bob).Score.On(function(score)
			got = score
		end)
		sim.Server.Score.FireAll({ who = alice, points = 3 })
		sim.Step()
		expect(got.who).toBe(alice)
		expect(got.points).toBe(3)
	end)

	it("forges an out-of-range value that the server refuses as a Range violation", function()
		local sim = loopback()
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Aim.On(function()
			got += 1
		end)
		sim.Forge(alice, "Aim", Vector3.new(4, 0, 0))
		sim.Step()
		expect(got).toBe(0)
		local violations = sim.Violations(alice)
		expect(#violations >= 1).toBe(true)
		expect(violations[1].Kind).toBe("Range")
	end)

	it("forges tuple members with several values", function()
		local sim = loopback()
		local got
		sim.Server.Move.On(function(_player, position, speed)
			got = { position, speed }
		end)
		sim.Forge(sim.Players[1], "Move", Vector3.new(1, 2, 3), 16)
		sim.Step()
		expect(got[1]).toEqual(Vector3.new(1, 2, 3))
		expect(got[2]).toBe(16)
	end)

	it("injects raw bytes straight into the gate", function()
		local sim = loopback()
		local alice = sim.Players[1]
		sim.Inject(alice, "R", buffer.create(32))
		sim.Step()
		local violations = sim.Violations(alice)
		expect(#violations >= 1).toBe(true)
	end)

	it("runs calls through Await", function()
		local sim = loopback()
		sim.Server.Buy.Handle(function(_player, request)
			if request.item == "Sword" then
				return Net.Ok(50)
			end
			return Net.Err("SoldOut")
		end)
		local client = sim.As(sim.Players[1])
		local result = sim.Await(function()
			return client.Buy.Invoke({ item = "Sword" })
		end)
		expect(result).toEqual({ Ok = true, Value = 50 })
		local tried = sim.Await(function()
			return client.Buy.Try({ item = "Shield" })
		end)
		expect(tried).toEqual({ Ok = true, Value = { Ok = false, Error = "SoldOut" } })
	end)

	it("forges Call requests: a valid one is answered, an invalid one is refused before the handler", function()
		local sim = loopback()
		local alice = sim.Players[1]
		local handled = 0
		sim.Server.Buy.Handle(function(_player, request)
			handled += 1
			if request.item == "Nothing" then
				coroutine.yield() -- leave the call unanswered
			end
			return if request.item == "Sword" then Net.Ok(50) else Net.Err("SoldOut")
		end)
		local good = sim.Forge(alice, "Buy", { item = "Sword" })
		expect(type(good.Corr)).toBe("number")
		expect(good.Settled()).toBe(false)
		expect(good.Result()).toBeNil()
		sim.Step(2)
		expect(good.Settled()).toBe(true)
		expect(good.Result()).toEqual({ Ok = true, Value = { Ok = true, Value = 50 } })
		-- Forge writes invalid UTF-8 without validation so the server's own value check
		-- must refuse it.
		local bad = sim.Forge(alice, "Buy", { item = "bad\255" })
		sim.Step(2)
		expect(handled).toBe(1)
		local violations = sim.Violations(alice)
		expect(#violations).toBe(1)
		expect(violations[1].Kind).toBe("String")
		expect(bad.Result()).toEqual({ Ok = false, Error = "Rejected" })
		-- A pending forged call must leave Invoke usable because the two
		-- calls have distinct ids.
		local pending = sim.Forge(alice, "Buy", { item = "Nothing" })
		sim.Step(2)
		expect(pending.Settled()).toBe(false)
		local client = sim.As(alice)
		local value = sim.Await(function()
			return client.Buy.Invoke({ item = "Shield" })
		end)
		expect(value).toEqual({ Ok = false, Error = "SoldOut" })
		-- Run past the deadline so the forged request settles with Timeout like any
		-- unanswered call.
		sim.Run(15)
		expect(pending.Result()).toEqual({ Ok = false, Error = "Timeout" })
	end)

	it("forges Idempotent requests with a fresh key, or with the key given to ForgeCall", function()
		local sim = loopback()
		local alice = sim.Players[1]
		local runs = 0
		sim.Server.Claim.Handle(function(_player, request)
			runs += 1
			return request.amount * 2
		end)
		local a = sim.Forge(alice, "Claim", { amount = 4 })
		local b = sim.Forge(alice, "Claim", { amount = 4 })
		sim.Step(2)
		expect(runs).toBe(2)
		expect(a.Result()).toEqual({ Ok = true, Value = 8 })
		expect(b.Result()).toEqual({ Ok = true, Value = 8 })
		local first = sim.ForgeCall(alice, "Claim", "same-key", { amount = 5 })
		sim.Step(2)
		local replay = sim.ForgeCall(alice, "Claim", "same-key", { amount = 5 })
		sim.Step(2)
		expect(runs).toBe(3)
		expect(first.Result()).toEqual({ Ok = true, Value = 10 })
		expect(replay.Result()).toEqual({ Ok = true, Value = 10 })
		expect(#sim.Violations(alice)).toBe(0)
		expect(function()
			sim.ForgeCall(alice, "Aim", nil, Vector3.zero)
		end).toThrow("SignetTest: sim.ForgeCall: TestkitE2ECombat.Aim is a ToServer, not a Call")
		expect(function()
			sim.Forge(alice, "Score", {})
		end).toThrow("Forge sends client->server events (ToServer, Duplex) and Call requests")
	end)

	it("reaches every bundle of Defines through ServerOf, AsOf and define-prefixed Forge paths", function()
		local sim = loopback({ Players = 1, Defines = { Extra } })
		local alice = sim.Players[1]
		expect(sim.ServerOf(Combat)).toBe(sim.Server)
		expect(sim.AsOf(Combat, alice)).toBe(sim.As(alice))
		local server, client = sim.ServerOf(Extra), sim.AsOf(Extra, alice)
		expect(sim.ServerOf(Extra)).toBe(server)
		expect(sim.AsOf(Extra, alice)).toBe(client)

		local pings, notes = {}, {}
		server.Ping.On(function(player, value)
			table.insert(pings, { player, value })
		end)
		client.Note.On(function(value)
			table.insert(notes, value)
		end)
		server.Echo.Handle(function(_, value)
			return value + 1
		end)
		client.Ping.Fire(5)
		server.Note.Fire(alice, 7)
		sim.Step()
		expect(pings).toEqual({ { alice, 5 } })
		expect(notes).toEqual({ 7 })
		expect(sim.Await(function()
			return client.Echo.Invoke(1)
		end)).toBe(2)

		-- Prefix a member of another bundle with its define name.
		sim.Forge(alice, "TestkitE2EExtra.Ping", 15)
		sim.Step()
		expect(#pings).toBe(1)
		expect(sim.Violations(alice)[1].Kind).toBe("Range")
		local forged = sim.Forge(alice, "TestkitE2EExtra.Echo", 41)
		sim.Step(2)
		expect(forged.Result()).toEqual({ Ok = true, Value = 42 })

		expect(function()
			sim.Forge(alice, "TestkitE2EExtra.Nope", 1)
		end).toThrow("a member of another bundle of the sim takes its define's name first")
		expect(function()
			sim.ServerOf(Outside)
		end).toThrow("sim.ServerOf: not a bundle of this sim")
		expect(function()
			sim.AsOf(Outside, alice)
		end).toThrow("sim.AsOf: not a bundle of this sim")
	end)

	it("gives a module all of Net on both sides", function()
		local sim = loopback()
		for _, api in { sim.ServerNet, sim.ClientNet(sim.Players[1]) } do
			local missing = {}
			for name in Net do
				if api[name] == nil and string.sub(name, 1, 1) ~= "_" then
					table.insert(missing, name)
				end
			end
			expect(missing).toEqual({})
			expect(api.Ok(3)).toEqual(Net.Ok(3))
			expect(api.T).toBe(t)
			expect(table.isfrozen(api)).toBe(true)
			expect(api.Stop).toThrow("sim.Destroy()")
		end
		-- The simulated runtime must supply its own clock.
		expect(sim.ServerNet.Now).never.toBe(Net.Now)
	end)

	it("handshakes late joiners and forgets players who leave", function()
		local sim = loopback({ Players = 1 })
		local carol = sim.AddPlayer({ UserId = 300 })
		expect(carol.UserId).toBe(300)
		expect(sim.ServerNet.Server.IsReady(carol)).toBe(true)
		local got = 0
		sim.Server.Hit.On(function()
			got += 1
		end)
		sim.As(carol).Hit.Fire({ target = target(), damage = 1, crit = false })
		sim.Step()
		expect(got).toBe(1)
		sim.RemovePlayer(carol)
		expect(#sim.Players).toBe(1)
		sim.Step(5)
	end)

	it("sends with the next step after a join, also when the join ends in frames without work", function()
		for _, latency in { 0, 0.1 } do
			local sim = loopback({ Conditions = { Latency = latency } })
			local net, transport = sim._MockNet, sim._ServerRuntime.Transport
			local fire, left = transport.FireClient, {}
			transport.FireClient = function(...)
				table.insert(left, MockNet.Frame(net))
				return fire(...)
			end
			for i = 1, 2 do
				local player = if i == 1 then sim.Players[1] else sim.AddPlayer()
				table.clear(left)
				local frame = MockNet.Frame(net)
				sim.Server.Score.Fire(player, { who = player, points = 1 })
				sim.Run(1 / 60)
				expect(left).toEqual({ frame + 1 })
				sim.Step()
			end
		end
	end)

	it("works in every security mode and under network conditions", function()
		for _, mode in { "Off", "Integrity" } do
			local sim = loopback({ Mode = mode, Conditions = { Latency = 0.05, Jitter = 0.01 } })
			local got = 0
			sim.Server.Hit.On(function()
				got += 1
			end)
			sim.As(sim.Players[1]).Hit.Fire({ target = target(), damage = 2, crit = false })
			sim.Step()
			expect(got).toBe(1)
		end
	end)

	it(
		"sheds no datagram on a slow machine: the budgets of real CPU time are off unless the Config sets them",
		function()
			local Sway = Net.Define("TestkitE2ESway", {
				Ping = Net.ToServer(t.U8),
				Nudge = Net.ToServer(t.U8, { Delivery = "Unreliable" }),
			})
			-- Send a reliable event and a datagram for 20 frames. Each server CPU clock
			-- read advances by 5 ms.
			local function nudges(server: any?): number
				local sim = SignetTest.Loopback(Sway, { Config = if server ~= nil then { Server = server } else nil })
				table.insert(sims, sim)
				local cpu, got = 0, 0
				sim._ServerRuntime.Clock.Cpu = function()
					cpu += 0.005
					return cpu
				end
				sim.Server.Nudge.On(function()
					got += 1
				end)
				for i = 1, 20 do
					sim.As(sim.Players[1]).Ping.Fire(i)
					sim.As(sim.Players[1]).Nudge.Fire(i)
					sim.Step()
				end
				return got
			end
			expect(nudges(nil)).toBe(20)
			expect(nudges({ ShieldCpu = 0.008 }) < 20).toBe(true)
			expect(nudges({ HandlerCpu = { PerSecond = 0.002, Burst = 0.05 } }) < 20).toBe(true)
		end
	)

	it("counts what the game's handlers take once a budget is set: in the Config, on a member, or later", function()
		local budget = { PerSecond = 0.002, Burst = 0.004 }
		local Slow = Net.Define("TestkitE2ESlow", { Ping = Net.ToServer(t.U8) })
		local Own = Net.Define("TestkitE2EOwn", { Ping = Net.ToServer(t.U8, { HandlerCpu = budget }) })
		-- Each of six events takes 8 ms to handle.
		local function played(bundle, server, later)
			local sim = SignetTest.Loopback(bundle, { Config = if server ~= nil then { Server = server } else nil })
			table.insert(sims, sim)
			if later ~= nil then
				sim.ServerNet.Configure({ Server = later })
			end
			sim.Server.Ping.On(function()
				local now = os.clock()
				local over = now + 0.008
				repeat
					now = os.clock()
				until now >= over
			end)
			for i = 1, 6 do
				sim.As(sim.Players[1]).Ping.Fire(i)
				sim.Step()
			end
			local security = sim.Stats().Security
			return security.Signals.HandlerCpu > 0, security.Shield.Engaged > 0
		end
		expect({ played(Slow) }).toEqual({ false, false })
		expect({ played(Slow, { HandlerCpu = budget }) }).toEqual({ true, false })
		expect({ played(Slow, { ShieldCpu = 0.004 }) }).toEqual({ false, true })
		expect({ played(Slow, nil, { HandlerCpu = budget }) }).toEqual({ true, false })
		expect({ played(Own) }).toEqual({ true, false })
	end)

	it("a budget leaves the joins alone: they take the same frames on any PC", function()
		local function frames(options)
			local Joins = Net.Define("TestkitE2EJoins", { Ping = Net.ToServer(t.U8, options) })
			local sim = SignetTest.Loopback(Joins, { Players = 0, Manual = true, Seed = 5 })
			table.insert(sims, sim)
			local player, taken = sim.AddPlayer(), 0
			repeat
				sim.Step()
				taken += 1
			until sim.ServerNet.Server.IsReady(player) or taken == 120
			return taken
		end
		local plain = frames(nil)
		for _ = 1, 3 do
			expect(frames({ HandlerCpu = { PerSecond = 0.002, Burst = 0.05 } })).toBe(plain)
		end
	end)

	it("is deterministic for a seed", function()
		local function bytes(seed)
			local sim = SignetTest.Loopback(Combat, { Players = 2, Seed = seed })
			sim.As(sim.Players[1]).Hit.Fire({ target = target(), damage = 9, crit = true })
			sim.Step(3)
			local stats = table.clone(sim.Stats())
			stats.Frames = table.clone(stats.Frames)
			-- The simulation seed cannot control the VM's collector.
			stats.Frames.GcP99 = 0
			sim.Destroy()
			return stats
		end
		expect(bytes(5)).toEqual(bytes(5))
	end)

	it("leaves no fake player registered after Destroy", function()
		local sim = SignetTest.Loopback(Combat, { Players = 3 })
		local fakes = Net._Internal.FakePlayers
		local players = table.clone(sim.Players)
		sim.Destroy()
		for _, p in players do
			expect(fakes[p]).toBeNil()
		end
		expect(function()
			sim.Step()
		end).toThrow("destroyed")
	end)
end)
