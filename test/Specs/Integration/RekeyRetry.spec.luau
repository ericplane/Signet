--!nonstrict
-- When a key change returns Disconnected, the caller can retry immediately. The retry
-- waits for the new handshake.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local ServerSession = require(ReplicatedStorage.Packages.Signet.Session.Server)

local Bundle = Net.Define("RekeyRetry", {
	Ask = Net.Call(t.U8, t.U8, { Timeout = 30, InFlight = 16 }),
	Pick = Net.CallClient(t.U8, t.U8, { Timeout = 30, InFlight = 16 }),
})

local CALLERS = 6
local NUMBERS = require(ReplicatedStorage.Packages.Signet.Core.Const).Wire.CorrPool

for _, mode in Harness.Modes do
	describe(`Retry inside the re-key settle (Mode {mode})`, function()
		it("client: a retry made when the first call ends Disconnected waits for the new handshake", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local parked = 0
			sim.Server.Ask.Handle(function(_, v)
				if v < 100 then
					parked += 1
					coroutine.yield() -- first calls never answer
				end
				return v
			end)
			local client = sim.As(alice)
			local first, second = {}, {}
			for i = 1, CALLERS do
				sim.Spawn(function()
					first[i] = client.Ask.Try(i)
					if not first[i].Ok and first[i].Error == "Disconnected" then
						second[i] = client.Ask.Try(100 + i)
					end
				end)
			end
			Harness.StepUntil(sim, function()
				return parked == CALLERS
			end, 120, "handlers parked")
			local session = Harness.Session(sim, alice)
			local generation = session.Generation
			ServerSession.Rehello(Harness.Server(sim), session, 2)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice) and session.Generation > generation
			end, 1200, "Ready after the re-key")
			sim.Run(1)
			local seen, want = {}, {}
			for i = 1, CALLERS do
				local a, b = first[i], second[i]
				seen[i] = (if a == nil then "pending" elseif a.Ok then "ok" else tostring(a.Error))
					.. " then "
					.. (if b == nil then "pending" elseif b.Ok then "ok " .. tostring(b.Value) else tostring(b.Error))
				want[i] = "Disconnected then ok " .. tostring(100 + i)
			end
			expect(seen).toEqual(want)
			-- The first calls never answer, so the handshake must free their numbers.
			expect(#sim._ClientRuntime(alice).Client._Free).toBe(NUMBERS)
			local ps = Harness.PlayerState(sim, alice)
			expect(ps.RpcInFlight).toBe(CALLERS)
			sim.Run(30)
			expect({ ps.RpcInFlight, ps.Zombies, next(ps.RpcIn) }).toEqual({ 0, CALLERS })
		end)

		it("a call that waits for its handler gives its place back after the new handshake too", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local ps, session = Harness.PlayerState(sim, alice), Harness.Session(sim, alice)
			sim.Spawn(function()
				sim.As(alice).Ask.Try(1)
			end)
			sim.Run(0.2)
			expect(ps.RpcInFlight).toBe(1)
			local generation = session.Generation
			ServerSession.Rehello(Harness.Server(sim), session, 2)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice) and session.Generation > generation
			end, 1200, "Ready after the re-key")
			-- The call waits 5 seconds for a handler and 30 seconds for an answer.
			sim.Run(5)
			expect({ ps.RpcInFlight, next(ps.RpcIn) }).toEqual({ 0 })
		end)

		it("server: a CallClient retried when the first ends Disconnected reaches the re-keyed client", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local parked = 0
			sim.As(alice).Pick.Handle(function(v)
				if v < 100 then
					parked += 1
					coroutine.yield()
				end
				return v
			end)
			local first, second = {}, {}
			for i = 1, CALLERS do
				sim.Spawn(function()
					first[i] = sim.Server.Pick.Try(alice, i)
					if not first[i].Ok and first[i].Error == "Disconnected" then
						second[i] = sim.Server.Pick.Try(alice, 100 + i)
					end
				end)
			end
			Harness.StepUntil(sim, function()
				return parked == CALLERS
			end, 120, "client handlers parked")
			local session = Harness.Session(sim, alice)
			local generation = session.Generation
			ServerSession.Rehello(Harness.Server(sim), session, 2)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice) and session.Generation > generation
			end, 1200, "Ready after the re-key")
			sim.Run(1)
			local seen, want = {}, {}
			for i = 1, CALLERS do
				local a, b = first[i], second[i]
				seen[i] = (if a == nil then "pending" elseif a.Ok then "ok" else tostring(a.Error))
					.. " then "
					.. (if b == nil then "pending" elseif b.Ok then "ok " .. tostring(b.Value) else tostring(b.Error))
				want[i] = "Disconnected then ok " .. tostring(100 + i)
			end
			expect(seen).toEqual(want)
			expect(#session._Free).toBe(NUMBERS)
		end)
	end)
end
