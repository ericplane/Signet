"""Defines the Poly1305 programs used by gen_poly1305.py in the fpdsl language. The fx
and fxn programs follow the four-column, eight-accumulator layout in
daily3014/rbx-cryptography v3.1.4. Every carry uses an exact power-of-two floor. Each
intermediate fits in fewer than 2^53 units of its power-of-two spacing, so the
rounding mode cannot affect the result.

The fx program takes A % 2^k. The fxn program uses math.floor(A * 2^-k) * 2^k and
bit32.band on the 28-bit key limbs. This avoids division, which native code generates
for remainder and floor division. The independent r22 fallback uses six integer limbs
in radix 2^22.
"""
from fractions import Fraction

from fpdsl import BAND, C, FLOOR, Prog, V

P2 = lambda k: Fraction(2) ** k



def _products(p, X):
    X0, X2, X4, X6 = X
    terms = {
        0: [(X0, "R0L"), (X2, "S3L"), (X4, "S2L"), (X6, "S1L")],
        1: [(X0, "R0H"), (X2, "S3H"), (X4, "S2H"), (X6, "S1H")],
        2: [(X0, "R1L"), (X2, "R0L"), (X4, "S3L"), (X6, "S2L")],
        3: [(X0, "R1H"), (X2, "R0H"), (X4, "S3H"), (X6, "S2H")],
        4: [(X0, "R2L"), (X2, "R1L"), (X4, "R0L"), (X6, "S3L")],
        5: [(X0, "R2H"), (X2, "R1H"), (X4, "R0H"), (X6, "S3H")],
        6: [(X0, "R3L"), (X2, "R2L"), (X4, "R1L"), (X6, "R0L")],
        7: [(X0, "R3H"), (X2, "R2H"), (X4, "R1H"), (X6, "R0H")],
    }
    return terms


def fx_final(style="mod"):
    """Reduce to canonical form and add the pad under the bounds checked by prove_fx.
    Since h < 2p, q = floor((h+5)/2^130) selects at most one subtraction. The low 128
    bits of h - q*(2^130-5) equal those of h + 5*q. Propagate carries once for q and
    once for the 128-bit sum with the pad.
    """
    p = Prog()
    def div(x, k):
        return FLOOR(x * C(P2(-k))) if style == "floor" else x // C(P2(k))
    for i in range(4):
        p.let(f"w{i}", V(f"H{2*i}") * C(P2(-32*i)) if i else V("H0"))
    p.let("q", div(V("w0") + C(5), 32))
    for i in (1, 2, 3):
        p.set("q", div(V(f"w{i}") + V("q"), 34 if i == 3 else 32))
    carry = V("q") * C(5)
    for i in range(4):
        u = p.let(f"u{i}", V(f"w{i}") + V(f"k{i}") + carry)
        if i < 3 or style == "floor":
            carry = p.let(f"c{i}", div(u, 32))
            p.let(f"o{i}", u - carry * C(P2(32)))
        else:
            p.let(f"o{i}", u % C(P2(32)))
    return p


def fx_final_frame(style="mod"):
    """Returns the head, fast4 and tail8 programs from the part of fx_final needed for
    four- or eight-byte frame tags.
    """
    def div(x, k):
        return FLOOR(x * C(P2(-k))) if style == "floor" else x // C(P2(k))

    head = Prog()
    for i in range(4):
        head.let(f"w{i}", V(f"H{2*i}") * C(P2(-32*i)) if i else V("H0"))
    head.let("q", div(V("w0") + C(5), 32))
    for i in (1, 2, 3):
        head.set("q", div(V(f"w{i}") + V("q"), 34 if i == 3 else 32))
    head.let("u0", V("w0") + V("k0") + V("q") * C(5))

    fast4 = Prog()
    tail8 = Prog()
    if style == "floor":
        head.let("c0", div(V("u0"), 32))
        head.let("o0", V("u0") - V("c0") * C(P2(32)))
        tail8.let("u1", V("w1") + V("k1") + V("c0"))
        tail8.let("c1", div(V("u1"), 32))
        tail8.let("o1", V("u1") - V("c1") * C(P2(32)))
    else:
        fast4.let("o0", V("u0") % C(P2(32)))
        tail8.let("c0", div(V("u0"), 32))
        tail8.let("o0", V("u0") - V("c0") * C(P2(32)))
        tail8.let("u1", V("w1") + V("k1") + V("c0"))
        tail8.let("o1", V("u1") % C(P2(32)))
    return head, fast4, tail8


def key_setup_mask15():
    """Use one bit32.band per half to clamp and split each word at bit 15. The low half
    uses bits 0 through 14 for r0 and 2 through 14 for r1 through r3. The high half
    uses bits 15 through 27. Reuse the split for S1 through S3 without remainder or
    subtraction. The bound uses 50.96 of 53 bits, leaving 2.04 bits.
    """
    p = Prog()
    p.let("R0L", BAND(V("r0"), 0x7FFF))
    p.let("R0H", BAND(V("r0"), 0x0FFF8000))
    for i in (1, 2, 3):
        sc = C(P2(32 * i))
        p.let(f"R{i}L", BAND(V(f"r{i}"), 0x7FFC) * sc)
        p.let(f"R{i}H", BAND(V(f"r{i}"), 0x0FFF8000) * sc)
    c5 = C(5 * P2(-130))
    for i in (1, 2, 3):
        p.let(f"S{i}L", V(f"R{i}L") * c5)
        p.let(f"S{i}H", V(f"R{i}H") * c5)
    return p


def fx_block_par4(style="mod", fixed_hib=False):
    """Four constants at 2^32, 2^64, 2^96 and 2^130 keep the serial depth at two stages
    and leave 2.04 bits to spare. First reduce A1, A3, A5 and A7 independently. Then
    combine each odd low part and the previous column's odd carry with A0, A2, A4 or
    A6 and reduce those four independently.
    """
    p = Prog()
    p.let("X0", V("H0") + V("m0"))
    p.let("X2", V("H2") + V("m1") * C(P2(32)))
    p.let("X4", V("H4") + V("m2") * C(P2(64)))
    p.let("X6", V("H6") + V("m3") * C(P2(96)) + (C(P2(128)) if fixed_hib else V("hib")))
    X = [V("X0"), V("X2"), V("X4"), V("X6")]
    for a, ts in _products(p, X).items():
        e = None
        for x, r in ts:
            e = x * V(r) if e is None else e + x * V(r)
        p.let(f"A{a}", e)
    ks = (32, 64, 96, 130)
    for c, k in enumerate(ks):
        odd = 2 * c + 1
        if style == "floor":
            p.let(f"Y{odd}", FLOOR(V(f"A{odd}") * C(P2(-k))) * C(P2(k)))
            p.let(f"L{odd}", V(f"A{odd}") - V(f"Y{odd}"))
        else:
            p.let(f"L{odd}", V(f"A{odd}") % C(P2(k)))
    for c, k in enumerate(ks):
        ev, odd = 2 * c, 2 * c + 1
        if c == 0:
            p.set(f"A{ev}", V(f"A{ev}") + V(f"L{odd}"))
        else:
            prev_odd = 2 * (c - 1) + 1
            prev_c = V(f"Y{prev_odd}") if style == "floor" else (V(f"A{prev_odd}") - V(f"L{prev_odd}"))
            p.set(f"A{ev}", V(f"A{ev}") + V(f"L{odd}") + prev_c)
        if style == "floor":
            p.let(f"Y{ev}", FLOOR(V(f"A{ev}") * C(P2(-k))) * C(P2(k)))
            p.let(f"L{ev}", V(f"A{ev}") - V(f"Y{ev}"))
        else:
            p.let(f"L{ev}", V(f"A{ev}") % C(P2(k)))
    c0 = V("Y0") if style == "floor" else (V("A0") - V("L0"))
    c2 = V("Y2") if style == "floor" else (V("A2") - V("L2"))
    c4 = V("Y4") if style == "floor" else (V("A4") - V("L4"))
    c6 = V("Y6") if style == "floor" else (V("A6") - V("L6"))
    c7 = V("Y7") if style == "floor" else (V("A7") - V("L7"))
    p.set("H0", V("L0") + (c6 + c7) * C(5 * P2(-130)))
    p.set("H2", V("L2") + c0)
    p.set("H4", V("L4") + c2)
    p.set("H6", V("L6") + c4)
    return p


# Layout parameters ------------------------------------------------------------
class Layout:
    """The low parts of R_i = r_i * 2^(32 i) and S_j = 5 R_j / 2^130 have widths lr[i]
    and ls[j]. Only j from 1 through 3 is used. Column c carries its low accumulator
    at 2^(32c + kc[c]). The defaults follow daily3014's layout.
    """

    def __init__(self, lr=(18, 18, 18, 16), ls=(0, 18, 18, 18), kc=(18, 18, 18, 16), bal=frozenset()):
        self.lr, self.ls, self.kc, self.bal = tuple(lr), tuple(ls), tuple(kc), frozenset(bal)

    def carry_k(self):
        ks = []
        for c in range(4):
            ks.append(32 * c + self.kc[c])
            ks.append(32 * (c + 1) if c < 3 else 130)
        return ks

    def __repr__(self):
        return f"Layout(lr={self.lr}, ls={self.ls}, kc={self.kc}, bal={sorted(self.bal)})"


def key_setup_l(L, style="mod"):
    p = Prog()
    if style == "floor":
        # Form the same limbs from clamped 28-bit words. R_i is t_i * 2^(32 i) and S_j
        # is 5 t_j * 2^(32 j - 130), with 5 t_j below 2^31.
        p.let("R0L", BAND(V("t0"), (1 << L.lr[0]) - 1))
        p.let("R0H", V("t0") - V("R0L"))
        for i in (1, 2, 3):
            t, sc = f"t{i}", P2(32 * i)
            p.let(f"r{i}l", BAND(V(t), (1 << L.lr[i]) - 1))
            p.let(f"R{i}L", V(f"r{i}l") * C(sc))
            p.let(f"R{i}H", (V(t) - V(f"r{i}l")) * C(sc))
        for i in (1, 2, 3):
            sc = P2(32 * i - 130)
            p.let(f"s{i}", C(5) * V(f"t{i}"))
            p.let(f"s{i}l", BAND(V(f"s{i}"), (1 << L.ls[i]) - 1))
            p.let(f"S{i}L", V(f"s{i}l") * C(sc))
            p.let(f"S{i}H", (V(f"s{i}") - V(f"s{i}l")) * C(sc))
        return p
    p.let("R0", V("t0"))
    p.let("R1", V("t1") * C(P2(32)))
    p.let("R2", V("t2") * C(P2(64)))
    p.let("R3", V("t3") * C(P2(96)))
    for i in range(4):
        p.let(f"R{i}L", V(f"R{i}") % C(P2(32 * i + L.lr[i])))
        p.let(f"R{i}H", V(f"R{i}") - V(f"R{i}L"))
    for i in (1, 2, 3):
        p.let(f"S{i}", C(5 * P2(-130)) * V(f"R{i}"))
    for i in (1, 2, 3):
        p.let(f"S{i}L", V(f"S{i}") % C(P2(32 * i - 130 + L.ls[i])))
        p.let(f"S{i}H", V(f"S{i}") - V(f"S{i}L"))
    return p


def fx_block_l(L, style="mod"):
    """The interpreter takes one MODK for L = A % 2^k in mod mode. Native MOD_NUM uses
    fdiv, frintm, fmul and fsub. The floor form avoids division with Y = math.floor(A
    * 2^-k) * 2^k and L = A - Y.
    """
    if style == "floor":
        assert not L.bal
        return _fx_block_floor(L)
    p = Prog()
    p.let("X0", V("H0") + V("m0"))
    p.let("X2", V("H2") + V("m1") * C(P2(32)))
    p.let("X4", V("H4") + V("m2") * C(P2(64)))
    p.let("X6", V("H6") + V("m3") * C(P2(96)) + V("hib"))
    X = [V("X0"), V("X2"), V("X4"), V("X6")]
    for a, ts in _products(p, X).items():
        e = None
        for x, r in ts:
            e = x * V(r) if e is None else e + x * V(r)
        p.let(f"A{a}", e)
    off = [Fraction(0)] * 8
    for i, k in enumerate(L.carry_k()):
        src = f"A{i}"
        if i in L.bal:
            off[i] = P2(k - 1)
            p.let(f"T{i}", V(f"A{i}") + C(off[i]))
            src = f"T{i}"
        p.let(f"L{i}", V(src) % C(P2(k)))
        if i < 7:
            p.set(f"A{i+1}", V(f"A{i+1}") + (V(src) - V(f"L{i}")))
    top = "T7" if 7 in L.bal else "A7"
    e = V("L0") + V("L1")
    c = off[0] + off[1]
    if c:
        e = e - C(c)
    p.set("H0", e + (V(top) - V("L7")) * C(5 * P2(-130)))
    for i in (2, 4, 6):
        e = V(f"L{i}") + V(f"L{i+1}")
        c = off[i] + off[i + 1]
        p.set(f"H{i}", e - C(c) if c else e)
    return p


# Six unscaled integer limbs in radix 2^22 -------------------------------------
L22 = P2(22)


def r22_block():
    """Each block carries h0 through h5 forward as integers. Split the 16 bytes into six
    22-bit limbs with bit32. The 2^128 bit contributes 2^18 to n5. The key supplies
    r0 through r5 and s1 through s5 equal to 20 r_j because 2^132 equals 20 modulo p.
    """
    p = Prog()
    for i in range(6):
        p.set(f"h{i}", V(f"h{i}") + V(f"n{i}"))
    rows = [
        ["h0*r0", "h1*s5", "h2*s4", "h3*s3", "h4*s2", "h5*s1"],
        ["h0*r1", "h1*r0", "h2*s5", "h3*s4", "h4*s3", "h5*s2"],
        ["h0*r2", "h1*r1", "h2*r0", "h3*s5", "h4*s4", "h5*s3"],
        ["h0*r3", "h1*r2", "h2*r1", "h3*r0", "h4*s5", "h5*s4"],
        ["h0*r4", "h1*r3", "h2*r2", "h3*r1", "h4*r0", "h5*s5"],
        ["h0*r5", "h1*r4", "h2*r3", "h3*r2", "h4*r1", "h5*r0"],
    ]
    for k, row in enumerate(rows):
        e = None
        for t in row:
            a, b = t.split("*")
            e = V(a) * V(b) if e is None else e + V(a) * V(b)
        p.let(f"d{k}", e)
    # Each digit keeps d % 2^22 and passes on (d - h) * 2^-22. Carry from d0 through d5,
    # wrap with a factor of 20 into h0 and continue into h1.
    for k in range(6):
        p.set(f"h{k}", V(f"d{k}") % C(L22))
        if k < 5:
            p.set(f"d{k+1}", V(f"d{k+1}") + (V(f"d{k}") - V(f"h{k}")) * C(P2(-22)))
    p.let("t", V("h0") + (V("d5") - V("h5")) * C(20 * P2(-22)))
    p.set("h0", V("t") % C(L22))
    p.set("h1", V("h1") + (V("t") - V("h0")) * C(P2(-22)))
    return p


def r22_final():
    """Reduce h0 through h5 without branches and add the pad k0 through k3 to produce
    tag words o0 through o3.
    """
    p = Prog()
    n = [0]

    def carry(src, dst, K, mul=1):
        n[0] += 1
        o = f"z{n[0]}"
        p.let(o, V(src))
        p.set(src, V(o) % C(P2(K)))
        p.set(dst, V(dst) + (V(o) - V(src)) * C(mul * P2(-K)))
    for _ in range(2):
        for k in range(5):
            carry(f"h{k}", f"h{k+1}", 22)
        carry("h5", "h0", 20, 5) # bits from 130 upwards wrap with a factor of five
    for k in range(5):
        carry(f"h{k}", f"h{k+1}", 22)
    # The bit at 2^130 selects between h and h + 5 - 2^130 without a branch.
    p.let("g0", V("h0") + C(5))
    for k in range(1, 6):
        p.let(f"g{k}", V(f"h{k}"))
    for k in range(5):
        carry(f"g{k}", f"g{k+1}", 22)
    p.let("sel", V("g5") // C(P2(20)))
    p.set("g5", V("g5") % C(P2(20)))
    for k in range(6):
        p.set(f"h{k}", V(f"h{k}") + V("sel") * (V(f"g{k}") - V(f"h{k}")))
    # Repack six 22-bit limbs into four 32-bit words. Each term stays below 2^53. Add
    # the pad modulo 2^128.
    p.let("f0", V("h0") + (V("h1") % C(P2(10))) * C(P2(22)))
    p.let("f1", V("h1") // C(P2(10)) + (V("h2") % C(P2(20))) * C(P2(12)))
    p.let("f2", V("h2") // C(P2(20)) + V("h3") * C(4) + (V("h4") % C(P2(8))) * C(P2(24)))
    p.let("f3", V("h4") // C(P2(8)) + (V("h5") % C(P2(18))) * C(P2(14)))
    p.let("u", V("f0") + V("k0"))
    p.let("o0", V("u") % C(P2(32)))
    p.set("u", V("f1") + V("k1") + V("u") // C(P2(32)))
    p.let("o1", V("u") % C(P2(32)))
    p.set("u", V("f2") + V("k2") + V("u") // C(P2(32)))
    p.let("o2", V("u") % C(P2(32)))
    p.set("u", V("f3") + V("k3") + V("u") // C(P2(32)))
    p.let("o3", V("u") % C(P2(32)))
    return p


def _fx_block_floor(L):
    p = Prog()
    p.let("X0", V("H0") + V("m0"))
    p.let("X2", V("H2") + V("m1") * C(P2(32)))
    p.let("X4", V("H4") + V("m2") * C(P2(64)))
    p.let("X6", V("H6") + V("m3") * C(P2(96)) + V("hib"))
    X = [V("X0"), V("X2"), V("X4"), V("X6")]
    for a, ts in _products(p, X).items():
        e = None
        for x, r in ts:
            e = x * V(r) if e is None else e + x * V(r)
        p.let(f"A{a}", e)
    for i, k in enumerate(L.carry_k()):
        p.let(f"Y{i}", FLOOR(V(f"A{i}") * C(P2(-k))) * C(P2(k)))
        p.let(f"L{i}", V(f"A{i}") - V(f"Y{i}"))
        if i < 7:
            p.set(f"A{i+1}", V(f"A{i+1}") + V(f"Y{i}"))
    p.set("H0", V("L0") + V("L1") + V("Y7") * C(5 * P2(-130)))
    p.set("H2", V("L2") + V("L3"))
    p.set("H4", V("L4") + V("L5"))
    p.set("H6", V("L6") + V("L7"))
    return p
