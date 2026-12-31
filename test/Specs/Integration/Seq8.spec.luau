--!nonstrict
-- Signed reliable lanes send only the low sequence byte. Replay checks must still
-- distinguish later frames.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local MockNet = Harness.MockNet
local t = Net.T

local Bundle = Net.Define("IntegrationSeq8", {
	Ping = Net.ToServer(t.U16),
	Move = Net.ToServer(t.U16, { RateLimit = "Input" }),
	Blip = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
	Note = Net.ToClient(t.U16),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Shout = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
})

-- Only signed server frames carry seq8.
local track = Harness.Tracker(true)
afterEach(track.Cleanup)

local function kinds(sim, player): { string }
	local out = {}
	for _, v in sim.Violations(player) do
		table.insert(out, v.Kind)
	end
	return out
end

local function collect(face): { number }
	local got = {}
	face.On(function(...)
		local v = select(select("#", ...), ...)
		table.insert(got, v)
	end)
	return got
end

-- The truncated sequence must advance by one per frame and wrap at 256 or 65536.
local function consecutive(frames: { buffer }, read: (buffer) -> number, span: number)
	expect(#frames > 1).toBe(true)
	for k = 2, #frames do
		expect(read(frames[k])).toBe((read(frames[k - 1]) + 1) % span)
	end
end

-- Empty the frame bucket so the reliable lane can lose a run of frames to backlog
-- overflow.
local function loseFrames(sim, player)
	local Backlog = require(Signet.Gate.Backlog)
	local ps = Harness.PlayerState(sim, player)
	local bucket = Buckets(ps).RFrames
	local tokens = bucket.Tokens
	bucket.Tokens = 0
	bucket.Last = math.huge
	local push = Backlog.Push
	local state = { Refused = 0 }
	Backlog.Push = function()
		state.Refused += 1
		return false
	end
	function state.Restore()
		Backlog.Push = push
		bucket.Tokens = tokens
		bucket.Last = MockNet.Now(sim._MockNet)
	end
	return state
end

describe("seq8 on the wire", function()
	for _, mode in Harness.Modes do
		it(`R and B carry one sequence byte, U and V two; 300 frames wrap it and all arrive (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local up = Harness.CaptureC2S(sim, alice, "R")
			local down = Harness.CaptureS2C(sim, alice, "R")
			local bcast = Harness.CaptureS2C(sim, alice, "B")
			local uUp = Harness.CaptureC2S(sim, alice, "U")
			local vDown = Harness.CaptureS2C(sim, alice, "V")
			local pings, blips = collect(sim.Server.Ping), collect(sim.Server.Blip)
			local notes, waves = collect(sim.As(alice).Note), collect(sim.As(alice).Wave)
			local shouts = collect(sim.As(alice).Shout)
			for i = 1, 300 do
				sim.As(alice).Ping.Fire(i)
				sim.As(alice).Blip.Fire(i)
				sim.Server.Note.Fire(alice, i)
				sim.Server.Wave.FireAll(i)
				sim.Server.Shout.FireAll(i)
				Harness.Frames(sim, 1)
			end
			sim.Step(3)
			for _, got in { pings, blips, notes, waves, shouts } do
				expect(#got).toBe(300)
			end
			expect(#up >= 256 and #down >= 256 and #bcast >= 256).toBe(true)
			if mode == "Integrity" then
				local tag = Harness.Server(sim).Profile.TagBytes
				consecutive(up, function(f)
					return buffer.readu8(f, 0)
				end, 256)
				consecutive(down, function(f)
					return buffer.readu8(f, 0)
				end, 256)
				consecutive(bcast, function(f)
					return buffer.readu8(f, 1) -- after the epoch byte
				end, 256)
				consecutive(uUp, function(f)
					return buffer.readu16(f, 0)
				end, 65536)
				consecutive(vDown, function(f)
					return buffer.readu16(f, 1)
				end, 65536)
				-- A single Ping has seq8, an ID, a U16 and a tag. A Wave on B adds an
				-- epoch byte with the single-record flag before seq8.
				expect(buffer.len(up[#up])).toBe(1 + 1 + 2 + tag)
				expect(buffer.len(bcast[#bcast])).toBe(2 + 1 + 2 + tag)
			else
				-- In Mode Off, R and B omit the sequence number while U and V keep
				-- seq16.
				expect(buffer.len(up[#up])).toBe(1 + 2)
				consecutive(uUp, function(f)
					return buffer.readu16(f, 0)
				end, 65536)
			end
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)

describe("replay state per lane", function()
	it("keeps the 64-slot ring only on the unordered lanes U and V", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.Wave.FireAll(1)
		sim.Step()
		local session, client = Harness.Session(sim, alice), Harness.Client(sim, alice)
		local ep = client.GroupKey.Epochs[client.GroupKey.Current]
		for _, rx in { session.RxR, client.Client.RxR, ep.RxB } do
			expect(next(rx.Ring)).toBeNil()
		end
		for _, rx in { session.RxU, client.Client.RxU, ep.RxV } do
			expect(#rx.Ring).toBe(rx.Window)
		end
	end)
end)

describe("seq8 replays", function()
	it("a replayed C2S frame whose low byte matches the next seq maps to it and fails the MAC (Mac strike)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local up = Harness.CaptureC2S(sim, alice, "R")
		local pings = collect(sim.Server.Ping)
		for i = 1, 300 do
			sim.As(alice).Ping.Fire(i)
			Harness.Frames(sim, 1)
		end
		sim.Step(2)
		expect(#pings).toBe(300)
		local rx = Harness.Session(sim, alice).RxR
		local last = rx.Last
		-- The sequence 255 behind the last has the same low byte as the next one.
		local old = up[#up - 255]
		expect(buffer.readu8(old, 0)).toBe((last + 1) % 256)
		local security = Harness.Server(sim).Stats.Security
		local macBefore = security["MacFailures.R"] or 0
		sim.Inject(alice, "R", old)
		sim.Step()
		expect(#pings).toBe(300)
		-- The receiver reads the next sequence number, so only the tag reveals the
		-- mismatch.
		expect(kinds(sim, alice)).toEqual({ "Mac" })
		expect(security["MacFailures.R"]).toBe(macBefore + 1)
		expect(rx.Last).toBe(last)
		-- A capture within 127 frames below Last counts as a replay.
		local replaysBefore = security.Replays or 0
		sim.Inject(alice, "R", up[#up - 100])
		sim.Step()
		expect(kinds(sim, alice)).toEqual({ "Mac", "Replay" })
		expect(security.Replays).toBe(replaysBefore + 1)
		sim.As(alice).Ping.Fire(7)
		sim.Step()
		expect(pings[#pings]).toBe(7)
	end)

	for _, mac in { "Hybrid", "Poly1305" } do
		it(`a replayed B frame whose low byte matches the next seq fails the client's MAC (Mac {mac})`, function()
			local Client = require(Signet.Session.Client)
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Profile = { Mac = mac } } })
			local alice = sim.Players[1]
			local bcast = Harness.CaptureS2C(sim, alice, "B")
			local waves = collect(sim.As(alice).Wave)
			for i = 1, 300 do
				sim.Server.Wave.FireAll(i)
				Harness.Frames(sim, 1)
			end
			sim.Step(2)
			expect(#waves).toBe(300)
			local client = Harness.Client(sim, alice)
			local epoch = client.GroupKey.Current
			local rxB = client.GroupKey.Epochs[epoch].RxB
			local last = rxB.Last
			local old = bcast[#bcast - 255]
			expect(buffer.readu8(old, 1)).toBe((last + 1) % 256)
			local security = client.Stats.Security
			local before = security["MacFailures.B"] or 0
			Client.OnB(client, old)
			-- Inside the window the client rejects a replay before checking the MAC.
			Client.OnB(client, bcast[#bcast - 100])
			expect(#waves).toBe(300)
			expect(security["MacFailures.B"]).toBe(before + 1)
			expect(rxB.Last).toBe(last)
			sim.Server.Wave.FireAll(9)
			sim.Step()
			expect(waves[#waves]).toBe(9)
		end)
	end
end)

describe("seq8 skip paths on the server", function()
	for _, mode in Harness.Modes do
		it(
			`frames after 128+ lost to an overflow open exactly while the REHELLO waits for its cooldown (Mode {mode})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = mode })
				local alice = sim.Players[1]
				local pings = collect(sim.Server.Ping)
				local session = Harness.Session(sim, alice)
				-- A recent REHELLO keeps the overflow recovery request pending until
				-- the cooldown ends.
				Harness.PlayerState(sim, alice).LastRehelloAt = MockNet.Now(sim._MockNet)
				local lost = loseFrames(sim, alice)
				local ok, err = pcall(function()
					for i = 1, 300 do
						sim.As(alice).Move.Fire(i)
						Harness.Frames(sim, 1)
					end
				end)
				lost.Restore()
				if not ok then
					error(err, 0)
				end
				expect(lost.Refused > 200).toBe(true)
				expect(Harness.Security(Harness.Server(sim)).InboundLost).toBe(lost.Refused)
				expect(session.Lossy).toBe(true)
				expect((session :: any)._RehelloDueAt ~= nil).toBe(true)
				for i = 1, 200 do
					sim.As(alice).Ping.Fire(i)
					Harness.Frames(sim, 1)
				end
				sim.Step(2)
				expect(#pings).toBe(200)
				for i, v in pings do
					expect(v).toBe(i)
				end
				expect(#sim.Violations(alice)).toBe(0)
				-- The deferred REHELLO must still give the session new keys.
				local readies = {}
				sim.ServerNet.Server.OnReady(function(_, info)
					table.insert(readies, info)
				end)
				Harness.StepUntil(sim, function()
					return #readies >= 1
				end, 60 * 70, "Ready after the deferred REHELLO")
				expect(readies[1].Rekeyed).toBe(true)
				sim.As(alice).Ping.Fire(1000)
				sim.Step(2)
				expect(pings[#pings]).toBe(1000)
				expect(#sim.Violations(alice)).toBe(0)
			end
		)
	end

	it("frames queued around 200 lost ones keep their order and each its own seq", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local pings = collect(sim.Server.Ping)
		Harness.PlayerState(sim, alice).LastRehelloAt = MockNet.Now(sim._MockNet)
		local Backlog = require(Signet.Gate.Backlog)
		local ps = Harness.PlayerState(sim, alice)
		local bucket = Buckets(ps).RFrames
		local tokens = bucket.Tokens
		bucket.Tokens = 0
		bucket.Last = math.huge
		for i = 1, 10 do
			sim.As(alice).Ping.Fire(i)
			Harness.Frames(sim, 1)
		end
		Harness.Frames(sim, 2)
		expect(ps.Inbound.Count).toBe(10)
		local push = Backlog.Push
		local refused = 0
		Backlog.Push = function()
			refused += 1
			return false
		end
		local ok, err = pcall(function()
			for i = 1, 200 do
				sim.As(alice).Move.Fire(i)
				Harness.Frames(sim, 1)
			end
			Harness.Frames(sim, 2)
		end)
		Backlog.Push = push
		if not ok then
			error(err, 0)
		end
		expect(refused > 150).toBe(true)
		for i = 11, 20 do
			sim.As(alice).Ping.Fire(i)
			Harness.Frames(sim, 1)
		end
		Harness.Frames(sim, 2)
		expect(ps.Inbound.Count).toBe(20)
		expect(ps.Inbound.Entries[ps.Inbound.Head + 10].Skipped).toBe(refused)
		expect(ps.Inbound.Entries[ps.Inbound.Head].Skipped).toBe(0)
		bucket.Tokens = tokens
		bucket.Last = MockNet.Now(sim._MockNet)
		sim.Step(4)
		expect(pings).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20 })
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it(
		"frames lost right before a re-key never shift the new keys' count: the CONFIRM and later frames open",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local pings = collect(sim.Server.Ping)
			local server = Harness.Server(sim)
			local session = Harness.Session(sim, alice)
			Harness.PlayerState(sim, alice).LastRehelloAt = MockNet.Now(sim._MockNet)
			local readies = {}
			sim.ServerNet.Server.OnReady(function(_, info)
				table.insert(readies, info)
			end)
			local lost = loseFrames(sim, alice)
			local ok, err = pcall(function()
				for i = 1, 150 do
					sim.As(alice).Move.Fire(i)
					Harness.Frames(sim, 1)
				end
				require(Signet.Session.Server).Rehello(server, session, 2)
				Harness.StepUntil(sim, function()
					return session.State ~= "Est"
				end, 300, "the new Hello")
			end)
			lost.Restore()
			if not ok then
				error(err, 0)
			end
			expect(lost.Refused > 127).toBe(true)
			expect(session.RSkipped == 0 or session.RSkipped == lost.Refused).toBe(true)
			Harness.StepUntil(sim, function()
				return #readies >= 1
			end, 600, "Ready under the new keys")
			expect(readies[1].Rekeyed).toBe(true)
			expect(session.RSkipped).toBe(0)
			local security = Harness.Security(server)
			expect(security.MacFailures.R).toBe(0)
			expect(Harness.Security(Harness.Client(sim, alice)).MacKernelSwitch).toBe(0)
			sim.As(alice).Ping.Fire(5)
			sim.Step(2)
			expect(pings[#pings]).toBe(5)
			expect(#sim.Violations(alice)).toBe(0)
		end
	)

	for _, queued in { false, true } do
		it(
			`a refused frame right after 128+ lost ones keeps their count for the next frame (queued {queued})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = "Integrity" })
				local alice = sim.Players[1]
				local pings = collect(sim.Server.Ping)
				local up = Harness.CaptureC2S(sim, alice, "R")
				Harness.PlayerState(sim, alice).LastRehelloAt = MockNet.Now(sim._MockNet)
				for i = 1, 20 do
					sim.As(alice).Ping.Fire(i)
					Harness.Frames(sim, 1)
				end
				sim.Step(2)
				expect(#pings).toBe(20)
				local lost = loseFrames(sim, alice)
				local ok, err = pcall(function()
					for i = 1, 150 do
						sim.As(alice).Move.Fire(i)
						Harness.Frames(sim, 1)
					end
				end)
				lost.Restore()
				if not ok then
					error(err, 0)
				end
				expect(lost.Refused > 127).toBe(true)
				local ps = Harness.PlayerState(sim, alice)
				local bucket = Buckets(ps).RFrames
				local tokens = bucket.Tokens
				if queued then
					bucket.Tokens = 0
					-- Keep the forged frame and the honest frames queued in arrival
					-- order.
					bucket.Last = math.huge
				end
				sim.Inject(alice, "R", up[10])
				for i = 21, 30 do
					sim.As(alice).Ping.Fire(i)
					Harness.Frames(sim, 1)
				end
				if queued then
					expect(ps.Inbound.Count).toBe(11)
					bucket.Tokens = tokens
					bucket.Last = MockNet.Now(sim._MockNet)
				end
				sim.Step(4)
				expect(#pings).toBe(30)
				expect(pings[30]).toBe(30)
				-- Only the forged frame should cost a strike.
				expect(#sim.Violations(alice)).toBe(1)
				expect(Harness.Security(Harness.Server(sim)).MacFailures.R <= 1).toBe(true)
			end
		)
	end
end)

describe("seq8 on B from a REKEY's full bStart", function()
	it("a player joining after 300 broadcast frames maps every later B frame", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		for i = 1, 300 do
			sim.Server.Wave.FireAll(i)
			Harness.Frames(sim, 1)
		end
		local bob = sim.AddPlayer()
		local got = collect(sim.As(bob).Wave)
		for i = 1, 300 do
			sim.Server.Wave.FireAll(1000 + i)
			Harness.Frames(sim, 1)
		end
		sim.Step(2)
		expect(#got).toBe(300)
		for k, v in got do
			expect(v).toBe(1000 + k)
		end
		local client = Harness.Client(sim, bob)
		expect(client.GroupKey.Epochs[client.GroupKey.Current].RxB.Last >= 600).toBe(true)
		expect(#sim.Violations(bob)).toBe(0)
	end)

	it("a joiner drops the B frame its drain already carried without trying the gap windows' MACs", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Profile = { Mac = "Poly1305" } } })
		local Frame = require(Signet.Core.CryptoLink).Frame -- client's frame reader
		local open = Frame.Open
		local failed = 0
		Frame.Open = function(...)
			local status, a, b = open(...)
			if status ~= 0 then
				failed += 1
			end
			return status, a, b
		end
		local n = 0
		local stop = Harness.Server(sim).Scheduler.OnHeartbeat(function()
			n += 1
			sim.Server.Wave.FireAll(n)
		end)
		sim.Run(0.5)
		local bob = sim.AddPlayer()
		local got = collect(sim.As(bob).Wave)
		sim.Run(1)
		stop()
		Frame.Open = open
		sim.Step(2)
		local security = Harness.Security(Harness.Client(sim, bob))
		expect(security.GateDrops.B >= 1).toBe(true)
		expect(failed).toBe(0)
		expect(#got > 30).toBe(true)
		for k = 2, #got do
			expect(got[k]).toBe(got[k - 1] + 1)
		end
		expect(#sim.Violations(bob)).toBe(0)
	end)

	it("rotations restart B at seq 1 and every epoch carries more than 256 frames", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Server = { RotateEvery = 6 } } })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local got = collect(sim.As(alice).Wave)
		local epochs = {}
		for i = 1, 60 * 20 do
			sim.Server.Wave.FireAll(i % 65536)
			Harness.Frames(sim, 1)
			epochs[server.GroupKey.Keys.Epoch] = true
		end
		sim.Step(3)
		local n = 0
		for _ in epochs do
			n += 1
		end
		expect(n >= 3).toBe(true)
		expect(#got).toBe(60 * 20)
		for k, v in got do
			expect(v).toBe(k)
		end
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("seq8 skip paths on the client", function()
	it(
		"200 S2C B frames lost after the first ones (their seq8 reads as a replay): the next frames still open",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local got = collect(sim.As(alice).Wave)
			for i = 1, 3 do
				sim.Server.Wave.FireAll(i)
				Harness.Frames(sim, 1)
			end
			sim.Step(2)
			MockNet.InjectDrop(sim._MockNet, alice, "B", 200)
			for i = 1, 200 do
				sim.Server.Wave.FireAll(100 + i)
				Harness.Frames(sim, 1)
			end
			for i = 1, 5 do
				sim.Server.Wave.FireAll(5000 + i)
				Harness.Frames(sim, 1)
			end
			sim.Step(2)
			expect(got).toEqual({ 1, 2, 3, 5001, 5002, 5003, 5004, 5005 })
			expect(Harness.Security(Harness.Client(sim, alice)).MacFailures.B).toBe(0)
		end
	)

	for _, case in { { "R", 300 }, { "R", 1000 }, { "B", 300 } } do
		local laneName, drops = case[1], case[2]
		it(`{drops} S2C {laneName} frames lost in a row (an engine drop): the next frames still open`, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local got = collect(if laneName == "R" then sim.As(alice).Note else sim.As(alice).Wave)
			local function send(v: number)
				if laneName == "R" then
					sim.Server.Note.Fire(alice, v)
				else
					sim.Server.Wave.FireAll(v)
				end
			end
			MockNet.InjectDrop(sim._MockNet, alice, laneName, drops)
			for i = 1, drops do
				send(i)
				Harness.Frames(sim, 1)
			end
			sim.Step(2)
			expect(#got).toBe(0)
			for i = 1, 5 do
				send(5000 + i)
				Harness.Frames(sim, 1)
			end
			sim.Step(2)
			expect(got).toEqual({ 5001, 5002, 5003, 5004, 5005 })
			local security = Harness.Security(Harness.Client(sim, alice))
			expect(security.MacFailures[laneName]).toBe(0)
		end)
	end
end)

-- On REHELLO the client discards its session and group keys. Records the server would
-- seal with those keys must wait in the player's startup queue for the new keys.
describe("records around a server REHELLO", function()
	local function range(a: number, b: number): { number }
		local out = {}
		for i = a, b do
			table.insert(out, i)
		end
		return out
	end

	for _, case in { { "Off" }, { "Integrity", "Hybrid" }, { "Integrity", "Poly1305" } } do
		local mode, mac = case[1], case[2]
		it(`unicast and broadcast records keep flowing in order across it (Mode {mode} {mac or ""})`, function()
			local config = if mac then { Profile = { Mac = mac } } else nil
			local sim = track.Loopback(Bundle, { Mode = mode, Config = config })
			local alice = sim.Players[1]
			local server = Harness.Server(sim)
			local notes, waves = collect(sim.As(alice).Note), collect(sim.As(alice).Wave)
			local readies = {}
			sim.ServerNet.Server.OnReady(function(_, info)
				table.insert(readies, info)
			end)
			for i = 1, 80 do
				sim.Server.Note.Fire(alice, i)
				sim.Server.Wave.FireAll(i)
				if i == 30 then
					require(Signet.Session.Server).Rehello(server, Harness.Session(sim, alice), 1)
				end
				Harness.Frames(sim, 1)
			end
			Harness.StepUntil(sim, function()
				return #notes >= 80 and #waves >= 80
			end, 600, "every record")
			sim.Step(2)
			expect(notes).toEqual(range(1, 80))
			expect(waves).toEqual(range(1, 80))
			expect(#readies).toBe(1)
			expect(readies[1].Rekeyed).toBe(true)
			local defs = sim.Stats().Definitions
			for _, name in { "Note", "Wave" } do
				for reason, n in defs[`IntegrationSeq8.{name}`].Dropped do
					expect(`{name} {reason} {n}`).toBe(`{name} {reason} 0`)
				end
			end
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)

describe("records around a server REHELLO: fragments, bulk and Unquarantine", function()
	local Big = Net.Define("IntegrationSeq8Big", {
		Blob = Net.ToClient(t.Buffer(60000)),
		Feed = Net.ToClient(t.Buffer(60000), { Priority = "Bulk" }),
		Flood = Net.ToClient(t.Buffer(60000), { Broadcast = "Always" }),
		Note = Net.ToClient(t.U16),
	})

	local function same(a: buffer, b: buffer): boolean
		return buffer.len(a) == buffer.len(b) and buffer.tostring(a) == buffer.tostring(b)
	end

	for _, mode in Harness.Modes do
		it(
			`records whose fragments are in flight at the REHELLO arrive whole under the new keys (Mode {mode})`,
			function()
				local sim = track.Loopback(Big, { Mode = mode })
				local alice = sim.Players[1]
				local server = Harness.Server(sim)
				local session = Harness.Session(sim, alice)
				local blobs, feeds, floods =
					collect(sim.As(alice).Blob), collect(sim.As(alice).Feed), collect(sim.As(alice).Flood)
				local notes = collect(sim.As(alice).Note)
				local blob, feed, flood = Harness.Noise(50000, 1), Harness.Noise(50000, 2), Harness.Noise(50000, 3)
				sim.Server.Blob.Fire(alice, blob)
				sim.Server.Feed.Fire(alice, feed)
				sim.Server.Flood.FireAll(flood)
				sim.Server.Note.Fire(alice, 1)
				Harness.Frames(sim, 1)
				local rel = session.Rel
				expect(rel.Count >= rel.Head and rel.HeadOff > 0).toBe(true) -- Blob partly sent
				require(Signet.Session.Server).Rehello(server, session, 1)
				sim.Server.Note.Fire(alice, 2)
				Harness.StepUntil(sim, function()
					return #blobs >= 1 and #feeds >= 1 and #floods >= 1 and #notes >= 2
				end, 900, "every record")
				sim.Step(2)
				expect(#blobs).toBe(1)
				expect(#feeds).toBe(1)
				expect(#floods).toBe(1)
				expect(same(blobs[1], blob) and same(feeds[1], feed) and same(floods[1], flood)).toBe(true)
				expect(notes).toEqual({ 1, 2 })
				expect(#sim.Violations(alice)).toBe(0)
			end
		)
	end

	it("records sent while quarantined and after Unquarantine's REHELLO arrive in order", function()
		local sim = track.Loopback(Big, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local session = Harness.Session(sim, alice)
		local notes = collect(sim.As(alice).Note)
		Harness.PlayerState(sim, alice).Quarantined = true
		require(Signet.Session.Server).Quarantine(server, session)
		for i = 1, 5 do
			sim.Server.Note.Fire(alice, i)
			Harness.Frames(sim, 1)
		end
		sim.Step(2)
		expect(notes).toEqual({ 1, 2, 3, 4, 5 })
		sim.ServerNet.Server.Unquarantine(alice)
		for i = 6, 30 do
			sim.Server.Note.Fire(alice, i)
			Harness.Frames(sim, 1)
		end
		Harness.StepUntil(sim, function()
			return #notes >= 30
		end, 600, "every record")
		sim.Step(2)
		local want = {}
		for i = 1, 30 do
			want[i] = i
		end
		expect(notes).toEqual(want)
		expect(session.Generation).toBe(2)
		local dropped = sim.Stats().Definitions["IntegrationSeq8Big.Note"].Dropped
		for reason, n in dropped do
			expect(`{reason} {n}`).toBe(`{reason} 0`)
		end
	end)
end)
