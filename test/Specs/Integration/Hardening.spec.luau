--!nonstrict
-- These cases change grants and session state while records are in flight.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local Admin = Net.Define("IntegrationHardeningAdmin", {
	Kick = Net.Call(t.U8, t.U8),
	Report = Net.ToServer(t.U8),
	Banner = Net.ToClient(t.String(32)),
}, { Audience = "Granted" })
local Public = Net.Define("IntegrationHardeningPublic", {
	Ping = Net.ToServer(t.U8),
})

local adminRecord = Internal.BundleRecord(Admin)
local NAME = "IntegrationHardeningAdmin"

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function faces(sim, player)
	return Internal.Faces.Build(Harness.Client(sim, player), adminRecord, "Client")
end

local function memberStats(rt, path)
	return Runtime.Member(rt, adminRecord.ByPath[path]).Stats
end

local function try(sim, fn)
	local result
	sim.Spawn(function()
		result = fn()
	end)
	return function()
		return result
	end
end

describe("revoked define (REVOKE, control type 13)", function()
	local function granted(mode)
		local sim = track.Loopback(Admin, { Mode = mode or "Integrity", Players = 2, Defines = { Admin, Public } })
		local alice, bob = sim.Players[1], sim.Players[2]
		local server = Internal.Faces.Build(Harness.Server(sim), adminRecord, "Server")
		local reports = {}
		server.Kick.Handle(function(_, v)
			return v + 1
		end)
		server.Report.On(function(player, v)
			table.insert(reports, { player, v })
		end)
		sim.ServerNet.Server.Grant(alice, NAME)
		Harness.StepUntil(sim, function()
			return Harness.Client(sim, alice).DefinesByName[NAME].Acked
		end, 120, "alice acks the granted define")
		sim.Step(3)
		return sim, alice, bob, server, reports
	end

	it("fails the client's faces locally and never earns a strike, even while records are in flight", function()
		local sim, alice, _, server, reports = granted()
		local face = faces(sim, alice)
		local ok = try(sim, function()
			return face.Kick.Try(1)
		end)
		Harness.StepUntil(sim, ok, 120, "call before the revoke")
		expect(ok()).toEqual({ Ok = true, Value = 2 })
		face.Report.Fire(7)
		sim.Step(3)
		expect(#reports).toBe(1)

		-- Both records must be in flight when the server revokes the grant.
		face.Report.Fire(8)
		face.Report.Fire(9)
		local inFlight = try(sim, function()
			return face.Kick.Try(5)
		end)
		-- A resting server would send REVOKE before the client records leave.
		Harness.Server(sim).Sched.Air[AIR.RESTING] = false
		sim.ServerNet.Server.Revoke(alice, NAME)
		Harness.StepUntil(sim, inFlight, 600, "the call in flight settles")
		expect(inFlight().Ok).toBe(false)
		expect(inFlight().Error).toBe("Rejected")

		-- Once REVOKE arrives, Try must report the missing grant
		-- immediately without sending.
		local client = Harness.Client(sim, alice)
		expect((client.DefinesByName[NAME] :: any)._Revoked).toBe(true)
		local after = try(sim, function()
			return face.Kick.Try(1)
		end)
		-- The call settles without a single simulation step.
		expect(after()).never.toBeNil()
		expect(after().Ok).toBe(false)
		expect(after().Error).toBe("Rejected")
		local raised = try(sim, function()
			local okCall, failure = pcall(face.Kick.Invoke, 1)
			return { okCall, failure }
		end)
		expect(raised()[1]).toBe(false)
		local failure = raised()[2]
		expect(Net.IsCallFailure(failure)).toBe(true)
		expect(failure.Error).toBe("Rejected")
		expect(failure.Detail).toBe(
			`Signet: {NAME}.Kick.Invoke: {NAME} is not granted to this client any more (Net.Server.Revoke); nothing was sent. Grant it again on the server before using it.`
		)
		local sentBefore = memberStats(client, "Report").Sent
		for i = 1, 30 do
			-- Both hosts drop and count the event. Studio also raises the missing grant
			-- error as it does for the default OnInvalid policy.
			local fired, err = pcall(face.Report.Fire, i)
			expect(fired).toBe(not client.Studio)
			if not fired then
				expect((string.find(tostring(err), "is not granted to this client", 1, true))).never.toBeNil()
			end
		end
		expect(memberStats(client, "Report").Sent).toBe(sentBefore)
		expect((memberStats(client, "Report") :: any)._ByReason.NotGranted).toBe(30)
		sim.Run(5)
		expect(#reports).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
		expect(server ~= nil).toBe(true)
	end)

	it("stops server-to-client traffic of the define and skips its broadcasts on the revoked client", function()
		local sim, alice, bob, server = granted()
		local seen = {}
		faces(sim, alice).Banner.On(function(text)
			table.insert(seen, text)
		end)
		server.Banner.Fire(alice, "one")
		sim.Step(3)
		expect(seen).toEqual({ "one" })
		sim.ServerNet.Server.Revoke(alice, NAME)
		sim.Step(3)
		server.Banner.Fire(alice, "two")
		server.Banner.FireAll("three")
		sim.Run(1)
		expect(seen).toEqual({ "one" })
		local serverStats = memberStats(Harness.Server(sim), "Banner") :: any
		expect(serverStats._ByReason.NotGranted >= 1).toBe(true)
		expect(#sim.Violations(alice)).toBe(0)
		expect(#sim.Violations(bob)).toBe(0)
	end)

	it("a new Grant re-matches the define under a new slot and everything works again", function()
		local sim, alice, _, _, reports = granted()
		local session = Harness.Session(sim, alice)
		local oldSlot = session.SlotOf[Harness.Server(sim).DefinesByName[NAME]]
		sim.ServerNet.Server.Revoke(alice, NAME)
		sim.Step(3)
		sim.ServerNet.Server.Grant(alice, NAME)
		local client = Harness.Client(sim, alice)
		Harness.StepUntil(sim, function()
			return client.DefinesByName[NAME].Acked
		end, 120, "alice re-acks")
		sim.Step(3)
		local ds = client.DefinesByName[NAME]
		expect((ds :: any)._Revoked).toBeNil()
		expect(ds.Slot).never.toBe(oldSlot)
		local face = faces(sim, alice)
		local again = try(sim, function()
			return face.Kick.Try(41)
		end)
		Harness.StepUntil(sim, again, 120, "call after the new grant")
		expect(again()).toEqual({ Ok = true, Value = 42 })
		face.Report.Fire(3)
		sim.Step(3)
		expect(reports[#reports][2]).toBe(3)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("a Grant after many revokes tags its own manifest entry only, and revoked slots share one entry", function()
		local sim, alice = granted()
		local client = Harness.Client(sim, alice)
		local KeySchedule = require(ReplicatedStorage.Packages.Signet.Security.KeySchedule)
		local nameTag, tagged = KeySchedule.NameTag, 0
		KeySchedule.NameTag = function(...)
			tagged += 1
			return nameTag(...)
		end
		local ok, err = pcall(function()
			for _ = 1, 12 do
				sim.ServerNet.Server.Revoke(alice, NAME)
				sim.Step(2)
				tagged = 0
				sim.ServerNet.Server.Grant(alice, NAME)
				expect(tagged).toBe(1)
				Harness.StepUntil(sim, function()
					return client.DefinesByName[NAME].Acked
				end, 120, "alice re-acks")
			end
		end)
		KeySchedule.NameTag = nameTag
		if not ok then
			error(err, 0)
		end
		local manifest = client.Client.Manifest
		local slot = client.DefinesByName[NAME].Slot
		expect(slot).toBe(#manifest)
		expect(manifest[slot - 1]).toBe(manifest[slot - 2])
		local again = try(sim, function()
			return faces(sim, alice).Kick.Try(41)
		end)
		Harness.StepUntil(sim, again, 120, "call after the last grant")
		expect(again()).toEqual({ Ok = true, Value = 42 })
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("delivers nothing of a modified client that ignores REVOKE, and charges it for every record", function()
		local sim, alice, _, _, reports = granted()
		sim.ServerNet.Server.Revoke(alice, NAME)
		sim.Step(3)
		sim.Run(3)
		-- Simulate a client still using the ids from before REVOKE.
		local ds = Harness.Client(sim, alice).DefinesByName[NAME] :: any
		ds._Revoked = nil
		ds.Acked = true
		faces(sim, alice).Report.Fire(1)
		sim.Step(3)
		expect(#reports).toBe(0)
		-- A slow connection can leave an ordinary client in the same state, so this
		-- earns no violation.
		expect(#sim.Violations(alice)).toBe(0)
		local events = Buckets(Harness.PlayerState(sim, alice)).Events
		expect(events.Tokens).toBe(events.Cap - 1)
	end)

	it("works in every mode", function()
		for _, mode in Harness.Modes do
			local sim, alice = granted(mode)
			sim.ServerNet.Server.Revoke(alice, NAME)
			sim.Step(3)
			local result = try(sim, function()
				return faces(sim, alice).Kick.Try(1)
			end)
			expect(result().Error).toBe("Rejected")
			sim.Run(3)
			expect(#sim.Violations(alice)).toBe(0)
		end
	end)
end)

describe("a define the player was never granted (Studio smoke E#1)", function()
	it("counts every fire as Dropped.NotGranted (never Sent), explains it, and delivers once granted", function()
		for _, mode in Harness.Modes do
			local sim = track.Loopback(Admin, { Mode = mode, Players = 1, Defines = { Admin, Public } })
			local alice = sim.Players[1]
			local server = Internal.Faces.Build(Harness.Server(sim), adminRecord, "Server")
			local seen = {}
			faces(sim, alice).Banner.On(function(text)
				table.insert(seen, text)
			end)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "alice ready")
			for k = 1, 3 do
				server.Banner.Fire(alice, `secret {k}`)
			end
			sim.Run(1)
			local stats = sim.ServerNet.Stats().Definitions[`{NAME}.Banner`]
			expect(stats.Sent).toBe(0)
			expect(stats.BytesOut).toBe(0)
			expect(stats.Dropped.NotGranted).toBe(3)
			local why = Internal.Why.Report(Harness.Server(sim), `{NAME}.Banner`)
			expect((string.find(why, "NotGranted x3", 1, true))).never.toBeNil()
			expect((string.find(why, "Net.Server.Grant", 1, true))).never.toBeNil()
			expect(seen).toEqual({})

			sim.ServerNet.Server.Grant(alice, NAME)
			Harness.StepUntil(sim, function()
				return Harness.Client(sim, alice).DefinesByName[NAME].Acked
			end, 120, "alice acks the granted define")
			server.Banner.Fire(alice, "granted")
			Harness.StepUntil(sim, function()
				return #seen == 1
			end, 120, "the granted fire arrives")
			expect(seen).toEqual({ "granted" })
			stats = sim.ServerNet.Stats().Definitions[`{NAME}.Banner`]
			expect(stats.Sent).toBe(1)
			expect(stats.Dropped.NotGranted).toBe(3)
			expect(#sim.Violations(alice)).toBe(0)
		end
	end)
end)

describe("REHELLO window: a second backlog overflow inside the 60 s cooldown", function()
	local Moves = Net.Define("IntegrationHardeningMoves", {
		Move = Net.ToServer(t.U16, { RateLimit = "Input" }),
	})

	-- Stall the server while the client sends and registers a late define.
	local function stallAndLose(sim, alice, late, lateAt)
		local client = Harness.Client(sim, alice)
		local face = nil
		-- About 23 seconds of traffic admits 630 frames, defers 600 and loses the rest.
		sim.Stall(1400)
		for frame = 1, 1400 do
			sim.As(alice).Move.Fire(frame)
			if frame == lateAt then
				Runtime.Register(client, late)
				face = Internal.Faces.Build(client, late, "Client")
			end
			if face ~= nil then
				face.Shout.Fire(frame)
			end
			Harness.Frames(sim, 1)
		end
		return face
	end

	it("keeps an honest client strike-free until the deferred REHELLO re-keys it, then the define works", function()
		local LateA = Internal.BundleRecord(Net.Define("IntegrationHardeningLateA", { Shout = Net.ToServer(t.U16) }))
		local LateB = Internal.BundleRecord(Net.Define("IntegrationHardeningLateB", { Shout = Net.ToServer(t.U16) }))
		local sim = track.Loopback(Moves, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		Runtime.Register(server, LateA)
		Runtime.Register(server, LateB)
		sim.Step(2)
		local shouts = 0
		for _, late in { LateA, LateB } do
			Internal.Faces.Build(server, late, "Server").Shout.On(function()
				shouts += 1
			end)
		end
		local readies = {}
		sim.ServerNet.Server.OnReady(function(_, info)
			table.insert(readies, info)
		end)
		local function noHighStrikes()
			for _, v in sim.Violations(alice) do
				expect(v.Severity == "High" or v.Severity == "Critical").toBe(false)
			end
		end
		-- The first overflow prompts an immediate REHELLO and new keys.
		stallAndLose(sim, alice, LateA, 1350)
		Harness.StepUntil(sim, function()
			return #readies >= 1
		end, 60 * 30, "Ready after the first REHELLO")
		noHighStrikes()
		-- The second overflow falls inside the cooldown. Losing DEFINE_ACK must cause
		-- no strikes while REHELLO waits.
		local faceB = stallAndLose(sim, alice, LateB, 1350)
		local session = Harness.Session(sim, alice)
		local lostBefore = Harness.PlayerState(sim, alice).InboundLost
		-- The stalled frames arrive together and cause the second overflow. The backlog
		-- then drains at the refill rate.
		sim.Run(12)
		expect(Harness.PlayerState(sim, alice).InboundLost > lostBefore).toBe(true)
		expect(Harness.PlayerState(sim, alice).Inbound.Count).toBe(0)
		-- The cooldown still prevents a second rekey.
		expect(#readies).toBe(1)
		for _ = 1, 120 do
			faceB.Shout.Fire(1)
			Harness.Frames(sim, 1)
		end
		noHighStrikes()
		expect(session.Lossy).toBe(true)
		-- When the cooldown ends the deferred REHELLO starts a rekey. CONFIRM
		-- acknowledges LateB.
		Harness.StepUntil(sim, function()
			return #readies >= 2
		end, 60 * 90, "Ready after the deferred REHELLO")
		expect(readies[2].Rekeyed).toBe(true)
		expect(session.Lossy).toBe(false)
		local before = shouts
		faceB.Shout.Fire(2)
		sim.Step(3)
		expect(shouts).toBe(before + 1)
		noHighStrikes()
	end)
end)

describe("Net.Debug on a sim's RealmApi (sim.ServerNet.Debug / sim.ClientNet(p).Debug)", function()
	it("binds Why and Trace to that runtime", function()
		local sim = track.Loopback(Public, { Mode = "Integrity", Players = 1 })
		local alice = sim.Players[1]
		local server, client = Harness.Server(sim), Harness.Client(sim, alice)
		local serverDebug, clientDebug = sim.ServerNet.Debug, sim.ClientNet(alice).Debug
		expect(serverDebug).never.toBe(clientDebug)
		expect(sim.ServerNet.Debug).toBe(serverDebug)
		-- Trace must observe only its own runtime.
		local connection = clientDebug.Trace("IntegrationHardeningPublic.*")
		expect(connection.Connected).toBe(true)
		expect(client.Debug.Tap).never.toBeNil()
		expect(server.Debug == nil or server.Debug.Tap == nil).toBe(true)
		local why = Internal.Why
		local ms = Runtime.Member(client, Internal.BundleRecord(Public).ByPath.Ping)
		expect(why.TraceLine(client, "Out", nil, ms, "R", 2, 7)).toBe(
			"Signet trace: Out IntegrationHardeningPublic.Ping [R, 2 B]: 7"
		)
		sim.As(alice).Ping.Fire(7)
		sim.Step(2)
		connection:Disconnect()
		expect(client.Debug.Tap).toBeNil()
		-- Why must use that runtime's definitions and reject a non-path just as
		-- Net.Debug.Why does.
		expect(serverDebug.Why("IntegrationHardeningPublic.Ping")).toBe(
			"Signet: IntegrationHardeningPublic.Ping: no drops recorded"
				.. "\n  nothing on this server takes it yet: it waits for On, Once, Wait or Net.Iter"
		)
		expect(function()
			serverDebug.Why(42 :: any)
		end).toThrow('Signet: Net.Debug.Why expects a definition path ("Combat.Hit"), got number 42')
		expect(function()
			clientDebug.Trace(nil :: any)
		end).toThrow('Signet: Net.Debug.Trace expects a pattern ("Combat.*")')
	end)
end)
