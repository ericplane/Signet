--!nonstrict
-- Luau can yield across xpcall, so one protected call spans many Heartbeats. A failure
-- ends the call. The same thread must log the error and park a new call even after
-- repeated failures, without losing the next frame's sends.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local Net = require(ReplicatedStorage.Packages.Signet)
local Flush = require(ReplicatedStorage.Packages.Signet.Sched.Flush)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local function newSim()
	local bundle = Net.Define("FlushOneCall", {
		-- selene: allow(unused_variable)
		Note = Net.ToClient(t.U16),
	})
	return SignetTest.Loopback(bundle, { Players = 1, Seed = 11 })
end

describe("Flush: one protected call for the flush thread's life", function()
	it("recovers from failing frames in a row and flushes every frame after them", function()
		local sim = newSim()
		local srt = sim._ServerRuntime
		local player = sim.Players[1]
		local heard = {}
		sim.As(player).Note.On(function(value)
			table.insert(heard, value)
		end)
		local records = {}
		local connection = Net.OnLog(function(record)
			table.insert(records, record)
		end)
		sim.Step(5)
		local real = Flush.Heartbeat
		local fail = 0
		Flush.Heartbeat = function(rt, dt)
			if rt == srt and fail > 0 then
				fail -= 1
				-- Fail after the frame clock and Beat run, as a throwing handler would.
				real(rt, dt)
				error("frame exploded")
			end
			return real(rt, dt)
		end
		local thread = srt.Sched.Thread
		for round = 1, 3 do
			fail = 2
			sim.Server.Note.Fire(player, round)
			sim.Step(4)
			-- Recovery must keep the original thread.
			expect(srt.Sched.Thread).toBe(thread)
			expect(coroutine.status(thread)).toBe("suspended")
		end
		sim.Server.Note.Fire(player, 99)
		sim.Step(3)
		Flush.Heartbeat = real
		connection:Disconnect()
		local failed = 0
		for _, record in records do
			if record.Code == "FLUSH_ERROR" then
				failed += 1
				expect(string.find(tostring(record.Message), "frame exploded", 1, true) ~= nil).toBe(true)
			end
		end
		expect(failed >= 1).toBe(true)
		expect(heard).toEqual({ 1, 2, 3, 99 })
		local before = srt.Frame
		sim.Step(2)
		expect(srt.Frame).toBe(before + 2)
	end)

	it("defers each frame through the scheduler of the moment", function()
		local sim = newSim()
		local srt = sim._ServerRuntime
		sim.Step(5)
		local real, held = srt.Scheduler.Defer, nil
		srt.Scheduler.Defer = function(th, ...)
			if th == srt.Sched.Thread then
				held = table.pack(th, ...)
				return th
			end
			return real(th, ...)
		end
		local before = srt.Frame
		-- A calm Heartbeat would defer nothing.
		srt.Sched.Air[AIR.CALMFRAME] = 0
		sim.Step(1)
		srt.Scheduler.Defer = real
		expect(held).never.toBeNil()
		expect(srt.Frame).toBe(before)
		expect(srt.Sched.Scheduled).toBe(true)
		real(table.unpack(held, 1, held.n))
		sim.Step(1)
		expect(srt.Frame > before).toBe(true)
	end)
end)
