--!nonstrict
-- The number of variant cases determines the tag width. Forge and the codec must agree
-- on every byte.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)
local Net = require(ReplicatedStorage.Packages.Signet)
local H = require(script.Parent.Parent.Codec.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T

local function hexOf(b: buffer, len: number): string
	local out = buffer.create(len)
	buffer.copy(out, 0, b, 0, len)
	return H.Hex(out)
end

describe("Forge and the codec agree on a variant's tag", function()
	for _, count in { 1, 2, 3, 16, 17 } do
		it(`{count} case(s)`, function()
			local cases, names = {}, {}
			for i = 1, count do
				names[i] = string.format("Case%02d", i)
				cases[names[i]] = t.U8
			end
			local schema = t.Variant(cases)
			local node = H.Node.Normalize(schema, "Test.X")
			for _, dir in { "S2C", "C2S" } do
				local codec = H.Codec(schema, dir)
				for _, name in { names[1], names[count] } do
					local value = { Type = name, Value = 7 }
					local bytes, _, st = H.Encode(codec, value)
					expect(st).toBe(nil)
					local forged, len = Forge.Encode(Net, node, false, dir, value)
					expect(hexOf(forged, len)).toBe(H.Hex(bytes))
				end
			end
		end)
	end
end)
