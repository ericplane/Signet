--!nonstrict
-- Displays the combined server and client Output for copying at the end of a run.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Capture = require(ReplicatedStorage:WaitForChild("Bench"):WaitForChild("Shared"):WaitForChild("Capture"))

local LogPanel = {}
LogPanel.__index = LogPanel

local function make(class: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(class)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

-- Without Runner/Theme the panel needs only these colours, fonts and sizes.
local function fallbackTheme(): any
	return {
		Color = {
			Panel = Color3.fromRGB(21, 23, 28),
			Raised = Color3.fromRGB(31, 34, 41),
			Line = Color3.fromRGB(48, 52, 61),
			Text = Color3.fromRGB(236, 238, 242),
			Muted = Color3.fromRGB(166, 172, 184),
			Accent = Color3.fromRGB(106, 164, 255),
		},
		Font = {
			Body = Enum.Font.Gotham,
			Medium = Enum.Font.GothamMedium,
			Bold = Enum.Font.GothamBold,
			Mono = Enum.Font.Code,
		},
		Size = { Title = 20, Body = 15, Small = 14, Tiny = 13 },
	}
end

function LogPanel.new(options: any?)
	local self = setmetatable({}, LogPanel)
	options = options or {}
	local theme = options.Theme or fallbackTheme()
	local C, F, S = theme.Color, theme.Font, theme.Size
	self.Pack = nil :: string?
	self.Plain = nil :: string?
	self.Pages = {} :: { string }
	self.Page = 1
	self.Compact = true
	self.Info = ""
	-- Partial marks a log built during the run. Waiting defers the build until the pair
	-- ends.
	self.Partial = false
	self.IsWaiting = false
	self.OnOpen = nil :: (() -> ())?
	self.OnBuild = nil :: ((now: boolean) -> ())?

	local function button(name: string, text: string, order: number, width: number, parent: Instance): TextButton
		local b = make("TextButton", {
			Name = name,
			LayoutOrder = order,
			Size = UDim2.fromOffset(width, 30),
			BackgroundColor3 = C.Raised,
			BorderSizePixel = 0,
			Font = F.Medium,
			TextSize = S.Small,
			TextColor3 = C.Text,
			Text = text,
		}, parent)
		make("UICorner", { CornerRadius = UDim.new(0, 4) }, b)
		return b
	end
	local function text(props: { [string]: any }, parent: Instance): TextLabel
		local p = {
			BackgroundTransparency = 1,
			Font = F.Body,
			TextSize = S.Small,
			TextColor3 = C.Muted,
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = "",
		}
		for k, v in props do
			p[k] = v
		end
		return make("TextLabel", p, parent)
	end

	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local screen = make("ScreenGui", {
		Name = "BenchLog",
		ResetOnSpawn = false,
		DisplayOrder = 10,
		Enabled = false,
		AutoLocalize = false,
	}, playerGui)
	if options.Theme then
		options.Theme.Insets(screen)
	end
	self.Screen = screen

	local root = make("Frame", {
		Name = "Root",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.8, 0.86),
		BackgroundColor3 = C.Panel,
		BorderSizePixel = 0,
	}, screen)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, root)
	make("UIPadding", {
		PaddingTop = UDim.new(0, 16),
		PaddingBottom = UDim.new(0, 16),
		PaddingLeft = UDim.new(0, 16),
		PaddingRight = UDim.new(0, 16),
	}, root)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, root)

	local top = make(
		"Frame",
		{ Name = "Top", LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1 },
		root
	)
	self.Title = text({
		Name = "Title",
		Size = UDim2.new(1, -110, 1, 0),
		Font = F.Bold,
		TextSize = S.Title,
		TextColor3 = C.Text,
		Text = "Run log",
	}, top)
	local close = button("Close", "Close", 0, 96, top)
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.fromScale(1, 0)

	self.Help = text({
		Name = "Help",
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 20),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextColor3 = C.Text,
		TextSize = S.Body,
	}, root)

	local bar = make(
		"Frame",
		{ Name = "Pages", LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1 },
		root
	)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, bar)
	self.Prev = button("Prev", "Previous", 1, 92, bar)
	self.PageLabel = text({
		Name = "Page",
		LayoutOrder = 2,
		Size = UDim2.fromOffset(110, 30),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = C.Text,
		Font = F.Medium,
		Text = "Page 1 of 1",
	}, bar)
	self.Next = button("Next", "Next", 3, 92, bar)
	self.Select = button("Select", "Select page", 4, 118, bar)
	self.Mode = button("Mode", "View: compact", 5, 136, bar)
	self.Build = button("Build", "Refresh", 6, 104, bar)
	self.Build.Visible = false

	local scroll = make("ScrollingFrame", {
		Name = "Text",
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 120),
		BackgroundColor3 = C.Raised,
		BorderSizePixel = 0,
		ScrollBarThickness = 8,
		ScrollBarImageColor3 = C.Line,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(0, 0, 0, 0),
	}, root)
	make("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }, scroll)
	make("UIPadding", {
		PaddingTop = UDim.new(0, 8),
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 4),
	}, scroll)
	self.Scroll = scroll
	self.Box = make("TextBox", {
		Size = UDim2.new(1, -14, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		ClearTextOnFocus = false,
		TextEditable = false,
		MultiLine = true,
		TextWrapped = true,
		Font = F.Mono,
		TextSize = S.Tiny,
		TextColor3 = C.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Text = "",
	}, scroll)

	if options.Theme then
		local fitTheme = options.Theme
		local scale = make("UIScale", { Scale = 1 }, root)
		fitTheme.WatchSize(screen, function(size)
			local s, dw, dh = fitTheme.Fit(size)
			scale.Scale = s
			root.Size = UDim2.fromOffset(math.floor(math.min(dw - 32, 1200)), math.floor(math.min(dh - 32, dh * 0.9)))
		end)
	end

	-- The button opens the log so far during a run and the complete log at the end.
	local holder = options.Parent
	if holder == nil then
		holder = make("ScreenGui", { Name = "BenchLogButton", ResetOnSpawn = false, DisplayOrder = 9 }, playerGui)
		if options.Theme then
			options.Theme.Insets(holder)
		end
	end
	self.Open = make("TextButton", {
		Name = "Log",
		AnchorPoint = if options.Parent then Vector2.zero else Vector2.new(1, 1),
		Position = if options.Parent then UDim2.new() else UDim2.new(1, -16, 1, -16),
		Size = if options.Parent then UDim2.fromScale(1, 1) else UDim2.fromOffset(140, 32),
		BackgroundColor3 = C.Raised,
		BorderSizePixel = 0,
		Font = F.Bold,
		TextSize = S.Small,
		-- The button ends the reading order and gives the label a contrast ratio of 6.3
		-- to 1.
		TextColor3 = C.Accent,
		Text = "Log",
		Visible = false,
	}, holder)
	make("UICorner", { CornerRadius = UDim.new(0, 4) }, self.Open)

	self.Mode.Activated:Connect(function()
		if not self.IsWaiting then
			self:SetCompact(not self.Compact)
		end
	end)
	self.Prev.Activated:Connect(function()
		self:ShowPage(self.Page - 1)
	end)
	self.Next.Activated:Connect(function()
		self:ShowPage(self.Page + 1)
	end)
	self.Select.Activated:Connect(function()
		self.Box:CaptureFocus()
		self.Box.SelectionStart = 1
		self.Box.CursorPosition = #self.Box.Text + 1
	end)
	self.Build.Activated:Connect(function()
		if self.OnBuild then
			self.OnBuild(self.IsWaiting)
		end
	end)
	close.Activated:Connect(function()
		screen.Enabled = false
		self.Open.Visible = true
	end)
	self.Open.Activated:Connect(function()
		if self.OnOpen then
			self.OnOpen()
		else
			self:Reveal()
		end
	end)
	return self
end

function LogPanel:Reveal()
	self.Screen.Enabled = true
	self.Open.Visible = false
end

-- Show the run state on the Log button while the panel is closed.
function LogPanel:SetButton(text: string)
	self.Open.Text = text
	self.Open.Visible = not self.Screen.Enabled
end

function LogPanel:Waiting(info: string)
	self.IsWaiting = true
	self.Pages = {}
	self.Title.Text = "Run log: the log so far"
	self.Help.Text = info
	self.Build.Text = "Build now"
	self.Build.Visible = self.OnBuild ~= nil
	self:ShowPage(1)
	self:Reveal()
end

function LogPanel:SetCompact(compact: boolean)
	if not compact and self.Plain == nil and self.Pack ~= nil then
		self.Plain = Capture.Unpack(self.Pack)
	end
	if compact and self.Pack == nil then
		compact = false
	end
	self.Compact = compact
	self.Pages = if compact
		then Capture.PackPages(self.Pack)
		else Capture.Pages(
			self.Plain or "(the log could not be unpacked here; use the compact view)",
			Capture.PAGE_CHARS
		)
	local count = #self.Pages
	local pages = if count == 1 then "1 page" else `{count} pages`
	self.Mode.Text = if compact then "View: compact" else "View: plain"
	-- Every pair can change the log, so copy pages from a single build.
	local partial = if self.Partial
		then " Copy all of them before you close or refresh; they belong to this build only."
		else ""
	self.Help.Text = if compact
		then `{self.Info}  Compact, {pages}: copy every page, in order, into one file (Select page, Ctrl+C, paste; `
			.. "then Next for the next page), then: lune run lune/bench-unpack -- <file>. It checks every page and "
			.. `names any to copy again.{partial}`
		else `{self.Info}  Plain, {pages}: copy every page, in order, into one file (Select page, Ctrl+C, paste; `
			.. `then Next for the next page), then: python bench/tools/collect.py <file>{partial}`
	self:ShowPage(1)
end

function LogPanel:ShowPage(page: number)
	page = math.clamp(page, 1, math.max(#self.Pages, 1))
	self.Page = page
	self.Box.Text = self.Pages[page] or ""
	self.PageLabel.Text = `Page {page} of {math.max(#self.Pages, 1)}`
	self.Scroll.CanvasPosition = Vector2.zero
end

-- Show plain text only if packing fails. A partial log holds the run so far and Refresh
-- builds it again.
function LogPanel:Show(pack: string?, plain: string?, info: string, partial: boolean?)
	self.Pack = pack
	self.Plain = plain
	self.Info = info
	self.Partial = partial == true
	self.IsWaiting = false
	self.Title.Text = if self.Partial then "Run log: the log so far" else "Run log: the whole run"
	self.Build.Text = "Refresh"
	self.Build.Visible = self.Partial and self.OnBuild ~= nil
	self:SetCompact(pack ~= nil)
	self:Reveal()
end

return LogPanel
