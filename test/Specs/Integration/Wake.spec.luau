--!nonstrict
-- An idle Heartbeat skips timers. Each timer owner must publish its next deadline.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local beforeEach, afterEach = JestGlobals.beforeEach, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Const = require(Signet.Core.Const)
local Wake = require(Signet.Sched.Wake)
local Flush = require(Signet.Sched.Flush)
local Frag = require(Signet.Wire.Frag)
local Rpc = require(Signet.Rpc.Rpc)
local Hold = require(Signet.Sched.Hold)
local Server = require(Signet.Session.Server)
local GroupKey = require(Signet.Session.GroupKey)
local Records = require(Signet.Wire.Records)
local Client = require(Signet.Session.Client)
local Lifecycle = require(Signet.Session.Lifecycle)
local MANUAL_MIN = require(Signet.Core.Defaults).Caps.ManualRotateMinSeconds

local Bundle = Net.Define("IntegrationWake", {
	Ping = Net.ToServer(t.U16),
	Big = Net.ToServer(t.Buffer(30000), { RateLimit = "Upload" }),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Slow = Net.Call(t.U8, t.U8, { Timeout = 0.3 }),
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 0.45 }),
	Stamp = Net.ToClient(t.Timestamp),
	Once = Net.Call(t.U8, t.U8, { Idempotent = true }),
})
local Hidden = Net.Define("IntegrationWakeHidden", { Word = Net.ToServer(t.U8) }, { Audience = "Granted" })

local track = Harness.Tracker()
local recheck = Wake.Recheck
beforeEach(function()
	Wake.Recheck = math.huge
end)
afterEach(function()
	Wake.Recheck = recheck
	track.Cleanup()
end)

-- The registry must wake by each owner's deadline. An overdue timer belongs to the next
-- Heartbeat.
local function uncovered(rt, where: string, out: { string })
	local S = rt.Sched
	local at = S.WakeAt
	local function due(name: string, d: number)
		if math.max(d, rt.FrameNow) < at then
			table.insert(out, `{rt.Realm} {where} frame {rt.Frame}: {name} due {d}, wake {at}`)
		end
	end
	due("Rpc", rt.Rpc.Earliest)
	if next(rt.Rpc.Idem) ~= nil then
		due("Idempotency", rt.Rpc.IdemAt)
	end
	if next(S.Hold.Watch or S.Hold.ClientHeldAt) ~= nil then
		due("Hold", S.Hold.ExpireAt)
	end
	if rt.Realm ~= "Server" then
		return
	end
	local hs = rt.ServerHandshake
	due("Timers", hs.TimersAt)
	if #hs.Jobs > 0 then
		due("Jobs", -math.huge)
	end
	if hs.Public == nil and rt.Profile.Mode ~= Const.Mode.Off then
		due("StaticKey", -math.huge)
	end
	for session in rt.ReasmOpen or {} do
		if session.Reasm ~= nil then
			due("Reassembly", Frag.ExpiresAt(session.Reasm))
		end
	end
	if next(rt.Gate.FoldPending) ~= nil then
		due("Folds", -math.huge)
	end
	local gk = rt.GroupKey
	if gk.Keys ~= nil then
		local every = rt.Config.Server.RotateEvery
		due("Rotation", gk.RotatedAt + if gk.RotateDue then math.min(every, MANUAL_MIN) else every)
	end
end

-- Check every runtime before and after each Heartbeat. With force set, run the timers
-- on alternate Heartbeats.
local function watch(force: boolean)
	local out: { string } = {}
	local real = Flush.Heartbeat
	local beats = 0
	Flush.Heartbeat = function(rt, dt)
		uncovered(rt, "before", out)
		beats += 1
		if force and beats % 2 == 0 then
			Wake.At(rt, -math.huge)
		end
		real(rt, dt)
		uncovered(rt, "after", out)
	end
	return out, function()
		Flush.Heartbeat = real
	end
end

describe("the Heartbeat timer registry (Sched/Wake)", function()
	it("keeps the earliest registration and runs the timers once when due", function()
		local rt = { Frame = 0, Sched = {} }
		Wake.Init(rt)
		expect(Wake.Due(rt, 0)).toBe(true)
		expect(Wake.Due(rt, 1)).toBe(false)
		Wake.At(rt, 5)
		Wake.At(rt, 7)
		expect(Wake.Due(rt, 4.9)).toBe(false)
		expect(Wake.Due(rt, 5)).toBe(true)
		-- Running the timers at 5 must leave nothing due at 6, even with a later
		-- registration at 7.
		expect(Wake.Due(rt, 6)).toBe(false)
		Wake.At(rt, -math.huge)
		Wake.Recheck = 30
		expect(Wake.Due(rt, 6)).toBe(true)
		rt.Frame = 29
		expect(Wake.Due(rt, 6)).toBe(false)
		rt.Frame = 36
		expect(Wake.Due(rt, 6)).toBe(true)
		Wake.At({ Frame = 0 }, 1) -- no scheduler to wake yet
	end)

	it("runs no timers on idle Heartbeats between due times, on both realms", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Step(30)
		local sweeps = { Server = 0, Client = 0 }
		local steps = 0
		local real, realStep = Rpc.Sweep, Client.Step
		Rpc.Sweep = function(rt, now)
			sweeps[rt.Realm] += 1
			return real(rt, now)
		end
		Client.Step = function(...)
			steps += 1
			return realStep(...)
		end
		local ok, err = pcall(Harness.Frames, sim, 120)
		Rpc.Sweep, Client.Step = real, realStep
		assert(ok, err)
		-- The client handshake step runs only during a handshake.
		expect(steps).toBe(0)
		-- For 30 seconds after a join the server checks holds twice a second. No other
		-- timer is due.
		expect(sweeps.Server <= 4).toBe(true)
		-- A resting client checks every queue once a second.
		expect(sweeps.Client <= 2).toBe(true)
		expect(Harness.Ready(sim, alice)).toBe(true)
	end)

	it("samples the client's flush watchdog (every 32nd R/U/B/V callback) and DecodeMs (every 16th frame)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local crt = Harness.Client(sim, alice)
		sim.Step(5)
		local got = {}
		sim.As(alice).Stamp.On(function(v)
			table.insert(got, v)
		end)
		local watchdogs = 0
		local real = Lifecycle.Watchdog
		Lifecycle.Watchdog = function(rt)
			if rt == crt then
				watchdogs += 1
			end
			return real(rt)
		end
		local decodes = crt.Stats.Samples.DecodeMs.Count
		local sent = {}
		local ok, err = pcall(function()
			for i = 1, 64 do
				-- Even an hour ago this stamp is the nearest match in the 24-bit
				-- window.
				local stamp = sim._MockNet.Now - 3600 + i / 7
				table.insert(sent, stamp)
				sim.Server.Stamp.Fire(alice, stamp)
				Harness.Frames(sim, 1)
			end
			Harness.Frames(sim, 1)
		end)
		Lifecycle.Watchdog = real
		assert(ok, err)
		expect(#got).toBe(64)
		for i, v in got do
			expect(math.abs(v - sent[i]) < 0.001).toBe(true)
		end
		expect(watchdogs).toBe(2)
		expect(crt.Stats.Samples.DecodeMs.Count - decodes).toBe(4)
	end)

	it("runs every timer on the Heartbeat after one whose timers failed", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local srt = sim._ServerRuntime
		sim.Step(5)
		local logs = Harness.Logs()
		local realSweep, realExpire = Rpc.Sweep, Hold.Expire
		local expires = 0
		Rpc.Sweep = function(rt, now)
			if rt == srt then
				Rpc.Sweep = realSweep
				error("wake spec: a timer fails")
			end
			return realSweep(rt, now)
		end
		Hold.Expire = function(rt, now)
			if rt == srt then
				expires += 1
			end
			return realExpire(rt, now)
		end
		local ok, err = pcall(function()
			Wake.At(srt, -math.huge)
			-- Sweep throws before Hold.Expire and later timers can run and register
			-- again.
			Harness.Frames(sim, 1)
			expect(expires).toBe(0)
			Harness.Frames(sim, 1)
		end)
		Rpc.Sweep, Hold.Expire = realSweep, realExpire
		logs.Stop()
		assert(ok, err)
		expect(#logs.Find("FLUSH_ERROR") > 0).toBe(true)
		expect(expires).toBe(1)
	end)

	it("fails a call on the first Heartbeat past its deadline, both directions", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.Slow.Handle(function(_, v)
			coroutine.yield()
			return v
		end)
		sim.As(alice).Ask.Handle(function(v)
			coroutine.yield()
			return v
		end)
		sim.Step(10)
		local net = sim._MockNet
		local slow, ask
		sim.Spawn(function()
			local result = sim.As(alice).Slow.Try(1)
			slow = { At = net.Now, Result = result }
		end)
		sim.Spawn(function()
			local result = sim.Server.Ask.Try(alice, 2)
			ask = { At = net.Now, Result = result }
		end)
		-- Each side adds Rpc's round-trip allowance to its Timeout.
		local _, mine = next(Harness.Client(sim, alice).Client.RpcOut)
		local _, theirs = next(Harness.Session(sim, alice).RpcOut)
		Harness.StepUntil(sim, function()
			return slow ~= nil and ask ~= nil
		end, 120, "both calls ended")
		expect(slow.Result).toEqual({ Ok = false, Error = "Timeout" })
		expect(ask.Result).toEqual({ Ok = false, Error = "Timeout" })
		local frame = net.Dt + 1e-9
		expect(slow.At >= mine.Deadline and slow.At <= mine.Deadline + frame).toBe(true)
		expect(ask.At >= theirs.Deadline and ask.At <= theirs.Deadline + frame).toBe(true)
	end)

	for _, force in { false, true } do
		it(
			`keeps every owner's due time registered (joins, calls, uploads, folds, rotations; forced runs: {force})`,
			function()
				local sim = track.Loopback(
					Bundle,
					{ Mode = "Integrity", Players = 2, Config = { Server = { RotateEvery = 1.7 } } }
				)
				local out, restore = watch(force)
				local ok, err = pcall(function()
					local alice, bob = sim.Players[1], sim.Players[2]
					sim.Server.Slow.Handle(function(_, v)
						coroutine.yield()
						return v
					end)
					sim.As(bob).Ask.Handle(function(v)
						coroutine.yield()
						return v
					end)
					local upload = buffer.create(24000)
					for frame = 1, 360 do
						if frame % 40 == 1 then
							sim.Spawn(function()
								sim.As(alice).Slow.Try(frame % 200)
							end)
							sim.Spawn(function()
								sim.Server.Ask.Try(bob, frame % 200)
							end)
						end
						if frame % 50 == 7 then
							sim.As(alice).Big.Fire(upload)
						end
						if frame % 30 == 3 then
							sim.ServerNet.Server.Flag(alice, "wake spec", "Low")
							-- Pump reports the folded flag later.
							sim.ServerNet.Server.Flag(alice, "wake spec", "Low")
						end
						if frame % 10 == 0 then
							sim.Server.Wave.FireAll(frame)
						end
						if frame == 200 then
							sim.ServerNet.Server.RotateGroupKey()
						end
						if frame == 120 then
							sim.AddPlayer()
						end
						sim.As(bob).Ping.Fire(frame)
						uncovered(sim._ServerRuntime, "action", out)
						uncovered(sim._ClientRuntime(alice), "action", out)
						Harness.Frames(sim, 1)
					end
				end)
				restore()
				assert(ok, err)
				expect(out).toEqual({})
			end
		)
	end

	it("has each owner register its own next due time (no other owner's registration standing in)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local srt = sim._ServerRuntime
		local S = srt.Sched
		local now = srt.FrameNow
		-- Hold must register its next expiry even when the current check skips the
		-- scan.
		S.WakeAt = math.huge
		Hold.Expire(srt, now)
		expect(S.WakeAt).toBe(S.Hold.ExpireAt)
		S.Hold.ExpireAt = 0
		S.WakeAt = math.huge
		Hold.Expire(srt, now)
		expect(S.WakeAt).toBe(now + 1)
		-- Manual rotation waits at least 5 seconds after the last rotation and must
		-- wait longer while broadcasts queue.
		local gk = srt.GroupKey
		S.WakeAt = math.huge
		sim.ServerNet.Server.RotateGroupKey()
		expect(S.WakeAt).toBe(gk.RotatedAt + MANUAL_MIN)
		S.WakeAt = math.huge
		GroupKey.MaybeRotate(srt, srt.FrameNow, true)
		expect(S.WakeAt).toBe(gk.RotatedAt + MANUAL_MIN)
		local at = gk.RotatedAt + MANUAL_MIN
		S.WakeAt = math.huge
		expect(GroupKey.MaybeRotate(srt, at, false)).toBe(false)
		expect(S.WakeAt).toBe(at)
		S.WakeAt = math.huge
		expect(GroupKey.MaybeRotate(srt, at, true)).toBe(true)
		-- The next run registers the rotation after this new epoch.
		expect(S.WakeAt).toBe(at)
		-- The joining player's Hello deadline must survive even a skipped scan.
		local bob = Harness.MockNet.AddPlayer(sim._MockNet)
		Harness.Frames(sim, 1)
		local late = Harness.Session(sim, bob)
		expect(late.State).toBe("Connecting")
		-- The check for players who left would come first.
		srt.ServerHandshake.TimersAt, srt.ServerHandshake.SweepAt = -math.huge, math.huge
		S.WakeAt = math.huge
		Server.Timers(srt, srt.FrameNow)
		expect(S.WakeAt).toBe(late.HelloDeadline)
		S.WakeAt = math.huge
		Server.Timers(srt, srt.FrameNow)
		expect(S.WakeAt).toBe(late.HelloDeadline)
		-- The first chunk registers the reassembly deadline. Each expiry pass must
		-- renew it while reassembly is open.
		local session = Harness.Session(sim, alice)
		-- Limit the client mirror to one R frame per flush so chunks reach the server a
		-- Heartbeat apart even when a backlog could drain at once.
		local frames = Harness.Client(sim, alice).Client.Mirror.RFrames
		frames.Tokens, frames.Last = 0, Harness.Client(sim, alice).FrameNow
		sim.As(alice).Big.Fire(buffer.create(24000))
		local opened = false
		for _ = 1, 10 do
			S.WakeAt = math.huge
			Harness.Frames(sim, 1)
			local re = session.Reasm
			if re ~= nil then
				opened = true
				expect(S.WakeAt).toBe(Frag.ExpiresAt(re))
				S.WakeAt = math.huge
				Records.ExpireReassembly(srt, srt.FrameNow)
				expect(S.WakeAt).toBe(Frag.ExpiresAt(re))
				break
			end
		end
		expect(opened).toBe(true)
	end)

	it("registers an owner that had nothing to expire when its first entry comes", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Defines = { Hidden } })
		local alice = sim.Players[1]
		local srt, crt = sim._ServerRuntime, Harness.Client(sim, alice)
		sim.Run(31) -- past the join's hold watch
		for _, rt in { srt, crt } do
			expect(next(rt.Sched.Hold.Watch or rt.Sched.Hold.ClientHeldAt) == nil).toBe(true)
			expect(next(rt.Rpc.Idem) == nil).toBe(true)
			-- The server still looks for players who left.
			expect(rt.Sched.WakeAt).toBe(if rt == srt then srt.ServerHandshake.SweepAt else math.huge)
		end
		Hold.Watch(srt, alice)
		expect(srt.Sched.WakeAt).toBe(srt.Sched.Hold.ExpireAt)
		-- Keep a stored reply for an idempotent call.
		sim.Server.Once.Handle(function(_, v)
			return v
		end)
		srt.Sched.WakeAt = math.huge
		sim.Spawn(function()
			sim.As(alice).Once.Try(1, { Key = "once" })
		end)
		Harness.StepUntil(sim, function()
			return next(srt.Rpc.Idem) ~= nil
		end, 20, "the stored reply")
		expect(srt.Sched.WakeAt <= math.max(srt.Rpc.IdemAt, srt.FrameNow)).toBe(true)
		-- Leave a client record waiting for a grant.
		crt.Sched.WakeAt = math.huge
		sim.AsOf(Hidden, alice).Word.Fire(1)
		expect(next(crt.Sched.Hold.ClientHeldAt) ~= nil).toBe(true)
		expect(crt.Sched.WakeAt).toBe(crt.Sched.Hold.ExpireAt)
		-- One run must restore the cleared deadlines for every timer that still has
		-- entries.
		Wake.At(srt, -math.huge)
		Wake.At(crt, -math.huge)
		local out, restore = watch(false)
		local ok, err = pcall(Harness.Frames, sim, 150)
		restore()
		assert(ok, err)
		expect(out).toEqual({})
		expect(next(srt.Rpc.Idem) ~= nil).toBe(true)
		expect(next(crt.Sched.Hold.ClientHeldAt) ~= nil).toBe(true)
	end)

	it("keeps a sliced handshake and the server's key job registered (a slow server)", function()
		local real = Server.RunJobs
		Server.RunJobs = function(rt, _budget)
			-- Limit each Heartbeat to a few ladder steps so every exchange spans
			-- several Heartbeats.
			return real(rt, 2e-5)
		end
		local out, restore = watch(false)
		local ok, err = pcall(function()
			-- Handshake slicing follows real CPU time. Wait for readiness before
			-- checking frame counts.
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2, Manual = true })
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, sim.Players[1]) and Harness.Ready(sim, sim.Players[2])
			end, 6000, "both players Ready")
			sim.AddPlayer()
			Harness.Frames(sim, 5)
		end)
		restore()
		Server.RunJobs = real
		assert(ok, err)
		expect(out).toEqual({})
	end)
end)
