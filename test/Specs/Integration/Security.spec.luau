--!nonstrict
-- The gate must refuse invalid traffic without penalising honest players. These cases
-- also check which records reach a player after a grant or revocation.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Records = require(Signet.Wire.Records)
local Flush = require(Signet.Sched.Flush)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)
local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("IntegrationSecurity", {
	Aim = Net.ToServer(t.Float(-1, 1, 1 / 1024)),
	Speed = Net.ToServer(t.F32),
	Name = Net.ToServer(t.String(8)),
	Hit = Net.ToServer({ target = t.Instance.BasePart, damage = t.U16 }),
	Pick = Net.ToServer(t.Enum("Red", "Green", "Blue")),
	Ping = Net.ToServer(t.U8),
	Bulk = Net.ToServer(t.U16, { RateLimit = { PerSecond = 600, Burst = 1200 } }),
	Slow = Net.ToServer(t.U8, { RateLimit = { PerSecond = 5, Burst = 5 } }),
	Note = Net.ToClient(t.U8),
	Fly = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
})

local Admin = Net.Define("IntegrationSecurityAdmin", {
	Kick = Net.Call(t.U8, t.U8),
	Banner = Net.ToClient(t.String(32)),
}, { Audience = "Granted" })

-- Compare a Guard refusal with a low-severity InstancePolicy violation on a reference
-- that requires Owner = "Self".
local Strikes = Net.Define("IntegrationSecurityStrikes", {
	Shot = Net.ToServer(t.U8),
	Mine = Net.ToServer(t.Ref(t.Instance.BasePart, { Owner = "Self" })),
})

-- Shooters aim at the last position they see, even if the target has moved.
local Range = Net.Define("IntegrationSecurityGriefing", {
	Shoot = Net.ToServer({ target = t.Instance.BasePart, at = t.Vector3() }, { RateLimit = "Action" }),
})

local Rapid = Net.Define("IntegrationSecurityRapid", {
	Stream = Net.ToServer(t.U16, { RateLimit = { PerSecond = 2000, Burst = 100 } }),
})

local record = Internal.BundleRecord(Bundle)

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

-- Forge writes the client's salted wire ID followed by the body with validation
-- disabled.
local function eventPayload(sim, player, path, ...)
	local client = Harness.Client(sim, player)
	local member = record.ByPath[path]
	local schema = if member.Tuple then member.Args else member.Schema
	local body, len, refs = Forge.Encode(Net, schema, member.Tuple, "C2S", ...)
	local ms = Runtime.Member(client, member)
	local id = Ids.Encode(client.Client.IdsC2S, ms.GlobalC2S)
	local out = buffer.create(len + 5)
	local c = writeVar(out, 0, id)
	buffer.copy(out, c, body, 0, len)
	local payload = buffer.create(c + len)
	buffer.copy(payload, 0, out, 0, c + len)
	return payload, refs
end

-- Seal the next R or U frame with the client's keys so the gate sees authenticated
-- client traffic.
local function seal(sim, player, payload, lane)
	local client = Harness.Client(sim, player)
	local cs = client.Client
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	local dgram = lane == "U"
	local tx = if dgram then cs.TxU else cs.TxR
	return Frame.Seal(client.Crypto, tx, profile, dgram, 0, 0, payload, 0, buffer.len(payload))
end

local function kinds(list)
	local out = {}
	for _, v in list do
		table.insert(out, v.Kind)
	end
	return out
end

for _, mode in Harness.Modes do
	describe(`forge in Mode {mode}`, function()
		it(
			"drops forged impossible values with a high strike of the right kind, and keeps the frame's other events",
			function()
				local sim = track.Loopback(Bundle, { Mode = mode })
				local alice = sim.Players[1]
				local got = {}
				for _, path in { "Aim", "Speed", "Name", "Hit", "Pick", "Ping" } do
					sim.Server[path].On(function()
						table.insert(got, path)
					end)
				end
				local folder = Instance.new("Folder")
				folder.Name = "NotAPart"
				folder.Parent = workspace
				sim.Forge(alice, "Aim", 4)
				sim.As(alice).Ping.Fire(1)
				sim.Step()
				sim.Forge(alice, "Speed", 0 / 0)
				sim.Step()
				-- Use invalid UTF-8 because exceeding the maximum length would fail the
				-- structural count check first.
				sim.Forge(alice, "Name", "bad\255")
				sim.Step()
				sim.Forge(alice, "Hit", { target = folder, damage = 1 })
				sim.Step()
				expect(got).toEqual({ "Ping" })
				local violations = sim.Violations(alice)
				expect(kinds(violations)).toEqual({ "Range", "NonFinite", "String", "InstanceType" })
				for _, v in violations do
					expect(v.Severity).toBe("High")
					expect(v.Event).never.toBeNil()
				end
				expect(violations[1].Event).toBe("IntegrationSecurity.Aim")
				expect(violations[4].Quarantined).toBe(true)
				expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
				expect(sim.ServerNet.Server.Score(alice) >= 32).toBe(true)
			end
		)

		it("refuses an out-of-range enum tag", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local got = 0
			sim.Server.Pick.On(function()
				got += 1
			end)
			sim.Forge(alice, "Pick", "Purple")
			sim.Step()
			expect(got).toBe(0)
			expect(#sim.Violations(alice)).toBe(1)
			expect(sim.Violations(alice)[1].Severity).toBe("High")
		end)

		it("does not strike an honest maximum value (no false positive)", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local got = {}
			sim.Server.Aim.On(function(_, v)
				table.insert(got, v)
			end)
			sim.Server.Name.On(function(_, v)
				table.insert(got, v)
			end)
			sim.Forge(alice, "Aim", 1)
			sim.Forge(alice, "Aim", -1)
			sim.Forge(alice, "Name", "12345678")
			sim.Step()
			expect(got).toEqual({ 1, -1, "12345678" })
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("malformed: garbage R frames strike and never reach a listener", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local got = 0
			sim.Server.Ping.On(function()
				got += 1
			end)
			local junk = Harness.Noise(64, 5)
			sim.Inject(alice, "R", junk)
			sim.Step()
			expect(got).toBe(0)
			local violations = sim.Violations(alice)
			expect(#violations).toBe(1)
			expect(violations[1].Severity).toBe("High")
			-- Both a non-buffer first argument and extra arguments violate the
			-- transport's call shape.
			sim.Inject(alice, "R", "not a buffer")
			sim.Step()
			expect(sim.Violations(alice)[2].Kind).toBe("Shape")
		end)
	end)
end

for _, mode in Harness.SignedModes do
	describe(`sealed frames in Mode {mode}`, function()
		it("replay: a captured frame sent again is a high Replay strike and is not dispatched twice", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local frames = Harness.CaptureC2S(sim, alice, "R")
			local got = 0
			sim.Server.Ping.On(function()
				got += 1
			end)
			sim.As(alice).Ping.Fire(7)
			sim.Step()
			expect(got).toBe(1)
			sim.Inject(alice, "R", frames[#frames])
			sim.Step()
			expect(got).toBe(1)
			expect(kinds(sim.Violations(alice))).toEqual({ "Replay" })
			expect(Harness.Security(Harness.Server(sim)).Replays).toBe(1)
		end)

		it("bitflip: a flipped frame fails the MAC without committing replay state", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local got = 0
			sim.Server.Ping.On(function()
				got += 1
			end)
			local frame = seal(sim, alice, eventPayload(sim, alice, "Ping", 3), "R")
			local flipped = buffer.create(buffer.len(frame))
			buffer.copy(flipped, 0, frame)
			local last = buffer.len(flipped) - 1
			buffer.writeu8(flipped, last, bit32.bxor(buffer.readu8(flipped, last), 0x10))
			sim.Inject(alice, "R", flipped)
			sim.Step()
			expect(got).toBe(0)
			expect(kinds(sim.Violations(alice))).toEqual({ "Mac" })
			-- The untouched frame must still open because a failed MAC cannot advance
			-- the session.
			sim.Inject(alice, "R", frame)
			sim.Step()
			expect(got).toBe(1)
			expect(Harness.Security(Harness.Server(sim)).MacFailures.R).toBe(1)
		end)

		it("bitflip: every single-bit flip of a sealed frame is refused", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local got = 0
			sim.Server.Ping.On(function()
				got += 1
			end)
			local frame = seal(sim, alice, eventPayload(sim, alice, "Ping", 3), "R")
			local flips = 0
			for byte = 0, buffer.len(frame) - 1 do
				for bit = 0, 7 do
					local copy = buffer.create(buffer.len(frame))
					buffer.copy(copy, 0, frame)
					buffer.writeu8(copy, byte, bit32.bxor(buffer.readu8(copy, byte), bit32.lshift(1, bit)))
					sim.Inject(alice, "R", copy)
					flips += 1
				end
			end
			sim.Step()
			expect(flips).toBe(8 * buffer.len(frame))
			expect(got).toBe(0)
			expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
			sim.As(bob).Ping.Fire(1)
			sim.Step()
			expect(got).toBe(1)
		end)

		it("quarantines after 4 high strikes; inbound stops, S2C keeps flowing, the client is told once", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local quarantined = 0
			sim.ClientNet(alice).Client.OnQuarantined(function()
				quarantined += 1
			end)
			local serverSide = {}
			sim.ServerNet.Server.OnViolation(function(player, violation)
				table.insert(serverSide, { player, violation.Kind, violation.Quarantined })
			end)
			for i = 1, 3 do
				sim.Inject(alice, "R", Harness.Noise(48, i))
			end
			sim.Step(2)
			expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(false)
			expect(sim.ServerNet.Server.Score(alice)).toBe(24)
			sim.Inject(alice, "R", Harness.Noise(48, 4))
			sim.Step(2)
			expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
			expect(sim.ServerNet.Server.Score(alice)).toBe(32)
			expect(serverSide[#serverSide][3]).toBe(true)
			expect(quarantined).toBe(1)
			local reports = #sim.Violations(alice)
			local pings, notes = 0, 0
			sim.Server.Ping.On(function()
				pings += 1
			end)
			sim.As(alice).Note.On(function()
				notes += 1
			end)
			sim.As(alice).Ping.Fire(1)
			sim.Server.Note.Fire(alice, 1)
			for i = 5, 20 do
				-- The session check drops these without another report.
				sim.Inject(alice, "R", Harness.Noise(48, i))
			end
			sim.Step(3)
			expect(pings).toBe(0)
			expect(notes).toBe(1)
			expect(#sim.Violations(alice)).toBe(reports)
			expect(Harness.Security(Harness.Server(sim)).Quarantines).toBe(1)
		end)

		it("Policy Report never quarantines for game-level kinds but still does for cryptographic ones", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Config = { Server = { Policy = "Report" } } })
			local alice = sim.Players[1]
			for _ = 1, 5 do
				sim.Forge(alice, "Aim", 4)
				sim.Step()
			end
			expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(false)
			for i = 1, 4 do
				sim.Inject(alice, "R", Harness.Noise(48, i))
			end
			sim.Step()
			expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
		end)

		it("Policy Kick removes the player with the configured message", function()
			local sim = track.Loopback(Bundle, {
				Mode = mode,
				Players = 2,
				Config = { Server = { Policy = "Kick", KickMessage = "Bye" } },
			})
			local alice, bob = sim.Players[1], sim.Players[2]
			for i = 1, 4 do
				sim.Inject(alice, "R", Harness.Noise(48, i))
			end
			sim.Step(3)
			expect(FakePlayer.KickMessage(alice)).toBe("Bye")
			expect(Harness.Server(sim).PlayerStates[alice]).toBeNil()
			local got = 0
			sim.Server.Ping.On(function()
				got += 1
			end)
			sim.As(bob).Ping.Fire(1)
			sim.Step()
			expect(got).toBe(1)
		end)
	end)
end

describe("floods", function()
	it("drops an unreliable flood at the bucket, before any MAC work", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local junk = Harness.Noise(200, 1)
		for _ = 1, 2000 do
			sim.Inject(alice, "U", junk)
		end
		sim.Step()
		local security = Harness.Security(Harness.Server(sim))
		-- The U frame bucket admits its burst at 120 times 1.1 plus jitter. Excess
		-- frames never reach the MAC check.
		expect(security.MacFailures.U <= 300).toBe(true)
		expect(security.GateDrops.U >= 1700).toBe(true)
	end)

	for _, mode in Harness.Modes do
		it(
			`defers a burst of valid R frames into the inbound backlog and dispatches every one in order (Mode {mode})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = mode })
				local alice = sim.Players[1]
				local got = {}
				sim.Server.Bulk.On(function(_, v)
					table.insert(got, v)
				end)
				for i = 1, 500 do
					sim.Inject(alice, "R", seal(sim, alice, eventPayload(sim, alice, "Bulk", i), "R"))
				end
				local security = Harness.Security(Harness.Server(sim))
				expect(security.InboundDeferred > 0).toBe(true)
				sim.Run(12)
				expect(#got).toBe(500)
				for i = 1, 500 do
					expect(got[i]).toBe(i)
				end
				expect(security.InboundLost).toBe(0)
				expect(#sim.Violations(alice)).toBe(0)
			end
		)
	end

	for _, mode in Harness.Modes do
		it(
			`flood500: past 600 deferred frames, frames are lost, the session goes Lossy and re-handshakes once (Mode {mode})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = mode })
				local alice = sim.Players[1]
				local readies = {}
				sim.ServerNet.Server.OnReady(function(_, info)
					table.insert(readies, info)
				end)
				for i = 1, 1200 do
					sim.Inject(alice, "R", seal(sim, alice, eventPayload(sim, alice, "Ping", i % 256), "R"))
				end
				local security = Harness.Security(Harness.Server(sim))
				expect(security.InboundLost > 0).toBe(true)
				Harness.StepUntil(sim, function()
					return #readies >= 1
				end, 60 * 20, "re-handshake")
				expect(readies[1].Rekeyed).toBe(true)
				expect(readies[1].InboundLost > 0).toBe(true)
				expect(#readies).toBe(1)
				-- A backlog overflow must never cost a high-severity strike.
				for _, v in sim.Violations(alice) do
					expect(v.Severity ~= "High" and v.Severity ~= "Critical").toBe(true)
				end
				local got = 0
				sim.Server.Ping.On(function()
					got += 1
				end)
				sim.As(alice).Ping.Fire(1)
				sim.Step(2)
				expect(got >= 1).toBe(true)
			end
		)
	end
end)

describe("guards and rate limits", function()
	it(
		-- At 1,500 events per second the sender reaches 2.5 times the default global
		-- rate and exceeds the definition's 100-event burst.
		"honours a definition's RateLimit above the default global rate once the configured global allows it",
		function()
			local raised = { Server = { Limits = { EventsPerSecond = 4000, EventsBurst = 8000 } } }
			local sim = track.Loopback(Rapid, { Mode = "Integrity", Config = raised })
			local alice = sim.Players[1]
			local got = 0
			sim.Server.Stream.On(function()
				got += 1
			end)
			for i = 1, 60 do
				for k = 1, 25 do
					sim.As(alice).Stream.Fire((i * 25 + k) % 65536)
				end
				sim.Step()
			end
			sim.Run(1)
			expect(got).toBe(1500)
			expect(sim.Stats().Security.Signals.RateBypass).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
		end
	)

	it("drops events a Guard rejects with an Info report and no points (GuardStrike None)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = {}
		sim.Server.Ping.Guard(function(player, value, context)
			expect(player).toBe(alice)
			expect(context.Event).toBe("IntegrationSecurity.Ping")
			return value < 10
		end)
		sim.Server.Ping.On(function(_, v)
			table.insert(got, v)
		end)
		for _, v in { 1, 50, 2, 60 } do
			sim.As(alice).Ping.Fire(v)
		end
		sim.Step()
		expect(got).toEqual({ 1, 2 })
		local violations = sim.Violations(alice)
		expect(#violations >= 1).toBe(true)
		expect(violations[1].Kind).toBe("Guard")
		expect(violations[1].Severity).toBe("Info")
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
		expect(sim.ServerNet.Server.StatsFor(alice).Quarantined).toBe(false)
	end)

	-- Sustained low-severity violations must stay below the quarantine threshold.
	for _, guardStrike in { "None", "Low" } do
		it(
			`guardstrike: 10 minutes of Guard rejects plus InstancePolicy lows never quarantine (GuardStrike {guardStrike})`,
			function()
				local sim =
					track.Loopback(Strikes, { Mode = "Integrity", Config = { Server = { GuardStrike = guardStrike } } })
				local alice = sim.Players[1]
				local server = sim.ServerNet.Server
				local stranger = Instance.new("Part")
				stranger.Name = "GuardStrikeStranger"
				stranger.Parent = workspace
				local accepted = 0
				sim.Server.Shot.Guard(function()
					return false
				end)
				sim.Server.Shot.On(function()
					accepted += 1
				end)
				local maxScore = 0
				for _ = 1, 600 do
					for _ = 1, 10 do
						sim.As(alice).Shot.Fire(1)
					end
					sim.Forge(alice, "Mine", stranger)
					sim.Run(1)
					maxScore = math.max(maxScore, server.Score(alice))
					expect(server.IsQuarantined(alice)).toBe(false)
				end
				stranger:Destroy()
				expect(accepted).toBe(0)
				local kindsSeen = {}
				for _, v in sim.Violations(alice) do
					kindsSeen[v.Kind] = v.Severity
				end
				expect(kindsSeen.InstancePolicy).toBe("Low")
				expect(kindsSeen.Guard).toBe(if guardStrike == "Low" then "Low" else "Info")
				expect(maxScore > 0).toBe(true)
				expect(maxScore <= 24).toBe(true)
				expect(sim.Stats().Definitions["IntegrationSecurityStrikes.Shot"].Dropped.Guard).toBe(6000)
			end,
			120000
		)
	end

	-- Teleport the target between honest shots so stale aim can exercise repeated guard
	-- refusals.
	for _, guardStrike in { "None", "Low" } do
		it(
			`griefing: shooters of a teleporting target fail the distance Guard without a quarantine (GuardStrike {guardStrike})`,
			function()
				local sim = track.Loopback(Range, {
					Mode = "Integrity",
					Players = 11,
					Conditions = { Latency = 0.05 },
					Config = { Server = { GuardStrike = guardStrike } },
				})
				local server = sim.ServerNet.Server
				local root = Instance.new("Part")
				root.Name = "HumanoidRootPart"
				root.Parent = workspace
				local hits, misses = 0, 0
				sim.Server.Shoot.Guard(function(_, shot)
					local ok = vector.magnitude(shot.target.Position - shot.at) <= 4
					if not ok then
						misses += 1
					end
					return ok
				end)
				sim.Server.Shoot.On(function()
					hits += 1
				end)
				local shooters = table.move(sim.Players, 2, 11, 1, {})
				-- Half the shooters fire just after a teleport, before they can see the
				-- target's new position.
				local seen = {}
				for frame = 1, 60 * 20 do
					if frame % 6 == 0 then
						root.Position = Vector3.new((frame * 37) % 200 - 100, 5, (frame * 53) % 200 - 100)
					end
					seen[frame] = root.Position
					for i, shooter in shooters do
						if frame > 1 and frame % 6 == (if i % 2 == 1 then 1 else 4) then
							sim.As(shooter).Shoot.Fire({ target = root, at = seen[frame - 1] })
						end
					end
					Harness.Frames(sim, 1)
				end
				sim.Run(1)
				root:Destroy()
				expect(hits > 0).toBe(true)
				expect(misses > 0).toBe(true)
				expect(sim.Stats().Definitions["IntegrationSecurityGriefing.Shoot"].Dropped.Guard).toBe(misses)
				for _, shooter in shooters do
					if guardStrike == "None" then
						expect(server.Score(shooter)).toBe(0)
					else
						expect(server.Score(shooter) <= 24).toBe(true)
					end
					expect(server.IsQuarantined(shooter)).toBe(false)
				end
			end,
			60000
		)
	end

	it("enforces the per-event rate on the server for a client that skips its mirror, without a strike", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Slow.On(function()
			got += 1
		end)
		for _ = 1, 60 do
			sim.Forge(alice, "Slow", 1)
		end
		sim.Step(2)
		-- The burst allows 5 events plus 1 second of jitter at 5/s. The bucket refills
		-- at 1.1 times the rate.
		expect(got >= 5).toBe(true)
		expect(got <= 12).toBe(true)
		local stats = sim.Stats().Definitions["IntegrationSecurity.Slow"]
		expect(stats.Dropped.Rate >= 48).toBe(true)
		-- Bypassing the mirror warrants one Info report for RateBypass and no points.
		local reports = sim.Violations(alice)
		expect(#reports).toBe(1)
		expect(reports[1].Kind).toBe("RateBypass")
		expect(reports[1].Severity).toBe("Info")
		expect(reports[1].Event).toBe("IntegrationSecurity.Slow")
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
		expect(sim.Stats().Security.Signals.RateBypass).toBe(1)
	end)

	it("the honest client's mirror drops over-rate fires locally before they cost the server", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Slow.On(function()
			got += 1
		end)
		for _ = 1, 60 do
			sim.As(alice).Slow.Fire(1)
		end
		sim.Step(2)
		expect(got <= 5).toBe(true)
		local clientStats = Runtime.Stats(Harness.Client(sim, alice)).Definitions["IntegrationSecurity.Slow"]
		expect(clientStats.Dropped.Rate >= 55).toBe(true)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("adminvisibility: server-only defines", function()
	it("keeps a Granted define out of every manifest until Grant, then serves only that player", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2, Defines = { Admin } })
		local alice, bob = sim.Players[1], sim.Players[2]
		local adminRecord = Internal.BundleRecord(Admin)
		local function slotOf(player)
			return Harness.Client(sim, player).DefinesByName.IntegrationSecurityAdmin.Slot
		end
		expect(slotOf(alice)).toBeNil()
		expect(slotOf(bob)).toBeNil()
		local serverAdmin = Internal.Faces.Build(Harness.Server(sim), adminRecord, "Server")
		serverAdmin.Kick.Handle(function(_, v)
			return v + 1
		end)
		local function adminFace(player)
			return Internal.Faces.Build(Harness.Client(sim, player), adminRecord, "Client")
		end
		-- Alice calls before the grant, so the client holds her request until the grant
		-- lets it through.
		local early
		sim.Spawn(function()
			early = adminFace(alice).Kick.Try(1)
		end)
		sim.ServerNet.Server.Grant(alice, "IntegrationSecurityAdmin")
		sim.Step(3)
		expect(slotOf(alice)).never.toBeNil()
		expect(slotOf(bob)).toBeNil()
		Harness.StepUntil(sim, function()
			return early ~= nil
		end, 600, "early call")
		expect(early).toEqual({ Ok = true, Value = 2 })
		local banners = {}
		adminFace(alice).Banner.On(function(text)
			table.insert(banners, "alice:" .. text)
		end)
		adminFace(bob).Banner.On(function(text)
			table.insert(banners, "bob:" .. text)
		end)
		serverAdmin.Banner.FireAll("hello admins")
		sim.Step(3)
		expect(banners).toEqual({ "alice:hello admins" })
		local bobResult
		sim.Spawn(function()
			bobResult = adminFace(bob).Kick.Try(5)
		end)
		-- Bob never gets a grant. Allow 15 seconds for the call to fail. The 5-second
		-- hold limit expires before the default 10-second timeout plus allowance.
		Harness.StepUntil(sim, function()
			return bobResult ~= nil
		end, 60 * 15, "bob's call")
		expect(bobResult.Ok).toBe(false)
		expect(#sim.Violations(bob)).toBe(0)
		-- Revocation must prevent Alice from making another call.
		sim.ServerNet.Server.Revoke(alice, "IntegrationSecurityAdmin")
		sim.Run(3)
		local after
		sim.Spawn(function()
			after = adminFace(alice).Kick.Try(1)
		end)
		Harness.StepUntil(sim, function()
			return after ~= nil
		end, 60 * 15, "call after Revoke")
		expect(after.Ok).toBe(false)
	end)

	it("strikes a forged DEFINE_ACK for a slot outside the player's manifest", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Defines = { Admin } })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local slots = #Harness.Session(sim, alice).Manifest
		Records.WriteDefineAck(client.Client.Ctrl, { { Slot = slots + 1, Status = 0 } })
		Flush.MarkDirty(client)
		client.Client.WantFlush = true
		sim.Step(2)
		local violations = sim.Violations(alice)
		expect(#violations).toBe(1)
		expect(violations[1].Kind).toBe("BadControl")
		expect(violations[1].Severity).toBe("High")
	end)
end)

-- FireAllClients sends plaintext to every client. A Granted define must therefore send
-- individual FireAll copies only to players with a grant.
local MARK = "SIGNET-GRANTED-ONLY-5e1d"
local Secret = Net.Define("IntegrationSecuritySecret", {
	Always = Net.ToClient(t.String(64), { Broadcast = "Always" }),
	Big = Net.ToClient(t.String(600)), -- Auto normally takes B above 256 bytes
	Bulk = Net.ToClient(t.String(64), { Priority = "Bulk" }),
	Pulse = Net.ToClient(t.String(64), { Delivery = "Unreliable" }),
	Pos = Net.ToClient({ id = t.U8, tag = t.String(64) }, { Delivery = "Latest", LatestKey = "id" }),
	Small = Net.ToClient(t.String(64)),
}, { Audience = "Granted" })
local secretRecord = Internal.BundleRecord(Secret)

-- Collect every buffer the player receives through FireClient or FireAllClients.
local function wireOf(sim, player)
	local transport = Harness.Server(sim).Transport
	local seen = {}
	local fireClient, fireAll = transport.FireClient, transport.FireAllClients
	transport.FireClient = function(lane, p, frame, ...)
		if p == player and typeof(frame) == "buffer" then
			table.insert(seen, { lane, buffer.tostring(frame) })
		end
		return fireClient(lane, p, frame, ...)
	end
	transport.FireAllClients = function(lane, frame, ...)
		if typeof(frame) == "buffer" then
			table.insert(seen, { lane, buffer.tostring(frame) })
		end
		return fireAll(lane, frame, ...)
	end
	return function(): { string }
		local lanes = {}
		for _, s in seen do
			if string.find(s[2], MARK, 1, true) then
				table.insert(lanes, s[1])
			end
		end
		return lanes
	end
end

describe("adminvisibility: a Granted define's FireAll stays off other players' wires", function()
	for _, path in { "Always", "Big", "Bulk", "Pulse", "Pos", "Small" } do
		it(`{path}: granted players receive it; a never-granted or revoked player's wire never carries it`, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 3, Defines = { Secret } })
			local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
			local server = Internal.Faces.Build(Harness.Server(sim), secretRecord, "Server")
			sim.ServerNet.Server.Grant(alice, "IntegrationSecuritySecret")
			sim.ServerNet.Server.Grant(carol, "IntegrationSecuritySecret")
			sim.Step(5)
			local got = {}
			for _, player in { alice, carol } do
				Internal.Faces.Build(Harness.Client(sim, player), secretRecord, "Client")[path].On(function()
					table.insert(got, player)
				end)
			end
			local bobWire = wireOf(sim, bob)
			local value = if path == "Big"
				then MARK .. string.rep("x", 500)
				elseif path == "Pos" then { id = 1, tag = MARK }
				else MARK
			server[path].FireAll(value)
			sim.Step(3)
			expect(#got).toBe(2)
			expect(bobWire()).toEqual({})
			expect(Runtime.Member(Harness.Server(sim), secretRecord.ByPath[path]).Stats.Dropped.NotGranted or 0).toBe(0)
			-- Revocation must also stop the records from reaching Carol's wire.
			sim.ServerNet.Server.Revoke(carol, "IntegrationSecuritySecret")
			sim.Step(3)
			local carolWire = wireOf(sim, carol)
			server[path].FireAll(value)
			sim.Step(3)
			expect(#got).toBe(3)
			expect(got[3]).toBe(alice)
			expect(carolWire()).toEqual({})
			expect(#sim.Violations(bob)).toBe(0)
		end)
	end
end)

-- Signed server frames reject values injected into the client's receive signal.
local Inbound = Net.Define("IntegrationSecurityS2C", {
	Note = Net.ToClient(t.U8),
	Drip = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Wave = Net.ToClient(t.U8, { Broadcast = "Always" }),
	Blip = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
})

for _, mode in Harness.SignedModes do
	for _, case in { { "R", "Note", false }, { "U", "Drip", false }, { "B", "Wave", true }, { "V", "Blip", true } } do
		local lane, path, broadcast = case[1], case[2], case[3]
		it(`firesignal: a tampered S2C {lane} frame never reaches a listener (Mode {mode})`, function()
			local sim = track.Loopback(Inbound, Harness.SignedS2C({ Mode = mode, Players = 3 }))
			local alice = sim.Players[1]
			local got = {}
			sim.As(alice)[path].On(function(v)
				table.insert(got, v)
			end)
			Harness.MockNet.InjectCorrupt(sim._MockNet, alice, lane, function(f)
				local i = buffer.len(f) - 1
				buffer.writeu8(f, i, bit32.bxor(buffer.readu8(f, i), 1))
			end)
			if broadcast then
				sim.Server[path].FireAll(7)
			else
				sim.Server[path].Fire(alice, 7)
			end
			sim.Step(2)
			expect(got).toEqual({})
			expect(Harness.Client(sim, alice).Stats.Security[`MacFailures.{lane}`]).toBe(1)
		end)

		-- The payload is visible in plaintext, so change the value and leave its tag
		-- intact.
		it(
			`firesignal: a genuine S2C {lane} frame fired again, or with its plaintext value edited, is refused`,
			function()
				local sim = track.Loopback(Inbound, Harness.SignedS2C({ Mode = mode, Players = 2 }))
				local alice = sim.Players[1]
				local frames = Harness.CaptureS2C(sim, alice, lane)
				local got = {}
				sim.As(alice)[path].On(function(v)
					table.insert(got, v)
				end)
				if broadcast then
					sim.Server[path].FireAll(0xA7)
				else
					sim.Server[path].Fire(alice, 0xA7)
				end
				sim.Step(2)
				expect(got).toEqual({ 0xA7 })
				local genuine = frames[#frames]
				local raw = Harness.MockNet.ServerSeams(sim._MockNet).Transport
				local client = Harness.Client(sim, alice)
				local macs = client.Stats.Security[`MacFailures.{lane}`] or 0
				local function copy()
					local c = buffer.create(buffer.len(genuine))
					buffer.copy(c, 0, genuine)
					return c
				end
				raw.FireClient(lane, alice, copy())
				sim.Step(2)
				expect(got).toEqual({ 0xA7 })
				local prefix = if broadcast then 1 else 0
				local edited = copy()
				local at = nil
				for i = prefix + 2, buffer.len(edited) - 5 do
					if buffer.readu8(edited, i) == 0xA7 then
						at = i
					end
				end
				expect(at).never.toBeNil() -- plaintext visible on the wire
				buffer.writeu8(edited, at :: number, 0x01)
				buffer.writeu16(edited, prefix, (buffer.readu16(edited, prefix) + 1) % 65536)
				raw.FireClient(lane, alice, edited)
				sim.Step(2)
				expect(got).toEqual({ 0xA7 })
				expect(client.Stats.Security[`MacFailures.{lane}`]).toBe(macs + 1)
			end
		)
	end
end
