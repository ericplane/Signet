--!strict
-- RFC 7693 and hashlib supply known answers for Blake2sLazy with and without a key, for
-- digest sizes 8 to 32. The cases include an empty message with a keyed prefix,
-- multiple blocks and size checks.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)
local Rfc = require(script.Parent.generated.Rfc)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Blake2s = require(ReplicatedStorage.Packages.Signet.Security.Blake2sLazy)

-- For each length, hashlib hashes Util.Bytes(len, len) first with key Util.Bytes(17, 9)
-- and then without a key.
local BLOCKS: { [number]: { string } } = {
	[1] = {
		"238ccf1cb1dcc5c08bd1f3b0a88fb85e1ceca05d5e3b8824a661e7c5a129b557",
		"81e341a7d46eb2508147dab53381e87ebd04e88bdb5f8bef47154dc8109bd91a",
	},
	[63] = {
		"e55c8fb97d87867f488db6253289226081d4e903dffc6913b69655d7ee67b384",
		"06ee7d43ce605842d6a471c80f38f8a33c7a24a9282ded4c02238f31551d9e1d",
	},
	[64] = {
		"c797b576f5778134d048c5e87d4e7c2055dd7dbfcb822b4a3509d1cb30b534d8",
		"5ccf837ecbad2b5800fa09c55b96564d92af09f99e03db3f31b389de78e2eccf",
	},
	[65] = {
		"6108401daed5c33039eb44a09c80d99a06dc7f7df1885f11d456e1973e6a5dc2",
		"7d546c01b93832cc37eb1723e58e94d6bfe5399f8c7c4664789cd8f54ee93f2d",
	},
	[127] = {
		"c02332675ba189af73e8abc9432af98097272a7fa6062f6ed43fc88b0078e9ee",
		"187f73566a52f067b049cb3fdbf85e8b4da49b63a67d4ab3867fb826dcccbb6c",
	},
	[128] = {
		"0715259df518fed1480b7785cec1cfbe01c746fca36bbac708847ce47852ad1d",
		"00c10c234e2590bd8596c5ee7ee7801ca7d27012b278991ce8ac85e7328e0c72",
	},
	[129] = {
		"8d08a49506d4a287f55e4cdb2df0fdfa8316a66fb3e124b1e1bccbb5a722dcd9",
		"db9b1c148c606f7b1ad1fcb53990cc7f4798d4dee1a642b2dc589661b5102a17",
	},
	[1000] = {
		"4a2612a9a0a03efdee1d6ec3e9723a3180a836c90e5b663bb37e6399cda10bba",
		"603415e39812f3dc8921500d570b7ee9b507a9bb4ca0a6f3316fe2bedd00e78e",
	},
}

describe("Blake2sLazy", function()
	it("matches every known-answer vector", function()
		expect(#Rfc.Blake2s).toBe(12)
		for i, t in Rfc.Blake2s do
			local key = if #t.key > 0 then Util.FromHex(t.key) else nil
			local msg = Util.FromHex(t.msg)
			local outLen = t.outlen
			-- Offset both the message and the digest to check that neither
			-- must start at byte zero.
			local padded = buffer.create(buffer.len(msg) + 7)
			buffer.copy(padded, 7, msg, 0, buffer.len(msg))
			local out = buffer.create(outLen + 2)
			Blake2s.Hash(key, if key then buffer.len(key) else 0, padded, 7, buffer.len(msg), outLen, out, 2)
			expect(`{i}:{Util.Hex(out, 2, outLen)}`).toBe(`{i}:{t.out}`)
		end
	end)

	it("MacFromPrefix equals the keyed one-shot hash, for every length including 0", function()
		for i, t in Rfc.Blake2s do
			if #t.key == 0 then
				continue
			end
			local key = Util.FromHex(t.key)
			local msg = Util.FromHex(t.msg)
			local prefix = Blake2s.Prefix(key, buffer.len(key), t.outlen)
			local out = buffer.create(t.outlen)
			Blake2s.MacFromPrefix(prefix, msg, 0, buffer.len(msg), t.outlen, out, 0)
			expect(`{i}:{Util.Hex(out)}`).toBe(`{i}:{t.out}`)
			-- A second call must be able to reuse the prefix.
			Blake2s.MacFromPrefix(prefix, msg, 0, buffer.len(msg), t.outlen, out, 0)
			expect(`{i}:{Util.Hex(out)}`).toBe(`{i}:{t.out}`)
		end
	end)

	it("MacFromPrefix truncates to outLen and rejects a larger outLen", function()
		local key = Util.Bytes(32, 3)
		local msg = Util.Bytes(9, 4)
		local full = buffer.create(32)
		Blake2s.Hash(key, 32, msg, 0, 9, 32, full, 0)
		local prefix = Blake2s.Prefix(key, 32, 32)
		local four = buffer.create(4)
		Blake2s.MacFromPrefix(prefix, msg, 0, 9, 4, four, 0)
		expect(Util.Hex(four)).toBe(Util.Hex(full, 0, 4))
		local small = Blake2s.Prefix(key, 32, 16)
		expect(function()
			Blake2s.MacFromPrefix(small, msg, 0, 9, 32, full, 0)
		end).toThrow("Signet: ")
	end)

	it("hashes multi-block messages consistently across block boundaries", function()
		-- The one-shot and prefix paths share finalisation, so check
		-- both at block boundaries.
		local key = Util.Bytes(17, 9)
		for len, want in BLOCKS do
			local msg = Util.Bytes(len, len)
			local a, c, u = buffer.create(32), buffer.create(32), buffer.create(32)
			Blake2s.Hash(key, 17, msg, 0, len, 32, a, 0)
			Blake2s.MacFromPrefix(Blake2s.Prefix(key, 17, 32), msg, 0, len, 32, c, 0)
			Blake2s.Hash(nil, 0, msg, 0, len, 32, u, 0)
			expect(`{len}:{Util.Hex(a)}`).toBe(`{len}:{want[1]}`)
			expect(`{len}:{Util.Hex(c)}`).toBe(`{len}:{want[1]}`)
			expect(`{len}:{Util.Hex(u)}`).toBe(`{len}:{want[2]}`)
		end
	end)

	it("rejects invalid sizes with a Signet error (programming errors, never wire input)", function()
		local msg = buffer.create(1)
		local out = buffer.create(64)
		expect(function()
			Blake2s.Hash(nil, 0, msg, 0, 1, 33, out, 0)
		end).toThrow("digest size")
		expect(function()
			Blake2s.Hash(buffer.create(40), 33, msg, 0, 1, 32, out, 0)
		end).toThrow("key length")
		expect(function()
			Blake2s.Hash(nil, 4, msg, 0, 1, 32, out, 0)
		end).toThrow("needs a key")
		expect(function()
			Blake2s.Prefix(buffer.create(1), 0, 32)
		end).toThrow("needs a key")
	end)
end)
