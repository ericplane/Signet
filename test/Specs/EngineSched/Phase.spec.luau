--!nonstrict
-- Check how PHASE samples guide a steady client's choice of Heartbeat. Advance the
-- clock each Heartbeat and test the full exchange with a server 3.8 ms away.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Signet = ReplicatedStorage.Packages.Signet
local Phase = require(Signet.Sched.Phase)
local Tab = require(Signet.Sched.Tab)
local Defaults = require(Signet.Core.Defaults)

local Caps = Defaults.Caps
local S = Tab.Slots
local P = 1 / 60
local MISS = Caps.PhaseMissStep
local T0 = 1.7e9 + 0.0004 -- typical GetServerTimeNow magnitude in seconds
-- A clock just minutes into a server's life keeps these sums accurate to a microsecond.
local S0 = 1000.0004

local function near(a: number, b: number, tolerance: number?)
	if math.abs(a - b) > (tolerance or 2e-4) then
		expect(a).toBe(b)
	end
end

-- Record frame seq at sentAt. A zero target means the timer sent it. With how unset the
-- frame is judged. An extra frame is counted separately. Both asks and probes set WROTE
-- because they carry PHASE_ASK.
local function send(ph, seq: number, sentAt: number, target: number, how: string?)
	ph[S.WROTE] = how == "ask" or how == "probe"
	Phase.Sent(ph, seq, sentAt, target, how == "extra" or how == "probe", how == "probe")
end

local function record(ph, seq: number, received: number, doubles: number?, now: number?)
	Phase.OnRecord(ph, seq % 256, Phase.Stamp(received), doubles or 0, now or 0)
end

-- Start with fresh samples at the chosen frame rate and receive steps on the grid
-- through S0.
local function steady(aim: number, lo: number?, fps: number?)
	local ph = Phase.New()
	ph[S.SAMPLES], ph[S.AIM], ph[S.LO], ph[S.GRID], ph[S.ANSWERED] = 1, aim, lo or aim - P, S0, 0
	for _ = 1, 8 do
		Phase.Frame(ph, 1 / (fps or 250))
	end
	send(ph, 0, S0 - 1, 0, "ask") -- first ask starts the rings
	ph[S.LASTSEQ] = 0
	return ph
end

-- Give Phase.Due one period of timer credit or none. A spare mirror can fund a probe
-- and a full one can fund a second frame. The clock defaults to the latest PHASE time.
local MIRROR = {
	spare = { Tokens = 55, Last = 0, Rate = 0, Cap = 60 },
	full = { Tokens = 60, Last = 0, Rate = 0, Cap = 60 },
}
local function due(ph, at: number, fresh: boolean, urgent: boolean, credit: boolean, mirror: string?, now: number?)
	local frames = if mirror then MIRROR[mirror] else nil
	return Phase.Due(ph, at, now or ph[S.ANSWERED], fresh, urgent, if credit then P else 0, frames)
end
-- A phase flush needs both fresh samples and a fast client at the given clock time.
local function usable(ph, now: number): boolean
	return due(table.clone(ph), S0, true, false, true, nil, now) ~= Phase.STALE
end

describe("Phase.Sent", function()
	it("records nothing before the first ask, and the ask with the frame that carries it", function()
		local ph = Phase.New()
		Phase.Sent(ph, 1, T0, 0, true, false)
		expect(next(ph[S.SENTAT])).toBeNil()
		ph[S.ASKDUE], ph[S.WROTE] = true, true
		Phase.Sent(ph, 2, T0 + 1, T0 + 1.004, false, false)
		Phase.Sent(ph, 3, T0 + 1, T0 + 1.004, true, false) -- later frame in the same flush
		expect({ ph[S.ASKDUE], ph[S.WROTE], ph[S.ASKAT] }).toEqual({ false, false, T0 + 1 })
		expect({ ph[S.SENTAT][3], ph[S.TARGET][3], ph[S.EXTRA][3], ph[S.ASKED][3] }).toEqual({
			T0 + 1,
			T0 + 1.004,
			0,
			2,
		})
		expect({ ph[S.EXTRA][4], ph[S.ASKED][4], ph[S.SEQ] }).toEqual({ 1, -1, 3 })
		expect(ph[S.SENTAT][2]).toBe(0)
		-- A probe needs its own mark while it waits for PHASE.
		ph[S.ASKDUE], ph[S.WROTE] = true, true
		Phase.Sent(ph, 4, T0 + 2, T0 + 2.002, true, true)
		expect({ ph[S.EXTRA][5], ph[S.ASKED][5], ph[S.PROBING], ph[S.PROBED] }).toEqual({ 2, 4, true, T0 + 2 })
	end)

	it("leaves the ask to a later frame when the one that left carries none (a kept frame went first)", function()
		local ph = Phase.New()
		send(ph, 1, T0, 0, "ask")
		ph[S.ASKDUE] = true
		Phase.Sent(ph, 2, T0 + 1, T0 + 1.004, false, false)
		expect({ ph[S.ASKDUE], ph[S.ASKAT], ph[S.ASKED][3], ph[S.EXTRA][3] }).toEqual({ true, T0, -1, 0 })
		-- Without an ask, even a probe flush sends only an extra frame and expects no
		-- PHASE.
		Phase.Sent(ph, 3, T0 + 2, T0 + 2.002, true, true)
		expect({ ph[S.ASKDUE], ph[S.EXTRA][4], ph[S.PROBING], ph[S.PROBED] }).toEqual({ true, 1, false, -math.huge })
	end)

	it("lets no frame ask while an earlier one of its seq8 has an ask out", function()
		local ph = Phase.New()
		expect(Phase.MayAsk(ph, 1, S0)).toBe(true) -- before the first ask starts the rings
		send(ph, 1, S0, 0, "ask")
		send(ph, 2, S0, 0, "ask")
		for seq = 3, 256 do
			send(ph, seq, S0 + seq * 0.001, 0)
		end
		expect({ Phase.MayAsk(ph, 256, S0 + 0.3), Phase.MayAsk(ph, 257, S0 + 0.3) }).toEqual({ true, false })
		expect(Phase.MayAsk(ph, 258, S0 + 0.3)).toBe(false)
		-- The server answers in order, so a reply for frame 2 rules out a later reply
		-- for frame 1.
		record(ph, 2, S0 + 0.012)
		expect({ Phase.MayAsk(ph, 257, S0 + 0.3), Phase.MayAsk(ph, 258, S0 + 0.3) }).toEqual({ true, true })
		-- An unanswered ask expires one minute after its own frame leaves. Neither a
		-- later frame that reuses its seq8 without asking nor another seq8's ask can
		-- extend that minute.
		send(ph, 257, S0 + 0.3, 0, "ask")
		send(ph, 258, S0 + 30, 0, "ask")
		send(ph, 513, S0 + 40, 0)
		expect({ Phase.MayAsk(ph, 769, S0 + 60.29), Phase.MayAsk(ph, 769, S0 + 60.31) }).toEqual({ false, true })
		expect(Phase.MayAsk(ph, 770, S0 + 60.31)).toBe(false)
	end)
end)

describe("Phase.OnRecord", function()
	it("ignores a PHASE no frame asked for, and a lead outside -0.5 .. 2 s", function()
		local ph = Phase.New()
		record(ph, 9, T0)
		expect(ph[S.SAMPLES]).toBe(0)
		send(ph, 9, T0, 0, "ask")
		record(ph, 9, T0 + 2.5)
		-- The reply identifies frame 9 but its lead is outside the sample range.
		expect({ ph[S.SAMPLES], ph[S.LASTSEQ], ph[S.OWED] }).toEqual({ 0, 9, 1 })
		send(ph, 10, T0, 0, "ask")
		record(ph, 10, T0 - 0.6)
		send(ph, 11, T0, 0) -- no ask on this frame
		record(ph, 11, T0 + 0.01)
		record(ph, 12, T0) -- frame never sent
		expect({ ph[S.SAMPLES], ph[S.LASTSEQ] }).toEqual({ 0, 10 })
		-- Both endpoints count as valid leads. Test -0.5 and 2 seconds to the stamp's
		-- 0.1 ms precision.
		for _, case in { { -5000, 1 }, { -5001, 0 }, { 20000, 1 }, { 20001, 0 } } do
			local edge = Phase.New()
			send(edge, 1, T0, 0, "ask")
			Phase.OnRecord(edge, 1, (Phase.Stamp(T0) + case[1]) % 16777216, 0, 0)
			expect(`{case[1]}: {edge[S.SAMPLES]}`).toBe(`{case[1]}: {case[2]}`)
		end
		-- The server sends neither a duplicate PHASE nor a reply older than the latest
		-- answer.
		send(ph, 13, T0, 0, "ask")
		send(ph, 14, T0, 0, "ask")
		record(ph, 14, T0 + 0.01)
		local aim = ph[S.AIM]
		record(ph, 14, T0 + 0.02)
		record(ph, 13, T0 + 0.03)
		expect({ ph[S.SAMPLES], ph[S.AIM], ph[S.LASTSEQ] }).toEqual({ 1, aim, 14 })
	end)

	it("takes a PHASE for the frame that asked for it, not for a later frame of its seq8", function()
		-- The mirror permits 257 frames in a quarter second at one event per frame. By
		-- the first reply, frame 257 owns seq8 1. Its timestamp is only 0.26 seconds
		-- newer, so the lead limits of -0.5 to 2 seconds alone would accept the wrong
		-- sample.
		local ph = steady(0.004, 0.002)
		ph[S.SAMPLES], ph[S.ANSWERED] = 3, 50
		send(ph, 1, S0 + 1, S0 + 1.0045, "ask")
		for seq = 2, 257 do
			send(ph, seq, S0 + 1 + seq * 0.001, S0 + 1.0045 + seq * 0.001, "extra")
		end
		record(ph, 1, S0 + 1.0045, 0, 51)
		expect({ ph[S.SAMPLES], ph[S.AIM], ph[S.LO], ph[S.GRID], ph[S.ANSWERED] }).toEqual({ 3, 0.004, 0.002, S0, 50 })
		expect({ ph[S.LASTSEQ], ph[S.OWED] }).toEqual({ 1, 1 })
		-- With only 255 later frames the first frame still owns its entry.
		local kept = steady(0.004, 0.002)
		send(kept, 1, S0 + 1, S0 + 1.0045, "ask")
		for seq = 2, 256 do
			send(kept, seq, S0 + 1 + seq * 0.001, S0 + 1.0045 + seq * 0.001, "extra")
		end
		record(kept, 1, S0 + 1.0045, 0, 51)
		expect(kept[S.SAMPLES]).toBe(2)
		near(kept[S.GRID], S0 + 1.0045, 1e-6)
	end)

	it("counts no misses once more than 256 frames left since the PHASE before: the rings hold no more", function()
		local ph = steady(0.004, 0.002)
		for seq = 1, 256 do
			send(ph, seq, S0 + seq * P, S0 + seq * P + 0.0045, if seq == 256 then "ask" else nil)
		end
		-- All 256 frames fit in the rings. Of 9 misses, only 4 can move AIM at once.
		record(ph, 256, S0 + 256 * P + 0.0045, 9)
		near(ph[S.AIM], 0.004 + 4 * MISS, 1e-9)
		local aim, hold = ph[S.AIM], ph[S.HOLD]
		for seq = 257, 513 do
			send(ph, seq, S0 + seq * P, S0 + seq * P + 0.0045, if seq == 513 then "ask" else nil)
		end
		-- After 257 frames, frame 513 occupies frame 257's slot.
		record(ph, 513, S0 + 513 * P + 0.0045, 9)
		expect({ ph[S.AIM], ph[S.HOLD], ph[S.SAMPLES] }).toEqual({ aim, hold, 3 })
		-- The asking frame can survive while earlier entries in its interval are lost.
		-- The server counts those extra frames, but their slots now describe judged
		-- frames.
		local burst = steady(0.004, 0.002)
		for seq = 1, 10 do
			send(burst, seq, S0 + 1 + seq * 0.001, S0 + 1.0045 + seq * 0.001, if seq == 10 then "ask" else "extra")
		end
		for seq = 11, 265 do
			send(burst, seq, S0 + 1.3 + seq * 0.001, S0 + 1.3045 + seq * 0.001)
		end
		record(burst, 10, S0 + 1.0145, 8)
		expect({ burst[S.AIM], burst[S.HOLD], burst[S.SAMPLES] }).toEqual({ 0.004, -math.huge, 2 })
	end)

	it("starts from the first lead, and again after PhaseStale seconds without a PHASE", function()
		local ph = Phase.New()
		send(ph, 1, T0, 0, "ask")
		record(ph, 1, T0 + 0.0123, 9, 100)
		expect(ph[S.SAMPLES]).toBe(1)
		-- This frame reaches the step with 0.0123 seconds of lead but arrives after the
		-- preceding step, one period earlier.
		near(ph[S.AIM], 0.0123)
		near(ph[S.LO], 0.0123 - P)
		near(ph[S.GRID], T0 + 0.0123)
		expect(ph[S.LASTSEQ]).toBe(1)
		-- The 9 doubles before the first sample say nothing about misses.
		expect(ph[S.HOLD]).toBe(-math.huge)
		-- Narrow the interval with a probe, then wait long enough for the next sample
		-- to start over.
		send(ph, 2, T0 + 1 - 0.004, T0 + 1, "probe")
		record(ph, 2, T0 + 1, 1, 101)
		expect(ph[S.AIM] < 0.009).toBe(true)
		send(ph, 3, T0 + 9, 0, "ask")
		record(ph, 3, T0 + 9.011, 0, 101 + Caps.PhaseStale)
		near(ph[S.AIM], 0.011)
		near(ph[S.LO], 0.011 - P)
	end)

	it("ends a miss's probe hold with the quiet stretch: the first sample after it starts over", function()
		local ph = Phase.New()
		send(ph, 1, T0, 0, "ask")
		record(ph, 1, T0 + 0.0123, 0, 100)
		ph[S.HOLD] = T0 + 1 -- simulate a missed flush
		send(ph, 2, T0 + 2, 0, "ask")
		record(ph, 2, T0 + 2.011, 0, 102)
		-- A sample within PhaseStale preserves the hold.
		expect(ph[S.HOLD]).toBe(T0 + 1)
		send(ph, 3, T0 + 6, 0, "ask")
		record(ph, 3, T0 + 6.011, 0, 102 + Caps.PhaseStale)
		expect(ph[S.HOLD]).toBe(-math.huge)
	end)

	it("reads the u24 stamp across its wrap", function()
		local ph = Phase.New()
		-- Start 10 units below 2^24 so a receive stamp 30 units later wraps to 20.
		local base = math.floor(T0 * 1e4 / 16777216) * 16777216
		local sentAt = (base + 16777216 - 10) / 1e4
		send(ph, 4, sentAt, 0, "ask")
		expect(Phase.Stamp(sentAt)).toBe(16777206)
		Phase.OnRecord(ph, 4, 20, 0, 0)
		near(ph[S.AIM], 0.003, 1e-6)
	end)

	it("a probe on time moves Aim halfway to PhaseMissStep above its lead, and the next flushes ask", function()
		local ph = steady(0.010, 0.002)
		send(ph, 1, S0 + 1 - 0.004, S0 + 1, "probe")
		-- The probe shares the server frame with its flush, accounting for one double.
		record(ph, 1, S0 + 1, 1)
		near(ph[S.AIM], (0.010 + 0.004 + MISS) / 2, 1e-6)
		near(ph[S.LO], 0.002, 1e-9)
		-- Each of the next 8 flushes must ask.
		expect({ ph[S.PROBING], ph[S.TRIALS], ph[S.HOLD] }).toEqual({ false, 8, -math.huge })
		send(ph, 2, S0 + 2 - 0.004, S0 + 2, "probe")
		record(ph, 2, S0 + 2, 1)
		near(ph[S.AIM], (0.007125 + 0.00425) / 2, 1e-6)
		-- A probe that cannot move AIM should start no trial.
		ph[S.TRIALS] = 0
		local aim = ph[S.AIM]
		send(ph, 3, S0 + 3 - (aim - 0.0001), S0 + 3, "probe")
		record(ph, 3, S0 + 3, 1)
		expect(ph[S.AIM]).toBe(aim)
		expect(ph[S.TRIALS]).toBe(0)
	end)

	it("a probe that missed raises Lo, and Aim stays PhaseMissStep above it", function()
		local ph = steady(0.0031, 0.002)
		send(ph, 1, S0 + 1 - 0.003, S0 + 1, "probe")
		record(ph, 1, S0 + 1 + P, 0) -- one server frame late
		near(ph[S.LO], 0.003, 1e-6)
		near(ph[S.AIM], 0.003 + MISS, 1e-6)
		-- A missed probe must leave the flush hold alone.
		expect(ph[S.HOLD]).toBe(-math.huge)
		-- The next frame meets the probe in that server frame, so the double is already
		-- accounted for.
		send(ph, 2, S0 + 1 + P - 0.006, S0 + 1 + P)
		send(ph, 3, S0 + 1 + 2 * P - 0.006, S0 + 1 + 2 * P, "ask")
		local aim = ph[S.AIM]
		record(ph, 3, S0 + 1 + 2 * P, 1)
		expect(ph[S.AIM]).toBe(aim)
	end)

	it("a probe on time at a lead known to miss lowers Lo, further with each in a row", function()
		local ph = steady(0.0045, 0.004)
		send(ph, 1, S0 + 1 - 0.0038, S0 + 1, "probe")
		record(ph, 1, S0 + 1, 1)
		near(ph[S.LO], 0.0038 - MISS, 1e-6)
		near(ph[S.AIM], (0.0045 + 0.0038 + MISS) / 2, 1e-6)
		send(ph, 2, S0 + 2 - 0.0035, S0 + 2, "probe")
		record(ph, 2, S0 + 2, 1)
		near(ph[S.LO], 0.0035 - 2 * MISS, 1e-6)
		-- A miss ends the run of successful probes.
		send(ph, 3, S0 + 3 - 0.0031, S0 + 3, "probe")
		record(ph, 3, S0 + 3 + P, 0)
		near(ph[S.LO], 0.0031, 1e-6)
		expect(ph[S.REACH]).toBe(MISS)
	end)

	it("moves Aim by the server's misses less the client's extra frames, four at most; on time it stays", function()
		local ph = steady(0.004, 0.002)
		-- All 60 frames reach their targets. AIM should stay fixed.
		local at = S0 + 1
		for seq = 1, 59 do
			send(ph, seq, at + seq * P, at + seq * P + 0.0045)
		end
		send(ph, 60, at + 60 * P, at + 60 * P + 0.0045, "ask")
		record(ph, 60, at + 60 * P + 0.0045, 0)
		expect({ ph[S.AIM], ph[S.LO] }).toEqual({ 0.004, 0.002 })
		-- Of 4 doubles over 10 frames, one comes from an extra frame in a flush. That
		-- leaves 3 misses.
		for seq = 61, 69 do
			send(ph, seq, at + seq * P, at + seq * P + 0.0045, if seq == 65 then "extra" else nil)
		end
		send(ph, 70, at + 70 * P, at + 70 * P + 0.0045, "ask")
		record(ph, 70, at + 70 * P + 0.0045, 4)
		near(ph[S.AIM], 0.004 + 3 * MISS, 1e-9)
		near(ph[S.LO], 0.004 + 2 * MISS, 1e-9) -- last lead that missed
		expect(ph[S.HOLD]).toBe(at + 70 * P) -- probes on hold
		expect(ph[S.TRIALS]).toBe(8) -- one ask per flush for 8 flushes
		-- Probes at or below LO should run half as often.
		expect(ph[S.RETESTS]).toBe(10)
		-- One PHASE can move AIM by only 4 steps for 9 misses. Further asks let later
		-- flushes report the rest.
		for seq = 71, 79 do
			send(ph, seq, at + seq * P, at + seq * P + 0.0045)
		end
		send(ph, 80, at + 80 * P, at + 80 * P + 0.0045, "ask")
		local aim = ph[S.AIM]
		record(ph, 80, at + 80 * P + 0.0045, 9)
		near(ph[S.AIM], aim + 4 * MISS, 1e-9)
	end)

	it("doubles Retest with each PHASE that tells of a miss, up to 320 seconds", function()
		local ph = steady(0.004, 0.002)
		local retests = {}
		for seq = 1, 7 do
			local target = S0 + seq * P
			send(ph, seq, target - 0.0045, target, "ask")
			record(ph, seq, target + P, 0, seq * P) -- one server frame late
			table.insert(retests, ph[S.RETESTS])
		end
		expect(retests).toEqual({ 10, 20, 40, 80, 160, 320, 320 })
	end)

	it("a sampled frame that landed a server frame late is a miss, once: the next frame's double is owed", function()
		local ph = steady(0.004, 0.002)
		send(ph, 1, S0 + 1 - 0.0045, S0 + 1, "ask")
		record(ph, 1, S0 + 1 + P, 0)
		near(ph[S.AIM], 0.004 + MISS, 1e-9)
		local aim = ph[S.AIM]
		send(ph, 2, S0 + 1 + P - 0.0045, S0 + 1 + P)
		send(ph, 3, S0 + 1 + 2 * P - 0.0045, S0 + 1 + 2 * P, "ask")
		record(ph, 3, S0 + 1 + 2 * P, 1)
		expect(ph[S.AIM]).toBe(aim)
		-- Only one double is owed. Another counts as a miss.
		send(ph, 4, S0 + 1 + 3 * P - 0.0045, S0 + 1 + 3 * P)
		send(ph, 5, S0 + 1 + 4 * P - 0.0045, S0 + 1 + 4 * P, "ask")
		record(ph, 5, S0 + 1 + 4 * P, 1)
		near(ph[S.AIM], aim + MISS, 1e-9)
	end)

	it("returns the misses it found when it takes a sample, nil when it takes none (Net.Stats().Phase)", function()
		local function answer(ph, seq: number, received: number, doubles: number?)
			return Phase.OnRecord(ph, seq % 256, Phase.Stamp(received), doubles or 0, 0)
		end
		-- An unsolicited reply, an invalid lead or a duplicate yields no sample. The
		-- first valid sample cannot attribute earlier doubles to misses.
		local first = Phase.New()
		expect(answer(first, 9, T0)).toBe(nil)
		send(first, 9, T0, 0, "ask")
		expect(answer(first, 9, T0 + 2.5)).toBe(nil)
		send(first, 10, T0, 0, "ask")
		expect(answer(first, 10, T0 + 0.0123, 9)).toBe(0)
		expect(answer(first, 10, T0 + 0.0124, 9)).toBe(nil)
		-- Reject leads below -0.5 seconds and replies older than the last answer. After
		-- 256 frames the ring slots belong to a newer frame.
		send(first, 11, T0, 0, "ask")
		expect(answer(first, 11, T0 - 0.6)).toBe(nil)
		send(first, 12, T0, 0, "ask")
		send(first, 13, T0, 0, "ask")
		expect(answer(first, 13, T0 + 0.004)).toBe(0)
		expect(answer(first, 12, T0 + 0.004)).toBe(nil)
		send(first, 14, T0, 0, "ask")
		for seq = 15, 270 do
			send(first, seq, T0, 0)
		end
		expect(answer(first, 14, T0 + 0.004)).toBe(nil)
		-- Start on time. Of 4 doubles, one is an extra frame. The next 9 doubles all
		-- count as misses even though AIM moves only 4 steps.
		local ph = steady(0.004, 0.002)
		local at = S0 + 1
		send(ph, 1, at + P, at + P + 0.0045, "ask")
		expect(answer(ph, 1, at + P + 0.0045)).toBe(0)
		for seq = 2, 20 do
			local how = if seq == 10 or seq == 20 then "ask" elseif seq == 5 then "extra" else nil
			send(ph, seq, at + seq * P, at + seq * P + 0.0045, how)
			if how == "ask" then
				expect(`frame {seq}: {answer(ph, seq, at + seq * P + 0.0045, if seq == 10 then 4 else 9)}`).toBe(
					`frame {seq}: {if seq == 10 then 3 else 9}`
				)
			end
		end
		-- Count a sample one server frame late once. Its meeting with the following
		-- frame accounts for the next double.
		local late = steady(0.004, 0.002)
		send(late, 1, S0 + 1 - 0.0045, S0 + 1, "ask")
		expect(answer(late, 1, S0 + 1 + P)).toBe(1)
		send(late, 2, S0 + 1 + P - 0.0045, S0 + 1 + P)
		send(late, 3, S0 + 1 + 2 * P - 0.0045, S0 + 1 + 2 * P, "ask")
		expect(answer(late, 3, S0 + 1 + 2 * P, 1)).toBe(0)
	end)

	it("takes a frame that landed a server frame early as a bound only: its doubles are not misses", function()
		local ph = steady(0.012, 0.001)
		-- The frame targets S0 + 1 + P but arrives at S0 + 1. All 5 doubles could come
		-- from early arrivals meeting previous frames.
		send(ph, 1, S0 + 1 - 0.003, S0 + 1 + P, "ask")
		record(ph, 1, S0 + 1, 5)
		near(ph[S.AIM], (0.012 + 0.003 + MISS) / 2, 1e-6)
		expect(ph[S.HOLD]).toBe(-math.huge)
		near(ph[S.GRID], S0 + 1, 1e-6)
		-- A lead more than one server period above a possible success can land early.
		-- Doubles in that interval cannot reliably identify misses.
		local wide = steady(0.020, 0.001)
		for seq = 1, 5 do
			send(wide, seq, S0 + seq * P - 0.022, S0 + seq * P)
		end
		send(wide, 6, S0 + 6 * P - 0.022, S0 + 6 * P, "ask")
		record(wide, 6, S0 + 6 * P, 3)
		expect({ wide[S.AIM], wide[S.HOLD] }).toEqual({ 0.020, -math.huge })
	end)

	it("follows a quarter of a receive step's lateness, and all of one that came early", function()
		local ph = steady(0.004, 0.002)
		send(ph, 1, S0 + 1 - 0.0045, S0 + 1, "ask")
		record(ph, 1, S0 + 1 + 0.001) -- server step 1 ms late
		near(ph[S.GRID], S0 + 1 + 0.00025, 1e-6)
		-- A delay within the same server frame still counts as on time.
		expect(ph[S.AIM]).toBe(0.004)
		send(ph, 2, S0 + 2 - 0.0045, S0 + 2, "ask")
		record(ph, 2, S0 + 2 - 0.001)
		near(ph[S.GRID], S0 + 2 - 0.001, 1e-6)
	end)

	it("on a steady client whose frames divide the server's, a probe on time lets Aim below its lead", function()
		-- At 240 FPS the Heartbeats keep their positions in each server frame. Waiting
		-- for the probed lead is enough.
		local ph = steady(0.009, 0.001, 240)
		send(ph, 1, S0 + 1 - 0.005, S0 + 1, "probe")
		record(ph, 1, S0 + 1, 1)
		near(ph[S.AIM], (0.009 + 0.005 - 0.0001) / 2, 1e-6)
		for seq = 2, 8 do
			send(ph, seq, S0 + seq - 0.005, S0 + seq, "probe")
			record(ph, seq, S0 + seq, 1)
		end
		expect(ph[S.AIM] < 0.005).toBe(true)
		-- A missed flush identifies its own lead as LO and puts AIM above it.
		send(ph, 9, S0 + 9 - 0.005, S0 + 9, "ask")
		record(ph, 9, S0 + 9 + P, 0)
		near(ph[S.LO], 0.005, 1e-6)
		near(ph[S.AIM], 0.005 + MISS, 1e-6)
	end)
end)

-- Queue new records every dt seconds for the requested duration and return the flushes.
local function run(ph, from: number, dt: number, seconds: number)
	local flushes = {}
	local t = from
	while t < from + seconds do
		Phase.Frame(ph, dt)
		if due(ph, t, true, false, true) == Phase.FLUSH then
			table.insert(flushes, { At = t, Step = ph[S.FLUSHING], Ask = ph[S.ASKDUE] })
			ph[S.ASKDUE] = false
		end
		t += dt
	end
	return flushes
end

describe("Phase.Due", function()
	it("flushes a steady stream once per server frame, on the last Heartbeat before the cutoff", function()
		local ph = steady(0.003)
		run(ph, S0 + 0.0011, 1 / 240, 1) -- let the density settle
		local flushes = run(ph, S0 + 1.0011, 1 / 240, 2)
		expect(#flushes >= 119 and #flushes <= 121).toBe(true)
		for k, f in flushes do
			-- Target the next step this Heartbeat can reach and the following one would
			-- miss.
			expect(f.Step > 0).toBe(true)
			expect(f.At <= f.Step - 0.003 + 1e-6).toBe(true)
			expect(f.At + 1 / 240 > f.Step - 0.003 - 1e-6).toBe(true)
			if k > 1 then
				near(f.Step - flushes[k - 1].Step, P, 1e-6)
			end
		end
	end)

	it("leaves a sparse stream to the timer", function()
		local ph = steady(0.003)
		local t = S0 + 0.0011
		for k = 0, 600 do
			Phase.Frame(ph, 1 / 240)
			if k % 24 == 0 then -- one record every 0.1 seconds
				expect(due(ph, t, true, false, true, "spare")).toBe(Phase.SPARSE)
			end
			t += 1 / 240
		end
		-- A sparse stream needs no PHASE request.
		expect(ph[S.ASKDUE]).toBe(false)
	end)

	it(
		"counts a pause as that many idle server frames: a dense stream that stopped is sparse a second later",
		function()
			-- Count Heartbeats with new records per server frame. There are 4 at 240
			-- FPS and 80 at 4,800 FPS.
			local function stopped(dens)
				local ph = steady(0.003)
				run(ph, S0 + 0.0011, 1 / 240, 1)
				-- Stop after a complete server frame with all its records sent.
				ph[S.DENS], ph[S.WINN], ph[S.WAITING] = dens, dens, 0
				Phase.Frame(ph, 1 / 240)
				return ph
			end
			for _, dens in { 4, 80 } do
				local what = due(stopped(dens), S0 + 2.0011, true, false, true)
				expect(`{dens} a frame: {what}`).toBe(`{dens} a frame: {Phase.SPARSE}`)
			end
			expect(due(stopped(4), S0 + 1.0011 + 3 * P, true, false, true)).never.toBe(Phase.SPARSE)
		end
	)

	it("hands a stream that thins to one Heartbeat with records a server frame back to the timer", function()
		local ph = steady(0.003)
		local t, flushed = S0 + 0.0011, 0
		for k = 0, 1199 do
			Phase.Frame(ph, 1 / 240)
			-- Supply records every Heartbeat for one second, then every fourth
			-- Heartbeat.
			if k < 240 or k % 4 == 0 then
				local what = due(ph, t, true, false, true)
				if what == Phase.FLUSH then
					flushed += 1
				end
				if k >= 480 then
					expect(what).toBe(Phase.SPARSE)
				end
			end
			t += 1 / 240
		end
		-- Check that Phase handles the stretch with records on every Heartbeat.
		expect(flushed >= 55).toBe(true)
	end)

	it(
		"counts a pause at 120 FPS too: two Heartbeats with records a server frame are sparse a quarter second later",
		function()
			-- Two busy Heartbeats per server frame count as dense. After a pause the
			-- timer should take the first record.
			local ph = steady(0.003, nil, 120)
			local t = S0 + 0.0011
			for _ = 1, 240 do
				Phase.Frame(ph, 1 / 120)
				due(ph, t, true, false, true)
				t += 1 / 120
			end
			expect(ph[S.DENS] > 1.9).toBe(true)
			for _ = 1, 30 do -- a quarter second without records
				Phase.Frame(ph, 1 / 120)
				t += 1 / 120
			end
			Phase.Frame(ph, 1 / 120)
			expect(due(ph, t, true, false, true)).toBe(Phase.SPARSE)
			expect(ph[S.DENS] < 1).toBe(true)
		end
	)

	it("averages the client's frame time: frames of 3 and 12 ms in turn keep it usable", function()
		local ph = steady(0.003)
		local count = 0
		for k = 1, 400 do
			Phase.Frame(ph, if k % 2 == 0 then 0.003 else 0.012)
			if usable(ph, ph[S.ANSWERED]) then
				count += 1
			end
		end
		expect(count).toBe(400)
	end)

	it("after a long client frame sends the records that missed their server frame at once, unjudged", function()
		local ph = steady(0.003)
		run(ph, S0 + 0.0011, 1 / 240, 1)
		-- Find a Heartbeat that waits, then move just past its cutoff.
		local t = S0 + 1.0011
		local waited
		for _ = 1, 8 do
			Phase.Frame(ph, 1 / 240)
			local what = due(ph, t, true, false, true)
			if what == Phase.WAIT and ph[S.WAITING] ~= 0 then
				waited = ph[S.WAITING]
				break
			end
			t += 1 / 240
		end
		expect(waited).never.toBeNil()
		t = waited - 0.003 + 0.0005 -- 0.5 ms past the cutoff
		expect(due(ph, t, true, false, true)).toBe(Phase.LATE)
		expect(ph[S.FLUSHING]).toBe(0)
		-- The following server frame still needs its own aimed flush.
		local own
		for _ = 1, 8 do
			t += 1 / 240
			if due(ph, t, true, false, true) == Phase.FLUSH then
				own = ph[S.FLUSHING]
				break
			end
		end
		expect(own).never.toBeNil()
		near(own, waited + P, 1e-6)
	end)

	-- As in FlushClient, learn each frame's length at its Heartbeat and call Frame
	-- before Due. Collect on-time flushes and count late ones.
	local function drive(ph, from: number, seconds: number, dtOf: (number) -> number)
		local flushes, late = {}, 0
		local t, k = from, 0
		while t < from + seconds do
			k += 1
			local dt = dtOf(k)
			t += dt
			Phase.Frame(ph, dt)
			local what = due(ph, t, true, false, true)
			if what == Phase.LATE then
				late += 1
			elseif what == Phase.FLUSH then
				table.insert(flushes, { At = t, Step = ph[S.FLUSHING], Dt = ph[S.DT] })
			end
		end
		return flushes, late
	end

	it("predicts from the longest recent frame: the 240 FPS pattern's long frame makes no batch late", function()
		-- Double one frame in 24. A prediction based only on the average would wait
		-- through the cutoff and send a server frame late.
		local ph = steady(0.003)
		local function pattern(k: number): number
			return if k % 24 == 0 then 2 / 240 else 1 / 240
		end
		drive(ph, S0 + 0.0011, 1, pattern)
		local flushes, late = drive(ph, S0 + 1.0011, 4, pattern)
		expect(late).toBe(0)
		expect(#flushes >= 235 and #flushes <= 241).toBe(true)
		for k, f in flushes do
			expect(f.At <= f.Step - 0.003 + 1e-6).toBe(true) -- no flush past its cutoff
			if k > 1 then
				near(f.Step - flushes[k - 1].Step, P, 1e-6) -- one flush per server frame
			end
		end
	end)

	it("forgets long frames once they stop: even frames flush on the last Heartbeat before the cutoff", function()
		local ph = steady(0.003)
		drive(ph, S0 + 0.0011, 1, function(k: number)
			return if k % 24 == 0 then 2 / 240 else 1 / 240
		end)
		local even = function()
			return 1 / 240
		end
		-- The longest recent frame takes about 140 frames to decay by half.
		local _, settleLate = drive(ph, S0 + 1.0011, 2, even)
		local flushes, late = drive(ph, S0 + 3.0011, 1, even)
		expect(settleLate + late).toBe(0)
		expect(#flushes >= 59).toBe(true)
		for _, f in flushes do
			expect(f.At <= f.Step - 0.003 + 1e-6).toBe(true)
			-- The next Heartbeat would miss the cutoff.
			expect(f.At + 1 / 240 > f.Step - 0.003 - 1e-6).toBe(true)
		end
	end)

	it("caps that prediction at twice the averaged frame: after a hitch it flushes at most one frame early", function()
		local ph = steady(0.003)
		drive(ph, S0 + 0.0011, 1, function()
			return 1 / 240
		end)
		local flushes, late = drive(ph, S0 + 1.0011, 1, function(k: number)
			return if k == 1 then 0.05 else 1 / 240 -- one 50 ms frame before steady frames resume
		end)
		expect(late <= 1).toBe(true) -- one cutoff may fall inside the hitch
		expect(#flushes >= 55).toBe(true)
		for _, f in flushes do
			expect(f.At <= f.Step - 0.003 + 1e-6).toBe(true)
			-- The flush should wait until the cutoff lies within twice the average
			-- frame time, even after a 50 ms frame.
			expect(f.At + 2 * f.Dt > f.Step - 0.003 - 1e-6).toBe(true)
		end
	end)

	it("takes a hitch as twice the averaged frame at most, so the longest frame decays from there", function()
		local ph = Phase.New()
		for _ = 1, 100 do
			Phase.Frame(ph, 1 / 240)
		end
		Phase.Frame(ph, 0.1) -- one 100 ms frame
		near(ph[S.DTMAX], 2 * ph[S.DT], 1e-9)
		-- Another long frame should leave the recent maximum at least as high as its
		-- decayed value.
		for _ = 1, 30 do
			Phase.Frame(ph, 1 / 240)
		end
		local was = ph[S.DTMAX]
		Phase.Frame(ph, 0.03)
		expect(ph[S.DTMAX] >= 0.99 * was).toBe(true)
		-- The capped maximum falls below twice the settled average in about a second.
		-- Starting at 100 ms would take over two seconds.
		for _ = 1, 260 do
			Phase.Frame(ph, 1 / 240)
		end
		expect(ph[S.DTMAX] < 2 * ph[S.DT]).toBe(true)
	end)

	it("waits while the timer's credit is short, and Net.Flush() flushes at once", function()
		local ph = steady(0.003)
		run(ph, S0 + 0.0011, 1 / 240, 1)
		local t = S0 + 1.0011
		local last = ph[S.LASTTARGET]
		for _ = 1, 12 do
			expect(due(ph, t, true, false, false)).toBe(Phase.WAIT)
			t += 1 / 240
		end
		expect(ph[S.LASTTARGET]).toBe(last)
		-- Request a flush on the first Heartbeat of a server frame, well before its
		-- cutoff.
		expect(due(ph, t, true, true, true)).toBe(Phase.FLUSH)
		local urgent = ph[S.FLUSHING]
		expect(urgent > 0).toBe(true)
		-- This server frame already has its flush. Later Heartbeats must wait for the
		-- following frame's target.
		local nextFlush
		for _ = 1, 12 do
			t += 1 / 240
			if due(ph, t, true, false, true) == Phase.FLUSH then
				nextFlush = ph[S.FLUSHING]
				break
			end
		end
		expect(nextFlush).never.toBeNil()
		near(nextFlush, urgent + P, 1e-6)
	end)

	it("is usable with a fresh sample on a client with more Heartbeats than server frames only", function()
		local ph = Phase.New()
		Phase.Frame(ph, 1 / 240)
		expect(usable(ph, 10)).toBe(false) -- no sample yet
		ph[S.SAMPLES], ph[S.ANSWERED] = 1, 9
		expect(usable(ph, 10)).toBe(true)
		expect(usable(ph, 9 + Caps.PhaseStale)).toBe(false) -- sample expired
		for _, case in { { 120, true }, { 100, true }, { 90, true }, { 67, true }, { 65, false }, { 60, false } } do
			local at = Phase.New()
			at[S.SAMPLES], at[S.ANSWERED] = 1, 9
			Phase.Frame(at, 1 / case[1])
			expect(`{case[1]} FPS: {usable(at, 10)}`).toBe(`{case[1]} FPS: {case[2]}`)
		end
	end)

	it("Frame says when a client has stayed slow: 64 Heartbeats in a row at most one a server frame", function()
		-- FlushClient checks Frame before consulting Due.
		local ph = Phase.New()
		for k = 1, 63 do
			expect(Phase.Frame(ph, 1 / 60)).toBe(true)
			expect(ph[S.SLOWED]).toBe(k)
		end
		expect(Phase.Frame(ph, 1 / 60)).toBe(false)
		-- The count resets when the average drops below one server period divided by
		-- 1.1.
		local back = 0
		repeat
			back += 1
		until Phase.Frame(ph, 1 / 250) or back > 100
		expect({ back < 20, ph[S.SLOWED], ph[S.DT] < 1 / 66 }).toEqual({ true, 0, true })
		-- At 250 FPS a 120 ms frame pushes the average over the limit for just one
		-- Heartbeat. Phase should continue.
		for _ = 1, 100 do
			Phase.Frame(ph, 1 / 250)
		end
		expect(Phase.Frame(ph, 0.12)).toBe(true)
		expect(ph[S.SLOWED]).toBe(1)
		expect(Phase.Frame(ph, 1 / 250)).toBe(true)
		expect(Phase.Frame(ph, 1 / 250)).toBe(true)
		expect(ph[S.SLOWED]).toBe(0)
	end)

	it("asks with the timer's flush while no PHASE is fresh, a steady stream on a fast client only", function()
		local ph = Phase.New()
		local t, asked = S0, {}
		for k = 1, 500 do
			Phase.Frame(ph, 1 / 250)
			t += 1 / 250
			expect(due(ph, t, true, false, true, "spare")).toBe(Phase.STALE)
			if k % 4 == 0 and ph[S.ASKDUE] then -- one timer flush per period
				table.insert(asked, t)
				send(ph, k, t, 0, "ask")
			end
		end
		-- Expect an ask as soon as the stream is steady, then one every quarter second
		-- until PHASE arrives.
		expect(#asked >= 7 and #asked <= 8).toBe(true)
		expect(asked[1] - S0 < 0.2).toBe(true)
		for k = 2, #asked do
			expect(asked[k] - asked[k - 1] >= 0.25).toBe(true)
		end
		-- Neither a sparse stream nor a client at 60 FPS should ask.
		local sparse, slow = Phase.New(), Phase.New()
		t = S0
		for k = 1, 500 do
			t += 1 / 250
			Phase.Frame(sparse, 1 / 250)
			Phase.Frame(slow, 1 / 60)
			if k % 24 == 0 then
				due(sparse, t, true, false, true, "spare")
			end
			due(slow, S0 + k / 60, true, false, true, "spare")
		end
		expect({ sparse[S.ASKDUE], slow[S.ASKDUE] }).toEqual({ false, false })
	end)

	it("asks with a steady stream's flush once a PhaseEvery, and with each flush of a trial", function()
		local ph = steady(0.003)
		run(ph, S0 + 0.0011, 1 / 240, 1)
		ph[S.ASKAT] = S0 + 1
		local asks = {}
		local t = S0 + 1.0011
		while t < S0 + 4.6 do
			Phase.Frame(ph, 1 / 240)
			if due(ph, t, true, false, true) == Phase.FLUSH then
				if ph[S.ASKDUE] then
					table.insert(asks, t)
				end
				send(ph, #asks, t, ph[S.FLUSHING], if ph[S.ASKDUE] then "ask" else nil)
			end
			t += 1 / 240
		end
		expect(#asks).toBe(3)
		for k = 2, 3 do
			expect(asks[k] - asks[k - 1] >= Caps.PhaseEvery and asks[k] - asks[k - 1] < Caps.PhaseEvery + 2 * P).toBe(
				true
			)
		end
		ph[S.TRIALS] = 3
		local flushes = run(ph, t, 1 / 240, 0.1)
		expect({ flushes[1].Ask, flushes[2].Ask, flushes[3].Ask, flushes[4].Ask }).toEqual({ true, true, true, false })
		expect(ph[S.TRIALS]).toBe(0)
	end)

	-- Run a steady 250 FPS stream without replies. Record flushes and probes as
	-- FlushClient does and return each probe's time and remaining lead with the flush
	-- count. In the lean case each flush spends a period, leaving two Heartbeats short
	-- of timer credit.
	local function probes(ph, seconds: number, lean: boolean, spare: boolean)
		local out, flushes, seq, short = {}, 0, 0, 0
		local t = S0 + 1.0011
		while t < S0 + 1 + seconds do
			Phase.Frame(ph, 1 / 250)
			local what = due(ph, t, true, false, short == 0, if spare then "spare" else nil)
			short = math.max(0, short - 1)
			if what == Phase.FLUSH or what == Phase.PROBE then
				seq += 1
				if what == Phase.PROBE then
					table.insert(out, { At = t, Left = ph[S.FLUSHING] - t })
				else
					flushes += 1
					short = if lean then 2 else 0
				end
				send(
					ph,
					seq,
					t,
					ph[S.FLUSHING],
					if what == Phase.PROBE then "probe" elseif ph[S.ASKDUE] then "ask" else nil
				)
			end
			t += 1 / 250
		end
		return out, flushes
	end

	it("probes between Lo and Aim beside a server frame's flush, one at a time", function()
		local ph = steady(0.006, 0.001)
		run(ph, S0 + 0.0011, 1 / 250, 1)
		local sent, flushes = probes(ph, 1.2, false, true)
		-- The first probe can leave without PHASE. Each unanswered probe delays the
		-- next by PROBE_WAIT, or 0.5 seconds.
		expect(#sent).toBe(3)
		expect(sent[1].At < S0 + 1.1).toBe(true)
		expect(sent[2].At - sent[1].At >= 0.5 and sent[3].At - sent[2].At >= 0.5).toBe(true)
		for _, probe in sent do
			-- The lead must exceed LO and still let an on-time probe move AIM.
			expect(probe.Left > 0.001 + 1e-4 and probe.Left < 0.006 - MISS - 1e-4).toBe(true)
		end
		-- Probes must leave the stream's regular flushes running.
		expect(flushes >= 71 and flushes <= 73).toBe(true)
		expect(ph[S.PROBING]).toBe(true)
	end)

	it("sends a probe due on the Heartbeat of the next server frame's flush instead of that flush", function()
		-- A first sample delayed by a server frame can put AIM a frame too high. If the
		-- next flush always goes first, no probe can bring AIM back down.
		local function stuck()
			local ph = steady(0.0161, -0.00057, 144)
			ph[S.DENS], ph[S.WINB], ph[S.LASTTARGET], ph[S.HOLD] = 4, S0 + 1, S0 + 1, -math.huge
			return ph
		end
		local ph = stuck()
		-- This step already has its flush. A 6 ms lead lies below the midpoint between
		-- zero and AIM.
		local at = S0 + 1 - 0.006
		-- The next Heartbeat falls past the following flush's cutoff.
		expect(at + 1 / 144 > S0 + 1 + P - ph[S.AIM]).toBe(true)
		expect(due(ph, at, true, false, true, "spare")).toBe(Phase.PROBE)
		expect({ ph[S.FLUSHING], ph[S.LASTTARGET], ph[S.ASKDUE] }).toEqual({ S0 + 1, S0 + 1, true })
		-- A probe cannot displace Net.Flush() or run without room in the frame mirror.
		for _, urgent in { true, false } do
			local plain = stuck()
			expect(due(plain, at, true, urgent, true, if urgent then "spare" else nil)).toBe(Phase.FLUSH)
			expect(plain[S.LASTTARGET]).toBe(S0 + 1 + P)
		end
	end)

	it("waits through a rare long frame: the next Heartbeat is read at the frame time 49 in 50 stay under", function()
		-- At 250 FPS with one 8 ms frame in 100, the recent maximum is 8 ms but the
		-- next frame takes 4.
		local function client(longEvery: number)
			local ph = steady(0.004, 0.003)
			for k = 1, 2000 do
				Phase.Frame(ph, if k % longEvery == 0 then 0.008 else 0.004)
			end
			ph[S.DENS], ph[S.WINB], ph[S.LASTTARGET] = 4, S0 + 1, S0 + 1
			return ph
		end
		-- With 6 ms until the cutoff for the step after S0 + 1, a 4 ms frame still
		-- fits.
		local at = S0 + 1 + P - 0.004 - 0.006
		local rare = client(100)
		expect(rare[S.DTMAX] > 0.0075 and rare[S.DTQ] < 0.0045).toBe(true)
		expect(due(rare, at, true, false, true)).toBe(Phase.WAIT)
		-- With one long frame in 20, flush immediately as the longest frame would
		-- require.
		local often = client(20)
		expect(often[S.DTQ] > 0.0075).toBe(true)
		expect(due(often, at, true, false, true)).toBe(Phase.FLUSH)
	end)

	it("reads the next Heartbeat at the averaged frame once the longest recent one has decayed below it", function()
		local function at(left: number): number
			local ph = steady(0.004, 0.003, 125)
			ph[S.DT], ph[S.DTMAX], ph[S.DTQ] = 0.008, 0.0076, 0.0082
			ph[S.DENS], ph[S.WINB], ph[S.LASTTARGET] = 4, S0 + 1, S0 + 1
			return due(ph, S0 + 1 + P - 0.004 - left, true, false, true)
		end
		expect({ at(0.0078), at(0.0081) }).toEqual({ Phase.FLUSH, Phase.WAIT })
	end)

	it("takes records on every Heartbeat for a steady stream on a client of 66 to 109 FPS too", function()
		-- Supply records at the chosen interval and check whether any Heartbeat still
		-- needs the timer once density settles.
		local function served(fps: number, every: number): boolean
			local ph = steady(0.004, nil, fps)
			local sparse, at = 0, S0 + 0.0011
			for k = 1, 240 do
				at += 1 / fps
				Phase.Frame(ph, 1 / fps)
				local what = due(ph, at, k % every == 0, false, true)
				sparse += if k > 120 and what == Phase.SPARSE then 1 else 0
			end
			return sparse == 0
		end
		for _, fps in { 70, 75, 90, 100, 108 } do
			expect({ fps, served(fps, 1), served(fps, 2) }).toEqual({ fps, true, false })
		end
		-- Above that range a steady stream needs 1.5 busy Heartbeats per server frame.
		expect({ served(130, 1), served(150, 2), served(240, 2) }).toEqual({ true, false, true })
	end)

	it("picks the first Heartbeat at or past the middle of (Lo, Aim), or the last one above Lo", function()
		-- This step already has its flush. Vary the remaining lead with too little
		-- timer credit for anything except a probe.
		local function at(aim: number, lo: number, left: number): number
			local ph = steady(aim, lo)
			-- Count a steady stream through this step.
			ph[S.DENS], ph[S.WINB], ph[S.LASTTARGET] = 4, S0 + 1 + P, S0 + 1
			return due(ph, S0 + 1 - left, true, false, false, "spare")
		end
		-- With LO at 1 ms and AIM at 9 ms, 7 ms is above the midpoint. The next
		-- Heartbeat still has 3 ms, above LO, so wait.
		expect(at(0.009, 0.001, 0.007)).toBe(Phase.WAIT)
		expect(at(0.009, 0.001, 0.003)).toBe(Phase.PROBE)
		expect(at(0.009, 0.001, 0.005)).toBe(Phase.PROBE)
		-- With LO at 4 ms, waiting reduces 7.5 ms to 3.5 ms, below LO. Probe at 7.5 ms.
		expect(at(0.009, 0.004, 0.0075)).toBe(Phase.PROBE)
		-- A lead at or above AIM or a step already past rules out a probe.
		expect(at(0.009, 0.001, 0.009)).toBe(Phase.WAIT)
		expect(at(0.009, 0.001, -0.001)).toBe(Phase.WAIT)
		-- Even below the midpoint, a lead less than PhaseMissStep below AIM cannot
		-- lower it.
		expect(at(0.004 + 1.6 * MISS, 0.004, 0.004 + 0.7 * MISS)).toBe(Phase.WAIT)
		expect(at(0.004 + 2.6 * MISS, 0.004, 0.004 + 0.7 * MISS)).toBe(Phase.PROBE)
	end)

	it("leaves no probe without a spare frame, for PROBE_HOLD after a miss, or where it could not move Aim", function()
		local function fresh(aim: number, lo: number)
			local ph = steady(aim, lo)
			run(ph, S0 + 0.0011, 1 / 250, 1)
			return ph
		end
		expect(#(probes(fresh(0.006, 0.001), 1, false, false))).toBe(0)
		local held = fresh(0.006, 0.001)
		held[S.HOLD] = S0 - 8 -- 1 second left after a miss 9 seconds ago
		local after = probes(held, 2, false, true)
		expect(#after > 0 and after[1].At > S0 + 2).toBe(true)
		-- When AIM is just PhaseMissStep above LO, no intermediate lead can move it.
		local closed = fresh(0.003, 0.003 - MISS)
		-- A recent probe at or below LO also prevents a retest.
		closed[S.PROBED] = S0 + 1
		expect(#(probes(closed, 2, false, true))).toBe(0)
	end)

	it("leaves no probe above Lo on a client whose frames divide the server's while Aim is at its floor", function()
		-- At 240 FPS a probe can leave above AIM minus its pad. With AIM only
		-- PhaseMissStep above LO, success would start a trial without changing either
		-- bound.
		local function at(aim: number, lo: number, left: number): number
			local ph = steady(aim, lo, 240)
			ph[S.DENS], ph[S.WINB], ph[S.LASTTARGET] = 4, S0 + 1 + P, S0 + 1
			return due(ph, S0 + 1 - left, true, false, false, "spare")
		end
		expect(at(0.0039 + MISS, 0.0039, 0.0041)).toBe(Phase.WAIT)
		-- A margin of 0.1 ms or less above the floor still rules out a probe.
		expect(at(0.0039 + MISS + 0.00005, 0.0039, 0.0041)).toBe(Phase.WAIT)
		-- More room above the floor lets the same Heartbeat probe.
		expect(at(0.0039 + MISS + 0.0005, 0.0039, 0.0041)).toBe(Phase.PROBE)
	end)

	it("a second frame: once a flushed server frame, on its last Heartbeat, with a full frame mirror", function()
		-- Occasional long frames cause early flushes. With surplus credit, later
		-- records can leave in a second frame on the last Heartbeat the average
		-- predicts will reach the step. The regular flushes must be identical either
		-- way. Even frames already flush at the last opportunity.
		local patterns = {
			d75 = function(k: number) -- one frame in 24 takes twice as long
				return if k % 24 == 0 then 2 / 240 else 1 / 240
			end,
			-- Alternate 6 and 2 ms so neither frame length equals the average.
			alternate = function(k: number)
				return if k % 2 == 0 then 0.006 else 0.002
			end,
			-- Make one frame in 10 last 12 ms. The usual 4 ms frames are shorter than
			-- the average.
			hitch = function(k: number)
				return if k % 10 == 0 then 0.012 else 0.004
			end,
			even = function()
				return 1 / 240
			end,
		}
		local function go(surplus: boolean, pattern: string)
			local ph = steady(0.003)
			local flushes, seconds = {}, {}
			local t, k = S0 + 0.0011, 0
			while t < S0 + 3 do
				k += 1
				local dt = patterns[pattern](k)
				t += dt
				Phase.Frame(ph, dt)
				local what = due(ph, t, true, false, true, if surplus then "full" else nil)
				if what == Phase.FLUSH then
					table.insert(flushes, `{t} {ph[S.FLUSHING]}`)
				elseif what == Phase.SECOND then
					local last = string.split(flushes[#flushes], " ")
					table.insert(seconds, { At = t, Step = ph[S.FLUSHING], Dt = ph[S.DT], After = tonumber(last[1]) })
					expect({ ph[S.SECONDED], ph[S.LASTTARGET] }).toEqual({ ph[S.FLUSHING], tonumber(last[2]) })
				end
			end
			return flushes, seconds
		end
		for _, pattern in { "d75", "alternate", "hitch" } do
			local flushes, seconds = go(true, pattern)
			expect(`{pattern}: {#seconds > 20}`).toBe(`{pattern}: true`)
			for k, f in seconds do
				-- The second frame must follow the early flush and still reach its
				-- target. The next Heartbeat at the average rate would miss.
				expect(f.At > f.After).toBe(true)
				expect(f.At <= f.Step - 0.003 + 1e-6).toBe(true)
				expect(f.At + f.Dt > f.Step - 0.003 - 1e-6).toBe(true)
				if k > 1 then
					expect(f.Step > seconds[k - 1].Step).toBe(true) -- at most one per server frame
				end
			end
			local plain, none = go(false, pattern)
			expect(#none).toBe(0)
			expect(plain).toEqual(flushes)
		end
		local _, even = go(true, "even")
		expect(#even).toBe(0)
	end)

	it("probes at or below Lo once a Retest, and needs no credit of the timer's", function()
		local ph = steady(0.006, 0.006 - MISS)
		run(ph, S0 + 0.0011, 1 / 250, 1)
		ph[S.PROBED] = S0 - 3.9
		local sent = probes(ph, 0.6, true, true)
		expect(#sent).toBe(1) -- 5 seconds after the previous probe
		expect(sent[1].At >= S0 + 1.1).toBe(true)
		expect(sent[1].Left <= 0.006 - MISS + 1e-4).toBe(true)
	end)
end)

describe("Phase against a server", function()
	-- Send steadily at 250 FPS with frame times varying by 5%. The server receives at
	-- 60 Hz after the chosen delay and PHASE arrives 8 ms after each sampled step. The
	-- timer flushes once per period until the first reply. Return judged misses, probe
	-- count and AIM after one second and at the end.
	local function against(delay: number, seconds: number, seed: number)
		local ph = Phase.New()
		local t, seq, lastStep, doubles = S0, 0, -1, 0
		local inbox, late, sentProbes, aimAt1 = {}, 0, 0, nil
		local sinceTimer = 0
		local function leave(target: number, extra: boolean, probe: boolean)
			seq += 1
			local asked = ph[S.ASKDUE] and Phase.MayAsk(ph, seq, t)
			ph[S.WROTE] = asked
			Phase.Sent(ph, seq, t, target, extra or probe, probe)
			local step = math.ceil((t + delay - S0) / P - 1e-9)
			if step == lastStep then
				doubles += 1
			end
			lastStep = step
			local received = S0 + step * P
			if probe then
				sentProbes += 1
			elseif target ~= 0 and not extra and received > target + P / 2 then
				late += 1
			end
			if asked or seq == 1 then
				table.insert(inbox, { At = received + 0.008, Seq = seq, Received = received, Doubles = doubles })
				doubles = 0
			end
		end
		-- The server's unsolicited PHASE creates the state. Start with a steady stream.
		ph[S.ASKDUE] = true
		while t < S0 + seconds do
			seed = (seed * 1103515245 + 12345) % 2147483648
			local dt = 0.004 * (0.95 + 0.1 * seed / 2147483648)
			t += dt
			Phase.Frame(ph, dt)
			while inbox[1] ~= nil and inbox[1].At <= t do
				local r = table.remove(inbox, 1)
				Phase.OnRecord(ph, r.Seq % 256, Phase.Stamp(r.Received), r.Doubles, t)
			end
			sinceTimer += dt
			local what = due(ph, t, true, false, true, "spare", t)
			if what == Phase.STALE or what == Phase.SPARSE then
				if sinceTimer >= P then
					sinceTimer = 0
					leave(0, true, false)
				end
			elseif what == Phase.FLUSH or what == Phase.LATE then
				leave(ph[S.FLUSHING], what == Phase.LATE, false)
			elseif what == Phase.PROBE then
				leave(ph[S.FLUSHING], false, true)
			end
			if aimAt1 == nil and t >= S0 + 1 then
				aimAt1 = ph[S.AIM]
			end
		end
		return late, sentProbes, aimAt1, ph[S.AIM]
	end

	it("finds the lead within a second by probes alone: no frame of a flush misses", function()
		for seed = 1, 12 do
			local late, sent, aimAt1, aim = against(0.0038, 4, seed * 7919)
			local line = string.format(
				"seed %d: late %d, Aim %.2f ms at 1 s and %.2f at 4 s",
				seed,
				late,
				aimAt1 * 1e3,
				aim * 1e3
			)
			if late > 0 or aimAt1 < 0.0038 or aimAt1 > 0.0038 + 0.0008 or aim < 0.0038 or aim > 0.0038 + 0.0008 then
				expect(line).toBe("no frame late, Aim 3.8 to 4.6 ms")
			end
			expect(sent >= 3 and sent <= 40).toBe(true)
		end
	end)

	it("at any delay up to several server frames", function()
		for _, delay in { 0.0005, 0.012, 0.031, 0.0755 } do
			local late, _, _, aim = against(delay, 4, 31)
			expect(
				string.format("%.1f ms: late %d, Aim +%.2f ms", delay * 1e3, late, (aim - delay) * 1e3 // 0.01 * 0.01)
			).toBe(
				string.format(
					"%.1f ms: late 0, Aim +%.2f ms",
					delay * 1e3,
					math.clamp((aim - delay) * 1e3 // 0.01 * 0.01, 0, 0.8)
				)
			)
		end
	end)
end)
