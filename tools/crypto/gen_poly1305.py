"""Checks and generates the Poly1305 kernels in src/Security/Poly1305.luau. Lazy uses
tagFx and tagFrameFx, Bor uses tagFxn and tagFrameFxn, and Fallback uses tagR22.

The block loop runs to a fixed point so the proof covers any number of blocks. The
abstract interpreter also checks key setup and finalisation. Each result must fit
within 2^53 units of its power-of-two spacing and no non-zero value may be subnormal.
This keeps tags independent of rounding mode, fusion in the remainder operation, x87
double rounding and flushing to zero.

Run `python tools/crypto/gen_poly1305.py` to check the proofs and compare the file
after LF normalisation. Use --write to replace the generated functions or --print for
raw output. All modes require zero violations and at least HEADROOM_MIN bits to
spare. The default --check also requires a match for exit code zero.
"""
import os
import sys
from fractions import Fraction

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import shipped  # noqa: E402
from fpdsl import AV, Abstract, join  # noqa: E402
from poly_dsl import (  # noqa: E402
    fx_block_par4,
    fx_final,
    fx_final_frame,
    key_setup_mask15,
    r22_block,
    r22_final,
)

TARGET = "src/Security/Poly1305.luau"
HEADROOM_MIN = 1.5

P2 = lambda k: Fraction(2) ** k  # noqa: E731


def prove_fx(style, fixed_hib=False):
    """Checks the mod carry for fx or the floor carry for fxn."""
    A = Abstract()
    env = {f"r{i}": AV(0, P2(32) - 1, 0) for i in range(4)}
    A.run(key_setup_mask15(), env, "key")
    state = {k: AV(0, 0, 10**6) for k in ("H0", "H2", "H4", "H6")}
    body = fx_block_par4(style, fixed_hib=fixed_hib)
    for it in range(1, 201):
        e = dict(env)
        e.update(state)
        e.update({f"m{i}": AV(0, P2(32) - 1, 0) for i in range(4)})
        if not fixed_hib:
            # A full or AEAD block contributes 2^128. The padded tail of a one-shot MAC
            # contributes zero here.
            e["hib"] = AV(0, P2(128), 128)
        A.run(body, e, "block")
        new = {k: join(state[k], e[k]) if it > 1 else e[k] for k in state}
        if all(new[k].lo == state[k].lo and new[k].hi == state[k].hi and new[k].g == state[k].g for k in state):
            break
        state = new
    else:
        raise SystemExit(f"Poly1305 {style}: no fixed point (accumulators unbounded)")
    # Four non-negative integer words with a total below 2p need at most one
    # subtraction.
    limbs = [state[f"H{2 * i}"] for i in range(4)]
    if not all(limb.lo >= 0 and limb.g >= 32 * i for i, limb in enumerate(limbs)):
        raise SystemExit(f"Poly1305 {style}: finalizer requires nonnegative, word-aligned limbs")
    if sum(limb.hi for limb in limbs) >= 2 * (2**130 - 5):
        raise SystemExit(f"Poly1305 {style}: finalizer requires an accumulator below twice the modulus")
    if fixed_hib:
        head, fast4, tail8 = fx_final_frame(style)
        e = dict(state)
        e["k0"] = AV(0, P2(32) - 1, 0)
        e["k1"] = AV(0, P2(32) - 1, 0)
        A.run(head, e, "final_head")
        if not 0 <= e["q"].lo <= e["q"].hi <= 1:
            raise SystemExit(f"Poly1305 {style} frame: the final quotient is not 0 or 1")
        e4 = dict(e)
        A.run(fast4, e4, "final4")
        e8 = dict(e)
        A.run(tail8, e8, "final8")
    else:
        e = dict(state)
        e.update({f"k{i}": AV(0, P2(32) - 1, 0) for i in range(4)})
        A.run(fx_final(style), e, "final")
        if not 0 <= e["q"].lo <= e["q"].hi <= 1:
            raise SystemExit(f"Poly1305 {style}: the final quotient is not 0 or 1")
    return A, it


def prove_r22():
    A = Abstract()
    L = P2(22)
    env = {f"r{i}": AV(0, L - 1, 0) for i in range(5)}
    # Since t3 is below 2^28, shifting it right by 14 leaves at most 14 bits in r5.
    env["r5"] = AV(0, P2(14) - 1, 0)
    for j in range(1, 6):
        env[f"s{j}"] = AV(0, 20 * env[f"r{j}"].hi, 2)
    state = {f"h{i}": AV(0, 0, 10**6) for i in range(6)}
    body = r22_block()
    for it in range(1, 201):
        e = dict(env)
        e.update(state)
        e.update({f"n{i}": AV(0, L - 1, 0) for i in range(5)})
        # The last limb holds the top 18 block bits and the bit at 2^128.
        e["n5"] = AV(0, P2(18) - 1 + P2(18), 0)
        A.run(body, e, "r22block")
        new = {k: join(state[k], e[k]) if it > 1 else e[k] for k in state}
        if it > 1 and all(new[k].lo == state[k].lo and new[k].hi == state[k].hi and new[k].g == state[k].g for k in state):
            break
        state = new
    else:
        raise SystemExit("Poly1305 r22: no fixed point")
    e = dict(state)
    e.update({f"k{i}": AV(0, P2(32) - 1, 0) for i in range(4)})
    A.run(r22_final(), e, "r22final")
    return A, it


SIGNATURE = """(
	otk: buffer, otkOff: number,
	aad: buffer?, aadOff: number, aadLen: number,
	ct: buffer, ctOff: number, ctLen: number,
	aead: boolean
): (number, number, number, number)"""

FRAME_SIGNATURE = """(
	otk: buffer, otkOff: number,
	ct: buffer, ctOff: number, ctLen: number,
	tag8: boolean
): (number, number)"""

KEY_READ = "\tlocal r0, r1, r2, r3 = readu32(otk, otkOff), readu32(otk, otkOff + 4), readu32(otk, otkOff + 8), readu32(otk, otkOff + 12)"

CLAMP_R22 = """	local t0 = band(readu32(otk, otkOff), 0x0FFFFFFF)
	local t1 = band(readu32(otk, otkOff + 4), 0x0FFFFFFC)
	local t2 = band(readu32(otk, otkOff + 8), 0x0FFFFFFC)
	local t3 = band(readu32(otk, otkOff + 12), 0x0FFFFFFC)"""

LEN_SPLIT_MOD = """				local aHi = aadLen // 4294967296
				local cHi = ctLen // 4294967296
				m0, m1, m2, m3 = aadLen - aHi * 4294967296, aHi, ctLen - cHi * 4294967296, cHi"""

LEN_SPLIT_FLOOR = """				local aHi = math.floor(aadLen * (2 ^ -32))
				local cHi = math.floor(ctLen * (2 ^ -32))
				m0, m1, m2, m3 = aadLen - aHi * 4294967296, aHi, ctLen - cHi * 4294967296, cHi"""

TAIL_GENERAL = """				m0, m1, m2, m3 = readTail(src, pos, stop, aead)
				if not aead then
					hib = 0
				end
				pos = stop"""

TAIL_FRAME = """			local left = stop - pos
			local r = band(left, 3)
			local w = 0
			local tp = stop - r
			if r == 1 then
				w = readu8(ct, tp)
			elseif r == 2 then
				w = readu16(ct, tp)
			elseif r == 3 then
				w = readu16(ct, tp) + readu8(ct, tp + 2) * 65536
			end
			if left >= 12 then
				m0, m1, m2, m3 = readu32(ct, pos), readu32(ct, pos + 4), readu32(ct, pos + 8), w
			elseif left >= 8 then
				m0, m1, m2, m3 = readu32(ct, pos), readu32(ct, pos + 4), w, 0
			elseif left >= 4 then
				m0, m1, m2, m3 = readu32(ct, pos), w, 0, 0
			else
				m0, m1, m2, m3 = w, 0, 0, 0
			end
			pos = stop"""

KEYS = "\tlocal k0, k1, k2, k3 = readu32(otk, otkOff + 16), readu32(otk, otkOff + 20), readu32(otk, otkOff + 24), readu32(otk, otkOff + 28)"


def emit_fx(name, style):
    body = fx_block_par4(style, fixed_hib=False).luau("\t\t\t")
    len_split = LEN_SPLIT_FLOOR if style == "floor" else LEN_SPLIT_MOD
    out = f"""local function {name}{SIGNATURE}
{KEY_READ}
{key_setup_mask15().luau(chr(9))}

	local H0, H2, H4, H6 = 0, 0, 0, 0
	for seg = 0, 2 do
		local src: buffer, pos: number, stop: number
		local isLen = false
		if seg == 0 then
			if aad == nil or aadLen == 0 then
				continue
			end
			src, pos, stop = aad, aadOff, aadOff + aadLen
		elseif seg == 1 then
			if ctLen == 0 then
				continue
			end
			src, pos, stop = ct, ctOff, ctOff + ctLen
		else
			if not aead then
				break
			end
			isLen = true
			src, pos, stop = ct, 0, 0
		end
		local stop16 = stop - 16
		local hib = 2 ^ 128
		local m0: number, m1: number, m2: number, m3: number = 0, 0, 0, 0
		while true do
			if pos <= stop16 then
				m0 = readu32(src, pos)
				m1 = readu32(src, pos + 4)
				m2 = readu32(src, pos + 8)
				m3 = readu32(src, pos + 12)
				pos += 16
			elseif pos < stop then
{TAIL_GENERAL}
			elseif isLen then
				isLen = false
{len_split}
			else
				break
			end
{body}
		end
	end

{KEYS}
{fx_final(style).luau(chr(9))}
	return o0, o1, o2, o3
end
"""
    if style == "floor":
        assert "//" not in out and "%" not in out, f"{name} must not divide under native codegen"
    return out


def emit_frame_fx(name, style):
    body = fx_block_par4(style, fixed_hib=True).luau("\t\t")
    head, fast4, tail8 = fx_final_frame(style)
    if style == "floor":
        fin = f"""\tlocal k0 = readu32(otk, otkOff + 16)
{head.luau(chr(9))}
\tif not tag8 then
\t\treturn o0, 0
\tend
\tlocal k1 = readu32(otk, otkOff + 20)
{tail8.luau(chr(9))}
\treturn o0, o1"""
    else:
        fin = f"""\tlocal k0 = readu32(otk, otkOff + 16)
{head.luau(chr(9))}
\tif not tag8 then
{fast4.luau(chr(9) * 2)}
\t\treturn o0, 0
\tend
\tlocal k1 = readu32(otk, otkOff + 20)
{tail8.luau(chr(9))}
\treturn o0, o1"""
    out = f"""local function {name}{FRAME_SIGNATURE}
{KEY_READ}
{key_setup_mask15().luau(chr(9))}

	local H0, H2, H4, H6 = 0, 0, 0, 0
	local pos = ctOff
	local stop = ctOff + ctLen
	local stop16 = stop - 16
	local last = false
	local m0: number, m1: number, m2: number, m3: number = 0, 0, 0, 0
	while true do
		if pos <= stop16 then
			m0 = readu32(ct, pos)
			m1 = readu32(ct, pos + 4)
			m2 = readu32(ct, pos + 8)
			m3 = readu32(ct, pos + 12)
			pos += 16
		elseif pos < stop then
{TAIL_FRAME}
		elseif not last then
			last = true
			m0, m1, m2, m3 = 0, 0, ctLen, 0 -- a Luau buffer is at most 1 GB (< 2^32)
		else
			break
		end
{body}
	end

{fin}
end
"""
    if style == "floor":
        assert "//" not in out and "%" not in out, f"{name} must not divide under native codegen"
    return out


R22_SPLIT = """			local n0 = band(m0, 0x3fffff)
			local n1 = bor(rshift(m0, 22), lshift(band(m1, 0xfff), 10))
			local n2 = bor(rshift(m1, 12), lshift(band(m2, 0x3), 20))
			local n3 = band(rshift(m2, 2), 0x3fffff)
			local n4 = bor(rshift(m2, 24), lshift(band(m3, 0x3fff), 8))
			local n5 = rshift(m3, 14) + hib"""


def emit_r22(name):
    body = r22_block().luau("\t\t\t")
    return f"""local function {name}{SIGNATURE}
{CLAMP_R22}
	local r0 = band(t0, 0x3fffff)
	local r1 = bor(rshift(t0, 22), lshift(band(t1, 0xfff), 10))
	local r2 = bor(rshift(t1, 12), lshift(band(t2, 0x3), 20))
	local r3 = band(rshift(t2, 2), 0x3fffff)
	local r4 = bor(rshift(t2, 24), lshift(band(t3, 0x3fff), 8))
	local r5 = rshift(t3, 14)
	local s1, s2, s3, s4, s5 = 20 * r1, 20 * r2, 20 * r3, 20 * r4, 20 * r5

	local h0, h1, h2, h3, h4, h5 = 0, 0, 0, 0, 0, 0
	for seg = 0, 2 do
		local src: buffer, pos: number, stop: number
		local isLen = false
		if seg == 0 then
			if aad == nil or aadLen == 0 then
				continue
			end
			src, pos, stop = aad, aadOff, aadOff + aadLen
		elseif seg == 1 then
			if ctLen == 0 then
				continue
			end
			src, pos, stop = ct, ctOff, ctOff + ctLen
		else
			if not aead then
				break
			end
			isLen = true
			src, pos, stop = ct, 0, 0
		end
		local stop16 = stop - 16
		local hib = 262144 -- 2^128 = bit 18 of limb 5
		local m0: number, m1: number, m2: number, m3: number = 0, 0, 0, 0
		while true do
			if pos <= stop16 then
				m0 = readu32(src, pos)
				m1 = readu32(src, pos + 4)
				m2 = readu32(src, pos + 8)
				m3 = readu32(src, pos + 12)
				pos += 16
			elseif pos < stop then
{TAIL_GENERAL}
			elseif isLen then
				isLen = false
{LEN_SPLIT_MOD}
			else
				break
			end
{R22_SPLIT}
{body}
		end
	end

{KEYS}
{r22_final().luau(chr(9))}
	return o0, o1, o2, o3
end
"""


def report(label, A, it):
    worst = max(A.worst.values()) if A.worst else 0
    headroom = A.headroom()
    ok = not A.violations and headroom >= HEADROOM_MIN
    print(
        f"  {label:<28} fixed point {it:>3} it  widest {worst:6.2f} of 53 bits  headroom {headroom:4.2f}"
        f" (>= {HEADROOM_MIN})  min granularity 2^{A.min_g}  violations {len(A.violations)}  {'OK' if ok else 'FAIL'}"
    )
    for v in A.violations[:10]:
        print("      violation:", v)
    return ok


def regions():
    """Checks all five kernels and returns the combined result and the list of
    shipped.Function entries.
    """
    ok = True
    A, it = prove_fx("mod", fixed_hib=False)
    ok &= report("Poly1305 fx  (tagFx)", A, it)
    A, it = prove_fx("mod", fixed_hib=True)
    ok &= report("Poly1305 fx  (tagFrameFx)", A, it)
    A, it = prove_fx("floor", fixed_hib=False)
    ok &= report("Poly1305 fxn (tagFxn)", A, it)
    A, it = prove_fx("floor", fixed_hib=True)
    ok &= report("Poly1305 fxn (tagFrameFxn)", A, it)
    A, it = prove_r22()
    ok &= report("Poly1305 r22 (tagR22)", A, it)
    return ok, [
        shipped.Function("tagFx", emit_fx("tagFx", "mod")),
        shipped.Function("tagFrameFx", emit_frame_fx("tagFrameFx", "mod")),
        shipped.Function("tagFxn", emit_fx("tagFxn", "floor"), native=True),
        shipped.Function("tagFrameFxn", emit_frame_fx("tagFrameFxn", "floor"), native=True),
        shipped.Function("tagR22", emit_r22("tagR22"), native=True),
    ]


def main():
    mode = shipped.mode_from_argv()
    print("gen_poly1305: proving the Poly1305 kernels")
    ok, regs = regions()
    if not ok:
        print("gen_poly1305: NOT PROVEN (violations or headroom below the minimum) - refusing to emit")
        return 1
    if mode == "print":
        for r in regs:
            print(r.text)
        return 0
    if mode == "write":
        changed = shipped.write(TARGET, regs)
        print(f"gen_poly1305: {'rewrote' if changed else 'unchanged'} {TARGET}")
        return 0
    same, message = shipped.check(TARGET, regs)
    print("gen_poly1305: " + message)
    return 0 if same else 1


if __name__ == "__main__":
    sys.exit(main())
