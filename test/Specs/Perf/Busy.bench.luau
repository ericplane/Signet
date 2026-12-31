--!nonstrict
-- These cases measure a 100-player server, delivery to 50 clients, and one client's
-- receives, larger sends and calls.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RELAX = {
	Server = {
		Limits = {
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
		},
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
		BacklogSoft = 8388608,
		BacklogHard = 33554432,
		MemoryCeiling = 67108864,
		ShieldCpu = math.huge,
		HandlerCpu = { PerSecond = 1, Burst = 2.5 },
	},
}

local function trimmed(list, n)
	local sorted = table.move(list, 1, n, 1, table.create(n))
	table.sort(sorted)
	local from, to = n // 10 + 1, n - n // 10
	local sum = 0
	for i = from, to do
		sum += sorted[i]
	end
	return sum / (to - from + 1)
end

local function setup(require, _mode)
	local Pkg = ReplicatedStorage.Packages.Signet
	local Net = require(Pkg)
	local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
	local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
	local Flush = require(Pkg.Sched.Flush)
	local Client = require(Pkg.Session.Client)
	local Groups = require(Pkg.Features.Groups)
	local Near = require(Pkg.Features.Near)
	local Runtime = Net._Internal.Runtime
	local t = Net.T

	local Mixed = t.Struct({
		name = t.String(32),
		title = t.Optional(t.String(32)),
		level = t.U16,
		guild = t.Optional(t.Struct({
			name = t.String(32),
			rank = t.U8,
			motto = t.Optional(t.String(64)),
		})),
		settings = t.Struct({
			volume = t.U8,
			sensitivity = t.F32,
			language = t.Optional(t.String(16)),
		}),
		lastMessage = t.Optional(t.String(128)),
	})
	local bundle = Net.Define("BusyBench", {
		SmallAuto = Net.ToClientArgs(function(_code: number, _v: number) end)(t.U8, t.F32),
		Unrel = Net.ToClient(t.Struct({ a = t.U16, b = t.F32 }), { Delivery = "Unreliable" }),
		Records = Net.Value(
			t.Map(t.U16, t.Struct({ count = t.U16, level = t.U8, equipped = t.Bool }), 4096),
			{ Delta = true }
		),
		MixedDown = Net.ToClient(Mixed, { Broadcast = "Always" }),
		AskClient = Net.CallClient(t.U32, t.U32),
	}, { Audience = "Everyone" })

	local mixedVal = {
		name = "Builderman_4211",
		title = "Veteran",
		level = 42,
		guild = { name = "Night Owls", rank = 3, motto = "gg" },
		settings = { volume = 70, sensitivity = 0.5, language = "en-US" },
		lastMessage = "anyone trading rare sword for pets meet at spawn",
	}
	local records = {}
	for id = 1, 2000 do
		records[id] = { count = id % 900, level = id % 99 + 1, equipped = id % 5 == 0 }
	end
	local patchA, patchB = {}, {}
	for k = 1, 20 do
		local id = k * 97
		local r = records[id]
		patchA[id] = { count = r.count + 1, level = r.level, equipped = not r.equipped }
		patchB[id] = { count = r.count, level = r.level, equipped = r.equipped }
	end

	local function readyAll(sim)
		local srt = sim._ServerRuntime
		for _ = 1, 30000 do
			local ok = true
			for _, p in sim.Players do
				if not (Runtime.IsReady(srt, p) and Runtime.IsReady(sim._ClientRuntime(p), nil)) then
					ok = false
					break
				end
			end
			if ok then
				return
			end
			MockNet.Step(sim._MockNet)
		end
		error("Busy: handshakes did not finish")
	end

	-- One player suffices to measure client receives, larger sends
	-- and calls over loopback.
	local sim1 = SignetTest.Loopback(bundle, { Players = 1, Seed = 7, Config = RELAX, Manual = true })
	readyAll(sim1)
	local p1 = sim1.Players[1]
	local S1, C1 = sim1.Server, sim1.As(p1)
	local _srt1, crt1, mock1 = sim1._ServerRuntime, sim1._ClientRuntime(p1), sim1._MockNet
	local heard1 = 0
	local function inc1()
		heard1 += 1
	end
	C1.MixedDown.On(inc1)
	C1.AskClient.Handle(function(x)
		return x
	end)
	sim1.Step(4)

	local probe1 = { Recv = false, Sec = 0, Runs = 0 }
	for _, name in { "OnR", "OnB" } do
		local orig = Client[name]
		Client[name] = function(rt, ...)
			if probe1.Recv and rt == crt1 then
				local t0 = os.clock()
				orig(rt, ...)
				probe1.Sec += os.clock() - t0
				probe1.Runs += 1
				return
			end
			orig(rt, ...)
		end
	end

	-- The 100-player simulation also measures delivery to 50 clients. Fixed player
	-- positions make Net.Near repeatable in Lune.
	local posMap = {}
	local cfg100 = { Server = table.clone(RELAX.Server) }
	cfg100.Server.PlayerPosition = function(player)
		return posMap[player]
	end
	local sim100 = SignetTest.Loopback(bundle, { Players = 100, Seed = 9, Config = cfg100, Manual = true })
	readyAll(sim100)
	local srt100, mock100 = sim100._ServerRuntime, sim100._MockNet
	local S100 = sim100.Server
	local players100 = sim100.Players
	for i, p in players100 do
		-- Only the first 5 players are near the origin.
		posMap[p] = if i <= 5 then Vector3.new(i * 2, 0, 0) else Vector3.new(1000 + i * 10, 0, 0)
	end
	local group5 = Groups.Get(srt100, "Party5")
	local list10 = table.create(10)
	for i = 1, 10 do
		if i <= 5 then
			group5:Add(players100[i])
		end
		list10[i] = players100[i]
	end
	local nearOrigin = Vector3.new(0, 0, 0)
	local heard100 = 0
	local function inc100()
		heard100 += 1
	end
	for _, p in players100 do
		local C = sim100.As(p)
		C.SmallAuto.On(inc100)
		C.Unrel.On(inc100)
		C.Records.Observe(inc100)
	end
	S100.Records.Set(records)
	for _ = 1, 6 do
		MockNet.Step(mock100)
	end

	-- Time Flush.Heartbeat on the 100-player server and subtract the mock transport
	-- time as Scaling.bench does.
	local probe100 = { Armed = false, InBeat = false, Flush = 0, Engine = 0 }
	local tr100 = srt100.Transport
	for _, name in { "FireClient", "FireAllClients" } do
		local orig = tr100[name]
		tr100[name] = function(...)
			if probe100.InBeat then
				local t0 = os.clock()
				orig(...)
				probe100.Engine += os.clock() - t0
				return
			end
			orig(...)
		end
	end
	local origBeat = Flush.Heartbeat
	Flush.Heartbeat = function(rt, dt)
		if probe100.Armed and rt == srt100 then
			probe100.Armed = false
			probe100.InBeat = true
			local t0 = os.clock()
			origBeat(rt, dt)
			probe100.Flush = os.clock() - t0
			probe100.InBeat = false
			return
		end
		origBeat(rt, dt)
	end

	local samples = table.create(1024, 0)
	local st = {}

	function st.ServerFrame100(n, send)
		for i = 1, n do
			local t0 = os.clock()
			send(i)
			local sendT = os.clock() - t0
			probe100.Armed, probe100.Flush, probe100.Engine = true, 0, 0
			MockNet.Step(mock100)
			assert(not probe100.Armed, "srt100 flush did not run")
			samples[i] = sendT + (probe100.Flush - probe100.Engine)
		end
		return trimmed(samples, n) * n
	end

	function st.ClientRecv1(n, fireServer)
		for i = 1, n do
			fireServer(i)
			probe1.Sec, probe1.Runs = 0, 0
			probe1.Recv = true
			for _ = 1, 4 do
				MockNet.Step(mock1)
				if probe1.Runs > 0 then
					break
				end
			end
			probe1.Recv = false
			assert(probe1.Runs > 0, "client receive did not run")
			samples[i] = probe1.Sec
		end
		return trimmed(samples, n) * n
	end

	local s2cDone = 0
	local function callClientWorker(v)
		local res = S1.AskClient.Try(p1, v)
		if res.Ok and res.Value == v then
			s2cDone += 1
		end
	end
	function st.CallClient(n)
		for i = 1, n do
			s2cDone = 0
			local t0 = os.clock()
			for k = 1, 4 do
				MockNet.Spawn(mock1, callClientWorker, i * 4 + k)
			end
			for _ = 1, 20 do
				MockNet.Step(mock1)
				if s2cDone >= 4 then
					break
				end
			end
			samples[i] = (os.clock() - t0) / 4
			assert(s2cDone >= 4, "CallClient did not finish")
		end
		return trimmed(samples, n) * n
	end

	local useA = true
	st.S100 = S100
	st.Group5 = group5
	st.List10 = list10
	st.Near = function()
		return Near.Predicate(srt100, nearOrigin, 20)
	end
	st.PatchNext = function()
		local p = if useA then patchA else patchB
		useA = not useA
		S100.Records.Patch(p)
	end
	st.S1 = S1
	st.MixedVal = mixedVal
	return st
end

return {
	Name = "Busy",
	Setup = setup,
	Cases = {
		{
			Name = "P=100 FireGroup 5 of 100 players (send + flush)",
			Iterations = 60,
			Run = function(st, n)
				local face, g = st.S100.SmallAuto, st.Group5
				return st.ServerFrame100(n, function(i)
					face.FireGroup(g, i % 256, 0.5)
				end)
			end,
		},
		{
			Name = "P=100 FireList 10 of 100 players (send + flush)",
			Iterations = 60,
			Run = function(st, n)
				local face, list = st.S100.SmallAuto, st.List10
				return st.ServerFrame100(n, function(i)
					face.FireList(list, i % 256, 0.5)
				end)
			end,
		},
		{
			Name = "P=100 FireFilter Net.Near 5 of 100 (send + flush)",
			Iterations = 60,
			Run = function(st, n)
				local face, near = st.S100.SmallAuto, st.Near
				return st.ServerFrame100(n, function(i)
					face.FireFilter(near(), i % 256, 0.5)
				end)
			end,
		},
		{
			Name = "P=100 FireAll (u8,f32) x5 Auto copies (send + flush)",
			Iterations = 30,
			Run = function(st, n)
				local face = st.S100.SmallAuto
				return st.ServerFrame100(n, function(i)
					for k = 1, 5 do
						face.FireAll((i + k) % 256, 0.5)
					end
				end)
			end,
		},
		{
			Name = "P=100 FireAll Unreliable {u16,f32} x10 (send + flush)",
			Iterations = 60,
			Run = function(st, n)
				local face = st.S100.Unrel
				return st.ServerFrame100(n, function(i)
					for k = 1, 10 do
						face.FireAll({ a = (i + k) % 65536, b = 0.5 })
					end
				end)
			end,
		},
		{
			Name = "P=100 S12 Keyed Delta Patch 20/2000 (send + flush)",
			Iterations = 30,
			Run = function(st, n)
				return st.ServerFrame100(n, st.PatchNext)
			end,
		},
		{
			Name = "S5 MixedDown strings: client OnB receive",
			Iterations = 100,
			Run = function(st, n)
				local face, v = st.S1.MixedDown, st.MixedVal
				return st.ClientRecv1(n, function()
					face.FireAll(v)
				end)
			end,
		},
		{
			Name = "S2C CallClient round trip, 4 callers (per call)",
			Iterations = 40,
			Run = function(st, n)
				return st.CallClient(n)
			end,
		},
	},
}
