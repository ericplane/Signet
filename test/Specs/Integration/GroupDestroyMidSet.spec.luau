--!nonstrict
-- A converter can destroy its group during SetForGroup. Finishing the write must leave
-- the override and connection cleared.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local destroy
local schema = t.Wrap(t.U8, function(v)
	if destroy then
		destroy()
	end
	return v
end, function(v)
	return v
end)
local Bundle = Net.Define("AuditDuring", { Lives = Net.Value(schema, { Default = 3 }) })

it("does not resurrect a group that was destroyed in a converter", function()
	local sim = track.Loopback(Bundle, {})
	local group = sim.ServerNet.Group("Team")
	sim.Server.Lives.SetForGroup(group, 1)
	destroy = function()
		group:Destroy()
	end
	sim.Server.Lives.SetForGroup(group, 2)
	destroy = nil
	local server = Harness.Server(sim)
	local ms = Harness.Internal.Runtime.Member(server, Harness.Internal.BundleRecord(Bundle).ByPath.Lives)
	expect(ms.Value.PerGroup[group] == nil).toBe(true)
	expect(server.Values.GroupConns[group] == nil).toBe(true)
end)
