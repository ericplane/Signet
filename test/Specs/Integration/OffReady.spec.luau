--!nonstrict
-- Unsigned broadcasts have no sequence number to mark the end of a startup drain.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Records = require(Signet.Wire.Records)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local MockNet = Harness.MockNet
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("IntegrationOffReady", {
	Note = Net.ToClient(t.U16),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Ping = Net.ToServer(t.U16),
})
-- Register this define late so its held records drain before LIVE.
local Late = Net.Define("IntegrationOffReadyLate", {
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
})
local lateRecord = Internal.BundleRecord(Late)

local UNSIGNED = { Profile = { ServerToClient = "Unsigned" } }
local SIGNED = { Profile = { ServerToClient = "Signed" } }
local SETUPS = {
	{ "Off", { Mode = "Off" } },
	{ "PlainS2C", { Mode = "Integrity", Config = UNSIGNED } },
	{ "Integrity", { Mode = "Integrity", Config = SIGNED } },
}
local UNSIGNED_SETUPS = { SETUPS[1], SETUPS[2] }

local track = Harness.Tracker()
afterEach(track.Cleanup)
local restore = {}
afterEach(function()
	for _, undo in restore do
		undo()
	end
	table.clear(restore)
end)

local function build(options, extra)
	local o = table.clone(options)
	for k, v in extra do
		o[k] = v
	end
	return track.Loopback(Bundle, o)
end

-- Record calls to this player in transport order as lane@frame. FireAllClients reaches
-- the player on B and V alongside direct FireClient calls.
local function calls(sim, player)
	local net = sim._MockNet
	local transport = Harness.Server(sim).Transport
	local log = {}
	local fireClient, fireAll = transport.FireClient, transport.FireAllClients
	transport.FireClient = function(lane, p, ...)
		if p == player then
			table.insert(log, `{lane}@{MockNet.Frame(net)}`)
		end
		return fireClient(lane, p, ...)
	end
	transport.FireAllClients = function(lane, ...)
		table.insert(log, `{lane}@{MockNet.Frame(net)}`)
		return fireAll(lane, ...)
	end
	return log
end

-- Count REKEY records on the player's control lane at join and on every rotation.
local function rekeys(sim, player)
	local session = Harness.Session(sim, player)
	local count = { N = 0 }
	local writeRekey = Records.WriteRekey
	Records.WriteRekey = function(s, ...)
		if s == session.Ctrl or s == Harness.Server(sim).Sched.Pay then
			count.N += 1
		end
		return writeRekey(s, ...)
	end
	table.insert(restore, function()
		Records.WriteRekey = writeRekey
	end)
	return count
end

describe("the unsigned drain boundary leaves in the Heartbeat of the drain", function()
	for _, setup in SETUPS do
		local name, options = setup[1], setup[2]
		it(`the client is Ready 4 frames from a join, on the frame of its first server event ({name})`, function()
			local sim = build(options, { Players = 1, Manual = true })
			local alice = sim.Players[1]
			local readyAt, firstAt = nil, nil
			sim.As(alice).Wave.On(function()
				if firstAt == nil then
					firstAt = MockNet.Frame(sim._MockNet)
				end
			end)
			for i = 1, 60 do
				sim.Server.Wave.FireAll(i)
				MockNet.Step(sim._MockNet)
				if readyAt == nil and Harness.Ready(sim, alice) then
					readyAt = MockNet.Frame(sim._MockNet)
				end
				if readyAt ~= nil and firstAt ~= nil then
					break
				end
			end
			if name == "Off" then
				expect(readyAt).toBe(4)
			end
			expect(firstAt).toBe(readyAt)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	for _, setup in UNSIGNED_SETUPS do
		local name, options = setup[1], setup[2]
		it(`the REKEY's control frame follows the drain's R frame and that Heartbeat's B frames ({name})`, function()
			local sim = build(options, { Players = 0, Manual = true })
			local alice = sim.AddPlayer({ LoadDelay = 0.1 })
			local log = calls(sim, alice)
			local session
			local drainedAt = nil
			for i = 1, 120 do
				sim.Server.Wave.FireAll(i)
				MockNet.Step(sim._MockNet)
				session = session or Harness.Session(sim, alice)
				if drainedAt == nil and session ~= nil and session.DrainComplete then
					drainedAt = MockNet.Frame(sim._MockNet)
				end
				if drainedAt ~= nil and Harness.Ready(sim, alice) then
					break
				end
			end
			expect(drainedAt).never.toBeNil()
			local inDrain = {}
			for _, entry in log do
				local lane, at = string.match(entry, "^(%a)@(%d+)$")
				if tonumber(at) == drainedAt then
					table.insert(inDrain, lane)
				end
			end
			-- The final drain copies include the same broadcast as this Heartbeat's B
			-- frame.
			expect(inDrain).toEqual({ "R", "B", "R" })
			expect(Harness.Ready(sim, alice)).toBe(true)
			expect(Harness.Session(sim, alice).Ctrl.Count).toBe(0)
		end)
	end

	it("a signed drain (Integrity) writes its REKEY into the drain's own frame, as before", function()
		local sim = build(SETUPS[3][2], { Players = 0, Manual = true })
		local alice = sim.AddPlayer({ LoadDelay = 0.1 })
		local log = calls(sim, alice)
		local drainedAt = nil
		for i = 1, 120 do
			sim.Server.Wave.FireAll(i)
			MockNet.Step(sim._MockNet)
			local session = Harness.Session(sim, alice)
			if drainedAt == nil and session ~= nil and session.DrainComplete then
				drainedAt = MockNet.Frame(sim._MockNet)
			end
			if drainedAt ~= nil and Harness.Ready(sim, alice) then
				break
			end
		end
		local inDrain = {}
		for _, entry in log do
			local lane, at = string.match(entry, "^(%a)@(%d+)$")
			if tonumber(at) == drainedAt then
				table.insert(inDrain, lane)
			end
		end
		expect(inDrain).toEqual({ "R", "B" })
		expect(Harness.Server(sim).Sched.AfterB[1]).toBeNil()
	end)
end)

describe("a boundary whose player is gone", function()
	for _, setup in UNSIGNED_SETUPS do
		local name, options = setup[1], setup[2]
		it(`a player who leaves inside OnReady gets no boundary frame, and nothing errors ({name})`, function()
			local sim = build(options, { Players = 0, Manual = true })
			local logs = Harness.Logs()
			local alice = sim.AddPlayer({ LoadDelay = 0.1 })
			local left = false
			sim.ServerNet.Server.OnReady(function(player)
				-- The walk still lists this session and its REKEY is still on Ctrl when
				-- OnReady runs.
				sim.RemovePlayer(player)
				left = true
			end)
			local after = 0
			local transport = Harness.Server(sim).Transport
			local fire = transport.FireClient
			transport.FireClient = function(lane, p, ...)
				if p == alice and left then
					after += 1
				end
				return fire(lane, p, ...)
			end
			for i = 1, 120 do
				sim.Server.Wave.FireAll(i)
				MockNet.Step(sim._MockNet)
				if left then
					break
				end
			end
			sim.Step(3)
			logs.Stop()
			expect(left).toBe(true)
			expect(after).toBe(0)
			expect(#logs.Find("FLUSH_ERROR")).toBe(0)
			expect(Harness.Server(sim).Sched.AfterB[1]).toBeNil()
		end)
	end
end)

describe("broadcasts across the unsigned boundary arrive exactly once", function()
	for _, setup in UNSIGNED_SETUPS do
		local name, options = setup[1], setup[2]
		for _, players in { 1, 3 } do
			for _, flushInReady in { false, true } do
				local label = if flushInReady then ", OnReady fires and calls Net.Flush" else ""
				it(`{players} joining player(s), a FireAll every frame{label} ({name})`, function()
					local sim = build(options, { Players = 0, Manual = true })
					local logs, joinedAt, readyAt = {}, {}, {}
					local wave = 0
					local net = sim.ServerNet
					if flushInReady then
						net.Server.OnReady(function(player)
							wave += 1
							sim.Server.Wave.FireAll(wave)
							sim.Server.Note.Fire(player, wave)
							net.Flush()
						end)
					end
					local list = {}
					for p = 1, players do
						-- Stagger the joins so each drain finishes in a separate
						-- Heartbeat with other drains in progress.
						local player = sim.AddPlayer({ LoadDelay = 0.05 + p * 0.07 })
						table.insert(list, player)
						logs[player] = {}
						joinedAt[player] = wave + 1
						sim.As(player).Wave.On(function(v)
							table.insert(logs[player], v)
						end)
					end
					for _ = 1, 240 do
						wave += 1
						sim.Server.Wave.FireAll(wave)
						MockNet.Step(sim._MockNet)
						for _, player in list do
							if readyAt[player] == nil and Harness.Ready(sim, player) then
								readyAt[player] = MockNet.Frame(sim._MockNet)
							end
						end
					end
					sim.Step(5)
					for _, player in list do
						local log = logs[player]
						expect(readyAt[player]).never.toBeNil()
						expect(#log > 0).toBe(true)
						-- Consecutive numbers from the first broadcast to the last rule
						-- out loss, duplication and reordering.
						for k, v in log do
							expect(v).toBe(log[1] + k - 1)
						end
						expect(log[1] <= joinedAt[player]).toBe(true)
						expect(log[#log]).toBe(wave)
						expect(#sim.Violations(player)).toBe(0)
					end
				end)
			end
		end
	end

	for _, setup in UNSIGNED_SETUPS do
		local name, options = setup[1], setup[2]
		it(`a late-acked define's LIVE leaves after the Heartbeat's B frames: every FireAll once ({name})`, function()
			local sim = build(options, { Players = 1 })
			local alice = sim.Players[1]
			local server = Harness.Server(sim)
			Runtime.Register(server, lateRecord)
			local serverFace = Internal.Faces.Build(server, lateRecord, "Server")
			sim.Step(2)
			local client = Harness.Client(sim, alice)
			Runtime.Register(client, lateRecord)
			local got = {}
			Internal.Faces.Build(client, lateRecord, "Client").Wave.On(function(v)
				table.insert(got, v)
			end)
			for i = 1, 30 do
				-- Alice's records wait for DEFINE_ACK and must drain before LIVE.
				serverFace.Wave.FireAll(i)
				Harness.Frames(sim, 1)
			end
			sim.Step(5)
			expect(#got > 0).toBe(true)
			for k, v in got do
				expect(v).toBe(got[1] + k - 1)
			end
			expect(got[#got]).toBe(30)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)

-- Even when another reliable frame fits in the flush, the boundary of an unsigned drain
-- must follow the broadcast frames.
local KB = 1024
local Large = Net.Define("IntegrationOffReadyLarge", {
	Big = Net.ToClient(t.Buffer(1100 * KB)),
})
-- The benchmark's RelaxLimits budget in bench/src/Server/SignetConfig.luau gives the
-- buckets room for many frames.
local RAISED = {
	OutboundBytesPerSecond = 8388608,
	OutboundBurst = 16777216,
	BacklogSoft = 8388608,
	BacklogHard = 33554432,
	MemoryCeiling = 67108864,
}

describe("a late-acked define's LIVE beside a unicast past one frame", function()
	for _, setup in SETUPS do
		local name, options = setup[1], setup[2]
		for _, raised in { false, true } do
			local label = if raised
				then "raised budget, 200 KB every frame"
				else "shipped budget, 100 KB at each offset"
			it(`every FireAll of the late define arrives once ({name}, {label})`, function()
				local bad = {}
				for k = 0, if raised then 0 else 8 do
					local o = table.clone(options)
					o.Players = 1
					o.Config = { Server = if raised then RAISED else nil, Profile = (options.Config or {}).Profile }
					local sim = track.Loopback(Large, o)
					local alice = sim.Players[1]
					local server = Harness.Server(sim)
					Runtime.Register(server, lateRecord)
					local serverFace = Internal.Faces.Build(server, lateRecord, "Server")
					-- With the default limits, wait 120 steps for the buckets to
					-- refill.
					sim.Step(if raised then 2 else 120)
					sim.As(alice).Big.On(function() end)
					local client = Harness.Client(sim, alice)
					Runtime.Register(client, lateRecord)
					local got = {}
					Internal.Faces.Build(client, lateRecord, "Client").Wave.On(function(v)
						table.insert(got, v)
					end)
					for i = 1, 30 do
						-- Alice's records wait for DEFINE_ACK and must drain before
						-- LIVE.
						serverFace.Wave.FireAll(i)
						if raised or i == k + 1 then
							sim.Server.Big.Fire(alice, buffer.create(if raised then 200 * KB else 100 * KB))
						end
						Harness.Frames(sim, 1)
					end
					sim.Step(5)
					local ok = got[#got] == 30 and #sim.Violations(alice) == 0
					for j, v in got do
						ok = ok and v == got[1] + j - 1
					end
					if not ok then
						table.insert(bad, `offset {k}: {table.concat(got, ",")}`)
					end
				end
				expect(bad).toEqual({})
			end)
		end
	end
end)

describe("Mode Off rotates no group keys", function()
	it("a 300 s Off run sends one REKEY, at join; RotateGroupKey sends none", function()
		local sim = build({ Mode = "Off" }, { Players = 0, Manual = true })
		local alice = sim.AddPlayer()
		local count = rekeys(sim, alice)
		local server = Harness.Server(sim)
		local got = 0
		sim.As(alice).Wave.On(function()
			got += 1
		end)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 300, "Ready")
		local epoch = server.GroupKey.Keys and server.GroupKey.Keys.Epoch
		local log = calls(sim, alice)
		for i = 1, 31 do
			sim.Server.Wave.FireAll(i)
			sim.ServerNet.Server.RotateGroupKey()
			-- A total of 310 seconds exceeds both RotateEvery at 300 seconds and the
			-- 5-second minimum for manual rotations.
			sim.Run(10)
		end
		sim.Step(3)
		expect(count.N).toBe(1)
		expect(server.GroupKey.Keys.Epoch).toBe(epoch or 1)
		expect(got).toBe(31)
		local unicast = 0
		for _, entry in log do
			if string.sub(entry, 1, 1) == "R" then
				unicast += 1
			end
		end
		expect(unicast).toBe(0)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	for _, setup in { SETUPS[2], SETUPS[3] } do
		local name, options = setup[1], setup[2]
		it(`Integrity still rotates ({name}): RotateEvery and RotateGroupKey each send a REKEY`, function()
			local sim = build(options, { Players = 0, Manual = true })
			local alice = sim.AddPlayer()
			local count = rekeys(sim, alice)
			local server = Harness.Server(sim)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")
			sim.Server.Wave.FireAll(0)
			sim.Step(2)
			local first = server.GroupKey.Keys.Epoch
			sim.Run(301)
			expect(server.GroupKey.Keys.Epoch).toBe(first % Harness.Const.Wire.EpochMax + 1)
			sim.ServerNet.Server.RotateGroupKey()
			sim.Run(6)
			expect(server.GroupKey.Keys.Epoch).toBe((first + 1) % Harness.Const.Wire.EpochMax + 1)
			expect(count.N).toBe(3)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)
