"""Generates known answers for the crypto kernels from a fixed seed. Run `python
tools/crypto/gen_vectors.py` to check both targets after LF normalisation or use
--write to update them. Python 3.9+ and pyca/cryptography are required. If the
package is missing, install it with `pip install cryptography`. Exit code 3 tells
lune/check-crypto to skip this step.

The data file test/Specs/Crypto/generated/OpenSsl.luau contains 117 one-shot Poly1305
tags from pyca using RFC 8439 section 2.5. Random messages span 0 through 80 bytes
and lengths 255, 256 and 1024. Additional cases use the largest clamped r, all-0xff
messages and all-0xff, random or zero s.

The 53 AEAD tags follow RFC 8439 section 2.8. They cover empty and partial blocks of
associated data and ciphertext as well as maximum r with all-0xff data. Each tag
covers the two padded inputs followed by their little-endian 64-bit lengths.

The 64 X25519 cases use 40 OpenSSL public keys and 24 raw u values, including inputs
with bit 255 set or u at least p. RFC 7748 masks that bit and accepts non-canonical
inputs. The Python ladder supplies the expected result and OpenSSL checks each case
it accepts.

The EXPECT table in src/Security/Select.luau supplies seven startup checks. Python
computes ChaCha8Block1 and HChaCha20 with checks against pyca's ChaCha20 and the
XChaCha draft respectively. Blake2s256Keyed uses hashlib. PolyRfc, PolyMax and
X25519Public use pyca, with PolyRfc checked against RFC 8439 section 2.8.2.
X25519Field follows X25519.FieldKat in Python.
"""
import hashlib
import os
import random
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import shipped  # noqa: E402

try:
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms
    from cryptography.hazmat.primitives.poly1305 import Poly1305
except ImportError:  # pragma: no cover - environment dependent
    print("gen_vectors: pyca/cryptography is not installed (pip install cryptography) - cannot regenerate the vectors")
    sys.exit(3)

VECTORS = "test/Specs/Crypto/generated/OpenSsl.luau"
SELECT = "src/Security/Select.luau"
P = 2**255 - 19
SEED = 20261006

# Check the Python references against independent published answers.
RFC8439_282_TAG = "1ae10b594f09e26a7e902ecbd0600691"  # RFC 8439 section 2.8.2
# The XChaCha draft gives this answer in section 2.2.1.
XCHACHA_HCHACHA20 = "82413b4227b27bfed30e42508a877d73a0f9e4d58a74a853c12ec41326d3ecdc"


def poly(key, msg):
    return Poly1305.generate_tag(key, msg)


def aead_macdata(aad, ct):
    def pad(b):
        return b + bytes((-len(b)) % 16)

    return pad(aad) + pad(ct) + struct.pack("<QQ", len(aad), len(ct))


# RFC 7748 reference for canonical and non-canonical inputs --------------------
def x25519_py(k, u):
    k = bytearray(k)
    k[0] &= 248
    k[31] &= 127
    k[31] |= 64
    k = int.from_bytes(k, "little")
    u = int.from_bytes(u, "little") & ((1 << 255) - 1)
    x1, x2, z2, x3, z3, swap = u % P, 1, 0, u % P, 1, 0
    for t in range(254, -1, -1):
        kt = (k >> t) & 1
        swap ^= kt
        if swap:
            x2, x3, z2, z3 = x3, x2, z3, z2
        swap = kt
        A = (x2 + z2) % P
        AA = A * A % P
        B = (x2 - z2) % P
        BB = B * B % P
        E = (AA - BB) % P
        Cc = (x3 + z3) % P
        D = (x3 - z3) % P
        DA = D * A % P
        CB = Cc * B % P
        x3 = (DA + CB) ** 2 % P
        z3 = x1 * (DA - CB) ** 2 % P
        x2 = AA * BB % P
        z2 = E * (AA + 121665 * E) % P
    if swap:
        x2, x3, z2, z3 = x3, x2, z3, z2
    return (x2 * pow(z2, P - 2, P) % P).to_bytes(32, "little")


def ossl_x25519(k, u):
    return X25519PrivateKey.from_private_bytes(k).exchange(X25519PublicKey.from_public_bytes(u))


def ossl_public(k):
    return (
        X25519PrivateKey.from_private_bytes(k)
        .public_key()
        .public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    )


# ChaCha and HChaCha references ------------------------------------------------
M32 = 0xFFFFFFFF
SIGMA = [0x61707865, 0x3320646E, 0x79622D32, 0x6B206574]


def _rounds(x, rounds):
    def rotl(v, n):
        return ((v << n) | (v >> (32 - n))) & M32

    def qr(a, b, c, d):
        x[a] = (x[a] + x[b]) & M32
        x[d] = rotl(x[d] ^ x[a], 16)
        x[c] = (x[c] + x[d]) & M32
        x[b] = rotl(x[b] ^ x[c], 12)
        x[a] = (x[a] + x[b]) & M32
        x[d] = rotl(x[d] ^ x[a], 8)
        x[c] = (x[c] + x[d]) & M32
        x[b] = rotl(x[b] ^ x[c], 7)

    for _ in range(rounds // 2):
        qr(0, 4, 8, 12)
        qr(1, 5, 9, 13)
        qr(2, 6, 10, 14)
        qr(3, 7, 11, 15)
        qr(0, 5, 10, 15)
        qr(1, 6, 11, 12)
        qr(2, 7, 8, 13)
        qr(3, 4, 9, 14)


def chacha_block(key, counter, nonce12, rounds):
    s = SIGMA + list(struct.unpack("<8I", key)) + [counter] + list(struct.unpack("<3I", nonce12))
    x = s[:]
    _rounds(x, rounds)
    return struct.pack("<16I", *[(x[i] + s[i]) & M32 for i in range(16)])


def hchacha(key, nonce16, rounds=20):
    x = SIGMA + list(struct.unpack("<8I", key)) + list(struct.unpack("<4I", nonce16))
    _rounds(x, rounds)
    return struct.pack("<8I", *(x[0:4] + x[12:16]))


# OpenSsl.luau vectors ---------------------------------------------------------
def vectors_file():
    rng = random.Random(SEED)

    def rb(n):
        return bytes(rng.getrandbits(8) for _ in range(n))

    def row(fields):
        return "\t\t{ " + ", ".join(f'{k} = "{fields[k].hex()}"' for k in sorted(fields)) + " },"

    out = [
        "--!strict",
        "-- AUTO-GENERATED by tools/crypto/gen_vectors.py (pyca/cryptography = OpenSSL; non-canonical X25519 u from a",
        "-- pure-Python RFC 7748 ladder cross-checked against OpenSSL). Includes r with every clamp-allowed bit set,",
        "-- all-0xff messages and u >= p. Data only: never edit by hand (python tools/crypto/gen_vectors.py --write).",
        "return {",
        "\tPolyMac = {",
    ]
    r_max = bytes.fromhex("ffffff0ffcffff0ffcffff0ffcffff0f") # maximum clamped r
    cases = [(rb(32), rb(n)) for n in list(range(0, 81)) + [255, 256, 1024]]
    for n in (0, 1, 15, 16, 17, 31, 32, 33, 64, 100, 1024):
        cases.append((r_max + b"\xff" * 16, b"\xff" * n))
        cases.append((r_max + rb(16), b"\xff" * n))
        cases.append((r_max + b"\x00" * 16, b"\xff" * n))
    for key, msg in cases:
        out.append(row({"key": key, "msg": msg, "tag": poly(key, msg)}))
    out += ["\t},", "\tPolyAead = {"]
    lens = [(0, 0), (0, 1), (12, 0), (12, 13), (16, 16), (7, 64), (0, 1024), (20, 1000), (3, 255)]
    lens += [(rng.randrange(0, 40), rng.randrange(0, 300)) for _ in range(40)]
    for al, cl in lens:
        key, aad, ct = rb(32), rb(al), rb(cl)
        out.append(row({"key": key, "aad": aad, "ct": ct, "tag": poly(key, aead_macdata(aad, ct))}))
    for cl in (0, 16, 64, 1024): # maximum r and all-0xff data
        key, aad, ct = r_max + b"\xff" * 16, b"\xff" * 7, b"\xff" * cl
        out.append(row({"key": key, "aad": aad, "ct": ct, "tag": poly(key, aead_macdata(aad, ct))}))
    out += ["\t},", "\tX25519 = {"]
    checked = 0
    for i in range(64):
        k = rb(32)
        if i < 40:
            u = ossl_public(rb(32))
        else:
            u = bytearray(rb(32))
            if i % 3 == 0:
                u[31] |= 0x80 # bit masked by RFC 7748
            if i % 4 == 0: # non-canonical u from p through p + 18
                u = bytearray((P + rng.randrange(0, 19)).to_bytes(32, "little"))
            u = bytes(u)
        want = x25519_py(k, u)
        try:
            if ossl_x25519(k, u) != want:
                raise SystemExit("gen_vectors: the pure-Python X25519 disagrees with OpenSSL")
            checked += 1
        except ValueError:
            # OpenSSL refuses all-zero results for low-order inputs. RFC 7748 still
            # defines the ladder result.
            pass
        out.append(row({"scalar": k, "u": u, "out": want}))
    out += ["\t},", "}"]
    if checked < 40:
        raise SystemExit(f"gen_vectors: only {checked} X25519 vectors were confirmed by OpenSSL")
    counts = (len(cases), len(lens) + 4, 64)
    return "\n".join(out) + "\n", counts, checked


# Startup checks in Select.luau ------------------------------------------------
def select_expect():
    key = bytes(range(32))
    nonce = bytes(range(12))
    blk8 = chacha_block(key, 1, nonce, 8)
    enc = Cipher(algorithms.ChaCha20(key, struct.pack("<I", 1) + nonce), mode=None).encryptor()
    if chacha_block(key, 1, nonce, 20) != enc.update(bytes(64)):
        raise SystemExit("gen_vectors: the pure-Python ChaCha disagrees with OpenSSL ChaCha20")
    hch = hchacha(key, bytes.fromhex("000000090000004a0000000031415927"))
    if hch.hex() != XCHACHA_HCHACHA20:
        raise SystemExit("gen_vectors: the pure-Python HChaCha20 disagrees with the XChaCha draft")
    msg = bytes(range(64)) + bytes(range(37)) # full blocks and a partial block
    b2 = hashlib.blake2s(msg, digest_size=32, key=key).digest()
    otk = bytes.fromhex("7bac2b252db447af09b67a55a4e955840ae1d6731075d9eb2a9375783ed553ff")
    aad = bytes.fromhex("50515253c0c1c2c3c4c5c6c7")
    ct = bytes.fromhex(
        "d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d63dbea45e8ca9671282fafb69da92728b1a71de"
        "0a9e060b2905d6a5b67ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc3ff4def08e"
        "4b7a9de576d26586cec64b6116"
    )
    prfc = poly(otk, aead_macdata(aad, ct))
    if prfc.hex() != RFC8439_282_TAG:
        raise SystemExit("gen_vectors: pyca disagrees with the RFC 8439 2.8.2 tag")
    pmax = poly(b"\xff" * 32, aead_macdata(b"\xff" * 13, b"\xff" * 256))
    # Mirror X25519.FieldKat. Masking bit 255 of 32 all-0xff bytes gives 2^255 - 1. The
    # second input, ec ff .. ff 7f, represents p - 1.
    a = (2**255 - 1) % P
    b = (P - 1) % P
    s_, d_ = (a + b) % P, (a - b) % P
    r = s_ * s_ % P * d_ % P
    for _ in range(8):
        r = r * r % P * s_ % P
    t = (r + 121665 * d_) % P
    field = (t * d_ % P).to_bytes(32, "little")
    xpub = ossl_public(bytes((i * 13 + 1) & 0xFF for i in range(32)))
    rows = [
        f'\tChaCha8Block1 = "{blk8[:32].hex()}"\n\t\t.. "{blk8[32:].hex()}",',
        f'\tHChaCha20 = "{hch.hex()}",',
        f'\tBlake2s256Keyed = "{b2.hex()}",',
        f'\tPolyRfc = "{prfc.hex()}",',
        f'\tPolyMax = "{pmax.hex()}",',
        f'\tX25519Field = "{field.hex()}",',
        f'\tX25519Public = "{xpub.hex()}",',
    ]
    return "local EXPECT = {\n" + "\n".join(rows) + "\n}\n"


def main():
    mode = shipped.mode_from_argv()
    text, counts, checked = vectors_file()
    expect = select_expect()
    print(
        f"gen_vectors: {counts[0]} PolyMac, {counts[1]} PolyAead, {counts[2]} X25519 "
        f"({checked} confirmed by OpenSSL); 7 self-test answers"
    )
    regs = [shipped.Block("local EXPECT = {", expect)]
    if mode == "print":
        print(text)
        print(expect)
        return 0
    if mode == "write":
        a = shipped.write_raw(VECTORS, text)
        b = shipped.write(SELECT, regs)
        print(f"gen_vectors: {'rewrote' if a else 'unchanged'} {VECTORS}; {'rewrote' if b else 'unchanged'} {SELECT}")
        return 0
    ok1, m1 = shipped.check_raw(VECTORS, text)
    ok2, m2 = shipped.check(SELECT, regs)
    print("gen_vectors: " + m1)
    print("gen_vectors: " + m2)
    return 0 if ok1 and ok2 else 1


if __name__ == "__main__":
    sys.exit(main())
