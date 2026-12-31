--!nonstrict
-- The server packs flags in order, even when the last byte is only partly full. A bad
-- value must leave no part of the array queued.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Test = require(RS.DevPackages.SignetTest)
local Net = require(RS.Packages.Signet)
local describe, it, expect = Jest.describe, Jest.it, Jest.expect
local bundle = Net.Define("ServerFlagsCheck", {
	Flags = Net.ToClient(Net.T.Array(Net.T.Bool, 2048), { Broadcast = "Always" }),
}, { Audience = "Everyone" })
local function source(n, phase)
	local out = table.create(n)
	for k = 1, n do
		out[k] = (k * k + phase) % 17 < 9
	end
	return out
end
describe("Server flag packing", function()
	for _, mode in { "Off", "Integrity" } do
		it(`reads each value once in order and preserves partial bytes ({mode})`, function()
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 1, Seed = 7 })
			sim.Step(10)
			local sent, received = {}, {}
			sim.As(sim.Players[1]).Flags.On(function(v)
				table.insert(received, v)
			end)
			local evt = sim.Server.Flags
			for i, n in { 0, 1, 7, 8, 9, 15, 16, 17, 63, 64, 127, 128, 129, 997, 1000, 1024, 2047, 2048 } do
				local flags = source(n, i)
				table.insert(sent, flags)
				evt.FireAll(flags)
				local seen, order = 0, true
				local through = setmetatable({}, {
					__len = function()
						return n
					end,
					__index = function(_, k)
						seen += 1
						order = order and k == seen
						return flags[k]
					end,
				})
				evt.FireAll(through)
				table.insert(sent, flags)
				expect(seen).toBe(n)
				expect(order).toBe(true)
				sim.Step(2)
			end
			sim.Step(5)
			expect(#received).toBe(#sent)
			for i, want in sent do
				expect(received[i]).toEqual(want)
			end
			sim.Destroy()
		end)
		it(`drops malformed values without committing any prefix ({mode})`, function()
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 1, Seed = 7 })
			sim.Step(10)
			local event = sim.Server.Flags
			local got = {}
			sim.As(sim.Players[1]).Flags.On(function(v)
				table.insert(got, v)
			end)
			event.FireAll({ false, true })
			local stream = sim._ServerRuntime.Sched.BStream
			local before = { stream.Count, stream.N, stream.Heap }
			for k = 1, 17 do
				local bad = source(17, 11)
				bad[k] = 0
				pcall(event.FireAll, bad)
				expect({ stream.Count, stream.N, stream.Heap }).toEqual(before)
			end
			event.FireAll({ true, false })
			sim.Step(8)
			expect(got).toEqual({ { false, true }, { true, false } })
			sim.Destroy()
		end)
	end
end)
