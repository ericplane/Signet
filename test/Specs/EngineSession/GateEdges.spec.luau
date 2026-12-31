--!nonstrict
-- Check rekey grace, malformed datagrams, admission refunds and decay of Low strikes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local describe, it, expect, jest, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest, JestGlobals.beforeEach

local Fakes = require(script.Parent.Fakes)
local F = Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local Gate = require(Signet.Gate.Gate)
local Violations = require(Signet.Gate.Violations)
local Server = require(Signet.Session.Server)
local Const = require(Signet.Core.Const)

local GATE = Const.Gate
local rt, player, session, ps, keyR, keyU

local function establish()
	session.State = "Est"
	keyR, keyU = Fakes.Key(), Fakes.Key()
	session.Keys = { C2S_R = keyR, C2S_U = keyU }
	session.RxR = F.Frame.NewRx(keyR, 1, 64)
	session.RxU = F.Frame.NewRx(keyU, 2, 64)
	session.TxR = F.Frame.NewTx(Fakes.Key(), 1)
	session.IdsC2S = { Identity = true }
	session.Generation = 1
end

beforeEach(function()
	Fakes.Reset()
	rt = Fakes.Runtime("Server")
	player = Fakes.Player(rt, 21)
	session = Server.Ensure(rt, player)
	ps = rt.PlayerStates[player]
	establish()
end)

describe("Gate: old-key frames during a rekey, and malformed datagrams", function()
	it("silently drops an old-key R frame whose seq looks like a replay on the new key during rekey grace", function()
		local oldKey = keyR
		local newKey = Fakes.Key()
		session.PrevRxR = F.Frame.NewRx(oldKey, 1, 64)
		session.PrevUntil = rt.Clock.Now() + 2
		session.RxR = F.Frame.NewRx(newKey, 1, 64)

		-- Accept sequence 5 under the new key so sequence 3 fails Frame.Check with
		-- Replay.
		expect(Gate.OnR(rt, player, Fakes.Seal(newKey, 5, "ok"))).toBe(GATE.Accept)
		-- During grace, a valid frame at sequence 3 under the previous key must drop
		-- silently.
		local oldFrame = Fakes.Seal(oldKey, 3, "old")
		expect(Gate.OnR(rt, player, oldFrame)).toBe(GATE.Silent)
		expect(ps.Strikes.Replay).toBeNil()
		expect(rt.Stats.Security.RehandshakeDropped).toBe(1)

		-- PrevRxR must reject a second copy of the same reliable frame and count a
		-- Replay strike.
		expect(Gate.OnR(rt, player, oldFrame)).toBe(GATE.Strike)
		expect(ps.Strikes.Replay).toBe(1)

		-- Grace cannot excuse a frame at sequence 3 with the wrong key.
		expect(Gate.OnR(rt, player, Fakes.Seal(Fakes.Key(), 3, "bad"))).toBe(GATE.Strike)
		expect(ps.Strikes.Replay).toBe(2)
	end)

	it("silently drops an old-key U datagram during rekey grace and strikes bad-key U datagrams", function()
		local oldU = keyU
		local newU = Fakes.Key()
		session.PrevRxU = F.Frame.NewRx(oldU, 2, 64)
		session.PrevUntil = rt.Clock.Now() + 2
		session.RxU = F.Frame.NewRx(newU, 2, 64)

		expect(Gate.OnU(rt, player, Fakes.Seal(oldU, 4, "old"))).toBe(GATE.Silent)
		expect(ps.Strikes.Mac).toBeNil()
		expect(rt.Stats.Security.RehandshakeDropped).toBe(1)

		-- Decoy.PreviousKey rejects the wrong key, so a forged U frame still earns a
		-- Mac strike during grace.
		expect(Gate.OnU(rt, player, Fakes.Seal(Fakes.Key(), 5, "bad"))).toBe(GATE.Strike)
		expect(ps.Strikes.Mac).toBe(1)

		-- A repeated or very late datagram under the previous key still belongs to this
		-- client.
		expect(Gate.OnU(rt, player, Fakes.Seal(oldU, 4, "old"))).toBe(GATE.Silent)
		session.PrevRxU.Highest = 100
		expect(Gate.OnU(rt, player, Fakes.Seal(oldU, 5, "old"))).toBe(GATE.Silent)
		expect(ps.Strikes.Mac).toBe(1)
	end)

	it("strikes Shape and Short on malformed Gate.OnU inputs", function()
		expect(Gate.OnU(rt, player, "not-a-buffer")).toBe(GATE.Strike)
		expect(ps.Strikes.Shape).toBe(1)

		local badRefs = {}
		for i = 1, 65 do
			badRefs[i] = nil
		end
		expect(Gate.OnU(rt, player, Fakes.Seal(keyU, 1, "x"), table.unpack(badRefs, 1, 65))).toBe(GATE.Strike)
		expect(ps.Strikes.Shape).toBe(2)

		-- A string cannot stand in for an Instance ref on U.
		expect(Gate.OnU(rt, player, Fakes.Seal(keyU, 2, "x"), "bad-ref")).toBe(GATE.Strike)
		expect(ps.Strikes.Shape).toBe(3)

		-- A U frame shorter than 6 bytes counts as Short.
		expect(Gate.OnU(rt, player, buffer.create(2))).toBe(GATE.Strike)
		expect(ps.Strikes.Short).toBe(1)
		expect(rt.Stats.Security["GateDrops.U"]).toBe(4)
	end)

	it("refunds Frames, Bytes and Heap when admitCredit fails on an empty Events bucket", function()
		-- Force the credit path with a small RFrames credit and an empty Events bucket.
		Buckets(ps).RFrames.Tokens = 0
		Buckets(ps).RFrames.Credit = 5
		Buckets(ps).RFrames.CreditUntil = rt.Clock.Now() + 10
		Buckets(ps).Events.Tokens = 0
		Buckets(ps).Events.Credit = 0

		local beforeBytes = Buckets(ps).RBytes.Tokens
		local beforeHeap = Buckets(ps).Heap.Tokens
		local ok = Gate.AdmitR(rt, ps, session, 128, rt.Clock.Now(), 0)
		expect(ok).toBe(false)
		expect(Buckets(ps).RBytes.Tokens).toBe(beforeBytes)
		expect(Buckets(ps).Heap.Tokens).toBe(beforeHeap)
	end)

	it("gives a gap's frame and byte credit back when the bytes or the heap run out", function()
		local now = rt.Clock.Now()
		local function credit(bucket, amount)
			bucket.Tokens, bucket.Credit, bucket.CreditUntil = 0, amount, now + 10
		end
		local function has(bucket)
			return bucket.Tokens + bucket.Credit
		end
		session.AmpMax = 1
		for _, short in { "RBytes", "Heap" } do
			credit(Buckets(ps).RFrames, 5)
			credit(Buckets(ps).RBytes, 1000)
			credit(Buckets(ps).Heap, 1000)
			credit(Buckets(ps)[short], 127)
			expect(Gate.AdmitR(rt, ps, session, 128, now, 0)).toBe(false)
			expect({ has(Buckets(ps).RFrames), has(Buckets(ps).RBytes), has(Buckets(ps).Heap) }).toEqual({
				5,
				if short == "RBytes" then 127 else 1000,
				if short == "Heap" then 127 else 1000,
			})
			credit(Buckets(ps)[short], 128)
			expect(Gate.AdmitR(rt, ps, session, 128, now, 0)).toBe(true)
			expect(has(Buckets(ps).RFrames)).toBe(4)
		end
	end)
end)

describe("Violations idle decay LowAt reset", function()
	it("resets LowAt while ScoreLow is 0 so the next Low strike takes a full 10 s to decay", function()
		-- Wait 5 seconds before the first Low strike, halfway through the 10-second
		-- decay interval.
		Fakes.Advance(rt, 5)
		Violations.Strike(rt, player, "Oversize")
		expect(Violations.Score(rt, player)).toBe(1)

		-- At 11 seconds since joining, only 6 seconds have passed since the strike
		-- reset LowAt. The strike must still count.
		Fakes.Advance(rt, 6)
		expect(Violations.Score(rt, player)).toBe(1)
	end)
end)
