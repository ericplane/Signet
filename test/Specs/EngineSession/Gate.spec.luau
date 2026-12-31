--!nonstrict
-- Check gate order, backlog overflow and which frames the gate accepts during a rekey.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local describe, it, expect, jest, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest, JestGlobals.beforeEach

local Fakes = require(script.Parent.Fakes)
local F = Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local Gate = require(Signet.Gate.Gate)
local Backlog = require(Signet.Gate.Backlog)
local Bucket = require(Signet.Gate.Bucket)
local Server = require(Signet.Session.Server)
local Const = require(Signet.Core.Const)
local Defaults = require(Signet.Core.Defaults)

local GATE = Const.Gate
local rt, player, session, ps, keyR, keyU, seq, useq

local function establish(state: string?)
	session.State = state or "Est"
	keyR, keyU = Fakes.Key(), Fakes.Key()
	session.Keys = { C2S_R = keyR, C2S_U = keyU }
	session.RxR = F.Frame.NewRx(keyR, 1, 64)
	session.RxU = F.Frame.NewRx(keyU, 2, 64)
	session.TxR = F.Frame.NewTx(Fakes.Key(), 1)
	session.IdsC2S = { Identity = true }
	session.Generation = 1
end

local function frame(payload: string?): buffer
	seq += 1
	return Fakes.Seal(keyR, seq, payload or "ab")
end

local function datagram(payload: string?): buffer
	useq += 1
	return Fakes.Seal(keyU, useq, payload or "ab")
end

beforeEach(function()
	Fakes.Reset()
	rt = Fakes.Runtime("Server")
	player = Fakes.Player(rt, 11)
	session = Server.Ensure(rt, player)
	ps = rt.PlayerStates[player]
	seq, useq = 0, 0
	establish()
end)

describe("shape", function()
	it("strikes high Shape for a non-buffer first argument", function()
		expect(Gate.OnR(rt, player, "not a buffer")).toBe(GATE.Strike)
		expect(ps.Strikes.Shape).toBe(1)
		expect(rt.Stats.Security["GateDrops.R"]).toBe(1)
		expect(ps.ScoreHigh).toBe(8)
	end)

	it("strikes Shape above 64 refs and for a ref that is not an Instance", function()
		local args = {}
		for i = 1, 65 do
			args[i] = nil
		end
		expect(Gate.OnR(rt, player, frame(), table.unpack(args, 1, 65))).toBe(GATE.Strike)
		expect(Gate.OnR(rt, player, frame(), "string ref")).toBe(GATE.Strike)
		expect(ps.Strikes.Shape).toBe(2)
	end)

	it("accepts nil holes and registered fake players as refs", function()
		local fake = { _Fake = true }
		F.Refs.FakePlayers[fake] = true
		expect(Gate.OnR(rt, player, frame(Fakes.ConfirmPayload()), nil, fake)).toBe(GATE.Accept)
		local parse = Fakes.Last("Records.Parse")
		expect(parse).never.toBe(nil)
	end)

	it("runs before the session check (shape of an unknown sender still costs nothing else)", function()
		local stranger = Fakes.Player(rt, 99)
		expect(Gate.OnR(rt, stranger, 42)).toBe(GATE.Strike)
		expect(rt.Sessions[stranger]).toBe(nil)
	end)
end)

describe("session", function()
	it("drops silently without a session", function()
		local stranger = Fakes.Player(rt, 99)
		expect(Gate.OnR(rt, stranger, frame())).toBe(GATE.Silent)
		expect(Fakes.Count("Frame.Open")).toBe(0)
	end)

	it("drops silently for a player whose session is gone while their state is still there", function()
		rt.Sessions[player] = nil
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Silent)
		expect(Gate.OnU(rt, player, datagram())).toBe(GATE.Silent)
		expect({ rt.Stats.Security["GateDrops.R"], rt.Stats.Security["GateDrops.U"] }).toEqual({ 1, 1 })
		expect({ ps.BytesIn, Fakes.Count("Frame.Open") }).toEqual({ 0, 0 })
	end)

	it("checks a frame against the frames dropped before it: its own count if it waited, else the session's", function()
		local signals = function()
			return rt.Stats.Security["Signals.SeqGap"] or 0
		end
		session.RSkipped = 2
		seq = 2 -- gate drops frames 1 and 2
		Gate.OnR(rt, player, frame())
		expect({ Fakes.Last("Frame.Check")[1], session.RSkipped, signals() }).toEqual({ 2, 0, 0 })
		session.RSkipped = 7
		seq = 6 -- gate drops frames 4 to 6
		local now = rt.Clock.Now()
		Gate.ProcessR(rt, ps, session, frame(), {}, 0, now, now, 3)
		expect({ Fakes.Last("Frame.Check")[1], session.RSkipped, signals() }).toEqual({ 3, 7, 0 })
		session.RSkipped = 0
		-- Frame 8 never arrives and the gate has no drop to explain the gap.
		seq = 8
		Gate.OnR(rt, player, frame())
		expect(signals()).toBe(1)
	end)

	it("drops a quarantined player's frames silently before any other check", function()
		ps.Quarantined = true
		expect(Gate.OnR(rt, player, buffer.create(20000))).toBe(GATE.Silent)
		expect(ps.Strikes.Oversize).toBe(nil)
	end)

	it("strikes low PreHandshake for R before the first Welcome", function()
		session.State = "Keyx"
		session.Keys = nil
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Strike)
		expect(ps.Strikes.PreHandshake).toBe(1)
		expect(ps.ScoreLow).toBe(1)
	end)

	it("drops R silently while a session that had keys gets new ones: it may have left before the Hello", function()
		session.State = "Keyx"
		expect(session.Keys).never.toBeNil()
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Silent)
		expect(ps.Strikes.PreHandshake).toBe(nil)
		expect(rt.Stats.Security.RehandshakeDropped).toBe(1)
	end)

	it("drops U silently before CONFIRM", function()
		session.State = "Await"
		expect(Gate.OnU(rt, player, datagram())).toBe(GATE.Silent)
		expect(ps.Strikes.PreHandshake).toBe(nil)
	end)
end)

describe("size", function()
	it("strikes low Oversize above 16,384 B before any bucket or MAC work", function()
		expect(Gate.OnR(rt, player, buffer.create(16385))).toBe(GATE.Strike)
		expect(ps.Strikes.Oversize).toBe(1)
		expect(Buckets(ps).RFrames.Tokens).toBe(Buckets(ps).RFrames.Cap)
		expect(Fakes.Count("Frame.Open")).toBe(0)
	end)

	it("counts the bytes of both lanes, and takes the limits of a new Config with the next frame", function()
		local f, d = frame(string.rep("x", 100)), datagram(string.rep("x", 50))
		Gate.OnR(rt, player, f)
		Gate.OnU(rt, player, d)
		expect(ps.BytesIn).toBe(buffer.len(f) + buffer.len(d))
		expect({ rt.Stats.Lanes.R.BytesIn, rt.Stats.Lanes.U.BytesIn }).toEqual({ buffer.len(f), buffer.len(d) })
		for _, lane in { "OnR", "OnU" } do
			local config = table.clone(rt.Config)
			config.Server = table.clone(config.Server)
			config.Server.Limits = table.clone(config.Server.Limits)
			config.Server.Limits.MaxRelFrame, config.Server.Limits.MaxUnrel = 80, 40
			rt.Config = config
			expect(Gate[lane](rt, player, if lane == "OnR" then f else d)).toBe(GATE.Strike)
			config = table.clone(config)
			config.Server = Defaults.Config.Server
			rt.Config = config
			expect(Gate[lane](rt, player, if lane == "OnR" then frame() else datagram())).toBe(GATE.Accept)
		end
		expect(ps.Strikes.Oversize).toBe(2)
	end)

	it("strikes high Short below the frame overhead", function()
		expect(Gate.OnR(rt, player, buffer.create(5))).toBe(GATE.Strike)
		expect(ps.Strikes.Short).toBe(1)
		expect(ps.ScoreHigh).toBe(8)
	end)

	it("caps datagrams at 960 B", function()
		expect(Gate.OnU(rt, player, buffer.create(961))).toBe(GATE.Strike)
		expect(ps.Strikes.Oversize).toBe(1)
	end)
end)

describe("buckets and the inbound backlog", function()
	it("defers an R frame when the frame bucket is empty and never strikes for it", function()
		Buckets(ps).RFrames.Tokens = 0
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Deferred)
		expect(ps.Inbound.Count).toBe(1)
		expect(rt.Stats.Security.InboundDeferred).toBe(1)
		expect(next(ps.Strikes)).toBe(nil)
		expect(Fakes.Count("Frame.Open")).toBe(0)
		-- Refill the tokens so the Heartbeat drain can process the frame.
		Fakes.Advance(rt, 1)
		Backlog.DrainAll(rt, rt.Clock.Now())
		expect(ps.Inbound.Count).toBe(0)
		expect(Fakes.Count("Records.Parse")).toBe(1)
	end)

	it("keeps arrival order: a new frame queues behind a non-empty backlog", function()
		Buckets(ps).RFrames.Tokens = 0
		local first = frame("first")
		Gate.OnR(rt, player, first)
		-- With one token the queue head must go first and the newcomer must wait.
		Buckets(ps).RFrames.Tokens = 1
		local second = frame("second")
		expect(Gate.OnR(rt, player, second)).toBe(GATE.Deferred)
		expect(Fakes.Count("Records.Parse")).toBe(1)
		expect(Fakes.Last("Frame.Open")[3]).toBe(1)
		expect(ps.Inbound.Count).toBe(1)
	end)

	it("refunds every bucket when a later one refuses", function()
		Buckets(ps).RBytes.Tokens = 0
		local frames = Buckets(ps).RFrames.Tokens
		Gate.OnR(rt, player, frame())
		expect(Buckets(ps).RFrames.Tokens).toBe(frames)
	end)

	it("reserves len x AmpMax of heap and refunds what the decoder did not use", function()
		session.AmpMax = 10
		local heap = Buckets(ps).Heap.Tokens
		local f = frame(string.rep("x", 100))
		Fakes.OnParse = function(_, ctx)
			ctx.Reader.HeapUsed = 50
			return Const.Status.Ok
		end
		Gate.OnR(rt, player, f)
		expect(Buckets(ps).Heap.Tokens).toBe(heap - 50)
	end)

	it("reserves RefAmpMax of heap per Instance ref on top of len x AmpMax (refs that carry no bytes)", function()
		local fake = { _Fake = true }
		F.Refs.FakePlayers[fake] = true
		local f = frame(Fakes.ConfirmPayload())
		local len = buffer.len(f)
		-- Each handle in an array costs 16 bytes for the slot and 112 for its Type and
		-- Value wrapper under Size.RefAmp.
		local perRef = 16 + 112
		session.RefAmpMax = perRef
		Buckets(ps).Heap.Rate = 0
		-- Cover all the bytes but leave the heap one byte short of the ref charge.
		Buckets(ps).Heap.Tokens = len * session.AmpMax + perRef - 1
		expect(Gate.OnR(rt, player, f, fake)).toBe(GATE.Deferred)
		Buckets(ps).Heap.Tokens = len * session.AmpMax + perRef
		Fakes.Advance(rt, 1)
		Backlog.DrainAll(rt, rt.Clock.Now())
		expect(ps.Inbound.Count).toBe(0)
		expect(Fakes.Count("Records.Parse")).toBe(1)
		expect(Buckets(ps).Heap.Tokens).toBe(len * session.AmpMax + perRef)
	end)

	it("debits a decode that retained more than its reservation (gate-side guard, never a strike)", function()
		local heap = Buckets(ps).Heap.Tokens
		local f = frame()
		local reserved = buffer.len(f) * session.AmpMax
		Fakes.OnParse = function(_, ctx)
			ctx.Reader.HeapUsed = reserved + 500
			return Const.Status.Ok
		end
		expect(Gate.OnR(rt, player, f)).toBe(GATE.Accept)
		expect(Buckets(ps).Heap.Tokens).toBe(heap - reserved - 500)
		expect(next(ps.Strikes)).toBe(nil)
	end)

	it("each lane's buckets refill with the time since its last frame, up to their cap and no further", function()
		local buckets = {
			OnR = { Buckets(ps).RFrames, Buckets(ps).RBytes, Buckets(ps).Heap },
			OnU = { Buckets(ps).UFrames, Buckets(ps).UBytes, Buckets(ps).Heap },
		}
		for lane, list in buckets do
			local function send(wait: number, start: number?): { number }
				for _, bucket in list do
					bucket.Last = rt.Clock.Now()
					bucket.Tokens = start or bucket.Tokens
				end
				-- Each frame also needs one event token. Make the bucket refill it.
				Buckets(ps).Events.Last, Buckets(ps).Events.Tokens = rt.Clock.Now(), 0
				Fakes.OnParse = function(_, ctx)
					ctx.Reader.HeapUsed = 0
					return Const.Status.Ok
				end
				Fakes.Advance(rt, wait)
				expect(Gate[lane](rt, player, if lane == "OnR" then frame() else datagram())).toBe(GATE.Accept)
				local left = {}
				for i, bucket in list do
					expect(bucket.Last).toBe(rt.Clock.Now())
					left[i] = bucket.Tokens
				end
				return left
			end
			local frames, bytes, heap = list[1], list[2], list[3]
			frames.Rate, bytes.Rate, heap.Rate = 200, 10000, 100000
			local left = send(0.01, 0)
			expect(left[1]).toBeCloseTo(1, 6)
			expect(left[2]).toBeCloseTo(36, 6)
			-- The parser returns the unused heap allowance.
			expect(left[3]).toBeCloseTo(1000, 6)
			local full = { frames.Cap - 1, bytes.Cap - 64, heap.Cap }
			expect(send(1000)).toEqual(full)
			-- Keep the wait too short for gap credit, which has its own cap.
			frames.Rate, bytes.Rate, heap.Rate = 1e9, 1e9, 1e9
			expect(send(0.01, 0)).toEqual(full)
			Fakes.OnParse = nil
		end
	end)

	it("charges max(len, 64) bytes on R and U", function()
		local r0, u0 = Buckets(ps).RBytes.Tokens, Buckets(ps).UBytes.Tokens
		local f, d = frame("ab"), datagram("ab")
		expect(buffer.len(f) < 64).toBe(true)
		expect(Gate.OnR(rt, player, f)).toBe(GATE.Accept)
		expect(Gate.OnU(rt, player, d)).toBe(GATE.Accept)
		expect(r0 - Buckets(ps).RBytes.Tokens).toBe(64)
		expect(u0 - Buckets(ps).UBytes.Tokens).toBe(64)
	end)

	it(
		"keeps the debt of a decode that retained more than the heap held: the next frame waits for the refill",
		function()
			Buckets(ps).Heap.Rate = 0
			local f = frame()
			local reserved = buffer.len(f) * session.AmpMax
			Buckets(ps).Heap.Tokens = reserved
			Fakes.OnParse = function(_, ctx)
				ctx.Reader.HeapUsed = reserved + 5000
				return Const.Status.Ok
			end
			expect(Gate.OnR(rt, player, f)).toBe(GATE.Accept)
			expect(Buckets(ps).Heap.Tokens).toBe(-5000)
			Fakes.OnParse = nil
			expect(Gate.OnR(rt, player, frame())).toBe(GATE.Deferred)
			expect(next(ps.Strikes)).toBe(nil)
		end
	)

	it("hands Records the frame's arrival time, also for a frame that waited in the backlog", function()
		local seen = {}
		Fakes.OnParse = function(_, ctx)
			table.insert(seen, ctx.ArrivedAt)
			return Const.Status.Ok
		end
		local arrived = rt.Clock.Now()
		Gate.OnR(rt, player, frame())
		Buckets(ps).RFrames.Tokens = 0
		Gate.OnR(rt, player, frame())
		Fakes.Advance(rt, 3)
		Backlog.DrainAll(rt, rt.Clock.Now())
		expect(seen).toEqual({ arrived, arrived })
	end)

	it("a second overflow inside the REHELLO window keeps an answering client silent (no second REHELLO)", function()
		Buckets(ps).RFrames.Tokens = 0
		Buckets(ps).RFrames.Rate = 0
		for _ = 1, Defaults.Caps.InboundBacklogFrames do
			Gate.OnR(rt, player, frame())
		end
		Gate.OnR(rt, player, frame()) -- first overflow triggers REHELLO
		expect(#session.Ctrl._Records).toBe(1)
		-- Simulate new keys and CONFIRM after the client replies. The previous backlog
		-- no longer applies.
		Backlog.Clear(rt, ps)
		session.Generation += 1
		session.Lossy = false
		Fakes.Advance(rt, 20)
		for _ = 1, Defaults.Caps.InboundBacklogFrames do
			Gate.OnR(rt, player, frame())
		end
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Silent)
		expect(session.Lossy).toBe(true)
		-- The second REHELLO must wait for the cooldown to end.
		expect(#session.Ctrl._Records).toBe(1)
		expect(Fakes.Last("Log")[1]).toBe("INBOUND_OVERFLOW")
		expect(Fakes.Last("Log")[3]).toContain("overflowed again; frames were lost and a fresh handshake follows")
		Fakes.OnParse = function()
			return Const.Status.NotAcked
		end
		Backlog.Clear(rt, ps)
		Buckets(ps).RFrames.Rate = 1000
		Fakes.Advance(rt, 30)
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Silent)
		expect(next(ps.Strikes)).toBe(nil)
	end)

	it("drops on overflow: InboundLost, Lossy, one REHELLO per 60 s", function()
		Buckets(ps).RFrames.Tokens = 0
		Buckets(ps).RFrames.Rate = 0
		for _ = 1, Defaults.Caps.InboundBacklogFrames do
			expect(Gate.OnR(rt, player, frame())).toBe(GATE.Deferred)
		end
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Silent)
		expect(ps.InboundLost).toBe(1)
		expect(rt.Stats.Security.InboundLost).toBe(1)
		expect(session.Lossy).toBe(true)
		expect(session.Ctrl._Records[1].Type).toBe("Rehello")
		expect(session.Ctrl._Records[1].Reason).toBe(Const.Rehello.InboundOverflow)
		expect(Fakes.Count("Log")).toBe(1)
		expect(Fakes.Last("Log")[3]).toContain("overflowed; frames were lost and a fresh handshake was requested")
		Gate.OnR(rt, player, frame())
		-- The first log entry covers both overflows.
		expect(Fakes.Count("Log")).toBe(1)
		expect(#session.Ctrl._Records).toBe(1) -- cooldown prevents a second REHELLO
		expect(ps.InboundLost).toBe(2)
		expect(next(ps.Strikes)).toBe(nil)
	end)

	it("caps the backlog at 256 KB as well", function()
		Buckets(ps).RFrames.Tokens = 0
		Buckets(ps).RFrames.Rate = 0
		local big = string.rep("x", 16000)
		local deferred = 0
		for _ = 1, 20 do
			if Gate.OnR(rt, player, frame(big)) == GATE.Deferred then
				deferred += 1
			end
		end
		expect(deferred).toBe(16)
		expect(ps.Inbound.Bytes <= Defaults.Caps.InboundBacklogBytes).toBe(true)
		expect(ps.Memory).toBe(ps.Inbound.Bytes)
	end)

	it("drops U silently on an empty bucket", function()
		Buckets(ps).UFrames.Tokens = 0
		expect(Gate.OnU(rt, player, datagram())).toBe(GATE.Silent)
		expect(rt.Stats.Security["GateDrops.U"]).toBe(1)
		expect(ps.Strikes.FrameRate).toBe(nil)
	end)

	it("credits the event buckets when a player's R frame follows a gap (network bunching)", function()
		Gate.OnR(rt, player, frame(Fakes.ConfirmPayload()))
		-- A full bucket loses the entire refill during the gap, making it eligible for
		-- credit.
		Fakes.Advance(rt, 1)
		Gate.OnR(rt, player, frame())
		expect(Buckets(ps).Events.Credit).toBeCloseTo(Buckets(ps).Events.Rate * 0.9, 6)
	end)
end)

describe("replay and MAC", function()
	it("rejects a replay before any MAC work (high Replay)", function()
		local f = frame()
		expect(Gate.OnR(rt, player, f)).toBe(GATE.Accept)
		local opens = Fakes.Count("Frame.Open")
		expect(Gate.OnR(rt, player, f)).toBe(GATE.Strike)
		expect(Fakes.Count("Frame.Open")).toBe(opens)
		expect(ps.Strikes.Replay).toBe(1)
		expect(rt.Stats.Security.Replays).toBe(1)
	end)

	it("strikes high Mac on R and on U", function()
		seq += 1
		expect(Gate.OnR(rt, player, Fakes.Seal(Fakes.Key(), seq, "x"))).toBe(GATE.Strike)
		useq += 1
		expect(Gate.OnU(rt, player, Fakes.Seal(Fakes.Key(), useq, "x"))).toBe(GATE.Strike)
		expect(ps.Strikes.Mac).toBe(2)
		expect(rt.Stats.Security["MacFailures.R"]).toBe(1)
		expect(rt.Stats.Security["MacFailures.U"]).toBe(1)
	end)

	it(
		"strikes critical DecoyKey for a tag under the decoy of the current key (R and U): quarantined at once",
		function()
			seq += 1
			local decoyR = F.Frame.Decoy(nil, keyR)
			expect(Gate.OnR(rt, player, Fakes.Seal(decoyR, seq, "x"))).toBe(GATE.Strike)
			expect(ps.Strikes.DecoyKey).toBe(1)
			expect(ps.Strikes.Mac).toBe(nil)
			expect(ps.Quarantined).toBe(true)
			local security = rt.Stats.Security
			expect(security.DecoyKeys).toBe(1)
			expect(security["MacFailures.R"]).toBe(1)
			expect(security["GateDrops.R"]).toBe(1)
			-- Use a new player and the decoy for that player's U key.
			player = Fakes.Player(rt, 12)
			session = Server.Ensure(rt, player)
			ps = rt.PlayerStates[player]
			establish()
			useq += 1
			expect(Gate.OnU(rt, player, Fakes.Seal(F.Frame.Decoy(nil, keyU), useq, "x"))).toBe(GATE.Strike)
			expect(ps.Strikes.DecoyKey).toBe(1)
			expect(ps.Quarantined).toBe(true)
			expect(security.DecoyKeys).toBe(2)
			expect(security["GateDrops.U"]).toBe(1)
		end
	)

	it("tries the decoy only after a failed MAC and the previous key (a good frame never pays for it)", function()
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Accept)
		expect(Fakes.Count("Frame.DecoyOpens")).toBe(0)
		local oldKey = keyR
		session.PrevRxR = F.Frame.NewRx(oldKey, 1, 64)
		session.PrevUntil = rt.Clock.Now() + 2
		session.RxR = F.Frame.NewRx(Fakes.Key(), 1, 64)
		expect(Gate.OnR(rt, player, Fakes.Seal(oldKey, 5, "x"))).toBe(GATE.Silent)
		expect(Fakes.Count("Frame.DecoyOpens")).toBe(0)
		expect(Gate.OnR(rt, player, Fakes.Seal(Fakes.Key(), 6, "x"))).toBe(GATE.Strike)
		expect(Fakes.Count("Frame.DecoyOpens")).toBe(1)
		expect(Fakes.Last("Frame.DecoyOpens")[1]).toBe(session.RxR)
		expect(ps.Strikes.Mac).toBe(1)
		expect(rt.Stats.Security.DecoyKeys).toBe(0)
	end)

	it("drops old and duplicate datagrams silently", function()
		local d = datagram()
		expect(Gate.OnU(rt, player, d)).toBe(GATE.Accept)
		expect(Gate.OnU(rt, player, d)).toBe(GATE.Silent)
		expect(ps.Strikes.Replay).toBe(nil)
	end)

	it("drops old-key frames silently inside the 2 s re-key grace, strikes them after", function()
		local oldKey = keyR
		session.PrevRxR = F.Frame.NewRx(oldKey, 1, 64)
		session.PrevUntil = rt.Clock.Now() + 2
		local newKey = Fakes.Key()
		session.RxR = F.Frame.NewRx(newKey, 1, 64)
		expect(Gate.OnR(rt, player, Fakes.Seal(oldKey, 5, "x"))).toBe(GATE.Silent)
		expect(rt.Stats.Security.RehandshakeDropped).toBe(1)
		expect(ps.Strikes.Mac).toBe(nil)
		Fakes.Advance(rt, 3)
		expect(Gate.OnR(rt, player, Fakes.Seal(oldKey, 6, "x"))).toBe(GATE.Strike)
		expect(ps.Strikes.Mac).toBe(1)
	end)
end)

describe("Await (CONFIRM) and its flags", function()
	it("requires CONFIRM as the first sealed record (high NoConfirm, silent while Lossy)", function()
		session.State = "Await"
		expect(Gate.OnR(rt, player, frame("\5\1nope"))).toBe(GATE.Strike)
		expect(ps.Strikes.NoConfirm).toBe(1)
		session.Lossy = true
		expect(Gate.OnR(rt, player, frame("\5\1nope"))).toBe(GATE.Silent)
		expect(ps.Strikes.NoConfirm).toBe(1)
	end)

	it("lets a frame of the last session pass in Mode Off alone, and only while its keys may be in use", function()
		session.State = "Await"
		local now = rt.Clock.Now()
		for i, case in
			{
				{ Const.Mode.Off, now + 2, GATE.Silent, 0 },
				{ Const.Mode.Off, now, GATE.Strike, 1 },
				{ Const.Mode.Integrity, now + 2, GATE.Strike, 2 },
			}
		do
			rt.Profile = Fakes.Profile(case[1])
			session.PrevUntil = case[2]
			expect({ i, Gate.OnR(rt, player, frame("\5\1nope")), ps.Strikes.NoConfirm or 0 }).toEqual({
				i,
				case[3],
				case[4],
			})
		end
	end)

	it("parses a CONFIRM-led frame", function()
		session.State = "Await"
		expect(Gate.OnR(rt, player, frame(Fakes.ConfirmPayload()))).toBe(GATE.Accept)
		local call = Fakes.Last("Records.Parse")
		expect(call[1]).toBe("R")
		expect(call[2]).toBe("C2S")
		expect(call[3]).toBe(false)
		expect(call[8]).toBe(player)
	end)

	it("never strikes a MAC failure on the first R frame; REHELLO 4 twice, then CryptoFailed", function()
		local failures = {}
		rt.Signals.HandshakeFailed:Connect(function(_p, reason, what)
			table.insert(failures, `{reason} {what}`)
		end)
		session.State = "Await"
		seq += 1
		expect(Gate.OnR(rt, player, Fakes.Seal(Fakes.Key(), seq, "x"))).toBe(GATE.Silent)
		expect(next(ps.Strikes)).toBe(nil)
		expect(session.State).toBe("Keyx")
		expect(session.RehelloPending).toBe(4)
		expect(ps.ExpectRehello).toBe(true)
		-- Frames under the previous key must be dropped without verification or a
		-- PreHandshake strike.
		local opens = Fakes.Count("Frame.Open")
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Silent)
		expect(Fakes.Count("Frame.Open")).toBe(opens)
		expect(next(ps.Strikes)).toBe(nil)
		-- Let the next handshake reach Await and fail again to trigger a second REHELLO
		-- with reason 4.
		local private: any = session
		private._CryptoRekey = false
		session.State = "Await"
		seq += 1
		Gate.OnR(rt, player, Fakes.Seal(Fakes.Key(), seq, "x"))
		expect(session.State).toBe("Keyx")
		private._CryptoRekey = false
		session.State = "Await"
		seq += 1
		Gate.OnR(rt, player, Fakes.Seal(Fakes.Key(), seq, "x"))
		expect(session.State).toBe("Await")
		expect(private._CryptoFailed).toBe(true)
		expect(failures).toEqual({ "Crypto Confirm" })
		expect(next(ps.Strikes)).toBe(nil)
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Silent)
	end)

	it("strikes a decoy-key tag in Await too: honest broken crypto never produces one", function()
		session.State = "Await"
		seq += 1
		expect(Gate.OnR(rt, player, Fakes.Seal(F.Frame.Decoy(nil, keyR), seq, "x"))).toBe(GATE.Strike)
		expect(ps.Strikes.DecoyKey).toBe(1)
		expect(session.RehelloPending).toBe(nil)
		expect(ps.Quarantined).toBe(true)
	end)
end)

describe("parse", function()
	it("rolls back and strikes the status's kind on a structural failure", function()
		Fakes.OnParse = function()
			return Const.Status.UnknownId
		end
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Strike)
		expect(Fakes.Count("Dispatch.Rollback")).toBe(1)
		expect(Fakes.Count("Dispatch.Run")).toBe(0)
		expect(ps.Strikes.UnknownId).toBe(1)
		expect(rt.Stats.Security["DecodeFailures.Structural"]).toBe(1)
	end)

	it("keeps missing-state kinds silent while Lossy", function()
		session.Lossy = true
		Fakes.OnParse = function()
			return Const.Status.UnknownId
		end
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Silent)
		expect(ps.Strikes.UnknownId).toBe(nil)
		Fakes.OnParse = function()
			return Const.Status.BadControl
		end
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Strike)
		expect(ps.Strikes.BadControl).toBe(1)
	end)

	it("scores a generic budget breach low", function()
		Fakes.OnParse = function()
			return Const.Status.DecodeBudget
		end
		Gate.OnR(rt, player, frame())
		expect(ps.Strikes.DecodeBudget).toBe(1)
		expect(ps.ScoreLow).toBe(1)
		expect(ps.ScoreHigh).toBe(0)
	end)

	it("treats a throw inside the parser as high Malformed (the pcall backstop)", function()
		Fakes.OnParse = function()
			error("boom")
		end
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Strike)
		expect(ps.Strikes.Malformed).toBe(1)
	end)

	it("gives each frame a reader and a context as new, whatever the last one left in them", function()
		local fake = { _Fake = true }
		F.Refs.FakePlayers[fake] = true
		local seen, reader = {}, nil
		Fakes.OnParse = function(_, ctx)
			reader = ctx.Reader
			table.insert(seen, {
				reader.GenericLeft,
				reader.MaxRewind,
				reader.RefCursor,
				reader.HeapUsed,
				reader.FailStatus,
				reader.TicketN,
				ctx.Events,
				ctx.RateRefused,
				ctx.Nested.Frag,
				reader.Skip,
			})
			reader.GenericLeft, reader.MaxRewind, reader.RefCursor, reader.HeapUsed = 5, 5, 5, 5
			reader.FailStatus, reader.TicketN, ctx.Events, ctx.RateRefused = 5, 0, 5, 5
			ctx.Nested.Frag, reader.Skip = true, true
			return Const.Status.Ok
		end
		for _ = 1, 2 do
			expect(Gate.OnR(rt, player, frame(), fake)).toBe(GATE.Accept)
			-- The reader must release the frame buffer and all its refs.
			expect({ #reader.Refs, reader.RefCount, buffer.len(reader.Buf) }).toEqual({ 0, 0, 0 })
		end
		expect(seen[1][1]).toBe(16 * rt.Config.Server.Limits.MaxRelFrame)
		expect(seen[1][2]).toBe(rt.Config.Server.MaxRewind)
		expect(seen[2]).toEqual(seen[1])
	end)

	it("refills the player's handler budget by the time since the last frame, up to its burst", function()
		rt._Clock.CpuStep = 0
		local budget = Buckets(ps).Cpu
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Accept)
		budget.Tokens = 0
		Fakes.Advance(rt, budget.Cap / budget.Rate / 2)
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Accept)
		expect(budget.Tokens).toBeCloseTo(budget.Cap / 2, 9)
		Fakes.Advance(rt, 60)
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Accept)
		expect(budget.Tokens).toBe(budget.Cap)
	end)

	it("dispatches an accepted frame and counts it", function()
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Accept)
		expect(Fakes.Count("Dispatch.Run")).toBe(1)
		expect(rt.Stats.Security.FramesIn).toBe(1)
		expect(rt.Stats.Lanes.R.FramesIn).toBe(1)
		expect(Fakes.Last("Stats.Sample")[1]).toBe("DecodeMs")
	end)

	it("samples DecodeMs from the first frame and then one in 16, failed frames included", function()
		for i = 1, 17 do
			Fakes.OnParse = if i == 9
				then function()
					return Const.Status.Truncated
				end
				else nil
			Gate.OnR(rt, player, frame())
		end
		expect(Fakes.Count("Stats.Sample")).toBe(2)
		expect(Fakes.Count("Dispatch.Run")).toBe(16)
		expect(rt.Stats.Security.FramesIn).toBe(17)
	end)

	it("reads the CPU clock three times for an unsampled accepted frame: admission, decoded, finished", function()
		Gate.OnR(rt, player, frame())
		local reads = 0
		local cpu = rt.Clock.Cpu
		rt.Clock.Cpu = function()
			reads += 1
			return cpu()
		end
		Gate.OnR(rt, player, frame())
		rt.Clock.Cpu = cpu
		expect(reads).toBe(3)
	end)

	it("starts the shield's window at the buckets' reading when Clock.Cpu is Clock.Now, as on Roblox", function()
		Gate.OnR(rt, player, frame())
		local clock, readings = rt.Clock, {}
		local now, cpu = clock.Now, clock.Cpu
		local base = now()
		-- Use one clock for both readings and advance in exact binary fractions.
		local function read(): number
			local t = base + (#readings + 1) / 1024
			table.insert(readings, t)
			return t
		end
		clock.Now, clock.Cpu = read, read
		local shield = rt.Gate.Shield
		shield.Used = 0
		local function check(result: number)
			expect(result).toBe(GATE.Accept)
			expect(#readings).toBe(3)
			expect(shield.Used).toBe(readings[3] - readings[1])
			table.clear(readings)
			shield.Used = 0
		end
		check(Gate.OnR(rt, player, frame()))
		check(Gate.OnU(rt, player, datagram()))
		clock.Now, clock.Cpu = now, cpu
	end)

	it("parses U frames on lane U", function()
		expect(Gate.OnU(rt, player, datagram())).toBe(GATE.Accept)
		expect(Fakes.Last("Records.Parse")[1]).toBe("U")
	end)
end)

describe("tripwire and wiring", function()
	it("quarantines at once on C2S traffic on B or V", function()
		Gate.OnTripwire(rt, player, "B")
		expect(ps.Quarantined).toBe(true)
		expect(rt.Stats.Security["GateDrops.B"]).toBe(1)
	end)

	it("connects all five lanes and routes H to the Hello pipeline", function()
		Gate.Connect(rt)
		for _, lane in { "H", "R", "B", "U", "V" } do
			expect(type(rt._Handlers[lane])).toBe("function")
		end
		rt._Handlers.V(player)
		expect(ps.Quarantined).toBe(true)
		Gate.Disconnect(rt)
		expect(rt._Handlers.R).toBe(nil)
	end)

	it("a Hello runs the watchdog and counts its bytes; one that is no buffer counts none", function()
		Gate.Connect(rt)
		Fakes.FlushAlive = false
		local lane = rt.Stats.Lanes.H
		local before = lane.BytesIn
		rt._Handlers.H(player, "text")
		expect({ Fakes.Count("Flush.Start"), lane.BytesIn - before }).toEqual({ 1, 0 })
		rt._Handlers.H(player, buffer.create(50))
		expect({ Fakes.Count("Flush.Start"), lane.BytesIn - before }).toEqual({ 2, 50 })
		Gate.Disconnect(rt)
	end)

	it("an accepted frame of either lane leaves no admission time behind for the next one", function()
		local cpu = 5
		rt.Clock.Cpu = function()
			return cpu
		end
		for _, lane in { "OnR", "OnU" } do
			expect(Gate[lane](rt, player, if lane == "OnR" then frame() else datagram())).toBe(GATE.Accept)
			expect(rt.Gate.FrameAt).toBe(0)
		end
	end)

	it("runs the owner watchdog on the first inbound callback and every 32nd after it", function()
		Fakes.FlushAlive = false
		Gate.OnR(rt, player, frame())
		expect(Fakes.Count("Flush.Start")).toBe(1)
		for _ = 1, 31 do
			Gate.OnU(rt, player, datagram())
		end
		expect(Fakes.Count("Flush.Start")).toBe(1)
		Gate.OnR(rt, player, frame())
		expect(Fakes.Count("Flush.Start")).toBe(2)
	end)
end)

describe("Backlog", function()
	it("drops entries of an older generation silently after a key install", function()
		Buckets(ps).RFrames.Tokens = 0
		Gate.OnR(rt, player, frame())
		session.Generation = 2
		Fakes.Advance(rt, 1)
		Backlog.DrainAll(rt, rt.Clock.Now())
		expect(ps.Inbound.Count).toBe(0)
		expect(rt.Stats.Security.RehandshakeDropped).toBe(1)
		expect(Fakes.Count("Records.Parse")).toBe(0)
		expect(ps.Memory).toBe(0)
		expect(next(rt.Gate.BacklogActive)).toBe(nil)
	end)

	it("clears when the session is no longer Await or Est", function()
		Buckets(ps).RFrames.Tokens = 0
		Gate.OnR(rt, player, frame())
		Gate.OnR(rt, player, frame())
		session.State = "Keyx"
		Backlog.Drain(rt, ps, session, rt.Clock.Now())
		expect(ps.Inbound.Count).toBe(0)
		expect(ps.Memory).toBe(0)
		expect(rt.Stats.Security.RehandshakeDropped).toBe(2)
	end)

	it("is refused at the memory ceiling as if full", function()
		ps.Memory = rt.Config.Server.MemoryCeiling
		expect(Backlog.Push(rt, ps, session, buffer.create(10), {}, 0)).toBe(false)
		expect(rt.Stats.Security.MemoryCeilingHits).toBe(1)
	end)

	it("grants gap credit to every player after a server Heartbeat stall", function()
		Backlog.DrainAll(rt, rt.Clock.Now())
		ps.PerMember.x = Bucket.New(10, 20, rt.Clock.Now())
		ps.PerMember.x.Tokens = 0
		Buckets(ps).Events.Tokens = 0
		Fakes.Advance(rt, 4)
		Backlog.DrainAll(rt, rt.Clock.Now())
		expect(ps.PerMember.x.Credit).toBeCloseTo(10 * 3.9 - 20, 6)
		expect(Buckets(ps).Events.Credit > 0).toBe(true)
		for _, name in { "RFrames", "RBytes", "Heap" } do
			expect(Buckets(ps)[name].Credit).toBeCloseTo(Buckets(ps)[name].Rate * 3.9, 6)
		end
	end)

	it("counts a player's own silence around a server Heartbeat stall as one gap with it", function()
		local now, rate = rt.Clock.Now(), Buckets(ps).Events.Rate
		Backlog.DrainAll(rt, now + 7)
		ps.LastRAt = now
		Backlog.DrainAll(rt, now + 7.35)
		expect(Buckets(ps).Events.Credit).toBeCloseTo(rate * 5, 6)
		Backlog.GapCredit(ps, 7.6, now + 7.6) -- first frame after the silence
		expect(Buckets(ps).Events.Credit).toBeCloseTo(rate * 5, 6)
		Buckets(ps).Events.Credit, ps.LastRAt = 0, now + 7.6
		Backlog.DrainAll(rt, now + 7.6)
		Backlog.DrainAll(rt, now + 7.95)
		expect(Buckets(ps).Events.Credit).toBeCloseTo(rate * 0.25, 6)
	end)

	it("starts a member's bucket made later as if it had stood full all along", function()
		local random = Random.new(11)
		local made = 0
		for round = 1, 40 do
			-- Include a clock still in its first ten seconds.
			local now = if round % 2 == 0 then 100 else 0
			local old = Bucket.New(10, 20, 0)
			ps.PerMember.x, ps.Gap, ps.GapAt = old, 0, 0
			for _ = 1, 25 do
				now += random:NextNumber(0, if random:NextInteger(1, 5) == 1 then 14 else 3)
				Backlog.GapCredit(ps, random:NextNumber(0, 7), now)
				local new = Bucket.New(10, 20, ps.GapAt - ps.Gap)
				Bucket.Credit(new, ps.Gap, ps.GapAt)
				expect(new.CreditUntil).toBeCloseTo(old.CreditUntil, 6)
				expect(new.Credit).toBeCloseTo(old.Credit, 6)
				made += if new.Credit > 0 and new.Credit < 50 then 1 else 0
			end
		end
		expect(made > 100).toBe(true)
	end)

	it("Clear releases every byte to the memory account", function()
		Buckets(ps).RFrames.Tokens = 0
		Gate.OnR(rt, player, frame("abcdef"))
		Gate.OnR(rt, player, frame("abcdef"))
		expect(ps.Memory > 0).toBe(true)
		Backlog.Clear(rt, ps)
		expect(ps.Memory).toBe(0)
		expect(ps.Inbound.Count).toBe(0)
		expect(next(rt.Gate.BacklogActive)).toBe(nil)
	end)

	it("lets go of the round-robin ring at the first DrainAll with no queue left", function()
		Buckets(ps).RFrames.Tokens = 0
		Gate.OnR(rt, player, frame())
		Backlog.DrainAll(rt, rt.Clock.Now())
		expect(rt.Gate.Ring).toEqual({ ps })
		Backlog.Clear(rt, ps) -- queue cleared without draining
		Backlog.DrainAll(rt, rt.Clock.Now())
		expect({ rt.Gate.Ring[1], next(rt.Gate.InRing), rt.Gate.RingNext }).toEqual({ nil, nil, 1 })
	end)
end)

describe("ClientFlush Phase", function()
	it(
		"answers the first frame from PhaseAfter on, then an ask, with the doubles since the last PHASE, 255 at most",
		function()
			-- At 60 Hz, Caps.PhaseAfter of 64 tells a steady client it can ask after
			-- about a second.
			local after = 64
			local ask = after + 300
			rt.Sched = { Active = {}, Hot = false, Dirty = true, Air = {} }
			rt._Clock.CpuStep = 0 -- keep the shield window below budget
			rt.ServerTimeNow, rt.FrameNow = 2000, rt._Clock.Now -- past the timestamp wrap
			for n = 1, ask do
				if n == ask then
					-- Records identifies a PHASE_ASK by its frame sequence.
					session.RxR.PhaseAsk = n
				end
				expect(Gate.OnR(rt, player, frame())).toBe(GATE.Accept)
				-- Advance time to refill the buckets but keep rt.Heartbeats fixed. All
				-- arrivals belong to one server frame.
				rt._Clock.Now += 1 / 60
			end
			local phases = {}
			for _, rec in session.Ctrl._Records do
				if rec.Type == "Phase" then
					table.insert(phases, rec)
				end
			end
			local stamp = math.floor(2000 * Defaults.Caps.PhaseStampHz) % 16777216
			expect(phases).toEqual({
				{ Type = "Phase", Seq = after % 256, Stamp = stamp, Doubles = after - 1 },
				{ Type = "Phase", Seq = ask % 256, Stamp = stamp, Doubles = 255 },
			})
			expect(table.find(rt.Sched.Active, session)).never.toBe(nil)
		end
	)

	local function phases(s): { any }
		local out = {}
		for _, rec in (s or session).Ctrl._Records do
			if rec.Type == "Phase" then
				table.insert(out, rec)
			end
		end
		return out
	end

	it("in Mode Off, whose reliable frames carry no seq8, counts them and answers an ask with its token", function()
		rt.Sched = { Active = {}, Hot = false, Dirty = true, Air = {} }
		rt._Clock.CpuStep = 0
		rt.Profile = Fakes.Profile(Const.Mode.Off)
		local ask = 70
		for n = 1, ask do
			if n == ask then
				-- In Off, Records uses the lane's frame count for PHASE_ASK.
				session.RxR.PhaseAsk = n
				session.RxR.PhaseToken = 201
			end
			expect(Gate.OnR(rt, player, frame())).toBe(GATE.Accept)
			rt._Clock.Now += 1 / 60
		end
		expect(session.RxR.Last).toBe(ask)
		local got = phases()
		expect(#got).toBe(2)
		-- The unsolicited PHASE at PhaseAfter uses the count as its sequence.
		expect(got[1].Seq).toBe(64)
		expect(got[2].Seq).toBe(201)
	end)

	it("answers no frame once a handler took the session out of Est while the frame ran", function()
		rt.Sched = { Active = {}, Hot = false, Dirty = true, Air = {} }
		rt._Clock.CpuStep = 0
		Fakes.OnParse = function()
			session.State = "Quarantined"
			return Const.Status.Ok
		end
		session.RxR.PhaseAsk = 1
		expect(Gate.OnR(rt, player, frame())).toBe(GATE.Accept)
		expect(#phases()).toBe(0)
	end)

	it("stamps every PHASE of a server frame with the server time before its first R frame's handlers ran", function()
		local first = session
		local firstKey = keyR
		local other = Fakes.Player(rt, 12)
		session = Server.Ensure(rt, other)
		establish()
		rt.Sched = { Active = {}, Hot = false, Dirty = true, Air = {} }
		rt._Clock.CpuStep = 0
		rt.ServerTimeNow, rt.FrameNow = 2000, rt._Clock.Now
		local function serverTime()
			return rt.ServerTimeNow + (rt._Clock.Now - rt.FrameNow)
		end
		local players = { { player, first, firstKey }, { other, session, keyR } }
		Fakes.OnParse = function()
			rt._Clock.Now += 0.005 -- 5 ms of handler time
			return Const.Status.Ok
		end
		local sent = {}
		local function both()
			for _, p in players do
				local n = (sent[p[1]] or 0) + 1
				sent[p[1]] = n
				p[2].RxR.PhaseAsk = n
				expect(Gate.OnR(rt, p[1], Fakes.Seal(p[3], n, "ab"))).toBe(GATE.Accept)
			end
		end
		local stamp = function(t)
			return math.floor(t * Defaults.Caps.PhaseStampHz) % 16777216
		end
		local t1 = serverTime()
		both()
		-- The next Heartbeat starts a server frame and needs a fresh stamp even if its
		-- flush stalls.
		rt.Heartbeats += 1
		rt._Clock.Now += 1 / 60
		local t2 = serverTime()
		both()
		-- The flush advances rt.Frame within that same server frame.
		rt.Frame += 1
		both()
		local a, b = phases(first), phases(session)
		expect({ #a, #b }).toEqual({ 3, 3 })
		expect({ a[1].Stamp, b[1].Stamp, a[2].Stamp, b[2].Stamp, a[3].Stamp, b[3].Stamp }).toEqual({
			stamp(t1),
			stamp(t1),
			stamp(t2),
			stamp(t2),
			stamp(t2),
			stamp(t2),
		})
		-- For both clients the second arrival starts a server frame and the third is
		-- its double.
		expect({ a[2].Doubles, b[2].Doubles, a[3].Doubles, b[3].Doubles }).toEqual({ 0, 0, 1, 1 })
	end)

	-- With the owner gone, Heartbeats stop counting. The watchdog must restart the
	-- owner before stamping the next frame.
	local function restarted(withRefs: boolean)
		rt.Sched = { Active = {}, Hot = false, Dirty = true, Air = {} }
		rt._Clock.CpuStep = 0
		rt.ServerTimeNow, rt.FrameNow = 2000, rt._Clock.Now
		local stamp = function(t)
			return math.floor(t * Defaults.Caps.PhaseStampHz) % 16777216
		end
		session.RxR.PhaseAsk = 1
		expect(Gate.OnR(rt, player, Fakes.Seal(keyR, 1, "ab"))).toBe(GATE.Accept)
		Fakes.FlushAlive = false
		rt.Gate.WatchdogLeft = 1
		rt._Clock.Now += 0.1
		session.RxR.PhaseAsk = 2
		local sealed = Fakes.Seal(keyR, 2, "ab")
		local result = if withRefs then Gate.OnR(rt, player, sealed, nil) else Gate.OnR(rt, player, sealed)
		expect(result).toBe(GATE.Accept)
		local p = phases()
		expect(Fakes.Count("Flush.Start")).toBe(1)
		expect({ #p, p[1].Stamp, p[2].Stamp, p[2].Doubles }).toEqual({
			2,
			stamp(2000),
			stamp(2000 + (rt._Clock.Now - rt.FrameNow)),
			0,
		})
	end

	it("stamps the first frame after a watchdog restart anew: a new flush owner starts a new server frame", function()
		restarted(false)
	end)

	it("stamps the first frame after a watchdog restart anew when it carries reference arguments", function()
		restarted(true)
	end)
end)
