--!nonstrict
-- Loopback runs the engine components together through handshakes and
-- changes of session.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local Bundle = Net.Define("IntegrationEngine", {
	Big = Net.ToClient(t.Buffer(65536)),
	Upload = Net.ToServer(t.Buffer(32768), { RateLimit = "Upload" }),
	Note = Net.ToClient(t.U8),
	Ping = Net.ToServer(t.U8),
	Aim = Net.ToServer(t.Float(-1, 1, 1 / 1024)),
	Ask = Net.Call(t.U8, t.U8),
})

local sims = {}
local function loopback(options)
	local sim = SignetTest.Loopback(Bundle, options)
	table.insert(sims, sim)
	return sim
end

afterEach(function()
	for _, sim in sims do
		sim.Destroy()
	end
	table.clear(sims)
end)

local function filled(size: number): buffer
	local b = buffer.create(size)
	for i = 0, size - 1 do
		buffer.writeu8(b, i, i % 251)
	end
	return b
end

-- Net._Internal.FaceInfo resolves the server runtime from a face so we can inspect one
-- player's state.
local function serverState(sim, player)
	local rt = Net._Internal.FaceInfo(sim.Server.Ping)
	return rt, rt.PlayerStates[player]
end

describe("fragmentation", function()
	it("delivers a FireAll larger than one frame through B-lane FRAG chunks", function()
		local sim = loopback({ Players = 2 })
		local payload = filled(20000)
		local got = {}
		for _, player in sim.Players do
			sim.As(player).Big.On(function(data)
				got[player] = data
			end)
		end
		sim.Server.Big.FireAll(payload)
		sim.Step(10)
		for _, player in sim.Players do
			expect(got[player]).never.toBeNil()
			expect(buffer.len(got[player])).toBe(20000)
			expect(buffer.tostring(got[player])).toBe(buffer.tostring(payload))
		end
	end)

	it("reassembles a large client event and releases its memory charge", function()
		local sim = loopback()
		local alice = sim.Players[1]
		local got
		sim.Server.Upload.On(function(_player, data)
			got = data
		end)
		sim.As(alice).Upload.Fire(filled(30000))
		sim.Step(10)
		expect(got).never.toBeNil()
		expect(buffer.len(got)).toBe(30000)
		local _, ps = serverState(sim, alice)
		expect(ps.Memory).toBe(0)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("quarantine", function()
	it("keeps S2C flowing to a quarantined player, tells it once, and re-keys it on Unquarantine", function()
		local sim = loopback()
		local alice = sim.Players[1]
		local quarantined, notes, pings = 0, 0, 0
		sim.ClientNet(alice).Client.OnQuarantined(function()
			quarantined += 1
		end)
		sim.As(alice).Note.On(function()
			notes += 1
		end)
		sim.Server.Ping.On(function()
			pings += 1
		end)
		sim.ServerNet.Server.Flag(alice, "integration", "Critical")
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
		sim.Server.Note.Fire(alice, 1)
		sim.Step(3)
		expect(quarantined).toBe(1)
		expect(notes).toBe(1)
		sim.As(alice).Ping.Fire(1)
		sim.Step(3)
		expect(pings).toBe(0)

		local readies = 0
		local rekeyed = false
		sim.ServerNet.Server.OnReady(function(player, info)
			if player == alice then
				readies += 1
				rekeyed = info.Rekeyed
			end
		end)
		sim.ServerNet.Server.Unquarantine(alice)
		-- Key exchange runs in slices of real CPU time, so step until the new
		-- handshake finishes.
		for _ = 1, 300 do
			if readies > 0 then
				break
			end
			sim.Step(1)
		end
		sim.Step(3)
		expect(readies).toBe(1)
		expect(rekeyed).toBe(true)
		sim.As(alice).Ping.Fire(2)
		sim.Step(3)
		expect(pings).toBe(1)
	end)

	it("never strikes the old-key frames an honest client sends until it sees the Unquarantine REHELLO", function()
		local sim = loopback({ Conditions = { Latency = 0.1 } })
		local alice = sim.Players[1]
		sim.Step(30)
		local readies = 0
		sim.ServerNet.Server.OnReady(function()
			readies += 1
		end)
		sim.ServerNet.Server.Flag(alice, "integration", "Critical")
		sim.ServerNet.Server.Unquarantine(alice)
		local pings = 0
		sim.Server.Ping.On(function()
			pings += 1
		end)
		local after = 0
		-- Send every frame throughout the new handshake and for 20
		-- frames after readiness.
		for _ = 1, 600 do
			sim.As(alice).Ping.Fire(1)
			sim.Step(1)
			if readies > 0 then
				after += 1
				if after >= 20 then
					break
				end
			end
		end
		sim.Step(10)
		local kinds = {}
		for _, violation in sim.Violations(alice) do
			table.insert(kinds, violation.Kind)
		end
		expect(kinds).toEqual({ "Game" })
		expect(pings > 0).toBe(true)
	end)
end)

describe("logs and hooks", function()
	it("logs a violation under the VIOLATION code", function()
		local sim = loopback()
		local alice = sim.Players[1]
		local codes = {}
		local connection = Net.OnLog(function(record)
			table.insert(codes, record.Code)
		end)
		sim.Forge(alice, "Aim", 4)
		sim.Step(2)
		connection:Disconnect()
		expect(#sim.Violations(alice)).toBe(1)
		expect(table.find(codes, "VIOLATION")).never.toBeNil()
	end)

	it("reports an outbound Net.Use hook that yields, and the send still completes", function()
		local sim = loopback()
		local alice = sim.Players[1]
		local messages = {}
		local connection = Net.OnLog(function(record)
			if record.Code == "LISTENER_ERROR" then
				table.insert(messages, record.Message)
			end
		end)
		sim.ClientNet(alice).Use({
			Name = "IntegrationYield",
			Outbound = function()
				coroutine.yield()
				return false
			end,
		})
		local pings = 0
		sim.Server.Ping.On(function()
			pings += 1
		end)
		sim.As(alice).Ping.Fire(7)
		sim.Step(2)
		connection:Disconnect()
		expect(pings).toBe(1)
		expect(#messages).toBe(1)
		expect((string.find(messages[1], "must not yield", 1, true))).never.toBeNil()
	end)
end)

describe("teardown", function()
	it("settles a call parked on a runtime that stops as Disconnected", function()
		local sim = SignetTest.Loopback(Bundle)
		local alice = sim.Players[1]
		local result
		sim.Spawn(function()
			result = sim.As(alice).Ask.Try(1)
		end)
		sim.Step(1)
		expect(result).toBeNil()
		sim.Destroy()
		expect(result).never.toBeNil()
		expect(result.Ok).toBe(false)
		expect(result.Error).toBe("Disconnected")
	end)
end)
