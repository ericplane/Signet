--!nonstrict
-- These calls check how many arguments reach the handler and what happens when a hook,
-- a deadline or a missing handler prevents a reply.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("NeverRunCalls", {
	None = Net.CallArgs(function() end)(t.U8),
	One = Net.CallArgs(function(_a: number) end)(t.U8, t.U8),
	Two = Net.CallArgs(function(_a: number, _b: number) end)(t.U8, t.U8, t.U8),
	Three = Net.CallArgs(function(_a: number, _b: number, _c: number) end)(t.U8, t.U8, t.U8, t.U8),
	Late = Net.Call(t.U8, t.U8, { Timeout = 4 }),
	Later = Net.Call(t.U8, t.U8, { Timeout = 2 }),
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 1, CancelOnTimeout = true }),
})

for _, mode in Harness.Modes do
	describe("Calls nobody made (Mode " .. mode .. ")", function()
		it("hands a positional handler no, one, two and three arguments", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local p = sim.Players[1]
			local c, seen = sim.As(p), {}
			for name, answer in { None = 1, One = 2, Two = 3, Three = 4 } do
				sim.Server[name].Handle(function(...)
					seen[name] = { ... }
					return answer
				end)
			end
			local got = {}
			sim.Spawn(function()
				got = { c.None.Invoke(), c.One.Invoke(6), c.Two.Invoke(7, 8), c.Three.Invoke(9, 10, 11) }
			end)
			sim.Run(1)
			expect(got).toEqual({ 1, 2, 3, 4 })
			expect(seen).toEqual({ None = { p }, One = { p, 6 }, Two = { p, 7, 8 }, Three = { p, 9, 10, 11 } })
		end)
	end)
end

describe("Calls somebody stops", function()
	it("a client's handler is cut off at the deadline too, and the next call is answered", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local p = sim.Players[1]
		local slow, ended = true, 0
		sim.As(p).Ask.Handle(function(v)
			if slow then
				sim.Wait(5)
				ended += 1
			end
			return v
		end)
		sim.Run(0.5)
		local results = {}
		sim.Spawn(function()
			results[1] = sim.Server.Ask.Try(p, 1)
			slow = false
			results[2] = sim.Server.Ask.Try(p, 2)
		end)
		sim.Run(8)
		expect(results).toEqual({ { Ok = false, Error = "Timeout" }, { Ok = true, Value = 2 } })
		expect(ended).toBe(0)
	end)

	it("a call an inbound hook vetoes is Rejected, counted, and never reaches its handler", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local ran = 0
		sim.Server.Late.Handle(function(_, v)
			ran += 1
			return v
		end)
		sim.ServerNet.Use({
			Name = "NeverRunVeto",
			Inbound = function(_, v)
				return v ~= 13
			end,
		})
		local results = {}
		sim.Spawn(function()
			results[1] = sim.As(sim.Players[1]).Late.Try(13)
			results[2] = sim.As(sim.Players[1]).Late.Try(14)
		end)
		sim.Run(1)
		expect(results).toEqual({ { Ok = false, Error = "Rejected" }, { Ok = true, Value = 14 } })
		expect(ran).toBe(1)
		expect(sim.Stats().Definitions["NeverRunCalls.Late"].DroppedByReason.UseVeto).toBe(1)
		expect(Harness.PlayerState(sim, sim.Players[1]).RpcInFlight).toBe(0)
	end)
end)

describe("Calls that wait for a handler", function()
	it("end each at its own time, and a player who leaves takes only their own along", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 2 })
		local p1, p2 = sim.Players[1], sim.Players[2]
		local results = {}
		for name, call in { Short = sim.As(p1).Later, Long = sim.As(p1).Late, Other = sim.As(p2).Late } do
			sim.Spawn(function()
				results[name] = call.Try(1)
			end)
		end
		sim.Run(1)
		local waiting = Harness.Server(sim).Rpc.Waiting
		expect(#waiting).toBe(3)
		sim.RemovePlayer(p2)
		expect(#Harness.Server(sim).Rpc.Waiting).toBe(2)
		local ps = Harness.PlayerState(sim, p1)
		expect(ps.RpcInFlight).toBe(2)
		sim.Run(1.5)
		expect(results.Short.Error).toBe("NoHandler")
		expect(ps.RpcInFlight).toBe(1)
		expect(results.Long).toBeNil()
		sim.Server.Late.Handle(function(_, v)
			return v + 1
		end)
		sim.Run(0.5)
		expect(results.Long).toEqual({ Ok = true, Value = 2 })
		expect(#Harness.Server(sim).Rpc.Waiting).toBe(0)
	end)
end)
