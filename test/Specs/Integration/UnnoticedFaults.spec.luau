--!nonstrict
-- These cases check what the game sees when startup spans several Heartbeats, a reply
-- outlives its keys or a frame reaches its limits.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SessionServer = require(ReplicatedStorage.Packages.Signet.Session.Server)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local FAST = { RateLimit = { PerSecond = 500, Burst = 500 } }
local Bundle = Net.Define("UnnoticedFaults", {
	Up = Net.ToServer(t.U32, FAST),
	Down = Net.ToClient({ n = t.U8, list = t.Array(t.Instance.Part, 255) }, { Broadcast = "Always" }),
})
local Calls = Net.Define("UnnoticedCalls", { Ask = Net.Call(t.U8, t.U8), Tell = Net.CallClient(t.U8, t.U8) })

describe("the server's key and its joins, over several Heartbeats", function()
	-- Each processor clock read costs step seconds.
	local function slow(rt, step: number)
		local at = rt.Clock.Now()
		rt.Clock.Cpu = function()
			at += step
			return at
		end
	end
	it("the key is made while nobody is there and nothing else happens", function()
		local sim = track.Loopback(Bundle, { Players = 0, Manual = true, Mode = "Integrity" })
		local server = Harness.Server(sim)
		slow(server, 0.0005)
		sim.Run(1 / 60)
		expect(server.ServerHandshake.Public).toBeNil()
		sim.Run(10)
		expect(server.ServerHandshake.Public).never.toBeNil()
	end)
	it("a crowd that joins at once is let in over many Heartbeats, and all of it", function()
		local sim = track.Loopback(Bundle, { Players = 0, Manual = true, Mode = "Integrity" })
		local server = Harness.Server(sim)
		sim.Run(1)
		slow(server, 0.0005)
		for _ = 1, 40 do
			local player = sim.AddPlayer({ LoadDelay = 0.01 })
			-- ServerRandom makes the job fit one slice.
			sim.ClientNet(player).Configure({ Client = { KeyExchange = "ServerRandom" } })
		end
		local function welcomed(): number
			local n = 0
			for _, session in server.Sessions do
				n += if session.Keys ~= nil then 1 else 0
			end
			return n
		end
		local before, most = 0, 0
		for _ = 1, 120 do
			sim.Run(1 / 60)
			local now = welcomed()
			most, before = math.max(most, now - before), now
		end
		expect(before).toBe(40)
		expect(most).toBeLessThan(10)
	end)
end)

it("a slow answer from before a re-key is never taken for that of a later call", function()
	for _, side in { "Ask", "Tell" } do
		local sim = track.Loopback(Calls, { Players = 1, Mode = "Integrity", Conditions = { Latency = 0.02 } })
		local player = sim.Players[1]
		local ran = {}
		local function handle(n: number): number
			table.insert(ran, n)
			sim.Wait(if n == 1 then 0.6 else 1)
			return n * 10
		end
		sim.Server.Ask.Handle(function(_, n)
			return handle(n)
		end)
		sim.As(player).Tell.Handle(handle)
		local got = {}
		local function call(n: number)
			sim.Spawn(function()
				local reply = if side == "Ask" then sim.As(player).Ask.Try(n) else sim.Server.Tell.Try(player, n)
				got[n] = if reply.Ok then reply.Value else reply.Error
			end)
		end
		call(1)
		sim.Run(0.1)
		SessionServer.Rehello(Harness.Server(sim), Harness.Session(sim, player), Harness.Const.Rehello.FlushError)
		sim.Run(0.2)
		expect(Harness.Ready(sim, player)).toBe(true)
		call(2)
		sim.Run(2)
		expect(ran).toEqual({ 1, 2 })
		expect(got[2]).toBe(20)
		expect(got[1] == "Disconnected" or got[1] == "Timeout").toBe(true)
	end
end)

describe("ClientFlush", function()
	local function sums(sim, player): number
		local total = 0
		for _, n in sim.ClientNet(player).Stats().Phase do
			total += n
		end
		return total
	end
	local function stream(config, change)
		local sim = track.Loopback(Bundle, { Players = 1, Config = { Server = config } })
		local player = sim.Players[1]
		local up = sim.As(player).Up
		local heard = 0
		sim.Server.Up.On(function()
			heard += 1
		end)
		for i = 1, 120 do
			if i == 61 and change ~= nil then
				change(sim)
			end
			up.Fire(i)
			sim.Run(1 / 60)
		end
		sim.Run(0.2)
		expect(heard).toBe(120)
		return sim, player
	end
	it("is Phase only at the default FlushHz, whatever the config asks for", function()
		local sim, player = stream({ ClientFlush = "Phase" })
		expect(sums(sim, player)).toBeGreaterThan(0)
		sim, player = stream({ ClientFlush = "Phase", Limits = { FlushHz = 30 } })
		expect(sums(sim, player)).toBe(0)
		expect(Harness.Server(sim).Gate.Phase).toBe(false)
	end)
	it("a Net.Configure while players are in counts from the next frame on", function()
		local sim = stream({}, function(running)
			expect(Harness.Server(running).Gate.Phase).toBe(true)
			running.ServerNet.Configure({ Server = { ClientFlush = "Timer", MaxRewind = 0.25 } })
		end)
		local gate = Harness.Server(sim).Gate
		expect({ gate.Phase, gate.MaxRewind }).toEqual({ false, 0.25 })
	end)
end)

it("a client with more defines than one frame can acknowledge has all of them", function()
	local bundles = {}
	for i = 1, 9 do
		bundles[i] = Net.Define(`UnnoticedAcks{i}`, { Up = Net.ToServer(t.U8, FAST), Down = Net.ToClient(t.U8) })
	end
	for _, mode in Harness.Modes do
		local sim = track.Loopback(Bundle, {
			Players = 0,
			Mode = mode,
			Defines = bundles,
			Config = { Server = { Limits = { MaxRelFrame = 40 } } },
		})
		Harness.Server(sim).Studio = false -- Studio client can answer twice
		local player = sim.AddPlayer()
		local up, down = {}, {}
		for i, bundle in bundles do
			sim.ServerOf(bundle).Up.On(function(_, v)
				up[i] = v
			end)
			sim.AsOf(bundle, player).Down.On(function(v)
				down[i] = v
			end)
			sim.AsOf(bundle, player).Up.Fire(i)
			sim.ServerOf(bundle).Down.FireAll(i)
		end
		sim.Run(1)
		expect(up).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8, 9 })
		expect(down).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8, 9 })
		expect(sim.Violations(player)).toEqual({})
	end
end)

it("one event carries 255 Instances to everyone, the most a frame may", function()
	local sim = track.Loopback(Bundle, { Players = 2 })
	local folder, list = Instance.new("Folder"), {}
	folder.Parent = workspace
	for i = 1, 255 do
		list[i] = Instance.new("Part")
		list[i].Parent = folder
	end
	local got = {}
	for i, player in sim.Players do
		sim.As(player).Down.On(function(v)
			got[i] = #v.list
		end)
	end
	sim.Server.Down.FireAll({ n = 1, list = list })
	sim.Run(0.2)
	folder:Destroy()
	expect(got).toEqual({ 255, 255 })
end)
