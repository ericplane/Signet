--!nonstrict
-- A toy engine records how Loopback sequences construction, handshakes and frame steps.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTestFolder = ReplicatedStorage.DevPackages.SignetTest
local Loopback = require(SignetTestFolder.Loopback)
local MockNet = require(SignetTestFolder.MockNet)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local function n(kind, fields)
	local node = fields or {}
	node.Kind = kind
	return node
end

local function newSim(options, netOptions)
	local net, ctl = Fakes.Net(netOptions)
	local bundle = Fakes.Bundle("Combat", {
		Hit = { Kind = "ToServer", Schema = n("U8") },
		Move = { Kind = "ToServer", Tuple = true, Args = { n("U8"), n("U16") }, Delivery = "Unreliable" },
		Score = { Kind = "ToClient", Schema = n("U8") },
	})
	return Loopback.New(net, bundle, options), net, ctl, bundle
end

describe("construction", function()
	it("creates, registers and starts the server first, then one client per player, and waits for Ready", function()
		local sim, _, ctl = newSim({ Players = 2 })
		expect(ctl.Log).toEqual({
			"New Server",
			"Configure Server",
			"Register Server Combat",
			"Start Server",
			"New Client:Player1",
			"Register Client:Player1 Combat",
			"Start Client:Player1",
			"New Client:Player2",
			"Register Client:Player2 Combat",
			"Start Client:Player2",
		})
		expect(#sim.Players).toBe(2)
		local server = sim._ServerRuntime
		for _, p in sim.Players do
			expect(server.ReadyPlayers[p]).toBe(true)
			expect(sim._ClientRuntime(p).Ready).toBe(true)
		end
		expect(server.Options.Default).toBe(false)
		expect(server.Options.Host.IsStudio).toBe(true)
		expect(sim.Server.Side).toBe("Server")
		expect(sim.Server.Runtime).toBe(server)
		expect(sim.As(sim.Players[1]).Side).toBe("Client")
		expect(sim.As(sim.Players[1])).toBe(sim.As(sim.Players[1]))
		expect(sim.ServerNet.ApiOf).toBe(server)
		expect(sim.ClientNet(sim.Players[2]).ApiOf).toBe(sim._ClientRuntime(sim.Players[2]))
		sim.Destroy()
	end)

	it("registers extra Defines on every runtime and folds Mode into the server config", function()
		local net, ctl = Fakes.Net()
		local combat = Fakes.Bundle("Combat", {})
		local shop = Fakes.Bundle("Shop", {})
		local config = { Profile = { TagBytes = 8 } }
		local sim = Loopback.New(net, combat, { Defines = { shop, combat }, Mode = "Integrity", Config = config })
		expect(table.find(ctl.Log, "Register Server Shop")).never.toBeNil()
		expect(table.find(ctl.Log, "Register Client:Player1 Shop")).never.toBeNil()
		expect(#sim._Records).toBe(2)
		local resolved = sim._ServerRuntime.Config
		expect(resolved.Profile.Mode).toBe("Integrity")
		expect(resolved.Profile.TagBytes).toBe(8)
		expect(config.Profile.Mode).toBeNil()
		sim.Destroy()
	end)

	it("turns the server's budgets of real CPU time off before Start, unless the config sets them", function()
		local net = Fakes.Net()
		local combat = Fakes.Bundle("Combat", {})
		-- A busy test machine could exhaust the shield and handler budgets, delaying
		-- frames and shedding datagrams.
		local quiet = { PerSecond = 1, Burst = 3600 }
		local budget = { PerSecond = 0.002, Burst = 0.05 }
		-- A locked metatable prevents table.clone. The configuration must still pass
		-- through intact.
		local locked = setmetatable({ Server = { ShieldCpu = 0.004, HandlerCpu = budget } }, { __metatable = "locked" })
		for _, case in
			{
				{ nil, { ShieldCpu = math.huge, HandlerCpu = quiet } },
				{ {}, { ShieldCpu = math.huge, HandlerCpu = quiet } },
				{ { Server = { BacklogSoft = 1000 } }, { ShieldCpu = math.huge, HandlerCpu = quiet } },
				{ { Server = { ShieldCpu = 0.004 } }, { HandlerCpu = quiet } },
				{ { Server = { HandlerCpu = budget } }, { ShieldCpu = math.huge } },
				{ { Server = { ShieldCpu = 0.004, HandlerCpu = budget } }, nil },
				{ locked, nil },
			} :: { any }
		do
			local config, off = case[1], case[2]
			local sim = Loopback.New(net, combat, { Config = config })
			expect(sim._ServerRuntime.Configured).toEqual(if off ~= nil then { Server = off } else nil)
			expect(sim._ServerRuntime.Options.Config).toBe(config)
			expect(sim._HandlerCpuOff).toBe(off ~= nil and off.HandlerCpu ~= nil)
			sim.Destroy()
		end
	end)

	it("leaves handshakes to the test with Manual = true", function()
		local sim = newSim({ Manual = true })
		local p = sim.Players[1]
		expect(sim._ClientRuntime(p).Ready).toBe(false)
		sim.Step()
		expect(sim._ClientRuntime(p).Ready).toBe(true)
		sim.Destroy()
	end)

	it("starts a client only after its LoadDelay", function()
		local sim, _, ctl = newSim({ Manual = true, LoadDelay = 0.5 })
		expect(table.find(ctl.Log, "Start Client:Player1")).toBeNil()
		sim.Run(0.5)
		expect(table.find(ctl.Log, "Start Client:Player1")).never.toBeNil()
		sim.Destroy()
	end)

	it("throws when a handshake never completes, and stops what it built", function()
		local net, ctl = Fakes.Net({ NeverAnswer = true })
		local bundle = Fakes.Bundle("Combat", {})
		expect(function()
			Loopback.New(net, bundle)
		end).toThrow("SignetTest: handshake did not complete within 600 frames (Player1 not Ready)")
		for _, rt in ctl.Runtimes do
			expect(rt.State).toBe("Stopped")
		end
		expect((next(net._Internal.FakePlayers))).toBeNil()
	end)

	it("rejects bad options and non-bundles", function()
		local net = Fakes.Net()
		local bundle = Fakes.Bundle("Combat", {})
		expect(function()
			Loopback.New(net, {}, nil)
		end).toThrow("bundle returned by Net.Define")
		expect(function()
			Loopback.New(net, bundle, { Player = 2 })
		end).toThrow("unknown option key 'Player'")
		expect(function()
			Loopback.New(net, bundle, { Conditions = { Lag = 1 } })
		end).toThrow("unknown Conditions key 'Lag'")
		expect(function()
			Loopback.New(net, bundle, { Mode = "Secure" })
		end).toThrow("Mode")
		expect(function()
			Loopback.New(net, bundle, { Players = -1 })
		end).toThrow("Players")
		expect(function()
			Loopback.New(net, bundle, { Blake3 = "off" })
		end).toThrow("Blake3 must be a boolean")
		expect(function()
			Loopback.New({}, bundle)
		end).toThrow("_Internal")
	end)
end)

describe("stepping", function()
	it("Step() settles: a queued client record reaches the server within the same Step", function()
		local sim, _, _ = newSim()
		local mock = sim._MockNet
		local server = sim._ServerRuntime
		local p = sim.Players[1]
		local before = MockNet.Frame(mock)
		sim.Forge(p, "Hit", 200)
		expect(#server.Received).toBe(0)
		sim.Step()
		expect(#server.Received).toBe(1)
		expect(server.Received[1].Player).toBe(p)
		expect(server.Received[1].Frame).toBe("\200")
		expect(MockNet.Frame(mock) - before).toBe(2)
		sim.Step()
		expect(MockNet.Frame(mock) - before).toBe(3)
		sim.Destroy()
	end)

	it("Run advances exactly the requested sim time without settling", function()
		local sim = newSim()
		local mock = sim._MockNet
		local before = MockNet.Now(mock)
		sim.Run(1)
		expect(MockNet.Now(mock) - before).toBeWithin(1, 1e-9)
		sim.Destroy()
	end)

	it("applies Conditions to the network", function()
		local sim = newSim({ Conditions = { Latency = 0.1 } })
		local server = sim._ServerRuntime
		sim.Forge(sim.Players[1], "Hit", 1)
		-- One frame plus 8 settling frames covers 100 ms of latency.
		sim.Step()
		expect(#server.Received).toBe(1)
		sim.Destroy()
	end)

	it("re-raises errors from sim threads at the Step that ran them", function()
		local sim = newSim()
		local seams = MockNet.ServerSeams(sim._MockNet)
		seams.Scheduler.Delay(0, function()
			error("listener exploded")
		end)
		expect(function()
			sim.Step()
		end).toThrow("listener exploded")
		sim.Step()
		sim.Destroy()
	end)
end)

describe("Forge and Inject", function()
	it("Forge encodes tuples with validation off and picks the lane from Delivery", function()
		local sim = newSim()
		local client = sim._ClientRuntime(sim.Players[1])
		sim.Forge(sim.Players[1], "Move", 255, 65535)
		expect(#client.Outbox).toBe(1)
		expect(client.Outbox[1].Lane).toBe("U")
		expect(buffer.tostring(client.Outbox[1].Frame)).toBe("\255\255\255")
		expect(client.Outbox[1].Member.Record.Path).toBe("Move")
		sim.Destroy()
	end)

	it("Forge refuses unknown members, server->client members and unencodable values", function()
		local sim = newSim()
		local p = sim.Players[1]
		expect(function()
			sim.Forge(p, "Hti", 1)
		end).toThrow("Combat has no member 'Hti'")
		expect(function()
			sim.Forge(p, "Score", 1)
		end).toThrow("Forge sends client->server events")
		expect(function()
			sim.Forge(p, "Hit", 300)
		end).toThrow("300 does not fit t.U8")
		sim.Destroy()
	end)

	it("Inject puts raw frames straight into the server's lane handler", function()
		local sim = newSim()
		local server = sim._ServerRuntime
		local p = sim.Players[1]
		local ref = { Name = "Part" }
		sim.Inject(p, "R", buffer.fromstring("raw"), ref)
		expect(server.Received[1].Frame).toBe("raw")
		expect(server.Received[1].Refs[1]).toBe(ref)
		expect(function()
			sim.Inject(p, "Q", buffer.create(1))
		end).toThrow("lane")
		sim.Destroy()
	end)

	it("Violations lists what the server reported for one player, in order", function()
		local sim = newSim({ Players = 2 })
		local a, b = sim.Players[1], sim.Players[2]
		local violation = sim._ServerRuntime.Signals.Violation
		violation:Fire(a, { Kind = "Range" })
		violation:Fire(b, { Kind = "Shape" })
		violation:Fire(a, { Kind = "Replay" })
		local list = sim.Violations(a)
		expect(#list).toBe(2)
		expect(list[1].Kind).toBe("Range")
		expect(list[2].Kind).toBe("Replay")
		table.clear(list)
		expect(#sim.Violations(a)).toBe(2)
		expect(sim.Stats().Runtime).toBe("Server")
		sim.Destroy()
	end)
end)

describe("threads", function()
	it("Await runs the function on a sim thread and steps until it returns", function()
		local sim = newSim()
		local scheduler = MockNet.ServerSeams(sim._MockNet).Scheduler
		local a, b = sim.Await(function()
			scheduler.Wait(0.25)
			return 1, 2
		end)
		expect(a).toBe(1)
		expect(b).toBe(2)
		expect(function()
			sim.Await(function()
				error({ Error = "Timeout" })
			end)
		end).toThrow()
		local ok, err = pcall(sim.Await, function()
			error({ Error = "Timeout" })
		end)
		expect(ok).toBe(false)
		-- The caller must receive the original error value without
		-- conversion to a string.
		expect(err.Error).toBe("Timeout")
		expect(function()
			sim.Await(function()
				scheduler.Wait(100)
			end, 10)
		end).toThrow("did not return within 10 frames (pass more as the second argument; a wait on the real clock")
		sim.Destroy()
	end)

	it("Spawn runs a sim thread now", function()
		local sim = newSim()
		local ran = false
		sim.Spawn(function(x)
			ran = x
		end, true)
		expect(ran).toBe(true)
		sim.Destroy()
	end)
end)

describe("players", function()
	it("AddPlayer handshakes the newcomer; RemovePlayer stops its runtime", function()
		local sim, _, ctl = newSim()
		local p = sim.AddPlayer({ UserId = 99 })
		expect(p.UserId).toBe(99)
		expect(#sim.Players).toBe(2)
		expect(sim._ClientRuntime(p).Ready).toBe(true)
		local rt = sim._ClientRuntime(p)
		sim.RemovePlayer(p)
		expect(rt.State).toBe("Stopped")
		expect(#sim.Players).toBe(1)
		expect(p.Parent).toBeNil()
		expect(table.find(ctl.Log, "Stop Client:Player2")).never.toBeNil()
		expect(function()
			sim.As(p)
		end).toThrow("not a player of this sim")
		sim.Destroy()
	end)

	it("goes on after each join with a server that is not at rest, unless the test does the joins", function()
		local sim = newSim()
		local sched = sim._ServerRuntime.Sched
		expect(sched.Air[AIR.RESTING]).toBe(false)
		sched.Air[AIR.RESTING] = true
		sim.AddPlayer()
		expect(sched.Air[AIR.RESTING]).toBe(false)
		sim.Destroy()
		local manual = newSim({ Manual = true })
		manual.AddPlayer()
		expect(manual._ServerRuntime.Sched.Air[AIR.RESTING]).toBe(true)
		manual.Destroy()
	end)

	it("Destroy stops every runtime, empties the fake-player registry and disables the sim", function()
		local sim, net, ctl = newSim({ Players = 3 })
		local registry = net._Internal.FakePlayers
		expect((next(registry))).never.toBeNil()
		local violation = sim._ServerRuntime.Signals.Violation
		sim.Destroy()
		for _, rt in ctl.Runtimes do
			expect(rt.State).toBe("Stopped")
		end
		expect((next(registry))).toBeNil()
		expect(#violation.Handlers).toBe(0)
		expect(#sim.Players).toBe(0)
		sim.Destroy()
		expect(function()
			sim.Step()
		end).toThrow("destroyed")
	end)
end)
