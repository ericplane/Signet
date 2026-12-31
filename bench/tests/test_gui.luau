-- Checks the run panel, library lineup and log panel against simulated progress
-- messages.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local failures = {}
local checks = 0
local function is(got: any, want: any, what: string)
	checks += 1
	if got ~= want then
		table.insert(failures, `{what}: got {tostring(got)}, want {tostring(want)}`)
	end
end
local function has(text: string?, part: string, what: string)
	checks += 1
	if type(text) ~= "string" or string.find(text, part, 1, true) == nil then
		table.insert(failures, `{what}: "{tostring(text)}" lacks "{part}"`)
	end
end
local function section(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if not ok then
		table.insert(failures, `{name}: {err}`)
	end
end

local EVENTS = { Activated = true, MouseEnter = true, MouseLeave = true }
local created = 0
local writes = 0
local all = {}

local function newSignal(): any
	local s = { Fns = {} }
	function s.Connect(_self, fn)
		table.insert(s.Fns, fn)
		return { Disconnect = function() end }
	end
	function s.Fire(_self, ...)
		for _, fn in s.Fns do
			fn(...)
		end
	end
	return s
end

local function wrap(inst: any): any
	local signals, fake = {}, {}
	local proxy = {}
	setmetatable(proxy, {
		__index = function(_, key)
			if EVENTS[key] then
				signals[key] = signals[key] or newSignal()
				return signals[key]
			elseif key == "GetPropertyChangedSignal" then
				return function(_self, prop: string)
					local k = "prop:" .. prop
					signals[k] = signals[k] or newSignal()
					return signals[k]
				end
			elseif key == "CaptureFocus" then
				return function() end
			elseif key == "AbsoluteSize" or key == "AbsoluteContentSize" then
				return fake[key]
			elseif key == "Parent" then
				return fake.Parent
			elseif key == "Real" then
				return inst
			elseif key == "Fake" then
				return fake
			elseif key == "Signals" then
				return signals
			end
			return inst[key]
		end,
		__newindex = function(_, key, value)
			writes += 1
			if key == "Parent" then
				fake.Parent = value
				inst.Parent = if type(value) == "table" and value.Real then value.Real else nil
				return
			end
			inst[key] = value
			local s = signals["prop:" .. key]
			if s then
				s:Fire()
			end
		end,
	})
	table.insert(all, proxy)
	return proxy
end

local playerGui = wrap(roblox.Instance.new("Folder"))
local focusReleased, focused = newSignal(), newSignal()
local function marker(name: string): any
	return {
		Name = name,
		WaitForChild = function(_self, child: string)
			return marker(child)
		end,
	}
end
local services = {
	Players = { LocalPlayer = {
		WaitForChild = function()
			return playerGui
		end,
	} },
	ReplicatedStorage = marker("ReplicatedStorage"),
	UserInputService = { WindowFocusReleased = focusReleased, WindowFocused = focused },
	HttpService = {},
}
local now = 1000
local env: { [string]: any } = {
	game = {
		GetService = function(_self, name: string)
			return services[name]
		end,
	},
	Instance = {
		new = function(class: string)
			created += 1
			return wrap(roblox.Instance.new(class))
		end,
	},
	Enum = roblox.Enum,
	UDim2 = roblox.UDim2,
	UDim = roblox.UDim,
	Vector2 = roblox.Vector2,
	Color3 = roblox.Color3,
	script = { Parent = marker("Runner") },
	task = {
		spawn = function() end, -- the 4 Hz ticker: the test calls Tick itself
		wait = function()
			return 0
		end,
	},
	os = setmetatable({
		clock = function()
			return now
		end,
	}, { __index = os }),
}
-- selene: allow(global_usage) -- the modules' environment: Lune's globals under the stubs
setmetatable(env, { __index = _G })

local modules: { [string]: any } = {}
local function load(name: string, path: string): any
	local m = luau.load(fs.readFile(path), { debugName = name, environment = env })()
	modules[name] = m
	return m
end
env.require = function(m: any)
	return assert(modules[m.Name], `require {m.Name}`)
end
-- Use the pages Shared/Capture supplies. test_capture checks the panel's own paging.
modules.Capture = {
	PAGE_CHARS = 40,
	PackPages = function(pack: string)
		local pages = {}
		for i = 1, #pack, 40 do
			table.insert(pages, string.sub(pack, i, i + 39))
		end
		return pages
	end,
	Pages = function(text: string, n: number)
		return { string.sub(text, 1, n) }
	end,
	Unpack = function(pack: string)
		return pack
	end,
}
local Report = load("Report", "bench/src/Shared/Report.luau")
local Theme = load("Theme", "bench/src/Client/Runner/Theme.luau")
local Lineup = load("Lineup", "bench/src/Client/Runner/Lineup.luau")
local Gui = load("Gui", "bench/src/Client/Runner/Gui.luau")
local LogPanel = load("LogPanel", "bench/src/Client/Runner/LogPanel.luau")

local function resize(gui: any, w: number, h: number)
	gui.Screen.Fake.AbsoluteSize = roblox.Vector2.new(w, h)
	gui.Screen:GetPropertyChangedSignal("AbsoluteSize"):Fire()
end
local function click(b: any)
	b.Activated:Fire()
end
local function cells(gui: any, i: number): { string }
	local out = {}
	for _, cell in gui.RowPool[i].Cells do
		if cell.Visible then
			table.insert(out, cell.Text)
		end
	end
	return out
end
local function heads(gui: any): { string }
	local out = {}
	for _, head in gui.HeadPool do
		if head.Visible then
			local text = string.gsub(string.gsub(head.Text, "<[^>]+>", " "), "%s+", " ")
			table.insert(out, (string.match(text, "^%s*(.-)%s*$")))
		end
	end
	return out
end
local function lib(gui: any, i: number): (string, string, string?)
	local r = gui.LibPool[i]
	return r.Name.Text, r.State.Text, if r.Detail.Visible then r.Detail.Text else nil
end

-- Library order ---------------------------------------------------------------

local NAMES = { "RemoteEvent", "Blink", "Zap", "Signet", "Warp10", "RbxNet" }
local registry = { List = {}, ByName = {} }
for _, n in NAMES do
	local a = { Name = n }
	table.insert(registry.List, a)
	registry.ByName[string.lower(n)] = a
end
-- CpuCalibration is available by name only.
registry.ByName.cpucalibration = { Name = "CpuCalibration" }
function registry.Find(n: string)
	return registry.ByName[string.lower(n)]
end
function registry.Names()
	return NAMES
end

local function extractFrom(source: string, header: string): string
	local first = string.find(source, `\n{header}(`, 1, true)
	local last = first and string.find(source, "\nend\n", first, true)
	assert(first and last, `{header} in the script`)
	return string.sub(source, first + 1, last + 4)
end

section("lineup", function()
	local server = fs.readFile("bench/src/Server/Orchestrator.server.luau")
	local function serverOrder(config: any): { string }
		local chunk = "local resumeTold = false\n"
			.. extractFrom(server, "local function resumeFrom")
			.. extractFrom(server, "local function selectedAdapters")
			.. "return selectedAdapters\n"
		-- selene: allow(global_usage) -- the same, for the Orchestrator's functions
		local serverEnv = setmetatable({
			Config = config,
			Registry = registry,
			log = function() end,
			warn = function() end,
		}, { __index = _G })
		local names = {}
		for _, a in luau.load(chunk, { debugName = "selection", environment = serverEnv })()() do
			table.insert(names, a.Name)
		end
		return names
	end
	for _, config in
		{
			{ Libraries = "All", Skip = {} },
			{ Libraries = "All", Skip = { "zap", "RbxNet" } },
			{ Libraries = { "Signet", "RemoteEvent", "CpuCalibration", "Nope" }, Skip = {} },
			{ Libraries = "Blink", Skip = {} },
			{ Only = "warp10", Libraries = "All", Skip = {} },
			{ Libraries = "All", Skip = {}, StartAfter = "Zap" },
			{ Libraries = "All", Skip = {}, StartAt = "signet" },
			{ Libraries = "All", Skip = {}, StartAfter = "NotALibrary" },
			{ Libraries = "All", Skip = {}, StartAfter = "RbxNet" },
			{ Libraries = { "All", "CpuCalibration" }, Skip = {} },
			{ Libraries = { "Blink", "All", "CpuCalibration" }, Skip = { "zap" } },
			{ Libraries = { "All", "Zap" }, Skip = {} },
			{ Libraries = { "All", "Zap", "Blink" }, Skip = { "rbxnet" } },
		}
	do
		local want = table.concat(serverOrder(config), ",")
		local got = table.concat(Lineup.Order(config, registry, 1, nil), ",")
		is(got, want, `Lineup = the server's selection for {want}`)
	end
	is(
		table.concat(serverOrder({ Libraries = { "Blink", "All", "CpuCalibration" }, Skip = { "zap" } }), ","),
		"Blink,RemoteEvent,Signet,Warp10,RbxNet,CpuCalibration",
		`"All" in a list: the field there, each library once, without Skip`
	)
	-- Explicit names keep their positions in All. Warp10 must run last in LiveAll.
	is(
		table.concat(serverOrder({ Libraries = { "All", "Zap" }, Skip = {} }), ","),
		"RemoteEvent,Blink,Signet,Warp10,RbxNet,Zap",
		`"All" then a library: that library last, once`
	)
	has(
		fs.readFile("bench/src/Config.luau"),
		'Libraries = { "All", "SignetSigned", "SignetOff", "Warp10" },',
		"LiveAll: Warp10 after the field and Signet's variants"
	)
	-- Count resumed rounds when reversing even rounds with Alternate. Security keeps
	-- its configured order.
	local function lineup(config: any, round: number, pass: string?): string
		return table.concat(Lineup.Order(config, registry, round, pass), ",")
	end
	local forwards = "RemoteEvent,Blink,Zap,Signet,Warp10,RbxNet"
	local backwards = "RbxNet,Warp10,Signet,Zap,Blink,RemoteEvent"
	is(lineup({ Libraries = "All", Skip = {} }, 1), forwards, "round 1: forwards")
	is(lineup({ Libraries = "All", Skip = {} }, 2), backwards, "round 2: backwards")
	is(lineup({ Libraries = "All", Skip = {} }, 3), forwards, "round 3: forwards")
	is(lineup({ Libraries = "All", Skip = {}, Alternate = false }, 2), forwards, "Alternate = false: forwards")
	is(lineup({ Libraries = "All", Skip = {} }, 2, "security suite"), forwards, "the security pass: forwards")
	is(lineup({ Libraries = "All", Skip = {}, Resumes = { Round = 2 } }, 1), backwards, "a continuation of round 2")
	is(
		lineup({ Libraries = { "Blink", "RemoteEvent" }, Skip = {}, Resumes = { Round = 2 } }, 1),
		"RemoteEvent,Blink",
		"a backwards round's resume line: its list turned around"
	)
	has(server, "elseif backwardsRound(round) then", "the server's backwards rounds")
	has(server, "return not Config.Shuffle and Config.Alternate ~= false and runRound % 2 == 0", "the server's rule")
	has(
		server,
		"local runRound = (if RunInfo.Resumes then tonumber(RunInfo.Resumes.Round) or 1 else 1) + round - 1\n"
			.. "\treturn not Config.Shuffle",
		"the server's round, counted across resumed runs"
	)
	has(server, "local rng = Random.new(Config.Seed + round)", "the server's shuffle seed")
	has(server, "local j = rng:NextInteger(1, i)", "the server's shuffle draw")
	local lineupSource = fs.readFile("bench/src/Client/Runner/Lineup.luau")
	has(lineupSource, "local rng = Random.new(config.Seed + round)", "Lineup's shuffle seed")
	has(lineupSource, "local j = rng:NextInteger(1, i)", "Lineup's shuffle draw")
end)

local CONFIG = {
	Preset = "LiveAll",
	MinPlayers = 1,
	Baseline = 3,
	Warmup = 2,
	Gap = 1,
	Duration = 10,
	Drain = 2,
	Quiet = 1,
	Libraries = { "RemoteEvent", "Blink", "Zap" },
	Skip = {},
}

local function row(libName: string, extra: { [string]: any }?): any
	local r = {
		Lib = libName,
		Round = 1,
		SrvOutKBps = 3.73,
		CliOutKBps = 0,
		TrafficKBps = 3.73,
		BytesPerMsg = 402,
		LossPct = 0,
		LatP50Ms = 13.9,
		LatP99Ms = 18.7,
		SrvCpuMsPerSec = 0.34,
		CliCpuMsPerSec = 0.73,
		CliFrameCapped = 1,
		Note = "receive counter unavailable",
	}
	for k, v in extra or {} do
		r[k] = v
	end
	return r
end

local gui
section("build", function()
	gui = Gui.new({
		Config = CONFIG,
		Studio = false,
		Counts = { Regular = 3, Security = 0 },
		Lineup = function(round: number, pass: string?)
			return Lineup.Order(CONFIG, registry, round, pass)
		end,
	})
	resize(gui, 1920, 1022)
	is(gui.Wide, true, "1080p: the wide layout")
	is(math.abs(gui.Scale.Scale - 1.022) < 0.001, true, `1080p: UIScale {gui.Scale.Scale}`)
	is(gui.Root.Size.X.Offset, 1280, "1080p: the panel is 1280 design px wide")
	is(gui.Root.Size.Y.Offset, 620, "1080p: and 620 high (62 % of the safe height)")
	is(gui.Root.AnchorPoint, roblox.Vector2.new(0.5, 1), "docked bottom centre")
	is(gui.Screen.ScreenInsets, roblox.Enum.ScreenInsets.CoreUISafeInsets, "out of the Roblox top bar")
	-- Use the engine default of false because Lune 0.11.2 supplies no default.
	local setInset, inset = pcall(function()
		return gui.Screen.IgnoreGuiInset
	end)
	is(if setInset then inset else false, false, "the inset is not ignored")
	-- AutoLocalize can send traffic into idle windows on every text change.
	is(gui.Screen.AutoLocalize, false, "no automatic localization of the panel's text")
	is(gui.RunLine.Text, "LiveAll preset · Live server", "the run line: the preset and where it runs")
	has(gui.Warn.idleKick.Text.Text, "disconnects a player after 20 min", "a live server: the idle reminder")
	is(gui.Warn.idleKick.Frame.Visible, true, "shown")
	is(gui.LogSlot.Parent, gui.LogRow, "the Log button's place: the footer")
end)

section("phases and progress", function()
	gui:SetStatus("Waiting for the server to start...")
	is(gui.Status.Text, "Waiting for the server to start...", "a status line shows on the phase line")
	gui:SetPhase("Calibrate")
	is(gui.Status.Text, "Calibrating CPU timing", "calibration")
	gui:SetProgress({ Done = 0, Total = 9, LibIndex = 1, Libs = 3, Lib = "RemoteEvent", Round = 1, Rounds = 1 })
	is(gui.Progress.Text, "Library 1 of 3 · Test 1 of 9 · under a minute elapsed", "the progress line")
	is(gui.ProgressFill.Size.X.Scale, 0, "the bar is empty")
	local n1, s1, d1 = lib(gui, 1)
	is(n1, "RemoteEvent", "list: the first library")
	is(s1, "running", "running")
	is(d1, "Test 1 of 3", "with its test")
	local n2, s2 = lib(gui, 2)
	is(n2, "Blink", "list: the next library, predicted")
	is(s2, "waiting", "waiting")
	is(gui.LibCount.Text, "1 of 3", "the list's count")
	is(gui.Title.Text, "RemoteEvent", "the title names the library")
	gui:SetPhase("Setup", "RemoteEvent")
	is(gui.Status.Text, "Setting up RemoteEvent", "setup")
	gui:SetPhase("Check", "RemoteEvent", "EntitiesMoving20")
	is(gui.Title.Text, "RemoteEvent · Moving entities, 20 Hz", "the title names the scenario in words")
	is(gui.Status.Text, "Checking payloads", "the preflight")
	local _, _, detail = lib(gui, 1)
	is(detail, "Test 1 of 3 · Moving entities, 20 Hz", "the running library's line names the scenario")
	gui:SetStatus("RemoteEvent / EntitiesMoving20: baseline")
	is(gui.Status.Text, "Checking payloads", "the server's pair line does not replace the client's phase")
	gui:SetPhase("Baseline", "RemoteEvent", "EntitiesMoving20")
	is(gui.Status.Text, "Baseline (idle) · 3 s", "baseline with its length from Config")
	now += 1.2
	gui:Tick()
	is(gui.Status.Text, "Baseline (idle) · 3 s", "no countdown inside a measured window")
	gui:SetPhase("Warmup", "RemoteEvent", "EntitiesMoving20")
	is(gui.Status.Text, "Warm-up · 2 s left", "warm-up")
	gui:SetPhase("Pause")
	is(gui.Status.Text, "Pause · 1 s left", "the gap")
end)

section("a measured window: no text changes inside it", function()
	local made, wrote = created, writes
	gui:SetPhase("Measure", "RemoteEvent", "EntitiesMoving20")
	is(gui.Status.Text, "Measuring · 10 s", "measuring, with the window's length")
	local progress = gui.Progress.Text
	-- The ticker builds strings only on whole seconds or minutes. This tick needs no
	-- call to Theme.Duration.
	local duration, durations = Theme.Duration, 0
	Theme.Duration = function(seconds: number): string
		durations += 1
		return duration(seconds)
	end
	local rebuilt = 0
	for _ = 1, 40 do
		now += 0.25
		local before = gui.TickLeft
		gui:Tick()
		if gui.TickLeft ~= before then
			rebuilt += 1
		end
	end
	Theme.Duration = duration
	is(durations, 0, "the elapsed and left times are not rebuilt inside the window")
	is(rebuilt, 0, `the phase line is not rebuilt inside the window: {rebuilt} of 40 ticks`)
	is(created - made, 0, "no Instance made during the window")
	is(writes - wrote <= 3, true, `property writes in 10 s of ticks: {writes - wrote}`)
	is(gui.Status.Text, "Measuring · 10 s", "the line as the window opened")
	is(gui.Progress.Text, progress, "the times line as the window opened")
	gui:SetPhase("Drain")
	is(gui.Status.Text, "Drain · 2 s", "drain")
	gui:SetPhase("Collect")
	is(gui.Status.Text, "Collecting results", "collect")
	gui:SetPhase("Quiet")
	is(gui.Status.Text, "Quiet window · 1 s", "the quiet window")
	gui:SetPhase("Save")
	is(gui.Status.Text, "Saving results", "saving")
end)

section("rows and the table", function()
	gui:AddRow("EntitiesMoving20", "S1", "200 moving entities, FireAll @ 20 Hz", row("RemoteEvent"))
	is(gui.Current, "EntitiesMoving20", "the first row selects its scenario")
	is(gui.Tabs.EntitiesMoving20.Button.Text, "S1 20 Hz", "the tab, in words")
	is(gui.Title.Text, "RemoteEvent · S1 Moving entities, 20 Hz", "the title takes the scenario's label")
	is(gui.Status.Text, "Results in", "the pair's row is in")
	local h = heads(gui)
	is(#h, 9, "the default columns")
	is(h[1], "Library", "Library first")
	is(h[2], "Sent KB/s", "Sent KB/s")
	is(h[9], "Notes", "Notes last")
	local c = cells(gui, 1)
	is(table.concat(c, "|"), "RemoteEvent|3.73|402|0.0|13.9|18.7|0.34|0.73|receive counter unavailable", "the row")
	is(gui.RowPool[1].Bar.Visible, true, "the running library's row is marked")
	is(gui.Notes.Text, "Notes · RemoteEvent: receive counter unavailable", "its notes in full")
	has(gui.Describe.Text, "S1 Moving entities, 20 Hz: 200 moving entities", "the scenario line")
	is(gui.Warn.legend.Frame.Visible, false, "no capped cell in the default columns")
	local _, state, detail = lib(gui, 1)
	is(state, "running", "still running")
	is(detail, "Test 2 of 3 · S1 Moving entities, 20 Hz", "its next test")

	gui:SetProgress({
		Done = 1,
		Total = 9,
		LibIndex = 1,
		Libs = 3,
		Lib = "RemoteEvent",
		Round = 1,
		Rounds = 1,
		SecondsLeft = 400,
	})
	is(gui.Progress.Text, "Library 1 of 3 · Test 2 of 9 · under a minute elapsed · about 7 min left", "time left")
	now += 125
	gui:Tick()
	is(gui.Progress.Text, "Library 1 of 3 · Test 2 of 9 · 2 min elapsed · about 5 min left", "the times count on")
	gui:AddRow(
		"Burst",
		"S7",
		"1000 (u8, f32) events in ONE frame every 1 s",
		row("RemoteEvent", { LossPct = 2.5, Invalid = true })
	)
	is(gui.Current, "Burst", "follows the run to the newest scenario")
	is(gui.RowPool[1].Cells[4].TextColor3, Theme.Color.Bad, "a loss is red")
	gui:SetProgress({
		Done = 3,
		Total = 9,
		LibIndex = 2,
		Libs = 3,
		Lib = "Blink",
		Round = 1,
		Rounds = 1,
		SecondsLeft = 300,
	})
	local n1, s1, d1 = lib(gui, 1)
	is(n1 .. " " .. s1, "RemoteEvent done", "the first library is done")
	is(d1, "1 failed", "with its failed test")
	is(lib(gui, 2), "Blink", "the second runs")
	is(select(2, lib(gui, 2)), "running", "running")
	is(gui.RowPool[1].Bar.Visible, false, "the finished library's row is no longer marked")
	is(gui.Title.Text, "Blink", "a new library: no scenario until one is named")

	gui:AddRow(
		"Burst",
		"S7",
		"1000 (u8, f32) events in ONE frame every 1 s",
		row("Blink", { TrafficKBps = 1.5, CliFrameThrottled = 1, CliFrameCapped = nil })
	)
	is(cells(gui, 1)[1], "Blink", "the lossless row sorts first")
	is(gui.RowPool[1].Bar.Visible, true, "and is the running library's")
	has(gui.Warn.throttled.Text.Text, "throttled", "a throttled result is said")
	is(gui.Warn.throttled.Frame.Visible, true, "shown")
end)

section("tabs, follow, sort, more columns", function()
	click(gui.Tabs.EntitiesMoving20.Button)
	is(gui.Current, "EntitiesMoving20", "a tab click selects its scenario")
	is(gui.Follow, false, "and stops following the run")
	is(gui.FollowButton.Visible, true, "Follow the run shows")
	is(gui.Tabs.EntitiesMoving20.Line.Visible, true, "the selected tab is underlined")
	gui:AddRow("Burst", "S7", "x", row("Zap", { TrafficKBps = 0.9 }))
	is(gui.Current, "EntitiesMoving20", "a new row elsewhere keeps the chosen tab")
	click(gui.FollowButton)
	is(gui.Current, "Burst", "Follow the run goes to the newest scenario")
	is(gui.FollowButton.Visible, false, "and hides")
	is(cells(gui, 1)[1], "Zap", "sorted by sent KB/s: the least first")
	click(gui.SortButton)
	is(gui.SortButton.Text, "Sort: Latency p50", "the sort button cycles through the columns on screen")
	is(heads(gui)[5], "Latency p50 ms", "whose header is bright")
	is(gui.HeadPool[5].TextColor3, Theme.Color.Text, "bright")
	for _ = 1, 4 do
		click(gui.SortButton)
	end
	is(gui.SortButton.Text, "Sort: Sent KB/s", "and back round: Server CPU, Client CPU, Loss %, Sent KB/s")
	click(gui.MoreButton)
	is(gui.MoreButton.Text, "Fewer columns", "More columns toggles")
	is(#heads(gui), #Report.SummaryColumns + 1, "every printed column and Sent KB/s")
	is(table.find(heads(gui), "Sent KB/s") ~= nil, true, "More columns keeps the default view's Sent KB/s")
	click(gui.SortButton)
	is(gui.SortButton.Text, "Sort: Client in KB/s", "with More columns the sort cycles every key")
	is(gui.Warn.legend.Frame.Visible, true, "capped and throttled cells are explained")
	local frameCost = nil
	for j, head in heads(gui) do
		if string.find(head, "Client frame", 1, true) then
			frameCost = j
		end
	end
	local throttledCell = nil
	for i = 1, 3 do
		if cells(gui, i)[1] == "Blink" then
			throttledCell = cells(gui, i)[frameCost or 0]
		end
	end
	is(throttledCell, "throttled", "a throttled frame cost reads 'throttled'")
	is(gui.Columns.CanvasSize.X.Offset > gui.ResultsW, true, "More columns scrolls sideways")
	click(gui.MoreButton)
	is(#heads(gui), 10, "back to the default columns, with the sort key's column")
	is(heads(gui)[9], "Client in KB/s", "before Notes: the rows never sort by a column off screen")
	for _ = 1, 5 do
		click(gui.SortButton)
	end
	is(gui.SortButton.Text, "Sort: Sent KB/s", "the next keys on screen: Latency p50, the CPU pair, Loss %, Sent KB/s")
	is(#heads(gui), 9, "the default columns")
	gui.RowPool[2].Frame.MouseEnter:Fire()
	has(gui.Notes.Text, "Notes · ", "pointing at a row shows its notes")
end)

section("security scenario", function()
	gui:AddRow("CraftedValues", "X1", "crafted values", {
		Lib = "Blink",
		Round = 1,
		Sent = 40,
		ReachedHandler = 3,
		InvalidValues = 0,
		ServerErrors = 0,
		SrvFrameP99Ms = 16.7,
		RecoverMs = 0,
		NormalAfter = 20,
		Note = "rejected by the library",
	})
	local h = heads(gui)
	is(h[2], "Sent calls", "the security columns")
	is(h[3], "Reached handler", "reached handler")
	is(cells(gui, 1)[2], "40", "a count")
	is(gui.SortButton.Visible, false, "no sort on a security table (name order)")
end)

section("warnings", function()
	focusReleased:Fire()
	is(gui.Warn.focus.Frame.Visible, true, "an unfocused window is said")
	has(gui.Warn.focus.Text.Text, "Click the game view", "with what to do")
	focused:Fire()
	is(gui.Warn.focus.Frame.Visible, false, "and cleared")
	gui:SetIdle(12)
	has(gui.Warn.idle.Text.Text, "Idle for 12 min", "idle")
	gui:SetIdle(nil)
	is(gui.Warn.idle.Frame.Visible, false, "active again")
	gui:SetRunState({ Capture = true, Held = 3, Done = false, Final = false })
	is(
		gui.LogLine.Text,
		"Log so far: the server's lines from 3 finished tests. Log builds a copy you can paste.",
		"log line"
	)
end)

section("minimised strip", function()
	gui:SetPhase("Measure", "Blink", "EntitiesMoving20")
	click(gui.MinimiseButton)
	is(gui.Root.Visible, false, "the panel hides")
	is(gui.Strip.Visible, true, "the strip shows")
	is(gui.LogSlot.Parent, gui.Strip, "with the Log button")
	is(gui.StripText.Text, "Blink · Measuring · 10 s", "the strip: library and phase with the window's length")
	is(
		gui.StripCounts.Text,
		"Library 2 of 3 · Test 4 of 9 · about 5 min left",
		"and under it the counts and time left"
	)
	now += 1
	gui:Tick()
	is(gui.StripText.Text, "Blink · Measuring · 10 s", "the strip does not count down inside a measured window")
	gui:SetPhase("Pause")
	now += 0.1
	gui:Tick()
	has(gui.StripText.Text, "Pause · 1 s left", "outside one it counts down")
	click(gui.ShowButton)
	is(gui.Root.Visible, true, "Show brings the panel back")
	is(gui.LogSlot.Parent, gui.LogRow, "and the Log button")
end)

section("early end", function()
	local text = 'Run ended early: Blink stalled the server in Burst. Resume with Config.StartAfter = "Blink" (the same '
		.. "Preset). The Log button has the log so far."
	gui:SetStatus(text, true)
	gui:SetRunState({
		Capture = true,
		Held = 4,
		Ended = "Blink stalled the server in Burst",
		Done = true,
		Final = false,
	})
	is(gui.Status.Text, "Ended early", "the phase line")
	is(gui.Status.TextColor3, Theme.Color.Bad, "in red")
	is(gui.Title.Text, "Run ended early", "the title")
	is(gui.Warn.status.Text.Text, text, "the whole line, resume line included, in the warnings")
	is(gui.Warn.status.Frame.Visible, true, "shown")
	is(select(2, lib(gui, 2)), "stopped", "the running library stopped")
	is(select(2, lib(gui, 3)), "not run", "the next one did not run")
	has(gui.LogLine.Text, "copy every page, in order", "the log line says to copy the log")
	click(gui.MinimiseButton)
	has(gui.StripText.Text, "Ended early", "the strip says so")
	is(gui.StripText.TextColor3, Theme.Color.Bad, "in red")
	click(gui.ShowButton)
	gui:SetStatus("The server is responding again.")
	is(gui.Warn.status.Frame.Visible, false, "a normal line clears it")
	gui:SetRunState({ Capture = true, Held = 4, Done = true, Final = true })
	has(gui.LogLine.Text, "The whole run's log is ready", "the end-of-run log")
	gui:SetProgress({ Done = 9, Total = 9, LibIndex = 3, Libs = 3, Round = 1, Rounds = 1, Finished = true })
	is(gui.Title.Text, "Run finished", "finished")
	has(gui.Progress.Text, "Test 9 of 9", "every test")
	has(gui.Progress.Text, "finished", "said")
end)

section("layouts", function()
	resize(gui, 1100, 600)
	is(gui.Wide, true, "a 1100 x 600 Studio view: still wide, at the smallest scale")
	is(math.abs(gui.Scale.Scale - 0.8) < 1e-4, true, `0.8: {gui.Scale.Scale}`)
	resize(gui, 760, 540)
	is(gui.Wide, false, "a small window: the narrow layout")
	is(math.abs(gui.Scale.Scale - 0.8) < 1e-4, true, `at the smallest scale: {gui.Scale.Scale}`)
	is(gui.Summary.Visible, true, "the library summary line")
	is(gui.Sidebar.Visible, false, "the list behind its toggle")
	has(gui.SummaryText.Text, "Libraries: ", "the summary")
	click(gui.ListToggle)
	is(gui.Sidebar.Visible, true, "the list shows")
	is(gui.Results.Visible, false, "in the results' place")
	click(gui.ListToggle)
	is(gui.Results.Visible, true, "and back")
	is(gui.ToolbarStack.Parent, nil, "room for the controls beside the scenario line")
	resize(gui, 560, 420)
	is(gui.Wide, false, "narrower still")
	is(gui.ToolbarStack.Parent ~= nil, true, "the table's controls go under the scenario line")
	resize(gui, 2560, 1382)
	is(gui.Wide, true, "1440p: wide")
	is(math.abs(gui.Scale.Scale - 1.382) < 0.001, true, `1440p: UIScale {gui.Scale.Scale}`)
	is(gui.ToolbarStack.Parent, nil, "the controls beside the scenario line")
end)

local function states(g: any, n: number): string
	local out = {}
	for i = 1, n do
		local name, state, detail = lib(g, i)
		table.insert(out, `{name}={state}` .. (if detail then `({detail})` else ""))
	end
	return table.concat(out, ", ")
end
local function newGui(config: any, counts: any, studio: boolean?): any
	local g = Gui.new({
		Config = config,
		Studio = studio ~= false,
		Counts = counts,
		Lineup = function(round: number, pass: string?)
			return Lineup.Order(config, registry, round, pass)
		end,
	})
	resize(g, 1920, 1022)
	return g
end
local function endEarly(g: any, held: number)
	g:SetStatus("Run ended early: Blink stalled the server. The Log button has the log so far.", true)
	g:SetRunState({ Capture = true, Held = held, Ended = "Blink stalled the server", Done = false, Final = false })
end
local function stallRow(name: string, kind: string): any
	return { Lib = name, Round = 1, Note = kind, Invalid = true, Stalled = kind }
end

section("stall in the regular pass", function()
	local g = newGui(CONFIG, { Regular = 3, Security = 0 })
	g:SetProgress({ Done = 0, Total = 9, LibIndex = 1, Libs = 3, Lib = "RemoteEvent", Round = 1, Rounds = 1 })
	for _, sc in { "EntitiesMoving20", "Burst", "SmallEvents" } do
		g:AddRow(sc, "S1", "t", row("RemoteEvent"))
	end
	g:SetProgress({ Done = 3, Total = 9, LibIndex = 2, Libs = 3, Lib = "Blink", Round = 1, Rounds = 1 })
	g:AddRow("EntitiesMoving20", "S1", "t", stallRow("Blink", "stalled"))
	g:AddRow("Burst", "S7", "t", stallRow("Blink", "not run"))
	g:AddRow("SmallEvents", "S3", "t", stallRow("Blink", "not run"))
	g:SetStatus("Run ended early: Blink stalled the server (frame 15.0 s) in EntitiesMoving20.")
	endEarly(g, 3)
	local want = "RemoteEvent=done, Blink=stalled(stalled the server), Zap=not run"
	is(states(g, 3), want, "the list at the early end")
	g:SetProgress({ Done = 3, Total = 9, LibIndex = 3, Libs = 3, Round = 1, Rounds = 1, Finished = true })
	g:SetRunState({ Capture = true, Held = 3, Ended = "Blink stalled the server", Done = true, Final = false })
	is(states(g, 3), want, "the closing Progress keeps it")
	is(g.LibCount.Text, "2 of 3", "the list's count: where the run stopped")
	is(g.Progress.Text, "Library 2 of 3 · Test 3 of 9 · under a minute elapsed", "no 'finished' after an early end")
	resize(g, 900, 700)
	is(g.SummaryText.Text, "Libraries: 1 done · Blink stalled the server · 1 not run", "the narrow summary")
	click(g.MinimiseButton)
	is(g.StripText.Text, "Ended early", "the strip")
	is(g.StripCounts.Text, "Library 2 of 3 · Test 3 of 9", "its counts, without 'finished'")
end)

section("stall in the security pass", function()
	local g = newGui(CONFIG, { Regular = 0, Security = 2 })
	local function progress(done: number, index: number, name: string)
		g:SetProgress({
			Done = done,
			Total = 6,
			LibIndex = index,
			Libs = 3,
			Lib = name,
			Round = 1,
			Rounds = 1,
			Pass = "security suite",
		})
	end
	progress(0, 1, "RemoteEvent")
	g:AddRow("CraftedValues", "X1", "t", { Lib = "RemoteEvent", Round = 1, Note = "", Sent = 4 })
	g:AddRow("NestedBombs", "X5", "t", { Lib = "RemoteEvent", Round = 1, Note = "unsupported" })
	progress(2, 2, "Blink")
	g:AddRow("CraftedValues", "X1", "t", stallRow("Blink", "stalled"))
	g:AddRow("NestedBombs", "X5", "t", stallRow("Blink", "not run"))
	endEarly(g, 2)
	g:SetProgress({ Done = 2, Total = 6, LibIndex = 3, Libs = 3, Round = 1, Rounds = 1, Finished = true })
	is(
		states(g, 3),
		"RemoteEvent=done(1 unsupported), Blink=stalled(stalled the server), Zap=not run",
		"the security pass's list stays, with its counts"
	)
	has(g.RunLine.Text, "Security suite", "and the run line keeps the pass")
end)

section("stall in a library's setup", function()
	local g = newGui(CONFIG, { Regular = 2, Security = 0 })
	g:SetProgress({ Done = 0, Total = 6, LibIndex = 1, Libs = 3, Lib = "RemoteEvent", Round = 1, Rounds = 1 })
	g:AddRow("Burst", "S7", "t", row("RemoteEvent"))
	g:AddRow("SmallEvents", "S3", "t", row("RemoteEvent"))
	g:SetProgress({ Done = 2, Total = 6, LibIndex = 2, Libs = 3, Lib = "Blink", Round = 1, Rounds = 1 })
	g:AddRow("Burst", "S7", "t", stallRow("Blink", "not run"))
	g:AddRow("SmallEvents", "S3", "t", stallRow("Blink", "not run"))
	endEarly(g, 2)
	g:SetProgress({ Done = 2, Total = 6, LibIndex = 3, Libs = 3, Round = 1, Rounds = 1, Finished = true })
	is(states(g, 3), "RemoteEvent=done, Blink=stalled(stalled the server), Zap=not run", "the stalling library")
end)

section("a run that goes on after a stall, and excluded tests", function()
	local g = newGui(CONFIG, { Regular = 2, Security = 1 })
	local function progress(done: number, index: number, name: string?, pass: string?)
		g:SetProgress({
			Done = done,
			Total = 9,
			LibIndex = index,
			Libs = 3,
			Lib = name,
			Round = 1,
			Rounds = 1,
			Pass = pass,
			Finished = if name then nil else true,
		})
	end
	progress(0, 1, "RemoteEvent")
	g:AddRow("Burst", "S7", "t", row("RemoteEvent"))
	g:AddRow("SmallEvents", "S3", "t", { Lib = "RemoteEvent", Round = 1, Note = "excluded" })
	progress(2, 2, "Blink")
	g:AddRow("Burst", "S7", "t", stallRow("Blink", "stalled"))
	g:AddRow("SmallEvents", "S3", "t", stallRow("Blink", "not run"))
	g:SetStatus("Blink stalled the server in Burst; the server recovered and the run goes on without it")
	progress(4, 3, "Zap")
	is(states(g, 2), "RemoteEvent=done(1 excluded), Blink=stalled(stalled the server)", "the list once the run went on")
	is(select(2, lib(g, 3)), "running", "the library after the stalled one runs")
	has(g.SummaryText.Text, "Blink stalled the server", "the summary names it")
	is(g.Title.Text ~= "Run ended early", true, "no early end")
	g:AddRow("Burst", "S7", "t", row("Zap"))
	g:AddRow("SmallEvents", "S3", "t", row("Zap"))
	progress(6, 1, "RemoteEvent", "security suite")
	g:AddRow("CraftedValues", "X1", "t", { Lib = "RemoteEvent", Round = 1, Note = "", Sent = 4 })
	progress(7, 2, "Blink", "security suite")
	g:AddRow("CraftedValues", "X1", "t", stallRow("Blink", "not run"))
	progress(8, 3, "Zap", "security suite")
	is(states(g, 2), "RemoteEvent=done, Blink=stalled(stalled the server)", "the security pass: its tests did not run")
	g:AddRow("CraftedValues", "X1", "t", { Lib = "Zap", Round = 1, Note = "excluded" })
	progress(9, 3, nil)
	g:SetRunState({ Capture = true, Held = 9, Done = true, Final = false })
	is(
		states(g, 3),
		"RemoteEvent=done, Blink=stalled(stalled the server), Zap=done(1 excluded)",
		"the run's normal end keeps the stalled library"
	)
	is(g.Title.Text, "Run finished", "a normal end")
end)

section("the server stops responding", function()
	local g = newGui(CONFIG, { Regular = 2, Security = 0 })
	g:SetProgress({ Done = 0, Total = 6, LibIndex = 1, Libs = 3, Lib = "RemoteEvent", Round = 1, Rounds = 1 })
	g:AddRow("Burst", "S7", "t", row("RemoteEvent"))
	g:SetStatus("In RemoteEvent's turn: resume after it. No message for 150 s.", true)
	g:SetRunState({ Capture = true, Held = 1, Ended = "the server stopped responding", Silent = true })
	is(states(g, 3), "RemoteEvent=no answer, Blink=not run, Zap=not run", "the turn's library: no answer")
	is(g.Status.Text, "Server not responding", "the phase line")
end)

section("normal end of a run with a security pass", function()
	local g = newGui(CONFIG, { Regular = 1, Security = 1 })
	local names = { "RemoteEvent", "Blink", "Zap" }
	for i, name in names do
		g:SetProgress({ Done = i - 1, Total = 6, LibIndex = i, Libs = 3, Lib = name, Round = 1, Rounds = 1 })
		g:AddRow("Burst", "S7", "t", row(name))
	end
	for i, name in names do
		g:SetProgress({
			Done = 2 + i,
			Total = 6,
			LibIndex = i,
			Libs = 3,
			Lib = name,
			Round = 1,
			Rounds = 1,
			Pass = "security suite",
		})
		local note = if i == 2 then "unsupported" else ""
		g:AddRow("CraftedValues", "X1", "t", { Lib = name, Round = 1, Sent = 4, Note = note })
	end
	g:SetProgress({ Done = 6, Total = 6, LibIndex = 3, Libs = 3, Round = 1, Rounds = 1, Finished = true })
	g:SetRunState({ Capture = true, Held = 6, Done = true, Final = false })
	is(states(g, 3), "RemoteEvent=done, Blink=done(1 unsupported), Zap=done", "the security pass's list, finished")
	has(g.RunLine.Text, "Security suite", "the run line keeps the pass")
	has(g.Progress.Text, "finished", "a normal end says finished")
	is(g.Title.Text, "Run finished", "the title")
end)

section("several rounds", function()
	local config = table.clone(CONFIG)
	config.Repeat = 2
	local g = newGui(config, { Regular = 1, Security = 0 })
	g:SetProgress({ Done = 0, Total = 6, LibIndex = 1, Libs = 3, Lib = "RemoteEvent", Round = 1, Rounds = 2 })
	g:AddRow("Burst", "S7", "t", row("RemoteEvent", { Round = 1, Note = "first" }))
	g:SetProgress({ Done = 3, Total = 6, LibIndex = 1, Libs = 3, Lib = "RemoteEvent", Round = 2, Rounds = 2 })
	g:AddRow("Burst", "S7", "t", row("RemoteEvent", { Round = 2, TrafficKBps = 9, Note = "second" }))
	is(heads(g)[2], "Round", "the Round column")
	is(cells(g, 1)[2] .. " " .. tostring(g.RowPool[1].Bar.Visible), "1 false", "round 1: not the running row")
	is(cells(g, 2)[2] .. " " .. tostring(g.RowPool[2].Bar.Visible), "2 true", "round 2 runs now")
	is(g.Notes.Text, "Notes · RemoteEvent (round 2): second", "the running round's notes")
	click(g.RowPool[1].Frame)
	is(g.Notes.Text, "Notes · RemoteEvent (round 1): first", "a click picks that round's row")
	is(
		math.abs(g.RowPool[2].Frame.BackgroundTransparency - Theme.RowTint) < 1e-3,
		true,
		"the running row keeps its tint"
	)
end)

section("later rounds measure fewer scenarios", function()
	local config = table.clone(CONFIG)
	config.Repeat = 2
	local g = newGui(config, { Regular = 3, Security = 0, Later = 1 })
	g:SetProgress({ Done = 0, Total = 12, LibIndex = 1, Libs = 3, Lib = "RemoteEvent", Round = 1, Rounds = 2 })
	is(states(g, 3), "RemoteEvent=running(Test 1 of 3), Blink=waiting, Zap=waiting", "round 1: every scenario")
	-- The second round reverses the order.
	g:SetProgress({ Done = 9, Total = 12, LibIndex = 1, Libs = 3, Lib = "Zap", Round = 2, Rounds = 2 })
	is(states(g, 3), "Zap=running(Test 1 of 1), Blink=waiting, RemoteEvent=waiting", "round 2: the later rounds' one")
	g:AddRow("Burst", "S7", "t", row("Zap", { Round = 2 }))
	g:SetProgress({ Done = 10, Total = 12, LibIndex = 2, Libs = 3, Lib = "Blink", Round = 2, Rounds = 2 })
	is(states(g, 3), "Zap=done, Blink=running(Test 1 of 1), RemoteEvent=waiting", "one test completes a library")
end)

section("a run by scenario", function()
	local config = table.clone(CONFIG)
	config.Repeat = 2
	local g = newGui(config, { Regular = 3, Security = 0, Later = 1 })
	local function at(done: number, index: number, name: string, part: string, scenarios: { string }, round: number)
		g:SetProgress({
			Done = done,
			Total = 12,
			LibIndex = index,
			Libs = 3,
			Lib = name,
			Round = round,
			Rounds = 2,
			Part = part,
			Scenarios = scenarios,
		})
	end
	at(0, 1, "RemoteEvent", "measured once", { "MixedStrings", "LargePayload" }, 1)
	is(states(g, 3), "RemoteEvent=running(Test 1 of 2), Blink=waiting, Zap=waiting", "the first part's scenarios")
	g:AddRow("MixedStrings", "S5", "t", row("RemoteEvent", { Round = 1 }))
	is(states(g, 3), "RemoteEvent=running(Test 2 of 2), Blink=waiting, Zap=waiting", "one of them done")
	at(6, 1, "RemoteEvent", "Burst", { "Burst" }, 1)
	is(states(g, 3), "RemoteEvent=running(Test 1 of 1), Blink=waiting, Zap=waiting", "the next part starts over")
	is(
		string.find(g.RunLine.Text, `Round 1 of 2 · {Theme.ScenarioName("Burst")}`, 1, true) ~= nil,
		true,
		"the run line"
	)
	at(9, 1, "Zap", "Burst", { "Burst" }, 2)
	is(states(g, 3), "Zap=running(Test 1 of 1), Blink=waiting, RemoteEvent=waiting", "round 2 backwards")
end)

section("the runner's counts for the panel", function()
	local source = fs.readFile(process.args[1] or "bench/src/Client/Runner/init.client.luau")
	local from = string.find(source, "Counts = (function()", 1, true)
	local to = from and string.find(source, "\n\t\tend)(),\n", from, true)
	assert(from and to, "the runner's Counts")
	local expr = string.sub(source, from + #"Counts = ", to + #"\n\t\tend)()" - 1)
	local selected = { { Id = "SmallEvents" }, { Id = "Burst" }, { Id = "CraftedValues", Attack = "CraftedValues" } }
	local function counts(later: { string }?): any
		-- selene: allow(global_usage) -- the runner's own globals under a made-up run
		local runnerEnv = setmetatable({
			Config = { LaterRounds = later },
			Scenarios = {
				Selected = function()
					return selected
				end,
			},
		}, { __index = _G })
		return luau.load("return " .. expr, { environment = runnerEnv })()
	end
	local c = counts({ "Burst", "StateCrowd" })
	is(`{c.Regular} {c.Security} {c.Later}`, "2 1 1", "LaterRounds: the run's regular scenarios among them")
	c = counts(nil)
	is(`{c.Regular} {c.Security} {c.Later}`, "2 1 2", "no LaterRounds: every regular scenario")
end)

-- Count visible rows at the minimum heights with one line per AutomaticSize element.
local function visibleRows(g: any, live: boolean): number
	local pad = g.RootPadding.PaddingTop.Offset
	local gap = g.RootList.Padding.Offset
	local header = 26 + 26 + 22 + 6 + 18 + 4 * g.HeaderList.Padding.Offset
	local footer = 20 + 6 + 32 + (if live then 26 else 0)
	local body = g.PanelH - 2 * pad - header - 2 - 4 * gap - footer
	-- At 14 px in Builder Sans Medium the 13 regular tabs need 946 design pixels to fit
	-- one line.
	local tabs = if g.ResultsW >= 946 then 28 else 58
	local controls = tabs + 8 + 28 + 8 + (if g.ToolbarStack.Parent then 34 else 0)
	local results = body - (if g.Wide then 0 else 36) - controls
	return (results - 46) / 24
end

section("small windows", function()
	local g = newGui(CONFIG, { Regular = 3, Security = 0 }, false)
	for _, case in
		{
			{ 1920, 1022, 9, 620 },
			{ 1100, 600, 6, 560 },
			{ 1100, 542, 6, 560 },
			{ 1280, 502, 6, nil },
			{ 900, 392, 3, nil },
			{ 760, 540, 6, nil },
		}
	do
		local w, h, rows, height = case[1], case[2], case[3], case[4]
		resize(g, w, h)
		local n = visibleRows(g, true)
		is(n >= rows, true, `{w}x{h} live: {string.format("%.1f", n)} table rows (at least {rows})`)
		if height then
			is(g.PanelH, height, `{w}x{h}: the panel is {height} design px high`)
		end
		local _, _, dh = Theme.Fit(roblox.Vector2.new(w, h))
		is(g.PanelH <= dh - 16, true, `{w}x{h}: the panel fits the safe height`)
	end
	resize(g, 900, 392)
	is(g.Compact, true, "a short window: compact spacing")
	is(g.RootPadding.PaddingTop.Offset, 10, "tighter padding")
	resize(g, 1920, 1022)
	is(g.Compact, false, "1080p: the normal spacing")
	is(g.RootPadding.PaddingTop.Offset, 16, "back to 16")
	local function content(designPx: number)
		g.MessagesList.Fake.AbsoluteContentSize = roblox.Vector2.new(0, designPx * g.Scale.Scale)
		g.MessagesList:GetPropertyChangedSignal("AbsoluteContentSize"):Fire()
	end
	content(400)
	is(g.Messages.Size.Y.Offset, math.floor(620 * 0.3), "many warnings: capped")
	is(g.Messages.CanvasSize.Y.Offset, 400, "and scroll")
	content(46)
	is(g.Messages.Size.Y.Offset, 46, "a few lines: their own height")
	is(g.LogRow.Parent, g.Messages.Parent, "the Log row is outside the scrolling part")
end)

section("log panel", function()
	local panel = LogPanel.new({ Theme = Theme, Parent = gui.LogSlot })
	is(panel.Open.Parent, gui.LogSlot, "the Log button in the panel's slot")
	panel:SetButton("Log so far")
	is(panel.Open.Text, "Log so far", "its label")
	is(panel.Open.Visible, true, "shown while the panel is closed")
	is(panel.Screen.ScreenInsets, roblox.Enum.ScreenInsets.CoreUISafeInsets, "the overlay is out of the top bar")
	panel:Show(string.rep("x", 100), nil, "The log so far, at 06:12:03.", true)
	is(panel.PageLabel.Text, "Page 1 of 3", "the page label")
	has(panel.Help.Text, "copy every page, in order, into one file", "the copy instructions")
	is(panel.Build.Text, "Refresh", "a log so far can be built again")
	is(panel.Title.Text, "Run log: the log so far", "the title")
	is(panel.Open.Visible, false, "the button hides while the panel is open")
	click(panel.Next)
	is(panel.PageLabel.Text, "Page 2 of 3", "Next")
	panel:Waiting("The log so far is built when the current pair ends.")
	is(panel.Build.Text, "Build now", "a waiting build can run at once")
	local standalone = LogPanel.new({ Theme = Theme })
	is(standalone.Open.AnchorPoint, roblox.Vector2.new(1, 1), "without the run panel: bottom right")
	is(standalone.Screen.AutoLocalize, false, "the log panel's text is not localized automatically")
end)

section("the idle warning banner", function()
	local src = fs.readFile("bench/src/Client/Runner/init.client.luau")
	local found = string.find(src, "banner.AutoLocalize = false", 1, true) ~= nil
	is(found, true, "the idle warning's text is not localized automatically")
end)

-- Reject nil text and unfilled placeholders in every label and button.
section("text sweep", function()
	local bad = {}
	for _, p in all do
		local class = p.Real.ClassName
		if class == "TextLabel" or class == "TextButton" or class == "TextBox" then
			local text = p.Text
			if
				string.find(text, "nil", 1, true)
				or string.find(text, "%%[%.%d]*[dfs]")
				or string.find(text, "{", 1, true)
			then
				table.insert(bad, text)
			end
		end
	end
	is(#bad, 0, `labels with a placeholder: {table.concat(bad, " | ")}`)
end)

if #failures > 0 then
	for _, f in failures do
		print("FAIL " .. f)
	end
	print(`test_gui: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`test_gui: {checks} checks passed`)
