--!nonstrict
-- Luau folds constants only within a module. Each reader of the client's Tab array
-- declares its own slot numbers, so check them against Tab.Slots.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Tab = require(Signet.Sched.Tab)
local Const = require(Signet.Core.Const)
local Phase = require(Signet.Sched.Phase)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
-- A running game cannot read a script's Source.
local itLune = if TestHost.IsLune then it else it.skip

-- Include names for individual counters and the size of the whole array.
local extra = { SIZE = 0 }
for _, slot in Tab.Slots do
	-- NOTES comes last. Reserve a dt for each noted Heartbeat and one extra slot.
	extra.SIZE = math.max(extra.SIZE, slot + Tab.NOTED_MOST)
end
for i, name in { "IDLES", "WAITS", "", "", "", "", "", "", "SLOWS", "ASKS", "ANSWERS", "MISSES" } do
	extra[name] = Tab.Slots.COUNTS + i - 1
end

describe("The slots of a client's Sched/Tab array", function()
	it("are apart, and leave room for the dues of every frame Settle may be behind by", function()
		local names = {}
		for name, slot in Tab.Slots do
			expect(`{name} shares {names[slot]}`).toBe(`{name} shares nil`)
			names[slot] = name
		end
		for slot = 1, extra.SIZE do
			local inside = slot >= Tab.Slots.COUNTS and slot < Tab.Slots.COUNTS + #Const.PhaseCounts
				or slot >= Tab.Slots.DUES and slot < Tab.Slots.DUES + 2 * (Tab.UNPAID_MOST + 1)
				or slot >= Tab.Slots.NOTES
			if names[slot] == nil then
				expect(`{slot} {inside}`).toBe(`{slot} true`)
			elseif inside then
				expect(slot == Tab.Slots.COUNTS or slot == Tab.Slots.DUES or slot == Tab.Slots.NOTES).toBe(true)
			end
		end
	end)

	itLune("have the same numbers in every module", function()
		local checked = {}
		for _, folder in Signet:GetChildren() do
			for _, module in folder:GetDescendants() do
				if not module:IsA("ModuleScript") or not string.find(module.Source, "Tab.Slots", 1, true) then
					continue
				end
				local source = module.Source
				local found = 0
				for names, numbers in string.gmatch(source, "\nlocal ([A-Z][A-Z0-9, ]*) =%s*([%d, ]+)") do
					local a, b = string.split(names, ", "), string.split(numbers, ", ")
					if #a ~= #b or a[1] == "WAIT" then
						-- Phase codes can have the same names as slots.
						continue
					end
					for i, name in a do
						local slot = Tab.Slots[name] or extra[name]
						if slot ~= nil and tonumber(b[i]) then
							found += 1
							expect(`{module.Name}: {name} = {tonumber(b[i])}`).toBe(`{module.Name}: {name} = {slot}`)
						end
					end
				end
				if found > 0 then
					table.insert(checked, module.Name)
				end
			end
		end
		table.sort(checked)
		expect(checked).toEqual({ "Armed", "Faces", "Fanout", "FlushClient", "Hold", "Phase", "Tab", "Wake" })
	end)

	itLune("have constants of the same worth beside them", function()
		local source = Signet.Sched.FlushClient.Source
		local head, most = string.match(source, "\nlocal HEAD, UNPAID_MOST = (%d+), (%d+)")
		expect({ tonumber(head), tonumber(most) }).toEqual({ Tab.HEAD, Tab.UNPAID_MOST })
		local names, codes =
			string.match(source, "\nlocal (WAIT, SPARSE, PROBE, SECOND, STALE, SLOW, TIMED) = ([%d, ]+)")
		local at = string.split(codes, ", ")
		for i, name in string.split(names, ", ") do
			local want = Phase[name]
				or (if name == "SLOW" then table.find(Const.PhaseCounts, "Slow") - 1 else #Const.PhaseCounts)
			if name ~= "TIMED" then
				expect(`{name} {tonumber(at[i])}`).toBe(`{name} {want}`)
			else
				expect(tonumber(at[i]) > table.find(Const.PhaseCounts, "Slow") - 1).toBe(true)
			end
		end
		for i, name in { "Wait", "Flush", "Sparse", "Probe", "Second", "Late", "Stale", "Slow" } do
			expect(`{name} {table.find(Const.PhaseCounts, name)}`).toBe(`{name} {i + 1}`)
		end
	end)
end)
