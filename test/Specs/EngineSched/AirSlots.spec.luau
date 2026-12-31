--!nonstrict
-- Luau folds constants only within a module. Each reader of the server's Stream.Air
-- arrays declares its own slot numbers, so check them against Stream.Air.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Air = require(Signet.Sched.Stream).Air
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local CHECKED = 67 -- total slot declarations across the modules

local it, expect = JestGlobals.it, JestGlobals.expect
-- A running game cannot read a script's Source.
local itLune = if TestHost.IsLune then it else it.skip

itLune("the slots of the server's lone broadcast have the same numbers in every module", function()
	local checked = 0
	for _, path in
		{
			{ "Schema", "Faces" },
			{ "Sched", "Stream" },
			{ "Sched", "Fanout" },
			{ "Sched", "Flush" },
			{ "Sched", "FlushServer" },
			{ "Sched", "Budget" },
			{ "Sched", "Hold" },
			{ "Sched", "Wake" },
			{ "Gate", "Gate" },
			{ "Gate", "Backlog" },
		}
	do
		local source = Signet[path[1]][path[2]].Source
		local from = 1
		while true do
			-- A nearby reference to Stream.Air identifies the slot declarations.
			local _, stop, names, numbers = string.find(source, "\nlocal ([A-Z][A-Z0-9_, ]*) =%s*([%d, ]+)", from)
			if stop == nil then
				break
			end
			local before = string.sub(source, math.max(1, stop - 700), stop + 40)
			from = stop
			local a, b = string.split(names, ", "), string.split(numbers, ", ")
			if #a == #b and string.find(before, "Stream.Air", 1, true) then
				for i, name in a do
					local slot = Air[(string.gsub(name, "_S$", ""))]
					if slot ~= nil and not string.find(before, `{name}[^\n]*Tab.Slots`) then
						expect(`{path[2]}: {name} = {tonumber(b[i])}`).toBe(`{path[2]}: {name} = {slot}`)
						checked += 1
					end
				end
			end
		end
	end
	expect(checked).toBe(CHECKED)
end)
