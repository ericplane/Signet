--!nonstrict
-- Readers must refuse alternative encodings of a value
-- that the writer always spells one way.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local S = H.Status

describe("one encoding per value", function()
	it("refuses set padding bits after a t.CFrame quaternion", function()
		for _, bits in { 8, 9, 11, 12, 13, 14, 15, 16 } do
			local codec = H.Codec(t.CFrame({ Rotation = "Quat", Bits = bits }), "C2S")
			local used = 2 + 3 * bits
			local last = math.ceil(used / 8) - 1
			for _, cf in { CFrame.identity, CFrame.Angles(0, 0, -math.pi / 2) } do
				local bytes = H.Encode(codec, cf) :: buffer
				expect((H.Decode(codec, bytes))).toBe(0)
				buffer.writeu8(bytes, last, bit32.bor(buffer.readu8(bytes, last), bit32.lshift(1, used % 8)))
				expect((H.Decode(codec, bytes))).toBe(S.Padding)
			end
		end
	end)

	it("reads -2^53 from one t.VarInt encoding only", function()
		local codec = H.Codec(t.VarInt, "C2S")
		local low, bytes = H.RoundTrip(codec, -(2 ^ 53))
		expect(low).toBe(-(2 ^ 53))
		expect(H.Hex(bytes)).toBe("ff ff ff ff ff ff ff 1f")
		expect((H.Decode(codec, H.Bytes("81 80 80 80 80 80 80 20")))).toBe(S.Range)
		expect((H.RoundTrip(codec, 2 ^ 53))).toBe(2 ^ 53)
	end)
end)
