--!nonstrict
-- The encoded key determines the Latest slot even when an outbound hook
-- reuses the value table.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Stream = require(ReplicatedStorage.Packages.Signet.Sched.Stream)
local Fanout = require(ReplicatedStorage.Packages.Signet.Sched.Fanout)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("LatestKeyHook", {
	Blob = Net.ToServer(t.Buffer(8192)),
	Up = Net.ToServer(t.U8),
	Move = Net.ToClient({ id = t.U8, n = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
})

describe("Latest key and outbound hooks", function()
	it("uses the encoded Latest key if a send hook reuses the table", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local p = sim.Players[1]
		local seen = {}
		sim.As(p).Move.On(function(v)
			seen[v.id] = v.n
		end)
		sim.ServerNet.Use({
			Name = "pool",
			Outbound = function(_, data)
				data.id = 0
			end,
		})
		sim.Server.Move.Fire(p, { id = 1, n = 8 })
		sim.Server.Move.Fire(p, { id = 2, n = 9 })
		sim.Step(3)
		expect(seen).toEqual({ 8, 9 })
	end)

	-- The send still holds its scratch streams when it reads the key
	-- again after encoding.
	it("sends a value whose key raises when it is read again, and strands nothing", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 2 })
		local p, q = table.unpack(sim.Players)
		local seen = {}
		sim.As(p).Move.On(function(v)
			table.insert(seen, { v.id, v.n })
		end)
		local n = 0
		local function value()
			local reads = 0
			n += 1
			local mine = n
			return setmetatable({}, {
				__index = function(_, field)
					if field == "n" then
						return mine
					end
					reads += 1
					if reads > 1 then
						error("read again")
					end
					return 5
				end,
			})
		end
		local move = sim.Server.Move
		local before = { Stream.Depth(), Fanout.TargetDepth() }
		move.FireList({}, value())
		for _, send in
			{
				function(v)
					move.Fire(p, v)
				end,
				move.FireAll,
				move.FireAll, -- armed
				function(v)
					move.FireList({ p, q }, v)
				end,
				function(v)
					move.FireExcept(q, v)
				end,
				function(v)
					move.FireAllEach({ v })
				end,
			}
		do
			send(value())
			sim.Step(2)
		end
		expect(seen).toEqual({ { 5, 2 }, { 5, 3 }, { 5, 4 }, { 5, 5 }, { 5, 6 }, { 5, 7 } })
		expect({ Stream.Depth(), Fanout.TargetDepth() }).toEqual(before)
	end)

	local SharedBundle = Net.Define("LatestKeyHookShared", {
		Read = Net.Call(t.U8, t.U8),
		Move = Net.ToClient({ id = t.U8, n = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
		Blob = Net.ToServer(t.Buffer(8192)),
		Up = Net.ToServer(t.U8),
	})
	for _, verb in { "FireList", "FireAll" } do
		it("uses the encoded key across shared sends with " .. verb, function()
			local sim = track.Loopback(SharedBundle, { Mode = "Off" })
			local p = sim.Players[1]
			local seen = {}
			sim.As(p).Move.On(function(v)
				seen[v.id] = v.n
			end)
			sim.ServerNet.Use({
				Name = "pool",
				Outbound = function(_, data)
					data.id = 0
				end,
			})
			for i = 1, 2 do
				local data = { id = i, n = i + 7 }
				if verb == "FireList" then
					sim.Server.Move.FireList({ p }, data)
				else
					sim.Server.Move.FireAll(data)
				end
			end
			sim.Step(3)
			expect(seen).toEqual({ 8, 9 })
		end)
	end
end)
