--!nonstrict
-- Compare a busy server with an idle one whose Heartbeats finish inside the callback.
local rs = game:GetService("ReplicatedStorage")
local AIR = require(rs.Packages.Signet.Sched.Stream).Air
local jest = require(rs.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local H = require(script.Parent.Harness)
local Flush = require(rs.Packages.Signet.Sched.Flush)
local Tab = require(rs.Packages.Signet.Sched.Tab)
local Net = H.Net
local t = Net.T
local Slot = H.Slot
local pauseEncode = false
local bundle = Net.Define("Review193Behaviours", {
	Tick = Net.ToServer(t.U8, { RateLimit = { PerSecond = 90, Burst = 1 } }),
	Other = Net.ToServer(t.U8),
	Yielding = Net.ToServer(t.Wrap(t.U8, function(v)
		if pauseEncode then
			pauseEncode = false
			coroutine.yield()
		end
		return v
	end, function(v)
		return v
	end)),
	Low = Net.ToClient(t.U8, { Priority = "Low" }),
	Fresh = Net.ToClient(t.U8, { Delivery = "Latest", Refresh = 0.105 }),
	Regular = Net.ToClient(t.U8),
	Ask = Net.CallClient(t.U8, t.U8),
})
local track = H.Tracker()
jest.afterEach(track.Cleanup)
local function setup(mode, config)
	local sim = track.Loopback(bundle, { Mode = mode, Config = config or { Server = { ClientFlush = "Timer" } } })
	local player = sim.Players[1]
	H.StepUntil(sim, function()
		return H.Ready(sim, player)
	end, 150, "ready")
	H.Frames(sim, 35)
	local crt = H.Client(sim, player)
	-- Catch up before setting the state for the next frame.
	Tab.CatchUp(crt)
	return sim, player, H.Server(sim), crt
end

-- Avoid the periodic unconditional sweep on the particular server
-- frame under examination.
local function clearServerFrame(srt)
	srt.Sched.RecheckAt = srt.Frame + 30
	srt.Sched.WakeAt = math.huge
	srt.Sched.SafetyAt = srt.Frame + 30
end

-- On a busy server neither the previous nor the next Heartbeat
-- finishes in its callback.
local function busy(srt)
	srt.Sched.Air[AIR.CALMFRAME], srt.Sched.Air[AIR.RESTING] = 0, false
end

for _, mode in H.Modes do
	jest.describe("a busy server and an idle one, " .. mode, function()
		jest.it("accepts every member of a steady 60 Hz rate-limited stream", function()
			local sim, player, _, crt = setup(mode)
			local sent = H.CaptureC2S(sim, player, "R")
			local tick = sim.As(player).Tick
			local got = {}
			sim.Server.Tick.On(function(_, v)
				table.insert(got, v)
			end)
			local n = 0
			local off = crt.Scheduler.OnHeartbeat(function()
				n += 1
				tick.Fire(n)
			end)
			H.Frames(sim, 100)
			off()
			H.Frames(sim, 3)
			local memberStats = crt.Stats.Members["Review193Behaviours.Tick"]
			local rateDrops = memberStats._ByReason[H.Const.Drop.RateLocal] or 0
			jest.expect(n).toBe(100)
			jest.expect(#sent).toBe(100)
			jest.expect(#got).toBe(100)
			jest.expect(rateDrops).toBe(0)
		end)

		jest.it("keeps a second send from waiting through another timer period", function()
			local cfg = { Server = { ClientFlush = "Timer", Limits = { FlushHz = 20, RelFps = 20, RelFpsBurst = 1 } } }
			local sim, player, _, crt = setup(mode, cfg)
			local sent = H.CaptureC2S(sim, player, "R")
			local other, cs = sim.As(player).Other, crt.Client
			H.Late(crt)
			-- Both sends precede the next Heartbeat even though the second is deferred.
			other.Fire(1)
			crt.Scheduler.Defer(function()
				other.Fire(2)
			end)
			H.Frames(sim, 1)
			local pending = cs.Rel.Count >= cs.Rel.Head
			H.Frames(sim, 4)
			jest.expect(pending).toBe(false)
			jest.expect(#sent).toBe(1)
		end)
		jest.it("counts the age of a low record from its send, also in a later Heartbeat callback", function()
			for _, idle in { false, true } do
				local sim, player, srt = setup(mode, { Server = { LowMaxAge = 0.008 } })
				local down = H.CaptureS2C(sim, player, "R")
				local dropped = srt.Stats.Security.LowShed
				clearServerFrame(srt)
				if not idle then
					busy(srt)
				end
				local off = srt.Scheduler.OnHeartbeat(function()
					sim.Server.Low.Fire(player, 11)
				end)
				H.Frames(sim, 1)
				off()
				jest.expect(srt.Stats.Security.LowShed - dropped).toBe(0)
				jest.expect(#down).toBe(1)
			end
		end)

		jest.it("refreshes Net.Near for a player who entered range on the next Heartbeat", function()
			local position = Vector3.new(20, 0, 0)
			local sim, player, srt =
				setup(mode, { Server = {
					PlayerPosition = function()
						return position
					end,
				} })
			local pred = sim.ServerNet.Near(Vector3.zero, 10)
			local down = H.CaptureS2C(sim, player, "R")
			clearServerFrame(srt)
			srt.Sched.RecheckAt = srt.Frame + 2
			local n = 0
			local off = srt.Scheduler.OnHeartbeat(function()
				n += 1
				if n == 1 then
					jest.expect(pred(player)).toBe(false)
				else
					position = Vector3.zero
					sim.Server.Regular.FireFilter(pred, 22)
				end
			end)
			H.Frames(sim, 2)
			off()
			jest.expect(#down).toBe(1)
		end)

		jest.it("counts the same Latest datagrams through the final refresh", function()
			for _, idle in { false, true } do
				local sim, player, srt = setup(mode)
				local sent = H.CaptureS2C(sim, player, "U")
				while sim._MockNet.Frame % 6 ~= 0 do
					H.Frames(sim, 1)
				end
				srt.Sched.Air[AIR.RESTING] = false
				sim.Server.Fresh.Fire(player, 7)
				sim.ServerNet.Flush()
				jest.expect(#sent).toBe(1)
				H.Frames(sim, 6)
				clearServerFrame(srt)
				if not idle then
					busy(srt)
				end
				local off = srt.Scheduler.OnHeartbeat(function()
					sim.Server.Fresh.Fire(player, 7)
				end)
				H.Frames(sim, 1)
				off()
				sim.Run(3)
				local maxResends = H.Internal.Defaults.Caps.RefreshResends
				-- On the idle clock the repeat send follows Refresh and takes
				-- a frame of its own.
				jest.expect(#sent).toBe((if idle then 2 else 1) + maxResends)
			end
		end)
		jest.it("takes a send after a probe that emptied the reliable queue as a new one, not a late one", function()
			local sim, player, _, crt = setup(mode, { Server = { ClientFlush = "Phase" } })
			local cs = crt.Client
			local ph = require(rs.Packages.Signet.Sched.Phase).New(crt.Tab)
			cs.Phase = ph
			local at = crt.Clock.Now()
			-- At 240 Hz this dense stream has learned an 8 ms lead. The last target is
			-- 3 ms away, leaving a chance to probe with credit for the next cutoff.
			ph[Slot.ANSWERED], ph[Slot.SAMPLES], ph[Slot.DENS] = at, 1, 3
			ph[Slot.AIM], ph[Slot.LO], ph[Slot.DT], ph[Slot.DTMAX] = 0.008, 0.001, 1 / 240, 1 / 240
			ph[Slot.GRID], ph[Slot.LASTTARGET] = at + 0.003, at + 0.003
			ph[Slot.WINB] = ph[Slot.GRID] + 1 / 60
			crt.Sched.RecheckAt = crt.Frame + 30
			crt.Sched.WakeAt = math.huge
			Flush.Stop(crt)
			Flush.Start(crt)
			local sent = H.CaptureC2S(sim, player, "R")
			local other = sim.As(player).Other
			H.Late(crt)
			other.Fire(1)
			Flush.Heartbeat(crt, 1 / 240)
			jest.expect(#sent).toBe(1)
			jest.expect(ph[Slot.PROBING]).toBe(true)
			-- The probe leaves nothing waiting for the cutoff.
			jest.expect(ph[Slot.WAITING]).toBe(0)
			jest.expect(cs.Rel.Count < cs.Rel.Head and not Tab.Waiting(crt)).toBe(true)
			local late = Slot.COUNTS - 1 + table.find(H.Const.PhaseCounts, "Late")
			local lates = crt.Tab[late]
			local off = crt.Scheduler.OnHeartbeat(function()
				other.Fire(2)
			end)
			-- A single 16.7 ms hitch carries the client past that cutoff.
			H.Frames(sim, 1)
			off()
			H.ClientFps(sim, player, 240)
			sim._MockNet.SubFrame = true
			H.Frames(sim, 1)
			-- The last Heartbeat that can reach its own server frame
			-- sends the second record.
			jest.expect(#sent).toBe(2)
			jest.expect(crt.Tab[late]).toBe(lates)
			jest.expect(ph[Slot.TARGET][ph[Slot.SEQ] % 256 + 1] > 0).toBe(true)
		end)

		jest.it("counts the Heartbeat which receives the first phase go-ahead before its flush", function()
			local sim, player, _, crt = setup(mode, { Server = { ClientFlush = "Phase" } })
			jest.expect(crt.Client.Phase).toBeNil()
			crt.Sched.RecheckAt = crt.Frame + 30
			crt.Sched.WakeAt = math.huge
			local first = Slot.COUNTS
			local before = table.move(crt.Tab, first, first + 11, 1, {})
			local off = crt.Scheduler.OnHeartbeat(function()
				-- Deliver the first PHASE through the normal client handler before the
				-- deferred work runs.
				require(rs.Packages.Signet.Session.Client).OnPhase(crt, 0, 0, 0)
				sim.As(player).Other.Fire(7)
			end)
			H.Frames(sim)
			off()
			local delta = 0
			for i, v in before do
				delta += crt.Tab[first + i - 1] - v
			end
			jest.expect(delta).toBe(1)
			H.Frames(sim)
			Tab.CatchUp(crt)
			jest.expect(crt.Tab[Slot.DT] > 0).toBe(true)
		end)
		jest.it("keeps the published Phase.Idle count monotonic through an owed send", function()
			local sim, player, _, crt = setup(mode, { Server = { ClientFlush = "Phase" } })
			H.ClientFps(sim, player, 240)
			if crt.Client.Phase == nil then
				require(rs.Packages.Signet.Session.Client).OnPhase(crt, 0, 0, 0)
			end
			H.Frames(sim, 6)
			local net = sim.ClientNet(player)
			local before, after = net.Stats().Phase.Idle, nil
			sim.As(player).Other.Fire(7)
			crt.Scheduler.Defer(function()
				after = net.Stats().Phase.Idle
			end)
			H.Frames(sim, 1)
			jest.expect(after >= before).toBe(true)
		end)
		jest.it("expires a call when its deadline falls between Heartbeat callbacks and the flush", function()
			for _, idle in { false, true } do
				local sim, player, srt = setup(mode)
				local transport = srt.Transport
				local fire = transport.FireClient
				-- Suppress the reply so only the caller's timer can finish the call.
				transport.FireClient = function(lane, ...)
					if lane ~= "R" then
						return fire(lane, ...)
					end
				end
				local result
				sim.Spawn(function()
					result = sim.Server.Ask.Try(player, 1, { Timeout = 0.254 })
				end)
				local _, pending = next(H.Session(sim, player).RpcOut)
				local deadline = pending.Deadline
				local net = sim._MockNet
				while net.Now + 2 * net.Dt < deadline do
					H.Frames(sim, 1)
				end
				jest.expect(result).toBeNil()
				jest.expect(net.Now + net.Dt < deadline).toBe(true)
				srt.Sched.RecheckAt = srt.Frame + 30
				srt.Sched.SafetyAt = srt.Frame + 30
				if not idle then
					busy(srt)
				end
				local off = srt.Scheduler.OnHeartbeat(function()
					-- Simulate several milliseconds of game work later in
					-- the same Heartbeat.
					net.Now = deadline + 0.0001
				end)
				H.Frames(sim, 1)
				off()
				transport.FireClient = fire
				local atEnd = if result then result.Error else "pending"
				H.Frames(sim, 1)
				-- An idle server looks at its deadlines in its callback.
				jest.expect(atEnd).toBe(if idle then "pending" else "Timeout")
				jest.expect(result.Error).toBe("Timeout")
			end
		end)
		jest.it("applies a live CPU budget at this Heartbeat's window", function()
			local sim, player, srt = setup(mode)
			clearServerFrame(srt)
			local ps = H.PlayerState(sim, player)
			local off = srt.Scheduler.OnHeartbeat(function()
				sim.ServerNet.Configure({ Server = { HandlerCpu = { PerSecond = 0.05, Burst = 0.2 } } })
			end)
			H.Frames(sim, 1)
			off()
			jest.expect(Buckets(ps).Cpu.Rate).toBe(0.05)
		end)

		jest.it("abandons a converter which yields in the rest of Heartbeat and resumes after its flush", function()
			local sim, player, _, crt = setup(mode)
			crt.Sched.RecheckAt = crt.Frame + 30
			crt.Sched.WakeAt = math.huge
			local got = 0
			sim.Server.Yielding.On(function()
				got += 1
			end)
			local off = crt.Scheduler.OnHeartbeat(function()
				local thread = coroutine.create(function()
					pcall(sim.As(player).Yielding.Fire, 17)
				end)
				pauseEncode = true
				assert(coroutine.resume(thread))
				assert(coroutine.status(thread) == "suspended", "the encode did not yield")
				crt.Scheduler.Defer(function()
					assert(coroutine.resume(thread))
				end)
			end)
			H.Frames(sim)
			off()
			H.Frames(sim, 3)
			jest.expect(got).toBe(0)
		end)
		jest.it("sends a later Heartbeat callback's final event before an already deferred stop", function()
			for _, idle in { false, true } do
				local sim, player, srt = setup(mode)
				clearServerFrame(srt)
				if not idle then
					busy(srt)
				end
				local down, got = H.CaptureS2C(sim, player, "R"), {}
				sim.As(player).Regular.On(function(value)
					table.insert(got, value)
				end)
				local off = srt.Scheduler.OnHeartbeat(function()
					srt.Scheduler.Defer(function()
						H.Internal.Runtime.Stop(srt)
					end)
					sim.Server.Regular.Fire(player, 1)
				end)
				H.Frames(sim, 1)
				off()
				jest.expect(#down).toBe(2) -- event and REHELLO from the stopping server
				H.Frames(sim, 3)
				jest.expect(got).toEqual({ 1 })
			end
		end)

		if mode == "Integrity" then
			jest.it("runs a due manual rotation requested by a later Heartbeat callback", function()
				for _, idle in { false, true } do
					local sim, _, srt = setup(mode)
					sim.Run(6)
					clearServerFrame(srt)
					if not idle then
						busy(srt)
					end
					local before = srt.GroupKey.Keys.Epoch
					local off = srt.Scheduler.OnHeartbeat(function()
						sim.ServerNet.Server.RotateGroupKey()
					end)
					H.Frames(sim, 1)
					off()
					-- An idle server waits for the next Heartbeat.
					jest.expect(srt.GroupKey.Keys.Epoch == before).toBe(idle)
					H.Frames(sim, 1)
					jest.expect(srt.GroupKey.Keys.Epoch).never.toBe(before)
				end
			end)
		end
		jest.it("spends the idle server flush when Net.Flush runs", function()
			for _, idle in { false, true } do
				local sim, player, srt = setup(mode)
				clearServerFrame(srt)
				H.Frames(sim, 1)
				if not idle then
					busy(srt)
				end
				local down = H.CaptureS2C(sim, player, "R")
				sim.ServerNet.Flush()
				local seen
				sim.Server.Regular.Fire(player, 1)
				srt.Scheduler.Defer(function()
					seen = #down
				end)
				H.Frames(sim, 1)
				-- An idle server sends immediately.
				jest.expect(seen).toBe(if idle then 1 else 0)
				jest.expect(#down).toBe(1)
			end
		end)

		jest.it("does not reuse a flush already served manually to split subsequent sends", function()
			for _, idle in { false, true } do
				local sim, player, srt = setup(mode)
				clearServerFrame(srt)
				H.Frames(sim, 1)
				if not idle then
					busy(srt)
				end
				local down = H.CaptureS2C(sim, player, "R")
				sim.Server.Regular.Fire(player, 1)
				sim.ServerNet.Flush()
				sim.Server.Regular.Fire(player, 2)
				srt.Scheduler.Defer(function()
					sim.Server.Regular.Fire(player, 3)
				end)
				H.Frames(sim, 1)
				-- On an idle server the first send schedules a flush at the end
				-- of its resumption cycle. That flush takes event 2 before
				-- event 3 can join it.
				jest.expect(#down).toBe(if idle then 3 else 2)
			end
		end)
	end)
end
