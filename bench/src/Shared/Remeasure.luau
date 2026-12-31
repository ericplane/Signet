--!strict
-- Checks the ranked realm's CPU noise floor to decide whether to repeat a pair and
-- which attempt to keep.

local Remeasure = {}

export type Settings = {
	Max: number,
	Abs: number,
	Rel: number,
	Cells: { [string]: { string } },
}

Remeasure.METHOD = "a pair is measured again (fresh Baseline, the same schedule; up to Max more times) when the "
	.. "realm the CPU standing ranks in its scenario (Cells) has a bracket total whose floor exceeds both Abs ms/s and "
	.. "Rel x the total (any client's, on the clients); the first attempt that passes is kept, else the narrowest floor"

function Remeasure.Settings(config: any): Settings?
	local settings = config.Remeasure
	if type(settings) ~= "table" or type(settings.Max) ~= "number" or settings.Max < 1 then
		return nil
	end
	return settings
end

--- Return the realm whose CPU counts towards rank in this scenario or nil for neither.
function Remeasure.Realm(settings: Settings, scenarioId: string): string?
	for realm, ids in settings.Cells do
		if table.find(ids, scenarioId) then
			return realm
		end
	end
	return nil
end

local function why(settings: Settings, cpu: any, side: string): string?
	if type(cpu) ~= "table" or cpu.Method ~= "bracket" then
		return nil
	end
	local total, floor = cpu.MsPerSec, cpu.NoiseMsPerSec
	if type(total) ~= "number" or type(floor) ~= "number" then
		return nil
	end
	local limit = math.max(settings.Abs, settings.Rel * math.max(total, 0))
	if floor <= limit then
		return nil
	end
	return string.format("%s floor %.3f > %.3f ms/s (total %.3f)", side, floor, limit, total)
end

--- Explain a disturbed server reading or the first disturbed client reading. Return nil
--- if the readings pass.
function Remeasure.Disturbed(settings: Settings, realm: string, server: any, clients: { any }): string?
	if realm == "Server" then
		return why(settings, server.SpanCpu, "server")
	end
	for _, c in clients do
		local text = why(settings, c.SpanCpu, "client")
		if text then
			return text
		end
	end
	return nil
end

function Remeasure.Evidence(rec: any): { [string]: any }
	local function reading(cpu: any): { [string]: any }?
		if type(cpu) ~= "table" then
			return nil
		end
		return { Method = cpu.Method, MsPerSec = cpu.MsPerSec, NoiseMsPerSec = cpu.NoiseMsPerSec }
	end
	local server = rec.Server
	local clients = {}
	for _, c in rec.Clients do
		table.insert(clients, {
			Name = c.Name,
			Cpu = reading(c.SpanCpu),
			Sent = c.Sent,
			Received = c.Received,
			SendErrors = c.SendErrors,
			Corrupt = c.Corrupt,
		})
	end
	local row = rec.Summary
	return {
		Server = {
			Cpu = reading(server.SpanCpu),
			Sent = server.Sent,
			SendErrors = server.SendErrors,
			Corrupt = server.Corrupt,
		},
		Clients = clients,
		LossPct = row.LossPct,
		LossS2C = row.LossS2C,
		LossC2S = row.LossC2S,
		Invalid = row.Invalid,
	}
end

function Remeasure.Prefix(realm: string): string
	return if realm == "Server" then "Srv" else "Cli"
end

return Remeasure
