--!nonstrict
-- The range ends at 5, so the last step from 4 is shorter than the declared step of 2.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)
local Net = require(ReplicatedStorage.Packages.Signet)
local H = require(script.Parent.Parent.Codec.CodecHelper)
local it, expect = JestGlobals.it, JestGlobals.expect

it("forges the same final short step as a game sender", function()
	local schema = Net.T.Float(0, 5, 2)
	for _, dir in { "C2S", "S2C" } do
		local codec = H.Codec(schema, dir)
		for _, value in { 4, 4.5, 4.75, 5 } do
			local bytes = H.Encode(codec, value)
			local forged = Forge.Encode(Net, schema, false, dir, value)
			expect(buffer.readu8(forged, 0)).toBe(buffer.readu8(bytes, 0))
		end
	end
end)
