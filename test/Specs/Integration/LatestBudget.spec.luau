--!nonstrict
-- Under sustained load, Latest keys compete for each player's byte budget.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local SHAPE = { id = t.U16, pos = t.Vector3(), rot = t.Vector3(t.Angle) }
local Units = Net.Define("D61Units", {
	Unit = Net.ToClient(SHAPE, { Delivery = "Latest", LatestKey = "id" }),
	Hero = Net.ToClient(SHAPE, { Delivery = "Latest", LatestKey = "id", Priority = "High" }),
	Prop = Net.ToClient(SHAPE, { Delivery = "Latest", LatestKey = "id", Refresh = 0.5 }),
})

-- The default 32,768 bytes per second plus a 25 percent unicast reserve adds up to
-- 40,960 bytes per second.
local RATE = 32768 + 8192

local function unit(id: number, frame: number)
	return { id = id, pos = vector.create(id + frame * 0.01, frame, -id), rot = vector.create(0, (frame * 0.01) % 6, 0) }
end

-- For each frame count the U bytes Budget charges, including 12 bytes per call.
local function meter(sim)
	local transport = sim._ServerRuntime.Transport
	local byFrame = {}
	local frame = 0
	local fire = transport.FireClient
	transport.FireClient = function(lane, p, payload, ...)
		if lane == "U" then
			byFrame[frame] = (byFrame[frame] or 0) + buffer.len(payload) + 12
		end
		return fire(lane, p, payload, ...)
	end
	return byFrame, function(f)
		frame = f
	end
end

describe("an over-budget LatestKey stream", function()
	it("delivers every key, within the main and reserve rates, with no Latest record shed", function()
		local sim = track.Loopback(Units, { Players = 1, Seed = 3 })
		local player = sim.Players[1]
		local byFrame, at = meter(sim)
		local last, high = {}, {}
		local frameNo = 0
		sim.As(player).Unit.On(function(v)
			last[v.id] = frameNo
		end)
		sim.As(player).Hero.On(function(v)
			high[v.id] = frameNo
		end)
		local worst, highWorst = 0, 0
		-- The 100 Normal and 20 High keys offer 2,640 bytes per frame at 22 bytes each,
		-- nearly four times the refill.
		for frame = 1, 12 * 60 do
			frameNo = frame
			at(frame)
			for id = 1, 100 do
				sim.Server.Unit.Fire(player, unit(id, frame))
			end
			for id = 1, 20 do
				sim.Server.Hero.Fire(player, unit(id, frame))
			end
			Harness.Frames(sim, 1)
			if frame > 9 * 60 then
				for id = 1, 100 do
					worst = math.max(worst, frame - (last[id] or 0))
				end
				for id = 1, 20 do
					highWorst = math.max(highWorst, frame - (high[id] or 0))
				end
			end
		end
		local sum = 0
		for f = 9 * 60 + 1, 12 * 60 do
			sum += byFrame[f] or 0
		end
		expect(sum / 3 <= RATE * 1.05).toBe(true)
		expect(sum / 3 >= RATE * 0.9).toBe(true)
		-- With about 680 bytes per frame, every key must arrive within eight frames and
		-- High keys within two.
		expect(worst <= 8).toBe(true)
		expect(highWorst <= 2).toBe(true)
		expect(Harness.Security(sim._ServerRuntime).DgramShed).toBe(0)
	end)

	it("sends the same bytes as before while everything fits", function()
		local sim = track.Loopback(Units, { Players = 1, Seed = 3 })
		local player = sim.Players[1]
		local byFrame, at = meter(sim)
		local got = 0
		sim.As(player).Unit.On(function()
			got += 1
		end)
		for frame = 1, 120 do
			at(frame)
			for id = 1, 10 do
				sim.Server.Unit.Fire(player, unit(id, frame))
			end
			Harness.Frames(sim, 1)
		end
		Harness.Frames(sim, 2)
		-- Every record must arrive in one datagram per frame.
		expect(got).toBe(1200)
		for frame = 1, 120 do
			expect(byFrame[frame]).toBe(byFrame[1])
		end
	end)
end)

describe("Refresh", function()
	it("brings every key back within about Refresh after datagrams are lost, and skips identical refires", function()
		local sim = track.Loopback(Units, { Players = 1, Seed = 5, Conditions = { Loss = 0.2 } })
		local player = sim.Players[1]
		local byFrame, at = meter(sim)
		local held = {}
		sim.As(player).Prop.On(function(v)
			held[v.id] = v.pos.Y
		end)
		-- Fire all 50 props every frame. Each changes only once, on a frame of its own.
		local value = {}
		for id = 1, 50 do
			value[id] = 1
		end
		for frame = 1, 6 * 60 do
			at(frame)
			for id = 1, 50 do
				if frame == 60 + id * 3 then
					value[id] = frame
				end
				sim.Server.Prop.Fire(player, { id = id, pos = vector.create(0, value[id], 0), rot = vector.zero })
			end
			Harness.Frames(sim, 1)
		end
		for id = 1, 50 do
			expect(held[id]).toBe(value[id])
		end
		-- Refresh suppresses identical sends within half a second. Expect about 50 keys
		-- twice per second even though the game fires each 60 times.
		local sum = 0
		for f = 4 * 60 + 1, 6 * 60 do
			sum += byFrame[f] or 0
		end
		expect(sum / 2 < 4000).toBe(true)
	end)

	it("sends a revoked define's Latest values no more: no Refresh resend, no value waiting for room", function()
		local Secret = Net.Define("D71SecretRefresh", {
			Pos = Net.ToClient(
				t.Struct({ id = t.U8, x = t.U16 }),
				{ Delivery = "Latest", LatestKey = "id", Refresh = 0.5 }
			),
		}, { Audience = "Granted" })
		local Internal = Harness.Internal
		local record = Internal.BundleRecord(Secret)
		local sim = track.Loopback(Secret, { Mode = "Integrity", Players = 1, Defines = { Secret } })
		local alice = sim.Players[1]
		local rt = Harness.Server(sim)
		local server = Internal.Faces.Build(rt, record, "Server")
		local client = Internal.Faces.Build(Harness.Client(sim, alice), record, "Client")
		local got = 0
		client.Pos.On(function()
			got += 1
		end)
		sim.ServerNet.Server.Grant(alice, "D71SecretRefresh")
		Harness.StepUntil(sim, function()
			return Harness.Client(sim, alice).DefinesByName.D71SecretRefresh.Acked
		end, 120, "alice acks the granted define")
		sim.Step(3)
		for id = 1, 3 do
			server.Pos.Fire(alice, { id = id, x = 100 + id })
		end
		sim.Step(3)
		expect(got).toBe(3)
		local byFrame, at = meter(sim)
		local frame = 0
		local function oneFrame()
			frame += 1
			at(frame)
			sim.Run(1 / 60)
		end
		-- Run long enough to see refreshes while each key still has at least one of its
		-- three resends left.
		for _ = 1, 60 do
			oneFrame()
		end
		-- Wait for a frame without datagrams and drain the network before revoking.
		-- That rules out earlier packets arriving during the check.
		for _ = 1, 30 do
			if (byFrame[frame] or 0) == 0 then
				break
			end
			oneFrame()
		end
		expect(byFrame[frame] or 0).toBe(0)
		Harness.StepUntil(sim, function()
			return Harness.MockNet.InFlight(sim._MockNet) == 0
		end, 120, "nothing in flight before the revoke")
		local granted = got
		expect(granted > 3).toBe(true)
		server.Pos.Fire(alice, { id = 4, x = 104 })
		sim.ServerNet.Server.Revoke(alice, "D71SecretRefresh")
		local revoked = frame + 1
		-- Count every datagram from this frame onwards as sent after revocation.
		at(revoked)
		sim.Step(3)
		sim.Run(5)
		expect(got).toBe(granted)
		expect(byFrame[revoked] or 0).toBe(0)
		local session = rt.Sessions[alice]
		expect(next(session.Latest)).toBe(nil)
		local meta = rt.Sched.Datagram.Meta[session.Latest]
		expect(meta == nil or #meta.Pending[1] + #meta.Pending[2] + #meta.Pending[3] == 0).toBe(true)
	end)

	it("stops resending a key the game no longer fires after Caps.RefreshResends resends", function()
		local sim = track.Loopback(Units, { Players = 1, Seed = 9 })
		local player = sim.Players[1]
		local byFrame, at = meter(sim)
		local got = 0
		sim.As(player).Prop.On(function()
			got += 1
		end)
		at(0)
		-- Send each of 20 props once to simulate despawning.
		for id = 1, 20 do
			sim.Server.Prop.Fire(player, { id = id, pos = vector.create(id, 1, 0), rot = vector.zero })
		end
		for frame = 1, 10 * 60 do
			at(frame)
			Harness.Frames(sim, 1)
		end
		-- With Refresh at 0.5 seconds, the first send and three resends per key all fit
		-- in 2.5 seconds.
		expect(got).toBe(20 * 4)
		local late = 0
		for f = 3 * 60, 10 * 60 do
			late += byFrame[f] or 0
		end
		expect(late).toBe(0)
	end)

	it("refuses Refresh where it does not apply", function()
		expect(function()
			Net.Define("D61Bad1", { X = Net.ToServer(SHAPE, { Delivery = "Latest", Refresh = 1 }) })
		end).toThrow("Refresh only applies to server-sent")
		expect(function()
			Net.Define("D61Bad2", { X = Net.ToClient(SHAPE, { Delivery = "Unreliable", Refresh = 1 }) })
		end).toThrow("Refresh only applies to server-sent")
		expect(function()
			Net.Define("D61Bad3", { X = Net.ToClient(SHAPE, { Delivery = "Latest", Refresh = 0.05 }) })
		end).toThrow("Refresh must be a number of seconds in [0.1, 3600]")
		expect(function()
			Net.Define("D61Bad4", { X = Net.ToClient(SHAPE, { Delivery = "Latest", Refresh = 0 / 0 }) })
		end).toThrow("Refresh must be a number of seconds")
	end)
end)
