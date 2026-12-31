--!nonstrict
-- A timer flush that sends one whole record must preserve the frame bytes, mirror
-- balances, counters and phase numbering even when other records wait.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local beforeEach, afterEach = JestGlobals.beforeEach, JestGlobals.afterEach
local Net = Harness.Net
local Signet = ReplicatedStorage.Packages.Signet
local Flush = require(Signet.Sched.Flush)
local Tab = require(Signet.Sched.Tab)
local Bucket = require(Signet.Gate.Bucket)
local Armed = require(Signet.Sched.Armed)
local Defaults = require(Signet.Core.Defaults)
local t = Net.T
local Slot = Harness.Slot
local ASKS = Slot.COUNTS - 1 + table.find(Harness.Const.PhaseCounts, "Asks")

local track = Harness.Tracker()
local logs
beforeEach(function()
	logs = Harness.Logs()
end)
afterEach(function()
	logs.Stop()
	track.Cleanup()
end)

local raised = { PerSecond = 65535, Burst = 65535 }
local RELAX = {
	Server = {
		Limits = {
			RelFps = 60,
			RelFpsBurst = 600,
			RelBps = 4194304,
			RelBpsBurst = 8388608,
			EventsPerFrame = 256,
			EventsPerSecond = 65535,
			EventsBurst = 65535,
			HeapPerSecond = 16777216,
			HeapBurst = 67108864,
		},
		ShieldCpu = math.huge,
	},
}

local Bundle = Net.Define("IntegrationClientLone", {
	Small = Net.ToServerArgs(function(_a: number, _b: number) end, { RateLimit = raised })(t.U8, t.F32),
	Other = Net.ToServer(t.U8, { RateLimit = raised }),
	Text = Net.ToServer(t.String(), { RateLimit = raised }),
	Input = Net.ToServer(t.U16, { Delivery = "Unreliable", RateLimit = raised }),
	Aim = Net.ToServer({ x = t.F32 }, { Delivery = "Latest", RateLimit = raised }),
	Go = Net.ToClient(t.U8),
})

local Granted = Net.Define("IntegrationClientLoneGranted", {
	Ping = Net.ToServer(t.U8, { RateLimit = raised }),
}, { Audience = "Granted" })

local Wide = Net.Define("IntegrationClientLoneWide", {
	Place = Net.ToServerArgs(function(_x: number, _y: number, _z: number) end)(t.F32, t.F32, t.F32),
})

local function setup(mode: string, fps: number?)
	local sim = track.Loopback(Bundle, { Mode = mode, Config = RELAX, Defines = { Granted } })
	local alice = sim.Players[1]
	local client = Harness.Client(sim, alice)
	local C = sim.As(alice)
	local got = {}
	sim.Server.Small.On(function(_, a, b)
		table.insert(got, `S{a}:{b}`)
	end)
	sim.Server.Other.On(function(_, v)
		table.insert(got, `O{v}`)
	end)
	sim.Server.Text.On(function(_, v)
		table.insert(got, `T{v}`)
	end)
	sim.Server.Input.On(function(_, v)
		table.insert(got, `I{v}`)
	end)
	sim.Server.Aim.On(function(_, v)
		table.insert(got, `A{v.x}`)
	end)
	if fps ~= nil then
		Harness.ClientFps(sim, alice, fps)
	end
	C.Small.Fire(0, 0)
	C.Other.Fire(0)
	sim.Step(3)
	table.clear(got)
	local frames = Harness.CaptureC2S(sim, alice, "R")
	return sim, alice, client, C, got, frames
end

local function hex(text: string): string
	return (string.gsub(text, ".", function(ch)
		return string.format("%02x", string.byte(ch))
	end))
end

local function clean(sim, alice)
	expect(#logs.Find("FLUSH_ERROR")).toBe(0)
	expect(sim.Violations(alice)).toEqual({})
end

for _, mode in { "Off", "Integrity" } do
	describe(`a lone send's flush (Mode {mode})`, function()
		it("one frame: the record alone, counted and charged as any frame", function()
			local sim, alice, client, C, got, frames = setup(mode)
			local cs = client.Client
			local lane = client.Stats.Lanes.R
			local framesOut, bytesOut = lane.FramesOut, lane.BytesOut
			local seq = cs.TxR.Seq
			C.Small.Fire(7, 1.5)
			expect(cs.Rel.Count).toBe(1)
			local now = client.Clock.Now()
			local mirror = cs.Mirror
			local rFrames, rBytes = Bucket.Available(mirror.RFrames, now), Bucket.Available(mirror.RBytes, now)
			client.Sched.Carry = true -- records left over from a flush
			Flush.Heartbeat(client, 1 / 30)
			expect(client.Clock.Now()).toBe(now)
			expect(#frames).toBe(1)
			local frame = frames[1]
			local n = buffer.len(frame)
			if mode == "Off" then
				expect(n).toBe(6)
				expect(buffer.readu8(frame, 0) < 0x80).toBe(true)
				expect(hex(buffer.readstring(frame, 1, 5))).toBe(hex(string.pack("<Bf", 7, 1.5)))
			else
				expect(n).toBe(1 + 6 + client.Profile.TagBytes)
				expect(buffer.readu8(frame, 0)).toBe((seq + 1) % 256)
				expect(cs.TxR.Seq).toBe(seq + 1)
				expect(hex(buffer.readstring(frame, 2, 5))).toBe(hex(string.pack("<Bf", 7, 1.5)))
			end
			expect(lane.FramesOut).toBe(framesOut + 1)
			expect(lane.BytesOut).toBe(bytesOut + n)
			expect(Bucket.Available(mirror.RFrames, now)).toBe(rFrames - 1)
			expect(Bucket.Available(mirror.RBytes, now)).toBe(rBytes - math.max(Defaults.Caps.MinFrameCharge, n))
			expect(cs.Rel.Count).toBe(0)
			expect(cs.Rel.N).toBe(0)
			expect(client.Sched.Carry).toBe(false)
			expect(client.Sched.Dirty).toBe(false)
			sim.Step(3)
			expect(got).toEqual({ "S7:1.5" })
			expect(#frames).toBe(1)
			clean(sim, alice)
		end)

		it("lone sends on following Heartbeats each leave alone, in order", function()
			local sim, alice, _, C, got, frames = setup(mode)
			local want = {}
			for i = 1, 6 do
				C.Small.Fire(i, i + 0.5)
				table.insert(want, `S{i}:{i + 0.5}`)
				Harness.Frames(sim, 1)
			end
			sim.Step(3)
			expect(got).toEqual(want)
			expect(#frames).toBe(6)
			clean(sim, alice)
		end)

		it("two members' records share a frame, as before", function()
			local sim, alice, _, C, got, frames = setup(mode)
			C.Small.Fire(1, 0.5)
			C.Other.Fire(2)
			sim.Step(3)
			expect(got).toEqual({ "S1:0.5", "O2" })
			expect(#frames).toBe(1)
			clean(sim, alice)
		end)

		it("a datagram waiting beside the record leaves in the same Heartbeat", function()
			local sim, alice, client, C, got, frames = setup(mode)
			local datagrams = Harness.CaptureC2S(sim, alice, "U")
			C.Input.Fire(9)
			C.Small.Fire(1, 0.5)
			Flush.Heartbeat(client, 1 / 30)
			expect(#frames).toBe(1)
			expect(#datagrams).toBe(1)
			sim.Step(3)
			table.sort(got)
			expect(got).toEqual({ "I9", "S1:0.5" })
			clean(sim, alice)
		end)

		it("a Latest value waiting beside the record leaves in the same Heartbeat", function()
			local sim, alice, client, C, got, frames = setup(mode)
			local datagrams = Harness.CaptureC2S(sim, alice, "U")
			C.Aim.Fire({ x = 2.5 })
			C.Small.Fire(1, 0.5)
			Flush.Heartbeat(client, 1 / 30)
			expect(#frames).toBe(1)
			expect(#datagrams).toBe(1)
			sim.Step(3)
			table.sort(got)
			expect(got).toEqual({ "A2.5", "S1:0.5" })
			clean(sim, alice)
		end)

		for _, records in { 1, 2 } do
			it(`the stream still shrinks after quiet stretches, {records} a flush`, function()
				local sim, alice, client, C, got = setup(mode)
				local rel = client.Client.Rel
				for k = 1, 600 do
					C.Small.Fire(k % 256, 0.5)
				end
				sim.Step(8)
				local grown = rel.Cap
				expect(grown > Defaults.Caps.StreamInitialBytes).toBe(true)
				-- The first flush closes the previous window. The second sees a window
				-- with little use.
				for round = 1, 2 do
					sim.Run(Defaults.Caps.StreamShrinkWindow + 1)
					for _ = 1, records do
						C.Small.Fire(round, 0.5)
					end
					sim.Step(3)
				end
				expect(rel.Cap < grown).toBe(true)
				expect(#got).toBe(600 + 2 * records)
				clean(sim, alice)
			end)
		end

		it("a record waiting for the timer's credit is counted once: no record stays fresh", function()
			local sim, alice, client, C = setup(mode, 240)
			local cs = client.Client
			for _ = 1, 240 do
				if cs.Phase ~= nil then
					break
				end
				C.Small.Fire(0, 0)
				Harness.Frames(sim, 1)
			end
			expect(cs.Phase).never.toBeNil()
			Harness.Frames(sim, 8)
			local waited = false
			for k = 1, 8 do
				C.Small.Fire(k, 0.5)
				expect(Tab.Waiting(client)).toBe(true)
				Flush.Heartbeat(client, 1 / 240)
				if cs.Rel.Count == 1 or client.Tab[Slot.AT] > Tab.HEAD then
					-- Without credit the record waits for a later Heartbeat.
					waited = true
					break
				end
			end
			expect(waited).toBe(true)
			expect({ client.Sched.Dirty, client.Tab[Slot.NEW] }).toEqual({ false, false })
			sim.Step(3)
			clean(sim, alice)
		end)

		it("a record that charges heap is charged to the heap mirror", function()
			local sim, alice, client, C, got, frames = setup(mode)
			local heap = client.Client.Mirror.Heap
			C.Text.Fire("hello there")
			local now = client.Clock.Now()
			local before = Bucket.Available(heap, now)
			Flush.Heartbeat(client, 1 / 30)
			expect(#frames).toBe(1)
			expect(Bucket.Available(heap, now) < before).toBe(true)
			sim.Step(3)
			expect(got).toEqual({ "Thello there" })
			clean(sim, alice)
		end)

		it("a control record waiting beside the record: one frame takes both", function()
			local sim, alice, client, C, got, frames = setup(mode)
			local withCtrl = 0
			C.Go.On(function()
				C.Small.Fire(4, 4.5)
				if client.Client.Ctrl.Count >= client.Client.Ctrl.Head then
					withCtrl += 1
				end
			end)
			sim.ServerNet.Server.Grant(alice, "IntegrationClientLoneGranted")
			sim.Server.Go.Fire(alice, 1)
			sim.Step(6)
			expect(withCtrl).toBe(1)
			expect(#frames).toBe(1)
			expect(got).toEqual({ "S4:4.5" })
			local member = Harness.Internal.Runtime.Member(client, Harness.Internal.BundleRecord(Granted).ByPath.Ping)
			expect(member.Define.Acked).toBe(true)
			clean(sim, alice)
		end)

		it("a startup record waiting beside the record leaves first, in the same frame", function()
			local sim, alice, client, C, got, frames = setup(mode)
			local cs = client.Client
			-- A send during the handshake waits in the startup queue.
			cs.State = "Hello"
			-- Session/Client does this on every state change.
			Armed.Bump(client)
			C.Small.Fire(1, 1.5)
			cs.State = "Ready"
			Armed.Bump(client)
			expect(cs.Startup.Count >= cs.Startup.Head).toBe(true)
			C.Small.Fire(2, 2.5)
			expect(cs.Rel.Count).toBe(1)
			sim.Step(3)
			expect(got).toEqual({ "S1:1.5", "S2:2.5" })
			expect(#frames).toBe(1)
			clean(sim, alice)
		end)

		it("a startup record that waits alone leaves at the next flush", function()
			local sim, alice, client, C, got = setup(mode)
			client.Client.State = "Hello"
			Armed.Bump(client)
			C.Small.Fire(1, 1.5)
			client.Client.State = "Ready"
			Armed.Bump(client)
			client.Sched.Dirty = true
			sim.Step(3)
			expect(got).toEqual({ "S1:1.5" })
			clean(sim, alice)
		end)

		it("a byte mirror a quarter byte short of the frame keeps the record; one that holds it sends it", function()
			local sim, alice, client, C, got, frames = setup(mode)
			local bytes = client.Client.Mirror.RBytes
			C.Small.Fire(5, 5.5)
			local width = 6 + (if mode == "Off" then 0 else 1 + client.Profile.TagBytes)
			local now = client.Clock.Now()
			bytes.Tokens, bytes.Last = width - 0.25, now
			Flush.Heartbeat(client, 1 / 30)
			expect(#frames).toBe(0)
			expect(client.Client.Rel.Count).toBe(1)
			bytes.Tokens = width
			Flush.Heartbeat(client, 1 / 30)
			expect(#frames).toBe(1)
			expect(buffer.len(frames[1])).toBe(width)
			sim.Step(4)
			expect(got).toEqual({ "S5:5.5" })
			clean(sim, alice)
		end)

		it("a record that fits the frame limit only without the tag leaves in pieces", function()
			local over = if mode == "Off" then 0 else 1 + Defaults.Config.Profile.TagBytes
			local most = 11 + over -- smallest MaxRelFrame that Config accepts
			local sim = track.Loopback(Wide, { Mode = mode, Config = { Server = { Limits = { MaxRelFrame = most } } } })
			local alice = sim.Players[1]
			local got = {}
			sim.Server.Place.On(function(_, x, y, z)
				table.insert(got, { x, y, z })
			end)
			sim.Step(3)
			local frames = Harness.CaptureC2S(sim, alice, "R")
			sim.As(alice).Place.Fire(1, 2, 3)
			sim.Step(3)
			expect(got).toEqual({ { 1, 2, 3 } })
			expect(#frames > 1).toBe(true)
			for _, frame in frames do
				expect(buffer.len(frame) <= most).toBe(true)
			end
			clean(sim, alice)
		end)

		it("a send that throws keeps its frame; it leaves once, before the next lone send", function()
			local sim, alice, client, C, got = setup(mode)
			local cs = client.Client
			local transport = client.Transport
			local fire = transport.FireServer
			local thrown: string? = nil
			local sent = {}
			transport.FireServer = function(lane, frame, ...)
				if lane == "R" and thrown == nil then
					thrown = hex(buffer.tostring(frame))
					error("transport down")
				elseif lane == "R" then
					table.insert(sent, hex(buffer.tostring(frame)))
				end
				return fire(lane, frame, ...)
			end
			C.Small.Fire(1, 1.5)
			local ok = pcall(Flush.Heartbeat, client, 1 / 30)
			expect(ok).toBe(false)
			expect(cs.Unsent).never.toBeNil()
			expect(cs.WantFlush).toBe(true)
			expect(cs.Rel.Count).toBe(0)
			C.Small.Fire(2, 2.5)
			sim.Step(6)
			expect(sent[1]).toBe(thrown)
			expect(#sent).toBe(2)
			expect(cs.Unsent).toBeNil()
			expect(got).toEqual({ "S1:1.5", "S2:2.5" })
			expect(sim.Violations(alice)).toEqual({})
		end)

		it("once the client has asked, a lone timer frame is numbered as an extra frame", function()
			local sim, alice, client, C, got, frames = setup(mode, 240)
			local cs = client.Client
			local sending, sent, armed = true, 0, false
			client.Scheduler.OnHeartbeat(function()
				if sending then
					sent += 1
					C.Small.Fire(sent % 256, 0.5)
				elseif armed then
					armed = false
					C.Small.Fire(77, 7.5)
				end
			end)
			Harness.Frames(sim, 150)
			sending = false
			-- After 90 quiet frames the stream counts as sparse again.
			Harness.Frames(sim, 90)
			local phase = cs.Phase
			expect(phase).never.toBeNil()
			expect(phase[Slot.SEQ] > 0).toBe(true)
			expect(phase[Slot.ASKDUE]).toBe(false)
			table.clear(got)
			local before, was = #frames, phase[Slot.SEQ]
			local fire, left = client.Transport.FireServer, nil
			client.Transport.FireServer = function(...)
				left = client.ServerTimeNow
				return fire(...)
			end
			armed = true
			Harness.StepUntil(sim, function()
				return #frames > before
			end, 8, "the lone frame left")
			expect(#frames).toBe(before + 1)
			local seq = if mode == "Off" then was + 1 else cs.TxR.Seq
			expect(phase[Slot.SEQ]).toBe(seq)
			expect(phase[Slot.TARGET][seq % 256 + 1]).toBe(0)
			expect(phase[Slot.EXTRA][seq % 256 + 1]).toBe(1)
			local noted = phase[Slot.SENTAT][seq % 256 + 1]
			-- Zero is valid when no one evaluates the frame and the flush
			-- skips reading the clock.
			expect(noted == left or noted == 0).toBe(true)
			sim.Step(3)
			expect(got).toEqual({ "S77:7.5" })
			clean(sim, alice)
		end)

		it("a lone send while an ask is due carries the ask", function()
			local sim, alice, client, C, got, frames = setup(mode, 240)
			local cs = client.Client
			for _ = 1, 240 do
				if cs.Phase ~= nil then
					break
				end
				-- The first PHASE comes several frames into a key generation.
				C.Small.Fire(0, 0)
				Harness.Frames(sim, 1)
			end
			local phase = cs.Phase
			expect(phase).never.toBeNil()
			Harness.Frames(sim, 8)
			table.clear(got)
			local before, asks = #frames, client.Tab[ASKS]
			phase[Slot.ASKDUE] = true
			C.Small.Fire(3, 3.5)
			Harness.StepUntil(sim, function()
				return #frames > before
			end, 8, "the asking frame left")
			local frame = frames[before + 1]
			local at = if mode == "Off" then 0 else 1
			expect(buffer.readu8(frame, at)).toBe(0)
			expect(buffer.readu8(frame, at + 1)).toBe(Harness.Const.Ctrl.PhaseAsk)
			expect(phase[Slot.ASKDUE]).toBe(false)
			expect(client.Tab[ASKS]).toBe(asks + 1)
			sim.Step(3)
			expect(got).toEqual({ "S3:3.5" })
			clean(sim, alice)
		end)
	end)
end
