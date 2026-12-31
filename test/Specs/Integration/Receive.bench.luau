--!nonstrict
-- The benchmark times one signed reliable frame from admission through listener
-- dispatch.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- perf-ab --b-set=Mode=Off and lune/bench-run --set=Mode=Off (absent elsewhere)
local MODE = ((_G :: any).SignetBench or {}).Mode or "Integrity"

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

return {
	Name = "Server receive (Loopback)",
	Setup = function(require, _mode)
		local Pkg = ReplicatedStorage.Packages.Signet
		local Net = require(Pkg)
		local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local Gate = require(Pkg.Gate.Gate)
		local Bank = require(Pkg.Gate.Bank)
		local Defaults = require(Pkg.Core.Defaults)
		local t = Net.T
		local rate = { PerSecond = 600, Burst = 1000000 }
		local bundle = Net.Define("BenchReceive", {
			-- selene: allow(unused_variable) -- the signature names the tuple arguments
			Small = Net.ToServerArgs(function(a: number, b: number) end, { RateLimit = rate })(t.U8, t.F32),
			Move = Net.ToServer(t.Struct({ Pos = t.Vector3(), Dir = t.Vector3(t.Angle), Seq = t.U16 }), {
				RateLimit = rate,
			}),
		})
		local config = table.clone(RELAX)
		if Defaults.Config.Server.ShieldCpu ~= nil then
			-- The benchmark delivers frames faster than the shield allows in one
			-- Heartbeat window.
			config = { Server = table.clone(RELAX.Server) }
			config.Server.ShieldCpu = math.huge
		end
		local sim = SignetTest.Loopback(bundle, { Players = 1, Seed = 7, Config = config, Mode = MODE })
		local player = sim.Players[1]
		local srt = sim._ServerRuntime
		local received = 0
		sim.Server.Small.On(function()
			received += 1
		end)
		sim.Server.Move.On(function()
			received += 1
		end)
		sim.Step(5)
		local ps = srt.PlayerStates[player]
		local function unlimited(b)
			b.Rate = 1e15
			b.Cap = 1e15
			b.Tokens = 1e15
		end
		-- Keep the client's sealed R frames instead of delivering them.
		local transport = sim._ClientRuntime(player).Transport
		local kept = {}
		local fire = transport.FireServer
		transport.FireServer = function(lane, frame, ...)
			if lane == "R" and kept.On then
				table.insert(kept, frame)
				return
			end
			return fire(lane, frame, ...)
		end
		local client = sim.As(player)
		local state = {}
		function state.Receive(iterations: number, perFrame: number, send: (i: number) -> ())
			table.clear(kept)
			kept.On = true
			for i = 1, iterations do
				for k = 1, perFrame do
					send(i * perFrame + k)
				end
				sim.Step()
			end
			kept.On = false
			assert(#kept >= iterations, `only {#kept} frames were sealed`)
			for _, at in { Bank.Slots.RFRAMES, Bank.Slots.RBYTES, Bank.Slots.HEAP, Bank.Slots.EVENTS, Bank.Slots.CPU } do
				local b = Bank.Get(ps, at)
				unlimited(b)
				Bank.Set(ps, at, b)
			end
			for _, b in ps.PerMember do
				unlimited(b)
			end
			local before = received
			local onR = Gate.OnR
			local t0 = os.clock()
			for i = 1, iterations do
				onR(srt, player, kept[i])
			end
			local elapsed = os.clock() - t0
			assert(received - before >= iterations * perFrame, "a record was not delivered")
			return elapsed
		end
		state.Client = client
		return state
	end,
	Cases = {
		{
			Name = "OnR: 1 small record (u8, f32)",
			Iterations = 400,
			Run = function(state, n)
				return state.Receive(n, 1, function(i)
					state.Client.Small.Fire(i % 256, i * 0.5)
				end)
			end,
		},
		{
			Name = "OnR: 20 small records",
			Iterations = 200,
			Run = function(state, n)
				return state.Receive(n, 20, function(i)
					state.Client.Small.Fire(i % 256, i * 0.5)
				end)
			end,
		},
		{
			Name = "OnR: 8 movement structs",
			Iterations = 200,
			Run = function(state, n)
				return state.Receive(n, 8, function(i)
					state.Client.Move.Fire({
						Pos = Vector3.new(i, 2, 3),
						Dir = Vector3.new(0.1, 0.2, 0.3),
						Seq = i % 65536,
					})
				end)
			end,
		},
	},
}
