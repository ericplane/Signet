--!strict
-- Each state keeps its last ChaCha block. With 4-byte tags, frame seq takes 20 bytes at
-- offset 20 * (seq % 3) in the block for nonce seq // 3. With 8-byte tags, seq % 2
-- selects the half of the block for nonce seq // 2. Tags follow RFC 8439 AEAD with no
-- additional data.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Signet = ReplicatedStorage.Packages.Signet
local Const = require(Signet.Core.Const)
local Frame = require(Signet.Security.Frame)
local Poly1305 = require(Signet.Security.Poly1305)
local Select = require(Signet.Security.Select)

local OK, MAC = Const.Frame.Ok, Const.Frame.Mac
local LANE = Const.LaneId
local INTEGRITY = Const.Mode.Integrity
local TWO32 = 4294967296

local function key(seed: number): buffer
	local k = buffer.create(32)
	for i = 0, 31 do
		buffer.writeu8(k, i, (i * 9 + seed) % 256)
	end
	return k
end

local function payload(len: number): buffer
	local p = buffer.create(len)
	for i = 0, len - 1 do
		buffer.writeu8(p, i, (i * 31 + len) % 256)
	end
	return p
end

-- Use the kernels directly to compute the tag over [off, off + len) for this key, lane
-- and sequence. An 8-byte tag also needs the second word.
local function reference(
	kernels: any,
	k: buffer,
	laneId: number,
	seq: number,
	f: buffer,
	off: number,
	len: number,
	tag8: boolean?
): (number, number)
	local frames, size = if tag8 then 2 else 3, if tag8 then 32 else 20
	local q = seq // frames
	local hi = q // TWO32
	local block = buffer.create(64)
	kernels.ChaCha.Xor(
		k,
		0,
		0,
		q - hi * TWO32,
		laneId + hi * 256,
		Const.NonceWord2,
		nil,
		0,
		block,
		0,
		64,
		Const.ChaChaRounds
	)
	-- Copy only the bytes the frame needs. The rest of the pad must have no effect.
	local otk = buffer.create(32)
	buffer.copy(otk, 0, block, seq % frames * size, if tag8 then 24 else 20)
	local w0, w1 = kernels.Poly1305.Tag(otk, 0, nil, 0, 0, f, off, len, true)
	return w0, w1
end

local function open(kernels: any, rx: any, prof: any, dgram: boolean, f: buffer): number
	local status, seq = Frame.Check(rx, prof, dgram, 0, f)
	if status ~= OK then
		return status
	end
	return (Frame.Open(kernels, rx, prof, dgram, 0, f, seq))
end

local tables: { [string]: any } = {}
for _, kind in { "Lazy", "Bor" } do
	local kernels = Select.Kernels(kind :: any)
	tables[kind] = kernels
	-- The general path uses Xor for the block and reads the whole pad for the tag.
	tables[`{kind}, general`] = {
		Kind = kernels.Kind,
		ChaCha = { Xor = kernels.ChaCha.Xor, HChaCha = kernels.ChaCha.HChaCha },
		Blake2s = kernels.Blake2s,
		Poly1305 = { Tag = Poly1305.Fallback.Tag },
	}
end

for kind, kernels in tables do
	local prof: any = { Mode = INTEGRITY, TagBytes = 4, Blake3 = false }

	describe(`Frame key schedule ({kind} kernels)`, function()
		it("frames 3k to 3k + 2 take 20 bytes each of block k; the tag keeps the AEAD layout", function()
			local tx = Frame.NewTx(key(1), LANE.R)
			for seq = 1, 9 do
				local len = seq * 5 % 23
				local f = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(len), 0, len)
				expect(tx.Seq).toBe(seq)
				expect(buffer.readu32(f, 1 + len)).toBe(reference(kernels, key(1), LANE.R, seq, f, 1, len))
			end
			-- Above 3 * 2^32 the block number exceeds word 0. Its high part shares word
			-- 1 with the lane id.
			tx.Seq = 3 * 2 ^ 32 + 6
			local rx = Frame.NewRx(key(1), LANE.R, 64)
			rx.Last = 3 * 2 ^ 32 + 6
			for seq = 3 * 2 ^ 32 + 7, 3 * 2 ^ 32 + 9 do
				local f = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(7), 0, 7)
				expect(buffer.readu32(f, 8)).toBe(reference(kernels, key(1), LANE.R, seq, f, 1, 7))
				expect(open(kernels, rx, prof, false, f)).toBe(OK)
				expect(rx.Last).toBe(seq)
			end
		end)

		it("with 8-byte tags frames 2k and 2k + 1 take the halves of block k", function()
			local wide: any = { Mode = INTEGRITY, TagBytes = 8, Blake3 = false }
			local tx, rx = Frame.NewTx(key(1), LANE.R), Frame.NewRx(key(1), LANE.R, 64)
			for seq = 1, 9 do
				local f = Frame.Seal(kernels, tx, wide, false, 0, 0, payload(seq), 0, seq)
				local w0, w1 = reference(kernels, key(1), LANE.R, seq, f, 1, seq, true)
				expect({ buffer.readu32(f, 1 + seq), buffer.readu32(f, 5 + seq) }).toEqual({ w0, w1 })
				expect(open(kernels, rx, wide, false, f)).toBe(OK)
			end
		end)

		it("a broadcast's frame takes them too: its tag starts at the epoch byte", function()
			for _, tagBytes in { 4, 8 } do
				local either: any = { Mode = INTEGRITY, TagBytes = tagBytes, Blake3 = false }
				for _, laneId in { LANE.B, LANE.V } do
					local dgram, k = laneId == LANE.V, key(laneId)
					local tx, rx = Frame.NewTx(k, laneId), Frame.NewRx(k, laneId, 64, not dgram)
					for seq = 1, 7 do
						local f = Frame.Seal(kernels, tx, either, dgram, 1, 130, payload(seq), 0, seq)
						local len = buffer.len(f) - tagBytes
						local w0, w1 = reference(kernels, k, laneId, seq, f, 0, len, tagBytes == 8)
						expect(buffer.readu32(f, len)).toBe(w0)
						expect(if tagBytes == 8 then buffer.readu32(f, len + 4) else w1).toBe(w1)
						local status, got = Frame.Check(rx, either, dgram, 1, f)
						expect({ status, got }).toEqual({ OK, seq })
						expect((Frame.Open(kernels, rx, either, dgram, 1, f, got))).toBe(OK)
					end
				end
			end
		end)

		it("a region sealed without a state (the Welcome) takes the same bytes", function()
			local f = buffer.create(24)
			buffer.copy(f, 0, payload(20), 0, 20)
			for _, seq in { 1, 2, 77, 78 } do
				Frame.SealRegion(kernels, key(3), LANE.H, seq, 4, f, 0, 20)
				expect(buffer.readu32(f, 20)).toBe(reference(kernels, key(3), LANE.H, seq, f, 0, 20))
				expect(Frame.OpenRegion(kernels, key(3), LANE.H, seq, 4, f, 0, 20)).toBe(true)
				expect(Frame.OpenRegion(kernels, key(3), LANE.H, seq + 1, 4, f, 0, 20)).toBe(false)
			end
		end)

		it("states that seal in turn each keep their own block", function()
			local a, b = Frame.NewTx(key(1), LANE.R), Frame.NewTx(key(2), LANE.R)
			local alone = Frame.NewTx(key(1), LANE.R)
			for _ = 1, 6 do
				local fa = Frame.Seal(kernels, a, prof, false, 0, 0, payload(9), 0, 9)
				Frame.Seal(kernels, b, prof, false, 0, 0, payload(9), 0, 9)
				expect(Util.Hex(fa)).toBe(Util.Hex(Frame.Seal(kernels, alone, prof, false, 0, 0, payload(9), 0, 9)))
			end
		end)

		it("datagrams open in any order: a block that is not the kept one is made again", function()
			local tx = Frame.NewTx(key(1), LANE.U)
			local frames = {}
			for seq = 1, 8 do
				frames[seq] = Frame.Seal(kernels, tx, prof, true, 0, 0, payload(seq), 0, seq)
			end
			local rx = Frame.NewRx(key(1), LANE.U, 64)
			for _, seq in { 5, 4, 8, 1, 2, 7, 3, 6 } do
				expect(open(kernels, rx, prof, true, frames[seq])).toBe(OK)
			end
		end)

		it("a frame that fails its tag leaves the kept block usable for the next frame of that block", function()
			local tx = Frame.NewTx(key(1), LANE.R)
			tx.Seq = 2
			local f2 = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(6), 0, 6)
			local f3 = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(6), 0, 6)
			local rx = Frame.NewRx(key(1), LANE.R, 64)
			rx.Last = 2
			local bad = Util.Copy(f2)
			buffer.writeu8(bad, 3, bit32.bxor(buffer.readu8(bad, 3), 1))
			expect(open(kernels, rx, prof, false, bad)).toBe(MAC)
			expect(open(kernels, rx, prof, false, f2)).toBe(OK)
			expect(open(kernels, rx, prof, false, f3)).toBe(OK)
		end)

		it("Hide drops the kept block with the key it came from", function()
			local decoy = Frame.Decoy(kernels, key(1))
			local tx = Frame.NewTx(key(1), LANE.R)
			tx.Seq = 3
			local rx = Frame.NewRx(key(1), LANE.R, 64)
			rx.Last = 3
			expect(open(kernels, rx, prof, false, Frame.Seal(kernels, tx, prof, false, 0, 0, payload(6), 0, 6))).toBe(
				OK
			)
			-- Sequences 5 and 4 share block 1. Changing the receiver's Key
			-- must force a fresh block.
			Frame.Hide(rx, decoy)
			local under = Frame.NewTx(decoy, LANE.R)
			under.Seq = 4
			expect(open(kernels, rx, prof, false, Frame.Seal(kernels, under, prof, false, 0, 0, payload(6), 0, 6))).toBe(
				OK
			)
		end)

		it("Check inline sequence reconstruction matches Frame.Reconstruct across every byte and boundary", function()
			local f = buffer.create(6)
			for _, ref in { 0, 1, 127, 128, 129, 255, 256, 1000, 2 ^ 40 } do
				local rx = Frame.NewRx(key(1), LANE.R, 64, true)
				rx.Last = ref
				for low = 0, 255 do
					buffer.writeu8(f, 0, low)
					local status, seq = Frame.Check(rx, prof, false, 0, f)
					local want = Frame.Reconstruct(ref, low, 256)
					expect(seq).toBe(want)
					expect(status).toBe(if want <= ref then Const.Frame.Replay else OK)
				end
			end
			local fd = buffer.create(7)
			for _, highest in { 0, 1, 32768, 65535, 65536, 100000, 2 ^ 40 } do
				local rx = Frame.NewRx(key(1), LANE.U, 64)
				rx.Highest = highest
				for _, delta in { -65, -64, -1, 0, 1, 64, 32767, 32768, 32769 } do
					local low = (highest + delta) % 65536
					buffer.writeu16(fd, 0, low)
					local _, seq = Frame.Check(rx, prof, true, 0, fd)
					expect(seq).toBe(Frame.Reconstruct(highest, low, 65536))
				end
			end
		end)
	end)
end
