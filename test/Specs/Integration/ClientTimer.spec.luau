--!nonstrict
-- After an idle stretch, the client can send on its first eligible Heartbeat. With
-- ClientFlush set to "Phase", the server's PHASE records time a steady stream to send
-- once per server frame.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local MockNet = Harness.MockNet
local t = Net.T
local Slot = Harness.Slot
local Wake = require(ReplicatedStorage.Packages.Signet.Sched.Wake)
local itLune = if TestHost.IsLune then it else it.skip

local Bundle = Net.Define("IntegrationClientTimer", {
	-- Include a burst index to make reordering visible.
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
	Small = Net.ToServerArgs(function(index: number, value: number) end, {
		Hot = true,
		RateLimit = { PerSecond = 65535, Burst = 65535 },
	})(t.U16, t.F32),
	Input = Net.ToServer(t.U16, { Delivery = "Unreliable", RateLimit = { PerSecond = 600, Burst = 65535 } }),
})

-- Disable host-dependent CPU limits so they cannot affect flush timing.
local function config(limits, server)
	local base = {
		RelFps = 60,
		RelFpsBurst = 600,
		RelBps = 4194304,
		RelBpsBurst = 8388608,
		EventsPerFrame = 256,
		EventsPerSecond = 65535,
		EventsBurst = 65535,
		HeapPerSecond = 16777216,
		HeapBurst = 67108864,
		RpcInFlightTotal = 64,
	}
	for key, value in limits or {} do
		base[key] = value
	end
	local out = {
		Server = {
			Limits = base,
			OutboundBytesPerSecond = 8388608,
			OutboundBurst = 16777216,
			BacklogSoft = 8388608,
			BacklogHard = 33554432,
			MemoryCeiling = 67108864,
		},
	}
	for key, value in server or {} do
		out.Server[key] = value
	end
	return out
end

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- Record the client Heartbeat on which each reliable frame leaves.
local function setup(mode, fps, limits, server)
	local sim = track.Loopback(Bundle, { Mode = mode, Config = config(limits, server) })
	local player = sim.Players[1]
	local rt = Harness.Client(sim, player)
	local c = { Sim = sim, Player = player, Beat = 0, RAt = {}, RServer = {}, UAt = {}, Got = {}, GotU = 0, Hooks = {} }
	rt.Scheduler.OnHeartbeat(function()
		c.Beat += 1
		for _, fn in c.Hooks do
			fn(c.Beat)
		end
	end)
	local fire = rt.Transport.FireServer
	rt.Transport.FireServer = function(lane, ...)
		if lane == "R" then
			table.insert(c.RAt, c.Beat)
			table.insert(c.RServer, MockNet.Frame(sim._MockNet))
		elseif lane == "U" then
			table.insert(c.UAt, c.Beat)
		end
		return fire(lane, ...)
	end
	sim.Server.Small.On(function(_player, index)
		table.insert(c.Got, index)
	end)
	sim.Server.Input.On(function()
		c.GotU += 1
	end)
	Harness.ClientFps(sim, player, fps)
	c.Face = sim.As(player)
	c.Sent = 0
	function c.Send(n)
		for _ = 1, n or 1 do
			c.Sent += 1
			c.Face.Small.Fire(c.Sent, 0.5)
		end
	end
	function c.Security(key)
		return Harness.Security(Harness.Server(sim))[key] or 0
	end
	c.Deferred, c.Drops = c.Security("InboundDeferred"), c.Security("GateDrops.R")
	-- Check delivery order and rule out strikes, gate drops and deferrals into the
	-- server backlog.
	function c.Clean()
		Harness.StepUntil(sim, function()
			return #c.Got == c.Sent
		end, 1800, "every event delivered")
		for i = 1, c.Sent do
			if c.Got[i] ~= i then
				expect(`event {i} arrived as {tostring(c.Got[i])}`).toBe(`event {i} arrived as {i}`)
			end
		end
		expect(#sim.Violations(player)).toBe(0)
		expect(c.Security("GateDrops.R")).toBe(c.Drops)
		expect(c.Security("InboundDeferred")).toBe(c.Deferred)
	end
	-- Find the most R frames sent in any one second window of 60 server frames.
	function c.MostPerSecond()
		local most, from = 0, 1
		for k, at in c.RServer do
			while c.RServer[from] <= at - 60 do
				from += 1
			end
			most = math.max(most, k - from + 1)
		end
		return most
	end
	-- The client has no phase state until the server sends its first PHASE.
	function c.Phase()
		return rt.Client.Phase
	end
	Harness.Frames(sim, 60)
	return c
end

describe("the client's flush timer after a quiet stretch", function()
	for _, mode in Harness.Modes do
		it(
			`a sparse event after a quiet stretch leaves on the next Heartbeat, at any phase (240 FPS, Mode {mode})`,
			function()
				local c = setup(mode, 240)
				local due = {}
				local nextAt = c.Beat + 24
				-- Vary the idle interval to cover every phase of a
				-- four-Heartbeat timer.
				for k = 1, 16 do
					due[nextAt] = true
					nextAt += 24 + k % 8
				end
				local sentAt = {}
				table.insert(c.Hooks, function(beat)
					if due[beat] then
						c.Send(1)
						table.insert(sentAt, beat)
					end
				end)
				local first = #c.RAt
				Harness.StepUntil(c.Sim, function()
					return #sentAt == 16
				end, 600, "16 sparse events sent")
				Harness.Frames(c.Sim, 1)
				expect(#c.RAt - first).toBe(16)
				for k = 1, 16 do
					expect(`event {k} left on Heartbeat {c.RAt[first + k]}`).toBe(
						`event {k} left on Heartbeat {sentAt[k]}`
					)
				end
				c.Clean()
			end
		)

		it(
			`a 1,000-event burst after a quiet stretch leaves in one flush on the next Heartbeat (240 FPS, Mode {mode})`,
			function()
				local c = setup(mode, 240)
				local sentAt = {}
				local fireAt = { [c.Beat + 30] = true, [c.Beat + 271] = true, [c.Beat + 513] = true }
				table.insert(c.Hooks, function(beat)
					if fireAt[beat] then
						c.Send(1000)
						table.insert(sentAt, beat)
					end
				end)
				local first = #c.RAt
				Harness.StepUntil(c.Sim, function()
					return #sentAt == 3
				end, 600, "3 bursts sent")
				Harness.Frames(c.Sim, 1)
				-- Each of three bursts takes ceil(1000 / EventsPerFrame) frames, all in
				-- the flush of the same Heartbeat.
				expect(#c.RAt - first).toBe(12)
				for k = 1, 12 do
					expect(c.RAt[first + k]).toBe(sentAt[math.ceil(k / 4)])
				end
				c.Clean()
			end
		)

		it(`a quiet stretch banks three periods of the timer, never more (240 FPS, Mode {mode})`, function()
			-- After a quiet second the frame mirror is full. ClientFlushBank plus the
			-- period earned in four Heartbeats pays for a frame on each of them, then
			-- one per period.
			local c = setup(mode, 240)
			local from = c.Beat + 1
			table.insert(c.Hooks, function(beat)
				if beat >= from and beat < from + 16 then
					c.Send(1)
				end
			end)
			local first = #c.RAt
			Harness.Frames(c.Sim, 5)
			local at = {}
			for k = first + 1, #c.RAt do
				table.insert(at, c.RAt[k] - from)
			end
			expect(at).toEqual({ 0, 1, 2, 3, 7, 11, 15 })
			c.Clean()
		end)

		it(
			`sustained and intermittent traffic stays at or under FlushHz frames a second (240 FPS, Mode {mode})`,
			function()
				local c = setup(mode, 240)
				local every = 1
				table.insert(c.Hooks, function(beat)
					if beat % every == 0 then
						c.Send(1)
					end
				end)
				for _, n in { 1, 2, 3, 5, 7 } do
					every = n
					local first = #c.RAt
					Harness.Frames(c.Sim, 120)
					local frames = #c.RAt - first
					expect(frames <= 2 * 60 + 3).toBe(true)
					-- At 240, 120 and 80 events per second every slot fills. At 48 and
					-- 34 each event gets its own frame.
					expect(frames >= math.floor(2 * math.min(60, 240 / n) * 0.95)).toBe(true)
				end
				every = math.huge
				-- FlushHz allows 60 frames plus the timer's saved credit.
				expect(c.MostPerSecond() <= 63).toBe(true)
				c.Clean()
			end
		)

		it(
			`a client above the frame budget, in bursts with quiet gaps, is paced by its own mirror (240 FPS, Mode {mode})`,
			function()
				-- Bursts arrive faster than RelFps, so the excess must wait for refill.
				local c = setup(mode, 240, { EventsPerFrame = 8, RelFpsBurst = 60 })
				local ps = Harness.PlayerState(c.Sim, c.Player)
				local sending = true
				table.insert(c.Hooks, function(beat)
					if sending and beat % 9 == 0 then
						c.Send(24)
					end
				end)
				local lowest = math.huge
				local first = #c.RAt
				for _ = 1, 600 do
					Harness.Frames(c.Sim, 1)
					lowest = math.min(lowest, Buckets(ps).RFrames.Tokens)
				end
				sending = false
				expect(#c.RAt - first <= 54 + 10 * 60 + 2).toBe(true)
				expect(lowest >= 1).toBe(true)
				Harness.StepUntil(c.Sim, function()
					lowest = math.min(lowest, Buckets(ps).RFrames.Tokens)
					return #c.Got == c.Sent
				end, 1800, "the backlog delivered")
				expect(lowest >= 1).toBe(true)
				c.Clean()
			end
		)

		it(
			`an opted-in FlushHz 240 sends a steady stream on every Heartbeat of a 240 FPS client (Mode {mode})`,
			function()
				-- Use the minimum datagram charge when sizing the client's
				-- unreliable byte budget.
				local c = setup(
					mode,
					240,
					{ FlushHz = 240, RelFps = 240, UnrelFps = 240, UnrelBps = 17067, UnrelBpsBurst = 1024 }
				)
				local sentAt = {}
				local sending = true
				table.insert(c.Hooks, function(beat)
					if sending then
						c.Send(1)
						c.Face.Input.Fire(beat % 65536)
						table.insert(sentAt, beat)
					end
				end)
				local first, firstU, gotU = #c.RAt, #c.UAt, c.GotU
				Harness.Frames(c.Sim, 120)
				sending = false
				Harness.Frames(c.Sim, 2)
				-- Each event must leave on its own Heartbeat in both an R
				-- frame and a datagram.
				expect(#sentAt >= 479).toBe(true)
				expect(#c.RAt - first).toBe(#sentAt)
				expect(#c.UAt - firstU).toBe(#sentAt)
				for k = 1, #sentAt do
					if c.RAt[first + k] ~= sentAt[k] or c.UAt[firstU + k] ~= sentAt[k] then
						expect(`event {k} left on Heartbeat {c.RAt[first + k]} / {c.UAt[firstU + k]}`).toBe(
							`event {k} left on Heartbeat {sentAt[k]} / {sentAt[k]}`
						)
					end
				end
				expect(c.MostPerSecond() <= 241).toBe(true)
				-- UnrelFps allows 240 datagrams per second, enough for every send.
				expect(c.GotU - gotU).toBe(#sentAt)
				c.Clean()
			end
		)

		it(`FlushHz 120 sends a steady 240 FPS stream on every second Heartbeat (Mode {mode})`, function()
			local c = setup(mode, 240, { FlushHz = 120, RelFps = 120, UnrelFps = 120 })
			local sending = true
			table.insert(c.Hooks, function()
				if sending then
					c.Send(1)
					c.Face.Input.Fire(1)
				end
			end)
			local first, firstU, gotU, sentU = #c.RAt, #c.UAt, c.GotU, 0
			table.insert(c.Hooks, function()
				if sending then
					sentU += 1
				end
			end)
			Harness.Frames(c.Sim, 120)
			sending = false
			Harness.Frames(c.Sim, 2)
			local frames = #c.RAt - first
			-- Allow 120 frames per second plus the timer's saved credit.
			expect(frames >= 239 and frames <= 244).toBe(true)
			for k = first + 2, #c.RAt do
				expect(c.RAt[k] - c.RAt[k - 1] <= 2).toBe(true)
			end
			expect(#c.UAt - firstU).toBe(frames) -- one datagram per flush
			expect(c.MostPerSecond() <= 123).toBe(true)
			-- Several events share each datagram. All must arrive.
			expect(c.GotU - gotU).toBe(sentU)
			-- Only FlushHz 60 uses phase timing, so this client gets no PHASE.
			expect(c.Phase()).toBeNil()
			c.Clean()
		end)

		it(`a 60 FPS client sends on every Heartbeat with a record, as before (Mode {mode})`, function()
			local c = setup(mode, 60)
			local sentAt = {}
			local pattern = { 1, 1, 2, 3, 1, 5, 8, 1, 13, 2 }
			local nextAt, k = c.Beat + 10, 1
			table.insert(c.Hooks, function(beat)
				if beat == nextAt and k <= #pattern then
					c.Send(1)
					table.insert(sentAt, beat)
					nextAt += pattern[k]
					k += 1
				end
			end)
			local first = #c.RAt
			Harness.Frames(c.Sim, 60)
			expect(#sentAt).toBe(#pattern)
			expect(#c.RAt - first).toBe(#pattern)
			for i = 1, #pattern do
				expect(c.RAt[first + i]).toBe(sentAt[i])
			end
			c.Clean()
		end)
	end
end)

describe('ClientFlush "Phase"', function()
	it("a steady stream gets a PHASE record about once a second and one flush per server frame (240 FPS)", function()
		local c = setup("Integrity", 240, nil, { ClientFlush = "Phase" })
		local sending = true
		table.insert(c.Hooks, function()
			if sending then
				c.Send(1)
			end
		end)
		local first = #c.RAt
		Harness.Frames(c.Sim, 240) -- 4 seconds and 960 events
		sending = false
		local phase = c.Phase()
		expect(phase).never.toBeNil()
		-- The first PHASE creates the state. After that the server sends at most one
		-- per second here.
		expect(phase[Slot.SAMPLES] >= 2 and phase[Slot.SAMPLES] <= 4).toBe(true)
		expect(phase[Slot.AIM] > -0.5 and phase[Slot.AIM] < 0.5).toBe(true)
		local frames = #c.RAt - first
		expect(frames >= 230 and frames <= 243).toBe(true)
		expect(c.MostPerSecond() <= 63).toBe(true)
		c.Clean()
	end)

	it("keeps sparse events on their own Heartbeat and a 1,000-event burst in one flush of 4 frames", function()
		local c = setup("Integrity", 240, nil, { ClientFlush = "Phase" })
		-- Give each Heartbeat its own time so the test can measure half a
		-- frame from that point.
		c.Sim._MockNet.SubFrame = true
		local mode = "steady"
		local due, sentAt = {}, {}
		table.insert(c.Hooks, function(beat)
			if mode == "steady" then
				c.Send(1)
			elseif due[beat] == "sparse" then
				c.Send(1)
				table.insert(sentAt, beat)
			elseif due[beat] == "burst" then
				c.Send(1000)
				table.insert(sentAt, beat)
			end
		end)
		-- A steady 2.5 seconds gives the client time to receive PHASE.
		Harness.Frames(c.Sim, 150)
		expect(c.Phase()).never.toBeNil()
		mode = "sparse"
		Harness.Frames(c.Sim, 2) -- final flush of the steady stream
		local nextAt = c.Beat + 30
		for k = 1, 8 do
			due[nextAt] = "sparse"
			nextAt += 24 + k % 8
		end
		due[nextAt + 40] = "burst"
		local first = #c.RAt
		Harness.StepUntil(c.Sim, function()
			return #sentAt == 9
		end, 600, "8 sparse events and a burst sent")
		Harness.Frames(c.Sim, 1)
		expect(#c.RAt - first).toBe(12)
		for k = 1, 8 do
			expect(`event {k} left on Heartbeat {c.RAt[first + k]}`).toBe(`event {k} left on Heartbeat {sentAt[k]}`)
		end
		for k = 9, 12 do
			expect(c.RAt[first + k]).toBe(sentAt[9])
		end
		c.Clean()
	end)

	it("keeps every event and earns no strike when the send of its first asking frame throws twice", function()
		-- The next flush retries the frame with its PHASE_ASK intact. A second ask in
		-- that frame would trigger BadControl and lose all its events.
		local c = setup("Integrity", 240, nil, { ClientFlush = "Phase" })
		local rt = Harness.Client(c.Sim, c.Player)
		local fire, thrown = rt.Transport.FireServer, 0
		rt.Transport.FireServer = function(lane, ...)
			local phase = rt.Client.Phase
			if lane == "R" and thrown < 2 and phase ~= nil and phase[Slot.WROTE] then
				thrown += 1
				error("the remote is gone", 0)
			end
			return fire(lane, ...)
		end
		local sending = true
		table.insert(c.Hooks, function()
			if sending then
				c.Send(1)
			end
		end)
		Harness.Frames(c.Sim, 240) -- 4 seconds and 960 events
		sending = false
		expect(thrown).toBe(2)
		-- The server answers the retained ask or a later one.
		expect(c.Phase()[Slot.SAMPLES] > 0).toBe(true)
		c.Clean()
	end)

	it(
		"in Mode Off aims too: its frames carry no seq8, so each ask carries a token, which the PHASE returns",
		function()
			local c = setup("Off", 240, nil, { ClientFlush = "Phase" })
			local sending = true
			table.insert(c.Hooks, function()
				if sending then
					c.Send(1)
				end
			end)
			Harness.Frames(c.Sim, 180)
			sending = false
			local phase = c.Phase()
			expect(phase).never.toBeNil()
			-- The reply identifies the asking frame by its token.
			expect(phase[Slot.SAMPLES] > 0).toBe(true)
			expect(phase[Slot.SEQ] > 100).toBe(true)
			expect(c.MostPerSecond() <= 63).toBe(true)
			c.Clean()
		end
	)

	-- Stream.AppendPacked stores the bodies in place. The flush seals them there with
	-- the ask and token in front. At 280 events the run exceeds EventsPerFrame.
	for _, perBeat in { 3, 70 } do
		it(`in Mode Off a packed run that asks carries the token ({perBeat * 4} events a frame)`, function()
			local c = setup("Off", 240, nil, { ClientFlush = "Phase" })
			local rt = Harness.Client(c.Sim, c.Player)
			local packed, asks, runs = 0, 0, 0
			local fire = rt.Transport.FireServer
			rt.Transport.FireServer = function(lane, frame, ...)
				local phase = rt.Client.Phase
				if lane == "R" and buffer.len(frame) > 3 and buffer.readu16(frame, 0) == 18 * 256 then
					asks += 1
					expect(buffer.readu8(frame, 2)).toBe((phase[Slot.SEQ] + 1) % 256)
					-- The client sets WROTE before sending so a send that
					-- throws keeps its ask.
					expect(phase[Slot.WROTE]).toBe(true)
					if buffer.readu8(frame, 3) == 0 and buffer.readu8(frame, 4) == Harness.Const.Ctrl.Run then
						runs += 1
					end
				end
				return fire(lane, frame, ...)
			end
			local sending = true
			table.insert(c.Hooks, function()
				if sending then
					c.Send(perBeat)
					if rt.Client.Rel._PackMs ~= nil or rt.Tab[Slot.OWNER] then
						packed += 1
					end
				end
			end)
			Harness.Frames(c.Sim, 180)
			sending = false
			expect(packed > 100).toBe(true)
			expect(asks > 0).toBe(true)
			expect(runs > 0).toBe(true)
			-- The PHASE token identifies the asking frame.
			expect(c.Phase()[Slot.SAMPLES] > 0).toBe(true)
			c.Clean()
		end)
	end

	-- After a live switch to "Timer" the server accepts asks without
	-- answering. A steady client asks once a second, then every 0.25 seconds
	-- once its samples go stale.
	for _, mode in { "Integrity", "Off" } do
		it(`a client asking after a live switch to "Timer" earns no strike and loses no event ({mode})`, function()
			local c = setup(mode, 240, nil, { ClientFlush = "Phase" })
			local rt = Harness.Client(c.Sim, c.Player)
			local counts, first = Harness.Const.PhaseCounts, Slot.COUNTS - 1
			local ASKS, STALE = first + table.find(counts, "Asks"), first + table.find(counts, "Stale")
			local sending = true
			table.insert(c.Hooks, function()
				if sending then
					c.Send(1)
				end
			end)
			Harness.Frames(c.Sim, 150)
			expect(c.Phase()).never.toBeNil()
			c.Sim.ServerNet.Configure({ Server = { ClientFlush = "Timer" } })
			local asks, stale = rt.Tab[ASKS], rt.Tab[STALE]
			Harness.Frames(c.Sim, 300) -- 5 seconds, past PhaseStale
			sending = false
			expect(rt.Tab[STALE] > stale).toBe(true)
			expect(rt.Tab[ASKS] - asks >= 8).toBe(true)
			c.Clean()
		end)
	end
end)

describe("the server's PHASE records", function()
	-- Compare the client's PHASE replies with the frames the server accepts. The server
	-- replies in the same frame as the ask, or at PhaseAfter if no ask comes first. As
	-- on a live server, GetServerTimeNow and Now use different time origins.
	local Signet = ReplicatedStorage.Packages.Signet
	local Const = Harness.Const
	local Caps = require(Signet.Core.Defaults).Caps

	it("answers the frames that ask and the PhaseAfter-th of a key generation: seq8, server time, doubles", function()
		local c = setup("Integrity", 240)
		local sim, player = c.Sim, c.Player
		local net = sim._MockNet
		local server, client = Harness.Server(sim), Harness.Client(sim, player)
		for _, rt in { server, client } do
			rt.Clock.ServerTime = function()
				return MockNet.Now(net) + 1.7e9 + 0.01234
			end
		end
		local Gate = require(Signet.Gate.Gate)
		local ClientModule = require(Signet.Session.Client)
		local onR, onPhase = Gate.OnR, ClientModule.OnPhase
		-- PHASE_ASK comes first after seq8. Records writes it there, or the flush uses
		-- the space before a packed run.
		local asks, replay = {}, false
		local fire = client.Transport.FireServer
		client.Transport.FireServer = function(lane, frame, ...)
			if lane == "R" then
				table.insert(asks, buffer.readu8(frame, 1) == 0 and buffer.readu8(frame, 2) == Const.Ctrl.PhaseAsk)
			end
			return fire(lane, frame, ...)
		end
		-- Record each R frame's seq8, ask, arrival times, server frame and key
		-- generation. Only frames accepted by an established session count.
		local arrivals = {}
		local sentSoFar = 0
		Gate.OnR = function(rt, p, frame, ...)
			local result = onR(rt, p, frame, ...)
			if rt == server and p == player then
				local session = Harness.Session(sim, player)
				local asked = false
				if replay then
					replay = false
				else
					sentSoFar += 1
					asked = asks[sentSoFar]
				end
				table.insert(arrivals, {
					Seq8 = buffer.readu8(frame, 0),
					Seq = if session.RxR then session.RxR.Last else 0, -- full sequence
					Asked = asked,
					Taken = result == Const.Gate.Accept and session.State == "Est",
					Now = MockNet.Now(net),
					ServerTime = rt.Clock.ServerTime(),
					Frame = rt.Frame,
					Generation = session.Generation,
					Step = MockNet.Frame(net),
				})
			end
			return result
		end
		-- Record each PHASE as seq8, stamp and doubles followed by the server frame in
		-- which the client receives it.
		local phases = {}
		ClientModule.OnPhase = function(rt, seq8, stamp, doubles)
			if rt == client then
				table.insert(phases, `{seq8} {stamp} {doubles} @ {MockNet.Frame(net)}`)
			end
			return onPhase(rt, seq8, stamp, doubles)
		end
		local up = Harness.CaptureC2S(sim, player, "R")
		local ok, err = pcall(function()
			local mode, burst = "steady", {}
			table.insert(c.Hooks, function(beat)
				if mode == "steady" then
					-- A burst of 1,000 events leaves in one flush of four frames.
					c.Send(if burst[beat] then 1000 else 1)
				end
			end)
			burst[c.Beat + 300] = true
			burst[c.Beat + 700] = true
			Harness.Frames(c.Sim, 200) -- 3.3 seconds
			-- After 1.5 quiet seconds, replay an old frame before traffic resumes. The
			-- gate must refuse it.
			mode = "quiet"
			Harness.Frames(c.Sim, 90)
			replay = true
			MockNet.Deliver(net, player, "R", up[#up - 30])
			mode = "steady"
			burst[c.Beat + 180] = true
			Harness.Frames(c.Sim, 90)
			-- Changing keys just after a PHASE resets the count. The client asks again
			-- after the first PHASE for the new keys.
			local seen = #phases
			Harness.StepUntil(c.Sim, function()
				return #phases > seen
			end, 120, "a PHASE")
			mode = "quiet"
			Harness.Frames(c.Sim, 2)
			local generation = Harness.Session(sim, player).Generation
			ClientModule.OnRehello(client, 1)
			-- The phase state belongs to the previous keys.
			expect(c.Phase()).toBeNil()
			Harness.StepUntil(c.Sim, function()
				return Harness.Session(sim, player).Generation > generation and Harness.Ready(sim, player)
			end, 120, "new keys")
			mode = "steady"
			burst[c.Beat + 2] = true
			Harness.Frames(c.Sim, 150)
			mode = "quiet"
			Harness.Frames(c.Sim, 10)
		end)
		Gate.OnR, ClientModule.OnPhase = onR, onPhase
		if not ok then
			error(err, 0)
		end
		-- Derive the expected replies from arrivals. Each PHASE echoes seq8 and stamps
		-- server time in 0.1 ms units modulo 2^24. Count each accepted frame that
		-- shares its predecessor's server frame since the last PHASE.
		local expected = {}
		local generation, frame, doubles, told = nil, -1, 0, false
		local refused, withDoubles, afterDoubles, unasked = 0, 0, 0, 0
		for _, a in arrivals do
			if not a.Taken then
				refused += 1
				continue
			end
			if a.Generation ~= generation then
				generation, frame, doubles, told = a.Generation, -1, 0, false
			end
			if a.Frame == frame then
				doubles += 1
			end
			frame = a.Frame
			if a.Asked or (not told and a.Seq >= Caps.PhaseAfter) then
				told = true
				unasked += if a.Asked then 0 else 1
				local stamp = math.floor(a.ServerTime * Caps.PhaseStampHz) % 16777216
				table.insert(expected, `{a.Seq8} {stamp} {math.min(doubles, 255)} @ {a.Step + 1}`)
				if doubles > 0 then
					withDoubles += 1
				elseif withDoubles > 0 then
					afterDoubles += 1
				end
				doubles = 0
			end
		end
		expect(phases).toEqual(expected)
		-- Check that the run includes refusals, doubles followed by replies without
		-- doubles, one unsolicited PHASE per key generation and replies to asks.
		expect(refused >= 1).toBe(true)
		expect(withDoubles >= 2 and afterDoubles >= 2).toBe(true)
		expect(generation > arrivals[1].Generation).toBe(true)
		expect(unasked).toBe(2)
		expect(#expected >= 8).toBe(true)
	end)
end)

describe("a frame the server refuses", function()
	it("gets no PHASE, though its first record asks for one", function()
		local Signet = ReplicatedStorage.Packages.Signet
		local RecordsModule = require(Signet.Wire.Records)
		local Stream = require(Signet.Sched.Stream)
		local c = setup("Integrity", 240)
		local client = Harness.Client(c.Sim, c.Player)
		local written, write = 0, RecordsModule.WritePhase
		RecordsModule.WritePhase = function(...)
			written += 1
			return write(...)
		end
		local ok, err = pcall(function()
			-- The gate reads PHASE_ASK before the forbidden control record makes it
			-- reject the frame.
			RecordsModule.WritePhaseAsk(client.Client.Ctrl)
			local bad = buffer.create(2)
			buffer.writeu8(bad, 1, 255)
			Stream.AppendRaw(client.Client.Ctrl, bad, 0, 2, nil, 0, 0, nil, 0)
			Wake.MarkDirty(client)
			Harness.Frames(c.Sim, 4)
			expect(#c.Sim.Violations(c.Player) > 0).toBe(true)
			expect(written).toBe(0)
		end)
		RecordsModule.WritePhase = write
		if not ok then
			error(err, 0)
		end
	end)
end)

describe("Sched/Phase loads with the first PHASE record", function()
	-- A fresh package and testkit isolate each simulation's module cache. Only the
	-- client needs Phase. FlushClient reaches it through cs.Phase, which
	-- Session/Client creates on the first PHASE after the join. A server using the
	-- timer never sends one.
	local PHASE_AFTER = require(ReplicatedStorage.Packages.Signet.Core.Defaults).Caps.PhaseAfter
	local function freshSim(name: string, server: { [string]: any }?)
		local fresh, loaded = TestHost.Raw.NewRequireScope()
		local FreshNet = fresh(ReplicatedStorage.Packages.Signet)
		local FreshTest = fresh(ReplicatedStorage.DevPackages.SignetTest)
		local tt = FreshNet.T
		local bundle = FreshNet.Define(name, {
			-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
			Small = FreshNet.ToServerArgs(function(index: number, value: number) end, {
				Hot = true,
				RateLimit = { PerSecond = 65535, Burst = 65535 },
			})(tt.U16, tt.F32),
		})
		local sim = FreshTest.Loopback(bundle, { Mode = "Integrity", Config = config(nil, server) })
		local player = sim.Players[1]
		Harness.ClientFps(sim, player, 240)
		local got = 0
		sim.Server.Small.On(function()
			got += 1
		end)
		local face = sim.As(player)
		local sent = 0
		local pkg = ReplicatedStorage.Packages.Signet
		return {
			Sim = sim,
			Loaded = function(module: Instance): boolean
				return loaded(module)
			end,
			Phase = pkg.Sched.Phase,
			FlushClient = pkg.Sched.FlushClient,
			ClientPhase = function()
				return sim._ClientRuntime(player).Client.Phase
			end,
			-- Send one event per server frame and wait for every delivery.
			Stream = function(frames: number)
				for _ = 1, frames do
					sent += 1
					face.Small.Fire(sent, 0.5)
					Harness.Frames(sim, 1)
				end
				Harness.StepUntil(sim, function()
					return got == sent
				end, 600, "every event delivered")
			end,
		}
	end

	itLune('a client of a ClientFlush "Timer" server never loads it', function()
		local c = freshSim("NativeTrimTimer", { ClientFlush = "Timer" })
		local ok, err = pcall(function()
			c.Stream(180)
			expect(c.Loaded(c.FlushClient)).toBe(true)
			expect(c.ClientPhase()).toBeNil()
			expect(c.Loaded(c.Phase)).toBe(false)
		end)
		c.Sim.Destroy()
		if not ok then
			error(err, 0)
		end
	end)

	itLune("a client of a default server loads it with the first PHASE record, after its join", function()
		local c = freshSim("NativeTrimPhase")
		local ok, err = pcall(function()
			-- No join frame prompts a PHASE, so the client reaches Ready without
			-- loading Phase.
			expect(c.ClientPhase()).toBeNil()
			expect(c.Loaded(c.Phase)).toBe(false)
			c.Stream(PHASE_AFTER - 8)
			expect(c.Loaded(c.Phase)).toBe(false)
			c.Stream(16)
			expect(c.ClientPhase()).never.toBeNil()
			expect(c.Loaded(c.Phase)).toBe(true)
			-- One event per server frame leaves the timer in control. The client asks
			-- for no PHASE samples.
			c.Stream(120)
			local phase = c.ClientPhase()
			expect(phase[Slot.SAMPLES]).toBe(0)
			expect(next(phase[Slot.SENTAT])).toBeNil()
		end)
		c.Sim.Destroy()
		if not ok then
			error(err, 0)
		end
	end)
end)

-- A Welcome queued during loading must be installed before the client flushes.
describe("the CONFIRM after a Welcome queued during the load", function()
	local function join(mode, limits)
		local sim = track.Loopback(Bundle, { Mode = mode, Config = config(limits), Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		if mode == "Off" then
			Harness.Frames(sim, 1)
		else
			Harness.StepUntil(sim, function()
				return server.ServerHandshake.Public ~= nil
			end, 120, "static key")
		end
		local mock = sim._MockNet
		local Internal = Net._Internal
		local Runtime = Internal.Runtime
		local player = MockNet.AddPlayer(mock, { LoadDelay = 0, Fps = 70 })
		local seams = MockNet.ClientSeams(mock, player)

		local c = { Sim = sim, Player = player, Beat = 0, RAt = {}, Hooks = {}, Got = {}, Sent = 0, Preloaded = false }
		seams.Scheduler.OnHeartbeat(function()
			c.Beat += 1
			for _, fn in c.Hooks do
				fn(c.Beat)
			end
		end)
		local fire = seams.Transport.FireServer
		seams.Transport.FireServer = function(lane, ...)
			if lane == "R" then
				table.insert(c.RAt, c.Beat)
			end
			return fire(lane, ...)
		end
		local rt = Runtime.New({
			Realm = "Client",
			Name = "ClientTimerJoin",
			Default = false,
			Transport = seams.Transport,
			Clock = seams.Clock,
			Scheduler = seams.Scheduler,
			Entropy = seams.Entropy,
			Host = seams.Host,
		})
		rt.Studio = false
		local record = Internal.BundleRecord(Bundle)
		Runtime.Register(rt, record)
		local face = Internal.Faces.Build(rt, record, "Client")
		sim.Server.Small.On(function(_player, index)
			table.insert(c.Got, index)
		end)
		local alive = function()
			return rt.State == "Created"
		end
		MockNet.Spawn(mock, function()
			Runtime.Preload(rt, alive)
			c.Preloaded = true
		end)
		Harness.StepUntil(sim, function()
			local queued = mock.Conns[player].Queues.H
			return c.Preloaded and queued ~= nil and queued[1] ~= nil
		end, 600, "the queued Welcome")
		expect(#c.RAt).toBe(0)
		c.StartBeat = c.Beat
		-- Read the timer on the first Heartbeat after Start, before an ordinary flush
		-- can reset it.
		table.insert(c.Hooks, function(beat)
			local cs = rt.Client
			if beat == c.StartBeat + 1 and cs ~= nil then
				local hz = if cs.Limits ~= nil then cs.Limits.FlushHz else nil
				c.Installed = { State = cs.State, Acc = rt.Tab[Slot.CREDIT], Hz = hz }
			end
		end)
		MockNet.Spawn(mock, function()
			Runtime.Start(rt)
		end)
		Harness.StepUntil(sim, function()
			return Runtime.IsReady(rt, nil) and Runtime.IsReady(server, player)
		end, 600, "Ready")
		function c.Send(n)
			for _ = 1, n do
				c.Sent += 1
				face.Small.Fire(c.Sent, 0.5)
			end
		end
		c.Runtime, c.Stop = rt, function()
			Runtime.Stop(rt)
		end
		return c
	end

	for _, mode in Harness.Modes do
		it(
			`leaves on the first Heartbeat after Start, and later records keep the timer (70 FPS, Mode {mode})`,
			function()
				local c = join(mode)
				local ok, err = pcall(function()
					expect(c.RAt[1]).toBe(c.StartBeat + 1)
					-- The timer starts at zero, so the balance shows exactly what
					-- installation adds.
					local installed = c.Installed
					expect(installed.State).toBe("Keyed")
					expect(installed.Hz > 0).toBe(true)
					expect(math.abs(installed.Acc - 1 / installed.Hz) < 1e-12).toBe(true)
					-- Sustained traffic uses one flush per period.
					local first = #c.RAt
					local from = c.Beat
					table.insert(c.Hooks, function(beat)
						if beat - from <= 140 then
							c.Send(1)
						end
					end)
					Harness.StepUntil(c.Sim, function()
						return #c.Got == 140
					end, 600, "every event delivered")
					for i = 1, c.Sent do
						if c.Got[i] ~= i then
							expect(`event {i} arrived as {tostring(c.Got[i])}`).toBe(`event {i} arrived as {i}`)
						end
					end
					-- At 70 FPS, 140 Heartbeats take two seconds. Allow twice FlushHz
					-- plus the timer's saved credit.
					expect(#c.RAt - first <= 123).toBe(true)
					expect(#c.Sim.Violations(c.Player)).toBe(0)
				end)
				c.Stop()
				if not ok then
					error(err, 0)
				end
			end
		)

		-- At FlushHz 120 the default 60 Hz period would give two periods of credit.
		-- Installation must use the rate in the Welcome.
		it(`an opted-in FlushHz 120 banks exactly one of its own periods at install (70 FPS, Mode {mode})`, function()
			local c = join(mode, { FlushHz = 120, RelFps = 120, UnrelFps = 120 })
			local ok, err = pcall(function()
				expect(c.RAt[1]).toBe(c.StartBeat + 1)
				local installed = c.Installed
				expect(installed.State).toBe("Keyed")
				expect(installed.Hz).toBe(120)
				expect(math.abs(installed.Acc - 1 / 120) < 1e-12).toBe(true)
				expect(#c.Sim.Violations(c.Player)).toBe(0)
			end)
			c.Stop()
			if not ok then
				error(err, 0)
			end
		end)
	end
end)
