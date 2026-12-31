--!optimize 2
--!strict
-- Heartbeat and explicit flushes share a reusable thread. An active encoder can delay
-- a flush.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Kept = require(script.Parent.Parent.Core.Kept)
local Log = require(script.Parent.Parent.Features.Log)
local Stats = require(script.Parent.Parent.Features.Stats)
local Values = require(script.Parent.Parent.Features.Values)
local Stream = require(script.Parent.Stream)
local Budget = require(script.Parent.Budget)
local Datagram = require(script.Parent.Datagram)
local Fanout = require(script.Parent.Fanout)
local Dispatch = require(script.Parent.Dispatch)
local Frames = require(script.Parent.Frames)
local Tab = require(script.Parent.Tab)
local Wake = require(script.Parent.Wake)

type Runtime = Shapes.Runtime
type ServerSession = Shapes.ServerSession
type FrameProfile = Shapes.FrameProfile

local Caps = Defaults.Caps
local GAP = Caps.GapCreditThreshold
local MODE_OFF = Const.Mode.Off
local busy = Stream.Busy
local status = coroutine.status
-- Vary the interval between samples so periodic work does not bias the percentiles.
local SAMPLE_MIN, SAMPLE_SPAN = 4, 5
-- The server reads engine time every 30 Heartbeats and advances it with os.clock in
-- between. FlushClient sets the client's interval.
local TIME_FRAMES = 30
local MANUAL = table.freeze({ "Signet.Flush.Manual" })
local RISE, DECIDED = Wake.RISE, Wake.DECIDED
-- These indices refer to Stream.Air.
local LONE, RESTING, TOOK, CALMFRAME, CALMAT, WINDOW, STAGES, LASTBEAT = 2, 6, 7, 8, 9, 12, 13, 21

local FlushServer: typeof(require(script.Parent.FlushServer)) = nil :: any
local FlushClient: typeof(require(script.Parent.FlushClient)) = nil :: any
@native
local function server(): typeof(require(script.Parent.FlushServer))
	if FlushServer == nil then
		FlushServer = require(script.Parent.FlushServer) :: any
	end
	return FlushServer
end
@native
local function client(): typeof(require(script.Parent.FlushClient))
	if FlushClient == nil then
		FlushClient = require(script.Parent.FlushClient) :: any
	end
	return FlushClient
end

local Flush = {}

function Flush.Init(rt: Runtime): ()
	if rt.Sched == nil then
		rt.Sched = {}
	end
	local S = rt.Sched
	S.Dirty = false
	S.Carry = false
	S.Hot = false
	S.Pay = Stream.New(Caps.PayloadScratchBytes)
	S.Run = { On = false, N = 0, At = 0, Id = 0, Id2 = 0, Last = 0, CountAt = 0 } :: Stream.Run
	S.SampleIn = 1
	S.SampleSeed = 0
	if rt.Realm == "Server" then
		-- Active holds each marked session once and swaps with Spare on each flush.
		-- Steady lets the flush skip unmarked sessions. A nested walk preserves the
		-- outer marks.
		S.Active = {} :: { ServerSession }
		S.Spare = {} :: { ServerSession }
		S.Steady = false
		S.Walking = false
		-- While a value has fragments in flight, Hold.EmitRecord must not start
		-- another FRAG on that lane.
		S.NoFragStart = false
		S.SafetyAt = 0
		S.BStream = Stream.New()
		-- A session cannot finish draining until every broadcast copied to it has
		-- been sealed.
		S.BAppended = 0
		S.BSealed = 0
		S.VStream = Stream.New()
		S.VLatest = {}
		S.BFrames = {} :: { buffer }
		S.BRefs = {} :: { any }
		S.VFrames = {} :: { buffer }
		S.VRefs = {} :: { any }
		S.UFrames = {} :: { buffer }
		S.URefs = {} :: { any }
		S.ActivePlayers = 0
		S.EmitPrefix = 0
		S.EmitEpoch = 0
		S.Air = table.create(24, false) -- Stream.Air
		S.Air[TOOK], S.Air[WINDOW], S.Air[STAGES] = 0, 0, 0
	end
	Wake.Init(rt)
	S.Thread = nil :: thread?
	S.Conn = nil :: (() -> ())?
	S.Scheduled = false
	S.ProfileRef = nil :: any
	S.FrameProfile = { Mode = MODE_OFF, TagBytes = 4, Blake3 = false } :: FrameProfile
	-- Each runtime reuses its sinks. Set the Emit fields immediately before Pack.
	S.EmitTx = nil :: Shapes.TxState?
	S.EmitProfile = nil :: FrameProfile?
	S.EmitNow = 0
	local half = if rt.Realm == "Server" then server() else client()
	half.Init(rt)
	S.Beat = half.Beat
	if rt.Realm == "Server" then
		Budget.InitRuntime(rt)
	end
	Datagram.InitRuntime(rt)
	Fanout.InitRuntime(rt)
end

Flush.MarkDirty = Wake.MarkDirty

-- An encode still open at Heartbeat has yielded. Settle it so completed nested sends
-- can flush.
local function settleYielded(rt: Runtime)
	Stream.Settle()
	Log.Once(
		rt,
		"SEND_YIELDED",
		"SEND_INVALID",
		"Warn",
		Const.Prefix
			.. "a send yielded inside its encode (a t.Wrap converter, a t.Custom writer or a metamethod of the value "
			.. "waited); that send fails if it resumes. Converters must not yield."
	)
end

--- Shutdown can outlast Heartbeat. Settles yielded encodes before the final flush.
function Flush.SettleYielded(rt: Runtime): ()
	if Stream.Encoding() > 0 then
		settleYielded(rt)
	end
end

--- Runs a Heartbeat on the flush thread. Wake also resumes the thread with special dt
--- values. For DECIDED, the client callback has already counted the frame and
--- advanced the clocks.
function Flush.Heartbeat(rt: Runtime, dt: number): ()
	if busy[1] > 0 then
		settleYielded(rt)
	end
	local S = rt.Sched
	local clock = rt.Clock
	local now
	if rt.Tab ~= nil then
		if dt == RISE then
			now = 0 -- Beat advances clocks on demand
		else
			if dt ~= DECIDED then
				client().Clocks(rt, dt)
			end
			now = rt.FrameNow
		end
	else
		now = clock.Now()
		local frame = rt.Frame
		if dt ~= RISE then
			frame += 1
			rt.Frame = frame
		end
		local last = rt.FrameNow
		rt.FrameNow = now
		if frame % TIME_FRAMES == 0 then
			rt.ServerTimeNow = clock.ServerTime()
		else
			rt.ServerTimeNow += now - last
		end
		if now - last > GAP then
			-- Backlog.DrainAll credits the players' buckets for a stall. End the calm
			-- stretch, which would skip it.
			S.Air[CALMAT] = -math.huge
		end
	end
	local sampling = S.SampleIn <= 1
	local cpu0, gc0 = 0, 0
	if sampling then
		cpu0 = clock.Cpu()
		gc0 = gcinfo()
	end
	local A = S.Air
	if A ~= nil and A[LONE] and server().Lone(rt, S, A, now) or S.Beat(rt, dt, now) then
		if sampling then
			Stats.Sample(rt, "FlushMs", (clock.Cpu() - cpu0) * 1000)
			Stats.Sample(rt, "GcKb", gcinfo() - gc0)
			local seed = (S.SampleSeed * 75 + 74) % 65537 -- exact LCG in doubles
			S.SampleSeed = seed
			S.SampleIn = SAMPLE_MIN + seed % SAMPLE_SPAN
		else
			S.SampleIn -= 1
		end
	end
end

-- An idle server counts the frame and advances its clocks in the Heartbeat callback.
-- Only a send through Wake.Rise needs to resume the flush thread before the next
-- Heartbeat.
local function rests(rt: Runtime, S: any, A: { any }, dt: number): boolean
	local frame = rt.Frame + 1
	if frame >= A[CALMFRAME] or A[LONE] or S.Dirty or S.Hot or busy[1] > 0 then
		return false
	end
	local clock, last = rt.Clock, rt.FrameNow
	local now = clock.Now()
	local took = now - last
	if now >= A[CALMAT] or took > GAP then
		return false
	end
	A[RESTING] = true
	-- A send can advance FrameNow between Heartbeats. Keep the full Heartbeat
	-- interval.
	A[TOOK] = dt
	rt.Frame = frame
	rt.FrameNow = now
	A[LASTBEAT] = now
	if frame % TIME_FRAMES == 0 then
		rt.ServerTimeNow = clock.ServerTime()
	else
		rt.ServerTimeNow += took
	end
	return true
end

local function labelledHeartbeat(rt: Runtime, dt: number): ()
	debug.profilebegin("Signet:flush")
	Flush.Heartbeat(rt, dt)
	debug.profileend()
end

local function labelledSteps(rt: Runtime, now: number): ()
	debug.profilebegin("Signet:flush")
	server().SendSteps(rt, now)
	debug.profileend()
end

--- An interrupted flush can leave stale marks and queued sealed frames. Visit every
--- session on recovery.
function Flush.Recover(rt: Runtime): ()
	local S = rt.Sched
	S.Walking = false
	-- Timers after the failure missed their chance to register. Run them all next
	-- time.
	Wake.At(rt, -math.huge)
	if rt.Realm == "Server" then
		for _, list in { S.Active, S.Spare } do
			for _, session in list do
				session._Marked = false
			end
			table.clear(list)
		end
		S.Dirty = true
		Budget.Tell(rt)
	end
end

-- One protected call covers the whole loop. Only an error returns control to
-- threadBody for recovery.
local function frameLoop(rt: Runtime, value: any): ()
	local S = rt.Sched
	while true do
		if rt.Tab ~= nil then
			-- A later client Heartbeat can retry a missed resume. Whichever resume
			-- arrives first takes the scheduled decision.
			value = S.Scheduled
		elseif value == RISE and S.Scheduled then
			value = nil -- scheduled server Heartbeat takes precedence
		end
		if value then
			S.Scheduled = false
			if value == MANUAL then
				local steps = if rt.Studio then labelledSteps else server().SendSteps
				steps(rt, if rt.FrameNow > 0 then rt.FrameNow else rt.Clock.Now())
			elseif rt.Studio then
				labelledHeartbeat(rt, value :: number)
			else
				Flush.Heartbeat(rt, value :: number)
			end
		end
		value = coroutine.yield()
	end
end

local function threadBody(rt: Runtime)
	while true do
		local value: any = coroutine.yield()
		local _, err = xpcall(frameLoop :: (Runtime, any) -> any, Frames.Traceback, rt, value)
		if rt.Studio then
			debug.profileend()
		end
		Flush.Recover(rt)
		Log.Throttled(
			rt,
			"FLUSH_ERROR",
			"FLUSH_ERROR",
			"Error",
			Const.Prefix .. "the Heartbeat flush failed: " .. tostring(err)
		)
	end
end

--- Replaces a dead flush thread without duplicating a live thread or connection.
function Flush.Start(rt: Runtime): ()
	local S = rt.Sched
	if Flush.Alive(rt) then
		return
	end
	if S.Conn ~= nil then
		local disconnect = S.Conn
		S.Conn = nil
		pcall(disconnect)
	end
	if S.Thread ~= nil then
		Flush.Recover(rt)
	end
	local thread = coroutine.create(threadBody)
	coroutine.resume(thread, rt)
	S.Thread = thread
	S.Scheduled = false
	Tab.Reset(rt)
	if rt.Realm ~= "Server" then
		S.Conn = rt.Scheduler.OnHeartbeat(client().Callback(rt))
		return
	end
	-- Gate uses this count to stamp incoming frames with the new server frame for
	-- PHASE.
	rt.Heartbeats += 1
	local A = S.Air
	S.Conn = rt.Scheduler.OnHeartbeat(function(dt: number)
		rt.Heartbeats += 1
		if Kept.Open ~= nil then
			Kept.Check() -- a frame that is still open here was stopped
		end
		if A[RESTING] and busy[1] == 0 then
			-- A send would have cleared RESTING. After another quiet Heartbeat,
			-- repeat the clock checks in rests without touching the rest of the
			-- scheduler's tables on a cold server cache.
			local frame, clock, last = rt.Frame + 1, rt.Clock, rt.FrameNow
			local now = clock.Now()
			local took = now - last
			if frame < A[CALMFRAME] and now < A[CALMAT] and took <= GAP then
				A[TOOK] = dt
				A[LASTBEAT] = now
				rt.Frame = frame
				rt.FrameNow = now
				if frame % TIME_FRAMES == 0 then
					rt.ServerTimeNow = clock.ServerTime()
				else
					rt.ServerTimeNow += took
				end
				return
			end
		end
		local th = S.Thread
		local doing = if th ~= nil then status(th) else nil
		if doing == "suspended" and not S.Scheduled then
			if rests(rt, S, A, dt) then
				return
			end
			A[RESTING] = false
			-- Set Scheduled after Defer so the next Heartbeat can retry if Defer
			-- raises.
			rt.Scheduler.Defer(th :: thread, dt)
			S.Scheduled = true
		elseif doing == "dead" then
			-- The engine stopped it along with a script that ran too long.
			local lifecycle = Lazy.Loaded.Lifecycle or Lazy.Load("Lifecycle")
			lifecycle.Watchdog(rt)
		end
	end)
end

function Flush.Stop(rt: Runtime): ()
	local S = rt.Sched
	if S.Conn ~= nil then
		local disconnect = S.Conn
		S.Conn = nil
		pcall(disconnect)
	end
	if S.Air ~= nil then
		S.Air[RESTING] = false
	end
	Tab.Reset(rt)
	local thread = S.Thread
	S.Thread = nil
	if thread ~= nil and coroutine.status(thread) == "suspended" then
		-- A deferred resume may already be on its way to this thread.
		pcall(rt.Scheduler.Cancel, thread)
	end
end

@native
function Flush.Alive(rt: Runtime): boolean
	local S = rt.Sched
	local thread = S.Thread
	return S.Conn ~= nil and thread ~= nil and coroutine.status(thread) ~= "dead"
end

--- Flushes server sends without timers, jobs or rotation. Clients wait for the next
--- allowed slot.
@native
function Flush.Now(rt: Runtime): ()
	local S = rt.Sched
	if rt.Realm ~= "Server" then
		local cs = rt.Client
		if cs ~= nil then
			Tab.Close(rt)
			cs.WantFlush = true
		end
		Wake.MarkDirty(rt)
		return
	end
	Wake.Stir(rt)
	if Stream.Encoding() > 0 or S.Pay.N > 0 then
		-- A flush would drain or reset a stream still in use by an encoder or a
		-- partially assembled frame. Retry on the next flush.
		Wake.MarkDirty(rt)
		return
	end
	local thread = S.Thread
	if thread ~= nil and coroutine.status(thread) == "suspended" and thread ~= coroutine.running() then
		rt.Scheduler.Spawn(thread, MANUAL)
		return
	end
	-- Before startup or inside a flush there may be no parked thread. Run the send
	-- steps here.
	local walking = S.Walking
	local now = if rt.FrameNow > 0 then rt.FrameNow else rt.Clock.Now()
	local ok, err = xpcall(server().SendSteps :: (Runtime, number) -> any, Frames.Traceback, rt, now)
	if not ok then
		-- Leaving Walking set would make every later flush appear nested.
		S.Walking = walking
		S.Dirty = true
		error(err, 0)
	end
end

@native
function Flush.Pending(rt: Runtime): boolean
	local S = rt.Sched
	if S.Dirty or S.Hot or S.Carry or Values.AnyDirty(rt) or Dispatch.Busy(rt) then
		return true
	end
	if rt.Realm == "Server" then
		local bs, vs = S.BStream, S.VStream
		return S.Air[LONE] ~= false
			or bs.Count >= bs.Head
			or vs.Count >= vs.Head
			or Datagram.PendingCount(rt, S.VLatest) > 0
	end
	local cs = rt.Client
	return cs ~= nil and (cs.WantFlush or Datagram.PendingCount(rt, cs.Latest) > 0) or Tab.Waiting(rt)
end

return Flush
