--!optimize 2
--!strict
-- Frame authenticates traffic and tracks replay windows. Check only reads the window.
-- Open updates it after verification.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Poly1305 = require(script.Parent.Poly1305)
local Blake3Mac = require(script.Parent.Blake3Mac)
local KeySchedule = require(script.Parent.KeySchedule)

local Frame = {}

local OK = Const.Frame.Ok
local SHORT = Const.Frame.Short
local REPLAY = Const.Frame.Replay
local OLD = Const.Frame.Old
local DUPLICATE = Const.Frame.Duplicate
local MAC = Const.Frame.Mac

local MODE_OFF = Const.Mode.Off
local ROUNDS = Const.ChaChaRounds
local USE_OTK8 = ROUNDS == 8
local NONCE_WORD2 = Const.NonceWord2
local BLAKE3_MIN = Const.Wire.Blake3MinPayload
local DECOY_LABEL = KeySchedule.Label(Const.Kdf.Decoy)
local KDF_ROUNDS = 20
local TWO32 = 4294967296
local FRAMES4, KEY4 = 3, 20 -- frames per block and bytes per frame for 4-byte tags
local FRAMES8, KEY8 = 2, 32 -- frames per block and bytes per frame for 8-byte tags

local readu8, writeu8 = buffer.readu8, buffer.writeu8
local readu16, writeu16 = buffer.readu16, buffer.writeu16
local readu32, writeu32 = buffer.readu32, buffer.writeu32
local bxor, bor = bit32.bxor, bit32.bor

-- Sealing never yields, so the VM can share a block for regions such as Welcome that
-- have no state. Poly1305 reads the full pad even when the last frame needs only 20
-- bytes.
local otk = buffer.create(72)

local DEFAULT_POLY = Poly1305.Bor -- fallback for tests and tools without a MAC selection

-- Weak keys release per-state Blake3 scratch when the state is dropped.
local blake3Scratch: { [any]: buffer } = setmetatable({}, { __mode = "k" }) :: any
-- Keep hidden send keys and cached decoy receive states outside the public state.
local hidden: { [any]: buffer } = setmetatable({}, { __mode = "k" }) :: any
local hasHidden = false
local decoys: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
-- Each state caches its last 64-byte block followed by the block number as an f64. Hide
-- discards the block with the key that produced it.
local blocks: { [any]: buffer } = setmetatable({}, { __mode = "k" }) :: any

local function scratchOf(kernels: any, state: any): buffer
	local m = blake3Scratch[state]
	if m == nil then
		m = buffer.create(73)
		Blake3Mac.Key(kernels, (if hasHidden then hidden[state] else nil) or state.Key, m)
		blake3Scratch[state] = m
	end
	return m
end

function Frame.NewTx(key: buffer, laneId: number): Shapes.TxState
	return { Key = key, LaneId = laneId, Seq = 0 }
end

function Frame.NewRx(key: buffer, laneId: number, window: number, ordered: boolean?): Shapes.RxState
	if window < 1 or window // 1 ~= window then
		error(`Signet: Frame.NewRx window must be a positive integer, got {window}`, 2)
	end
	-- Ordered R and B lanes need only Last to detect replays. Only U and V need the
	-- 64-slot ring.
	local ring = if ordered then {} else table.create(window, 0)
	return { Key = key, LaneId = laneId, Last = 0, Highest = 0, Ring = ring, Window = window }
end

--- Counts framing bytes. Signed reliable frames carry seq8 and datagrams carry seq16.
--- Unsigned reliable frames omit the sequence. In Integrity mode even unsigned B and V
--- frames carry an epoch.
function Frame.Overhead(profile: Shapes.FrameProfile, dgram: boolean, prefix: number): number
	if profile.Mode == MODE_OFF then
		return prefix + (if dgram then 2 else 0)
	end
	return prefix + (if dgram then 2 else 1) + profile.TagBytes
end

--- Reconstructs the full sequence nearest ref from the low bits, as in QUIC. The range
--- is (ref - span / 2, ref + span / 2] and span defaults to 2^16.
function Frame.Reconstruct(ref: number, low: number, span: number?): number
	local m = span or 65536
	local half = m // 2
	local candidate = ref - (ref % m) + low
	if candidate <= ref - half then
		candidate += m
	elseif candidate > ref + half then
		candidate -= m
	end
	return candidate
end

function Frame.UsesBlake3(profile: Shapes.FrameProfile, prefix: number, len: number): boolean
	local blake3 = profile.Blake3
	return blake3 == "All" or blake3 == true and (prefix == 1 or len >= BLAKE3_MIN)
end

function Frame.Decoy(kernels: any, key: buffer): buffer
	local out = buffer.create(32)
	kernels.ChaCha.HChaCha(key, 0, DECOY_LABEL, 0, out, 0, KDF_ROUNDS)
	return out
end

--- Keeps the original key even if Hide runs repeatedly.
function Frame.Hide(state: any, decoy: buffer): ()
	if hidden[state] == nil then
		hidden[state] = state.Key
		hasHidden = true
	end
	state.Key = decoy
	blocks[state] = nil
end

-- Scratch space and the cached block hold only one-time keys. Keep long-term keys out
-- of both.
local function tagWords(
	kernels: any,
	key: buffer,
	laneId: number,
	fullSeq: number,
	tag8: boolean,
	f: buffer,
	off: number,
	len: number,
	state: any
): (number, number)
	local frames = if tag8 then FRAMES8 else FRAMES4
	-- Each key uses one tag size so frames never share key bytes. With 4-byte tags, seq
	-- uses 20 bytes at offset 20 * (seq % 3) in block seq // 3. That covers Poly1305's
	-- r and the one pad word that reaches the tag. With 8-byte tags, use half seq % 2
	-- of block seq // 2.
	local q = fullSeq // frames
	local block = otk
	if state ~= nil then
		local kept = blocks[state]
		if kept == nil then
			kept = buffer.create(72)
			buffer.writef64(kept, 64, -1)
			blocks[state] = kept
		end
		block = kept
	end
	if state == nil or buffer.readf64(block, 64) ~= q then
		local n0 = q
		local n1 = laneId
		if q >= TWO32 then
			local hi = math.floor(q * (2 ^ -32))
			n0 = q - hi * TWO32
			n1 = laneId + hi * 256
		end
		local chacha = kernels.ChaCha
		local otk8: ((buffer, number, number, number, buffer) -> ())? = if USE_OTK8 then chacha.Otk8 else nil
		if otk8 ~= nil then
			otk8(key, n0, n1, NONCE_WORD2, block)
		else
			chacha.Xor(key, 0, 0, n0, n1, NONCE_WORD2, nil, 0, block, 0, 64, ROUNDS)
		end
		if state ~= nil then
			buffer.writef64(block, 64, q)
		end
	end
	local poly: any = kernels.Poly1305 or DEFAULT_POLY
	local otkOff = (fullSeq - q * frames) * (if tag8 then KEY8 else KEY4)
	local tagFrame: ((buffer, number, buffer, number, number, boolean) -> (number, number))? = poly.TagFrame
	if tagFrame ~= nil then
		return tagFrame(block, otkOff, f, off, len, tag8)
	end
	local w0, w1 = poly.Tag(block, otkOff, nil, 0, 0, f, off, len, true)
	return w0, w1
end

function Frame.SealRegion(
	kernels: any,
	key: buffer,
	laneId: number,
	fullSeq: number,
	tagBytes: number,
	f: buffer,
	off: number,
	len: number,
	state: any?
): ()
	local tag8 = tagBytes == 8
	local w0, w1 = tagWords(kernels, key, laneId, fullSeq, tag8, f, off, len, state)
	writeu32(f, off + len, w0)
	if tag8 then
		writeu32(f, off + len + 4, w1)
	end
end

function Frame.OpenRegion(
	kernels: any,
	key: buffer,
	laneId: number,
	fullSeq: number,
	tagBytes: number,
	f: buffer,
	off: number,
	len: number,
	state: any?
): boolean
	if len < 0 or off < 0 or off + len + tagBytes > buffer.len(f) then
		return false
	end
	local tag8 = tagBytes == 8
	local w0, w1 = tagWords(kernels, key, laneId, fullSeq, tag8, f, off, len, state)
	local diff = bxor(w0, readu32(f, off + len))
	if tag8 then
		diff = bor(diff, bxor(w1, readu32(f, off + len + 4)))
	end
	return diff == 0
end

@native
function Frame.Seal(
	kernels: any,
	tx: Shapes.TxState,
	profile: Shapes.FrameProfile,
	dgram: boolean,
	prefix: number,
	epoch: number,
	src: buffer,
	srcOff: number,
	len: number,
	spare: buffer?
): buffer
	if profile.Mode == MODE_OFF then
		local at = prefix + (if dgram then 2 else 0)
		local f = if spare and buffer.len(spare) == at + len then spare else buffer.create(at + len)
		if prefix == 1 then
			writeu8(f, 0, epoch)
		end
		if dgram then
			local seq = tx.Seq + 1
			tx.Seq = seq
			writeu16(f, prefix, seq % 65536)
		end
		buffer.copy(f, at, src, srcOff, len)
		return f
	end
	local seq = tx.Seq + 1
	tx.Seq = seq
	local tagBytes = profile.TagBytes
	local off = prefix + (if dgram then 2 else 1)
	local size = off + len + tagBytes
	local f = if spare and buffer.len(spare) == size then spare else buffer.create(size)
	if prefix == 1 then
		writeu8(f, 0, epoch)
	end
	if dgram then
		writeu16(f, prefix, seq - math.floor(seq * (2 ^ -16)) * 65536)
	else
		writeu8(f, prefix, seq - math.floor(seq * (2 ^ -8)) * 256)
	end
	buffer.copy(f, off, src, srcOff, len)
	if profile.Blake3 and (prefix == 1 or len >= BLAKE3_MIN or profile.Blake3 == "All") then
		local hash = kernels.Blake3
		if hash == nil then
			error("Signet: Frame.Seal: the profile uses Blake3 but the kernels carry no Blake3 hash", 2)
		end
		if f == spare then
			-- The hash covers the frame with its tag set to zero.
			buffer.fill(f, off + len, 0, tagBytes)
		end
		Blake3Mac.Seal(hash, scratchOf(kernels, tx), tx.LaneId, seq, f, off + len, tagBytes)
	else
		-- B and V tags cover the epoch byte, including the format flag in bit 7.
		local from = if prefix == 1 then 0 else off
		local regLen = off + len - from
		local tag8 = tagBytes == 8
		local frames = if tag8 then FRAMES8 else FRAMES4
		local q = seq // frames
		local block = blocks[tx]
		if block == nil then
			block = buffer.create(72)
			buffer.writef64(block, 64, -1)
			blocks[tx] = block
		end
		if buffer.readf64(block, 64) ~= q then
			local key = if hasHidden then (hidden[tx] or tx.Key) else tx.Key
			local n0 = q
			local n1 = tx.LaneId
			if q >= TWO32 then
				local hi = math.floor(q * (2 ^ -32))
				n0 = q - hi * TWO32
				n1 += hi * 256
			end
			local chacha = kernels.ChaCha
			local otk8: ((buffer, number, number, number, buffer) -> ())? = if USE_OTK8 then chacha.Otk8 else nil
			if otk8 ~= nil then
				otk8(key, n0, n1, NONCE_WORD2, block)
			else
				chacha.Xor(key, 0, 0, n0, n1, NONCE_WORD2, nil, 0, block, 0, 64, ROUNDS)
			end
			buffer.writef64(block, 64, q)
		end
		local poly: any = kernels.Poly1305 or DEFAULT_POLY
		local otkOff = (seq - q * frames) * (if tag8 then KEY8 else KEY4)
		local w0, w1
		local tagFrame: ((buffer, number, buffer, number, number, boolean) -> (number, number))? = poly.TagFrame
		if tagFrame ~= nil then
			w0, w1 = tagFrame(block, otkOff, f, from, regLen, tag8)
		else
			w0, w1 = poly.Tag(block, otkOff, nil, 0, 0, f, from, regLen, true)
		end
		writeu32(f, off + len, w0)
		if tag8 then
			writeu32(f, off + len + 4, w1)
		end
	end
	return f
end

--- Checks length and replay bounds before the MAC without changing state. On reliable
--- lanes, skipped counts unchecked drops under this key so seq8 unwraps around Last +
--- skipped.
@native
function Frame.Check(
	rx: Shapes.RxState,
	profile: Shapes.FrameProfile,
	dgram: boolean,
	prefix: number,
	f: buffer,
	skipped: number?
): (number, number)
	local n = buffer.len(f)
	if profile.Mode == MODE_OFF then
		if not dgram then
			return if n < prefix then SHORT else OK, 0
		end
		if n < prefix + 2 then
			return SHORT, 0
		end
	elseif n < prefix + (if dgram then 2 else 1) + profile.TagBytes then
		return SHORT, 0
	end
	if dgram then
		local highest = rx.Highest
		local d = (readu16(f, prefix) - highest) % 65536
		-- As in Plain.Check, accept the first unsigned sequence without a prior window.
		if d > 32768 and (highest ~= 0 or profile.Mode ~= MODE_OFF) then
			d -= 65536
		end
		local seq = highest + d
		local window = rx.Window
		if seq < 1 or seq <= highest - window then
			return OLD, seq
		end
		if rx.Ring[seq % window + 1] == seq then
			return DUPLICATE, seq
		end
		return OK, seq
	end
	local last = rx.Last
	local ref = if skipped then last + skipped else last
	local d = (readu8(f, prefix) - ref) % 256
	if d > 128 then
		d -= 256
	end
	local seq = ref + d
	if seq <= last then
		return REPLAY, seq
	end
	return OK, seq
end

--- Combines Check and Open for the next reliable sequence after Last. False leaves the
--- sequence unchanged.
@native
function Frame.Next(kernels: any, rx: Shapes.RxState, tagBytes: number, f: buffer, n: number, blake3: boolean): boolean
	local seq = rx.Last + 1
	if readu8(f, 0) ~= seq % 256 then
		return false
	end
	local tagAt = n - tagBytes
	if blake3 then
		local hash = kernels.Blake3
		if hash == nil or not Blake3Mac.Verify(hash, scratchOf(kernels, rx), rx.LaneId, seq, f, tagAt, tagBytes) then
			return false
		end
		rx.Last = seq
		return true
	end
	local tag8 = tagBytes == 8
	local frames = if tag8 then FRAMES8 else FRAMES4
	local block, q = blocks[rx], seq // frames
	if block == nil then
		block = buffer.create(72)
		buffer.writef64(block, 64, -1)
		blocks[rx] = block
	end
	if buffer.readf64(block, 64) ~= q then
		local otk8: ((buffer, number, number, number, buffer) -> ())? = if USE_OTK8 then kernels.ChaCha.Otk8 else nil
		if otk8 == nil or q >= TWO32 then
			return false
		end
		otk8(rx.Key, q, rx.LaneId, NONCE_WORD2, block)
		buffer.writef64(block, 64, q)
	end
	local poly = kernels.Poly1305 or DEFAULT_POLY
	local tagFrame: ((buffer, number, buffer, number, number, boolean) -> (number, number))? = poly.TagFrame
	if tagFrame == nil then
		return false
	end
	local w0, w1 = tagFrame(block, (seq - q * frames) * (if tag8 then KEY8 else KEY4), f, 1, tagAt - 1, tag8)
	local diff = bxor(w0, readu32(f, tagAt))
	if tag8 then
		diff = bor(diff, bxor(w1, readu32(f, tagAt + 4)))
	end
	if diff ~= 0 then
		return false
	end
	rx.Last = seq
	return true
end

--- Updates replay state only after verifying the frame at the full sequence returned by
--- Check.
@native
function Frame.Open(
	kernels: any,
	rx: Shapes.RxState,
	profile: Shapes.FrameProfile,
	dgram: boolean,
	prefix: number,
	f: buffer,
	fullSeq: number
): (number, number, number)
	local n = buffer.len(f)
	if profile.Mode == MODE_OFF then
		local at = prefix + (if dgram then 2 else 0)
		if n < at then
			return SHORT, 0, 0
		end
		if dgram then
			rx.Ring[fullSeq % rx.Window + 1] = fullSeq
			if fullSeq > rx.Highest then
				rx.Highest = fullSeq
			end
		end
		return OK, at, n - at
	end
	local tagBytes = profile.TagBytes
	local off = prefix + (if dgram then 2 else 1)
	local len = n - off - tagBytes
	if len < 0 then
		return SHORT, 0, 0
	end
	if profile.Blake3 and (prefix == 1 or len >= BLAKE3_MIN or profile.Blake3 == "All") then
		local hash = kernels.Blake3
		if
			hash == nil
			or not Blake3Mac.Verify(hash, scratchOf(kernels, rx), rx.LaneId, fullSeq, f, off + len, tagBytes)
		then
			return MAC, 0, 0
		end
	else
		local from = if prefix == 1 then 0 else off
		local regLen = off + len - from
		local tag8 = tagBytes == 8
		local frames = if tag8 then FRAMES8 else FRAMES4
		local q = fullSeq // frames
		local block = blocks[rx]
		if block == nil then
			block = buffer.create(72)
			buffer.writef64(block, 64, -1)
			blocks[rx] = block
		end
		if buffer.readf64(block, 64) ~= q then
			local n0 = q
			local n1 = rx.LaneId
			if q >= TWO32 then
				local hi = math.floor(q * (2 ^ -32))
				n0 = q - hi * TWO32
				n1 += hi * 256
			end
			local chacha = kernels.ChaCha
			local otk8: ((buffer, number, number, number, buffer) -> ())? = if USE_OTK8 then chacha.Otk8 else nil
			if otk8 ~= nil then
				otk8(rx.Key, n0, n1, NONCE_WORD2, block)
			else
				chacha.Xor(rx.Key, 0, 0, n0, n1, NONCE_WORD2, nil, 0, block, 0, 64, ROUNDS)
			end
			buffer.writef64(block, 64, q)
		end
		local poly: any = kernels.Poly1305 or DEFAULT_POLY
		local otkOff = (fullSeq - q * frames) * (if tag8 then KEY8 else KEY4)
		local w0, w1
		local tagFrame: ((buffer, number, buffer, number, number, boolean) -> (number, number))? = poly.TagFrame
		if tagFrame ~= nil then
			w0, w1 = tagFrame(block, otkOff, f, from, regLen, tag8)
		else
			w0, w1 = poly.Tag(block, otkOff, nil, 0, 0, f, from, regLen, true)
		end
		local diff = bxor(w0, readu32(f, off + len))
		if tag8 then
			diff = bor(diff, bxor(w1, readu32(f, off + len + 4)))
		end
		if diff ~= 0 then
			return MAC, 0, 0
		end
	end
	if dgram then
		rx.Ring[fullSeq % rx.Window + 1] = fullSeq
		if fullSeq > rx.Highest then
			rx.Highest = fullSeq
		end
	else
		rx.Last = fullSeq
	end
	return OK, off, len
end

--- Checks the decoy key without committing replay state.
function Frame.DecoyOpens(
	kernels: any,
	rx: Shapes.RxState,
	profile: Shapes.FrameProfile,
	dgram: boolean,
	prefix: number,
	f: buffer,
	fullSeq: number
): boolean
	local off = prefix + (if dgram then 2 else 1)
	local tagBytes = profile.TagBytes
	local len = buffer.len(f) - off - tagBytes
	if profile.Mode == MODE_OFF or len < 0 then
		return false
	end
	local shadow = decoys[rx]
	if shadow == nil then
		shadow = { Key = Frame.Decoy(kernels, (if hasHidden then hidden[rx] else nil) or rx.Key), LaneId = rx.LaneId }
		decoys[rx] = shadow
	end
	if profile.Blake3 and (prefix == 1 or len >= BLAKE3_MIN or profile.Blake3 == "All") then
		local hash = kernels.Blake3
		return hash ~= nil
			and Blake3Mac.Verify(hash, scratchOf(kernels, shadow), shadow.LaneId, fullSeq, f, off + len, tagBytes)
	end
	local from = if prefix == 1 then 0 else off
	return Frame.OpenRegion(kernels, shadow.Key, shadow.LaneId, fullSeq, tagBytes, f, from, off + len - from, shadow)
end

return Frame
