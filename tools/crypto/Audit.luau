--!strict
-- Checks kernel outputs and arithmetic bounds under emulated floating-point modes.
local F = require("./emu/Fenv")
local Loader = require("./emu/Loader")

local Audit = {}

local KERNEL_FILES = { "Poly1305", "X25519", "ChaChaLazy", "ChaChaBor", "Blake2sLazy" }

export type Case = { name: string, run: () -> string, want: string? }
export type Census = {
	ops: number,
	sites: number,
	rounding: number,
	subnormal: number,
	negzero: number,
	big: number,
	maxsig: number,
	firstRounding: string?,
}
export type Emulation = { total: number, bad: number, first: string? }
export type KernelResult = {
	name: string,
	label: string,
	cases: number,
	katFails: number,
	census: Census,
	args: { [string]: any },
	events: { [string]: number },
	emulation: { [string]: Emulation },
	bound: number,
	seconds: number,
}
export type Result = {
	kernels: { KernelResult },
	agreement: { { label: string, agree: number, total: number } },
	failures: { string },
	configs: { string },
	quick: boolean,
}

local CONFIGS = {
	{ id = "rz", mode = "rz", fuse = "none" },
	{ id = "ru", mode = "ru", fuse = "none" },
	{ id = "rd", mode = "rd", fuse = "none" },
	{ id = "x87", mode = "x87", fuse = "none" },
	{ id = "fma", mode = "rn", fuse = "all" },
	{ id = "fmamod", mode = "rn", fuse = "mod" },
	{ id = "rz+fma", mode = "rz", fuse = "all" },
}

-- Outside the range where the emulator's transformations are exact, the check itself
-- may be wrong. Treat these events as failures.
local RANGE_EVENTS = { "eft-range", "dy-range", "div-subnormal", "pow:not-2^integer", "writef64:-0", "sqrt-inexact" }

local function fromHex(h: string): buffer
	local b = buffer.create(#h // 2)
	for i = 0, #h // 2 - 1 do
		buffer.writeu8(b, i, tonumber(string.sub(h, 2 * i + 1, 2 * i + 2), 16) :: number)
	end
	return b
end

local function toHex(b: buffer, off: number?, len: number?): string
	local o = off or 0
	local n = len or (buffer.len(b) - o)
	local t = table.create(n)
	for i = 0, n - 1 do
		t[i + 1] = string.format("%02x", buffer.readu8(b, o + i))
	end
	return table.concat(t)
end

local function words(w0: number, w1: number, w2: number, w3: number): string
	local b = buffer.create(16)
	buffer.writeu32(b, 0, w0)
	buffer.writeu32(b, 4, w1)
	buffer.writeu32(b, 8, w2)
	buffer.writeu32(b, 12, w3)
	return toHex(b)
end

local function words2(w0: number, w1: number): string
	local b = buffer.create(8)
	buffer.writeu32(b, 0, w0)
	buffer.writeu32(b, 4, w1)
	return toHex(b)
end

local function filled(n: number, v: number): buffer
	local b = buffer.create(n)
	buffer.fill(b, 0, v, n)
	return b
end

-- Reseed the linear congruential generator for each kernel so variants see identical
-- inputs. The constants match glibc's.
local seed = 0
local function reseed(s: number)
	seed = s
end
local function rnd(n: number): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return (seed // 256) % n
end
local function randomBytes(n: number): buffer
	local b = buffer.create(n)
	for i = 0, n - 1 do
		buffer.writeu8(b, i, rnd(256))
	end
	return b
end

local function log2(x: number): string
	if x <= 0 then
		return tostring(x)
	end
	return string.format("2^%.2f", math.log(x, 2))
end

type Vectors = { Rfc: any, OpenSsl: any }

local function polyCases(tag: any, V: Vectors, plainChaCha: any, quick: boolean): { Case }
	reseed(424242)
	local cases: { Case } = {}
	local function mac(key: buffer, msg: buffer): string
		return words(tag(key, 0, nil, 0, 0, msg, 0, buffer.len(msg), false))
	end
	local function aead(otk: buffer, aad: buffer, ct: buffer): string
		return words(tag(otk, 0, aad, 0, buffer.len(aad), ct, 0, buffer.len(ct), true))
	end
	for i, t in V.Rfc.Poly1305 do
		local key, msg = fromHex(t.key), fromHex(t.msg)
		table.insert(cases, {
			name = `rfc-mac#{i}`,
			run = function()
				return mac(key, msg)
			end,
			want = t.tag,
		})
	end
	for i, t in V.Rfc.Aead do
		local key, nonce = fromHex(t.key), fromHex(t.nonce)
		local otk = buffer.create(64)
		local n0, n1, n2 = buffer.readu32(nonce, 0), buffer.readu32(nonce, 4), buffer.readu32(nonce, 8)
		plainChaCha.Block(key, 0, 0, n0, n1, n2, otk, 0, 20)
		local aad, ct = fromHex(t.aad), fromHex(t.ct)
		table.insert(cases, {
			name = `rfc-aead#{i}`,
			run = function()
				return aead(otk, aad, ct)
			end,
			want = t.tag,
		})
	end
	for i, t in V.OpenSsl.PolyMac do
		local key, msg = fromHex(t.key), fromHex(t.msg)
		table.insert(cases, {
			name = `ossl-mac#{i}`,
			run = function()
				return mac(key, msg)
			end,
			want = t.tag,
		})
	end
	for i, t in V.OpenSsl.PolyAead do
		local key, aad, ct = fromHex(t.key), fromHex(t.aad), fromHex(t.ct)
		table.insert(cases, {
			name = `ossl-aead#{i}`,
			run = function()
				return aead(key, aad, ct)
			end,
			want = t.tag,
		})
	end
	-- Maximum r and s with all-0xFF data check whether results depend on rounding to
	-- nearest. Compare with rounding towards zero and down.
	for _, len in { 16, 64, 255, 960, 1024, 4096 } do
		local key, msg, aad = filled(32, 0xFF), filled(len, 0xFF), filled(13, 0xFF)
		table.insert(cases, {
			name = `max-mac-{len}`,
			run = function()
				return mac(key, msg)
			end,
		})
		table.insert(cases, {
			name = `max-aead-{len}`,
			run = function()
				return aead(key, aad, msg)
			end,
		})
	end
	for i = 1, if quick then 40 else 400 do
		local key = randomBytes(32)
		local msg = randomBytes(if i % 9 == 0 then rnd(4096) else rnd(1100))
		if i % 2 == 0 then
			local aad = randomBytes(rnd(40))
			table.insert(cases, {
				name = `rand-aead#{i}`,
				run = function()
					return aead(key, aad, msg)
				end,
			})
		else
			table.insert(cases, {
				name = `rand-mac#{i}`,
				run = function()
					return mac(key, msg)
				end,
			})
		end
	end
	return cases
end

local function polyFrameCases(tagFrame: any, V: Vectors, quick: boolean): { Case }
	reseed(424243)
	local cases: { Case } = {}
	for i, t in V.OpenSsl.PolyAead do
		if t.aad == "" then
			local key, ct = fromHex(t.key), fromHex(t.ct)
			table.insert(cases, {
				name = `ossl-frame8#{i}`,
				run = function()
					return words2(tagFrame(key, 0, ct, 0, buffer.len(ct), true))
				end,
				want = string.sub(t.tag, 1, 16),
			})
			table.insert(cases, {
				name = `ossl-frame4#{i}`,
				run = function()
					local w0 = tagFrame(key, 0, ct, 0, buffer.len(ct), false)
					return string.sub(words2(w0, 0), 1, 8)
				end,
				want = string.sub(t.tag, 1, 8),
			})
		end
	end
	for _, len in { 0, 1, 7, 15, 16, 17, 64, 147, 511, 1024 } do
		local key, msg = filled(32, 0xFF), filled(len, 0xFF)
		table.insert(cases, {
			name = `max-frame8-{len}`,
			run = function()
				return words2(tagFrame(key, 0, msg, 0, len, true))
			end,
		})
		table.insert(cases, {
			name = `max-frame4-{len}`,
			run = function()
				local w0 = tagFrame(key, 0, msg, 0, len, false)
				return string.sub(words2(w0, 0), 1, 8)
			end,
		})
	end
	for i = 1, if quick then 30 else 200 do
		local key = randomBytes(32)
		local len = if i <= 16 then i - 1 else rnd(600)
		local msg = randomBytes(len)
		local tag8 = i % 2 == 0
		table.insert(cases, {
			name = `rand-frame#{i}`,
			run = function()
				local w0, w1 = tagFrame(key, 0, msg, 0, len, tag8)
				return if tag8 then words2(w0, w1) else string.sub(words2(w0, 0), 1, 8)
			end,
		})
	end
	return cases
end

local ZERO32 = string.rep("00", 32)

-- Key agreement cases ---------------------------------------------------------

local function x25519Cases(X: any, kind: string, V: Vectors, quick: boolean): { Case }
	reseed(777)
	local cases: { Case } = {}
	local function shared(s: buffer, u: buffer): string
		local out = X.Shared(s, u, kind)
		return if out == nil then ZERO32 else toHex(out)
	end
	local nRfc = if quick then 4 else #V.Rfc.X25519
	for i, t in V.Rfc.X25519 do
		if i <= nRfc then
			local s, u = fromHex(t.scalar), fromHex(t.u)
			table.insert(cases, {
				name = `rfc#{i}`,
				run = function()
					return shared(s, u)
				end,
				want = t.out,
			})
		end
	end
	-- The final OpenSsl.X25519 vectors cover raw u values with bit 255 set or a
	-- non-canonical u at least p.
	local all = V.OpenSsl.X25519
	local from = if quick then #all - 3 else 1
	for i = from, #all do
		local t = all[i]
		local s, u = fromHex(t.scalar), fromHex(t.u)
		table.insert(cases, {
			name = `ossl#{i}`,
			run = function()
				return shared(s, u)
			end,
			want = t.out,
		})
	end
	-- Both inputs use 0xFF throughout. Masking u gives 2^255 - 1, or p + 18.
	do
		local s, u = filled(32, 0xFF), filled(32, 0xFF)
		table.insert(cases, {
			name = "ff-ff",
			run = function()
				return shared(s, u)
			end,
		})
	end
	-- Exercise the base point with RFC 7748 section 6.1 and run
	-- the self-test's field known-answer check.
	do
		local alice = fromHex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
		table.insert(cases, {
			name = "rfc7748-6.1-public",
			run = function()
				return toHex(X.PublicKey(alice, kind))
			end,
			want = "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a",
		})
		table.insert(cases, {
			name = "field-kat",
			run = function()
				local out = buffer.create(32)
				X.FieldKat(out, kind)
				return toHex(out)
			end,
			want = "192d21019ba763d30d4688ef70d4fb9372ec4ecb33aa00f8cbef34cb7563db5f",
		})
	end
	return cases
end

local function chachaCases(C: any, V: Vectors, quick: boolean): { Case }
	reseed(20261006)
	local cases: { Case } = {}
	for i, t in V.Rfc.ChaCha do
		local key, n, pt = fromHex(t.key), fromHex(t.nonce), fromHex(t.pt)
		table.insert(cases, {
			name = `kat#{i}`,
			want = t.ct,
			run = function()
				local out = buffer.create(buffer.len(pt))
				local n0, n1, n2 = buffer.readu32(n, 0), buffer.readu32(n, 4), buffer.readu32(n, 8)
				C.Xor(key, 0, t.counter, n0, n1, n2, pt, 0, out, 0, buffer.len(pt), t.rounds)
				return toHex(out)
			end,
		})
	end
	do
		local t = V.Rfc.HChaCha
		local key, nonce = fromHex(t.key), fromHex(t.nonce)
		table.insert(cases, {
			name = "hchacha20",
			want = t.out,
			run = function()
				local out = buffer.create(32)
				C.HChaCha(key, 0, nonce, 0, out, 0, 20)
				return toHex(out)
			end,
		})
	end
	for i = 1, if quick then 20 else 300 do
		local key = if i % 5 == 0 then filled(32, 0xFF) else randomBytes(32)
		local ctr = if i % 3 == 0 then 0xFFFFFFFF else rnd(2 ^ 31)
		local n0, n1, n2 = rnd(2 ^ 31) * 2 + 1, 0xFFFFFFFF, rnd(2 ^ 31)
		local pt = if i % 7 == 0 then filled(rnd(260), 0xFF) else randomBytes(rnd(260))
		local rounds = ({ 8, 12, 20 })[i % 3 + 1]
		table.insert(cases, {
			name = `rand#{i}`,
			run = function()
				local out = buffer.create(buffer.len(pt))
				C.Xor(key, 0, ctr, n0, n1, n2, pt, 0, out, 0, buffer.len(pt), rounds)
				return toHex(out)
			end,
		})
		if C.Otk8 ~= nil and i <= (if quick then 10 else 60) then
			table.insert(cases, {
				name = `otk8#{i}`,
				run = function()
					local out = buffer.create(64)
					C.Otk8(key, n0, n1, n2, out)
					return toHex(out, 0, 60)
				end,
			})
		end
	end
	return cases
end

local function blakeCases(B: any, V: Vectors, quick: boolean): { Case }
	reseed(20261007)
	local cases: { Case } = {}
	for i, t in V.Rfc.Blake2s do
		local key, msg = fromHex(t.key), fromHex(t.msg)
		table.insert(cases, {
			name = `kat#{i}`,
			want = t.out,
			run = function()
				local out = buffer.create(t.outlen)
				B.Hash(
					if buffer.len(key) > 0 then key else nil,
					buffer.len(key),
					msg,
					0,
					buffer.len(msg),
					t.outlen,
					out,
					0
				)
				return toHex(out)
			end,
		})
	end
	for i = 1, if quick then 20 else 300 do
		local key = if i % 4 == 0 then filled(32, 0xFF) else randomBytes(rnd(33))
		local msg = if i % 4 == 0 then filled(rnd(300), 0xFF) else randomBytes(rnd(300))
		local outLen = 1 + rnd(32)
		table.insert(cases, {
			name = `rand#{i}`,
			run = function()
				local out = buffer.create(outLen)
				B.Hash(
					if buffer.len(key) > 0 then key else nil,
					buffer.len(key),
					msg,
					0,
					buffer.len(msg),
					outLen,
					out,
					0
				)
				return toHex(out)
			end,
		})
	end
	return cases
end

type Kernel = { name: string, label: string, cases: { Case }, bound: number, group: string }

local function runCase(c: Case): string
	local ok, out = pcall(c.run)
	return if ok then out else "error: " .. tostring(out)
end

-- Operation counts and emulator checks ----------------------------------------

local function censusOf(sites: { any }): Census
	local a: Census = { ops = 0, sites = 0, rounding = 0, subnormal = 0, negzero = 0, big = 0, maxsig = 0 }
	for id, s in F.stats do
		a.sites += 1
		a.ops += s.n
		a.negzero += s.negzero
		a.subnormal += s.sub
		if s.inexact > 0 then
			a.rounding += 1
			if not a.firstRounding then
				local site = sites[id]
				a.firstRounding = if site then `{site.file}:{site.line} '{site.op}' ({s.example})` else s.example
			end
		end
		if s.big > 0 then
			a.big += 1
		end
		if s.inexact == 0 and s.maxsig > a.maxsig then
			a.maxsig = s.maxsig
		end
	end
	return a
end

local CANARY_SOURCE = [[
local M = {}
@native
function M.Magic(x: number): number
	local m = 6755399441055744 -- 3 * 2^51: the round-to-nearest "magic" rounding the shipped kernels never use
	return (x + m) - m
end
@native
local function fused(a: number, b: number, c: number): number
	return a * b + c
end
M.Fused = fused
function M.Mod(a: number, b: number): number
	return a % b
end
function M.Add(a: number, b: number): number
	return a + b
end
function M.Tiny(a: number, b: number): number
	return a * b
end
function M.Pow(a: number, b: number): number
	return a ^ b
end
function M.Bits(x: number): number
	return bit32.band(x, 0xFFFFFFFF)
end
function M.NegZero(b: buffer, z: number): ()
	buffer.writef64(b, 0, z * -1)
end
return M
]]

--- Runs CANARY_SOURCE under the emulator and returns any defect classes it missed. An
--- empty list means all checks passed.
function Audit.Canary(): { string }
	local luau = require("@lune/luau")
	local Xform = require("./emu/Xform")
	local sites = {}
	local source = Xform.PRELUDE .. "\n" .. Xform.transform(CANARY_SOURCE, "canary", sites)
	local M = luau.load(source, { debugName = "canary", codegenEnabled = false })(F.hooks)
	local missed: { string } = {}
	local function under(mode: string, fuse: string, fn: () -> number): number
		F.mode, F.fuse = mode, fuse
		local ok, value = pcall(fn)
		F.mode, F.fuse = "rn", "none"
		assert(ok, value)
		return value
	end
	F.reset()
	F.mode, F.fuse, F.collect = "rn", "none", true
	M.Magic(1.75)
	M.Tiny(2 ^ -600, 2 ^ -440) -- subnormal product of 2^-1040
	M.Pow(3, 0.5)
	M.Bits(2 ^ 40)
	M.Bits(-1)
	M.NegZero(buffer.create(8), 0)
	F.collect = false
	local census = censusOf(sites)
	if census.rounding == 0 then
		table.insert(missed, "rounding site (census)")
	end
	if census.subnormal == 0 then
		table.insert(missed, "subnormal result (census)")
	end
	if (F.events["pow:not-2^integer"] or 0) == 0 then
		table.insert(missed, "run-time pow")
	end
	if (F.events["writef64:-0"] or 0) == 0 then
		table.insert(missed, "writef64(-0)")
	end
	local bits = F.args.bit32
	if not bits or bits.maxabs < 2 ^ 40 or bits.min >= 0 then
		table.insert(missed, "bit32 argument range")
	end
	-- Each configuration must change at least one result
	-- from the round-to-nearest reference.
	local rn = {
		magic = M.Magic(1.75), -- rounds to 2 under round-to-nearest
		-- The product gives zero after separate rounding and 2^-60 when fused.
		fused = M.Fused(1 + 2 ^ -30, 1 + 2 ^ -30, -(1 + 2 ^ -29)),
		mod = M.Mod(2 ^ 60, 3), -- 0 unfused, 64 with fmsub
		-- Direct rounding gives 1 + 2^-52. Rounding to 64 bits and then to 53 gives 1.
		x87 = M.Add(1, 2 ^ -53 + 2 ^ -105),
	}
	local probes: { [string]: () -> boolean } = {
		rz = function()
			return under("rz", "none", function()
				return M.Magic(1.75)
			end) ~= rn.magic
		end,
		ru = function()
			return under("ru", "none", function()
				return M.Magic(1.25)
			end) ~= M.Magic(1.25)
		end,
		rd = function()
			return under("rd", "none", function()
				return M.Magic(1.75)
			end) ~= rn.magic
		end,
		x87 = function()
			return under("x87", "none", function()
				return M.Add(1, 2 ^ -53 + 2 ^ -105)
			end) ~= rn.x87
		end,
		fma = function()
			return under("rn", "all", function()
				return M.Fused(1 + 2 ^ -30, 1 + 2 ^ -30, -(1 + 2 ^ -29))
			end) ~= rn.fused
		end,
		fmamod = function()
			return under("rn", "mod", function()
				return M.Mod(2 ^ 60, 3)
			end) ~= rn.mod
		end,
		["rz+fma"] = function()
			return under("rz", "all", function()
				return M.Magic(1.75)
			end) ~= rn.magic
		end,
	}
	for _, cfg in CONFIGS do
		if not probes[cfg.id]() then
			table.insert(missed, `configuration {cfg.id} changed nothing`)
		end
	end
	F.reset()
	return missed
end

-- Kernel comparisons ----------------------------------------------------------

--- Quick uses the smaller input set for CI.
function Audit.Run(options: { Quick: boolean?, Log: ((string) -> ())? }?): Result
	local quick = not (options and options.Quick == false)
	local log = (options and options.Log) or print
	local V: Vectors = {
		Rfc = require("../../test/Specs/Crypto/generated/Rfc"),
		OpenSsl = require("../../test/Specs/Crypto/generated/OpenSsl"),
	}

	local instrument = {}
	for _, name in KERNEL_FILES do
		instrument[`src/Security/{name}.luau`] = true
	end
	local sites = {}
	local load = Loader.new(F.hooks, instrument, sites)
	local plainChaCha = Loader.new(nil, {})("src/Security/ChaChaLazy")
	local P = load("src/Security/Poly1305")
	local X = load("src/Security/X25519")

	local GENERATED_BOUND = 2 ^ 33
	local kernels: { Kernel } = {
		{
			name = "poly_fx",
			label = "Poly1305 fx (Lazy, % carries)",
			group = "poly",
			bound = GENERATED_BOUND,
			cases = polyCases(P.Lazy.Tag, V, plainChaCha, quick),
		},
		{
			name = "poly_fxn",
			label = "Poly1305 fxn (Bor, floor carries)",
			group = "poly",
			bound = GENERATED_BOUND,
			cases = polyCases(P.Bor.Tag, V, plainChaCha, quick),
		},
		{
			name = "poly_r22",
			label = "Poly1305 r22 (Fallback, 6 x 22-bit)",
			group = "poly",
			bound = GENERATED_BOUND,
			cases = polyCases(P.Fallback.Tag, V, plainChaCha, quick),
		},
		{
			name = "poly_frame_fx",
			label = "Poly1305 TagFrame fx (Lazy, % carries)",
			group = "poly_frame",
			bound = GENERATED_BOUND,
			cases = polyFrameCases(P.Lazy.TagFrame, V, quick),
		},
		{
			name = "poly_frame_fxn",
			label = "Poly1305 TagFrame fxn (Bor, floor carries)",
			group = "poly_frame",
			bound = GENERATED_BOUND,
			cases = polyFrameCases(P.Bor.TagFrame, V, quick),
		},
		{
			name = "poly_frame_r22",
			label = "Poly1305 TagFrame r22 (Fallback)",
			group = "poly_frame",
			bound = GENERATED_BOUND,
			cases = polyFrameCases(P.Fallback.TagFrame, V, quick),
		},
		{
			name = "x25519_fx",
			label = "X25519 fx (Lazy, balanced % carries)",
			group = "x25519",
			bound = GENERATED_BOUND,
			cases = x25519Cases(X, "Lazy", V, quick),
		},
		{
			name = "x25519_fxn",
			label = "X25519 fxn (Bor, balanced floor carries)",
			group = "x25519",
			bound = GENERATED_BOUND,
			cases = x25519Cases(X, "Bor", V, quick),
		},
		{
			name = "chacha_lazy",
			label = "ChaChaLazy (lazy normalisation)",
			group = "chacha",
			bound = 2 ^ 38,
			cases = chachaCases(load("src/Security/ChaChaLazy"), V, quick),
		},
		{
			name = "chacha_bor",
			label = "ChaChaBor (bor-normalised)",
			group = "chacha",
			bound = 2 ^ 33,
			cases = chachaCases(load("src/Security/ChaChaBor"), V, quick),
		},
		{
			name = "blake_lazy",
			label = "Blake2sLazy (lazy normalisation)",
			group = "blake",
			bound = 2 ^ 39,
			cases = blakeCases(load("src/Security/Blake2sLazy"), V, quick),
		},
	}

	local failures: { string } = {}
	local function fail(msg: string)
		table.insert(failures, msg)
	end
	local results: { KernelResult } = {}
	local reference: { [string]: { string } } = {}

	for _, k in kernels do
		local started = os.clock()
		-- Check every operation while collecting the round-to-nearest
		-- reference and operation counts.
		F.reset()
		F.mode, F.fuse, F.collect = "rn", "none", true
		local outs = {}
		local katFails = 0
		for i, c in k.cases do
			outs[i] = runCase(c)
			if c.want and outs[i] ~= c.want then
				katFails += 1
				if katFails <= 3 then
					fail(`{k.name}: known answer {c.name} gave {string.sub(outs[i], 1, 64)}, expected {c.want}`)
				end
			elseif string.sub(outs[i], 1, 7) == "error: " then
				fail(`{k.name}: {c.name} threw {outs[i]}`)
			end
		end
		F.collect = false
		reference[k.name] = outs
		local census = censusOf(sites)
		local args = table.clone(F.args)
		local events = table.clone(F.events)

		local emulation: { [string]: Emulation } = {}
		for _, cfg in CONFIGS do
			F.mode, F.fuse = cfg.mode, cfg.fuse
			local e: Emulation = { total = 0, bad = 0 }
			for i, c in k.cases do
				local out = runCase(c)
				e.total += 1
				if out ~= outs[i] or (c.want ~= nil and out ~= c.want) then
					e.bad += 1
					e.first = e.first or `{c.name}: {string.sub(out, 1, 48)}`
				end
			end
			emulation[cfg.id] = e
		end
		F.mode, F.fuse = "rn", "none"

		local r: KernelResult = {
			name = k.name,
			label = k.label,
			cases = #k.cases,
			katFails = katFails,
			census = census,
			args = args,
			events = events,
			emulation = emulation,
			bound = k.bound,
			seconds = os.clock() - started,
		}
		table.insert(results, r)

		if census.sites == 0 or census.ops == 0 then
			fail(`{k.name}: no instrumented operation ran (is the module loaded through Xform?)`)
		end
		if census.rounding > 0 then
			fail(`{k.name}: {census.rounding} rounding site(s), first {census.firstRounding}`)
		end
		if census.subnormal > 0 then
			fail(`{k.name}: {census.subnormal} subnormal result(s)`)
		end
		for _, name in RANGE_EVENTS do
			if (events[name] or 0) > 0 then
				fail(`{k.name}: {events[name]} '{name}' event(s)`)
			end
		end
		for what, a in args do
			if a.nonint > 0 or a.nonfinite > 0 then
				fail(`{k.name}: {what} received {a.nonint} non-integer and {a.nonfinite} non-finite argument(s)`)
			end
			if a.n > 0 and a.min < 0 then
				fail(`{k.name}: {what} received a negative argument ({a.min})`)
			end
			if a.maxabs >= k.bound then
				fail(`{k.name}: {what} argument reached {log2(a.maxabs)} (bound {log2(k.bound)})`)
			end
		end
		for _, cfg in CONFIGS do
			local e = emulation[cfg.id]
			if e.bad > 0 then
				fail(`{k.name}: {e.bad}/{e.total} wrong under {cfg.id} (first {e.first})`)
			end
		end

		local argText = {}
		for what, a in args do
			table.insert(argText, `{what} max {log2(a.maxabs)}`)
		end
		table.sort(argText)
		local emuText = {}
		for _, cfg in CONFIGS do
			table.insert(emuText, `{cfg.id} {emulation[cfg.id].bad}`)
		end
		log(
			string.format(
				"  %-12s %4d cases  %9d ops  %4d sites  rounding %d  subnormal %d  -0 %d  widest %d bits  %.1fs",
				k.name,
				r.cases,
				census.ops,
				census.sites,
				census.rounding,
				census.subnormal,
				census.negzero,
				census.maxsig,
				r.seconds
			)
		)
		log(`               args: {table.concat(argText, ", ")} (bound {log2(k.bound)})`)
		log(`               wrong per config: {table.concat(emuText, ", ")}  (of {r.cases})`)
	end

	-- Each variant of a primitive must give the same outputs on the same inputs.
	local agreement = {}
	local groups: { [string]: { string } } = {}
	local order: { string } = {}
	for _, k in kernels do
		if not groups[k.group] then
			groups[k.group] = {}
			table.insert(order, k.group)
		end
		table.insert(groups[k.group], k.name)
	end
	for _, group in order do
		local names = groups[group]
		local first = reference[names[1]]
		local agree = 0
		for i, out in first do
			local same = true
			for j = 2, #names do
				if reference[names[j]][i] ~= out then
					same = false
				end
			end
			if same then
				agree += 1
			end
		end
		local label = table.concat(names, " = ")
		table.insert(agreement, { label = label, agree = agree, total = #first })
		log(`  {label}: {agree}/{#first} inputs`)
		if agree ~= #first then
			fail(`{label}: the variants disagree on {#first - agree} input(s)`)
		end
	end

	local configIds = {}
	for _, cfg in CONFIGS do
		table.insert(configIds, cfg.id)
	end
	return { kernels = results, agreement = agreement, failures = failures, configs = configIds, quick = quick }
end

return Audit
