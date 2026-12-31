"""The Poly1305 and X25519 generators use the same arithmetic expressions to emit Luau
and check the exactness of the shipped kernels in src/Security.

The simulator represents each value as n * 2^e with Python integers, so the host's
floating-point unit cannot affect the result. It counts every operation that needs
rounding in IEEE 754 binary64. It supports RN, RZ, RU and RD, optional flushing to
zero and optional fusion of the multiply and subtract in Luau's remainder operation.

The abstract interpreter tracks intervals and power-of-two spacing across the
declared input ranges. A result within 2^53 units of that spacing needs no rounding.
"""
from fractions import Fraction

# Expression trees -------------------------------------------------------------
PREC = {"+": 6, "-": 6, "*": 7, "/": 7, "//": 7, "%": 7}


class Ex:
    __slots__ = ("op", "a", "b")

    def __init__(self, op, a=None, b=None):
        self.op, self.a, self.b = op, a, b

    def _w(x):
        return x if isinstance(x, Ex) else C(x)

    def __add__(s, o): return Ex("+", s, Ex._w(o))
    def __radd__(s, o): return Ex("+", Ex._w(o), s)
    def __sub__(s, o): return Ex("-", s, Ex._w(o))
    def __rsub__(s, o): return Ex("-", Ex._w(o), s)
    def __mul__(s, o): return Ex("*", s, Ex._w(o))
    def __rmul__(s, o): return Ex("*", Ex._w(o), s)
    def __truediv__(s, o): return Ex("/", s, Ex._w(o))
    def __floordiv__(s, o): return Ex("//", s, Ex._w(o))
    def __mod__(s, o): return Ex("%", s, Ex._w(o))


def V(name):
    return Ex("v", name)


def FLOOR(x):
    """Luau's math.floor is exact for every finite double."""
    return Ex("floor", Ex._w(x))


def BAND(x, mask):
    """The proof requires an integer in [0, 2^32) for bit32.band(x, mask)."""
    assert isinstance(mask, int) and 0 < mask < (1 << 32), f"mask {mask:#x} out of u32 range"
    return Ex("band", Ex._w(x), C(mask))


def C(value):
    f = Fraction(value)
    n, e = frac_to_dyadic(f)
    assert n is not None and abs(n) < 2 ** 53, f"constant {value} is not an exact double"
    return Ex("c", f)


def frac_to_dyadic(f):
    """Returns integers n and e with f = n * 2^e, or (None, None) for a non-dyadic
    fraction.
    """
    f = Fraction(f)
    d = f.denominator
    if d & (d - 1):
        return None, None
    e = -(d.bit_length() - 1)
    n = f.numerator
    if n == 0:
        return 0, 0
    while n % 2 == 0:
        n //= 2
        e += 1
    return n, e


def fmt_const(f):
    n, e = frac_to_dyadic(f)
    if e >= 0 and abs(n << e) < 2 ** 53:
        s = str(n << e)
    elif n in (1, -1):
        s = f"2 ^ {e}" if n == 1 else f"-2 ^ {e}"
        return f"({s})" if e < 0 or n < 0 else s
    else:
        s = f"{n} * 2 ^ {e}"
    return s if not s.startswith("-") else f"({s})"


def emit(x, parent_prec=0, right=False):
    if x.op == "v":
        return x.a
    if x.op == "c":
        s = fmt_const(x.a)
        return f"({s})" if (" " in s and not s.startswith("(") and parent_prec >= 7) else s
    if x.op == "floor":
        return f"math.floor({emit(x.a, 0)})"
    if x.op == "band":
        return f"band({emit(x.a, 0)}, 0x{int(x.b.a):X})"
    p = PREC[x.op]
    s = f"{emit(x.a, p, False)} {x.op} {emit(x.b, p, True)}"
    if p < parent_prec or (right and p <= parent_prec):
        s = f"({s})"
    return s


class Prog:
    """Keeps statements in order as let or set entries with a name and expression, or
    raw entries with Luau text.
    """

    def __init__(self):
        self.st = []

    def let(self, name, ex, tag=""):
        self.st.append(("let", name, Ex._w(ex), tag))
        return V(name)

    def set(self, name, ex, tag=""):
        self.st.append(("set", name, Ex._w(ex), tag))
        return V(name)

    def raw(self, text):
        self.st.append(("raw", text))

    def luau(self, indent="\t"):
        out = []
        for s in self.st:
            if s[0] == "raw":
                out.append(indent + s[1])
            elif s[0] == "let":
                out.append(f"{indent}local {s[1]} = {emit(s[2])}")
            else:
                out.append(f"{indent}{s[1]} = {emit(s[2])}")
        return "\n".join(out)

    def opcount(self):
        def cnt(x):
            if x.op in ("v", "c"):
                return 0
            if x.op == "floor":
                return 1 + cnt(x.a)
            if x.op == "band":
                return 1 + cnt(x.a)
            if x.a.op == "c" and x.b.op == "c":
                return 0  # folded by the compiler
            return 1 + cnt(x.a) + cnt(x.b)
        return sum(cnt(s[2]) for s in self.st if s[0] != "raw")


# Binary64 simulation ----------------------------------------------------------
class Mode:
    def __init__(self, rounding="RN", ftz=False, fma_mod=False):
        assert rounding in ("RN", "RZ", "RU", "RD")
        self.rounding, self.ftz, self.fma_mod = rounding, ftz, fma_mod
        self.inexact = 0
        self.inexact_sites = {}

    def __repr__(self):
        return f"{self.rounding}{'+FTZ' if self.ftz else ''}{'+FMAmod' if self.fma_mod else ''}"


MIN_NORMAL_E = -1022


def _round_int_div(a, shift, neg, mode):
    """Rounds the non-negative magnitude a / 2^shift to an integer. Directed modes need
    the original sign in neg.
    """
    q, r = divmod(a, 1 << shift)
    if r == 0:
        return q, False
    if mode == "RN":
        half = 1 << (shift - 1)
        if r > half or (r == half and (q & 1)):
            q += 1
    elif mode == "RZ":
        pass
    elif mode == "RU":
        if not neg:
            q += 1
    elif mode == "RD":
        if neg:
            q += 1
    return q, True


def rnd(n, e, m, site=None):
    """Rounds n * 2^e to binary64 in mode m and returns the resulting integer and
    exponent.
    """
    if n == 0:
        return 0, 0
    neg = n < 0
    a = -n if neg else n
    top = e + a.bit_length() - 1  # exponent of leading bit
    ulpe = max(top - 52, -1074)
    shift = ulpe - e
    if shift > 0:
        q, inexact = _round_int_div(a, shift, neg, m.rounding)
        if inexact:
            m.inexact += 1
            if site is not None:
                m.inexact_sites[site] = m.inexact_sites.get(site, 0) + 1
        a, e = q, ulpe
    if a.bit_length() + e - 1 > 1023:
        raise OverflowError("binary64 overflow")
    if m.ftz and a != 0 and a.bit_length() + e - 1 < MIN_NORMAL_E:
        return 0, 0
    return (-a if neg else a), e


def rnd_frac(f, m, site=None):
    """Rounds an arbitrary rational."""
    if f == 0:
        return 0, 0
    neg = f < 0
    a = -f if neg else f
    # Choose the exponent so the significand satisfies 2^52 <= a / 2^e < 2^53.
    p, q = a.numerator, a.denominator
    top = p.bit_length() - q.bit_length()
    if Fraction(p, q) < Fraction(2) ** top:
        top -= 1
    ulpe = max(top - 52, -1074)
    scaled = a / Fraction(2) ** ulpe
    qi = scaled.numerator // scaled.denominator
    rem = scaled - qi
    inexact = rem != 0
    if inexact:
        m.inexact += 1
        if site is not None:
            m.inexact_sites[site] = m.inexact_sites.get(site, 0) + 1
        if m.rounding == "RN":
            if rem > Fraction(1, 2) or (rem == Fraction(1, 2) and qi & 1):
                qi += 1
        elif m.rounding == "RU" and not neg:
            qi += 1
        elif m.rounding == "RD" and neg:
            qi += 1
    return rnd(-qi if neg else qi, ulpe, m)


def ftz_in(x, m):
    n, e = x
    if m.ftz and n != 0 and abs(n).bit_length() + e - 1 < MIN_NORMAL_E:
        return 0, 0
    return x


def d_add(x, y, m, site=None, sub=False):
    x, y = ftz_in(x, m), ftz_in(y, m)
    (n1, e1), (n2, e2) = x, y
    if sub:
        n2 = -n2
    e = min(e1, e2)
    return rnd((n1 << (e1 - e)) + (n2 << (e2 - e)), e, m, site)


def d_mul(x, y, m, site=None):
    x, y = ftz_in(x, m), ftz_in(y, m)
    return rnd(x[0] * y[0], x[1] + y[1], m, site)


def d_div(x, y, m, site=None):
    x, y = ftz_in(x, m), ftz_in(y, m)
    n2, e2 = y
    if n2 in (1, -1):
        return rnd(x[0] * n2, x[1] - e2, m, site)
    return rnd_frac(Fraction(x[0]) * Fraction(2) ** x[1] / (Fraction(n2) * Fraction(2) ** e2), m, site)


def d_floor(x):
    n, e = x
    if e >= 0:
        return n, e
    return n >> (-e), 0


def d_mod(x, y, m, site=None):
    # Luau's luai_nummod in lnumutils.h computes a - floor(a / b) * b. A64 and X64
    # generate the same steps for MOD_NUM.
    q = d_floor(d_div(x, y, m, site and site + ":div"))
    # A fused multiply and subtract rounds a - q*b just once.
    if m.fma_mod:
        x2, y2 = ftz_in(x, m), ftz_in(y, m)
        e = min(x2[1], q[1] + y2[1])
        return rnd((x2[0] << (x2[1] - e)) - ((q[0] * y2[0]) << (q[1] + y2[1] - e)), e, m, site)
    return d_add(x, d_mul(q, y, m, site and site + ":mul"), m, site, sub=True)


def d_idiv(x, y, m, site=None):
    return d_floor(d_div(x, y, m, site))


def d_band(x, mask):
    # The proof covers bit32.band only for integers in [0, 2^32).
    n, e = x
    v = n << e if e >= 0 else (n >> -e if n % (1 << -e) == 0 else None)
    if v is None or v < 0 or v >= 1 << 32:
        raise ValueError(f"band of {x} outside [0, 2^32) integers")
    r = v & mask
    return (r, 0) if r else (0, 0)


def to_d(v):
    """Converts an integer or Fraction to an exact dyadic value. It must be
    representable.
    """
    n, e = frac_to_dyadic(Fraction(v))
    assert n is not None
    return n, e


def d_val(x):
    n, e = x
    return Fraction(n) * Fraction(2) ** e


_CCACHE = {}


class Concrete:
    def __init__(self, mode):
        self.m = mode

    def ev(self, x, env, site):
        op = x.op
        if op == "v":
            return env[x.a]
        if op == "c":
            d = _CCACHE.get(x.a)
            if d is None:
                d = _CCACHE[x.a] = to_d(x.a)
            return d
        if op == "floor":
            return d_floor(ftz_in(self.ev(x.a, env, site), self.m))
        if op == "band":
            return d_band(ftz_in(self.ev(x.a, env, site), self.m), int(x.b.a))
        a = self.ev(x.a, env, site)
        b = self.ev(x.b, env, site)
        # The compiler folds these constants exactly.
        if x.a.op == "c" and x.b.op == "c":
            pass
        m = self.m
        if op == "+":
            return d_add(a, b, m, site)
        if op == "-":
            return d_add(a, b, m, site, sub=True)
        if op == "*":
            return d_mul(a, b, m, site)
        if op == "/":
            return d_div(a, b, m, site)
        if op == "%":
            return d_mod(a, b, m, site)
        if op == "//":
            return d_idiv(a, b, m, site)
        raise ValueError(op)

    def run(self, prog, env, tag=""):
        for i, s in enumerate(prog.st):
            if s[0] == "raw":
                continue
            env[s[1]] = self.ev(s[2], env, (s[3] + ":" if len(s) > 3 and s[3] else "") + f"{tag}#{i}:{s[1]}")
        return env


# Abstract interpretation ------------------------------------------------------
INF = float("inf")


class AV:
    """Each value lies in the rational interval [lo, hi] and equals k * 2^g for an
    integer k.
    """
    __slots__ = ("lo", "hi", "g", "prov")

    def __init__(self, lo, hi, g, prov=None):
        self.lo, self.hi, self.g, self.prov = Fraction(lo), Fraction(hi), g, prov

    def __repr__(self):
        return f"[{float(self.lo):.4g},{float(self.hi):.4g}]/2^{self.g}"

    def mag(self):
        return max(abs(self.lo), abs(self.hi))

    def bits(self):
        """Measures the required precision as log2(max|v| / 2^g), or zero for an
        all-zero interval.
        """
        mg = self.mag()
        if mg == 0:
            return 0.0
        import math
        return math.log2(mg) - self.g


def pow2_exp(f):
    n, e = frac_to_dyadic(f)
    if n in (1, -1):
        return e
    return None


def join(a, b):
    return AV(min(a.lo, b.lo), max(a.hi, b.hi), min(a.g, b.g))


MIN_NORMAL_EXP = -1022 # exponent of the smallest positive normal binary64 value
P32 = Fraction(2) ** 32


class Abstract:
    """Checks that each result k * 2^g has |k| <= 2^53 and needs no rounding. For
    non-zero results the spacing must be at least 2^-1022. This excludes subnormals,
    so flushing them to zero cannot change the result.
    """

    def __init__(self):
        self.worst = {} # maximum bits by site
        self.violations = []
        self.min_g = None # minimum spacing exponent for a possibly non-zero result

    def note(self, site, v, exact=True):
        b = v.bits()
        if site not in self.worst or b > self.worst[site]:
            self.worst[site] = b
        if not exact or b > 53:
            self.violations.append((site, v, b, exact))
        if v.mag() != 0:
            if self.min_g is None or v.g < self.min_g:
                self.min_g = v.g
            if v.g < MIN_NORMAL_EXP:
                self.violations.append((site, v, b, "subnormal possible"))

    def ev(self, x, env, site):
        op = x.op
        if op == "v":
            return env[x.a]
        if op == "c":
            n, e = frac_to_dyadic(x.a)
            g = e if n != 0 else 10 ** 6
            return AV(x.a, x.a, g)
        if op == "floor":
            a = self.ev(x.a, env, site)
            r = AV(Fraction(a.lo.numerator // a.lo.denominator), Fraction(a.hi.numerator // a.hi.denominator), max(a.g, 0))
            # Keep v and 2^k from floor(v * 2^-k) to recognise x - floor(x/K)*K later.
            if a.prov and a.prov[0] == "scaled":
                r.prov = ("floor_of_scaled", a.prov[1], a.prov[2])
            self.note(site, r)
            return r
        if op == "band":
            a = self.ev(x.a, env, site)
            mask = int(x.b.a)
            if a.lo < 0 or a.hi >= P32 or a.g < 0:
                r = AV(-INF, INF, -10 ** 6)
                # Wrapping or truncating an operand would exceed the proof's domain.
                self.note(site, r, exact=False)
                return r
            if (mask + 1) & mask == 0:
                # For an unsigned 32-bit integer the low k bits equal a % 2^k. Removing
                # them leaves a multiple of 2^k.
                K = Fraction(mask + 1)
                if a.hi < K:
                    r = AV(a.lo, a.hi, a.g, ("mod", a, K))
                else:
                    g = min(a.g, pow2_exp(K))
                    r = AV(0, K - Fraction(2) ** g, g, ("mod", a, K))
            else:
                # The mask bounds the result by min(a.hi, mask). Its trailing zeros make
                # the result a multiple of 2^tz.
                tz = (mask & -mask).bit_length() - 1
                g = max(a.g, tz)
                hi = min(a.hi, Fraction(mask))
                hi = Fraction((int(hi) >> g) << g)
                r = AV(0, hi, g)
            self.note(site, r)
            return r
        a = self.ev(x.a, env, site)
        b = self.ev(x.b, env, site)
        if op == "+":
            r = AV(a.lo + b.lo, a.hi + b.hi, min(a.g, b.g))
        elif op == "-":
            if b.prov and b.prov[0] == "mod" and b.prov[1] is a:
                K = b.prov[2]
                r = AV(Fraction((a.lo // K) * K), Fraction((a.hi // K) * K), max(min(a.g, 10 ** 6), pow2_exp(K)))
            elif b.prov and b.prov[0] == "floorK" and b.prov[1] is a:
                K = b.prov[2] # remainder in [0, K)
                g = min(a.g, pow2_exp(K))
                if a.lo >= 0 and a.hi < K:
                    r = AV(a.lo, a.hi, a.g)
                else:
                    r = AV(0, K - Fraction(2) ** g, g)
            else:
                r = AV(a.lo - b.hi, a.hi - b.lo, min(a.g, b.g))
        elif op == "*":
            cs = [a.lo * b.lo, a.lo * b.hi, a.hi * b.lo, a.hi * b.hi]
            r = AV(min(cs), max(cs), a.g + b.g)
            if b.lo == b.hi and pow2_exp(b.lo) is not None and b.lo > 0:
                if x.a.op == "v" and b.lo < 1:
                    r.prov = ("scaled", a, 1 / b.lo)  # v * 2^-k
                elif a.prov and a.prov[0] == "floor_of_scaled" and a.prov[2] == b.lo:
                    src, K = a.prov[1], b.lo  # floor(v / K) * K
                    r = AV(Fraction((src.lo // K) * K), Fraction((src.hi // K) * K), max(src.g, pow2_exp(K)), ("floorK", src, K))
        elif op == "/":
            e = pow2_exp(b.lo) if b.lo == b.hi else None
            if e is None:
                r = AV(-INF, INF, -10 ** 6)
                self.note(site, r, exact=False)
                return r
            K = b.lo
            lo, hi = sorted([a.lo / K, a.hi / K])
            r = AV(lo, hi, a.g - e)
        elif op == "%":
            e = pow2_exp(b.lo) if b.lo == b.hi and b.lo > 0 else None
            if e is None:
                r = AV(-INF, INF, -10 ** 6)
                self.note(site, r, exact=False)
                return r
            K = b.lo
            if a.lo >= 0 and a.hi < K:
                r = AV(a.lo, a.hi, a.g, ("mod", a, K))
            else:
                g = min(a.g, e)
                r = AV(0, K - Fraction(2) ** g, g, ("mod", a, K))
            # For a power-of-two divisor with no underflow, division, floor,
            # multiplication and subtraction are all exact.
        elif op == "//":
            e = pow2_exp(b.lo) if b.lo == b.hi and b.lo > 0 else None
            if e is None:
                r = AV(-INF, INF, -10 ** 6)
                self.note(site, r, exact=False)
                return r
            K = b.lo
            r = AV(Fraction(a.lo // K), Fraction(a.hi // K), max(a.g - e, 0))
        else:
            raise ValueError(op)
        if r.mag() == 0:
            r.g = max(r.g, 0)
        self.note(site, r)
        return r

    def run(self, prog, env, tag=""):
        for i, s in enumerate(prog.st):
            if s[0] == "raw":
                continue
            env[s[1]] = self.ev(s[2], env, f"{tag}#{i}:{s[1]}")
        return env

    def headroom(self):
        if not self.worst:
            return 53.0
        return 53 - max(self.worst.values())
