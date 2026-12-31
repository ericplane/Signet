--!nonstrict
-- Only players with pending holds or manifest slots need an expiry walk.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Hold = require(ReplicatedStorage.Packages.Signet.Sched.Hold)
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T
local track = Harness.Tracker()

local Bundle = Net.Define("IdleWalkSpec", {
	Note = Net.ToClient(t.U16),
	Ping = Net.ToServer(t.U16),
})
-- Only the server registers this define after startup. No client requires it.
local Late = Net.Define("IdleWalkSpecLate", {
	Tell = Net.ToClient(t.U16),
})
local lateRecord = Internal.BundleRecord(Late)

describe("Hold.Expire over the players with something to expire", function()
	afterEach(function()
		track.Cleanup()
	end)

	-- An unacknowledged slot expires on the first eligible pass after its deadline.
	local function expiresOnBaseFrames(players, mode)
		local sim = track.Loopback(Bundle, { Players = players, Mode = mode })
		local server = Harness.Server(sim)
		sim.Step(2)
		-- Session/Server.SendDefines gives every session a slot to watch.
		Runtime.Register(server, lateRecord)
		local ds = server.DefinesByName.IdleWalkSpecLate
		local face = Internal.Faces.Build(server, lateRecord, "Server")
		face.Tell.Fire(sim.Players[1], 1)
		local state = server.Sched.Hold
		local sessions = {}
		for _, p in sim.Players do
			table.insert(sessions, Harness.Session(sim, p))
		end
		sim._MockNet.Dt = 0.1
		local passes, wrong = 0, 0
		local before = {}
		for _ = 1, 340 do
			local due = state.ExpireAt
			for _, session in sessions do
				before[session] = session.NotRequired[ds] == true
			end
			Harness.Frames(sim, 1)
			local now = server.FrameNow
			local ran = now >= due
			passes += if ran then 1 else 0
			for _, session in sessions do
				-- Release the slot on the first pass at least 30 seconds after EstAt.
				local due30 = ran and now - session.EstAt >= 30
				local released = session.NotRequired[ds] == true and not before[session]
				local pending = session.NotRequired[ds] ~= true
				if (released and not due30) or (pending and due30) then
					wrong += 1
				end
			end
		end
		expect(passes >= 30).toBe(true)
		expect(wrong).toBe(0)
		for _, session in sessions do
			expect(session.NotRequired[ds]).toBe(true)
		end
		expect(server.PlayerStates[sim.Players[1]].Holds[ds]).toBeNil()
		expect(next(state.Watch)).toBeNil()
		return sim, server
	end

	it("releases a slot nobody required on the recorded frames, with 1 player (Integrity)", function()
		expiresOnBaseFrames(1, "Integrity")
	end)

	it("releases a slot nobody required on the recorded frames, with 100 players (Off)", function()
		local sim, server = expiresOnBaseFrames(100, "Off")
		-- With no pending work an idle expiry pass must skip rt.Sessions entirely.
		local sessions = server.Sessions
		local walked = 0
		server.Sessions = setmetatable({}, {
			__index = sessions,
			__iter = function()
				walked += 1
				return next, sessions
			end,
		})
		Hold.Expire(server, server.Sched.Hold.ExpireAt + 1)
		server.Sessions = sessions
		expect(walked).toBe(0)
		expect(#sim.Violations(sim.Players[1])).toBe(0)
	end)

	it("a define announced after 30 s has its own 30 s to be acknowledged (Session/Server's writer)", function()
		local sim = track.Loopback(Bundle, { Players = 3, Mode = "Off" })
		local server = Harness.Server(sim)
		-- After the first clock jump, 310 frames of 0.1 seconds cover 31 seconds.
		sim._MockNet.Dt = 0.1
		sim.Run(31)
		expect(next(server.Sched.Hold.Watch)).toBeNil()
		Runtime.Register(server, lateRecord)
		local ds = server.DefinesByName.IdleWalkSpecLate
		for _, p in sim.Players do
			expect(server.Sched.Hold.Watch[p]).toBe(true)
		end
		sim.Run(1.1)
		for _, p in sim.Players do
			expect(Harness.Session(sim, p).NotRequired[ds]).toBeNil()
			expect(server.Sched.Hold.Watch[p]).toBe(true)
		end
		sim.Run(30.5)
		for _, p in sim.Players do
			expect(Harness.Session(sim, p).NotRequired[ds]).toBe(true)
		end
		expect(next(server.Sched.Hold.Watch)).toBeNil()
	end)

	it(
		"a slot in a joining player's Welcome that its client never requires is released after 30 s (the Welcome's writer)",
		function()
			local sim = track.Loopback(Bundle, { Players = 1, Mode = "Off" })
			local server = Harness.Server(sim)
			Runtime.Register(server, lateRecord)
			local ds = server.DefinesByName.IdleWalkSpecLate
			sim._MockNet.Dt = 0.1
			sim.Run(31)
			expect(next(server.Sched.Hold.Watch)).toBeNil()
			-- The late define appears in the joiner's Welcome even though no records
			-- follow for it.
			local joiner = sim.AddPlayer()
			expect(server.Sched.Hold.Watch[joiner]).toBe(true)
			local session = Harness.Session(sim, joiner)
			expect(session.SlotOf[ds]).never.toBeNil()
			sim.Run(29)
			expect(session.NotRequired[ds]).toBeNil()
			sim.Run(2.5)
			expect(session.NotRequired[ds]).toBe(true)
			expect(next(server.Sched.Hold.Watch)).toBeNil()
		end
	)

	it("a departed player leaves every list and set (31 players, a hold and a mark in place)", function()
		local sim = track.Loopback(Bundle, { Players = 31, Mode = "Off" })
		local server = Harness.Server(sim)
		Runtime.Register(server, lateRecord)
		local face = Internal.Faces.Build(server, lateRecord, "Server")
		local leaver = sim.Players[7]
		face.Tell.Fire(leaver, 1)
		sim.Server.Note.Fire(leaver, 2)
		local listed = false
		for _, session in server.Sched.SafeList do
			listed = listed or session.Player == leaver
		end
		expect(listed).toBe(true)
		expect(server.Sched.Hold.Watch[leaver]).toBe(true)
		sim.RemovePlayer(leaver)
		for _, session in server.Sched.SafeList do
			expect(session.Player == leaver).toBe(false)
		end
		expect(#server.Sched.SafeList).toBe(30)
		expect(server.Sched.Hold.Watch[leaver]).toBeNil()
		expect(Harness.Leaks(server, leaver)).toEqual({})
		sim.Step(40)
		expect(Harness.Leaks(server, leaver)).toEqual({})
	end)
end)
