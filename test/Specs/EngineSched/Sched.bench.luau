--!nonstrict
-- Measure scheduler dispatch, append and flush costs with fastcalls enabled.
return {
	Name = "EngineSched",
	Setup = function(require, _mode)
		local ReplicatedStorage = game:GetService("ReplicatedStorage")
		local Fakes = require(ReplicatedStorage.SignetDev.Test.Specs.EngineSched.Fakes)
		Fakes.Install()
		Fakes.Logging = false
		-- Use plain functions so the benchmark excludes the fakes' logging overhead.
		local M = Fakes.Modules
		M.Use.Active = function()
			return false
		end
		M.Lifecycle.AssertNetwork = function()
			return nil
		end
		M.Lifecycle.IsResimulating = function()
			return false
		end
		M.Ids.Encode = Fakes.SaltEncode
		local S = Fakes.Sched
		local state = {}

		local rt = Fakes.Runtime("Server")
		-- The runner reads Use directly, so supply the same state as a live runtime.
		rt.Use = { Active = false, Inbound = {}, Outbound = {} }
		local p = Fakes.Player()
		local ms = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 3 })
		local sink = 0
		local function listener(_player, x)
			sink += x
		end
		S.Dispatch.Connect(rt, ms, listener, false)
		state.Runner = function(iterations)
			local frame = 64
			for _ = 1, iterations // frame do
				for i = 1, frame do
					local stage, at = S.Dispatch.StageEvent(rt, ms, p, 1)
					stage[at] = i
				end
				S.Dispatch.Run(rt)
			end
		end
		-- The parser stages each event. Subtract this cost from the runner measurement
		-- to isolate dispatch.
		state.Stage = function(iterations)
			local frame = 64
			for _ = 1, iterations // frame do
				local mark = S.Dispatch.Mark(rt)
				for i = 1, frame do
					local stage, at = S.Dispatch.StageEvent(rt, ms, p, 1)
					stage[at] = i
				end
				S.Dispatch.Rollback(rt, mark)
			end
		end
		state.Direct = function(iterations)
			local staged = table.create(64 * 2)
			local frame = 64
			for _ = 1, iterations // frame do
				for i = 1, frame do
					staged[i] = i
				end
				for i = 1, frame do
					listener(p, staged[i])
				end
			end
		end

		local stream = S.Stream.New(65536)
		local codec = Fakes.Codec("u8")
		state.Append = function(iterations)
			for i = 1, iterations do
				if stream.N > 60000 then
					S.Stream.Clear(stream)
				end
				S.Stream.Append(stream, codec, 3, 2, ms, 0, i % 256)
			end
		end

		local srt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session = Fakes.Session(srt, player, { Salt = 3 })
		local out = Fakes.Member(srt, { GlobalS2C = 3 })
		Fakes.Ack(session, out.Define)
		state.Fire = function(iterations)
			for i = 1, iterations do
				if session.Rel.N > 60000 then
					S.Stream.Clear(session.Rel)
				end
				S.Fanout.Fire(srt, out, player, i % 256)
			end
		end

		-- Measure a Heartbeat with 100 players.
		local hrt = Fakes.Runtime("Server")
		local ds = Fakes.Define(hrt)
		local hm = Fakes.Member(hrt, { Define = ds, GlobalS2C = 3 })
		local players = {}
		for i = 1, 100 do
			local pl = Fakes.Player()
			local sess = Fakes.Session(hrt, pl, { Salt = i % 7 })
			Fakes.Ack(sess, ds)
			players[i] = pl
		end
		state.Heartbeat = function(iterations)
			for _ = 1, iterations do
				for i = 1, 100 do
					S.Fanout.Fire(hrt, hm, players[i], 1)
				end
				hrt._Clock.T += 1 / 60
				hrt.Transport.Fired = {}
				S.Flush.Heartbeat(hrt, 1 / 60)
			end
		end
		state.Sink = function()
			return sink
		end
		return state
	end,
	Cases = {
		{
			Name = "listener direct (64/frame)",
			Iterations = 64 * 2000,
			Run = function(state, iterations)
				state.Direct(iterations)
			end,
		},
		{
			Name = "staging only (64/frame)",
			Iterations = 64 * 2000,
			Run = function(state, iterations)
				state.Stage(iterations)
			end,
		},
		{
			Name = "runner (64/frame)",
			Iterations = 64 * 2000,
			Run = function(state, iterations)
				state.Runner(iterations)
			end,
		},
		{
			Name = "Stream.Append u8",
			Iterations = 200000,
			Run = function(state, iterations)
				state.Append(iterations)
			end,
		},
		{
			Name = "Fanout.Fire u8 (ready)",
			Iterations = 100000,
			Run = function(state, iterations)
				state.Fire(iterations)
			end,
		},
		{
			Name = "Heartbeat 100 players + 100 Fire",
			Iterations = 200,
			Run = function(state, iterations)
				state.Heartbeat(iterations)
			end,
		},
	},
}
