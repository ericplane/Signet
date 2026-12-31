--!nonstrict
-- The benchmark measures server receive time per sealed client frame.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- lune/bench-run --set=EvictMb=192 (absent elsewhere)
local settings = (_G :: any).SignetBench or {}
local EVICT_BYTES = (tonumber(settings.EvictMb) or 4) * 1024 * 1024

local RAISED = { PerSecond = 65535, Burst = 65535 }
local MANY = 100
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
		},
		MemoryCeiling = 67108864,
	},
}
local MIXED = {
	name = "Builderman",
	title = "Grand Champion",
	level = 42,
	guild = { name = "Night Owls", rank = 3, motto = "Never give up" },
	settings = { volume = 80, sensitivity = 0.5, language = "en-US" },
	lastMessage = "anyone trading rare sword for pets meet at spawn",
}

-- Average the middle 80% of frame times so a collection or preemption inside one call
-- does not distort the gate's cost.
local function trimmed(list: { number }, n: number): number
	local sorted = table.move(list, 1, n, 1, table.create(n))
	table.sort(sorted)
	local from, to = n // 10 + 1, n - n // 10
	local sum = 0
	for i = from, to do
		sum += sorted[i]
	end
	return sum / (to - from + 1)
end

local function define(Net)
	local t = Net.T
	local Mixed = t.Struct({
		name = t.String(32),
		title = t.Optional(t.String(32)),
		level = t.U16,
		guild = t.Optional(t.Struct({ name = t.String(32), rank = t.U8, motto = t.Optional(t.String(64)) })),
		settings = t.Struct({ volume = t.U8, sensitivity = t.F32, language = t.Optional(t.String(16)) }),
		lastMessage = t.Optional(t.String(128)),
	})
	local defs = {
		MixedUp = Net.ToServer(Mixed, { RateLimit = RAISED }),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments
		Small = Net.ToServerArgs(function(code: number, value: number) end, { Hot = true, RateLimit = RAISED })(
			t.U8,
			t.F32
		),
	}
	for i = 1, MANY do
		defs[string.format("Event%03d", i)] = Net.Duplex({ a = t.U16, b = t.F32 })
	end
	return Net.Define("RecvFrame", defs, { Audience = "Everyone" })
end

return {
	Name = "Server receive per frame (Loopback, Mode Integrity)",
	Setup = function(require, _mode)
		local Pkg = ReplicatedStorage.Packages.Signet
		local Net = require(Pkg)
		local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local Armed = require(Pkg.Sched.Armed)
		local Bank = require(Pkg.Gate.Bank)
		local Defaults = require(Pkg.Core.Defaults)
		local CryptoLink = require(Pkg.Core.CryptoLink)
		local Evict = require(ReplicatedStorage.SignetDev.Test.Helpers.Benchmarks.Evict)
		local bundle = define(Net)
		local config = { Server = table.clone(RELAX.Server) }
		if Defaults.Config.Server.ShieldCpu ~= nil then
			-- The benchmark delivers frames faster than a Heartbeat window allows.
			config.Server.ShieldCpu = math.huge
		end
		local function unlimited(b)
			b.Rate = 1e15
			b.Cap = 1e15
			b.Tokens = 1e15
		end
		-- On selects the stage to time among mac, parse and dispatch.
		local mac = { On = false :: any, Seconds = 0 }
		local function world(count: number)
			local sim = SignetTest.Loopback(bundle, { Players = count, Seed = 7, Config = config })
			local srt = sim._ServerRuntime
			local w = { Sim = sim, Rt = srt, Received = 0, Players = sim.Players, Clients = {}, Kept = {} }
			local function count1()
				w.Received += 1
			end
			sim.Server.Small.On(count1)
			sim.Server.MixedUp.On(count1)
			for i = 1, MANY do
				sim.Server[string.format("Event%03d", i)].On(count1)
			end
			sim.Step(5)
			-- Gate.OnR calls the listeners itself only on a published server.
			srt.Studio = false
			for i, player in sim.Players do
				local client = sim.As(player)
				local many = table.create(MANY)
				for k = 1, MANY do
					many[k] = client[string.format("Event%03d", k)]
				end
				w.Clients[i] = { Small = client.Small, MixedUp = client.MixedUp, Many = many }
				local list = {}
				w.Kept[i] = list
				local transport = sim._ClientRuntime(player).Transport
				local fire = transport.FireServer
				transport.FireServer = function(lane, frame, ...)
					if lane == "R" and w.Keeping then
						table.insert(list, frame)
						return
					end
					return fire(lane, frame, ...)
				end
			end
			return w
		end
		local worlds = { [1] = world(1), [50] = world(50) }
		-- CryptoLink fills Frame at first startup, so install the wrappers after the
		-- simulations link the crypto kernels.
		local F = CryptoLink.Frame
		local realCheck, realOpen, realNext = F.Check, F.Open, F.Next
		-- The gate looks up the other stages on their module tables, so wrap them
		-- there.
		for name, entry in
			{ parse = { require(Pkg.Wire.Records), "Parse" }, dispatch = { require(Pkg.Sched.Dispatch), "Run" } }
		do
			local module, key = entry[1], entry[2]
			local real = module[key]
			module[key] = function(...)
				if mac.On ~= name then
					return real(...)
				end
				local t0 = os.clock()
				local a, b = real(...)
				mac.Seconds += os.clock() - t0
				return a, b
			end
		end
		F.Check = function(...)
			if mac.On ~= "mac" then
				return realCheck(...)
			end
			local t0 = os.clock()
			local a, b = realCheck(...)
			mac.Seconds += os.clock() - t0
			return a, b
		end
		F.Next = function(...)
			if mac.On ~= "mac" then
				return realNext(...)
			end
			local t0 = os.clock()
			local ok = realNext(...)
			mac.Seconds += os.clock() - t0
			return ok
		end
		F.Open = function(...)
			if mac.On ~= "mac" then
				return realOpen(...)
			end
			local t0 = os.clock()
			local a, b, c = realOpen(...)
			mac.Seconds += os.clock() - t0
			return a, b, c
		end
		local senders = {
			S11 = function(c, k)
				c.Many[k % MANY + 1].Fire({ a = k % 65536, b = 0.5 })
				return 1
			end,
			S3 = function(c, k)
				c.Small.Fire(k % 256, k * 0.5)
				c.Small.Fire((k + 1) % 256, k * 0.25)
				return 2
			end,
			S5 = function(c, k)
				MIXED.level = k % 65536
				c.MixedUp.Fire(MIXED)
				return 1
			end,
		}
		local samples = table.create(4096, 0)
		local state = {}
		-- Prepare frames in player order before timing their reception.
		function state.Prepare(players: number, shape: string, n: number): number
			local w = worlds[players]
			local sim, srt, send = w.Sim, w.Rt, senders[shape]
			for _, list in w.Kept do
				table.clear(list)
			end
			w.Keeping = true
			local records, k = 0, 0
			while k < n do
				for i = 1, math.min(players, n - k) do
					k += 1
					records += send(w.Clients[i], k)
				end
				sim.Step()
			end
			w.Keeping = false
			for _, player in w.Players do
				local ps = srt.PlayerStates[player]
				for _, at in
					{ Bank.Slots.RFRAMES, Bank.Slots.RBYTES, Bank.Slots.HEAP, Bank.Slots.EVENTS, Bank.Slots.CPU }
				do
					local b = Bank.Get(ps, at)
					unlimited(b)
					Bank.Set(ps, at, b)
				end
				for _, b in ps.PerMember do
					unlimited(b)
				end
			end
			local frames, order = table.create(n), table.create(n)
			local round = 1
			while #frames < n do
				for i = 1, players do
					local frame = w.Kept[i][round]
					if frame ~= nil and #frames < n then
						table.insert(frames, frame)
						table.insert(order, w.Players[i])
					end
				end
				round += 1
				assert(round <= n + 1, "the clients sealed too few frames")
			end
			w.Frames, w.Order, w.Before = frames, order, w.Received
			return records
		end
		-- Time the remote handler for each frame from `from` through `to` and store
		-- seconds in out[i]. With `every` set, evict before each group of that size.
		function state.Hand(players: number, from: number, to: number, out: { number }, every: number?)
			local w = worlds[players]
			local frames, order, onR = w.Frames, w.Order, w.Sim._MockNet.ServerHandlers.R[1].Fn
			for i = from, to do
				if every ~= nil and (i - from) % every == 0 then
					Evict.Sweep(EVICT_BYTES)
				end
				local t0 = os.clock()
				onR(order[i], frames[i])
				out[i] = os.clock() - t0
			end
		end
		function state.Delivered(players: number): number
			local w = worlds[players]
			return w.Received - w.Before
		end
		state.Trimmed = trimmed
		-- Switch MAC timing on or off and return the seconds accumulated since the last
		-- call.
		function state.Mac(on: boolean): number
			local seconds = mac.Seconds
			mac.Seconds = 0
			mac.On = if on then "mac" else false
			return seconds
		end
		local function receive(players: number, shape: string, n: number, part: string?, every: number?)
			local srt = worlds[players].Rt
			-- Direct reads in OnR have no separate parse or dispatch step to time.
			srt.Gate.Quick = part == nil or part == "mac"
			Armed.Bump(srt)
			local records = state.Prepare(players, shape, n)
			mac.Seconds = 0
			mac.On = part or false
			state.Hand(players, 1, n, samples, every)
			mac.On = false
			local delivered = state.Delivered(players)
			assert(delivered == records, `{records - delivered} records were not delivered`)
			return if part ~= nil then mac.Seconds else trimmed(samples, n) * n
		end
		-- Machine load slows individual runs. Take the fastest of three runs with fresh
		-- frames each time.
		function state.Receive(players: number, shape: string, n: number, part: string?, every: number?)
			local best = math.huge
			for _ = 1, 3 do
				best = math.min(best, receive(players, shape, n, part, every))
			end
			return best
		end
		return state
	end,
	Cases = {
		{
			Name = "S11 frame (1 Duplex struct), 1 player",
			Iterations = 1000,
			Run = function(state, n)
				return state.Receive(1, "S11", n)
			end,
		},
		{
			Name = "S11 frame (1 Duplex struct), 50 players",
			Iterations = 1000,
			Run = function(state, n)
				return state.Receive(50, "S11", n)
			end,
		},
		{
			Name = "S3 frame (2 x (u8, f32)), 1 player",
			Iterations = 1000,
			Run = function(state, n)
				return state.Receive(1, "S3", n)
			end,
		},
		{
			Name = "S3 frame (2 x (u8, f32)), 50 players",
			Iterations = 1000,
			Run = function(state, n)
				return state.Receive(50, "S3", n)
			end,
		},
		{
			Name = "S5 frame (1 MixedStrings struct), 1 player",
			Iterations = 1000,
			Run = function(state, n)
				return state.Receive(1, "S5", n)
			end,
		},
		{
			Name = "S5 frame (1 MixedStrings struct), 50 players",
			Iterations = 1000,
			Run = function(state, n)
				return state.Receive(50, "S5", n)
			end,
		},
		{
			Name = "MAC part: S11 frame, 1 player",
			Iterations = 1000,
			Run = function(state, n)
				return state.Receive(1, "S11", n, "mac")
			end,
		},
		{
			Name = "S11 frame, 1 player, cold",
			Iterations = 200,
			Run = function(state, n)
				return state.Receive(1, "S11", n, nil, 1)
			end,
		},
		{
			Name = "S3 frame, 1 player, cold",
			Iterations = 200,
			Run = function(state, n)
				return state.Receive(1, "S3", n, nil, 1)
			end,
		},
		{
			Name = "S5 frame, 1 player, cold",
			Iterations = 200,
			Run = function(state, n)
				return state.Receive(1, "S5", n, nil, 1)
			end,
		},
		{
			Name = "S3 frame, 50 players, one eviction",
			Iterations = 1000,
			Run = function(state, n)
				return state.Receive(50, "S3", n, nil, 50)
			end,
		},
		{
			Name = "MAC part: S3 frame, 1 player, cold",
			Iterations = 200,
			Run = function(state, n)
				return state.Receive(1, "S3", n, "mac", 1)
			end,
		},
		{
			Name = "parse part: S3 frame, 1 player, cold",
			Iterations = 200,
			Run = function(state, n)
				return state.Receive(1, "S3", n, "parse", 1)
			end,
		},
		{
			Name = "dispatch part: S3 frame, 1 player, cold",
			Iterations = 200,
			Run = function(state, n)
				return state.Receive(1, "S3", n, "dispatch", 1)
			end,
		},
	},
}
