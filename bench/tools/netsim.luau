-- Applies a Studio network preset from the command bar and records the settings the
-- engine accepts. Set APPLY to "restore" to restore the saved settings, which persist
-- after Play stops.

local APPLY: any = "4G"

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local bench = ReplicatedStorage:FindFirstChild("Bench")
assert(bench, "no ReplicatedStorage.Bench: build or load the bench place first")
local Impairment = require(bench:WaitForChild("Shared"):WaitForChild("Impairment")) :: any
-- selene: allow(undefined_variable) -- Roblox global (Plugin capability); not in the pinned lint standard
local network = settings().Network

local function read(): { [string]: number }
	local out = {}
	for _, key in Impairment.KEYS do
		out[key] = network[key]
	end
	return out
end

local function write(values: { [string]: number })
	for _, key in Impairment.KEYS do
		network[key] = values[key] or 0
	end
end

local BEFORE = "NetSimBefore"
if APPLY == "restore" then
	local saved = bench:GetAttribute(BEFORE)
	local values = if type(saved) == "string" then HttpService:JSONDecode(saved) else {}
	write(values)
	local now = read()
	bench:SetAttribute(BEFORE, nil)
	bench:SetAttribute(Impairment.ATTRIBUTE, nil)
	print(`[netsim] restored: {Impairment.Describe(now)} ({HttpService:JSONEncode(now)})`)
	return
end

local wanted: { [string]: number }
local name: string
if type(APPLY) == "string" then
	local preset = Impairment.PRESETS[APPLY]
	assert(preset, `unknown preset '{APPLY}' (HomeWiFi, 4G, Bad3G, a table of values, or "restore")`)
	wanted, name = preset, APPLY
else
	assert(type(APPLY) == "table", 'APPLY is a preset name, a table of values or "restore"')
	wanted, name = APPLY, "custom"
end
local before = read()
if bench:GetAttribute(BEFORE) == nil then
	bench:SetAttribute(BEFORE, HttpService:JSONEncode(before))
end
write(wanted)
local applied = read()
bench:SetAttribute(
	Impairment.ATTRIBUTE,
	HttpService:JSONEncode({ Values = applied, Name = name, By = "bench/tools/netsim.luau" })
)
print(
	`[netsim] applied {name}: {Impairment.Describe(applied)}; labelled {Impairment.NameOf(applied) or "clean"}; `
		.. `before: {HttpService:JSONEncode(before)}`
)
