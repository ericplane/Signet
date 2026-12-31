--!strict
-- Returns script arguments without Lune's optional -- separator.
local process = require("@lune/process")

return function(): { string }
	local out = {}
	for index, arg in process.args do
		if not (index == 1 and arg == "--") then
			table.insert(out, arg)
		end
	end
	return out
end
