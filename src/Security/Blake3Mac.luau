--!native
--!optimize 2
--!strict
-- The frame MAC hashes the frame with a zero tag, then hashes that digest with a
-- derived key, lane and sequence. Backlog and grace key retries reuse the buffer, so
-- Verify restores the received tag.

local Const = require(script.Parent.Parent.Core.Const)
local KeySchedule = require(script.Parent.KeySchedule)

local Blake3Mac = {}

local TWO32 = 4294967296
local KDF_ROUNDS = 20
local LABEL = KeySchedule.Label(Const.Kdf.Blake3)

local readu32, writeu32 = buffer.readu32, buffer.writeu32
local bxor, bor = bit32.bxor, bit32.bor

function Blake3Mac.Key(kernels: any, key: buffer, m: buffer): ()
	kernels.ChaCha.HChaCha(key, 0, LABEL, 0, m, 0, KDF_ROUNDS)
end

function Blake3Mac.Digest(hash: (buffer) -> buffer, m: buffer, laneId: number, fullSeq: number, f: buffer): buffer
	local inner = hash(f)
	writeu32(m, 32, fullSeq % TWO32)
	writeu32(m, 36, fullSeq // TWO32)
	buffer.writeu8(m, 40, laneId)
	buffer.copy(m, 41, inner, 0, 32)
	return hash(m)
end
local digest = Blake3Mac.Digest

function Blake3Mac.Seal(
	hash: (buffer) -> buffer,
	m: buffer,
	laneId: number,
	fullSeq: number,
	f: buffer,
	tagOff: number,
	tagBytes: number
): ()
	local d = digest(hash, m, laneId, fullSeq, f)
	writeu32(f, tagOff, readu32(d, 0))
	if tagBytes == 8 then
		writeu32(f, tagOff + 4, readu32(d, 4))
	end
end

function Blake3Mac.Verify(
	hash: (buffer) -> buffer,
	m: buffer,
	laneId: number,
	fullSeq: number,
	f: buffer,
	tagOff: number,
	tagBytes: number
): boolean
	local t0 = readu32(f, tagOff)
	writeu32(f, tagOff, 0)
	local t1 = 0
	if tagBytes == 8 then
		t1 = readu32(f, tagOff + 4)
		writeu32(f, tagOff + 4, 0)
	end
	local d = digest(hash, m, laneId, fullSeq, f)
	writeu32(f, tagOff, t0)
	local diff = bxor(t0, readu32(d, 0))
	if tagBytes == 8 then
		writeu32(f, tagOff + 4, t1)
		diff = bor(diff, bxor(t1, readu32(d, 4)))
	end
	return diff == 0
end

return Blake3Mac
