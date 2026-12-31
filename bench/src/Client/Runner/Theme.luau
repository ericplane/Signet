--!nonstrict
-- Both client panels share these colours, type sizes and safe area settings.

local Theme = {}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

-- On Panel the WCAG contrast ratios are 15.4 for Text, 7.9 for Muted, 4.3 for Dim, 7.1
-- for Accent, 9.7 for Warn and 7.3 for Bad.
Theme.Color = {
	Panel = rgb(21, 23, 28),
	Raised = rgb(31, 34, 41),
	Line = rgb(48, 52, 61),
	Text = rgb(236, 238, 242),
	Muted = rgb(166, 172, 184),
	Dim = rgb(118, 124, 136),
	Accent = rgb(106, 164, 255),
	Warn = rgb(236, 182, 84),
	Bad = rgb(255, 128, 118),
}
Theme.PanelTransparency = 0.04
Theme.RowTint = 0.84

local function font(name: string, fallback: string): Enum.Font
	local ok, value = pcall(function()
		return (Enum.Font :: any)[name]
	end)
	return if ok and value then value else (Enum.Font :: any)[fallback]
end

Theme.Font = {
	Body = font("BuilderSans", "Gotham"),
	Medium = font("BuilderSansMedium", "GothamMedium"),
	Bold = font("BuilderSansBold", "GothamBold"),
	-- Reserve the monospace font for table numbers and log text.
	Mono = font("RobotoMono", "Code"),
}

Theme.Size = {
	Title = 20,
	Phase = 16,
	Body = 15,
	Mono = 14,
	Small = 14,
	Tiny = 13,
}

Theme.Pad = 16
Theme.Gap = 12
Theme.Row = 24

--- Apply properties before parenting the new Instance.
function Theme.Make(class: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(class)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

function Theme.Label(props: { [string]: any }, parent: Instance?): TextLabel
	local p = {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Font = Theme.Font.Body,
		TextSize = Theme.Size.Body,
		TextColor3 = Theme.Color.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		Text = "",
	}
	for k, v in props do
		p[k] = v
	end
	return Theme.Make("TextLabel", p, parent)
end

function Theme.Button(props: { [string]: any }, parent: Instance?): TextButton
	local p = {
		BackgroundColor3 = Theme.Color.Raised,
		BorderSizePixel = 0,
		AutoButtonColor = true,
		Font = Theme.Font.Medium,
		TextSize = Theme.Size.Small,
		TextColor3 = Theme.Color.Text,
		Text = "",
	}
	for k, v in props do
		p[k] = v
	end
	local b = Theme.Make("TextButton", p, parent)
	Theme.Make("UICorner", { CornerRadius = UDim.new(0, 4) }, b)
	return b
end

function Theme.Padding(parent: Instance, top: number, right: number, bottom: number, left: number)
	return Theme.Make("UIPadding", {
		PaddingTop = UDim.new(0, top),
		PaddingRight = UDim.new(0, right),
		PaddingBottom = UDim.new(0, bottom),
		PaddingLeft = UDim.new(0, left),
	}, parent)
end

--- Keep the panel inside the device safe area and below the Roblox top bar. Engines and
--- simulators without these properties keep their defaults.
function Theme.Insets(screen: ScreenGui)
	pcall(function()
		screen.IgnoreGuiInset = false
		screen.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
		screen.SafeAreaCompatibility = Enum.SafeAreaCompatibility.FullscreenExtension
		screen.ClipToDeviceSafeArea = true
	end)
end

--- Returns the safe area in pixels or nil until the size is readable. AbsoluteSize
--- already excludes the top bar.
function Theme.SafeSize(screen: ScreenGui): Vector2?
	local ok, size = pcall(function()
		return screen.AbsoluteSize
	end)
	if ok and typeof(size) == "Vector2" and size.X > 0 and size.Y > 0 then
		return size
	end
	return nil
end

--- Returns the scale and the area in design pixels. The scale is 1 at 1000 pixels high
--- and normally ranges from 0.8 to 1.6. A limit of size.X / 760 leaves room for the
--- narrow layout.
function Theme.Fit(size: Vector2?): (number, number, number)
	local w = if size then size.X else 1920
	local h = if size then size.Y else 1022
	local scale = math.clamp(h / 1000, 0.8, 1.6)
	scale = math.max(0.6, math.min(scale, w / 760))
	return scale, w / scale, h / scale
end

function Theme.WatchSize(screen: ScreenGui, fn: (Vector2?) -> ())
	fn(Theme.SafeSize(screen))
	pcall(function()
		screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			fn(Theme.SafeSize(screen))
		end)
	end)
end

function Theme.Duration(seconds: number): string
	if seconds < 60 then
		return "under a minute"
	end
	local minutes = math.round(seconds / 60)
	if minutes < 60 then
		return `{minutes} min`
	end
	return `{minutes // 60} h {minutes % 60} min`
end

local SCENARIOS = {
	EntitiesMoving20 = { "Moving entities, 20 Hz", "20 Hz" },
	EntitiesMoving60 = { "Moving entities, 60 Hz", "60 Hz" },
	EntitiesStatic = { "Static entities", "Static" },
	SmallEvents = { "Small events", "Small" },
	SmallEventsStress = { "Small events, stress", "Stress" },
	Booleans = { "Booleans", "Booleans" },
	MixedStrings = { "Mixed strings", "Mixed" },
	RpcRoundTrip = { "RPC round trip", "RPC" },
	Burst = { "Burst", "Burst" },
	MixedBroadcast60 = { "Mixed broadcast, 60 Hz", "Broadcast" },
	LargePayload = { "Large payload", "Large" },
	InstanceRefs = { "Instance references", "Refs" },
	ManyEvents = { "Many events", "Many" },
	CraftedValues = { "Crafted values", "Crafted" },
	RemoteSpyRefire = { "Remote spy re-fire", "Re-fire" },
	MalformedCalls = { "Malformed calls", "Malformed" },
	OversizedCalls = { "Oversized calls", "Oversized" },
	NestedBombs = { "Nested bombs", "Bombs" },
}

local function split(id: string): string
	return (string.gsub(id, "(%l)(%u)", "%1 %2"))
end

function Theme.ScenarioName(id: string): string
	local known = SCENARIOS[id]
	return if known then known[1] else split(id)
end

function Theme.ScenarioTab(id: string): string
	local known = SCENARIOS[id]
	return if known then known[2] else split(id)
end

return Theme
