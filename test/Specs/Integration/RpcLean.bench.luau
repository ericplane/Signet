--!nonstrict
-- The benchmark times a round trip from client Invoke through the server handler and
-- reply.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- A reply takes about 3 frames, so 5 calls per player per frame stay within the
-- InFlight limit of 16.
local CALLS = 5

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
		MemoryCeiling = 67108864,
	},
}

local function callSim(SignetTest, MockNet, bundle, players: number, config, timers, name: string, reply)
	-- Wrap the server's R handler before it connects so the mock can time each
	-- delivery.
	local serverSeams = MockNet.ServerSeams
	MockNet.ServerSeams = function(net)
		local seams = serverSeams(net)
		local connect = seams.Transport.Connect
		seams.Transport.Connect = function(lane, handler)
			if lane ~= "R" then
				return connect(lane, handler)
			end
			return connect(lane, function(...)
				local t0 = os.clock()
				handler(...)
				timers.Recv += os.clock() - t0
			end)
		end
		return seams
	end
	local ok, sim = pcall(SignetTest.Loopback, bundle, { Players = players, Seed = 7, Config = config })
	MockNet.ServerSeams = serverSeams
	assert(ok, sim)
	local handled = 0
	sim.Server[name].Handle(function(_player, x)
		handled += 1
		return reply(x)
	end)
	sim.Step(5)
	local S = sim._ServerRuntime.Sched
	local beat = S.Beat
	S.Beat = function(rt, dt, now)
		local t0 = os.clock()
		local busy = beat(rt, dt, now)
		timers.Beat += os.clock() - t0
		return busy
	end
	-- Reuse idle caller threads to avoid measuring coroutine creation on each Invoke.
	local callers, refused = {}, 0
	for _, player in sim.Players do
		local face = sim.As(player)[name]
		local idle = table.create(64)
		local function newCaller()
			local co
			co = coroutine.create(function(x)
				while true do
					if not pcall(face.Invoke, x) then
						refused += 1
					end
					table.insert(idle, co)
					x = coroutine.yield()
				end
			end)
			return co
		end
		table.insert(callers, function(base: number)
			for k = 1, CALLS do
				local co = table.remove(idle) or newCaller()
				local resumed, err = coroutine.resume(co, (base + k) % 1000000)
				assert(resumed, err)
			end
		end)
	end
	local state = {}
	function state.Run(frames: number, timer: string): number
		local before, handledBefore, refusedBefore = timers[timer], handled, refused
		for i = 1, frames do
			for _, invoke in callers do
				invoke(i * CALLS)
			end
			sim.Step()
		end
		local count = handled - handledBefore
		local made = count + refused - refusedBefore
		assert(made >= (frames - 4) * CALLS * players, `only {made} calls were made in {frames} frames`)
		return (timers[timer] - before) / count * frames
	end
	return state
end

local function idleSim(SignetTest, bundle, players: number, Rpc, holding: boolean?)
	local sim = SignetTest.Loopback(bundle, { Players = players, Seed = 7, Mode = "Off" })
	sim.Step(10)
	local srt = sim._ServerRuntime
	if holding then
		-- Leave one handler waiting per player. The timed sweeps finish before the
		-- 60-second timeout.
		local held = 0
		sim.Server.Hold.Handle(function()
			held += 1
			coroutine.yield()
			return 0
		end)
		for _, player in sim.Players do
			local face = sim.As(player).Hold
			sim.Spawn(function()
				face.Try(1)
			end)
		end
		sim.Step(5)
		assert(held == players, `{held} of {players} calls are in flight`)
	end
	local state = {}
	local now = srt.Clock.Now()
	-- Advance a second per sweep to include the pass that expires idempotency records.
	function state.Second(iterations: number): number
		local t0 = os.clock()
		for _ = 1, iterations do
			now += 1
			Rpc.Sweep(srt, now)
		end
		return os.clock() - t0
	end
	-- Force a deadline check to time the walk with no calls in flight or one per
	-- player.
	function state.Due(iterations: number): number
		local rpc = srt.Rpc
		local elapsed = 0
		for _ = 1, iterations do
			rpc.Earliest = -math.huge
			local t0 = os.clock()
			Rpc.Sweep(srt, now)
			elapsed += os.clock() - t0
		end
		return elapsed
	end
	return state
end

return {
	Name = "Server calls (Loopback, Mode Integrity) and Rpc.Sweep",
	Setup = function(require, _mode)
		local Pkg = ReplicatedStorage.Packages.Signet
		local Net = require(Pkg)
		local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
		local Defaults = require(Pkg.Core.Defaults)
		local Rpc = require(Pkg.Rpc.Rpc)
		local t = Net.T
		local bundle = Net.Define("BenchRpcLean", {
			Echo = Net.Call(t.U32, t.U32, { RateLimit = { PerSecond = 600, Burst = 1000000 }, InFlight = 16 }),
			Hold = Net.Call(t.U8, t.U8, { Timeout = 60 }),
			Small = Net.Call(t.U32, t.U16, { RateLimit = { PerSecond = 600, Burst = 1000000 }, InFlight = 16 }),
			Pair = Net.Call(
				t.U32,
				t.Struct({ id = t.U16, hp = t.F32 }),
				{ RateLimit = { PerSecond = 600, Burst = 1000000 }, InFlight = 16 }
			),
		})
		local function echo(x: number): number
			return x
		end
		-- Only one simulation runs at a time, so one set of timers suffices. Dispatch
		-- looks up Rpc.OnRequest on the module table.
		local timers = { Recv = 0, Beat = 0, Call = 0 }
		local onRequest = Rpc.OnRequest
		Rpc.OnRequest = function(...)
			local t0 = os.clock()
			onRequest(...)
			timers.Call += os.clock() - t0
		end
		local config = table.clone(RELAX)
		if Defaults.Config.Server.ShieldCpu ~= nil then
			config = { Server = table.clone(RELAX.Server) }
			config.Server.ShieldCpu = math.huge
		end
		return {
			One = callSim(SignetTest, MockNet, bundle, 1, config, timers, "Echo", echo),
			Ten = callSim(SignetTest, MockNet, bundle, 10, config, timers, "Echo", echo),
			Small = callSim(SignetTest, MockNet, bundle, 1, config, timers, "Small", function(x: number): number
				return x % 65536
			end),
			Pair = callSim(SignetTest, MockNet, bundle, 1, config, timers, "Pair", function(x: number): any
				return { id = x % 65536, hp = 1.5 }
			end),
			Idle100 = idleSim(SignetTest, bundle, 100, Rpc),
			Idle200 = idleSim(SignetTest, bundle, 200, Rpc),
			Held200 = idleSim(SignetTest, bundle, 200, Rpc, true),
		}
	end,
	Cases = {
		{
			Name = "Echo x5/frame, 1 player: server receive per call",
			Iterations = 120,
			Run = function(state, n)
				return state.One.Run(n, "Recv")
			end,
		},
		{
			Name = "Echo x5/frame, 1 player: Rpc.OnRequest per call",
			Iterations = 120,
			Run = function(state, n)
				return state.One.Run(n, "Call")
			end,
		},
		{
			Name = "U16 reply x5/frame, 1 player: Rpc.OnRequest per call",
			Iterations = 120,
			Run = function(state, n)
				return state.Small.Run(n, "Call")
			end,
		},
		{
			Name = "{ U16, F32 } struct reply x5/frame, 1 player: Rpc.OnRequest per call",
			Iterations = 120,
			Run = function(state, n)
				return state.Pair.Run(n, "Call")
			end,
		},
		{
			Name = "Echo x5/frame, 1 player: server Heartbeat per call",
			Iterations = 120,
			Run = function(state, n)
				return state.One.Run(n, "Beat")
			end,
		},
		{
			Name = "Echo x5/frame each, 10 players: server receive per call",
			Iterations = 60,
			Run = function(state, n)
				return state.Ten.Run(n, "Recv")
			end,
		},
		{
			Name = "Echo x5/frame each, 10 players: Rpc.OnRequest per call",
			Iterations = 60,
			Run = function(state, n)
				return state.Ten.Run(n, "Call")
			end,
		},
		{
			Name = "Echo x5/frame each, 10 players: server Heartbeat per call",
			Iterations = 60,
			Run = function(state, n)
				return state.Ten.Run(n, "Beat")
			end,
		},
		{
			Name = "Rpc.Sweep, 100 idle players: the once-a-second pass",
			Iterations = 400,
			Run = function(state, n)
				return state.Idle100.Second(n)
			end,
		},
		{
			Name = "Rpc.Sweep, 200 idle players: the once-a-second pass",
			Iterations = 400,
			Run = function(state, n)
				return state.Idle200.Second(n)
			end,
		},
		{
			Name = "Rpc.Sweep, 200 idle players: a deadline due, nothing in flight",
			Iterations = 400,
			Run = function(state, n)
				return state.Idle200.Due(n)
			end,
		},
		{
			Name = "Rpc.Sweep, 200 players with a call in flight each: a deadline due",
			Iterations = 100,
			Run = function(state, n)
				return state.Held200.Due(n)
			end,
		},
	},
}
