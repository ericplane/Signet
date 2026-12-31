--!nonstrict
-- When two hold queues need several frames, the queue with a record already in flight
-- must keep making progress.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Stream = require(Signet.Sched.Stream)
local Hold = require(Signet.Sched.Hold)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local A = Net.Define("HoldDrainOrderA", { Blob = Net.ToClient(t.Buffer(20000)) }, { Audience = "Granted" })
local B = Net.Define("HoldDrainOrderB", { Blob = Net.ToClient(t.Buffer(20000)) }, { Audience = "Granted" })
local Main = Net.Define("HoldDrainOrderMain", { Ping = Net.ToClient(t.U8) })

describe("Hold.DrainHolds with multiple fragmented holds", function()
	it("drains both holds to completion even when a non-busy draining hold precedes the busy FRAG hold", function()
		local sim = track.Loopback(A, { Defines = { Main, A, B } })
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		local session = Harness.Session(sim, alice)
		local ps = Harness.PlayerState(sim, alice)
		local b4bRecord = Harness.Internal.BundleRecord(B)
		local b4bServer = Harness.Internal.Faces.Build(serverRt, b4bRecord, "Server")

		-- Let both manifests reach the client but delay DEFINE_ACK so both
		-- queues stay in ps.Holds.
		local clientRt = Harness.Client(sim, alice)
		local b4bClient = Harness.Internal.Faces.Build(clientRt, b4bRecord, "Client")
		local origFire = clientRt.Transport.FireServer
		clientRt.Transport.FireServer = function(lane, frame, ...)
			if lane == "R" then
				return
			end
			origFire(lane, frame, ...)
		end

		sim.ServerNet.Server.Grant(alice, "HoldDrainOrderA")
		sim.ServerNet.Server.Grant(alice, "HoldDrainOrderB")
		sim.Step(3)

		local gotA, gotB = 0, 0
		sim.As(alice).Blob.On(function()
			gotA += 1
		end)
		b4bClient.Blob.On(function()
			gotB += 1
		end)

		local big = buffer.create(18000)
		sim.Server.Blob.Fire(alice, big)
		b4bServer.Blob.Fire(alice, big)
		sim.Step(1)

		-- Start with the second queue in hash order. Once it has a fragment in flight
		-- the first queue can compete for space on every later walk.
		local firstDs = next(ps.Holds)
		local secondDs = next(ps.Holds, firstDs)
		expect(firstDs).never.toBeNil()
		expect(secondDs).never.toBeNil()

		local firstSlot = session.SlotOf[firstDs]
		local secondSlot = session.SlotOf[secondDs]
		session.Acks[secondSlot] = 0
		Hold.OnAck(serverRt, session, secondDs)

		-- With 4,000 bytes available the 18,000-byte record can send only a fragment.
		local pay = serverRt.Sched.Pay
		Stream.Clear(pay)
		local wrote = Hold.DrainHolds(serverRt, session, 4000, 16000)
		expect(wrote > 0).toBe(true)
		expect(ps.Holds[secondDs].Records.HeadOff > 0).toBe(true)

		-- The newly acknowledged queue comes first in ps.Holds.
		session.Acks[firstSlot] = 0
		Hold.OnAck(serverRt, session, firstDs)

		-- DrainHolds must finish both queues without starving the second.
		local totalWrote = 0
		for _ = 1, 20 do
			Stream.Clear(pay)
			local n = Hold.DrainHolds(serverRt, session, 4000, 16000)
			totalWrote += n
			if next(ps.Holds) == nil then
				break
			end
		end

		clientRt.Transport.FireServer = origFire
		expect(totalWrote > 0).toBe(true)
		expect(next(ps.Holds)).toBeNil()
		expect(serverRt.Sched.NoFragStart).toBe(false)
	end)
end)
