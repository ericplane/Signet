--!native
--!optimize 2
--!strict
-- Mode Off frames need no crypto modules. Unsigned B and V frames keep their epoch
-- prefix even in Integrity sessions.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)

local Plain = {}

local OK = Const.Frame.Ok
local SHORT = Const.Frame.Short
local REPLAY = Const.Frame.Replay
local OLD = Const.Frame.Old
local DUPLICATE = Const.Frame.Duplicate

local MODE_OFF = Const.Mode.Off
local BLAKE3_MIN = Const.Wire.Blake3MinPayload
local ZERO_KEY_BYTES = 32
local ZERO_IDS_BYTES = 16

local readu8, writeu8 = buffer.readu8, buffer.writeu8
local readu16, writeu16 = buffer.readu16, buffer.writeu16

local function unloaded(name: string): never
	error(`Signet: Frame.{name} needs the crypto modules, which this runtime has not loaded (Mode Off)`, 3)
end

function Plain.NewTx(key: buffer, laneId: number): Shapes.TxState
	return { Key = key, LaneId = laneId, Seq = 0 }
end

function Plain.NewRx(key: buffer, laneId: number, window: number, ordered: boolean?): Shapes.RxState
	if window < 1 or window // 1 ~= window then
		error(`Signet: Frame.NewRx window must be a positive integer, got {window}`, 2)
	end
	-- Ordered lanes R and B need only Last to detect replays. Only U and V keep the
	-- 64-slot ring.
	local ring = if ordered then {} else table.create(window, 0)
	return { Key = key, LaneId = laneId, Last = 0, Highest = 0, Ring = ring, Window = window }
end

--- Only the sequence number distinguishes unsigned datagrams across sessions.
--- Restarting at 1 lets a late datagram make new ones look stale until they catch up.
--- Continue the sequence with a gap wider than the range still in flight.
function Plain.GoOn(tx: Shapes.TxState, old: Shapes.TxState?, gap: number): ()
	if old ~= nil then
		tx.Seq = old.Seq + gap
	end
end

function Plain.Overhead(profile: Shapes.FrameProfile, dgram: boolean, prefix: number): number
	if profile.Mode == MODE_OFF then
		return prefix + (if dgram then 2 else 0)
	end
	return prefix + (if dgram then 2 else 1) + profile.TagBytes
end

function Plain.Reconstruct(ref: number, low: number, span: number?): number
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
local reconstruct = Plain.Reconstruct

function Plain.UsesBlake3(profile: Shapes.FrameProfile, prefix: number, len: number): boolean
	local blake3 = profile.Blake3
	return blake3 == "All" or blake3 == true and (prefix == 1 or len >= BLAKE3_MIN)
end

function Plain.Decoy(_kernels: any, _key: buffer): buffer
	return unloaded("Decoy")
end

function Plain.Hide(_state: any, _decoy: buffer): ()
	unloaded("Hide")
end

function Plain.SealRegion(
	_kernels: any,
	_key: buffer,
	_laneId: number,
	_fullSeq: number,
	_tagBytes: number,
	_f: buffer,
	_off: number,
	_len: number
): ()
	unloaded("SealRegion")
end

function Plain.OpenRegion(
	_kernels: any,
	_key: buffer,
	_laneId: number,
	_fullSeq: number,
	_tagBytes: number,
	_f: buffer,
	_off: number,
	_len: number
): boolean
	return unloaded("OpenRegion")
end

function Plain.Seal(
	_kernels: any,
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
	if profile.Mode ~= MODE_OFF then
		return unloaded("Seal")
	end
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

function Plain.Check(
	rx: Shapes.RxState,
	profile: Shapes.FrameProfile,
	dgram: boolean,
	prefix: number,
	f: buffer,
	skipped: number?
): (number, number)
	local n = buffer.len(f)
	local hdr: number
	if profile.Mode == MODE_OFF then
		if not dgram then
			return if n < prefix then SHORT else OK, 0
		end
		hdr = prefix
		if n < prefix + 2 then
			return SHORT, 0
		end
	else
		hdr = prefix
		if n < prefix + (if dgram then 2 else 1) + profile.TagBytes then
			return SHORT, 0
		end
	end
	if dgram then
		local highest, low = rx.Highest, readu16(f, hdr)
		local anew = highest == 0 and profile.Mode == MODE_OFF -- first number after GoOn
		local seq = if anew then low else reconstruct(highest, low)
		if seq < 1 or seq <= rx.Highest - rx.Window then
			return OLD, seq
		end
		if rx.Ring[seq % rx.Window + 1] == seq then
			return DUPLICATE, seq
		end
		return OK, seq
	end
	local last = rx.Last
	local seq = reconstruct(if skipped then last + skipped else last, readu8(f, hdr), 256)
	if seq <= last then
		return REPLAY, seq
	end
	return OK, seq
end

--- Mode Off has no tag to check. Signed modes load Security/Frame before this can be
--- called.
function Plain.Next(): boolean
	return false
end

function Plain.Open(
	_kernels: any,
	rx: Shapes.RxState,
	profile: Shapes.FrameProfile,
	dgram: boolean,
	prefix: number,
	f: buffer,
	fullSeq: number
): (number, number, number)
	if profile.Mode ~= MODE_OFF then
		unloaded("Open")
	end
	local n = buffer.len(f)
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

function Plain.DecoyOpens(
	_kernels: any,
	_rx: Shapes.RxState,
	profile: Shapes.FrameProfile,
	_dgram: boolean,
	_prefix: number,
	_f: buffer,
	_fullSeq: number
): boolean
	if profile.Mode == MODE_OFF then
		return false
	end
	return unloaded("DecoyOpens")
end

-- Off sessions neither sign frames nor salt IDs, so they can share the same zero keys.
local ZERO_KEY = buffer.create(ZERO_KEY_BYTES)
local ZERO_IDS = buffer.create(ZERO_IDS_BYTES)
local SESSION_KEYS: Shapes.SessionKeys = table.freeze(setmetatable({
	C2S_R = ZERO_KEY,
	C2S_U = ZERO_KEY,
	S2C_R = ZERO_KEY,
	S2C_U = ZERO_KEY,
	S2C_H = ZERO_KEY,
	IdsC2S = ZERO_IDS,
	IdsS2C = ZERO_IDS,
}, {
	__newindex = function(_, key: any, value: any)
		if key ~= "Master" or value ~= nil then
			error(`Signet: Mode Off's shared zero keys are read-only (writing {tostring(key)})`, 2)
		end
	end,
}) :: any)
local GROUP_KEYS: Shapes.GroupKeys =
	table.freeze({ Epoch = 1, G = ZERO_KEY, B = ZERO_KEY, V = ZERO_KEY, Perm = ZERO_IDS }) :: any

function Plain.SessionKeys(): Shapes.SessionKeys
	return SESSION_KEYS
end

--- REKEY still carries 32 bytes for G. Off peers ignore them.
function Plain.GroupKeys(epoch: number, g32: buffer?): Shapes.GroupKeys
	if g32 ~= nil and buffer.len(g32) ~= ZERO_KEY_BYTES then
		error(`Signet: Plain.GroupKeys: G must be {ZERO_KEY_BYTES} bytes, got {buffer.len(g32)}`, 2)
	end
	if epoch == 1 then
		return GROUP_KEYS
	elseif epoch < 1 or epoch > 255 or epoch // 1 ~= epoch then
		error(`Signet: Plain.GroupKeys epoch must be 1..255, got {epoch}`, 2)
	end
	return table.freeze({ Epoch = epoch, G = ZERO_KEY, B = ZERO_KEY, V = ZERO_KEY, Perm = ZERO_IDS }) :: any
end

return Plain
