--!nonstrict
-- Measure admission and early drops for quarantined and unknown senders.

local function runtime(require: any): any
	local Gate = require("@game/ReplicatedStorage/Packages/Signet/Gate/Gate")
	local Violations = require("@game/ReplicatedStorage/Packages/Signet/Gate/Violations")
	local Backlog = require("@game/ReplicatedStorage/Packages/Signet/Gate/Backlog")
	local PlayerState = require("@game/ReplicatedStorage/Packages/Signet/Session/PlayerState")
	local Defaults = require("@game/ReplicatedStorage/Packages/Signet/Core/Defaults")
	local function lane()
		return { FramesIn = 0, FramesOut = 0, BytesIn = 0, BytesOut = 0 }
	end
	local config = {
		Server = {
			Limits = Defaults.Config.Server.Limits,
			MemoryCeiling = 1572864,
			MaxRewind = 1,
			HandlerCpu = Defaults.Config.Server.HandlerCpu,
			ShieldCpu = math.huge,
		},
		Debug = { ProfileDetail = false },
	}
	local rt = {
		State = "Created", -- watchdog exits at the first check
		Config = config,
		Profile = { Mode = 2, TagBytes = 4 },
		Clock = { Now = os.clock, Cpu = os.clock },
		Host = {
			UserId = function(p)
				return p.UserId
			end,
		},
		Stats = { Security = {}, Lanes = { H = lane(), R = lane(), B = lane(), U = lane(), V = lane() } },
		Sessions = {},
	}
	PlayerState.Init(rt)
	Gate.Init(rt)
	Violations.Init(rt)
	Backlog.Init(rt)
	return rt, Gate, PlayerState
end

return {
	Name = "GateCost",
	Setup = function(require: any)
		local rt, Gate, PlayerState = runtime(require)
		local Bank = require("@game/ReplicatedStorage/Packages/Signet/Gate/Bank")
		local player = { UserId = 1 }
		local ps = PlayerState.Ensure(rt, player)
		for _, at in { Bank.Slots.RFRAMES, Bank.Slots.RBYTES, Bank.Slots.HEAP, Bank.Slots.EVENTS } do
			local b = Bank.Get(ps, at)
			b.Rate = 1e15
			b.Cap = 1e15
			b.Tokens = 1e15
			Bank.Set(ps, at, b)
		end
		rt.Sessions[player] = { State = "Est", AmpMax = 1, RefAmpMax = 0, Generation = 1 }
		Gate.ProcessR = function()
			return 0
		end
		local quarantined = { UserId = 2 }
		local qps = PlayerState.Ensure(rt, quarantined)
		qps.Quarantined = true
		rt.Sessions[quarantined] = { State = "Quarantined", AmpMax = 1, RefAmpMax = 0, Generation = 1 }
		-- Starting the runtime includes the inbound watchdog in the measurement.
		local started = runtime(require)
		started.State = "Started"
		started.Sched = { Conn = true, Thread = coroutine.create(function() end) }
		local sps = PlayerState.Ensure(started, player)
		for _, at in { Bank.Slots.RFRAMES, Bank.Slots.RBYTES, Bank.Slots.HEAP, Bank.Slots.EVENTS } do
			local b = Bank.Get(sps, at)
			b.Rate = 1e15
			b.Cap = 1e15
			b.Tokens = 1e15
			Bank.Set(sps, at, b)
		end
		started.Sessions[player] = { State = "Est", AmpMax = 1, RefAmpMax = 0, Generation = 1 }
		return {
			Gate = Gate,
			Rt = rt,
			Started = started,
			Player = player,
			Quarantined = quarantined,
			Stranger = { UserId = 3 },
			Frame = buffer.create(64),
		}
	end,
	Cases = {
		{
			Name = "OnR accept (64 B, no refs)",
			Iterations = 200000,
			Run = function(s, n)
				local onR, rt, player, frame = s.Gate.OnR, s.Rt, s.Player, s.Frame
				for _ = 1, n do
					onR(rt, player, frame)
				end
			end,
		},
		{
			Name = "OnR accept, started runtime",
			Iterations = 200000,
			Run = function(s, n)
				local onR, rt, player, frame = s.Gate.OnR, s.Started, s.Player, s.Frame
				for _ = 1, n do
					onR(rt, player, frame)
				end
			end,
		},
		{
			Name = "OnR quarantined drop",
			Iterations = 200000,
			Run = function(s, n)
				local onR, rt, player, frame = s.Gate.OnR, s.Rt, s.Quarantined, s.Frame
				for _ = 1, n do
					onR(rt, player, frame)
				end
			end,
		},
		{
			Name = "OnR unknown sender drop",
			Iterations = 200000,
			Run = function(s, n)
				local onR, rt, player, frame = s.Gate.OnR, s.Rt, s.Stranger, s.Frame
				for _ = 1, n do
					onR(rt, player, frame)
				end
			end,
		},
	},
}
