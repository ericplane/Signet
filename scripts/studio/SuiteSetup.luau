--!nonstrict
--# selene: allow(global_usage) -- `shared` reaches every module of the place
-- Tells Suite.luau which test runs.
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)

JestGlobals.beforeEach(function()
	shared.__SignetTest(JestGlobals.expect.getState().currentTestName)
end)

return nil
