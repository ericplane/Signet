--!strict
-- Golden frames come from an independent Python implementation
-- of the RFC 8439 primitives.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Signet = ReplicatedStorage.Packages.Signet
local Const = require(Signet.Core.Const)
local Frame = require(ReplicatedStorage.Packages.Signet.Security.Frame)
local Select = require(ReplicatedStorage.Packages.Signet.Security.Select)
local Poly1305 = require(ReplicatedStorage.Packages.Signet.Security.Poly1305)
local KeySchedule = require(ReplicatedStorage.Packages.Signet.Security.KeySchedule)
local PlatformRoblox = require(ReplicatedStorage.Packages.Signet.Platform.Roblox)

local OK, SHORT, REPLAY, OLD, DUPLICATE, MAC =
	Const.Frame.Ok, Const.Frame.Short, Const.Frame.Replay, Const.Frame.Old, Const.Frame.Duplicate, Const.Frame.Mac
local LANE = Const.LaneId
local INTEGRITY, OFF = Const.Mode.Integrity, Const.Mode.Off

local function key(): buffer
	local k = buffer.create(32)
	for i = 0, 31 do
		buffer.writeu8(k, i, (i * 9 + 1) % 256)
	end
	return k
end

local function profile(mode: number, tagBytes: number): any
	return { Mode = mode, TagBytes = tagBytes }
end

local function payload(len: number): buffer
	local p = buffer.create(len)
	for i = 0, len - 1 do
		buffer.writeu8(p, i, (i * 31 + len) % 256)
	end
	return p
end

-- The sender stores the last sealed sequence number, so start one
-- below the requested number.
local function sealAt(
	kernels: any,
	laneId: number,
	seq: number,
	prof: any,
	dgram: boolean,
	prefix: number,
	epoch: number,
	p: buffer
): buffer
	local tx = Frame.NewTx(key(), laneId)
	tx.Seq = seq - 1
	return Frame.Seal(kernels, tx, prof, dgram, prefix, epoch, p, 0, buffer.len(p))
end

-- Like the gate, run Check before Open. Return the status and any plaintext.
local function receive(kernels: any, rx: any, prof: any, dgram: boolean, prefix: number, f: buffer): (number, string?)
	local status, seq = Frame.Check(rx, prof, dgram, prefix, f)
	if status ~= OK then
		return status, nil
	end
	local st, off, len = Frame.Open(kernels, rx, prof, dgram, prefix, f, seq)
	if st ~= OK then
		return st, nil
	end
	return OK, buffer.readstring(f, off, len)
end

local function snapshot(rx: any): string
	return `{rx.Last}/{rx.Highest}/{table.concat(rx.Ring, ",")}`
end

local HELLO = buffer.fromstring("hello signet")

for _, kind in { "Lazy", "Bor" } do
	local kernels = Select.Kernels(kind :: any)

	describe(`Frame golden bytes ({kind} kernels)`, function()
		it("seals EP4 frames byte for byte as the independent reference", function()
			-- B and V start with an epoch byte. R and B carry 8 sequence bits, U and V
			-- carry 16, then "hello signet" in clear and the tag. The R nonce carries
			-- the full sequence, so the payload tag is the same
			-- with either sequence width.
			expect(Util.Hex(sealAt(kernels, LANE.R, 1, profile(INTEGRITY, 4), false, 0, 0, HELLO))).toBe(
				"0168656c6c6f207369676e6574f7c8df41"
			)
			-- Above 3 * 2^32, word 1 holds floor((seq // 3) / 2^32) *
			-- 256 alongside the lane id.
			expect(Util.Hex(sealAt(kernels, LANE.R, 3 * 2 ^ 32 + 5, profile(INTEGRITY, 4), false, 0, 0, HELLO))).toBe(
				"0568656c6c6f207369676e6574dffa7f02"
			)
			expect(Util.Hex(sealAt(kernels, LANE.R, 300, profile(INTEGRITY, 4), false, 0, 0, HELLO))).toBe(
				"2c68656c6c6f207369676e657410ba0ebf"
			)
			expect(Util.Hex(sealAt(kernels, LANE.U, 9, profile(INTEGRITY, 8), true, 0, 0, HELLO))).toBe(
				"090068656c6c6f207369676e65749955780dadac598f"
			)
			-- The B tag covers the single-record bit in the epoch byte.
			expect(Util.Hex(sealAt(kernels, LANE.B, 3, profile(INTEGRITY, 4), false, 1, 7, HELLO))).toBe(
				"070368656c6c6f207369676e6574cf598157"
			)
			expect(Util.Hex(sealAt(kernels, LANE.B, 3, profile(INTEGRITY, 4), false, 1, 7 + 128, HELLO))).toBe(
				"870368656c6c6f207369676e6574556f8468"
			)
			expect(Util.Hex(sealAt(kernels, LANE.V, 70000, profile(INTEGRITY, 8), true, 1, 200, HELLO))).toBe(
				"c8701168656c6c6f207369676e657439c4dc9a2256f696"
			)
			expect(Util.Hex(sealAt(kernels, LANE.R, 1, profile(INTEGRITY, 4), false, 0, 0, buffer.create(0)))).toBe(
				"012352cacd"
			)
		end)
	end)

	describe(`Frame round trips ({kind} kernels)`, function()
		for _, tagBytes in { 4, 8 } do
			for _, lane in
				{ { "R", false, 0 }, { "U", true, 0 }, { "B", false, 1 }, { "V", true, 1 }, { "H", false, 0 } }
			do
				local laneName, dgram, prefix = lane[1] :: string, lane[2] :: boolean, lane[3] :: number
				it(`mode Integrity, tag {tagBytes}, lane {laneName}`, function()
					local prof = profile(INTEGRITY, tagBytes)
					local laneId = (LANE :: any)[laneName]
					local tx = Frame.NewTx(key(), laneId)
					local rx = Frame.NewRx(key(), laneId, 64)
					for _, len in { 0, 1, 15, 16, 17, 63, 64, 65, 255, 1000, 4097 } do
						local p = payload(len)
						local f = Frame.Seal(kernels, tx, prof, dgram, prefix, 9, p, 0, len)
						expect(buffer.len(f) - len).toBe(Frame.Overhead(prof, dgram, prefix))
						if prefix == 1 then
							expect(buffer.readu8(f, 0)).toBe(9)
						end
						expect(buffer.readstring(f, prefix + (if dgram then 2 else 1), len)).toBe(buffer.tostring(p))
						local status, plain = receive(kernels, rx, prof, dgram, prefix, f)
						expect(status).toBe(OK)
						expect(plain).toBe(buffer.tostring(p))
					end
				end)
			end
		end

		it("rejects frames under the wrong key or the wrong lane id", function()
			local prof = profile(INTEGRITY, 4)
			local f = sealAt(kernels, LANE.R, 5, prof, false, 0, 0, payload(100))
			local other = key()
			buffer.writeu8(other, 0, 0)
			expect((receive(kernels, Frame.NewRx(other, LANE.R, 64), prof, false, 0, Util.Copy(f)))).toBe(MAC)
			expect((receive(kernels, Frame.NewRx(key(), LANE.U, 64), prof, false, 0, Util.Copy(f)))).toBe(MAC)
			-- The nonce includes the lane id, so a datagram
			-- sealed for U must fail on R.
			local g = sealAt(kernels, LANE.U, 5, prof, true, 0, 0, payload(100))
			expect((receive(kernels, Frame.NewRx(key(), LANE.R, 64), prof, true, 0, g))).toBe(MAC)
		end)

		it("opens with every Poly1305 variant (identical tags) and kernels without Poly1305", function()
			local prof = profile(INTEGRITY, 8)
			local f = sealAt(kernels, LANE.R, 77, prof, false, 0, 0, payload(300))
			for _, variant in { Poly1305.Lazy, Poly1305.Bor, Poly1305.Fallback } do
				local k = { ChaCha = kernels.ChaCha, Poly1305 = variant }
				local status = receive(k, Frame.NewRx(key(), LANE.R, 64), prof, false, 0, Util.Copy(f))
				expect(status).toBe(OK)
			end
			local status =
				receive({ ChaCha = kernels.ChaCha }, Frame.NewRx(key(), LANE.R, 64), prof, false, 0, Util.Copy(f))
			expect(status).toBe(OK)
		end)
	end)
end

local kernels = Select.Kernels("Lazy")

describe("Frame replay rules (reliable lanes)", function()
	local prof = profile(INTEGRITY, 4)

	it("accepts strictly increasing seqs with gaps and rejects replays and older frames before the MAC", function()
		local tx = Frame.NewTx(key(), LANE.R)
		local rx = Frame.NewRx(key(), LANE.R, 64)
		local frames = {}
		for i = 1, 10 do
			frames[i] = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(i), 0, i)
		end
		expect((receive(kernels, rx, prof, false, 0, Util.Copy(frames[1])))).toBe(OK)
		expect((receive(kernels, rx, prof, false, 0, Util.Copy(frames[4])))).toBe(OK)
		expect((receive(kernels, rx, prof, false, 0, Util.Copy(frames[3])))).toBe(REPLAY)
		expect((receive(kernels, rx, prof, false, 0, Util.Copy(frames[4])))).toBe(REPLAY)
		expect((receive(kernels, rx, prof, false, 0, Util.Copy(frames[10])))).toBe(OK)
		expect(rx.Last).toBe(10)
	end)

	it("Check never changes state; a failed MAC never moves the replay state", function()
		local tx = Frame.NewTx(key(), LANE.R)
		local rx = Frame.NewRx(key(), LANE.R, 64)
		local f1 = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(20), 0, 20)
		local f2 = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(20), 0, 20)
		local before = snapshot(rx)
		local status, seq = Frame.Check(rx, prof, false, 0, f2)
		expect(status).toBe(OK)
		expect(seq).toBe(2)
		expect(snapshot(rx)).toBe(before)
		local forged = Util.Copy(f2)
		buffer.writeu8(forged, 5, bit32.bxor(buffer.readu8(forged, 5), 1))
		local st = Frame.Open(kernels, rx, prof, false, 0, forged, seq)
		expect(st).toBe(MAC)
		expect(snapshot(rx)).toBe(before)
		expect((receive(kernels, rx, prof, false, 0, f1))).toBe(OK)
		expect((receive(kernels, rx, prof, false, 0, f2))).toBe(OK)
	end)

	it("returns Short for frames shorter than the overhead, in every mode", function()
		local rx = Frame.NewRx(key(), LANE.R, 64)
		for len = 0, 4 do
			expect((Frame.Check(rx, prof, false, 0, buffer.create(len)))).toBe(SHORT)
		end
		expect((Frame.Check(rx, prof, true, 0, buffer.create(5)))).toBe(SHORT)
		expect((Frame.Check(rx, profile(INTEGRITY, 8), false, 1, buffer.create(9)))).toBe(SHORT)
		expect((Frame.Check(rx, profile(INTEGRITY, 8), true, 1, buffer.create(10)))).toBe(SHORT)
		expect((Frame.Check(rx, profile(OFF, 4), true, 0, buffer.create(1)))).toBe(SHORT)
		-- Open must also reject a short frame on its own.
		expect((Frame.Open(kernels, rx, prof, false, 0, buffer.create(3), 1))).toBe(SHORT)
		expect(rx.Last).toBe(0)
	end)

	-- Check needs the count of frames the gate dropped without checking. Call Open only
	-- if Check succeeds.
	local function receiveSkipped(rx: any, f: buffer, skipped: number): number
		local status, seq = Frame.Check(rx, prof, false, 0, f, skipped)
		if status ~= OK then
			return status
		end
		return (Frame.Open(kernels, rx, prof, false, 0, f, seq))
	end

	it("carries seq8 on R and B: gaps up to 128 map exactly, wrap after wrap", function()
		local tx = Frame.NewTx(key(), LANE.R)
		local rx = Frame.NewRx(key(), LANE.R, 64)
		for _ = 1, 600 do
			local f = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(8), 0, 8)
			expect(buffer.len(f)).toBe(1 + 8 + 4)
			expect(buffer.readu8(f, 0)).toBe(tx.Seq % 256)
			expect((receive(kernels, rx, prof, false, 0, f))).toBe(OK)
			expect(rx.Last).toBe(tx.Seq)
		end
		for _, gap in { 1, 2, 64, 126, 127, 128 } do
			tx.Seq = rx.Last + gap - 1
			local f = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(8), 0, 8)
			expect((receive(kernels, rx, prof, false, 0, f))).toBe(OK)
			expect(rx.Last).toBe(tx.Seq)
		end
		-- On B the sequence byte follows the epoch. The receiver reconstructs the full
		-- sequence from the bStart supplied by REKEY.
		local btx = Frame.NewTx(key(), LANE.B)
		btx.Seq = 1000
		local b = Frame.Seal(kernels, btx, prof, false, 1, 3, HELLO, 0, 12)
		expect(Util.Hex(b, 0, 2)).toBe(string.format("03%02x", 1001 % 256))
		local brx = Frame.NewRx(key(), LANE.B, 64)
		brx.Last = 1000
		expect((receive(kernels, brx, prof, false, 1, b))).toBe(OK)
		expect(brx.Last).toBe(1001)
	end)

	it("maps a gap of 129 or more only with the receiver's skip count, which makes any gap exact", function()
		for _, gap in { 129, 200, 255, 256, 257, 1000, 70000 } do
			local tx = Frame.NewTx(key(), LANE.R)
			local rx = Frame.NewRx(key(), LANE.R, 64)
			rx.Last = 5000
			tx.Seq = 5000 + gap - 1
			local f = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(8), 0, 8)
			-- Without the count, the byte maps into (Last - 128, Last + 128]. That
			-- gives either a replay or a different sequence that fails the MAC check.
			local status = receiveSkipped(rx, Util.Copy(f), 0)
			expect(status == REPLAY or status == MAC).toBe(true)
			expect(rx.Last).toBe(5000)
			-- The gate counts the gap - 1 frames dropped before this one.
			expect(receiveSkipped(rx, f, gap - 1)).toBe(OK)
			expect(rx.Last).toBe(5000 + gap)
		end
	end)

	it("tolerates a skip count off by up to 127 either way, and never reopens an old frame", function()
		for _, off in { -127, -1, 0, 1, 127 } do
			local tx = Frame.NewTx(key(), LANE.R)
			local rx = Frame.NewRx(key(), LANE.R, 64)
			rx.Last = 300
			-- The next sequence leaves 399 dropped frames.
			tx.Seq = 300 + 400 - 1
			local f = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(8), 0, 8)
			expect(receiveSkipped(rx, f, 399 + off)).toBe(OK)
			expect(rx.Last).toBe(700)
		end
		local tx = Frame.NewTx(key(), LANE.R)
		local rx = Frame.NewRx(key(), LANE.R, 64)
		local old = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(8), 0, 8)
		expect((receive(kernels, rx, prof, false, 0, Util.Copy(old)))).toBe(OK)
		expect(receiveSkipped(rx, Util.Copy(old), 0)).toBe(REPLAY)
		for _, skipped in { 1, 255, 256, 511, 100000 } do
			local status = receiveSkipped(rx, Util.Copy(old), skipped)
			expect(status == REPLAY or status == MAC).toBe(true)
		end
		expect(rx.Last).toBe(1)
	end)

	it("a replayed old frame whose low 8 bits match maps to a different full seq and fails the MAC", function()
		local tx = Frame.NewTx(key(), LANE.R)
		local rx = Frame.NewRx(key(), LANE.R, 64)
		local captured: buffer? = nil
		for i = 1, 300 do
			local f = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(16), 0, 16)
			if i == 20 then
				captured = Util.Copy(f)
			end
			expect((receive(kernels, rx, prof, false, 0, f))).toBe(OK)
		end
		local old = captured :: buffer
		expect(buffer.readu8(old, 0)).toBe(20)
		-- After 255 more frames, Last is 275. The old byte 20 also names the next
		-- sequence, 276.
		rx.Last = 20 + 255
		local status, seq = Frame.Check(rx, prof, false, 0, old)
		expect(status).toBe(OK)
		expect(seq).toBe(20 + 256)
		local before = snapshot(rx)
		-- The nonce binds the tag to sequence 20.
		expect((Frame.Open(kernels, rx, prof, false, 0, old, seq))).toBe(MAC)
		expect(snapshot(rx)).toBe(before)
		-- Within the window below Last, Check can identify the replay directly.
		rx.Last = 20 + 100
		expect((Frame.Check(rx, prof, false, 0, old))).toBe(REPLAY)
		local hybrid: any = table.clone(kernels)
		hybrid.Blake3 = PlatformRoblox.Blake3()
		for _, bprof in { prof, { Mode = INTEGRITY, TagBytes = 4, Blake3 = true } :: any } do
			local btx = Frame.NewTx(key(), LANE.B)
			local b20: buffer? = nil
			for i = 1, 20 do
				local f = Frame.Seal(hybrid, btx, bprof, false, 1, 3, payload(10), 0, 10)
				if i == 20 then
					b20 = f
				end
			end
			local brx = Frame.NewRx(key(), LANE.B, 64)
			brx.Last = 20 + 255
			local st, bseq = Frame.Check(brx, bprof, false, 1, b20 :: buffer)
			expect(st).toBe(OK)
			expect(bseq).toBe(276)
			expect((Frame.Open(hybrid, brx, bprof, false, 1, b20 :: buffer, bseq))).toBe(MAC)
			expect(brx.Last).toBe(275)
		end
	end)

	it("keeps seq16 on the datagram lanes: a frame replayed 65,536 later fails the MAC", function()
		local tx = Frame.NewTx(key(), LANE.U)
		local first = Frame.Seal(kernels, tx, prof, true, 0, 0, payload(8), 0, 8)
		expect(buffer.len(first)).toBe(2 + 8 + 4)
		local rx = Frame.NewRx(key(), LANE.U, 64)
		rx.Highest = 65536
		expect((receive(kernels, rx, prof, true, 0, Util.Copy(first)))).toBe(MAC)
		rx = Frame.NewRx(key(), LANE.U, 64)
		tx.Seq = 30000 - 1
		local later = Frame.Seal(kernels, tx, prof, true, 0, 0, payload(8), 0, 8)
		expect((receive(kernels, rx, prof, true, 0, later))).toBe(OK)
		expect(rx.Highest).toBe(30000)
	end)

	it("Reconstruct picks the full value closest to the reference", function()
		expect(Frame.Reconstruct(0, 1, 256)).toBe(1)
		expect(Frame.Reconstruct(255, 0, 256)).toBe(256)
		expect(Frame.Reconstruct(256, 255, 256)).toBe(255)
		expect(Frame.Reconstruct(1000, (1000 + 128) % 256, 256)).toBe(1000 + 128)
		expect(Frame.Reconstruct(1000, (1000 + 129) % 256, 256)).toBe(1000 + 129 - 256)
		expect(Frame.Reconstruct(1000, (1000 - 127) % 256, 256)).toBe(1000 - 127)
		expect(Frame.Reconstruct(1000, (1000 - 128) % 256, 256)).toBe(1000 - 128 + 256)
		expect(Frame.Reconstruct(2 ^ 40, 5, 256)).toBe(2 ^ 40 + 5)
		expect(Frame.Reconstruct(0, 1)).toBe(1)
		expect(Frame.Reconstruct(65535, 0)).toBe(65536)
		expect(Frame.Reconstruct(65536, 65535)).toBe(65535)
		expect(Frame.Reconstruct(100000, 100000 % 65536)).toBe(100000)
		expect(Frame.Reconstruct(100000, (100000 + 32768) % 65536)).toBe(100000 + 32768)
		expect(Frame.Reconstruct(100000, (100000 - 32767) % 65536)).toBe(100000 - 32767)
		expect(Frame.Reconstruct(2 ^ 40, 5)).toBe(2 ^ 40 + 5)
	end)
end)

describe("Frame replay rules (unreliable lanes, 64-entry window)", function()
	local prof = profile(INTEGRITY, 4)

	it("accepts reordering inside the window, drops duplicates and frames older than Highest - 64", function()
		local tx = Frame.NewTx(key(), LANE.U)
		local frames = {}
		for i = 1, 200 do
			frames[i] = Frame.Seal(kernels, tx, prof, true, 0, 0, payload(4), 0, 4)
		end
		local rx = Frame.NewRx(key(), LANE.U, 64)
		expect((receive(kernels, rx, prof, true, 0, Util.Copy(frames[100])))).toBe(OK)
		-- Frame 50 is inside the window because 50 > 100 - 64.
		expect((receive(kernels, rx, prof, true, 0, Util.Copy(frames[50])))).toBe(OK)
		expect((receive(kernels, rx, prof, true, 0, Util.Copy(frames[37])))).toBe(OK)
		-- Frame 36 is already too old because 36 <= 100 - 64.
		expect((receive(kernels, rx, prof, true, 0, Util.Copy(frames[36])))).toBe(OLD)
		expect((receive(kernels, rx, prof, true, 0, Util.Copy(frames[50])))).toBe(DUPLICATE)
		expect((receive(kernels, rx, prof, true, 0, Util.Copy(frames[100])))).toBe(DUPLICATE)
		expect((receive(kernels, rx, prof, true, 0, Util.Copy(frames[164])))).toBe(OK)
		expect(rx.Highest).toBe(164)
		expect((receive(kernels, rx, prof, true, 0, Util.Copy(frames[100])))).toBe(OLD)
		expect((receive(kernels, rx, prof, true, 0, Util.Copy(frames[101])))).toBe(OK)
	end)

	it("treats seq 0 as old and a forged duplicate never enters the ring", function()
		local rx = Frame.NewRx(key(), LANE.U, 64)
		local f0 = buffer.create(10)
		expect((Frame.Check(rx, prof, true, 0, f0))).toBe(OLD)
		local f = sealAt(kernels, LANE.U, 7, prof, true, 0, 0, payload(30))
		local forged = Util.Copy(f)
		buffer.writeu8(forged, 9, bit32.bxor(buffer.readu8(forged, 9), 0x80))
		expect((receive(kernels, rx, prof, true, 0, forged))).toBe(MAC)
		expect(rx.Highest).toBe(0)
		expect((receive(kernels, rx, prof, true, 0, f))).toBe(OK)
	end)
end)

describe("Frame mode Off", function()
	local prof = profile(OFF, 4)

	it("R/B carry the bare payload; U/V carry seq16 and still run the window", function()
		local tx = Frame.NewTx(key(), LANE.R)
		local f = Frame.Seal(kernels, tx, prof, false, 0, 9, HELLO, 0, 12)
		expect(buffer.tostring(f)).toBe("hello signet")
		expect(Frame.Overhead(prof, false, 0)).toBe(0)
		expect(tx.Seq).toBe(0)
		local rx = Frame.NewRx(key(), LANE.R, 64)
		expect(select(2, receive(kernels, rx, prof, false, 0, f))).toBe("hello signet")

		local utx = Frame.NewTx(key(), LANE.U)
		local u1 = Frame.Seal(kernels, utx, prof, true, 0, 9, HELLO, 0, 12)
		expect(Util.Hex(u1, 0, 2)).toBe("0100")
		expect(Frame.Overhead(prof, true, 0)).toBe(2)
		local urx = Frame.NewRx(key(), LANE.U, 64)
		expect(select(2, receive(kernels, urx, prof, true, 0, u1))).toBe("hello signet")
		expect((receive(kernels, urx, prof, true, 0, u1))).toBe(DUPLICATE)
	end)

	-- In an Integrity session, Profile.PlainS2C sends unsigned B and V frames with Mode
	-- Off and prefix 1. Both keep the epoch byte and omit the tag. Only V adds a 16-bit
	-- sequence before the payload.
	it("B/V with prefix 1 keep the epoch byte, nothing else", function()
		local tx = Frame.NewTx(key(), LANE.B)
		local f = Frame.Seal(kernels, tx, prof, false, 1, 0x85, HELLO, 0, 12)
		expect(buffer.len(f)).toBe(13)
		expect(buffer.readu8(f, 0)).toBe(0x85)
		expect(buffer.tostring(f):sub(2)).toBe("hello signet")
		expect(Frame.Overhead(prof, false, 1)).toBe(1)
		expect(tx.Seq).toBe(0)
		local rx = Frame.NewRx(key(), LANE.B, 64)
		local status, seq = Frame.Check(rx, prof, false, 1, f)
		expect(status).toBe(OK)
		local opened, off, len = Frame.Open(kernels, rx, prof, false, 1, f, seq)
		expect(opened).toBe(OK)
		expect(off).toBe(1)
		expect(len).toBe(12)
		expect((Frame.Check(rx, prof, false, 1, buffer.create(0)))).toBe(SHORT)
		expect((Frame.Open(kernels, rx, prof, false, 1, buffer.create(0), 0))).toBe(SHORT)

		local vtx = Frame.NewTx(key(), LANE.V)
		local v1 = Frame.Seal(kernels, vtx, prof, true, 1, 3, HELLO, 0, 12)
		expect(Util.Hex(v1, 0, 3)).toBe("030100")
		expect(Frame.Overhead(prof, true, 1)).toBe(3)
		local vrx = Frame.NewRx(key(), LANE.V, 64)
		expect(select(2, receive(kernels, vrx, prof, true, 1, v1))).toBe("hello signet")
		expect(vrx.Highest).toBe(1)
		expect((receive(kernels, vrx, prof, true, 1, v1))).toBe(DUPLICATE)
		expect((Frame.Check(vrx, prof, true, 1, buffer.create(2)))).toBe(SHORT)
	end)
end)

describe("Frame bit flips", function()
	it("rejects 360/360 single-bit flips of a 40-byte EP4 frame (seq8, payload and tag)", function()
		local prof = profile(INTEGRITY, 4)
		local tx = Frame.NewTx(key(), LANE.R)
		tx.Seq = 40
		local f = Frame.Seal(kernels, tx, prof, false, 0, 0, payload(40), 0, 40)
		expect(buffer.len(f) * 8).toBe(360)
		local rejected = 0
		for byte = 0, buffer.len(f) - 1 do
			for bit = 0, 7 do
				local g = Util.Copy(f)
				buffer.writeu8(g, byte, bit32.bxor(buffer.readu8(g, byte), bit32.lshift(1, bit)))
				local rx = Frame.NewRx(key(), LANE.R, 64)
				rx.Last = 40 - 1
				local status = receive(kernels, rx, prof, false, 0, g)
				if status ~= OK then
					rejected += 1
				end
			end
		end
		expect(rejected).toBe(360)
	end)

	it("rejects every single-bit flip of B and V frames, the epoch byte included", function()
		for _, lane in { { LANE.B, false }, { LANE.V, true } } do
			local laneId, dgram = lane[1], lane[2] :: boolean
			local prof = profile(INTEGRITY, 4)
			local f = sealAt(kernels, laneId, 5, prof, dgram, 1, 3 + 128, payload(20))
			local total, rejected = 0, 0
			for byte = 0, buffer.len(f) - 1 do
				for bit = 0, 7 do
					local g = Util.Copy(f)
					buffer.writeu8(g, byte, bit32.bxor(buffer.readu8(g, byte), bit32.lshift(1, bit)))
					total += 1
					if (receive(kernels, Frame.NewRx(key(), laneId, 64), prof, dgram, 1, g)) ~= OK then
						rejected += 1
					end
				end
			end
			expect(rejected).toBe(total)
		end
	end)

	it("rejects every single-bit flip of TagBytes 8 and 4 frames on the unreliable lane", function()
		for _, prof in { profile(INTEGRITY, 8), profile(INTEGRITY, 4) } do
			local f = sealAt(kernels, LANE.U, 3, prof, true, 0, 0, payload(24))
			local total, rejected = 0, 0
			for byte = 0, buffer.len(f) - 1 do
				for bit = 0, 7 do
					local g = Util.Copy(f)
					buffer.writeu8(g, byte, bit32.bxor(buffer.readu8(g, byte), bit32.lshift(1, bit)))
					total += 1
					if (receive(kernels, Frame.NewRx(key(), LANE.U, 64), prof, true, 0, g)) ~= OK then
						rejected += 1
					end
				end
			end
			expect(rejected).toBe(total)
		end
	end)
end)

describe("Frame regions (Welcome body)", function()
	it(
		"SealRegion writes only the tag; OpenRegion verifies without writing and refuses a bad tag or a short buffer",
		function()
			local f = buffer.create(60)
			buffer.copy(f, 10, payload(40), 0, 40)
			local before = Util.Hex(f, 0, 50)
			Frame.SealRegion(kernels, key(), LANE.H, 1, 4, f, 10, 40)
			-- The region stays in clear text. Only the range [50, 54) holds the tag.
			expect(Util.Hex(f, 0, 50)).toBe(before)
			local sealed = Util.Hex(f)
			expect(Frame.OpenRegion(kernels, key(), LANE.H, 1, 4, f, 10, 40)).toBe(true)
			expect(Util.Hex(f)).toBe(sealed)
			local copy = Util.Copy(f)
			buffer.writeu8(copy, 50, bit32.bxor(buffer.readu8(copy, 50), 1))
			local untouched = Util.Hex(copy)
			expect(Frame.OpenRegion(kernels, key(), LANE.H, 1, 4, copy, 10, 40)).toBe(false)
			expect(Util.Hex(copy)).toBe(untouched)
			expect(Frame.OpenRegion(kernels, key(), LANE.H, 1, 4, copy, 10, 47)).toBe(false)
			-- A different lane id or sequence must invalidate the tag.
			expect(Frame.OpenRegion(kernels, key(), LANE.R, 1, 4, f, 10, 40)).toBe(false)
			expect(Frame.OpenRegion(kernels, key(), LANE.H, 2, 4, f, 10, 40)).toBe(false)
		end
	)

	it("NewRx rejects a non-positive window", function()
		expect(function()
			Frame.NewRx(key(), LANE.U, 0)
		end).toThrow("Signet: ")
	end)
end)

describe("Frame hybrid MAC", function()
	local hash = PlatformRoblox.Blake3() :: (buffer) -> buffer
	local hybrid: any = table.clone(kernels)
	hybrid.Blake3 = hash

	local function hprofile(tagBytes: number): any
		return { Mode = INTEGRITY, TagBytes = tagBytes, Blake3 = true }
	end

	-- Compute the reference tag independently. HChaCha20 derives K from the lane key
	-- and "blake3". The inner Blake3 hash covers the frame with its tag zeroed.
	-- Truncate the Blake3 hash of K, the low and high u32 sequence words, the u8 lane
	-- id and the inner hash, in that order.
	local function expectedTag(f: buffer, laneId: number, seq: number, tagBytes: number): string
		local zeroed = Util.Copy(f)
		buffer.fill(zeroed, buffer.len(f) - tagBytes, 0, tagBytes)
		local m = buffer.create(73)
		kernels.ChaCha.HChaCha(key(), 0, KeySchedule.Label("blake3"), 0, m, 0, 20)
		buffer.writeu32(m, 32, seq % 2 ^ 32)
		buffer.writeu32(m, 36, seq // 2 ^ 32)
		buffer.writeu8(m, 40, laneId)
		buffer.copy(m, 41, hash(zeroed), 0, 32)
		return Util.Hex(hash(m), 0, tagBytes)
	end

	local function tagOf(f: buffer, tagBytes: number): string
		return Util.Hex(f, buffer.len(f) - tagBytes, tagBytes)
	end

	it("has a Blake3 hash on this host", function()
		expect(type(hash)).toBe("function")
		expect(Frame.UsesBlake3(hprofile(4), 0, 511)).toBe(false)
		expect(Frame.UsesBlake3(hprofile(4), 0, 512)).toBe(true)
		expect(Frame.UsesBlake3(hprofile(4), 1, 0)).toBe(true)
		expect(Frame.UsesBlake3(profile(INTEGRITY, 4), 1, 4096)).toBe(false)
	end)

	it("hybrid off seals the EP4 goldens byte for byte, with or without a Blake3 hash in the kernels", function()
		for _, k in { kernels, hybrid } do
			local off: any = { Mode = INTEGRITY, TagBytes = 4, Blake3 = false }
			expect(Util.Hex(sealAt(k, LANE.R, 1, off, false, 0, 0, HELLO))).toBe("0168656c6c6f207369676e6574f7c8df41")
			expect(Util.Hex(sealAt(k, LANE.B, 3, off, false, 1, 7, HELLO))).toBe("070368656c6c6f207369676e6574cf598157")
		end
	end)

	it("R/U below 512 B keep the EP4 tag; from 512 B and on B/V (any size) the Blake3 tag", function()
		for _, tagBytes in { 4, 8 } do
			local ep4: any = { Mode = INTEGRITY, TagBytes = tagBytes, Blake3 = false }
			for _, lane in { { "R", false }, { "U", true } } do
				local laneId, dgram = (LANE :: any)[lane[1]], lane[2] :: boolean
				local small = sealAt(hybrid, laneId, 70000, hprofile(tagBytes), dgram, 0, 0, payload(511))
				expect(Util.Hex(small)).toBe(Util.Hex(sealAt(kernels, laneId, 70000, ep4, dgram, 0, 0, payload(511))))
				local big = sealAt(hybrid, laneId, 2 ^ 32 + 9, hprofile(tagBytes), dgram, 0, 0, payload(512))
				expect(tagOf(big, tagBytes)).toBe(expectedTag(big, laneId, 2 ^ 32 + 9, tagBytes))
				expect(tagOf(big, tagBytes)).never.toBe(
					tagOf(sealAt(kernels, laneId, 2 ^ 32 + 9, ep4, dgram, 0, 0, payload(512)), tagBytes)
				)
			end
			for _, lane in { { "B", false }, { "V", true } } do
				local laneId, dgram = (LANE :: any)[lane[1]], lane[2] :: boolean
				for _, len in { 0, 1, 600 } do
					local f = sealAt(hybrid, laneId, 5, hprofile(tagBytes), dgram, 1, 7, payload(len))
					expect(buffer.len(f) - len).toBe(Frame.Overhead(hprofile(tagBytes), dgram, 1))
					expect(tagOf(f, tagBytes)).toBe(expectedTag(f, laneId, 5, tagBytes))
				end
			end
		end
	end)

	it("matches the pinned Blake3 frame goldens", function()
		expect(tagOf(sealAt(hybrid, LANE.R, 1, hprofile(4), false, 0, 0, payload(512)), 4)).toBe("776f6423")
		expect(Util.Hex(sealAt(hybrid, LANE.B, 3, hprofile(8), false, 1, 7, HELLO))).toBe(
			"070368656c6c6f207369676e65744952864a01ce9d78"
		)
	end)

	it("round-trips on every lane and size, and Open leaves the buffer byte-identical either way", function()
		for _, tagBytes in { 4, 8 } do
			for _, lane in { { "R", false, 0 }, { "U", true, 0 }, { "B", false, 1 }, { "V", true, 1 } } do
				local laneId, dgram, prefix = (LANE :: any)[lane[1]], lane[2] :: boolean, lane[3] :: number
				local tx, rx = Frame.NewTx(key(), laneId), Frame.NewRx(key(), laneId, 64)
				for _, len in { 0, 1, 511, 512, 513, 2200 } do
					local f = Frame.Seal(hybrid, tx, hprofile(tagBytes), dgram, prefix, 9, payload(len), 0, len)
					local sealed = buffer.tostring(f)
					local bad = Util.Copy(f)
					local at = buffer.len(bad) - 1
					buffer.writeu8(bad, at, bit32.bxor(buffer.readu8(bad, at), 0x40))
					local badBytes = buffer.tostring(bad)
					expect((receive(hybrid, rx, hprofile(tagBytes), dgram, prefix, bad))).toBe(MAC)
					expect(buffer.tostring(bad)).toBe(badBytes)
					local status, plain = receive(hybrid, rx, hprofile(tagBytes), dgram, prefix, f)
					expect(status).toBe(OK)
					expect(plain).toBe(buffer.tostring(payload(len)))
					expect(buffer.tostring(f)).toBe(sealed)
				end
			end
		end
	end)

	it(
		"refuses every single-bit flip of a 512-byte hybrid frame and commits replay state only after the MAC",
		function()
			local f = sealAt(hybrid, LANE.R, 41, hprofile(4), false, 0, 0, payload(512))
			local rx = Frame.NewRx(key(), LANE.R, 64)
			rx.Last = 40
			local total, rejected = 0, 0
			for byte = 0, buffer.len(f) - 1 do
				for bit = 0, 7 do
					local g = Util.Copy(f)
					buffer.writeu8(g, byte, bit32.bxor(buffer.readu8(g, byte), bit32.lshift(1, bit)))
					total += 1
					if (receive(hybrid, rx, hprofile(4), false, 0, g)) ~= OK then
						rejected += 1
					end
				end
			end
			expect(total).toBe(517 * 8)
			expect(rejected).toBe(total)
			expect(rx.Last).toBe(40)
			expect((receive(hybrid, rx, hprofile(4), false, 0, f))).toBe(OK)
			expect(rx.Last).toBe(41)
			expect((receive(hybrid, Frame.NewRx(key(), LANE.U, 64), hprofile(4), false, 0, Util.Copy(f)))).toBe(MAC)
			local other = key()
			buffer.writeu8(other, 0, 0)
			expect((receive(hybrid, Frame.NewRx(other, LANE.R, 64), hprofile(4), false, 0, Util.Copy(f)))).toBe(MAC)
		end
	)

	it("without a hash, Seal raises (a developer error) and Open answers MAC", function()
		expect(function()
			sealAt(kernels, LANE.B, 1, hprofile(4), false, 1, 1, HELLO)
		end).toThrow("Signet: Frame.Seal")
		local f = sealAt(hybrid, LANE.B, 1, hprofile(4), false, 1, 1, HELLO)
		expect((receive(kernels, Frame.NewRx(key(), LANE.B, 64), hprofile(4), false, 1, f))).toBe(MAC)
		-- On R, Poly1305 needs no hash below 512 bytes.
		local small = sealAt(kernels, LANE.R, 1, hprofile(4), false, 0, 0, HELLO)
		expect((receive(kernels, Frame.NewRx(key(), LANE.R, 64), hprofile(4), false, 0, small))).toBe(OK)
	end)
end)

describe("Frame decoy key", function()
	local hybrid: any = table.clone(kernels)
	hybrid.Blake3 = PlatformRoblox.Blake3()
	-- Python supplies the independent result of 20 rounds of HChaCha20 with key() and
	-- "decoy" padded with zeroes to 16 bytes.
	local DECOY = "5b632cd2f82ea7130360372629217e7c21ba0125b7b3edb7a709d5a4d4007719"
	local PROFILES: { any } = {
		{ Mode = INTEGRITY, TagBytes = 4, Blake3 = false },
		{ Mode = INTEGRITY, TagBytes = 8, Blake3 = true },
	}

	it("derives the decoy as HChaCha20(key, 'decoy') with 20 rounds, on both kernel kinds", function()
		for _, kind in { "Lazy", "Bor" } do
			expect(Util.Hex(Frame.Decoy(Select.Kernels(kind :: any), key()))).toBe(DECOY)
		end
	end)

	it("a hidden state seals as before; a state built from its Key field seals under the decoy", function()
		for _, prof in PROFILES do
			for _, lane in { { "R", false }, { "U", true } } do
				local laneId, dgram = (LANE :: any)[lane[1]], lane[2] :: boolean
				for _, len in { 5, 600 } do
					local tx = Frame.NewTx(key(), laneId)
					Frame.Hide(tx, Frame.Decoy(kernels, key()))
					expect(Util.Hex(tx.Key)).toBe(DECOY)
					local live = Frame.Seal(hybrid, tx, prof, dgram, 0, 0, payload(len), 0, len)
					expect(Util.Hex(live)).toBe(Util.Hex(sealAt(hybrid, laneId, 1, prof, dgram, 0, 0, payload(len))))
					local rx = Frame.NewRx(key(), laneId, 64)
					expect((receive(hybrid, rx, prof, dgram, 0, live))).toBe(OK)
					local before = snapshot(rx)
					-- Rebuild the Lazy sender from its visible fields alone.
					local dumped = { Key = tx.Key, LaneId = laneId, Seq = tx.Seq }
					local forged = Frame.Seal(hybrid, dumped :: any, prof, dgram, 0, 0, payload(len), 0, len)
					local forgedBytes = buffer.tostring(forged)
					expect((receive(hybrid, rx, prof, dgram, 0, forged))).toBe(MAC)
					expect(Frame.DecoyOpens(hybrid, rx, prof, dgram, 0, forged, 2)).toBe(true)
					-- DecoyOpens must leave the receiver's state untouched.
					expect(snapshot(rx)).toBe(before)
					expect(buffer.tostring(forged)).toBe(forgedBytes)
					expect(Frame.DecoyOpens(hybrid, rx, prof, dgram, 0, live, 1)).toBe(false)
					local other = Frame.NewTx(Util.Bytes(32, len), laneId)
					other.Seq = 1
					local stranger = Frame.Seal(hybrid, other, prof, dgram, 0, 0, payload(len), 0, len)
					expect(Frame.DecoyOpens(hybrid, rx, prof, dgram, 0, stranger, 2)).toBe(false)
				end
			end
		end
	end)

	it("keeps the first real key when hidden twice; Rx states are opened by their Key field", function()
		local prof = PROFILES[2]
		local tx = Frame.NewTx(key(), LANE.R)
		Frame.Hide(tx, Frame.Decoy(kernels, key()))
		Frame.Hide(tx, buffer.create(32))
		local f = Frame.Seal(hybrid, tx, prof, false, 0, 0, payload(700), 0, 700)
		expect(Util.Hex(f)).toBe(Util.Hex(sealAt(hybrid, LANE.R, 1, prof, false, 0, 0, payload(700))))
		local rx = Frame.NewRx(key(), LANE.R, 64)
		expect((receive(hybrid, rx, prof, false, 0, f))).toBe(OK)
		-- Only senders have hidden keys. Open must read the receiver's Key field.
		local small = Frame.Seal(kernels, tx, PROFILES[1], false, 0, 0, payload(9), 0, 9)
		local wrong = Frame.NewRx(buffer.create(32), LANE.R, 64)
		expect((receive(kernels, wrong, PROFILES[1], false, 0, small))).toBe(MAC)
		expect((receive(kernels, Frame.NewRx(key(), LANE.R, 64), PROFILES[1], false, 0, small))).toBe(OK)
		local dumped = Frame.NewTx(Frame.Decoy(kernels, key()), LANE.R)
		dumped.Seq = 1
		local forged = Frame.Seal(hybrid, dumped, prof, false, 0, 0, payload(9), 0, 9)
		expect(Frame.DecoyOpens(hybrid, rx, prof, false, 0, forged, 2)).toBe(true)
	end)

	it("never opens anything in Mode Off or below the overhead", function()
		local rx = Frame.NewRx(key(), LANE.R, 64)
		local dumped = Frame.NewTx(Frame.Decoy(kernels, key()), LANE.R)
		local forged = Frame.Seal(kernels, dumped, PROFILES[1], false, 0, 0, payload(9), 0, 9)
		expect(Frame.DecoyOpens(kernels, rx, PROFILES[1], false, 0, forged, 1)).toBe(true)
		expect(Frame.DecoyOpens(kernels, rx, profile(OFF, 4), false, 0, forged, 1)).toBe(false)
		expect(Frame.DecoyOpens(kernels, rx, PROFILES[1], false, 0, buffer.create(4), 1)).toBe(false)
		expect(Frame.DecoyOpens(kernels, rx, PROFILES[1], true, 0, buffer.create(5), 1)).toBe(false)
	end)
end)

describe("Next, the usual frame's Check and Open in one", function()
	it("takes the frame after the last as they do, and leaves every other as it came", function()
		local random = Random.new(9)
		local crypto = table.clone(kernels)
		crypto.Blake3 = PlatformRoblox.Blake3()
		for _, case in { { 4, false }, { 8, false }, { 4, true }, { 8, true } } do
			local tagBytes, blake3 = case[1] :: number, case[2] :: boolean
			local prof: any = { Mode = INTEGRITY, TagBytes = tagBytes, Blake3 = if blake3 then "All" else false }
			local quick, plain = Frame.NewRx(key(), LANE.R, 64, true), Frame.NewRx(key(), LANE.R, 64, true)
			local taken, refused, seq = 0, 0, 0
			for _ = 1, 3000 do
				local kind = random:NextInteger(1, 12)
				local at = seq + (if kind == 1 then random:NextInteger(2, 40) elseif kind == 2 then 0 else 1)
				local f = sealAt(crypto, LANE.R, math.max(at, 1), prof, false, 0, 0, payload(random:NextInteger(0, 60)))
				if kind == 3 then
					local byte = random:NextInteger(0, buffer.len(f) - 1)
					buffer.writeu8(f, byte, bit32.bxor(buffer.readu8(f, byte), 2 ^ random:NextInteger(0, 7)))
				end
				local before = quick.Last
				local next = Frame.Next(crypto, quick, tagBytes, f, buffer.len(f), blake3)
				if not next then
					expect(quick.Last).toBe(before)
					-- The gate falls back to the full receive path
					-- when Next declines a frame.
					receive(crypto, quick, prof, false, 0, f)
				end
				local status = receive(crypto, plain, prof, false, 0, f)
				expect(next).toBe(status == OK and plain.Last == before + 1)
				expect(quick.Last).toBe(plain.Last)
				seq = plain.Last
				taken += if next then 1 else 0
				refused += if next then 0 else 1
			end
			expect(taken > 1500 and refused > 300).toBe(true)
		end
		local all: any = { Mode = INTEGRITY, TagBytes = 4, Blake3 = "All" }
		local f = sealAt(crypto, LANE.R, 1, all, false, 0, 0, payload(9))
		-- These kernels have no hash for the Blake3 frame.
		expect(Frame.Next(kernels, Frame.NewRx(key(), LANE.R, 64, true), 4, f, buffer.len(f), true)).toBe(false)
	end)

	it("makes one key block for three frames, and leaves those past the cipher's counter to Open", function()
		local calls = 0
		local counted = table.clone(kernels)
		counted.ChaCha = table.clone(kernels.ChaCha)
		function counted.ChaCha.Otk8(...)
			calls += 1
			return kernels.ChaCha.Otk8(...)
		end
		local prof = profile(INTEGRITY, 4)
		local rx = Frame.NewRx(key(), LANE.R, 64, true)
		rx.Last = 3 * 2 ^ 32 - 7
		local took = {}
		for seq = 3 * 2 ^ 32 - 6, 3 * 2 ^ 32 + 2 do
			local f = sealAt(kernels, LANE.R, seq, prof, false, 0, 0, payload(9))
			local next = Frame.Next(counted, rx, 4, f, buffer.len(f), false)
			table.insert(took, next)
			expect(if next then OK else (receive(counted, rx, prof, false, 0, f))).toBe(OK)
		end
		-- The last two frames reuse the block that Open builds.
		expect(took).toEqual({ true, true, true, true, true, true, false, true, true })
		expect(calls).toBe(3)
	end)
end)
