--!nonstrict
--#selene: allow(global_usage) -- `shared` hands the simulated client to the scripts below
-- When a script restarts, its listener stays connected. Studio warns if copies keep
-- adding listeners.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach
local describeLune = if TestHost.IsLune then describe else describe.skip
local Signet = ReplicatedStorage.Packages.Signet
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()

local NAME = "IntegrationPileUp"
local Shop = Net.Define(NAME, {
	Sound = Net.ToClient(t.U8),
	Gold = Net.Value(t.U8),
	Buy = Net.ToServer(t.U8),
})

local logs, sink, sim, client
beforeEach(function()
	logs = {}
	sink = Net.OnLog(function(record)
		if record.Code == "LISTENERS_PILE_UP" then
			table.insert(logs, record)
		end
	end, { Replace = true })
	sim = track.Loopback(Shop, { Players = 1 })
	client = sim.As(sim.Players[1])
end)
afterEach(function()
	track.Cleanup()
	sink:Disconnect()
end)

-- Connect all listeners from one source line, advancing a frame after each group of the
-- requested size.
local function connect(on, count: number, each: number?)
	local heard, made = { 0 }, {}
	for i = 1, count do
		made[i] = on(function()
			heard[1] += 1
		end)
		if i % (each or 1) == 0 then
			Harness.Frames(sim, 1)
		end
	end
	return heard, made
end

describe("many listeners of one line", function()
	it("warns once, at the eleventh that was made in a frame of its own", function()
		local heard = connect(client.Sound.On, 10)
		expect(#logs).toBe(0)
		connect(client.Sound.On, 1)
		expect(#logs).toBe(1)
		expect(logs[1].Level).toBe("Warn")
		expect(logs[1].Event).toBe(NAME .. ".Sound")
		expect(logs[1].Message).toContain(`Signet: {NAME}.Sound: 11 listeners from `)
		expect(logs[1].Message).toContain("PileUp.spec")
		connect(client.Sound.On, 20)
		expect(#logs).toBe(1)
		sim.Server.Sound.FireAll(1)
		sim.Step(1)
		expect(heard[1]).toBe(10)
	end)

	it("says it for each event and each line", function()
		connect(client.Sound.On, 11)
		connect(client.Gold.Observe, 11)
		connect(sim.Server.Buy.On, 11)
		expect(#logs).toBe(3)
		expect(logs[2].Event).toBe(NAME .. ".Gold")
		expect(logs[3].Event).toBe(NAME .. ".Buy")
		for _ = 1, 11 do
			client.Sound.On(function() end)
			Harness.Frames(sim, 1)
		end
		expect(#logs).toBe(4)
	end)

	it("is quiet about a loop over objects, and about listeners that are gone", function()
		connect(client.Sound.On, 60, 60)
		connect(client.Sound.On, 36, 4)
		expect(#logs).toBe(0)
		for _ = 1, 40 do
			local _, made = connect(client.Gold.Observe, 1)
			made[1]:Disconnect()
			client.Sound.Once(function() end)
			sim.Server.Sound.FireAll(1)
			sim.Step(1)
		end
		expect(#logs).toBe(0)
	end)

	it("is quiet about listeners of different lines and about built-in functions", function()
		for _ = 1, 9 do
			client.Sound.On(function() end)
			Harness.Frames(sim, 1)
			client.Sound.On(function() end)
			client.Sound.On(math.max)
			Harness.Frames(sim, 1)
			client.Sound.On(math.max)
			Harness.Frames(sim, 1)
		end
		expect(#logs).toBe(0)
	end)

	it("takes a Once that an event waiting for it uses up", function()
		sim.Server.Sound.FireAll(7)
		sim.Step(1)
		local got = {}
		for _ = 1, 12 do
			client.Sound.Once(function(value)
				table.insert(got, value)
			end)
			sim.Step(1)
			sim.Server.Sound.FireAll(8)
			sim.Step(1)
		end
		expect(got[1]).toBe(7)
		expect(#logs).toBe(0)
	end)

	it("stays silent on a live server and a live client", function()
		Harness.Client(sim, sim.Players[1]).Studio = false
		Harness.Server(sim).Studio = false
		connect(client.Sound.On, 20)
		connect(client.Gold.Observe, 20)
		connect(sim.Server.Buy.On, 20)
		expect(#logs).toBe(0)
	end)
end)

-- Give each script copy its own environment, script and function as the engine does.
describeLune("a script that starts over", function()
	local gui
	beforeEach(function()
		gui = TestHost.Raw.CreateInstance("Folder")
		gui.Name = "PileUpGui"
		gui.Parent = ReplicatedStorage
		Harness.Client(sim, sim.Players[1]).Host.Replaced =
			require(Signet.Platform.Roblox).Host("Client", Signet).Replaced
		shared.PileUpClient = client
	end)
	afterEach(function()
		gui:Destroy()
		shared.PileUpClient = nil
	end)

	local function start(source: string, name: string?): any
		local copy = TestHost.Raw.CreateInstance("LocalScript")
		copy.Name = name or "Sounds"
		copy.Source = source
		copy.Parent = gui
		TestHost.Raw.RunScript(copy)
		Harness.Frames(sim, 1)
		return copy
	end
	local PLAIN = "\nshared.PileUpClient.Sound.On(function() end)"

	it("warns at the second start, once", function()
		start(PLAIN):Destroy()
		expect(#logs).toBe(0)
		start(PLAIN):Destroy()
		expect(#logs).toBe(1)
		expect(logs[1].Message).toContain("the listener at ReplicatedStorage.PileUpGui.Sounds:2 is connected again")
		expect(logs[1].Message).toContain("its script is gone")
		start(PLAIN):Destroy()
		expect(#logs).toBe(1)
	end)

	it("sees it behind a loop over objects", function()
		local LOOP = "for _ = 1, 3 do\nshared.PileUpClient.Gold.Observe(function() end)\nend"
		start(LOOP):Destroy()
		expect(#logs).toBe(0)
		start(LOOP)
		expect(#logs).toBe(1)
		expect(logs[1].Event).toBe(NAME .. ".Gold")
	end)

	it("is quiet while the first script is still there, and about another script", function()
		start(PLAIN)
		start(PLAIN)
		start(PLAIN, "Music"):Destroy()
		start(PLAIN, "Steps")
		expect(#logs).toBe(0)
	end)

	it("is quiet when the connection is kept outside and disconnected before the next", function()
		local KEPT = "if shared.PileUpKept then shared.PileUpKept:Disconnect() end\n"
			.. "shared.PileUpKept = shared.PileUpClient.Gold.Observe(function() end)"
		for _ = 1, 4 do
			start(KEPT):Destroy()
		end
		shared.PileUpKept = nil
		expect(#logs).toBe(0)
	end)

	it("is quiet about a script that connects twice itself, also once it has left the game", function()
		local ON = "shared.PileUpClient.Sound.On(function() shared.PileUpHeard += 1 end)"
		local TWICE = `local function on() {ON} end\non()\ngame:GetService("RunService").Heartbeat:Wait()\non()`
		for _, source in { TWICE, "script.Parent = nil\n" .. TWICE } do
			start(source)
			TestHost.Step(2)
		end
		expect(#logs).toBe(0)
		shared.PileUpHeard = 0
		sim.Server.Sound.FireAll(1)
		sim.Step(1)
		expect(shared.PileUpHeard).toBe(4)
		shared.PileUpHeard = nil
	end)
end)
