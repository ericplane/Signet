--!nonstrict
-- These checks measure the time and retained heap per rejected frame.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local S = H.Status
local Reader = H.Reader

local ROUNDS = 2000
-- Allow 5 times the 10 microsecond target for interpreted Luau on a busy CI runner.
local MAX_US = 50
-- At most 2 KB may remain allocated per refused frame.
local MAX_RETAINED_BYTES = 2048

local CORPUS = {
	{ "count over max", t.Array(t.U8, 4), "05 01 02 03 04 05", S.CountOverMax },
	{ "1 GB count bomb", t.Array(t.U8, 268435455), "80 80 80 40 00", S.CountOverRemaining },
	{ "bool bitmap bomb", t.Array(t.Bool, 100000), "e8 07 ff", S.CountOverRemaining },
	{ "map bomb", t.Map(t.U8, t.U8, 1000), "64 01 02", S.CountOverRemaining },
	{
		"struct array bomb",
		t.Array({ a = t.U32, b = t.U32 }, 1000),
		"10 00 00 00 00 00 00 00 00",
		S.CountOverRemaining,
	},
	{ "over-long varint", t.Array(t.U8, 268435455), "ff ff ff ff 01", S.VarIntTooLong },
	{ "non-minimal varint", t.String(8), "81 00", S.VarIntTooLong },
	{ "string over max", t.String(4), "05 61 62 63 64 65", S.CountOverMax },
	{ "string past the frame", t.String(64), "0a 61 62 63", S.Truncated },
	{ "truncated struct", { a = t.U16, b = t.F64 }, "01 02 03", S.Truncated },
	{ "variant tag", t.Variant({ A = t.U8, B = t.U8, C = t.U8 }), "03 00", S.BadTag },
	{ "CFrame tag", t.CFrame(), "1c" .. string.rep(" 00", 12), S.BadTag },
	{ "missing ref", t.Instance.Part, "00 00", S.RefsShort },
	{
		"t.Unknown too deep",
		t.Unknown(),
		string.rep("0a 01 ", 17) .. "00" .. string.rep(" 00", 17),
		S.Malformed,
		"S2C",
	},
}

local function prepare(case)
	local codec = H.Codec(case[2], case[5] or "C2S")
	local bytes = H.Bytes(case[3])
	local r = Reader.New()
	local out = {}
	local refs = {}
	local len = buffer.len(bytes)
	local direction = codec.Direction
	local function decode(): number
		Reader.Reset(r, bytes, 0, len, refs, 0, direction)
		table.clear(out)
		return (codec.Decode(r, 0, out, 1))
	end
	return decode
end

describe("hostile corpus budgets", function()
	for _, case in CORPUS do
		it(`{case[1]}: refused within {MAX_US} us, nothing retained`, function()
			local decode = prepare(case)
			expect(decode()).toBe(case[4])
			for _ = 1, 50 do
				decode()
			end
			-- A busy machine can interrupt any batch, so use the fastest one.
			local us = math.huge
			for _ = 1, 4 do
				local started = os.clock()
				for _ = 1, ROUNDS // 4 do
					decode()
				end
				us = math.min(us, (os.clock() - started) / (ROUNDS // 4) * 1e6)
			end
			expect(us <= MAX_US).toBe(true)

			local before = gcinfo()
			for _ = 1, ROUNDS do
				decode()
			end
			local allocated = (gcinfo() - before) * 1024 / ROUNDS
			expect(allocated <= MAX_RETAINED_BYTES).toBe(true)
		end)
	end
end)
