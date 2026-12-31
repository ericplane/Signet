--!nonstrict
-- These checks measure how much memory repeated server sends retain after warm-up.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Flush = require(Signet.Sched.Flush)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("AllocationPaths", {
	Tick = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Note = Net.ToClient(t.U8),
	Wave = Net.ToClient(t.Array(t.U32, 300), { Broadcast = "Always" }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local PLAYERS = 40

local function quietServer()
	local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = PLAYERS })
	local srt = Harness.Server(sim)
	srt.Transport.FireClient = function() end
	srt.Transport.FireAllClients = function() end
	local mock = sim._MockNet
	local function heartbeat()
		mock.Now += 1 / 60
		Flush.Heartbeat(srt, 1 / 60)
	end
	return sim, heartbeat
end

-- The difference over n calls gives the average allocation in bytes per call.
local function bytesPer(fn, n: number): number
	local before = collectgarbage("count")
	for i = 1, n do
		fn(i)
	end
	return (collectgarbage("count") - before) * 1024 / n
end

describe("send-path allocation", function()
	it("unreliable fires: a server Heartbeat allocates about one frame per player, no packer closures", function()
		local sim, heartbeat = quietServer()
		local fire = sim.Server.Tick.Fire
		local players = sim.Players
		local function round(i)
			for j = 1, #players do
				fire(players[j], (i + j) % 256)
			end
			heartbeat()
		end
		for i = 1, 20 do
			round(i)
		end
		local perPlayer = bytesPer(round, 60) / PLAYERS
		-- The small sealed datagram is unavoidable. Datagram.Pack should allocate
		-- nothing else.
		expect(perPlayer < 200).toBe(true)
	end)

	it("FireAll of a small record (unicast copies) builds no target list", function()
		local sim, heartbeat = quietServer()
		local fireAll = sim.Server.Note.FireAll
		for i = 1, 20 do
			for _ = 1, 10 do
				fireAll(i % 256)
			end
			heartbeat()
		end
		local total, calls = 0, 0
		for i = 1, 20 do
			total += bytesPer(function(k)
				fireAll((i + k) % 256)
			end, 10) * 10
			calls += 10
			heartbeat()
		end
		expect(total / calls < 100).toBe(true)
	end)

	it("FireAll on the broadcast lane allocates no closure and walks no ready session", function()
		local sim, heartbeat = quietServer()
		local fireAll = sim.Server.Wave.FireAll
		local values = table.create(300, 123456)
		for _ = 1, 5 do
			for _ = 1, 4 do
				fireAll(values)
			end
			heartbeat()
		end
		local total, calls = 0, 0
		for _ = 1, 10 do
			total += bytesPer(function()
				fireAll(values)
			end, 4) * 4
			calls += 4
			heartbeat()
		end
		expect(total / calls < 40).toBe(true)
	end)
end)
