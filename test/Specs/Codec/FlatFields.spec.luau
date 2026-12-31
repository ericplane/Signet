--!nonstrict
-- Each field offset must give the same result with the flat reader
-- and the general scope reader.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)
local t, reader = H.T, H.Reader
local types = {
	{ "U8", t.U8 },
	{ "U16", t.U16 },
	{ "U32", t.U32 },
	{ "I8", t.I8 },
	{ "I16", t.I16 },
	{ "I32", t.I32 },
	{ "U24", t.U24 },
	{ "I24", t.I24 },
	{ "F16", t.F16 },
	{ "F24", t.F24 },
	{ "F32", t.F32 },
	{ "F64", t.F64 },
	{ "Angle", t.Angle },
	{ "Int", t.Int(0, 100) },
	{ "Float", t.Float(0, 100) },
	{ "QuantizedFloat", t.Float(0, 100, 1) },
	{ "RawF32", t.Raw.F32 },
	{ "RawF64", t.Raw.F64 },
	{ "Timestamp", t.Timestamp },
	{ "Vector3", t.Vector3() },
}
for _, row in types do
	local name, field = row[1], row[2]
	Jest.it("agrees with the general scope reader at each field offset for " .. name, function()
		local codec = H.Codec({ a = field, b = field, c = field, d = field, f0 = t.Bool, f1 = t.Bool })
		local plan = codec.Private.Plan
		local data = { f0 = false, f1 = true }
		for i, k in { "a", "b", "c", "d" } do
			data[k] = if name == "Vector3" then vector.create(i, 2 * i, -i) else i
		end
		local bytes, _, encodeStatus = H.Encode(codec, data)
		Jest.expect(encodeStatus).toBeNil()
		local function decode(fast, limit, skip)
			local r = reader.New()
			reader.Reset(r, bytes, 0, limit, {}, 0, "S2C")
			r.Skip = skip
			r.ServerTime = 3
			local st, cursor, value
			if fast then
				local out = {}
				st, cursor = codec.Decode(r, 0, out, 1)
				value = out[1]
			else
				st, cursor, value = reader.ReadField(plan, r, 0, 0, 0)
				if st == 0 then
					st = r.FailStatus
				end
			end
			return { st, cursor, r.FailPath or false, r.HeapUsed, if st == 0 and not skip then value else false }
		end
		for limit = 0, buffer.len(bytes) do
			for _, skip in { false, true } do
				Jest.expect(decode(true, limit, skip)).toEqual(decode(false, limit, skip))
			end
		end
	end)
end
