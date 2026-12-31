--!strict
-- HELLO and WELCOME negotiate the profile. Reject noncanonical public keys before curve
-- operations and authenticate WELCOME before adopting its profile.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Version = require(script.Parent.Parent.Version)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)
local Registry = require(script.Parent.Parent.Schema.Registry)

export type WelcomeHeader = {
	Profile: Shapes.Profile,
	ServerPub: buffer,
	ServerNonce: buffer,
	Frame: buffer, -- whole WELCOME with the body sealed at seq16 1 on lane H
}

export type WelcomeBody = {
	ManifestCtr: number,
	Limits: Shapes.ResolvedLimits,
	Entries: { any },
}

local readu8 = buffer.readu8
local readu16 = buffer.readu16
local readu32 = buffer.readu32
local writeu8 = buffer.writeu8
local writeu16 = buffer.writeu16
local writeu32 = buffer.writeu32

local HELLO_LENGTH = Const.HelloLength
local KEY_OFFSET = 10
local KEY_BYTES = 32
local NONCE_OFFSET = 42
local CLIENT_NONCE_BYTES = 8
local SERVER_NONCE_BYTES = 16
local HEADER = Const.WelcomeHeaderLength
local SEQ_OFFSET = 50
local WELCOME_SEQ = 1 -- only frame on lane H under S2C_H
local BODY_OFFSET = 52
local LIMITS_LENGTH = Const.WelcomeLimitsLength
local MIN_ENTRY = 16
local REJECT_CRYPTO = Const.RejectReason.Crypto
local CAPS_KNOWN = Const.HelloCaps.Blake3
local MSG_HELLO = Const.Msg.Hello
local ZERO6, ZERO32 = string.rep("\0", 6), string.rep("\0", 32)

-- Share wire order and widths between reader and writer so the layouts cannot drift.
local LIMIT_LAYOUT: { { any } } = {
	{ "RelFps", 2 },
	{ "RelFpsBurst", 2 },
	{ "RelBps", 4 },
	{ "RelBpsBurst", 4 },
	{ "UnrelFps", 2 },
	{ "UnrelFpsBurst", 2 },
	{ "UnrelBps", 4 },
	{ "UnrelBpsBurst", 4 },
	{ "MaxRelFrame", 4 },
	{ "MaxUnrel", 2 },
	{ "EventsPerFrame", 2 },
	{ "EventsPerSecond", 2 },
	{ "EventsBurst", 2 },
	{ "HeapPerSecond", 4 },
	{ "HeapBurst", 4 },
	{ "RpcInFlightTotal", 1 },
	{ "FlushHz", 1 },
}

local Handshake = {}

local function copyRange(b: buffer, off: number, len: number): buffer
	local out = buffer.create(len)
	buffer.copy(out, 0, b, off, len)
	return out
end

local function writeVarUInt(b: buffer, c: number, n: number): number
	while n >= 0x80 do
		writeu8(b, c, bit32.bor(bit32.band(n, 0x7F), 0x80))
		n = bit32.rshift(n, 7)
		c += 1
	end
	writeu8(b, c, n)
	return c + 1
end

local function varUIntSize(n: number): number
	local size = 1
	while n >= 0x80 do
		n = bit32.rshift(n, 7)
		size += 1
	end
	return size
end
--- Checking bytes here keeps Mode Off independent of the curve module. HELLO accepts
--- canonical u in [0, 2^255 - 19).
function Handshake.CanonicalKey(b: buffer, off: number): boolean
	if type(b) ~= "buffer" or type(off) ~= "number" or off < 0 or off + 32 > buffer.len(b) then
		return false
	end
	local top = readu8(b, off + 31)
	if top >= 0x80 then
		return false
	end
	if top ~= 0x7F then
		return true
	end
	for i = off + 1, off + 30 do
		if readu8(b, i) ~= 0xFF then
			return true
		end
	end
	-- With bit 255 clear, u reaches the modulus only if byte 31 is 0x7f, bytes 1
	-- through 30 are 0xff and byte 0 is at least 0xed.
	return readu8(b, off) < 0xED
end

--- Self-test flags occupy byte 2 and capabilities occupy byte 3. Bytes 4 through 9 stay
--- zero.
function Handshake.WriteHello(clientPub: buffer?, nonce8: buffer, flags: number?, caps: number?): buffer
	local b = buffer.create(HELLO_LENGTH)
	writeu8(b, 0, Const.Msg.Hello)
	writeu8(b, 1, Version.Protocol)
	writeu8(b, 2, flags or 0)
	writeu8(b, 3, caps or 0)
	if clientPub ~= nil then
		buffer.copy(b, KEY_OFFSET, clientPub, 0, KEY_BYTES)
	end
	buffer.copy(b, NONCE_OFFSET, nonce8, 0, CLIENT_NONCE_BYTES)
	return b
end

--- Checks capabilities and reserved bytes before the server spends time on key
--- exchange. Every mode requires a canonical X25519 key or all zeroes. Any version and
--- any self-test flags pass here.
function Handshake.HelloShape(b: buffer): boolean
	if buffer.len(b) ~= HELLO_LENGTH or readu8(b, 0) ~= MSG_HELLO then
		return false
	end
	if readu8(b, 3) > CAPS_KNOWN or buffer.readstring(b, 4, 6) ~= ZERO6 then
		return false
	end
	return buffer.readstring(b, KEY_OFFSET, KEY_BYTES) == ZERO32 or Handshake.CanonicalKey(b, KEY_OFFSET)
end

function Handshake.ProfileByte(profile: Shapes.Profile): number
	return Const.ProfileByte(profile)
end

--- Reject reserved bits, unknown modes and bit 7 without bit 5. Off frames are plain in
--- both directions, so even PlainS2C must be clear along with the other crypto flags.
function Handshake.ReadProfile(byte: number): Shapes.Profile?
	local bits = Const.ProfileBits
	if byte < 0 or byte > 0xFF or bit32.band(byte, bits.ReservedMask) ~= 0 then
		return nil
	end
	local mode = bit32.band(byte, bits.ModeMask)
	if mode > Const.Mode.Integrity then
		return nil
	end
	local tag8 = bit32.band(byte, bits.Tag8) ~= 0
	local salt = bit32.band(byte, bits.SaltIds) ~= 0
	local blake3 = bit32.band(byte, bits.Blake3) ~= 0
	local plainS2C = bit32.band(byte, bits.PlainS2C) ~= 0
	local all = bit32.band(byte, bits.Blake3All) ~= 0
	if mode == Const.Mode.Off and (tag8 or salt or blake3 or plainS2C) or all and not blake3 then
		return nil
	end
	return {
		Byte = byte,
		Mode = mode,
		TagBytes = if tag8 then 8 else 4,
		SaltIds = salt,
		Blake3 = if all then "All" else blake3,
		PlainS2C = plainS2C,
	}
end
function Handshake.WelcomeBody(manifestCtr: number, limits: Shapes.ResolvedLimits, entries: { any }): buffer
	local size = 2 + LIMITS_LENGTH + varUIntSize(#entries)
	for _, entry in entries do
		size += Registry.EntrySize(entry)
	end
	local b = buffer.create(size)
	writeu8(b, 1, manifestCtr)
	local c = 2
	local values = limits :: any
	for _, field in LIMIT_LAYOUT do
		local value = values[field[1]]
		local width = field[2]
		if width == 1 then
			writeu8(b, c, value)
		elseif width == 2 then
			writeu16(b, c, value)
		else
			writeu32(b, c, value)
		end
		c += width
	end
	c = writeVarUInt(b, c, #entries)
	for _, entry in entries do
		c = Registry.EncodeEntry(b, c, entry)
	end
	return b
end

--- Malformed rates must never reach client budget arithmetic, so validate the body even
--- when the server is trusted.
function Handshake.ReadWelcomeBody(body: buffer): WelcomeBody?
	local len = buffer.len(body)
	if len < 2 + LIMITS_LENGTH + 1 then
		return nil
	end
	if readu8(body, 0) ~= 0 then
		return nil
	end
	local limits = {}
	local c = 2
	for _, field in LIMIT_LAYOUT do
		local width = field[2]
		local value = if width == 1 then readu8(body, c) elseif width == 2 then readu16(body, c) else readu32(body, c)
		if value == 0 then
			return nil
		end
		limits[field[1]] = value
		c += width
	end
	-- Bound entry count by remaining bytes before growing the list.
	local count = 0
	local shift = 0
	local done = false
	for _ = 1, 3 do
		if c >= len then
			return nil
		end
		local byte = readu8(body, c)
		c += 1
		count += bit32.band(byte, 0x7F) * 2 ^ shift
		if byte < 0x80 then
			done = true
			break
		end
		shift += 7
	end
	if not done or count * MIN_ENTRY > len - c then
		return nil
	end
	local entries = table.create(count)
	for i = 1, count do
		local entry, nextC = Registry.ReadEntry(body, c, len)
		if entry == nil then
			return nil
		end
		entries[i] = entry
		c = nextC
	end
	if c ~= len then
		return nil
	end
	return {
		ManifestCtr = readu8(body, 1),
		Limits = (limits :: any) :: Shapes.ResolvedLimits,
		Entries = entries,
	}
end
function Handshake.WriteWelcome(
	kernels: any,
	profile: Shapes.Profile,
	serverPub: buffer,
	serverNonce: buffer,
	keyH: buffer?,
	body: buffer
): buffer
	local bodyLen = buffer.len(body)
	local sealed = profile.Mode ~= Const.Mode.Off
	local tagBytes = if sealed then profile.TagBytes else 0
	-- Allocate the header, sequence number 1, body and trailing tag together.
	local b = buffer.create(HEADER + bodyLen + tagBytes)
	writeu8(b, 0, Const.Msg.Welcome)
	writeu8(b, 1, Handshake.ProfileByte(profile))
	buffer.copy(b, 2, serverPub, 0, KEY_BYTES)
	buffer.copy(b, 34, serverNonce, 0, SERVER_NONCE_BYTES)
	writeu16(b, SEQ_OFFSET, WELCOME_SEQ)
	buffer.copy(b, BODY_OFFSET, body, 0, bodyLen)
	if sealed then
		assert(keyH ~= nil, "Signet: Handshake.WriteWelcome needs the S2C_H key outside Mode Off")
		local Frame = CryptoLink.Load().Frame
		Frame.SealRegion(kernels, keyH, Const.LaneId.H, WELCOME_SEQ, tagBytes, b, BODY_OFFSET, bodyLen)
	end
	return b
end

--- Read only the cleartext header until the body is authenticated.
function Handshake.ReadWelcome(b: buffer): WelcomeHeader?
	if typeof(b) ~= "buffer" then
		return nil
	end
	local len = buffer.len(b)
	if len < HEADER or readu8(b, 0) ~= Const.Msg.Welcome or readu16(b, SEQ_OFFSET) ~= 1 then
		return nil
	end
	local profile = Handshake.ReadProfile(readu8(b, 1))
	if profile == nil then
		return nil
	end
	local p = profile :: Shapes.Profile
	if p.Mode ~= Const.Mode.Off and len < HEADER + p.TagBytes then
		return nil
	end
	return {
		Profile = p,
		ServerPub = copyRange(b, 2, KEY_BYTES),
		ServerNonce = copyRange(b, 34, SERVER_NONCE_BYTES),
		Frame = b,
	}
end

--- Verification leaves header.Frame untouched so another MAC kernel can retry a
--- failure.
function Handshake.OpenWelcomeBody(kernels: any, header: WelcomeHeader, keyH: buffer?): buffer?
	local b = header.Frame
	local len = buffer.len(b)
	if header.Profile.Mode == Const.Mode.Off then
		return copyRange(b, BODY_OFFSET, len - BODY_OFFSET)
	end
	if keyH == nil then
		return nil
	end
	local tagBytes = header.Profile.TagBytes
	local bodyLen = len - BODY_OFFSET - tagBytes
	if bodyLen < 0 then
		return nil
	end
	local Frame = CryptoLink.Load().Frame
	if not Frame.OpenRegion(kernels, keyH, Const.LaneId.H, WELCOME_SEQ, tagBytes, b, BODY_OFFSET, bodyLen) then
		return nil
	end
	return copyRange(b, BODY_OFFSET, bodyLen)
end
function Handshake.WriteReject(reason: number): buffer
	local b = buffer.create(Const.RejectLength)
	writeu8(b, 0, Const.Msg.Reject)
	writeu8(b, 1, reason)
	writeu8(b, 2, Version.Protocol)
	return b
end

function Handshake.ReadReject(b: buffer): (number?, number?)
	if typeof(b) ~= "buffer" or buffer.len(b) ~= Const.RejectLength or readu8(b, 0) ~= Const.Msg.Reject then
		return nil, nil
	end
	local reason = readu8(b, 1)
	if reason ~= Const.RejectReason.Version and reason ~= Const.RejectReason.Closing and reason ~= REJECT_CRYPTO then
		return nil, nil
	end
	return reason, readu8(b, 2)
end

return Handshake
