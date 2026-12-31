--!nonstrict
-- Builds the client panel's library list using the server's selection, resume and
-- shuffle order.

local Lineup = {}

-- The registry lists adapters in run order and finds names without regard to case.
local function selected(config: any, registry: any): { string }
	local list = {}
	if config.Only then
		local a = registry.Find(config.Only)
		if a then
			table.insert(list, a.Name)
		end
		return list
	end
	local skip = {}
	for _, n in config.Skip or {} do
		skip[string.lower(n)] = true
	end
	local wanted = if type(config.Libraries) == "string" then { config.Libraries } else config.Libraries or {}
	for _, n in wanted do
		if n ~= "All" then
			skip[string.lower(n)] = true
		end
	end
	for _, n in wanted do
		if n == "All" then
			for _, a in registry.List do
				if not skip[string.lower(a.Name)] and not table.find(list, a.Name) then
					table.insert(list, a.Name)
				end
			end
		else
			local a = registry.Find(n)
			if a then
				table.insert(list, a.Name)
			end
		end
	end
	return list
end

-- StartAt includes the named library and StartAfter skips it. An unknown name leaves
-- the list intact.
local function resume(config: any, list: { string }): { string }
	local key = if type(config.StartAt) == "string" then "StartAt" else "StartAfter"
	local name = config[key]
	if type(name) ~= "string" then
		return list
	end
	for i, lib in list do
		if string.lower(lib) == string.lower(name) then
			local first = if key == "StartAt" then i else i + 1
			return table.move(list, first, #list, 1, {})
		end
	end
	return list
end

--- Security passes keep the configured order. A nil pass selects a regular round and
--- follows the server's shuffle or reversal on even rounds.
function Lineup.Order(config: any, registry: any, round: number, pass: string?): { string }
	local order = resume(config, selected(config, registry))
	if pass == nil and config.Shuffle then
		local rng = Random.new(config.Seed + round)
		for i = #order, 2, -1 do
			local j = rng:NextInteger(1, i)
			order[i], order[j] = order[j], order[i]
		end
	elseif pass == nil and config.Alternate ~= false then
		local resumes = if type(config.Resumes) == "table" then tonumber(config.Resumes.Round) or 1 else 1
		if (resumes + round - 1) % 2 == 0 then
			for i = 1, #order // 2 do
				order[i], order[#order + 1 - i] = order[#order + 1 - i], order[i]
			end
		end
	end
	return order
end

return Lineup
