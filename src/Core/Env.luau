--!strict
-- Environment checks cache their answers and also work outside Roblox.

export type Overrides = {
	Studio: boolean?,
	Realm: ("Server" | "Client")?,
	Running: boolean?,
	Actor: boolean?,
	Live: boolean?,
}

local Env = {}

local overrides: Overrides = {}
local cache: { [string]: any } = {}

-- Frequent callers read this cache directly and call InActor only on a miss.
Env.ActorState = { Value = nil :: boolean? }

-- The first Studio or simulated runtime enables Validate.Misnamed so a misspelt
-- optional field fails the send.
Env.CheckNames = false

-- While any SignetTest simulation remains alive, some errors include instructions for
-- tests.
Env.Sims = 0

local function runService(): any
	local ok, rs = pcall(function()
		return (game :: any):GetService("RunService")
	end)
	return if ok then rs else nil
end

-- GetService may fail in a parallel Actor. Retry misses in the serial phase.
local function blocked(rs: any): boolean
	return rs == nil and Env.InActor()
end

function Env.IsStudio(): boolean
	if overrides.Studio ~= nil then
		return overrides.Studio
	end
	if cache.Studio == nil then
		local rs = runService()
		if blocked(rs) then
			return false
		end
		local ok, value = pcall(function()
			return rs ~= nil and rs:IsStudio()
		end)
		cache.Studio = ok and value == true
	end
	return cache.Studio
end

--- Returns nil outside a Roblox realm.
function Env.Realm(): ("Server" | "Client")?
	if overrides.Realm ~= nil then
		return overrides.Realm
	end
	if cache.Realm == nil then
		local rs = runService()
		if blocked(rs) then
			return nil
		end
		local realm: string? = nil
		pcall(function()
			if rs ~= nil then
				realm = if rs:IsServer() then "Server" else "Client"
			end
		end)
		cache.Realm = realm or false
	end
	local realm = cache.Realm
	return if realm == false then nil else realm
end

--- Only published games are live. Studio and mock worlds are always excluded.
function Env.IsLive(): boolean
	if overrides.Live ~= nil then
		return overrides.Live
	end
	if cache.Live == nil then
		if blocked(runService()) then
			return false
		end
		local ok, placeId = pcall(function()
			return (game :: any).PlaceId
		end)
		cache.Live = ok and type(placeId) == "number" and placeId ~= 0 and not Env.IsStudio()
	end
	return cache.Live
end

--- Edit mode can enter Play, so check again on every call.
function Env.IsRunning(): boolean
	if overrides.Running ~= nil then
		return overrides.Running
	end
	local rs = runService()
	local ok, value = pcall(function()
		return rs ~= nil and rs:IsRunning()
	end)
	return ok and value == true
end

--- In Roblox only Actors can synchronize. A yield-boundary error identifies a parallel
--- Actor. Emulators may implement synchronize as a no-op, so they use the desynchronize
--- probe.
function Env.InActor(): boolean
	if overrides.Actor ~= nil then
		Env.ActorState.Value = overrides.Actor
		return overrides.Actor
	end
	if cache.Actor == nil then
		local inActor = false
		local taskLib: any = task
		if taskLib ~= nil and taskLib.desynchronize ~= nil then
			local ok, problem = pcall(taskLib.synchronize)
			inActor = if ok
				then debug.info(taskLib.synchronize, "s") == "[C]" or pcall(taskLib.desynchronize)
				else string.find(tostring(problem), "yield", 1, true) ~= nil
		end
		cache.Actor = inActor
	end
	Env.ActorState.Value = cache.Actor
	return cache.Actor
end

function Env.ActorText(name: string): string
	return `Signet: '{name}' was called inside an Actor (a separate Luau VM). Signet's network runs on the main VM: an Actor's event sends cross to it (Fire, FireAll, FireAllEach, FireList, FireExcept, FireGroup), and everything else is called there.`
end

function Env.Override(values: Overrides?)
	overrides = values or {}
	table.clear(cache)
	Env.ActorState.Value = nil
end

return Env
