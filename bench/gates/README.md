# Performance gates

These checks keep Signet from getting slower, larger or hungrier without anyone noticing. Each one compares the
current source with a baseline in this folder, or with another copy of Signet, and fails when a number got worse. They
run under Lune, so they need neither Studio nor a Roblox server.

They are not benchmarks. A figure from Lune can say that one version costs more than another. It cannot say what
Signet costs on a live server; [bench/README.md](../README.md) is about that.

## The gates

| Gate | Command | Protects | Fails when |
|---|---|---|---|
| CPU | `lune run lune/perf-ab -- <A> <B>` | 154 cases: the hot paths of sending, receiving, calls, values, codecs and start-up | a case, or the average of all cases, is slower in B than in A |
| Allocation, start-up | `lune run lune/check-perf` | bytes allocated in a steady frame and in a send call; frames, bytes and time until a player is ready | a number is over its budget |
| Bytes | `lune run lune/check-wire` | bytes per message in each scenario of the benchmark's simulator | a message grows |
| Frames, memory | `lune run lune/check-loopback` | frames from send to delivery; Lua memory per player and per definition | a delivery takes a frame longer, or memory grows |
| Off mode | `lune run lune/check-off` | `Mode = "Off"` never costs more than the default mode | Off loads a security module, or is dearer in any row |
| Native code | `lune run lune/check-native` | the size of each module's native code | a module or the total grows |
| Ledger | `lune run lune/check-ledger` | the baselines themselves | a baseline changed without a recorded reason |
| Self-test | `lune run lune/check-perfgate` | the gates' own rules | a rule no longer catches what it is there for |

`lune run lune/test-all` runs all of them except the first, and so does CI. Run the CPU gate by hand when a change
touches code that runs per message or per frame.

## Run them

```sh
lune run lune/test-all -- --only=perf,wire,loopback,off,native,ledger,perfgate
```

The CPU gate needs a second copy of Signet to compare with:

```sh
git worktree add --detach .cache/base main           # A: the version before your change
lune run lune/perf-ab -- .cache/base .               # CPU on 154 cases, a few minutes
lune run lune/perf-ab -- .cache/base . --quick       # fewer rounds, for a first look
lune run lune/perf-ab -- .cache/base . --case=S1     # only the cases with "S1" in their name
lune run lune/perf-ab -- .cache/base . --set=Mode=Off  # both sides with Signet's security off
lune run lune/perf-ab -- . .                         # the noise of this computer today
lune run lune/perf-ab -- --list                      # the names of the cases
```

Close other programs first, and do not run two timings at once. The other gates count instead of timing, so a busy
computer does not disturb them much. `check-off` has a timed part and is the exception.

Most gates take `--tree=<folder>` to measure another copy of Signet and `--json=<file>` to write their numbers. The
comment at the top of each script in `lune/` lists its options.

## Read a failure

Every gate prints the rows that failed with the measured value, the baseline and the budget.

**CPU.** The cases come from `test/Specs/Perf` and are listed in `lune/lib/PerfSuite.luau`, 154 cases in all. Each one
runs in two modes, `studio` (native code on, as on a server) and `interp` (interpreted, as on most clients). A, a
second copy of A, and B run in turns within one process. The second copy shows the noise: whatever differs between A
and A is not your change. A case counts as slower when it is more than 6 % slower, more than its own noise, and slower
again when it is measured a second time in fresh copies. The average of a mode fails above 3 %, or above its noise
when that is larger. The exit code is 0 when nothing is slower, 1 when something is, and 2 when a case could not run.

A pass does not prove that nothing changed. A case can be 4 % slower and pass. When you work on one path, look at the
printed ratio and not only at the verdict. The gate also keeps the garbage collector out of its timings, so an
allocation shows in `check-perf` and not here.

**Allocation and start-up.** Rows are named `<scenario>.<side>`, and `:send` marks what the send call allocates by
itself. The scenarios are an idle server, a snapshot to ten players, small events to one and to ten players, a
client's events, and calls in both directions. One new table per frame costs 48 bytes or more, and the budget leaves
8, so it fails. `lune run lune/check-perf -- --only=alloc --verbose` shows which entry point allocates. The start-up
counts are exact. The start-up times have wide limits, because they only have to catch something going badly wrong.

**Bytes.** The benchmark's simulator runs Signet and `SignetOff` through its scenarios with the shipped limits, and
through the core scenarios with raised ones. The figures are a model without Roblox's compression. A growing row
usually means a changed frame header, record header or codec. Rows in which messages were dropped may vary by 3 %.

**Frames.** Three numbers per row, such as `1/1/1`: the frames until delivery, for messages sent at three different
moments. A higher number means that players receive messages later.

**Memory.** Bytes of Lua memory for one more player or one more definition, on the server and on the client. The
budget is the baseline and 64 bytes or 0.2 %, whichever is more. The twentieth player to join must not cost more than
the sixth. If this row fails, something in a join grows with the number of players.

**Off mode.** This gate compares two modes of the same source: modules loaded, native code, CPU, frames, memory and
bytes. In its CPU part Off must also be faster on the paths where the default mode does cryptographic work. When a row
fails, security work has leaked into a path that Off uses.

**Native code.** Sizes are in units of a small test function, not in bytes. Roblox compiles a module's native code
only below a fixed size, and all scripts share one budget, so growth has a price even when nothing gets slower. A
baseline belongs to one version of Lune and one kind of computer. On another one the gate prints and does not fail.

**Self-test.** It feeds fixed inputs to the rules above, stalls one benchmark on purpose, and checks that the CPU
cases still reach every hot function in its `PROBES` list. After renaming a function, update `PROBES` in
`lune/check-perfgate.luau`. After adding or removing a CPU case, update the count in this file and in
`lune/perf-ab.luau`.

## Update a baseline

First decide whether the new number is right. A number that got worse needs a reason that a reviewer would accept,
such as a security fix or a feature that has to sit on that path. When in doubt, look for a cheaper way first.

A number that got better passes with a note. Update the baseline all the same, so that the gain cannot be lost again
unnoticed.

```sh
lune run lune/check-wire -- --update --reason="Batches carry a checksum"
lune run lune/check-loopback -- --update --reason="..."
lune run lune/check-native -- --update --reason="..."
```

Each command measures, rewrites its file in this folder and adds a row to [LEDGER.md](LEDGER.md) with the date, the
hash of the file, the hash of Signet's source and your reason. `check-perf` takes two steps:

```sh
lune run lune/check-perf -- --update
lune run lune/check-ledger -- --record=perf --reason="..."
```

Read the difference in the JSON file before you commit it. `--update` accepts whatever it measured, including changes
you did not expect. Commit the baseline, the ledger row and the change that caused them together.

| Baseline | Budget |
|---|---|
| `budgets.json`, allocation per frame | baseline and 8 bytes |
| `budgets.json`, send calls | exactly the baseline |
| `budgets.json`, frames and number of security modules loaded | exactly the baseline |
| `budgets.json`, handshake bytes | baseline and 5 % |
| `budgets.json`, times | six times the baseline or 150 ms more, whichever is larger |
| `wire.json` | exactly the baseline; 3 % more for rows with dropped messages |
| `loopback.json` | frames exactly; memory with 64 bytes or 0.2 % more |
| `native.json` | exactly the baseline |

Never edit a baseline by hand. The `ledger` step compares each file with the hash in its newest row and fails when
they differ. If two branches both changed a baseline, merge the source, run `--update` once more on the result and
give one reason that covers both.
