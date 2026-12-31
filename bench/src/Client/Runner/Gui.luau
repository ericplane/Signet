--!nonstrict
-- Displays the current pass, library progress and completed scenario results on the
-- client.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Report = require(ReplicatedStorage:WaitForChild("Bench"):WaitForChild("Shared"):WaitForChild("Report"))
local Theme = require(script.Parent:WaitForChild("Theme"))

local C = Theme.Color
local F = Theme.Font
local S = Theme.Size
local make = Theme.Make
local label = Theme.Label
local button = Theme.Button

local Gui = {}
Gui.__index = Gui

local PAD = Theme.Pad
local GAP = Theme.Gap
local ROW = Theme.Row
local HEAD = 36
local SIDEBAR = 230
local LIB_W = 150
local NUM_W = 84
local ROUND_W = 56
local NOTE_MIN = 100
local CELL_GAP = 10
local CTRL_W = 440
local MAX_W = 1280
local NEED_WIDE = 560
local NEED_NARROW = 620
local COMPACT_H = 640
-- Notes and warnings scroll above this fraction of the panel height to keep Log
-- visible.
local MESSAGES_SHARE = 0.3
local STRIP_H = 48
local STRIP_MAX = 780
local TICK = 0.25

-- The sort button starts with the first key. Every key puts validated, lossless results
-- first.
local SORT_KEYS = {
	{ Key = "TrafficKBps", Title = "Sent KB/s" },
	{ Key = "CliInKBps", Title = "Client in KB/s" },
	{ Key = "SrvInKBps", Title = "Server in KB/s" },
	{ Key = "SrvOutKBps", Title = "Server out KB/s" },
	{ Key = "CliOutKBps", Title = "Client out KB/s" },
	{ Key = "SendUs", Title = "Send µs per call" },
	{ Key = "CliFps", Title = "Client FPS, high first", Desc = true },
	{ Key = "SrvFrameP95", Title = "Server frame p95" },
	{ Key = "RpcP50Ms", Title = "RPC p50" },
	{ Key = "LatP50Ms", Title = "Latency p50" },
	{ Key = "SrvHeartbeatMs", Title = "Server Heartbeat ms" },
	-- Measure.CpuSummary reports CPU time in milliseconds per second.
	{ Key = "SrvCpuMsPerSec", Title = "Server CPU ms/s" },
	{ Key = "CliCpuMsPerSec", Title = "Client CPU ms/s" },
	{ Key = "LossPct", Title = "Loss %" },
}

local WORDS = {
	Lib = { "Library", "" },
	Round = { "Round", "" },
	Note = { "Notes", "" },
	TrafficKBps = { "Sent", "KB/s" },
	SrvOutKBps = { "Server out", "KB/s" },
	SrvInKBps = { "Server in", "KB/s" },
	CliInKBps = { "Client in", "KB/s" },
	CliOutKBps = { "Client out", "KB/s" },
	BytesPerMsg = { "Bytes", "per msg" },
	LossPct = { "Loss", "%" },
	SendUs = { "Send call", "µs" },
	SrvHeartbeat = { "Server HB", "engine units" },
	SrvFrameP95 = { "Server", "frame p95 ms" },
	CliFps = { "Client FPS", "p50" },
	CliLow1 = { "Client FPS", "1% low" },
	RpcP50Ms = { "RPC", "p50 ms" },
	RpcP99Ms = { "RPC", "p99 ms" },
	LatP50Ms = { "Latency", "p50 ms" },
	LatP99Ms = { "Latency", "p99 ms" },
	SrvHeartbeatMs = { "Server HB", "ms" },
	SrvCpuMsPerSec = { "Server CPU", "ms/s" },
	CliCpuMsPerSec = { "Client CPU", "ms/s" },
	SrvSpanCpuMsPerSec = { "Server span", "CPU ms/s" },
	CliSpanCpuMsPerSec = { "Client span", "CPU ms/s" },
	CliFrameCostMs = { "Client frame", "cost ms" },
	Sent = { "Sent", "calls" },
	ReachedRemote = { "Reached", "remote" },
	ReachedHandler = { "Reached", "handler" },
	InvalidValues = { "Invalid", "values" },
	ServerErrors = { "Server", "errors" },
	ServerWarnings = { "Server", "warnings" },
	SrvFrameP99Ms = { "Frame", "p99 ms" },
	SrvFrameMaxMs = { "Frame", "max ms" },
	LuaKBPeak = { "Lua peak", "KB" },
	RecoverMs = { "Recover", "ms" },
	NormalAfter = { "Normal", "after" },
	FinalNormalAfter = { "Normal after", "reset" },
}
local DEFAULT = {
	"Lib",
	"TrafficKBps",
	"BytesPerMsg",
	"LossPct",
	"LatP50Ms",
	"LatP99Ms",
	"SrvCpuMsPerSec",
	"CliCpuMsPerSec",
	"Note",
}
local DEFAULT_RPC = {
	"Lib",
	"TrafficKBps",
	"BytesPerMsg",
	"LossPct",
	"RpcP50Ms",
	"RpcP99Ms",
	"SrvCpuMsPerSec",
	"CliCpuMsPerSec",
	"Note",
}
local DEFAULT_SECURITY = {
	"Lib",
	"Sent",
	"ReachedHandler",
	"InvalidValues",
	"ServerErrors",
	"SrvFrameP99Ms",
	"RecoverMs",
	"NormalAfter",
	"Note",
}
-- These keys have no printed column to supply a format.
local FORMAT = { TrafficKBps = "%.2f" }

-- Each phase pairs its label with the Config key that sets its countdown.
local PHASES = {
	Calibrate = { Text = "Calibrating CPU timing" },
	Setup = { Text = "Setting up" },
	Check = { Text = "Checking payloads" },
	Settle = { Text = "Waiting for the network to settle" },
	Baseline = { Text = "Baseline (idle)", Seconds = "Baseline" },
	Warmup = { Text = "Warm-up", Seconds = "Warmup" },
	Pause = { Text = "Pause", Seconds = "Gap" },
	Measure = { Text = "Measuring", Seconds = "Duration" },
	Drain = { Text = "Drain", Seconds = "Drain" },
	Collect = { Text = "Collecting results" },
	Quiet = { Text = "Quiet window", Seconds = "Quiet" },
	Save = { Text = "Saving results" },
	Results = { Text = "Results in" },
	Attack = { Text = "Security test (this client attacks)" },
	Security = { Text = "Security test" },
}

-- Text changes can generate traffic. Show the window length and suspend both the
-- countdown and time updates during network measurements.
local STILL = { Baseline = true, Measure = true, Drain = true, Quiet = true }

local WARNINGS = { "status", "focus", "throttled", "idle", "idleKick", "legend" }

local function isSecurity(lbl: string?): boolean
	return type(lbl) == "string" and string.sub(lbl, 1, 1) == "X"
end

local function columnsFor(lbl: string?, more: boolean, rpc: boolean, rounds: boolean?, sortKey: string?): { any }
	local source = Report.ColumnsFor(lbl)
	local security = isSecurity(lbl)
	local byKey = {}
	for _, c in source do
		byKey[c.Key] = c
	end
	local keys = {}
	if more then
		for _, c in source do
			table.insert(keys, c.Key)
			if c.Key == "Round" and not security then
				table.insert(keys, "TrafficKBps")
			end
		end
	elseif security then
		keys = DEFAULT_SECURITY
	else
		for _, key in if rpc then DEFAULT_RPC else DEFAULT do
			table.insert(keys, key)
			if key == "Lib" and rounds then
				table.insert(keys, "Round")
			end
		end
		if sortKey and not table.find(keys, sortKey) and (byKey[sortKey] or FORMAT[sortKey]) then
			table.insert(keys, #keys, sortKey) -- before Notes
		end
	end
	local out = {}
	for _, key in keys do
		local c = byKey[key]
		local words = WORDS[key]
		local text = key == "Lib" or key == "Note"
		table.insert(out, {
			Key = key,
			Title = if words then words[1] else (if c then c.Title else key),
			Unit = if words then words[2] else "",
			Format = (c and c.Format) or FORMAT[key] or "%.1f",
			Missing = c and c.Missing,
			Text = text,
			Width = if key == "Lib"
				then LIB_W
				elseif key == "Note" then NOTE_MIN
				elseif key == "Round" then ROUND_W
				else NUM_W,
		})
	end
	return out
end

-- Each cell has display text and a kind. Flags mark capped or throttled results and
-- "none" marks missing values.
local function cellText(col: any, row: any): (string, string)
	local v = row[col.Key]
	if v == nil then
		local missing = col.Missing and col.Missing(row)
		if missing then
			return if missing == "thrott" then "throttled" else missing, "flag"
		end
		return "-", "none"
	elseif type(v) == "number" then
		return string.format(col.Format, v), "num"
	end
	return tostring(v), "text"
end

-- The ticker runs four times a second, so write only text that changes.
local function put(lbl: any, text: string)
	if lbl.Text ~= text then
		lbl.Text = text
	end
end

local function hex(c: Color3): string
	return string.format("#%02X%02X%02X", math.round(c.R * 255), math.round(c.G * 255), math.round(c.B * 255))
end

-- Repeated rounds put a library in the table more than once. Its round identifies the
-- row.
local function rowKey(row: any): string
	return `{tostring(row.Lib)}#{tostring(row.Round)}`
end

-- Theme.Duration shows whole minutes or "under a minute". The ticker rebuilds the text
-- only when that changes.
local function minuteBucket(seconds: number): number
	return if seconds < 60 then -1 else math.round(seconds / 60)
end

function Gui.new(options: any?)
	local self = setmetatable({}, Gui)
	options = options or {}
	self.Config = options.Config or {}
	self.Studio = options.Studio ~= false
	self.LineupFor = options.Lineup
	self.Counts = options.Counts or {}
	self.Scenarios = {} :: { string }
	self.Info = {} :: { [string]: { Label: string, Title: string } }
	self.Rows = {} :: { [string]: { any } }
	self.Current = nil :: string?
	self.Latest = nil :: string?
	self.Follow = true
	self.More = false
	self.SortIndex = 1
	self.Tabs = {} :: { [string]: any }
	self.RowPool = {} :: { any }
	self.HeadPool = {} :: { any }
	self.Shown = {} :: { any }
	self.ShownKeys = {} :: { [string]: boolean }
	self.Hover = nil :: number?
	self.Picked = nil :: string?
	self.Phase = nil :: any
	self.PairLib = nil :: string?
	self.PairScenario = nil :: string?
	self.Prog = nil :: any
	self.StartedAt = nil :: number?
	self.PassKey = nil :: string?
	self.Slots = {} :: { string }
	self.TurnIndex = nil :: number? -- last library index before the run ends
	self.RunningLib = nil :: string?
	self.RunningRound = nil :: number? -- nil during the security pass
	self.LibPool = {} :: { any }
	self.LastRunning = nil :: number?
	self.State = {} :: any
	self.Alert = nil :: string?
	self.StatusText = nil :: string?
	self.Minimised = false
	self.ShowList = false
	self.Wide = true
	self.Compact = false
	self.SeveralRounds = false
	self.ResultsW = 900
	self.PanelH = 620
	self.Pad = PAD
	self.Warn = {} :: { [string]: any }
	-- The ticker remembers whole seconds left in the phase and whole minutes elapsed
	-- and remaining in the run.
	self.TickLeft = nil :: number?
	self.TickElapsed = nil :: number?
	self.TickRemain = nil :: number?
	self.PhaseText = ""
	self.CountText = ""

	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local screen = make("ScreenGui", {
		Name = "BenchLeaderboard",
		ResetOnSpawn = false,
		DisplayOrder = 5,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		-- Live clients send traffic for text changes when AutoLocalize is on.
		AutoLocalize = false,
	})
	Theme.Insets(screen)
	self.Screen = screen

	local root = make("Frame", {
		Name = "Root",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -PAD),
		Size = UDim2.fromOffset(1200, 600),
		BackgroundColor3 = C.Panel,
		BackgroundTransparency = Theme.PanelTransparency,
		BorderSizePixel = 0,
	}, screen)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, root)
	self.RootPadding = Theme.Padding(root, PAD, PAD, PAD, PAD)
	self.RootList = make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, root)
	self.Scale = make("UIScale", { Scale = 1 }, root)
	self.Root = root

	local header = make("Frame", {
		Name = "Header",
		LayoutOrder = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
	}, root)
	self.HeaderList = make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, header)
	local top = make("Frame", {
		Name = "Top",
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 26),
		BackgroundTransparency = 1,
	}, header)
	self.RunLine = label({
		Name = "RunLine",
		Size = UDim2.new(1, -120, 1, 0),
		Font = F.Medium,
		TextSize = S.Small,
		TextColor3 = C.Muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = "",
	}, top)
	local minimise = button({
		Name = "Minimise",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0, 104, 1, 0),
		Text = "Minimise",
	}, top)
	self.Title = label({
		Name = "Title",
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 26),
		Font = F.Bold,
		TextSize = S.Title,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = "Network library benchmark",
	}, header)
	self.Status = label({
		Name = "Status",
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 22),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		Font = F.Medium,
		TextSize = S.Phase,
		TextColor3 = C.Accent,
		Text = "Waiting for the server to start",
	}, header)
	local track = make("Frame", {
		Name = "ProgressTrack",
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 6),
		BackgroundColor3 = C.Raised,
		BorderSizePixel = 0,
	}, header)
	make("UICorner", { CornerRadius = UDim.new(0, 3) }, track)
	self.ProgressFill = make("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = C.Accent,
		BorderSizePixel = 0,
	}, track)
	make("UICorner", { CornerRadius = UDim.new(0, 3) }, self.ProgressFill)
	self.Progress = label({
		Name = "Progress",
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 18),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		Font = F.Body,
		TextSize = S.Small,
		TextColor3 = C.Muted,
		Text = "Progress shows once the first library starts.",
	}, header)

	make("Frame", {
		Name = "Divider",
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = C.Line,
		BorderSizePixel = 0,
	}, root)

	local body = make("Frame", {
		Name = "Body",
		LayoutOrder = 3,
		Size = UDim2.fromScale(1, 0),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
	}, root)
	make("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }, body)
	self.Body = body

	-- Narrow windows show a progress summary and a switch between libraries and
	-- results.
	local summary = make("Frame", {
		Name = "Summary",
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
		Visible = false,
	}, body)
	self.SummaryText = label({
		Name = "Text",
		Size = UDim2.new(1, -140, 1, 0),
		TextSize = S.Small,
		TextColor3 = C.Muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, summary)
	local listToggle = button({
		Name = "ListToggle",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0, 128, 1, 0),
		Text = "Show list",
	}, summary)
	self.Summary = summary

	local sidebar = make("Frame", {
		Name = "Libraries",
		Size = UDim2.new(0, SIDEBAR, 1, 0),
		BackgroundTransparency = 1,
	}, body)
	label({
		Name = "Heading",
		Size = UDim2.new(1, -80, 0, 22),
		Font = F.Medium,
		TextSize = S.Small,
		TextColor3 = C.Muted,
		Text = "Libraries",
	}, sidebar)
	self.LibCount = label({
		Name = "Count",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 0),
		Size = UDim2.fromOffset(80, 22),
		TextSize = S.Small,
		TextColor3 = C.Muted,
		TextXAlignment = Enum.TextXAlignment.Right,
	}, sidebar)
	self.LibList = make("ScrollingFrame", {
		Name = "List",
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 1, -28),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = C.Line,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		CanvasSize = UDim2.new(),
	}, sidebar)
	self.LibEmpty = label({
		Name = "Empty",
		Size = UDim2.new(1, -8, 0, 40),
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextSize = S.Small,
		TextColor3 = C.Dim,
		Text = "The run's libraries show here once the first one starts.",
	}, self.LibList)
	self.Sidebar = sidebar
	self.VLine = make("Frame", {
		Name = "Divider",
		Size = UDim2.new(0, 1, 1, 0),
		BackgroundColor3 = C.Line,
		BorderSizePixel = 0,
	}, body)

	local results = make("Frame", {
		Name = "Results",
		BackgroundTransparency = 1,
	}, body)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, results)
	self.Results = results
	local tabs = make("Frame", {
		Name = "Tabs",
		LayoutOrder = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
	}, results)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Wraps = true,
		Padding = UDim.new(0, 2),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, tabs)
	self.TabBar = tabs
	local toolbar = make("Frame", {
		Name = "Toolbar",
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 28),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
	}, results)
	-- Arrange stacks the scenario above the controls when the results area is narrow.
	self.ToolbarStack = make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	self.Describe = label({
		Name = "Scenario",
		LayoutOrder = 1,
		Size = UDim2.new(1, -CTRL_W - GAP, 0, 28),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		TextSize = S.Small,
		TextColor3 = C.Muted,
		Text = "Results appear here after each library finishes a scenario.",
	}, toolbar)
	local controls = make("Frame", {
		Name = "Controls",
		LayoutOrder = 2,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(CTRL_W, 28),
		BackgroundTransparency = 1,
	}, toolbar)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, controls)
	local function control(name: string, order: number, text: string): TextButton
		local b = button({
			Name = name,
			LayoutOrder = order,
			Size = UDim2.fromOffset(0, 28),
			AutomaticSize = Enum.AutomaticSize.X,
			Text = text,
		}, controls)
		Theme.Padding(b, 0, 10, 0, 10)
		return b
	end
	local follow = control("Follow", 1, "Follow the run")
	follow.Visible = false
	local sort = control("Sort", 2, "Sort: " .. SORT_KEYS[1].Title)
	local more = control("More", 3, "More columns")
	self.FollowButton, self.SortButton, self.MoreButton = follow, sort, more
	self.MinimiseButton, self.ListToggle = minimise, listToggle

	local tableArea = make("Frame", {
		Name = "Table",
		LayoutOrder = 3,
		Size = UDim2.fromScale(1, 0),
		BackgroundTransparency = 1,
	}, results)
	make("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }, tableArea)
	local wide = make("ScrollingFrame", {
		Name = "Columns",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.Line,
		ScrollingDirection = Enum.ScrollingDirection.X,
		CanvasSize = UDim2.new(),
	}, tableArea)
	self.Columns = wide
	self.Head = make("Frame", {
		Name = "Head",
		Size = UDim2.fromOffset(600, HEAD),
		BackgroundTransparency = 1,
	}, wide)
	self.HeadLine = make("Frame", {
		Name = "Rule",
		Position = UDim2.fromOffset(0, HEAD),
		Size = UDim2.fromOffset(0, 1), -- Redraw sets the width
		BackgroundColor3 = C.Line,
		BorderSizePixel = 0,
	}, wide)
	self.RowsFrame = make("ScrollingFrame", {
		Name = "Rows",
		Position = UDim2.fromOffset(0, HEAD + 2),
		Size = UDim2.new(0, 600, 1, -(HEAD + 2 + 8)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.Line,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		CanvasSize = UDim2.new(),
	}, wide)

	make("Frame", {
		Name = "Divider",
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = C.Line,
		BorderSizePixel = 0,
	}, root)

	local footer = make("Frame", {
		Name = "Footer",
		LayoutOrder = 5,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
	}, root)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, footer)
	local messages = make("ScrollingFrame", {
		Name = "Messages",
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 20),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = C.Line,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		CanvasSize = UDim2.new(),
	}, footer)
	self.Messages = messages
	self.MessagesList = make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, messages)
	self.Notes = label({
		Name = "Notes",
		LayoutOrder = 1,
		Size = UDim2.new(1, -8, 0, 20),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		TextColor3 = C.Muted,
		Text = "",
	}, messages)
	for i, id in WARNINGS do
		local frame = make("Frame", {
			Name = "Warning_" .. id,
			LayoutOrder = 1 + i,
			Size = UDim2.new(1, -8, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Visible = false,
		}, messages)
		local bar = make("Frame", {
			Name = "Bar",
			Position = UDim2.fromOffset(0, 1),
			Size = UDim2.fromOffset(3, 18),
			BackgroundColor3 = C.Warn,
			BorderSizePixel = 0,
		}, frame)
		local text = label({
			Name = "Text",
			Position = UDim2.fromOffset(12, 0),
			Size = UDim2.new(1, -12, 0, 20),
			AutomaticSize = Enum.AutomaticSize.Y,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, frame)
		self.Warn[id] = { Frame = frame, Bar = bar, Text = text, Shown = nil }
	end
	local logRow = make("Frame", {
		Name = "LogRow",
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
	}, footer)
	self.LogLine = label({
		Name = "LogLine",
		Size = UDim2.new(1, -170, 1, 0),
		TextWrapped = true,
		TextSize = S.Small,
		TextColor3 = C.Muted,
		Text = "",
	}, logRow)
	self.LogRow = logRow
	-- Minimising moves the Log button from the right of the footer to the right of the
	-- strip.
	self.LogSlot = make("Frame", {
		Name = "LogSlot",
		BackgroundTransparency = 1,
	}, logRow)
	self:PlaceLogSlot()

	local strip = make("Frame", {
		Name = "Strip",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -PAD),
		Size = UDim2.fromOffset(STRIP_MAX, STRIP_H),
		BackgroundColor3 = C.Panel,
		BackgroundTransparency = Theme.PanelTransparency,
		BorderSizePixel = 0,
		Visible = false,
	}, screen)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, strip)
	self.StripScale = make("UIScale", { Scale = 1 }, strip)
	local show = button({
		Name = "Show",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 8, 0.5, 0),
		Size = UDim2.fromOffset(72, 28),
		Text = "Show",
	}, strip)
	-- Two lines leave room for both the phase countdown and the overall time left.
	self.StripText = label({
		Name = "Text",
		Position = UDim2.fromOffset(92, 4),
		Size = UDim2.new(1, -92 - 150, 0, 20),
		Font = F.Medium,
		TextSize = S.Small,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, strip)
	self.StripCounts = label({
		Name = "Counts",
		Position = UDim2.fromOffset(92, 23),
		Size = UDim2.new(1, -92 - 150, 0, 18),
		TextSize = S.Tiny,
		TextColor3 = C.Muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, strip)
	local stripTrack = make("Frame", {
		Name = "ProgressTrack",
		Position = UDim2.new(0, 8, 1, -5),
		Size = UDim2.new(1, -16, 0, 3),
		BackgroundColor3 = C.Raised,
		BorderSizePixel = 0,
	}, strip)
	self.StripFill = make("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = C.Accent,
		BorderSizePixel = 0,
	}, stripTrack)
	self.Strip = strip
	self.ShowButton = show
	pcall(function()
		self.MessagesList:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
			self:FitMessages()
		end)
	end)

	minimise.Activated:Connect(function()
		self:SetMinimised(true)
	end)
	show.Activated:Connect(function()
		self:SetMinimised(false)
	end)
	sort.Activated:Connect(function()
		local index = self.SortIndex % #SORT_KEYS + 1
		for step = 1, #SORT_KEYS do
			local candidate = (self.SortIndex + step - 1) % #SORT_KEYS + 1
			if self.ShownKeys[SORT_KEYS[candidate].Key] then
				index = candidate
				break
			end
		end
		self.SortIndex = index
		sort.Text = "Sort: " .. SORT_KEYS[index].Title
		self:Redraw()
	end)
	more.Activated:Connect(function()
		self.More = not self.More
		more.Text = if self.More then "Fewer columns" else "More columns"
		self:Redraw()
	end)
	follow.Activated:Connect(function()
		self.Follow = true
		follow.Visible = false
		if self.Latest then
			self:Select(self.Latest)
		end
	end)
	listToggle.Activated:Connect(function()
		self.ShowList = not self.ShowList
		listToggle.Text = if self.ShowList then "Show results" else "Show list"
		self:Arrange()
	end)
	-- Background windows render slowly, so the results flag throttled client frames.
	pcall(function()
		UserInputService.WindowFocusReleased:Connect(function()
			self:SetWarning(
				"focus",
				"This window is not focused. Roblox slows the rendering of an unfocused window, so this pair's client "
					.. "FPS and frame cost read 'throttled'. Click the game view to focus it.",
				"Warn"
			)
		end)
		UserInputService.WindowFocused:Connect(function()
			self:SetWarning("focus", nil)
		end)
	end)
	if not self.Studio then
		self:SetWarning(
			"idleKick",
			"Live server: Roblox disconnects a player after 20 min without input. Move the mouse or press a key "
				.. "every few minutes.",
			"Muted"
		)
	end

	self:ShowRunLine()
	self:ShowNote()
	self:Tick(true)
	screen.Parent = playerGui
	Theme.WatchSize(screen, function(size)
		self:Layout(size)
	end)
	task.spawn(function()
		while screen.Parent do
			task.wait(TICK)
			self:Tick()
		end
	end)
	return self
end

function Gui:Layout(size: Vector2?)
	local scale, dw, dh = Theme.Fit(size)
	local wide = dw >= 1000
	local compact = dh < COMPACT_H
	local margin = if compact then 8 else PAD
	local pad = if compact then 10 else PAD
	local w = math.min(dw - 2 * margin, MAX_W)
	local share = dh * (if wide then 0.62 else 0.72)
	local h =
		math.min(dh - 2 * margin, if wide then 720 else 760, math.max(share, if wide then NEED_WIDE else NEED_NARROW))
	self.Scale.Scale = scale
	self.StripScale.Scale = scale
	local inset = UDim2.new(0.5, 0, 1, -math.round(margin * scale))
	self.Root.Position = inset
	self.Root.Size = UDim2.fromOffset(math.floor(w), math.floor(h))
	self.Strip.Position = inset
	self.Strip.Size = UDim2.fromOffset(math.floor(math.min(dw - 2 * margin, STRIP_MAX)), STRIP_H)
	if compact ~= self.Compact or pad ~= self.Pad then
		self.Compact = compact
		self.Pad = pad
		local p = UDim.new(0, pad)
		self.RootPadding.PaddingTop, self.RootPadding.PaddingBottom = p, p
		self.RootPadding.PaddingLeft, self.RootPadding.PaddingRight = p, p
		self.RootList.Padding = UDim.new(0, if compact then 8 else GAP)
		self.HeaderList.Padding = UDim.new(0, if compact then 2 else 4)
	end
	self.Wide = wide
	self.PanelW = w
	self.PanelH = math.floor(h)
	self:Arrange()
	self:FitMessages()
end

function Gui:FitMessages()
	local ok, size = pcall(function()
		return self.MessagesList.AbsoluteContentSize
	end)
	if not ok or typeof(size) ~= "Vector2" then
		return
	end
	local content = math.ceil(size.Y / math.max(self.Scale.Scale, 0.01) - 0.01)
	local cap = math.max(66, math.floor(self.PanelH * MESSAGES_SHARE))
	-- Hiding the frame can prevent its layout from measuring the text again.
	self.Messages.Size = UDim2.new(1, 0, 0, math.min(content, cap))
	self.Messages.CanvasSize = UDim2.fromOffset(0, content)
end

-- Wide windows show both panes. Narrow ones show one pane below the summary. Fit the
-- table to the resulting width.
function Gui:Arrange()
	local w = self.PanelW or MAX_W
	if self.Wide then
		local left = SIDEBAR + 2 * GAP + 1
		self.Summary.Visible = false
		self.Sidebar.Visible = true
		self.Sidebar.Position = UDim2.new()
		self.Sidebar.Size = UDim2.new(0, SIDEBAR, 1, 0)
		self.VLine.Visible = true
		self.VLine.Position = UDim2.fromOffset(SIDEBAR + GAP, 0)
		self.Results.Visible = true
		self.Results.Position = UDim2.fromOffset(left, 0)
		self.Results.Size = UDim2.new(1, -left, 1, 0)
		self.ResultsW = w - 2 * self.Pad - left
	else
		self.Summary.Visible = true
		self.VLine.Visible = false
		self.Sidebar.Visible = self.ShowList
		self.Sidebar.Position = UDim2.fromOffset(0, 36)
		self.Sidebar.Size = UDim2.new(1, 0, 1, -36)
		self.Results.Visible = not self.ShowList
		self.Results.Position = UDim2.fromOffset(0, 36)
		self.Results.Size = UDim2.new(1, 0, 1, -36)
		self.ResultsW = w - 2 * self.Pad
	end
	local roomy = self.ResultsW >= CTRL_W + 320
	local controls = self.SortButton.Parent
	self.ToolbarStack.Parent = if roomy then nil else self.Describe.Parent
	self.Describe.Size = if roomy then UDim2.new(1, -CTRL_W - GAP, 0, 28) else UDim2.new(1, 0, 0, 28)
	controls.AnchorPoint = if roomy then Vector2.new(1, 0) else Vector2.zero
	controls.Position = if roomy then UDim2.fromScale(1, 0) else UDim2.new()
	self:RefreshLibraries()
	self:Redraw()
end

function Gui:SetMinimised(minimised: boolean)
	self.Minimised = minimised
	self.Root.Visible = not minimised
	self.Strip.Visible = minimised
	local slot = self.LogSlot
	if minimised then
		slot.AnchorPoint = Vector2.new(1, 0.5)
		slot.Position = UDim2.new(1, -8, 0.5, -1)
		slot.Size = UDim2.fromOffset(130, 28)
		slot.Parent = self.Strip
	else
		slot.Parent = self.LogRow
		self:PlaceLogSlot()
	end
	self:Tick(true)
end

function Gui:PlaceLogSlot()
	local slot = self.LogSlot
	slot.AnchorPoint = Vector2.new(1, 0.5)
	slot.Position = UDim2.fromScale(1, 0.5)
	slot.Size = UDim2.fromOffset(150, 32)
end

-- The server can report an early end or stop responding.
function Gui:EndedEarly(): boolean
	return self.Alert ~= nil or self.State.Ended ~= nil
end

-- The closing Progress names the last library in the pass even after an early stop.
-- Keep showing the library whose turn was interrupted.
function Gui:ShownIndex(): number?
	local prog = self.Prog
	if not prog then
		return nil
	end
	if prog.Finished and self:EndedEarly() and self.TurnIndex then
		return self.TurnIndex
	end
	return tonumber(prog.LibIndex)
end

function Gui:Tick(force: boolean?)
	local now = os.clock()
	local phase = self.Phase
	local still = phase ~= nil and phase.Still == true
	local left = nil
	if phase and phase.Ends and not still then
		left = math.max(math.ceil(phase.Ends - now), 0)
	end
	local prog = self.Prog
	local elapsed, remain = nil, nil
	if prog then
		if self.StartedAt then
			elapsed = minuteBucket((prog.FinishedAt or now) - self.StartedAt)
		end
		if type(prog.SecondsLeft) == "number" then
			remain = minuteBucket(math.max(prog.SecondsLeft - (now - prog.At), 0))
		end
	end
	local phaseChanged = force or left ~= self.TickLeft
	local timesChanged = force or (not still and (elapsed ~= self.TickElapsed or remain ~= self.TickRemain))
	if not (phaseChanged or timesChanged) then
		return
	end
	self.TickLeft, self.TickElapsed, self.TickRemain = left, elapsed, remain
	local state = self.State
	local ended = self:EndedEarly()

	if phaseChanged then
		local text = "Waiting for the server to start"
		local tone = C.Accent
		if phase then
			text = phase.Text
			if still and phase.Length then
				text ..= ` · {phase.Length} s`
			elseif left and left > 0 then
				text ..= ` · {left} s left`
			end
		end
		if self.Alert then
			text = if state.Silent then "Server not responding" else "Ended early"
			tone = C.Bad
		elseif state.Done or (prog and prog.Finished) then
			tone = C.Text
		end
		self.PhaseText = text
		put(self.Status, text)
		if self.Status.TextColor3 ~= tone then
			self.Status.TextColor3 = tone
		end
	end

	if timesChanged and prog then
		local done, total = prog.Done or 0, math.max(prog.Total or 1, 1)
		local index = self:ShownIndex()
		local counts = {}
		if index and prog.Libs then
			table.insert(counts, `Library {index} of {prog.Libs}`)
		end
		table.insert(counts, `Test {math.min(done + (if prog.Finished then 0 else 1), total)} of {total}`)
		local tail = nil
		if prog.Finished then
			tail = if ended then nil else "finished"
		elseif type(prog.SecondsLeft) == "number" and not self.Alert then
			local text = Theme.Duration(math.max(prog.SecondsLeft - (now - prog.At), 0))
			tail = if text == "under a minute" then "under a minute left" else `about {text} left`
		end
		local count = table.concat(counts, " · ")
		local line = count
		if self.StartedAt then
			line ..= ` · {Theme.Duration((prog.FinishedAt or now) - self.StartedAt)} elapsed`
		end
		if tail then
			line ..= ` · {tail}`
			count ..= ` · {tail}`
		end
		self.CountText = count
		put(self.Progress, line)
	end

	if self.Minimised then
		local top = self.PhaseText
		if self.PairLib and not (prog and prog.Finished) then
			top = `{self.PairLib} · {top}`
		end
		put(self.StripText, top)
		put(self.StripCounts, self.CountText)
		local stripTone = if self.Alert then C.Bad else C.Text
		if self.StripText.TextColor3 ~= stripTone then
			self.StripText.TextColor3 = stripTone
		end
	end
end

-- Phase changes affect only text and colour so the layout and table stay put.
function Gui:SetPhase(kind: string, lib: string?, scenario: string?, text: string?, seconds: number?)
	local spec = PHASES[kind]
	local words = text or (if spec then spec.Text else kind)
	if kind == "Setup" and lib then
		words = `Setting up {lib}`
	end
	local length = seconds or (if spec and spec.Seconds then tonumber(self.Config[spec.Seconds]) else nil)
	self.Phase = {
		Kind = kind,
		Text = words,
		Ends = if length then os.clock() + length else nil,
		Length = length,
		Still = STILL[kind] == true,
	}
	if lib or scenario then
		self:SetPair(lib, scenario)
	end
	self:Tick(true)
end

-- A new library has no scenario until one is named.
function Gui:SetPair(lib: string?, scenario: string?)
	local nextScenario = self.PairScenario
	if lib and lib ~= self.PairLib then
		self.PairLib = lib
		nextScenario = nil
	end
	if scenario then
		nextScenario = scenario
	end
	if nextScenario ~= self.PairScenario then
		self.PairScenario = nextScenario
		self:MarkTabs()
	end
	self:ShowTitle()
	self:ShowRunningDetail()
end

function Gui:ShowTitle()
	local state = self.State
	local title
	if self.Alert and not state.Silent then
		title = "Run ended early"
	elseif self.Prog and self.Prog.Finished then
		title = "Run finished"
	elseif self.PairLib and self.PairScenario then
		local info = self.Info[self.PairScenario]
		local tag = if info then `{info.Label} ` else ""
		title = `{self.PairLib} · {tag}{Theme.ScenarioName(self.PairScenario)}`
	elseif self.PairLib then
		title = self.PairLib
	else
		title = "Network library benchmark"
	end
	put(self.Title, title)
end

function Gui:ShowRunLine()
	local config = self.Config
	local parts = {
		if type(config.Preset) == "string" then `{config.Preset} preset` else "Custom run",
		if self.Studio then "Studio" else "Live server",
	}
	if type(config.MinPlayers) == "number" and config.MinPlayers > 1 then
		table.insert(parts, `{config.MinPlayers} clients`)
	end
	local prog = self.Prog
	if prog then
		if type(prog.Pass) == "string" then
			table.insert(parts, (string.gsub(prog.Pass, "^%l", string.upper)))
		elseif prog.Rounds and prog.Rounds > 1 then
			table.insert(parts, `Round {prog.Round} of {prog.Rounds}`)
			if type(prog.Part) == "string" then
				table.insert(parts, if self.Info[prog.Part] then Theme.ScenarioName(prog.Part) else prog.Part)
			end
		end
	end
	put(self.RunLine, table.concat(parts, " · "))
end

-- An early end leaves a red warning until the next ordinary status line.
function Gui:SetStatus(text: string, alert: boolean?)
	if alert then
		local first = self.Alert == nil
		self.Alert = text
		self:SetWarning("status", text, "Bad")
		self:ShowTitle()
		if first then
			-- Mark the current library as stopped and the rest as unrun.
			self:RefreshLibraries()
		end
		self:Tick(true)
		return
	end
	if self.Alert then
		self.Alert = nil
		self:SetWarning("status", nil)
		self:ShowTitle()
		self:RefreshLibraries()
		self:Tick(true)
	end
	self.StatusText = text
	local lib, scenario, rest = string.match(text, "^(.-) / (%w+): (.*)$")
	if lib and scenario then
		self:SetPair(lib, scenario)
		if string.find(rest, "this client attacks", 1, true) then
			self:SetPhase("Attack")
		elseif string.find(rest, "^done %(quiet") then
			self:SetPhase("Quiet")
		elseif rest == "done" then
			self:SetPhase("Results")
		elseif not (rest == "baseline" or string.find(rest, "^measuring") or string.find(rest, "^quiet")) then
			-- The security suite sends step titles in place of phase messages.
			self:SetPhase("Security")
		end
		return
	end
	self:SetPhase("Status", nil, nil, text)
end

function Gui:SetProgress(msg: any)
	local now = os.clock()
	local prev = self.Prog
	local prog = table.clone(msg)
	prog.At = now
	if prog.Finished then
		prog.FinishedAt = if prev and prev.FinishedAt then prev.FinishedAt else now
		if prev and prog.Pass == nil then
			prog.Pass = prev.Pass
			prog.Round = prev.Round
			prog.Part, prog.Scenarios = prev.Part, prev.Scenarios
		end
	elseif tonumber(msg.LibIndex) then
		self.TurnIndex = tonumber(msg.LibIndex)
	end
	self.Prog = prog
	self.StartedAt = self.StartedAt or now
	local done, total = msg.Done or 0, math.max(msg.Total or 1, 1)
	local fill = UDim2.fromScale(math.clamp(done / total, 0, 1), 1)
	self.ProgressFill.Size = fill
	self.StripFill.Size = fill

	-- The server's order takes precedence over Runner/Lineup's prediction.
	local pass = if type(prog.Pass) == "string" then prog.Pass else nil
	local passKey = if pass then "pass:" .. pass else `round:{prog.Round or 1}:{prog.Part or ""}`
	local libs = tonumber(msg.Libs)
	if passKey ~= self.PassKey then
		self.PassKey = passKey
		local predicted = nil
		if self.LineupFor then
			local ok, list = pcall(self.LineupFor, prog.Round or 1, pass)
			predicted = if ok and type(list) == "table" then list else nil
		end
		if predicted and libs and #predicted ~= libs then
			predicted = nil
		end
		self.Slots = predicted or {}
	end
	if libs then
		for i = #self.Slots, libs + 1, -1 do
			self.Slots[i] = nil
		end
	end
	local index = tonumber(msg.LibIndex)
	if index and type(msg.Lib) == "string" and self.Slots[index] ~= msg.Lib then
		-- After a mismatch the remaining slots are unknown until the server names them.
		local wasPredicted = self.Slots[index] ~= nil
		self.Slots[index] = msg.Lib
		if wasPredicted and libs then
			for i = index + 1, libs do
				self.Slots[i] = nil
			end
		end
	end
	local running = if msg.Finished then nil else msg.Lib
	if type(msg.Lib) == "string" and not msg.Finished then
		self:SetPair(msg.Lib, nil)
	end
	-- Only the running round gets a marker. The security pass runs once across all
	-- rounds.
	local runningRound = if running and not pass then tonumber(prog.Round) else nil
	local changed = running ~= self.RunningLib or runningRound ~= self.RunningRound
	self.RunningLib = running
	self.RunningRound = runningRound
	self:ShowRunLine()
	self:ShowTitle()
	self:RefreshLibraries()
	if changed then
		self:Redraw()
	end
	self:Tick(true)
end

function Gui:LibStats(): { [string]: any }
	local stats = {}
	local prog = self.Prog
	local security = prog ~= nil and type(prog.Pass) == "string"
	local round = if prog then prog.Round else nil
	local part = if prog and type(prog.Scenarios) == "table" then prog.Scenarios else nil
	for scenario, rows in self.Rows do
		local info = self.Info[scenario]
		if isSecurity(info and info.Label) ~= security or part and not table.find(part, scenario) then
			continue
		end
		for _, row in rows do
			if not security and row.Round ~= nil and round ~= nil and row.Round ~= round then
				continue
			end
			local lib = row.Lib
			if type(lib) ~= "string" then
				continue
			end
			local st = stats[lib]
			if not st then
				st = {
					Tests = 0,
					Unsupported = 0,
					NotAdapted = 0,
					Excluded = 0,
					Failed = 0,
					NotRun = 0,
					SetupFailed = false,
					Stalled = false,
				}
				stats[lib] = st
			end
			st.Tests += 1
			if row.Note == "unsupported" then
				st.Unsupported += 1
			elseif row.Note == "not adapted yet" then
				st.NotAdapted += 1
			elseif row.Note == "excluded" then
				st.Excluded += 1
			elseif row.Note == "setup failed" then
				st.SetupFailed = true
			end
			if row.Stalled == "stalled" then
				st.Stalled = true
			elseif row.Stalled == "not run" then
				st.NotRun += 1
			elseif row.Invalid then
				st.Failed += 1
			end
		end
	end
	return stats
end

function Gui:LibRow(i: number): any
	local r = self.LibPool[i]
	if r then
		return r
	end
	local frame = make("Frame", {
		Name = "Library" .. i,
		Size = UDim2.new(1, -8, 0, ROW),
		BackgroundColor3 = C.Accent,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, self.LibList)
	make("UICorner", { CornerRadius = UDim.new(0, 4) }, frame)
	local name = label({
		Name = "Name",
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -96, 0, ROW),
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, frame)
	local state = label({
		Name = "State",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 0),
		Size = UDim2.fromOffset(84, ROW),
		TextSize = S.Small,
		TextXAlignment = Enum.TextXAlignment.Right,
	}, frame)
	local detail = label({
		Name = "Detail",
		Position = UDim2.fromOffset(8, ROW - 4),
		Size = UDim2.new(1, -16, 0, 18),
		TextSize = S.Tiny,
		TextColor3 = C.Muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Visible = false,
	}, frame)
	r = { Frame = frame, Name = name, State = state, Detail = detail }
	self.LibPool[i] = r
	return r
end

-- The scenario count depends on the security pass and Config.LaterRounds.
function Gui:PerLib(): number?
	local prog = self.Prog
	if prog and type(prog.Pass) == "string" then
		return self.Counts.Security
	end
	if prog and type(prog.Scenarios) == "table" then
		return #prog.Scenarios
	end
	if prog and (tonumber(prog.Round) or 1) > 1 and self.Counts.Later then
		return self.Counts.Later
	end
	return self.Counts.Regular
end

function Gui:RunningDetail(st: any?): string
	local tests = if st then st.Tests else 0
	local per = self:PerLib()
	local parts =
		{ if type(per) == "number" and per > 0 then `Test {math.min(tests + 1, per)} of {per}` else `Test {tests + 1}` }
	if self.PairScenario then
		local info = self.Info[self.PairScenario]
		table.insert(parts, (if info then `{info.Label} ` else "") .. Theme.ScenarioName(self.PairScenario))
	end
	return table.concat(parts, " · ")
end

function Gui:ShowRunningDetail()
	local index = self.LastRunning
	local r = index and self.LibPool[index]
	if r and r.Detail.Visible and self.Slots[index] == self.RunningLib then
		put(r.Detail, self:RunningDetail(self.Stats and self.Stats[self.RunningLib]))
	end
end

-- Finished libraries list unsupported, failed and unrun tests below their status.
local function doneDetail(st: any?): (string?, Color3)
	local extra = {}
	if st and st.Unsupported > 0 then
		table.insert(extra, `{st.Unsupported} unsupported`)
	end
	if st and (st.NotAdapted or 0) > 0 then
		table.insert(extra, `{st.NotAdapted} not adapted yet`)
	end
	if st and (st.Excluded or 0) > 0 then
		table.insert(extra, `{st.Excluded} excluded`)
	end
	if st and st.Failed > 0 then
		table.insert(extra, `{st.Failed} failed`)
	end
	if st and st.NotRun > 0 then
		table.insert(extra, `{st.NotRun} not run`)
	end
	if #extra == 0 then
		return nil, C.Muted
	end
	return table.concat(extra, " · "), if st.Failed > 0 then C.Warn else C.Muted
end

function Gui:RefreshLibraries()
	local prog = self.Prog
	local count = if prog and tonumber(prog.Libs) then tonumber(prog.Libs) else #self.Slots
	local index = self:ShownIndex() or 0
	local finished = prog ~= nil and prog.Finished == true
	local state = self.State
	local ended = self:EndedEarly()
	local per = self:PerLib()
	local stats = self:LibStats()
	self.Stats = stats
	local y = 0
	local done, running, waiting, notRun, stopped = 0, nil, 0, 0, nil
	local runningIndex = nil
	for i = 1, count do
		local lib = self.Slots[i]
		local st = if lib then stats[lib] else nil
		local text, tone, detail, detailTone = "waiting", C.Dim, nil, C.Muted
		local nameTone = C.Text
		local current = false
		local complete = st ~= nil and st.NotRun == 0 and type(per) == "number" and per > 0 and st.Tests >= per
		-- An early end interrupts the current library only if some tests remain.
		local turn = ended and i == index and not complete
		if st and (st.Stalled or st.NotRun > 0) then
			text, tone = "stalled", C.Bad
			detail, detailTone = "stalled the server", C.Bad
			stopped = stopped or `{lib} stalled the server`
		elseif st and st.SetupFailed then
			text, tone = "failed", C.Bad
			detail, detailTone = "setup failed", C.Bad
		elseif turn then
			text, tone = if state.Silent then "no answer" else "stopped", C.Bad
			stopped = stopped or ((lib or `Library {i}`) .. (if state.Silent then ": no answer" else " stopped"))
		elseif not ended and not finished and i == index and not state.Done then
			text, tone, current = "running", C.Accent, true
			detail, detailTone = self:RunningDetail(st), C.Accent
			running, runningIndex = lib, i
		elseif i <= index or (finished and not ended) then
			text, tone = "done", C.Muted
			detail, detailTone = doneDetail(st)
			done += 1
		elseif ended or state.Done then
			text, tone, nameTone = "not run", C.Dim, C.Muted
			notRun += 1
		else
			nameTone = C.Muted
			waiting += 1
		end
		local r = self:LibRow(i)
		local h = if detail then ROW + 18 else ROW
		r.Frame.Visible = true
		r.Frame.Position = UDim2.fromOffset(0, y)
		r.Frame.Size = UDim2.new(1, -8, 0, h)
		r.Frame.BackgroundTransparency = if current then Theme.RowTint else 1
		put(r.Name, lib or `Library {i}`)
		r.Name.TextColor3 = if lib then nameTone else C.Dim
		r.Name.Font = if current then F.Bold else F.Body
		put(r.State, text)
		r.State.TextColor3 = tone
		r.Detail.Visible = detail ~= nil
		if detail then
			put(r.Detail, detail)
			r.Detail.TextColor3 = detailTone
		end
		y += h
	end
	for i = count + 1, #self.LibPool do
		self.LibPool[i].Frame.Visible = false
	end
	self.LibEmpty.Visible = count == 0
	self.LibList.CanvasSize = UDim2.fromOffset(0, y)
	put(self.LibCount, if count > 0 and index > 0 then `{math.min(index, count)} of {count}` else "")
	local summary = { `Libraries: {done} done` }
	if running then
		table.insert(summary, `{running} running`)
	end
	if stopped then
		table.insert(summary, stopped)
	end
	if waiting > 0 then
		table.insert(summary, `{waiting} waiting`)
	end
	if notRun > 0 then
		table.insert(summary, `{notRun} not run`)
	end
	put(self.SummaryText, if count > 0 then table.concat(summary, " · ") else "Libraries: none started yet")
	if runningIndex and runningIndex ~= self.LastRunning then
		self.LibList.CanvasPosition = Vector2.new(0, math.max(0, (runningIndex - 4) * ROW))
	end
	self.LastRunning = runningIndex
end

-- Underline the selection and use the accent colour for the running scenario.
function Gui:MarkTabs()
	for id, tab in self.Tabs do
		local selected = id == self.Current
		local running = id == self.PairScenario
		tab.Button.TextColor3 = if running then C.Accent elseif selected then C.Text else C.Muted
		tab.Line.Visible = selected
	end
end

function Gui:Select(scenario: string)
	self.Current = scenario
	self.Hover = nil
	self:MarkTabs()
	self:Redraw()
end

function Gui:AddRow(scenario: string, lbl: string, title: string, row: any)
	if not self.Rows[scenario] then
		self.Rows[scenario] = {}
		self.Info[scenario] = { Label = lbl, Title = title }
		table.insert(self.Scenarios, scenario)
		local tab = make("TextButton", {
			Name = scenario,
			LayoutOrder = #self.Scenarios,
			Size = UDim2.fromOffset(0, 28),
			AutomaticSize = Enum.AutomaticSize.X,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Font = F.Medium,
			TextSize = S.Small,
			TextColor3 = C.Muted,
			Text = `{lbl} {Theme.ScenarioTab(scenario)}`,
		}, self.TabBar)
		-- At 1080p the 13 regular tabs take 946 of the 993 available design pixels.
		Theme.Padding(tab, 0, 6, 0, 6)
		local line = make("Frame", {
			Name = "Underline",
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, 1),
			Size = UDim2.new(1, 0, 0, 2),
			BackgroundColor3 = C.Text,
			BorderSizePixel = 0,
			Visible = false,
		}, tab)
		tab.Activated:Connect(function()
			self.Follow = scenario == self.Latest
			self.FollowButton.Visible = not self.Follow
			self:Select(scenario)
		end)
		self.Tabs[scenario] = { Button = tab, Line = line }
		self:ShowTitle()
	end
	-- Replace only duplicate reports. Keep every benchmark round.
	local rows = self.Rows[scenario]
	for i, r in rows do
		if r.Lib == row.Lib and r.Round == row.Round then
			table.remove(rows, i)
			break
		end
	end
	table.insert(rows, row)
	self.Latest = scenario
	-- Keep the throttle warning until the next result arrives.
	local throttled = type(row.CliFrameThrottled) == "number" and row.CliFrameThrottled > 0
	self:SetWarning(
		"throttled",
		if throttled
			then `{row.Lib} in {Theme.ScenarioName(scenario)}: the client frame numbers were throttled (the window `
				.. "was not focused), so they are left out of the results."
			else nil,
		"Warn"
	)
	if lbl and string.sub(lbl, 1, 1) ~= "X" and self.PairLib == row.Lib then
		self:SetPhase("Results")
	end
	self:RefreshLibraries()
	if self.Follow or self.Current == nil then
		self:Select(scenario)
	elseif self.Current == scenario then
		self:Redraw()
	end
end

-- Match the server's sort tiers by putting validated, lossless rows first. Security
-- rows always sort by name.
local function sorted(rows: { any }, sort: any, security: boolean): { any }
	local out = table.clone(rows)
	table.sort(out, function(a, b)
		local function tier(row)
			return if row.Invalid or (row.LossPct or 0) > 0 then 2 elseif row.LossPct == nil then 1 else 0
		end
		if security then
			return tostring(a.Lib) < tostring(b.Lib)
		end
		if tier(a) ~= tier(b) then
			return tier(a) < tier(b)
		end
		local x, y = a[sort.Key], b[sort.Key]
		if x == nil then
			return false
		end
		if y == nil then
			return true
		end
		if sort.Desc then
			return x > y
		end
		return x < y
	end)
	return out
end

function Gui:Cell(parent: Instance): TextLabel
	return label({
		Name = "Cell",
		Size = UDim2.fromOffset(NUM_W, ROW),
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, parent)
end

function Gui:TableRow(i: number): any
	local r = self.RowPool[i]
	if r then
		return r
	end
	local frame = make("TextButton", {
		Name = "Row" .. i,
		Size = UDim2.fromOffset(600, ROW),
		BackgroundColor3 = C.Raised,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
	}, self.RowsFrame)
	local bar = make("Frame", {
		Name = "Current",
		Size = UDim2.new(0, 3, 1, 0),
		BackgroundColor3 = C.Accent,
		BorderSizePixel = 0,
		Visible = false,
	}, frame)
	r = { Frame = frame, Bar = bar, Cells = {}, Index = i }
	frame.MouseEnter:Connect(function()
		self.Hover = r.Index
		self:ShowNote()
	end)
	frame.MouseLeave:Connect(function()
		if self.Hover == r.Index then
			self.Hover = nil
			self:ShowNote()
		end
	end)
	frame.Activated:Connect(function()
		local row = self.Shown[r.Index]
		if row then
			local key = rowKey(row)
			self.Picked = if self.Picked == key then nil else key
			self:Redraw()
		end
	end)
	self.RowPool[i] = r
	return r
end

-- Reuse the pooled controls on a new result, click or resize. Keep table work outside
-- measured windows.
function Gui:Redraw()
	local scenario = self.Current
	if not scenario then
		return
	end
	local info = self.Info[scenario]
	local security = isSecurity(info.Label)
	local rows = sorted(self.Rows[scenario] or {}, SORT_KEYS[self.SortIndex], security)
	local rpc = false
	local firstRound, mixed = nil, false
	for _, row in rows do
		if row.RpcP50Ms ~= nil then
			rpc = true
		end
		if row.Round ~= nil then
			firstRound = firstRound or row.Round
			mixed = mixed or row.Round ~= firstRound
		end
	end
	-- Show rounds when the run or the table spans more than one.
	local prog = self.Prog
	local repeats = tonumber(prog and prog.Rounds) or tonumber(self.Config.Repeat) or 1
	local several = repeats > 1 or mixed
	local sortKey = SORT_KEYS[self.SortIndex].Key
	local cols = columnsFor(info.Label, self.More, rpc, several, sortKey)
	self.SeveralRounds = several and not security
	table.clear(self.ShownKeys)
	for _, col in cols do
		self.ShownKeys[col.Key] = true
	end
	-- Security results always appear in name order.
	self.SortButton.Visible = not security
	local area = math.max(self.ResultsW - 8, 200)
	local fixed = 8
	for _, col in cols do
		if col.Key ~= "Note" then
			fixed += col.Width + CELL_GAP
		end
	end
	local noteW = math.max(if self.More then 260 else NOTE_MIN, area - fixed - 8)
	local width = fixed + noteW + 8
	local x = 8
	for j, col in cols do
		col.X = x
		col.W = if col.Key == "Note" then noteW else col.Width
		x += col.W + CELL_GAP
		local head = self.HeadPool[j]
		if not head then
			head = label({
				Name = "Head",
				TextYAlignment = Enum.TextYAlignment.Bottom,
				RichText = true,
				TextWrapped = true,
				Font = F.Medium,
				TextSize = S.Small,
			}, self.Head)
			self.HeadPool[j] = head
		end
		head.Visible = true
		head.Position = UDim2.fromOffset(col.X, 0)
		head.Size = UDim2.fromOffset(col.W, HEAD - 4)
		head.TextXAlignment = if col.Text then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right
		head.TextColor3 = if col.Key == sortKey and not security then C.Text else C.Muted
		head.Text = if col.Unit ~= ""
			then `{col.Title}<br/><font color="{hex(C.Dim)}" size="{S.Tiny}">{col.Unit}</font>`
			else col.Title
	end
	for j = #cols + 1, #self.HeadPool do
		self.HeadPool[j].Visible = false
	end
	self.Head.Size = UDim2.fromOffset(width, HEAD)
	self.HeadLine.Size = UDim2.fromOffset(width, 1)
	self.RowsFrame.Size = UDim2.new(0, width, 1, -(HEAD + 2 + 8))
	self.Columns.CanvasSize = UDim2.new(0, width, 1, 0)

	local legend = false
	for i, row in rows do
		local r = self:TableRow(i)
		local current = self:IsRunningRow(row, security)
		local picked = self.Picked ~= nil and rowKey(row) == self.Picked
		local quiet = row.Note == "unsupported"
			or row.Note == "not adapted yet"
			or row.Note == "excluded"
			or row.Note == "setup failed"
		r.Frame.Visible = true
		r.Frame.Position = UDim2.fromOffset(0, (i - 1) * ROW)
		r.Frame.Size = UDim2.fromOffset(width, ROW)
		if current then
			r.Frame.BackgroundColor3 = C.Accent
			r.Frame.BackgroundTransparency = Theme.RowTint
		elseif picked then
			r.Frame.BackgroundColor3 = C.Line
			r.Frame.BackgroundTransparency = 0.2
		else
			r.Frame.BackgroundColor3 = C.Raised
			r.Frame.BackgroundTransparency = if i % 2 == 0 then 0.35 else 1
		end
		r.Bar.Visible = current
		for j, col in cols do
			local cell = r.Cells[j]
			if not cell then
				cell = self:Cell(r.Frame)
				r.Cells[j] = cell
			end
			local text, kind = cellText(col, row)
			cell.Visible = true
			cell.Position = UDim2.fromOffset(col.X, 0)
			cell.Size = UDim2.fromOffset(col.W, ROW)
			cell.Text = text
			cell.TextXAlignment = if col.Text then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right
			cell.Font = if kind == "num" then F.Mono elseif col.Key == "Lib" and current then F.Bold else F.Body
			cell.TextSize = if kind == "num" then S.Mono else S.Body
			local tone = C.Text
			if quiet or kind == "none" then
				tone = C.Dim
			elseif kind == "flag" then
				tone = C.Warn
				legend = true
			elseif col.Key == "Note" then
				tone = C.Muted
			elseif col.Key == "LossPct" and (row.Invalid or (row.LossPct or 0) > 0) then
				tone = C.Bad
			end
			cell.TextColor3 = tone
		end
		for j = #cols + 1, #r.Cells do
			r.Cells[j].Visible = false
		end
	end
	for i = #rows + 1, #self.RowPool do
		self.RowPool[i].Frame.Visible = false
	end
	self.RowsFrame.CanvasSize = UDim2.fromOffset(0, #rows * ROW)
	self.Shown = rows
	if self.Hover and not rows[self.Hover] then
		self.Hover = nil
	end
	put(
		self.Describe,
		`{info.Label} {Theme.ScenarioName(scenario)}: {info.Title}`
			.. (if #rows == 1 then " (1 library so far)" else ` ({#rows} libraries so far)`)
	)
	self:SetWarning(
		"legend",
		if legend
			then "capped: the client's frame rate sat at its cap, so no frame cost is measured. throttled: the window "
				.. "was not focused, so its frame numbers are left out."
			else nil,
		"Muted"
	)
	self:ShowNote()
end

-- Regular rows must match the running round as well as the library during a regular
-- pass. The security pass runs only once.
function Gui:IsRunningRow(row: any, securityTable: boolean?): boolean
	if row.Lib == nil or row.Lib ~= self.RunningLib then
		return false
	end
	local round = self.RunningRound
	return securityTable == true or round == nil or type(row.Round) ~= "number" or row.Round == round
end

-- Hover takes precedence over selection, then the running library supplies the note.
function Gui:ShowNote()
	local rows = self.Shown
	local row = if self.Hover then rows[self.Hover] else nil
	if not row then
		local info = self.Current and self.Info[self.Current]
		local security = isSecurity(info and info.Label)
		for _, r in rows do
			if if self.Picked then rowKey(r) == self.Picked else self:IsRunningRow(r, security) then
				row = r
				break
			end
		end
	end
	local text
	if row then
		local note = if type(row.Note) == "string" and row.Note ~= "" then row.Note else "no notes"
		local round = if self.SeveralRounds and row.Round ~= nil then ` (round {row.Round})` else ""
		text = `Notes · {row.Lib}{round}: {note}`
	elseif #rows > 0 and not self.Compact then
		text = "Point at or click a row to read its notes in full."
	else
		-- The scenario line already explains when results arrive.
		text = ""
	end
	put(self.Notes, text)
	self.Notes.Visible = text ~= ""
end

-- Bad shows red, Warn amber and Muted subdued text. A nil message hides the warning.
function Gui:SetWarning(id: string, text: string?, tone: string?)
	local w = self.Warn[id]
	if not w then
		return
	end
	local key = if text then `{tone}\0{text}` else nil
	if w.Shown == key then
		return
	end
	w.Shown = key
	w.Frame.Visible = text ~= nil
	if text then
		w.Text.Text = text
		w.Text.TextColor3 = if tone == "Muted" then C.Muted else C.Text
		w.Bar.BackgroundColor3 = if tone == "Bad" then C.Bad elseif tone == "Warn" then C.Warn else C.Line
	end
end

-- A nil idle time means the player is active again.
function Gui:SetIdle(minutes: number?)
	self:SetWarning(
		"idle",
		if minutes
			then `Idle for {minutes} min. Roblox disconnects idle players at 20 min: move the mouse or press a key.`
			else nil,
		"Bad"
	)
end

-- The runner's log state sets the log line, strip colour and unrun libraries.
function Gui:SetRunState(state: any)
	local old = self.State
	if
		old.Capture == state.Capture
		and old.Held == state.Held
		and old.Ended == state.Ended
		and old.Silent == state.Silent
		and old.Done == state.Done
		and old.Final == state.Final
	then
		return
	end
	self.State = state
	local held = tonumber(state.Held) or 0
	local text
	if not state.Capture then
		text = "Log capture is off (Config.Capture): copy the Output window at the end instead."
	elseif state.Final then
		text = "The whole run's log is ready: open Log and copy every page, in order, into one file."
	elseif state.Ended then
		text = "The run ended early. Open Log and copy every page, in order, before you close this server."
	elseif state.Done then
		text = "All tests are done; the whole log is on its way. Log shows the log so far meanwhile."
	else
		text = `Log so far: the server's lines from {held} finished {if held == 1 then "test" else "tests"}. `
			.. "Log builds a copy you can paste."
	end
	put(self.LogLine, text)
	if old.Ended ~= state.Ended or old.Done ~= state.Done or old.Silent ~= state.Silent then
		self:ShowTitle()
		self:RefreshLibraries()
	end
	self:Tick(true)
end

return Gui
