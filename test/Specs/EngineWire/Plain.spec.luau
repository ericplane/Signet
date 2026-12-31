--!nonstrict
-- Mode Off uses Wire/Plain before any security module loads. Compare its results with
-- the linked implementation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Signet = Fixtures.Signet
local Const = require(Signet.Core.Const)
local CryptoLink = require(Signet.Core.CryptoLink)
local Plain = require(Signet.Wire.Plain)
local Nonce = require(Signet.Core.Nonce)
local Native = require(Signet.Core.Native)
local Handshake = require(Signet.Wire.Handshake)

local OFF = { Mode = Const.Mode.Off, TagBytes = 4, Blake3 = false }
local SIGNED = { Mode = Const.Mode.Integrity, TagBytes = 4, Blake3 = false }

-- Generate deterministic bytes independently of the code under test.
local function bytes(n: number, seed: number): buffer
	local b = buffer.create(n)
	local x = seed
	for i = 0, n - 1 do
		x = (x * 1103515245 + 12345) % 2147483648
		buffer.writeu8(b, i, x // 65536 % 256)
	end
	return b
end

local function hex(b: buffer): string
	return Fixtures.Hex(b)
end

-- Jest cannot compare buffers directly, so represent each transmit or receive key in
-- hex.
local function state(s: any): any
	local out = table.clone(s)
	out.Key = hex(s.Key)
	if out.Ring ~= nil then
		out.Ring = table.clone(s.Ring)
	end
	return out
end

-- Each spec has its own module registry. Keep the crypto modules unloaded until this
-- block runs.
describe("Core/CryptoLink", function()
	it("starts with Wire/Plain's functions, and Load writes Security/Frame's into the same table and keys", function()
		expect(CryptoLink.Loaded()).toBe(false)
		local slot = CryptoLink.Frame
		local before = {}
		for key, fn in slot do
			table.insert(before, key)
			expect(fn).toBe((Plain :: any)[key])
		end
		table.sort(before)
		local heard = {}
		CryptoLink.On(function(modules)
			table.insert(heard, modules)
		end)
		expect(#heard).toBe(0)

		local modules = CryptoLink.Load()
		local Frame = require(Signet.Security.Frame)
		expect(CryptoLink.Loaded()).toBe(true)
		expect(heard).toEqual({ modules })
		expect(modules.Frame).toBe(Frame)
		expect(modules.KeySchedule).toBe(require(Signet.Security.KeySchedule))
		expect(modules.X25519).toBe(require(Signet.Security.X25519))
		expect(modules.Drbg).toBe(require(Signet.Security.Drbg))
		expect(modules.Select).toBe(require(Signet.Security.Select))
		expect(CryptoLink.Frame).toBe(slot)
		local after = {}
		for key, fn in slot do
			table.insert(after, key)
			expect(fn).toBe((Frame :: any)[key])
		end
		table.sort(after)
		expect(after).toEqual(before)
		for key, value in Frame do
			if type(value) == "function" then
				expect(slot[key]).toBe(value)
			end
		end
		expect(CryptoLink.Load()).toBe(modules)
		local late = nil
		CryptoLink.On(function(m)
			late = m
		end)
		expect(late).toBe(modules)
	end)

	it("a listener's failing require leaves nothing linked, and a retry fails the same way", function()
		-- Remove Security/Decoy from a package copy. Gate's listener requires it after
		-- Load links the other modules.
		local copy = Signet:Clone()
		copy.Name = "SignetNoDecoy"
		copy.Security.Decoy:Destroy()
		copy.Parent = Signet.Parent
		local link = require(copy.Core.CryptoLink)
		local plain = require(copy.Wire.Plain)
		require(copy.Gate.Gate)
		for _ = 1, 2 do
			local ok, problem = pcall(link.Load)
			expect(ok).toBe(false)
			expect(string.find(tostring(problem), "Decoy", 1, true) ~= nil).toBe(true)
			expect(link.Loaded()).toBe(false)
			for key, fn in link.Frame do
				-- A failed load must leave every Mode Off function intact.
				expect(fn).toBe((plain :: any)[key])
			end
		end
		copy:Destroy()
	end)

	it("Ensure gives a runtime its crypto state once, with the kernel a test forced", function()
		local rt = {
			Clock = { Cpu = os.clock },
			Entropy = {
				Seed = function()
					return bytes(64, 3)
				end,
			},
			Host = {},
			_Kernel = "Lazy",
		}
		local crypto = CryptoLink.Ensure(rt)
		expect(crypto).toBe(rt.Crypto)
		expect(crypto.Kernel).toBe("Lazy")
		expect(crypto.SelfTest.Ok).toBe(true)
		expect(CryptoLink.Ensure(rt)).toBe(crypto)
	end)
end)

describe("Wire/Plain is Security/Frame in Mode Off", function()
	local Frame = require(Signet.Security.Frame)

	-- Prefix 1 supplies the epoch byte on unsigned B and V frames in Integrity with
	-- PlainS2C.
	it("seals the same bytes and advances the same sequence, past the seq16 wrap", function()
		local src = bytes(200, 11)
		for _, prefix in { 0, 1 } do
			for _, dgram in { false, true } do
				local a, b = Frame.NewTx(buffer.create(32), 2), Plain.NewTx(buffer.create(32), 2)
				expect(state(b)).toEqual(state(a))
				for round = 1, 3 do
					for len = 0, 120, 13 do
						local fa = Frame.Seal(nil, a, OFF, dgram, prefix, 0x80 + round, src, round, len)
						local fb = Plain.Seal(nil, b, OFF, dgram, prefix, 0x80 + round, src, round, len)
						expect(hex(fb)).toBe(hex(fa))
						expect(buffer.len(fa)).toBe(len + Frame.Overhead(OFF, dgram, prefix))
						expect(b.Seq).toBe(a.Seq)
					end
				end
				a.Seq, b.Seq = 65534, 65534
				for _ = 1, 4 do
					expect(hex(Plain.Seal(nil, b, OFF, dgram, prefix, 7, src, 0, 9))).toBe(
						hex(Frame.Seal(nil, a, OFF, dgram, prefix, 7, src, 0, 9))
					)
				end
			end
		end
	end)

	it("writes over a spare of the frame's exact size and leaves any other alone", function()
		local src = bytes(80, 12)
		for _, Sealer in { Plain, Frame } do
			for _, prefix in { 0, 1 } do
				for _, dgram in { false, true } do
					local tx = Plain.NewTx(buffer.create(32), 2)
					local size = 60 + Plain.Overhead(OFF, dgram, prefix)
					for _, other in { -1, 0, 1, 40 } do
						local spare = bytes(size + other, 13)
						local before = hex(spare)
						local f = Sealer.Seal(nil, tx, OFF, dgram, prefix, 7, src, 5, 60, spare)
						tx.Seq -= if dgram then 1 else 0
						local fresh = Sealer.Seal(nil, tx, OFF, dgram, prefix, 7, src, 5, 60)
						expect(hex(f)).toBe(hex(fresh))
						expect(f == spare).toBe(other == 0)
						if other ~= 0 then
							expect(hex(spare)).toBe(before)
						end
					end
				end
			end
		end
	end)

	it("checks and opens every frame the same way, with the same replay state after each", function()
		for _, prefix in { 0, 1 } do
			for _, dgram in { false, true } do
				local ra, rb = Frame.NewRx(buffer.create(32), 2, 64), Plain.NewRx(buffer.create(32), 2, 64)
				expect(state(rb)).toEqual(state(ra))
				-- Mix ordered, repeated and reordered frames with sequences far behind
				-- and ahead of the window. Include a seq16 wrap and short frames.
				local seqs = { 1, 2, 2, 5, 3, 4, 4, 70, 6, 200, 199, 135, 65535, 65536, 65537, 1, 65600 }
				for i, seq in seqs do
					local f = buffer.create(prefix + 2 + (i % 5))
					buffer.writeu16(f, prefix, seq % 65536)
					for _, frame in { f, buffer.create(prefix + 1), buffer.create(1), buffer.create(0) } do
						local sa, qa = Frame.Check(ra, OFF, dgram, prefix, frame)
						local sb, qb = Plain.Check(rb, OFF, dgram, prefix, frame)
						expect({ sb, qb }).toEqual({ sa, qa })
						if sa == Const.Frame.Ok then
							expect({ Plain.Open(nil, rb, OFF, dgram, prefix, frame, qb) }).toEqual({
								Frame.Open(nil, ra, OFF, dgram, prefix, frame, qa),
							})
						end
						expect(state(rb)).toEqual(state(ra))
					end
				end
			end
		end
	end)

	it("takes any first number without a tag (a new client, a server that has sent for long)", function()
		for _, Sealer in { Plain, Frame } do
			local rx = Sealer.NewRx(buffer.create(32), 2, 64)
			for _, seq in { 40000, 40001, 65537 } do
				local f = buffer.create(4)
				buffer.writeu16(f, 0, seq % 65536)
				expect({ Sealer.Check(rx, OFF, true, 0, f) }).toEqual({ Const.Frame.Ok, seq })
				Sealer.Open(nil, rx, OFF, true, 0, f, seq)
			end
			local signed = Sealer.NewRx(buffer.create(32), 2, 64)
			local f = buffer.create(12)
			buffer.writeu16(f, 0, 40000)
			expect((Sealer.Check(signed, SIGNED, true, 0, f))).toBe(Const.Frame.Old)
		end
	end)

	it("agrees on Overhead, Reconstruct, UsesBlake3, DecoyOpens and the signed Check (which needs no key)", function()
		local hybrid = { Mode = Const.Mode.Integrity, TagBytes = 8, Blake3 = true }
		for _, profile in { OFF, SIGNED, hybrid } do
			for _, dgram in { false, true } do
				for _, prefix in { 0, 1 } do
					expect(Plain.Overhead(profile, dgram, prefix)).toBe(Frame.Overhead(profile, dgram, prefix))
					for _, len in { 0, 100, Const.Wire.Blake3MinPayload - 1, Const.Wire.Blake3MinPayload } do
						expect(Plain.UsesBlake3(profile, prefix, len)).toBe(Frame.UsesBlake3(profile, prefix, len))
					end
				end
			end
		end
		for _, case in { { 0, 5 }, { 65530, 3 }, { 70000, 65000 }, { 300, 44, 256 }, { 255, 1, 256 } } do
			expect(Plain.Reconstruct(case[1], case[2], case[3])).toBe(Frame.Reconstruct(case[1], case[2], case[3]))
		end
		local rx = Plain.NewRx(buffer.create(32), 1, 64)
		local signed = buffer.create(12)
		buffer.writeu8(signed, 1, 3)
		for _, skipped in { nil, 0, 5 } do
			expect({ Plain.Check(rx, SIGNED, false, 1, signed, skipped) }).toEqual({
				Frame.Check(rx, SIGNED, false, 1, signed, skipped),
			})
		end
		expect((Plain.Check(rx, SIGNED, true, 0, buffer.create(3)))).toBe(Const.Frame.Short)
		expect(Plain.DecoyOpens(nil, rx, OFF, false, 0, signed, 1)).toBe(false)
		expect(Frame.DecoyOpens(nil, rx, OFF, false, 0, signed, 1)).toBe(false)
		expect(function()
			Plain.NewRx(buffer.create(32), 1, 0)
		end).toThrow("window must be a positive integer")
	end)

	it("Reconstruct finds every number less than half the span behind and up to half the span ahead", function()
		for _, span in { 256, 65536 } do
			for _, ref in { 1, 127, 128, 129, 255, 256, 257, 32767, 32768, 65535, 65536, 65537, 1000000 } do
				for _, ahead in { 1 - span // 2, -1, 0, 1, span // 2 - 1, span // 2 } do
					local seq = ref + ahead
					expect(Plain.Reconstruct(ref, seq % span, if span == 256 then 256 else nil)).toBe(seq)
				end
			end
		end
	end)

	it("refuses whatever needs a key: the crypto modules load before any signed frame", function()
		local tx = Plain.NewTx(buffer.create(32), 1)
		local rx = Plain.NewRx(buffer.create(32), 1, 64)
		local f = buffer.create(16)
		for name, call in
			{
				Seal = function()
					Plain.Seal(nil, tx, SIGNED, false, 0, 0, f, 0, 4)
				end,
				Open = function()
					Plain.Open(nil, rx, SIGNED, false, 0, f, 1)
				end,
				DecoyOpens = function()
					Plain.DecoyOpens(nil, rx, SIGNED, false, 0, f, 1)
				end,
				SealRegion = function()
					Plain.SealRegion(nil, buffer.create(32), 3, 1, 4, f, 0, 4)
				end,
				OpenRegion = function()
					Plain.OpenRegion(nil, buffer.create(32), 3, 1, 4, f, 0, 4)
				end,
				Decoy = function()
					Plain.Decoy(nil, buffer.create(32))
				end,
				Hide = function()
					Plain.Hide(tx, buffer.create(32))
				end,
			}
		do
			expect(call).toThrow(`Frame.{name} needs the crypto modules`)
		end
		expect(tx.Seq).toBe(0)
	end)

	it("gives every Mode Off session and epoch one frozen set of zero keys", function()
		local a, b = Plain.SessionKeys(), Plain.SessionKeys()
		expect(a).toBe(b)
		expect(table.isfrozen(a)).toBe(true)
		for _, name in { "C2S_R", "C2S_U", "S2C_R", "S2C_U", "S2C_H" } do
			expect(hex(a[name])).toBe(string.rep("00", 32))
		end
		expect(hex(a.IdsC2S)).toBe(string.rep("00", 16))
		expect(hex(a.IdsS2C)).toBe(string.rep("00", 16))
		expect(a.Master).toBe(nil)
		-- Clearing Master after installation is the only write the shared table
		-- permits.
		a.Master = nil
		expect(function()
			a.Master = buffer.create(32)
		end).toThrow("read-only")
		expect(function()
			a.C2S_R = buffer.create(32)
		end).toThrow("readonly")
		-- Off never generates or reads a group key, so G stays zero regardless of the
		-- REKEY payload.
		local g = bytes(32, 5)
		local keys = Plain.GroupKeys(1, g)
		expect(keys).toBe(Plain.GroupKeys(1))
		expect(table.isfrozen(keys)).toBe(true)
		expect(keys.Epoch).toBe(1)
		expect(hex(keys.G)).toBe(string.rep("00", 32))
		expect(hex(keys.B)).toBe(string.rep("00", 32))
		expect(keys.G).toBe(a.C2S_R)
		expect(buffer.len(keys.Perm)).toBe(16)
		local seven = Plain.GroupKeys(7, g)
		expect(seven.Epoch).toBe(7)
		expect(seven.G).toBe(keys.G)
		expect(table.isfrozen(seven)).toBe(true)
		expect(hex(g)).never.toBe(string.rep("00", 32))
		expect(function()
			Plain.GroupKeys(0, g)
		end).toThrow("epoch must be 1..255")
		expect(function()
			Plain.GroupKeys(1, buffer.create(16))
		end).toThrow("G must be 32 bytes")
	end)
end)

describe("crypto-free mirrors", function()
	it("Handshake.CanonicalKey is X25519.IsCanonical", function()
		local X25519 = require(Signet.Security.X25519)
		local cases: { buffer } = {}
		local function key(fill: number, top: number, low: number?): buffer
			local b = buffer.create(32)
			buffer.fill(b, 0, fill, 32)
			buffer.writeu8(b, 31, top)
			if low ~= nil then
				buffer.writeu8(b, 0, low)
			end
			return b
		end
		-- Test both sides of p = 2^255 - 19, bit 255, all zeroes and all ones.
		for _, low in { 0x00, 0xEB, 0xEC, 0xED, 0xEE, 0xFF } do
			table.insert(cases, key(0xFF, 0x7F, low))
		end
		table.insert(cases, key(0, 0x80))
		table.insert(cases, key(0, 0))
		table.insert(cases, key(0xFF, 0xFF))
		table.insert(cases, key(0xFE, 0x7F))
		for i = 1, 500 do
			table.insert(cases, bytes(32, i))
		end
		for _, b in cases do
			expect(Handshake.CanonicalKey(b, 0)).toBe(X25519.IsCanonical(b, 0))
		end
		local wide = bytes(40, 9)
		for off = -1, 9 do
			expect(Handshake.CanonicalKey(wide, off)).toBe(X25519.IsCanonical(wide, off))
		end
		for _, bad in { "key", 12, nil } do
			expect(Handshake.CanonicalKey(bad :: any, 0)).toBe(false)
			expect(X25519.IsCanonical(bad :: any, 0)).toBe(false)
		end
	end)

	it("Const.SelfTestFlags is Security/Select.Flags", function()
		expect(Const.SelfTestFlags).toEqual(require(Signet.Security.Select).Flags)
	end)
end)

describe("Core/Nonce", function()
	it("streams the same bytes for a seed and different bytes for another seed and every draw", function()
		local a, b, c = Nonce.New(bytes(64, 1)), Nonce.New(bytes(64, 1)), Nonce.New(bytes(64, 2))
		local seen = {}
		for _ = 1, 50 do
			local x, y, z = Nonce.StreamBytes(a, 16), Nonce.StreamBytes(b, 16), Nonce.StreamBytes(c, 16)
			expect(hex(x)).toBe(hex(y))
			expect(hex(x)).never.toBe(hex(z))
			expect(seen[hex(x)]).toBeNil()
			seen[hex(x)] = true
		end
		expect(buffer.len(Nonce.StreamBytes(a, 7))).toBe(7)
		expect(buffer.len(Nonce.StreamBytes(a, 0))).toBe(0)
		-- Changing any one seed byte must change the stream.
		local seed = bytes(64, 1)
		buffer.writeu8(seed, 63, (buffer.readu8(seed, 63) + 1) % 256)
		expect(hex(Nonce.StreamBytes(Nonce.New(seed), 16))).never.toBe(
			hex(Nonce.StreamBytes(Nonce.New(bytes(64, 1)), 16))
		)
		expect(hex(Nonce.StreamBytes(Nonce.New(buffer.create(32)), 16))).never.toBe(string.rep("00", 16))
	end)

	it("draws from the runtime's DRBG once it has crypto state, else from its own stream", function()
		local Drbg = require(Signet.Security.Drbg)
		local seeds = 0
		local rt: any = {
			Entropy = {
				Seed = function()
					seeds += 1
					return bytes(64, 21)
				end,
			},
		}
		local first = Nonce.Bytes(rt, 8)
		expect(hex(first)).toBe(hex(Nonce.StreamBytes(Nonce.New(bytes(64, 21)), 8)))
		Nonce.Bytes(rt, 8)
		Nonce.U32(rt)
		expect(seeds).toBe(1) -- one seed per runtime
		rt.Crypto = { Drbg = Drbg.New(bytes(64, 4)) }
		local twin = Drbg.New(bytes(64, 4))
		expect(hex(Nonce.Bytes(rt, 16))).toBe(hex(Drbg.Bytes(twin, 16)))
		expect(Nonce.U32(rt)).toBe(Drbg.U32(twin))
	end)

	it("refuses a short seed, as the DRBG does", function()
		local rt: any = {
			Entropy = {
				Seed = function()
					return buffer.create(16)
				end,
			},
		}
		expect(function()
			Nonce.Bytes(rt, 8)
		end).toThrow("the entropy seed must be at least 32 bytes, got 16 bytes")
	end)
end)

describe("Core/Native", function()
	it("times ChaChaLazy.Probe's loop: both probes compute what it computes", function()
		local ChaChaLazy = require(Signet.Security.ChaChaLazy)
		for _, n in { 1, 24, 97 } do
			expect(Native.PlainProbe(n)).toBe(ChaChaLazy.Probe(n))
			expect(Native.NativeProbe(n)).toBe(ChaChaLazy.Probe(n))
		end
	end)

	it("answers from the crypto kernel, else the kernel a test forced, else the memoized probe", function()
		expect(Native.Interpreted({ Crypto = { Kernel = "Lazy" } })).toBe(true)
		expect(Native.Interpreted({ Crypto = { Kernel = "Bor" } })).toBe(false)
		expect(Native.Interpreted({ _Kernel = "Bor" })).toBe(false)
		expect(Native.Interpreted({ _Kernel = "Lazy" })).toBe(true)
		Native._ResetMemo()
		local reads = 0
		local function cpu(): number
			reads += 1
			return os.clock()
		end
		local detection = Native.Detect(cpu)
		expect(type(detection.Ratio)).toBe("number")
		expect(detection.Interpreted).toBe(detection.Ratio < 1.6)
		expect(reads > 0).toBe(true)
		local before = reads
		expect(Native.Detect(cpu)).toBe(detection)
		expect(reads).toBe(before)
		expect(Native.Interpreted({ Clock = { Cpu = cpu } })).toBe(detection.Interpreted)
		-- A stopped clock measures zero for both runs. Only a positive time for the
		-- plain run could establish a speedup.
		Native._ResetMemo()
		expect(Native.Detect(function()
			return 0
		end).Ratio).toBe(1)
		Native._ResetMemo()
	end)
end)
