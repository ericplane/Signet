--!strict
-- Attributes an Output line to the library named by its script path so unrelated errors
-- stay out of a security result.

local LogSource = {}

local CODE_FOLDERS = {
	"Bench%.Vendor%.([%w_]+)",
	"Bench%.Generated%.([%w_]+)",
	"Bench%.Adapters%.([%w_]+)",
	"Packages%.([%w_]+)",
}

--- Return the first entry named in an error or traceback line, or nil if none matches.
function LogSource.EntryOf(text: string): string?
	local at, entry = math.huge, nil
	for _, pattern in CODE_FOLDERS do
		local i, _, name = string.find(text, pattern)
		if i and i < at then
			at, entry = i, name
		end
	end
	return entry
end

--- Process MessageOut lines in order. Return the severity and whether the line names an
--- entry other than the active one.
function LogSource.Sorter(active: () -> string?): (text: string, kind: Enum.MessageType) -> (string?, boolean)
	local tracing = false
	return function(text: string, kind: Enum.MessageType): (string?, boolean)
		if kind == Enum.MessageType.MessageError or kind == Enum.MessageType.MessageWarning then
			local entry = LogSource.EntryOf(text)
			local error = kind == Enum.MessageType.MessageError
			tracing = error and entry == nil
			return if error then "Error" else "Warning", entry ~= nil and entry ~= active()
		elseif tracing and text == "Stack End" then
			tracing = false
		elseif tracing then
			local entry = LogSource.EntryOf(text)
			if entry then
				tracing = false
				if entry ~= active() then
					return "Moved", true
				end
			end
		end
		return nil, false
	end
end

return LogSource
