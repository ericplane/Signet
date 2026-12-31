--!strict
-- Emulates floating-point modes and records arithmetic bounds in instrumented kernels.

local F = {}

F.mode = "rn"
F.fuse = "none"
F.collect = false

local floor, frexp, ldexp, abs = math.floor, math.frexp, math.ldexp, math.abs
local HUGE = math.huge
local NEGZERO = -1 / HUGE
local TWO53 = 2 ^ 53

local function isNegZero(x: number): boolean
	return x == 0 and 1 / x < 0
end
F.isNegZero = isNegZero

export type Stat = {
	n: number,
	inexact: number, -- rounded result differs from the exact value
	nonint: number, -- result is not an integer
	big: number, -- |result| >= 2^53
	maxabs: number,
	minabs: number, -- smallest non-zero |result|
	negzero: number, -- result is -0
	sub: number, -- subnormal result affected by flushing to zero
	-- A result that uses all 53 significand bits has no precision to spare.
	maxsig: number,
	example: string?, -- first inexact operands
}
F.stats = {} :: { [number]: Stat }
F.events = {} :: { [string]: number } -- shim-level counters

local function stat(site: number): Stat
	local s = F.stats[site]
	if not s then
		s = { n = 0, inexact = 0, nonint = 0, big = 0, maxabs = 0, minabs = HUGE, negzero = 0, sub = 0, maxsig = 0 }
		F.stats[site] = s
	end
	return s
end

local function record(site: number, r: number, inexact: boolean, a: number, b: number)
	local s = stat(site)
	s.n += 1
	local ar = abs(r)
	if inexact then
		s.inexact += 1
		if not s.example then
			s.example = string.format("%.17g, %.17g -> %.17g", a, b, r)
		end
	end
	if r ~= floor(r) then
		s.nonint += 1
	end
	if ar >= TWO53 then
		s.big += 1
	end
	if ar > s.maxabs then
		s.maxabs = ar
	end
	if ar ~= 0 and ar < s.minabs then
		s.minabs = ar
	end
	if ar ~= 0 and ar == ar and ar ~= HUGE then
		local m = frexp(ar)
		local mi = m * TWO53
		local t = 0
		while mi % 65536 == 0 do
			mi /= 65536
			t += 16
		end
		while mi % 2 == 0 do
			mi /= 2
			t += 1
		end
		if 53 - t > s.maxsig then
			s.maxsig = 53 - t
		end
	end
	if ar ~= 0 and ar < 2.2250738585072014e-308 then
		s.sub += 1
	end
	if r == 0 and 1 / r < 0 then
		s.negzero += 1
	end
end

function F.reset()
	F.stats = {}
	F.events = {}
	F.args = {}
end

local function event(name: string)
	F.events[name] = (F.events[name] or 0) + 1
end
F.event = event

local SPLIT = 134217729 -- 2^27 + 1

local function twoSum(a: number, b: number): (number, number)
	local s = a + b
	local bb = s - a
	local e = (a - (s - bb)) + (b - bb)
	return s, e
end

local function twoProd(a: number, b: number): (number, number)
	local p = a * b
	local t = SPLIT * a
	local ah = t - (t - a)
	local al = a - ah
	t = SPLIT * b
	local bh = t - (t - b)
	local bl = b - bh
	local e = ((ah * bh - p) + ah * bl + al * bh) + al * bl
	return p, e
end
F.twoSum, F.twoProd = twoSum, twoProd

local function guard(x: number)
	-- Error-free transformations require SPLIT * x to stay finite
	-- and the error term to avoid underflow.
	local ax = abs(x)
	if ax > 2 ^ 990 or (ax ~= 0 and ax < 2 ^ -900) or x ~= x then
		event("eft-range")
	end
end

-- Returns the gap above |x| for a non-zero normal number.
local function ulpAbove(x: number): number
	local _, ex = frexp(x)
	return ldexp(1, ex - 53)
end

local function nextUp(x: number): number
	if x == 0 then
		return 4.9406564584124654e-324
	end
	if x > 0 then
		return x + ulpAbove(x)
	end
	local m, ex = frexp(-x)
	if m == 0.5 then
		return x + ldexp(1, ex - 54)
	end
	return x + ulpAbove(x)
end

local function nextDown(x: number): number
	return -nextUp(-x)
end
F.nextUp, F.nextDown = nextUp, nextDown

local LB = 16777216 -- 2^24

type Dy = { s: number, m: { number }, e: number }

-- Multiword integers ----------------------------------------------------------

local function bnNorm(m: { number }): { number }
	while #m > 0 and m[#m] == 0 do
		m[#m] = nil
	end
	return m
end

-- The input must be an exact integer in [0, 2^72).
local function bnFromInt(x: number): { number }
	local m = {}
	while x > 0 do
		local l = x % LB
		table.insert(m, l)
		x = (x - l) / LB
	end
	return m
end

local function bnShl(a: { number }, n: number): { number }
	if #a == 0 then
		return {}
	end
	local limbs, bits = n // 24, n % 24
	local r = table.create(limbs, 0)
	local mul = 2 ^ bits
	local carry = 0
	for i = 1, #a do
		local v = a[i] * mul + carry
		local lo = v % LB
		r[limbs + i] = lo
		carry = (v - lo) / LB
	end
	if carry > 0 then
		r[limbs + #a + 1] = carry
	end
	return bnNorm(r)
end

local function bnCmp(a: { number }, b: { number }): number
	if #a ~= #b then
		return if #a < #b then -1 else 1
	end
	for i = #a, 1, -1 do
		if a[i] ~= b[i] then
			return if a[i] < b[i] then -1 else 1
		end
	end
	return 0
end

local function bnAdd(a: { number }, b: { number }): { number }
	local r = {}
	local carry = 0
	for i = 1, math.max(#a, #b) do
		local v = (a[i] or 0) + (b[i] or 0) + carry
		if v >= LB then
			r[i] = v - LB
			carry = 1
		else
			r[i] = v
			carry = 0
		end
	end
	if carry > 0 then
		table.insert(r, carry)
	end
	return r
end

-- Subtraction requires a >= b.
local function bnSub(a: { number }, b: { number }): { number }
	local r = {}
	local borrow = 0
	for i = 1, #a do
		local v = a[i] - (b[i] or 0) - borrow
		if v < 0 then
			r[i] = v + LB
			borrow = 1
		else
			r[i] = v
			borrow = 0
		end
	end
	return bnNorm(r)
end

local function bnMul(a: { number }, b: { number }): { number }
	if #a == 0 or #b == 0 then
		return {}
	end
	local r = table.create(#a + #b, 0)
	for i = 1, #a do
		local carry = 0
		local ai = a[i]
		for j = 1, #b do
			-- The sum stays below 2^48 + 2^25, so it is exact.
			local v = r[i + j - 1] + ai * b[j] + carry
			local lo = v % LB
			r[i + j - 1] = lo
			carry = (v - lo) / LB
		end
		local k = i + #b
		while carry > 0 do
			local v = r[k] + carry
			local lo = v % LB
			r[k] = lo
			carry = (v - lo) / LB
			k += 1
		end
	end
	return bnNorm(r)
end

local function bnBitLen(a: { number }): number
	if #a == 0 then
		return 0
	end
	local top = a[#a]
	local _, ex = frexp(top)
	return (#a - 1) * 24 + ex
end

local function bnBit(a: { number }, i: number): number
	local l = a[i // 24 + 1]
	if not l then
		return 0
	end
	return (l // 2 ^ (i % 24)) % 2
end

-- Checks whether any bit below position i is set.
local function bnAnyBelow(a: { number }, i: number): boolean
	local full = i // 24
	for k = 1, math.min(full, #a) do
		if a[k] ~= 0 then
			return true
		end
	end
	local rem = i % 24
	if rem > 0 and a[full + 1] then
		return a[full + 1] % 2 ^ rem ~= 0
	end
	return false
end

local function bnShr(a: { number }, n: number): { number }
	local limbs, bits = n // 24, n % 24
	local r = {}
	local div = 2 ^ bits
	for i = limbs + 1, #a do
		local lo = a[i] // div
		local hi = (a[i + 1] or 0) % div
		table.insert(r, lo + hi * (LB / div))
	end
	return bnNorm(r)
end

-- Conversion is guaranteed exact only below 2^53.
local function bnToNumber(a: { number }): number
	local v = 0
	for i = #a, 1, -1 do
		v = v * LB + a[i]
	end
	return v
end

-- Exact binary fractions and rounding -----------------------------------------

local function dyFrom(x: number): Dy
	if x == 0 then
		return { s = 1, m = {}, e = 0 }
	end
	local m, ex = frexp(abs(x))
	return { s = if x < 0 then -1 else 1, m = bnFromInt(m * TWO53), e = ex - 53 }
end

local function dyAdd(x: Dy, y: Dy): Dy
	if #x.m == 0 then
		return y
	end
	if #y.m == 0 then
		return x
	end
	local e = math.min(x.e, y.e)
	local mx, my = bnShl(x.m, x.e - e), bnShl(y.m, y.e - e)
	if x.s == y.s then
		return { s = x.s, m = bnAdd(mx, my), e = e }
	end
	local c = bnCmp(mx, my)
	if c == 0 then
		return { s = 1, m = {}, e = 0 }
	elseif c > 0 then
		return { s = x.s, m = bnSub(mx, my), e = e }
	else
		return { s = y.s, m = bnSub(my, mx), e = e }
	end
end

local function dyMul(x: Dy, y: Dy): Dy
	return { s = x.s * y.s, m = bnMul(x.m, y.m), e = x.e + y.e }
end

-- Rounds to P significant bits using mode rn, rz, ru or rd.
local function dyRound(x: Dy, P: number, mode: string): Dy
	local L = bnBitLen(x.m)
	if L <= P then
		return x
	end
	local k = L - P
	local q = bnShr(x.m, k)
	local half = bnBit(x.m, k - 1) == 1
	local sticky = bnAnyBelow(x.m, k - 1)
	local inc = false
	if mode == "rn" then
		inc = half and (sticky or bnBit(q, 0) == 1)
	elseif mode == "ru" then
		inc = x.s > 0 and (half or sticky)
	elseif mode == "rd" then
		inc = x.s < 0 and (half or sticky)
	end
	if inc then
		q = bnAdd(q, { 1 })
	end
	return { s = x.s, m = q, e = x.e + k }
end

local function dyToNumber(x: Dy): number
	if #x.m == 0 then
		return 0
	end
	assert(bnBitLen(x.m) <= 54, "dyToNumber: too many bits")
	local v = ldexp(bnToNumber(x.m), x.e)
	if v == HUGE or (v ~= 0 and abs(v) < 2.2250738585072014e-308) then
		event("dy-range")
	end
	return x.s * v
end

-- Rounds an exact dyadic value to a double in the supplied mode.
local function roundDy(x: Dy, mode: string): number
	if mode == "x87" then
		return dyToNumber(dyRound(dyRound(x, 64, "rn"), 53, "rn"))
	end
	return dyToNumber(dyRound(x, 53, mode))
end
F.dy = { from = dyFrom, add = dyAdd, mul = dyMul, round = dyRound, toNumber = dyToNumber, roundTo = roundDy }

-- The exact value is s + e, where s is the nearest result and e is its exact error. Use
-- both to recover the result in the requested mode.
local function applyMode(s: number, e: number, mode: string): number
	if e == 0 or mode == "rn" then
		return s
	end
	if mode == "rz" then
		if s > 0 and e < 0 then
			return nextDown(s)
		elseif s < 0 and e > 0 then
			return nextUp(s)
		end
		return s
	elseif mode == "ru" then
		return if e > 0 then nextUp(s) else s
	elseif mode == "rd" then
		return if e < 0 then nextDown(s) else s
	elseif mode == "x87" then
		return roundDy(dyAdd(dyFrom(s), dyFrom(e)), "x87")
	end
	error("bad mode " .. mode)
end
F.applyMode = applyMode

-- Returns the IEEE sign of zero when a + b is exactly zero.
local function zeroSum(a: number, b: number, mode: string): number
	if a == 0 and b == 0 then
		local na, nb = isNegZero(a), isNegZero(b)
		if na and nb then
			return NEGZERO
		end
		if na ~= nb then
			return if mode == "rd" then NEGZERO else 0
		end
		return 0
	end
	return if mode == "rd" then NEGZERO else 0
end

-- Arithmetic in the selected mode ---------------------------------------------

local function eAdd(a: number, b: number): (number, boolean)
	local s, e = twoSum(a, b)
	if s ~= s or s == HUGE or s == -HUGE then
		return s, false
	end
	if s == 0 and e == 0 then
		return zeroSum(a, b, F.mode), false
	end
	return applyMode(s, e, F.mode), e ~= 0
end

local function eMul(a: number, b: number): (number, boolean)
	local p, e = twoProd(a, b)
	if p ~= p or p == HUGE or p == -HUGE or p == 0 then
		return p, false
	end
	guard(p)
	return applyMode(p, e, F.mode), e ~= 0
end

local function isPow2(b: number): boolean
	if b == 0 or b ~= b or b == HUGE or b == -HUGE then
		return false
	end
	local m = frexp(abs(b))
	return m == 0.5
end

local function eDiv(a: number, b: number): (number, boolean)
	local q = a / b
	if q ~= q or q == HUGE or q == -HUGE or q == 0 or isPow2(b) then
		if q ~= 0 and abs(q) < 2.2250738585072014e-308 then
			event("div-subnormal")
		end
		return q, false
	end
	guard(q)
	local p, pe = twoProd(q, b)
	local r = (a - p) - pe -- exact remainder a - q*b
	if r == 0 then
		return q, false
	end
	-- The sign is exact. Only x87 needs the approximate magnitude.
	local tail = r / b
	return applyMode(q, tail, F.mode), true
end

local function eSqrt(x: number): (number, boolean)
	local r = math.sqrt(x)
	if r ~= r or r == 0 or r == HUGE then
		return r, false
	end
	local p, pe = twoProd(r, r)
	local d = (x - p) - pe -- exact x - r^2
	if d == 0 then
		return r, false
	end
	return applyMode(r, d / (2 * r), F.mode), true
end

-- Fusing the multiply and add rounds a * b + c just once.
local function eFma(a: number, b: number, c: number): (number, boolean)
	local p, pe = twoProd(a, b)
	if pe == 0 then
		return eAdd(p, c)
	end
	local exact = dyAdd(dyAdd(dyFrom(p), dyFrom(pe)), dyFrom(c))
	if #exact.m == 0 then
		return zeroSum(1, -1, F.mode), false
	end
	local r = roundDy(exact, F.mode)
	-- Rounding loses precision exactly when the result
	-- needs more than 53 significant bits.
	local L = bnBitLen(exact.m)
	return r, L > 53 and bnAnyBelow(exact.m, L - 53)
end

-- Luau arithmetic hooks -------------------------------------------------------

local H = {}

function H.add(a: number, b: number, site: number): number
	if F.mode == "rn" and not F.collect then
		return a + b
	end
	local r, inexact = eAdd(a, b)
	if F.collect then
		record(site, r, inexact, a, b)
	end
	return r
end

function H.sub(a: number, b: number, site: number): number
	if F.mode == "rn" and not F.collect then
		return a - b
	end
	local r, inexact = eAdd(a, -b)
	if F.collect then
		record(site, r, inexact, a, b)
	end
	return r
end

function H.mul(a: number, b: number, site: number): number
	if F.mode == "rn" and not F.collect then
		return a * b
	end
	local r, inexact = eMul(a, b)
	if F.collect then
		record(site, r, inexact, a, b)
	end
	return r
end

function H.div(a: number, b: number, site: number): number
	if F.mode == "rn" and not F.collect then
		return a / b
	end
	local r, inexact = eDiv(a, b)
	if F.collect then
		record(site, r, inexact, a, b)
	end
	return r
end

function H.idiv(a: number, b: number, site: number): number
	if F.mode == "rn" and not F.collect then
		return a // b
	end
	local q, inexact = eDiv(a, b)
	local r = floor(q)
	if F.collect then
		record(site, r, inexact, a, b)
	end
	return r
end

--- Luau computes a % b as a - floor(a / b) * b in luai_nummod in VM/src/lnumutils.h.
--- Native MOD_NUM uses fdiv, frintm, fmul and fsub.
function H.mod(a: number, b: number, site: number): number
	if F.mode == "rn" and not F.collect and F.fuse == "none" then
		return a % b
	end
	local q, i1 = eDiv(a, b)
	local f = floor(q)
	local r, i2, i3
	if F.fuse ~= "none" then
		r, i2 = eFma(-f, b, a)
		i3 = false
	else
		local m
		m, i2 = eMul(f, b)
		r, i3 = eAdd(a, -m)
	end
	if F.collect then
		record(site, r, i1 or i2 or i3, a, b)
	end
	return r
end

function H.fma(a: number, b: number, c: number, sc: number, sp: number, site: number, mulSite: number): number
	if F.fuse == "all" then
		local r, inexact = eFma(sp * a, b, sc * c)
		if F.collect then
			local _, pe = twoProd(a, b)
			record(mulSite, a * b, pe ~= 0, a, b) -- product before fusion
			record(site, r, inexact, a * b, c)
		end
		return r
	end
	local p = H.mul(a, b, mulSite)
	if sp == 1 then
		return if sc == 1 then H.add(p, c, site) else H.sub(p, c, site)
	end
	return H.sub(c, p, site)
end

--- Only integer powers of two are guaranteed exact across
--- the math libraries used by peers.
function H.pow(a: number, b: number, site: number): number
	local r = a ^ b
	if F.collect then
		if a ~= 2 or b ~= floor(b) then
			event("pow:not-2^integer")
		end
		record(site, r, false, a, b)
	end
	return r
end

local MATH = table.clone(math) :: any
function MATH.sqrt(x: number): number
	if F.mode == "rn" and not F.collect then
		return math.sqrt(x)
	end
	local r, inexact = eSqrt(x)
	if F.collect and inexact then
		event("sqrt-inexact")
	end
	return r
end
function MATH.floor(x: number): number
	if F.collect and x ~= floor(x) then
		event("floor-of-fraction")
	end
	return floor(x)
end

-- Record the range of integer arguments passed to bit32 and buffer writes.
export type ArgStat = { n: number, maxabs: number, min: number, nonint: number, nonfinite: number }
F.args = {} :: { [string]: ArgStat }

local function checkInt(x: any, what: string)
	if type(x) ~= "number" then
		return
	end
	local a = F.args[what]
	if not a then
		a = { n = 0, maxabs = 0, min = HUGE, nonint = 0, nonfinite = 0 }
		F.args[what] = a
	end
	a.n += 1
	if x ~= x or x == HUGE or x == -HUGE then
		a.nonfinite += 1
		return
	end
	if x ~= floor(x) then
		a.nonint += 1
	end
	local ax = abs(x)
	if ax > a.maxabs then
		a.maxabs = ax
	end
	if x < a.min then
		a.min = x
	end
end

local B32 = {} :: any
for name, fn in bit32 :: any do
	B32[name] = function(...)
		if F.collect then
			for i = 1, select("#", ...) do
				checkInt((select(i, ...)), "bit32")
			end
		end
		return fn(...)
	end
end

local function toF32(x: number): number
	if x == 0 or x ~= x or x == HUGE or x == -HUGE then
		return x
	end
	local d = dyFrom(x)
	local mode = if F.mode == "x87" then "rn" else F.mode
	local r = dyToNumber(dyRound(d, 24, mode))
	return r
end
F.toF32 = toF32

local BUF = table.clone(buffer) :: any
for _, name in { "writeu8", "writeu16", "writeu32", "writei8", "writei16", "writei32" } do
	local fn = (buffer :: any)[name]
	BUF[name] = function(b: buffer, off: number, v: number)
		if F.collect then
			checkInt(v, "buffer." .. name)
		end
		return fn(b, off, v)
	end
end
function BUF.writef64(b: buffer, off: number, v: number)
	if F.collect and v == 0 and 1 / v < 0 then
		event("writef64:-0")
	end
	return buffer.writef64(b, off, v)
end
function BUF.writef32(b: buffer, off: number, v: number)
	if F.mode ~= "rn" then
		return buffer.writef32(b, off, toF32(v))
	end
	return buffer.writef32(b, off, v)
end

H.math = MATH
H.bit32 = B32
H.buffer = BUF
F.hooks = H

--- Runs fn under the requested configuration and restores
--- the previous one even if fn raises.
function F.with(mode: string, fuse: string, collect: boolean, fn: () -> any): any
	local m0, f0, c0 = F.mode, F.fuse, F.collect
	F.mode, F.fuse, F.collect = mode, fuse, collect
	local ok, res = pcall(fn)
	F.mode, F.fuse, F.collect = m0, f0, c0
	if not ok then
		error(res, 0)
	end
	return res
end

return F
