--!nonstrict
-- These checks read single-record broadcast headers and compact RPC
-- framing from the wire.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Const = Harness.Const

local arena = Instance.new("Folder")
arena.Name = "IntegrationLeanWireArena"
arena.Parent = workspace
local part = Instance.new("Part")
part.Parent = arena

local Bundle = Net.Define("LeanWire", {
	Snap = Net.ToClient(t.Array(t.U8, 64), { Broadcast = "Always" }),
	Placed = Net.ToClient(t.Instance.BasePart, { Broadcast = "Always" }),
	Echo = Net.Call(t.U32, t.U32),
	Late = Net.Call(t.U8, t.U8, { Timeout = 10 }),
	Boom = Net.Call(t.U8, t.U8),
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 2 }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- In Integrity the prefix includes the B lane's epoch byte. Signed frames also carry
-- seq8 before the payload and a tag after it. Server frames are signed only with
-- ServerToClient set to "Signed".
local function payload(sim, frame: buffer, prefix: number, s2c: boolean?): buffer
	local profile = Harness.Server(sim).Profile
	if profile.Mode == Const.Mode.Off then
		return frame
	end
	local plain = s2c and profile.PlainS2C
	local off = if plain then prefix else prefix + 1
	local len = buffer.len(frame) - off - (if plain then 0 else profile.TagBytes)
	local out = buffer.create(len)
	buffer.copy(out, 0, frame, off, len)
	return out
end

local function varint(b: buffer, c: number): (number, number)
	local n, scale = 0, 1
	while true do
		local byte = buffer.readu8(b, c)
		c += 1
		n += (byte % 128) * scale
		if byte < 128 then
			return n, c
		end
		scale *= 128
	end
end

describe("single-record B frames", function()
	for _, case in { { "Hybrid", "Signed" }, { "Poly1305", "Signed" }, { "Hybrid", "Unsigned" } } do
		local mac, s2c = case[1], case[2]
		it(
			`a lone FireAll drops its lenRefs and flags the epoch byte; two records keep them (Mac {mac}, {s2c})`,
			function()
				local sim = track.Loopback(
					Bundle,
					{ Mode = "Integrity", Config = { Profile = { Mac = mac, ServerToClient = s2c } } }
				)
				local alice = sim.Players[1]
				local frames = Harness.CaptureS2C(sim, alice, "B")
				local got = {}
				sim.As(alice).Snap.On(function(v)
					table.insert(got, #v)
				end)
				sim.Server.Snap.FireAll({ 1, 2, 3 })
				sim.Step(2)
				expect(got).toEqual({ 3 })
				local single = frames[#frames]
				expect(buffer.readu8(single, 0) >= Const.Wire.SingleRecord).toBe(true)
				local body = payload(sim, single, 1, true)
				local _, c = varint(body, 0)
				-- The count of three and values 1, 2 and 3 follow the id directly
				-- without lenRefs.
				expect(buffer.len(body) - c).toBe(4)
				local before = #frames
				sim.Server.Snap.FireAll({ 1 })
				sim.Server.Snap.FireAll({ 2, 2 })
				sim.Step(2)
				expect(got).toEqual({ 3, 1, 2 })
				expect(#frames).toBe(before + 1)
				expect(buffer.readu8(frames[#frames], 0) < Const.Wire.SingleRecord).toBe(true)
				expect(#sim.Violations(alice)).toBe(0)
			end
		)
	end
	for _, mac in { "Hybrid", "Poly1305" } do
		it(`flipping the single-record bit fails the frame's MAC (Mac {mac})`, function()
			local sim = track.Loopback(
				Bundle,
				{ Mode = "Integrity", Config = { Profile = { Mac = mac, ServerToClient = "Signed" } } }
			)
			local alice = sim.Players[1]
			local got = 0
			sim.As(alice).Snap.On(function()
				got += 1
			end)
			Harness.MockNet.InjectCorrupt(sim._MockNet, alice, "B", function(frame)
				buffer.writeu8(frame, 0, bit32.bxor(buffer.readu8(frame, 0), Const.Wire.SingleRecord))
			end)
			local security = Harness.Client(sim, alice).Stats.Security
			local failures = security["MacFailures.B"] or 0
			sim.Server.Snap.FireAll({ 9 })
			sim.Step(2)
			expect(got).toBe(0)
			expect(security["MacFailures.B"]).toBe(failures + 1)
		end)
	end

	it("an Instance ref rides a single-record frame (the record owns the frame's refs)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local frames = Harness.CaptureS2C(sim, alice, "B")
		local seen
		sim.As(alice).Placed.On(function(p)
			seen = p
		end)
		sim.Server.Placed.FireAll(part)
		sim.Step(2)
		expect(seen).toBe(part)
		expect(buffer.readu8(frames[#frames], 0) >= Const.Wire.SingleRecord).toBe(true)
	end)
end)

for _, mode in Harness.Modes do
	describe(`lean RPC framing in Mode {mode}`, function()
		it("a request carries a one-byte corr; RPC_RES answers [00 03][corr][lenRefs][ret]", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			sim.Server.Echo.Handle(function(_, v)
				return v + 1
			end)
			local up = Harness.CaptureC2S(sim, alice, "R")
			local down = Harness.CaptureS2C(sim, alice, "R")
			expect(sim.Await(function()
				return sim.As(alice).Echo.Invoke(0x01020304)
			end)).toBe(0x01020305)
			local request = payload(sim, up[#up], 0)
			local _, c = varint(request, 0)
			local corr, after = varint(request, c)
			expect(after - c).toBe(1)
			expect(buffer.len(request) - after).toBe(4)
			local reply = payload(sim, down[#down], 0, true)
			expect(buffer.readu8(reply, 0)).toBe(0)
			expect(buffer.readu8(reply, 1)).toBe(Const.Ctrl.RpcRes)
			expect(buffer.readu8(reply, 2)).toBe(corr)
			expect(buffer.readu8(reply, 3)).toBe(4 * 2) -- lenRefs for four bytes and no refs
			expect(buffer.readu32(reply, 4)).toBe(0x01020305)
			expect(buffer.len(reply)).toBe(8)
		end)

		it("a failed call is answered with RPC_ERR, a CallClient's too", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			sim.Server.Boom.Handle(function()
				error("kaboom", 0)
			end)
			local down = Harness.CaptureS2C(sim, alice, "R")
			local result = sim.Await(function()
				return sim.As(alice).Boom.Try(1)
			end)
			expect(result.Ok).toBe(false)
			expect(result.Error).toBe("HandlerError")
			local reply = payload(sim, down[#down], 0, true)
			expect(buffer.readu8(reply, 1)).toBe(Const.Ctrl.RpcErr)
			expect(buffer.readu8(reply, 3)).toBe(Const.Rpc.Error)
			-- A client handler error uses the same reply format.
			sim.As(alice).Ask.Handle(function()
				error("client says no", 0)
			end)
			local asked = sim.Await(function()
				return sim.Server.Ask.Try(alice, 1)
			end)
			expect(asked.Error).toBe("HandlerError")
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("a timed-out call's id is held: its late reply settles nothing and a new call gets its own id", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local parked = {}
			sim.Server.Late.Handle(function(_, v)
				table.insert(parked, coroutine.running())
				coroutine.yield()
				return v
			end)
			local client = sim.As(alice)
			local cs = Harness.Client(sim, alice).Client
			local first, second
			sim.Spawn(function()
				first = client.Late.Try(1, { Timeout = 0.2 })
			end)
			sim.Step(1)
			local firstCorr = next(cs.RpcOut)
			expect(firstCorr).toBe(1)
			Harness.StepUntil(sim, function()
				return first ~= nil
			end, 120, "the short timeout")
			expect(first).toEqual({ Ok = false, Error = "Timeout" })
			sim.Spawn(function()
				second = client.Late.Try(2)
			end)
			sim.Step(1)
			local secondCorr = next(cs.RpcOut)
			expect(secondCorr).never.toBe(firstCorr)
			local security = Harness.Client(sim, alice).Stats.Security
			local rejected = security.RpcRejected
			coroutine.resume(parked[1])
			sim.Step(2)
			expect(security.RpcRejected).toBe(rejected + 1)
			expect(second).toBeNil()
			coroutine.resume(parked[2])
			Harness.StepUntil(sim, function()
				return second ~= nil
			end, 60, "the second reply")
			expect(second).toEqual({ Ok = true, Value = 2 })
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end)
end

-- A stalled peer can read a request after the caller's deadline has passed.
local Stalled = Net.Define("LeanWireStalled", {
	Quick = Net.Call(t.U8, t.U8, { Timeout = 1, RateLimit = { PerSecond = 600, Burst = 600 } }),
	Other = Net.Call(t.U8, t.U8),
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 1 }),
	Big = Net.CallClient(t.U8, t.U16),
})

describe("correlation ids under a stalled callee", function()
	it("a server that stalls past every timeout cannot answer a newer call with an old reply", function()
		local sim = track.Loopback(Stalled, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.Quick.Handle(function(_, v)
			return v
		end)
		sim.Server.Other.Handle(function()
			return 200
		end)
		local client = sim.As(alice)
		local cs = Harness.Client(sim, alice).Client
		-- A server stall or breakpoint leaves requests waiting. They run with fresh
		-- deadlines when the server resumes.
		sim.Stall(60 * 20)
		for _ = 1, 127 do
			local token = Net.CancelToken()
			sim.Spawn(function()
				client.Quick.Try(7, { Cancel = token })
			end)
			-- Put the request in flight before cancelling.
			Harness.Frames(sim, 2)
			token:Cancel()
		end
		sim.Step(60 * 13) -- past send time plus twice Timeout and 10 seconds
		local result
		sim.Spawn(function()
			result = client.Other.Try(5)
		end)
		sim.Step(1)
		-- Every one-byte id is still held, forcing a two-byte id.
		expect(next(cs.RpcOut) > 127).toBe(true)
		Harness.StepUntil(sim, function()
			return result ~= nil
		end, 60 * 30, "the reply after the stall")
		expect(result).toEqual({ Ok = true, Value = 200 })
		expect(#cs._Free).toBe(127)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("a client whose link stalls past every timeout is never struck for its late replies", function()
		local sim = track.Loopback(Stalled, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.As(alice).Ask.Handle(function(v)
			return v
		end)
		sim.As(alice).Big.Handle(function()
			return 0xBEEF
		end)
		sim.Step(2)
		Harness.MockNet.SetConditions(sim._MockNet, { Latency = 20 })
		for _ = 1, 127 do
			local token = Net.CancelToken()
			sim.Spawn(function()
				sim.Server.Ask.Try(alice, 7, { Cancel = token })
			end)
			-- Put the request in flight before cancelling.
			Harness.Frames(sim, 2)
			token:Cancel()
		end
		sim.Step(2)
		Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0 })
		sim.Step(60 * 13)
		local result
		sim.Spawn(function()
			result = sim.Server.Big.Try(alice, 1)
		end)
		Harness.StepUntil(sim, function()
			return result ~= nil
		end, 60 * 30, "Big's reply")
		expect(result).toEqual({ Ok = true, Value = 0xBEEF })
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)
