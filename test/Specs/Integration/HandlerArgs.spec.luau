--!nonstrict
-- A nil request must retain its argument slot so the handler receives its call context.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("HandlerArgs", {
	Ping = Net.Call(t.None, t.Bool),
	Maybe = Net.Call(t.Optional(t.U8), t.Bool),
	Poll = Net.CallClient(t.None, t.U8),
	Ask = Net.CallClient(t.String(8), t.U8),
	Pair = Net.CallArgs(function(_a: number, _b: string) end)(t.Bool, t.U8, t.String(8)),
})

local function isContext(value: any): boolean
	return type(value) == "table" and type(value.Deadline) == "number" and type(value.Cancelled) == "boolean"
end

describe("call handler arguments", function()
	for _, mode in Harness.Modes do
		it(`passes (player, nil, call) / (nil, call) for t.None and the request otherwise in {mode}`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local player = sim.Players[1]
			local client = sim.As(player)
			local seen = {}
			sim.Server.Ping.Handle(function(...)
				seen.Ping = table.pack(...)
				return true
			end)
			sim.Server.Maybe.Handle(function(...)
				seen.Maybe = table.pack(...)
				return true
			end)
			sim.Server.Pair.Handle(function(...)
				seen.Pair = table.pack(...)
				return true
			end)
			client.Poll.Handle(function(...)
				seen.Poll = table.pack(...)
				return 1
			end)
			client.Ask.Handle(function(...)
				seen.Ask = table.pack(...)
				return 2
			end)

			expect(sim.Await(function()
				return client.Ping.Invoke()
			end)).toBe(true)
			expect(seen.Ping.n).toBe(3)
			expect(seen.Ping[1]).toBe(player)
			expect(seen.Ping[2]).toBe(nil)
			expect(isContext(seen.Ping[3])).toBe(true)

			expect(sim.Await(function()
				return client.Maybe.Invoke(nil)
			end)).toBe(true)
			expect(seen.Maybe.n).toBe(3)
			expect(seen.Maybe[2]).toBe(nil)
			expect(isContext(seen.Maybe[3])).toBe(true)
			sim.Await(function()
				return client.Maybe.Invoke(7)
			end)
			expect(seen.Maybe[2]).toBe(7)
			expect(isContext(seen.Maybe[3])).toBe(true)

			sim.Await(function()
				return client.Pair.Invoke(3, "x")
			end)
			expect(seen.Pair.n).toBe(3)
			expect(seen.Pair[2]).toBe(3)
			expect(seen.Pair[3]).toBe("x")

			expect(sim.Await(function()
				return sim.Server.Poll.Invoke(player)
			end)).toBe(1)
			expect(seen.Poll.n).toBe(2)
			expect(seen.Poll[1]).toBe(nil)
			expect(isContext(seen.Poll[2])).toBe(true)

			expect(sim.Await(function()
				return sim.Server.Ask.Invoke(player, "hi")
			end)).toBe(2)
			expect(seen.Ask.n).toBe(2)
			expect(seen.Ask[1]).toBe("hi")
			expect(isContext(seen.Ask[2])).toBe(true)
		end)
	end
end)
