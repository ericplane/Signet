--!strict
-- Compares the requested network impairment with the settings the Studio command
-- recorded.

local Impairment = {}

Impairment.ATTRIBUTE = "NetSim"

-- Describe reads Studio's network simulation settings in this order.
Impairment.KEYS = table.freeze({
	"InboundNetworkMinDelayMs",
	"InboundNetworkJitterMs",
	"InboundNetworkLossPercent",
	"OutboundNetworkMinDelayMs",
	"OutboundNetworkJitterMs",
	"OutboundNetworkLossPercent",
	"IncomingReplicationLag",
})

Impairment.RANGES = table.freeze({
	InboundNetworkMinDelayMs = 1000,
	InboundNetworkJitterMs = 1000,
	InboundNetworkLossPercent = 0.5,
	OutboundNetworkMinDelayMs = 1000,
	OutboundNetworkJitterMs = 1000,
	OutboundNetworkLossPercent = 0.5,
	IncomingReplicationLag = 10,
})

local function preset(inbound: { number }, outbound: { number }): { [string]: number }
	return table.freeze({
		InboundNetworkMinDelayMs = inbound[1],
		InboundNetworkJitterMs = inbound[2],
		InboundNetworkLossPercent = inbound[3],
		OutboundNetworkMinDelayMs = outbound[1],
		OutboundNetworkJitterMs = outbound[2],
		OutboundNetworkLossPercent = outbound[3],
		IncomingReplicationLag = 0,
	})
end

Impairment.PRESETS = table.freeze({
	HomeWiFi = preset({ 30, 12, 0.2 }, { 30, 15, 0.3 }),
	["4G"] = preset({ 45, 20, 0.4 }, { 55, 30, 0.5 }),
	Bad3G = preset({ 150, 70, 0.5 }, { 180, 90, 0.5 }),
})
Impairment.PRESET_ORDER = table.freeze({ "HomeWiFi", "4G", "Bad3G" })
Impairment.PRESET_NAMES = table.freeze({ HomeWiFi = "Home Wi-Fi", ["4G"] = "4G/LTE", Bad3G = "Bad 3G" })

Impairment.PING_UNRECORDED_MS = 20
Impairment.DELAY_PRESET_MIN_MS = 60

export type Values = { [string]: number }

export type Applied = {
	Recorded: boolean,
	Values: Values?, -- settings read back after writing
	Name: string?,
	By: string?,
	Error: string?,
}

export type Label = {
	Network: string?, -- nil for a clean network
	Status: string,
	Text: string,
	Values: Values?,
	AppliedName: string?,
	By: string?,
	Configured: string?,
	-- The orchestrator warns once per run about missing or mismatched settings.
	Note: string?,
}

local function short(v: any, n: number): string?
	return if type(v) == "string" and v ~= "" then string.sub(v, 1, n) else nil
end

function Impairment.Read(attribute: any, decode: (string) -> any): Applied
	if attribute == nil then
		return { Recorded = false }
	end
	if type(attribute) ~= "string" then
		return {
			Recorded = false,
			Error = `the {Impairment.ATTRIBUTE} attribute is a {typeof(attribute)}, not JSON text`,
		}
	end
	local ok, data = pcall(decode, attribute)
	if not ok or type(data) ~= "table" or type(data.Values) ~= "table" then
		return { Recorded = false, Error = `the {Impairment.ATTRIBUTE} attribute is not JSON with Values` }
	end
	local values: Values = {}
	for _, key in Impairment.KEYS do
		local v = data.Values[key]
		if type(v) ~= "number" or v ~= v or v < 0 or v == math.huge then
			return {
				Recorded = false,
				Error = `the {Impairment.ATTRIBUTE} attribute's {key} is missing or not a number from 0`,
			}
		end
		values[key] = v
	end
	return { Recorded = true, Values = values, Name = short(data.Name, 40), By = short(data.By, 80) }
end

local function num(v: number): string
	if v == math.floor(v) and math.abs(v) < 1e9 then
		return string.format("%d", v)
	end
	local text = string.format("%.3g", v)
	return text
end

--- Describe inbound and outbound delay and jitter in ms, loss in percent and
--- replication lag in seconds.
function Impairment.Describe(values: Values): string
	local parts = {}
	for _, side in { "Inbound", "Outbound" } do
		local delay = values[side .. "NetworkMinDelayMs"] or 0
		local jitter = values[side .. "NetworkJitterMs"] or 0
		local loss = values[side .. "NetworkLossPercent"] or 0
		if delay ~= 0 or jitter ~= 0 or loss ~= 0 then
			table.insert(
				parts,
				`{string.lower(side)} delay {num(delay)} ms, jitter {num(jitter)} ms, loss {num(loss)} %`
			)
		end
	end
	local lag = values.IncomingReplicationLag or 0
	if lag ~= 0 then
		table.insert(parts, `replication lag {num(lag)} s`)
	end
	return if #parts == 0 then "no impairment" else table.concat(parts, "; ")
end

local function zero(values: Values): boolean
	for _, key in Impairment.KEYS do
		if (values[key] or 0) ~= 0 then
			return false
		end
	end
	return true
end

local function same(a: Values, b: Values): boolean
	for _, key in Impairment.KEYS do
		if math.abs((a[key] or 0) - (b[key] or 0)) > 1e-6 then
			return false
		end
	end
	return true
end

--- Return nil for zero impairment and the preset ID for an exact match. Other settings
--- use a custom key with the values in words.
function Impairment.NameOf(values: Values): string?
	if zero(values) then
		return nil
	end
	for _, id in Impairment.PRESET_ORDER do
		if same(values, Impairment.PRESETS[id]) then
			return id
		end
	end
	return "custom: " .. Impairment.Describe(values)
end

function Impairment.Label(applied: Applied, configured: string?, studio: boolean?, pingMs: number?): Label
	local configuredName = if type(configured) == "string" and configured ~= "" then configured else nil
	if applied.Recorded and applied.Values then
		local values = applied.Values
		local delays = (values.InboundNetworkMinDelayMs or 0) + (values.OutboundNetworkMinDelayMs or 0)
		if
			type(pingMs) == "number"
			and (
				(delays >= Impairment.DELAY_PRESET_MIN_MS and pingMs < Impairment.PING_UNRECORDED_MS)
				or (studio == true and delays == 0 and pingMs >= Impairment.PING_UNRECORDED_MS)
			)
		then
			local rounded = math.floor(pingMs + 0.5)
			return {
				Network = `record disagrees (ping {rounded} ms)`,
				Status = "record disagrees",
				Text = `recorded {Impairment.Describe(values)}, but the ping reads {rounded} ms`,
				Values = values,
				AppliedName = applied.Name,
				By = applied.By,
				Configured = configuredName,
				Note = `the {Impairment.ATTRIBUTE} record's delays add {num(delays)} ms, but the clients' ping reads `
					.. `{rounded} ms: the record is stale (left in the place, or the Network Simulator changed `
					.. "settings().Network after it was written), so the run is labelled record disagrees, never clean "
					.. "nor the recorded network",
			}
		end
		local name = Impairment.NameOf(values)
		local label: Label = {
			Network = name,
			Status = if name then "applied" else "none applied",
			Text = if name
				then (if Impairment.PRESET_NAMES[name]
					then `{Impairment.PRESET_NAMES[name]}: {Impairment.Describe(values)}`
					else Impairment.Describe(values))
				else "none applied (the applier recorded every setting at 0)",
			Values = values,
			AppliedName = applied.Name,
			By = applied.By,
			Configured = configuredName,
		}
		if configuredName and configuredName ~= name then
			label.Note = `Config.Impairment is "{configuredName}", but the applier recorded `
				.. (if name then `{name}` else "no impairment")
				.. `: the run is labelled {name or "clean"}`
		end
		return label
	end
	local why = applied.Error
		or `nothing recorded the network simulation (the {Impairment.ATTRIBUTE} attribute of ReplicatedStorage.Bench)`
	if configuredName then
		return {
			Network = `{configuredName} (not recorded)`,
			Status = "not recorded",
			Text = `Config.Impairment {configuredName}, not recorded: {why}`,
			Configured = configuredName,
			Note = `Config.Impairment is "{configuredName}", but {why}: a game script cannot read settings().Network, `
				.. "so the run is labelled not recorded (bench/tools/netsim.luau applies a preset and records it)",
		}
	end
	if studio == true and type(pingMs) == "number" and pingMs >= Impairment.PING_UNRECORDED_MS then
		local rounded = math.floor(pingMs + 0.5)
		return {
			Network = `not recorded (ping {rounded} ms)`,
			Status = "not recorded",
			Text = `not recorded, ping {rounded} ms in Studio`,
			Note = `the clients' ping reads {rounded} ms in Studio (loopback reads 0.2-2 ms) and {why}: the Network `
				.. "Simulator is probably on, so the run is labelled not recorded, never clean",
		}
	end
	return {
		Network = nil,
		Status = "none recorded",
		Text = if applied.Error then `none recorded ({applied.Error})` else "none recorded",
		Note = applied.Error,
	}
end

--- Sort in place and return the median or nil for an empty list.
function Impairment.Median(values: { number }): number?
	local n = #values
	if n == 0 then
		return nil
	end
	table.sort(values)
	return if n % 2 == 1 then values[(n + 1) // 2] else (values[n // 2] + values[n // 2 + 1]) / 2
end

return Impairment
