--!nonstrict
-- Every script in the VM shares Net. A write must raise an error before it can replace
-- a function for everyone.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

describe("the Net table", function()
	it("is frozen, like Net.Server, Net.Client and Net.Debug", function()
		expect(table.isfrozen(Net.Server)).toBe(true)
		expect(table.isfrozen(Net.Client)).toBe(true)
		expect(table.isfrozen(Net.Debug)).toBe(true)
		expect(table.isfrozen(Net)).toBe(true)
	end)

	it("refuses a mistaken assignment and keeps the function", function()
		local configure = Net.Configure
		local ok = pcall(function()
			(Net :: any).Configure = { Server = { Policy = "Report" } }
		end)
		local kept = Net.Configure == configure
		if not kept then
			(Net :: any).Configure = configure -- restore for later specs
		end
		expect(ok).toBe(false)
		expect(kept).toBe(true)
	end)
end)
