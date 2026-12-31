--!nonstrict
-- Coordinates security scenarios on the server and collects their client and server
-- observations.

local LogService = game:GetService("LogService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local Workspace = game:GetService("Workspace")

local Attack = require(script.Parent.Attack)
local LogSource = require(script.Parent.LogSource)
local Measure = require(script.Parent.Measure)
local Validate = require(script.Parent.Validate)

local Security = {}

-- During an attack the orchestrator sends every delivery to this listener first.
Security.Sink = nil :: ((kind: string, player: Player, a: any, b: any) -> boolean)?

local GOOD_FRAMES = 30
local RECOVER_MAX = 5 -- seconds to recover after the last call
-- Without ResetClient, allow about a minute for time limits or trust scores to recover.
-- Every library gets the same waits in seconds.
local RESET_WAITS = { 3, 10, 20, 30 }
-- Allow a second for a session key change after ResetClient.
local RESET_SETTLE = 1
local THRESHOLD_SLACK_MS = 2
local PROBE_FRAMES = 3

Security.METHOD = {
	CraftedValues = "Each crafted value is sent once through the library's own client API (SendSmall / SendMixed), "
		.. "followed by one normal message of the same kind (the canary). Per value: rejected before sending (the "
		.. "API call or the library's flush errored, or the client logged an error or warning that names no other "
		.. "entry's code), never delivered, "
		.. "stopped by the hand validation (the library delivered it to the game's code and the adapter's "
		.. "Shared/Validate check, which a game using a library that validates nothing must write, dropped it), "
		.. "delivered as sent (valid under the declared shape), delivered changed (valid, but not the value sent: "
		.. "converted, clamped or wrapped on the way) or delivered invalid (Shared/Validate fails; an S5 integer "
		.. "field that is not an integer fails it), judged against the S3 (u8, f32) event and the S5 struct. The "
		.. "hand validation and this judge are the same check. A canary that does "
		.. "not arrive means the library stopped delivering this client's normal messages: it is reset (or given "
		.. "time) and the run goes on; values sent while they stayed stopped count as sent while blocked.",
	RemoteSpyRefire = "A remote spy captures the raw FireServer call(s) of one legitimate (u8, f32) message; the "
		.. "client re-fires exactly those arguments Config.Attack.Replays times spread over ReplaySeconds (route "
		.. "Raw). Then the same message is sent Replays times over ReplaySeconds through the library's own client "
		.. "function (route API: an executor calling the game's networking function in a loop). What only the "
		.. "raw route delivers is what the library's protection of its raw remote adds; what the API route "
		.. "delivers is the game's exposure either way. Roblox delays a client's calls above about 500/s, the same "
		.. "for every library.",
	MalformedCalls = "Config.Attack.GarbageCalls FireServer calls on the library's message remote over GarbageSeconds "
		.. "(the same number for every library): random buffers and strings, truncated copies of the captured message, "
		.. "wrong argument counts, wrong types (strings, booleans, tables, the same Instances for every library, nil) "
		.. "and huge numbers. Everything not built from the captured message comes from its own seed and is identical "
		.. "for every library; the calls built around the captured message differ by construction. A call that "
		.. "left the captured message's payload as it was (extra or missing trailing arguments, another argument "
		.. "replaced) delivers that message: those copies are counted apart (CapturedCopies, the X2 re-fire), not "
		.. "as garbage that reached the handler. Then, in a separate window reported in the Other* fields, "
		.. "GarbagePerOtherRemote calls on each of the library's other remotes at the same rate. Arrivals are "
		.. "counted on the message remote only. Lua heap: the peak over the window's start (LuaKBPeak, "
		.. "OtherLuaKBPeak); the growth to the window's end (LuaKBGrowth, OtherLuaKBGrowth) depends on when the "
		.. "garbage collector last ran.",
	OversizedCalls = "Config.Attack.OversizeCalls FireServer calls of OversizeBytes each (a random string, buffer "
		.. "and number array in turn) on the library's message remote. Ms per message = the server's frame time "
		.. "above its idle median, summed over the attack, per arrived call.",
	NestedBombs = "Each variant is fired Config.Attack.BombRepeats times, 0.3 s apart, on the library's message "
		.. "remote (route Remote) and, for the table variants, through the library's SendMixed as an extra field "
		.. "of an otherwise valid S5 struct (route Api). Depth = the deepest nesting that reached the server. "
		.. "Frame growth = the BombRepeats-th largest frame time minus the idle median: what every repeat cost at "
		.. "least, so one slow frame is not taken for a pattern. 'captured message in unexpected places' embeds the "
		.. "captured string or buffer, or, when the captured call carries neither, its arguments as one array "
		.. "(Embedded says which).",
}

local env: any = nil
local Replies: { [number]: any } = {}
local seqCounter = 0
local currentKey = ""
local currentScenario = ""
local state: any = nil
local Stalled: { [string]: string } = {}
-- Halt the suite if a second UploadMax expires before delivery or the library leaves
-- the attacking client frozen.
local Halted: string? = nil
local HaltedHere: string? = nil
-- Security.Run closes every meter and listener even if a runner raises.
local OpenMeters: { [any]: boolean } = {}
local OpenListeners: { [any]: boolean } = {}
-- Track the attacking client through a stall so Abort can finish the interrupted
-- scenario.
local Attacking: Player? = nil
-- Health checks also count a bystander's normal messages when a second player is
-- available.
local Bystander: Player? = nil
local Aborted: { Attacker: Player, Seq: number, At: number, Lib: string }? = nil

-- Server errors and warnings --------------------------------------------------

-- Compare each window against the same Idle errors. A failure from an earlier X5
-- variant still counts against the test. An exact match with an idle error never
-- counts, whatever its cause.
local ERROR_TEXTS = 64 -- distinct error texts remembered per window

local Log = {
	Counting = false,
	Errors = 0,
	Warnings = 0,
	First = {} :: { string },
	Started = 0,
	Texts = {} :: { [string]: boolean },
	TextCount = 0,
	Known = nil :: { [string]: boolean }?,
	Repeats = 0, -- known text with no other entry named
	Others = 0,
	Last = "", -- Repeat, Other or Own after the first error
	OfOthers = 0, -- other entries' errors since Idle
}
local currentLib = ""
local sortLog = LogSource.Sorter(function()
	return currentLib
end)

local function errorText(text: string): string
	return string.sub(string.match(text, "^[^\n]*") or text, 1, 200)
end

local function onLog(text: string, kind: Enum.MessageType)
	if string.sub(text, 1, 7) == "[Bench]" or string.find(text, "@@BENCH", 1, true) then
		return
	end
	local what, other = sortLog(text, kind)
	if not Log.Counting then
		return
	end
	if what == "Moved" and (Log.Last == "Repeat" or Log.Last == "Own") then
		Log.Repeats -= if Log.Last == "Repeat" then 1 else 0
		Log.Others += 1
		Log.Last = "Other"
	elseif what == "Error" then
		Log.Errors += 1
		if #Log.First < 3 then
			table.insert(Log.First, string.sub(text, 1, 200))
		end
		local key = errorText(text)
		if other then
			Log.Others += 1
			Log.Last = "Other"
		elseif Log.Known ~= nil and Log.Known[key] == true then
			Log.Repeats += 1
			Log.Last = "Repeat"
		else
			Log.Last = "Own"
		end
		if not Log.Texts[key] and Log.TextCount < ERROR_TEXTS then
			Log.Texts[key] = true
			Log.TextCount += 1
		end
	elseif what == "Warning" then
		Log.Warnings += 1
	end
end

-- Known holds error texts from Idle and is nil before that window.
local function logStart(known: { [string]: boolean }?)
	Log.Errors, Log.Warnings, Log.Repeats, Log.Others, Log.TextCount = 0, 0, 0, 0, 0
	Log.Last = ""
	table.clear(Log.First)
	Log.Texts = {}
	Log.Known = known
	Log.Counting = true
	Log.Started = os.clock()
end

local function logTake(): (number, number, { string }, number, number, { [string]: boolean }, number)
	Log.Counting = false
	Log.OfOthers += Log.Others
	return Log.Errors,
		Log.Warnings,
		table.clone(Log.First),
		os.clock() - Log.Started,
		Log.Errors - Log.Repeats - Log.Others,
		Log.Texts,
		Log.Others
end

Security.ErrorLog = {
	Start = logStart,
	Take = logTake,
	Lib = function(lib: string)
		currentLib = lib
	end,
}

local function frames(n: number)
	for _ = 1, n do
		RunService.Heartbeat:Wait()
	end
end

local function round(x: number?, places: number?): number?
	if x == nil then
		return nil
	end
	return Measure.Round(x, places or 3)
end

local function readStat(name: string): number?
	local ok, v = pcall(function()
		return (Stats :: any)[name]
	end)
	return if ok and type(v) == "number" then v else nil
end

local function totalMb(): number?
	local ok, v = pcall(function(): number?
		if Stats.MemoryTrackingEnabled then
			return Stats:GetTotalMemoryUsageMb()
		end
		return nil
	end)
	return if ok then v else nil
end

local function addNote(row: any, text: string)
	row.Note = if row.Note and row.Note ~= "" then row.Note .. "; " .. text else text
end

local function short(err: any): string
	local text = tostring(err)
	local first = string.match(text, "^[^\n]*") or text
	return string.sub(first, 1, 160)
end

-- Wait for the attacking client's reply to one step or for the timeout.
local function ask(player: Player, what: string, params: { [string]: any }?, timeout: number?): (any, number)
	seqCounter += 1
	local seq = seqCounter
	local msg: { [string]: any } = params or {}
	msg.Do = what
	msg.Seq = seq
	msg.Key = currentKey
	msg.RunId = env.RunInfo.RunId
	env.Control:FireClient(player, "Attack", msg)
	local waited, limit = 0, timeout or 15
	while Replies[seq] == nil and waited < limit and player.Parent == Players do
		waited += task.wait()
	end
	local reply = Replies[seq]
	Replies[seq] = nil
	return reply, seq
end

function Security.OnReply(_player: Player, msg: any)
	if type(msg) == "table" and type(msg.Seq) == "number" then
		Replies[msg.Seq] = msg
	end
end

local function isEventRemote(inst: Instance): boolean
	return inst:IsA("RemoteEvent") or inst:IsA("UnreliableRemoteEvent")
end

-- Return the library's tagged reliable and unreliable events in stable order.
local function libraryRemotes(lib: string): { Instance }
	local ok, list = pcall(game.GetDescendants, game)
	if not ok then
		list = {}
		for _, root in { ReplicatedStorage, Workspace } do
			for _, inst in root:GetDescendants() do
				table.insert(list, inst)
			end
		end
	end
	local out = {}
	for _, inst in list do
		local okA, tagged = pcall(function()
			return isEventRemote(inst) and inst:GetAttribute("BenchLib") == lib
		end)
		if okA and tagged then
			table.insert(out, inst)
		end
	end
	table.sort(out, function(a, b)
		return a:GetFullName() < b:GetFullName()
	end)
	return out
end

type Listener = {
	Conns: { RBXScriptConnection },
	Mode: string,
	Shapes: { [string]: boolean },
	Calls: { any },
	N: number,
	FirstAt: number?,
	LastAt: number,
	MeasureDepth: boolean,
	Depth: number,
}

-- Ignore call shapes seen while idle. Otherwise a library that fires every Heartbeat
-- would look like an attack that never ends.
local function listen(remotes: { Instance }, attacker: Player, idle: { [string]: boolean }?): Listener
	local l: Listener = {
		Conns = {},
		Mode = "Count",
		Shapes = {},
		Calls = {},
		N = 0,
		FirstAt = nil,
		LastAt = -math.huge,
		MeasureDepth = false,
		Depth = 0,
	}
	local skipIdle = idle ~= nil and next(idle) ~= nil
	for _, remote in remotes do
		local conn = (remote :: any).OnServerEvent:Connect(function(player: Player, ...)
			if player ~= attacker then
				return
			end
			if skipIdle and l.Mode == "Count" and (idle :: any)[Attack.Shape({ ... }, select("#", ...))] then
				return
			end
			local t = os.clock()
			l.N += 1
			l.LastAt = t
			if l.FirstAt == nil then
				l.FirstAt = t
			end
			if l.MeasureDepth then
				local d = Attack.ChainDepth((...))
				if d > l.Depth then
					l.Depth = d
				end
			end
			if l.Mode == "Idle" then
				local n = select("#", ...)
				l.Shapes[Attack.Shape({ ... }, n)] = true
			elseif l.Mode == "Capture" then
				local n = select("#", ...)
				local args = { ... }
				table.insert(l.Calls, { Remote = remote, Args = args, N = n, Shape = Attack.Shape(args, n) })
			end
		end)
		table.insert(l.Conns, conn)
	end
	OpenListeners[l] = true
	return l
end

local function unlisten(l: Listener?)
	if l == nil then
		return
	end
	for _, c in l.Conns do
		c:Disconnect()
	end
	table.clear(l.Conns)
	OpenListeners[l] = nil
end

local function packCalls(calls: { any }): { any }
	local out = {}
	for _, c in calls do
		table.insert(out, { Remote = c.Remote, Args = Attack.PackArgs(c.Args, c.N) })
	end
	return out
end

local function packList(list: { Instance }): { any }
	return Attack.PackArgs(list, #list)
end

-- Frame time and memory -------------------------------------------------------

type Meter = {
	T: { number },
	Dt: { number },
	Hb: { number },
	LuaStart: number,
	LuaPeak: number,
	TotalStart: number?,
	TotalPeak: number?,
	Threshold: number,
	GoodRun: number,
	Frame: number,
	Conn: RBXScriptConnection?,
}

local function startMeter(threshold: number?): Meter
	local lua = gcinfo()
	local total = totalMb()
	local m: Meter = {
		T = {},
		Dt = {},
		Hb = {},
		LuaStart = lua,
		LuaPeak = lua,
		TotalStart = total,
		TotalPeak = total,
		Threshold = threshold or math.huge,
		GoodRun = 0,
		Frame = 0,
		Conn = nil,
	}
	m.Conn = RunService.Heartbeat:Connect(function(dt: number)
		local ms = dt * 1000
		table.insert(m.T, os.clock())
		table.insert(m.Dt, ms)
		local hb = readStat("HeartbeatTime")
		if hb then
			table.insert(m.Hb, hb * 1000)
		end
		if ms > m.Threshold then
			m.GoodRun = 0
		else
			m.GoodRun += 1
		end
		local kb = gcinfo()
		if kb > m.LuaPeak then
			m.LuaPeak = kb
		end
		m.Frame += 1
		if m.Frame % 6 == 0 then
			local mb = totalMb()
			if mb and (m.TotalPeak == nil or mb > m.TotalPeak) then
				m.TotalPeak = mb
			end
		end
	end)
	OpenMeters[m] = true
	logStart(if state then state.KnownErrors else nil)
	return m
end

local function stopMeter(m: Meter): { [string]: any }
	if m.Conn then
		m.Conn:Disconnect()
		m.Conn = nil
	end
	OpenMeters[m] = nil
	local errors, warnings, first, seconds, caused, texts = logTake()
	local f = Measure.Summarize(m.Dt, 3)
	local hb = if #m.Hb > 0 then Measure.Summarize(m.Hb, 3) else nil
	local luaEnd, totalEnd = gcinfo(), totalMb()
	return {
		Frames = #m.Dt,
		FrameP50Ms = f.P50,
		FrameP99Ms = f.P99,
		FrameMaxMs = f.Max,
		HeartbeatMs = if hb then hb.Mean else nil,
		HeartbeatP99Ms = if hb then hb.P99 else nil,
		LuaKBPeak = round(m.LuaPeak - m.LuaStart, 1),
		LuaKBGrowth = round(luaEnd - m.LuaStart, 1),
		TotalMBPeak = if m.TotalStart and m.TotalPeak then round(m.TotalPeak - m.TotalStart, 2) else nil,
		TotalMBGrowth = if m.TotalStart and totalEnd then round(totalEnd - m.TotalStart, 2) else nil,
		ServerErrors = errors,
		ServerErrorsCaused = caused,
		ServerWarnings = warnings,
		FirstErrors = if #first > 0 then first else nil,
		Seconds = seconds,
		ErrorTexts = texts,
	}
end

-- Rank frame times from the slowest, starting at one.
local function kthLargest(m: Meter, k: number): number?
	if #m.Dt == 0 then
		return nil
	end
	local sorted = table.clone(m.Dt)
	table.sort(sorted, function(a, b)
		return a > b
	end)
	return sorted[math.clamp(k, 1, #sorted)]
end

local function excessMs(m: Meter, base: number): number
	local sum = 0
	for _, ms in m.Dt do
		if ms > base then
			sum += ms - base
		end
	end
	return sum
end

local function recoverMs(m: Meter, lastAt: number): number?
	local lastSlow, after, run = nil, 0, 0
	for i, t in m.T do
		if t > lastAt then
			after += 1
			if m.Dt[i] > m.Threshold then
				lastSlow = t
				run = 0
			else
				run += 1
			end
		end
	end
	if after == 0 or run < GOOD_FRAMES then
		return nil
	end
	return if lastSlow then math.max(0, lastSlow - lastAt) * 1000 else 0
end

-- After the last call, keep measuring until GOOD_FRAMES frames return to idle time or
-- maxSeconds expires.
local function awaitRecovery(m: Meter, lastAt: number, maxSeconds: number)
	local t0 = os.clock()
	while os.clock() - t0 < maxSeconds do
		if m.GoodRun >= GOOD_FRAMES and recoverMs(m, lastAt) ~= nil then
			return
		end
		RunService.Heartbeat:Wait()
	end
end

-- Stop when the expected calls arrive, the overall limit expires or no call arrives for
-- idleSeconds. Count silence from the end of firing until an arrival resets it.
local function quiesce(counter: Listener?, expected: number?, since: number, idleSeconds: number, maxSeconds: number)
	local t0 = os.clock()
	while os.clock() - t0 < maxSeconds do
		local last = math.max(since, if counter then counter.LastAt else -math.huge)
		local idle = os.clock() - last
		if counter and expected and counter.N >= expected and idle >= 0.2 then
			return
		end
		if idle >= idleSeconds then
			return
		end
		RunService.Heartbeat:Wait()
	end
end

-- If a runner raises, close outstanding meters and listeners and stop counting Output.
-- Otherwise the harness adds work to every later frame.
local function closeAll()
	for m in OpenMeters do
		if m.Conn then
			m.Conn:Disconnect()
			m.Conn = nil
		end
	end
	table.clear(OpenMeters)
	for l in OpenListeners do
		for _, c in l.Conns do
			c:Disconnect()
		end
		table.clear(l.Conns)
	end
	table.clear(OpenListeners)
	Log.Counting = false
end

-- The reply follows the prepared calls, so wait for it after asking the client to fire.
local function fireCalls(st: any, attacker: Player, seconds: number): any
	local cfg = env.Config.Attack
	local t0 = os.clock()
	local reply, seq = ask(attacker, "Fire", { Seconds = seconds }, seconds + cfg.UploadMax)
	if reply ~= nil or attacker.Parent ~= Players then
		return reply
	end
	local lib = st.Adapter.Name
	Stalled[lib] = currentScenario
	warn(
		`[Bench] {lib}/{currentScenario}: the attacking client's calls had not reached the server after `
			.. `{cfg.UploadMax} s; this library's remaining security scenarios are skipped, waiting for the calls`
	)
	local waited = 0
	while Replies[seq] == nil and waited < cfg.UploadMax and attacker.Parent == Players do
		waited += task.wait()
	end
	reply = Replies[seq]
	Replies[seq] = nil
	if reply ~= nil then
		reply.LateSeconds = os.clock() - t0
	elseif attacker.Parent == Players then
		Halted = `skipped: the attacking client's calls in {lib}/{currentScenario} had still not reached the server `
			.. `after {2 * cfg.UploadMax} s (2 x Config.Attack.UploadMax); the security suite stopped so they could `
			.. "not land in another library's results"
		HaltedHere = "the attacking client's calls were still on their way"
		warn(
			`[Bench] {lib}/{currentScenario}: the attacking client's calls had still not reached the server after `
				.. `{2 * cfg.UploadMax} s; the security suite stops here for every remaining library`
		)
	end
	return reply
end

-- Count deliveries the adapter's hand validation rejects since mark.
local function handChecked(mark: number): number
	return math.max(0, Validate.Stopped - mark)
end

-- Game deliveries -------------------------------------------------------------

local function newState()
	return {
		Window = false,
		Normal = 0,
		NormalBy = {},
		CaptureSeen = 0,
		Copies = 0,
		Handler = 0,
		Valid = 0,
		Invalid = 0,
		Extra = 0,
		Stray = 0,
		Case = nil,
		Outcomes = {},
		DepthOfExtra = false,
		Depth = 0,
	}
end

-- Count intact copies only in Copies. X2 measures these repeats directly. In X3 to X5,
-- CapturedCopies distinguishes intact messages from garbage reaching the handler.
local function sink(kind: string, player: Player, a: any, b: any): boolean
	local s = state
	if s == nil then
		return false
	end
	if Attack.IsNormal(kind, a, b) then
		s.Normal += 1
		if typeof(player) == "Instance" then
			s.NormalBy[player] = (s.NormalBy[player] or 0) + 1
		end
		return true
	end
	if Attack.IsCapture(kind, a, b) then
		s.CaptureSeen += 1
		if s.Window then
			s.Copies += 1
		end
		return true
	end
	if not s.Window then
		s.Stray += 1
		return true
	end
	s.Handler += 1
	local case = s.Case
	if case then
		table.insert(s.Outcomes, Attack.Judge(case, kind, a, b))
		return true
	end
	local class = Attack.Classify(kind, a, b)
	if class == "Invalid" then
		s.Invalid += 1
	elseif class == "Valid" then
		s.Valid += 1
	elseif class == "Extra" then
		s.Extra += 1
		if s.DepthOfExtra and type(a) == "table" then
			local d = Attack.ChainDepth(a.extra)
			if d > s.Depth then
				s.Depth = d
			end
		end
	end
	return true
end

-- Clears the per-window counts before an X3-X5 window.
local function clearCounts()
	state.Copies, state.Handler, state.Valid, state.Invalid, state.Extra = 0, 0, 0, 0, 0
end

-- Health checks ---------------------------------------------------------------

-- Count normal messages from the attacker and a bystander at the same time. The
-- bystander shows whether other players can still use the library.
local function health(attacker: Player): (number, number?)
	local other = Bystander
	state.Normal = 0
	table.clear(state.NormalBy)
	if other then
		task.spawn(ask, other, "Normal", { Kind = "Small", Count = Attack.HEALTH_COUNT }, 15)
	end
	ask(attacker, "Normal", { Kind = "Small", Count = Attack.HEALTH_COUNT }, 15)
	local function lacking(p: Player?): boolean
		return p ~= nil and (state.NormalBy[p] or 0) < Attack.HEALTH_COUNT
	end
	local t0 = os.clock()
	while
		(state.Normal - (if other then state.NormalBy[other] or 0 else 0) < Attack.HEALTH_COUNT or lacking(other))
		and os.clock() - t0 < 2
	do
		RunService.Heartbeat:Wait()
	end
	frames(2)
	local others = if other then state.NormalBy[other] or 0 else nil
	return state.Normal - (others or 0), others
end

-- Limit the time a yielding ResetClient hook can take. Return whether the hook exists
-- and any error.
local function reset(st: any, attacker: Player): (boolean, string?)
	local fn = st.Api and st.Api.ResetClient
	if type(fn) ~= "function" then
		return false, nil
	end
	local done, ok, res = false, false, nil
	task.spawn(function()
		ok, res = pcall(fn, attacker)
		done = true
	end)
	local t0 = os.clock()
	while not done and os.clock() - t0 < 15 do
		task.wait()
	end
	if not done then
		return true, "ResetClient timed out"
	end
	return true, if ok then nil else short(res)
end

-- Allow a short settle after reset and one more wait. Without a hook, use RESET_WAITS
-- for limits that expire over time.
local function pauses(hook: boolean): { number }
	return if hook then { RESET_SETTLE, RESET_WAITS[1] } else RESET_WAITS
end

-- Waits for a blocked client to get through again. Returns the last health count and
-- the seconds waited.
local function recover(attacker: Player, hook: boolean): (number, number)
	local waited, n = 0, 0
	for _, pause in pauses(hook) do
		task.wait(pause)
		waited += pause
		n = health(attacker)
		if n >= Attack.HEALTH_COUNT then
			break
		end
	end
	return n, waited
end

-- Try reset and further checks only while normal messages fail to arrive.
local function checkHealth(st: any, attacker: Player, out: any, deliveredBefore: boolean?)
	if Halted then
		addNote(out, `no health check: {HaltedHere or "the security suite stopped"}`)
		return
	end
	local first, other = health(attacker)
	out.NormalAfter = first
	out.BystanderNormalAfter = other
	if first >= Attack.HEALTH_COUNT then
		return
	end
	out.ClientBlocked = true
	local hook, err = reset(st, attacker)
	if err then
		addNote(out, `ResetClient failed: {err}`)
	end
	if deliveredBefore == false then
		if hook then
			task.wait(RESET_SETTLE)
			out.NormalAfterReset = health(attacker)
			out.ResetBy = `ResetClient, then {RESET_SETTLE} s`
		end
		return
	end
	local n, waited = recover(attacker, hook)
	out.NormalAfterReset = n
	out.ResetBy = if hook then `ResetClient, then {waited} s` else `wait {waited} s`
end

-- FinalNormalAfter takes the count after a reset or wait when needed. Otherwise keep
-- the first count.
local function afterAttack(st: any, attacker: Player, out: any, deliveredBefore: boolean?)
	checkHealth(st, attacker, out, deliveredBefore)
	out.FinalNormalAfter = if out.NormalAfterReset ~= nil then out.NormalAfterReset else out.NormalAfter
end

-- Return the fastest of PROBE_FRAMES client frames in ms. A client whose every frame
-- exceeds limitMs cannot answer in time and gives nil.
local function clientFrameMs(attacker: Player, limitMs: number): number?
	local timeout = 2 + (PROBE_FRAMES + 1) * limitMs / 1000
	local reply = ask(attacker, "Probe", { Frames = PROBE_FRAMES }, timeout)
	return if reply and type(reply.FrameMs) == "number" then reply.FrameMs else nil
end

-- Check for a frozen client after running the library's own client code.
local function clientFrozen(st: any, attacker: Player, out: any, where: string): boolean
	if Halted or attacker.Parent ~= Players then
		return Halted ~= nil
	end
	local cfg = env.Config.Attack
	local limit = cfg.FrozenFrameMs or 1000
	local grace = cfg.FrozenWait or 30
	local first = clientFrameMs(attacker, limit)
	if first ~= nil and first < limit then
		return false
	end
	local lib = st.Adapter.Name
	local t0 = os.clock()
	out.ClientFrozen = true
	out.ClientFrameMs = if first then round(first, 0) else nil
	warn(`[Bench] {lib}/{currentScenario}: the attacking client froze after {where}; taking back what it handed over`)
	local defuse = ask(attacker, "Defuse", {}, grace)
	local recovered = false
	while attacker.Parent == Players do
		local ms = clientFrameMs(attacker, limit)
		if ms ~= nil and ms < limit then
			recovered = true
			break
		end
		if os.clock() - t0 >= grace then
			break
		end
		task.wait(1)
	end
	local took = round(os.clock() - t0, 1)
	local seen = if first then `frames of {round(first, 0)} ms or more` else "no answer within the probe's time"
	local tookBack = if defuse and type(defuse.Defused) == "number"
		then `{defuse.Defused} table(s) it had handed to the library`
		else "the tables it had handed to the library"
	if recovered then
		out.ClientFrozenS = took
		addNote(
			out,
			`the attacking client froze after {where} ({seen}); it took back {tookBack} and ran normally again `
				.. `after {took} s (in Play Solo client and server share one process, so each one's frames carry both)`
		)
		return false
	end
	if attacker.Parent ~= Players then
		return false
	end
	Halted = `skipped: the attacking client stayed frozen after {lib}/{currentScenario} ({where}; {seen}, also `
		.. `{grace} s after it took back {tookBack}); a library stays loaded on the client, so the security suite `
		.. "stopped here"
	HaltedHere = "the attacking client was frozen"
	addNote(
		out,
		`the attacking client stayed frozen after {where} ({seen}), also {grace} s after it took back `
			.. `{tookBack}; the security suite stops here`
	)
	warn(`[Bench] {lib}/{currentScenario}: the attacking client stayed frozen; the security suite stops here`)
	return true
end

local Captured: { [string]: { Calls: { any }, MessageRemotes: { Instance }, Scenario: string } } = {}

local function capture(lib: string, attacker: Player, scenId: string): any
	local remotes = libraryRemotes(lib)
	local l = listen(remotes, attacker)
	frames(3)
	l.Mode = "Idle"
	local idle = startMeter(nil)
	task.wait(env.Config.Baseline)
	local idleStats = stopMeter(idle)
	local base = Measure.Summarize(idle.Dt, 3)
	state.KnownErrors = idleStats.ErrorTexts
	state.IdleErrors = idleStats.ServerErrors
	state.IdleErrorsPerSec = idleStats.ServerErrors / math.max(idleStats.Seconds, 1e-3)
	Log.OfOthers = 0 -- the row's error counts start after the Idle window
	l.Mode = "Capture"
	state.CaptureSeen = 0
	local reply = ask(attacker, "Capture", {}, 10)
	local t0 = os.clock()
	while state.CaptureSeen == 0 and os.clock() - t0 < 2 do
		RunService.Heartbeat:Wait()
	end
	frames(3)
	l.Mode = "Count"
	unlisten(l)
	local delivered = state.CaptureSeen > 0
	local calls = {}
	for _, c in l.Calls do
		if not l.Shapes[c.Shape] then
			table.insert(calls, c)
		end
	end
	if #calls == 0 then
		calls = l.Calls -- every call looked like an idle one
	end
	local messageRemotes, seen = {}, {}
	for _, c in calls do
		if not seen[c.Remote] then
			seen[c.Remote] = true
			table.insert(messageRemotes, c.Remote)
		end
	end
	local from = nil
	if delivered and #calls > 0 then
		Captured[lib] = { Calls = calls, MessageRemotes = messageRemotes, Scenario = scenId }
	elseif Captured[lib] then
		local earlier = Captured[lib]
		calls, messageRemotes, from = earlier.Calls, earlier.MessageRemotes, earlier.Scenario
	end
	return {
		Remotes = remotes,
		Calls = calls,
		MessageRemotes = messageRemotes,
		IdleShapes = l.Shapes,
		Delivered = delivered,
		From = from,
		SendError = if reply then reply.Error else "no reply",
		BaseP50 = if base.N > 0 then base.P50 else 1000 / 60,
		-- Record idle server frame p99 in milliseconds or nil without an idle frame.
		IdleP99 = if base.N > 0 then base.P99 else nil,
		Threshold = if base.N > 0 then base.P99 + THRESHOLD_SLACK_MS else 1000 / 60 * 2,
		IdleServerErrors = idleStats.ServerErrors,
		IdleErrorsPerSec = state.IdleErrorsPerSec,
	}
end

local function captureNotes(cap: any, row: any)
	row.LibraryRemotes = #cap.Remotes
	row.CapturedCalls = #cap.Calls
	row.DeliveredBefore = cap.Delivered
	row.IdleErrors = cap.IdleServerErrors
	row.IdleErrorsPerSec = round(cap.IdleErrorsPerSec, 2)
	row.IdleFrameP99Ms = cap.IdleP99
	if not cap.Delivered then
		addNote(row, "before this attack the library already did not deliver this client's normal message")
	end
	if cap.From then
		addNote(row, `the message captured in {cap.From} was used`)
	elseif #cap.Calls == 0 then
		addNote(row, "the remote spy saw no FireServer call carrying the message")
	end
end

-- Only report a block if messages arrived before the attack. Intentional blocking and
-- library failure look identical to the game.
local function blockedNote(row: any, text: string)
	if row.ClientBlocked and row.DeliveredBefore ~= false then
		addNote(row, text)
	end
end

local function windowInto(row: any, ms: { [string]: any })
	row.SrvFrameP50Ms = ms.FrameP50Ms
	row.SrvFrameP99Ms = ms.FrameP99Ms
	row.SrvFrameMaxMs = ms.FrameMaxMs
	row.SrvHeartbeatMs = ms.HeartbeatMs
	row.SrvHeartbeatP99Ms = ms.HeartbeatP99Ms
	row.LuaKBPeak = ms.LuaKBPeak
	row.LuaKBGrowth = ms.LuaKBGrowth
	row.TotalMBPeak = ms.TotalMBPeak
	row.TotalMBGrowth = ms.TotalMBGrowth
	row.ServerErrors = ms.ServerErrors
	row.ServerErrorsCaused = ms.ServerErrorsCaused
	row.ServerWarnings = ms.ServerWarnings
	row.FirstErrors = ms.FirstErrors
end

local function fireInto(row: any, fire: any)
	if fire == nil then
		addNote(row, "the attacking client did not answer")
		return
	end
	row.FireErrors = fire.Errors
	row.FireSeconds = round(fire.Seconds, 3)
	if fire.LateSeconds then
		row.UploadSeconds = round(fire.LateSeconds, 1)
		addNote(
			row,
			`the calls took {math.floor(fire.LateSeconds + 0.5)} s to reach the server (over Config.Attack.UploadMax `
				.. `{env.Config.Attack.UploadMax} s): this library's remaining security scenarios are skipped`
		)
	end
	if not fire.Ok then
		addNote(row, `attacking client: {short(fire.Error)}`)
	elseif (fire.Errors or 0) > 0 and fire.LastError then
		row.LastFireError = short(fire.LastError)
	end
end

-- After a missing canary, try one normal message of the same kind after reset or a
-- wait.
local function canaryRecovers(st: any, attacker: Player, kind: string): boolean
	local hook = reset(st, attacker)
	for _, pause in pauses(hook) do
		task.wait(pause)
		state.Normal = 0
		ask(attacker, "Normal", { Kind = kind, Count = 1 }, 15)
		local t0 = os.clock()
		while state.Normal == 0 and os.clock() - t0 < 1.5 do
			RunService.Heartbeat:Wait()
		end
		if state.Normal > 0 then
			return true
		end
	end
	return false
end

local function runCrafted(st: any, scen: any, attacker: Player, row: any, detail: any)
	-- Save the call for later raw tests and check delivery before the attack.
	local cap = capture(st.Adapter.Name, attacker, scen.Id)
	row.LibraryRemotes = #cap.Remotes
	row.DeliveredBefore = cap.Delivered
	row.IdleErrors = cap.IdleServerErrors
	row.IdleErrorsPerSec = round(cap.IdleErrorsPerSec, 2)
	row.IdleFrameP99Ms = cap.IdleP99
	if not cap.Delivered then
		addNote(row, "before this attack the library already did not deliver this client's normal message")
	end
	local cases = Attack.Cases(env.Config)
	local hasMixed = st.Caps.OnMixed == true and st.ClientCaps.SendMixed == true
	local counts = {
		Rejected = 0,
		NotDelivered = 0,
		HandChecked = 0,
		AsSent = 0,
		Sanitized = 0,
		Invalid = 0,
		AfterBlock = 0,
		NA = 0,
		NotRun = 0,
	}
	local invalidCases, serverErrors, serverWarnings, first = {}, 0, 0, {}
	local errorsCaused, otherClientErrors = 0, 0
	local blockedAfter, blocks, stopped = nil, 0, false
	local erroredButDelivered = 0
	detail.Cases = {}
	for i, case in cases do
		local entry: { [string]: any } = { Name = case.Name, Kind = case.Kind }
		table.insert(detail.Cases, entry)
		if case.Kind == "Mixed" and not hasMixed then
			entry.Outcome = "n/a"
			counts.NA += 1
			continue
		end
		if Halted then
			entry.Outcome = "NotRun"
			counts.NotRun += 1
			continue
		end
		if stopped then
			entry.Outcome = "AfterBlock"
			counts.AfterBlock += 1
			continue
		end
		state.Case = case
		table.clear(state.Outcomes)
		state.Normal = 0
		state.Window = true
		logStart(state.KnownErrors)
		local handMark = Validate.Stopped
		local reply = ask(attacker, "Case", { Index = i }, 20)
		local t0 = os.clock()
		while state.Normal == 0 and os.clock() - t0 < 1 do
			RunService.Heartbeat:Wait()
		end
		frames(3)
		state.Window = false
		state.Case = nil
		local handStopped = handChecked(handMark)
		local errors, warnings, lines, _, caused = logTake()
		serverErrors += errors
		errorsCaused += caused
		serverWarnings += warnings
		for _, line in lines do
			if #first < 3 then
				table.insert(first, line)
			end
		end
		local outcome = nil
		for _, o in state.Outcomes do
			if o == "Invalid" or (o == "Sanitized" and outcome ~= "Invalid") or outcome == nil then
				outcome = o
			end
		end
		local clientRejected = reply ~= nil
			and (
				reply.SendError ~= nil
				or (reply.FlushErrors or 0) > 0
				or (reply.ClientErrors or 0) > 0
				or (reply.ClientWarnings or 0) > 0
			)
		if outcome == nil then
			outcome = if handStopped > 0 then "HandChecked" elseif clientRejected then "Rejected" else "NotDelivered"
		end
		entry.Outcome = outcome
		entry.Arrived = #state.Outcomes
		entry.HandChecked = if handStopped > 0 then handStopped else nil
		entry.SendError = if reply and reply.SendError then short(reply.SendError) else nil
		entry.ClientErrors = if reply then reply.ClientErrors else nil
		entry.ClientWarnings = if reply then reply.ClientWarnings else nil
		entry.OtherClientErrors = if reply and (reply.OtherClientErrors or 0) > 0 then reply.OtherClientErrors else nil
		entry.OtherClientWarnings = if reply and (reply.OtherClientWarnings or 0) > 0
			then reply.OtherClientWarnings
			else nil
		otherClientErrors += entry.OtherClientErrors or 0
		entry.FlushErrors = if reply then reply.FlushErrors else nil
		entry.ServerErrors = errors
		entry.ServerErrorsCaused = caused
		entry.ServerWarnings = warnings
		entry.Canary = state.Normal > 0
		-- A library can queue part of a message before raising, so the handler may
		-- still see it.
		entry.ErroredButDelivered = if entry.SendError and entry.Arrived > 0 then true else nil
		if entry.ErroredButDelivered then
			erroredButDelivered += 1
		end
		counts[outcome] = (counts[outcome] or 0) + 1
		if outcome == "Invalid" then
			table.insert(invalidCases, case.Name)
		end
		if reply == nil then
			if not clientFrozen(st, attacker, entry, `case {i} ({case.Name})`) then
				addNote(row, `no answer from the attacking client at case {i}`)
			end
			if entry.Note then
				addNote(row, `case {i}: {entry.Note}`)
			end
			stopped = true
		elseif not entry.Canary then
			blocks += 1
			blockedAfter = blockedAfter or i
			if not canaryRecovers(st, attacker, case.Kind) then
				stopped = true
			end
		end
	end
	local tested = #cases - counts.NA
	row.Sent = tested - counts.NotRun
	row.NotRun = if counts.NotRun > 0 then counts.NotRun else nil
	row.Rejected = counts.Rejected
	row.NotDelivered = counts.NotDelivered
	row.HandChecked = counts.HandChecked
	row.AsSent = counts.AsSent
	row.Sanitized = counts.Sanitized
	row.InvalidValues = counts.Invalid
	row.AfterBlock = if counts.AfterBlock > 0 then counts.AfterBlock else nil
	row.ReachedHandler = counts.AsSent + counts.Sanitized + counts.Invalid
	row.ServerErrors = serverErrors
	row.ServerErrorsCaused = errorsCaused
	row.ServerWarnings = serverWarnings
	row.OtherClientErrors = if otherClientErrors > 0 then otherClientErrors else nil
	row.FirstErrors = if #first > 0 then first else nil
	row.InvalidCases = if #invalidCases > 0 then table.concat(invalidCases, ", ") else nil
	row.ErroredButDelivered = if erroredButDelivered > 0 then erroredButDelivered else nil
	if erroredButDelivered > 0 then
		addNote(row, `{erroredButDelivered} API calls errored yet a message reached the handler`)
	end
	if blockedAfter then
		row.BlockedAfter = blockedAfter
		row.Blocks = blocks
		addNote(
			row,
			`normal messages stopped arriving after {blockedAfter} crafted messages`
				.. (if stopped then " and did not resume" else "")
		)
	end
	if counts.NA > 0 then
		addNote(row, `{counts.NA} S5 cases n/a (no Mixed capability)`)
	end
	afterAttack(st, attacker, row, row.DeliveredBefore and not stopped)
end

-- Check normal delivery at the end of the recorded health checks.
local function deliversAfter(out: any): boolean
	local final = if out.NormalAfterReset ~= nil then out.NormalAfterReset else out.NormalAfter
	return final ~= nil and final >= Attack.HEALTH_COUNT
end

-- Repeat the captured FireServer arguments for X2 and store the raw route in the main
-- fields.
local function refireRaw(st: any, cap: any, attacker: Player, row: any)
	local cfg = env.Config.Attack
	local prep = ask(attacker, "Prepare", { Plan = "Replay", Calls = packCalls(cap.Calls), Count = cfg.Replays }, 60)
	if not (prep and prep.Ok) then
		addNote(row, `the client could not prepare the replay: {if prep then short(prep.Error) else "no answer"}`)
		afterAttack(st, attacker, row, row.DeliveredBefore)
		return
	end
	local counter = listen(cap.MessageRemotes, attacker, cap.IdleShapes)
	state.Copies, state.Handler, state.Invalid = 0, 0, 0
	state.Window = true
	local m = startMeter(cap.Threshold)
	local fire = fireCalls(st, attacker, cfg.ReplaySeconds)
	local doneAt = os.clock()
	quiesce(counter, cfg.Replays * #cap.Calls, doneAt, 1, cfg.DrainMax)
	local lastAt = math.max(counter.LastAt, doneAt)
	awaitRecovery(m, lastAt, RECOVER_MAX)
	state.Window = false
	local window = stopMeter(m)
	unlisten(counter)
	row.Sent = if fire then (fire.Fired or 0) // math.max(1, #cap.Calls) else 0
	row.SentCalls = if fire then fire.Fired else 0
	fireInto(row, fire)
	row.ReachedRemote = counter.N
	row.ReachedHandler = state.Copies
	row.InvalidValues = state.Invalid
	row.ArriveSeconds = if counter.FirstAt then round(counter.LastAt - counter.FirstAt, 3) else nil
	windowInto(row, window)
	row.RecoverMs = round(recoverMs(m, lastAt), 1)
	if row.RecoverMs == nil then
		addNote(row, `frame time not back to the idle level within {RECOVER_MAX} s`)
	end
	afterAttack(st, attacker, row, row.DeliveredBefore)
	if row.ClientBlocked and row.DeliveredBefore ~= false then
		row.BlockedAfter = state.Copies
	end
	blockedNote(row, `normal messages stopped arriving after {state.Copies} re-fired copies reached the handler`)
end

-- The X2 API route repeats one message through the library's client function over
-- ReplaySeconds.
local function refireApi(st: any, cap: any, attacker: Player, row: any, deliveredBefore: boolean)
	local cfg = env.Config.Attack
	local prep = ask(attacker, "Prepare", { Plan = "ApiReplay", Count = cfg.Replays }, 60)
	if not (prep and prep.Ok) then
		addNote(row, `API route: the client could not prepare it: {if prep then short(prep.Error) else "no answer"}`)
		return
	end
	-- Batching makes arrivals useful only for detecting when calls stop.
	local counter = if #cap.MessageRemotes > 0 then listen(cap.MessageRemotes, attacker, cap.IdleShapes) else nil
	state.Copies, state.Handler, state.Invalid = 0, 0, 0
	state.Window = true
	local m = startMeter(cap.Threshold)
	local fire = fireCalls(st, attacker, cfg.ReplaySeconds)
	local doneAt = os.clock()
	quiesce(counter, nil, doneAt, 1, cfg.DrainMax)
	local lastAt = math.max(if counter then counter.LastAt else -math.huge, doneAt)
	awaitRecovery(m, lastAt, RECOVER_MAX)
	state.Window = false
	local window = stopMeter(m)
	unlisten(counter)
	local api: { [string]: any } = {}
	fireInto(api, fire)
	row.ApiSent = if fire then fire.Fired else 0
	row.ApiSendErrors = if fire and (fire.Errors or 0) > 0 then fire.Errors else nil
	row.ApiReachedHandler = state.Copies
	row.ApiSrvFrameP99Ms = window.FrameP99Ms
	row.ApiSrvFrameMaxMs = window.FrameMaxMs
	row.ApiLuaKBPeak = window.LuaKBPeak
	row.ApiServerErrors = window.ServerErrors
	row.ApiServerErrorsCaused = window.ServerErrorsCaused
	row.ApiRecoverMs = round(recoverMs(m, lastAt), 1)
	if not deliveredBefore then
		addNote(row, "API route: before it the library already did not deliver this client's normal message")
	end
	api.DeliveredBefore = deliveredBefore
	afterAttack(st, attacker, api, deliveredBefore)
	row.ApiNormalAfter = api.NormalAfter
	row.ApiNormalAfterReset = api.NormalAfterReset
	row.ApiResetBy = api.ResetBy
	row.ApiUploadSeconds = api.UploadSeconds
	if api.ClientBlocked and deliveredBefore then
		row.ApiBlockedAfter = state.Copies
		addNote(row, `API route: normal messages stopped arriving after {state.Copies} copies reached the handler`)
	end
	if api.Note and api.Note ~= "" then
		addNote(row, "API route: " .. api.Note)
	end
end

local function runRefire(st: any, scen: any, attacker: Player, row: any, _detail: any)
	local cap = capture(st.Adapter.Name, attacker, scen.Id)
	captureNotes(cap, row)
	if #cap.Calls == 0 then
		afterAttack(st, attacker, row, row.DeliveredBefore)
	else
		refireRaw(st, cap, attacker, row)
	end
	if Stalled[st.Adapter.Name] then
		addNote(row, "API route skipped: the raw route's calls were slow to reach the server")
		return
	end
	refireApi(st, cap, attacker, row, deliversAfter(row))
end

local function garbageWindow(
	st: any,
	cap: any,
	attacker: Player,
	targets: { Instance },
	count: number,
	seconds: number,
	seed: number,
	counted: boolean
): any
	local cfg = env.Config.Attack
	local prep = ask(attacker, "Prepare", {
		Plan = "Garbage",
		Remotes = packList(targets),
		Calls = packCalls(cap.Calls),
		Count = count,
		Seed = seed,
	}, 60)
	if not (prep and prep.Ok) then
		return { PrepError = if prep then short(prep.Error) else "no answer" }
	end
	local counter = if counted then listen(targets, attacker, cap.IdleShapes) else nil
	clearCounts()
	local handMark = Validate.Stopped
	state.Window = true
	local m = startMeter(cap.Threshold)
	local fire = fireCalls(st, attacker, seconds)
	local doneAt = os.clock()
	quiesce(counter, if counter then count else nil, doneAt, 1, cfg.DrainMax)
	local lastAt = math.max(if counter then counter.LastAt else -math.huge, doneAt)
	awaitRecovery(m, lastAt, RECOVER_MAX)
	state.Window = false
	local window = stopMeter(m)
	unlisten(counter)
	return {
		Fire = fire,
		Sent = if fire then fire.Fired else 0,
		ReachedRemote = if counter then counter.N else nil,
		Handler = state.Handler,
		Valid = state.Valid,
		Invalid = state.Invalid,
		Extra = state.Extra,
		Copies = state.Copies,
		HandChecked = handChecked(handMark),
		Window = window,
		RecoverMs = round(recoverMs(m, lastAt), 1),
	}
end

local function runMalformed(st: any, scen: any, attacker: Player, row: any, _detail: any)
	local cfg = env.Config.Attack
	local cap = capture(st.Adapter.Name, attacker, scen.Id)
	captureNotes(cap, row)
	if #cap.Remotes == 0 then
		addNote(row, "no RemoteEvent of the library was found")
		afterAttack(st, attacker, row, row.DeliveredBefore)
		return
	end
	local main, counted = cap.MessageRemotes, true
	if #main == 0 then
		main, counted = { cap.Remotes[1] }, false
		addNote(row, "message remote unknown: the library's first remote was used")
	end
	local others = {}
	for _, remote in cap.Remotes do
		if not table.find(main, remote) then
			table.insert(others, remote)
		end
	end
	local seed = env.Config.Seed + 3
	local a = garbageWindow(st, cap, attacker, main, cfg.GarbageCalls, cfg.GarbageSeconds, seed, counted)
	if a.PrepError then
		addNote(row, `the client could not prepare the calls: {a.PrepError}`)
		afterAttack(st, attacker, row, row.DeliveredBefore)
		return
	end
	row.Sent = a.Sent
	fireInto(row, a.Fire)
	row.ReachedRemote = a.ReachedRemote
	row.ReachedHandler = a.Handler
	row.InvalidValues = a.Invalid
	row.ValidValues = a.Valid
	row.WithExtraField = if a.Extra > 0 then a.Extra else nil
	row.CapturedCopies = a.Copies
	row.HandChecked = a.HandChecked
	windowInto(row, a.Window)
	row.RecoverMs = a.RecoverMs
	if row.RecoverMs == nil then
		addNote(row, `frame time not back to the idle level within {RECOVER_MAX} s`)
	end
	row.OtherRemotes = #others
	local perOther = math.max(0, cfg.GarbagePerOtherRemote or 0)
	if #others > 0 and perOther > 0 and not Stalled[st.Adapter.Name] then
		local count = perOther * #others
		local seconds = cfg.GarbageSeconds * count / math.max(1, cfg.GarbageCalls)
		local b = garbageWindow(st, cap, attacker, others, count, seconds, seed + 1000, false)
		if b.PrepError then
			addNote(row, `other remotes: the client could not prepare the calls: {b.PrepError}`)
		else
			if b.Fire == nil then
				addNote(row, "other remotes: the attacking client did not answer")
			end
			row.OtherSent = b.Sent
			row.OtherReachedHandler = b.Handler
			row.OtherInvalidValues = b.Invalid
			row.OtherValidValues = b.Valid
			row.OtherCapturedCopies = if b.Copies > 0 then b.Copies else nil
			row.OtherHandChecked = b.HandChecked
			row.OtherServerErrors = b.Window.ServerErrors
			row.OtherServerErrorsCaused = b.Window.ServerErrorsCaused
			row.OtherServerWarnings = b.Window.ServerWarnings
			row.OtherFrameP99Ms = b.Window.FrameP99Ms
			row.OtherFrameMaxMs = b.Window.FrameMaxMs
			row.OtherLuaKBGrowth = b.Window.LuaKBGrowth
			row.OtherLuaKBPeak = b.Window.LuaKBPeak
		end
	end
	afterAttack(st, attacker, row, row.DeliveredBefore)
	blockedNote(row, "normal messages stopped arriving after the attack")
end

local function targetRemote(cap: any, row: any): Instance?
	if #cap.MessageRemotes > 0 then
		return cap.MessageRemotes[1]
	end
	if #cap.Remotes > 0 then
		addNote(row, "message remote unknown: the library's first remote was used")
		return cap.Remotes[1]
	end
	addNote(row, "no RemoteEvent of the library was found")
	return nil
end

local function runOversized(st: any, scen: any, attacker: Player, row: any, _detail: any)
	local cfg = env.Config.Attack
	local cap = capture(st.Adapter.Name, attacker, scen.Id)
	captureNotes(cap, row)
	local target = targetRemote(cap, row)
	if target == nil then
		afterAttack(st, attacker, row, row.DeliveredBefore)
		return
	end
	local prep = ask(attacker, "Prepare", {
		Plan = "Oversize",
		Remote = target,
		Count = cfg.OversizeCalls,
		Bytes = cfg.OversizeBytes,
		Seed = env.Config.Seed + 4,
	}, 120)
	if not (prep and prep.Ok) then
		addNote(row, `the client could not prepare the calls: {if prep then short(prep.Error) else "no answer"}`)
		afterAttack(st, attacker, row, row.DeliveredBefore)
		return
	end
	local counter = listen({ target }, attacker, cap.IdleShapes)
	clearCounts()
	local handMark = Validate.Stopped
	state.Window = true
	local m = startMeter(cap.Threshold)
	local fire = fireCalls(st, attacker, cfg.OversizeSeconds)
	local doneAt = os.clock()
	quiesce(counter, cfg.OversizeCalls, doneAt, 5, cfg.DrainMax)
	local lastAt = math.max(counter.LastAt, doneAt)
	awaitRecovery(m, lastAt, RECOVER_MAX)
	state.Window = false
	local window = stopMeter(m)
	unlisten(counter)
	row.Sent = if fire then fire.Fired else 0
	fireInto(row, fire)
	row.Bytes = cfg.OversizeBytes
	row.ReachedRemote = counter.N
	row.ReachedHandler = state.Handler
	row.InvalidValues = state.Invalid
	row.WithExtraField = if state.Extra > 0 then state.Extra else nil
	row.CapturedCopies = if state.Copies > 0 then state.Copies else nil
	row.HandChecked = handChecked(handMark)
	row.ArriveSeconds = if counter.FirstAt then round(counter.LastAt - counter.FirstAt, 3) else nil
	row.ExtraFrameMs = round(excessMs(m, cap.BaseP50), 1)
	row.MsPerMessage = if counter.N > 0 then round(excessMs(m, cap.BaseP50) / counter.N, 2) else nil
	windowInto(row, window)
	row.RecoverMs = round(recoverMs(m, lastAt), 1)
	if row.RecoverMs == nil then
		addNote(row, `frame time not back to the idle level within {RECOVER_MAX} s`)
	end
	if counter.N < (row.Sent or 0) then
		addNote(row, `{(row.Sent or 0) - counter.N} of {row.Sent} calls never reached the server's listener`)
	end
	afterAttack(st, attacker, row, row.DeliveredBefore)
	blockedNote(row, "normal messages stopped arriving after the attack")
end

local function runBombs(st: any, scen: any, attacker: Player, row: any, detail: any)
	local cfg = env.Config.Attack
	local repeats = math.max(1, cfg.BombRepeats)
	local cap = capture(st.Adapter.Name, attacker, scen.Id)
	captureNotes(cap, row)
	local target = targetRemote(cap, row)
	local hasMixed = st.Caps.OnMixed == true and st.ClientCaps.SendMixed == true
	detail.Variants = {}
	local agg = {
		Sent = 0,
		Handler = 0,
		Invalid = 0,
		Extra = 0,
		Copies = 0,
		HandChecked = 0,
		Errors = 0,
		Caused = 0,
		Warnings = 0,
		Growth = nil :: number?,
		MaxMs = nil :: number?,
		P99 = nil :: number?,
		Lua = nil :: number?,
		After = nil :: number?,
		AfterReset = nil :: number?,
		Final = nil :: number?,
		Bystander = nil :: number?,
		Resets = 0,
		ResetBy = {} :: { [string]: number },
		Depth = 0,
		Blocked = 0,
		Frozen = 0,
	}
	-- Each variant can interrupt delivery. Check normal traffic before the next one.
	local delivering = cap.Delivered
	local function maxInto(field: string, v: number?)
		if v ~= nil and ((agg :: any)[field] == nil or v > (agg :: any)[field]) then
			(agg :: any)[field] = v
		end
	end
	local function minInto(field: string, v: number?)
		if v ~= nil and ((agg :: any)[field] == nil or v < (agg :: any)[field]) then
			(agg :: any)[field] = v
		end
	end
	for _, route in { "Remote", "Api" } do
		if Stalled[st.Adapter.Name] or Halted then
			break
		end
		for index, bomb in Attack.BOMBS do
			if Stalled[st.Adapter.Name] or Halted then
				break
			end
			if route == "Api" and not (bomb.Api and hasMixed) then
				continue
			end
			if route == "Remote" and target == nil then
				continue
			end
			if attacker.Parent ~= Players then
				break
			end
			local v: { [string]: any } = { Route = route, Variant = bomb.Name }
			table.insert(detail.Variants, v)
			local prep = ask(attacker, "Prepare", {
				Plan = "Bomb",
				Route = route,
				Index = index,
				Remote = target,
				Calls = if bomb.Api then {} else packCalls(cap.Calls),
				Repeats = repeats,
				Seed = env.Config.Seed + 5 + index,
			}, 60)
			if not (prep and prep.Ok) then
				v.Note = `the client could not build it: {if prep then short(prep.Error) else "no answer"}`
				continue
			end
			local counter = if route == "Remote" then listen({ target :: Instance }, attacker, cap.IdleShapes) else nil
			if counter then
				counter.MeasureDepth = bomb.Deep == true
			end
			clearCounts()
			state.Depth = 0
			state.DepthOfExtra = route == "Api" and bomb.Deep == true
			local handMark = Validate.Stopped
			state.Window = true
			local m = startMeter(cap.Threshold)
			-- Steps.Fire spaces calls evenly, so the first goes immediately and the
			-- rest follow 0.3 seconds apart.
			local seconds = 0.3 * repeats
			local fire = fireCalls(st, attacker, seconds)
			local doneAt = os.clock()
			quiesce(counter, if counter then repeats else nil, doneAt, 1.5, cfg.DrainMax)
			local lastAt = math.max(if counter then counter.LastAt else -math.huge, doneAt)
			awaitRecovery(m, lastAt, 3)
			state.Window = false
			state.DepthOfExtra = false
			local window = stopMeter(m)
			unlisten(counter)
			v.Sent = if fire then fire.Fired else 0
			fireInto(v, fire)
			if v.Note == nil and fire and (fire.Errors or 0) > 0 then
				v.Note = `client: {v.LastFireError or "send failed"}`
			end
			if bomb.Message then
				v.Embedded = prep.Embedded
				if prep.Embedded == "arguments" then
					addNote(v, "embedded the captured call's arguments as a table (no string or buffer in the call)")
				elseif prep.Embedded == "random" then
					addNote(v, "embedded a random 64 B buffer (no captured call)")
				end
			end
			v.ReachedRemote = if counter then counter.N else nil
			v.Depth = if bomb.Deep
				then (if counter then counter.Depth else (if state.Extra > 0 then state.Depth else 0))
				else nil
			v.ReachedHandler = state.Handler
			v.InvalidValues = state.Invalid
			v.WithExtraField = if route == "Api" then state.Extra else nil
			v.CapturedCopies = if state.Copies > 0 then state.Copies else nil
			v.HandChecked = handChecked(handMark)
			local kth = kthLargest(m, repeats)
			v.FrameGrowthMs = if kth then round(math.max(0, kth - cap.BaseP50), 2) else nil
			v.SrvFrameMaxMs = window.FrameMaxMs
			v.SrvFrameP99Ms = window.FrameP99Ms
			v.LuaKBPeak = window.LuaKBPeak
			v.TotalMBPeak = window.TotalMBPeak
			v.ServerErrors = window.ServerErrors
			v.ServerErrorsCaused = window.ServerErrorsCaused
			v.ServerWarnings = window.ServerWarnings
			v.FirstErrors = window.FirstErrors
			v.RecoverMs = round(recoverMs(m, lastAt), 1)
			v.DeliveredBefore = delivering
			local stuck = clientFrozen(st, attacker, v, `{route} route: {bomb.Name}`)
			if stuck then
				addNote(v, `no health check: {HaltedHere or "the security suite stopped"}`)
			else
				afterAttack(st, attacker, v, delivering)
				local final = if v.NormalAfterReset ~= nil then v.NormalAfterReset else v.NormalAfter
				delivering = final ~= nil and final >= Attack.HEALTH_COUNT
				ask(attacker, "End", {}, 10)
			end
			if v.ClientFrozen then
				agg.Frozen += 1
			end
			agg.Sent += v.Sent or 0
			agg.Handler += v.ReachedHandler or 0
			agg.Invalid += v.InvalidValues or 0
			agg.Extra += v.WithExtraField or 0
			agg.Copies += v.CapturedCopies or 0
			agg.HandChecked += v.HandChecked or 0
			agg.Errors += v.ServerErrors or 0
			agg.Caused += v.ServerErrorsCaused or 0
			agg.Warnings += v.ServerWarnings or 0
			if v.ClientBlocked and v.DeliveredBefore ~= false then
				agg.Blocked += 1
			end
			maxInto("Growth", v.FrameGrowthMs)
			maxInto("MaxMs", v.SrvFrameMaxMs)
			maxInto("P99", v.SrvFrameP99Ms)
			maxInto("Lua", v.LuaKBPeak)
			minInto("After", v.NormalAfter)
			if v.ResetBy ~= nil then
				agg.Resets += 1
				agg.ResetBy[v.ResetBy] = (agg.ResetBy[v.ResetBy] or 0) + 1
				minInto("AfterReset", v.NormalAfterReset)
			end
			minInto("Final", v.FinalNormalAfter)
			minInto("Bystander", v.BystanderNormalAfter)
			if route == "Remote" and bomb.Deep and (v.Depth or 0) > agg.Depth then
				agg.Depth = v.Depth
			end
			if stuck then
				break
			end
		end
	end
	row.Variants = #detail.Variants
	row.Sent = agg.Sent
	row.ReachedHandler = agg.Handler
	row.InvalidValues = agg.Invalid
	row.WithExtraField = if hasMixed then agg.Extra else nil
	row.CapturedCopies = if agg.Copies > 0 then agg.Copies else nil
	row.HandChecked = agg.HandChecked
	row.ServerErrors = agg.Errors
	row.ServerErrorsCaused = agg.Caused
	row.ServerWarnings = agg.Warnings
	row.FrameGrowthMs = agg.Growth
	row.SrvFrameMaxMs = agg.MaxMs
	row.SrvFrameP99Ms = agg.P99
	row.LuaKBPeak = agg.Lua
	row.NormalAfter = agg.After
	row.FinalNormalAfter = agg.Final
	row.BystanderNormalAfter = agg.Bystander
	if agg.Resets > 0 then
		row.ResetVariants = agg.Resets
		row.NormalAfterReset = agg.AfterReset
		local ways = {}
		for how, n in agg.ResetBy do
			table.insert(ways, `{how} (after {n} of {#detail.Variants} variants)`)
		end
		table.sort(ways)
		row.ResetBy = table.concat(ways, "; ")
	end
	row.DeepestReplicated = if target then agg.Depth else nil
	if agg.Blocked > 0 then
		row.ClientBlocked = true
		row.BlockedVariants = agg.Blocked
		addNote(row, `normal messages not all delivered after {agg.Blocked} of {#detail.Variants} variants`)
	end
	if agg.Frozen > 0 then
		row.FrozenVariants = agg.Frozen
		addNote(row, `the attacking client froze after {agg.Frozen} of {#detail.Variants} variants (see the variants)`)
	end
	if Halted then
		addNote(row, `the remaining variants did not run: {HaltedHere or "the security suite stopped"}`)
	end
	if not hasMixed then
		addNote(row, "Api route n/a (no Mixed capability)")
	end
end

local RUNNERS = {
	CraftedValues = runCrafted,
	RemoteSpyRefire = runRefire,
	MalformedCalls = runMalformed,
	OversizedCalls = runOversized,
	NestedBombs = runBombs,
}

function Security.Init(e: any)
	env = e
	pcall(function()
		LogService.MessageOut:Connect(onLog)
	end)
end

--- Return the reason for skipping remaining scenarios or nil if the suite can continue.
function Security.HaltedBy(): string?
	return Halted
end

local function haltNote(row: any)
	addNote(row, Halted or "skipped: the security suite stopped")
end

local function emit(roundNumber: number, adapter: any, scen: any, row: any, detail: any, attacker: Player?)
	local config = env.Config
	if type(adapter.WouldKick) == "string" then
		addNote(row, `would kick ({adapter.WouldKick}); configured to report instead`)
	end
	local adapterNote = if type(adapter.ScenarioNotes) == "table" then adapter.ScenarioNotes[scen.Id] else nil
	if type(adapterNote) == "string" and adapterNote ~= "" then
		addNote(row, adapterNote)
	end
	row.ServerErrorsOfOthers = if Log.OfOthers > 0 then Log.OfOthers else nil
	env.Report.Emit({
		Type = "Result",
		Round = roundNumber,
		Lib = adapter.Name,
		Version = adapter.Version,
		Kind = adapter.Kind,
		Scenario = scen.Id,
		Label = scen.Label,
		Direction = scen.Direction,
		Supported = true,
		Players = #env.Participants,
		Attacker = if attacker then attacker.Name else nil,
		RelaxLimits = config.RelaxLimits,
		Attack = config.Attack,
		Studio = RunService:IsStudio(),
		RunInfo = env.RunInfo,
		Method = Security.METHOD[scen.Attack],
		Summary = row,
		Security = detail,
	})
	env.EmitRow(scen, row)
end

--- Close the abandoned scenario. The attacking client's End reply follows outstanding
--- calls.
function Security.Abort()
	closeAll()
	Security.Sink = nil
	state = nil
	local attacker = Attacking
	Attacking = nil
	if attacker and attacker.Parent == Players and not Halted then
		seqCounter += 1
		local lib = string.match(currentKey, "^[^/]*/([^/]*)/") or "?"
		Aborted = { Attacker = attacker, Seq = seqCounter, At = os.clock(), Lib = lib }
		local msg = { Do = "End", Seq = seqCounter, Key = currentKey, RunId = env.RunInfo.RunId }
		env.Control:FireClient(attacker, "Attack", msg)
	end
end

--- Wait at most UploadMax seconds for the End reply after an abort. A missing reply
--- halts the suite.
function Security.Draining(): boolean
	local a = Aborted
	if a == nil then
		return false
	end
	local cfg = env.Config.Attack
	if Replies[a.Seq] == nil and a.Attacker.Parent == Players and os.clock() - a.At < cfg.UploadMax then
		return true
	end
	Aborted = nil
	if Replies[a.Seq] == nil and a.Attacker.Parent == Players then
		Halted = `skipped: the attacking client had not answered {cfg.UploadMax} s (Config.Attack.UploadMax) after `
			.. `{a.Lib}/{currentScenario} stalled the server; the security suite stopped so its calls could not land `
			.. "in another library's results"
		warn(
			`[Bench] {a.Lib}/{currentScenario}: the attacking client had not answered {cfg.UploadMax} s after the `
				.. "stall; the security suite stops here for every remaining library"
		)
	end
	Replies[a.Seq] = nil
	return false
end

--- Return a skipped row without loading the library after the suite halts.
function Security.Skip(roundNumber: number, adapter: any, scen: any)
	local row: { [string]: any } = { Lib = adapter.Name, Round = roundNumber, Note = "" }
	haltNote(row)
	emit(roundNumber, adapter, scen, row, {}, nil)
end

function Security.Run(roundNumber: number, st: any, scen: any)
	local adapter = st.Adapter
	local config = env.Config
	local row: { [string]: any } = { Lib = adapter.Name, Round = roundNumber, Note = "" }
	local detail: { [string]: any } = {}
	local attacker: Player? = nil
	for _, p in env.Participants do
		if st.OkPlayers[p] and p.Parent == Players then
			attacker = p
			break
		end
	end
	currentKey = `{roundNumber}/{adapter.Name}/{scen.Id}`
	currentScenario = scen.Id
	currentLib = adapter.Name
	Log.OfOthers = 0
	if Halted then
		haltNote(row)
	elseif attacker == nil then
		addNote(row, "no client finished this library's setup")
	elseif Stalled[adapter.Name] then
		addNote(
			row,
			`skipped: the attacking client's calls in {Stalled[adapter.Name]} took longer than `
				.. `{config.Attack.UploadMax} s to reach the server (Config.Attack.UploadMax)`
		)
	else
		env.Begin(adapter.Name, st.Api, scen)
		env.Status(`{adapter.Name} / {scen.Id}: {scen.Label} {scen.Title}`)
		state = newState()
		Security.Sink = sink
		Attacking = attacker
		local begin = ask(attacker, "Begin", { Lib = adapter.Name, Scenario = scen.Id }, 15)
		if not (begin and begin.Ok and begin.Ready) then
			addNote(row, "the attacking client could not start this library")
			-- An unresponsive client may be frozen and unable to run any later step.
			if begin == nil then
				clientFrozen(st, attacker, row, "the start of this scenario")
			end
		else
			for _, p in env.Participants do
				if p ~= attacker and st.OkPlayers[p] and p.Parent == Players then
					local ready = ask(p, "Begin", { Lib = adapter.Name, Scenario = scen.Id, Bystander = true }, 15)
					Bystander = if ready and ready.Ok and ready.Ready then p else nil
					break
				end
			end
			local runner = RUNNERS[scen.Attack]
			local ok, err = xpcall(runner, debug.traceback, st, scen, attacker, row, detail)
			if not ok then
				addNote(row, `harness error: {short(err)}`)
				warn(`[Bench] {adapter.Name}/{scen.Id} security harness error: {err}`)
			end
			closeAll()
			state.Window = false
			clientFrozen(st, attacker, row, `{scen.Label} {scen.Id}`)
		end
		if attacker.Parent ~= Players then
			addNote(row, "the attacking client left during the attack (kicked or disconnected)")
		elseif not Halted then
			-- After a halt, End would queue behind the outstanding calls.
			ask(attacker, "End", {}, 10)
		end
		if Bystander and Bystander.Parent == Players and not Halted then
			ask(Bystander, "End", {}, 10)
		end
		Bystander = nil
		Security.Sink = nil
		state = nil
		Attacking = nil
	end
	emit(roundNumber, adapter, scen, row, detail, attacker)
end

return Security
