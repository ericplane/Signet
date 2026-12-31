--!nonstrict
-- The safety pass checks idle sessions in slices so each session meets its deadline.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Flush = Fakes.Sched.Flush
local Stream = Fakes.Sched.Stream
local Const = Fakes.Const

Fakes.Hooks(JestGlobals)

local function beat(rt)
	Fakes.Advance(rt, 1 / 60)
	Flush.Heartbeat(rt, 1 / 60)
end

-- List and count ready players as Hold.BeginDrain and Session/Server do, then run a
-- full walk.
local function crowd(n)
	local rt = Fakes.Runtime("Server")
	local ds = Fakes.Define(rt)
	local S = rt.Sched
	local sessions = {}
	for i = 1, n do
		local session = Fakes.Session(rt, Fakes.Player())
		Fakes.Ack(session, ds)
		table.insert(S.SafeList, session)
		sessions[i] = session
	end
	S.ActivePlayers = n
	Flush.MarkDirty(rt)
	beat(rt)
	rt.Transport.Fired = {}
	return rt, sessions, ds
end

-- Simulate a writer that queues a control record without calling Flush.MarkDirty.
local function unmarked(session)
	Stream.AppendRaw(session.Ctrl, buffer.fromstring("\0\10\1"), 0, 3, nil, 0, 0, nil, 0)
end

local function sent(rt)
	local got = {}
	for _, call in Fakes.Fired(rt, "R") do
		got[call.Player] = (got[call.Player] or 0) + 1
	end
	rt.Transport.Fired = {}
	return got
end

-- Queue an unmarked record partway through the third pass. Count Heartbeats until the
-- chosen session sends it.
local function delay(n, which, phase)
	local rt, sessions = crowd(n)
	for _ = 1, 60 + phase do
		beat(rt)
	end
	rt.Transport.Fired = {}
	local session = sessions[which]
	unmarked(session)
	for f = 1, 61 do
		beat(rt)
		if sent(rt)[session.Player] then
			return f
		end
	end
	return math.huge
end

describe("the staggered safety pass", function()
	it("an unmarked record leaves within 30 Heartbeats at 1, 31 and 100 players, from every phase", function()
		for _, n in { 1, 31, 100 } do
			for _, which in { 1, n // 2 + 1, n } do
				local worst = 0
				for phase = 0, 29 do
					worst = math.max(worst, delay(n, which, phase))
				end
				expect(`{n} players, session {which}: {worst}`).toBe(`{n} players, session {which}: 30`)
			end
		end
	end)

	it("30 or fewer sessions: one walk of them all, 30 Heartbeats after the last full walk", function()
		local rt, sessions = crowd(30)
		for _, session in sessions do
			unmarked(session)
		end
		for _ = 1, 29 do
			beat(rt)
			expect(next(sent(rt))).toBeNil()
		end
		beat(rt)
		local got = sent(rt)
		for _, session in sessions do
			expect(got[session.Player]).toBe(1)
		end
	end)

	it("100 sessions: slices of 30 on the 4 Heartbeats ending 30 after the last full walk", function()
		for _, case in { { 1, 27 }, { 30, 27 }, { 31, 28 }, { 61, 29 }, { 91, 30 }, { 100, 30 } } do
			local rt, sessions = crowd(100)
			unmarked(sessions[case[1]])
			local frames = 0
			repeat
				beat(rt)
				frames += 1
			until next(sent(rt)) ~= nil or frames > 40
			expect(`session {case[1]}: {frames}`).toBe(`session {case[1]}: {case[2]}`)
		end
	end)

	it("a drained session found with work is marked: it is sent in that Heartbeat and the pass goes on", function()
		local rt, sessions = crowd(100)
		unmarked(sessions[2])
		unmarked(sessions[99])
		for _ = 1, 26 do
			beat(rt)
		end
		expect(next(sent(rt))).toBeNil()
		-- The first slice finds session 2 in time for this Heartbeat's walk of marked
		-- sessions.
		beat(rt)
		local got = sent(rt)
		expect(got[sessions[2].Player]).toBe(1)
		expect(got[sessions[99].Player]).toBeNil()
		expect(rt.Sched.SafeNext).toBe(31)
		for _ = 1, 2 do
			beat(rt)
			expect(next(sent(rt))).toBeNil()
		end
		-- The last slice ends when a full pass is due.
		beat(rt)
		expect(sent(rt)[sessions[99].Player]).toBe(1)
	end)

	it("a session holding records for an acknowledgement does not turn the pass into full walks", function()
		for _, which in { 1, 100 } do
			local rt, sessions, ds = crowd(100)
			local S = rt.Sched
			-- A client that requires a define late leaves a server queue waiting for
			-- acknowledgement.
			local ps = rt.PlayerStates[sessions[which].Player]
			ps.Holds[ds] = { Define = ds, Records = Stream.New(), Bytes = 0, CreatedAt = 0 }
			-- Only the second slice visits session 50, on Heartbeats 28, 58 and so on.
			-- An extra visit would reveal a full walk.
			local probe, walks = sessions[50], {}
			for f = 1, 120 do
				probe.BacklogBytes = 1
				beat(rt)
				if probe.BacklogBytes == 0 and f % 30 ~= 28 then
					table.insert(walks, f)
				end
			end
			expect(`holder {which}, full walks at: {table.concat(walks, ",")}`).toBe(`holder {which}, full walks at: `)
			expect(S.SafetyAt).toBe(math.huge)
			-- Another session's unmarked record must still leave within 30 Heartbeats
			-- while this queue waits.
			rt.Transport.Fired = {}
			local other = sessions[if which == 1 then 100 else 1]
			unmarked(other)
			local frames = 0
			repeat
				beat(rt)
				frames += 1
			until sent(rt)[other.Player] or frames > 40
			expect(frames <= 30).toBe(true)
		end
	end)

	it("sends a control-only REHELLO to a session that is not Est once, at 100 players", function()
		local rt, sessions = crowd(100)
		local session = sessions[70]
		session.State = "Await"
		session.RehelloPending = Const.Rehello.FlushError
		local frames = 0
		for f = 1, 120 do
			beat(rt)
			local got = sent(rt)
			frames += got[session.Player] or 0
			if f == 30 then
				expect(frames).toBe(1)
			end
		end
		expect(frames).toBe(1)
		expect(session.RehelloPending).toBeNil()
	end)

	it("skips a marked session (this Heartbeat's walk takes it) and one that left", function()
		local rt, sessions = crowd(100)
		for _ = 1, 26 do
			beat(rt)
		end
		local Fanout = Fakes.Sched.Fanout
		local ms = Fakes.Member(rt, { Define = Fakes.Define(rt), GlobalS2C = 3 })
		Fakes.Ack(sessions[5], ms.Define)
		Fanout.Fire(rt, ms, sessions[5].Player, 1)
		-- Simulate a session that Server.Close removes before the list catches up.
		rt.Sessions[sessions[6].Player] = nil
		unmarked(sessions[6])
		beat(rt)
		local got = sent(rt)
		expect(got[sessions[5].Player]).toBe(1)
		expect(got[sessions[6].Player]).toBeNil()
		expect(rt.Sched.SafeNext).toBe(31)
	end)

	it("PlayerRemoving unlists the session and keeps the pass under way in place", function()
		local rt, sessions = crowd(100)
		local S = rt.Sched
		for _ = 1, 27 do
			beat(rt)
		end
		expect(S.SafeNext).toBe(31)
		Fakes.Sched.Hold.PlayerRemoving(rt, sessions[3].Player)
		expect(#S.SafeList).toBe(99)
		expect(S.SafeNext).toBe(30)
		expect(S.SafeList[30]).toBe(sessions[31])
		Fakes.Sched.Hold.PlayerRemoving(rt, sessions[90].Player)
		expect(S.SafeNext).toBe(30)
		for _, session in S.SafeList do
			expect(session == sessions[3] or session == sessions[90]).toBe(false)
		end
	end)
end)
