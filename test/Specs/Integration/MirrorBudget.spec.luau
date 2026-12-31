--!nonstrict
-- The client's copy of the server's inbound budget never blocks a record the server
-- would accept.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("MirrorBudget", {
	Blob = Net.ToServer(t.Buffer(8192)),
	Up = Net.ToServer(t.U8),
	Move = Net.ToClient({ id = t.U8, n = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
})

describe("Client budget mirror", function()
	for _, mode in Harness.Modes do
		it("drains a legal record larger than the mirrored burst in " .. mode, function()
			local sim = track.Loopback(Bundle, {
				Mode = mode,
				Config = { Server = { Limits = { RelBps = 4096, RelBpsBurst = 4096 } } },
			})
			local c = sim.As(sim.Players[1])
			local seen = {}
			sim.Server.Blob.On(function(_, b)
				table.insert(seen, buffer.len(b))
			end)
			sim.Server.Up.On(function(_, n)
				table.insert(seen, n)
			end)
			c.Blob.Fire(buffer.create(5000))
			c.Up.Fire(7)
			sim.Run(4)
			expect(seen).toEqual({ 5000, 7 })
		end)
	end

	local Costly = Net.Define("MirrorBudgetCostly", { Save = Net.ToServer(t.U8, { Cost = 100 }) })
	for _, mode in Harness.Modes do
		it("sends an event that costs the whole EventsBurst in " .. mode, function()
			local sim = track.Loopback(Costly, {
				Mode = mode,
				Config = { Server = { Limits = { EventsBurst = 100 } } },
			})
			local alice = sim.Players[1]
			local got = {}
			sim.Server.Save.On(function(_, v)
				table.insert(got, v)
			end)
			sim.Run(1)
			sim.As(alice).Save.Fire(8)
			sim.Run(1)
			expect(got).toEqual({ 8 })
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	local TinyBundle = Net.Define("MirrorBudgetTiny", {
		Read = Net.Call(t.U8, t.U8),
		Move = Net.ToClient({ id = t.U8, n = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
		Blob = Net.ToServer(t.Buffer(8192)),
		Up = Net.ToServer(t.U8),
	})
	for _, mode in Harness.Modes do
		it("drains a tiny record with a worst case above the mirror burst in " .. mode, function()
			local sim = track.Loopback(TinyBundle, {
				Mode = mode,
				Config = { Server = { Limits = { HeapPerSecond = 9000, HeapBurst = 9000 } } },
			})
			local c = sim.As(sim.Players[1])
			local seen = {}
			sim.Server.Blob.On(function(_, b)
				table.insert(seen, buffer.len(b))
			end)
			sim.Server.Up.On(function(_, n)
				table.insert(seen, n)
			end)
			c.Blob.Fire(buffer.create(1))
			c.Up.Fire(7)
			sim.Run(4)
			expect(seen).toEqual({ 1, 7 })
		end)
	end
end)
