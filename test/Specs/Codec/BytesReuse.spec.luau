--!nonstrict
-- Net.Encode and Net.Decode reuse a stream and a reader. Nested calls, failures and
-- long runs must give the same results as fresh calls.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Layout = require(Signet.Schema.Layout)
local Bytes = require(Signet.Schema.Bytes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local Note = t.Struct({ text = t.String(64), n = t.U16 })

-- A valid header lets the reader reach the NaN in the t.F32 body
-- and record the refusal.
local function nanBytes(): buffer
	local b = buffer.create(9)
	buffer.writeu8(b, 0, Bytes.Format)
	buffer.writeu32(b, 1, Layout.Digest(t.F32))
	buffer.writeu32(b, 5, 0x7FC00000)
	return b
end

describe("Net.Encode and Net.Decode called again and again", function()
	it("give the same bytes and values as the first call", function()
		local first = buffer.tostring(Net.Encode(Note, { text = "hello", n = 7 }))
		for _ = 1, 50 do
			local bytes = Net.Encode(Note, { text = "hello", n = 7 })
			expect(buffer.tostring(bytes)).toBe(first)
			expect(Net.Decode(Note, bytes).Value).toEqual({ text = "hello", n = 7 })
		end
	end)

	it("keep the full generic budget on every call", function()
		local Blob = t.Unknown(4096)
		local value = { body = string.rep("x", 3000), tags = { "a", "b", "c" } }
		local bytes
		for _ = 1, 200 do
			bytes = Net.Encode(Blob, value)
		end
		for _ = 1, 200 do
			local result = Net.Decode(Blob, bytes)
			expect(result.Ok).toBe(true)
			expect(result.Value).toEqual(value)
		end
	end)

	it("are not disturbed by a failed call", function()
		local good = buffer.tostring(Net.Encode(Note, { text = "same", n = 1 }))
		expect((pcall(Net.Encode, Note, { text = 5, n = 1 }))).toBe(false)
		expect(buffer.tostring(Net.Encode(Note, { text = "same", n = 1 }))).toBe(good)
		local bytes = buffer.fromstring(good)
		local cut = buffer.create(buffer.len(bytes) - 2)
		buffer.copy(cut, 0, bytes, 0, buffer.len(cut))
		expect(Net.Decode(Note, cut).Ok).toBe(false)
		expect(Net.Decode(Note, bytes).Value).toEqual({ text = "same", n = 1 })
	end)

	it("handle a value larger than the kept stream, then a small one", function()
		local Big = t.String(20000)
		local long = string.rep("y", 20000)
		expect(Net.Decode(Big, Net.Encode(Big, long)).Value).toBe(long)
		expect(Net.Decode(Note, Net.Encode(Note, { text = "small", n = 2 })).Value).toEqual({ text = "small", n = 2 })
	end)
end)

describe("a call nested in another", function()
	it("encodes and decodes inside a refinement check without touching the outer call", function()
		local Inner = t.String(80)
		local inside = 0
		local Outer = t.Struct({
			before = t.String(64),
			checked = t.Refine(t.U8, function(v)
				local bytes = Net.Encode(Inner, string.rep("z", 40 + v))
				local back = Net.Decode(Inner, bytes)
				local bad = Net.Decode(t.F32, nanBytes())
				inside += 1
				return back.Ok and #back.Value == 40 + v and not bad.Ok
			end),
			after = t.String(64),
		})
		local value = { before = "first field", checked = 9, after = "last field" }
		local bytes = Net.Encode(Outer, value)
		local result = Net.Decode(Outer, bytes)
		expect(result.Ok).toBe(true)
		expect(result.Value).toEqual(value)
		expect(inside >= 2).toBe(true)
		expect(buffer.tostring(Net.Encode(Outer, value))).toBe(buffer.tostring(bytes))
	end)
end)
