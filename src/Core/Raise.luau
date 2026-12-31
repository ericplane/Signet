--!strict
-- Inlining makes fixed stack levels unreliable, so find the caller by source.

local Raise = {}

local SIGNET = script.Parent.Parent

-- Chunk names are Instance paths such as ReplicatedStorage.Packages.Signet.Api. A
-- loadstring chunk may be quoted.
local function inside(source: string, rootName: string): boolean
	local from = 1
	while true do
		local at = string.find(source, rootName, from, true)
		if at == nil then
			return false
		end
		local before = if at > 1 then string.sub(source, at - 1, at - 1) else ""
		local after = string.sub(source, at + #rootName, at + #rootName)
		if
			(before == "" or before == '"' or before == "=" or before == "@")
			and (after == "" or after == "." or after == '"')
		then
			return true
		end
		from = at + 1
	end
end

function Raise.Outside(root: Instance, message: string): never
	local rootName, signetName = root:GetFullName(), SIGNET:GetFullName()
	local level = 2
	while true do
		local source = debug.info(level, "s")
		if source == nil then
			-- Without an external frame, report the immediate caller.
			error(message, 2)
		end
		if source ~= "[C]" and not inside(source, rootName) and not inside(source, signetName) then
			error(message, level)
		end
		level += 1
	end
end

function Raise.User(message: string): never
	return Raise.Outside(SIGNET, message)
end

--- Formats a value for an error message.
function Raise.Describe(value: any): string
	if type(value) == "string" then
		return string.format("%q", value)
	elseif value == nil then
		return "nil"
	end
	return `{typeof(value)} {tostring(value)}`
end

--- SignetTest marks each simulated player's metatable. Explain why the player belongs
--- to another runtime, or return nil for other values. The default flag identifies the
--- game's runtime.
function Raise.SimPlayer(value: any, default: boolean): string?
	local meta = if type(value) == "table" then getmetatable(value) else nil
	if type(meta) ~= "table" or rawget(meta, "SimPlayer") ~= true then
		return nil
	elseif default then
		return `{tostring(value)} of a SignetTest sim, which has a Net of its own. In the test, give your code sim.ServerNet and sim.Server.`
	end
	return `{tostring(value)} of another SignetTest sim. Take the player from this sim's sim.Players.`
end

return table.freeze(Raise)
