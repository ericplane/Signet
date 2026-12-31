--!nonstrict
-- These cases check that generated and simplified collections still satisfy
-- refinements, minimum sizes and sender rounding.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local Gen = require(ReplicatedStorage.DevPackages.SignetTest.Gen)
local Rng = require(ReplicatedStorage.DevPackages.SignetTest.Rng)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local function accept()
	return true
end
local function identity(v)
	return v
end
local ticket = t.Ticket("RecheckGift")
local optional = t.Refine(t.Optional(t.U8), accept)
local small = t.Float(1, 1 + 2 ^ -22)
local array = t.Array(optional, 2, { Min = 2 })
local map = t.Map(t.U8, optional, 2, { Min = 2 })
local Bundle = Net.Define("RecheckCollections", {
	Tickets = Net.ToServer(t.Set(ticket, 2, { Min = 2 })),
	RefinedTickets = Net.ToServer(t.Set(t.Refine(ticket, accept), 2, { Min = 2 })),
	WrappedTickets = Net.ToServer(t.Map(t.Wrap(ticket, identity, identity), t.U8, 2, { Min = 2 })),
	EitherTickets = Net.ToServer(t.Set(t.Either(ticket, t.Bool), 4, { Min = 4 })),
	RefinedFloat = Net.ToServer(t.Set(t.Refine(small, accept), 2, { Min = 2 })),
	RefinedOptionalArray = Net.ToServer(array),
	RefinedOptionalMap = Net.ToServer(map),
	ShortStep = Net.ToServer(t.Set(t.Refine(t.Float(0, 5, 2), accept), 4, { Min = 4 })),
})
local sim
afterEach(function()
	if sim then
		sim.Destroy()
		sim = nil
	end
end)

for _, name in
	{
		"Tickets",
		"RefinedTickets",
		"WrappedTickets",
		"EitherTickets",
		"RefinedFloat",
		"RefinedOptionalArray",
		"RefinedOptionalMap",
		"ShortStep",
	}
do
	it("generates valid inputs for " .. name, function()
		sim = SignetTest.Loopback(Bundle, { Mode = "Off" })
		sim.Run(3)
		sim.Server[name].On(function() end)
		local report = SignetTest.Fuzz(sim, name, { Cases = 12, Seed = 9, Raise = false, MaxCpu = 1 })
		expect(report.Accepted).toBe(12)
	end)
end

for _, profile in { 2, 4 } do
	-- Roblox writes an f32 below 2^-126 as zero, so it cannot send profile 4's 2^-149.
	local run = if profile == 2 or TestHost.IsLune then it else it.skip
	run("replays the sender's refined F32 value for profile " .. profile, function()
		local node = t.Refine(t.F32, function(v)
			return profile == 2 or v == 2 ^ -149
		end)
		local ctx = { Rng = Rng.New(9), Cache = {}, Edge = 0 }
		local sample = Gen.Value(node, ctx, profile)
		local actual = Gen.Materialize(node, sample, { Now = 0 })
		local printed = Gen.Literal(node, sample, function()
			return nil
		end)
		Net.Encode(node, actual)
		expect((pcall(Net.Encode, node, tonumber(printed)))).toBe(true)
		expect(tonumber(printed)).toBe(actual)
	end)
end

for _, node in { array, map } do
	it("keeps two entries when shrinking a refined optional " .. node.Kind, function()
		local ctx = { Rng = Rng.New(9), Cache = {}, Edge = 0 }
		local env = { Now = 0 }
		local function sample()
			for _ = 1, 64 do
				local v = Gen.Value(optional, ctx)
				if Gen.Materialize(optional, v, env) ~= nil then
					return v
				end
			end
			error("could not generate a present optional")
		end
		local count = 0
		Gen.Shrink(node, { sample(), sample() }, ctx, function(candidate)
			local n = 0
			for _ in Gen.Materialize(node, candidate, env) do
				n += 1
			end
			expect(n).toBe(2)
			count += 1
			return false
		end)
		expect(count > 0).toBe(true)
	end)
end
