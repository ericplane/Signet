--!nonstrict
-- Idle members share frozen counters until their first write.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Const = require(Signet.Core.Const)
local Stats = require(Signet.Features.Stats)
local Phase = require(Signet.Sched.Phase)
local Tab = require(Signet.Sched.Tab)
local ClientSession = require(Signet.Session.Client)
local Why = require(Signet.Debug.Why)
local Log = require(Signet.Features.Log)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Slot = Tab.Slots
local ANSWERS = Slot.COUNTS - 1 + table.find(Const.PhaseCounts, "Answers")
local MISSES = Slot.COUNTS - 1 + table.find(Const.PhaseCounts, "Misses")

afterEach(function()
	Log.Reset()
	TestHost.SetEcho(true)
end)

describe("samplers", function()
	it("are 1,024-sample f32 windows", function()
		local rt = Fakes.Runtime()
		for _, name in { "FlushMs", "DecodeMs", "GcKb" } do
			local ring = rt.Stats.Samples[name]
			expect(typeof(ring.Values)).toBe("buffer")
			expect(buffer.len(ring.Values)).toBe(1024 * 4)
			expect(ring.Count).toBe(0)
		end
	end)

	it("report nearest-rank percentiles of the last 1,024 samples", function()
		local rt = Fakes.Runtime()
		for value = 1, 3000 do
			Stats.Sample(rt, "FlushMs", value)
			Stats.Sample(rt, "DecodeMs", value / 4) -- quarters are exact in f32
		end
		for value = 1, 10 do
			Stats.Sample(rt, "GcKb", -value)
		end
		expect(rt.Stats.Samples.FlushMs.Count).toBe(1024)
		expect(rt.Stats.Samples.GcKb.Count).toBe(10)
		local frames = Stats.Snapshot(rt).Frames
		-- The window holds samples 1977 through 3000, so its k-th
		-- smallest value is 1976 + k.
		expect(frames.FlushP50).toBe(1976 + 512)
		expect(frames.FlushP95).toBe(1976 + math.ceil(0.95 * 1024))
		expect(frames.FlushP99).toBe(1976 + math.ceil(0.99 * 1024))
		expect(frames.DecodeP50).toBe((1976 + 512) / 4)
		expect(frames.DecodeP95).toBe((1976 + math.ceil(0.95 * 1024)) / 4)
		expect(frames.GcP99).toBe(-1)
	end)

	it("keep about seven significant digits", function()
		local rt = Fakes.Runtime()
		Stats.Sample(rt, "FlushMs", 0.1234567)
		local p50 = Stats.Snapshot(rt).Frames.FlushP50
		expect(math.abs(p50 - 0.1234567) < 1e-8).toBe(true)
		expect(Stats.Snapshot(rt).Frames.DecodeP50).toBe(0)
	end)
end)

describe("phase flush stats", function()
	it("are a client's: twelve counters, and Aim and Lo once its PHASE state has a sample", function()
		expect(Stats.Snapshot(Fakes.Runtime()).Phase).toBe(nil)
		local rt = Fakes.Runtime({ Realm = "Client" })
		local T = Tab.New(false)
		rt.Tab = T
		local zero = {}
		for _, name in { "Idle", "Wait", "Flush", "Late", "Probe", "Second", "Sparse", "Stale", "Slow" } do
			zero[name] = 0
		end
		zero.Asks, zero.Answers, zero.Misses = 0, 0, 0
		expect(Stats.Snapshot(rt).Phase).toEqual(zero)
		T[MISSES] = 3
		rt.Client = { Phase = Phase.New(T) }
		expect(Stats.Snapshot(rt).Phase.AimMs).toBe(nil)
		-- Even a sample from the distant past must still appear in the snapshot.
		T[Slot.SAMPLES], T[Slot.AIM], T[Slot.LO], T[Slot.ANSWERED] = 1, 0.00390625, 0.001953125, -math.huge
		local phase = Stats.Snapshot(rt).Phase
		expect({ phase.Misses, phase.AimMs, phase.LoMs }).toEqual({ 3, 3.90625, 1.953125 })
		-- Later misses must leave an earlier snapshot unchanged.
		T[MISSES] = 4
		expect(phase.Misses).toBe(3)
		-- New keys clear the phase state until the server's next PHASE. The totals
		-- survive, but Aim and Lo disappear.
		rt.Client.Phase, T[Slot.DT] = nil, false
		phase = Stats.Snapshot(rt).Phase
		expect(phase.Misses).toBe(4)
		expect(phase.AimMs).toBe(nil)
		expect(phase.LoMs).toBe(nil)
	end)

	it("count an answer only when it gives a sample, with all its misses (Session/Client OnPhase)", function()
		local rt = Fakes.Runtime({ Realm = "Client" })
		rt.Client, rt.Tab = { State = "Ready" }, Tab.New(false)
		-- The first PHASE starts the client's state without counting as an answer.
		ClientSession.OnPhase(rt, 0, 0, 0)
		local ph = rt.Client.Phase
		local function send(seq, at, asked, lead)
			ph[Slot.WROTE] = asked
			Phase.Sent(ph, seq, at, at + lead, false, false)
		end
		send(1, 100, true, 0.01)
		ClientSession.OnPhase(rt, 1, Phase.Stamp(100.01), 0)
		ClientSession.OnPhase(rt, 1, Phase.Stamp(100.01), 0) -- duplicate answer for the same frame
		expect({ ph[Slot.SAMPLES], ph[ANSWERS], ph[MISSES] }).toEqual({ 1, 1, 0 })
		-- Aim moves by only 4 frames, but all 9 late frames count as misses.
		for seq = 2, 12 do
			send(seq, 100 + seq / 60, seq == 12, 0.005)
		end
		ClientSession.OnPhase(rt, 12, Phase.Stamp(100 + 12 / 60 + 0.005), 9)
		expect({ ph[Slot.SAMPLES], ph[ANSWERS], ph[MISSES] }).toEqual({ 2, 2, 9 })
	end)
end)

describe("member stats", function()
	it("share frozen stand-ins until the member's first drop", function()
		local rt = Fakes.Runtime()
		local _, a = Fakes.Member(rt, { Path = "A" })
		local _, b = Fakes.Member(rt, { Path = "B" })
		expect(rawget(a.Stats, "Why")).toBeNil()
		expect(rawget(a.Stats, "_ByReason")).toBeNil()
		expect(a.Stats.WhyHead).toBe(0)
		expect(a.Stats.Dropped).toBe(b.Stats.Dropped)
		expect(table.isfrozen(a.Stats.Dropped)).toBe(true)
		expect(a.Stats.Why).toBe(b.Stats.Why)
		expect(#a.Stats.Why).toBe(0)
		for _, field in Const.DroppedFields do
			expect(a.Stats.Dropped[field]).toBe(0)
		end
		Stats.Drop(rt, a, Const.Drop.Rate, Fakes.Player(3))
		expect(a.Stats.Dropped).never.toBe(b.Stats.Dropped)
		expect(table.isfrozen(a.Stats.Dropped)).toBe(false)
		for _, field in Const.DroppedFields do
			expect(a.Stats.Dropped[field]).toBe(if field == "Rate" then 1 else 0)
			expect(b.Stats.Dropped[field]).toBe(0)
		end
		expect(#a.Stats.Why).toBe(1)
		expect(a.Stats.Why[1].UserId).toBe(3)
		expect(#b.Stats.Why).toBe(0)
		expect(a.Stats._ByReason.Rate).toBe(1)
		expect(b.Stats._ByReason.Rate).toBeNil()
		Stats.Drop(rt, a, Const.Drop.Guard)
		expect(a.Stats.Dropped.Guard).toBe(1)
		expect(#a.Stats.Why).toBe(2)
	end)

	it("give only call members their own Rpc map", function()
		local rt = Fakes.Runtime()
		local _, event = Fakes.Member(rt, { Path = "Hit" })
		local _, duplex = Fakes.Member(rt, { Path = "Move", Kind = "Duplex" })
		local _, call = Fakes.Member(rt, { Path = "Buy", Kind = "Call" })
		local _, ask = Fakes.Member(rt, { Path = "Ask", Kind = "CallClient" })
		expect(event.Stats.Rpc).toBe(duplex.Stats.Rpc)
		expect(table.isfrozen(event.Stats.Rpc)).toBe(true)
		expect(table.isfrozen(call.Stats.Rpc)).toBe(false)
		expect(table.isfrozen(ask.Stats.Rpc)).toBe(false)
		expect(call.Stats.Rpc).never.toBe(ask.Stats.Rpc)
		for _, field in Const.RpcFields do
			expect(event.Stats.Rpc[field]).toBe(0)
			expect(call.Stats.Rpc[field]).toBe(0)
		end
	end)

	it("snapshot the same shapes from stand-ins, as copies", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		local definition = Stats.Snapshot(rt).Definitions["Fake.Hit"]
		for _, field in Const.DroppedFields do
			expect(definition.Dropped[field]).toBe(0)
		end
		for _, field in Const.RpcFields do
			expect(definition.Rpc[field]).toBe(0)
		end
		definition.Dropped.Rate = 5
		definition.Rpc.Ok = 5
		expect(ms.Stats.Dropped.Rate).toBe(0)
		expect(ms.Stats.Rpc.Ok).toBe(0)
		expect(Stats.Snapshot(rt).Definitions["Fake.Hit"].Dropped.Rate).toBe(0)
	end)

	it("explain no drops from a stand-in ring and the last 32 from a full one", function()
		local rt = Fakes.Runtime({ Studio = true })
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		table.insert(ms.Listeners, {})
		expect(Why.Report(rt, "Fake.Hit")).toBe("Signet: Fake.Hit: no drops recorded")
		for _ = 1, 40 do
			Stats.Drop(rt, ms, Const.Drop.Guard)
		end
		expect(#ms.Stats.Why).toBe(32)
		local lines = string.split(Why.Report(rt, "Fake.Hit"), "\n")
		expect(lines[1]).toBe("Signet: Fake.Hit: the last 32 drops")
		expect(lines[2]).toContain("  Guard x32, last 0.0 s ago: a Guard returned false")
	end)
end)
