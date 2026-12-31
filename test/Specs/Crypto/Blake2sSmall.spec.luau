--!strict
-- Ticket tags use 3 bytes. Check keyed BLAKE2s digests smaller than 8 bytes against
-- Python's hashlib.blake2s(msg, key=key, digest_size=n).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Blake2s = require(ReplicatedStorage.Packages.Signet.Security.Blake2sLazy)

local function range(n: number): buffer
	local b = buffer.create(n)
	for i = 0, n - 1 do
		buffer.writeu8(b, i, i)
	end
	return b
end

-- The key is bytes(range(32)). Each digest size lists answers for "abc", the empty
-- message and bytes(range(77)), in that order.
local VECTORS: { [number]: { string } } = {
	[1] = { "d1", "3a", "be" },
	[3] = { "8bec98", "876b28", "0cd662" },
	[4] = { "4be84d6c", "0b094ce3", "2867d682" },
	[16] = {
		"61ba5f165c194692e09d12520cc4c74a",
		"9536f9b267655743dee97b8a670f9f53",
		"51e309a5008eb1f5185e5cc007cfb36f",
	},
}
-- Each length n gives the 3-byte digest for b"a" * n with key b"K" * 32.
local BOUNDARIES: { [number]: string } =
	{ [0] = "17cfad", [18] = "5ec7e2", [63] = "9b02f7", [64] = "90aacf", [65] = "f82501", [128] = "37b9d2" }

describe("Blake2sLazy, small keyed digests (hashlib)", function()
	local key = range(32)
	local messages = { buffer.fromstring("abc"), buffer.create(0), range(77) }
	for size, expected in VECTORS do
		it(`digest size {size}: Hash and MacFromPrefix`, function()
			local prefix = Blake2s.Prefix(key, 32, size)
			for i, msg in messages do
				local out = buffer.create(32)
				Blake2s.Hash(key, 32, msg, 0, buffer.len(msg), size, out, 0)
				expect(`{i}:{Util.Hex(out, 0, size)}`).toBe(`{i}:{expected[i]}`)
				local mac = buffer.create(32)
				Blake2s.MacFromPrefix(prefix, msg, 0, buffer.len(msg), size, mac, 0)
				expect(`{i}:{Util.Hex(mac, 0, size)}`).toBe(`{i}:{expected[i]}`)
			end
		end)
	end

	it("writes a three-byte digest at an offset, as a ticket tag is, across the block boundaries", function()
		local ticketKey = buffer.fromstring(string.rep("K", 32))
		local prefix = Blake2s.Prefix(ticketKey, 32, 3)
		for n, digest in BOUNDARIES do
			local msg = buffer.fromstring("......" .. string.rep("a", n))
			local out = buffer.fromstring("12345...!")
			Blake2s.MacFromPrefix(prefix, msg, 6, n, 3, out, 5)
			expect(`{n}:{Util.Hex(out)}`).toBe(`{n}:3132333435{digest}21`)
			buffer.fill(out, 5, 0, 3)
			Blake2s.Hash(ticketKey, 32, msg, 6, n, 3, out, 5)
			expect(`{n}:{Util.Hex(out)}`).toBe(`{n}:3132333435{digest}21`)
		end
	end)
end)
