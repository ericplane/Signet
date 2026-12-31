--!nonstrict
-- These cases check retry limits, deadlines and which queued records can still leave
-- after a session or grant changes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Const = Harness.Const
local Stream = require(Signet.Sched.Stream)
local Frames = require(Signet.Sched.Frames)
local Hold = require(Signet.Sched.Hold)
local Rpc = require(Signet.Rpc.Rpc)
local Shield = require(Signet.Gate.Shield)
local ClientSession = require(Signet.Session.Client)
local Idempotency = require(Signet.Rpc.Idempotency)
local ActorOutbox = require(Signet.Features.ActorOutbox)
local ActorIntake = require(Signet.Features.ActorIntake)
local Defaults = require(Signet.Core.Defaults)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function memberByName(rt, fullName: string)
	for _, ds in rt.DefineList do
		for _, ms in ds.Members do
			if ms.FullName == fullName then
				return ms
			end
		end
	end
	error("member not found: " .. fullName)
end

local StaleReplayBundle = Net.Define("EdgeStaleReplay", {
	Buy = Net.Call(t.U8, t.U16, { Idempotent = true, Timeout = 1 }),
})

describe("Stale idempotent RPC Done replay", function()
	it("returns cached Done reply even when request waited past Timeout", function()
		local sim = track.Loopback(StaleReplayBundle)
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		local session = Harness.Session(sim, alice)
		local ps = Harness.PlayerState(sim, alice)
		local ms = memberByName(serverRt, "EdgeStaleReplay.Buy")

		-- Complete order-1 first so the stale retry has a cached reply.
		local rec = Idempotency.Begin(serverRt, ps, ms, "order-1")
		local replyBuf = buffer.create(2)
		buffer.writeu16(replyBuf, 0, 777)
		Idempotency.Finish(serverRt, ps, rec, Const.Rpc.Ok, replyBuf, 2, nil)

		local beforeRel = session.Rel.Count
		local staleArrivedAt = serverRt.Clock.Now() - 5 -- 5 seconds exceeds the 1-second timeout
		Rpc.OnRequest(serverRt, ms, alice, 42, "order-1", Const.Rpc.Ok, { 1 }, 1, 1, nil, staleArrivedAt)

		expect(session.Rel.Count).toBe(beforeRel + 1)
		-- A cached success starts with control byte 0 and Ctrl.RpcRes (3). Busy or
		-- Stale would use Ctrl.RpcErr (15).
		local start = Stream.Start(session.Rel, session.Rel.Count)
		expect(buffer.readu8(session.Rel.Buf, start)).toBe(0)
		expect(buffer.readu8(session.Rel.Buf, start + 1)).toBe(Const.Ctrl.RpcRes)
	end)
end)

local ActorChunkBundle = Net.Define("EdgeActorChunk", {
	Parts = Net.ToClient(t.Array(t.U16, 4000), { Delivery = "Unreliable", Chunk = true }),
})

describe("ActorIntake rejects Chunk = true members", function()
	it("refuses forged Chunk = true bridge batch and delivers nothing", function()
		local sim = track.Loopback(ActorChunkBundle)
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		local ms = memberByName(serverRt, "EdgeActorChunk.Parts")
		local def = ms.Define.Record
		local got = 0
		sim.As(alice).Parts.On(function()
			got += 1
		end)
		local logs = Harness.Logs()
		-- The bridge record uses slot 1, FIRE (1), generation 0 and no references. Its
		-- one body byte is 0 for an empty array.
		local b = buffer.fromstring("\1\1\0\1\0\0")
		local slots = { def.Name, def.Hash0, def.Hash1, ms.Record.Path }
		ActorIntake.Accept(serverRt, Const.ActorBridge.Version, b, slots, { alice }, {})
		sim.Step(3)
		local refused = logs.Find("ACTOR_BRIDGE_REFUSED")
		logs.Stop()
		expect(#refused > 0).toBe(true)
		expect(got).toBe(0)
	end)
end)

local OutboxRetryBundle = Net.Define("EdgeOutboxRetry", {
	Ping = Net.ToClient(t.U8),
})

describe("ActorOutbox retry ceiling", function()
	it("drops batch after 600 failed retries", function()
		local sim = track.Loopback(OutboxRetryBundle)
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		local ms = memberByName(serverRt, "EdgeOutboxRetry.Ping")

		local origSched, origRetry = ActorOutbox.Schedule, ActorOutbox.Retry
		local origSend = serverRt.Host.ActorBridgeSend
		local retries = 0
		ActorOutbox.Schedule = function() end
		ActorOutbox.Retry = function()
			retries += 1
		end
		serverRt.Host.ActorBridgeSend = function()
			return false
		end

		local logs = Harness.Logs()
		local err = ActorOutbox.Fire(serverRt, ms, alice, 1)
		expect(err).toBeNil()
		-- The first flush takes Tries from 0 to 1. Another 599 reach 600, so attempt
		-- 601 drops the batch and logs the missing bridge.
		ActorOutbox.Flush(serverRt, false)
		for _ = 1, 605 do
			ActorOutbox.Flush(serverRt, true)
		end

		ActorOutbox.Schedule, ActorOutbox.Retry = origSched, origRetry
		serverRt.Host.ActorBridgeSend = origSend
		local missing = logs.Find("ACTOR_BRIDGE_MISSING")
		logs.Stop()

		expect(retries).toBe(600)
		expect(#missing).toBe(1)
	end)
end)

local ChainWaitBundle = Net.Define("EdgeChainWait", {
	Ping = Net.ToServer(t.U8),
})

describe("Shield.Waiting chain-hold warning", function()
	it("warns HANDLER_CPU after cumulative held wait reaches CHAIN_WAIT", function()
		local sim = track.Loopback(ChainWaitBundle, Harness.WithHandlerCpu())
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		serverRt.Studio = true
		local ps = Harness.PlayerState(sim, alice)
		local logs = Harness.Logs()

		local now = serverRt.Clock.Now()
		ps.CpuHeld = 6.0 -- past CHAIN_WAIT at 5 seconds
		ps.CpuHeldFrom = now
		ps.CpuUntil = now
		Shield.Waiting(serverRt, ps, 0, 1, now)

		local warns = logs.Find("HANDLER_CPU")
		logs.Stop()
		expect(#warns).toBe(1)
	end)
end)

local NotRegisteredMain = Net.Define("EdgeNotRegisteredMain", { Ok = Net.ToServer(t.U8) })
local NotRegisteredClientOnly = Net.Define("EdgeNotRegisteredOnly", { Ping = Net.ToServer(t.U8) })

describe("Hold.Expire client NotRegistered warning", function()
	it("emits DEFINE_NOT_REGISTERED in Studio after NotRegisteredWarnSeconds", function()
		local sim = track.Loopback(NotRegisteredMain)
		local alice = sim.Players[1]
		local clientRt = Harness.Client(sim, alice)
		clientRt.Studio = true
		local rec = Harness.Internal.BundleRecord(NotRegisteredClientOnly)
		local face = Harness.Internal.Faces.Build(clientRt, rec, "Client")
		local logs = Harness.Logs()

		face.Ping.Fire(1)
		sim.Run(Defaults.Caps.NotRegisteredWarnSeconds + 2)
		Hold.Expire(clientRt, clientRt.Clock.Now())

		local warns = logs.Find("DEFINE_NOT_REGISTERED")
		logs.Stop()
		expect(#warns).toBe(1)
	end)
end)

describe("Frames.DrainControl per-call cap", function()
	it("moves at most max control records per call", function()
		local ctrl = Stream.New(64)
		local pay = Stream.New(64)
		local rec = buffer.fromstring("\0\1")
		for _ = 1, 5 do
			Stream.AppendRaw(ctrl, rec, 0, 2, nil, 0, Const.Prio.High, nil, 0)
		end
		local moved = Frames.DrainControl(ctrl, pay, 16384, { Frame = 1 } :: any, 2)
		expect(moved).toBe(2)
		local _, rem = Stream.Pending(ctrl)
		expect(rem).toBe(3)
	end)
end)

local RevokeReplyMain = Net.Define("EdgeRevokeReplyMain", { Ping = Net.ToClient(t.U8) })
local RevokeReplyDyn = Net.Define("EdgeRevokeReplyDyn", {
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 5 }),
	Up = Net.ToServer(t.U8),
}, { Audience = "Granted" })

describe("Client revoke preserves queued CallClient RPC_RES", function()
	it("drops revoked events but keeps queued RPC_RES in cs.Rel", function()
		local sim = track.Loopback(RevokeReplyDyn, { Defines = { RevokeReplyMain, RevokeReplyDyn } })
		local alice = sim.Players[1]
		local clientRt = Harness.Client(sim, alice)
		local cs = clientRt.Client
		local ds = clientRt.DefinesByName.EdgeRevokeReplyDyn
		local askMs = memberByName(clientRt, "EdgeRevokeReplyDyn.Ask")

		sim.ServerNet.Server.Grant(alice, "EdgeRevokeReplyDyn")
		sim.Step(5)
		expect(ds.Slot).never.toBeNil()

		-- Queue an Up event and an RPC_RES tagged with Ask on the same define.
		sim.As(alice).Up.Fire(9)
		local resRec = buffer.fromstring("\0\3\1\0\1\42")
		Stream.AppendRaw(cs.Rel, resRec, 0, buffer.len(resRec), nil, 0, Const.Prio.High, askMs, clientRt.Frame)
		local _, beforeCount = Stream.Pending(cs.Rel)
		expect(beforeCount).toBe(2)

		-- Revoking before the flush must remove Up but keep RPC_RES, identifiable by
		-- its leading 0.
		ClientSession.OnRevoke(clientRt, { ds.Slot })
		local _, afterCount = Stream.Pending(cs.Rel)
		expect(afterCount).toBe(1)
		expect(buffer.readu8(cs.Rel.Buf, Stream.Start(cs.Rel, cs.Rel.Head))).toBe(0)
	end)
end)

local TimeoutCancelBundle = Net.Define("EdgeTimeoutCancel", {
	Slow = Net.Call(t.U8, t.U8, { Timeout = 1, CancelOnTimeout = true }),
})

describe("Rpc CancelOnTimeout cancels handler thread", function()
	it("cancels the suspended handler coroutine on timeout", function()
		local sim = track.Loopback(TimeoutCancelBundle)
		local alice = sim.Players[1]
		local handlerCo: thread? = nil
		sim.Server.Slow.Handle(function(_player, v)
			handlerCo = coroutine.running()
			coroutine.yield()
			return v
		end)
		local status = nil
		sim.Spawn(function()
			local res = sim.As(alice).Slow.Try(1)
			status = res.Error
		end)
		sim.Step(4)
		expect(handlerCo).never.toBeNil()
		expect(coroutine.status(handlerCo :: thread)).toBe("suspended")

		sim.Run(1.5)
		expect(status).toBe("Timeout")
		expect(coroutine.status(handlerCo :: thread)).toBe("dead")
	end)
end)

local BigBroadcastBundle = Net.Define("EdgeBigBroadcast", {
	Warm = Net.ToClient(t.U8, { Broadcast = "Always" }),
	Big = Net.ToClient(t.Buffer(32000), { Broadcast = "Always" }),
})

describe("FlushServer leanBroadcast big-record pacing fallback", function()
	it("paces a >16 KB broadcast via sealBroadcast when players are in debt", function()
		local sim = track.Loopback(BigBroadcastBundle, {
			Config = { Server = { OutboundBytesPerSecond = 262144, OutboundBurst = 32768 } },
		})
		local alice = sim.Players[1]
		local serverRt = Harness.Server(sim)
		local session = Harness.Session(sim, alice)

		-- Warm up GroupKey and reach Steady so broadcastSteps calls leanBroadcast.
		sim.Server.Warm.FireAll(1)
		sim.Step(5)
		expect(serverRt.Sched.Steady).toBe(true)

		local got = 0
		sim.As(alice).Big.On(function()
			got += 1
		end)

		-- Put the ready player in debt by more than one frame's refill of about 4.4 KB.
		session.Bucket.Tokens = -20000
		session.Bucket.Last = serverRt.Clock.Now()
		-- At 20 KB the record exceeds bigRoom at about 16 KB but fits within frameMax
		-- at about 32 KB.
		sim.Server.Big.FireAll(buffer.create(20000))
		-- Advance exactly one frame because sim.Step can run until the debt clears.
		Harness.Frames(sim, 1)

		-- The large record passes from leanBroadcast to sealBroadcast, which holds it
		-- while the player is in debt.
		local _, pendingB = Stream.Pending(serverRt.Sched.BStream)
		expect(pendingB).toBe(1)
		expect(got).toBe(0)

		sim.Run(0.5)
		expect(got).toBe(1)
	end)
end)
