--!nonstrict
-- Drives client sends, records deliveries and reports client measurements for each
-- phase the server opens.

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
local StateSync = require(Shared:WaitForChild("StateSync"))
local Report = require(Shared:WaitForChild("Report"))
local ControlModule = require(Shared:WaitForChild("Control"))
local CallProbe = require(Shared:WaitForChild("CallProbe"))
local LabelProbe = require(Shared:WaitForChild("LabelProbe"))
local Registry = require(Bench:WaitForChild("Adapters"))
local NativeWatch = require(Shared:WaitForChild("NativeWatch"))
NativeWatch.Start(game:GetService("LogService"), function(name: string): string?
	local adapter = Registry.Find(name)
	return if adapter then adapter.Name else nil
end)
local Gui = require(script:WaitForChild("Gui"))
local LogPanel = require(script:WaitForChild("LogPanel"))
local Theme = require(script:WaitForChild("Theme"))
local Lineup = require(script:WaitForChild("Lineup"))
local Attacker = require(script:WaitForChild("Attacker"))

local Control = ControlModule.Get()
local RecvProbe = ControlModule.GetProbe()
local OrderA, OrderB = ControlModule.GetOrder()
local CallRemote = ControlModule.GetCall()
CallRemote.OnClientEvent:Connect(function() end)
local ClockWindows: { [string]: number } = {}
local PROFILE = Config.ProfilerLabels
local LocalPlayer = Players.LocalPlayer
-- Before Hello the Stats probe identifies readable counters, the frame rate cap and
-- whether HeartbeatTime covers the tick signal and deferred threads.
local Probe: { [string]: any }? = nil
local StatSources: { Measure.StatSource } = {}
local Covers: Measure.Covers = {}
local SpanCovers: Measure.SpanCovers = {}
local TickSignal = "Heartbeat"
local StopPings: (() -> ())? = nil
local Step, BeginStep = Measure.NewStep()

-- The panel needs scenario counts for each pass. Server progress messages correct the
-- order predicted by Runner/Lineup.
local Board = if Config.ShowGui
	then Gui.new({
		Config = Config,
		Studio = RunService:IsStudio(),
		Counts = (function(): { Regular: number, Security: number, Later: number }
			local ok, list = pcall(Scenarios.Selected)
			local regular, security, later = 0, 0, 0
			for _, s in if ok then list else {} do
				if s.Attack then
					security += 1
				else
					regular += 1
					if not Config.LaterRounds or table.find(Config.LaterRounds, s.Id) then
						later += 1
					end
				end
			end
			return { Regular = regular, Security = security, Later = later }
		end)(),
		Lineup = function(round: number, pass: string?): { string }
			return Lineup.Order(Config, Registry, round, pass)
		end,
	})
	else nil

-- Roblox disconnects a player after 20 minutes without input, and no game script can
-- send input for them (VirtualUser and VirtualInputManager refuse game scripts).
if not RunService:IsStudio() then
	local UserInputService = game:GetService("UserInputService")
	local banner = Instance.new("ScreenGui")
	banner.Name = "BenchIdleWarning"
	banner.ResetOnSpawn = false
	banner.DisplayOrder = 20
	banner.Enabled = false
	banner.AutoLocalize = false
	Theme.Insets(banner)
	local label = Theme.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 12),
		Size = UDim2.fromOffset(560, 52),
		BackgroundColor3 = Color3.fromRGB(150, 40, 40),
		BackgroundTransparency = 0,
		Font = Theme.Font.Bold,
		TextSize = 16,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = Color3.fromRGB(255, 255, 255),
	}, banner)
	Theme.Padding(label, 6, 12, 6, 12)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = label
	local ping = Instance.new("Sound")
	ping.SoundId = "rbxasset://sounds/electronicpingshort.wav"
	ping.Volume = 0.6
	ping.Parent = banner
	banner.Parent = LocalPlayer:WaitForChild("PlayerGui")
	LocalPlayer.Idled:Connect(function(seconds: number)
		if seconds < 600 then
			return
		end
		label.Text =
			`Idle for {math.floor(seconds / 60)} min. Roblox disconnects idle players at 20 min: move the mouse or press a key.`
		banner.Enabled = true
		if Board then
			Board:SetIdle(math.floor(seconds / 60))
		end
		if seconds >= 900 then
			ping:Play()
		end
	end)
	local function active()
		if banner.Enabled then
			banner.Enabled = false
			if Board then
				Board:SetIdle(nil)
			end
		end
	end
	UserInputService.InputBegan:Connect(active)
	UserInputService.InputChanged:Connect(active)
end
local function status(text: string)
	if Board then
		Board:SetStatus(text)
	end
end
-- Update only the phase text and colour after the handler finishes its own work.
local function phase(kind: string, lib: string?, scenario: string?, seconds: number?)
	if Board then
		Board:SetPhase(kind, lib, scenario, nil, seconds)
	end
end

local Libs: { [string]: { Api: any, Ok: boolean, Error: string?, First: boolean? } } = {}

local StateClient: StateSync.Client? = nil
for _, scen in Scenarios.Selected(true) do
	if scen.State then
		StateClient = StateSync.NewClient(Config)
		break
	end
end
local StateLogs: { [string]: any } = {}

local Active = {
	Lib = nil :: string?,
	Api = nil :: any,
	Scenario = nil :: Scenarios.Scenario?,
	-- Handlers.Pair records the latest announcement here.
	Pair = nil :: { Lib: string, Scenario: string, Key: string, Id: number, Round: number }?,
	Epoch = -1,
	WarmEpoch = -1,
	Counting = false,
	Received = 0,
	Late = 0,
	Other = 0,
	Corrupt = 0,
	Validation = nil,
	ValidationEcho = nil,
	ValidationSendErrors = 0,
	ValidationSending = false,
	HandlerCpu = Measure.NewCpu(),
	-- The CPU summary splits handler time by the part of the frame where it ran.
	HandlerIn = Measure.NewHandlerIn(),
	Sending = false,
	SendEpoch = -1,
	Sent = 0,
	SendErrors = 0,
	LastSendError = nil :: string?,
	SendCpu = Measure.NewCpu(),
	FlushCpu = Measure.NewCpu(),
	SendNested = 0,
	FlushNetCpu = Measure.NewCpu(),
	-- The tick includes payload construction, timed sends and the manual flush.
	TickCpu = Measure.NewCpu(),
	WindowFlushCpu = Measure.NewCpu(),
	Drift = nil :: Measure.Drift?,
	BaseDrift = nil :: { [string]: any }?,
	FlushErrors = 0,
	MeasuringSends = false,
	-- A nil schedule means the client sends every frame or never sends.
	Schedule = nil :: Schedule.Schedule?,
	Rng = Random.new(Config.Seed + 7),
	Pool = {} :: { Instance },
	ManyIndex = 1,
	RpcRunning = false,
	RpcGen = 0,
	RpcLatency = {} :: { number },
	RpcCompleted = 0,
	RpcFailed = 0,
	RpcTimeouts = 0,
	RpcLastError = nil :: string?,
	SendTimes = Latency.Ready(nil, Latency.Largest(Scenarios.List, "Client", Scenarios.Seconds)) :: Latency.Log?,
	Arrivals = Latency.Ready(nil, Latency.Largest(Scenarios.List, "Server", Scenarios.Seconds)) :: Latency.Log?,
	ServerTimes = Latency.Open(nil, "", Latency.Largest(Scenarios.List, "Server", Scenarios.Seconds)) :: Latency.Inbox?,
	SendLabel = "Bench/Send",
	RecvLabel = "Bench/Recv",
	FrameLabel = "Bench/Idle",
	Base = nil :: Measure.Baseline?,
	BaseThread = nil :: thread?,
	-- Warmup closes the network baseline if sampling has yet to finish.
	BaseNet = nil :: Measure.NetReads?,
	-- Opening Baseline clears the ID of the pair waiting for traffic to settle.
	SettleId = nil :: number?,
	-- A settle wait that ends after Quiet opens must send no reply.
	QuietOpenKey = nil :: string?,
	-- The CPU summary needs baseline frame samples including tick time.
	BaseFrames = nil :: Measure.FrameSampler?,
	BaseWindow = nil :: Measure.Window?,
	InMeasure = false,
	Seconds = Config.Duration,
	QuietFrames = nil :: Measure.FrameSampler?,
	QuietWindow = nil :: Measure.Window?,
	QuietNet = nil :: Measure.NetReads?,
	QuietKey = nil :: string?,
	Pending = nil :: any,
	Frames = nil :: Measure.FrameSampler?,
	Net = nil :: Measure.NetMeter?,
	Peak = nil :: Measure.PeakTracker?,
	MemA = nil :: Measure.MemorySnapshot?,
}

local function resetCounters()
	Active.Received = 0
	Active.Late = 0
	Active.Other = 0
	Active.Corrupt = 0
	Active.HandlerCpu = Measure.NewCpu()
	Active.HandlerIn = Measure.NewHandlerIn()
	Active.Sent = 0
	Active.SendErrors = 0
	Active.LastSendError = nil
	Active.SendCpu = Measure.NewCpu()
	Active.FlushCpu = Measure.NewCpu()
	Active.SendNested = 0
	Active.FlushNetCpu = Measure.NewCpu()
	Active.RpcLatency = {}
	Active.RpcCompleted = 0
	Active.RpcFailed = 0
	Active.RpcTimeouts = 0
	Active.RpcLastError = nil
end

-- Receive hooks ---------------------------------------------------------------

local function count(name: string, epoch: number?, ok: boolean)
	if Active.Lib ~= name then
		return
	end
	if not ok then
		Active.Corrupt += 1
	elseif Active.Counting and epoch == Active.Epoch then
		Active.Received += 1
	elseif epoch == Active.WarmEpoch then
		Active.Late += 1
	else
		Active.Other += 1
	end
end

-- Stop the handler timer first so logging latency adds nothing to HandlerCpu.
local function logArrival(now: number)
	local arrivals = Active.Arrivals
	if arrivals then
		Latency.Add(arrivals, now)
	end
end

-- Every listener returns the handler time in seconds. A payload check that consumes the
-- delivery before the game sees it returns nil.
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

local function hookClient(name: string, api: any)
	local entityCount = Config.EntityCount
	local boolCount = Config.BoolCount
	if api.OnEntities then
		api.OnEntities(listener(name, function(list): number?
			if Active.Validation and Validation.Record(Active.Validation, "Entities", list) then
				return nil
			end
			local now, before = Latency.Now(), Active.Received
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			local first = type(list) == "table" and list[1]
			local ok = type(first) == "table" and #list == entityCount
			count(name, if ok then first.id else nil, ok)
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.Received ~= before then
				logArrival(now)
			end
			return spent
		end))
	end
	if api.OnBools then
		api.OnBools(listener(name, function(list): number?
			if Active.Validation and Validation.Record(Active.Validation, "Bools", list) then
				return nil
			end
			local now, before = Latency.Now(), Active.Received
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			local ok = type(list) == "table" and #list == boolCount
			count(name, if ok then Payloads.BoolsEpoch(list) else nil, ok)
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.Received ~= before then
				logArrival(now)
			end
			return spent
		end))
	end
	if api.OnMixed then
		api.OnMixed(listener(name, function(value): number?
			if Active.Validation and Validation.Record(Active.Validation, "Mixed", value) then
				return nil
			end
			local now, before = Latency.Now(), Active.Received
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			local ok = type(value) == "table" and type(value.name) == "string" and type(value.settings) == "table"
			count(name, if ok then value.level else nil, ok)
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.Received ~= before then
				logArrival(now)
			end
			return spent
		end))
	end
	if api.OnInventory then
		local items = Config.InventoryItems
		api.OnInventory(listener(name, function(value): number?
			if Active.Validation and Validation.Record(Active.Validation, "Inventory", value) then
				return nil
			end
			local now, before = Latency.Now(), Active.Received
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			local ok = type(value) == "table" and type(value.items) == "table" and #value.items == items
			count(name, if ok then value.rev else nil, ok)
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.Received ~= before then
				logArrival(now)
			end
			return spent
		end))
	end
	if api.OnTargets then
		local targets = Config.TargetCount
		api.OnTargets(listener(name, function(list): number?
			if Active.Validation and Validation.Record(Active.Validation, "Targets", list) then
				return nil
			end
			local now, before = Latency.Now(), Active.Received
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			-- An unresolved Instance arrives as nil. Check every entry.
			local ok = type(list) == "table" and #list == targets
			if ok then
				for i = 1, targets do
					local entry = list[i]
					if type(entry) ~= "table" or typeof(entry.target) ~= "Instance" then
						ok = false
						break
					end
				end
			end
			count(name, if ok then list[1].hp else nil, ok)
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.Received ~= before then
				logArrival(now)
			end
			return spent
		end))
	end
	if api.OnCrowd then
		api.OnCrowd(listener(name, function(rec): number?
			if Active.Validation and Validation.Record(Active.Validation, "Crowd", rec) then
				return nil
			end
			local state = StateClient
			if not state or state.Kind ~= "Crowd" then
				return nil
			end
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			if not StateSync.Crowd(state, rec, Active.Counting) then
				Active.Corrupt += 1
			end
			if PROFILE then
				debug.profileend()
			end
			return os.clock() - t0
		end))
	end
	if api.OnRecords then
		api.OnRecords(listener(name, function(id, rec): number?
			if Active.Validation and type(rec) == "table" and Validation.Record(Active.Validation, "Records", rec) then
				return nil
			end
			local state = StateClient
			if not state or state.Kind ~= "Records" then
				return nil
			end
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			if not StateSync.Record(state, id, rec) then
				Active.Corrupt += 1
			end
			if PROFILE then
				debug.profileend()
			end
			return os.clock() - t0
		end))
	end
	if api.OnMany then
		local events = Config.ManyEvents
		api.OnMany(listener(name, function(index, a, b): number?
			if Active.Validation and Validation.Record(Active.Validation, "Many", { index = index, a = a, b = b }) then
				return nil
			end
			local now, before = Latency.Now(), Active.Received
			local t0 = os.clock()
			if PROFILE then
				debug.profilebegin(Active.RecvLabel)
			end
			local ok = type(index) == "number" and index >= 1 and index <= events and index % 1 == 0
			count(name, a, ok)
			if PROFILE then
				debug.profileend()
			end
			local spent = os.clock() - t0
			if Active.Received ~= before then
				logArrival(now)
			end
			return spent
		end))
	end
end

local function capsOf(api: any): { [string]: boolean }
	local caps = {}
	for k, v in api do
		if type(v) == "function" then
			caps[k] = true
		end
	end
	return caps
end

local function withNative(msg: { [string]: any }): { [string]: any }
	local failures = NativeWatch.Take()
	if #failures > 0 then
		msg.Native = Report.Clean(failures)
	end
	return msg
end

local function setupLibrary(name: string, first: boolean?)
	if Libs[name] then
		local st = Libs[name]
		Control:FireServer(
			"SetupDone",
			withNative({ Lib = name, Ok = st.Ok, Error = st.Error, Caps = if st.Api then capsOf(st.Api) else {} })
		)
		return
	end
	local adapter = Registry.Find(name)
	if not adapter then
		Libs[name] = { Api = nil, Ok = false, Error = "unknown adapter" }
		Control:FireServer("SetupDone", withNative({ Lib = name, Ok = false, Error = "unknown adapter" }))
		return
	end
	NativeWatch.SetDuring(name)
	phase("Setup", name)
	local ctx = {
		Lib = name,
		Bench = Bench,
		Vendor = Bench:WaitForChild("Vendor"),
		Generated = Bench:WaitForChild("Generated"),
		Folder = Bench:WaitForChild("Remotes_" .. name, 10) or Bench,
		Relax = Config.RelaxLimits,
		Config = Config,
		IsServer = false,
		Measuring = function(): boolean
			return Active.InMeasure and Active.Lib == name
		end,
	}
	local t0, ok, res
	-- A library can connect a frame callback on its first listener. Register inside the
	-- library's bracket on both peers so the callback counts towards its time.
	local setupMs, okHook, hookErr = 0, false, nil
	local function setUp()
		t0 = os.clock()
		ok, res = xpcall(adapter.Client, debug.traceback, ctx)
		setupMs = (os.clock() - t0) * 1000
		if ok and type(res) == "table" then
			okHook, hookErr = pcall(hookClient, name, res)
		end
	end
	if first then
		Measure.BracketAround(name, setUp)
	else
		setUp() -- after the turn marker
	end
	if ok and type(res) == "table" then
		if okHook then
			Libs[name] = { Api = res, Ok = true, First = first }
		else
			Libs[name] = { Api = res, Ok = false, Error = "hook: " .. tostring(hookErr) }
		end
	else
		Libs[name] = { Api = nil, Ok = false, Error = tostring(res) }
		warn(`[Bench] {name} client setup failed: {res}`)
	end
	local st = Libs[name]
	Control:FireServer(
		"SetupDone",
		withNative({
			Lib = name,
			Ok = st.Ok,
			Error = st.Error,
			Caps = if st.Api then capsOf(st.Api) else {},
			SetupMs = setupMs,
		})
	)
end

local function sendOne(fn: (...any) -> (), ...: any)
	local sentAt = if Active.MeasuringSends then Latency.Now() else 0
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
	if Active.MeasuringSends then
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

local function tick(dt: number)
	local frameDt = Schedule.Take(FrameClock)
	local api = Active.Api
	if not api then
		return
	end
	BeginStep("Tick")
	local tickStart = os.clock()
	if PROFILE then
		debug.profilebegin(Active.FrameLabel)
	end
	local scen = Active.Scenario
	if Active.Sending and scen and scen.ClientMessage then
		local epoch = Active.SendEpoch
		local plan = Active.Schedule
		local slots = if plan then Schedule.Due(plan, dt, frameDt) elseif scen.ClientRate == math.huge then 1 else 0
		if slots > 0 then
			if scen.BurstSize then
				-- Each S7 slot sends one burst of BurstSize messages in this frame.
				local fn = api.SendSmall
				local rng = Active.Rng
				for _ = 1, slots * scen.BurstSize do
					sendOne(fn, epoch, Payloads.SmallValue(rng))
				end
			elseif scen.Spread then
				-- The S11 rate covers all events together. Cycle through them even when
				-- several fall in one frame.
				local fn = api.SendMany
				local rng = Active.Rng
				local events = Config.ManyEvents
				for _ = 1, slots do
					local index = Active.ManyIndex
					Active.ManyIndex = index % events + 1
					sendOne(fn, index, epoch, Payloads.ManyValue(rng))
				end
			else
				local times = slots * (scen.ClientPerFrame or 1)
				local rng = Active.Rng
				if scen.ClientMessage == "Small" then
					local fn = api.SendSmall
					for _ = 1, times do
						sendOne(fn, epoch, Payloads.SmallValue(rng))
					end
				elseif scen.ClientMessage == "Upload" then
					local fn = api.SendUpload
					for _ = 1, times do
						sendOne(fn, Payloads.Inventory(rng, Config.UploadItems, epoch))
					end
				elseif scen.ClientMessage == "Hit" then
					local fn = api.SendHit
					for _ = 1, times do
						sendOne(fn, Payloads.Hit(Active.Pool, rng, epoch))
					end
				else
					local fn = api.SendMixed
					for _ = 1, times do
						sendOne(fn, Payloads.Mixed(rng, epoch))
					end
				end
			end
		end
	end
	local flush = api.Flush
	local flushNet: number? = nil
	if flush then
		Step.Timing, Step.Nested = true, 0
		local t0 = os.clock()
		local flushed = pcall(flush)
		local spent = os.clock() - t0
		Step.Timing = false
		local net = spent - Step.Nested
		flushNet = net
		if Active.MeasuringSends then
			Measure.AddCpu(Active.FlushCpu, spent)
			Measure.AddCpu(Active.FlushNetCpu, net)
		end
		-- Baseline flush time supplies the idle cost for the CPU summary.
		Measure.AddCpu(Active.WindowFlushCpu, net)
		if not flushed then
			Active.FlushErrors += 1
		end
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
	if Active.Api then
		BeginStep("Other")
	end
end)
RunService.Heartbeat:Connect(function(dt: number)
	Schedule.Beat(FrameClock, dt)
end)
Measure.StartSpan()

Attacker.Init({
	Active = Active,
	Libs = Libs,
	Config = Config,
	Control = Control,
	Scenarios = Scenarios,
	Tick = Tick,
	Status = status,
})

local function startRpc(api: any)
	Active.RpcRunning = true
	Active.RpcGen += 1
	local gen = Active.RpcGen
	local seq = 0
	for w = 1, Config.RpcConcurrency do
		task.spawn(function()
			while Active.RpcRunning and Active.RpcGen == gen do
				seq += 1
				local n = (w * 1000003 + seq) % 4294967296
				local t0 = os.clock()
				local okCall, ok, reply = pcall(api.Echo, n)
				local ms = (os.clock() - t0) * 1000
				if Active.RpcGen ~= gen then
					break
				end
				if okCall and ok and reply == n then
					Active.RpcCompleted += 1
					table.insert(Active.RpcLatency, ms)
				else
					if ms >= Config.RpcTimeout * 1000 * 0.95 then
						Active.RpcTimeouts += 1
					else
						Active.RpcFailed += 1
					end
					Active.RpcLastError = if okCall then `ok={ok} reply={reply}` else tostring(ok)
					-- Back off on instant failures to avoid spinning.
					task.wait(0.05)
				end
				if ms < 0.001 then
					-- A call that returns immediately must still let the frame advance.
					task.wait()
				end
			end
		end)
	end
end

local function stopRpc()
	Active.RpcRunning = false
end

local function labels(lib: string, scenId: string)
	local base = `Bench/{lib}/{scenId}`
	Active.SendLabel = base .. "/Send"
	Active.RecvLabel = base .. "/Recv"
	return base
end

local Handlers = {}

-- Stop at the end of network sampling or at Warmup, whichever comes first. Warmup sends
-- must stay out of the baseline.
local function finishBaseline()
	local baseNet = Active.BaseNet
	if baseNet then
		Active.BaseNet = nil
		baseNet.Open = false
		Active.Base = Active.Base or Measure.BaselineOf(baseNet)
	end
	local sampler = Active.BaseFrames
	if sampler then
		Active.BaseFrames = nil
		Active.BaseWindow = {
			Frames = sampler:Stop(),
			Tick = table.clone(Active.TickCpu),
			Flush = table.clone(Active.WindowFlushCpu),
			Drift = Active.BaseDrift,
		}
	end
end

function Handlers.Turn(msg)
	Measure.BracketTurn(msg.Lib, Config.Repeat > 1 or Config.ByScenario)
end

function Handlers.Setup(msg)
	task.spawn(setupLibrary, msg.Lib, msg.First == true)
end

function Handlers.ValidateStart(msg)
	local st = Libs[msg.Lib]
	local scen = Scenarios.ById[msg.Scenario]
	Active.Lib = msg.Lib
	NativeWatch.SetDuring(msg.Lib)
	Active.Api = if st then st.Api else nil
	Active.Scenario = scen
	Active.FrameLabel = labels(msg.Lib, msg.Scenario) .. "/Validation"
	Active.Counting, Active.Sending = false, false
	Active.Validation = Validation.New(scen.ServerMessage, Config)
	Active.ValidationEcho = Validation.New(if scen.Rpc then "Echo" else nil, Config)
	Active.ValidationSendErrors = 0
	Control:FireServer("ValidationReady", { Key = msg.Key, Ok = st and st.Ok == true })
	phase("Check", msg.Lib, msg.Scenario)
end

function Handlers.ValidateSend(_msg)
	local scen, api = Active.Scenario, Active.Api
	if not scen or not api then
		Active.ValidationSendErrors += 1
		return
	end
	Active.ValidationSending = true
	for sequence = Validation.First, Validation.First + Validation.Count - 1 do
		local ok = pcall(function()
			if scen.ClientMessage then
				Validation.Send(scen.ClientMessage, api, sequence, Config)
			elseif scen.Rpc then
				local succeeded, reply = api.Echo(sequence)
				assert(succeeded, "preflight RPC failed")
				Validation.Record(Active.ValidationEcho, "Echo", reply, sequence)
			end
		end)
		if not ok then
			Active.ValidationSendErrors += 1
		end
		Validation.Pace(scen.ClientMessage, sequence, Config)
	end
	Active.ValidationSending = false
end

function Handlers.ValidateCollect(msg)
	local waited = 0
	while Active.ValidationSending and waited < Config.ResultTimeout / 2 do
		waited += RunService.Heartbeat:Wait()
	end
	local receive, echo = Validation.Finish(Active.Validation), Validation.Finish(Active.ValidationEcho)
	Control:FireServer("ValidationResult", {
		Key = msg.Key,
		Ok = receive.Ok and echo.Ok and Active.ValidationSendErrors == 0,
		Receive = receive,
		Echo = echo,
		SendErrors = Active.ValidationSendErrors,
	})
	Active.Validation, Active.ValidationEcho = nil, nil
	phase("Settle")
end

function Handlers.Pair(msg)
	Active.Pair = {
		Lib = tostring(msg.Lib),
		Scenario = tostring(msg.Scenario),
		Key = tostring(msg.Key),
		Id = msg.Id,
		Round = tonumber(msg.Round) or 1,
	}
end

-- Warn and return nil if a window names a different pair from the latest announcement.
local function pairOf(op: string, id: any): any
	local pair = Active.Pair
	if pair and pair.Id == id then
		return pair
	end
	warn(`[Bench] {op} for pair {id}, not the pair announced ({if pair then pair.Id else "none"})`)
	return nil
end

--- The server waits for SettleDone with this pair's serial before opening Baseline. If
--- Baseline opens first, end the wait without replying.
function Handlers.Settle(msg)
	Active.Drift = if Config.DriftWork then Measure.NewDrift() else nil
	local id = if type(msg) == "table" and type(msg.Id) == "number" then msg.Id else nil
	Active.SettleId = id
	if id == nil then
		return
	end
	local max = if type(msg.Max) == "number" and msg.Max == msg.Max then math.clamp(msg.Max, 0, 30) else 5
	task.spawn(function()
		Measure.Settle(max, function()
			return Active.SettleId ~= id
		end)
		if Active.SettleId == id then
			Control:FireServer("SettleDone", { Id = id })
		end
	end)
end

function Handlers.Baseline(msg)
	local pair = pairOf("Baseline", msg.Id)
	if not pair then
		return
	end
	local st = Libs[pair.Lib]
	Active.Lib = pair.Lib
	Active.Api = if st then st.Api else nil
	Active.Scenario = Scenarios.ById[pair.Scenario]
	Active.Counting = false
	Active.Sending = false
	Active.Validation, Active.ValidationEcho = nil, nil
	Active.FrameLabel = labels(pair.Lib, pair.Scenario) .. "/Baseline"
	Active.Base = nil
	Active.SettleId = nil
	Measure.BracketRebind("Head")
	Tick:Rebind()
	Measure.SpanRebind()
	Measure.BracketRebind("Top")
	Measure.RecvBind(Measure.RecvRemotes(pair.Lib))
	Active.BaseWindow = nil
	-- Drift work stops before the window opens.
	Active.BaseDrift = if Active.Drift then Measure.DriftRecord(Active.Drift) else nil
	Active.Drift = nil
	Active.TickCpu, Active.WindowFlushCpu = Measure.NewCpu(), Measure.NewCpu()
	Active.BaseFrames = Measure.StartFrames(StatSources)
	local baseReads = Measure.NetReads()
	Active.BaseNet = baseReads
	Active.BaseThread = task.spawn(function()
		local base = Measure.Baseline(Config.Baseline, baseReads)
		if Active.BaseNet == baseReads then
			Active.Base = base
		end
		finishBaseline()
	end)
	phase("Baseline", pair.Lib, pair.Scenario)
end

local function clientSchedule(scen: Scenarios.Scenario?, seconds: number): Schedule.Schedule?
	if not scen or not scen.ClientMessage then
		return nil
	end
	local rate = if scen.BurstSize then 1 / math.max(scen.BurstInterval or 1, 1e-3) else scen.ClientRate
	return Schedule.New(rate, seconds, if scen.ClientDither then Config.Seed else nil)
end

function Handlers.Warmup(msg)
	local pair = pairOf("Warmup", msg.Id)
	if not pair then
		return
	end
	finishBaseline()
	Measure.BracketRebind("Head")
	-- Rebind after the library connects its frame handlers to preserve frame order.
	Tick:Rebind()
	Measure.SpanRebind()
	Measure.BracketRebind("Top")
	Measure.RecvBind(Measure.RecvRemotes(pair.Lib))
	Active.WarmEpoch = msg.Epoch
	Active.FrameLabel = labels(pair.Lib, pair.Scenario) .. "/Warmup"
	Active.SendEpoch = msg.Epoch
	Active.Rng = Random.new(Payloads.Seed(Config.Seed + 7, pair.Scenario, pair.Round, false))
	Active.MeasuringSends = false
	local scen = Active.Scenario
	Active.Schedule = clientSchedule(scen, Config.Warmup)
	Active.ManyIndex = 1
	if scen and scen.State and StateClient then
		-- Warmup starts a fresh state stream for each pair.
		StateSync.Reset(StateClient, scen.State, Config)
	end
	if scen and scen.ClientMessage == "Hit" then
		Active.Pool = Payloads.TargetPool(Config.TargetCount, 10)
	end
	if scen and scen.ClientMessage then
		Active.Sending = true
	end
	if scen and scen.Rpc and Active.Api and Active.Api.Echo then
		startRpc(Active.Api)
	end
	phase("Warmup", pair.Lib, pair.Scenario)
end

function Handlers.Pause(_msg)
	Active.Sending = false
	stopRpc()
	Active.FrameLabel = "Bench/Gap"
	phase("Pause")
end

--- After a stall the next pair can run only once all abandoned windows close.
function Handlers.Abort(_msg)
	Active.Sending, Active.Counting, Active.MeasuringSends, Active.InMeasure = false, false, false, false
	stopRpc()
	if StateClient then
		StateSync.Stop(StateClient)
	end
	if Active.BaseThread and coroutine.status(Active.BaseThread) ~= "dead" then
		task.cancel(Active.BaseThread)
	end
	Active.SettleId = nil
	if Active.BaseNet then
		Active.BaseNet.Open = false
		Active.BaseNet = nil
	end
	for _, key in { "BaseFrames", "Frames", "QuietFrames", "Net", "Peak" } do
		local window = (Active :: any)[key]
		if window then
			(Active :: any)[key] = nil
			window:Stop()
		end
	end
	if Active.QuietNet then
		Active.QuietNet.Open = false
	end
	Active.QuietNet, Active.QuietKey, Active.QuietWindow = nil, nil, nil
	Active.BaseWindow, Active.Pending = nil, nil
	Active.Drift = nil
	Active.Validation, Active.ValidationEcho = nil, nil
	Measure.RecvUnbind()
	Active.Api, Active.Lib, Active.Scenario = nil, nil, nil
	Active.FrameLabel = "Bench/Idle"
	NativeWatch.SetDuring(nil)
end

function Handlers.Measure(msg)
	local pair = pairOf("Measure", msg.Id)
	if not pair then
		return
	end
	resetCounters()
	-- Rebind before connecting the meters to keep their order relative to the tick.
	Measure.BracketRebind("Head")
	Tick:Rebind()
	Measure.SpanRebind()
	Measure.BracketRebind("Top")
	Measure.RecvBind(Measure.RecvRemotes(pair.Lib))
	local scen0 = Active.Scenario
	local seconds = if scen0 then Scenarios.Seconds(scen0) else Config.Duration
	Active.Seconds = seconds
	local s2cWant = Latency.Expected(scen0, "Server", seconds)
	Active.SendTimes = Latency.Ready(Active.SendTimes, Latency.Expected(scen0, "Client", seconds))
	Active.Arrivals = Latency.Ready(Active.Arrivals, s2cWant)
	Active.ServerTimes = Latency.Open(Active.ServerTimes, pair.Key, s2cWant)
	Active.Epoch = msg.Epoch
	Active.FrameLabel = labels(pair.Lib, pair.Scenario) .. "/Measure"
	-- Taking a snapshot allocates memory, so take it before the memory reading.
	Active.LibFrames = Measure.Counters(Registry.Find(pair.Lib))
	Active.Counting = true
	Active.MemA = Measure.Memory()
	Active.Peak = Measure.StartPeak()
	Active.TickCpu, Active.WindowFlushCpu = Measure.NewCpu(), Measure.NewCpu()
	Active.Frames = Measure.StartFrames(StatSources)
	local base = Active.Base or { Send = 0, Recv = 0, SendSd = 0, RecvSd = 0, Seconds = 0 }
	Active.Net = Measure.StartNet(base, scen0 ~= nil and scen0.State ~= nil)
	Active.SendEpoch = msg.Epoch
	Active.Rng = Random.new(Payloads.Seed(Config.Seed + 7, pair.Scenario, pair.Round, true))
	Active.MeasuringSends = true
	Active.InMeasure = true
	local scen = Active.Scenario
	Active.Schedule = clientSchedule(scen, seconds)
	Active.ManyIndex = 1
	if scen and scen.ClientMessage then
		Active.Sending = true
	end
	if scen and scen.Rpc and Active.Api and Active.Api.Echo then
		startRpc(Active.Api)
	end
	if scen and scen.State and StateClient then
		StateSync.Start(StateClient, msg.StateSeq)
	end
	phase("Measure", pair.Lib, pair.Scenario, seconds)
end

function Handlers.Stop(_msg)
	Active.Sending = false
	Active.InMeasure = false
	stopRpc()
	if StateClient then
		StateSync.Stop(StateClient)
	end
	if Active.Net then
		Active.Net:MarkMeasureEnd()
	end
	if Active.Frames then
		Active.Frames:MarkMeasureEnd()
	end
	Active.FrameLabel = "Bench/Drain"
	phase("Drain")
end

--- The server sends its measured send times just after Collect.
function Handlers.LatencyTimes(msg)
	Latency.Put(Active.ServerTimes, msg)
end

--- Leaving the S12 area makes the client discard its keyed records.
function Handlers.StateRejoin(msg)
	local state = StateClient
	if state and state.Kind == "Records" and type(msg.T) == "number" then
		StateSync.Rejoin(state, msg.T)
	end
end

--- The server sends S12 send times and hashes just after Collect.
function Handlers.StateLogs(msg)
	if type(msg.Key) == "string" then
		StateLogs[msg.Key] = msg
	end
end

local function emitPending(pending: any)
	if pending.Emitted or not (pending.ResultSent and pending.SpanDone) then
		return
	end
	pending.Emitted = true
	if Config.PrintClientLines then
		Report.Emit({
			Type = "ClientResult",
			Client = LocalPlayer.Name,
			Lib = pending.Lib,
			Scenario = pending.Scenario,
			Key = pending.Key,
			Data = pending.Data,
		})
	end
end

function Handlers.Kept(msg)
	if Config.PrintClientLines then
		Report.Emit({
			Type = "ClientKept",
			Client = LocalPlayer.Name,
			Lib = msg.Lib,
			Scenario = msg.Scenario,
			Key = msg.Key,
			Pair = msg.Pair,
			Attempt = msg.Attempt,
			Attempts = msg.Attempts,
			Realm = msg.Realm,
			Disturbed = msg.Disturbed,
		})
	end
end

-- The client needs server send times for inbound latency. Those arrive after Collect.
-- Send the client's own times before its Result.
local function finishCollect(pair, scen, data)
	local lib = pair.Lib
	local arrivals, serverTimes, sendTimes = Active.Arrivals, Active.ServerTimes, Active.SendTimes
	if scen and scen.State and StateClient then
		-- S12 needs the server's logs for this pair.
		local key = tostring(pair.Key)
		local waited = 0
		while StateLogs[key] == nil and waited < Config.ResultTimeout / 2 do
			waited += task.wait()
		end
		data.State = StateSync.Finish(StateClient, StateLogs[key])
		StateLogs[key] = nil
	end
	if scen and scen.ServerMessage then
		local unordered = Latency.Unordered(Registry.Find(lib), scen, scen.ServerMessage)
		if unordered then
			data.Latency = Latency.Unpaired(`unordered or unreliable delivery: {unordered}`)
		else
			local waited = 0
			while not Latency.Complete(serverTimes) and waited < Config.ResultTimeout / 2 do
				waited += task.wait()
			end
			if Latency.Complete(serverTimes) and arrivals and serverTimes then
				data.Latency = Latency.Pair(serverTimes.Log, arrivals)
			else
				data.Latency = Latency.Unpaired("the server's send times did not arrive")
			end
		end
	end
	if scen and scen.ClientMessage and sendTimes then
		for _, chunk: any in Latency.Pack(sendTimes) do
			chunk.Key = pair.Key
			Control:FireServer("LatencyTimes", chunk)
			task.wait()
		end
	end
	Control:FireServer("Result", withNative({ Key = pair.Key, Data = Report.Clean(data) }))
	local pending = Active.Pending
	if pending and pending.Key == pair.Key then
		pending.ResultSent = true
		emitPending(pending)
	elseif Config.PrintClientLines then
		Report.Emit({
			Type = "ClientResult",
			Client = LocalPlayer.Name,
			Lib = lib,
			Scenario = if scen then scen.Id else nil,
			Key = pair.Key,
			Data = data,
		})
	end
end

function Handlers.Collect(msg)
	local pair = pairOf("Collect", msg.Id)
	if not pair then
		return
	end
	Active.Counting = false
	Active.MeasuringSends = false
	local frames = if Active.Frames then Active.Frames:Stop() else nil
	local window: Measure.Window? = if frames then { Frames = frames, Tick = table.clone(Active.TickCpu) } else nil
	local meter = Active.Net
	local net = if meter then meter:Stop() else nil
	if net then
		Measure.CheckReceive(net, Active.Received + Active.RpcCompleted)
	end
	local peak = if Active.Peak then Active.Peak:Stop() else nil
	local memB = Measure.Memory()
	Active.Frames, Active.Net, Active.Peak = nil, nil, nil
	local scen = Active.Scenario
	local data = {
		-- Include the drain in the counts but divide by the measured seconds alone.
		LibFrames = Measure.CounterRates(Active.LibFrames, Measure.Counters(Registry.Find(pair.Lib)), Active.Seconds),
		-- The library times its own frame work and the client numbers its windows.
		LibClock = (function()
			local clock = Measure.LibClock(Registry.Find(pair.Lib))
			if clock then
				ClockWindows[pair.Lib] = (ClockWindows[pair.Lib] or 0) + 1
				clock.Window = ClockWindows[pair.Lib]
				clock.Fresh = Measure.ClockFresh(clock.Window, Libs[pair.Lib] ~= nil and Libs[pair.Lib].First == true)
			end
			return clock
		end)(),
		Received = Active.Received,
		Late = Active.Late,
		Other = Active.Other,
		Corrupt = Active.Corrupt,
		HandlerCpu = Measure.CpuReport(Active.HandlerCpu, Active.Seconds),
		Sent = Active.Sent,
		SendErrors = Active.SendErrors,
		LastSendError = Active.LastSendError,
		SendCpu = Measure.CpuReport(Active.SendCpu, Active.Seconds),
		FlushCpu = Measure.CpuReport(Active.FlushCpu, Active.Seconds),
		Net = net,
		Frames = frames,
		Memory = if Active.MemA then Measure.MemoryDelta(Active.MemA, memB, peak) else nil,
		Rpc = if scen and scen.Rpc
			then {
				Completed = Active.RpcCompleted,
				Failed = Active.RpcFailed,
				Timeouts = Active.RpcTimeouts,
				LastError = Active.RpcLastError,
				Latency = Measure.Summarize(Active.RpcLatency, 3),
				CallsPerSecond = Measure.Round(Active.RpcCompleted / math.max(Active.Seconds, 1e-6), 2),
			}
			else nil,
	}
	local base = Active.BaseWindow
	if window then
		data.Baseline = if base then Measure.WindowRecord(base) else nil
		data.Cpu = Measure.CpuSummary({
			Duration = Active.Seconds,
			Send = Active.SendCpu,
			SendNested = Active.SendNested,
			Flush = Active.FlushNetCpu,
			Handler = Active.HandlerCpu,
			HandlerIn = Active.HandlerIn,
			Window = window,
			Baseline = base,
			Covers = Covers,
			Client = true,
			FramerateCap = if Probe then Probe.FramerateCap else nil,
		})
		data.StatsDeltas = Measure.StatsDeltas(base, window)
	end
	local handlerIn = {}
	for part, cpu in Active.HandlerIn :: any do
		handlerIn[part] = table.clone(cpu)
	end
	Active.Pending = {
		Key = pair.Key,
		Lib = pair.Lib,
		Scenario = if scen then scen.Id else nil,
		Data = data,
		Window = window,
		Base = base,
		Seconds = Active.Seconds,
		-- QuietCollect needs the meter to calculate idle traffic across both idle
		-- windows.
		NetMeter = meter,
		Inputs = {
			Send = Active.SendCpu,
			SendNested = Active.SendNested,
			Flush = table.clone(Active.FlushNetCpu),
			Handler = table.clone(Active.HandlerCpu),
			HandlerIn = handlerIn,
		},
		ResultSent = false,
		SpanDone = false,
		Emitted = false,
	}
	task.spawn(finishCollect, pair, scen, data)
	Active.FrameLabel = "Bench/Quiet"
	phase("Collect")
end

--- Hold Quiet reads until the settle wait ends. Closing the window also ends the wait.
function Handlers.QuietSettle(msg)
	if Active.BaseNet then
		Active.BaseNet.Open = false
		Active.BaseNet = nil
	end
	if Active.QuietNet then
		Active.QuietNet.Open = false
	end
	local max = if type(msg.Max) == "number" and msg.Max == msg.Max then math.clamp(msg.Max, 0, 30) else 5
	local reads = Measure.NetReads()
	reads.Hold = true
	Active.QuietNet = reads
	local pair = pairOf("QuietSettle", msg.Id)
	local key = if pair then pair.Key else nil
	Active.QuietKey = key
	Active.QuietOpenKey = nil
	local id = msg.Id
	task.spawn(function()
		local seconds = Measure.Settle(max, function()
			return not reads.Open
		end)
		reads.SettleS = seconds
		reads.Hold = false
		-- The server waits for every client before opening the window.
		if reads.Open and key ~= nil and Active.QuietKey == key and Active.QuietOpenKey ~= key then
			Control:FireServer("QuietSettleDone", { Id = id })
		end
	end)
	phase("Settle")
end

-- Ignore threads left over from earlier pairs. The span CPU summary needs this Quiet
-- window's frame samples, including tick and flush time.
local function finishQuiet(sampler: Measure.FrameSampler?)
	if sampler and Active.QuietFrames == sampler then
		Active.QuietFrames = nil
		Active.QuietWindow =
			{ Frames = sampler:Stop(), Tick = table.clone(Active.TickCpu), Flush = table.clone(Active.WindowFlushCpu) }
	end
end

function Handlers.Quiet(msg)
	local pair = pairOf("Quiet", msg.Id)
	local key = if pair then pair.Key else nil
	if Active.QuietFrames then
		Active.QuietFrames:Stop()
	end
	-- QuietSettle holds this pair's reads until the client's wait ends.
	local reads = Active.QuietNet
	if not (reads and reads.Open and key ~= nil and Active.QuietKey == key) then
		if reads then
			reads.Open = false
		end
		reads = Measure.NetReads()
	end
	if Active.Lib then
		Measure.RecvBind(Measure.RecvRemotes(Active.Lib))
	end
	Active.TickCpu, Active.WindowFlushCpu = Measure.NewCpu(), Measure.NewCpu()
	local sampler = Measure.StartFrames(StatSources)
	Active.QuietFrames = sampler
	Active.QuietWindow = nil
	Active.QuietNet = reads
	Active.QuietKey = key
	Active.QuietOpenKey = key
	Active.FrameLabel = "Bench/Quiet"
	task.spawn(function()
		Measure.Baseline(Config.Quiet, reads)
		finishQuiet(sampler)
	end)
	phase("Quiet")
end

function Handlers.QuietCollect(msg)
	local pair = pairOf("QuietCollect", msg.Id)
	if not pair then
		return
	end
	finishQuiet(Active.QuietFrames)
	Measure.RecvUnbind()
	local quiet: Measure.Window? = Active.QuietWindow
	Active.QuietWindow = nil
	local reads = Active.QuietNet
	if reads then
		reads.Open = false
	end
	reads = if Active.QuietKey == pair.Key then reads else nil -- this pair's reads only
	Active.QuietNet, Active.QuietKey = nil, nil
	local pending = Active.Pending
	-- Result uses only the first idle window. Recalculate Net with both windows.
	local net = if pending and pending.Key == pair.Key then pending.Data.Net else nil
	if net and reads and pending.NetMeter then
		pending.NetMeter:Idle(net, Measure.BaselineOf(reads), Measure.QuietMin(Config.Quiet))
		net.QuietSettleS = if reads.SettleS then Measure.Round(reads.SettleS, 2) else nil
	end
	if not (pending and pending.Key == pair.Key and pending.Window) then
		Control:FireServer("SpanResult", withNative({ Key = pair.Key, Net = if net then Report.Clean(net) else nil }))
		return
	end
	local inputs = pending.Inputs
	local span = Measure.SpanCpuSummary({
		Duration = pending.Seconds,
		Send = inputs.Send,
		SendNested = inputs.SendNested,
		Flush = inputs.Flush,
		Handler = inputs.Handler,
		HandlerIn = inputs.HandlerIn,
		Window = pending.Window,
		Baseline = pending.Base,
		Quiet = quiet,
		Covers = SpanCovers,
		Client = true,
		FramerateCap = if Probe then Probe.FramerateCap else nil,
	})
	pending.Data.SpanCpu = span
	pending.Data.Quiet = if quiet then Measure.WindowRecord(quiet) else nil
	Control:FireServer(
		"SpanResult",
		withNative({
			Key = pair.Key,
			SpanCpu = Report.Clean(span),
			Quiet = Report.Clean(pending.Data.Quiet),
			Net = if net then Report.Clean(net) else nil,
		})
	)
	pending.SpanDone = true
	emitPending(pending)
	phase("Save")
end

-- The server requests span calibration before the first pair. Wait for the client to
-- load and its traffic to settle first.
local OrderLog: RemoteOrder.Log? = nil

local function orderArrived(remote: string, n: any)
	local log = OrderLog
	if log ~= nil and type(n) == "number" and RemoteOrder.Arrive(log, remote, n) then
		OrderLog = nil
		Control:FireServer("OrderProbe", RemoteOrder.Report(log))
	end
end

OrderA.OnClientEvent:Connect(function(n)
	orderArrived("A", n)
end)
OrderB.OnClientEvent:Connect(function(n)
	orderArrived("B", n)
end)

function Handlers.OrderProbe(msg)
	if type(msg.Pairs) == "number" then
		OrderLog = RemoteOrder.NewLog(msg.Pairs)
	end
end

function Handlers.SpanCalibrate(_msg)
	task.spawn(function()
		if not game:IsLoaded() then
			game.Loaded:Wait()
		end
		Measure.Settle(5)
		local ok, probe = pcall(Measure.CalibrateSpan, {
			Side = "Client",
			TickSignal = TickSignal,
			Ping = function(on: boolean, bursts: boolean?)
				Control:FireServer("SpanPingMe", { On = on, Probe = if bursts then true else nil })
			end,
			RecvProbe = RecvProbe,
			Control = Control,
			Middle = Config.LoadAll,
		})
		if not ok then
			probe = { Side = "Client", Error = tostring(probe) }
		end
		SpanCovers = Measure.SpanCovers(probe, TickSignal)
		Control:FireServer("SpanProbe", Report.Clean(probe))
	end)
	phase("Calibrate")
end

function Handlers.CallProbe(msg)
	task.spawn(function()
		local seconds = tonumber(msg.Seconds) or 2
		Control:FireServer("CallProbe", Report.Clean(CallProbe.Run(CallProbe.ClientVariants(CallRemote), seconds)))
	end)
	phase("Calibrate")
end

--- Send the client's label probe result after the last pair.
function Handlers.LabelProbe(msg)
	task.spawn(function()
		local made = tonumber(msg.Made) or 1000
		Control:FireServer("LabelProbe", Report.Clean(LabelProbe.Run(made, "Client")))
	end)
end

function Handlers.SpanPingSend(msg)
	if StopPings then
		StopPings()
		StopPings = nil
	end
	if msg.On == true and msg.Probe == true then
		StopPings = Measure.StartPinger(function()
			RecvProbe:FireServer()
		end, tonumber(msg.Rate) or Measure.SPAN_PING_RATE, Measure.RECV_BURSTS)
	elseif msg.On == true then
		StopPings = Measure.StartPinger(function()
			Control:FireServer("SpanPing")
		end, tonumber(msg.Rate) or Measure.SPAN_PING_RATE)
	end
end

--- The Remote calibration runs inside the client's remote event handler.
function Handlers.SpanPing(_msg)
	Measure.SpanRemoteBurn()
end

--- Each attack step can yield, so give it a separate thread.
function Handlers.Attack(msg)
	task.spawn(Attacker.Handle, msg)
end

function Handlers.Row(msg)
	if Board then
		Board:AddRow(msg.Scenario, msg.Label, msg.Title, msg.Row)
	end
end

-- Keep the server's lines in arrival order after every pair. Log can combine them with
-- local Output even if the server stops responding.
local LogHeld = Capture.NewHeld()
local Run = {
	Heard = os.clock(), -- last server message time
	Started = false,
	Busy = false,
	Ended = nil :: string?, -- server reason or Capture.SILENT_REASON
	EarlyEnd = nil :: string?,
	EndedAt = 0, -- arrival time of RunEnded
	Silent = false,
	Done = false,
	Final = false,
	Wanted = false, -- pending request for the log so far
	Builds = 0,
	-- The most recent build records how much of the log it contains.
	Built = nil :: { Complete: number, Ended: string? }?,
	Resume = nil :: string?,
	Turn = nil :: string?,
	TurnResume = nil :: { [string]: any }?,
}
local BUSY_OPS = { Setup = true, SpanCalibrate = true, ValidateStart = true, Baseline = true, Attack = true }
-- This many seconds of silence marks an early end.
local SILENT_AFTER = Capture.SilentAfter(
	Config,
	(function(): boolean
		local ok, list = pcall(Scenarios.Selected)
		for _, s in if ok then list else Scenarios.List do
			if s.Attack then
				return true
			end
		end
		return false
	end)()
)
-- Without the footer the Log button sits at the bottom right.
local LogOptions = { Theme = Theme, Parent = if Board then Board.LogSlot else nil }
local Panel = nil

local function runStatus(text: string)
	local ended = Run.Ended
	if Board then
		local said = ended == nil or string.find(text, "Run ended early", 1, true) ~= nil
		local resume = if Run.Resume then `{Run.Resume} ` else ""
		Board:SetStatus(if said then text else `Run ended early: {ended}. {resume}{text}`, ended ~= nil)
	end
end

local function logButton()
	if Panel then
		Panel:SetButton(
			if Run.Final then "Log" elseif Run.Ended then "Log: ended early" elseif Run.Done then "Log" else "Log so far"
		)
	end
end

-- Each partial build gets a distinct <RunId>/so-far-<n> token so bench-unpack cannot
-- mix pages. Server lines precede client lines as in the final log.
local function buildSoFar()
	Run.Builds += 1
	local server, lines, missing = Capture.HeldText(LogHeld)
	local own = Capture.Since(0)
	local at = DateTime.now():FormatLocalTime("HH:mm:ss", "en-us")
	local lastLines = if Run.EarlyEnd ~= nil and Run.EarlyEnd ~= "held"
		then "; the server's last lines did not come"
		else ""
	local state = if Run.Ended
		then `the run ended early: {Run.Ended}{lastLines}`
		elseif Run.Done then "the run is done; the end-of-run log has not come"
		else "the run is still going"
	local text = `==== Server ({lines} lines: the log so far, at {at}; {state}) ====\n{server}`
		.. `==== Client {LocalPlayer.Name} ({#own} lines: this client's own) ====\n`
		.. (if #own > 0 then table.concat(own, "\n") .. "\n" else "")
	if Run.SilentPlan then
		text ..= `\n{Run.SilentPlan}\n`
	end
	local pack = Capture.Pack(text, `{Report.RunId or "unknown"}/so-far-{Run.Builds}`, function() end)
	local info = `The log so far, at {at}: {#text // 1024} KB, the server's {lines} lines from {LogHeld.Complete} `
		.. `deliveries`
		.. (if #missing > 0 then ` ({#missing} did not arrive whole)` else "")
		.. ` and this client's {#own}; {state}.`
	Run.Built = { Complete = LogHeld.Complete, Ended = Run.Ended }
	Panel:Show(pack, if pack then nil else text, info, true)
end

-- After an early end, wait for the last server segment so the log includes the stall
-- records and EndedEarly.
local function tryBuild(now: boolean?)
	if not Run.Wanted or Panel == nil then
		return
	end
	if Run.EarlyEnd == "waiting" and not now then
		Panel:Waiting(
			`The run ended early ({Run.Ended}). The log so far is built when the server's last lines come (its records `
				.. `of the early end, a server frame after it said so), or after {Capture.EARLY_END_WAIT} s without them. `
				.. "'Build now' builds it at once, without them."
		)
		return
	end
	if Run.Busy and not now and Run.Ended == nil then
		Panel:Waiting(
			"The log so far is built when the current pair ends (within about a pair's time), so the build never "
				.. "lands in a measured window. 'Build now' builds it at once; the current pair's numbers on this "
				.. "client then include the build."
		)
		return
	end
	Run.Wanted = false
	local ok, err = pcall(buildSoFar)
	if not ok then
		Panel:Waiting(`The log so far could not be built here ({err}).`)
	end
end

-- Open the final log when available. Otherwise rebuild the partial log if the server
-- has sent more lines.
local function openLog()
	if Run.Final then
		Panel:Reveal()
		return
	end
	local built = Run.Built
	if built and built.Complete == LogHeld.Complete and built.Ended == Run.Ended then
		Panel:Reveal()
		return
	end
	Run.Wanted = true
	tryBuild()
end

local function ensurePanel()
	if Panel == nil then
		Panel = LogPanel.new(LogOptions)
		Panel.OnOpen = openLog
		Panel.OnBuild = function(now: boolean)
			Run.Wanted = true
			tryBuild(now)
		end
		logButton()
	end
	return Panel
end
if Config.Capture then
	task.spawn(ensurePanel)
end

local function heard(op: string)
	Run.Heard = os.clock()
	Run.Started = true
	if BUSY_OPS[op] then
		Run.Busy = true
	end
	if Run.Silent then
		Run.SilentPlan = nil
		Run.Silent = false
		if Run.Ended == Capture.SILENT_REASON then
			Run.Ended = nil
		end
		runStatus("The server is responding again.")
		logButton()
	end
end

-- After SILENT_AFTER seconds without a server message, mark the run as ended early and
-- open the partial log.
local function checkSilence()
	if not Run.Started or Run.Silent or Run.Final or os.clock() - Run.Heard <= SILENT_AFTER then
		return
	end
	Run.Silent = true
	Run.Busy = false
	local waited = math.floor(os.clock() - Run.Heard)
	if Run.Done then
		runStatus(
			`All done, but the server stopped responding before the end-of-run log came (no message for {waited} s). `
				.. "The Log button has the log so far: the server's to the end of the run, and this client's."
		)
	else
		Run.Ended = Run.Ended or Capture.SILENT_REASON
		local rounds = if type(Config.Repeat) == "number" and Config.Repeat > 1 then ", Config.Rounds = 1" else ""
		local turn = if Run.Turn
			then `In {Run.Turn}'s turn: resume after it with Config.StartAfter = "{Run.Turn}"{rounds}. `
			else ""
		local resume = Run.TurnResume
		if Run.Turn and resume then
			local function note(text: any): string
				return if type(text) == "string" then ` ({text})` else ""
			end
			local lines = {}
			if type(resume.With) == "string" then
				table.insert(lines, `resume after it with {resume.With}{note(resume.Note)}`)
			end
			for _, line in resume.Parts or {} do
				table.insert(lines, `run {line} (with Preset = nil and the preset's other keys written out)`)
			end
			if type(resume.Security) == "string" then
				table.insert(
					lines,
					`run the security suite of {resume.SecurityOf} with {resume.Security}{note(resume.SecurityNote)}`
				)
			end
			turn = if #lines > 0
				then `In {Run.Turn}'s turn: {table.concat(lines, "; and ")}. `
				else `In {Run.Turn}'s turn, the last of its round. `
		end
		if resume and resume.Parts and #resume.Parts > 0 then
			Run.SilentPlan = turn
			if Config.Capture then
				turn = `In {Run.Turn}'s turn. See the Log for the remaining parts. `
			end
		end
		runStatus(`{turn}No message for {waited} s. The Log button has the log so far.`)
	end
	logButton()
	Run.Wanted = Config.Capture == true
	tryBuild()
end

local function checkEarlyEnd()
	if Run.EarlyEnd == "waiting" and os.clock() - Run.EndedAt > Capture.EARLY_END_WAIT then
		Run.EarlyEnd = "missing"
		tryBuild()
	end
end
-- Each server message and silence check refreshes the panel. SetRunState returns
-- immediately if nothing changed.
local function syncBoard()
	if Board then
		Board:SetRunState({
			Capture = Config.Capture == true,
			Held = LogHeld.Complete,
			Ended = Run.Ended,
			Silent = Run.Silent,
			Done = Run.Done,
			Final = Run.Final,
		})
	end
end
-- Checking every five seconds costs a few microseconds per wake in every pair.
task.spawn(function()
	while not (Run.Final or (Run.Done and not Config.Capture)) do
		task.wait(5)
		checkEarlyEnd()
		checkSilence()
		syncBoard()
	end
end)

--- A segment ends a pair, so pending Log requests can build after these lines arrive.
function Handlers.LogSegment(msg)
	if Capture.Hold(LogHeld, msg) then
		Run.Busy = false
		if msg.EarlyEnd == true then
			Run.EarlyEnd = "held"
		end
		logButton()
		tryBuild()
	end
end

function Handlers.RunEnded(msg)
	if msg.Early ~= true then
		return
	end
	Run.Ended = if type(msg.Reason) == "string" and msg.Reason ~= "" then msg.Reason else "the server ended it"
	Run.Silent = false
	Run.Busy = false
	Run.EarlyEnd = if Config.Capture then "waiting" else nil
	Run.EndedAt = os.clock()
	Report.Echo = function(line: string)
		Capture.Echo(line)
	end
	Report.Emit({ Type = "EndedEarly", Reason = Run.Ended, Side = "Client" })
	runStatus("The Log button has the log so far.")
	logButton()
	tryBuild()
end

function Handlers.Status(msg)
	runStatus(tostring(msg.Text))
end

function Handlers.Progress(msg)
	if type(msg.Lib) == "string" then
		Run.Turn = msg.Lib
		Run.TurnResume = if type(msg.Resume) == "table" then msg.Resume else nil
	elseif msg.Finished then
		Run.Turn, Run.TurnResume = nil, nil
	end
	if Board then
		Board:SetProgress(msg)
	end
end

function Handlers.Done(msg)
	Active.Api = nil
	Active.Lib = nil
	Run.Done = true
	Run.Busy = false
	local stalled = msg.Stalled
	if type(stalled) == "table" and type(stalled.ResumeWith) == "string" then
		local note = if type(stalled.ResumeNote) == "string" then ` ({stalled.ResumeNote})` else ""
		Run.Resume = `Resume with {stalled.ResumeWith}{note}.`
	end
	if type(stalled) == "table" and stalled.ResumeParts and #stalled.ResumeParts > 0 then
		Run.Resume = (Run.Resume and Run.Resume .. " " or "") .. "See the Log for the remaining parts."
	end
	runStatus(
		(if Run.Ended then "" else "All done. ")
			.. (
				if Config.Capture
					then "Collecting the whole Output for the Log panel..."
					else "Paste the Output into bench/tools/collect.py for tables"
			)
	)
	logButton()
end

--- The server pulls this client's captured Output once the run is done
--- (Shared/Capture).
function Handlers.LogPull(_msg)
	local chunks = Capture.Chunks(Capture.Since(0), Capture.CHUNK_CHARS)
	task.spawn(function()
		if #chunks == 0 then
			Control:FireServer("Log", { Seq = 1, Total = 1, Lines = {} })
		end
		for i, chunk in chunks do
			Control:FireServer("Log", { Seq = i, Total = #chunks, Lines = chunk })
			task.wait()
		end
	end)
end

local LogIn = { Parts = {}, Got = 0 }
function Handlers.LogText(msg)
	if type(msg.Seq) ~= "number" or type(msg.Total) ~= "number" or type(msg.Part) ~= "string" then
		return
	end
	if msg.Seq == 1 then
		LogIn = { Parts = {}, Got = 0 }
	end
	if LogIn.Parts[msg.Seq] == nil then
		LogIn.Parts[msg.Seq] = msg.Part
		LogIn.Got += 1
	end
	if LogIn.Got < msg.Total then
		runStatus(`Receiving the Log panel's text ({LogIn.Got} / {msg.Total})...`)
		return
	end
	local body = table.concat(LogIn.Parts)
	Run.Final = true
	Run.Wanted = false
	ensurePanel():Show(if msg.Packed then body else nil, if msg.Packed then nil else body, tostring(msg.Info or ""))
	logButton()
	runStatus(
		(if Run.Ended then "" else "All done. ")
			.. "The Log panel has the whole run's Output (the Log button reopens it)"
	)
end

Control.OnClientEvent:Connect(function(op: string, msg: any)
	if type(msg) == "table" and type(msg.RunId) == "string" then
		Report.RunId = msg.RunId
	end
	heard(op)
	local h = Handlers[op]
	if h then
		local ok, err = pcall(h, msg or {})
		if not ok then
			warn(`[Bench] client handler {op} failed: {err}`)
		end
	end
	syncBoard()
end)

status("Waiting for the server to start...")
task.spawn(function()
	-- Hello carries the frame order measured just after loading for the Run record.
	local order = Tick:Await(3)
	-- Probe readable engine counters before the run starts. This takes about 90 frames.
	local signal = if order then order.Signal else "Heartbeat"
	-- Place span callbacks on the same signal as the tick.
	TickSignal = signal
	Measure.SpanOrder(if order then order.NewestFirst else nil, if order then order.PostSimulationFirst else nil)
	local okProbe, probe, sources = pcall(Measure.ProbeStats, "Client", signal)
	if okProbe then
		Probe, StatSources = probe, sources
		Covers = Measure.Covers(probe, signal)
	end
	Control:FireServer("Hello", {
		TickOrder = if order then order.Text else nil,
		StatsProbe = if Probe then Report.Clean(Probe) else nil,
	})
end)
