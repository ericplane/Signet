--!strict
-- Rebuild the hybrid MAC vector with the host's Blake3 implementation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Signet = ReplicatedStorage.Packages.Signet
local Blake3Mac = require(Signet.Security.Blake3Mac)
local Select = require(Signet.Security.Select)
local Const = require(Signet.Core.Const)

-- Select uses this known answer for its Blake3 self-test.
local INNER = "26fd50682d46b816a3593b0387d83deff6299f82d4a1f52f19267ba093e8ca19"
local OUTER = "b4167f591e136213db19e5ba109e6786feeaf705b13784527aa41a79ae55c263"
-- The long self-test hashes a repeating 251-byte pattern.
local LONG = "62b6960e1a44bcc1eb1a611a8d6235b6b4b78f32e7abc4fb4c6cdcce94895c47"
local SEQ = 2 * 2 ^ 32 + 1001
local LANE_ID = 3

local function engineHash(b: buffer): buffer
	local service: any = game:GetService("EncodingService")
	return service:ComputeBufferHash(b, (Enum :: any).HashAlgorithm.Blake3)
end

local function laneKey(): buffer
	local k = buffer.create(32)
	for i = 0, 31 do
		buffer.writeu8(k, i, (i * 7 + 3) % 256)
	end
	return k
end

local function vectorFrame(): buffer
	local f = buffer.create(1006)
	buffer.writeu16(f, 0, 1001)
	for i = 0, 999 do
		buffer.writeu8(f, 2 + i, i % 251)
	end
	return f
end

local function scratch(): buffer
	local m = buffer.create(73)
	buffer.copy(m, 0, laneKey(), 0, 32)
	return m
end

describe("Blake3Mac", function()
	it("the vector matches this host's EncodingService Blake3, built by hand", function()
		local f = vectorFrame()
		expect(Util.Hex(f, 0, 2)).toBe("e903")
		local inner = engineHash(f)
		expect(buffer.len(inner)).toBe(32)
		expect(Util.Hex(inner)).toBe(INNER)
		local m = buffer.create(73)
		buffer.copy(m, 0, laneKey(), 0, 32)
		buffer.writeu32(m, 32, 1001)
		buffer.writeu32(m, 36, 2)
		buffer.writeu8(m, 40, LANE_ID)
		buffer.copy(m, 41, inner, 0, 32)
		expect(Util.Hex(engineHash(m))).toBe(OUTER)
	end)

	it("the multi-chunk digest matches this host's EncodingService Blake3, built by hand", function()
		-- The short vector fits one chunk. Frames over 1 KB use tree mode, so the long
		-- vector spans 31 BLAKE3 chunks of 1,024 bytes.
		local b = buffer.create(31744)
		for i = 0, 31743 do
			buffer.writeu8(b, i, i % 251)
		end
		expect(Util.Hex(engineHash(b))).toBe(LONG)
	end)

	it("Digest reproduces it, and Select's KAT (the same function) passes on the host's hash", function()
		local m = scratch()
		local outer = Blake3Mac.Digest(engineHash, m, LANE_ID, SEQ, vectorFrame())
		expect(Util.Hex(m, 41, 32)).toBe(INNER)
		expect(Util.Hex(outer)).toBe(OUTER)
		expect(Select.Blake3Kat(engineHash)).toBe(true)
	end)

	it("Seal writes the first TagBytes digest bytes; Verify accepts them and restores the buffer either way", function()
		for _, tagBytes in { 4, 8 } do
			local f = buffer.create(1002 + tagBytes)
			buffer.copy(f, 0, vectorFrame(), 0, 1002)
			local digest = Blake3Mac.Digest(engineHash, scratch(), LANE_ID, SEQ, Util.Copy(f))
			Blake3Mac.Seal(engineHash, scratch(), LANE_ID, SEQ, f, 1002, tagBytes)
			expect(Util.Hex(f, 1002, tagBytes)).toBe(Util.Hex(digest, 0, tagBytes))
			if tagBytes == 4 then
				expect(Util.Hex(f, 1002, 4)).toBe("b4167f59")
			end
			local sealed = buffer.tostring(f)
			expect(Blake3Mac.Verify(engineHash, scratch(), LANE_ID, SEQ, f, 1002, tagBytes)).toBe(true)
			expect(buffer.tostring(f)).toBe(sealed)
			-- A changed tag byte, payload byte, sequence number or lane id must fail
			-- verification and leave the buffer untouched.
			for _, at in { 1002 + tagBytes - 1, 1002, 500, 0 } do
				local g = Util.Copy(f)
				buffer.writeu8(g, at, bit32.bxor(buffer.readu8(g, at), 0x10))
				local before = buffer.tostring(g)
				expect(Blake3Mac.Verify(engineHash, scratch(), LANE_ID, SEQ, g, 1002, tagBytes)).toBe(false)
				expect(buffer.tostring(g)).toBe(before)
			end
			expect(Blake3Mac.Verify(engineHash, scratch(), LANE_ID, SEQ + 1, f, 1002, tagBytes)).toBe(false)
			expect(Blake3Mac.Verify(engineHash, scratch(), LANE_ID + 1, SEQ, f, 1002, tagBytes)).toBe(false)
			expect(buffer.tostring(f)).toBe(sealed)
		end
	end)

	it("Key is HChaCha20(lane key, 'blake3') on both kernel kinds", function()
		local label = buffer.create(16)
		buffer.writestring(label, 0, "blake3")
		expect(Const.Kdf.Blake3).toBe("blake3")
		for _, kind in { "Lazy", "Bor" } do
			local kernels = Select.Kernels(kind :: any)
			local expected = buffer.create(32)
			kernels.ChaCha.HChaCha(laneKey(), 0, label, 0, expected, 0, 20)
			local m = buffer.create(73)
			Blake3Mac.Key(kernels, laneKey(), m)
			expect(Util.Hex(m, 0, 32)).toBe(Util.Hex(expected))
			expect(Util.Hex(m, 32, 41)).toBe(string.rep("00", 41))
		end
	end)
end)
