--!strict
-- Invoke raises a transport failure that Net.IsCallFailure can recognise.

local Types = require(script.Parent.Parent.Types)
local Const = require(script.Parent.Parent.Core.Const)

local Failure = {}

local Meta = {}
Meta.__tostring = function(self: any): string
	return Const.Prefix .. self.Call .. " failed: " .. self.Error
end

function Failure.New(callError: Types.CallError, callName: string, detail: string?): Types.CallFailure
	local failure = setmetatable({ Error = callError, Call = callName, Detail = detail }, Meta)
	return (table.freeze(failure) :: any) :: Types.CallFailure
end

function Failure.Is(value: unknown): boolean
	if type(value) == "table" then
		return getmetatable(value :: any) == Meta
	end
	-- Invoke uses this string when Studio would display the failure table raw.
	return type(value) == "string" and string.match(value, "^Signet: [%w_%.]+ failed: %a+$") ~= nil
end

return Failure
