--!nonstrict
-- Check the bytes of Hello, Welcome and Reject, including canonical public keys and
-- capability flags.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)

local Signet = Fixtures.Signet
local Handshake = require(Signet.Wire.Handshake)
local Registry = require(Signet.Schema.Registry)
local Frame = require(Signet.Security.Frame)
local Const = require(Signet.Core.Const)
local Defaults = require(Signet.Core.Defaults)
local Version = require(Signet.Version)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local afterEach = JestGlobals.afterEach

local restores = {}
afterEach(function()
	for i = #restores, 1, -1 do
		restores[i]()
	end
	table.clear(restores)
end)

local function filled(len: number, start: number): buffer
	local b = buffer.create(len)
	for i = 0, len - 1 do
		buffer.writeu8(b, i, (start + i) % 256)
	end
	return b
end

local function profile(mode: number, tagBytes: number?, salt: boolean?, blake3: (boolean | "All")?, plainS2C: boolean?)
	local p = {
		Byte = 0,
		Mode = mode,
		TagBytes = tagBytes or 4,
		SaltIds = salt == true,
		Blake3 = if blake3 == "All" then "All" else blake3 == true,
		PlainS2C = plainS2C == true,
	}
	p.Byte = Handshake.ProfileByte(p)
	return p
end

-- The expected limits are written independently in wire order.
local function defaultLimitsHex(): string
	local b = buffer.create(46)
	local c = 0
	local function u(width, value)
		if width == 1 then
			buffer.writeu8(b, c, value)
		elseif width == 2 then
			buffer.writeu16(b, c, value)
		else
			buffer.writeu32(b, c, value)
		end
		c += width
	end
	u(2, 60)
	u(2, 300)
	u(4, 32768)
	u(4, 65536)
	u(2, 60)
	u(2, 120)
	u(4, 16384)
	u(4, 32768)
	u(4, 16384)
	u(2, 960)
	u(2, 256)
	u(2, 600)
	u(2, 1200)
	u(4, 1048576)
	u(4, 4194304)
	u(1, 16)
	u(1, 60)
	expect(c).toBe(46)
	return Fixtures.Hex(b)
end

local ENTRY = {
	NameTag = 0x11223344,
	Tag0 = 0x55667788,
	Tag1 = 0x99AABBCC,
	C2SHotBase = 1,
	C2SColdBase = 128,
	S2CHotBase = 0,
	S2CColdBase = 0,
}
local ENTRY_HEX = "44332211" .. "88776655" .. "ccbbaa99" .. "01" .. "8001" .. "00" .. "00"

describe("Hello", function()
	it("is exactly 50 bytes in this layout", function()
		local pub = filled(32, 0x20)
		local nonce = filled(8, 0xA0)
		local hello = Handshake.WriteHello(pub, nonce)
		expect(buffer.len(hello)).toBe(50)
		expect(Fixtures.Hex(hello)).toBe(
			"01"
				.. string.format("%02x", Version.Protocol)
				.. string.rep("00", 8)
				.. Fixtures.Hex(pub)
				.. Fixtures.Hex(nonce)
		)
	end)

	it("writes an all-zero key for ServerRandom, which the server accepts", function()
		local nonce = filled(8, 1)
		local hello = Handshake.WriteHello(nil, nonce)
		expect(Fixtures.Hex(hello, 10, 32)).toBe(string.rep("00", 32))
		expect(Fixtures.Hex(hello, 42, 8)).toBe(Fixtures.Hex(nonce))
		expect(Handshake.HelloShape(hello)).toBe(true)
	end)

	it("rejects every step-1 shape violation without throwing", function()
		local good = Handshake.WriteHello(filled(32, 5), filled(8, 1))
		local cases = {}
		for _, length in { 0, 49, 51 } do
			local b = buffer.create(length)
			buffer.copy(b, 0, good, 0, math.min(length, 50))
			table.insert(cases, b)
		end
		local wrongType = buffer.create(50)
		buffer.copy(wrongType, 0, good)
		buffer.writeu8(wrongType, 0, 2)
		table.insert(cases, wrongType)
		for reserved = 4, 9 do
			local b = buffer.create(50)
			buffer.copy(b, 0, good)
			buffer.writeu8(b, reserved, 1)
			table.insert(cases, b)
		end
		-- Only bit 0 is defined at offset 3. Every other bit is reserved.
		for _, caps in { 2, 3, 0x80, 0xFF } do
			local b = buffer.create(50)
			buffer.copy(b, 0, good)
			buffer.writeu8(b, 3, caps)
			table.insert(cases, b)
		end
		expect(Handshake.HelloShape(good)).toBe(true)
		for _, b in cases do
			expect(Handshake.HelloShape(b)).toBe(false)
		end
	end)

	it("accepts any self-test flags in byte 2", function()
		expect(buffer.readu8(Handshake.WriteHello(nil, filled(8, 0), 0x81), 2)).toBe(0x81)
		local hello = Handshake.WriteHello(filled(32, 5), filled(8, 1))
		expect(buffer.readu8(hello, 2)).toBe(0)
		for _, flags in { 1, 0x80, 0xFF } do
			buffer.writeu8(hello, 2, flags)
			expect(Handshake.HelloShape(hello)).toBe(true)
		end
	end)

	it("carries the capability flags in byte 3: bit 0 Blake3", function()
		local caps = Const.HelloCaps.Blake3
		expect(caps).toBe(1)
		local hello = Handshake.WriteHello(filled(32, 5), filled(8, 1), 0x20, caps)
		expect(buffer.readu8(hello, 2)).toBe(0x20)
		expect(buffer.readu8(hello, 3)).toBe(1)
		expect(Fixtures.Hex(hello, 4, 6)).toBe(string.rep("00", 6))
		expect(Handshake.HelloShape(hello)).toBe(true)
		local without = Handshake.WriteHello(nil, filled(8, 1))
		expect(buffer.readu8(without, 3)).toBe(0)
		expect(Handshake.HelloShape(without)).toBe(true)
	end)

	it("leaves the version to step 6", function()
		local hello = Handshake.WriteHello(filled(32, 5), filled(8, 1))
		buffer.writeu8(hello, 1, 99)
		expect(Handshake.HelloShape(hello)).toBe(true)
	end)
end)

describe("canonical public keys", function()
	local function key(top: number, middle: number, low: number): buffer
		local b = buffer.create(32)
		buffer.writeu8(b, 0, low)
		for i = 1, 30 do
			buffer.writeu8(b, i, middle)
		end
		buffer.writeu8(b, 31, top)
		return b
	end

	local function helloWith(k: buffer): buffer
		return Handshake.WriteHello(k, filled(8, 0))
	end

	it("rejects any key with bit 255 set", function()
		for top = 0x80, 0xFF do
			expect(Handshake.CanonicalKey(key(top, 0, 1), 0)).toBe(false)
			expect(Handshake.HelloShape(helloWith(key(top, 0, 1)))).toBe(false)
		end
	end)

	it("rejects exactly the 19 values p .. 2^255 - 1", function()
		for low = 0xED, 0xFF do
			expect(Handshake.CanonicalKey(key(0x7F, 0xFF, low), 0)).toBe(false)
			expect(Handshake.HelloShape(helloWith(key(0x7F, 0xFF, low)))).toBe(false)
		end
		-- The largest canonical value is p - 1.
		expect(Handshake.CanonicalKey(key(0x7F, 0xFF, 0xEC), 0)).toBe(true)
		expect(Handshake.HelloShape(helloWith(key(0x7F, 0xFF, 0xEC)))).toBe(true)
	end)

	it("accepts honest keys, including 0x7F tops with a non-0xFF middle byte", function()
		expect(Handshake.CanonicalKey(key(0x7F, 0xFE, 0xFF), 0)).toBe(true)
		local almost = key(0x7F, 0xFF, 0xFF)
		buffer.writeu8(almost, 17, 0xFE)
		expect(Handshake.CanonicalKey(almost, 0)).toBe(true)
		expect(Handshake.CanonicalKey(key(0x00, 0x00, 0x09), 0)).toBe(true) -- base point u = 9
		expect(Handshake.CanonicalKey(key(0x7E, 0xFF, 0xFF), 0)).toBe(true)
	end)

	it("honours the offset argument", function()
		local b = buffer.create(40)
		buffer.copy(b, 8, key(0x80, 0, 0))
		expect(Handshake.CanonicalKey(b, 8)).toBe(false)
		expect(Handshake.CanonicalKey(b, 0)).toBe(true)
	end)
end)

describe("profile byte", function()
	it("holds the mode, tag size, salt, MAC suite and signing in one byte", function()
		local Mode = Const.Mode
		expect(Handshake.ProfileByte(profile(Mode.Off))).toBe(0)
		expect(Handshake.ProfileByte(profile(Mode.Integrity))).toBe(1)
		expect(Handshake.ProfileByte(profile(Mode.Integrity, 8))).toBe(1 + 8)
		expect(Handshake.ProfileByte(profile(Mode.Integrity, 4, true))).toBe(1 + 16)
		expect(Handshake.ProfileByte(profile(Mode.Integrity, 8, true))).toBe(1 + 8 + 16)
		-- Hybrid MAC sets bit 5.
		expect(Handshake.ProfileByte(profile(Mode.Integrity, 4, true, true))).toBe(1 + 16 + 32)
		expect(Handshake.ProfileByte(profile(Mode.Integrity, 4, true, true, true))).toBe(1 + 16 + 32 + 64)
		expect(Handshake.ProfileByte(profile(Mode.Integrity, 4, true, "All", true))).toBe(1 + 16 + 32 + 64 + 128)
		-- Off has no key and sends unsigned frames both ways. Salting, tag size, MAC
		-- suite and PlainS2C therefore contribute no bits.
		expect(Handshake.ProfileByte(profile(Mode.Off, 8, true, true, true))).toBe(0)
	end)

	it("round-trips every valid byte and rejects every invalid one", function()
		local valid, withBit7 = 0, {}
		for byte = 0, 255 do
			local p = Handshake.ReadProfile(byte)
			if p ~= nil then
				valid += 1
				expect(p.Byte).toBe(byte)
				expect(Handshake.ProfileByte(p)).toBe(byte)
				expect((p :: any).BroadcastMode).toBeNil()
				if byte >= 128 then
					table.insert(withBit7, byte)
					expect(p.Blake3).toBe("All")
					expect(Handshake.ReadProfile(byte - 128).Blake3).toBe(true)
				end
			end
		end
		-- Off has one encoding. Integrity has 24 from two tag sizes, two salt settings,
		-- three MAC suites and two PlainS2C settings. Setting bit 7 on the eight hybrid
		-- encodings selects Blake3 for every frame instead of mixing it with Poly1305.
		expect(valid).toBe(25)
		expect(withBit7).toEqual({ 0xA1, 0xA9, 0xB1, 0xB9, 0xE1, 0xE9, 0xF1, 0xF9 })
		expect(Handshake.ReadProfile(3)).toBeNil()
		-- Bit 7 selects Blake3 for every frame and requires bit 5.
		expect(Handshake.ReadProfile(128 + 1)).toBeNil()
		expect(Handshake.ReadProfile(128 + 32)).toBeNil() -- Off has no MAC
		expect(Handshake.ReadProfile(4 + 1)).toBeNil() -- bit 2 is reserved
		expect(Handshake.ReadProfile(16)).toBeNil()
		-- Blake3 needs a key, which only Integrity supplies.
		expect(Handshake.ReadProfile(32)).toBeNil()
		-- Off already sends unsigned frames both ways.
		expect(Handshake.ReadProfile(64)).toBeNil()
		expect(Handshake.ReadProfile(64 + 128 + 1)).toBeNil()
		for _, extra in { 0, 4, 8, 16, 4 + 8 + 16 } do
			expect(Handshake.ReadProfile(2 + extra)).toBeNil()
		end
	end)

	it("decodes the fields", function()
		local p = Handshake.ReadProfile(1 + 8 + 16)
		expect(p.Mode).toBe(Const.Mode.Integrity)
		expect(p.TagBytes).toBe(8)
		expect(p.SaltIds).toBe(true)
		expect(p.Blake3).toBe(false)
		expect(p.PlainS2C).toBe(false)
		expect(Handshake.ReadProfile(1 + 32).Blake3).toBe(true)
		local plain = Handshake.ReadProfile(1 + 16 + 32 + 64) -- unsigned server-to-client frames
		expect(plain.PlainS2C).toBe(true)
		expect(plain.Mode).toBe(Const.Mode.Integrity)
		expect(plain.Blake3).toBe(true)
		expect(Handshake.ReadProfile(1 + 32 + 128).Blake3).toBe("All")
		expect(Const.ProfileBits.PlainS2C).toBe(64)
		expect(Const.ProfileBits.Blake3All).toBe(128)
		expect(Const.ProfileBits.ReservedMask).toBe(0x04)
	end)
end)

describe("Welcome body", function()
	it(
		"is a reserved zero byte, ctr, the 46 B limits in Const order, varint count and the entries (byte-exact)",
		function()
			local body = Handshake.WelcomeBody(3, Defaults.Config.Server.Limits, { ENTRY })
			expect(Fixtures.Hex(body)).toBe("00" .. "03" .. defaultLimitsHex() .. "01" .. ENTRY_HEX)
			expect(buffer.len(body)).toBe(2 + 46 + 1 + 17)
		end
	)

	it("round-trips through ReadWelcomeBody", function()
		local entries = {}
		for i = 1, 140 do
			table.insert(entries, {
				NameTag = i * 7919,
				Tag0 = i,
				Tag1 = 0xFFFFFFFF - i,
				C2SHotBase = i % 128,
				C2SColdBase = 128 + i * 100,
				S2CHotBase = 0,
				S2CColdBase = if i % 2 == 0 then 0 else 16383,
			})
		end
		local body = Handshake.WelcomeBody(0, Defaults.Config.Server.Limits, entries)
		local parsed = Handshake.ReadWelcomeBody(body)
		expect(parsed).never.toBeNil()
		expect(parsed.ManifestCtr).toBe(0)
		expect(parsed.Limits).toEqual(Defaults.Config.Server.Limits)
		expect(#parsed.Entries).toBe(140)
		for i, entry in parsed.Entries do
			expect(entry.NameTag).toBe(entries[i].NameTag)
			expect(entry.Tag1).toBe(entries[i].Tag1)
			expect(entry.C2SColdBase).toBe(entries[i].C2SColdBase)
			expect(entry.S2CColdBase).toBe(entries[i].S2CColdBase)
		end
	end)

	it("sizes the body for every length of its define count, and refuses a count that does not end", function()
		for _, count in { 0, 1, 127, 128, 129 } do
			local entries = table.create(count, ENTRY)
			local parsed = Handshake.ReadWelcomeBody(Handshake.WelcomeBody(0, Defaults.Config.Server.Limits, entries))
			expect(parsed and #parsed.Entries).toBe(count)
		end
		local body = Handshake.WelcomeBody(0, Defaults.Config.Server.Limits, { ENTRY })
		local endless = buffer.create(buffer.len(body) + 2)
		buffer.copy(endless, 0, body, 0, 48)
		buffer.writeu8(endless, 48, 0x81)
		buffer.writeu8(endless, 49, 0x80)
		buffer.writeu8(endless, 50, 0x80)
		buffer.copy(endless, 51, body, 49)
		expect(Handshake.ReadWelcomeBody(endless)).toBeNil()
	end)

	it("refuses truncations, trailing bytes, zero limits, a non-zero reserved byte and oversized counts", function()
		local body = Handshake.WelcomeBody(0, Defaults.Config.Server.Limits, { ENTRY })
		local len = buffer.len(body)
		for cut = 0, len - 1 do
			local short = buffer.create(cut)
			buffer.copy(short, 0, body, 0, cut)
			expect(Handshake.ReadWelcomeBody(short)).toBeNil()
		end
		local long = buffer.create(len + 1)
		buffer.copy(long, 0, body)
		expect(Handshake.ReadWelcomeBody(long)).toBeNil()

		local zero = buffer.create(len)
		buffer.copy(zero, 0, body)
		buffer.writeu16(zero, 2, 0)
		expect(Handshake.ReadWelcomeBody(zero)).toBeNil()

		for _, flags in { 1, 2, 4, 8, 0x80 } do -- reserved compression flags
			local bad = buffer.create(len)
			buffer.copy(bad, 0, body)
			buffer.writeu8(bad, 0, flags)
			expect(Handshake.ReadWelcomeBody(bad)).toBeNil()
		end

		local huge = buffer.create(2 + 46 + 3)
		buffer.copy(huge, 0, body, 0, 48)
		buffer.writeu8(huge, 48, 0xFF)
		buffer.writeu8(huge, 49, 0xFF)
		buffer.writeu8(huge, 50, 0x7F) -- 2^21 - 1 entries with no bytes left
		expect(Handshake.ReadWelcomeBody(huge)).toBeNil()
	end)
end)

describe("Welcome frame", function()
	it("Mode Off: [02][profile][pub 32][nonce 16][seq16 = 1][plain body], no tag", function()
		local p = profile(Const.Mode.Off)
		local body = Handshake.WelcomeBody(0, Defaults.Config.Server.Limits, {})
		local nonce = filled(16, 0x40)
		local welcome = Handshake.WriteWelcome({}, p, buffer.create(32), nonce, nil, body)
		expect(Fixtures.Hex(welcome)).toBe(
			"02" .. "00" .. string.rep("00", 32) .. Fixtures.Hex(nonce) .. "0100" .. Fixtures.Hex(body)
		)
		local header = Handshake.ReadWelcome(welcome)
		expect(header).never.toBeNil()
		expect(header.Profile.Mode).toBe(Const.Mode.Off)
		expect(header.ServerNonce).toEqualBuffer(nonce)
		local opened = Handshake.OpenWelcomeBody({}, header, nil)
		expect(opened).toEqualBuffer(body)
	end)

	it("signed: the body at 52 travels in clear with its tag on lane H, full seq 1 (stand-in Frame)", function()
		local sealedArgs
		local function standIn(_kernels, key, laneId, fullSeq, tagBytes, f, off, len)
			sealedArgs = { key = key, laneId = laneId, seq = fullSeq, tag = tagBytes, off = off, len = len }
			-- Use one T per tag byte as the stand-in MAC.
			buffer.writestring(f, off + len, string.rep("T", tagBytes))
		end
		table.insert(restores, Fixtures.Patch(Frame, "SealRegion", standIn))
		table.insert(
			restores,
			Fixtures.Patch(Frame, "OpenRegion", function(_kernels, _key, _lane, _seq, tagBytes, f, off, len)
				return buffer.readstring(f, off + len, tagBytes) == string.rep("T", tagBytes)
			end)
		)
		local p = profile(Const.Mode.Integrity, 8, true)
		local body = Handshake.WelcomeBody(1, Defaults.Config.Server.Limits, { ENTRY })
		local pub, nonce, keyH = filled(32, 1), filled(16, 2), filled(32, 3)
		local welcome = Handshake.WriteWelcome({}, p, pub, nonce, keyH, body)
		expect(sealedArgs.key).toBe(keyH)
		expect(sealedArgs.laneId).toBe(Const.LaneId.H)
		expect(sealedArgs.seq).toBe(1)
		expect(sealedArgs.tag).toBe(8)
		expect(sealedArgs.off).toBe(52)
		expect(sealedArgs.len).toBe(buffer.len(body))
		expect(buffer.len(welcome)).toBe(52 + buffer.len(body) + 8)
		expect(buffer.readu8(welcome, 0)).toBe(2)
		expect(buffer.readu8(welcome, 1)).toBe(1 + 8 + 16)
		expect(Fixtures.Hex(welcome, 2, 32)).toBe(Fixtures.Hex(pub))
		expect(Fixtures.Hex(welcome, 34, 16)).toBe(Fixtures.Hex(nonce))
		expect(buffer.readu16(welcome, 50)).toBe(1)
		expect(Fixtures.Hex(welcome, 52, buffer.len(body))).toBe(Fixtures.Hex(body))
		expect(buffer.readstring(welcome, 52 + buffer.len(body), 8)).toBe("TTTTTTTT")
		local header = Handshake.ReadWelcome(welcome)
		local before = Fixtures.Hex(welcome)
		expect(Handshake.OpenWelcomeBody({}, header, keyH)).toEqualBuffer(body)
		expect(Fixtures.Hex(welcome)).toBe(before)
	end)

	it("defaults give 105 B and 16 to 18 B for each visible define (TagBytes 4)", function()
		local Select = require(Signet.Security.Select)
		local okKernels, kernels = pcall(Select.Kernels, "Lazy")
		if not okKernels then
			-- This build lacks the crypto kernels. The stand-in still covers the
			-- layout.
			return
		end
		local p = profile(Const.Mode.Integrity, 4, true)
		local empty = Handshake.WelcomeBody(0, Defaults.Config.Server.Limits, {})
		local w0 = Handshake.WriteWelcome(kernels, p, filled(32, 1), filled(16, 2), filled(32, 3), empty)
		expect(buffer.len(w0)).toBe(105)
		local ten = {}
		for i = 1, 10 do
			ten[i] = ENTRY
		end
		local body10 = Handshake.WelcomeBody(0, Defaults.Config.Server.Limits, ten)
		local w10 = Handshake.WriteWelcome(kernels, p, filled(32, 1), filled(16, 2), filled(32, 3), body10)
		expect(buffer.len(w10)).toBe(105 + 10 * 17)
	end)

	it("signs and verifies with the real EP4 MAC (golden bytes); any flipped bit or wrong key fails closed", function()
		local Select = require(Signet.Security.Select)
		local okKernels, kernels = pcall(Select.Kernels, "Lazy")
		if not okKernels then
			return
		end
		local p = profile(Const.Mode.Integrity, 4, true)
		local body = Handshake.WelcomeBody(2, Defaults.Config.Server.Limits, { ENTRY })
		local keyH = filled(32, 77)
		local welcome = Handshake.WriteWelcome(kernels, p, filled(32, 1), filled(16, 2), keyH, body)
		-- The independent Python calculation uses bytes 20 to 39 of keyH's ChaCha8
		-- block for sequence 1 with nonce (0, lane H 3, "NETS") as the Poly1305
		-- one-time key. The expected tag takes the first 4 bytes over the plaintext
		-- body in RFC 8439 AEAD layout.
		expect(Fixtures.Hex(welcome)).toBe(
			"0211"
				.. Fixtures.Hex(filled(32, 1))
				.. Fixtures.Hex(filled(16, 2))
				.. "0100"
				.. Fixtures.Hex(body)
				.. "e564bf9f"
		)
		expect(Fixtures.Hex(body)).toBe("0002" .. defaultLimitsHex() .. "01" .. ENTRY_HEX)
		local header = Handshake.ReadWelcome(welcome)
		local opened = Handshake.OpenWelcomeBody(kernels, header, keyH)
		expect(opened).toEqualBuffer(body)
		expect(Handshake.OpenWelcomeBody(kernels, header, keyH)).toEqualBuffer(body)
		local parsed = Handshake.ReadWelcomeBody(opened)
		expect(parsed.ManifestCtr).toBe(2)
		expect(parsed.Entries[1].NameTag).toBe(ENTRY.NameTag)

		expect(Handshake.OpenWelcomeBody(kernels, header, filled(32, 78))).toBeNil()
		expect(Handshake.OpenWelcomeBody(kernels, header, nil)).toBeNil()
		for _, at in { 52, 60, buffer.len(welcome) - 1 } do
			local tampered = buffer.create(buffer.len(welcome))
			buffer.copy(tampered, 0, welcome)
			buffer.writeu8(tampered, at, bit32.bxor(buffer.readu8(tampered, at), 1))
			local h = Handshake.ReadWelcome(tampered)
			expect(Handshake.OpenWelcomeBody(kernels, h, keyH)).toBeNil()
		end
	end)

	it("ReadWelcome refuses bad headers without throwing", function()
		local body = Handshake.WelcomeBody(0, Defaults.Config.Server.Limits, {})
		local good = Handshake.WriteWelcome({}, profile(Const.Mode.Off), buffer.create(32), filled(16, 0), nil, body)
		local function mutate(at, value)
			local b = buffer.create(buffer.len(good))
			buffer.copy(b, 0, good)
			buffer.writeu8(b, at, value)
			return b
		end
		expect(Handshake.ReadWelcome(mutate(0, 3))).toBeNil()
		expect(Handshake.ReadWelcome(mutate(1, 0xE0))).toBeNil()
		expect(Handshake.ReadWelcome(mutate(50, 2))).toBeNil() -- seq16 must be 1
		expect(Handshake.ReadWelcome(buffer.create(51))).toBeNil()
		expect(Handshake.ReadWelcome("x" :: any)).toBeNil()
		-- Mode 2 and header bit 2 are reserved.
		expect(Handshake.ReadWelcome(mutate(1, 2))).toBeNil()
		expect(Handshake.ReadWelcome(mutate(1, 1 + 4))).toBeNil()
		-- A signed profile needs room for its tag.
		local sealedShort = mutate(1, 1)
		local cut = buffer.create(53)
		buffer.copy(cut, 0, sealedShort, 0, 53)
		expect(Handshake.ReadWelcome(cut)).toBeNil()
	end)
end)

describe("Reject", function()
	it("is [03][reason][server version]", function()
		local b = Handshake.WriteReject(Const.RejectReason.Closing)
		expect(Fixtures.Hex(b)).toBe("0303" .. string.format("%02x", Version.Protocol))
		local reason, version = Handshake.ReadReject(b)
		expect(reason).toBe(3)
		expect(version).toBe(Version.Protocol)
	end)

	it("refuses retired or unknown reasons and wrong shapes", function()
		expect((Handshake.ReadReject(Fixtures.Bytes({ 3, 2, 1 })))).toBeNil()
		expect((Handshake.ReadReject(Fixtures.Bytes({ 3, 9, 1 })))).toBeNil()
		local reason = Handshake.ReadReject(Fixtures.Bytes({ 3, 4, 1 }))
		expect(reason).toBe(4)
		expect((Handshake.ReadReject(Fixtures.Bytes({ 2, 1, 1 })))).toBeNil()
		expect((Handshake.ReadReject(Fixtures.Bytes({ 3, 1 })))).toBeNil()
		expect((Handshake.ReadReject(nil :: any))).toBeNil()
	end)
end)

describe("manifest entry bytes", function()
	it("are 16-18 B and parse back", function()
		local b = buffer.create(32)
		local c = Registry.EncodeEntry(b, 3, ENTRY)
		expect(c - 3).toBe(17)
		expect(Fixtures.Hex(b, 3, 17)).toBe(ENTRY_HEX)
		local entry, after = Registry.ReadEntry(b, 3, c)
		expect(after).toBe(c)
		expect(entry.C2SColdBase).toBe(128)
		local small =
			{ NameTag = 1, Tag0 = 2, Tag1 = 3, C2SHotBase = 0, C2SColdBase = 0, S2CHotBase = 0, S2CColdBase = 0 }
		expect(Registry.EntrySize(small)).toBe(16)
		local big = table.clone(small)
		big.C2SColdBase, big.S2CColdBase = 16383, 200
		expect(Registry.EntrySize(big)).toBe(18)
	end)

	it("refuses impossible bases and truncation", function()
		local function encoded(entry)
			local b = buffer.create(Registry.EntrySize(entry))
			Registry.EncodeEntry(b, 0, entry)
			return b
		end
		local bad = table.clone(ENTRY)
		bad.C2SColdBase = 127
		local b = encoded(bad)
		expect((Registry.ReadEntry(b, 0, buffer.len(b)))).toBeNil()
		bad = table.clone(ENTRY)
		bad.S2CHotBase = 128
		b = encoded(bad)
		expect((Registry.ReadEntry(b, 0, buffer.len(b)))).toBeNil()
		b = encoded(ENTRY)
		for cut = 0, buffer.len(b) - 1 do
			expect((Registry.ReadEntry(b, 0, cut))).toBeNil()
		end
	end)
end)
