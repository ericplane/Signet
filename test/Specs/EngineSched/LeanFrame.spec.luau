--!nonstrict
-- Compare broadcast Heartbeats with and without a full walk of the players.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Sealer = require(Signet.Core.CryptoLink).Frame

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Runtime = Net._Internal.Runtime
local t = Net.T

local Bundle = Net.Define("LeanFrameSpec", {
	Snap = Net.ToClient(t.Array(t.U16, 64), { Broadcast = "Always" }),
	Tiny = Net.ToClient(t.U8, { Broadcast = "Always" }),
	Blob = Net.ToClient(t.Buffer(32768), { Broadcast = "Always" }),
	Spot = Net.ToClient(t.AnyInstance, { Broadcast = "Always" }),
	Loose = Net.ToClient(t.Unknown(64), { Broadcast = "Always" }),
	Shout = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Pos = Net.ToClient({ id = t.U16, x = t.U16 }, { Delivery = "Latest", LatestKey = "id" }),
	Prop = Net.ToClient({ id = t.U16, x = t.U16 }, { Delivery = "Latest", LatestKey = "id", Refresh = 0.5 }),
	Note = Net.ToClient(t.U8),
}, { Audience = "Everyone" })

local START = 150 -- first Heartbeat compared after about 30 for setup

-- Remove pacing so frame sizes reflect the sends.
local OPEN = { OutboundBytesPerSecond = 8388608, OutboundBurst = 16777216 }

local function snapshot(i: number): { number }
	local list = table.create(64)
	for k = 1, 64 do
		list[k] = (i * 64 + k) % 65536
	end
	return list
end

local function blob(bytes: number, seed: number): buffer
	local b = buffer.create(bytes)
	for i = 0, bytes - 1 do
		buffer.writeu8(b, i, (i * 7 + seed) % 251)
	end
	return b
end

local HEX = table.create(256)
for i = 0, 255 do
	HEX[i + 1] = string.format("%02x", i)
end
local function hex(b: buffer): string
	local out = table.create(buffer.len(b))
	for i = 0, buffer.len(b) - 1 do
		out[i + 1] = HEX[buffer.readu8(b, i) + 1]
	end
	return table.concat(out)
end

-- Record transport calls and use ProfileDetail to force the reference server through
-- the general path.
local function watched(options: any, generic: boolean)
	local sim = SignetTest.Loopback(Bundle, {
		Players = 0,
		Seed = 7,
		Mode = options.Mode or "Integrity",
		Config = options.Config,
	})
	local srt = sim._ServerRuntime
	local cpu = 0
	srt.Clock.Cpu = function()
		cpu += 1e-6
		return cpu
	end
	sim.Step(10)
	for _ = 1, if options.Players ~= nil then options.Players else 2 do
		sim.AddPlayer()
	end
	if generic then
		expect(Runtime.Configure(srt, { Debug = { ProfileDetail = true } })).toBe(nil)
	end
	sim.Step(10)
	-- Start both simulations on the same Heartbeat so handshake timing cannot shift a
	-- refresh into another frame.
	expect(srt.Frame <= START).toBe(true)
	for _ = srt.Frame + 1, START do
		MockNet.Step(sim._MockNet)
	end
	expect(srt.Frame).toBe(START)
	-- Align the first epoch so rotation falls on the same frame in both simulations.
	if srt.GroupKey.Keys ~= nil then
		srt.GroupKey.RotatedAt = srt.Clock.Now()
	end
	local calls, wrote, counted = {}, 0, false
	local w = { Sim = sim, Runtime = srt, Calls = calls, Lean = 0, Generic = 0, LastB = nil :: buffer? }
	local transport = srt.Transport
	for _, verb in { "FireAllClients", "FireClient" } do
		local real = transport[verb]
		transport[verb] = function(lane, ...)
			local args = table.pack(...)
			local at = if verb == "FireClient" then 2 else 1
			local who = if verb == "FireClient" then args[1].Name else "*"
			table.insert(calls, { verb, lane, who, args.n - at, hex(args[at]) })
			if lane == "B" then
				w.LastB = args[at]
				if not counted then
					counted = true
					if wrote == 0 then
						w.Lean += 1
					else
						w.Generic += 1
					end
				end
			end
			return real(lane, ...)
		end
	end
	srt.Sched.BRefs = setmetatable({}, {
		__newindex = function(self, key, value)
			wrote += 1
			rawset(self, key, value)
		end,
	})
	-- Classify the server Heartbeat by the path its first B frame takes.
	function w.Step(): { string }
		local n = #calls
		wrote, counted = 0, false
		MockNet.Step(sim._MockNet)
		-- Session order can differ between simulations. Compare each player's traffic
		-- separately.
		local i = n + 1
		while i <= #calls do
			local j = i
			while j <= #calls and calls[j][1] == "FireClient" do
				j += 1
			end
			for at = i + 1, j - 1 do
				local entry = calls[at]
				local k = at - 1
				while k >= i and calls[k][3] > entry[3] do
					calls[k + 1] = calls[k]
					k -= 1
				end
				calls[k + 1] = entry
			end
			i = math.max(j, i + 1)
		end
		return MockNet.TakeErrors(sim._MockNet)
	end
	return w
end

-- Give both servers the same sends each frame. Only A can skip the full walk.
local function twins(options: any?)
	local a, b = watched(options or {}, false), watched(options or {}, true)
	local checked = 0
	local pair = { A = a, B = b }
	function pair.Run(frames: number, frame: (sim: any, i: number) -> ())
		for i = 1, frames do
			frame(a.Sim, i)
			frame(b.Sim, i)
			expect(a.Step()).toEqual({})
			expect(b.Step()).toEqual({})
			expect(#a.Calls).toBe(#b.Calls)
			for k = checked + 1, #a.Calls do
				expect(a.Calls[k]).toEqual(b.Calls[k])
			end
			checked = #a.Calls
		end
	end
	-- Compare lane counts, the emptied stream and every player's budget and replay
	-- state.
	function pair.Same()
		local sa, sb = a.Runtime, b.Runtime
		local streamA, streamB = sa.Sched.BStream, sb.Sched.BStream
		for _, key in { "N", "RefN", "RefCommitted", "Count", "Head", "HeadOff", "HeadRef", "Heap", "GenericLeft" } do
			expect({ key, streamA[key] }).toEqual({ key, streamB[key] })
		end
		expect(next(streamA.Member) == nil).toBe(next(streamB.Member) == nil)
		expect(sa.Stats.Lanes.B).toEqual(sb.Stats.Lanes.B)
		expect(sa.Sched.BAppended - sa.Sched.BSealed).toBe(sb.Sched.BAppended - sb.Sched.BSealed)
		expect(sa.GroupKey.TxB.Seq).toBe(sb.GroupKey.TxB.Seq)
		for i, player in a.Sim.Players do
			local other = b.Sim.Players[i]
			expect(sa.Sessions[player].Bucket.Tokens).toBe(sb.Sessions[other].Bucket.Tokens)
		end
		expect(b.Lean).toBe(0)
	end
	return pair
end

-- Collect what the first player in each simulation hears for this member in arrival
-- order.
local function hears(pair: any, member: string, map: (...any) -> any): ({ any }, { any })
	local out = { {}, {} }
	for k, w in { pair.A, pair.B } do
		w.Sim.As(w.Sim.Players[1])[member].On(function(...)
			table.insert(out[k], map(...))
		end)
	end
	return out[1], out[2]
end

local function first(list: { number }): number
	return list[1]
end

local PROFILES = {
	{
		Name = "Integrity (signed, Blake3)",
		Mode = "Integrity",
		Config = { Server = OPEN, Profile = { ServerToClient = "Signed" } },
	},
	{
		Name = "Integrity (signed, Poly1305)",
		Mode = "Integrity",
		Config = { Server = OPEN, Profile = { ServerToClient = "Signed", Mac = "Poly1305" } },
	},
	{
		Name = "Integrity (unsigned to clients)",
		Mode = "Integrity",
		Config = { Server = OPEN, Profile = { ServerToClient = "Unsigned" } },
	},
	{ Name = "Off", Mode = "Off", Config = { Server = OPEN } },
}

describe("the lean B frame", function()
	for _, profile in PROFILES do
		it(`sends the generic path's calls byte for byte: {profile.Name}`, function()
			local pair = twins({ Mode = profile.Mode, Config = profile.Config })
			local gotA, gotB = hears(pair, "Snap", first)
			local kept
			pair.Run(64, function(sim, i)
				if i == 8 then
					kept = pair.A.Runtime.Sched.Lean
				end
				local S = sim.Server
				if i % 4 == 0 then
					S.Snap.FireAll(snapshot(i)) -- two-byte lenRefs
				elseif i % 4 == 1 then
					S.Tiny.FireAll(i % 256) -- one-byte lenRefs
				elseif i % 4 == 2 then
					S.Snap.FireAll(snapshot(i))
					S.Tiny.FireAll(i % 256)
					S.Snap.FireAll(snapshot(i + 1))
				else
					-- Pack 20 KB in one frame to cross the protocol's 16 KB boundary.
					for k = 1, 10 do
						S.Blob.FireAll(blob(2000, i + k))
					end
				end
			end)
			pair.Run(2, function() end)
			pair.Same()
			expect(pair.A.Lean >= 56).toBe(true)
			expect(kept ~= nil and pair.A.Runtime.Sched.Lean == kept).toBe(true)
			expect(#gotA).toBe(48)
			expect(gotA).toEqual(gotB)
		end)
	end

	it("leaves a frame with V lane work, an Instance ref or a unicast record to the generic path", function()
		local pair = twins({ Config = { Server = OPEN } })
		local part = Instance.new("Part")
		part.Parent = workspace
		local kinds = {
			function(S, i)
				S.Shout.FireAll(i)
			end,
			function(S, i)
				S.Pos.FireAll({ id = 3, x = i })
			end,
			function(S, _i)
				S.Spot.FireAll(part)
			end,
			function(S, i, sim)
				S.Note.Fire(sim.Players[1], i % 256)
			end,
		}
		for _, kind in kinds do
			local lean, generic = pair.A.Lean, pair.A.Generic
			pair.Run(8, function(sim, i)
				sim.Server.Snap.FireAll(snapshot(i))
				if i == 4 then
					kind(sim.Server, i, sim)
				end
			end)
			expect(pair.A.Generic > generic).toBe(true)
			expect(pair.A.Lean - lean >= 5).toBe(true)
		end
		pair.Same()
		part:Destroy()
	end)

	it("leaves a lone record with an Instance ref to the generic path", function()
		local pair = twins({ Config = { Server = OPEN } })
		local part = Instance.new("Part")
		part.Parent = workspace
		local gotA, gotB = hears(pair, "Spot", function(instance)
			return instance == part
		end)
		pair.Run(4, function(sim)
			sim.Server.Spot.FireAll(part)
		end)
		pair.Run(2, function() end)
		pair.Same()
		expect(pair.A.Lean).toBe(0)
		expect({ gotA, gotB }).toEqual({ { true, true, true, true }, { true, true, true, true } })
		part:Destroy()
	end)

	it("gives back the custom-data charge of a lone record", function()
		local pair = twins({ Config = { Server = OPEN } })
		local gotA, gotB = hears(pair, "Loose", function(value)
			return value.n
		end)
		pair.Run(4, function(sim, i)
			sim.Server.Loose.FireAll({ n = i })
		end)
		pair.Run(2, function() end)
		pair.Same()
		-- A safety pass forces the general path.
		expect(pair.A.Lean >= 3).toBe(true)
		expect({ gotA, gotB }).toEqual({ { 1, 2, 3, 4 }, { 1, 2, 3, 4 } })
	end)

	it("sends a Refresh member's resends on the Heartbeats the generic path sends them", function()
		local pair = twins({ Config = { Server = OPEN } })
		local gotA, gotB = hears(pair, "Prop", function(value)
			return value.x
		end)
		pair.Run(150, function(sim, i)
			sim.Server.Snap.FireAll(snapshot(i))
			if i == 3 then
				sim.Server.Prop.FireAll({ id = 1, x = 9 })
			end
		end)
		pair.Same()
		expect(pair.A.Lean >= 130).toBe(true)
		expect(#gotA >= 1).toBe(true)
		expect(gotA).toEqual(gotB)
	end)

	it("leaves a record past the protocol's frame to sealBroadcastWhole's pacing", function()
		-- At 24 KB per frame the default 32 KB/s budget soon runs into debt, so the
		-- general path holds records back.
		local pair = twins()
		local gotA, gotB = hears(pair, "Blob", buffer.len)
		pair.Run(40, function(sim, i)
			if i <= 6 then
				sim.Server.Blob.FireAll(blob(24000, i))
			end
		end)
		pair.Same()
		expect(pair.A.Lean).toBe(0)
		expect(gotA).toEqual(gotB)
	end)

	it("fires a 1 KB frame at the established players alone while one is loading", function()
		local pair = twins({ Config = { Server = OPEN } })
		for _, w in { pair.A, pair.B } do
			MockNet.AddPlayer(w.Sim._MockNet, { LoadDelay = 1 })
		end
		local cutoff = 1000
		pair.Run(7, function(sim, i)
			-- Force a stale loading flag. Each send must use the result of charging its
			-- own frame.
			sim._ServerRuntime.Sched.Loading = false
			if i == 2 and sim == pair.A.Sim then
				-- Frame 1 carries 1,000 payload bytes. Use its measured overhead to
				-- make frame 2 exactly 1,024 bytes.
				cutoff += 1024 - #pair.A.Calls[#pair.A.Calls][5] / 2
			end
			sim.Server.Blob.FireAll(blob(if i == 1 then 1000 elseif i == 2 then cutoff else 2000, i))
		end)
		pair.Same()
		expect(pair.A.Lean >= 4).toBe(true)
		local last = pair.A.Calls[#pair.A.Calls]
		expect({ last[1], last[2] }).toEqual({ "FireClient", "B" })
		local smallest = math.huge
		for _, call in pair.A.Calls do
			if call[1] == "FireClient" and call[2] == "B" then
				smallest = math.min(smallest, #call[5] / 2)
			end
		end
		expect(smallest).toBe(1024)
	end)

	for _, profile in PROFILES do
		it(`keeps fire order when the charge's log runs a handler that fires and flushes: {profile.Name}`, function()
			local w = watched({ Mode = profile.Mode, Config = profile.Config }, false)
			local sim, srt = w.Sim, w.Runtime
			local got = {}
			sim.As(sim.Players[1]).Tiny.On(function(v)
				table.insert(got, v)
			end)
			local connection = Net.OnLog(function(record)
				if record.Code == "BROADCAST_OVER_BUDGET" then
					sim.Server.Tiny.FireAll(got[#got] + 2)
					sim.ServerNet.Flush()
				end
			end)
			-- The over-budget window opens after the first 5 seconds.
			sim.Step(400)
			local want = {}
			-- Allow for a safety pass that forces the general path in one of the three
			-- rounds.
			for round = 0, 2 do
				for _ = 1, 5 do
					sim.Server.Tiny.FireAll(100)
					expect(w.Step()).toEqual({})
				end
				sim.Step(2)
				-- Make the next charge report this window.
				local budget = srt.Sched.Budget
				budget.WindowStart, budget.WindowBytes, budget.WarnedAt = srt.Clock.Now() - 6, 1e12, -math.huge
				got[#got] = round * 10
				sim.Server.Tiny.FireAll(round * 10 + 1)
				expect(w.Step()).toEqual({})
				sim.Step(2)
				table.move({ round * 10 + 1, round * 10 + 2 }, 1, 2, #want + 1, want)
			end
			connection:Disconnect()
			local heard = {}
			for _, v in got do
				if v % 10 == 1 or v % 10 == 2 then
					table.insert(heard, v)
				end
			end
			expect(heard).toEqual(want)
		end)
	end

	it("follows a new epoch, and a Config that lowers the frame's size", function()
		local pair = twins({ Config = { Server = OPEN } })
		local gotA, gotB = hears(pair, "Snap", first)
		local function frame(sim, i)
			sim.Server.Snap.FireAll(snapshot(i))
		end
		pair.Run(8, frame)
		for _, w in { pair.A, pair.B } do
			w.Sim.ServerNet.Server.RotateGroupKey()
		end
		pair.Run(400, frame) -- past the 5-second minimum for manual rotation
		pair.Run(2, function() end)
		expect(pair.A.Runtime.GroupKey.Keys.Epoch).toBe(2)
		expect(#gotA).toBe(408)
		expect(gotA).toEqual(gotB)
		-- A 16 MB burst lets 20 KB fit in one frame. At the protocol's 16 KB burst the
		-- same sends need two.
		local function big(sim, i)
			for k = 1, 10 do
				sim.Server.Blob.FireAll(blob(2000, i + k))
			end
		end
		pair.Run(4, big)
		for _, w in { pair.A, pair.B } do
			expect(Runtime.Configure(w.Runtime, { Server = { OutboundBurst = 16384 } })).toBe(nil)
		end
		local before = #pair.A.Calls
		pair.Run(4, big)
		expect(#pair.A.Calls - before > 4).toBe(true)
		pair.Same()
	end)

	it("follows a Profile replaced before the first player joins", function()
		local pair = twins({ Players = 0, Config = { Server = OPEN } })
		local function frame(sim, i)
			sim.Server.Snap.FireAll(snapshot(i))
		end
		pair.Run(4, frame)
		-- The first call creates the epoch.
		expect(pair.A.Lean).toBe(4)
		for _, w in { pair.A, pair.B } do
			expect(Runtime.Configure(w.Runtime, { Profile = { TagBytes = 8 } })).toBe(nil)
		end
		pair.Run(4, frame)
		local got = {}
		for k, w in { pair.A, pair.B } do
			local player = w.Sim.AddPlayer()
			w.Sim.As(player).Snap.On(function(list)
				got[k] = list[1]
			end)
		end
		pair.Run(4, frame)
		pair.Run(2, function() end)
		expect(got).toEqual({ snapshot(4)[1], snapshot(4)[1] })
		-- Replace only Profile so frameProfile must follow the change in its cache. No
		-- client opens these frames.
		for _, w in { pair.A, pair.B } do
			local profile = table.clone(w.Runtime.Profile)
			profile.TagBytes = 4
			w.Runtime.Profile = table.freeze(profile)
		end
		local lean = pair.A.Lean
		pair.Run(4, frame)
		expect(pair.A.Lean).toBe(lean + 4)
	end)
end)

describe("a flush an error ended on a lean frame", function()
	for _, mode in { "Integrity", "Off" } do
		it(
			`a transport call that threw once: the frame leaves on the next flush, before the next one ({mode})`,
			function()
				local w = watched({ Mode = mode, Config = { Server = OPEN } }, false)
				local got = {}
				w.Sim.As(w.Sim.Players[1]).Snap.On(function(list)
					table.insert(got, list[1])
				end)
				local transport = w.Runtime.Transport
				local fire, failed = transport.FireAllClients, false
				transport.FireAllClients = function(lane, ...)
					if lane == "B" and not failed then
						failed = true
						error("one B transport failure")
					end
					return fire(lane, ...)
				end
				-- A resting server would flush twice in this step.
				w.Runtime.Sched.Air[AIR.RESTING] = false
				w.Sim.Server.Snap.FireAll(snapshot(1))
				w.Step()
				expect(failed).toBe(true)
				expect(#w.Runtime.Sched.BFrames).toBe(1)
				w.Sim.Server.Snap.FireAll(snapshot(2))
				expect(w.Step()).toEqual({})
				w.Sim.Step(2)
				expect(got).toEqual({ snapshot(1)[1], snapshot(2)[1] })
				expect(w.Runtime.Stats.Lanes.B.FramesOut >= 2).toBe(true)
				expect(#w.Runtime.Sched.BFrames).toBe(0)
			end
		)
	end

	-- Use signed frames because the lean path writes unsigned frames itself. A lone
	-- record also moves in place before sealing.
	for _, sends in { 1, 2 } do
		it(`a seal that threw once: the records leave whole on the next flush ({sends} a frame)`, function()
			local w = watched({ Config = { Server = OPEN, Profile = { ServerToClient = "Signed" } } }, false)
			local got = {}
			w.Sim.As(w.Sim.Players[1]).Snap.On(function(list)
				table.insert(got, list[1])
			end)
			local function send(i: number)
				for k = 1, sends do
					w.Sim.Server.Snap.FireAll(snapshot(10 * i + k))
				end
			end
			send(1)
			expect(w.Step()).toEqual({})
			local original, failed = Sealer.Seal, false
			Sealer.Seal = function(...)
				if not failed then
					failed = true
					error("one seal failure")
				end
				return original(...)
			end
			send(2)
			w.Step()
			Sealer.Seal = original
			expect(failed).toBe(true)
			send(3)
			expect(w.Step()).toEqual({})
			w.Sim.Step(2)
			local want = {}
			for i = 1, 3 do
				for k = 1, sends do
					table.insert(want, snapshot(10 * i + k)[1])
				end
			end
			expect(got).toEqual(want)
		end)
	end

	it("a frame an earlier flush left listed leaves first, by the generic fire", function()
		local w = watched({ Config = { Server = OPEN } }, false)
		local S = w.Runtime.Sched
		for i = 1, 3 do
			w.Sim.Server.Snap.FireAll(snapshot(i))
			expect(w.Step()).toEqual({})
		end
		expect(w.Lean >= 2).toBe(true)
		local generic = w.Generic
		-- Clients see a replay, so check only the order of the transport calls.
		local left = w.LastB :: buffer
		rawset(S.BFrames, 1, left)
		w.Sim.Server.Snap.FireAll(snapshot(2))
		local n = #w.Calls
		expect(w.Step()).toEqual({})
		expect(#w.Calls).toBe(n + 2)
		expect(w.Calls[n + 1][5]).toBe(hex(left))
		expect(w.Generic).toBe(generic + 1)
		-- Queue a V frame as well.
		table.insert(S.VFrames, left)
		S.Dirty = true -- state left by the error
		w.Sim.Server.Snap.FireAll(snapshot(3))
		n = #w.Calls
		expect(w.Step()).toEqual({})
		expect({ w.Calls[n + 2][2], w.Calls[n + 2][5] }).toEqual({ "V", hex(left) })
		expect(#S.VFrames).toBe(0)
	end)
end)
