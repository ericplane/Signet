--!nonstrict
-- Two Vector3 keys can round to one map or set key just as numbers can. The sender must
-- refuse them to spare an honest client a DuplicateKey strike.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Validate = require(Signet.Codec.Validate)
local H = require(script.Parent.CodecHelper)

local it, expect = JestGlobals.it, JestGlobals.expect
local t = Net.T
local v = vector.create

local function collides(schema, value)
	local codec = H.Codec(schema, "C2S")
	local s = H.Writer.NewStream()
	local _, _, status = codec.Encode(s, s.Buf, 0, value)
	local why = Validate.Explain(schema, value, "data", "C2S")
	return status == H.Const.Status.EncodeFail, why ~= nil and string.find(why, "distinct", 1, true) ~= nil
end

local near = { [v(1, 0, 0)] = 1, [v(1.0001, 0, 0)] = 2 }
local either = t.Map(t.Either(t.F16, t.Vector3(t.F16)), t.U8, 8)
local CASES = {
	{ "F16", t.Map(t.Vector3(t.F16), t.U8, 8), near },
	{ "F16, -0 and 0", t.Map(t.Vector3(t.F16), t.U8, 8), { [v(0, 0, 0)] = 1, [v(-1e-10, 0, 0)] = 2 } },
	{ "a Set", t.Set(t.Vector3(t.F16), 8), { [v(1, 0, 0)] = true, [v(1.0001, 0, 0)] = true } },
	{ "F24", t.Map(t.Vector3(t.F24), t.U8, 8), { [v(1, 0, 0)] = 1, [v(1.000001, 0, 0)] = 2 } },
	{ "a step", t.Map(t.Vector3(t.Float(0, 10, 1)), t.U8, 8), { [v(1.1, 0, 0)] = 1, [v(1.2, 0, 0)] = 2 } },
	{ "angles", t.Map(t.Vector3(t.Angle), t.U8, 8), { [v(0, 0, 0)] = 1, [v(2 * math.pi, 0, 0)] = 2 } },
	{ "a clamp", t.Map(t.Vector3(t.Clamp(t.F16)), t.U8, 8), { [v(1e6, 0, 0)] = 1, [v(2e6, 0, 0)] = 2 } },
	{
		"beside strings",
		t.Map(t.Either(t.Vector3(t.F16), t.String(8)), t.U8, 8),
		{ [v(1, 0, 0)] = 1, [v(1.0001, 0, 0)] = 2, a = 3 },
	},
	{ "beside numbers", either, { [v(1, 0, 0)] = 1, [v(1.0001, 0, 0)] = 2, [1] = 3 } },
	{ "the numbers", either, { [1] = 1, [1.0001] = 2, [v(1, 0, 0)] = 3 } },
}

for _, case in CASES do
	it("refuses keys that round together: " .. case[1], function()
		local refused, explained = collides(case[2], case[3])
		expect(refused).toBe(true)
		expect(explained).toBe(true)
	end)
end

it("carries keys that stay apart", function()
	-- A 3-byte number and a vector of three 1-byte steps can have identical bytes but
	-- distinct keys.
	local mixed = t.Map(t.Either(t.F24, t.Vector3(t.Float(0, 200, 1))), t.U8, 8)
	-- A 4-byte number can even start with the vector prefix "v".
	local float = t.Map(t.Either(t.F32, t.Vector3(t.Float(0, 200, 1))), t.U8, 8)
	for _, case in
		{
			{ either, { [1] = 10, [2] = 20, [v(1, 0, 0)] = 30, [v(0, 1, 0)] = 40 } },
			{ mixed, { [1] = 1, [v(0, 0, 62)] = 2, [v(62, 0, 0)] = 3, [v(0, 62, 0)] = 4 } },
			{ float, { [buffer.readf32(buffer.fromstring("v\0\128\63"), 0)] = 1, [v(0, 128, 63)] = 2 } },
			{ t.Map(t.Vector3(), t.U8, 8), near },
		}
	do
		local back = Net.Decode(case[1], Net.Encode(case[1], case[2]))
		expect(back.Ok).toBe(true)
		for key, value in case[2] do
			expect(back.Value[key]).toBe(value)
		end
	end
end)
