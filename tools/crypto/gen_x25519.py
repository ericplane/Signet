"""Checks and generates the shared field code and fx and fxn carries in
src/Security/X25519.luau. The resumable ladder, inversion program and API are
hand-written.

The 12 binary64 limbs follow daily3014's FieldPrime layout. Limb i is a multiple of
2^ceil(255 i / 12). Products accumulate by column, with the wrapped half scaled by 19
* 2^-255. Both styles use an exact balanced carry at bit B. Add 2^(B-1) to c to get
t. Lazy uses the remainder t % 2^B in the interpreter. Bor uses floor(t * 2^-B) * 2^B
for the high part in native code. Carry the high part forward and remove the bias
from the remainder.

The proof checks multiplication, squaring, multiply by a constant followed by
addition, and carries for exact, non-subnormal results. It iterates to a fixed point
over the inputs from the ladder, inversion and field self-test. Class C covers
carried results, carried decoded values and the constants zero and one. Class S
covers sums and differences of two C values before carrying. Emission requires zero
violations and at least HEADROOM_MIN bits to spare.

A SHA-256 digest pins the raw decoder, encoder and four declarations. A restricted
renderer checks selected vectors against exact limb and byte results. A separate
interval model bounds each style's carry passes. The two hand-written versions of
ladderStep, inversionUnit, finalMul and fieldKat must match apart from their field
suffixes.

Run `python tools/crypto/gen_x25519.py` to compare the file after LF normalisation or
use --write to replace the generated regions. Both modes check the paired functions
and run the formatted codecs in Lune at offsets 0 and 3 with FieldKat for both
styles. The --print option prints raw output after the proofs and skips the paired
checks and Lune.
"""
import hashlib
import json
import keyword
import math
import operator
import os
import random
import re
import struct
import subprocess
import sys
import tempfile
from fractions import Fraction
from types import SimpleNamespace

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import shipped  # noqa: E402
from fpdsl import AV, FLOOR, Abstract, C, Prog, V, join  # noqa: E402

TARGET = "src/Security/X25519.luau"
HEADROOM_MIN = 1.5
STYLES = (("mod", "Fx"), ("floor", "Fxn"))
TWINS = ("ladderStep", "inversionUnit", "finalMul", "fieldKat")
# The digest covers the emitted decoder, encoder and the declarations they read.
REVIEWED = "322668b12dcc8d8e93b881a9fe8900ff498baf1d01e8d9e057888a2c83790f7d"

P2 = lambda k: Fraction(2) ** k  # noqa: E731
N = 12
# The limb boundaries in bits are 0, 22, 43, 64, 85, 107, 128, 149, 170, 192, 213, 234
# and 255.
S = [math.ceil(Fraction(255 * i, N)) for i in range(N + 1)]
W = [S[i + 1] - S[i] for i in range(N)]
K19 = 19 * P2(-255)
PRIME = 2**255 - 19
# The two carry chains follow the interleaved order in daily3014's Curve25519 v5.2.1.
CHAIN = [0, 6, 1, 7, 2, 8, 3, 9, 4, 10, 5, 11, 6, 0]
ENCODE_PASSES = 3


# Field programs ---------------------------------------------------------------
def carry(p, c, i, style):
    """Carries limb i into the next limb. Limb 11 wraps into limb zero with a factor of
    19 / 2^255.
    """
    B = S[i + 1]
    if style == "floor":
        # Native code lowers % to fdiv, frintm, fmul and fsub. Scaling before and after
        # floor gives the high part without division.
        p.set("t", V(c[i]) + C(P2(B - 1)))
        p.set("u", FLOOR(V("t") * C(P2(-B))) * C(P2(B)))
        hi = V("u")
        rem = (V("t") - V("u")) - C(P2(B - 1))
    else:
        p.set("t", V(c[i]) + C(P2(B - 1)))
        p.set("u", V("t") % C(P2(B)))
        hi = V("t") - V("u")
        rem = V("u") - C(P2(B - 1))
    if i < N - 1:
        p.set(c[i + 1], V(c[i + 1]) + hi)
    else:
        p.set(c[0], V(c[0]) + hi * C(K19))
    p.set(c[i], rem)


def chain(p, c, style):
    p.let("t", C(0))
    p.let("u", C(0))
    for i in CHAIN:
        carry(p, c, i, style)


def mul_prog(style, square=False):
    p = Prog()
    c = [f"c{k}" for k in range(N)]
    if square:
        for i in range(N - 1):
            p.let(f"d{i}", V(f"a{i}") * C(2))
    for k in range(N):

        def terms(target):
            ts = []
            for i in range(N):
                j = target - i
                if not (0 <= j < N):
                    continue
                if square:
                    if i > j:
                        continue
                    ts.append(V(f"a{i}") * V(f"a{j}") if i == j else V(f"a{j}") * V(f"d{i}"))
                else:
                    ts.append(V(f"a{i}") * V(f"b{j}"))
            return ts

        hi, lo = terms(k + N), terms(k)
        e = None
        if hi:
            h = hi[0]
            for t in hi[1:]:
                h = h + t
            e = h * C(K19)
        for t in lo:
            e = t if e is None else e + t
        p.let(c[k], e)
    chain(p, c, style)
    return p


def carry_prog(style):
    """Carries the decoded input a into class C and stores it in o."""
    p = Prog()
    c = [f"c{k}" for k in range(N)]
    for k in range(N):
        p.let(c[k], V(f"a{k}"))
    chain(p, c, style)
    return p


def mulk_add_prog(style):
    """Computes and carries a + 121665 * b for the inner sum in RFC 7748's z2 = E * (AA
    + a24 * E).
    """
    p = Prog()
    c = [f"c{k}" for k in range(N)]
    for k in range(N):
        p.let(c[k], V(f"a{k}") + V(f"b{k}") * C(121665))
    chain(p, c, style)
    return p


# Field proof ------------------------------------------------------------------
def run_op(A, ins_a, ins_b, prog, tag):
    env = {}
    for i in range(N):
        env[f"a{i}"] = ins_a[i]
        if ins_b is not None:
            env[f"b{i}"] = ins_b[i]
    A.run(prog, env, tag)
    return [env[f"c{i}"] for i in range(N)]


def vec_join(x, y):
    return [join(a, b) for a, b in zip(x, y)]


def vec_add(x, y, sub=False):
    if sub:
        return [AV(a.lo - b.hi, a.hi - b.lo, min(a.g, b.g)) for a, b in zip(x, y)]
    return [AV(a.lo + b.lo, a.hi + b.hi, min(a.g, b.g)) for a, b in zip(x, y)]


def same(x, y):
    return all(a.lo == b.lo and a.hi == b.hi and a.g == b.g for a, b in zip(x, y))


def prove(style):
    A = Abstract()
    MUL, SQR, MKA, CAR = mul_prog(style), mul_prog(style, square=True), mulk_add_prog(style), carry_prog(style)
    # Decoding yields unsigned digits with bit 255 masked.
    dec = [AV(0, P2(S[i + 1]) - P2(S[i]), S[i]) for i in range(N)]
    Cc = run_op(A, dec, None, CAR, "carry(decode)")
    # The ladder also supplies the constants zero and one.
    small = [AV(0, 1, 0)] + [AV(0, 0, S[i]) for i in range(1, N)]
    Cc = vec_join(Cc, small)
    for it in range(1, 100):
        Sv = vec_join(vec_add(Cc, Cc), vec_add(Cc, Cc, sub=True))  # C + C or C - C
        outs = [
            run_op(A, Sv, Sv, MUL, "mul(S,S)"),
            run_op(A, Sv, None, SQR, "sqr(S)"),
            run_op(A, Cc, Cc, MUL, "mul(C,C)"),
            run_op(A, Cc, None, SQR, "sqr(C)"),
            run_op(A, Cc, Sv, MUL, "mul(C,S)"),
            run_op(A, Cc, Sv, MKA, "mulkadd(C,S)"),
        ]
        new = Cc
        for o in outs:
            new = vec_join(new, o)
        if same(new, Cc):
            break
        Cc = new
    else:
        raise SystemExit(f"X25519 {style}: no fixed point")
    return A, it, Cc, (MUL, SQR, MKA, CAR)


# Luau emission ----------------------------------------------------------------
def emit_fn(name, prog, binary):
    loads = "\tlocal " + ", ".join(f"a{i}" for i in range(N)) + " = " + ", ".join(f"a[{i + 1}]" for i in range(N))
    if binary:
        loads += "\n\tlocal " + ", ".join(f"b{i}" for i in range(N)) + " = " + ", ".join(f"b[{i + 1}]" for i in range(N))
    stores = "\n".join(f"\to[{i + 1}] = c{i}" for i in range(N))
    args = "o: Fe, a: Fe, b: Fe" if binary else "o: Fe, a: Fe"
    return f"local function {name}({args})\n{loads}\n{prog.luau(chr(9))}\n{stores}\nend\n"


def emit_fe():
    return "local function fe(): Fe\n\treturn table.create(12, 0)\nend\n"


def emit_addsub(name, op):
    lines = [f"local function {name}(o: Fe, a: Fe, b: Fe)"]
    lines += [f"\to[{i}] = a[{i}] {op} b[{i}]" for i in range(1, N + 1)]
    return "\n".join(lines) + "\nend\n"


def fmt_p2(k):
    return f"2 ^ {k}" if k > 52 else str(2**k)


def emit_decode():
    lines = [
        "local function decode(o: Fe, src: buffer, off: number)",
        "\tlocal w0, w1, w2, w3 = readu32(src, off), readu32(src, off + 4), readu32(src, off + 8), readu32(src, off + 12)",
        "\tlocal w4, w5, w6, w7 = readu32(src, off + 16), readu32(src, off + 20), readu32(src, off + 24), band(readu32(src, off + 28), 0x7fffffff)",
    ]
    for i in range(N):
        lo, w = S[i], W[i]
        q, r = divmod(lo, 32)
        if r + w <= 32:
            v = f"extract(w{q}, {r}, {w})"
        else:
            nlo = 32 - r
            v = f"(rshift(w{q}, {r}) + extract(w{q + 1}, 0, {w - nlo}) * {2**nlo})"
        scale = "" if lo == 0 else f" * {fmt_p2(lo)}"
        lines.append(f"\to[{i + 1}] = {v}{scale}")
    return "\n".join(lines) + "\nend\n"


def emit_encode():
    # Scale by exact powers of two to get integer digits. Carry them into unsigned range
    # and subtract p if needed before packing bytes.
    L = ["local function encode(out: buffer, outOff: number, a: Fe)"]
    for i in range(N):
        L.append(f"\tdig[{i + 1}] = a[{i + 1}]" + ("" if S[i] == 0 else f" * 2 ^ -{S[i]}"))
    L.append(f"\tfor _ = 1, {ENCODE_PASSES} do")
    for i in range(N):
        w = W[i]
        nxt = f"\t\t\tdig[{i + 2}] += c" if i < N - 1 else "\t\t\tdig[1] += 19 * c"
        L += ["\t\tdo", f"\t\t\tlocal c = dig[{i + 1}] // {2**w}", f"\t\t\tdig[{i + 1}] -= c * {2**w}", nxt, "\t\tend"]
    L.append("\tend")
    L.append("\t-- now 0 <= value < 2^255 (and digits canonical); subtract p iff value + 19 >= 2^255")
    L.append("\tlocal g = table.create(12, 0)")
    L.append("\tlocal c = 19")
    for i in range(N):
        w = W[i]
        L += ["\tdo", f"\t\tlocal v = dig[{i + 1}] + c", f"\t\tc = v // {2**w}", f"\t\tg[{i + 1}] = v - c * {2**w}", "\tend"]
    L += [
        "\tif c ~= 0 then",
        "\t\tfor i = 1, 12 do",
        "\t\t\tdig[i] = g[i]",
        "\t\tend",
        "\tend",
        "\t-- pack 255 bits little-endian",
        "\tlocal acc, nb, pos = 0, 0, 0",
        "\tfor i = 1, 12 do",
        "\t\tacc += dig[i] * 2 ^ nb",
        "\t\tnb += WIDTH[i]",
        "\t\twhile nb >= 8 do",
        "\t\t\tlocal byte = acc % 256",
        "\t\t\twriteu8(out, outOff + pos, byte)",
        "\t\t\tacc = (acc - byte) / 256",
        "\t\t\tnb -= 8",
        "\t\t\tpos += 1",
        "\t\tend",
        "\tend",
        "\twriteu8(out, outOff + 31, acc)",
        "end",
    ]
    return "\n".join(L) + "\n"


# Decoder and encoder checks ---------------------------------------------------
class F64(Fraction):
    """The f64 constructor and each installed arithmetic operator check that the
    rational result fits binary64.
    """


def num(x):
    """Reject non-numeric operands as Luau does, including nil, booleans, tables and
    buffers.
    """
    if isinstance(x, bool) or not isinstance(x, (int, Fraction)):
        raise TypeError(f"arithmetic on {type(x).__name__}")
    return Fraction(x)


def f64(x):
    x = num(x)
    if x and (Fraction(float(x)) != x or abs(x) < sys.float_info.min):
        raise ArithmeticError(f"{x} is not a normal binary64 number")
    return F64(x)


def literal(token):
    """Read a literal exactly from its spelling so a value that Luau would round fails
    the check.
    """
    digits = token.replace("_", "").lower()
    try:
        if digits[:2] in ("0x", "0b"):
            n = int(digits, 0)
            if n >= 2**53:
                raise ArithmeticError("wide hexadecimal or binary literal")
            return f64(n)
        return f64(Fraction(digits))
    except ValueError:
        raise SyntaxError(f"{token!r} is not a number") from None


def power(a, b):
    """Models Luau powers only for integer exponents. Fractional powers are outside the
    renderer's scope.
    """
    if num(b) != int(b):
        raise ArithmeticError(f"{b} is not an integer exponent")
    return f64(num(a) ** int(b))


def floordiv(a, b):
    """Luau takes the floor of a binary64 quotient. Check the division before applying
    floor.
    """
    return f64(math.floor(f64(a) / f64(b)))


def mod(a, b):
    """Follow luai_nummod in lnumutils.h and check each step of a - floor(a / b) * b in
    binary64.
    """
    return f64(a) - floordiv(a, b) * f64(b)


for _name in ("add", "sub", "mul", "truediv"):
    _op = getattr(operator, _name)
    setattr(F64, f"__{_name}__", lambda a, b, op=_op: f64(op(num(a), num(b))))
    setattr(F64, f"__r{_name}__", lambda a, b, op=_op: f64(op(num(b), num(a))))
for _name, _op in (("pow", power), ("floordiv", floordiv), ("mod", mod)):
    setattr(F64, f"__{_name}__", _op)
    setattr(F64, f"__r{_name}__", lambda a, b, op=_op: op(b, a))
F64.__neg__ = lambda a: f64(-num(a))


def word(x, bits=32):
    """Require an integer in [0, 2^bits) for bit32 and buffer arguments even where Luau
    accepts other inputs.
    """
    if num(x) != int(x) or not 0 <= x < 2**bits:
        raise ArithmeticError(f"{x} is not a {bits}-bit word")
    return int(x)


def at(b, k, n):
    """Check that the n bytes starting at offset k fit in b. Luau raises otherwise."""
    if word(k) + n > len(b):
        raise IndexError(f"{n} bytes at {k} pass the end of {len(b)}")
    return int(k)


def extract(w, k, n):
    """Luau's bit32.extract requires at least one bit and the whole range from k through
    k + n - 1 must fit in the word.
    """
    if word(n) < 1 or word(k) + n > 32:
        raise ArithmeticError(f"bits {k} .. {k} + {n} - 1 are not in a 32-bit word")
    return f64((word(w) >> int(k)) & ((1 << int(n)) - 1))


class Buffer:
    def __init__(self, data):
        self.data = bytearray(data)


class Table(dict):
    def __setitem__(self, key, value):
        num(key)
        super().__setitem__(key, value)


def readu32(b, k):
    if not isinstance(b, Buffer):
        raise TypeError("readu32 needs a buffer")
    data = b.data
    return f64(struct.unpack_from("<I", data, at(data, k, 4))[0])


LUAU = {  # stand-ins for the emitted codec's operations
    "__builtins__": {},
    "lit": literal,
    "readu32": readu32,
    "band": lambda a, b: f64(word(a) & word(b)),
    "rshift": lambda w, k: f64(word(w) >> word(k, 5)),
    "extract": extract,
    "table": SimpleNamespace(create=lambda n, v: Table.fromkeys(range(1, word(n) + 1), f64(v))),
    "loop": lambda lo, hi: map(f64, range(word(lo), word(hi) + 1)),
    "num": num,
    "truthy": lambda v: v is not None and v is not False,
}
TOKEN = re.compile(r"\s*(0[xXbB]\w*|\d[\d_]*(?:\.[\d_]*)?(?:[eE][-+]?\d+)?|[A-Za-z_]\w*|//|[-+*/=~<>]=|\S)", re.ASCII)
OPERATORS = {"+", "-", "*", "/", "//", "%", "^"}
COMPARE = {"==": "==", "~=": "!=", "<": "<", "<=": "<=", ">": ">", ">=": ">="}
KEYWORDS = {"and", "break", "continue", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in",
            "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while"}


def name(token):
    """Accept only ASCII identifiers and reserve keywords and the renderer's private
    helper names.
    """
    if (not re.fullmatch(r"[A-Za-z_]\w*", token, re.ASCII) or token in KEYWORDS or keyword.iskeyword(token)
            or token in ("lit", "loop", "num", "truthy") or token.startswith("__")):
        raise SyntaxError(f"{token!r} is not rendered here")
    return token


def split(ts, sep=","):
    """Split tokens at each separator outside brackets."""
    parts, depth = [[]], 0
    for t in ts:
        depth += (t in ("(", "[")) - (t in (")", "]"))
        if t == sep and depth == 0:
            parts.append([])
        else:
            parts[-1].append(t)
    return parts


def closes(ts, i):
    """Checks whether the bracket at i closes at the final token."""
    depth = 0
    for j in range(i, len(ts)):
        depth += (ts[j] in ("(", "[")) - (ts[j] in (")", "]"))
        if depth == 0:
            return j == len(ts) - 1
    return False


def expression(ts):
    """Check operands and suffixes while translating numbers and powers. Python supplies
    the numeric precedence.
    """
    pos, out = 0, []

    def take(token):
        nonlocal pos
        if ts[pos:pos + 1] != [token]:
            return False
        out.append("**" if token == "^" else token)
        pos += 1
        return True

    def need(token):
        if not take(token):
            raise SyntaxError(f"expected {token!r} in {ts}")

    def expr():
        nonlocal pos
        while True:
            while take("-"):
                pass
            if pos >= len(ts):
                raise SyntaxError("missing operand")
            t = ts[pos]
            if t[0] in "0123456789":
                literal(t)
                out.append(f"lit({t!r})")
                pos += 1
            else:
                if take("("):
                    expr()
                    need(")")
                else:
                    out.append(name(t))
                    pos += 1
                    if t == "table" and take("."):
                        need("create")
                while True:
                    if take("["):
                        expr()
                        need("]")
                    elif take("("):
                        if not take(")"):
                            expr()
                            while take(","):
                                expr()
                            need(")")
                    else:
                        break
            if pos == len(ts) or ts[pos] not in OPERATORS:
                return
            take(ts[pos])

    expr()
    if pos != len(ts):
        raise SyntaxError(f"unexpected token {ts[pos]!r}")
    return " ".join(out)


def condition(ts):
    """Accept a single numeric comparison or a truth test. A comparison cannot be an
    operand. Only nil and false fail the truth test.
    """
    k = next((i for i, t in enumerate(ts) if t in COMPARE), None)
    if k is not None:
        return f"num({expression(ts[:k])}) {COMPARE[ts[k]]} num({expression(ts[k + 1:])})"
    return f"truthy({expression(ts)})"


def luau(text):
    """Render the codec's locals, assignments, calls and do, for, if and while blocks
    one line at a time. Leaving a block deletes its locals, so reading a shadowed
    outer local can raise.
    """
    lines = text.splitlines()
    signature = re.fullmatch(r"local function (\w+)\(([\w:, ]*)\)", lines[0] if lines else "", re.ASCII)
    if not signature or len(lines) < 2 or lines[-1] != "end":
        raise SyntaxError("not one local function through its end")
    name(signature[1])
    params = []
    for param in signature[2].split(",") if signature[2] else []:
        var, colon, annotation = param.partition(":")
        if colon:
            name(annotation.strip())
        params.append(name(var.strip()))
    py, scopes = [], [set(params)]
    for line in lines[1:-1]:
        if re.search(r"--\[=*\[", line):
            raise SyntaxError("a block comment")
        code = line.split("--")[0].rstrip()
        ts = TOKEN.findall(code)
        pad, opens = " " * (len(scopes) - 1), None
        sets = [i for i, t in enumerate(ts) if t in ("=", "+=", "-=", "*=", "/=")]
        if not ts:
            continue
        elif ts == ["end"] and len(scopes) > 1:
            py += [f"{pad}del {n}" for n in sorted(scopes.pop())] + [f"{pad}pass"]
        elif ts == ["do"]:
            py.append(f"{pad}if True:")
            opens = set()
        elif ts[0] == "for" and ts[2:3] == ["="] and ts[-1] == "do":
            bounds = split(ts[3:-1])
            if len(bounds) != 2:
                raise SyntaxError("expected two loop bounds")
            lo, hi = bounds
            py.append(f"{pad}for {name(ts[1])} in loop({expression(lo)}, {expression(hi)}):")
            opens = {ts[1]}
        elif ts[0] in ("if", "while") and ts[-1] == ("then" if ts[0] == "if" else "do"):
            py.append(f"{pad}{ts[0]} {condition(ts[1:-1])}:")
            opens = set()
        elif ts[0] == "local":
            sides = split(ts[1:], "=")
            names = [name(" ".join(n)) for n in split(sides[0])]
            values = [expression(v) for v in split(sides[1])] if len(sides) == 2 else ["None"] * len(names)
            if len(sides) > 2 or len(values) != len(names):
                raise SyntaxError(f"{code.strip()!r}: not as many values as names")
            py.append(f"{pad}{', '.join(names)} = {', '.join(values)}")
            scopes[-1].update(names)
        elif len(sets) == 1 and (sets[0] == 1 or (ts[1] == "[" and closes(ts[:sets[0]], 1))):
            k = sets[0]
            py.append(f"{pad}{expression(ts[:k])} {ts[k]} {expression(ts[k + 1:])}")
        elif len(ts) > 2 and ts[1] == "(" and closes(ts, 1) and not sets:
            py.append(pad + expression(ts))
        else:
            raise SyntaxError(f"{code.strip()!r} is not a statement rendered here")
        if opens is not None:
            scopes.append(opens)
    if len(scopes) != 1:
        raise SyntaxError("a block without its end")
    return compile("\n".join(py) or "pass", "luau", "exec"), params


def run(program, env, *args):
    """Bind arguments to the rendered function's parameters in order and return the
    environment left after the run.
    """
    code, params = program
    if len(params) != len(args):
        raise TypeError("wrong number of codec arguments")
    env = dict(env, **dict(zip(params, args)))
    exec(code, env) # generated code or a renderer check
    return env


def run_decode(program, v):
    """Decode the 32 bytes of v at offset 3 with every surrounding byte set to 0xff."""
    o = Table()
    run(program, LUAU, o, Buffer(b"\xff" * 3 + v.to_bytes(32, "little") + b"\xff" * 3), f64(3))
    limbs = [o.get(i + 1) for i in range(N)]
    if not all(isinstance(v, F64) for v in limbs):
        raise TypeError("expected numeric limbs")
    return limbs


def run_encode(program, limbs):
    """The encoder must write bytes 3 through 34 of the 38-byte output buffer exactly
    once each. It must keep the original scratch table with all twelve digits in
    range.
    """
    out, written = Buffer(38), []

    def writeu8(b, k, v):
        if b is not out:
            raise LookupError("a write to an object other than the output buffer")
        written.append(at(out.data, k, 1))
        out.data[written[-1]] = word(v, 8)

    dig = Table.fromkeys(range(1, N + 1), f64(0))
    env = dict(LUAU, writeu8=writeu8, dig=dig, WIDTH=Table(enumerate(map(f64, W), 1)))
    final = run(program, env, out, f64(3), Table(enumerate(map(f64, limbs), 1)))
    if final.get("dig") is not dig:
        raise LookupError("encode rebound dig")
    for i in range(N):
        word(dig[i + 1], W[i])
    return bytes(out.data[3:35]) if sorted(written) == list(range(3, 35)) else None


REFUSALS = (ArithmeticError, AttributeError, LookupError, NameError, struct.error, SyntaxError, TypeError)


def agrees(want, check, *args):
    try:
        return check(*args) == want
    except REFUSALS:
        return False


def render(text):
    """Return the rendered program or print a failure and return None for unsupported
    source.
    """
    try:
        return luau(text)
    except REFUSALS as err:
        label = text.partition("(")[0].split()
        print(f"  X25519 {label[-1] if label else 'function'} not rendered here: {err}  FAIL")
        return None


def as_reviewed(text):
    """Selected inputs cannot establish correctness for all values. Require the reviewed
    digest of the emitted codec and its declarations. Review changes before setting
    REVIEWED to the printed digest.
    """
    digest = hashlib.sha256(text.encode()).hexdigest()
    ok = digest == REVIEWED
    print(f"  {'X25519 decode / encode':<24} sha256 {digest}  {'as reviewed  OK' if ok else 'NOT as reviewed  FAIL'}")
    return ok


CANARY = [ # complete functions or statements run with a buffer
    "local x = 2 ^ 53 + 1",
    "local x = 1 // 3",
    "local x = 1 % 3",
    "local x = 2 ^ 0.5",
    "local x = 2 ^ -1074",
    "local x = 0.1",
    "local x = 1e-400",
    "local x = band(1 / 2, 1)",
    "local x = extract(1, 31, 2)",
    "local x = rshift(1, -1)",
    "local x = readu32(src, 29)",
    "local x = readu32(src, 1 / 2)",
    "local x = readu32(src, -1)",
    "local x = readu32(table.create(38, 0), 0)",
    "local x = extract(1, 0, 0)",
    "local function canary(src, band)\nlocal x = band(3, 7)\nend",
    "local x = (1, 2)",
    "local t = table.create(1, 0)\nt[src] = 1",
    "local x = 0x100000000000000000000",
    "local function while(src)\nend",
    "local function canary(src: buf:fer)\nend",
    "local a\u212a = 1",
    "local x = 0 and 1",
    "local x = True",
    "local x = __builtins__",
    "local x = src.hex",
    "local x = src.data",
    "local x = src % 3",
    "local x = +1",
    "local nil = 0",
    "local lit = 1",
    "local x = 1, 2",
    "x = 1, 2",
    "local x = 1 < 2",
    "if 1 < 2 < 3 then\nend",
    "if table.create(1, 0) == table.create(1, 0) then\nend",
    "--[[\nlocal x = 1\n--]]",
    "do\nlocal x = 1",
    "do\nlocal z=1\nend\nlocal x = z",
    "local function canary(src)\nlocal x = 1",
]


def canary():
    """Check that the renderer and encoder harness reject invalid programs and accept
    the controls.
    """

    def body(code, params):
        return luau(code if code.startswith("local function") else f"local function canary({params})\n{code}\nend")

    refused = 0
    for code in CANARY:
        try:
            run(body(code, "src"), LUAU, Buffer(b"n=%d".ljust(32)))
        except REFUSALS:
            refused += 1
    writes = "for i = 0, 31 do\nwriteu8(out, outOff + i, 0)\nend"
    defects = [writes + "\nwriteu8(out, outOff + 32, 0)", writes + "\nwriteu8(out, outOff, 0)"]
    defects += [writes + "\ndig[1] = -1", "local t = table.create(38, 0)\n" + writes.replace("(out,", "(t,")]
    defects += [writes.replace(", 0)", ", 0.5)"), writes + "\nlocal dig = table.create(12, -1)"]
    programs = [body(code, "out, outOff, a") for code in defects] + [body(writes, "out, offset, a")]
    refused += sum(not agrees(bytes(32), run_encode, program, [0] * N) for program in programs)
    control = agrees(bytes(32), run_encode, body(writes, "out, outOff, a"), [0] * N)
    env = run(body("local x, y = 1, 1\nif 0 then\nx = 2\nend\nlocal y\nif flag then\nx = 3\nend", "flag"), LUAU, False)
    ok = refused == len(CANARY) + len(programs) and control and env["x"] == 2 and env["y"] is None
    print(
        f"  {'X25519 checker canary':<24} {refused} defects refused, positive controls checked"
        f"  {'OK' if ok else 'FAIL'}"
    )
    return ok


def decode_inputs():
    """Include each single bit, an all-ones input and 16 seeded random inputs."""
    rng = random.Random(161)
    return [1 << k for k in range(256)] + [(1 << 256) - 1] + [rng.getrandbits(256) for _ in range(16)]


def fields(v):
    """Extract each limb's integer bits from S[i] through S[i + 1] - 1, dropping bit
    255.
    """
    return [(v >> S[i]) & ((1 << W[i]) - 1) for i in range(N)]


def prove_decode(program, inputs):
    """Check each selected input against the limb's bit field scaled by 2^S[i]."""
    ok = all(agrees([f << s for f, s in zip(fields(v), S)], run_decode, program, v) for v in inputs)
    print(
        f"  {'X25519 decode':<24} {len(inputs)} inputs (every bit, all ones, random) give the limb fields exactly"
        f"  {'OK' if ok else 'FAIL'}"
    )
    return ok


def prove_encode(label, Cc, program):
    """Check encoding on class C from the last multiplication in the ladder and field
    self-test. The spacing of limb i is at least 2^S[i], so multiplying by 2^-S[i]
    gives an integer digit.

    Split each digit interval by quotient to keep the remainder exact. The lowest
    digit receives the wrap of 19 times the carry, so join interval sets only when
    that digit agrees. Passes must settle below 2^255. Adding 19 can then carry at
    most one per digit, and the packer holds one digit plus fewer than eight bits.

    Run the emitted encoder on zero, -1 and 2^22 - 1 represented by (-1, 1, 0, ...).
    Try each limb at both bounds with the rest zero, then all at the lower or upper
    bounds. Class C ranges from -p to p, so use the digits of p - 1 through 2^255 - 1
    to cover conditional subtraction.

    Add 16 seeded vectors with digits from -2 through 2 and 16 spanning C. Check
    scratch digits and offset writes against the value modulo p. Return the result
    and all digit vectors.
    """
    ok = all(v.g >= S[i] for i, v in enumerate(Cc))
    boxes = [[(math.ceil(v.lo / P2(S[i])), math.floor(v.hi / P2(S[i]))) for i, v in enumerate(Cc)]]
    ends = boxes[0]
    high, settled = 0, None
    for n in range(1, ENCODE_PASSES + 1):
        for i in range(N):
            b, t, k = 2 ** W[i], (i + 1) % N, 19 if i == N - 1 else 1
            joined = {}
            for box in boxes:
                lo, hi = box[i]
                for q in range(lo // b, hi // b + 1):
                    part = list(box)
                    part[i] = (max(lo, q * b) - q * b, min(hi, q * b + b - 1) - q * b)
                    part[t] = (box[t][0] + k * q, box[t][1] + k * q)
                    high = max(high, abs(lo), abs(hi), abs(q * b), abs(k * q), *map(abs, part[t]))
                    old = joined.get(part[0], part)
                    joined[part[0]] = [(min(x[0], y[0]), max(x[1], y[1])) for x, y in zip(old, part)]
            boxes = list(joined.values())
        if settled is None and all(0 <= lo <= hi < 2**w for box in boxes for (lo, hi), w in zip(box, W)):
            settled = n
    carry, most, bits, peak = 19, 0, 0, 0
    for w in W:
        carry = (2**w - 1 + carry) >> w
        most, peak, bits = max(most, carry), max(peak, bits + w), (bits + w) % 8
    widest = math.log2(high)
    ok &= settled is not None and most <= 1 and max(widest, peak) <= 53 - HEADROOM_MIN
    rng, full = random.Random(161), [2**w - 1 for w in W]
    inputs = [[0] * N, [-1] + [0] * (N - 1), [-1, 1] + [0] * (N - 2), [lo for lo, _ in ends], [hi for _, hi in ends]]
    inputs += [[e if j == i else 0 for j in range(N)] for i in range(N) for e in ends[i]]
    inputs += [[full[0] - 19 + k] + full[1:] for k in range(20)]
    inputs += [[rng.randint(-2, 2) for _ in range(N)] for _ in range(16)]
    inputs += [[rng.randint(lo, hi) for lo, hi in ends] for _ in range(16)]
    wrong = sum(not agrees(value(ds), run_encode, program, [d * P2(s) for d, s in zip(ds, S)]) for ds in inputs)
    ok &= wrong == 0
    state = f"digits in range after pass {settled} of {ENCODE_PASSES}" if settled else "digits NOT in range"
    print(
        f"  {label:<24} {state}  widest {widest:5.2f} of 53 bits  subtraction carry <= {most}  packer {peak} bits"
        f"  {len(inputs) - wrong} of {len(inputs)} inputs right  {'OK' if ok else 'FAIL'}"
    )
    return ok, inputs


def value(digits):
    """Returns the 32 little-endian bytes of the digits' value modulo p."""
    return (sum(d << s for d, s in zip(digits, S)) % PRIME).to_bytes(32, "little")


def field_kat():
    """Follows the public FieldKat sequence modulo p from 2^255 - 1 and p - 1."""
    a, b = 2**255 - 1, PRIME - 1
    s, d = (a + b) % PRIME, (a - b) % PRIME
    r = s * s * d % PRIME
    for _ in range(8):
        r = r * r * s % PRIME
    return ((r + 121665 * d) * d % PRIME).to_bytes(32, "little").hex()


def in_lune(source, decodes, encodes):
    """Run the formatted codecs at two offsets and the public known-answer check in both
    field styles.
    """
    decode, encode = [], []
    for off in (0, 3):
        for v in decodes:
            data = b"\xff" * off + v.to_bytes(32, "little") + b"\xff" * 3
            decode.append(dict(input=data.hex(), off=off, answer=fields(v), expect=True))
        for digits in encodes:
            encode.append(dict(input=digits, off=off, answer=value(digits).hex(), expect=True))
    decode.append(dict(decode[0], answer=[0] * N, expect=False))
    encode.append(dict(input=[1] + [0] * (N - 1), off=3, answer=bytes(32).hex(), expect=False))
    want = f"decode {2 * len(decodes) + 1}, encode {2 * len(encodes) + 1}, FieldKat 2"
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "vectors.json")
        with open(path, "w", encoding="utf-8") as f:
            json.dump({"source": source, "shift": S[:N], "decode": decode, "encode": encode, "field": field_kat()}, f)
        try:
            result = subprocess.run(["lune", "run", "tools/crypto/X25519Codec", path], cwd=shipped.ROOT,
                                    capture_output=True, text=True, encoding="utf-8", errors="replace")
            said = result.stdout.strip() or " ".join(result.stderr.strip().splitlines()[:2])
            ok = result.stdout.splitlines() == [want] and result.returncode == 0
        except OSError as err:
            said, ok = f"could not start lune ({err})", False
    print(
        f"  {'X25519 decode / encode':<24} in Lune, in place in {TARGET}: {said}, the last of each planted wrong"
        f"  {'OK' if ok else 'FAIL'}"
    )
    return ok


def report(label, A, it):
    worst = max(A.worst.values()) if A.worst else 0
    headroom = A.headroom()
    ok = not A.violations and headroom >= HEADROOM_MIN
    print(
        f"  {label:<24} fixed point {it:>3} it  widest {worst:6.2f} of 53 bits  headroom {headroom:4.2f}"
        f" (>= {HEADROOM_MIN})  min granularity 2^{A.min_g}  violations {len(A.violations)}  {'OK' if ok else 'FAIL'}"
    )
    for v in A.violations[:10]:
        print("      violation:", v)
    return ok


def regions():
    # LUAU supplies stand-ins for these declarations used by the decoder and encoder.
    lines = [
        "local readu32, readu8, writeu8 = buffer.readu32, buffer.readu8, buffer.writeu8",
        "local band, rshift, extract = bit32.band, bit32.rshift, bit32.extract",
        "local WIDTH = { " + ", ".join(map(str, W)) + " }",
        "local dig = table.create(12, 0)",
    ]
    decode, encode = emit_decode(), emit_encode()
    ok = as_reviewed("\n".join(lines) + "\n" + decode + encode) and canary()
    decoder, program = (render(decode), render(encode)) if ok else (None, None)
    decodes = decode_inputs()
    ok = decoder is not None and program is not None and prove_decode(decoder, decodes)
    encodes = []
    regs = [shipped.Line(line.partition(" = ")[0] + " = ", line) for line in lines]
    regs += [
        shipped.Function("fe", emit_fe(), native=True),
        shipped.Function("fadd", emit_addsub("fadd", "+"), native=True),
        shipped.Function("fsub", emit_addsub("fsub", "-"), native=True),
        shipped.Function("decode", decode, native=True),
        shipped.Function("encode", encode, native=True),
    ]
    for style, suffix in STYLES:
        A, it, Cc, (MUL, SQR, MKA, CAR) = prove(style)
        proven = report(f"X25519 {suffix.lower():<3} (f*{suffix})", A, it)
        if ok and proven:
            proven, inputs = prove_encode(f"X25519 encode ({suffix.lower()})", Cc, program)
            encodes += inputs
        ok = ok and proven
        regs += [
            shipped.Function(f"fmul{suffix}", emit_fn(f"fmul{suffix}", MUL, True), native=suffix == "Fxn"),
            shipped.Function(f"fsqr{suffix}", emit_fn(f"fsqr{suffix}", SQR, False), native=suffix == "Fxn"),
            shipped.Function(f"fmulkadd{suffix}", emit_fn(f"fmulkadd{suffix}", MKA, True), native=suffix == "Fxn"),
            shipped.Function(f"fcarry{suffix}", emit_fn(f"fcarry{suffix}", CAR, False), native=suffix == "Fxn"),
        ]
    return ok, regs, decodes, encodes


def check_twins(candidate):
    """The Fx and Fxn ladder functions must agree after replacing each field function's
    suffix.
    """
    bad = []
    for base in TWINS:
        fx = shipped.function_body(TARGET, base + "Fx", candidate)
        fxn = shipped.function_body(TARGET, base + "Fxn", candidate)
        mapped = re.sub(r"\b(\w+)Fx\b", r"\1Fxn", fx)
        if mapped != fxn:
            bad.append(base)
    if bad:
        print(f"  ladder twins: {', '.join(b + 'Fx/' + b + 'Fxn' for b in bad)} differ beyond the field suffix  FAIL")
        return False
    print(f"  ladder twins: {len(TWINS)} Fx/Fxn pairs identical apart from the field suffix  OK")
    return True


def main():
    mode = shipped.mode_from_argv()
    print("gen_x25519: proving the X25519 field kernels")
    ok, regs, decodes, encodes = regions()
    if not ok:
        print("gen_x25519: NOT PROVEN (a FAIL above) - refusing to emit")
        return 1
    if mode == "print":
        for r in regs:
            print(r.text)
        return 0
    snapshot = shipped.read_bytes(TARGET)
    original = shipped.normalise(snapshot)
    candidate = shipped.stylua_format(shipped.splice(original, regs, TARGET), TARGET)
    if not (check_twins(candidate) and in_lune(candidate, decodes, encodes)):
        print(f"gen_x25519: a FAIL above - {TARGET} left as it was")
        return 1
    if shipped.read_bytes(TARGET) != snapshot:
        print(f"gen_x25519: {TARGET} changed during checks  FAIL")
        return 1
    if mode == "write":
        print(f"gen_x25519: {'rewrote' if shipped.write_candidate(TARGET, original, candidate) else 'unchanged'} {TARGET}")
        return 0
    same, message = shipped.compare(TARGET, len(regs), original, candidate)
    print("gen_x25519: " + message)
    return 0 if same else 1


if __name__ == "__main__":
    sys.exit(main())
