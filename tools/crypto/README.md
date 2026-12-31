# tools/crypto

Generators and proofs for Signet's float-exact crypto kernels, which are embedded in `src/Security/Poly1305.luau` and
`src/Security/X25519.luau`.

Luau has no 64-bit integers, so the kernels multiply in doubles. A double holds whole numbers exactly up to 2^53, and
some devices round differently or fuse a multiplication with an addition. So the rule is that no kernel may round at
all: every product and sum must stay exact, whatever the device does. The generators prove that bound, and the
emulator below replays the shipped code under seven rounding models.

Run every gate with `lune run lune/check-crypto`. `lune run lune/test-all` runs it too, as its `crypto` step.

## Generators

You need Python 3.9 or later. `gen_vectors.py` also needs `pip install cryptography`.

| Script | Owns | Proof |
|---|---|---|
| `gen_poly1305.py` | `tagFx`, `tagFxn`, `tagR22` in `src/Security/Poly1305.luau` | abstract interpretation of the key setup, the block loop at its fixed point and the finalisation |
| `gen_x25519.py` | the `buffer` and `bit32` locals, `WIDTH`, `dig`, `fe`, `fadd`, `fsub`, `decode`, `encode` and `fmul` / `fsqr` / `fmulkadd` / `fcarry` with the `Fx` and `Fxn` suffixes in `src/Security/X25519.luau` | the same, over the carried and uncarried limb classes the ladder, the inversion and the field KAT feed it; `decode` and `encode` must be the reviewed text and run as emitted on chosen inputs in exact arithmetic, a model of `encode`'s carry passes is bounded over the carried class, and Lune runs the module's own two in place on the same inputs; it also checks that the `Fx` / `Fxn` ladder twins match |
| `gen_vectors.py` | `test/Specs/Crypto/generated/OpenSsl.luau` (the whole file) and `local EXPECT` in `src/Security/Select.luau` | pyca/cryptography (OpenSSL) and hashlib, each checked against RFC 8439, RFC 7748 and the XChaCha draft |

`local EXPECT_BLAKE3` in `src/Security/Select.luau` (the hybrid MAC's known answers) sits
outside the generated block and belongs to no generator, because hashlib has no Blake3.
`test/Specs/Crypto/Blake3Mac.spec.luau` checks it against the host's EncodingService instead (Lune's serde, or the
engine in Studio).

Each script takes one of three modes:

- `--check` (the default): re-prove the kernels and compare regenerated and shipped text after CRLF-to-LF normalisation.
- `--write`: rewrite the regions the generator owns.
- `--print`: print the raw emission (`gen_x25519.py` then skips its twin check and its Lune run).

The abstract interpreter checks the field and MAC kernel bounds, exactness and 1.5-bit headroom.
For X25519, `REVIEWED` pins the raw decoder, encoder and four declarations by SHA-256. A changed emission needs
review before updating the digest. The renderer evaluates the codec's numeric expressions on chosen inputs using
exact rationals with binary64 checks. It handles the templates' locals, assignments, calls and numeric control
flow, with stricter word, byte, shift and buffer arguments than Luau. Its expression grammar excludes tuples, lists,
starred arguments and comparisons as values. It cannot certify arbitrary Luau. The decoder's scaled limbs are
compared with bit fields. The encoder must retain its scratch binding, leave the digits in range and write the
32 bytes of the integer residue once each at the requested offset. The carry-pass interval model separately bounds
both styles' carried input classes. A canary exercises 47 defects and its positive controls.

In `--check` and `--write`, the generator formats one spliced candidate, checks the ladder twins and loads that
candidate in Lune with two test-only insertions. The runner captures the codecs and scratch after the encoder and
checks their identity at the module return. It uses offsets 0 and 3, prefilled limbs and buffer margins, and compares
each row with its own expectation, including one deliberately wrong answer per function. Both public `FieldKat`
styles must match the Python modular calculation. The generator requires successful calls, the executed row totals
and exit code zero. It checks the source snapshot again before comparing or writing the candidate.

`shipped.py` splices the raw emission into the shipped file and formats it with the pinned StyLua (`stylua.toml`).
The comparison uses LF-normalised text. Code outside the generated regions stays hand-written.
Function regions include their optional `@native` attribute. The Bor kernels, X25519's shared helpers and
Poly1305's independent fallback request native compilation; Lazy remains interpreted. This preserves fallback
throughput and self-tests while avoiding compilation of the interpreter variants at startup. Twin checks
compare function bodies independently of this compilation choice. The arithmetic emulator preserves attributes and disables
code generation, so every operation in both variants still runs through its instrumentation.

`fpdsl.py` is the DSL with its Luau emitter and its abstract interpreter. `poly_dsl.py` holds the Poly1305
programs written in it.

**Never hand-edit a generated region.** Change the generator instead, run `--write`, and then rerun
`lune/check-crypto`.

## Emulation, lint and ladder (Luau)

- **`Audit.luau`, with `emu/Xform.luau`, `emu/Fenv.luau` and `emu/Loader.luau`**
  - Loads the shipped Poly1305, X25519, ChaCha and BLAKE2s modules with every arithmetic operator replaced by a
    hook.
  - Checks every operation for exactness, subnormals, `-0` written with `writef64`, and the ranges of `bit32` and
    `buffer` arguments.
  - Replays every case under RZ, RU, RD, x87, FMA, fmsub-in-`%` and RZ+FMA.
  - `Audit.Canary()` proves that the emulator can detect each kind of defect.
- **`Lint.luau`**: the magic-pattern lint over `src/Security`, `src/Wire`, `src/Schema/Canon.luau` and
  `src/Session`. An exception is allowed only through a reviewed `ALLOW` entry that quotes the exact line.
- **`X25519Codec.luau`**: run by `gen_x25519.py` (above), not by `check-crypto` itself. It loads a given text of
  `src/Security/X25519.luau` through `emu/Loader.luau` (no hooks) and runs its own `decode` and `encode` on the
  generator's inputs at two offsets and the public field KAT on both styles.
- **`Ladder.luau`**: checks that the sliced, resumable X25519 ladder gives the one-shot result for every KAT
  (RFC 7748, OpenSSL and Wycheproof) on both fields, under three slicing schedules.
- **`Codec.luau`**: loads the shipped `src/Codec/Quant.luau`, `src/Codec/Ops.luau` (the
  define-time float helpers, which `Quant` re-exports) and `src/Codec/Writer.luau`
  instrumented and checks, in all 7 configurations against round-to-nearest:
  - `Quant.FloatSteps` (`Ops.FloatSteps`) gives the same `t.Float` steps over a grid of 6,876 parameter sets;
  - `Quant.FloatIndex` codes stay inside the receiver's `0..steps` without the encoder's clamp and within one
    quantum; `F16Bits` / `F24Bits` give a finite code within one unit; `F16Value` / `F24Value` are exact;
    `AngleIndex` and `TimestampEncode` stay within one unit;
  - `Writer.VarInt` / `VarUInt` encodings are byte-identical and the real `Reader` decodes them exactly up
    to ±2^53.
  - Its canary replaces `Ops.FloatSteps` with a plain `ceil((max - min) / step)`, which rounds, and must find
    differences, and the three shipped files must carry instrumented sites.
