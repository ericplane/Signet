--!nonstrict
-- Fuzz must generate accepted values across schemas. Emit still needs the sending
-- player when the payload is optional or empty.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local function identity(v)
	return v
end
local allowed = t.Refine(t.Bool, function(v)
	return type(v) == "boolean"
end)
local wrapped = t.Wrap(t.Bool, identity, identity)
local afterFirst = t.Refine(t.Timestamp, function(value)
	return value > 1
end, "after the first second")
local Bundle = Net.Define("TestkitMoreSurface", {
	Plain = Net.ToServer(t.Set(t.Bool, 2, { Min = 2 })),
	Refined = Net.ToServer(t.Set(allowed, 2, { Min = 2 })),
	Wrapped = Net.ToServer(t.Map(wrapped, t.U8, 2, { Min = 2 })),
	OptionalMap = Net.ToServer(t.Map(t.U8, t.Optional(t.U8), 3, { Min = 2 })),
	OptionalList = Net.ToServer(t.Array(t.Optional(t.U8), 3, { Min = 2 })),
	Time = Net.ToServer(afterFirst),
	TimeKeys = Net.ToServer(t.Set(afterFirst, 2, { Min = 2 })),
	Nothing = Net.ToServer(t.None),
	Optional = Net.ToServer(t.Optional(t.U8)),
})
local sim
afterEach(function()
	if sim then
		sim.Destroy()
		sim = nil
	end
end)

describe("more tests of the surface", function()
	for _, name in { "Plain", "Refined", "Wrapped", "OptionalMap", "OptionalList", "Time", "TimeKeys" } do
		it(`generates valid inputs for {name}`, function()
			sim = SignetTest.Loopback(Bundle, { Mode = "Off" })
			sim.Run(3)
			sim.Server[name].On(function() end)
			local report = SignetTest.Fuzz(sim, name, { Cases = 12, Seed = 9, Raise = false, MaxCpu = 1 })
			expect(report.Accepted).toBe(12)
		end)
	end
	for _, name in { "Nothing", "Optional" } do
		it(`requires a player argument on a {name} server event`, function()
			sim = SignetTest.Loopback(Bundle, { Mode = "Off" })
			sim.Server[name].On(function() end)
			expect(function()
				SignetTest.Emit(sim.Server[name], 7)
			end).toThrow("pass the sending player")
		end)
	end
end)
