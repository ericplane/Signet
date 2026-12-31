--!optimize 1
--!strict
-- Signet checks the selected crypto kernels against known answers before generating
-- keys.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local ChaChaLazy = require(script.Parent.ChaChaLazy)
local ChaChaBor = require(script.Parent.ChaChaBor)
local Blake2sLazy = require(script.Parent.Blake2sLazy)
local Poly1305 = require(script.Parent.Poly1305)
local X25519 = require(script.Parent.X25519)
local Drbg = require(script.Parent.Drbg)
local Blake3Mac = require(script.Parent.Blake3Mac)

export type Kernels = {
	Kind: "Lazy" | "Bor",
	ChaCha: any, -- ChaChaLazy or ChaChaBor
	-- Both sets use Blake2sLazy. Only joins, DRBG reseeding and tickets need BLAKE2s.
	Blake2s: any,
	Poly1305: any,
}

export type FloatProbe = {
	Rounding: "RN" | "RZ" | "RU" | "RD",
	FusedMod: boolean, -- fused multiply-subtract in modulo
	FlushToZero: boolean, -- subnormal results flushed to zero
	SaturatingU32: boolean, -- saturating float-to-u32 conversion
}

export type SelfTestResult = {
	Ok: boolean, -- success for ARX and at least one MAC
	Flags: number,
	ChaCha: boolean,
	HChaCha: boolean,
	Blake2s: boolean,
	Mac: string?, -- passing variant or nil
	MacKernel: any?,
	Field: boolean,
	X25519: boolean?, -- full diagnostic test only
	Float: FloatProbe, -- telemetry only
	Micros: number, -- microseconds or zero without a clock
}

export type SelfTestOptions = {
	FullX25519: boolean?,
	MacCandidates: { any }?, -- candidate order for tests
	X25519: any?, -- test override
	Cpu: (() -> number)?,
}

export type CryptoState = {
	Kernel: "Lazy" | "Bor",
	Ratio: number,
	ChaCha: any,
	Blake2s: any,
	Drbg: Shapes.Drbg,
	Poly1305: any,
	SelfTest: SelfTestResult,
	Blake3: ((buffer) -> buffer)?, -- host hash after a successful self-test
}

local Select = {}

-- These flags advertise device capabilities. A failed self-test carries no peer
-- violation.
Select.Flags = table.freeze({
	MacFallback = 1, -- fallback MAC in use
	NoMac = 2, -- no usable MAC
	X25519Failed = 4, -- ServerRandom required
	NotNearest = 8,
	FusedMod = 16,
	FlushToZero = 32,
	SaturatingU32 = 64,
	ArxFailed = 128, -- no usable ARX variant
})

local RATIO_THRESHOLD = 1.6
-- Interleaved pairs reduce timing noise. Measure borderline ratios twice.
local PROBE_ITERATIONS = 24
local PROBE_PAIRS = 5
local PROBE_MAX_ITERATIONS = 24 * 256 -- upper limit for a coarse clock
-- For a ratio in [1.6, 4), repeat the measurement and keep the lower reading.
local CONFIRM_BELOW = 4

local KERNELS: { [string]: Kernels } = {
	Lazy = table.freeze({ Kind = "Lazy", ChaCha = ChaChaLazy, Blake2s = Blake2sLazy, Poly1305 = Poly1305.Lazy }),
	Bor = table.freeze({ Kind = "Bor", ChaCha = ChaChaBor, Blake2s = Blake2sLazy, Poly1305 = Poly1305.Bor }),
} :: any

-- All runtimes in a VM share the same probe results.
local detected: { Kernel: "Lazy" | "Bor", Ratio: number }? = nil
local selfTests: { [string]: SelfTestResult } = {}

local function timeProbe(cpu: () -> number, probe: (number) -> number, iterations: number): number
	local t0 = cpu()
	probe(iterations)
	return cpu() - t0
end

-- Compare the best timing for each probe.
local function measureRatio(cpu: () -> number): number
	local iterations = PROBE_ITERATIONS
	while true do
		local lazy, bor = math.huge, math.huge
		-- Interleave runs so host noise affects both probes alike.
		for _ = 1, PROBE_PAIRS do
			lazy = math.min(lazy, timeProbe(cpu, ChaChaLazy.Probe, iterations))
			bor = math.min(bor, timeProbe(cpu, ChaChaBor.Probe, iterations))
		end
		if lazy > 0 and bor > 0 then
			return lazy / bor
		end
		if iterations >= PROBE_MAX_ITERATIONS then
			-- If only the native run is too short to measure, favour it. If the clock
			-- cannot distinguish the runs, treat them as equal.
			return if lazy > 0 then math.huge else 1
		end
		-- A coarse clock can return zero for a short run. Time a longer run before
		-- dividing.
		iterations *= 4
	end
end

--- Caches the result per VM. Both probes must perform the same arithmetic.
function Select.Detect(cpu: () -> number): { Kernel: "Lazy" | "Bor", Ratio: number }
	if detected then
		return detected
	end
	local ratio = measureRatio(cpu)
	if ratio >= RATIO_THRESHOLD and ratio < CONFIRM_BELOW then
		ratio = math.min(ratio, measureRatio(cpu))
	end
	local result = table.freeze({
		Kernel = if ratio >= RATIO_THRESHOLD then "Bor" else "Lazy",
		Ratio = ratio,
	}) :: { Kernel: "Lazy" | "Bor", Ratio: number }
	detected = result
	return result
end

function Select.Kernels(kind: "Lazy" | "Bor"): Kernels
	local k = KERNELS[kind]
	if k == nil then
		error(`Signet: Select.Kernels: kind must be "Lazy" or "Bor", got {tostring(kind)}`, 2)
	end
	return k
end

-- Try the selected carry style first, then its alternative and finally the independent
-- radix-2^22 kernel.
local function macOrder(kind: "Lazy" | "Bor"): { any }
	return if kind == "Bor"
		then { Poly1305.Bor, Poly1305.Lazy, Poly1305.Fallback }
		else { Poly1305.Lazy, Poly1305.Bor, Poly1305.Fallback }
end

--- Offers another MAC implementation before blaming the peer for a failed tag.
function Select.NextMac(crypto: CryptoState): any?
	local order = macOrder(crypto.Kernel)
	local found = false
	for _, variant in order do
		if found then
			return variant
		end
		found = variant == crypto.Poly1305
	end
	return if found then nil else order[1]
end

-- Known answers and self-tests ------------------------------------------------
-- The expected results are fixed. Build the inputs at runtime so the compiler cannot
-- fold the calculations into constants.

local EXPECT = {
	ChaCha8Block1 = "d4cccd346e24968a9bbe43c770ef563968821b21fdf26583f51d9f3ed89eba91"
		.. "2b2ec460c460be062b8ae3604569fdfd0b1312f7705e9d7a33dcbe720d69308c",
	HChaCha20 = "82413b4227b27bfed30e42508a877d73a0f9e4d58a74a853c12ec41326d3ecdc",
	Blake2s256Keyed = "0aaa852dc3d678c170a390ef300205276be91452da6565a9c4ed83954bdfcd6f",
	PolyRfc = "1ae10b594f09e26a7e902ecbd0600691",
	PolyMax = "e516c0317b37a8bb3d0ad75baca857cf",
	X25519Field = "192d21019ba763d30d4688ef70d4fb9372ec4ecb33aa00f8cbef34cb7563db5f",
	X25519Public = "3c58087c24435f33eaa89fc528d5b10c31953d353ee3b3b1e4c9254ad98a814d",
}

local function sequence(n: number, mul: number, add: number): buffer
	local b = buffer.create(n)
	for i = 0, n - 1 do
		buffer.writeu8(b, i, (i * mul + add) % 256)
	end
	return b
end

local function fromHex(h: string): buffer
	local b = buffer.create(#h // 2)
	for i = 0, #h // 2 - 1 do
		buffer.writeu8(b, i, tonumber(string.sub(h, 2 * i + 1, 2 * i + 2), 16) :: number)
	end
	return b
end

local function hex(b: buffer, n: number, off: number?): string
	local t = table.create(n)
	local base = off or 0
	for i = 0, n - 1 do
		t[i + 1] = string.format("%02x", buffer.readu8(b, base + i))
	end
	return table.concat(t)
end

local function filled(n: number, value: number): buffer
	local b = buffer.create(n)
	buffer.fill(b, 0, value, n)
	return b
end

local KAT_KEY = sequence(32, 1, 0)
local KAT_MSG = buffer.create(101)
for i = 0, 63 do
	buffer.writeu8(KAT_MSG, i, i)
end
for i = 0, 36 do
	buffer.writeu8(KAT_MSG, 64 + i, i)
end
local KAT_HCHACHA_IN = fromHex("000000090000004a0000000031415927")
local KAT_RFC_OTK = fromHex("7bac2b252db447af09b67a55a4e955840ae1d6731075d9eb2a9375783ed553ff")
local KAT_RFC_AAD = fromHex("50515253c0c1c2c3c4c5c6c7")
local KAT_RFC_CT = fromHex(
	"d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d63dbea45e8ca9671282fafb69da92728b1a71de"
		.. "0a9e060b2905d6a5b67ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc3ff4def08e"
		.. "4b7a9de576d26586cec64b6116"
)
local KAT_MAX_KEY = filled(32, 0xFF)
local KAT_MAX_AAD = filled(13, 0xFF)
local KAT_MAX_CT = filled(256, 0xFF)
local KAT_SCALAR = sequence(32, 13, 1)

-- Check single-chunk and tree hashing. The 31-chunk input exercises SIMD batch sizes
-- and parent merges.
local EXPECT_BLAKE3 = {
	Inner = "26fd50682d46b816a3593b0387d83deff6299f82d4a1f52f19267ba093e8ca19",
	Outer = "b4167f591e136213db19e5ba109e6786feeaf705b13784527aa41a79ae55c263",
	Long = "62b6960e1a44bcc1eb1a611a8d6235b6b4b78f32e7abc4fb4c6cdcce94895c47",
}
local KAT_B3_LONG = 31744
local KAT_B3_SEQ = 2 * 4294967296 + 1001
-- Blake3Mac uses the same scratch layout on each run. The key comes first, followed by
-- the bytes Digest writes.
local KAT_B3_M = buffer.create(73)
buffer.copy(KAT_B3_M, 0, sequence(32, 7, 3), 0, 32)
local KAT_B3_FRAME = buffer.create(1006)
buffer.writeu16(KAT_B3_FRAME, 0, 1001)
for i = 0, 999 do
	buffer.writeu8(KAT_B3_FRAME, 2 + i, i % 251)
end

local function chachaKat(chacha: any): boolean
	local out = buffer.create(64)
	-- Read nonce bytes 00..0b from the key buffer to keep them out of literals.
	local n0, n1, n2 = buffer.readu32(KAT_KEY, 0), buffer.readu32(KAT_KEY, 4), buffer.readu32(KAT_KEY, 8)
	chacha.Block(KAT_KEY, 0, 1, n0, n1, n2, out, 0, 8)
	if hex(out, 64) ~= EXPECT.ChaCha8Block1 then
		return false
	end
	local otk8: ((buffer, number, number, number, buffer) -> ())? = chacha.Otk8
	if otk8 ~= nil then
		local ref, got = buffer.create(64), buffer.create(64)
		chacha.Block(KAT_KEY, 0, 0, n0, n1, n2, ref, 0, 8)
		otk8(KAT_KEY, n0, n1, n2, got)
		for off = 0, 56, 4 do
			if buffer.readu32(got, off) ~= buffer.readu32(ref, off) then
				return false
			end
		end
	end
	return true
end

local function hchachaKat(chacha: any): boolean
	local out = buffer.create(32)
	chacha.HChaCha(KAT_KEY, 0, KAT_HCHACHA_IN, 0, out, 0, 20)
	return hex(out, 32) == EXPECT.HChaCha20
end

local function blake2sKat(blake2s: any): boolean
	local out = buffer.create(32)
	blake2s.Hash(KAT_KEY, 32, KAT_MSG, 0, 101, 32, out, 0)
	return hex(out, 32) == EXPECT.Blake2s256Keyed
end

local function tagHex(poly: any, otk: buffer, aad: buffer, ct: buffer): string
	local w0, w1, w2, w3 = poly.Tag(otk, 0, aad, 0, buffer.len(aad), ct, 0, buffer.len(ct), true)
	local out = buffer.create(16)
	buffer.writeu32(out, 0, w0)
	buffer.writeu32(out, 4, w1)
	buffer.writeu32(out, 8, w2)
	buffer.writeu32(out, 12, w3)
	return hex(out, 16)
end

-- Check the RFC vector and accumulators at maximum magnitude.
local function polyKat(poly: any): boolean
	if
		tagHex(poly, KAT_RFC_OTK, KAT_RFC_AAD, KAT_RFC_CT) ~= EXPECT.PolyRfc
		or tagHex(poly, KAT_MAX_KEY, KAT_MAX_AAD, KAT_MAX_CT) ~= EXPECT.PolyMax
	then
		return false
	end
	local tagFrame: ((buffer, number, buffer, number, number, boolean) -> (number, number))? = poly.TagFrame
	if tagFrame ~= nil then
		local w0, w1 = poly.Tag(KAT_MAX_KEY, 0, nil, 0, 0, KAT_MAX_CT, 0, 256, true)
		local f0, f1 = tagFrame(KAT_MAX_KEY, 0, KAT_MAX_CT, 0, 256, true)
		local s0 = tagFrame(KAT_MAX_KEY, 0, KAT_MAX_CT, 0, 256, false)
		if f0 ~= w0 or f1 ~= w1 or s0 ~= w0 then
			return false
		end
	end
	return true
end

-- Operands come from a table so the compiler cannot fold them.
local PROBE_VALUES = { 1, 2 ^ -53, 3 * 2 ^ -54, 2 ^ 60, 3, 2 ^ -1022, 2 ^ 64, 0.5 }

--- Reports floating-point behaviour for telemetry only. The kernels use exact
--- arithmetic, so these results do not decide whether they pass.
function Select.ProbeFloat(): FloatProbe
	local v = PROBE_VALUES
	local one, half, threeQuarter = v[1], v[2], v[3]
	-- Only rounding up moves 1 + 2^-53 away from 1. Only rounding down moves its
	-- negative away from -1.
	local up = (one + half) ~= one
	local down = (-one - half) ~= -one
	-- At 1 plus 0.75 ulp, RN and RU round up while RZ and RD do not.
	local near = (one + threeQuarter) ~= one
	local rounding: "RN" | "RZ" | "RU" | "RD" = if up then "RU" elseif down then "RD" elseif near then "RN" else "RZ"
	return {
		Rounding = rounding,
		-- For 2^60 % 3, separate multiplication and subtraction give zero. A fused
		-- multiply-subtract gives 64.
		FusedMod = v[4] % v[5] ~= 0,
		FlushToZero = v[6] * v[8] == 0,
		SaturatingU32 = bit32.bor(v[7], 0) ~= 0,
	}
end

local function passes(fn: () -> boolean): boolean
	-- A kernel that raises fails its known-answer test. Keep the error inside Select.
	local ok, result = pcall(fn)
	return ok and result == true
end

local function macPasses(poly: any): boolean
	return passes(function()
		return polyKat(poly)
	end)
end

local function variantName(variant: any, index: number): string
	if variant == Poly1305.Lazy then
		return "Lazy"
	elseif variant == Poly1305.Bor then
		return "Bor"
	elseif variant == Poly1305.Fallback then
		return "Fallback"
	end
	return `Candidate{index}`
end

--- Reports kernel failures in the result so callers can handle them without catching
--- exceptions.
function Select.SelfTest(kernels: Kernels, options: SelfTestOptions?): SelfTestResult
	local cpu = options and options.Cpu
	local started = if cpu then cpu() else 0
	local chacha = passes(function()
		return chachaKat(kernels.ChaCha)
	end)
	local hchacha = passes(function()
		return hchachaKat(kernels.ChaCha)
	end)
	local blake2s = passes(function()
		return blake2sKat(kernels.Blake2s)
	end)

	local candidates: { any } = if options and options.MacCandidates
		then options.MacCandidates
		else macOrder(if kernels.Kind == "Bor" then "Bor" else "Lazy")
	if not (options and options.MacCandidates) and kernels.Poly1305 ~= candidates[1] then
		-- Try the supplied Poly1305 implementation first.
		table.insert(candidates, 1, kernels.Poly1305)
	end
	local mac: string? = nil
	local macKernel: any = nil
	for index, candidate in candidates do
		if candidate ~= nil and macPasses(candidate) then
			macKernel = candidate
			mac = variantName(candidate, index)
			break
		end
	end

	local x25519: any = if options and options.X25519 then options.X25519 else X25519
	local fieldKind = if kernels.Kind == "Lazy" then "Lazy" else "Bor"
	local field = passes(function()
		local out = buffer.create(32)
		x25519.FieldKat(out, fieldKind)
		return hex(out, 32) == EXPECT.X25519Field
	end)
	local full: boolean? = nil
	if options and options.FullX25519 then
		full = passes(function()
			return hex(x25519.PublicKey(KAT_SCALAR, fieldKind), 32) == EXPECT.X25519Public
		end)
	end

	local float = Select.ProbeFloat()
	local arx = chacha and hchacha and blake2s
	local flags = 0
	if macKernel ~= nil and macKernel ~= candidates[1] then
		flags += Select.Flags.MacFallback
	end
	if macKernel == nil then
		flags += Select.Flags.NoMac
	end
	if not field or full == false then
		flags += Select.Flags.X25519Failed
	end
	if float.Rounding ~= "RN" then
		flags += Select.Flags.NotNearest
	end
	if float.FusedMod then
		flags += Select.Flags.FusedMod
	end
	if float.FlushToZero then
		flags += Select.Flags.FlushToZero
	end
	if float.SaturatingU32 then
		flags += Select.Flags.SaturatingU32
	end
	if not arx then
		flags += Select.Flags.ArxFailed
	end
	return {
		Ok = arx and macKernel ~= nil,
		Flags = flags,
		ChaCha = chacha,
		HChaCha = hchacha,
		Blake2s = blake2s,
		Mac = mac,
		MacKernel = macKernel,
		Field = field,
		X25519 = full,
		Float = float,
		Micros = if cpu then (cpu() - started) * 1e6 else 0,
	}
end

-- Build the long input on each call so the VM need not retain 31 KB.
local function longInput(): buffer
	local b = buffer.create(KAT_B3_LONG)
	buffer.copy(b, 0, KAT_B3_FRAME, 2, 251)
	local have = 251
	while have < KAT_B3_LONG do
		local n = math.min(have, KAT_B3_LONG - have)
		buffer.copy(b, have, b, 0, n)
		have += n
	end
	return b
end

--- Rejects a missing hash, an exception or a mismatch on either chunk path.
function Select.Blake3Kat(hash: any): boolean
	local fn: (buffer) -> buffer = hash
	return type(hash) == "function"
		and passes(function()
			local outer = Blake3Mac.Digest(fn, KAT_B3_M, 3, KAT_B3_SEQ, KAT_B3_FRAME)
			return hex(KAT_B3_M, 32, 41) == EXPECT_BLAKE3.Inner
				and hex(outer, 32) == EXPECT_BLAKE3.Outer
				and hex(fn(longInput()), 32) == EXPECT_BLAKE3.Long
		end)
end

local function arxPassed(result: SelfTestResult): boolean
	return result.ChaCha and result.HChaCha and result.Blake2s
end

-- Cache results by kernel kind. Try the other kind if the ARX operations fail.
local function selfTestFor(kind: "Lazy" | "Bor", cpu: () -> number): ("Lazy" | "Bor", SelfTestResult)
	local result = selfTests[kind]
	if result == nil then
		result = Select.SelfTest(KERNELS[kind], { Cpu = cpu })
		selfTests[kind] = result
	end
	if arxPassed(result) then
		return kind, result
	end
	local other: "Lazy" | "Bor" = if kind == "Bor" then "Lazy" else "Bor"
	local alternative = selfTests[other]
	if alternative == nil then
		alternative = Select.SelfTest(KERNELS[other], { Cpu = cpu })
		selfTests[other] = alternative
	end
	if arxPassed(alternative) then
		return other, alternative
	end
	return kind, result
end

--- Tests kernels before seeding the random generator.
function Select.Init(rt: Shapes.Runtime, forced: ("Lazy" | "Bor")?): ()
	if forced ~= nil and KERNELS[forced] == nil then
		error(`Signet: RuntimeOptions.Kernel must be "Lazy" or "Bor", got {tostring(forced)}`, 2)
	end
	local cpu = os.clock -- same clock as Core/Native
	local detection = Select.Detect(cpu)
	local kind, selfTest = selfTestFor(forced or detection.Kernel, cpu)
	local kernels = KERNELS[kind]
	local host: Shapes.Host? = rt.Host
	local seed = rt.Entropy.Seed()
	if type(seed) ~= "buffer" or buffer.len(seed) < 32 then
		-- A short seed puts every key and nonce at risk. Refuse to start.
		error(
			`Signet: the entropy seed must be at least 32 bytes, got {if type(seed) == "buffer"
				then buffer.len(seed) .. " bytes"
				else typeof(seed)}`,
			2
		)
	end
	local state: CryptoState = {
		Kernel = kind,
		Ratio = detection.Ratio,
		ChaCha = kernels.ChaCha,
		Blake2s = kernels.Blake2s,
		-- Keep a kernel table available even when the results rule out signing.
		Poly1305 = selfTest.MacKernel or kernels.Poly1305,
		Drbg = Drbg.New(seed, kernels),
		SelfTest = selfTest,
		Blake3 = if host ~= nil and Select.Blake3Kat(host.Blake3) then host.Blake3 else nil,
	}
	rt.Crypto = state
end

function Select._ResetMemo(): ()
	detected = nil
	table.clear(selfTests)
end

return Select
