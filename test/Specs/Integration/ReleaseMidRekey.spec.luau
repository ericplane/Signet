--!nonstrict
-- A client waiting on the server's X25519 job has already discarded its previous keys.
-- If the server flags and releases the player during that wait, a REHELLO sealed with
-- those keys cannot reach the client.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("ReleaseMidRekey", {
	Ping = Net.Duplex(t.U16),
	Trigger = Net.ToServer(t.U8, { RateLimit = { PerSecond = 120, Burst = 120 } }),
})

for times = 1, 2 do
	it(`recovers after {times} flag and release cycles inside one key exchange`, function()
		local sim = track.Loopback(Bundle, { Players = 2, Seed = 600 + times, Conditions = { Latency = 0.02 } })
		local alice, bob = sim.Players[1], sim.Players[2]
		local server = sim.ServerNet.Server
		local session = Harness.Server(sim).Sessions[alice]
		local caught = false
		sim.Server.Trigger.On(function()
			if not caught and session.State == "Keyx" and session._Queued and session.Keys ~= nil then
				caught = true
				for _ = 1, times do
					server.Flag(alice, "mid-rekey", "Critical")
					server.Unquarantine(alice)
				end
			end
		end)
		server.Flag(alice, "start-rekey", "Critical")
		server.Unquarantine(alice)
		for _ = 1, 90 do
			if caught then
				break
			end
			sim.As(bob).Trigger.Fire(1)
			sim.Run(1 / 60)
		end
		expect(caught).toBe(true)

		for _ = 1, 900 do
			if server.IsReady(alice) and sim.ClientNet(alice).Client.IsReady() then
				break
			end
			sim.Run(1 / 60)
		end
		local got = {}
		sim.As(alice).Ping.On(function(value)
			table.insert(got, value)
		end)
		sim.Server.Ping.Fire(alice, 42)
		sim.Step(6)
		expect(got).toEqual({ 42 })
	end)
end

for _, delay in { 0, 1 } do
	it(`recovers when released {delay} frames after a flag, while the client derives the new keys`, function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 7 })
		local alice = sim.Players[1]
		local client, session = Harness.Client(sim, alice), Harness.Session(sim, alice)
		local server = sim.ServerNet.Server
		local cpu, original = 0, client.Clock.Cpu
		client.Clock.Cpu = function()
			cpu += 0.0004 -- spread client work over several Heartbeats
			return cpu
		end
		server.Flag(alice, "start-rekey", "Critical")
		server.Unquarantine(alice)
		Harness.StepUntil(sim, function()
			return session.State == "Await" and client.Client.State == "Deriving"
		end, 450, "a client deriving its second keys")
		server.Flag(alice, "mid-derive", "Critical")
		if delay > 0 then
			Harness.Frames(sim, delay)
		end
		expect(client.Client.State).toBe("Deriving")
		server.Unquarantine(alice)
		Harness.Frames(sim, 4)
		client.Clock.Cpu = original
		sim.Run(20)
		expect({ session.State, client.Client.State }).toEqual({ "Est", "Ready" })
		local got = {}
		sim.As(alice).Ping.On(function(value)
			table.insert(got, value)
		end)
		sim.Server.Ping.Fire(alice, 42)
		sim.Step(6)
		expect(got).toEqual({ 42 })
	end)
end
