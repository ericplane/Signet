--!nonstrict
-- Only true marks a t.Set member. Any other mark must fail before the member is sent.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T

describe("t.Set members", function()
	for _, dir in { "S2C", "C2S" } do
		it(`{dir}: refuses a member whose value is not true`, function()
			local codec = H.Codec(t.Set(t.U8, 8), dir)
			expect((H.RoundTrip(codec, { [1] = true, [2] = true }))).toEqual({ [1] = true, [2] = true })
			for _, mark in { false, 1, "yes", {} } do
				local _, _, st = H.Encode(codec, { [1] = true, [2] = mark })
				expect(st).toBe(H.Status.EncodeFail)
			end
		end)
	end
end)
