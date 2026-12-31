--!nonstrict
-- Check the boundary at the X25519 prime and the minimum lengths of Welcome and
-- WelcomeBody.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)

local Signet = Fixtures.Signet
local Handshake = require(Signet.Wire.Handshake)
local Const = require(Signet.Core.Const)
local Defaults = require(Signet.Core.Defaults)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local function keyOf(byte0: number, fill: number, byte31: number): buffer
	local b = buffer.create(32)
	buffer.fill(b, 0, fill, 32)
	buffer.writeu8(b, 0, byte0)
	buffer.writeu8(b, 31, byte31)
	return b
end

local function profile(mode: number, tagBytes: number?)
	local p = {
		Byte = 0,
		Mode = mode,
		TagBytes = tagBytes or 4,
		SaltIds = false,
		Blake3 = false,
		PlainS2C = false,
	}
	p.Byte = Handshake.ProfileByte(p)
	return p
end

describe("Handshake exact boundaries", function()
	it("rejects the exact X25519 field prime p = 2^255 - 19 (0xED) and accepts p - 1 (0xEC)", function()
		local primeP = keyOf(0xED, 0xFF, 0x7F)
		local pMinusOne = keyOf(0xEC, 0xFF, 0x7F)
		expect(Handshake.CanonicalKey(primeP, 0)).toBe(false)
		expect(Handshake.CanonicalKey(pMinusOne, 0)).toBe(true)
	end)

	it("accepts an exact minimum-length WelcomeBody (0 defines) and rejects 1 byte shorter", function()
		local body = Handshake.WelcomeBody(0, Defaults.Config.Server.Limits, {})
		local n = buffer.len(body)
		expect(n).toBe(49)
		local parsed = Handshake.ReadWelcomeBody(body)
		expect(parsed).never.toBeNil()
		expect(#parsed.Entries).toBe(0)
		local shortBody = buffer.create(n - 1)
		buffer.copy(shortBody, 0, body, 0, n - 1)
		expect(Handshake.ReadWelcomeBody(shortBody)).toBeNil()
	end)

	it("accepts exact minimum-length Welcome headers in Off and Integrity modes and rejects 1 byte shorter", function()
		local serverPub = keyOf(0x10, 0x22, 0x10)
		local serverNonce = buffer.create(16)
		local empty = buffer.create(0)

		local offP = profile(Const.Mode.Off, 4)
		local offFrame = Handshake.WriteWelcome(nil, offP, serverPub, serverNonce, nil, empty)
		local hdrLen = buffer.len(offFrame)
		expect(hdrLen).toBe(52)
		expect(Handshake.ReadWelcome(offFrame)).never.toBeNil()
		local offShort = buffer.create(hdrLen - 1)
		buffer.copy(offShort, 0, offFrame, 0, hdrLen - 1)
		expect(Handshake.ReadWelcome(offShort)).toBeNil()

		local intP = profile(Const.Mode.Integrity, 4)
		local minInt = buffer.create(hdrLen + 4)
		buffer.copy(minInt, 0, offFrame, 0, hdrLen)
		buffer.writeu8(minInt, 1, intP.Byte)
		expect(Handshake.ReadWelcome(minInt)).never.toBeNil()
		local intShort = buffer.create(hdrLen + 3)
		buffer.copy(intShort, 0, minInt, 0, hdrLen + 3)
		expect(Handshake.ReadWelcome(intShort)).toBeNil()
	end)
end)
