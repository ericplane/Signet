--!nonstrict
-- A game puts SignetTest next to its Signet by hand. After an update of Signet alone,
-- the kit must say which file is missing before any test runs on the wrong internals.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local jest, describe, it, expect = JestGlobals.jest, JestGlobals.describe, JestGlobals.it, JestGlobals.expect

jest.mock(ReplicatedStorage.DevPackages.Signet, function()
	return { Version = "9.9.9" }
end)

describe("SignetTest beside another version of Signet", function()
	it("refuses to load and names the release to take it from", function()
		expect(function()
			require(ReplicatedStorage.DevPackages.SignetTest)
		end).toThrow("the Signet next to it is 9.9.9: take SignetTest.rbxm from Signet's v9.9.9 release")
	end)
end)
