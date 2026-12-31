# Contributing to Signet

Bug reports, questions and pull requests are welcome. Report a vulnerability privately, as [SECURITY.md](SECURITY.md)
says. For a new feature or a change to the public API, open an issue first: a name that ships is hard to take back.

Contributions are licensed under the repository's [Apache-2.0 licence](LICENSE).

## Set up

The tools are pinned in `rokit.toml`. [Rokit](https://github.com/rojo-rbx/rokit) installs them, and Wally fetches Jest:

```sh
rokit install
wally install
lune run lune/run-tests        # every spec, in about ten minutes
```

Python 3.11 or newer runs the crypto generators and the release scripts, and the test vectors also need
`pip install cryptography`. Without Python, `lune/test-all` skips those two steps. Node 22.23 or newer builds the docs
site and checks the roblox-ts typings.

Everything runs under [Lune](https://lune-org.github.io/docs), without Studio. `lune/host` stands in for the engine:
instances, remotes, clocks and the scheduler. [docs/ENGINE.md](docs/ENGINE.md) lists what Signet takes from the real
engine and how that was checked. [docs/STUDIO-TESTING.md](docs/STUDIO-TESTING.md) describes the runs in Studio.

## Where things are

| Path | What it is |
|---|---|
| `src/` | The runtime package. `Schema` and `Codec` turn schemas into code, `Sched` decides what leaves when, `Wire` and `Security` build and seal frames, `Gate` checks what arrives, `Session` holds the handshake and the state of each player |
| `testkit/`, `guards/` | SignetTest, the kit for tests, and SignetGuards, the add-on of ready-made guards |
| `cli/` | The `signet` command |
| `types/` | The roblox-ts typings, and their check in `types/test` |
| `test/Specs/` | The specs, by the part they test. `test/TypeFixtures/` holds the files the type check reads |
| `lune/` | The test runner, the simulated engine and the checks |
| `docs/guide/` | The guide. `docs-site/` and `docgen/` make the website from it ([docgen/README.md](docgen/README.md)) |
| `bench/` | The benchmark against other networking libraries ([bench/README.md](bench/README.md)) |
| `tools/crypto/` | The generators of the crypto kernels and their proofs ([tools/crypto/README.md](tools/crypto/README.md)) |
| `scripts/` | The release scripts and the Studio test place |

## Run the checks

```sh
lune run lune/test-all                         # everything CI runs, except the roblox-ts check and the docs site
lune run lune/test-all -- --only=types,lint    # some steps; --skip=... leaves some out
lune run lune/run-tests                        # the specs alone
cd types/test && npm install && npm run check  # the roblox-ts typings
npm run check --prefix docs-site               # the docs site, after npm ci --prefix docs-site
```

`lune/run-tests` takes its settings from the environment:

| Variable | Meaning |
|---|---|
| `SIGNET_SPECS=Codec/,Wire/` | Only the specs whose path holds one of these parts |
| `SIGNET_TEST_NAME=...` | Only the tests whose name matches this pattern |
| `SIGNET_TEST_VERBOSE=1` | Prints every test |
| `SIGNET_TEST_SEED=7` | Another seed for the simulated engine |
| `SIGNET_TEST_TIMEOUT=30` | Seconds a test may take, 10 by default |
| `SIGNET_UPDATE_SNAPSHOTS=1` | Rewrites the snapshots. Read the difference before you commit it |
| `SIGNET_TEST_REPORT_DIR=...` | The folder of the report, `test-results` by default |

## Change something

**Code.** StyLua formats it (`stylua src test lune ...`, settings in `stylua.toml`), selene lints it. Runtime modules
are `--!strict`.

**Names.** Everything public is PascalCase: functions, methods, fields, option keys and the strings an option takes
(`Delivery = "Latest"`). Log codes and the names of wire messages are UPPER_SNAKE (`SEND_INVALID`, `REKEY`). A name
that starts with `_` is not public. Names a game chooses, such as schema fields and enum members, are kept as written.
Faces are called with a dot (`net.Hit.Fire(x)`), objects with a colon (`connection:Disconnect()`).

**Comments.** Few, in plain whole sentences, at most 88 columns wide and above the code they explain. A comment gives
the reason a reader cannot see: a unit, a limit and where it comes from, an order that must hold, what would go wrong
otherwise. It does not repeat the code and does not tell its history.

**Tests.** A fix comes with a spec that fails without it. Try it: take the fix out, see the spec fail, put it back. The
same holds for a new rule. A test that passes either way protects nothing. Tests use a fixed seed and simulated time
and never wait for the real clock.

Two more scripts look for what nobody thought of. `lune run lune/play-games -- --games=500 --seed=1` plays random games
against a model of what Signet promises, and `lune/play-lives` adds joins, stops and reloads. Both take `--shrink`,
which turns the first failure into a small one.

**The public API.** A change shows in `api/*.api` (`gloss api --write`), in the roblox-ts typings under `types/`, in the
guide, and in [CHANGELOG.md](CHANGELOG.md), whose section for a version becomes the text of its GitHub release.

**Speed and size.** The performance gates compare every change with a recorded baseline, and a pull request that costs
more fails. [bench/gates/README.md](bench/gates/README.md) explains how to read a failure, how to compare two versions
with `lune/perf-ab` and when a baseline may be raised. `lune/check-size` keeps the size of the runtime in bounds.

## Generated files

Change the source, then run the command. CI fails when they differ.

| File | Written by |
|---|---|
| `docs/guide/reference/` | `lune run cli/signet docs all` |
| the class and enum names in `src/Schema` (`Classes`, `ClassTypes`, `Enums`, `EnumTypes`) | `lune run cli/signet gen classes` |
| the kernels in `src/Security/Poly1305.luau` and `X25519.luau`, the known answers in `Select.luau`, and `test/Specs/Crypto/generated/OpenSsl.luau` | `python tools/crypto/gen_*.py --write` |
| `test/Specs/Tooling/ConvertFixtures/generated` | `lune run lune/convert-fixtures` |
| `api/*.api` | `gloss api --write` |
| the recording on the docs home page | `lune run docgen/record-home` |
| the figures on the docs benchmark page | `python bench/tools/site_data.py` with the results of two runs, so CI cannot check them ([bench/README.md](bench/README.md)) |
| `bench/gates/*.json` | the gates themselves, with `--update --reason="..."` |

## Release

[scripts/release/README.md](scripts/release/README.md) describes the version bump, the checks and what a `vX.Y.Z` tag
publishes.
