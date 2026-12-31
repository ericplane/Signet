--!strict
-- Scripted clocks and faulty kernels exercise selection and startup self-tests.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach

local Select = require(ReplicatedStorage.Packages.Signet.Security.Select)
local Poly1305 = require(ReplicatedStorage.Packages.Signet.Security.Poly1305)
local ChaChaLazy = require(ReplicatedStorage.Packages.Signet.Security.ChaChaLazy)
local ChaChaBor = require(ReplicatedStorage.Packages.Signet.Security.ChaChaBor)
local Blake2sLazy = require(ReplicatedStorage.Packages.Signet.Security.Blake2sLazy)
local Drbg = require(ReplicatedStorage.Packages.Signet.Security.Drbg)
local X25519 = require(ReplicatedStorage.Packages.Signet.Security.X25519)
local PlatformRoblox = require(ReplicatedStorage.Packages.Signet.Platform.Roblox)

local TELEMETRY_BITS = Select.Flags.NotNearest
	+ Select.Flags.FusedMod
	+ Select.Flags.FlushToZero
	+ Select.Flags.SaturatingU32

local function fakeRuntime(): any
	return {
		Clock = { Cpu = os.clock },
		Entropy = {
			Seed = function(): buffer
				return Util.Bytes(64, 42)
			end,
		},
	}
end

-- The clock assigns a cost to each probe and can reverse the ranking
-- partway through detection.
local function scriptedClock(
	lazyCost: number,
	borCost: number,
	switchAfter: number?,
	laterLazyCost: number?
): () -> number
	local now, calls = 0, 0
	return function(): number
		calls += 1
		local phase = (calls - 1) % 4
		if phase == 1 then
			now += if switchAfter and calls > switchAfter then laterLazyCost :: number else lazyCost
		elseif phase == 3 then
			now += borCost
		end
		return now
	end
end

local BrokenPoly = {
	Tag = function(): (number, number, number, number)
		return 0, 0, 0, 0
	end,
}

afterEach(function()
	Select._ResetMemo()
end)

describe("Select.Detect", function()
	it("chooses Bor when the --!native probe is at least 1.6x faster, Lazy otherwise", function()
		Select._ResetMemo()
		local fast = Select.Detect(scriptedClock(4, 1))
		expect(fast.Kernel).toBe("Bor")
		expect(fast.Ratio).toBe(4)
		Select._ResetMemo()
		local slow = Select.Detect(scriptedClock(1.5, 1))
		expect(slow.Kernel).toBe("Lazy")
		expect(slow.Ratio).toBe(1.5)
	end)

	it("re-measures a borderline reading and keeps the smaller ratio", function()
		Select._ResetMemo()
		local noisy = Select.Detect(scriptedClock(2, 1, 20, 1.25))
		expect(noisy.Kernel).toBe("Lazy")
		expect(noisy.Ratio).toBe(1.25)
		Select._ResetMemo()
		local steady = Select.Detect(scriptedClock(2, 1))
		expect(steady.Kernel).toBe("Bor")
		expect(steady.Ratio).toBe(2)
	end)

	it("is memoised per VM", function()
		Select._ResetMemo()
		local first = Select.Detect(scriptedClock(4, 1))
		expect(Select.Detect(scriptedClock(1, 1))).toBe(first)
	end)

	it("survives a clock that cannot resolve the probe (never divides by zero)", function()
		Select._ResetMemo()
		local result = Select.Detect(function()
			return 0
		end)
		expect(result.Kernel).toBe("Lazy")
		expect(result.Ratio).toBe(1)
	end)

	it("measures a real ratio with the real clock", function()
		Select._ResetMemo()
		local result = Select.Detect(os.clock)
		expect(result.Ratio > 0).toBe(true)
		expect(result.Kernel == "Lazy" or result.Kernel == "Bor").toBe(true)
	end)
end)

describe("Select.Kernels", function()
	it("returns the frozen kernel tables of each kind", function()
		local lazy, bor = Select.Kernels("Lazy"), Select.Kernels("Bor")
		expect(lazy.ChaCha).toBe(ChaChaLazy)
		expect(lazy.Blake2s).toBe(Blake2sLazy)
		expect(lazy.Poly1305).toBe(Poly1305.Lazy)
		expect(bor.ChaCha).toBe(ChaChaBor)
		expect(bor.Poly1305).toBe(Poly1305.Bor)
		expect(table.isfrozen(lazy)).toBe(true)
		expect(function()
			Select.Kernels("Fast" :: any)
		end).toThrow("Signet: ")
	end)

	it("orders MAC fallbacks: own variant, sibling, then the radix-2^22 kernel", function()
		local crypto: any = { Kernel = "Bor", Poly1305 = Poly1305.Bor }
		expect(Select.NextMac(crypto)).toBe(Poly1305.Lazy)
		crypto.Poly1305 = Poly1305.Lazy
		expect(Select.NextMac(crypto)).toBe(Poly1305.Fallback)
		crypto.Poly1305 = Poly1305.Fallback
		expect(Select.NextMac(crypto)).toBeNil()
		local lazy: any = { Kernel = "Lazy", Poly1305 = Poly1305.Lazy }
		expect(Select.NextMac(lazy)).toBe(Poly1305.Bor)
		lazy.Poly1305 = BrokenPoly
		expect(Select.NextMac(lazy)).toBe(Poly1305.Lazy)
	end)
end)

describe("Select.Init", function()
	for _, kind in { "Lazy", "Bor" } do
		it(`builds rt.Crypto with the forced {kind} kernels, a passing self-test and a seeded DRBG`, function()
			local rt = fakeRuntime()
			Select.Init(rt, kind :: any)
			local crypto = rt.Crypto
			expect(crypto.Kernel).toBe(kind)
			expect(crypto.ChaCha).toBe(Select.Kernels(kind :: any).ChaCha)
			expect(crypto.Blake2s).toBe(Select.Kernels(kind :: any).Blake2s)
			expect(crypto.Poly1305).toBe(Select.Kernels(kind :: any).Poly1305)
			expect(crypto.Ratio > 0).toBe(true)
			expect(crypto.SelfTest.Ok).toBe(true)
			expect(crypto.SelfTest.Mac).toBe(kind)
			expect(bit32.band(crypto.SelfTest.Flags, bit32.bnot(TELEMETRY_BITS))).toBe(0)
			-- A simulation gives rt.Entropy.Seed() a repeatable result, so the selected
			-- kernels must produce the same DRBG bytes as the reference.
			local expected = Drbg.New(Util.Bytes(64, 42), nil)
			expect(Util.Hex(Drbg.Bytes(crypto.Drbg, 32))).toBe(Util.Hex(Drbg.Bytes(expected, 32)))
		end)
	end

	it("refuses an entropy seed under 32 bytes instead of keying the DRBG with it (fail closed)", function()
		for _, seed in { buffer.create(31), buffer.create(0), "not a buffer" :: any } do
			local rt = fakeRuntime()
			rt.Entropy.Seed = function()
				return seed
			end
			local ok, err = pcall(Select.Init, rt, "Lazy")
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("the entropy seed must be at least 32 bytes")
			expect(rt.Crypto).toBeNil()
		end
		local rt = fakeRuntime()
		rt.Entropy.Seed = function()
			return Util.Bytes(32, 7)
		end
		Select.Init(rt, "Lazy")
		expect(rt.Crypto).never.toBeNil()
	end)

	it("uses the detector when no kind is forced, and memoises the self-test per kind", function()
		local a, b = fakeRuntime(), fakeRuntime()
		Select.Init(a)
		Select.Init(b)
		expect(a.Crypto.Kernel).toBe(Select.Detect(os.clock).Kernel)
		expect(a.Crypto.SelfTest).toBe(b.Crypto.SelfTest)
		expect(a.Crypto.Drbg).never.toBe(b.Crypto.Drbg)
	end)

	it("adopts Host.Blake3 as rt.Crypto.Blake3 only when its KAT passes, never throwing", function()
		local hash = PlatformRoblox.Blake3() :: (buffer) -> buffer
		expect(Select.Blake3Kat(hash)).toBe(true)
		local function withHost(blake3: any): any
			local rt = fakeRuntime()
			rt.Host = { Blake3 = blake3 }
			Select.Init(rt, "Lazy")
			return rt.Crypto
		end
		expect(withHost(hash).Blake3).toBe(hash)
		expect(fakeRuntime().Crypto).toBeNil()
		local noHost = fakeRuntime()
		Select.Init(noHost, "Lazy")
		expect(noHost.Crypto.Blake3).toBeNil()
		expect(withHost(nil).Blake3).toBeNil()
		local wrong = function(b: buffer): buffer
			local d = hash(b)
			buffer.writeu8(d, 31, bit32.bxor(buffer.readu8(d, 31), 1)) -- change one digest bit
			return d
		end
		expect(withHost(wrong).Blake3).toBeNil()
		local calls = 0
		local outerWrong = function(b: buffer): buffer
			calls += 1
			return if calls % 2 == 0 then buffer.create(32) else hash(b)
		end
		expect(withHost(outerWrong).Blake3).toBeNil()
		expect(withHost(function(): buffer
			error("simulated EncodingService fault")
		end).Blake3).toBeNil()
		expect(withHost(function(): any
			return "not a buffer"
		end).Blake3).toBeNil()
		expect(withHost(function(): buffer
			return buffer.create(4)
		end).Blake3).toBeNil()
		expect(withHost({}).Blake3).toBeNil()
		expect(Select.Blake3Kat(nil)).toBe(false)
	end)

	it("its Blake3 KAT reaches the engine's multi-chunk path: a hash wrong only there is refused", function()
		-- The long vector exercises Blake3 across chunk and SIMD batch boundaries.
		local hash = PlatformRoblox.Blake3() :: (buffer) -> buffer
		local function wrongFrom(len: number): (buffer) -> buffer
			return function(b: buffer): buffer
				local d = hash(b)
				if buffer.len(b) >= len then
					buffer.writeu8(d, 0, bit32.bxor(buffer.readu8(d, 0), 1))
				end
				return d
			end
		end
		expect(Select.Blake3Kat(wrongFrom(math.huge))).toBe(true)
		for _, len in { 1025, 2 * 1024, 4 * 1024, 8 * 1024, 16 * 1024 } do
			expect(Select.Blake3Kat(wrongFrom(len))).toBe(false)
			local rt = fakeRuntime()
			rt.Host = { Blake3 = wrongFrom(len) }
			Select.Init(rt, "Lazy")
			expect(rt.Crypto.Blake3).toBeNil()
		end
	end)

	it("rejects an unknown forced kind", function()
		expect(function()
			Select.Init(fakeRuntime(), "Turbo" :: any)
		end).toThrow("Signet: ")
	end)
end)

describe("Select.SelfTest", function()
	it("passes on both kinds and reports the device's float environment as telemetry", function()
		for _, kind in { "Lazy", "Bor" } do
			local result = Select.SelfTest(Select.Kernels(kind :: any), { Cpu = os.clock })
			expect(result.Ok).toBe(true)
			expect(result.ChaCha and result.HChaCha and result.Blake2s and result.Field).toBe(true)
			expect(result.Mac).toBe(kind)
			expect(result.X25519).toBeNil()
			expect(result.Micros >= 0).toBe(true)
			expect(result.Float.Rounding).toBe("RN")
			expect(type(result.Float.FusedMod)).toBe("boolean")
		end
	end)

	it("runs the full X25519 diagnosis on request", function()
		local result = Select.SelfTest(Select.Kernels("Bor"), { FullX25519 = true })
		expect(result.X25519).toBe(true)
		expect(bit32.band(result.Flags, Select.Flags.X25519Failed)).toBe(0)
	end)

	it("simulated failure: a broken selected Poly1305 falls back to the sibling and sets bit 0", function()
		local kernels: any = table.clone(Select.Kernels("Bor"))
		kernels.Poly1305 = BrokenPoly
		local result = Select.SelfTest(kernels)
		expect(result.Ok).toBe(true)
		expect(result.Mac).toBe("Bor")
		expect(result.MacKernel).toBe(Poly1305.Bor)
		expect(bit32.band(result.Flags, Select.Flags.MacFallback)).toBe(Select.Flags.MacFallback)
	end)

	it("simulated failure: only the radix-2^22 fallback passes", function()
		local result = Select.SelfTest(Select.Kernels("Lazy"), {
			MacCandidates = { BrokenPoly, BrokenPoly, Poly1305.Fallback },
		})
		expect(result.Ok).toBe(true)
		expect(result.Mac).toBe("Fallback")
		expect(bit32.band(result.Flags, Select.Flags.MacFallback)).toBe(Select.Flags.MacFallback)
	end)

	it("simulated failure: no MAC kernel passes (cannot seal; reported, not thrown)", function()
		local result = Select.SelfTest(Select.Kernels("Lazy"), { MacCandidates = { BrokenPoly, BrokenPoly } })
		expect(result.Ok).toBe(false)
		expect(result.Mac).toBeNil()
		expect(result.MacKernel).toBeNil()
		expect(bit32.band(result.Flags, Select.Flags.NoMac)).toBe(Select.Flags.NoMac)
	end)

	it(
		"simulated failure: a short form (Otk8, TagFrame) that differs from its full one counts as a wrong kernel",
		function()
			local wrong: any = table.clone(Select.Kernels("Lazy"))
			wrong.ChaCha = table.clone(ChaChaLazy)
			wrong.ChaCha.Otk8 = function(key: buffer, n0: number, n1: number, n2: number, out: buffer)
				ChaChaLazy.Otk8(key, n0, n1, n2, out)
				-- Change one bit in the last word used from the second half.
				buffer.writeu8(out, 52, bit32.bxor(buffer.readu8(out, 52), 1))
			end
			local result = Select.SelfTest(wrong)
			expect(result.ChaCha).toBe(false)
			expect(result.Ok).toBe(false)
			expect(bit32.band(result.Flags, Select.Flags.ArxFailed)).toBe(Select.Flags.ArxFailed)

			for _, word in { 1, 2 } do
				local kernels: any = table.clone(Select.Kernels("Bor"))
				local poly = table.clone(kernels.Poly1305)
				local real = poly.TagFrame
				poly.TagFrame = function(...: any): (number, number)
					local w0, w1 = real(...)
					return if word == 1 then bit32.bxor(w0, 1) else w0, if word == 2 then bit32.bxor(w1, 1) else w1
				end
				kernels.Poly1305 = poly
				local tag = Select.SelfTest(kernels)
				expect(tag.Ok).toBe(true)
				expect(tag.MacKernel).never.toBe(poly)
				expect(bit32.band(tag.Flags, Select.Flags.MacFallback)).toBe(Select.Flags.MacFallback)
			end
		end
	)

	it("simulated failure: wrong or throwing ARX kernels set bit 7 without throwing", function()
		local wrong: any = table.clone(Select.Kernels("Lazy"))
		wrong.ChaCha = table.clone(ChaChaLazy)
		wrong.ChaCha.Block = function(_key, _keyOff, _counter, _n0, _n1, _n2, out: buffer, outOff: number)
			buffer.fill(out, outOff, 0, 64)
		end
		local result = Select.SelfTest(wrong)
		expect(result.ChaCha).toBe(false)
		expect(result.HChaCha).toBe(true)
		expect(result.Ok).toBe(false)
		expect(bit32.band(result.Flags, Select.Flags.ArxFailed)).toBe(Select.Flags.ArxFailed)

		local throwing: any = table.clone(Select.Kernels("Bor"))
		throwing.Blake2s = {
			Hash = function()
				error("simulated codegen fault")
			end,
		}
		local thrown = Select.SelfTest(throwing)
		expect(thrown.Blake2s).toBe(false)
		expect(thrown.Ok).toBe(false)
		expect(bit32.band(thrown.Flags, Select.Flags.ArxFailed)).toBe(Select.Flags.ArxFailed)
	end)

	it("simulated failure: a broken X25519 field sets bit 2 and keeps sealing usable", function()
		local fakeX25519 = table.clone(X25519) :: any
		fakeX25519.FieldKat = function(out: buffer)
			buffer.fill(out, 0, 0x11, 32)
		end
		fakeX25519.PublicKey = function()
			error("simulated ladder fault")
		end
		local result = Select.SelfTest(Select.Kernels("Lazy"), { X25519 = fakeX25519, FullX25519 = true })
		expect(result.Field).toBe(false)
		expect(result.X25519).toBe(false)
		expect(result.Ok).toBe(true)
		expect(bit32.band(result.Flags, Select.Flags.X25519Failed)).toBe(Select.Flags.X25519Failed)
	end)

	it("exposes the flag bits of the Hello stFlags byte", function()
		expect(Select.Flags.MacFallback).toBe(1)
		expect(Select.Flags.NoMac).toBe(2)
		expect(Select.Flags.X25519Failed).toBe(4)
		expect(Select.Flags.ArxFailed).toBe(128)
		expect(TELEMETRY_BITS).toBe(8 + 16 + 32 + 64)
	end)
end)
