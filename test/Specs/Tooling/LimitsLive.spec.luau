--!strict
-- Every key in Defaults.LiveKeys must appear as live on the generated limits page. For
-- a table, check each leaf.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Limits = require(script.Parent.Cli.Limits)
local Defaults: any = require(ReplicatedStorage.Packages.Signet.Core.Defaults)

describe("Limits page, live column", function()
	it("marks a row live for every key of Defaults.LiveKeys", function()
		local page = Limits.Generate({ Defaults = Defaults })
		local missing = {}
		for key in Defaults.LiveKeys do
			local marked = false
			for line in string.gmatch(page, "[^\n]+") do
				local row = string.match(line, "^| `([%w%.]+)` | [^|]* | live |")
				if row ~= nil and (row == key or string.sub(row, 1, #key + 1) == key .. ".") then
					marked = true
					break
				end
			end
			if not marked then
				table.insert(missing, key)
			end
		end
		table.sort(missing)
		expect(missing).toEqual({})
	end)

	it("marks both leaves of Server.HandlerCpu and leaves a fixed key unmarked", function()
		local page = Limits.Generate({ Defaults = Defaults })
		expect((string.find(page, "| `Server.HandlerCpu.Burst` | 0.05 | live |", 1, true))).never.toBeNil()
		expect((string.find(page, "| `Server.HandlerCpu.PerSecond` | 0.002 | live |", 1, true))).never.toBeNil()
		expect((string.find(page, "| `Server.HelloTimeout` | 60 |  |", 1, true))).never.toBeNil()
	end)
end)
