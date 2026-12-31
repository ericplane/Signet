--!strict
-- Golden keys come from Python's hashlib.blake2s and a reference HChaCha20 checked
-- against the XChaCha draft.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local KeySchedule = require(ReplicatedStorage.Packages.Signet.Security.KeySchedule)
local Select = require(ReplicatedStorage.Packages.Signet.Security.Select)

local GOLDEN = {
	Transcript = "53474e31011200000054346f9dc10104070a0d101316191c1f2225282b2e3134373a3d404346494c4f5255585b5e02070c"
		.. "11161b20252a2f34393e43484d52575c61666b70757a7f84898e93989da0a1a2a3a4a5a6a710171e252c333a41484f565d646b7279",
	Master = "11604ccd53c76f98b9066994b7c3b12c4b2f721af180d8fa39ba6fe163f47722",
	C2S_R = "4559399847e16605e0973ab92e54a184ca57ff079393edc02f09d9882c5d3269",
	C2S_U = "9ebf5b20a74f870b3824f1aa854379a3ab93fa6a4635c5fe121f341eb97761e0",
	S2C_R = "47c53794c7447f5ff566ca8d315fd8144a05de57c5ee898ed05c56fbdeb9302b",
	S2C_U = "38d8de2054ff42ce6d34ea380ebbd1cf53c01e9b9e5d8906a953ac391c243601",
	S2C_H = "72f8e339a4ba71d091cb5cf96deae761fc9995345ad11aa9901bef37e4a6969c",
	IdsC2S = "97eb745e2f6bccd013e860fc2f4e9999",
	IdsS2C = "7f5ffb7e24205c02bc0b16a20ffdfb2b",
	Manifest3 = "676e684a282613fbee7d31323a9367662e1e59b36d0ca2a7ce8a2327ff16bd8f",
	NameTag = 1695694686,
	DefineTag0 = 1444310237,
	DefineTag1 = 452852479,
	GroupB = "74b9962ee17264cb4be721280130449659c3ba308eb816bb62ff646c33929011",
	GroupV = "0124cb8a42f577667585bd85a3c0c40cd08a209db29d9b98599d83305ed82534",
	GroupPerm = "e333284e01c2204fc91710696e944ebb",
}

local function pattern(n: number, mul: number, add: number): buffer
	local b = buffer.create(n)
	for i = 0, n - 1 do
		buffer.writeu8(b, i, (i * mul + add) % 256)
	end
	return b
end

local function transcript(): buffer
	return KeySchedule.Transcript(
		1,
		0x12,
		-123456789,
		pattern(32, 3, 1),
		pattern(32, 5, 2),
		pattern(8, 1, 0xA0),
		pattern(16, 7, 0x10)
	)
end

local function shared(): buffer
	local b = buffer.create(32)
	for i = 0, 31 do
		buffer.writeu8(b, i, 255 - i)
	end
	return b
end

for _, kind in { "Lazy", "Bor" } do
	local kernels = Select.Kernels(kind :: any)

	describe(`KeySchedule ({kind} kernels)`, function()
		it("builds the 102-byte transcript in the documented order", function()
			local t = transcript()
			expect(buffer.len(t)).toBe(102)
			expect(Util.Hex(t)).toBe(GOLDEN.Transcript)
			expect(buffer.readstring(t, 0, 4)).toBe("SGN1")
			expect(buffer.readf64(t, 6)).toBe(-123456789)
		end)

		it("derives the master and every session subkey", function()
			local master = KeySchedule.Master(kernels, shared(), transcript())
			expect(Util.Hex(master)).toBe(GOLDEN.Master)
			local keys = KeySchedule.Session(kernels, master)
			expect(Util.Hex(keys.C2S_R)).toBe(GOLDEN.C2S_R)
			expect(Util.Hex(keys.C2S_U)).toBe(GOLDEN.C2S_U)
			expect(Util.Hex(keys.S2C_R)).toBe(GOLDEN.S2C_R)
			expect(Util.Hex(keys.S2C_U)).toBe(GOLDEN.S2C_U)
			expect(Util.Hex(keys.S2C_H)).toBe(GOLDEN.S2C_H)
			expect(Util.Hex(keys.IdsC2S)).toBe(GOLDEN.IdsC2S)
			expect(Util.Hex(keys.IdsS2C)).toBe(GOLDEN.IdsS2C)
			expect(Util.Hex(keys.Master)).toBe(GOLDEN.Master)
			-- The session must own a copy of Master that survives
			-- wiping the caller's buffer.
			buffer.fill(master, 0, 0, 32)
			expect(Util.Hex(keys.Master)).toBe(GOLDEN.Master)
		end)

		it("keeps the Welcome, C2S and id keys when server data is unsigned", function()
			local master = KeySchedule.Master(kernels, shared(), transcript())
			local keys = KeySchedule.Session(kernels, master, true)
			expect(buffer.len(keys.S2C_R)).toBe(0)
			expect(buffer.len(keys.S2C_U)).toBe(0)
			expect(Util.Hex(keys.S2C_H)).toBe(GOLDEN.S2C_H)
			expect(Util.Hex(keys.C2S_R)).toBe(GOLDEN.C2S_R)
			expect(Util.Hex(keys.C2S_U)).toBe(GOLDEN.C2S_U)
			expect(Util.Hex(keys.IdsC2S)).toBe(GOLDEN.IdsC2S)
			expect(Util.Hex(keys.IdsS2C)).toBe(GOLDEN.IdsS2C)
		end)

		it("derives kManifest per counter and the keyed name and define tags", function()
			local master = KeySchedule.Master(kernels, shared(), transcript())
			local k3 = KeySchedule.Manifest(kernels, master, 3)
			expect(Util.Hex(k3)).toBe(GOLDEN.Manifest3)
			expect(Util.Hex(KeySchedule.Manifest(kernels, master, 4))).never.toBe(GOLDEN.Manifest3)
			expect(KeySchedule.NameTag(kernels, k3, 0x01234567, 0x89ABCDEF)).toBe(GOLDEN.NameTag)
			local d0, d1 = KeySchedule.DefineTag(kernels, k3, 0xDEADBEEF, 0x00C0FFEE)
			expect(d0).toBe(GOLDEN.DefineTag0)
			expect(d1).toBe(GOLDEN.DefineTag1)
			-- The labels "N" and "H" keep the two tag domains separate.
			local n0 = KeySchedule.NameTag(kernels, k3, 0xDEADBEEF, 0x00C0FFEE)
			expect(n0).never.toBe(d0)
		end)

		it("computes both manifest tags from one prefix using the original vectors", function()
			local key = KeySchedule.Manifest(kernels, KeySchedule.Master(kernels, shared(), transcript()), 3)
			local hash = kernels.Blake2s
			local prefix = hash.Prefix(key, 32, 32)
			local calls = 0
			local proxy = table.clone(hash)
			proxy.MacFromPrefix = function(...)
				calls += 1
				return hash.MacFromPrefix(...)
			end
			local k = { Blake2s = proxy }
			expect(KeySchedule.NameTag(k, key, 0x01234567, 0x89ABCDEF, prefix)).toBe(GOLDEN.NameTag)
			local a, b = KeySchedule.DefineTag(k, key, 0xDEADBEEF, 0x00C0FFEE, prefix)
			expect({ a, b }).toEqual({ GOLDEN.DefineTag0, GOLDEN.DefineTag1 })
			expect(calls).toBe(2)
		end)

		it("derives the group keys of an epoch", function()
			local g = pattern(32, 11, 5)
			local keys = KeySchedule.Group(kernels, 7, g)
			expect(keys.Epoch).toBe(7)
			expect(Util.Hex(keys.B)).toBe(GOLDEN.GroupB)
			expect(Util.Hex(keys.V)).toBe(GOLDEN.GroupV)
			expect(Util.Hex(keys.Perm)).toBe(GOLDEN.GroupPerm)
			buffer.fill(g, 0, 0, 32)
			expect(Util.Hex(keys.G)).toBe(Util.Hex(pattern(32, 11, 5)))
		end)
	end)
end

describe("KeySchedule input validation", function()
	local kernels = Select.Kernels("Lazy")

	it("pads labels to 16 bytes and rejects longer ones", function()
		local l = KeySchedule.Label("c2s/R")
		expect(buffer.len(l)).toBe(16)
		expect(Util.Hex(l)).toBe("6332732f520000000000000000000000")
		expect(function()
			KeySchedule.Label("seventeen-bytes!!")
		end).toThrow("Signet: ")
	end)

	it("rejects wrong buffer lengths and out-of-range counters as programming errors", function()
		expect(function()
			KeySchedule.Transcript(1, 0, 1, buffer.create(31), buffer.create(32), buffer.create(8), buffer.create(16))
		end).toThrow("clientPub")
		expect(function()
			KeySchedule.Master(kernels, buffer.create(16), buffer.create(102))
		end).toThrow("shared")
		expect(function()
			KeySchedule.Manifest(kernels, buffer.create(32), 256)
		end).toThrow("counter")
		expect(function()
			KeySchedule.Group(kernels, 0, buffer.create(32))
		end).toThrow("epoch")
	end)
end)
