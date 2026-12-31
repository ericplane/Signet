--!nonstrict
-- A Latest broadcast can cross a group key rotation. A delayed datagram must neither
-- block the new epoch's updates nor restore an older value.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("LatestRotation", {
	Pos = Net.ToClient({ id = t.U8, v = t.U16 }, { Delivery = "Latest", LatestKey = "id" }),
})

describe("GroupKey rotation V-lane Latest ordering", function()
	it("does not freeze new-epoch Latest updates when a delayed old-epoch V datagram arrives during grace", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = {}
		sim.As(alice).Pos.On(function(d)
			table.insert(got, d.v)
		end)

		local serverRt = Harness.Server(sim)
		local origFireAll = serverRt.Transport.FireAllClients
		local heldV = nil
		local holdNext = false
		serverRt.Transport.FireAllClients = function(lane, frame, ...)
			if lane == "V" and holdNext then
				holdNext = false
				local copy = buffer.create(buffer.len(frame))
				buffer.copy(copy, 0, frame)
				heldV = { copy, table.pack(...) }
				return
			end
			origFireAll(lane, frame, ...)
		end

		-- Hold back sequence 20 of the first epoch's 20 updates.
		for i = 1, 20 do
			if i == 20 then
				holdNext = true
			end
			sim.Server.Pos.FireAll({ id = 1, v = i })
			Harness.Frames(sim, 1)
		end
		expect(heldV).never.toBeNil()
		expect(got[#got]).toBe(19)

		-- Wait past the five-second manual rotation cooldown before starting epoch 2.
		sim.Run(6)
		sim.ServerNet.Server.RotateGroupKey()
		sim.Step(3)
		expect(serverRt.GroupKey.Keys.Epoch).toBe(2)

		-- Deliver sequence 20 from epoch 1 within the two-second grace period after
		-- REKEY for epoch 2.
		origFireAll("V", heldV[1], table.unpack(heldV[2], 1, heldV[2].n))
		Harness.Frames(sim, 1)

		-- Epoch 2 starts again at sequence numbers 1, 2 and 3.
		for v = 21, 23 do
			sim.Server.Pos.FireAll({ id = 1, v = v })
			Harness.Frames(sim, 1)
		end
		sim.Step(2)

		serverRt.Transport.FireAllClients = origFireAll
		-- The higher sequence number from epoch 1 must leave epoch 2 free to advance.
		expect(got[#got]).toBe(23)
	end)

	it("does not roll backwards when an old-epoch V datagram arrives after a new-epoch V datagram", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = {}
		sim.As(alice).Pos.On(function(d)
			table.insert(got, d.v)
		end)

		local serverRt = Harness.Server(sim)
		local origFireAll = serverRt.Transport.FireAllClients
		local heldV = nil
		local holdNext = false
		serverRt.Transport.FireAllClients = function(lane, frame, ...)
			if lane == "V" and holdNext then
				holdNext = false
				local copy = buffer.create(buffer.len(frame))
				buffer.copy(copy, 0, frame)
				heldV = { copy, table.pack(...) }
				return
			end
			origFireAll(lane, frame, ...)
		end

		for i = 1, 20 do
			if i == 19 then
				holdNext = true
			end
			sim.Server.Pos.FireAll({ id = 1, v = i })
			Harness.Frames(sim, 1)
		end
		sim.Step(2)
		expect(got[#got]).toBe(20)

		sim.Run(6)
		sim.ServerNet.Server.RotateGroupKey()
		sim.Step(3)

		-- Value 21 arrives first with sequence 1 of epoch 2.
		sim.Server.Pos.FireAll({ id = 1, v = 21 })
		sim.Step(2)
		expect(got[#got]).toBe(21)

		-- Sequence 19 from epoch 1 arrives inside the two-second grace period. Its
		-- value is already stale.
		origFireAll("V", heldV[1], table.unpack(heldV[2], 1, heldV[2].n))
		Harness.Frames(sim, 1)
		sim.Server.Pos.FireAll({ id = 1, v = 22 })
		sim.Step(2)

		serverRt.Transport.FireAllClients = origFireAll
		-- Value 19 must never follow 21 and the client must still receive 22.
		local saw21 = false
		local rolledBack = false
		for _, v in got do
			if v == 21 then
				saw21 = true
			elseif saw21 and v < 21 then
				rolledBack = true
			end
		end
		expect(rolledBack).toBe(false)
		expect(got[#got]).toBe(22)
	end)
end)
