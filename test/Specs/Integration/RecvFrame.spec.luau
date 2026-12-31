--!nonstrict
-- The gate charges costly handlers to the sender, including handlers that yield.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Gate = require(Signet.Gate.Gate)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local MockNet = Harness.MockNet
local Runtime = Harness.Internal.Runtime
local GATE = Harness.Const.Gate
local t = Net.T

local Bundle = Net.Define("IntegrationRecvFrame", {
	Ping = Net.ToServer(t.U8),
	Burn = Net.ToServer(t.U16), -- 0.1 ms of CPU per unit
	YieldBurn = Net.ToServer(t.U16), -- as Burn, then a 0.05 s wait and 0.05 s more CPU
	ErrBurn = Net.ToServer(t.U16),
	Slow = Net.ToServer(t.U8, { RateLimit = { PerSecond = 5, Burst = 5 } }),
	Fly = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
	Own = Net.ToServer(t.U16, { HandlerCpu = { PerSecond = 0.001, Burst = 0.004 } }),
	Stamp = Net.ToServer(t.Timestamp),
	FlyStamp = Net.ToServer(t.Timestamp, { Delivery = "Unreliable" }),
})
local record = Harness.Internal.BundleRecord(Bundle)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function writeVar(b: buffer, c: number, v: number): number
	while v >= 128 do
		buffer.writeu8(b, c, v % 128 + 128)
		v //= 128
		c += 1
	end
	buffer.writeu8(b, c, v)
	return c + 1
end

-- Forge encodes the client's salted ID and event body with validation disabled.
local function encodeRec(sim, player, path, ...): string
	local client = Harness.Client(sim, player)
	local member = record.ByPath[path]
	local body, len = Forge.Encode(Net, member.Schema, false, "C2S", ...)
	local id = Ids.Encode(client.Client.IdsC2S, Runtime.Member(client, member).GlobalC2S)
	local out = buffer.create(len + 5)
	local c = writeVar(out, 0, id)
	buffer.copy(out, c, body, 0, len)
	return buffer.readstring(out, 0, c + len)
end

-- Seal the next R or U frame with the client's keys so the payload reaches the gate as
-- client traffic.
local function sealAs(sim, player, payload: string, lane: string?): buffer
	local client = Harness.Client(sim, player)
	local cs = client.Client
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	local dgram = lane == "U"
	local b = buffer.fromstring(payload)
	return Frame.Seal(client.Crypto, if dgram then cs.TxU else cs.TxR, profile, dgram, 0, 0, b, 0, buffer.len(b))
end

-- Fill the buckets before the test and use a virtual server CPU clock to control
-- handler charges.
local function world(shieldCpu: number)
	-- A simulation needs an explicit handler budget to match the live server.
	local options = { Players = 2, Seed = 5, Config = { Server = { ShieldCpu = shieldCpu } } }
	local sim = track.Loopback(Bundle, Harness.WithHandlerCpu(options))
	local srt = Harness.Server(sim)
	local net = sim._MockNet
	local w = { Sim = sim, Rt = srt, Net = net, Log = {}, Cpu = 0, Stamps = {} }
	local function note(name, p, v)
		table.insert(w.Log, `{name} {p.Name} {v}`)
	end
	local S = sim.Server
	S.Ping.On(function(p, v)
		note("Ping", p, v)
	end)
	S.Burn.On(function(p, v)
		w.Cpu += v * 1e-4
		note("Burn", p, v)
	end)
	S.YieldBurn.On(function(p, v)
		w.Cpu += v * 1e-4
		note("YieldBurn", p, v)
		srt.Scheduler.Wait(0.05)
		w.Cpu += 0.05
		note("YieldBurn after", p, v)
	end)
	S.ErrBurn.On(function(p, v)
		w.Cpu += v * 1e-4
		note("ErrBurn", p, v)
		error(`boom {v}`)
	end)
	S.Slow.On(function(p, v)
		note("Slow", p, v)
	end)
	S.Fly.On(function(p, v)
		note("Fly", p, v)
	end)
	S.Own.On(function(p, v)
		w.Cpu += v * 1e-4
		note("Own", p, v)
	end)
	S.Stamp.On(function(_, v)
		table.insert(w.Stamps, v)
	end)
	S.FlyStamp.On(function(_, v)
		table.insert(w.Stamps, v)
	end)
	while MockNet.Now(net) < 2 - 1e-9 do
		sim.Step(1)
	end
	srt.Clock.Cpu = function()
		return w.Cpu
	end
	for _, player in sim.Players do
		local ps = srt.PlayerStates[player]
		for _, b in
			{
				Buckets(ps).RFrames,
				Buckets(ps).RBytes,
				Buckets(ps).UFrames,
				Buckets(ps).UBytes,
				Buckets(ps).Heap,
				Buckets(ps).Events,
				Buckets(ps).Cpu,
			}
		do
			b.Tokens, b.Last, b.Credit, b.CreditUntil = b.Cap, 2, 0, 0
		end
		ps.LastRAt = 0
	end
	srt.Gate.Shield.Used = 0
	function w.Rec(player, path, ...): string
		return encodeRec(sim, player, path, ...)
	end
	function w.Seal(player, payload: string, lane: string?): buffer
		return sealAs(sim, player, payload, lane)
	end
	function w.OnR(player, payload: string): number
		return Gate.OnR(srt, player, w.Seal(player, payload))
	end
	function w.OnU(player, payload: string): number
		return Gate.OnU(srt, player, w.Seal(player, payload, "U"))
	end
	function w.Ps(player)
		return srt.PlayerStates[player]
	end
	function w.Count(key: string): number
		return srt.Stats.Security[key] or 0
	end
	function w.Errors(): { string }
		local list = {}
		for _, e in MockNet.TakeErrors(net) do
			table.insert(list, string.match(e, "boom %d+") or e)
		end
		return list
	end
	return w
end

local function has(list: { string }, entry: string): boolean
	return table.find(list, entry) ~= nil
end

local function kinds(sim, player): { string }
	local out = {}
	for _, v in sim.Violations(player) do
		table.insert(out, `{v.Kind}:{v.Severity}`)
	end
	return out
end

describe("handler CPU on the lean receive", function()
	it("charges a slow handler to its sender; past the budget its frames wait, its datagrams shed", function()
		local w = world(1)
		local alice = w.Sim.Players[1]
		local ps = w.Ps(alice)
		expect(w.OnR(alice, w.Rec(alice, "Burn", 200) .. w.Rec(alice, "Ping", 2))).toBe(GATE.Accept)
		expect(Buckets(ps).Cpu.Tokens).toBeCloseTo(0.03, 9)
		expect(w.OnR(alice, w.Rec(alice, "Burn", 400))).toBe(GATE.Accept)
		-- Shield.Debt caps a calm player's first debt at 0.5 seconds of refill.
		expect(Buckets(ps).Cpu.Tokens).toBeCloseTo(-0.001, 9)
		expect(ps.CpuUntil).toBeCloseTo(2.5, 9)
		expect(w.Count("Signals.HandlerCpu")).toBe(1)
		expect(kinds(w.Sim, alice)).toEqual({ "HandlerCpu:Info" })
		expect(w.OnR(alice, w.Rec(alice, "Ping", 3))).toBe(GATE.Deferred)
		expect(ps.Inbound.Count).toBe(1)
		expect(w.OnU(alice, w.Rec(alice, "Fly", 7))).toBe(GATE.Silent)
		expect(w.Count("GateDrops.U")).toBe(1)
		expect(w.Count("Shield.Shed")).toBe(0)
		expect(has(w.Log, "Ping Player1 3")).toBe(false)
		w.Sim.Step(40)
		expect(has(w.Log, "Ping Player1 3")).toBe(true)
		expect(has(w.Log, "Fly Player1 7")).toBe(false)
		expect(ps.Inbound.Count).toBe(0)
		expect(table.concat(w.Log, ",")).toBe("Burn Player1 200,Ping Player1 2,Burn Player1 400,Ping Player1 3")
	end)

	it("charges a yielding handler until its first yield and not after", function()
		local w = world(1)
		local alice = w.Sim.Players[1]
		local ps = w.Ps(alice)
		expect(w.OnR(alice, w.Rec(alice, "YieldBurn", 100) .. w.Rec(alice, "Ping", 1))).toBe(GATE.Accept)
		expect(Buckets(ps).Cpu.Tokens).toBeCloseTo(0.04, 9)
		expect(ps.SuspendedListeners).toBe(1)
		expect(table.concat(w.Log, ",")).toBe("YieldBurn Player1 100,Ping Player1 1")
		w.Sim.Step(6)
		expect(has(w.Log, "YieldBurn after Player1 100")).toBe(true)
		expect(ps.SuspendedListeners).toBe(0)
		expect(Buckets(ps).Cpu.Tokens).toBeCloseTo(0.04, 9)
		expect(w.OnR(alice, w.Rec(alice, "Ping", 2))).toBe(GATE.Accept)
		-- Since the 2-second mark only 0.1 seconds of refill applies.
		expect(Buckets(ps).Cpu.Tokens).toBeCloseTo(0.04 + 0.1 * 0.002, 9)
		expect(w.Count("Signals.HandlerCpu")).toBe(0)
	end)

	it("charges erroring handlers, reports each error, delivers the rest of the frame and later ones", function()
		local w = world(1)
		local alice = w.Sim.Players[1]
		local ps = w.Ps(alice)
		expect(w.OnR(alice, w.Rec(alice, "Ping", 1))).toBe(GATE.Accept)
		local frame = w.Rec(alice, "ErrBurn", 150) .. w.Rec(alice, "ErrBurn", 160) .. w.Rec(alice, "Ping", 2)
		expect(w.OnR(alice, frame)).toBe(GATE.Accept)
		expect(Buckets(ps).Cpu.Tokens).toBeCloseTo(0.05 - 0.031, 9)
		expect(w.Errors()).toEqual({ "boom 150", "boom 160" })
		expect(w.OnR(alice, w.Rec(alice, "Ping", 3))).toBe(GATE.Accept)
		expect(table.concat(w.Log, ",")).toBe(
			"Ping Player1 1,ErrBurn Player1 150,ErrBurn Player1 160,Ping Player1 2,Ping Player1 3"
		)
		expect(w.Errors()).toEqual({})
		expect(kinds(w.Sim, alice)).toEqual({})
	end)

	it("charges a member's own HandlerCpu to that budget, not the sender's", function()
		local w = world(1)
		local bob = w.Sim.Players[2]
		local ps = w.Ps(bob)
		expect(w.OnR(bob, w.Rec(bob, "Own", 30))).toBe(GATE.Accept)
		expect(w.OnR(bob, w.Rec(bob, "Own", 20))).toBe(GATE.Accept)
		expect(Buckets(ps).Cpu.Tokens).toBeCloseTo(0.05, 9)
		local own = nil
		for _, b in ps.CpuMember do
			own = b
		end
		-- The 0.004 balance minus 0.005 would exceed the debt cap of 0.5 seconds of
		-- refill.
		expect(own.Tokens).toBeCloseTo(-0.0005, 9)
		expect(ps.CpuUntil).toBeCloseTo(2.5, 9)
		expect(w.Count("Signals.HandlerCpu")).toBe(1)
		expect(w.OnR(bob, w.Rec(bob, "Ping", 1))).toBe(GATE.Deferred)
	end)
end)

describe("the shield on the lean receive", function()
	it("past ShieldCpu in a Heartbeat every R frame waits and datagrams are shed, then all are served", function()
		local w = world(0.03)
		local alice, bob = w.Sim.Players[1], w.Sim.Players[2]
		expect(w.OnR(bob, w.Rec(bob, "Burn", 350))).toBe(GATE.Accept)
		expect(w.Rt.Gate.Shield.Used).toBeCloseTo(0.035, 9)
		expect(w.OnR(bob, w.Rec(bob, "Ping", 1))).toBe(GATE.Deferred)
		expect(w.OnU(bob, w.Rec(bob, "Fly", 2))).toBe(GATE.Silent)
		expect(w.OnR(alice, w.Rec(alice, "Ping", 3))).toBe(GATE.Deferred)
		expect(w.Count("Shield.Deferred")).toBe(2)
		expect(w.Count("Shield.Shed")).toBe(1)
		expect(w.Count("GateDrops.U")).toBe(1)
		w.Sim.Step(2)
		expect(table.concat(w.Log, ",")).toBe("Burn Player2 350,Ping Player2 1,Ping Player1 3")
		expect(kinds(w.Sim, bob)).toEqual({})
		expect(kinds(w.Sim, alice)).toEqual({})
	end)
end)

describe("hostile frames on the lean receive", function()
	it("a sequence gap is an Info SeqGap; the frame is delivered", function()
		local w = world(1)
		local alice = w.Sim.Players[1]
		w.Seal(alice, w.Rec(alice, "Ping", 99))
		expect(w.OnR(alice, w.Rec(alice, "Ping", 1))).toBe(GATE.Accept)
		expect(w.Count("Signals.SeqGap")).toBe(1)
		expect(kinds(w.Sim, alice)).toEqual({ "SeqGap:Info" })
		expect(table.concat(w.Log, ",")).toBe("Ping Player1 1")
	end)

	it("a rate refusal mid-frame delivers the admitted records in order and drops the rest as Rate", function()
		local w = world(1)
		local alice = w.Sim.Players[1]
		local slows = {}
		for i = 1, 14 do
			table.insert(slows, w.Rec(alice, "Slow", i))
		end
		expect(w.OnR(alice, table.concat(slows) .. w.Rec(alice, "Ping", 1))).toBe(GATE.Accept)
		local expected = {}
		-- Burst allows 5 and Caps.PerEventJitterSeconds adds 1 second at the same rate.
		for i = 1, 10 do
			table.insert(expected, `Slow Player1 {i}`)
		end
		table.insert(expected, "Ping Player1 1")
		expect(table.concat(w.Log, ",")).toBe(table.concat(expected, ","))
		expect(w.Rt.Stats.Members["IntegrationRecvFrame.Slow"].Dropped.Rate).toBe(4)
		expect(w.Count("Signals.RateBypass")).toBe(1)
	end)

	it("a truncated record fails its whole frame: high Malformed, nothing dispatched, nothing charged", function()
		local w = world(1)
		local alice = w.Sim.Players[1]
		local ps = w.Ps(alice)
		local burn = w.Rec(alice, "Burn", 300)
		expect(w.OnR(alice, w.Rec(alice, "Ping", 1) .. string.sub(burn, 1, #burn - 1))).toBe(GATE.Strike)
		expect(kinds(w.Sim, alice)).toEqual({ "Malformed:High" })
		expect(w.Count("DecodeFailures.Structural")).toBe(1)
		expect(w.Log).toEqual({})
		expect(Buckets(ps).Cpu.Tokens).toBeCloseTo(0.05, 9)
		expect(w.OnR(alice, w.Rec(alice, "Ping", 2))).toBe(GATE.Accept)
		expect(table.concat(w.Log, ",")).toBe("Ping Player1 2")
	end)

	it("a bad MAC is a high Mac strike before any decode; the next frame opens", function()
		local w = world(1)
		local alice = w.Sim.Players[1]
		local bad = w.Seal(alice, w.Rec(alice, "Ping", 1))
		local last = buffer.len(bad) - 1
		buffer.writeu8(bad, last, bit32.bxor(buffer.readu8(bad, last), 1))
		expect(Gate.OnR(w.Rt, alice, bad)).toBe(GATE.Strike)
		expect(w.Count("MacFailures.R")).toBe(1)
		expect(kinds(w.Sim, alice)).toEqual({ "Mac:High" })
		expect(w.OnR(alice, w.Rec(alice, "Ping", 2))).toBe(GATE.Accept)
		expect(table.concat(w.Log, ",")).toBe("Ping Player1 2")
	end)
end)

-- Check the gate's context and reader state in a real decoder.
describe("Gate's own reset on the lean receive", function()
	it("clamps a client's old timestamp to Server.MaxRewind, and the clamp follows Net.Configure (R and U)", function()
		local w = world(1)
		local alice = w.Sim.Players[1]
		local arrival = w.Rt.ServerTimeNow
		expect(w.OnR(alice, w.Rec(alice, "Stamp", arrival - 5) .. w.Rec(alice, "Stamp", arrival - 0.5))).toBe(
			GATE.Accept
		)
		w.Sim.ServerNet.Configure({ Server = { MaxRewind = 3 } })
		expect(w.OnR(alice, w.Rec(alice, "Stamp", arrival - 5))).toBe(GATE.Accept)
		w.Sim.ServerNet.Configure({ Server = { MaxRewind = 2 } })
		expect(w.OnU(alice, w.Rec(alice, "FlyStamp", arrival - 5))).toBe(GATE.Accept)
		expect(w.Rt.ServerTimeNow).toBe(arrival)
		expect(#w.Stamps).toBe(4)
		expect(w.Stamps[1]).toBe(arrival - 1)
		expect(w.Stamps[2]).toBeCloseTo(arrival - 0.5, 3)
		expect(w.Stamps[3]).toBe(arrival - 3)
		expect(w.Stamps[4]).toBe(arrival - 2)
	end)

	it("a first record after the Welcome that is not CONFIRM: high NoConfirm, silent while Lossy", function()
		local sim = track.Loopback(Bundle, Harness.WithHandlerCpu({ Players = 0, Manual = true }))
		local srt = Harness.Server(sim)
		local got = {}
		sim.Server.Ping.On(function(_, v)
			table.insert(got, v)
		end)
		local alice = sim.AddPlayer()
		Harness.StepUntil(sim, function()
			local s = Harness.Session(sim, alice)
			return s ~= nil and s.State == "Await"
		end, 600, "the Welcome is sent")
		-- Holding back the client's R frames also holds CONFIRM, so the server stays in
		-- Await.
		local transport = Harness.Client(sim, alice).Transport
		local fire = transport.FireServer
		transport.FireServer = function(lane, ...)
			if lane ~= "R" then
				return fire(lane, ...)
			end
		end
		Harness.StepUntil(sim, function()
			return Harness.Client(sim, alice).Client.TxR ~= nil
		end, 600, "the client has its keys")
		local session = Harness.Session(sim, alice)
		local ps = Harness.PlayerState(sim, alice)
		expect(session.State).toBe("Await")
		expect(Gate.OnR(srt, alice, sealAs(sim, alice, encodeRec(sim, alice, "Ping", 1)))).toBe(GATE.Strike)
		expect(ps.Strikes.NoConfirm).toBe(1)
		session.Lossy = true
		expect(Gate.OnR(srt, alice, sealAs(sim, alice, encodeRec(sim, alice, "Ping", 2)))).toBe(GATE.Silent)
		expect(ps.Strikes.NoConfirm).toBe(1)
		expect(session.State).toBe("Await")
		Harness.Frames(sim, 2)
		expect(got).toEqual({})
		expect(kinds(sim, alice)).toEqual({ "SeqGap:Info", "NoConfirm:High" })
	end)
end)
