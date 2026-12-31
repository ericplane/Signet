--!nonstrict
-- Wait takes one queued event and leaves the rest for the next Wait or the first
-- listener.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("WaitQueue", {
	Note = Net.ToClient(t.U8),
	Ping = Net.ToServer(t.U8),
})

describe("Wait() on a reliable event", function()
	it("client: three records queued before the first Wait reach three Waits", function()
		local sim = track.Loopback(Bundle, {})
		local alice = sim.Players[1]
		for i = 1, 3 do
			sim.Server.Note.Fire(alice, i)
		end
		sim.Step(3)
		local got = {}
		local client = sim.As(alice)
		sim.Spawn(function()
			for i = 1, 3 do
				got[i] = client.Note.Wait()
			end
		end)
		sim.Step(3)
		expect(got).toEqual({ 1, 2, 3 })
	end)

	it("server: a Wait loop whose body yields a frame loses no record of a burst", function()
		local sim = track.Loopback(Bundle, {})
		local alice = sim.Players[1]
		local got = {}
		sim.Spawn(function()
			for i = 1, 3 do
				local _, v = sim.Server.Ping.Wait()
				got[i] = v
				sim.Wait() -- one frame of work per event
			end
		end)
		local client = sim.As(alice)
		for i = 1, 3 do
			client.Ping.Fire(i)
		end
		sim.Step(8)
		expect(got).toEqual({ 1, 2, 3 })
	end)
end)
