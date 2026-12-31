--!nonstrict
-- A new session can reuse a call number while an earlier handler still runs. Check how
-- late replies, waiting duplicates, cancellations and unsent requests affect the calls
-- and their counts.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local ServerSession = require(ReplicatedStorage.Packages.Signet.Session.Server)

local Bundle = Net.Define("CallsAcrossKeys", {
	Ask = Net.Call(t.U8, t.U8, { Timeout = 30, InFlight = 16 }),
	Quick = Net.Call(t.U8, t.U8, { Timeout = 2, InFlight = 16 }),
	Buy = Net.Call(t.U8, t.U8, { Idempotent = true, Timeout = 30, InFlight = 16 }),
	Slow = Net.Call(t.U8, t.U8, { Timeout = 3, CancelOnTimeout = true, InFlight = 16 }),
	Pick = Net.CallClient(t.U8, t.U8, { Timeout = 30, InFlight = 16 }),
})

local NUMBERS = require(ReplicatedStorage.Packages.Signet.Core.Const).Wire.CorrPool

local function rekey(sim, player)
	local session = Harness.Session(sim, player)
	local generation = session.Generation
	ServerSession.Rehello(Harness.Server(sim), session, 2)
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, player) and session.Generation > generation
	end, 1200, "Ready after the re-key")
end

-- Count free numbers, duplicates in the free list, held numbers and numbers
-- both free and in use.
local function numbers(owner)
	local seen, twice, held, both = {}, 0, 0, 0
	for _, corr in owner._Free or {} do
		twice += if seen[corr] then 1 else 0
		seen[corr] = true
	end
	for _ in owner._Held or {} do
		held += 1
	end
	for corr in owner.RpcOut or {} do
		both += if seen[corr] then 1 else 0
	end
	return { #(owner._Free or {}), twice, held, both }
end

local function only(out)
	local found, n = nil, 0
	for corr in out do
		found, n = corr, n + 1
	end
	return found, n
end

local function text(r)
	return if r == nil then "pending" elseif r.Ok then "ok " .. tostring(r.Value) else tostring(r.Error)
end

for _, mode in Harness.Modes do
	describe(`Calls around new keys (Mode {mode})`, function()
		it("client call: the old handler's answer does not reach the new call of the same number", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local threads = {}
			sim.Server.Ask.Handle(function(_, v)
				threads[v] = coroutine.running()
				coroutine.yield()
				return v + 50
			end)
			local client, cs = sim.As(alice), sim._ClientRuntime(alice).Client
			local r1, r2
			sim.Spawn(function()
				r1 = client.Ask.Try(1)
			end)
			Harness.StepUntil(sim, function()
				return threads[1] ~= nil
			end, 120, "first handler parked")
			local corr1 = only(cs.RpcOut)
			rekey(sim, alice)
			sim.Run(0.5)
			expect(text(r1)).toBe("Disconnected")
			sim.Spawn(function()
				r2 = client.Ask.Try(2)
			end)
			Harness.StepUntil(sim, function()
				return threads[2] ~= nil
			end, 240, "second handler parked")
			local corr2 = only(cs.RpcOut)
			-- The late answer can collide with the new call only if
			-- the number is reused.
			expect(corr2).toBe(corr1)
			local ps = Harness.PlayerState(sim, alice)
			expect(ps.RpcInFlight).toBe(2)
			coroutine.resume(threads[1])
			sim.Run(1)
			expect({ text(r2), ps.RpcInFlight }).toEqual({ "pending", 1 })
			coroutine.resume(threads[2])
			sim.Run(1)
			expect(text(r2)).toBe("ok 52")
			expect({ ps.RpcInFlight, ps.Zombies, next(ps.RpcIn), next(ps.RpcPerMember) }).toEqual({ 0, 0 })
			expect(numbers(cs)).toEqual({ NUMBERS, 0, 0, 0 })
			expect(Harness.Security(Harness.Server(sim)).Strikes or 0).toBe(0)
		end)

		it("server call: the old client handler's answer does not reach the new call of the same number", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local threads = {}
			sim.As(alice).Pick.Handle(function(v)
				threads[v] = coroutine.running()
				coroutine.yield()
				return v + 50
			end)
			local session = Harness.Session(sim, alice)
			local r1, r2
			sim.Spawn(function()
				r1 = sim.Server.Pick.Try(alice, 1)
			end)
			Harness.StepUntil(sim, function()
				return threads[1] ~= nil
			end, 120, "first handler parked")
			local corr1 = only(session.RpcOut)
			rekey(sim, alice)
			sim.Run(0.5)
			expect(text(r1)).toBe("Disconnected")
			sim.Spawn(function()
				r2 = sim.Server.Pick.Try(alice, 2)
			end)
			Harness.StepUntil(sim, function()
				return threads[2] ~= nil
			end, 240, "second handler parked")
			expect((only(session.RpcOut))).toBe(corr1)
			coroutine.resume(threads[1])
			sim.Run(1)
			expect(text(r2)).toBe("pending")
			coroutine.resume(threads[2])
			sim.Run(1)
			expect(text(r2)).toBe("ok 52")
			expect(numbers(session)).toEqual({ NUMBERS, 0, 0, 0 })
			local state = sim._ClientRuntime(alice).Rpc
			expect(next(state.ClientIn)).toBeNil()
		end)

		it("numbers held for answers that never came are free once, and serve again", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			sim.Server.Quick.Handle(function(_, v)
				if v < 100 then
					coroutine.yield()
				end
				return v
			end)
			local client, cs = sim.As(alice), sim._ClientRuntime(alice).Client
			local first, second = {}, {}
			for i = 1, 5 do
				sim.Spawn(function()
					first[i] = client.Quick.Try(i)
				end)
			end
			sim.Run(8)
			local seen = {}
			for i = 1, 5 do
				seen[i] = text(first[i])
			end
			expect(seen).toEqual({ "Timeout", "Timeout", "Timeout", "Timeout", "Timeout" })
			expect(numbers(cs)).toEqual({ NUMBERS - 5, 0, 5, 0 })
			rekey(sim, alice)
			expect(numbers(cs)).toEqual({ NUMBERS, 0, 0, 0 })
			for i = 1, 5 do
				sim.Spawn(function()
					second[i] = client.Quick.Try(100 + i)
				end)
			end
			sim.Run(2)
			for i = 1, 5 do
				seen[i] = text(second[i])
			end
			expect(seen).toEqual({ "ok 101", "ok 102", "ok 103", "ok 104", "ok 105" })
			expect(numbers(cs)).toEqual({ NUMBERS, 0, 0, 0 })
			local ps = Harness.PlayerState(sim, alice)
			expect({ ps.RpcInFlight, next(ps.RpcIn), next(ps.RpcPerMember) }).toEqual({ 0 })
		end)

		it(
			"an idempotent call with a parked duplicate: both ends count right, and the key answers the next session",
			function()
				local sim = track.Loopback(Bundle, { Mode = mode })
				local alice = sim.Players[1]
				local thread, runs = nil, 0
				sim.Server.Buy.Handle(function(_, v)
					runs += 1
					thread = coroutine.running()
					coroutine.yield()
					return v + 50
				end)
				local client, cs = sim.As(alice), sim._ClientRuntime(alice).Client
				local ps = Harness.PlayerState(sim, alice)
				local r1, r2, r3
				sim.Spawn(function()
					r1 = client.Buy.Try(1, { Key = "one" })
				end)
				sim.Spawn(function()
					r2 = client.Buy.Try(1, { Key = "one" })
				end)
				Harness.StepUntil(sim, function()
					return ps.RpcInFlight == 2
				end, 240, "the handler and its duplicate")
				rekey(sim, alice)
				sim.Run(0.5)
				expect({ text(r1), text(r2), ps.RpcInFlight }).toEqual({ "Disconnected", "Disconnected", 2 })
				sim.Spawn(function()
					r3 = client.Buy.Try(1, { Key = "one" })
				end)
				Harness.StepUntil(sim, function()
					return ps.RpcInFlight == 3
				end, 240, "the duplicate of the new session")
				coroutine.resume(thread)
				sim.Run(1)
				expect({ text(r3), runs }).toEqual({ "ok 51", 1 })
				expect({ ps.RpcInFlight, ps.Zombies, next(ps.RpcIn), next(ps.RpcPerMember) }).toEqual({ 0, 0 })
				expect(numbers(cs)).toEqual({ NUMBERS, 0, 0, 0 })
			end
		)

		-- Undrain keeps the reliable queue for the next session. Rekeyed must still
		-- finish the unsent CallClient with "Disconnected" and release its number.
		it("server call unsent at the REHELLO: the next call of its number gets its own answer", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local threads, got = {}, {}
			sim.As(alice).Pick.Handle(function(v)
				table.insert(got, v)
				threads[v] = coroutine.running()
				coroutine.yield()
				return v + 50
			end)
			local session = Harness.Session(sim, alice)
			local r1, r2
			sim.Spawn(function()
				r1 = sim.Server.Pick.Try(alice, 1)
			end)
			local corr1 = only(session.RpcOut)
			expect(corr1 ~= nil and corr1 <= NUMBERS).toBe(true)
			-- Rekey in the same frame, before the request can flush.
			rekey(sim, alice)
			sim.Run(0.5)
			expect(text(r1)).toBe("Disconnected")
			sim.Spawn(function()
				r2 = sim.Server.Pick.Try(alice, 2)
			end)
			local corr2 = only(session.RpcOut)
			sim.Run(1)
			for _, thread in threads do
				coroutine.resume(thread)
			end
			sim.Run(1)
			for _, thread in threads do
				if coroutine.status(thread) == "suspended" then
					coroutine.resume(thread)
				end
			end
			sim.Run(1)
			expect({ text(r2), corr2 == corr1, table.concat(got, ",") }).toEqual({ "ok 52", true, "2" })
			expect(numbers(session)).toEqual({ NUMBERS, 0, 0, 0 })
		end)

		it("a CancelOnTimeout handler disowned by new keys is cancelled at its deadline and leaves no count", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local began, ended = 0, 0
			sim.Server.Slow.Handle(function(_, v)
				began += 1
				coroutine.yield()
				ended += 1
				return v
			end)
			local client, cs = sim.As(alice), sim._ClientRuntime(alice).Client
			local ps = Harness.PlayerState(sim, alice)
			local r1
			sim.Spawn(function()
				r1 = client.Slow.Try(1)
			end)
			Harness.StepUntil(sim, function()
				return began == 1
			end, 120, "handler parked")
			rekey(sim, alice)
			expect({ text(r1), ps.RpcInFlight }).toEqual({ "Disconnected", 1 })
			sim.Run(10)
			expect({ ended, ps.RpcInFlight, ps.Zombies, ps.SuspendedListeners, next(ps.RpcIn), next(ps.RpcPerMember) }).toEqual({
				0,
				0,
				0,
				0,
			})
			expect(numbers(cs)).toEqual({ NUMBERS, 0, 0, 0 })
		end)
	end)
end
