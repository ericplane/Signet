--!optimize 1
--!strict
-- Presets validates rate limits and returns frozen settings.

local Defaults = require(script.Parent.Parent.Core.Defaults)
local Raise = require(script.Parent.Parent.Core.Raise)
local Shapes = require(script.Parent.Parent.Core.Shapes)

export type Rate = { PerSecond: number, Burst: number }

local PRESET_ORDER = { "Default", "Input", "Action", "Economy", "Chat", "Upload", "Rpc" }
local RATE_KEYS = { "PerSecond", "Burst" }
-- The handshake stores the global rate in a u16. Use that ceiling at definition time
-- until the server supplies its limits.
local MAX_PER_SECOND = 65535

local Presets = {}

local function didYouMean(key: string, valid: { string }): string?
	local Options = (require :: any)(script.Parent.Parent.Schema.Options)
	return Options.DidYouMean(key, valid)
end

local describe = Raise.Describe

local function isFinite(n: any): boolean
	return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

local function fromName(name: string, path: string): (Rate, string)
	local preset: { PerSecond: number, Burst: number }? = (Defaults.RatePresets :: any)[name]
	if preset == nil then
		local suggestion = didYouMean(name, PRESET_ORDER)
		local valid = table.concat(PRESET_ORDER, ", ")
		local hint = if suggestion ~= nil
			then ` (did you mean '{suggestion}'? valid: {valid})`
			else ` (valid: {valid}, or \{ PerSecond = n, Burst = n })`
		error(`Signet: {path}: unknown RateLimit preset '{name}'{hint}`, 0)
	end
	return preset :: Rate, name
end

local function fromTable(spec: { [any]: any }, path: string): Rate
	for key in spec do
		if type(key) ~= "string" or (key ~= "PerSecond" and key ~= "Burst") then
			local name = tostring(key)
			local suggestion = if type(key) == "string" then didYouMean(key, RATE_KEYS) else nil
			local hint = if suggestion ~= nil then `did you mean '{suggestion}'? ` else ""
			error(`Signet: {path}: unknown RateLimit key '{name}' ({hint}valid: PerSecond, Burst)`, 0)
		end
	end
	local perSecond = spec.PerSecond
	if not isFinite(perSecond) or perSecond <= 0 or perSecond > MAX_PER_SECOND then
		error(
			`Signet: {path}: RateLimit.PerSecond must be a number in (0, {MAX_PER_SECOND}] (the most Server.Limits.EventsPerSecond can be), got {describe(
				perSecond
			)}`,
			0
		)
	end
	local burst = spec.Burst
	if burst == nil then
		burst = math.max(1, 2 * perSecond)
	elseif not isFinite(burst) or burst < 1 then
		error(`Signet: {path}: RateLimit.Burst must be a finite number >= 1, got {describe(burst)}`, 0)
	end
	return table.freeze({ PerSecond = perSecond, Burst = burst }) :: Rate
end

function Presets.Resolve(spec: any, isCall: boolean, path: string): ({ PerSecond: number, Burst: number }, string?)
	if spec == nil then
		return fromName(if isCall then "Rpc" else "Default", path)
	elseif type(spec) == "string" then
		return fromName(spec, path)
	elseif type(spec) == "table" then
		return fromTable(spec, path), nil
	end
	error(
		`Signet: {path}: RateLimit must be a preset name ({table.concat(PRESET_ORDER, ", ")}) or \{ PerSecond = n, Burst = n }, got {describe(
			spec
		)}`,
		0
	)
end

--- Rejects a Cost above the client's burst allowance or an explicit member rate above
--- the global rate. Presets can use the lower global limit.
function Presets.AboveGlobal(record: Shapes.DefineRecord, limits: any): string?
	local global, burst = limits.EventsPerSecond, limits.EventsBurst
	for _, member in record.Members do
		local options = member.Options
		if member.C2S and options.Cost > burst then
			return `Signet: {member.FullName}: Cost is {options.Cost}, above Server.Limits.EventsBurst ({burst}, the most a client may spend at once), so it could never be sent. Lower Cost, or raise Server.Limits.EventsBurst in ServerScriptService.SignetConfig`
		end
		local rate = options.RateLimit
		if rate ~= nil and options.RatePreset == nil and rate.PerSecond > global then
			return `Signet: {member.FullName}: RateLimit.PerSecond is {rate.PerSecond}, above Server.Limits.EventsPerSecond ({global}, the player's global events rate), so it could never be reached. Lower RateLimit.PerSecond, or raise Server.Limits.EventsPerSecond in ServerScriptService.SignetConfig`
		end
	end
	return nil
end

function Presets.IsUploadOrStricter(rate: { PerSecond: number, Burst: number }): boolean
	local upload = Defaults.RatePresets.Upload
	return rate.PerSecond <= upload.PerSecond and rate.Burst <= upload.Burst
end

return Presets
