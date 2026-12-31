--!optimize 2
--!strict
-- Writes control records [0][type][body], event and call headers, and broadcast length
-- and ref prefixes.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Registry = require(script.Parent.Parent.Schema.Registry)
local Frag = require(script.Parent.Frag)

type Stream = Shapes.Stream

local readu8 = buffer.readu8
local writeu8 = buffer.writeu8
local writeu16 = buffer.writeu16
local writeu32 = buffer.writeu32

local CTRL = Const.Ctrl

local Writers = {}

@native
local function varUIntSize(n: number): number
	if n < 0x80 then
		return 1
	elseif n < 0x4000 then
		return 2
	elseif n < 0x200000 then
		return 3
	end
	return 4
end

@native
local function writeVarUInt(b: buffer, c: number, n: number): number
	while n >= 0x80 do
		writeu8(b, c, bit32.bor(bit32.band(n, 0x7F), 0x80))
		n = bit32.rshift(n, 7)
		c += 1
	end
	writeu8(b, c, n)
	return c + 1
end

@native
local function reserve(s: Stream, need: number): buffer
	if need > s.Cap then
		local cap = math.max(s.Cap, 16)
		while cap < need do
			cap *= 2
		end
		local grown = buffer.create(cap)
		buffer.copy(grown, 0, s.Buf, 0, s.N)
		s.Buf = grown
		s.Cap = cap
	end
	return s.Buf
end

-- Control records carry no generic charge until an RPC reply adds its encoded body's
-- charge.
@native
local function commit(s: Stream, n: number)
	local k = s.Count + 1
	s.N = n
	s.Count = k
	s.Ends[k] = n
	s.RefEnds[k] = s.RefCommitted
	s.Prio[k] = Const.Prio.High
	s.Born[k] = 0
	s.Member[k] = nil
	s.Gen[k] = 0
end

@native
local function control(s: Stream, ctrlType: number, bodyLen: number): (buffer, number)
	s.RefN = s.RefCommitted
	local c = s.N
	local b = reserve(s, c + 2 + bodyLen)
	writeu8(b, c, 0)
	writeu8(b, c + 1, ctrlType)
	return b, c + 2
end
function Writers.WriteConfirm(s: Stream, nonce8: buffer, flags: number): ()
	local b, c = control(s, CTRL.Confirm, Const.ConfirmNonceBytes + 1)
	buffer.copy(b, c, nonce8, 0, Const.ConfirmNonceBytes)
	writeu8(b, c + Const.ConfirmNonceBytes, flags)
	commit(s, c + Const.ConfirmNonceBytes + 1)
end

function Writers.WriteRekey(s: Stream, epoch: number, key32: buffer, bStart: number, vStart: number): ()
	local b, c = control(s, CTRL.Rekey, Const.RekeyBodyLength)
	writeu8(b, c, epoch)
	buffer.copy(b, c + 1, key32, 0, 32)
	writeu32(b, c + 33, bStart)
	writeu32(b, c + 37, vStart)
	commit(s, c + Const.RekeyBodyLength)
end

--- An Ok reply uses [corr][lenRefs][refCount?][ret]. The pending call supplies the
--- codec. If the call has expired, lenRefs lets the receiver skip the reply.
@native
function Writers.WriteRpcRes(s: Stream, corr: number, body: buffer?, len: number, refs: { any }?, refN: number): ()
	local hasRefs = if refN > 0 then 1 else 0
	local lenRefs = len * 2 + hasRefs
	local b, c = control(s, CTRL.RpcRes, varUIntSize(corr) + varUIntSize(lenRefs) + hasRefs + len)
	c = writeVarUInt(b, c, corr)
	c = writeVarUInt(b, c, lenRefs)
	if hasRefs == 1 then
		writeu8(b, c, refN)
		c += 1
	end
	if len > 0 and body ~= nil then
		buffer.copy(b, c, body, 0, len)
	end
	if refs ~= nil and refN > 0 then
		local n = s.RefCommitted
		for i = 1, refN do
			n += 1
			s.Refs[n] = refs[i]
		end
		s.RefN = n
		s.RefCommitted = n
	end
	commit(s, c + len)
end

Writers.WriteFrag = Frag.WriteRecord

--- A failed call uses [corr][status][len][detail]. Only Studio includes the handler
--- error text. Otherwise detail is empty.
function Writers.WriteRpcErr(s: Stream, corr: number, status: number, detail: buffer?, len: number): ()
	local b, c = control(s, CTRL.RpcErr, varUIntSize(corr) + 1 + varUIntSize(len) + len)
	c = writeVarUInt(b, c, corr)
	writeu8(b, c, status)
	c = writeVarUInt(b, c + 1, len)
	if len > 0 and detail ~= nil then
		buffer.copy(b, c, detail, 0, len)
	end
	commit(s, c + len)
end

@native
function Writers.WriteRpcCancel(s: Stream, corr: number): ()
	local b, c = control(s, CTRL.RpcCancel, varUIntSize(corr))
	commit(s, writeVarUInt(b, c, corr))
end

function Writers.WriteDefines(s: Stream, entries: { any }): ()
	local size = varUIntSize(#entries)
	for _, entry in entries do
		size += Registry.EntrySize(entry)
	end
	local b, c = control(s, CTRL.Defines, size)
	c = writeVarUInt(b, c, #entries)
	for _, entry in entries do
		c = Registry.EncodeEntry(b, c, entry)
	end
	commit(s, c)
end

function Writers.WriteDefineAck(s: Stream, acks: { { Slot: number, Status: number } }): ()
	local size = varUIntSize(#acks)
	for _, ack in acks do
		size += varUIntSize(ack.Slot) + 1
	end
	local b, c = control(s, CTRL.DefineAck, size)
	c = writeVarUInt(b, c, #acks)
	for _, ack in acks do
		c = writeVarUInt(b, c, ack.Slot)
		writeu8(b, c, ack.Status)
		c += 1
	end
	commit(s, c)
end

function Writers.WriteLive(s: Stream, slot: number, epoch: number, bSeq: number, vSeq: number): ()
	local b, c = control(s, CTRL.Live, varUIntSize(slot) + 9)
	c = writeVarUInt(b, c, slot)
	writeu8(b, c, epoch)
	writeu32(b, c + 1, bSeq)
	writeu32(b, c + 5, vSeq)
	commit(s, c + 9)
end

function Writers.WriteRehello(s: Stream, reason: number): ()
	local b, c = control(s, CTRL.Rehello, 1)
	writeu8(b, c, reason)
	commit(s, c + 1)
end

function Writers.WriteQuarantined(s: Stream): ()
	local _, c = control(s, CTRL.Quarantined, 0)
	commit(s, c)
end

--- RESYNC names the S2C reliable lane (R or B) that stopped opening.
function Writers.WriteResync(s: Stream, laneId: number): ()
	local b, c = control(s, CTRL.Resync, 1)
	writeu8(b, c, laneId)
	commit(s, c + 1)
end

--- The client requests a PHASE for this frame. In Mode Off a token identifies the frame
--- because the reliable lane has no sequence number on the wire.
function Writers.WritePhaseAsk(s: Stream, token: number?): ()
	if token == nil then
		local _, c = control(s, CTRL.PhaseAsk, 0)
		commit(s, c)
		return
	end
	local b, c = control(s, CTRL.PhaseAsk, 1)
	buffer.writeu8(b, c, token)
	commit(s, c + 1)
end

--- PHASE returns the low sequence byte of a client's R frame or its token in
--- Off mode. The server receive time is a little-endian u24 in tenths of a
--- millisecond modulo 2^24. The final byte counts client frames since the
--- previous PHASE that shared a server frame with their predecessor.
function Writers.WritePhase(s: Stream, seq8: number, stamp: number, doubles: number): ()
	local b, c = control(s, CTRL.Phase, 5)
	writeu8(b, c, seq8)
	writeu16(b, c + 1, stamp % 65536)
	writeu8(b, c + 3, stamp // 65536)
	writeu8(b, c + 4, doubles)
	commit(s, c + 5)
end

function Writers.WriteRevoke(s: Stream, slots: { number }): ()
	local size = varUIntSize(#slots)
	for _, slot in slots do
		size += varUIntSize(slot)
	end
	local b, c = control(s, CTRL.Revoke, size)
	c = writeVarUInt(b, c, #slots)
	for _, slot in slots do
		c = writeVarUInt(b, c, slot)
	end
	commit(s, c)
end

--- The caller must size the buffer before writing headers.
@native
function Writers.EventHeader(b: buffer, c: number, wireId: number): number
	return writeVarUInt(b, c, wireId)
end

@native
function Writers.CallHeader(b: buffer, c: number, wireId: number, corr: number): number
	return writeVarUInt(b, writeVarUInt(b, c, wireId), corr)
end

--- Wrap canonical records with broadcast length/ref framing, preserving their generic
--- charge.
@native
function Writers.BroadcastWrap(dst: Stream, src: Stream, k: number, wireId: number): ()
	local start = if k > 1 then src.Ends[k - 1] else 0
	local stop = src.Ends[k]
	local refFrom = if k > 1 then src.RefEnds[k - 1] else 0
	local refCount = src.RefEnds[k] - refFrom
	local c = start
	while readu8(src.Buf, c) >= 0x80 do
		c += 1
	end
	c += 1
	local bodyLen = stop - c
	local hasRefs = if refCount > 0 then 1 else 0
	local lenRefs = bodyLen * 2 + hasRefs
	dst.RefN = dst.RefCommitted
	local at = dst.N
	local b = reserve(dst, at + varUIntSize(wireId) + varUIntSize(lenRefs) + hasRefs + bodyLen)
	at = writeVarUInt(b, at, wireId)
	at = writeVarUInt(b, at, lenRefs)
	if hasRefs == 1 then
		writeu8(b, at, refCount)
		at += 1
	end
	buffer.copy(b, at, src.Buf, c, bodyLen)
	at += bodyLen
	local n = dst.RefCommitted
	local refs, srcRefs = dst.Refs, src.Refs
	for i = refFrom + 1, refFrom + refCount do
		n += 1
		refs[n] = srcRefs[i]
	end
	dst.RefN = n
	dst.RefCommitted = n
	local kk = dst.Count + 1
	dst.N = at
	dst.Count = kk
	dst.Ends[kk] = at
	dst.RefEnds[kk] = n
	dst.Prio[kk] = src.Prio[k] or Const.Prio.Normal
	dst.Born[kk] = src.Born[k] or 0
	dst.Member[kk] = src.Member[k]
	dst.Gen[kk] = src.Gen[k] or 0
end

return Writers
