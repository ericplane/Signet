--!nonstrict
-- With 256 required entries and only 256 possible keys, the generator must use every
-- key exactly once.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Gen = require(ReplicatedStorage.DevPackages.SignetTest.Gen)
local Rng = require(ReplicatedStorage.DevPackages.SignetTest.Rng)
local Net = require(ReplicatedStorage.Packages.Signet)
local it, expect = JestGlobals.it, JestGlobals.expect
local t = Net.T

it("generates a required complete integer key range deterministically", function()
	for _, schema in { t.Set(t.U8, 256, { Min = 256 }), t.Map(t.Int(-128, 127), t.U8, 256, { Min = 256 }) } do
		local ctx = { Rng = Rng.New(9), Cache = {}, Edge = 0 }
		local sample = Gen.Materialize(schema, Gen.Value(schema, ctx, 1), { Now = 0 })
		expect(Net.Decode(schema, Net.Encode(schema, sample)).Ok).toBe(true)
	end
end)
