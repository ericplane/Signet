--!nonstrict
-- Loopback helpers drive the real engine in Lune and Studio.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Sched = ReplicatedStorage.Packages.Signet.Sched
local Tab = require(Sched.Tab)
local Flush = require(Sched.Flush)
local FlushClient = require(Sched.FlushClient)

local Internal = Net._Internal
local Runtime = Internal.Runtime

local Harness = {}

Harness.Net = Net
Harness.SignetTest = SignetTest
Harness.MockNet = MockNet
Harness.Internal = Internal
Harness.Const = Internal.Const
Harness.Modes = { "Off", "Integrity" }
-- Forgery and replay specs need signed frames in the direction under test.
Harness.SignedModes = { "Integrity" }

--- Tracks simulations so cleanup can destroy every one the test creates.
function Harness.Tracker(signedS2C: boolean?)
	local sims = {}
	local track = {}
	function track.Loopback(bundle, options)
		local sim = SignetTest.Loopback(bundle, if signedS2C then Harness.SignedS2C(options) else options)
		table.insert(sims, sim)
		return sim
	end
	function track.Cleanup()
		local first = nil
		for _, sim in sims do
			local ok, err = pcall(sim.Destroy)
			if not ok and first == nil then
				first = err
			end
		end
		table.clear(sims)
		if first ~= nil then
			error(first, 0)
		end
	end
	return track
end

--- Returns the results of make with server authority enabled for its clients. Only
--- those clients check for resimulation before each send.
function Harness.Resimulating(make: (...any) -> ...any, ...)
	local seams = MockNet.ClientSeams
	MockNet.ClientSeams = function(...)
		local made = seams(...)
		made.Host.NeverResimulates = nil
		return made
	end
	local got = table.pack(pcall(make, ...))
	MockNet.ClientSeams = seams
	if not got[1] then
		error(got[2], 0)
	end
	return table.unpack(got, 2, got.n)
end

--- Enables signed server frames so the client must authenticate them.
function Harness.SignedS2C(options)
	local out = if options ~= nil then table.clone(options) else {}
	local config = if out.Config ~= nil then table.clone(out.Config) else {}
	local profile = if config.Profile ~= nil then table.clone(config.Profile) else {}
	profile.ServerToClient = "Signed"
	config.Profile = profile
	out.Config = config
	return out
end

--- Enables the server handler CPU budget for this simulation.
function Harness.WithHandlerCpu(options)
	local out = if options ~= nil then table.clone(options) else {}
	local config = if out.Config ~= nil then table.clone(out.Config) else {}
	local server = if config.Server ~= nil then table.clone(config.Server) else {}
	server.HandlerCpu = server.HandlerCpu or Internal.Defaults.Config.Server.HandlerCpu
	config.Server = server
	out.Config = config
	return out
end

function Harness.Server(sim)
	return sim._ServerRuntime
end

function Harness.Client(sim, player)
	return sim._ClientRuntime(player)
end

function Harness.Session(sim, player)
	return Runtime.Session(sim._ServerRuntime, player)
end

function Harness.PlayerState(sim, player)
	return sim._ServerRuntime.PlayerStates[player]
end

--- Runs exactly n frames without waiting for traffic to settle. Thread errors propagate
--- as they do in sim.Step.
function Harness.Frames(sim, n: number?)
	sim.Run((n or 1) * sim._MockNet.Dt)
end

--- Changes the client's Heartbeat rate independently of the server.
function Harness.ClientFps(sim, player, fps: number)
	local net = sim._MockNet
	local conn = net.Conns[player]
	conn.Fps = fps
	conn.Frames = math.floor(MockNet.Now(net) * fps + 1e-6)
end

-- These slots name the client's send state in the single array rt.Tab.
local Slot = Tab.Slots
Harness.Slot = Slot
local SHORT_REST = Slot.NOTES + 60

-- While Sched/Tab only notes resting Heartbeats, the client's clocks stand
-- still. Hide them so a library read before CatchUp raises an error. Reads from
-- the test catch up first.
local CLOCKS = { "Frame", "FrameNow", "ServerTimeNow" }
local makeCallback = FlushClient.Callback
local taken = setmetatable({}, { __mode = "k" }) -- handlers by runtime, including ClientBeat's
local shortRests = setmetatable({}, { __mode = "k" })
FlushClient.Callback = function(rt)
	local handler, T, held = makeCallback(rt), rt.Tab, taken[rt] or {}
	taken[rt] = held
	setmetatable(rt, {
		__index = function(_, key)
			if held[key] == nil then
				return nil
			end
			local source, name = debug.info(2, "sn")
			if name == "CatchUp" then
				return held[key]
			elseif
				string.find(source, "Packages.Signet.", 1, true) and not string.find(source, "DevPackages", 1, true)
			then
				local text = `rt.{key} read behind {T[Slot.NOTE] - Slot.NOTES} noted Heartbeats\n{debug.traceback()}`
				table.insert(Harness.Behind, text)
				error(text, 0)
			end
			Tab.CatchUp(rt)
			return rawget(rt, key)
		end,
	})
	return function(dt)
		handler(dt)
		if shortRests[rt] and T[Slot.NOTEEND] > SHORT_REST then
			T[Slot.NOTEEND], T[Slot.NOTEMOST] = SHORT_REST, SHORT_REST
		end
		if T[Slot.NOTE] > Slot.NOTES and rawget(rt, "Frame") ~= nil then
			for _, key in CLOCKS do
				held[key] = rt[key]
				rt[key] = nil
			end
		end
	end
end
Harness.Behind = {} -- clock errors even if caught

--- Sched/Tab.CatchUp averages only the last 64 noted Heartbeats. Keep rests shorter
--- when comparing client times to the nanosecond.
function Harness.ShortRests(rt)
	shortRests[rt] = true
end

--- Runs one client Heartbeat outside the simulator. The handler runs first, followed by
--- any flush left to the thread.
function Harness.ClientBeat(rt, dt: number)
	local S, scheduler, left = rt.Sched, rt.Scheduler, nil
	rt.Scheduler = setmetatable({
		Defer = function(_, value)
			left = value
		end,
	}, { __index = scheduler })
	local ok, err = pcall(FlushClient.Callback(rt), dt)
	rt.Scheduler, S.Scheduled = scheduler, false
	if not ok then
		error(err, 0)
	elseif left ~= nil then
		Flush.Heartbeat(rt, left)
	end
end

--- Moves all client work to the flush thread. No Heartbeat finishes in the handler and
--- no send writes a body to the tab. This gives the frame-by-frame reference for both
--- optimisations.
function Harness.PlainClient(rt)
	local T, beat = rt.Tab, rt.Sched.Beat
	local function plain()
		Tab.Close(rt)
		T[Slot.CALMFRAME], T[Slot.LASTMS] = 0, false
	end
	plain()
	rt.Sched.Beat = function(...)
		local busy = beat(...)
		plain()
		return busy
	end
end

--- Runs at least 60 steps and continues until ten steps after both sides are
--- ready. Returns the step they become ready on, which varies because
--- handshake jobs use CPU time.
function Harness.Join(sim, player): number
	local step, ready = 0, math.huge
	while step < 60 or step < ready + 10 do
		MockNet.Step(sim._MockNet)
		step += 1
		if ready == math.huge and Harness.Ready(sim, player) then
			ready = step
		end
		assert(step < 600, "the client did not become ready")
	end
	return ready
end

-- Compare when each side can next flush. A resting server sends immediately and a busy
-- one waits for its next Heartbeat.
local function standing(s): string
	local server = s.Sim._ServerRuntime
	local S, C = server.Sched, s.Rt.Sched
	local handshake = s.Rt.Client.HandshakeSeconds
	local out = { s.Joined, handshake, MockNet.Now(s.Sim._MockNet), server.Frame, s.Rt.Frame, s.Rt.FrameNow }
	table.move(
		{ S.Air[AIR.RESTING], S.WakeAt, S.RecheckAt, S.SafetyAt, S.SliceAt, S.Air[AIR.CALMFRAME] },
		1,
		6,
		#out + 1,
		out
	)
	table.move({ C.WakeAt, C.RecheckAt }, 1, 2, #out + 1, out)
	for i, v in out do
		out[i] = tostring(v)
	end
	return table.concat(out, " ")
end

--- Returns two simulations from make with the same join times and flush state. Raises
--- when 50 attempts find no such pair.
function Harness.Twins(make: () -> any): (any, any)
	local a, b = make(), make()
	for _ = 1, 50 do
		if standing(a) == standing(b) then
			return a, b
		end
		-- Either simulation can have unusual timing. Keep the second for
		-- the next comparison.
		a.Sim.Destroy()
		a, b = b, make()
	end
	error(`no two simulations alike in 50 attempts: {standing(a)} / {standing(b)}`, 2)
end

--- Places the next send after this Heartbeat's flush so only the next Heartbeat can see
--- it. A listener running after the handler could otherwise use Wake.Rise to send in
--- this Heartbeat.
function Harness.Late(rt)
	rt.Tab[Slot.EARLY] = 0
end

--- Returns the timer credit usable on the next Heartbeat, Net.Stats().Phase counts and
--- Sched/Phase state for comparison. Different summation orders can affect times, so
--- compare them to the nanosecond. Optional rings omit unread send times for frames
--- that ask nothing and need no judgement.
function Harness.SendState(rt, rings: boolean?)
	Tab.CatchUp(rt)
	local T = rt.Tab
	local function text(v)
		return if type(v) == "number" then string.format("%.9f", v) else tostring(v)
	end
	local bank = Internal.Defaults.Caps.ClientFlushBank * T[Slot.TIMER]
	local out = {
		State = rt.Client.State,
		HasPhase = rt.Client.Phase ~= nil,
		CREDIT = text(math.min(T[Slot.CREDIT], bank)),
	}
	for name, slot in Slot do
		if
			(slot >= Slot.SAMPLES and slot <= Slot.OWED)
			or slot == Slot.DT
			or slot == Slot.DTMAX
			or slot == Slot.DTQ
			or slot == Slot.SLOWED
			or slot == Slot.WINN
			or slot == Slot.LONES
			or slot == Slot.GATHER
		then
			local v = T[slot]
			if type(v) ~= "table" then
				out[name] = text(v)
			elseif rings then
				local list = table.create(#v)
				for i, x in v do
					local seq = T[Slot.SEQ] - (T[Slot.SEQ] - i + 1) % 256
					local unread = slot == Slot.SENTAT and T[Slot.EXTRA][i] == 1 and T[Slot.ASKED][i] ~= seq
					list[i] = if unread then "-" else text(x)
				end
				out[name] = table.concat(list, " ")
			end
		end
	end
	for i, name in Internal.Const.PhaseCounts do
		local slot = Slot.COUNTS + i - 1
		-- Include this Heartbeat's count even if the client has yet to add it.
		out[`Count {name}`] = T[slot] + (if T[Slot.COUNTED] == slot then 1 else 0)
	end
	return out
end

--- Closes the tab to include pending charges and returns the client's balances and
--- counters by name.
function Harness.Balances(rt)
	Tab.Close(rt)
	local cs, out = rt.Client, {}
	local function bucket(name, b)
		if b ~= nil then
			out[name] = string.format("%.6f at %.6f, credit %.6f", b.Tokens, b.Last, b.Credit or 0)
		end
	end
	for name, b in cs.Mirror or {} do
		if type(b) == "table" and b.Tokens ~= nil then
			bucket(`Mirror.{name}`, b)
		end
	end
	for _, ms in rt.Members do
		bucket(`{ms.Path or ms.Record.Path} rate`, ms.RateBucket)
		local stats = ms.Stats
		out[`{ms.Path or ms.Record.Path} sent`] = `{stats.Sent} {stats.BytesOut}`
	end
	for lane, counts in rt.Stats.Lanes do
		out[`Lane {lane}`] = `{counts.FramesOut} {counts.BytesOut} {counts.FramesIn} {counts.BytesIn}`
	end
	out.Rel = `{cs.Rel.Count - cs.Rel.Head + 1} {cs.Rel.N}`
	out.Seq = if cs.TxR ~= nil then cs.TxR.Seq else nil
	return out
end

--- Steps one frame at a time until predicate returns true. Fails the
--- test after maxFrames.
function Harness.StepUntil(sim, predicate, maxFrames, what)
	local limit = maxFrames or 600
	for _ = 1, limit do
		if predicate() then
			return
		end
		Harness.Frames(sim, 1)
	end
	if not predicate() then
		error(`condition not reached within {limit} frames: {what or "StepUntil"}`, 2)
	end
end

--- Returns true once both sides consider the player Ready.
function Harness.Ready(sim, player)
	return Runtime.IsReady(sim._ClientRuntime(player), nil) and Runtime.IsReady(sim._ServerRuntime, player)
end

--- Wraps the client transport before or after startup. Returns a list that receives a
--- copy of every frame the client sends on this lane.
function Harness.CaptureC2S(sim, player, lane)
	local transport = sim._ClientRuntime(player).Transport
	local frames = {}
	local fire = transport.FireServer
	transport.FireServer = function(l, frame, ...)
		if l == lane and typeof(frame) == "buffer" then
			local copy = buffer.create(buffer.len(frame))
			buffer.copy(copy, 0, frame)
			table.insert(frames, copy)
		end
		return fire(l, frame, ...)
	end
	return frames
end

--- Records frames sent to this player on the chosen lane. On B and V that includes
--- FireAllClients as well as FireClient.
function Harness.CaptureS2C(sim, player, lane)
	local transport = sim._ServerRuntime.Transport
	local frames = {}
	local function keep(frame)
		local copy = buffer.create(buffer.len(frame))
		buffer.copy(copy, 0, frame)
		table.insert(frames, copy)
	end
	local fireClient = transport.FireClient
	transport.FireClient = function(l, p, frame, ...)
		if l == lane and p == player and typeof(frame) == "buffer" then
			keep(frame)
		end
		return fireClient(l, p, frame, ...)
	end
	local fireAll = transport.FireAllClients
	transport.FireAllClients = function(l, frame, ...)
		if l == lane and typeof(frame) == "buffer" then
			keep(frame)
		end
		return fireAll(l, frame, ...)
	end
	return frames
end

--- Collects logs until logs.Stop(). Read codes with logs.Codes() and matching records
--- with logs.Find(code).
function Harness.Logs()
	local records = {}
	local connection = Net.OnLog(function(record)
		table.insert(records, record)
	end)
	local logs = { Records = records }
	function logs.Find(code)
		local found = {}
		for _, record in records do
			if record.Code == code then
				table.insert(found, record)
			end
		end
		return found
	end
	function logs.Stop()
		connection:Disconnect()
	end
	return logs
end

--- Fills a buffer of the requested byte size with a recognisable pattern that avoids
--- short repeats.
function Harness.Filled(size: number, salt: number?): buffer
	local b = buffer.create(size)
	local s = salt or 0
	for i = 0, size - 1 do
		buffer.writeu8(b, i, (i * 7 + s + (i // 251)) % 256)
	end
	return b
end

--- Generates seeded bytes that resist zstd compression.
function Harness.Noise(size: number, seed: number): buffer
	local b = buffer.create(size)
	local x = seed * 2654435761 % 4294967296
	for i = 0, size - 1 do
		x = (x * 1103515245 + 12345) % 2147483648
		buffer.writeu8(b, i, x // 65536 % 256)
	end
	return b
end

-- Frozen defines, crypto kernels and closures over seams hold no per-player state.
local LEAK_SKIP = { Record = true, Crypto = true, Faces = true, Transport = true, Clock = true, Scheduler = true }

--- Walks keys and values to find references that keep a departed player alive.
function Harness.Leaks(root, player): { string }
	local found = {}
	local seen = {}
	local function walk(value, path: string, depth: number)
		if type(value) ~= "table" or seen[value] or depth > 14 then
			return
		end
		seen[value] = true
		local meta = getmetatable(value)
		local mode = if type(meta) == "table" then rawget(meta, "__mode") else nil
		local weakKeys = type(mode) == "string" and string.find(mode, "k", 1, true) ~= nil
		for k, v in next, value do
			if k == player then
				if not weakKeys then
					table.insert(found, path .. "[player]")
				end
			elseif v == player then
				table.insert(found, path .. "." .. tostring(k))
			end
			if not LEAK_SKIP[k] and k ~= player then
				walk(v, path .. "." .. tostring(k), depth + 1)
			end
		end
	end
	walk(root, "rt", 0)
	table.sort(found)
	return found
end

--- Returns the security counters from a snapshot of the runtime's stats.
function Harness.Security(rt)
	return Runtime.Stats(rt).Security
end

return Harness
