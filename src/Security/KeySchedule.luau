--!optimize 1
--!strict
-- Distinct labels separate session, manifest and group keys. All words are
-- little-endian. Manifest tags use a truncated 32-byte digest.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)

local KeySchedule = {}

type Kernels = { ChaCha: any, Blake2s: any }

local KDF_ROUNDS = 20 -- full HChaCha20 for derivation, ChaCha8 for frames
local LABEL_BYTES = 16

local function label(name: string): buffer
	if #name > LABEL_BYTES then
		error(`Signet: KDF label '{name}' is longer than {LABEL_BYTES} bytes`, 3)
	end
	local b = buffer.create(LABEL_BYTES)
	buffer.writestring(b, 0, name)
	return b
end

-- All callers share these fixed labels, so the buffers must stay immutable.
local LABELS = {
	C2S_R = label(Const.Kdf.C2S_R),
	C2S_U = label(Const.Kdf.C2S_U),
	S2C_R = label(Const.Kdf.S2C_R),
	S2C_U = label(Const.Kdf.S2C_U),
	S2C_H = label(Const.Kdf.S2C_H),
	IdsC2S = label(Const.Kdf.IdsC2S),
	IdsS2C = label(Const.Kdf.IdsS2C),
	GroupB = label(Const.Kdf.GroupB),
	GroupV = label(Const.Kdf.GroupV),
	GroupPerm = label(Const.Kdf.GroupPerm),
}
local MANIFEST_LABEL_LENGTH = #Const.Kdf.Manifest

-- No operation here yields, so the VM can share scratch space for tag messages and
-- digests.
local tagMsg = buffer.create(9)
local digest = buffer.create(32)
local wide = buffer.create(32)
-- Unsigned server data needs no send keys. An empty buffer makes accidental use fail
-- immediately.
local UNUSED_KEY = buffer.create(0)

local function expectLength(name: string, b: buffer, n: number): ()
	if buffer.len(b) ~= n then
		error(`Signet: KeySchedule: {name} must be {n} bytes, got {buffer.len(b)}`, 3)
	end
end

local function derive(kernels: Kernels, key: buffer, labelBuffer: buffer): buffer
	local out = buffer.create(32)
	kernels.ChaCha.HChaCha(key, 0, labelBuffer, 0, out, 0, KDF_ROUNDS)
	return out
end

local function derive16(kernels: Kernels, key: buffer, labelBuffer: buffer): buffer
	kernels.ChaCha.HChaCha(key, 0, labelBuffer, 0, wide, 0, KDF_ROUNDS)
	local out = buffer.create(16)
	buffer.copy(out, 0, wide, 0, 16)
	buffer.fill(wide, 0, 0, 32)
	return out
end

--- Binds the account and negotiated profile to the transcript so tampering fails the
--- Welcome MAC.
function KeySchedule.Transcript(
	version: number,
	profileByte: number,
	userId: number,
	clientPub: buffer,
	serverPub: buffer,
	clientNonce: buffer,
	serverNonce: buffer
): buffer
	expectLength("clientPub", clientPub, 32)
	expectLength("serverPub", serverPub, 32)
	expectLength("clientNonce", clientNonce, Const.ConfirmNonceBytes)
	expectLength("serverNonce", serverNonce, 16)
	local t = buffer.create(Const.TranscriptLength)
	buffer.writestring(t, 0, Const.TranscriptLabel)
	buffer.writeu8(t, 4, version)
	buffer.writeu8(t, 5, profileByte)
	buffer.writef64(t, 6, userId)
	buffer.copy(t, 14, clientPub, 0, 32)
	buffer.copy(t, 46, serverPub, 0, 32)
	buffer.copy(t, 78, clientNonce, 0, 8)
	buffer.copy(t, 86, serverNonce, 0, 16)
	return t
end

function KeySchedule.Master(kernels: any, shared: buffer, transcript: buffer): buffer
	expectLength("shared", shared, 32)
	local master = buffer.create(32)
	kernels.Blake2s.Hash(shared, 32, transcript, 0, buffer.len(transcript), 32, master, 0)
	return master
end

--- Derives session keys in seven HChaCha20 calls. Unsigned server data needs only five
--- because Welcome still uses S2C_H. The caller can wipe its master buffer because the
--- session keeps a copy.
function KeySchedule.Session(kernels: any, master: buffer, plainS2C: boolean?): Shapes.SessionKeys
	expectLength("master", master, 32)
	return {
		C2S_R = derive(kernels, master, LABELS.C2S_R),
		C2S_U = derive(kernels, master, LABELS.C2S_U),
		S2C_R = if plainS2C then UNUSED_KEY else derive(kernels, master, LABELS.S2C_R),
		S2C_U = if plainS2C then UNUSED_KEY else derive(kernels, master, LABELS.S2C_U),
		S2C_H = derive(kernels, master, LABELS.S2C_H),
		IdsC2S = derive16(kernels, master, LABELS.IdsC2S),
		IdsS2C = derive16(kernels, master, LABELS.IdsS2C),
		Master = buffer.fromstring(buffer.tostring(master)),
	}
end

--- Derives the manifest key with HChaCha20 using the master key and the label
--- "manifest" followed by a one-byte counter. A name tag collision in this session
--- advances the counter.
function KeySchedule.Manifest(kernels: any, master: buffer, ctr: number): buffer
	expectLength("master", master, 32)
	if ctr < 0 or ctr > 255 or ctr // 1 ~= ctr then
		error(`Signet: KeySchedule.Manifest counter must be 0..255, got {ctr}`, 2)
	end
	local l = buffer.create(LABEL_BYTES)
	buffer.writestring(l, 0, Const.Kdf.Manifest)
	buffer.writeu8(l, MANIFEST_LABEL_LENGTH, ctr)
	return derive(kernels, master, l)
end

local function keyedTag(kernels: Kernels, kManifest: buffer, kind: number, h0: number, h1: number, prefix: buffer?): ()
	buffer.writeu8(tagMsg, 0, kind)
	buffer.writeu32(tagMsg, 1, h0)
	buffer.writeu32(tagMsg, 5, h1)
	if prefix ~= nil then
		kernels.Blake2s.MacFromPrefix(prefix, tagMsg, 0, 9, 32, digest, 0)
	else
		kernels.Blake2s.Hash(kManifest, 32, tagMsg, 0, 9, 32, digest, 0)
	end
end

local TAG_NAME = string.byte("N")
local TAG_DEFINE = string.byte("H")

--- Identifies a define with a 32-bit tag without sending its name.
function KeySchedule.NameTag(
	kernels: any,
	kManifest: buffer,
	nameHash0: number,
	nameHash1: number,
	prefix: buffer?
): number
	expectLength("kManifest", kManifest, 32)
	keyedTag(kernels, kManifest, TAG_NAME, nameHash0, nameHash1, prefix)
	return buffer.readu32(digest, 0)
end

--- Returns the keyed define hash as two u32 words so a guessed schema cannot be
--- confirmed offline.
function KeySchedule.DefineTag(
	kernels: any,
	kManifest: buffer,
	hash0: number,
	hash1: number,
	prefix: buffer?
): (number, number)
	expectLength("kManifest", kManifest, 32)
	keyedTag(kernels, kManifest, TAG_DEFINE, hash0, hash1, prefix)
	return buffer.readu32(digest, 0), buffer.readu32(digest, 4)
end

function KeySchedule.Group(kernels: any, epoch: number, g32: buffer): Shapes.GroupKeys
	expectLength("G", g32, 32)
	if epoch < 1 or epoch > 255 or epoch // 1 ~= epoch then
		error(`Signet: KeySchedule.Group epoch must be 1..255, got {epoch}`, 2)
	end
	return {
		Epoch = epoch,
		G = buffer.fromstring(buffer.tostring(g32)),
		B = derive(kernels, g32, LABELS.GroupB),
		V = derive(kernels, g32, LABELS.GroupV),
		Perm = derive16(kernels, g32, LABELS.GroupPerm),
	}
end

--- Returns a zero-padded 16-byte label. A longer name is a programming error.
function KeySchedule.Label(name: string): buffer
	return label(name)
end

return KeySchedule
