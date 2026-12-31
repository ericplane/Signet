--!nonstrict
-- Every reader and writer of the client's R stream must treat a run from
-- Sched/Stream.AppendPacked like ordinary records. Each record arrives once in order or
-- counts as one drop.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local beforeEach, afterEach = JestGlobals.beforeEach, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local Signet = ReplicatedStorage.Packages.Signet
local Stream = require(Signet.Sched.Stream)
local Tab = require(Signet.Sched.Tab)
local ClientSession = require(Signet.Session.Client)
local t = Net.T
-- Only the checks on packed state require a build that supports packed runs.
local PACKS = Stream.Materialize ~= nil

local track = Harness.Tracker()
local logs
beforeEach(function()
	logs = Harness.Logs()
end)
afterEach(function()
	logs.Stop()
	track.Cleanup()
end)

-- A retry on the next Heartbeat can hide a failed flush even when every record arrives.
local function flushedClean()
	expect(#logs.Find("FLUSH_ERROR")).toBe(0)
end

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
	},
}

-- Up's encoder runs this callback.
local inEncode: (() -> ())? = nil

local Bundle = Net.Define("IntegrationPackedReaders", {
	Small = Net.ToServerArgs(function(_a: number, _b: number) end, { RateLimit = raised })(t.U8, t.F32),
	Flags = Net.ToServer(t.Struct({ pos = t.Vector3(), hp = t.U8, alive = t.Bool }), { RateLimit = raised }),
	Ask = Net.CallClient(t.U8, t.U8),
	Echo = Net.Call(t.U8, t.U8, { RateLimit = raised }),
	Go = Net.ToClient(t.U8),
	B = Net.ToServer(t.U8, { OnInvalid = "Drop", RateLimit = raised }),
	W = Net.ToServer(t.U16, { OnInvalid = "Drop", RateLimit = raised }),
	Pair = Net.ToServerArgs(function(_a: number, _b: number) end, { OnInvalid = "Drop", RateLimit = raised })(
		t.U16,
		t.F32
	),
	Pt = Net.ToServer(t.Struct({ a = t.U16, b = t.F32 }), { OnInvalid = "Drop", RateLimit = raised }),
	One = Net.ToServer(t.Struct({ v = t.U8 }), { OnInvalid = "Drop", RateLimit = raised }),
	Wide = Net.ToServer(
		t.Struct({
			a = t.U16,
			b = t.U32,
			c = t.F32,
			d = t.I16,
			at = t.Vector3(t.F24),
			how = t.Enum("walk", "run", "swim"),
			on = t.Bool,
		}),
		{ OnInvalid = "Drop", RateLimit = raised }
	),
	F = Net.ToServer(t.F32, { OnInvalid = "Drop", RateLimit = raised }),
	FU = Net.ToServerArgs(function(_a: number, _b: number) end, { OnInvalid = "Drop", RateLimit = raised })(
		t.F32,
		t.U8
	),
	FW = Net.ToServerArgs(function(_a: number, _b: number) end, { OnInvalid = "Drop", RateLimit = raised })(
		t.F32,
		t.U16
	),
	-- A Bool falls outside U8, U16 and F32, so even this two-field struct needs the
	-- checked encoder.
	Fl = Net.ToServer(t.Struct({ v = t.U8, on = t.Bool }), { OnInvalid = "Drop", RateLimit = raised }),
	Mx = Net.ToServer(t.Struct({ a = t.U8, b = t.U32 }), { OnInvalid = "Drop", RateLimit = raised }),
	-- With three fields, direct Fire uses the struct's checked encoder.
	Tri = Net.ToServer(t.Struct({ a = t.U8, b = t.U16, c = t.F32 }), { OnInvalid = "Drop", RateLimit = raised }),
	Up = Net.ToServer(
		t.Wrap(t.U16, function(v)
			if inEncode ~= nil then
				inEncode()
			end
			return v
		end, function(w)
			return w
		end),
		{ RateLimit = raised }
	),
})

local Granted = Net.Define("IntegrationPackedReadersGranted", {
	Ping = Net.ToServerArgs(function(_a: number, _b: number) end, { RateLimit = raised })(t.U8, t.F32),
}, { Audience = "Granted" })

-- The frame has 50 bytes after overhead. Big needs 1 + 48 bytes and never fits beside
-- an ask. Two Mid records at 1 + 24 bytes each fit only without one.
local AskEdge = Net.Define("IntegrationPackedAskEdge", {
	Big = Net.ToServer(
		t.Struct({ a = t.Vector3(), b = t.Vector3(), c = t.Vector3(), d = t.Vector3() }),
		{ RateLimit = raised }
	),
	Mid = Net.ToServer(t.Struct({ a = t.Vector3(), b = t.Vector3() }), { RateLimit = raised }),
	Tick = Net.ToServer(t.U8, { RateLimit = raised }),
})

-- Arm Small and Flags and log their records in arrival order.
local function setup(mode: string?)
	local sim = track.Loopback(Bundle, { Mode = mode or "Integrity", Config = RELAX, Defines = { Granted } })
	local alice = sim.Players[1]
	local client = Harness.Client(sim, alice)
	local C = sim.As(alice)
	local got = {}
	sim.Server.Small.On(function(_, a, b)
		table.insert(got, `S{a}:{b}`)
	end)
	sim.Server.Flags.On(function(_, v)
		table.insert(got, `F{v.hp}`)
	end)
	C.Small.Fire(0, 0)
	C.Flags.Fire({ pos = Vector3.new(1, 2, 3), hp = 0, alive = true })
	sim.Step(2)
	table.clear(got)
	return sim, alice, client, C, got
end

local function pack(C, rel, from: number, to: number)
	for i = from, to do
		C.Small.Fire(i, i + 0.5)
	end
	if PACKS then
		expect(rel._PackMs).never.toBeNil()
	end
end

local function expected(from: number, to: number, extra: { string }?): { string }
	local out = {}
	for i = from, to do
		table.insert(out, `S{i}:{i + 0.5}`)
	end
	for _, e in extra or {} do
		table.insert(out, e)
	end
	return out
end

describe("a packed client run and the stream's other readers", function()
	for _, mode in { "Integrity", "Off" } do
		it(`a CallClient reply written while the run is packed ({mode})`, function()
			local sim, alice, client, C, got = setup(mode)
			local rel = client.Client.Rel
			C.Ask.Handle(function(v)
				pack(C, rel, 1, 3)
				return v + 1
			end)
			local box = {}
			sim.Spawn(function()
				box.Result = sim.Server.Ask.Try(alice, 41)
			end)
			sim.Step(6)
			expect(box.Result).toEqual({ Ok = true, Value = 42 })
			expect(got).toEqual(expected(1, 3))
			expect(sim.Violations(alice)).toEqual({})
			flushedClean()
		end)
	end

	it("a call made while the run is packed goes after it", function()
		local sim, alice, client, C, got = setup()
		local rel = client.Client.Rel
		sim.Server.Echo.Handle(function(_, v)
			table.insert(got, `E{v}`)
			return v + 1
		end)
		pack(C, rel, 1, 3)
		local box = {}
		sim.Spawn(function()
			box.Result = C.Echo.Try(7)
		end)
		expect(rel._PackMs).toBeNil()
		C.Small.Fire(4, 4.5)
		sim.Step(6)
		expect(box.Result).toEqual({ Ok = true, Value = 8 })
		expect(got).toEqual(expected(1, 3, { "E7", "S4:4.5" }))
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("a forged record (SignetTest's Forge) after the run, an event's and a call's", function()
		local sim, alice, client, C, got = setup()
		local rel = client.Client.Rel
		sim.Server.Echo.Handle(function(_, v)
			table.insert(got, `E{v}`)
			return v + 1
		end)
		pack(C, rel, 1, 3)
		sim.Forge(alice, "Small", 4, 4.5)
		expect(rel._PackMs).toBeNil()
		sim.Step(4)
		pack(C, rel, 5, 7)
		sim.Forge(alice, "Echo", 9)
		expect(rel._PackMs).toBeNil()
		sim.Step(4)
		expect(got).toEqual(expected(1, 7, { "E9" }))
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("a packed run of a heap-charged struct under the heap mirror's gap credit (as DrainRun sets it)", function()
		local sim, alice, client, C, got = setup()
		local rel = client.Client.Rel
		local heap = client.Client.Mirror.Heap
		heap.Credit, heap.CreditUntil = 1e6, 1e9
		for i = 1, 4 do
			C.Flags.Fire({ pos = Vector3.new(i, 0, 0), hp = i, alive = true })
		end
		if PACKS then
			expect(rel._PackMs).never.toBeNil()
		end
		sim.Step(4)
		expect(got).toEqual({ "F1", "F2", "F3", "F4" })
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("a packed run of a heap-charged struct takes what the heap mirror holds, the rest after its refill", function()
		local sim, alice, client, C, got = setup()
		local rel = client.Client.Rel
		local heap = client.Client.Mirror.Heap
		local ms = Runtime.Member(client, Internal.BundleRecord(Bundle).ByPath.Flags)
		local charge = require(Signet.Sched.Frames).HeapCharge(ms)
		expect(charge > 0).toBe(true)
		local rate = heap.Rate
		heap.Rate, heap.Tokens, heap.Last = 0, 2.5 * charge, client.Clock.Now()
		for i = 1, 4 do
			C.Flags.Fire({ pos = Vector3.new(i, 0, 0), hp = i, alive = true })
		end
		if PACKS then
			expect(rel._PackMs).never.toBeNil()
		end
		sim.Step(4)
		expect(got).toEqual({ "F1", "F2" })
		heap.Rate, heap.Tokens = rate, heap.Cap
		sim.Step(4)
		expect(got).toEqual({ "F1", "F2", "F3", "F4" })
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("an outbound hook registered while the run is packed: the next send copies in after it", function()
		local sim, alice, client, C, got = setup()
		local rel = client.Client.Rel
		pack(C, rel, 1, 3)
		local hits = 0
		local conn = sim.ClientNet(alice).Use({
			Name = "Count",
			Outbound = function()
				hits += 1
				return true
			end,
		})
		C.Small.Fire(4, 4.5)
		conn:Disconnect()
		expect(rel._PackMs).toBeNil()
		sim.Step(4)
		expect(hits).toBe(1)
		expect(got).toEqual(expected(1, 4))
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("another member's struct after the run", function()
		local sim, alice, client, C, got = setup()
		local rel = client.Client.Rel
		pack(C, rel, 1, 3)
		C.Flags.Fire({ pos = Vector3.new(4, 5, 6), hp = 9, alive = false })
		expect(rel._PackMs).toBeNil()
		for i = 4, 6 do
			C.Small.Fire(i, i + 0.5)
		end
		-- Packing can start only when the stream holds a single record.
		expect(rel._PackMs).toBeNil()
		sim.Step(4)
		expect(got).toEqual({ "S1:1.5", "S2:2.5", "S3:3.5", "F9", "S4:4.5", "S5:5.5", "S6:6.5" })
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("Pending counts a packed run's records and bytes as it would the same records unpacked", function()
		local _, _, client, C = setup()
		local rel = client.Client.Rel
		pack(C, rel, 1, 5)
		local bytes, records = Stream.Pending(rel)
		expect(Runtime.Pending(client)).toBe(true)
		if PACKS then
			Stream.Materialize(rel)
		end
		expect(rel._PackMs).toBeNil()
		expect({ Stream.Pending(rel) }).toEqual({ bytes, records })
		expect(records).toBe(5)
	end)

	it("a revoke while the member's run is packed drops each record once", function()
		local sim, alice, client = setup()
		sim.ServerNet.Server.Grant(alice, "IntegrationPackedReadersGranted")
		sim.Step(4)
		local CG = sim.AsOf(Granted, alice)
		local seen = 0
		sim.ServerOf(Granted).Ping.On(function()
			seen += 1
		end)
		CG.Ping.Fire(0, 0)
		sim.Step(2)
		seen = 0
		local rel = client.Client.Rel
		for i = 1, 4 do
			CG.Ping.Fire(i, i)
		end
		if PACKS then
			expect(rel._PackMs).never.toBeNil()
		end
		local ms = Runtime.Member(client, Internal.BundleRecord(Granted).ByPath.Ping)
		local before = ms.Stats._ByReason.NotGranted or 0
		ClientSession.OnRevoke(client, { ms.Define.Slot })
		expect(rel._PackMs).toBeNil()
		expect(rel.Count < rel.Head).toBe(true)
		expect((ms.Stats._ByReason.NotGranted or 0) - before).toBe(4)
		sim.Step(4)
		expect(seen).toBe(0)
	end)

	it("a rekey while the run is packed drops each record once", function()
		local sim, _, client, C, got = setup()
		local rel = client.Client.Rel
		pack(C, rel, 1, 5)
		local ms = Runtime.Member(client, Internal.BundleRecord(Bundle).ByPath.Small)
		local before = ms.Stats._ByReason.Rehandshake or 0
		ClientSession.OnRehello(client, 0)
		expect(rel._PackMs).toBeNil()
		expect((ms.Stats._ByReason.Rehandshake or 0) - before).toBe(5)
		sim.Step(6)
		expect(got).toEqual({})
	end)

	for _, mode in { "Integrity", "Off" } do
		it(
			`sends while a new key series starts keep their order: the armed member waits with the rest ({mode})`,
			function()
				local sim, alice, client, C, got = setup(mode)
				sim.Server.B.On(function(_, v)
					table.insert(got, `B{v}`)
				end)
				ClientSession.OnRehello(client, 0)
				C.B.Fire(1)
				C.Small.Fire(1, 1.5)
				C.Small.Fire(2, 2.5)
				C.B.Fire(2)
				Harness.StepUntil(sim, function()
					return #got >= 4
				end, 600, "the four sends")
				expect(got).toEqual({ "B1", "S1:1.5", "S2:2.5", "B2" })
				expect(sim.Violations(alice)).toEqual({})
			end
		)
	end

	it(
		"the direct Fire declines where the armed closure does: resimulation, an Actor, a short events budget",
		function()
			local sim, alice, client, C = Harness.Resimulating(setup)
			local rel = client.Client.Rel
			local Env = require(Signet.Core.Env)
			local record = Internal.BundleRecord(Bundle)
			local small = Runtime.Member(client, record.ByPath.Small)
			C.Tri.Fire({ a = 0, b = 0, c = 0 })
			sim.Step(2)
			local count = rel.Count
			local resimulating = client.Host.IsResimulating
			client.Host.IsResimulating = function()
				return true
			end
			C.Small.Fire(1, 1.5)
			client.Host.IsResimulating = resimulating
			expect(rel.Count).toBe(count)
			expect(small.Stats._ByReason.Resimulating).toBe(1)
			Env.Override({ Actor = true })
			Env.InActor()
			local ok = pcall(C.Small.Fire, 2, 2.5)
			Env.Override(nil)
			expect(ok).toBe(false)
			expect(rel.Count).toBe(count)
			-- With half a token left, neither send may take the mirror below zero.
			local events = client.Client.Mirror.Events
			local tokens, rate = events.Tokens, events.Rate
			events.Tokens, events.Rate = 0.5, 0
			C.Small.Fire(3, 3.5)
			C.Tri.Fire({ a = 1, b = 2, c = 0.5 })
			expect(events.Tokens).toBe(0.5)
			expect(rel.Count).toBe(count)
			events.Tokens, events.Rate = tokens, rate
			sim.Step(4)
			expect(sim.Violations(alice)).toEqual({})
			flushedClean()
		end
	)

	it("a send from inside the host's resimulation probe goes before the direct Fire that probed", function()
		local sim, alice, client, C, got = Harness.Resimulating(setup)
		local resimulating = client.Host.IsResimulating
		client.Host.IsResimulating = function()
			client.Host.IsResimulating = resimulating
			C.Small.Fire(1, 1.5)
			return false
		end
		C.Small.Fire(2, 2.5)
		C.Small.Fire(3, 3.5)
		sim.Step(4)
		expect(got).toEqual(expected(1, 3))
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("the direct Fire asks the probe after the watchdog and Actor guards, as the closure does", function()
		local _, _, client, C = Harness.Resimulating(setup)
		local Env = require(Signet.Core.Env)
		local resimulating, asked, firesAtProbe = client.Host.IsResimulating, 0, nil
		client.Host.IsResimulating = function()
			asked += 1
			firesAtProbe = client._Fires
			error("the probe failed", 0)
		end
		Env.Override({ Actor = true })
		Env.InActor()
		local ok, problem = pcall(C.Small.Fire, 1, 1.5)
		Env.Override(nil)
		expect(ok).toBe(false)
		expect(tostring(problem)).toContain("inside an Actor")
		expect(asked).toBe(0)
		-- Make the next Fire run the watchdog first.
		client._Fires = require(Signet.Core.Defaults).Caps.WatchdogEveryFires - 1
		expect((pcall(C.Small.Fire, 2, 2.5))).toBe(false)
		client.Host.IsResimulating = resimulating
		expect(asked).toBe(1)
		expect(firesAtProbe).toBe(0)
	end)

	for _, mode in { "Integrity", "Off" } do
		it(`two sends from the clock read that moves startup records to the hold queue arrive ({mode})`, function()
			local sim, alice, client, C, got = setup(mode)
			local hidden = sim.AsOf(Granted, alice)
			sim.Run(require(Signet.Core.Defaults).Caps.NewKeyCooldown + 0.1)
			ClientSession.OnRehello(client, 0)
			hidden.Ping.Fire(4, 0.5)
			hidden.Ping.Fire(5, 0.5)
			local cs = client.Client
			expect(cs.Startup.Count).toBe(2)
			local now, fired = client.Clock.Now, false
			client.Clock.Now = function()
				-- On the second record's read the first is in the hold queue and both
				-- are still in Startup.
				if cs.Hold.Count > 0 and cs.Startup.Count > 0 then
					client.Clock.Now = now
					fired = true
					C.Small.Fire(88, 88.5)
					C.Small.Fire(89, 89.5)
				end
				return now()
			end
			Harness.Frames(sim, 30)
			client.Clock.Now = now
			expect(fired).toBe(true)
			expect(Harness.Ready(sim, alice)).toBe(true)
			expect(got).toEqual({ "S88:88.5", "S89:89.5" })
			expect(sim.Violations(alice)).toEqual({})
			flushedClean()
		end)
	end

	for _, tap in { false, true } do
		it(
			`another member's record of the same length is never packed in ({if tap then "a Debug tap" else "direct"})`,
			function()
				local sim, alice, client, C, got = setup()
				sim.Server.FU.On(function(_, a, b)
					table.insert(got, `U{a}:{b}`)
				end)
				C.FU.Fire(0, 0)
				sim.Step(2)
				table.clear(got)
				if tap then
					client.Debug.Tap = function() end
				end
				-- FU and Small both write 5 bytes but put the F32 and U8 in opposite
				-- orders.
				C.FU.Fire(0.5, 9)
				C.Small.Fire(1, 1.5)
				C.Small.Fire(2, 2.5)
				client.Debug.Tap = nil
				sim.Step(4)
				expect(got).toEqual({ "U0.5:9", "S1:1.5", "S2:2.5" })
				expect(sim.Violations(alice)).toEqual({})
				flushedClean()
			end
		)
	end

	it("a run longer than the header's room is written back as records in order", function()
		local sim, alice, _, C, got = setup()
		pack(C, Harness.Client(sim, alice).Client.Rel, 1, 20)
		C.Flags.Fire({ pos = Vector3.new(1, 2, 3), hp = 21, alive = true })
		sim.Step(4)
		expect(got).toEqual(expected(1, 20, { "F21" }))
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("the general path (a Debug.Tap declines the direct write) packs only a stream of one record, its own", function()
		local sim, alice, client, C, got = setup()
		local rel = client.Client.Rel
		sim.Server.B.On(function(_, v)
			table.insert(got, `B{v}`)
		end)
		local taps = 0
		client.Debug.Tap = function()
			taps += 1
		end
		C.Small.Fire(1, 1.5)
		C.B.Fire(7)
		C.Small.Fire(2, 2.5)
		C.Small.Fire(3, 3.5)
		expect(rel._PackMs).toBeNil()
		sim.Step(4)
		local stats = Runtime.Member(client, Internal.BundleRecord(Bundle).ByPath.Small).Stats
		local bytes = stats.BytesOut
		pack(C, rel, 4, 6)
		expect(stats.BytesOut - bytes).toBe(3 * 6) -- one ID byte and five body bytes per record
		C.B.Fire(8)
		sim.Step(4)
		client.Debug.Tap = nil
		expect(got).toEqual({ "S1:1.5", "B7", "S2:2.5", "S3:3.5", "S4:4.5", "S5:5.5", "S6:6.5", "B8" })
		expect(taps > 0).toBe(true)
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("a control record waiting when the run would be sent: the general drain takes both", function()
		local sim, alice, client, C, got = setup()
		local rel = client.Client.Rel
		local frames, packedWithCtrl = {}, 0
		C.Go.On(function()
			pack(C, rel, 1, 3)
			if client.Client.Ctrl.Count >= client.Client.Ctrl.Head then
				packedWithCtrl += 1
			end
		end)
		local transport = sim._ClientRuntime(alice).Transport
		local fire = transport.FireServer
		transport.FireServer = function(lane, frame, ...)
			if lane == "R" and packedWithCtrl > 0 then
				table.insert(frames, buffer.len(frame))
			end
			return fire(lane, frame, ...)
		end
		-- The grant leaves DEFINE_ACK waiting in Ctrl alongside the run.
		sim.ServerNet.Server.Grant(alice, "IntegrationPackedReadersGranted")
		sim.Server.Go.Fire(alice, 1)
		sim.Step(6)
		expect(packedWithCtrl).toBe(1)
		-- The general drain puts the control record and the run in one frame.
		expect(#frames).toBe(1)
		expect(got).toEqual(expected(1, 3))
		expect(Runtime.Member(client, Internal.BundleRecord(Granted).ByPath.Ping).Define.Acked).toBe(true)
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("a send from inside another record's encode, on the general path, goes to the side stream", function()
		local sim, alice, client, C, got = setup()
		sim.Server.Up.On(function(_, v)
			table.insert(got, `U{v}`)
		end)
		C.Up.Fire(0)
		sim.Step(2)
		table.clear(got)
		inEncode = function()
			client.Debug.Tap = function() end
			C.Small.Fire(2, 2.5)
			C.Small.Fire(3, 3.5)
			client.Debug.Tap = nil
		end
		C.Small.Fire(1, 1.5)
		C.Up.Fire(9)
		inEncode = nil
		sim.Step(4)
		expect(got).toEqual({ "S1:1.5", "S2:2.5", "S3:3.5", "U9" })
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("a send that throws mid-flush: the packed frame goes once, on the next try", function()
		local sim, alice, client, C, got = setup()
		local rel = client.Client.Rel
		local transport = sim._ClientRuntime(alice).Transport
		local fire = transport.FireServer
		local thrown: buffer? = nil
		local resent: buffer? = nil
		transport.FireServer = function(lane, frame, ...)
			if lane == "R" and thrown == nil and rel.Count < rel.Head then
				thrown = buffer.fromstring(buffer.tostring(frame))
				error("transport down")
			elseif lane == "R" and thrown ~= nil and resent == nil then
				resent = buffer.fromstring(buffer.tostring(frame))
			end
			return fire(lane, frame, ...)
		end
		pack(C, rel, 1, 20)
		local ok = pcall(require(Signet.Sched.Flush).Heartbeat, client, 1 / 30)
		expect(ok).toBe(false)
		expect(thrown).never.toBeNil()
		expect(client.Client.Unsent).never.toBeNil()
		expect(rel.Count < rel.Head).toBe(true)
		sim.Step(6)
		expect(buffer.tostring(resent :: buffer)).toBe(buffer.tostring(thrown :: buffer))
		expect(got).toEqual(expected(1, 20))
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)

	it("a frame with an Instance that threw: once resent, a packed flush keeps no reference to it", function()
		local RefBundle = Net.Define("IntegrationPackedReadersRef", {
			Input = Net.ToServer(t.U8, { RateLimit = raised }),
			Item = Net.ToServer(t.Instance.Model),
		})
		local sim = track.Loopback(RefBundle, { Mode = "Off", Config = RELAX })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		local model = Instance.new("Model")
		model.Parent = workspace
		local items = 0
		sim.Server.Item.On(function(_, item)
			if item == model then
				items += 1
			end
		end)
		C.Input.Fire(0)
		sim.Step(2)
		for i = 1, 5 do
			C.Input.Fire(i)
		end
		C.Item.Fire(model)
		local fire = client.Transport.FireServer
		client.Transport.FireServer = function()
			error("transport down", 0)
		end
		local ok = pcall(require(Signet.Sched.Flush).Heartbeat, client, 1 / 30)
		client.Transport.FireServer = fire
		expect(ok).toBe(false)
		sim.Step(3)
		expect(items).toBe(1)
		expect(client.Client.Unsent).toBeNil()
		for i = 1, 5 do
			C.Input.Fire(i)
		end
		sim.Step(3)
		local pay = client.Sched.Pay
		expect(pay.RefCommitted).toBe(0)
		expect(pay.Refs[1] == model).toBe(false)
		model:Destroy()
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)
end)

describe("the direct Fire takes what the general path takes", function()
	local F32_MAX = 3.4028234663852886e38
	local nan, inf = 0 / 0, math.huge
	-- Each case lists sends in order with the values the server reads. A nil marks an
	-- invalid send.
	local CASES = {
		B = { { 0 }, { 255 }, { 256 }, { -1 }, { 1.5 }, { nan }, { inf }, { "1" }, { true }, {}, { 7 } },
		W = { { 65535 }, { 65536 }, { -0.5 }, { 2 ^ 53 }, { 300 } },
		Pair = {
			{ 1, 0.5 },
			{ 1 },
			{ 2, F32_MAX },
			{ 3, -F32_MAX },
			{ 4, F32_MAX * 2 },
			{ 5, -inf },
			{ 6, nan },
			{ 70000, 1 },
			{ "7", 1 },
			{ 8, 2.5, 99 },
		},
		Pt = {
			{ { a = 1, b = 0.5 } },
			{ { a = 70000, b = 0 } },
			{ { a = 1 } },
			{ { a = "1", b = 0 } },
			{ { a = 2, b = nan } },
			{ setmetatable({ a = 3, b = 1.5 }, {}) },
			{ { a = 4, b = -2.5, c = 9 } },
			{ 5 },
			{ { a = 6, b = F32_MAX } },
			{ { a = 7, b = 0.25 }, 9 },
		},
		One = { { { v = 255 } }, { { v = 256 } }, { { v = 1 } }, { {} }, { 7 }, { { v = 2 } } },
		F = {
			{ 0.5 },
			{ F32_MAX },
			{ -F32_MAX },
			{ F32_MAX * 2 },
			{ -F32_MAX * 2 },
			{ -inf },
			{ nan },
			{ "1" },
			{ 2.5 },
		},
		FU = { { 0.5, 255 }, { 0.5, 256 }, { 1.5, -1 }, { 2.5, 1.5 }, { F32_MAX * 2, 1 }, { nan, 1 }, { 3.5, 7 } },
		FW = { { 0.5, 65535 }, { 0.5, 65536 }, { 1.5, 2 ^ 53 }, { 2.5, nan }, { 4.5, 300 } },
		Fl = { { { v = 1, on = true } }, { { v = 2, on = false } }, { { v = 256, on = true } } },
		Mx = { { { a = 1, b = 1000 } }, { { a = 2, b = 4294967295 } }, { { a = 3, b = -1 } } },
		Tri = {
			{ { a = 1, b = 2, c = 0.5 } },
			{ { a = 256, b = 2, c = 0.5 } },
			{ 5 },
			{ setmetatable({ a = 3, b = 4, c = 1.5 }, {}) },
			{ { a = 4, b = 70000, c = 0 } },
			{ { a = 5, b = 6, c = nan } },
			{ { a = 6, b = 7, c = 2.5 }, 9 },
		},
	}
	-- This struct has too many fields for Codec/Flat to unroll, so Writer.Checked
	-- writes it.
	local function wide(changes: { [string]: any }): any
		local v = { a = 1, b = 70000, c = 0.5, d = -3, at = vector.create(1.5, -2, 300), how = "run", on = true } :: any
		for k, x in changes do
			v[k] = if x == "nil" then nil else x
		end
		return v
	end
	CASES.Wide = {
		{ wide({}) },
		{ wide({ a = 65536 }) },
		{ wide({ a = 2, how = "swim", on = false }) },
		{ wide({ how = "fly" }) },
		{ wide({ on = "nil" }) },
		{ wide({ c = "0.5" }) },
		{ wide({ d = "nil" }) },
		{ setmetatable(wide({ a = 3 }), {}) },
		{ wide({ at = vector.create(1, nan, 2) }) },
		{ wide({ a = 4, at = vector.create(-1, 0, 65536) }), 9 },
		{ 5 },
		{ wide({ at = 7 }) },
		{ wide({ a = 5, b = 0 }) },
	} :: any
	local TAKEN = {
		Wide = {
			"1:70000:0.5:-3:1.5:-2:300:run:true",
			"2:70000:0.5:-3:1.5:-2:300:swim:false",
			"3:70000:0.5:-3:1.5:-2:300:run:true",
			"4:70000:0.5:-3:-1:0:65536:run:true",
			"5:0:0.5:-3:1.5:-2:300:run:true",
		},
		B = { "0", "255", "7" },
		W = { "65535", "300" },
		Pair = { "1:0.5", `2:{F32_MAX}`, `3:{-F32_MAX}`, "8:2.5" },
		Pt = { "1:0.5", "3:1.5", "4:-2.5", `6:{F32_MAX}`, "7:0.25" },
		One = { "255", "1", "2" },
		Tri = { "1:2:0.5", "3:4:1.5", "6:7:2.5" },
		F = { "0.5", `{F32_MAX}`, `{-F32_MAX}`, "2.5" },
		Fl = { "1:true", "2:false" },
		Mx = { "1:1000", "2:4294967295" },
		FU = { "0.5:255", "3.5:7" },
		FW = { "0.5:65535", "4.5:300" },
	}

	for _, run in { { "Integrity", false }, { "Off", false }, { "Integrity", true } } do
		local mode, tap = run[1], run[2]
		local title = if tap then `{mode}, with a Debug.Tap: Stream.AppendPacked` else mode
		it(`each value has the outcome it has on the general path ({title})`, function()
			local sim, alice, client = setup(mode)
			local C = sim.As(alice)
			local got = {
				B = {},
				W = {},
				Pair = {},
				Pt = {},
				One = {},
				Tri = {},
				F = {},
				FU = {},
				FW = {},
				Fl = {},
				Mx = {},
				Wide = {},
			}
			sim.Server.B.On(function(_, v)
				table.insert(got.B, tostring(v))
			end)
			sim.Server.W.On(function(_, v)
				table.insert(got.W, tostring(v))
			end)
			sim.Server.Pair.On(function(_, a, b)
				table.insert(got.Pair, `{a}:{b}`)
			end)
			sim.Server.Pt.On(function(_, v)
				table.insert(got.Pt, `{v.a}:{v.b}`)
			end)
			sim.Server.One.On(function(_, v)
				table.insert(got.One, tostring(v.v))
			end)
			sim.Server.F.On(function(_, v)
				table.insert(got.F, tostring(v))
			end)
			for _, key in { "FU", "FW" } do
				sim.Server[key].On(function(_, a, b)
					table.insert(got[key], `{a}:{b}`)
				end)
			end
			sim.Server.Fl.On(function(_, v)
				table.insert(got.Fl, `{v.v}:{v.on}`)
			end)
			sim.Server.Mx.On(function(_, v)
				table.insert(got.Mx, `{v.a}:{v.b}`)
			end)
			sim.Server.Tri.On(function(_, v)
				table.insert(got.Tri, `{v.a}:{v.b}:{v.c}`)
			end)
			sim.Server.Wide.On(function(_, v)
				local at = v.at
				table.insert(got.Wide, `{v.a}:{v.b}:{v.c}:{v.d}:{at.X}:{at.Y}:{at.Z}:{v.how}:{v.on}`)
			end)
			-- Arm each member before sending its values in one frame. The second record
			-- starts a run and later records append to it.
			C.B.Fire(1)
			C.W.Fire(1)
			C.Pair.Fire(0, 0)
			C.Pt.Fire({ a = 0, b = 0 })
			C.One.Fire({ v = 0 })
			C.Tri.Fire({ a = 0, b = 0, c = 0 })
			C.Wide.Fire(wide({ a = 0 }))
			C.F.Fire(0)
			C.Fl.Fire({ v = 0, on = false })
			C.Mx.Fire({ a = 0, b = 0 })
			C.FU.Fire(0, 0)
			C.FW.Fire(0, 0)
			sim.Step(2)
			for key in got do
				table.clear(got[key])
			end
			if tap then
				client.Debug.Tap = function() end
			end
			local record = Internal.BundleRecord(Bundle)
			local invalid, expectedInvalid = 0, 0
			for key, sends in CASES do
				local ms = Runtime.Member(client, record.ByPath[key])
				local before = ms.Stats._ByReason.Invalid or 0
				for _, args in sends do
					C[key].Fire(table.unpack(args, 1, 3))
				end
				sim.Step(4)
				invalid += (ms.Stats._ByReason.Invalid or 0) - before
				expectedInvalid += #sends - #TAKEN[key]
			end
			expect(got).toEqual(TAKEN)
			expect(invalid).toBe(expectedInvalid)
			expect(sim.Violations(alice)).toEqual({})
			flushedClean()
		end)
	end
end)

describe("a packed run under a due ask: the general drain's frame rules", function()
	local FRAME = 50

	-- A steady stream starts PHASE before the client falls quiet. Keep the length of
	-- every R frame.
	local function askEdge(mode: string)
		local over = if mode == "Off" then 0 else 1 + 4 -- Integrity header and 4-byte tag
		local limits = table.clone(RELAX.Server.Limits)
		limits.MaxRelFrame = FRAME + over
		local sim = track.Loopback(AskEdge, { Mode = mode, Config = { Server = { Limits = limits } } })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		local got, lengths = {}, {}
		sim.Server.Big.On(function(_, v)
			table.insert(got, `B{v.a.X}`)
		end)
		sim.Server.Mid.On(function(_, v)
			table.insert(got, `M{v.a.X}`)
		end)
		sim.Server.Tick.On(function() end)
		Harness.StepUntil(sim, function()
			C.Tick.Fire(1)
			return client.Client ~= nil and client.Client.Phase ~= nil
		end, 600, "the first PHASE")
		sim.Step(4)
		local transport = sim._ClientRuntime(alice).Transport
		local fire = transport.FireServer
		transport.FireServer = function(lane, frame, ...)
			if lane == "R" then
				table.insert(lengths, buffer.len(frame))
			end
			return fire(lane, frame, ...)
		end
		return sim, alice, client, C, got, lengths, FRAME + over
	end

	local function big(i: number)
		return { a = Vector3.new(i, 0, 0), b = Vector3.new(0, i, 0), c = Vector3.new(0, 0, i), d = Vector3.new(i, i, i) }
	end

	local function mid(i: number)
		return { a = Vector3.new(i, 0, 0), b = Vector3.new(0, i, 0) }
	end

	for _, mode in { "Integrity", "Off" } do
		it(`a record too long to share a frame with the ask leaves without it ({mode})`, function()
			local sim, alice, client, C, got, lengths, maxRel = askEdge(mode)
			local rel = client.Client.Rel
			for i = 1, 3 do
				C.Big.Fire(big(i))
			end
			if PACKS then
				expect(rel._PackMs).never.toBeNil()
			end
			client.Client.Phase.Ask = true -- as set by Sched/Phase when an ask is due
			Harness.StepUntil(sim, function()
				return #got == 3
			end, 120, "Big's records")
			expect(got).toEqual({ "B1", "B2", "B3" })
			for _, n in lengths do
				expect(n <= maxRel).toBe(true)
			end
			expect(sim.Violations(alice)).toEqual({})
			flushedClean()
		end)

		it(`a run under a due ask takes what fits beside it, the rest in the next frame ({mode})`, function()
			local sim, alice, client, C, got, lengths, maxRel = askEdge(mode)
			local rel = client.Client.Rel
			for i = 1, 3 do
				C.Mid.Fire(mid(i))
			end
			if PACKS then
				expect(rel._PackMs).never.toBeNil()
			end
			client.Client.Phase.Ask = true
			Harness.StepUntil(sim, function()
				return #got == 3
			end, 120, "Mid's records")
			expect(got).toEqual({ "M1", "M2", "M3" })
			expect(#lengths >= 2).toBe(true)
			for _, n in lengths do
				expect(n <= maxRel).toBe(true)
			end
			expect(sim.Violations(alice)).toEqual({})
			flushedClean()
		end)
	end
end)

describe("the direct Fire's clock", function()
	it("a frame clock at 0 (no Heartbeat yet): the direct Fire refills the events mirror at Clock.Now()", function()
		local sim, alice, client, C, got = setup()
		sim.Server.B.On(function(_, v)
			table.insert(got, v)
		end)
		C.B.Fire(0)
		sim.Step(2)
		table.clear(got)
		-- The mirror has 5 events left and earns 9 in 0.15 seconds at 60 per second.
		-- The cap of 10 leaves room for 10 sends, as on Fanout's general path.
		local events = client.Client.Mirror.Events
		local now = client.Clock.Now()
		expect(now > 0.15).toBe(true)
		events.Rate, events.Cap, events.Tokens, events.Last = 60, 10, 5, now - 0.15
		Tab.CatchUp(client)
		client.FrameNow = 0
		for i = 1, 20 do
			C.B.Fire(i)
		end
		events.Rate, events.Cap, events.Tokens = 65535, 65535, 65535
		sim.Step(4)
		expect(#got).toBe(10)
		expect(sim.Violations(alice)).toEqual({})
		flushedClean()
	end)
end)
