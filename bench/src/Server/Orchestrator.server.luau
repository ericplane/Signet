--!nonstrict
-- Runs the selected library and scenario pairs, coordinates phase boundaries across
-- peers and emits their combined measurements.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Bench = ReplicatedStorage:WaitForChild("Bench")
local Config = require(Bench:WaitForChild("Config"))
local Shared = Bench:WaitForChild("Shared")
local Capture = require(Shared:WaitForChild("Capture"))
if Config.Capture then
	Capture.Start(Config.CaptureIgnore)
end
local Measure = require(Shared:WaitForChild("Measure"))
local RemoteOrder = require(Shared:WaitForChild("RemoteOrder"))
local Latency = require(Shared:WaitForChild("Latency"))
local FrameOrder = require(Shared:WaitForChild("FrameOrder"))
local Payloads = require(Shared:WaitForChild("Payloads"))
local Validation = require(Shared:WaitForChild("Validation"))
local Scenarios = require(Shared:WaitForChild("Scenarios"))
local Schedule = require(Shared:WaitForChild("Schedule"))
local Report = require(Shared:WaitForChild("Report"))
local ControlModule = require(Shared:WaitForChild("Control"))
local Registry = require(Bench:WaitForChild("Adapters"))
local Security = require(Shared:WaitForChild("Security"))
local Stall = require(Shared:WaitForChild("Stall"))
local Impairment = require(Shared:WaitForChild("Impairment"))
local StateSync = require(Shared:WaitForChild("StateSync"))
local NativeWatch = require(Shared:WaitForChild("NativeWatch"))
local Lockstep = require(Shared:WaitForChild("Lockstep"))
local CallProbe = require(Shared:WaitForChild("CallProbe"))
local Remeasure = require(Shared:WaitForChild("Remeasure"))
local LabelProbe = require(Shared:WaitForChild("LabelProbe"))

local Control = ControlModule.Get()
local RecvProbe = ControlModule.GetProbe()
local OrderA, OrderB = ControlModule.GetOrder()
local CallRemote = ControlModule.GetCall()
CallRemote.OnServerEvent:Connect(function() end)
local PROFILE = Config.ProfilerLabels

local EchoNow = false

local function log(...)
	local text = "[Bench]"
	for i = 1, select("#", ...) do
		text ..= " " .. tostring((select(i, ...)))
	end
	print(text)
	if EchoNow then
		Capture.Echo(text)
	end
end

-- The place maps the optional bench/build-info.json from bench/tools/fingerprint.py
-- --stamp to Bench.BuildInfo. A SourceHash attribute on Bench also identifies the
-- build.
local function sourceHash(): (string?, string)
	local module = Bench:FindFirstChild("BuildInfo")
	if module and module:IsA("ModuleScript") then
		local ok, info = pcall(require, module)
		if ok and type(info) == "table" and type(info.SourceHash) == "string" then
			return info.SourceHash, "bench/build-info.json (fingerprint.py --stamp); verify it is this build"
		end
	end
	local attribute = Bench:GetAttribute("SourceHash")
	if type(attribute) == "string" then
		return attribute, "build attribute; verify against manifest"
	end
	return nil, "not supplied (python bench/tools/fingerprint.py --stamp, then rebuild)"
end

local SOURCE_HASH, SOURCE_HASH_STATUS = sourceHash()
local RunInfo = {
	RunId = HttpService:GenerateGUID(false),
	SourceHash = SOURCE_HASH,
	SignetMode = Config.SignetMode or "Integrity",
	-- selene: allow(undefined_variable) -- Roblox global; not included in the pinned lint standard
	EngineVersion = version(),
	Rounds = Config.Repeat,
	Studio = RunService:IsStudio(),
	Players = 0, -- set once the clients are in
	TickOrder = nil :: string?, -- tick position once clients join
	Network = nil :: string?,
	Impairment = nil :: any,
	PingMs = nil :: number?,
	Native = { Watch = "LogService", Failures = {} :: { any } },
	-- After a recovery every subsequent record lists the stalls so far.
	Stalls = nil :: { any }?,
	Loading = nil :: string?,
	Resumes = if type(Config.Resumes) == "table" then Config.Resumes else nil,
	ColdCompile = Bench:GetAttribute("ColdCompile"),
}
Report.RunId = RunInfo.RunId

local Native = {
	Load = {} :: { string },
	Entries = {} :: { [string]: any },
	Reporters = {} :: { [string]: { [Player]: boolean } },
	Log = {} :: { any },
}

function Native.Note(f: any, realm: string, player: Player?)
	if type(f) ~= "table" or type(f.Lib) ~= "string" or type(f.Path) ~= "string" or type(f.Reason) ~= "string" then
		return
	end
	local path = string.sub(f.Path, 1, NativeWatch.PATH_CHARS)
	local reason = string.sub(f.Reason, 1, NativeWatch.REASON_CHARS)
	local key = `{realm}|{f.Lib}|{path}|{reason}`
	local entry = Native.Entries[key]
	if entry then
		local reporters = Native.Reporters[key]
		if player and reporters and not reporters[player] then
			reporters[player] = true
			entry.Clients = (entry.Clients or 0) + 1
		end
		return
	end
	entry = {
		Lib = string.sub(f.Lib, 1, 60),
		Source = if type(f.Source) == "string" then string.sub(f.Source, 1, 80) else nil,
		Path = path,
		Reason = reason,
		MemoryFull = NativeWatch.IsMemoryFull(reason),
		Realm = realm,
		During = if type(f.During) == "string" then string.sub(f.During, 1, 60) else nil,
		-- A nil position means the bench had yet to load the library when the failure
		-- arrived.
		Position = table.find(Native.Load, f.Lib),
		Clients = if realm == "Client" then 1 else nil,
	}
	Native.Entries[key] = entry
	Native.Reporters[key] = if player then { [player] = true } else {}
	table.insert(RunInfo.Native.Failures, entry)
	table.insert(Native.Log, entry)
end

-- Record server failures immediately, even during measurement. NativeWatch.Attribute
-- finds the bench entry that owns the script.
NativeWatch.OnFailure = function(f)
	Native.Note(f, "Server", nil)
end
NativeWatch.Start(game:GetService("LogService"), function(name: string): string?
	local adapter = Registry.Find(name)
	return if adapter then adapter.Name else nil
end)

--- Log pending failures at setup, between pairs and at the end to keep Output work
--- outside measurements.
function Native.Flush()
	for _, e in Native.Log do
		local where = if e.Realm == "Client" then `{e.Clients or 1} client(s)` else "the server"
		local why = if e.MemoryFull
			then "native code generation failed: its CPU and send cost are not ranked in this run"
			else "another reason: ranked as measured"
		log(`native code: {e.Lib} runs {e.Path} interpreted on {where} ({e.Reason}); {why}`)
	end
	table.clear(Native.Log)
end

--- Returns the library's failures so far for its Setup record.
function Native.Of(lib: string): { any }?
	local out = {}
	for _, e in RunInfo.Native.Failures do
		if e.Lib == lib then
			table.insert(out, e)
		end
	end
	return if #out > 0 then out else nil
end

local Ready: { [Player]: boolean } = {}
local Participants: { Player } = {}
local SetupReplies: { [string]: { [Player]: any } } = {}
local ResultReplies: { [string]: { [Player]: any } } = {}
local ValidationReady = {}
local ValidationReplies = {}
local ValidationReceivers = nil
-- Pull client Output once at the end of the run.
local ClientLogs: { [Player]: { Parts: { [number]: { string } }, Total: number, Got: number } } = {}
-- Logs.Finish keeps waiting while the number of parts grows.
local ClientLogParts = 0
-- Clients send their window's send times during Collect. Allocate arrival logs once at
-- the largest size the run needs and reuse them across pairs.
local ClientTimes: { [Player]: Latency.Inbox } = {}
local ArrivalLogs: { [Player]: Latency.Log } = {}
-- Hello carries each client's frame order.
local ClientTickOrders: { [string]: string } = {}
-- Hello also carries the client's Stats probe. The server probe identifies readable
-- counters and whether HeartbeatTime covers the tick.
local ClientProbes: { [string]: any } = {}
local StatSources: { Measure.StatSource } = {}
local Covers: Measure.Covers = {}
-- The server needs its own span coverage for CPU summaries and tracks outstanding
-- client pings until the SpanProbe records arrive.
local SpanCovers: Measure.SpanCovers = {}
local ClientSpanProbes: { [Player]: any } = {}
local ClientOrders: { [Player]: any } = {}
local ClientCalls: { [Player]: any } = {}
local ClientLabels: { [Player]: any } = {}
local SpanPingers: { [Player]: () -> () } = {}
-- QuietCollect returns a span CPU summary and Quiet window per client and pair.
local SpanReplies: { [string]: { [Player]: any } } = {}
-- Each client reports when its traffic settles before Baseline and Quiet.
local SettleReplies: { [string]: { [Player]: any } } = {}
local QuietSettleReplies: { [string]: { [Player]: any } } = {}
-- Each attempt gets its own reply key. A late reply cannot satisfy a later attempt,
-- even if the same library runs twice.
local Replies = {
	Serial = 0,
	Late = 0,
	InWindow = 0,
	Own = 0,
	Current = "",
	Windows = { Baseline = true, Measure = true, Drain = true, Quiet = true },
}
local Step, BeginStep = Measure.NewStep()

local function stopPinger(player: Player)
	local stop = SpanPingers[player]
	if stop then
		SpanPingers[player] = nil
		stop()
	end
end

Control.OnServerEvent:Connect(function(player: Player, op: string, msg: any)
	if op == "SpanPing" then
		Measure.SpanRemoteBurn()
		return
	end
	if type(op) ~= "string" then
		return
	end
	if
		(op == "SetupDone" or op == "Result" or op == "SpanResult")
		and type(msg) == "table"
		and type(msg.Native) == "table"
	then
		for _, f in msg.Native do
			Native.Note(f, "Client", player)
		end
	end
	if op == "SpanPingMe" and type(msg) == "table" then
		stopPinger(player)
		if msg.On == true and msg.Probe == true then
			SpanPingers[player] = Measure.StartPinger(function()
				if player.Parent == Players then
					RecvProbe:FireClient(player)
				end
			end, Measure.SPAN_PING_RATE, Measure.RECV_BURSTS)
		elseif msg.On == true then
			SpanPingers[player] = Measure.StartPinger(function()
				if player.Parent == Players then
					Control:FireClient(player, "SpanPing")
				end
			end, Measure.SPAN_PING_RATE)
		end
	elseif op == "SpanProbe" and type(msg) == "table" then
		ClientSpanProbes[player] = msg
	elseif op == "OrderProbe" and type(msg) == "table" then
		ClientOrders[player] = msg
	elseif op == "CallProbe" and type(msg) == "table" then
		ClientCalls[player] = msg
	elseif op == "LabelProbe" and type(msg) == "table" then
		ClientLabels[player] = msg
	elseif op == "SpanResult" and type(msg) == "table" and type(msg.Key) == "string" then
		Replies.Put(SpanReplies, msg.Key, player, msg)
	elseif (op == "SettleDone" or op == "QuietSettleDone") and type(msg) == "table" and type(msg.Id) == "number" then
		-- The serial keeps reply size independent of the entry name.
		local key = if msg.Id == Replies.Id(Replies.Current) then Replies.Current else "stale"
		Replies.Put(if op == "SettleDone" then SettleReplies else QuietSettleReplies, key, player, true)
	elseif op == "Hello" then
		Ready[player] = true
		if type(msg) == "table" and type(msg.TickOrder) == "string" then
			ClientTickOrders[player.Name] = msg.TickOrder
		end
		if type(msg) == "table" and type(msg.StatsProbe) == "table" then
			ClientProbes[player.Name] = msg.StatsProbe
		end
	elseif op == "SetupDone" and type(msg) == "table" and type(msg.Lib) == "string" then
		SetupReplies[msg.Lib] = SetupReplies[msg.Lib] or {}
		SetupReplies[msg.Lib][player] = msg
	elseif op == "Result" and type(msg) == "table" and type(msg.Key) == "string" then
		Replies.Put(ResultReplies, msg.Key, player, msg)
	elseif op == "ValidationReady" and type(msg) == "table" and type(msg.Key) == "string" then
		Replies.Put(ValidationReady, msg.Key, player, msg)
	elseif op == "ValidationResult" and type(msg) == "table" and type(msg.Key) == "string" then
		Replies.Put(ValidationReplies, msg.Key, player, msg)
	elseif op == "LatencyTimes" then
		Latency.Put(ClientTimes[player], msg)
	elseif op == "AttackDone" then
		Security.OnReply(player, msg)
	elseif op == "Log" and type(msg) == "table" and type(msg.Seq) == "number" and type(msg.Total) == "number" then
		local entry = ClientLogs[player]
		if entry == nil then
			entry = { Parts = {}, Total = msg.Total, Got = 0 }
			ClientLogs[player] = entry
		end
		entry.Total = msg.Total
		if msg.Seq >= 1 and msg.Seq <= msg.Total and entry.Parts[msg.Seq] == nil and type(msg.Lines) == "table" then
			local part = {}
			for _, line in msg.Lines do
				if type(line) == "string" then
					table.insert(part, line)
				end
			end
			entry.Parts[msg.Seq] = part
			entry.Got += 1
			ClientLogParts += 1
		end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	Ready[player] = nil
	ClientTimes[player] = nil
	ArrivalLogs[player] = nil
	stopPinger(player)
	ClientSpanProbes[player] = nil
	ClientOrders[player] = nil
	ClientCalls[player] = nil
	ClientLabels[player] = nil
	ClientLogs[player] = nil
	for _, byKey in
		{
			SetupReplies,
			ResultReplies,
			ValidationReady,
			ValidationReplies,
			SpanReplies,
			SettleReplies,
			QuietSettleReplies,
		} :: { any }
	do
		for _, replies in byKey do
			replies[player] = nil
		end
	end
	if ValidationReceivers then
		ValidationReceivers[player] = nil
	end
	local i = table.find(Participants, player)
	if i then
		table.remove(Participants, i)
	end
end)

local function broadcast(op: string, msg: any?)
	local payload = msg or {}
	payload.RunId = RunInfo.RunId
	for _, p in Participants do
		if p.Parent == Players then
			Control:FireClient(p, op, payload)
		end
	end
end

local function status(text: string)
	log(text)
	Control:FireAllClients("Status", { Text = text })
end

-- Waits until every participant has an entry in `replies` (or the timeout passes).
local function waitAll(replies: () -> { [Player]: any }?, timeout: number): boolean
	local elapsed = 0
	while elapsed < timeout do
		local got = replies()
		local all = true
		for _, p in Participants do
			if p.Parent == Players and not (got and got[p]) then
				all = false
				break
			end
		end
		if all then
			return true
		end
		elapsed += task.wait(0.1)
	end
	return false
end

-- Convert GetNetworkPing round trips from seconds to milliseconds. Return the median
-- and maximum for remaining participants or nil when none remain.
local function readPings(): (number?, number?)
	local values = {}
	for _, p in Participants do
		if p.Parent == Players then
			local ok, ping = pcall(function()
				return p:GetNetworkPing()
			end)
			if ok and type(ping) == "number" and ping == ping and ping < math.huge then
				table.insert(values, ping * 1000)
			end
		end
	end
	local largest = nil
	for _, v in values do
		largest = math.max(largest or v, v)
	end
	return Impairment.Median(values), largest
end

local function networkNow(): Impairment.Label
	local applied = Impairment.Read(Bench:GetAttribute(Impairment.ATTRIBUTE), function(text: string): any
		return HttpService:JSONDecode(text)
	end)
	return Impairment.Label(applied, Config.Impairment, RunService:IsStudio(), RunInfo.PingMs)
end

local Logs = { Sent = 0, Busy = false, Delivered = 0, Segments = 0, EndedEarly = nil :: string? }

--- Deliver logs only between pairs or at the end so no measured window includes them.
function Logs.Deliver(earlyEnd: boolean?)
	if not Config.Capture then
		return
	end
	local ok, err = pcall(function()
		local new = Capture.Since(Logs.Delivered)
		local parts, packed = Capture.SegmentParts(new)
		Logs.Delivered += #new
		Logs.Segments += 1
		for _, p in Participants do
			if p.Parent == Players then
				for i, part in parts do
					Control:FireClient(p, "LogSegment", {
						RunId = RunInfo.RunId,
						Seq = Logs.Segments,
						Part = i,
						Parts = #parts,
						Lines = #new,
						Packed = packed,
						Data = part,
						EarlyEnd = if earlyEnd then true else nil,
					})
				end
			end
		end
	end)
	if not ok then
		warn(`[Bench] capture: the log so far did not reach the clients ({err})`)
	end
end

function Logs.Flush(final: boolean?)
	while Logs.Busy do
		task.wait()
	end
	Logs.Busy = true
	local new = Capture.Since(Logs.Sent)
	Logs.Sent += #new
	local ok, err = pcall(Capture.SinkPost, "Server", new, final)
	Logs.Busy = false
	if not ok then
		warn(`[Bench] capture: a sink post failed ({err})`)
	end
end

function Logs.Start()
	if not Config.Capture then
		return
	end
	local ok, detail = Capture.SinkStart(Config.CaptureSink, RunInfo.RunId)
	if ok then
		log(`capture: saving every Output line to the sink at {Config.CaptureSink} ({detail})`)
		Logs.Flush()
	else
		log(
			`capture: no sink ({detail}); every Output line is kept, the Log panel shows the log so far at any time `
				.. "and the whole run at the end (to save them as files instead: lune run lune/bench-sink, then Play)"
		)
	end
end

--- Send new lines to clients and any available sink after each Result.
function Logs.AfterPair()
	if not Config.Capture then
		return
	end
	task.wait()
	if Capture.SinkActive() then
		-- Local HTTP stays out of Packet Profiler and the measured windows.
		task.spawn(Logs.Flush)
	end
	Logs.Deliver()
end

function Logs.EndEarly(reason: string)
	Logs.EndedEarly = reason
	Report.Emit({ Type = "EndedEarly", Reason = reason })
	for _, p in Participants do
		if p.Parent == Players then
			Control:FireClient(p, "RunEnded", { RunId = RunInfo.RunId, Early = true, Reason = reason })
		end
	end
	Logs.Deliver()
	task.wait()
	Logs.Deliver(true)
end

function Logs.Finish()
	if not Config.Capture then
		return
	end
	task.wait()
	Logs.Deliver()
	status("Collecting every client's Output for the Log panel...")
	broadcast("LogPull", {})
	-- A large log can take arbitrarily long. Give up only after Capture.LOG_IDLE
	-- seconds without another part from the client.
	local function received(): (boolean, number)
		for _, p in Participants do
			local entry = ClientLogs[p]
			if p.Parent == Players and (entry == nil or entry.Got < entry.Total) then
				return false, ClientLogParts
			end
		end
		return true, ClientLogParts
	end
	Capture.AwaitParts(received, Capture.LOG_IDLE, nil, function(got: number)
		status(`Collecting every client's Output for the Log panel ({got} parts so far)...`)
	end)
	local sections = {}
	local server = Capture.Since(0)
	table.insert(sections, `==== Server ({#server} lines) ====`)
	table.insert(sections, table.concat(server, "\n"))
	for _, player in Participants do
		local entry = ClientLogs[player]
		local lines = {}
		if entry then
			for i = 1, entry.Total do
				local part = entry.Parts[i] or { `==== part {i} of {entry.Total} missing ====` }
				table.move(part, 1, #part, #lines + 1, lines)
			end
		end
		local source = `Client {player.Name}`
		if entry == nil or entry.Got < entry.Total then
			table.insert(
				lines,
				`==== this client's log is incomplete (no part of it came for {Capture.LOG_IDLE} s) ====`
			)
		end
		Capture.SinkPost(source, lines)
		table.insert(sections, `==== {source} ({#lines} lines) ====`)
		table.insert(sections, table.concat(lines, "\n"))
	end
	Logs.Flush(true)
	local text = table.concat(sections, "\n") .. "\n"
	-- Joining and compressing a long log needs a fresh script timeout.
	task.wait()
	local pack = Capture.Pack(text, RunInfo.RunId)
	local dir = Capture.SinkDir()
	local info = `{#text // 1024} KB of Output from the server and {#Participants} client(s)`
		.. (if Capture.SinkActive() and dir
			then `; also saved to {dir}/all.txt.`
			else "; not saved as a file (no sink).")
		.. (if Capture.Dropped() > 0 then ` {Capture.Dropped()} server lines past the cap were dropped.` else "")
		.. (if Logs.EndedEarly then ` The run ended early: {Logs.EndedEarly}.` else "")
	local body = pack or text
	local parts = {}
	for i = 1, #body, Capture.CHUNK_CHARS do
		table.insert(parts, string.sub(body, i, i + Capture.CHUNK_CHARS - 1))
	end
	for _, player in Participants do
		task.spawn(function()
			for i, part in parts do
				if player.Parent ~= Players then
					return
				end
				Control:FireClient(
					player,
					"LogText",
					{ Seq = i, Total = #parts, Part = part, Packed = pack ~= nil, Info = info }
				)
				task.wait()
			end
		end)
	end
	local pages = if pack then `, packed into {#Capture.PackPages(pack)} copy page(s)` else ""
	log(`capture: {info} The Log panel on each client has the whole run{pages}.`)
end

-- A missing child or unfinished handshake can block setup forever. Run the call on a
-- separate thread and stop waiting after timeout seconds.
local function callWithTimeout(timeout: number, fn: (...any) -> any, ...: any): (boolean, any, number?)
	local args = table.pack(...)
	local finished, ok, result, ms = false, false, nil, nil
	task.spawn(function()
		local t0 = os.clock()
		ok, result = xpcall(fn, debug.traceback, table.unpack(args, 1, args.n))
		ms = (os.clock() - t0) * 1000
		finished = true
	end)
	local elapsed = 0
	while not finished and elapsed < timeout do
		elapsed += task.wait()
	end
	if not finished then
		return false, `timed out after {timeout} s (the library's setup yielded and never returned)`, nil
	end
	return ok, result, ms
end

local TagLib: string? = nil
local Created: { [string]: { string } } = {}

local function isRemote(inst: Instance): boolean
	return inst:IsA("RemoteEvent") or inst:IsA("UnreliableRemoteEvent") or inst:IsA("RemoteFunction")
end

-- Count remotes tagged BenchLib during setup, including prebuilt ones tagged by the
-- adapter.
local function remotesOf(lib: string): number?
	local ok, n = pcall(function()
		local count = 0
		for _, inst in game:GetDescendants() do
			if isRemote(inst) and inst:GetAttribute("BenchLib") == lib then
				count += 1
			end
		end
		return count
	end)
	return if ok then n else nil
end

game.DescendantAdded:Connect(function(inst)
	local lib = TagLib
	if lib and isRemote(inst) then
		if inst:GetAttribute("BenchLib") == nil then
			pcall(function()
				inst:SetAttribute("BenchLib", lib)
			end)
		end
		Created[lib] = Created[lib] or {}
		table.insert(Created[lib], inst:GetFullName())
	end
end)

type Counters = {
	Lib: string?,
	ScenarioId: string?,
	Probe: string?,
	Phase: string,
	Epoch: number,
	WarmEpoch: number,
	Counting: boolean,
	Sent: number,
	SendErrors: number,
	LastSendError: string?,
	SendCpu: Measure.Cpu,
	FlushCpu: Measure.Cpu,
	SendNested: number,
	FlushNetCpu: Measure.Cpu,
	HandlerCpu: Measure.Cpu,
	-- The CPU summary splits handler time by the part of the frame where it ran.
	HandlerIn: Measure.HandlerIn,
	TickCpu: Measure.Cpu,
	WindowFlushCpu: Measure.Cpu,
	Drift: Measure.Drift?,
	RecvSmall: number,
	RecvMixed: number,
	RecvUpload: number,
	RecvHit: number,
	RecvMany: number,
	RecvByPlayer: { [Player]: number },
	Late: number,
	Other: number,
	Corrupt: number,
	EchoCalls: number,
	-- The measured window records server sends and each client's arrivals separately.
	SendTimes: Latency.Log?,
	Arrivals: { [Player]: Latency.Log },
	SendLabel: string,
	RecvLabel: string,
	FrameLabel: string,
}

local Active: Counters = {
	Lib = nil,
	ScenarioId = nil,
	Probe = nil,
	Phase = "Idle",
	Epoch = -1,
	WarmEpoch = -1,
	Counting = false,
	Sent = 0,
	SendErrors = 0,
	LastSendError = nil,
	SendCpu = Measure.NewCpu(),
	FlushCpu = Measure.NewCpu(),
	SendNested = 0,
	FlushNetCpu = Measure.NewCpu(),
	HandlerCpu = Measure.NewCpu(),
	HandlerIn = Measure.NewHandlerIn(),
	TickCpu = Measure.NewCpu(),
	WindowFlushCpu = Measure.NewCpu(),
	Drift = nil,
	RecvSmall = 0,
	RecvMixed = 0,
	RecvUpload = 0,
	RecvHit = 0,
	RecvMany = 0,
	RecvByPlayer = {},
	Late = 0,
	Other = 0,
	Corrupt = 0,
	EchoCalls = 0,
	SendTimes = nil,
	Arrivals = ArrivalLogs,
	SendLabel = "Bench/Send",
	RecvLabel = "Bench/Recv",
	FrameLabel = "Bench/Idle",
}

local function resetCounters()
	Active.Sent = 0
	Active.SendErrors = 0
	Active.LastSendError = nil
	Active.SendCpu = Measure.NewCpu()
	Active.FlushCpu = Measure.NewCpu()
	Active.SendNested = 0
	Active.FlushNetCpu = Measure.NewCpu()
	Active.HandlerCpu = Measure.NewCpu()
	Active.HandlerIn = Measure.NewHandlerIn()
	Active.RecvSmall = 0
	Active.RecvMixed = 0
	Active.RecvUpload = 0
	Active.RecvHit = 0
	Active.RecvMany = 0
	Active.RecvByPlayer = {}
	Active.Late = 0
	Active.Other = 0
	Active.Corrupt = 0
	Active.EchoCalls = 0
end

local EpochCounter = 0
local function nextEpoch(): number
	EpochCounter = EpochCounter % 250 + 1
	return EpochCounter
end

-- Server setup ----------------------------------------------------------------

type LibState = {
	Adapter: any,
	Api: any?,
	Caps: { [string]: boolean },
	ClientCaps: { [string]: boolean },
	Error: string?,
	ClientErrors: { [string]: string },
	OkPlayers: { [Player]: boolean },
	Ok: boolean,
	-- All three wall times cover the whole adapter setup, including first require and
	-- definitions across scenarios.
	SetupMs: number?,
	SetupHeapKB: number?,
	ClientReadyMs: number?,
	ServerReadyMs: number?,
	Kernel: string?,
	Loaded: string?,
	LoadedAtTurn: string?,
}

local LibStates: { [string]: LibState } = {}
local ClockWindows: { [string]: number } = {}
local BallastNames: { [string]: boolean } = {}
local AtTurnWhy: { [string]: string } = {}

local function makeContext(adapter): any
	local folder = Bench:FindFirstChild("Remotes_" .. adapter.Name)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Remotes_" .. adapter.Name
		folder.Parent = Bench
	end
	return {
		Lib = adapter.Name,
		Bench = Bench,
		Vendor = Bench:WaitForChild("Vendor"),
		Generated = Bench:WaitForChild("Generated"),
		Folder = folder,
		Relax = Config.RelaxLimits,
		Config = Config,
		IsServer = true,
		Measuring = function(): boolean
			return Active.Phase == "Measure" and Active.Lib == adapter.Name
		end,
		Scenario = function(): string?
			return if Active.Lib == adapter.Name then Active.ScenarioId else Active.Probe
		end,
	}
end

-- Stop the handler timer before logging arrivals so latency tracking adds nothing to
-- HandlerCpu.
local function logArrival(player: Player, now: number)
	local arrivals = Active.Arrivals[player]
	if arrivals then
		Latency.Add(arrivals, now)
	end
end

-- Every listener returns handler time in seconds. A security sink or payload check that
-- consumes a delivery before the game sees it returns nil.
local function listener(name: string, body: (...any) -> number?): (...any) -> ()
	return function(...)
		local entry = os.clock()
		if Active.Lib ~= name then
			return
		end
		local handler = body(...)
		Measure.AddListener(Active.HandlerCpu, Active.HandlerIn, Step, handler, os.clock() - entry)
	end
end

local function hookServer(name: string, api: any)
	if api.OnSmall then
		api.OnSmall(listener(name, function(player: Player, code: number, _value: number): number?
			-- An active attack takes every delivery.
			local sink = Security.Sink
			if sink and sink("Small", player, code, _value) then
				return nil
			end
			if ValidationReceivers and Validation.Record(ValidationReceivers[player], "Small", _value, code) then
				return nil
			end
			local now, before = Latency.Now(), Active.RecvSmall
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			if Active.Counting and code == Active.Epoch then
				Active.RecvSmall += 1
				Active.RecvByPlayer[player] = (Active.RecvByPlayer[player] or 0) + 1
			elseif code == Active.WarmEpoch then
				Active.Late += 1
			else
				Active.Other += 1
			end
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.RecvSmall ~= before then
				logArrival(player, now)
			end
			return spent
		end))
	end
	if api.OnMixed then
		api.OnMixed(listener(name, function(player: Player, value: any): number?
			local sink = Security.Sink
			if sink and sink("Mixed", player, value) then
				return nil
			end
			if ValidationReceivers and Validation.Record(ValidationReceivers[player], "Mixed", value) then
				return nil
			end
			local now, before = Latency.Now(), Active.RecvMixed
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			if type(value) ~= "table" or type(value.name) ~= "string" then
				Active.Corrupt += 1
			elseif Active.Counting and value.level == Active.Epoch then
				Active.RecvMixed += 1
				Active.RecvByPlayer[player] = (Active.RecvByPlayer[player] or 0) + 1
			elseif value.level == Active.WarmEpoch then
				Active.Late += 1
			else
				Active.Other += 1
			end
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.RecvMixed ~= before then
				logArrival(player, now)
			end
			return spent
		end))
	end
	if api.HandleEcho then
		api.HandleEcho(function(_player: Player, n: number): number
			if Active.Lib == name then
				Active.EchoCalls += 1
			end
			return n
		end)
	end
	local function receive(player: Player, field: string, epoch: any, ok: boolean)
		if not ok then
			Active.Corrupt += 1
		elseif Active.Counting and epoch == Active.Epoch then
			Active[field] += 1
			Active.RecvByPlayer[player] = (Active.RecvByPlayer[player] or 0) + 1
		elseif epoch == Active.WarmEpoch then
			Active.Late += 1
		else
			Active.Other += 1
		end
	end
	if api.OnUpload then
		local items = Config.UploadItems
		api.OnUpload(listener(name, function(player: Player, value: any): number?
			local sink = Security.Sink
			if sink and sink("Upload", player, value) then
				return nil
			end
			if ValidationReceivers and Validation.Record(ValidationReceivers[player], "Upload", value) then
				return nil
			end
			local now, before = Latency.Now(), Active.RecvUpload
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			local ok = type(value) == "table" and type(value.items) == "table" and #value.items == items
			receive(player, "RecvUpload", if ok then value.rev else nil, ok)
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.RecvUpload ~= before then
				logArrival(player, now)
			end
			return spent
		end))
	end
	if api.OnHit then
		api.OnHit(listener(name, function(player: Player, target: any, pos: any, normal: any, weapon: any): number?
			local sink = Security.Sink
			if sink and sink("Hit", player, { target = target, pos = pos, normal = normal, weapon = weapon }) then
				return nil
			end
			if ValidationReceivers then
				local hit = { target = target, pos = pos, normal = normal, weapon = weapon }
				if Validation.Record(ValidationReceivers[player], "Hit", hit) then
					return nil
				end
			end
			local now, before = Latency.Now(), Active.RecvHit
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			receive(player, "RecvHit", weapon, typeof(target) == "Instance")
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.RecvHit ~= before then
				logArrival(player, now)
			end
			return spent
		end))
	end
	if api.OnMany then
		local events = Config.ManyEvents
		api.OnMany(listener(name, function(player: Player, index: any, a: any, b: any): number?
			local sink = Security.Sink
			if sink and sink("Many", player, a, b) then
				return nil
			end
			if ValidationReceivers then
				local entry = { index = index, a = a, b = b }
				if Validation.Record(ValidationReceivers[player], "Many", entry) then
					return nil
				end
			end
			local now, before = Latency.Now(), Active.RecvMany
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			local ok = type(index) == "number" and index >= 1 and index <= events and index % 1 == 0
			receive(player, "RecvMany", a, ok)
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.RecvMany ~= before then
				logArrival(player, now)
			end
			return spent
		end))
	end
end

local function capsOf(api: any): { [string]: boolean }
	local caps = {}
	if type(api) == "table" then
		for k, v in api do
			if type(v) == "function" then
				caps[k] = true
			end
		end
	end
	return caps
end

-- Try each late joiner once and record the outcome in Rejoin.
local AdmitTried: { [Player]: boolean } = {}
Players.PlayerRemoving:Connect(function(player)
	AdmitTried[player] = nil
	Active.RecvByPlayer[player] = nil
	for _, st in LibStates do
		st.OkPlayers[player] = nil
	end
end)

-- After the drain no delivery can count. Release departed players from the window's
-- counts.
local function forgetDeparted()
	for player in Active.RecvByPlayer do
		if typeof(player) ~= "Instance" or player.Parent ~= Players then
			Active.RecvByPlayer[player] = nil
		end
	end
end

local function admitRejoins(st: LibState)
	if not Config.AdmitRejoins or not st.Api then
		return
	end
	for _, p in Players:GetPlayers() do
		if table.find(Participants, p) or AdmitTried[p] then
			continue
		end
		AdmitTried[p] = true
		local lib = st.Adapter.Name
		local replies = SetupReplies[lib] or {}
		SetupReplies[lib] = replies
		local waited = 0
		while not Ready[p] and p.Parent == Players and waited < Config.SetupTimeout do
			waited += task.wait(0.1)
		end
		if Ready[p] and p.Parent == Players then
			Control:FireClient(p, "Setup", { Lib = lib, RunId = RunInfo.RunId })
			while replies[p] == nil and p.Parent == Players and waited < Config.SetupTimeout do
				waited += task.wait(0.1)
			end
		end
		local r = replies[p]
		local ok = r ~= nil and r.Ok == true and p.Parent == Players
		if ok then
			table.insert(Participants, p)
			st.OkPlayers[p] = true
		end
		log(`{lib}: late joiner {if ok then "takes part from the next pair" else "not admitted"}`)
		Report.Emit({
			Type = "Rejoin",
			Lib = lib,
			Ok = ok,
			Error = if ok then nil elseif r then tostring(r.Error) else "no setup reply",
		})
	end
end

-- Adapters without a Kernel hook report "n/a". The kernel never affects rank.
local function kernelOf(adapter, ctx): string
	local read = adapter.Kernel
	if type(read) ~= "function" then
		return "n/a"
	end
	local ok, value = pcall(read, ctx)
	return if ok and type(value) == "string" then value else `? ({if ok then typeof(value) else tostring(value)})`
end

local function setupLibrary(adapter, first: boolean?, why: string?): LibState
	local existing = LibStates[adapter.Name]
	if existing then
		return existing
	end
	local st: LibState = {
		Adapter = adapter,
		Api = nil,
		Caps = {},
		ClientCaps = {},
		Error = nil,
		ClientErrors = {},
		OkPlayers = {},
		Ok = false,
		Loaded = if first then "first" elseif Config.LoadAll then "turn" else nil,
		LoadedAtTurn = why,
	}
	LibStates[adapter.Name] = st
	status(`Setting up {adapter.Name} {adapter.Version}`)

	TagLib = adapter.Name
	table.insert(Native.Load, adapter.Name)
	local before = #(Created[adapter.Name] or {})
	local heapBefore = gcinfo()
	local ctx = makeContext(adapter)
	local function setUp(): boolean
		local ok, res, setupMs = callWithTimeout(Config.SetupTimeout, adapter.Server, ctx)
		st.SetupMs = setupMs
		local heapGrowth = gcinfo() - heapBefore
		st.SetupHeapKB = if heapGrowth >= 0 then heapGrowth else nil
		if not ok or type(res) ~= "table" then
			st.Error = tostring(res)
			Report.Emit({
				Type = "SetupFailed",
				Lib = adapter.Name,
				Version = adapter.Version,
				Side = "Server",
				Error = st.Error,
			})
			warn(`[Bench] {adapter.Name} server setup failed: {st.Error}`)
			return false
		end
		st.Api = res
		st.Caps = capsOf(res)
		local okHook, hookErr = pcall(hookServer, adapter.Name, res)
		if not okHook then
			st.Error = "hook: " .. tostring(hookErr)
			Report.Emit({ Type = "SetupFailed", Lib = adapter.Name, Side = "Server", Error = st.Error })
			return false
		end
		-- Wait for server setup before clients start, including adapters that finish
		-- startup asynchronously.
		local serverReady = adapter.ServerReady
		if type(serverReady) == "function" then
			local okReady, readyErr, readyMs = callWithTimeout(Config.SetupTimeout, serverReady, ctx)
			st.ServerReadyMs = readyMs
			if setupMs and readyMs then
				setupMs += readyMs
				st.SetupMs = setupMs
			end
			if not okReady then
				st.Error = "server ready: " .. tostring(readyErr)
				Report.Emit({
					Type = "SetupFailed",
					Lib = adapter.Name,
					Version = adapter.Version,
					Side = "Server",
					Error = st.Error,
				})
				warn(`[Bench] {adapter.Name} server setup failed: {st.Error}`)
				return false
			end
		end
		local createdAtSetup = #(Created[adapter.Name] or {}) - before

		SetupReplies[adapter.Name] = {}
		broadcast("Setup", { Lib = adapter.Name, First = if first then true else nil })
		waitAll(function()
			return SetupReplies[adapter.Name]
		end, Config.SetupTimeout)
		local clientOk = 0
		local clientCaps: { [string]: boolean }? = nil
		for _, p in Participants do
			local r = SetupReplies[adapter.Name][p]
			if r and r.Ok then
				clientOk += 1
				st.OkPlayers[p] = true
				if type(r.SetupMs) == "number" then
					st.ClientReadyMs = math.max(st.ClientReadyMs or 0, r.SetupMs)
				end
				if not clientCaps then
					clientCaps = {}
					for k, v in (r.Caps or {}) do
						(clientCaps :: any)[k] = v == true
					end
				end
			else
				st.ClientErrors[p.Name] = if r then tostring(r.Error) else "setup timed out"
			end
		end
		st.ClientCaps = clientCaps or {}
		st.Ok = clientOk > 0
		st.Kernel = kernelOf(adapter, ctx)
		Native.Flush()
		Report.Emit({
			Type = "Setup",
			Lib = adapter.Name,
			Version = adapter.Version,
			Kind = adapter.Kind,
			-- Calibration and stall checks appear in captures without a rank.
			Calibration = if adapter.Calibration then true else nil,
			StallTest = if adapter.StallTest then true else nil,
			Notes = adapter.Notes, -- encoding and validation choices
			ServerSetupMs = if setupMs then Measure.Round(setupMs, 2) else nil,
			ServerReadyMs = if st.ServerReadyMs then Measure.Round(st.ServerReadyMs, 2) else nil,
			Kernel = st.Kernel,
			ServerSetupHeapKB = st.SetupHeapKB,
			ClientReadyMs = if st.ClientReadyMs then Measure.Round(st.ClientReadyMs, 2) else nil,
			RemotesAtSetup = createdAtSetup,
			Remotes = Created[adapter.Name],
			ClientsOk = clientOk,
			ClientErrors = st.ClientErrors,
			ServerCaps = st.Caps,
			ClientCaps = st.ClientCaps,
			LoadOrder = table.find(Native.Load, adapter.Name),
			Native = Native.Of(adapter.Name),
			Loaded = st.Loaded,
			LoadedAtTurn = st.LoadedAtTurn,
			Ballast = if BallastNames[adapter.Name] then true else nil,
		})
		if not st.Ok then
			st.Error = "no client finished setup"
			warn(`[Bench] {adapter.Name}: no client finished setup`)
			for name, err in st.ClientErrors do
				warn(`[Bench]   {name}: {err}`)
			end
		end
		return true
	end
	-- Wait for the library's turn marker before settling.
	local settle = if first then Measure.BracketAround(adapter.Name, setUp) else setUp()
	if settle then
		task.wait(Config.SetupSettle)
	end
	return st
end

-- Sends and manual flushes ----------------------------------------------------

type SendPlan = {
	Fn: (...any) -> (),
	Kind: string,
	Interval: number, -- seconds per step, zero for every frame
	PerFrame: number,
	-- A nil schedule sends once per frame.
	Schedule: Schedule.Schedule?,
	Moving: boolean,
	World: Payloads.EntityWorld?,
	Static: any?,
	Rng: Random,
	Epoch: number,
	Measuring: boolean,
	Pool: { Instance }?,
	Shift: number,
	-- The S11 rate covers all events together. Cycle through them even when several
	-- fall in one frame.
	Spread: boolean,
	Index: number,
	State: StateSync.Server?,
	Join: ((Player, any) -> ())?,
	Leave: ((Player) -> ())?,
	Players: { Player }?,
}

local Plan: SendPlan? = nil
local ActiveApi: any = nil
Players.PlayerRemoving:Connect(function(player)
	local players = if Plan then Plan.Players else nil
	local i = if players then table.find(players, player) else nil
	if players and i then
		table.remove(players, i)
	end
end)

-- Payload generation is identical for every library, so start timing after it.
local function sendTimed(plan: SendPlan, fn: (...any) -> (), ...: any)
	local sentAt = if plan.Measuring then Latency.Now() else 0
	Step.Timing, Step.Nested = true, 0
	local t0 = os.clock()
	if PROFILE then
		debug.profilebegin(Active.SendLabel)
	end
	local ok, err = pcall(fn, ...)
	if PROFILE then
		debug.profileend()
	end
	local spent = os.clock() - t0
	Step.Timing = false
	if plan.Measuring then
		Active.Sent += 1
		Measure.AddCpu(Active.SendCpu, spent)
		Active.SendNested += Step.Nested
		local times = Active.SendTimes
		if times then
			Latency.Add(times, sentAt)
		end
	end
	if not ok then
		Active.SendErrors += 1
		Active.LastSendError = tostring(err)
	end
end

local FrameClock = Schedule.NewFrameClock()

local LockstepFrame: ((dt: number, frameDt: number) -> ())? = nil

local function tick(dt: number)
	local frameDt = Schedule.Take(FrameClock)
	local lockstep = LockstepFrame
	if lockstep then
		lockstep(dt, frameDt)
		return
	end
	local api = ActiveApi
	if not api then
		return
	end
	BeginStep("Tick")
	local tickStart = os.clock()
	if PROFILE then
		debug.profilebegin(Active.FrameLabel)
	end
	local plan = Plan
	local slots = if plan == nil then 0 elseif plan.Schedule then Schedule.Due(plan.Schedule, dt, frameDt) else 1
	local state = if plan then plan.State else nil
	if plan and state then
		-- Apply StateKeyed membership before sending. The first send joins everyone. A
		-- rejoin sends the control message and calls LeaveRecords in one frame, then
		-- JoinRecords in the next.
		local step = StateSync.Membership(state, os.clock())
		if step == "leave" then
			broadcast("StateRejoin", { T = state.JoinT })
			local leave = plan.Leave
			if leave then
				for _, player in plan.Players or {} do
					if player.Parent == Players then
						sendTimed(plan, leave, player)
					end
				end
			end
		elseif step == "join" or step == "rejoin" then
			local all = StateSync.Snapshot(state)
			for _, player in plan.Players or {} do
				if player.Parent == Players then
					sendTimed(plan, plan.Join :: any, player, all)
				end
			end
		end
		for _ = 1, slots do
			local a, b = StateSync.Next(state, if plan.Interval > 0 then plan.Interval else dt)
			sendTimed(plan, plan.Fn, a, b)
		end
	elseif plan and plan.Spread then
		local events = Config.ManyEvents
		for _ = 1, slots do
			local index = plan.Index
			plan.Index = index % events + 1
			sendTimed(plan, plan.Fn, index, plan.Epoch, Payloads.ManyValue(plan.Rng))
		end
	elseif plan then
		for _ = 1, slots do
			if PROFILE then
				debug.profilebegin("Bench/Generate")
			end
			local payload
			if plan.Kind == "Entities" then
				if plan.Moving then
					Payloads.Step(plan.World :: any, if plan.Interval > 0 then plan.Interval else dt)
					payload = Payloads.Entities(plan.World :: any, plan.Epoch)
				else
					payload = plan.Static
				end
			elseif plan.Kind == "Bools" then
				payload = Payloads.Bools(plan.Rng, Config.BoolCount, plan.Epoch)
			elseif plan.Kind == "Inventory" then
				payload = Payloads.Inventory(plan.Rng, Config.InventoryItems, plan.Epoch)
			elseif plan.Kind == "Targets" then
				plan.Shift += 1
				payload = Payloads.Targets(plan.Pool :: any, plan.Rng, Config.TargetCount, plan.Epoch, plan.Shift)
			else
				payload = Payloads.Mixed(plan.Rng, plan.Epoch)
			end
			if PROFILE then
				debug.profileend()
			end
			local fn = plan.Fn
			for _ = 1, plan.PerFrame do
				sendTimed(plan, fn, payload)
			end
		end
	end
	local flush = api.Flush
	local flushNet: number? = nil
	if flush then
		Step.Timing, Step.Nested = true, 0
		local t0 = os.clock()
		pcall(flush)
		local spent = os.clock() - t0
		Step.Timing = false
		local net = spent - Step.Nested
		flushNet = net
		if plan and plan.Measuring or Active.Counting then
			Measure.AddCpu(Active.FlushCpu, spent)
			Measure.AddCpu(Active.FlushNetCpu, net)
		end
		-- Baseline flush time supplies the idle cost for the CPU summary.
		Measure.AddCpu(Active.WindowFlushCpu, net)
	end
	if PROFILE then
		debug.profileend()
	end
	local tickSpent = os.clock() - tickStart
	Measure.AddCpu(Active.TickCpu, tickSpent)
	Measure.SpanTick(tickSpent, flushNet)
	if Active.Drift then
		Measure.DriftWork(Active.Drift)
	end
end
local Tick = FrameOrder.Tick(tick, function()
	if ActiveApi then
		BeginStep("Other")
	end
end)
RunService.Heartbeat:Connect(function(dt: number)
	Schedule.Beat(FrameClock, dt)
end)
Measure.StartSpan()

-- Spread sends over the phase duration in seconds. The S12 stream also tracks which
-- clients StateKeyed joins.
local function startSending(
	api: any,
	scen: Scenarios.Scenario,
	epoch: number,
	seed: number,
	measuring: boolean,
	seconds: number,
	state: StateSync.Server?,
	players: { Player }?
)
	local kind = scen.ServerMessage
	if not kind then
		Plan = nil
		return
	end
	local fn = api["Send" .. kind]
	local world = nil
	local static = nil
	if kind == "Entities" then
		world = Payloads.NewWorld(seed, Config.EntityCount)
		if not scen.Moving then
			static = Payloads.Entities(world, epoch)
		end
	end
	local rate = scen.ServerRate or 0
	local interval = if rate == math.huge or rate <= 0 then 0 else 1 / rate
	local schedule = Schedule.New(rate, seconds)
	Plan = {
		Fn = fn,
		Kind = kind,
		Interval = interval,
		PerFrame = scen.ServerPerFrame or 1,
		Schedule = schedule,
		Moving = scen.Moving ~= false,
		World = world,
		Static = static,
		Rng = Random.new(seed),
		Epoch = epoch,
		Measuring = measuring,
		Pool = if kind == "Targets" then Payloads.TargetPool(Config.TargetCount) else nil,
		Shift = 0,
		Spread = scen.Spread == true and schedule ~= nil,
		Index = 1,
		State = state,
		Join = api.JoinRecords,
		Leave = api.LeaveRecords,
		Players = players,
	}
end

local function stopSending()
	Plan = nil
end

local Rows: { [string]: { any } } = {}

local function mean(xs: { number }): number?
	if #xs == 0 then
		return nil
	end
	local s = 0
	for _, x in xs do
		s += x
	end
	return s / #xs
end

local function maxOf(xs: { number }): number?
	if #xs == 0 then
		return nil
	end
	return math.max(table.unpack(xs))
end

-- Even a small positive rate costs something. Rounding it down would rank the library
-- as free.
local NOISE_SDS = 3
local NOISE_MIN_KBPS = 0.5
-- Summary.SettleS records the actual wait before Baseline in seconds.
local SETTLE_MAX = 5

-- Clients can still see falling rates after the server settles. Wait at most SETTLE_MAX
-- + 1 seconds from broadcast. Return the extra seconds spent waiting and whether any
-- reply is missing.
local function waitSettles(byKey: { [string]: { [Player]: any } }, key: string, ownS: number): (number, boolean)
	local t0 = os.clock()
	local all = waitAll(function()
		return byKey[key]
	end, math.max(0, SETTLE_MAX + 1 - ownS))
	return os.clock() - t0, not all
end

local function noiseFloor(sd: number?): number
	return math.max(NOISE_SDS * (sd or 0), NOISE_MIN_KBPS)
end

local function spanColumns(row: { [string]: any }, server: any, clients: { any })
	local function noisyTerms(cpu: any, frame: boolean): string?
		if type(cpu) ~= "table" or type(cpu.Noisy) ~= "string" then
			return nil
		end
		local terms = {}
		for term in string.gmatch(cpu.Noisy, "[^,]+") do
			if (term == "FrameCost") == frame then
				table.insert(terms, term)
			end
		end
		return if #terms > 0 then table.concat(terms, ",") else nil
	end
	local s = server.SpanCpu
	if type(s) == "table" then
		row.SrvSpanCpuMsPerSec = s.MsPerSec
		row.SrvSpanCpuSendMsPerSec = s.SendMsPerSec
		row.SrvSpanCpuFlushMsPerSec = s.FlushMsPerSec
		row.SrvSpanCpuSpanMsPerSec = s.SpanMsPerSec
		row.SrvSpanCpuHandlerMsPerSec = s.HandlerMsPerSec
		row.SrvSpanCpuNoiseMsPerSec = s.NoiseMsPerSec or s.SpanNoiseMsPerSec
		row.SrvSpanCpuMethod = s.Method
		row.SrvSpanCpuBracketMsPerSec = s.BracketMsPerSec
		row.SrvSpanCpuWidened = s.Widened
		row.SrvSpanCpuSpanNoiseMsPerSec = s.SpanNoiseMsPerSec
		row.SrvSpanCpuPartial = s.Partial
		row.SrvSpanCpuNoisy = noisyTerms(s, false)
		row.SrvRecvCpuMsPerSec = s.RecvMsPerSec
		row.SrvRecvCpuNoiseMsPerSec = s.RecvNoiseMsPerSec
		row.SrvRecvCpuPartial = s.RecvPartial
		row.SrvRecvCpuDeliveriesPerSec = s.RecvDeliveriesPerSec
		row.SrvRecvCpuOutside = s.DeliveriesOutside
	end
	local total, send, flush, span, handler, cost, pct = {}, {}, {}, {}, {}, {}, {}
	local capped, measured, floor = 0, 0, nil
	local bracket, bracketed, spanFloor, widened = {}, 0, nil, {}
	local partial, noisy, frameNoisy = nil, {}, {}
	local recv, recvFloor, recvIn, recvPartial, deliveries, outside = {}, nil, 0, nil, {}, 0
	for _, c in clients do
		local cc = c.SpanCpu
		if type(cc) == "table" and type(cc.RecvMsPerSec) == "number" then
			table.insert(recv, cc.RecvMsPerSec)
			recvFloor = math.max(recvFloor or 0, cc.RecvNoiseMsPerSec or 0)
			if cc.RecvComplete == true then
				recvIn += 1
			elseif recvPartial == nil and type(cc.RecvPartial) == "string" then
				recvPartial = cc.RecvPartial
			end
			if type(cc.RecvDeliveriesPerSec) == "number" then
				table.insert(deliveries, cc.RecvDeliveriesPerSec)
			end
			outside += if type(cc.DeliveriesOutside) == "number" then cc.DeliveriesOutside else 0
		end
	end
	local recvAll = #recv > 0 and recvIn == #recv
	for _, c in clients do
		local cc = c.SpanCpu
		if type(cc) ~= "table" then
			continue
		end
		measured += 1
		if type(cc.Partial) == "string" and partial == nil then
			partial = cc.Partial
		end
		table.insert(total, cc.MsPerSec)
		table.insert(send, cc.SendMsPerSec)
		table.insert(flush, cc.FlushMsPerSec)
		table.insert(handler, cc.HandlerMsPerSec)
		if type(cc.SpanMsPerSec) == "number" then
			table.insert(span, cc.SpanMsPerSec)
		end
		local own = cc.NoiseMsPerSec or cc.SpanNoiseMsPerSec
		if type(own) == "number" then
			floor = math.max(floor or 0, own)
		end
		if type(cc.SpanNoiseMsPerSec) == "number" then
			spanFloor = math.max(spanFloor or 0, cc.SpanNoiseMsPerSec)
		end
		if cc.Method == "bracket" then
			bracketed += 1
			table.insert(bracket, cc.BracketMsPerSec)
		end
		for term in string.gmatch(if type(cc.Widened) == "string" then cc.Widened else "", "[^,]+") do
			if not table.find(widened, term) then
				table.insert(widened, term)
			end
		end
		-- Combine noisy terms without naming individual clients in the summary.
		for _, list in { { noisy, noisyTerms(cc, false) }, { frameNoisy, noisyTerms(cc, true) } } do
			for term in string.gmatch(list[2] or "", "[^,]+") do
				if not table.find(list[1], term) then
					table.insert(list[1], term)
				end
			end
		end
		if cc.Capped then
			capped += 1
		elseif type(cc.FrameCostMs) == "number" then
			table.insert(cost, cc.FrameCostMs)
			table.insert(pct, cc.FrameCostPct)
		end
	end
	if measured == 0 then
		return
	end
	row.CliSpanCpuMsPerSec = mean(total)
	row.CliSpanCpuSendMsPerSec = mean(send)
	row.CliSpanCpuFlushMsPerSec = mean(flush)
	row.CliSpanCpuSpanMsPerSec = mean(span)
	row.CliSpanCpuHandlerMsPerSec = mean(handler)
	row.CliSpanCpuNoiseMsPerSec = floor
	-- Report "bracket" only if every measured client's total includes the bracket.
	row.CliSpanCpuMethod = if bracketed == measured then "bracket" else "span"
	row.CliSpanCpuBracketMsPerSec = if bracketed == measured then mean(bracket) else nil
	row.CliSpanCpuWidened = if #widened > 0 then table.concat(widened, ",") else nil
	row.CliSpanCpuSpanNoiseMsPerSec = spanFloor
	row.CliSpanCpuPartial = partial
	row.CliSpanCpuNoisy = if #noisy > 0 then table.concat(noisy, ",") else nil
	row.CliSpanFrameCostMs = mean(cost)
	row.CliSpanFrameCostPct = mean(pct)
	row.CliSpanFrameCapped = capped
	row.CliSpanFrameCostNoisy = if #frameNoisy > 0 then table.concat(frameNoisy, ",") else nil
	if #recv > 0 then
		row.CliRecvCpuMsPerSec = mean(recv)
		row.CliRecvCpuNoiseMsPerSec = recvFloor
		row.CliRecvCpuPartial = if recvAll
			then nil
			elseif recvIn > 0 then `complete on {recvIn} of {#recv} clients only: {recvPartial or "?"}`
			else recvPartial or "not complete"
		row.CliRecvCpuDeliveriesPerSec = mean(deliveries)
		row.CliRecvCpuOutside = outside
	end
end

local function cpuColumns(row: { [string]: any }, server: any, clients: { any })
	local cpu = server.Cpu
	if cpu then
		row.SrvCpuMsPerSec = cpu.MsPerSec
		row.SrvCpuSendMsPerSec = cpu.SendMsPerSec
		row.SrvCpuFlushMsPerSec = cpu.FlushMsPerSec
		row.SrvCpuHeartbeatMsPerSec = cpu.HeartbeatMsPerSec
		row.SrvCpuHandlerMsPerSec = cpu.HandlerMsPerSec
		row.SrvCpuPartial = cpu.Partial
	end
	local total, send, flush, heartbeat, handler, cost, pct = {}, {}, {}, {}, {}, {}, {}
	local capped, measured = 0, 0
	local partial: string? = nil
	for _, c in clients do
		local cc = c.Cpu
		if type(cc) ~= "table" then
			continue
		end
		measured += 1
		if type(cc.Partial) == "string" and partial == nil then
			partial = cc.Partial
		end
		table.insert(total, cc.MsPerSec)
		table.insert(send, cc.SendMsPerSec)
		table.insert(flush, cc.FlushMsPerSec)
		table.insert(handler, cc.HandlerMsPerSec)
		if type(cc.HeartbeatMsPerSec) == "number" then
			table.insert(heartbeat, cc.HeartbeatMsPerSec)
		end
		if cc.Capped then
			capped += 1
		elseif type(cc.FrameCostMs) == "number" then
			table.insert(cost, cc.FrameCostMs)
			table.insert(pct, cc.FrameCostPct)
		end
	end
	if measured == 0 then
		return
	end
	row.CliCpuMsPerSec = mean(total)
	row.CliCpuSendMsPerSec = mean(send)
	row.CliCpuFlushMsPerSec = mean(flush)
	row.CliCpuHeartbeatMsPerSec = mean(heartbeat)
	row.CliCpuHandlerMsPerSec = mean(handler)
	row.CliFrameCostMs = mean(cost)
	row.CliFrameCostPct = mean(pct)
	row.CliFrameCapped = capped
	row.CliCpuPartial = partial
end

local function summarize(adapter, scen: Scenarios.Scenario, server: any, clients: { any }, nPlayers: number): any
	local row: { [string]: any } = { Lib = adapter.Name }
	row.SrvLibFrames = server.LibFrames
	local libSum, libN = {}, 0
	for _, c in clients do
		if type(c.LibFrames) == "table" then
			libN += 1
			for key, rate in c.LibFrames do
				libSum[key] = (libSum[key] or 0) + rate
			end
		end
	end
	if libN > 0 then
		for key, sum in libSum do
			libSum[key] = Measure.Round(sum / libN, 2)
		end
		row.CliLibFrames = libSum
	end
	Measure.LibClockRow(row, server, clients)
	local net = server.Net
	row.SrvOutKBps = net.SendKBps
	row.SrvInKBps = if net.RecvAvailable == false then nil else net.RecvKBps
	local cliIn, cliOut, fps, low1, rp50, rp99 = {}, {}, {}, {}, {}, {}
	local cliRecv, cliSent, rpcDone, rpcFail = 0, 0, 0, 0
	local cliSendUs = {}
	local cliRecvSd, cliSendSd, cliHb, cliFrame50, cliFrame99 = {}, {}, {}, {}, {}
	local latencies = {}
	local clientReceiveUnavailable = false
	local throttled, framed = 0, 0
	for _, c in clients do
		if c.Net then
			clientReceiveUnavailable = clientReceiveUnavailable or c.Net.RecvAvailable == false
			table.insert(cliIn, c.Net.RecvKBps)
			table.insert(cliOut, c.Net.SendKBps)
			table.insert(cliRecvSd, c.Net.IdleRecvSd or c.Net.BaseRecvSd or 0)
			table.insert(cliSendSd, c.Net.IdleSendSd or c.Net.BaseSendSd or 0)
		end
		if c.Frames then
			framed += 1
			local cpu = if type(c.Cpu) == "table" then c.Cpu else nil
			if c.Frames.Throttled == true or (cpu and cpu.Throttled == true) then
				throttled += 1
			end
			if c.Frames.Throttled ~= true then
				table.insert(fps, c.Frames.Fps.P50)
				table.insert(low1, c.Frames.Fps.Low1)
				if c.Frames.FrameMs and (c.Frames.FrameMs.N or 0) > 0 then
					table.insert(cliFrame50, c.Frames.FrameMs.P50)
					table.insert(cliFrame99, c.Frames.FrameMs.P99)
				end
			end
			if c.Frames.StatsHeartbeatMs then
				table.insert(cliHb, c.Frames.StatsHeartbeatMs.Mean)
			end
		end
		if c.Latency then
			table.insert(latencies, c.Latency)
		end
		cliRecv += c.Received or 0
		cliSent += c.Sent or 0
		if c.SendCpu and (c.SendCpu.Calls or 0) > 0 then
			table.insert(cliSendUs, c.SendCpu.AvgUs)
		end
		if c.Rpc then
			rpcDone += c.Rpc.Completed or 0
			rpcFail += (c.Rpc.Failed or 0) + (c.Rpc.Timeouts or 0)
			if c.Rpc.Latency and c.Rpc.Latency.N > 0 then
				table.insert(rp50, c.Rpc.Latency.P50)
				table.insert(rp99, c.Rpc.Latency.P99)
			end
		end
	end
	row.CliInKBps = if clientReceiveUnavailable then nil else mean(cliIn)
	row.CliOutKBps = mean(cliOut)
	row.TrafficKBps = (row.SrvOutKBps or 0) + (row.CliOutKBps or 0)
	row.CliFps = mean(fps)
	if #low1 > 0 then
		row.CliLow1 = math.min(table.unpack(low1))
	end
	row.CliFrameThrottled = if framed > 0 then throttled else nil
	row.SrvFrameP95 = server.Frames and server.Frames.FrameMs.P95
	local hb = server.Frames and server.Frames.StatsHeartbeatTime
	row.SrvHeartbeat = if hb then hb.Mean else nil
	-- Measure.StartFrames also gives the engine reading in milliseconds.
	local hbMs = server.Frames and server.Frames.StatsHeartbeatMs
	if hbMs then
		row.SrvHeartbeatMs = hbMs.Mean
		row.SrvHeartbeatP95Ms = hbMs.P95
		row.SrvHeartbeatP99Ms = hbMs.P99
	end
	row.CliHeartbeatMs = mean(cliHb)
	row.CliFrameP50Ms = mean(cliFrame50)
	row.CliFrameP99Ms = maxOf(cliFrame99)
	cpuColumns(row, server, clients)
	spanColumns(row, server, clients)
	-- Calibration and stall checks appear in the table without ranks.
	row.Calibration = if adapter.Calibration then true else nil
	row.StallTest = if adapter.StallTest then true else nil
	local floors = {
		SrvOutKBps = noiseFloor(net.IdleSendSd or net.BaseSendSd),
		SrvInKBps = noiseFloor(net.IdleRecvSd or net.BaseRecvSd),
		CliInKBps = noiseFloor(maxOf(cliRecvSd)),
		CliOutKBps = noiseFloor(maxOf(cliSendSd)),
		BytesPerMsg = nil :: number?,
		BytesPerMsgUp = nil :: number?,
	}
	local areaSeconds = net.Seconds or 0
	local s2cExpected = server.Sent * nPlayers
	local lossS2C, lossC2S = nil, nil
	if scen.ServerMessage then
		lossS2C = if s2cExpected > 0 then math.max(0, 1 - cliRecv / s2cExpected) * 100 else nil
		row.SendUs = server.SendCpu.AvgUs
		if cliRecv > 0 then
			row.BytesPerMsg = net.SendKB * 1000 / cliRecv
			floors.BytesPerMsg = floors.SrvOutKBps * areaSeconds * 1000 / cliRecv
		end
	end
	if scen.ClientMessage then
		local got = server.ReceivedSmall
			+ server.ReceivedMixed
			+ (server.ReceivedUpload or 0)
			+ (server.ReceivedHit or 0)
			+ (server.ReceivedMany or 0)
		lossC2S = if cliSent > 0 then math.max(0, 1 - got / cliSent) * 100 else nil
		if not scen.ServerMessage then
			row.SendUs = mean(cliSendUs)
			if got > 0 and net.RecvAvailable ~= false then
				row.BytesPerMsg = net.RecvKB * 1000 / got
				floors.BytesPerMsg = floors.SrvInKBps * areaSeconds * 1000 / got
			end
		elseif got > 0 and net.RecvAvailable ~= false then
			-- For bidirectional traffic BytesPerMsg covers downloads. Count uploads
			-- separately.
			row.BytesPerMsgUp = net.RecvKB * 1000 / got
			floors.BytesPerMsgUp = floors.SrvInKBps * areaSeconds * 1000 / got
			row.CliSendUs = mean(cliSendUs)
		end
	end
	if #latencies > 0 or server.Latency then
		local unpaired = 0
		local s2c, c2s = nil :: any, nil :: any
		if #latencies > 0 then
			local p50, p95, p99, n, un = Latency.Combine(latencies)
			unpaired += un
			if p50 ~= nil then
				s2c = { P50 = p50, P95 = p95, P99 = p99, N = n }
			end
		end
		local sl = server.Latency
		if sl then
			unpaired += sl.UnpairedSenders or 0
			if sl.P50 ~= nil then
				c2s = { P50 = sl.P50, P95 = sl.P95, P99 = sl.P99, N = sl.N or 0 }
			end
		end
		if scen.ServerMessage and scen.ClientMessage then
			if s2c then
				row.LatS2CP50Ms, row.LatS2CP95Ms, row.LatS2CP99Ms, row.LatS2CN = s2c.P50, s2c.P95, s2c.P99, s2c.N
			end
			if c2s then
				row.LatC2SP50Ms, row.LatC2SP95Ms, row.LatC2SP99Ms, row.LatC2SN = c2s.P50, c2s.P95, c2s.P99, c2s.N
			end
			if s2c and c2s then
				row.LatP50Ms = Measure.Round((s2c.P50 + c2s.P50) / 2, 3)
				row.LatP95Ms = math.max(s2c.P95 or -math.huge, c2s.P95 or -math.huge)
				row.LatP99Ms = math.max(s2c.P99 or -math.huge, c2s.P99 or -math.huge)
			end
			row.LatN = (if s2c then s2c.N else 0) + (if c2s then c2s.N else 0)
		else
			local one = s2c or c2s
			if one then
				row.LatP50Ms, row.LatP95Ms, row.LatP99Ms = one.P50, one.P95, one.P99
			end
			row.LatN = if one then one.N else 0
		end
		row.LatUnpaired = if unpaired > 0 then unpaired else nil
	end
	if lossS2C and lossC2S then
		row.LossPct = math.max(lossS2C, lossC2S)
	else
		row.LossPct = lossS2C or lossC2S
	end
	row.LossS2C = lossS2C
	row.LossC2S = lossC2S
	local stateNotes: { string } = {}
	if scen.State then
		-- S12 measures the state each client holds in place of loss and latency.
		local count = if scen.State == "Crowd" then Config.CrowdEntities else Config.KeyedRecords
		stateNotes = StateSync.Summarize(row, scen.State, clients, server.Sent, count, nPlayers)
	end
	if scen.Rpc then
		row.RpcP50Ms = mean(rp50)
		row.RpcP99Ms = if #rp99 > 0 then math.max(table.unpack(rp99)) else nil
		row.RpcCallsPerSec = rpcDone / math.max(Scenarios.Seconds(scen), 1e-6)
		row.RpcFailed = rpcFail
		if rpcDone > 0 and net.RecvAvailable ~= false then
			row.BytesPerMsg = (net.SendKB + net.RecvKB) * 1000 / rpcDone
			floors.BytesPerMsg = (floors.SrvOutKBps + floors.SrvInKBps) * areaSeconds * 1000 / rpcDone
		end
		row.LossPct = if rpcDone + rpcFail > 0 then rpcFail / (rpcDone + rpcFail) * 100 else nil
	end
	local notes = {}
	if net.RecvAvailable == false or clientReceiveUnavailable then
		table.insert(notes, "receive counter unavailable")
	end
	if server.SendErrors > 0 then
		table.insert(notes, `{server.SendErrors} send errors`)
	end
	for _, c in clients do
		if (c.SendErrors or 0) > 0 then
			table.insert(notes, `{c.Name}: {c.SendErrors} send errors`)
			row.Invalid = true
		end
		if (c.Corrupt or 0) > 0 then
			table.insert(notes, `{c.Name}: {c.Corrupt} corrupt`)
			row.Invalid = true
		end
	end
	if (server.Corrupt or 0) > 0 then
		table.insert(notes, `{server.Corrupt} corrupt`)
	end
	row.Invalid = row.Invalid or server.SendErrors > 0 or (server.Corrupt or 0) > 0
	if #clients < nPlayers then
		row.ClientsMissing = nPlayers - #clients
		table.insert(notes, `{nPlayers - #clients} client(s) missing`)
	end
	for _, text in stateNotes do
		table.insert(notes, text)
	end
	row.Note = table.concat(notes, "; ")
	local noise, noisy = {}, {}
	for _, k in { "SrvOutKBps", "SrvInKBps", "CliInKBps", "CliOutKBps", "BytesPerMsg", "BytesPerMsgUp" } do
		local v, floor = row[k], (floors :: any)[k]
		if type(v) == "number" and v < 0 and floor then
			if v >= -floor then
				row[k] = 0
				table.insert(noise, k)
			else
				table.insert(noisy, k)
			end
		end
	end
	row.BaselineNoise = if #noise > 0 then table.concat(noise, ",") else nil
	row.BaselineNoisy = if #noisy > 0 then table.concat(noisy, ",") else nil
	return row
end

local function addNote(row: any, text: string)
	row.Note = if row.Note and row.Note ~= "" then row.Note .. "; " .. text else text
end

-- The baseline-noise notes go last, so the printed tables' 24-character Note column
-- keeps the delivery notes.
local function noiseNotes(row: any)
	if row.BaselineNoisy then
		addNote(row, `BaselineNoisy: {row.BaselineNoisy} (idle baseline busier than the measurement)`)
	end
	if row.BaselineNoise then
		addNote(row, `BaselineNoise: {row.BaselineNoise} = 0`)
	end
end

local function emitRow(scen: Scenarios.Scenario, row: any)
	Rows[scen.Id] = Rows[scen.Id] or {}
	table.insert(Rows[scen.Id], row)
	Control:FireAllClients(
		"Row",
		{ Scenario = scen.Id, Label = scen.Label, Title = scen.Title, Row = Report.Clean(row) }
	)
end

-- Library turns and pairs -----------------------------------------------------

type Turn = {
	Adapter: any,
	Scenario: string?,
	Index: number,
	List: { Scenarios.Scenario },
	Round: number,
	Pass: string?,
	Part: string?, -- part of a ByScenario round
	Order: { any },
	LibIndex: number,
	Slot: number,
}
local CurrentTurn: Turn? = nil
local RunState = {
	Adapters = {} :: { any },
	Regular = {} :: { Scenarios.Scenario },
	Attacks = {} :: { Scenarios.Scenario },
	Later = nil :: { string }?,
	Thread = nil :: thread?,
	Progress = nil :: ((number, number, string?, boolean?, string?) -> ())?,
	Armed = false,
	Stalled = nil :: { [string]: any }?,
	-- Keep the ordered turns and progress together so recovery can resume the run.
	Turns = {} :: { Turn },
	Next = 1,
	Done = 0,
	Continue = nil :: (() -> ())?,
	Excluded = {} :: { [string]: { [string]: boolean } },
	-- Recovery tracks the wait after a stall. StalledIn identifies the libraries the
	-- run skips.
	Recovery = nil :: { [string]: any }?,
	StalledIn = {} :: { [string]: string },
	-- Outside identifies the work under observation between turns.
	Outside = nil :: { [string]: any }?,
	-- Resume instructions restore the LoadAll order through Config.Resumes.Loaded.
	Loaded = nil :: { any }?,
}

local function watchOutside(where: string?, adapter: any?, ran: boolean?)
	RunState.Outside = if where then { Outside = true, Where = where, Adapter = adapter, Ran = ran } else nil
	RunState.Armed = where ~= nil
	if where then
		RunState.Thread = coroutine.running()
	end
end

-- Recovery must stop every sampler and meter left open by the abandoned pair.
local OpenWindows: { any } = {}
local function opened<T>(window: T): T
	table.insert(OpenWindows, window)
	return window
end

-- Emit a Result and row for an excluded pair. Return false for all other pairs.
local function excludedResult(round: number, adapter: any, scen: Scenarios.Scenario): boolean
	local ids = RunState.Excluded[adapter.Name]
	if not (ids and ids[scen.Id]) then
		return false
	end
	Report.Emit({
		Type = "Result",
		Round = round,
		Lib = adapter.Name,
		Version = adapter.Version,
		Kind = adapter.Kind,
		Scenario = scen.Id,
		Label = scen.Label,
		Supported = false,
		Excluded = true,
		Calibration = if adapter.Calibration then true else nil,
		StallTest = if adapter.StallTest then true else nil,
	})
	emitRow(scen, { Lib = adapter.Name, Round = round, Note = "excluded" })
	return true
end

local function preflight(st, scen, key)
	ValidationReady[key], ValidationReplies[key] = {}, {}
	ValidationReceivers = {}
	for _, player in Participants do
		ValidationReceivers[player] = Validation.New(scen.ClientMessage, Config)
	end
	broadcast("ValidateStart", { Lib = st.Adapter.Name, Scenario = scen.Id, Key = key })
	local ready = waitAll(function()
		return ValidationReady[key]
	end, Config.ResultTimeout)
	local sendErrors = 0
	if ready then
		broadcast("ValidateSend", { Key = key })
		local started = os.clock()
		if scen.ServerMessage then
			for sequence = Validation.First, Validation.First + Validation.Count - 1 do
				local ok = pcall(Validation.Send, scen.ServerMessage, st.Api, sequence, Config)
				if not ok then
					sendErrors += 1
				end
				Validation.Pace(scen.ServerMessage, sequence, Config)
			end
		end
		-- Client sends run concurrently but can take longer. S9 uploads one fixture
		-- every two seconds.
		local clientsLeft = Validation.Span(scen.ClientMessage, Config) - (os.clock() - started)
		if clientsLeft > 0 then
			task.wait(clientsLeft)
		end
	end
	-- Finish control traffic and payload validation before opening the idle window.
	task.wait(math.max(Config.Drain, 1))
	broadcast("ValidateCollect", { Key = key })
	local complete = waitAll(function()
		return ValidationReplies[key]
	end, Config.ResultTimeout)
	RunService.Heartbeat:Wait()
	RunService.Heartbeat:Wait()
	local result = { Ok = ready and complete and sendErrors == 0, SendErrors = sendErrors, Clients = {} }
	for _, player in Participants do
		if st.OkPlayers[player] then
			local receive = Validation.Finish(ValidationReceivers[player])
			local client = ValidationReplies[key][player]
			local entry = { Name = player.Name, ServerReceive = receive, Client = client }
			table.insert(result.Clients, entry)
			result.Ok = result.Ok and receive.Ok and client ~= nil and client.Ok == true
		end
	end
	return result
end

function Replies.Key(pair: string, attempt: number): string
	Replies.Serial += 1
	return `{pair}/{Replies.Serial}` .. (if attempt > 1 then `#{attempt}` else "")
end

--- Send names outside measurement. The numeric serial costs the same bytes for every
--- entry.
function Replies.Id(key: string): number
	return tonumber(string.match(key, "/(%d+)#?%d*$")) :: number
end

--- Close the phase's reply buckets on both return and error.
function Replies.Closing(key: string, ok: boolean, ...: any): ...any
	for _, byKey in
		{ ResultReplies, ValidationReady, ValidationReplies, SpanReplies, SettleReplies, QuietSettleReplies } :: { any }
	do
		byKey[key] = nil
	end
	ValidationReceivers = nil
	if not ok then
		error(..., 0)
	end
	return ...
end

--- Done reports OpenReplies. Between pairs the count should be zero.
function Replies.Open(): number
	local n = 0
	for _, byKey in
		{ ResultReplies, ValidationReady, ValidationReplies, SpanReplies, SettleReplies, QuietSettleReplies } :: { any }
	do
		for _ in byKey do
			n += 1
		end
	end
	return n
end

--- Count and discard replies whose bucket has closed.
function Replies.Put(byKey: { [string]: { [Player]: any } }, key: string, player: Player, msg: any)
	local bucket = byKey[key]
	if bucket then
		bucket[player] = msg
	else
		Replies.Late += 1
		if Replies.Windows[Active.Phase] then
			Replies.InWindow += 1
			if key == Replies.Current then
				Replies.Own += 1
			end
		end
	end
end

--- Report late replies seen during this pair and how many belong to the pair itself.
--- Results and attempts share this wording.
function Replies.Text(n: number, own: number): string
	local whose = if own == 0 then "an earlier pair" elseif own == n then "this pair" else "this and an earlier pair"
	return `{n} late {if n == 1 then "reply" else "replies"} of {whose} in the windows`
end

--- Cancelling a stalled thread skips Replies.Closing, so the guard must close every
--- bucket.
function Replies.CloseAll()
	for _, byKey in
		{ ResultReplies, ValidationReady, ValidationReplies, SpanReplies, SettleReplies, QuietSettleReplies } :: { any }
	do
		table.clear(byKey)
	end
	ValidationReceivers = nil
end

function Replies.Done(record: { [string]: any })
	record.Type = "Done"
	record.OpenReplies = Replies.Open()
	record.LateReplies = Replies.Late
	record.CaptureDropped = if Config.Capture then Capture.Dropped() else nil
	Report.Emit(record)
end

-- Report one-way latency for each sending client. Pool only deliveries that match send
-- times.
local function serverLatency(st: LibState, scen: Scenarios.Scenario, key: string): any?
	if not scen.ClientMessage then
		return nil
	end
	local unordered = Latency.Unordered(st.Adapter, scen, scen.ClientMessage)
	local bySender, pooled, unpaired = {}, {}, 0
	for _, player in Participants do
		if not st.OkPlayers[player] then
			continue
		end
		local result
		local box = ClientTimes[player]
		if unordered then
			result = Latency.Unpaired(`unordered or unreliable delivery: {unordered}`)
		elseif not (box and box.Key == key and Latency.Complete(box)) then
			result = Latency.Unpaired("this client's send times did not arrive")
		else
			local samples
			result, samples = Latency.Pair(box.Log, ArrivalLogs[player] or Latency.Ready(nil, 0))
			if samples then
				table.move(samples, 1, #samples, #pooled + 1, pooled)
			end
		end
		if result.Unpaired then
			unpaired += 1
		end
		bySender[player.Name] = result
	end
	local out: any = if #pooled > 0 then Latency.Summary(pooled) else {}
	out.Direction = "C2S"
	out.UnpairedSenders = if unpaired > 0 then unpaired else nil
	out.BySender = bySender
	return out
end

-- The security suite's phases (Shared/Security) set the active library the same way a
-- scenario does.
Security.Init({
	Config = Config,
	Control = Control,
	Report = Report,
	RunInfo = RunInfo,
	Participants = Participants,
	Status = status,
	EmitRow = emitRow,
	Begin = function(lib: string, api: any, scen: Scenarios.Scenario)
		Plan = nil
		ActiveApi = api
		Active.Lib = lib
		Active.ScenarioId = scen.Id
		Active.Counting = false
		Active.Epoch = -1
		Active.WarmEpoch = -1
		Active.Phase = "Attack"
		Active.FrameLabel = `Bench/{lib}/{scen.Id}/Attack`
		-- Rebind after the library connects its frame handlers to preserve frame order.
		Tick:Rebind()
	end,
})

local function measurePair(
	round: number,
	st: LibState,
	scen: Scenarios.Scenario,
	key: string,
	attempt: number,
	validation: any,
	nPlayers: number
): any?
	local adapter = st.Adapter
	local base = `Bench/{adapter.Name}/{scen.Id}`
	local seconds = Scenarios.Seconds(scen)
	local runRound = (if RunInfo.Resumes then tonumber(RunInfo.Resumes.Round) or 1 else 1) + round - 1
	local id = Replies.Id(key)
	Replies.InWindow, Replies.Own, Replies.Current = 0, 0, key
	broadcast("Pair", { Lib = adapter.Name, Scenario = scen.Id, Key = key, Id = id, Round = runRound })
	status(`{adapter.Name} / {scen.Id}: baseline {Config.Baseline}s, measuring {seconds}s, quiet {Config.Quiet}s`)
	Active.Phase = "Settle"
	Active.FrameLabel = base .. "/Settle"
	if Config.DriftWork then
		Active.Drift = Measure.NewDrift()
	end
	SettleReplies[key] = {}
	-- Drift work must leave control traffic unchanged.
	broadcast("Settle", { Id = id, Max = SETTLE_MAX })
	local settleS = Measure.Settle(SETTLE_MAX)
	local clientSettleS, clientSettleMissed = waitSettles(SettleReplies, key, settleS)
	local drift = if Active.Drift then Measure.DriftRecord(Active.Drift) else nil
	Active.Drift = nil
	Active.Phase = "Baseline"
	Active.FrameLabel = base .. "/Baseline"
	log(`{adapter.Name} / {scen.Id}: baseline`)
	broadcast("Baseline", { Id = id })
	Measure.BracketRebind("Head")
	Tick:Rebind()
	Measure.SpanRebind()
	Measure.BracketRebind("Top")
	Measure.RecvBind(Measure.RecvRemotes(adapter.Name))
	Active.TickCpu, Active.WindowFlushCpu = Measure.NewCpu(), Measure.NewCpu()
	table.clear(OpenWindows)
	local baseFrames = opened(Measure.StartFrames(StatSources))
	local baseNet = Measure.Baseline(Config.Baseline)
	-- The tick keeps adding time after the window closes, so copy its counters.
	local baseWindow: Measure.Window = {
		Frames = baseFrames:Stop(),
		Tick = table.clone(Active.TickCpu),
		Flush = table.clone(Active.WindowFlushCpu),
		Drift = drift,
	}

	local warm, epoch = Payloads.Epochs(table.find(Scenarios.List, scen) :: number, runRound, attempt, EpochCounter)
	EpochCounter = epoch
	local warmSeed, seed =
		Payloads.Seed(Config.Seed, scen.Id, runRound, false), Payloads.Seed(Config.Seed, scen.Id, runRound, true)
	Active.WarmEpoch = warm
	Active.Epoch = epoch
	Active.Phase = "Warmup"
	Active.FrameLabel = base .. "/Warmup"
	resetCounters()
	Measure.BracketRebind("Head")
	-- Rebind after the library connects its frame handlers to preserve frame order.
	Tick:Rebind()
	Measure.SpanRebind()
	Measure.BracketRebind("Top")
	Measure.RecvBind(Measure.RecvRemotes(adapter.Name))
	broadcast("Warmup", { Id = id, Epoch = warm })
	-- One S12 stream runs from warmup through the gap and into measurement.
	local stateServer: StateSync.Server? = nil
	local statePlayers: { Player } = {}
	if scen.State then
		stateServer = StateSync.NewServer(scen.State, Config, Config.Seed + runRound * 7919)
		for _, p in Participants do
			if st.OkPlayers[p] then
				table.insert(statePlayers, p)
			end
		end
		startSending(st.Api, scen, warm, warmSeed, false, Config.Warmup + Config.Gap, stateServer, statePlayers)
	else
		startSending(st.Api, scen, warm, warmSeed, false, Config.Warmup)
	end
	task.wait(Config.Warmup)
	if not stateServer then
		stopSending()
	end
	broadcast("Pause")
	Active.Phase = "Gap"
	Active.FrameLabel = base .. "/Gap"
	task.wait(Config.Gap)

	resetCounters()
	ResultReplies[key] = {}
	-- Rebind before connecting the meters to keep their order relative to the tick.
	Measure.BracketRebind("Head")
	Tick:Rebind()
	Measure.SpanRebind()
	Measure.BracketRebind("Top")
	Measure.RecvBind(Measure.RecvRemotes(adapter.Name))
	local c2sWant = Latency.Expected(scen, "Client", seconds)
	Active.SendTimes = Latency.Ready(Active.SendTimes, Latency.Expected(scen, "Server", seconds))
	for _, p in Participants do
		ArrivalLogs[p] = Latency.Ready(ArrivalLogs[p], c2sWant)
	end
	local networkBefore = networkNow()
	local pingBefore = readPings()
	-- Take this snapshot first because allocating it affects the memory reading.
	local libFrames = Measure.Counters(adapter)
	local memA = Measure.Memory()
	local peak = opened(Measure.StartPeak())
	Active.TickCpu, Active.WindowFlushCpu = Measure.NewCpu(), Measure.NewCpu()
	local frames = opened(Measure.StartFrames(StatSources))
	local net = opened(Measure.StartNet(baseNet, stateServer ~= nil))
	Active.Counting = true
	Active.Phase = "Measure"
	Active.FrameLabel = base .. "/Measure"
	log(`{adapter.Name} / {scen.Id}: measuring {seconds}s`)
	-- Clients start their S12 window at the first measured send.
	local stateFirstSeq = if stateServer then stateServer.Seq + 1 else nil
	broadcast("Measure", { Id = id, Epoch = epoch, StateSeq = stateFirstSeq })
	if stateServer then
		if scen.State == "Records" then
			-- Rejoin after KeyedJoinAt seconds or halfway through a shorter window to
			-- leave time for convergence.
			stateServer.RejoinAt = os.clock() + math.min(Config.KeyedJoinAt, seconds / 2)
		end
		startSending(st.Api, scen, epoch, seed, true, seconds, stateServer, statePlayers)
	else
		startSending(st.Api, scen, epoch, seed, true, seconds)
	end
	task.wait(seconds)
	stopSending()
	net:MarkMeasureEnd()
	frames:MarkMeasureEnd()
	broadcast("Stop")

	-- Late arrivals still count during Drain.
	Active.Phase = "Drain"
	Active.FrameLabel = base .. "/Drain"
	task.wait(Config.Drain)
	Active.Counting = false
	forgetDeparted()
	local frameStats = frames:Stop()
	local window: Measure.Window = { Frames = frameStats, Tick = table.clone(Active.TickCpu) }
	local netStats = net:Stop()
	Measure.CheckReceive(
		netStats,
		Active.RecvSmall + Active.RecvMixed + Active.RecvUpload + Active.RecvHit + Active.RecvMany + Active.EchoCalls
	)
	local peakKB = peak:Stop()
	local memB = Measure.Memory()
	local libRates = Measure.CounterRates(libFrames, Measure.Counters(adapter), seconds)
	local libClock = Measure.LibClock(adapter)
	if libClock then
		ClockWindows[adapter.Name] = (ClockWindows[adapter.Name] or 0) + 1
		libClock.Window = ClockWindows[adapter.Name]
		libClock.Fresh = Measure.ClockFresh(libClock.Window, st.Loaded == "first")
	end
	local networkAfter = networkNow()
	local pingAfter = readPings()

	Active.Phase = "Collect"
	Active.FrameLabel = base .. "/Collect"
	for _, p in Participants do
		ClientTimes[p] = Latency.Open(ClientTimes[p], key, c2sWant)
	end
	broadcast("Collect", { Id = id })
	if scen.ServerMessage and Active.SendTimes then
		for _, chunk: any in Latency.Pack(Active.SendTimes) do
			chunk.Key = key
			broadcast("LatencyTimes", chunk)
			task.wait()
		end
	end
	if stateServer then
		-- Clients need the server's send times and hashes to measure state age and
		-- agreement.
		local logs = StateSync.Logs(stateServer, stateFirstSeq)
		logs.Key = key
		broadcast("StateLogs", logs)
	end
	waitAll(function()
		return ResultReplies[key]
	end, Config.ResultTimeout)
	local replies: { [Player]: any } = ResultReplies[key] or {}
	ResultReplies[key] = nil
	if stateServer then
		-- End the S12 stream so it cannot add work to another pair.
		local finish = st.Api["End" .. (scen.ServerMessage :: string)]
		if finish then
			local ok, err = pcall(finish)
			if not ok then
				log(`{adapter.Name}: End{scen.ServerMessage} failed: {err}`)
			end
		end
	end

	local server = {
		LibFrames = libRates, -- library counters per measured second
		LibClock = libClock, -- library frame timings and window number
		Sent = Active.Sent,
		SendErrors = Active.SendErrors,
		LastSendError = Active.LastSendError,
		SendCpu = Measure.CpuReport(Active.SendCpu, seconds),
		FlushCpu = Measure.CpuReport(Active.FlushCpu, seconds),
		ReceivedSmall = Active.RecvSmall,
		ReceivedMixed = Active.RecvMixed,
		ReceivedUpload = Active.RecvUpload,
		ReceivedHit = Active.RecvHit,
		ReceivedMany = Active.RecvMany,
		Late = Active.Late,
		Other = Active.Other,
		Corrupt = Active.Corrupt,
		HandlerCpu = Measure.CpuReport(Active.HandlerCpu, seconds),
		EchoCalls = Active.EchoCalls,
		Net = netStats,
		Frames = frameStats,
		Memory = Measure.MemoryDelta(memA, memB, peakKB),
		Latency = serverLatency(st, scen, key),
		Baseline = Measure.WindowRecord(baseWindow),
		Cpu = Measure.CpuSummary({
			Duration = seconds,
			Send = Active.SendCpu,
			SendNested = Active.SendNested,
			Flush = Active.FlushNetCpu,
			Handler = Active.HandlerCpu,
			HandlerIn = Active.HandlerIn,
			Window = window,
			Baseline = baseWindow,
			Covers = Covers,
		}),
		StatsDeltas = Measure.StatsDeltas(baseWindow, window),
	}
	local handlerIn = {}
	for part, cpu in Active.HandlerIn :: any do
		handlerIn[part] = table.clone(cpu)
	end
	local spanInputs = {
		Send = Active.SendCpu,
		SendNested = Active.SendNested,
		Flush = table.clone(Active.FlushNetCpu),
		Handler = table.clone(Active.HandlerCpu),
		HandlerIn = handlerIn,
	}

	-- A pause in sends separates profiler captures.
	Active.Phase = "Settle"
	Active.FrameLabel = base .. "/Settle"
	Active.Epoch = -1
	Active.WarmEpoch = -1
	QuietSettleReplies[key] = {}
	broadcast("QuietSettle", { Id = id, Max = SETTLE_MAX })
	local quietSettleS = Measure.Settle(SETTLE_MAX)
	local clientQuietSettleS, clientQuietSettleMissed = waitSettles(QuietSettleReplies, key, quietSettleS)
	Active.Phase = "Quiet"
	Active.FrameLabel = base .. "/Quiet"
	log(`{adapter.Name} / {scen.Id}: quiet {Config.Quiet}s`)
	broadcast("Quiet", { Id = id })
	Measure.RecvBind(Measure.RecvRemotes(adapter.Name))
	Active.TickCpu, Active.WindowFlushCpu = Measure.NewCpu(), Measure.NewCpu()
	local quietFrames = opened(Measure.StartFrames(StatSources))
	local quietNet = Measure.Baseline(Config.Quiet)
	local quietWindow: Measure.Window = {
		Frames = quietFrames:Stop(),
		Tick = table.clone(Active.TickCpu),
		Flush = table.clone(Active.WindowFlushCpu),
	}
	table.clear(OpenWindows)
	Measure.RecvUnbind()
	Active.Phase = "QuietCollect"
	SpanReplies[key] = {}
	broadcast("QuietCollect", { Id = id })
	waitAll(function()
		return SpanReplies[key]
	end, Config.ResultTimeout)
	server.Quiet = Measure.WindowRecord(quietWindow)
	net:Idle(netStats, quietNet, Measure.QuietMin(Config.Quiet))
	server.SpanCpu = Measure.SpanCpuSummary({
		Duration = seconds,
		Send = spanInputs.Send,
		SendNested = spanInputs.SendNested,
		Flush = spanInputs.Flush,
		Handler = spanInputs.Handler,
		HandlerIn = spanInputs.HandlerIn :: any,
		Window = window,
		Baseline = baseWindow,
		Quiet = quietWindow,
		Covers = SpanCovers,
	})
	local spanReplies: { [Player]: any } = SpanReplies[key] or {}

	local clients = {}
	for player, data in replies do
		if not st.OkPlayers[player] then
			continue
		end
		local c = data.Data or {}
		c.Name = player.Name
		c.ServerReceivedFrom = Active.RecvByPlayer[player]
		local span = spanReplies[player]
		if type(span) == "table" then
			c.SpanCpu = span.SpanCpu
			c.Quiet = span.Quiet
			if type(span.Net) == "table" then
				c.Net = span.Net
			end
		end
		table.insert(clients, c)
	end
	table.sort(clients, function(a, b)
		return tostring(a.Name) < tostring(b.Name)
	end)
	local row = summarize(adapter, scen, server, clients, nPlayers)
	row.Round = round
	row.SettleS = Measure.Round(settleS, 2)
	row.QuietSettleS = Measure.Round(quietSettleS, 2)
	-- Count only time spent waiting for clients after the server settles.
	row.ClientSettleS = Measure.Round(clientSettleS, 2)
	row.ClientQuietSettleS = Measure.Round(clientQuietSettleS, 2)
	row.ClientSettleMissed = if clientSettleMissed or clientQuietSettleMissed then true else nil
	row.Network = networkBefore.Network or false
	if pingBefore and pingAfter then
		row.PingMs = Measure.Round((pingBefore + pingAfter) / 2, 1)
	elseif pingBefore or pingAfter then
		row.PingMs = Measure.Round((pingBefore or pingAfter) :: number, 1)
	end
	if networkAfter.Network ~= networkBefore.Network then
		row.NetworkChanged = `{networkBefore.Network or "clean"} to {networkAfter.Network or "clean"}`
		row.Invalid = true
		row.Note = (if row.Note ~= "" then row.Note .. "; " else "")
			.. `the network simulation changed during the pair ({row.NetworkChanged})`
	end
	if scen.SetupMetrics then
		row.Remotes = remotesOf(adapter.Name)
		row.SrvSetupAllMs = st.SetupMs
		row.CliReadyMs = st.ClientReadyMs
		row.SrvSetupAllHeapKB = st.SetupHeapKB
	end
	if not validation.Ok then
		row.Note = (if row.Note ~= "" then row.Note .. "; " else "") .. "payload preflight failed"
		row.Invalid = true
	end
	if Replies.InWindow > 0 then
		row.LateReplies = Replies.InWindow
		addNote(row, Replies.Text(Replies.InWindow, Replies.Own))
	end
	local adapterNote = if type(adapter.ScenarioNotes) == "table" then adapter.ScenarioNotes[scen.Id] else nil
	if type(adapterNote) == "string" and adapterNote ~= "" then
		row.Note = (if row.Note ~= "" then row.Note .. "; " else "") .. adapterNote
	end
	noiseNotes(row)
	if RunState.Thread ~= coroutine.running() then
		return nil
	end
	return {
		Type = "Result",
		Round = round,
		Lib = adapter.Name,
		Version = adapter.Version,
		Kind = adapter.Kind,
		Calibration = if adapter.Calibration then true else nil,
		StallTest = if adapter.StallTest then true else nil,
		Scenario = scen.Id,
		Label = scen.Label,
		Direction = scen.Direction,
		Supported = true,
		Players = nPlayers,
		Duration = seconds,
		RelaxLimits = Config.RelaxLimits,
		Studio = RunService:IsStudio(),
		RunInfo = RunInfo,
		Summary = row,
		Validation = validation,
		Server = server,
		Clients = clients,
	}
end

local function runScenario(round: number, st: LibState, scen: Scenarios.Scenario)
	local adapter = st.Adapter
	if excludedResult(round, adapter, scen) then
		return
	end
	local missing = Scenarios.Missing(scen, st.Caps, st.ClientCaps)
	if adapter.Calibration and scen.Attack then
		table.insert(missing, "a calibration entry (Adapters/CpuCalibration): no security suite")
	end
	if #missing > 0 then
		local notAdapted = scen.NotAdapted == true and not adapter.Calibration and not adapter.StallTest
		Report.Emit({
			Type = "Result",
			Round = round,
			Lib = adapter.Name,
			Version = adapter.Version,
			Kind = adapter.Kind,
			Scenario = scen.Id,
			Label = scen.Label,
			Supported = false,
			Missing = missing,
			-- A library can support state sync even when its adapter lacks the hooks.
			-- Show the entry without a rank.
			NotAdapted = if notAdapted then true else nil,
			Calibration = if adapter.Calibration then true else nil,
			StallTest = if adapter.StallTest then true else nil,
		})
		emitRow(
			scen,
			{ Lib = adapter.Name, Round = round, Note = if notAdapted then "not adapted yet" else "unsupported" }
		)
		return
	end

	if scen.Attack then
		Security.Run(round, st, scen)
		Active.Phase = "Quiet"
		Active.FrameLabel = `Bench/{adapter.Name}/{scen.Id}/Quiet`
		status(`{adapter.Name} / {scen.Id}: done (quiet {Config.Quiet}s)`)
		-- Update the sink and partial logs before waiting for quiet.
		Logs.AfterPair()
		task.wait(Config.Quiet)
		return
	end

	local pair = `{round}/{adapter.Name}/{scen.Id}`
	local base = `Bench/{adapter.Name}/{scen.Id}`
	Active.Lib = adapter.Name
	Active.ScenarioId = scen.Id
	Active.SendLabel = base .. "/Send"
	Active.RecvLabel = base .. "/Recv"
	ActiveApi = st.Api
	Active.Phase = "Validation"
	Active.FrameLabel = base .. "/Validation"
	local checkKey = Replies.Key(pair, 1)
	local validation = Replies.Closing(checkKey, xpcall(preflight, debug.traceback, st, scen, checkKey))

	-- Each disturbed attempt leaves an Attempt record.
	local settings = Remeasure.Settings(Config)
	local realm = if settings then Remeasure.Realm(settings, scen.Id) else nil
	local max = if settings and validation.Ok then settings.Max else 0
	local kept, keptAt, keptWhy, attempts = nil, 0, nil, 0
	local keys = {}
	for attempt = 1, 1 + max do
		local attemptKey = Replies.Key(pair, attempt)
		keys[attempt] = attemptKey
		-- Count only clients that completed setup, and are still here, when computing
		-- expected deliveries.
		local nPlayers = 0
		for _, p in Participants do
			if st.OkPlayers[p] then
				nPlayers += 1
			end
		end
		-- An empty attempt has no missing reports and could displace a real
		-- measurement.
		if nPlayers == 0 and kept then
			break
		end
		local rec = Replies.Closing(
			attemptKey,
			xpcall(measurePair, debug.traceback, round, st, scen, attemptKey, attempt, validation, nPlayers)
		)
		if not rec then
			return
		end
		attempts = attempt
		local why = if max > 0 and realm
			then Remeasure.Disturbed(settings :: any, realm :: string, rec.Server, rec.Clients)
			else nil
		-- Without a report, unknown deliveries would count as lost.
		local late, gone = rec.Summary.LateReplies, rec.Summary.ClientsMissing
		if max == 0 or not (why or late or gone) then
			kept, keptAt, keptWhy = rec, attempt, nil
			break
		end
		local record = Remeasure.Evidence(rec)
		record.Type = "Attempt"
		record.Round = round
		record.Lib = adapter.Name
		record.Version = adapter.Version
		record.Kind = adapter.Kind
		record.Scenario = scen.Id
		record.Key = attemptKey
		record.Pair = pair
		record.Attempt = attempt
		record.Realm = realm
		record.Disturbed = why
		record.LateReplies = late
		record.ClientsMissing = gone
		record.Again = attempt <= max
		local floor = nil
		if realm then
			local prefix = Remeasure.Prefix(realm)
			floor = rec.Summary[prefix .. "SpanCpuNoiseMsPerSec"]
			record.MsPerSec = rec.Summary[prefix .. "SpanCpuMsPerSec"]
			record.NoiseMsPerSec = floor
			record.SpanNoiseMsPerSec = rec.Summary[prefix .. "SpanCpuSpanNoiseMsPerSec"]
		end
		if late then
			local text = Replies.Text(late, Replies.Own)
			record.Disturbed = if why then `{why}; {text}` else text
		end
		if gone then
			local text = `no report from {gone} client(s)`
			record.Disturbed = if record.Disturbed then `{record.Disturbed}; {text}` else text
		end
		Report.Emit(record)
		-- Prefer complete reports without late replies, then the narrowest noise floor.
		-- With no realm to compare, prefer the later attempt.
		local better = kept == nil
		if not better then
			local keptMissing = kept.Summary.ClientsMissing ~= nil
			local keptLate = kept.Summary.LateReplies ~= nil
			local keptFloor = if realm then kept.Summary[Remeasure.Prefix(realm) .. "SpanCpuNoiseMsPerSec"] else nil
			if keptMissing ~= (gone ~= nil) then
				better = keptMissing
			elseif keptLate ~= (late ~= nil) then
				better = keptLate
			else
				better = floor == nil or keptFloor == nil or floor < keptFloor
			end
		end
		if better then
			kept, keptAt, keptWhy = rec, attempt, why
		end
	end
	local row = kept.Summary
	if (max > 0 and realm) or attempts > 1 then
		row.Attempts = attempts
		row.Attempt = keptAt
		kept.Key = keys[keptAt]
		if keptWhy then
			row[Remeasure.Prefix(realm :: string) .. "SpanCpuDisturbed"] = keptWhy
		end
	end
	Report.Emit(kept)
	emitRow(scen, row)
	if attempts > 1 then
		broadcast("Kept", {
			Lib = adapter.Name,
			Scenario = scen.Id,
			Key = kept.Key,
			Pair = pair,
			Attempt = keptAt,
			Attempts = attempts,
			Realm = realm,
			Disturbed = keptWhy,
		})
	end
	status(`{adapter.Name} / {scen.Id}: done`)
	-- Update the sink and partial logs after all windows close.
	Logs.AfterPair()
end

-- Run the large payload last so a library that stalls on it can finish its other
-- scenarios.
local LAST_SCENARIO: string? = "LargePayload"

local function laterRound(regular: { Scenarios.Scenario }, round: number): { Scenarios.Scenario }
	local later = Config.LaterRounds
	if round == 1 or later == nil then
		return regular
	end
	local list = {}
	for _, s in regular do
		if table.find(later, s.Id) then
			table.insert(list, s)
		end
	end
	return list
end

-- ByScenario groups single runs first and repeats scenarios in LaterRounds order. The
-- last scenario runs separately in each round that requests it.
local function byScenario(
	regular: { Scenarios.Scenario }
): ({ Scenarios.Scenario }, { Scenarios.Scenario }, Scenarios.Scenario?)
	local again = laterRound(regular, 2)
	local once, cells, last = {}, {}, nil
	for _, id in Config.LaterRounds or {} do
		for _, s in again do
			if s.Id == id and id ~= LAST_SCENARIO and not table.find(cells, s) then
				table.insert(cells, s)
			end
		end
	end
	for _, s in regular do
		if table.find(cells, s) then
			continue
		elseif s.Id == LAST_SCENARIO then
			last = s
		elseif Config.LaterRounds then
			table.insert(once, s)
		else
			table.insert(cells, s)
		end
	end
	return once, cells, last
end

-- Resume in the selected order regardless of preset. StartAt includes the named library
-- and StartAfter skips through it.
local resumeTold = false
local function resumeFrom(list: { any }): { any }
	local key = if type(Config.StartAt) == "string" then "StartAt" else "StartAfter"
	local name = Config[key]
	if type(name) ~= "string" then
		return list
	end
	for i, a in list do
		if string.lower(a.Name) == string.lower(name) then
			local first = if key == "StartAt" then i else i + 1
			local out = table.move(list, first, #list, 1, {})
			if not resumeTold then
				resumeTold = true
				log(
					`resuming: Config.{key} = "{name}": {#out} of {#list} libraries run`
						.. (if out[1] then ` (from {out[1].Name})` else "")
						.. `, {first - 1} skipped`
				)
			end
			return out
		end
	end
	if not resumeTold then
		resumeTold = true
		warn(`[Bench] Config.{key} = '{name}' is not in this run's libraries; every selected library runs`)
	end
	return list
end

local function selectedAdapters(): { any }
	local list = {}
	if Config.Only then
		local a = Registry.Find(Config.Only)
		if a then
			table.insert(list, a)
		else
			warn(
				`[Bench] Config.Only = '{Config.Only}' matches no adapter. Known: {table.concat(Registry.Names(), ", ")}`
			)
		end
		return resumeFrom(list)
	end
	local skip = {}
	for _, n in Config.Skip do
		skip[string.lower(n)] = true
	end
	local wanted = if type(Config.Libraries) == "string" then { Config.Libraries } else Config.Libraries
	-- Explicit names keep their positions when expanding All, so Warp10 runs last in
	-- LiveAll.
	for _, n in wanted do
		if n ~= "All" then
			skip[string.lower(n)] = true
		end
	end
	for _, n in wanted do
		if n == "All" then
			for _, a in Registry.List do
				if not skip[string.lower(a.Name)] and not table.find(list, a) then
					table.insert(list, a)
				end
			end
		else
			local a = Registry.Find(n)
			if a then
				table.insert(list, a)
			else
				warn(`[Bench] unknown library '{n}' in Config.Libraries`)
			end
		end
	end
	return resumeFrom(list)
end

-- Index exclusions by library and scenario ID. Warn once about unknown names and ignore
-- them.
local function excludedPairs(): { [string]: { [string]: boolean } }
	local out = {}
	for name, list in if type(Config.Exclude) == "table" then Config.Exclude else {} do
		local adapter = if type(name) == "string" then Registry.Find(name) else nil
		if not adapter then
			warn(`[Bench] unknown library '{name}' in Config.Exclude; ignored`)
			continue
		end
		local wanted = {}
		for _, id in if type(list) == "table" then list else { list } do
			if type(id) == "string" then
				table.insert(wanted, id)
			else
				warn(`[Bench] Config.Exclude.{adapter.Name}: {id} is not a scenario name; ignored`)
			end
		end
		local ids = out[adapter.Name] or {}
		out[adapter.Name] = ids
		for _, scen in Scenarios.Named(wanted, `Config.Exclude.{adapter.Name}`) do
			ids[scen.Id] = true
		end
	end
	return out
end

-- Load ballast before remaining selections in run order. Reserve the last slots for
-- Signet and load its ranked entry last.
local function loadOrder(adapters: { any }): { any }
	local order, seen = {}, {}
	local function add(adapter)
		if not seen[adapter.Name] then
			seen[adapter.Name] = true
			table.insert(order, adapter)
		end
	end
	local ballast = Config.Ballast
	if ballast == nil and RunInfo.Resumes then
		ballast = RunInfo.Resumes.Loaded
	end
	if ballast ~= nil and not Config.Only then
		if ballast == "All" then
			local skip = {}
			for _, n in Config.Skip do
				skip[string.lower(n)] = true
			end
			for _, a in Registry.List do
				if not skip[string.lower(a.Name)] then
					add(a)
				end
			end
		else
			for _, n in if type(ballast) == "string" then { ballast } else ballast do
				local a = Registry.Find(n)
				if a then
					add(a)
				else
					warn(`[Bench] unknown library '{n}' in Config.Ballast`)
				end
			end
		end
	end
	for _, a in adapters do
		add(a)
	end
	for _, a in order do
		if not table.find(adapters, a) then
			BallastNames[a.Name] = true
		end
	end
	-- Load Signet last even when Warp10 runs later. The last setup runs first each
	-- frame, so no variant warms the caches for the ranked entry.
	local others, variants, ranked = {}, {}, {}
	for _, a in order do
		table.insert(if a.Family ~= "Signet" then others elseif a.Name == "Signet" then ranked else variants, a)
	end
	table.move(variants, 1, #variants, #others + 1, others)
	table.move(ranked, 1, #ranked, #others + 1, others)
	local sink = if Config.ColdStart then Registry.Find("ColdStart") else nil
	if sink and not table.find(others, sink) then
		table.insert(others, sink)
	end
	return others
end

local function loadAll(order: { any })
	for i, adapter in order do
		local why = if type(adapter.LoadAtTurn) == "function" then adapter.LoadAtTurn(Config) else nil
		if why then
			AtTurnWhy[adapter.Name] = why
			log(`loading {i} / {#order}: {adapter.Name} at its turn: {why}`)
			continue
		end
		log(
			`loading {i} / {#order}: {adapter.Name}{if BallastNames[adapter.Name]
				then " (ballast, not measured)"
				elseif adapter.Kind == "ColdStart" then " (takes the frame's cold start, never measured)"
				else ""}`
		)
		NativeWatch.SetDuring(adapter.Name)
		watchOutside("its load before the first pair", adapter)
		setupLibrary(adapter, true)
		NativeWatch.SetDuring(nil)
		TagLib = nil
		Native.Flush()
	end
	watchOutside(nil)
end

local function logNative()
	local full, own = {}, {}
	for _, e in RunInfo.Native.Failures do
		local list = if e.MemoryFull then full else own
		if not table.find(list, e.Lib) then
			table.insert(list, e.Lib)
		end
	end
	log(
		`native code: load order {table.concat(Native.Load, ", ")}; `
			.. (if #full > 0
				then `native code generation failed for {table.concat(full, ", ")} (interpreted: CPU and send cost not ranked)`
				else `no "Memory allocation limit reached"`)
			.. (if #own > 0 then `; another reason for {table.concat(own, ", ")}` else "")
			.. (if NativeWatch.Dropped > 0 then `; {NativeWatch.Dropped} more failures not kept` else "")
	)
end

local function printTables()
	if not Config.PrintTables then
		return
	end
	for _, scen in Scenarios.Selected() do
		local rows = Rows[scen.Id]
		if rows and #rows > 0 then
			local sorted = table.clone(rows)
			local key = if scen.Attack then "Lib" elseif scen.Rpc then "RpcP50Ms" else "TrafficKBps"
			table.sort(sorted, function(a, b)
				local function tier(row)
					return if row.Invalid or (row.LossPct or 0) > 0 then 2 elseif row.LossPct == nil then 1 else 0
				end
				if tier(a) ~= tier(b) then
					return tier(a) < tier(b)
				end
				local x, y = a[key], b[key]
				if x == nil then
					return false
				end
				if y == nil then
					return true
				end
				return x < y
			end)
			local text = `\n== {scen.Label} {scen.Id}: {scen.Title} (sorted by {key}) ==\n{Report.Table(
				Report.ColumnsFor(scen.Label),
				sorted
			)}`
			print(text)
			if EchoNow then
				Capture.Echo(text)
			end
		end
	end
end

-- Stall recovery --------------------------------------------------------------

local Guard = { Rule = Stall.Rule(Config.Stall) }

--- Emit a Result and leaderboard row for the stalled pair or a pair left unrun.
function Guard.Result(turn: Turn, scen: Scenarios.Scenario, note: string, fields: { [string]: any })
	local adapter = turn.Adapter
	if fields.NotRun and excludedResult(turn.Round, adapter, scen) then
		return
	end
	local st = LibStates[adapter.Name]
	local flags = {
		Calibration = if adapter.Calibration then true else nil,
		StallTest = if adapter.StallTest then true else nil,
	}
	-- Interrupted setup can leave client capabilities unknown.
	if fields.NotRun and st and st.Ok then
		local missing = Scenarios.Missing(scen, st.Caps, st.ClientCaps)
		if adapter.Calibration and scen.Attack then
			table.insert(missing, "a calibration entry (Adapters/CpuCalibration): no security suite")
		end
		if #missing > 0 then
			local notAdapted = scen.NotAdapted == true and not adapter.Calibration and not adapter.StallTest
			Report.Emit({
				Type = "Result",
				Round = turn.Round,
				Lib = adapter.Name,
				Version = adapter.Version,
				Kind = adapter.Kind,
				Scenario = scen.Id,
				Label = scen.Label,
				Supported = false,
				Missing = missing,
				NotAdapted = if notAdapted then true else nil,
				Calibration = flags.Calibration,
				StallTest = flags.StallTest,
			})
			emitRow(scen, {
				Lib = adapter.Name,
				Round = turn.Round,
				Note = if notAdapted then "not adapted yet" else "unsupported",
			})
			return
		end
	end
	local players = 0
	for _, p in Participants do
		if st == nil or st.OkPlayers[p] then
			players += 1
		end
	end
	local row = {
		Lib = adapter.Name,
		Round = turn.Round,
		Note = note,
		Invalid = true,
		Stalled = if fields.NotRun then "not run" else "stalled",
		Calibration = flags.Calibration,
		StallTest = flags.StallTest,
	}
	Report.Emit({
		Type = "Result",
		Round = turn.Round,
		Lib = adapter.Name,
		Version = adapter.Version,
		Kind = adapter.Kind,
		Calibration = flags.Calibration,
		StallTest = flags.StallTest,
		Scenario = scen.Id,
		Label = scen.Label,
		Direction = scen.Direction,
		Supported = true,
		Players = players,
		Duration = Scenarios.Seconds(scen),
		RelaxLimits = Config.RelaxLimits,
		Studio = RunService:IsStudio(),
		RunInfo = RunInfo,
		Summary = row,
		Stalled = fields.Stalled,
		NotRun = fields.NotRun,
		StalledIn = fields.StalledIn,
	})
	emitRow(scen, row)
end

-- Match Lineup.Order across resumed runs. Alternate reverses even rounds only when
-- Shuffle is off.
local function backwardsRound(round: number): boolean
	local runRound = (if RunInfo.Resumes then tonumber(RunInfo.Resumes.Round) or 1 else 1) + round - 1
	return not Config.Shuffle and Config.Alternate ~= false and runRound % 2 == 0
end

function Guard.Plan(turn: Turn?): { [string]: any }
	local plan: { [string]: any } = { NotRunLibs = {} }
	if turn == nil then
		for _, a in RunState.Adapters do
			table.insert(plan.NotRunLibs, a.Name)
		end
		return plan
	end
	for i = turn.LibIndex + 1, #turn.Order do
		table.insert(plan.NotRunLibs, turn.Order[i].Name)
	end
	local function quoted(list: { string }): string
		local out = {}
		for _, s in list do
			table.insert(out, string.format("%q", s))
		end
		return "{ " .. table.concat(out, ", ") .. " }"
	end
	-- Use "Security" for the entire group and individual IDs for a subset.
	local group, ids = 0, {}
	for _, s in Scenarios.ById do
		if Scenarios.GroupOf(s) == "Security" and (not s.MultiClient or Config.MinPlayers > 1) then
			group += 1
		end
	end
	for _, s in RunState.Attacks do
		table.insert(ids, s.Id)
	end
	local security = if #ids == group then '"Security"' else quoted(ids)
	local keysNote = if Config.Preset ~= nil
		then "with Preset = nil and the preset's other keys written out: a preset sets Libraries and Scenarios"
		else "the same Preset"
	local lib = turn.Adapter.Name
	local from = RunInfo.Resumes or {}
	local loaded = nil
	if RunState.Loaded then
		local names, all = {}, {}
		for _, a in RunState.Loaded do
			if a.Kind ~= "ColdStart" then
				table.insert(names, a.Name)
			end
		end
		local skip = {}
		for _, n in Config.Skip do
			skip[string.lower(n)] = true
		end
		for _, a in Registry.List do
			if not skip[string.lower(a.Name)] then
				table.insert(all, a.Name)
			end
		end
		loaded = if table.concat(names, ",") == table.concat(all, ",") then '"All"' else quoted(names)
	end
	local function resumes(round: number, after: string?, pass: string?): string
		return `, Config.Resumes = \{ RunId = "{from.RunId or RunInfo.RunId}", Round = {(from.Round or 1) + round - 1}`
			.. (if after then `, After = "{after}"` else "")
			.. (if pass then `, Pass = "{pass}"` else "")
			.. (if loaded then `, Loaded = {loaded}` else "")
			.. " }"
	end
	if turn.Pass ~= nil then
		if #plan.NotRunLibs > 0 then
			local only = #RunState.Regular > 0
			plan.ResumeWith = `Config.StartAfter = "{lib}"`
				.. (if only then `, Config.Scenarios = {security}` else "")
				.. resumes(1, lib, turn.Pass)
			plan.ResumeNote = if only then keysNote else "the same Preset"
		end
		return plan
	end
	local list = if turn.Round > 1 then RunState.Later else nil
	if turn.Part then
		list = {}
		for _, s in turn.List do
			table.insert(list, s.Id)
		end
		-- Group remaining parts by round in the resume instructions.
		plan.NotRunParts, plan.ResumeParts = {}, {}
		local part, rest = turn.Part, nil
		for i = turn.Slot + 1, #RunState.Turns do
			local slot = RunState.Turns[i]
			if slot.Pass or slot.Part == part and slot.Round == (if rest then rest.Round else turn.Round) then
				continue
			end
			if rest == nil or rest.Round ~= slot.Round then
				rest = { Round = slot.Round, Scenarios = {} }
				table.insert(plan.NotRunParts, rest)
			end
			part = slot.Part
			for _, s in slot.List do
				table.insert(rest.Scenarios, s.Id)
			end
		end
		for _, g in plan.NotRunParts do
			table.insert(
				plan.ResumeParts,
				`Config.Rounds = 1, Config.Scenarios = {quoted(g.Scenarios)}{resumes(g.Round)}`
			)
		end
	elseif Config.Repeat > turn.Round then
		plan.NotRunRounds = { turn.Round + 1, Config.Repeat }
	end
	local later = if list and #plan.NotRunLibs > 0 then `, Config.Scenarios = {quoted(list)}` else ""
	if #RunState.Attacks > 0 then
		plan.NotRunSecurity = {}
		for _, a in RunState.Adapters do
			if later ~= "" or not table.find(plan.NotRunLibs, a.Name) then
				table.insert(plan.NotRunSecurity, a.Name)
			end
		end
		plan.ResumeSecurity = `Config.Libraries = {quoted(plan.NotRunSecurity)}, Config.Scenarios = {security}`
			.. resumes(1, nil, "security suite")
		plan.ResumeSecurityNote = keysNote
	end
	if #plan.NotRunLibs > 0 then
		local rounds = if Config.Repeat > 1 then ", Config.Rounds = 1" else ""
		if Config.Shuffle then
			plan.ResumeWith = `Config.Libraries = {quoted(plan.NotRunLibs)}{rounds}{later}{resumes(turn.Round)}`
			plan.ResumeNote = keysNote
		elseif backwardsRound(turn.Round) then
			-- List libraries forwards because the resumed run reverses them again.
			local forwards = table.clone(plan.NotRunLibs)
			for i = 1, #forwards // 2 do
				forwards[i], forwards[#forwards + 1 - i] = forwards[#forwards + 1 - i], forwards[i]
			end
			plan.ResumeWith = `Config.Libraries = {quoted(forwards)}{rounds}{later}{resumes(turn.Round)}`
			plan.ResumeNote = keysNote
		else
			plan.ResumeWith = `Config.StartAfter = "{lib}"{rounds}{later}{resumes(turn.Round, lib)}`
			plan.ResumeNote = if later ~= "" then keysNote else "the same Preset"
		end
	end
	return plan
end

--- List the work a stall leaves unrun for the log.
function Guard.Unrun(info: { [string]: any }): { string }
	local unrun = {}
	if #info.NotRunLibs > 0 then
		local libs = table.concat(info.NotRunLibs, ", ")
		table.insert(
			unrun,
			if info.Pass and #RunState.Regular > 0
				then `the security suite of {libs} (they ran the other scenarios)`
				else libs
		)
	end
	if info.NotRunRounds then
		local first, last = info.NotRunRounds[1], info.NotRunRounds[2]
		table.insert(
			unrun,
			(if first == last then `round {first}` else `rounds {first}-{last}`)
				.. " of every library"
				.. (if RunState.Later then ` ({table.concat(RunState.Later, ", ")})` else "")
		)
	end
	for _, part in info.NotRunParts or {} do
		table.insert(unrun, `{table.concat(part.Scenarios, ", ")} of every library in round {part.Round}`)
	end
	if info.NotRunSecurity then
		table.insert(unrun, `the security suite of {table.concat(info.NotRunSecurity, ", ")}`)
	end
	return unrun
end

function Guard.Where(turn: Turn?): string
	return if turn == nil then "no library's turn" elseif turn.Scenario then turn.Scenario else "its setup"
end

--- Identify the work under observation when a stall begins outside a library turn.
function Guard.OutsideOf(streak: Stall.Streak): { [string]: any }?
	local onset = streak.Onset or CurrentTurn or RunState.Outside
	return if onset and onset.Outside then onset else nil
end

--- Record the stalled pair and the rest of the pass. Include the security suite when
--- requested.
function Guard.Records(turn: Turn, streak: Stall.Streak, info: { [string]: any }, security: boolean)
	local where = Guard.Where(turn)
	local note = Stall.Note(streak.Longest, where)
	local scen = if turn.Scenario then Scenarios.ById[turn.Scenario] else nil
	if scen then
		Guard.Result(turn, scen, note, { Stalled = info })
	else
		Report.Emit({
			Type = "SetupFailed",
			Lib = info.Lib,
			Version = turn.Adapter.Version,
			Side = "Server",
			Error = note,
			Stalled = info,
		})
	end
	local unrun = { NotRun = "stalled the server", StalledIn = where }
	for i = turn.Index + 1, #turn.List do
		Guard.Result(turn, turn.List[i], Stall.NotRunNote(where), unrun)
	end
	-- Security runs once and uses round one.
	if security and turn.Pass == nil and #RunState.Attacks > 0 then
		local securityTurn = table.clone(turn)
		securityTurn.Round, securityTurn.Pass = 1, "security suite"
		for _, attack in RunState.Attacks do
			Guard.Result(securityTurn, attack, Stall.NotRunNote(where), unrun)
		end
	end
end

--- End the batch from the guard callback and emit stall records and resume
--- instructions.
function Guard.EndBatch(streak: Stall.Streak, turn: Turn?, info: { [string]: any })
	if RunState.Stalled then
		return
	end
	local lib = info.Lib
	local outside = if turn then nil else Guard.OutsideOf(streak)
	local where = if outside then outside.Where else Guard.Where(turn)
	for key, value in if outside and outside.Ran then { NotRunLibs = {} } else Guard.Plan(turn) do
		info[key] = value
	end
	RunState.Stalled = info
	if turn then
		Guard.Records(turn, streak, info, true)
	elseif outside and outside.Adapter then
		Report.Emit({
			Type = "SetupFailed",
			Lib = lib,
			Version = outside.Adapter.Version,
			Side = "Server",
			Error = Stall.Note(streak.Longest, where),
			Stalled = info,
		})
	end
	local frame = string.format("%.1f", streak.Longest)
	local reason = if lib
		then `{lib} stalled the server (frame {frame} s) in {where}`
		elseif outside then `the server stalled (frame {frame} s) in {where}`
		else `the server stalled (frame {frame} s) before any library's turn`
	local warning = `[Bench] stall guard: {reason}: {streak.Frames} frames on end longer than {Guard.Rule.Frame} s, `
		.. `{string.format("%.1f", streak.Seconds)} s in all. The batch ends here: the stalling library keeps running `
		.. "every frame, so every later measurement would be invalid"
	warn(warning)
	Capture.Echo(warning, Enum.MessageType.MessageWarning)
	local unrunText = Guard.Unrun(info)
	if #unrunText > 0 then
		log("stall guard: not run in this batch: " .. table.concat(unrunText, "; "))
	end
	local function note(text: string?): string
		return if text then ` ({text})` else ""
	end
	if info.ResumeWith then
		log(
			`stall guard: resume with {info.ResumeWith}{note(info.ResumeNote)} to run `
				.. (
					if info.Pass and #RunState.Regular > 0
						then `the security suite of the libraries after {lib}`
						elseif Config.Shuffle then `the libraries round {info.Round} did not reach`
						elseif
							Config.Repeat > 1 and not info.Pass
						then `the libraries after {lib} in round {info.Round}`
						else `the libraries after {lib}`
				)
		)
	elseif lib and not outside then
		log(`stall guard: no library came after {lib} in this pass: no StartAfter line`)
	end
	for _, with in info.ResumeParts or {} do
		log(`stall guard: and with {with} (with Preset = nil and the preset's other keys written out)`)
	end
	if info.ResumeSecurity then
		log(
			`stall guard: and with {info.ResumeSecurity}{note(info.ResumeSecurityNote)} to run the security suite of `
				.. `{table.concat(info.NotRunSecurity, ", ")} (Config.StartAfter skips them)`
		)
	end
	local text = `Run ended early: {reason}.` .. (if info.ResumeWith then ` Resume with {info.ResumeWith}.` else "")
	status(text)
	-- Start sending the final log from the guard callback so the turns thread need not
	-- survive the stall.
	task.spawn(function()
		Logs.EndEarly(reason)
		Logs.Finish()
	end)
	printTables()
	local progress = RunState.Progress
	if progress then
		progress(if turn then turn.Round else 1, #RunState.Adapters, nil, true)
	end
	broadcast("Done", { Stalled = info })
	Native.Flush()
	Replies.Done({
		EndedEarly = reason,
		Stalled = info,
		Stalls = RunInfo.Stalls,
		Native = { LoadOrder = Native.Load, Failures = RunInfo.Native.Failures },
	})
	status(text)
	task.defer(function()
		Logs.Deliver(true)
		RunService.PreSimulation:Wait()
		Logs.Deliver(true)
	end)
end

--- Close the abandoned pair on both peers. The original thread may be dead, so resume
--- after the stalled library on a fresh thread.
function Guard.Recovered(recovery: { [string]: any })
	local turn: Turn, info = recovery.Turn, recovery.Info
	local lib, where = turn.Adapter.Name, Guard.Where(turn)
	RunState.StalledIn[lib] = where
	local stalls = RunInfo.Stalls or {}
	RunInfo.Stalls = stalls
	-- A reader looking for the first Scenario key must find the record's own. Use Where
	-- for the stall.
	table.insert(stalls, {
		Lib = lib,
		Where = where,
		Round = info.Round,
		Pass = info.Pass,
		FrameS = info.FrameS,
		LongSeconds = info.LongSeconds,
		RecoverS = info.RecoverS,
		Hook = info.Hook,
	})
	Guard.Records(turn, recovery.Streak, info, false)
	for _, window in OpenWindows do
		pcall(window.Stop, window)
	end
	table.clear(OpenWindows)
	Measure.RecvUnbind()
	ValidationReceivers = nil
	Active.Epoch, Active.WarmEpoch = -1, -1
	Active.Drift = nil
	NativeWatch.SetDuring(nil)
	broadcast("Abort", {})
	-- A stall can interrupt another library's setup. That setup cannot safely run
	-- twice.
	local current = CurrentTurn
	local cut = if current and current.Adapter ~= turn.Adapter then LibStates[current.Adapter.Name] else nil
	if current and cut and not cut.Ok and cut.Error == nil then
		cut.Error = `setup cut short when {lib} stalled the server`
		Report.Emit({ Type = "SetupFailed", Lib = current.Adapter.Name, Side = "Server", Error = cut.Error })
	end
	RunState.Next = turn.Slot + 1
	RunState.Done = 0
	for i = 1, turn.Slot do
		RunState.Done += #RunState.Turns[i].List
	end
	log(
		`stall guard: the server recovered {info.RecoverS} s after {lib} stalled it in {where}. The run goes on `
			.. `without {lib} (its later tests read "not run"); every result from here on was measured after a stall`
	)
	status(`{lib} stalled the server in {where}; the server recovered and the run goes on without it`)
	EchoNow = false
	Report.Echo = nil
	task.defer(Logs.Deliver)
	task.spawn(RunState.Continue :: any)
end

--- Check once per frame for recovery on the signal that detected the stall.
function Guard.Recovery(recovery: { [string]: any })
	local state: Stall.Recovery = recovery.State
	local outcome = Stall.Recover(state, os.clock())
	if outcome == nil or (outcome and Security.Draining()) then
		return
	end
	RunState.Recovery = nil
	local info = recovery.Info
	info.Recovered = outcome
	info.RecoverS = Measure.Round(state.Last - state.Since, 3)
	info.RecoverFrames, info.RecoverLongFrames = state.Frames, state.Long
	if outcome then
		Guard.Recovered(recovery)
		return
	end
	log(
		`stall guard: the server did not recover: {state.Long} of its {state.Frames} frames in {info.RecoverS} s were `
			.. `longer than {Guard.Rule.Frame} s`
	)
	Guard.EndBatch(recovery.Streak, recovery.Turn, info)
end

--- A timeout can kill every script resumed after the stalled callback. The guard must
--- act without waiting for the turns thread.
function Guard.Trip(streak: Stall.Streak, signal: RBXScriptSignal, guard: string)
	EchoNow = true
	Report.Echo = function(line: string)
		Capture.Echo(line)
	end
	RunState.Armed = false
	local thread = RunState.Thread
	RunState.Thread = nil
	if thread and thread ~= coroutine.running() and coroutine.status(thread) ~= "dead" then
		pcall(task.cancel, thread)
	end
	Replies.CloseAll()
	-- Stop harness and client sends. The library may still run its own callbacks.
	stopSending()
	ActiveApi = nil
	Active.Counting = false
	Active.Lib = nil
	Active.Phase = "Stalled"
	TagLib = nil
	broadcast("Pause", {})
	local outside = Guard.OutsideOf(streak)
	local turn: Turn? = if outside then nil else streak.Onset or CurrentTurn
	local info: { [string]: any } = {
		Lib = if turn then turn.Adapter.Name elseif outside and outside.Adapter then outside.Adapter.Name else nil,
		Outside = if outside then outside.Where else nil,
		Scenario = if turn then turn.Scenario else nil,
		Phase = if turn and turn.Scenario then streak.OnsetPhase else nil,
		Round = if turn then turn.Round else nil,
		Pass = if turn then turn.Pass else nil,
		FrameS = Measure.Round(streak.Longest, 3),
		LongFrames = streak.Frames,
		LongSeconds = Measure.Round(streak.Seconds, 3),
		Rule = Guard.Rule,
		Guard = guard,
	}
	if turn == nil or not Guard.Rule.Continue then
		Guard.EndBatch(streak, turn, info)
		return
	end
	local lib = turn.Adapter.Name
	local st = LibStates[lib]
	local drop = if st and st.Api then st.Api.DropQueued else nil
	local asked = `{lib} has no DropQueued`
	if type(drop) == "function" then
		-- A yielding hook must leave the guard callback free to run.
		local ok: boolean?, err: any = nil, nil
		task.spawn(function()
			ok, err = pcall(drop)
		end)
		info.Hook = if ok then "DropQueued" elseif ok == nil then "DropQueued yielded" else `DropQueued failed: {err}`
		asked = if ok then `{lib} was asked to drop what it had queued` else `{lib}'s {info.Hook}`
	end
	local current = CurrentTurn
	if current and current.Pass and current.Scenario then
		Security.Abort()
	end
	RunState.Recovery = {
		State = Stall.Recovering(Guard.Rule, os.clock()),
		Signal = signal,
		Streak = streak,
		Turn = turn,
		Info = info,
	}
	local text = `{lib} stalled the server (frame {string.format("%.1f", streak.Longest)} s) in {Guard.Where(turn)}`
	local warning = `[Bench] stall guard: {text}: {streak.Frames} frames on end longer than {Guard.Rule.Frame} s, `
		.. `{string.format("%.1f", streak.Seconds)} s in all. {asked}; the run goes on without it once the frames stay `
		.. `normal for {Guard.Rule.Settle} s, and the batch ends if they have not within {Guard.Rule.Recover} s`
	warn(warning)
	Capture.Echo(warning, Enum.MessageType.MessageWarning)
	status(`{text}: waiting up to {Guard.Rule.Recover} s for the server to recover`)
	task.defer(Logs.Deliver)
end

--- Watch two frame signals because a script timeout can kill later callbacks on the
--- same signal.
function Guard.On(signal: RBXScriptSignal, name: string)
	local guard = Stall.New(Guard.Rule)
	signal:Connect(function()
		local recovery = RunState.Recovery
		if recovery or not RunState.Armed then
			Stall.Reset(guard)
			if recovery and recovery.Signal == signal then
				Guard.Recovery(recovery)
			end
			return
		end
		local streak = Stall.Frame(guard, os.clock(), CurrentTurn or RunState.Outside, Active.Phase)
		if streak then
			Guard.Trip(streak, signal, name)
		end
	end)
end
Guard.On(RunService.PreSimulation, "PreSimulation")
Guard.On(RunService.Heartbeat, "Heartbeat")

local function preload(adapters: { any })
	for _, adapter in adapters do
		if type(adapter.Preload) == "function" then
			TagLib = adapter.Name
			local ok, err = Measure.BracketAround(adapter.Name, function()
				return callWithTimeout(Config.SetupTimeout, adapter.Preload, makeContext(adapter))
			end)
			TagLib = nil
			if ok then
				log(`preloaded {adapter.Name} (must exist before players join)`)
			else
				warn(`[Bench] {adapter.Name} preload failed: {err}`)
			end
		end
	end
end

-- Create Config.TargetCount anchored parts before anyone joins so they replicate
-- outside measurements. A persistent Model keeps S10 targets from streaming out.
local function createTargets()
	local needed = false
	for _, scen in Scenarios.Selected() do
		needed = needed or scen.Targets == true
	end
	if not needed or workspace:FindFirstChild(Payloads.TARGET_FOLDER) then
		return
	end
	local model = Instance.new("Model")
	model.Name = Payloads.TARGET_FOLDER
	pcall(function()
		(model :: any).ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	end)
	for i = 1, Config.TargetCount do
		local part = Instance.new("Part")
		part.Name = Payloads.TargetName(i)
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.Size = Vector3.new(2, 2, 2)
		part.Position = Vector3.new(-40 + (i - 1) * 4, 3, 40)
		part.Parent = model
	end
	model.Parent = workspace
	log(`created {Config.TargetCount} target parts in Workspace.{Payloads.TARGET_FOLDER} (S10)`)
end

-- Format each realm's Stats probe on one Output line.
local function probeLine(name: string, probe: any): string
	if type(probe) ~= "table" then
		return `{name}: none`
	end
	local covers = probe.HeartbeatCovers
	local function yes(entry)
		return if type(entry) ~= "table" or entry.Covered == nil
			then "?"
			elseif entry.Covered then `yes (+{entry.DeltaMs} ms)`
			else `no (+{entry.DeltaMs} ms)`
	end
	local coverText = if type(covers) == "table"
		then `Stats.HeartbeatTime covers {covers.BurnMs} ms burned in Heartbeat {yes(covers.Heartbeat)}, PostSimulation {yes(
			covers.PostSimulation
		)}, a deferred thread {yes(covers.Deferred)}`
		else "Stats.HeartbeatTime not readable"
	local sources = if type(probe.CpuSources) == "table" then table.concat(probe.CpuSources, ", ") else ""
	return `{name}: {coverText}; CPU counters: {if sources ~= "" then sources else "none"}; StatsItems readable {probe.ItemsReadable or 0} of {probe.ItemsSeen or 0}`
end

-- Show each position's verdict and milliseconds per burn for each repeat. A dash means
-- too few pairs.
local SPAN_LABELS = {
	PreSimulation = "PreSimulation",
	PostSimulation = "PostSimulation",
	Heartbeat = "Heartbeat",
	Deferred = "deferred once",
	DeferredTwice = "deferred twice",
	Wait = "task.wait",
	Remote = "remote handler",
}
local SPAN_CLIENT_TIMEOUT = 90

local function spanLine(name: string, probe: any): string
	if type(probe) ~= "table" then
		return `{name}: no span calibration came back`
	end
	if probe.Error then
		return `{name}: span calibration failed ({probe.Error})`
	end
	local positions = if type(probe.Positions) == "table" then probe.Positions else {}
	local parts = {}
	for _, position in Measure.SPAN_POSITIONS do
		local entry = positions[position]
		local label = SPAN_LABELS[position] or position
		if type(entry) ~= "table" or type(entry.ReadingsMs) ~= "table" then
			table.insert(parts, `{label} ?`)
		else
			local readings = {}
			for _, r in entry.ReadingsMs do
				table.insert(readings, if type(r) == "number" then string.format("%.2f", r) else "-")
			end
			local verdict = if entry.Covered == true then "yes" elseif entry.Covered == false then "no" else "?"
			table.insert(parts, `{label} {verdict} ({table.concat(readings, " / ")} ms)`)
		end
	end
	local verdict = if probe.Complete == true
		then "complete (its span CPU summaries can rank)"
		else `partial (not confirmed inside: {probe.Missing or "?"})`
	local recv = probe.Recv
	local recvText = ""
	if type(recv) == "table" then
		local readings = {}
		for _, r in (if type(recv.ReadingsMs) == "table" then recv.ReadingsMs else {}) :: { any } do
			table.insert(readings, if type(r) == "number" then string.format("%.2f", r) else "-")
		end
		recvText = `; receive span: harness {recv.PerBatchUs or "?"} us per batch + {recv.PerCallUs or "?"} us per call, `
			.. `Remote burn read ({table.concat(readings, " / ")} ms), `
			.. (
				if recv.Complete == true
					then "complete (shown beside the CPU totals, never ranked)"
					else `partial ({recv.Why or "?"})`
			)
	end
	return `{name}: {probe.BurnMs or "?"} ms burns inside the frame span: {table.concat(parts, ", ")}; {verdict}{recvText}`
end

-- Time every library in the same frames, varying send order and keeping members of a
-- code family apart.

local LockstepSettings, LockstepIssue = Lockstep.Settings(Config.Lockstep)

local function lockstepTimed(label: string, fn: (...any) -> (), ...: any): (number, boolean, any)
	Step.Timing, Step.Nested = true, 0
	local t0 = os.clock()
	if PROFILE then
		debug.profilebegin(label)
	end
	local ok, err = pcall(fn, ...)
	if PROFILE then
		debug.profileend()
	end
	local spent = os.clock() - t0
	Step.Timing = false
	return spent, ok, err
end

-- Each participant needs a separate table with identical Bools or Mixed values.
local function fresh(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy = table.clone(value)
	for k, v in copy do
		if type(v) == "table" then
			copy[k] = fresh(v)
		end
	end
	return copy
end

-- Count ticks that follow a simulated library flush. A late tick gives that library a
-- different starting condition.
local function lockstepAudit()
	local signal = if Tick.Order then Tick.Order.Signal else "Heartbeat"
	local at = -1
	local audit = { Late = 0, Ticks = 0 }
	local conn = ((RunService :: any)[signal] :: RBXScriptSignal):Connect(function()
		at = Measure.SpanFrame()
	end)
	function audit.Tick()
		audit.Ticks += 1
		if at == Measure.SpanFrame() then
			audit.Late += 1
		end
	end
	function audit.Stop(caseId: string): number
		conn:Disconnect()
		if audit.Late > 0 then
			warn(
				`[Bench] lockstep {caseId}: the tick ran after a library's own {signal} callback in {audit.Late} of `
					.. `{audit.Ticks} frames (Tick:Rebind did not put it first); this case's numbers are not fair`
			)
		end
		return audit.Late
	end
	return audit
end

local function lockstepCase(scen: Scenarios.Scenario, entries: { any }, settings: Lockstep.Settings)
	local kind = scen.ServerMessage :: string
	local fnName = "Send" .. kind
	local sides: { Lockstep.Side } = {}
	local flushes: { () -> () } = {}
	local controlIndex: number? = nil
	for _, entry in entries do
		local adapter = entry.Adapter
		local fn = entry.Api[fnName]
		if type(entry.Api.Flush) == "function" then
			table.insert(flushes, entry.Api.Flush)
		end
		if type(fn) ~= "function" then
			log(`lockstep {scen.Id}: {adapter.Name} has no {fnName}, so it sits this case out`)
			continue
		end
		local family = if type(adapter.Family) == "string" then adapter.Family else adapter.Name
		local side = Lockstep.NewSide(adapter.Name, family, false, fn, `Bench/{adapter.Name}/Lockstep`)
		side.Kernel = entry.Kernel
		table.insert(sides, side)
		if adapter.Name == settings.Control then
			controlIndex = #sides
		end
	end
	if settings.Probes then
		for _, probe in Lockstep.Probes(kind) do
			table.insert(sides, Lockstep.NewSide(probe.Name, probe.Name, true, probe.Fn, `Bench/Probe/{probe.Name}`))
		end
	end
	local families = {}
	for i, side in sides do
		families[i] = side.Family
	end
	local n = #sides
	local epoch = nextEpoch()
	local world = if kind == "Entities" then Payloads.NewWorld(Config.Seed + epoch, Config.EntityCount) else nil
	local static = if world and scen.Moving == false then Payloads.Entities(world, epoch) else nil
	local rate = scen.ServerRate or 0
	local interval = if rate == math.huge or rate <= 0 then 0 else 1 / rate
	local total = settings.Warmup + settings.Seconds
	local schedule = Schedule.New(rate, total + 1)
	local rng = Random.new(Config.Seed * 31 + epoch)
	local orderRng = Random.new()
	local manyIndex = 1
	local spentNow = table.create(n, 0)
	local cycle: { number } = {}
	local cyclePos = 1
	local lastFamily: string? = nil
	local frames = 0
	local started = os.clock()
	local finished = false
	local onePerFrame = settings.Order == "OnePerFrame"

	local audit = lockstepAudit()
	Tick:Rebind()
	Measure.SpanRebind()

	local function send(
		i: number,
		position: number,
		measuring: boolean,
		framePayload: any,
		index: number,
		value: number
	)
		local side = sides[i]
		local spent, ok, err
		if kind == "Many" then
			spent, ok, err = lockstepTimed(side.Label, side.Fn, index, epoch, value)
		elseif kind == "Entities" then
			local payload = static or Payloads.Entities(world :: any, epoch)
			spent, ok, err = lockstepTimed(side.Label, side.Fn, payload)
		else
			local payload = fresh(framePayload)
			spent, ok, err = lockstepTimed(side.Label, side.Fn, payload)
		end
		spentNow[i] = 0
		if not ok then
			side.Errors += 1
			side.LastError = string.sub(tostring(err), 1, 200)
		elseif measuring then
			local us = spent * 1e6
			spentNow[i] = us
			table.insert(if position == 1 then side.First else side.Rest, us)
		end
	end

	LockstepFrame = function(dt: number, frameDt: number)
		local elapsed = os.clock() - started
		if elapsed >= total then
			finished = true
			LockstepFrame = nil
			return
		end
		audit.Tick()
		local measuring = elapsed >= settings.Warmup
		local due = if schedule then Schedule.Due(schedule, dt, frameDt) else 1
		if due > 0 and n > 0 then
			-- All sides send the same values this frame.
			local framePayload: any = nil
			local index, value = 0, 0
			if kind == "Entities" then
				if static == nil then
					Payloads.Step(world :: any, if interval > 0 then interval else dt)
				end
			elseif kind == "Many" then
				index = manyIndex
				manyIndex = manyIndex % Config.ManyEvents + 1
				value = Payloads.ManyValue(rng)
			elseif kind == "Bools" then
				framePayload = Payloads.Bools(rng, Config.BoolCount, epoch)
			else
				framePayload = Payloads.Mixed(rng, epoch)
			end
			if onePerFrame then
				if cyclePos > #cycle then
					cycle = Lockstep.Order(orderRng, families, lastFamily)
					cyclePos = 1
				end
				local i = cycle[cyclePos]
				cyclePos += 1
				lastFamily = families[i]
				send(i, 1, measuring, framePayload, index, value)
			else
				local order = Lockstep.Order(orderRng, families)
				for position, i in order do
					send(i, position, measuring, framePayload, index, value)
				end
				local control = if controlIndex then spentNow[controlIndex] else 0
				if measuring and control > 0 then
					for i, side in sides do
						if i ~= controlIndex and spentNow[i] > 0 then
							table.insert(side.Ratios, spentNow[i] / control)
						end
					end
				end
			end
			if measuring then
				frames += 1
			end
		end
		for _, flush in flushes do
			pcall(flush)
		end
	end
	status(`Lockstep {scen.Id}: {n} sides, {settings.Warmup} s warm-up then {settings.Seconds} s`)
	while not finished do
		task.wait(0.25)
	end
	local tickLate = audit.Stop(scen.Id)
	local controlUs: number? = nil
	if controlIndex then
		local row = Lockstep.Row(sides[controlIndex], settings.Trim, n, nil, settings.Order)
		controlUs = row.Us
	end
	local rows = {}
	for _, side in sides do
		table.insert(rows, Lockstep.Row(side, settings.Trim, n, controlUs, settings.Order))
	end
	Report.Emit({
		Type = "Lockstep",
		Case = scen.Id,
		Label = scen.Label,
		Method = Lockstep.METHOD,
		Order = settings.Order,
		Control = if controlIndex then settings.Control else nil,
		Trim = settings.Trim,
		Seconds = settings.Seconds,
		Frames = frames,
		TickLate = tickLate,
		Sides = rows,
		Sink = Lockstep.Sink(),
	})
	for _, line in Lockstep.Lines(scen.Id, rows, if controlIndex then settings.Control else nil) do
		log(line)
	end
end

-- Subtract Idle from each Frame measurement and report the standard error of the
-- difference.
local function lockstepFrameCase(entries: { any }, settings: Lockstep.Settings)
	local scen = Scenarios.ById[Lockstep.FRAME_SCENARIO]
	assert(scen and scen.ServerMessage == "Entities", `lockstep Frame needs {Lockstep.FRAME_SCENARIO}`)
	local sides: { Lockstep.Side } = {}
	local flushes: { () -> () } = {}
	for _, entry in entries do
		local adapter = entry.Adapter
		local fn = entry.Api.SendEntities
		if type(entry.Api.Flush) == "function" then
			table.insert(flushes, entry.Api.Flush)
		end
		if type(fn) ~= "function" then
			log(`lockstep Frame: {adapter.Name} has no SendEntities, so it sits this case out`)
			continue
		end
		local family = if type(adapter.Family) == "string" then adapter.Family else adapter.Name
		local side = Lockstep.NewSide(adapter.Name, family, false, fn, `Bench/{adapter.Name}/LockstepFrame`)
		side.Kernel = entry.Kernel
		table.insert(sides, side)
	end
	local idle = Lockstep.NewSide("Idle", "Idle", true, function() end, "Bench/Probe/Idle")
	table.insert(sides, idle)
	local families = {}
	for i, side in sides do
		families[i] = side.Family
	end
	local epoch = nextEpoch()
	local world = Payloads.NewWorld(Config.Seed + epoch, Config.EntityCount)
	local rate = scen.ServerRate or 20
	local interval = 1 / rate
	local total = settings.Warmup + settings.FrameSeconds
	local schedule = Schedule.New(rate, total + 1)
	local orderRng = Random.new()
	local cycle: { number } = {}
	local cyclePos = 1
	local lastFamily: string? = nil
	local owner: Lockstep.Side? = nil
	local ownerFrame = 0
	local periods = 0
	local started = os.clock()
	local finished = false
	local audit = lockstepAudit()
	Tick:Rebind()
	Measure.SpanRebind()
	Measure.SpanWatch(function(frame: number, ms: number)
		local side = owner
		if side then
			Lockstep.FrameSample(side, frame - ownerFrame, ms * 1000)
		end
	end)
	LockstepFrame = function(dt: number, frameDt: number)
		local elapsed = os.clock() - started
		if elapsed >= total then
			finished = true
			owner = nil
			LockstepFrame = nil
			return
		end
		audit.Tick()
		local measuring = elapsed >= settings.Warmup
		if schedule and Schedule.Due(schedule, dt, frameDt) > 0 then
			-- Build every due payload in the frame but outside the timer, whoever sends
			-- it.
			Payloads.Step(world, interval)
			local payload = Payloads.Entities(world, epoch)
			if cyclePos > #cycle then
				cycle = Lockstep.Order(orderRng, families, lastFamily)
				cyclePos = 1
			end
			local side = sides[cycle[cyclePos]]
			cyclePos += 1
			lastFamily = side.Family
			-- Time Idle's empty call exactly like each send. Its SendUs measures the
			-- timer's own cost.
			local spent, ok, err = lockstepTimed(side.Label, side.Fn, payload)
			if not ok then
				side.Errors += 1
				side.LastError = string.sub(tostring(err), 1, 200)
			elseif measuring then
				table.insert(side.Send, spent * 1e6)
			end
			owner = if measuring then side else nil
			ownerFrame = Measure.SpanFrame()
			if measuring then
				periods += 1
			end
		end
		for _, flush in flushes do
			pcall(flush)
		end
	end
	status(`Lockstep Frame: {#sides} sides, {settings.Warmup} s warm-up then {settings.FrameSeconds} s`)
	while not finished do
		task.wait(0.25)
	end
	-- Let the watcher see the last period's frames.
	task.wait()
	Measure.SpanWatch(nil)
	local tickLate = audit.Stop(Lockstep.FRAME)
	local idleRow = Lockstep.FrameRow(idle, settings.Trim, nil)
	local rows = {}
	for _, side in sides do
		table.insert(rows, Lockstep.FrameRow(side, settings.Trim, idleRow))
	end
	Report.Emit({
		Type = "Lockstep",
		Class = "Frame",
		Case = Lockstep.FRAME,
		Label = `Frame: {scen.Label}, the whole server frame`,
		Method = Lockstep.FRAME_METHOD,
		Order = "OnePerFrame",
		Trim = settings.Trim,
		Seconds = settings.FrameSeconds,
		Frames = periods,
		TickLate = tickLate,
		Sides = rows,
		Sink = Lockstep.Sink(),
	})
	for _, line in Lockstep.FrameLines(rows) do
		log(line)
	end
end

local function runLockstep(adapters: { any }, settings: Lockstep.Settings)
	local entries = {}
	for libIndex, adapter in adapters do
		log(`lockstep: setting up {libIndex} / {#adapters}: {adapter.Name}`)
		NativeWatch.SetDuring(adapter.Name)
		local st = setupLibrary(adapter)
		NativeWatch.SetDuring(nil)
		TagLib = nil
		Native.Flush()
		if st.Api and st.Ok then
			table.insert(entries, { Adapter = adapter, Api = st.Api, Kernel = st.Kernel })
		else
			log(`lockstep: {adapter.Name} is not measured (setup failed: {st.Error or "?"})`)
		end
	end
	for _, caseId in settings.Cases do
		if caseId == Lockstep.FRAME then
			local ok, err = xpcall(lockstepFrameCase, debug.traceback, entries, settings)
			LockstepFrame = nil
			Measure.SpanWatch(nil)
			Native.Flush()
			if not ok then
				warn(`[Bench] lockstep Frame crashed: {err}`)
				Report.Emit({ Type = "Error", Scenario = caseId, Error = tostring(err) })
			end
			continue
		end
		local scen = Scenarios.ById[caseId]
		local kind = if scen then scen.ServerMessage else nil
		if scen == nil or kind == nil or not Lockstep.KINDS[kind] then
			warn(
				`[Bench] lockstep: {caseId} is not a lockstep case (a scenario whose server sends Entities, Bools, Mixed or Many)`
			)
			Report.Emit({ Type = "Lockstep", Case = caseId, Error = "not a lockstep case" })
			continue
		end
		local ok, err = xpcall(lockstepCase, debug.traceback, scen, entries, settings)
		LockstepFrame = nil
		Native.Flush()
		if not ok then
			warn(`[Bench] lockstep {caseId} crashed: {err}`)
			Report.Emit({ Type = "Error", Scenario = caseId, Error = tostring(err) })
		end
	end
end

local function main()
	if LockstepIssue then
		-- Invalid lockstep settings must never start a regular run that could take
		-- hours.
		warn(`[Bench] {LockstepIssue}; nothing to run`)
		status(LockstepIssue .. "; nothing to run")
		broadcast("Done", {})
		Replies.Done({})
		return
	end
	createTargets()
	-- Include ballast in early setup so libraries that need an empty server start as
	-- they do in a full run.
	local early = selectedAdapters()
	preload(if Config.LoadAll and not LockstepSettings then loadOrder(early) else early)

	local waited = 0
	while waited < Config.PlayerWaitTimeout do
		local n = 0
		for p in Ready do
			if p.Parent == Players then
				n += 1
			end
		end
		if n >= Config.MinPlayers then
			break
		end
		waited += task.wait(0.25)
	end
	for p in Ready do
		if p.Parent == Players then
			table.insert(Participants, p)
		end
	end
	table.sort(Participants, function(a, b)
		return a.Name < b.Name
	end)
	if #Participants == 0 then
		warn("[Bench] no clients loaded; nothing to run")
		return
	end
	local adapters = selectedAdapters()
	local scenarios = Scenarios.Selected()
	local leftOut = #Scenarios.Selected(true, true) - #scenarios
	if leftOut > 0 then
		log(
			`security suite: {leftOut} scenario(s) left out: this run raises limits and the ranked suite runs under `
				.. `shipped ones (Preset = "LiveSecurity" next; Config.SecurityLimits = "raised" runs them here)`
		)
	end
	-- Run security last so a library left busy or disabled by an attack cannot affect a
	-- timed pair.
	local regular, attacks = {}, {}
	for _, s in scenarios do
		table.insert(if s.Attack then attacks else regular, s)
	end
	-- LargePayload runs last for each library regardless of selection order.
	for i, s in regular do
		if s.Id == LAST_SCENARIO then
			table.insert(regular, table.remove(regular, i))
			break
		end
	end
	if Config.Repeat > 1 and Config.LaterRounds then
		RunState.Later = {}
		for _, s in laterRound(regular, 2) do
			table.insert(RunState.Later, s.Id)
		end
	end
	if #scenarios == 0 then
		warn(
			`[Bench] Config.Scenarios selects no scenario (groups: All, {table.concat(Scenarios.GROUPS, ", ")}); nothing to run`
		)
		status("Config.Scenarios selects no scenario; nothing to run")
		broadcast("Done", {})
		Replies.Done({})
		return
	end
	RunInfo.Players = #Participants
	RunInfo.Loading = if LockstepSettings then nil elseif Config.LoadAll then "first" else "turn"
	local loaded = if RunInfo.Loading == "first" then loadOrder(adapters) else nil
	-- Guard.Plan needs the selection even if a stall precedes the first pair.
	RunState.Adapters = adapters
	RunState.Loaded = loaded
	local pingMs = readPings()
	RunInfo.PingMs = if pingMs then Measure.Round(pingMs, 1) else nil
	local network = networkNow()
	RunInfo.Network = network.Network
	RunInfo.Impairment = network
	if network.Note then
		warn(`[Bench] network: {network.Note}`)
	end
	-- The tick measures its frame position at script load.
	local frameOrder = Tick:Await(3)
	RunInfo.TickOrder = if frameOrder then frameOrder.Short else "Heartbeat (frame-order probe did not finish)"
	-- Place span callbacks on the same signal as the tick.
	Measure.SpanOrder(
		if frameOrder then frameOrder.NewestFirst else nil,
		if frameOrder then frameOrder.PostSimulationFirst else nil
	)
	local tickSignal = if frameOrder then frameOrder.Signal else "Heartbeat"
	local okProbe, serverProbe, sources = pcall(Measure.ProbeStats, "Server", tickSignal)
	if okProbe then
		StatSources = sources
		Covers = Measure.Covers(serverProbe, tickSignal)
	else
		serverProbe = { Side = "Server", Error = tostring(serverProbe) }
	end
	local serverWant = Latency.Largest(scenarios, "Server", Scenarios.Seconds)
	local clientWant = Latency.Largest(scenarios, "Client", Scenarios.Seconds)
	Active.SendTimes = Latency.Ready(Active.SendTimes, serverWant)
	for _, p in Participants do
		ArrivalLogs[p] = Latency.Ready(ArrivalLogs[p], clientWant)
		ClientTimes[p] = Latency.Open(ClientTimes[p], "", clientWant)
	end
	log(
		`{#Participants} client(s), {#adapters} libraries, {#scenarios} scenarios, {Config.Repeat} round(s)`
			.. (if RunState.Later then ` (after the first: {table.concat(RunState.Later, ", ")})` else "")
	)
	RunState.Excluded = excludedPairs()
	local left = {}
	for _, a in adapters do
		local ids, names = RunState.Excluded[a.Name] or {}, {}
		for _, s in scenarios do
			if ids[s.Id] then
				table.insert(names, s.Id)
			end
		end
		if #names > 0 then
			table.insert(left, `{a.Name} {table.concat(names, ", ")}`)
		end
	end
	if #left > 0 then
		local what = if LockstepSettings then "it does not apply to the lockstep table" else 'they read "excluded"'
		log(`Config.Exclude: {table.concat(left, "; ")}: {what}`)
	end
	if #attacks > 0 then
		log(
			`security suite: {#attacks} scenario(s) run once, after `
				.. (if #regular > 0 then `every round of the other {#regular}` else "nothing else")
				.. " (an attack can leave a library blocking the attacker or broken for the rest of this server)"
		)
		if Config.Repeat > 1 then
			warn(
				`[Bench] Repeat = {Config.Repeat}: the security scenarios still run once (round 1), after every round `
					.. 'of the others; repeat them with separate runs (Preset = "Security")'
			)
		end
	end
	log(`frame order: {if frameOrder then frameOrder.Text else RunInfo.TickOrder}`)
	log(
		`network: {network.Text}`
			.. (if network.By then ` (recorded by {network.By})` else "")
			.. `; ping {if RunInfo.PingMs then `{RunInfo.PingMs} ms` else "not read"} (the clients' median)`
			.. (if network.Network then `; results labelled "{network.Network}", ranked apart from clean runs` else "")
	)
	log(
		`run {RunInfo.RunId}: Signet source {SOURCE_HASH or "?"} ({SOURCE_HASH_STATUS}), Signet mode {RunInfo.SignetMode}, `
			.. `engine {RunInfo.EngineVersion}, {if RunInfo.Studio then "Studio" else "live server"}`
	)
	task.spawn(Logs.Start)
	Report.Emit({
		Type = "Run",
		FormatVersion = 23,
		EngineVersion = RunInfo.EngineVersion,
		SourceHash = SOURCE_HASH,
		SourceHashStatus = SOURCE_HASH_STATUS,
		SignetMode = RunInfo.SignetMode,
		Rounds = RunInfo.Rounds,
		LaterRounds = RunState.Later,
		Resumes = RunInfo.Resumes,
		RunInfo = RunInfo,
		ValidationMethod = "three full-payload preflight messages with sequence/order checks, before baseline",
		LatencyMethod = Latency.METHOD,
		ScheduleMethod = Schedule.METHOD,
		SpanMethod = Measure.SPAN_METHOD,
		BracketMethod = Measure.BRACKET_METHOD,
		RecvMethod = Measure.RECV_METHOD,
		RemeasureMethod = if Remeasure.Settings(Config) then Remeasure.METHOD else nil,
		Loading = if LockstepSettings
			then nil
			else {
				Mode = RunInfo.Loading,
				Order = if loaded
					then (function()
						local names = {}
						for _, a in loaded do
							table.insert(names, a.Name)
						end
						return names
					end)()
					else nil,
				Ballast = (function()
					local names = {}
					for name in BallastNames do
						table.insert(names, name)
					end
					table.sort(names)
					return if #names > 0 then names else nil
				end)(),
			},
		TickOrder = { Server = if frameOrder then frameOrder.Text else RunInfo.TickOrder, Clients = ClientTickOrders },
		Players = #Participants,
		Libraries = (function()
			local names = {}
			for _, a in adapters do
				table.insert(names, `{a.Name} {a.Version}`)
			end
			return names
		end)(),
		Scenarios = (function()
			if LockstepSettings then
				return table.clone(LockstepSettings.Cases)
			end
			local ids = {}
			for _, list in { regular, attacks } do
				for _, s in list do
					table.insert(ids, s.Id)
				end
			end
			return ids
		end)(),
		Config = Config,
		Studio = RunService:IsStudio(),
		PlaceVersion = game.PlaceVersion,
		JobId = game.JobId,
	})
	Report.Emit({ Type = "StatsProbe", Server = serverProbe, Clients = ClientProbes })
	log(`stats probe: {probeLine("server", serverProbe)}`)
	for name, probe in ClientProbes do
		log(`stats probe: {probeLine(name, probe)}`)
	end
	if LockstepSettings then
		log(
			`lockstep: {#adapters} libraries, cases {table.concat(LockstepSettings.Cases, ", ")}, `
				.. `{LockstepSettings.Order}, {LockstepSettings.Warmup} s + {LockstepSettings.Seconds} s each `
				.. `(the Frame class {LockstepSettings.FrameSeconds} s), `
				.. `control {LockstepSettings.Control or "none"}`
		)
		runLockstep(adapters, LockstepSettings)
		status(
			if Config.Capture
				then "All done. The whole Output follows in the Log panel (and in the sink's files when it runs)"
				else "All done. Paste the Output into bench/tools/lockstep.py for the lockstep table"
		)
		broadcast("Done", {})
		Native.Flush()
		logNative()
		Replies.Done({ Native = { LoadOrder = Native.Load, Failures = RunInfo.Native.Failures } })
		Logs.Finish()
		return
	end
	if Config.OrderProbe > 0 then
		status("Probing the order of two reliable remotes...")
		broadcast("OrderProbe", { Pairs = Config.OrderProbe })
		-- Give clients time to prepare their logs before the first pair.
		task.wait(0.5)
		RemoteOrder.Send(OrderA, OrderB, Participants, Config.OrderProbe, task.wait)
		waitAll(function()
			return ClientOrders
		end, Config.ResultTimeout)
		local orders = {}
		for _, player in Participants do
			orders[player.Name] = ClientOrders[player] or false
			log(`order probe: {player.Name}: {RemoteOrder.Text(ClientOrders[player])}`)
		end
		Report.Emit({
			Type = "OrderProbe",
			Pairs = Config.OrderProbe,
			PerFrame = RemoteOrder.PER_FRAME,
			Clients = orders,
		})
	end
	status("Calibrating the CPU frame span (server)...")
	local pinger = Participants[1]
	local okSpan, serverSpan = pcall(Measure.CalibrateSpan, {
		Side = "Server",
		TickSignal = tickSignal,
		Ping = function(on: boolean, probe: boolean?)
			if pinger.Parent == Players then
				Control:FireClient(
					pinger,
					"SpanPingSend",
					{ On = on, Rate = Measure.SPAN_PING_RATE, Probe = if probe then true else nil }
				)
			end
		end,
		RecvProbe = RecvProbe,
		Control = Control,
		Middle = Config.LoadAll,
	})
	if not okSpan then
		serverSpan = { Side = "Server", Error = tostring(serverSpan) }
	end
	SpanCovers = Measure.SpanCovers(serverSpan, tickSignal)
	status("Calibrating the CPU frame span (clients)...")
	broadcast("SpanCalibrate", {})
	waitAll(function()
		return ClientSpanProbes
	end, SPAN_CLIENT_TIMEOUT)
	for player in SpanPingers do
		stopPinger(player)
	end
	local clientSpans = {}
	for player, probe in ClientSpanProbes do
		clientSpans[player.Name] = probe
	end
	Report.Emit({ Type = "SpanProbe", Method = Measure.SPAN_METHOD, Server = serverSpan, Clients = clientSpans })
	log(`span probe: {spanLine("server", serverSpan)}`)
	for _, player in Participants do
		log(`span probe: {spanLine(player.Name, clientSpans[player.Name])}`)
	end
	if Config.LoadAll then
		status("Setting up every library before the first pair...")
		loadAll(loaded :: { any })
	end
	if Config.CallProbe > 0 then
		watchOutside("the call probe before the first pair")
		Active.Probe = "CallProbe"
		status("Timing one remote call (server)...")
		local server = CallProbe.Run(CallProbe.ServerVariants(CallRemote, Participants[1]), Config.CallProbe)
		status("Timing one remote call (clients)...")
		broadcast("CallProbe", { Seconds = Config.CallProbe })
		waitAll(function()
			return ClientCalls
		end, Config.ResultTimeout + CallProbe.ClientBound(Config.CallProbe))
		local clients = {}
		for _, player in Participants do
			clients[player.Name] = ClientCalls[player] or false
		end
		Report.Emit({
			Type = "CallProbe",
			Method = CallProbe.METHOD,
			Players = #Participants,
			Server = server,
			Clients = clients,
		})
		Active.Probe = nil
		watchOutside(nil)
		for name, v in server do
			log(`call probe: server {name}: {CallProbe.Line(v)}`)
		end
		for _, player in Participants do
			for name, v in ClientCalls[player] or {} do
				log(`call probe: {player.Name} {name}: {CallProbe.Line(v)}`)
			end
		end
	end
	task.wait(Config.StartDelay)

	-- Send progress only between pairs to keep it outside measurement.
	local progressTotal = 0
	local progressStart = os.clock()
	local function progress(round: number, libIndex: number, lib: string?, finished: boolean?, pass: string?)
		local elapsed = os.clock() - progressStart
		local done = RunState.Done
		local turn = CurrentTurn
		local part = if turn and lib and not pass then turn.Part else nil
		local plan = if turn
				and lib
				and not pass
				and (part or round > 1 and RunState.Later)
			then Guard.Plan(turn)
			else nil
		local ids = nil
		if turn and part then
			ids = {}
			for _, s in turn.List do
				table.insert(ids, s.Id)
			end
		end
		broadcast("Progress", {
			Done = done,
			Total = progressTotal,
			Round = round,
			Rounds = Config.Repeat,
			Pass = pass,
			Part = part,
			Scenarios = ids,
			LibIndex = libIndex,
			Libs = #adapters,
			Lib = lib,
			Finished = finished,
			SecondsLeft = if done > 0 then elapsed / done * (progressTotal - done) else nil,
			Resume = if plan
				then {
					With = plan.ResumeWith,
					Parts = plan.ResumeParts,
					Note = plan.ResumeNote,
					Security = plan.ResumeSecurity,
					SecurityNote = plan.ResumeSecurityNote,
					SecurityOf = if plan.NotRunSecurity then table.concat(plan.NotRunSecurity, ", ") else nil,
				}
				else nil,
		})
	end
	-- Plan the regular rounds in run order before the single security pass.
	local turns: { Turn } = {}
	local function addTurns(round: number, order: { any }, list: { Scenarios.Scenario }, pass: string?, part: string?)
		for libIndex, adapter in order do
			table.insert(turns, {
				Adapter = adapter,
				Scenario = nil,
				Index = 0,
				List = list,
				Round = round,
				Pass = pass,
				Part = part,
				Order = order,
				LibIndex = libIndex,
				Slot = #turns + 1,
			})
		end
	end
	local function orderOf(round: number): { any }
		local order = table.clone(adapters)
		if Config.Shuffle then
			local rng = Random.new(Config.Seed + round)
			for i = #order, 2, -1 do
				local j = rng:NextInteger(1, i)
				order[i], order[j] = order[j], order[i]
			end
		elseif backwardsRound(round) then
			for i = 1, #order // 2 do
				order[i], order[#order + 1 - i] = order[#order + 1 - i], order[i]
			end
		end
		return order
	end
	if #regular > 0 and Config.ByScenario then
		local once, cells, last = byScenario(regular)
		if #once > 0 then
			addTurns(1, orderOf(1), once, nil, "measured once")
		end
		for round = 1, Config.Repeat do
			for _, s in cells do
				addTurns(round, orderOf(round), { s }, nil, s.Id)
			end
		end
		if last then
			-- A stall in the last scenario cannot cost the library another scenario.
			local later = Config.LaterRounds
			local times = if later == nil or table.find(later, last.Id) then Config.Repeat else 1
			for round = 1, times do
				addTurns(round, orderOf(round), { last }, nil, last.Id)
			end
		end
	elseif #regular > 0 then
		for round = 1, Config.Repeat do
			local list = laterRound(regular, round)
			if #list > 0 then
				addTurns(round, orderOf(round), list, nil)
			end
		end
	end
	if #attacks > 0 then
		addTurns(1, adapters, attacks, "security suite")
	end
	for _, slot in turns do
		progressTotal += #slot.List
	end
	RunState.Progress, RunState.Turns = progress, turns
	RunState.Regular, RunState.Attacks = regular, attacks

	-- Wait one frame after changing turns so the stall guard cannot charge the next
	-- library's work to the previous one.
	local function turnStarts(): boolean
		task.wait()
		return RunState.Thread == coroutine.running()
	end

	-- Set up each library on first use and reuse that setup on later passes.
	local function runLibrary(slot: Turn)
		local adapter, list, round, pass = slot.Adapter, slot.List, slot.Round, slot.Pass
		local libIndex = slot.LibIndex
		CurrentTurn = slot
		log(
			`library {libIndex} / {#slot.Order} ({pass or `round {round} / {Config.Repeat}`}`
				.. `{if slot.Part then `, {slot.Part}` else ""}): {adapter.Name}`
		)
		progress(round, libIndex, adapter.Name, nil, pass)
		if not turnStarts() then
			return
		end
		-- Skip setup after a stall or when every test in this pass is excluded.
		local stalledIn = RunState.StalledIn[adapter.Name]
		local excluded = RunState.Excluded[adapter.Name]
		local skip = stalledIn ~= nil
		if not skip and excluded then
			skip = true
			for _, scen in list do
				skip = skip and excluded[scen.Id] == true
			end
		end
		if skip then
			for _, scen in list do
				if stalledIn then
					local unrun = { NotRun = "stalled the server", StalledIn = stalledIn }
					Guard.Result(slot, scen, Stall.NotRunNote(stalledIn), unrun)
				else
					excludedResult(round, adapter, scen)
				end
			end
			RunState.Done += #list
			return
		end
		NativeWatch.SetDuring(adapter.Name)
		if pass == nil then
			Measure.BracketTurn(adapter.Name, Config.Repeat > 1 or Config.ByScenario)
			broadcast("Turn", { Lib = adapter.Name })
		end
		local st = setupLibrary(adapter, false, AtTurnWhy[adapter.Name])
		if st.Api and st.Ok then
			for i, scen in list do
				if RunState.Thread ~= coroutine.running() then
					return
				end
				admitRejoins(st)
				local turn = table.clone(slot)
				turn.Scenario, turn.Index = scen.Id, i
				CurrentTurn = turn
				progress(round, libIndex, adapter.Name, nil, pass)
				if not turnStarts() then
					return
				end
				local ok, err = xpcall(runScenario, debug.traceback, round, st, scen)
				Native.Flush()
				RunState.Done += 1
				if not ok then
					warn(`[Bench] {adapter.Name}/{scen.Id} crashed: {err}`)
					Report.Emit({
						Type = "Error",
						Lib = adapter.Name,
						Round = round,
						Scenario = scen.Id,
						Error = tostring(err),
					})
					stopSending()
					Active.Counting = false
					task.wait(Config.Quiet)
				end
			end
		else
			for _, scen in list do
				if not excludedResult(round, adapter, scen) then
					emitRow(scen, { Lib = adapter.Name, Note = "setup failed" })
				end
			end
			RunState.Done += #list
		end
		ActiveApi = nil
		Active.Lib = nil
		TagLib = nil
		NativeWatch.SetDuring(nil)
		Native.Flush()
	end

	-- The guard watches every turn. After recovery it starts the remaining turns on a
	-- fresh thread.
	local function runTurns()
		local thread = coroutine.running()
		RunState.Thread = thread
		RunState.Armed = true
		while RunState.Thread == thread do
			local slot = RunState.Turns[RunState.Next]
			if slot == nil then
				break
			end
			RunState.Next += 1
			if slot.Pass and Security.HaltedBy() and not RunState.StalledIn[slot.Adapter.Name] then
				for _, scen in slot.List do
					if not excludedResult(1, slot.Adapter, scen) then
						Security.Skip(1, slot.Adapter, scen)
					end
				end
				RunState.Done += #slot.List
				progress(1, slot.LibIndex, slot.Adapter.Name, nil, slot.Pass)
				continue
			end
			runLibrary(slot)
		end
		if RunState.Thread ~= thread then
			return
		end
		RunState.Armed = false
		CurrentTurn = nil
		local stalls = RunInfo.Stalls
		if stalls then
			local names = {}
			for _, stall in stalls do
				table.insert(names, `{stall.Lib} in {stall.Where}`)
			end
			log(
				`stall guard: this run went on after {#stalls} stall(s) ({table.concat(names, ", ")}); every result `
					.. "measured after one says so (RunInfo.Stalls)"
			)
		end
		-- New labels could affect measured windows. After the last pair, time one
		-- MicroProfiler label before and after adding Config.LabelProbe names.
		if Config.LabelProbe > 0 then
			watchOutside("the label probe after the last turn", nil, true)
			Active.Probe = "LabelProbe"
			local server = LabelProbe.Run(Config.LabelProbe, "Server")
			broadcast("LabelProbe", { Made = Config.LabelProbe })
			waitAll(function()
				return ClientLabels
			end, Config.ResultTimeout + LabelProbe.ClientBound(Config.LabelProbe))
			Active.Probe = nil
			watchOutside(nil)
			local clients = {}
			for _, player in Participants do
				clients[player.Name] = ClientLabels[player] or false
			end
			Report.Emit({
				Type = "LabelProbe",
				Method = LabelProbe.METHOD,
				ProfilerLabels = Config.ProfilerLabels,
				Server = server,
				Clients = clients,
			})
			log(`label probe: server: {LabelProbe.Line(server)}`)
			for _, player in Participants do
				log(`label probe: {player.Name}: {LabelProbe.Line(ClientLabels[player])}`)
			end
		end
		status(
			if Config.Capture
				then "All done. The whole Output follows in the Log panel (and in the sink's files when it runs)"
				else "All done. Paste the Output into bench/tools/collect.py for tables"
		)
		printTables()
		progress(Config.Repeat, #adapters, nil, true)
		broadcast("Done", {})
		Native.Flush()
		logNative()
		Replies.Done({
			Stalls = stalls,
			Native = { LoadOrder = Native.Load, Failures = RunInfo.Native.Failures },
		})
		Logs.Finish()
	end
	RunState.Continue = runTurns
	runTurns()
end

task.spawn(main)
