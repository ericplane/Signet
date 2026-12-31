# The Roblox networking benchmark

This folder holds a Roblox place that runs networking libraries one after another through the same work, on the same
server, and measures what each one costs. We use it to see where Signet stands. Everything needed to repeat a run is
here: the place, every library's source, the adapters that connect them, and the tools that turn a log into a report.

**What it is.** A comparison of 20 libraries, plain Roblox remotes and Signet. It measures CPU time on the server and
the client, traffic, latency, message loss, state sync, and behaviour under a hostile client.

**What it is not.** It is not a test of your game. It sends made-up payloads at fixed rates, and it says nothing about
how pleasant a library is to use, how well it is documented, or whether it has the feature you need. One run is one
server, one computer and one moment.

The scenarios, the rules and the settings are our choice. We have tried to be fair to every library, and this document
says where a rule was a judgement. If you find a library set up badly, please open an issue or a pull request: its
adapter is one file in `bench/src/Adapters`.

## What you need

- [Rokit](https://github.com/rojo-rbx/rokit), which installs the pinned Rojo and Lune from `rokit.toml` when you
  run `rokit install`.
- Python 3.10 or later for the collector and the report. They use the standard library only.
- Roblox Studio. For numbers worth quoting, also a Roblox account that can publish a private experience.
- Node.js, only for the report's own tests.

The libraries and their generated code are in the repository, so there is nothing else to install. Run every command
from the root of the repository.

## Run it

### 1. Build the place

```sh
python bench/tools/fingerprint.py --stamp                # optional: records which source the place was built from
rojo build bench.project.json -o bench.rbxl
lune run bench/tools/coldcopies.luau bench.rbxl          # do not skip this one
```

Studio and Roblox servers can keep compiled code of a script they have seen before. `coldcopies` appends a comment to
every library's scripts, so that each library in each new place is compiled afresh and none starts with an advantage.

### 2. Choose a run

Open `bench.rbxl` in Studio. While it is not running, edit the table in `ReplicatedStorage.Bench.Config`. For a first
look, change these two keys:

```lua
	Libraries = { "RemoteEvent", "Signet", "Blink" },
	Scenarios = { "EntitiesMoving20", "SmallEvents" },
```

For a complete run, set `Preset` instead (see [Presets and settings](#presets-and-settings)).

### 3. Play it

| Setup | How | Good for |
|---|---|---|
| Play Solo | Press **Play (F5)**. | A first look, and checking an adapter. Server and client share one process and one CPU. |
| Local server | **Test** tab, **Local Server**, choose the players, **Start**. Set `MinPlayers` first. | Several clients. |
| Private server | Publish the place to a new private experience and join it. | The numbers to quote: a real network and server. |

The run starts by itself once `MinPlayers` clients have loaded. A window on the client shows its progress. During a
run, leave the client's window in front, raise the frame rate cap in Roblox's settings (at a capped frame rate a
client's frame cost cannot be seen), and do nothing heavy on the computer.

### 4. Get the log

The bench writes its results as lines that start with `@@BENCH`. Everything else in a log is ignored.

- **From the client's window.** Press **Log**, copy every page into one text file, then unpack it. This works on a
  private server and holds the lines of the server and the client:

  ```sh
  lune run lune/bench-unpack -- pasted.txt --out=run.txt
  ```

- **From Studio's Output.** Select all of it, copy, and paste it into a text file. With a local server, use the
  server's window.
- **By itself, on your own computer.** Start `lune run lune/bench-sink` before you press Play in Studio. The place
  sends its log to it, and it writes files under `bench-results/captures`. A published server cannot reach your
  computer, so the presets for live runs turn this off.

### 5. Make the report

```sh
python bench/tools/report.py run.txt --date 2030-01-31
python bench/tools/report.py run.txt security.txt --date 2030-01-31 --previous old.txt --previous-date 2030-01-01
python bench/tools/collect.py run.txt --out bench-results/tables
```

`report.py` writes one HTML file to `bench-results/` that opens without a network connection. It holds the standings,
every scenario, charts and notes on whatever went wrong in the run. A log does not hold its date, so pass it.
`--previous` adds a comparison with an earlier run, and `--highlight` picks the library the page follows (Signet by
default).

`collect.py` writes the same measurements as Markdown tables and as `results.json`. The report and the tables number
the players, while a log and `results.json` hold their Roblox names. A log belongs with the tools of its own version,
so keep the report of a run and not only its log.

The documentation site has a benchmark page, made from one full run and one security run:

```sh
python bench/tools/site_data.py bench-results/runs/<full run>/results.json bench-results/runs/<security run>/results.json
```

This writes `docs-site/src/data/benchmark.json`. The places in it come from the same code that the report uses, and it
holds names, versions, places and values only. The script stops when a category could not be ranked, when a run had
more than one player, or when one of Signet's three modes is missing. `docgen/README.md` describes the page.

## Scenarios

Each library goes through the same steps in each scenario. First, three payloads are sent and compared field by field;
a library that changes them is marked invalid there and not ranked. Then come an idle window, a warm-up, a short
pause, the measured window (10 seconds by default), a pause for messages still on their way, and a quiet pause before
the next pair. Only messages of the measured window count. The payloads come from a fixed seed and are the same for
every library.

**Core**

| Name | What is sent | Why |
|---|---|---|
| S1 `EntitiesMoving20`, `EntitiesMoving60` | Server to all: 100 moving entities with position, rotation, health and flags. 20 times a second, and every frame. | Movement, the heaviest steady traffic in many games. |
| S2 `EntitiesStatic` | The same snapshot, unchanged, 10 times a frame. | Shows what Roblox's own compression does with repeated data. |
| S3 `SmallEvents`, `SmallEventsStress` | Client to server: a small integer and a float, 60 and 1,200 times a second. | Input and actions. The second one is far above what a game should send. |
| S4 `Booleans` | Server to all clients: 1,000 random booleans, 20 times a second. | Shows which libraries pack flags into bits. |
| S5 `MixedStrings` | Both ways, 20 times a second: a player profile with texts, optional fields and nested tables. | Ordinary structured data. |
| S6 `RpcRoundTrip` | Client asks, server answers, with four calls open at a time. | Request and reply. |
| S7 `Burst` | Client to server: 1,000 events in one frame, once a second, 30 times. | How a library copes with a pile of events at once. |
| S8 `MixedBroadcast60` | The profile of S5 to all clients every frame. | The cost of each further player. `"All"` leaves it out with one client. |

**Workloads**

| Name | What is sent | Why |
|---|---|---|
| S9 `LargePayload` | An inventory of 4,000 items (about 64 KB) down once a second, and one of 1,000 items up every other second. | Large messages, which some libraries split or refuse. |
| S10 `InstanceRefs` | 20 targets with an Instance each down 10 times a second, and hits up 20 times a second. | Instances have to travel beside a buffer. |
| S11 `ManyEvents` | 100 different events, each once a second in both directions. | Many events used rarely, as in a large game. |

**State sync**

| Name | What is sent | Why |
|---|---|---|
| S12 `StateCrowd` | 150 entities with id, counter, position and yaw, 30 times a second. | Only the newest state matters, so a library may drop old ones. |
| S12 `StateKeyed` | 2,000 records; 1 % change 10 times a second. After 5 seconds each client drops its table and joins again. | Changes to a large table, and late joiners. |

**Security.** In these scenarios one client attacks, using the library's own remotes.

| Name | What the client does |
|---|---|
| X1 `CraftedValues` | Sends values the declared types do not allow, such as NaN, wrong types and texts that are too long. |
| X2 `RemoteSpyRefire` | Records one real message and sends it again 1,000 times in a second, through the raw remote and through the library's own function. |
| X3 `MalformedCalls` | Calls the remotes 2,000 times in two seconds with random, cut-off and wrong arguments. |
| X4 `OversizedCalls` | Sends 20 calls of 512 KB each in two seconds. |
| X5 `NestedBombs` | Sends deeply nested tables. |

The definitions are in `bench/src/Shared/Scenarios.luau`, the payloads in `bench/src/Shared/Payloads.luau`, and the
attacks in `bench/src/Shared/Attack.luau`.

## What is measured

**CPU.** Milliseconds of work per second, for the server and for the client. It adds up the time inside the library's
send calls, the library's own work in each frame, and the time in the game's message handler. The idle window's level
is taken off, so that a cell shows what the traffic costs. What a library does while nothing is sent is a cell of its
own, called Idle.

**Bytes.** What Roblox reports as sent (`Stats.DataSendKbps`) during the measured window, less the idle level, divided
by the number of messages sent. On a real connection this includes Roblox's own framing and compression.

**Latency.** From the call that sends to the handler that receives, one way, on the clock that Roblox shares between
server and client (`Workspace:GetServerTimeNow()`). The tables show the median and the 99th percentile. RPC is
measured as a whole round trip.

**Loss.** Messages sent against messages that arrived. Where a reliable message is missing, latency cannot be paired
and is not shown.

**State sync.** How old the state on the client is, on average and at worst; the traffic; the server's CPU; and how
long a client that joins late needs until it holds every record. At the end, the client's records are compared with
the server's. A library whose records differ is shown as incorrect and not ranked in that scenario.

**Security.** For each attack: invalid values that reached the game's handler; repeated messages that reached it; how
far the server's slow frames rose above those of plain remotes under the same attack; whether the Lua heap passed 64
MB; and errors that the attack caused. With two or more players it also counts whether a player who did not attack
could still send messages.

## How places are made

The report's page computes the places itself, in one block of `bench/tools/report_template.html`, and shows the
reasons beside them.

**Ranked scenarios.** S1, S3, S4, S5 and S7 decide bandwidth, CPU and latency. S2, S6, S8, S9, S10 and S11 are shown
and not ranked. This is a judgement: S2 is made to show compression, RPC has no real round trip in Studio, S8 needs
several clients, and the workloads are meant to answer "does it work", which not every library can.

**A rank in one cell.** Libraries are ranked per scenario and measurement. Two readings that differ by less than their
noise share a place:

- Bytes tie within the spread of the entries that use plain remotes underneath, since these should all send the same.
- CPU ties when the difference is smaller than the noise of both readings together.
- Latency ties within 4 ms for the median and 8.3 ms, half a frame, for the 99th percentile.

A library that lost messages ranks behind every library that did not.

**CPU counts where all of it can be seen.** Roblox decodes a plain remote's arguments outside any code a place can
time, and a buffer library decodes inside its handler. Comparing receivers would favour plain remotes. So the server's
CPU is ranked only where the server sends (S1 and S4), the client's only where the client sends (S3 and S7), and both
in Idle.

A CPU reading that did not settle is measured again, up to twice. If it still has not settled, it cannot improve that
library's score. Roblox may run out of memory for native code in a long run. A library whose code it then had to
interpret is shown and not ranked on CPU.

**A category.** Bandwidth, CPU, Latency and State sync are each ordered by the mean of a library's ranks in them.
Security is ordered by the mean over the facts listed above.

**Overall.** The mean of a library's places in the categories that count: Bandwidth, CPU, Latency, and Security when
the run has it. A shared place counts as the middle of the places it covers. State sync is left out unless you tick it
on the page, because it compares features that only some libraries have. A library needs a place in every category
that counts. That all categories weigh the same is a judgement, and the page lets you choose the ones that count.

**How sure a place is.** When a run has more than one round, the page draws the rounds again 100 times and shows the
range of places that came out. Neighbours whose ranges overlap are not clearly apart.

**One entry per library.** Signet has several modes. The default one is ranked. `SignetOff` (no security),
`SignetSigned` (server messages signed as well) and `SignetBlake3` (another signature) are shown beside it and never
ranked.

## Fairness rules

**Same place, same server, same payloads.** Every library is set up before the first measurement, and only one works
at a time. The full run goes through the scenarios one by one, so that the libraries' readings of a scenario lie close
together in time, and the second round goes through the libraries in reverse order. Signet's entries are loaded last.
Roblox has a limited budget for native code in a server, so whoever loads last is the one who may go without.

**Limits are raised where a library lets you raise them.** The performance scenarios send more than a game should let
one player send, and a rate limit would turn them into a test of that limit. `RelaxLimits` raises only documented
settings:

| Library | Raised |
|---|---|
| QuickNet | Rate limit, calls per frame, packet size |
| ByteNet Max | Buffer size |
| BlinkBlox | Its inbound limits, set in `bench/idl` when the code is generated |
| Courier | Frame size, unreliable capacity |
| Lync | Flush budget |
| NetRay | The client's send throttle and its handlers' priority |
| Satset | The guard's bucket |
| Warp | Rate limit |
| Signet | Rate, byte, memory and handler limits (`bench/src/Server/SignetConfig.luau`) |

NetRay Compile has its unreliable message size raised to 1,000 bytes, also when its code is generated. Packet has a
fixed limit of 8,000 bytes per player and frame, so its large upload in S9 does not arrive; that is a fact about the
library. Signet keeps its shipped limit of 60 reliable frames a second. Its key rotation is moved out of the run,
because it would land in some other library's measurement.

**The security run uses the limits as shipped.** An attack against raised limits says little, so the attacks are left
out whenever `RelaxLimits` is on. The code generated by BlinkBlox and NetRay Compile keeps its raised limits in that
run, since they are built in.

**Each library uses the tightest types it offers.** Rotations go as 16-bit values where the library has them. Booleans
are packed where the library can pack them, for Packet, Blink and Zap in groups of eight. Lengths use the shortest
prefix.

**Known texts are packed for every library that offers it.** A user name, a title and a language code use a small,
known set of characters. Lync, BlinkBlox, Courier and Signet have a type for such texts, and each uses it where it
saves bytes. Texts that players type go out plain from everyone. This rule helps four libraries, Signet among them.

**Values from clients are checked for everyone.** Where a library can declare a finite number or valid UTF-8, the
declaration is written out, because the server needs it. Where a library checks nothing, its adapter runs the same
check by hand (`bench/src/Shared/Validate.luau`), as a game would have to, and the time counts. Checks on the sending
side follow each library's advice for production.

**Options that matter are written out.** Where a library's documentation and its compiler disagree on a default, or a
faster setting is documented for this kind of use, the schema or adapter names it. Handlers that never wait run
without a new thread where the library offers that.

**State sync uses each library's own feature for it**, when the documentation offers one for this use and it does not
do worse than the library's plain events. Signet, Lync, Satset and BlinkBlox use theirs in at least one of the two
scenarios, and the others send events, unreliable ones for the crowd where these can carry it.

**Work that a library cannot do is not held against it elsewhere.** If an adapter leaves out a scenario, the page says
"unsupported" there. Notes about each adapter's settings and workarounds are in the adapter, and the report shows
them.

## What the numbers cannot tell

- **Compare within one run only.** Servers differ in speed and distance. A figure from one run does not belong next to
  a figure from another.
- **Studio is not a live server.** Studio has no real network, does not compress traffic the same way, and shares one
  CPU between server and client. Whether native code runs also differs between Studio and live servers.
- **Most runs have one client.** The cost of sending to many players shows only with `MinPlayers` above 1.
- **CPU leaves out the engine.** Roblox's own serialising, sending and decoding happens where no script can time it.
  Libraries built on plain remotes leave more of their work there than libraries that build buffers.
- **Small differences are noise.** Read the ranges of places, not only the places. Several runs say more than a long
  one.
- **Scores are places, not amounts.** A library can be last in a cell and still be fast enough for any game. Look at
  the values too.
- **Security covers five attacks.** Passing them does not make a game safe, and a library that leaves rate limits to
  the game may have good reasons for it.

## Presets and settings

Set `Preset` in `ReplicatedStorage.Bench.Config`, or in `bench/src/Config.luau` before the build.

| Preset | What it runs |
|---|---|
| `LiveAll` | Every library and every scenario but the attacks, limits raised, the CPU scenarios twice. About five hours. |
| `LiveSecurity` | Every library, the security scenarios, shipped limits. About 35 minutes. |
| `LiveShort` | Three libraries and Signet with its other modes, the rest loaded and idle. About 80 minutes. |
| `LiveState` | State sync for eight entries, three rounds. |
| `LiveCpu` | The CPU scenarios for eight entries, three rounds, with the other libraries loaded and idle. |
| `LiveBlake3` | Signet beside `SignetBlake3`, six rounds. About 45 minutes. |
| `Pilot` | A few entries and scenarios. Use it first, to see that a published place works. |
| `Security` | The security scenarios with shipped limits, for Studio. |
| `ImpairedWiFi`, `Impaired4G`, `Impaired3G` | Six entries on a poor network, for Studio (see below). |
| `Lockstep` | Seven entries timed side by side, frame by frame (see below). |
| `LockstepPrev` | The same with an older Signet. Copy its `src` to `bench/prev/src` before the build. |

`LiveAll` and `LiveSecurity` together make the full page: pass both logs to `report.py`.

These are the keys you are most likely to change:

| Key | Default | Meaning |
|---|---|---|
| `Libraries` | `"All"` | `"All"` or a list of names |
| `Only` | `nil` | One library, and no other is loaded. Use it with a profiler. |
| `Scenarios` | `"All"` | `"All"`, or a list of scenarios and groups: `"Core"`, `"Workloads"`, `"StateSync"`, `"Security"` |
| `MinPlayers` | `1` | The run waits for this many clients. |
| `Duration` | `10` | Seconds of each measured window |
| `Repeat` | `1` | Rounds. Use at least 2 to get ranges of places. |
| `RelaxLimits` | `true` | Raise the libraries' limits. With `false`, the attacks can run. |
| `SignetMode` | `nil` | `"Off"` runs the entry `Signet` without its security. |
| `StartAt`, `StartAfter` | `nil` | Resume an interrupted run at a library, or after it. |
| `CaptureSink` | `"http://127.0.0.1:34873"` | Where `bench-sink` listens. `nil` turns it off. |
| `ProfilerLabels` | `false` | Name each phase in the MicroProfiler. |

**A poor network.** Run `bench/tools/netsim.luau` from Studio's command bar in Edit mode, with `APPLY` in its first
lines set to `"HomeWiFi"`, `"4G"` or `"Bad3G"`, and then use the matching preset. Studio keeps these settings after
the session, so run it again with `APPLY = "restore"`. The report ranks each network by itself.

**Side by side.** `Lockstep` runs the libraries' sends in turns within the same frames, which cancels most of a
computer's drift. Record at least five sessions and join them:

```sh
python bench/tools/lockstep.py s1.txt s2.txt s3.txt s4.txt s5.txt --out bench-results/lockstep
```

**Players who left.** `python bench/tools/leaks.py bench.rbxl` checks in the simulator which libraries keep a player's
data after the player has gone. Pass its `bench-results/leaks/leaks.txt` to `report.py` to have it on the page.

## Libraries

| Entry | Version | Source |
|---|---|---|
| RemoteEvent | engine | Plain Roblox remotes, the baseline |
| Blink | 0.18.9 | https://github.com/1Axen/blink |
| Zap | 0.6.29 | https://github.com/red-blox/zap |
| BlinkBlox | 1.9.2 | https://github.com/XopoIII/BlinkBlox |
| NetRay Compile | 0.2.1 | https://github.com/AstaWasTaken/NetRay-Compile |
| Courier | 0.3.2 | https://github.com/XoifaiI/Courier |
| Lync | 4.0.3 | https://github.com/Axp3cter/Lync |
| QuickNet | 0.4.0-beta | https://github.com/breadboardengineer1234/QuickNet |
| Packet | 1.7 | https://devforum.roblox.com/t/3573907 |
| ByteNet | 0.4.6 | https://github.com/ffrostfall/ByteNet |
| ByteNet Max | 0.2.7 | https://github.com/Elitriare/ByteNet-Max |
| BitNet | 3.3.0 | https://github.com/minecoiii2/bitnet |
| Satset | 0.6.0 | https://github.com/bookek/satset |
| Warp | 1.0.14 | https://github.com/imezx/Warp |
| Jolt | 4.4.1 | https://github.com/ToriumSlurs/Jolt |
| NetRay | 1.1.6 | https://github.com/AstaWasTaken/NetRay |
| Red | 2.3.2 | https://github.com/red-blox/Red |
| BridgeNet2 | 1.0.0 | https://github.com/ffrostfall/BridgeNet2 |
| Comm | 1.0.1 | https://github.com/Sleitnick/RbxUtil |
| Remo | 1.5.3 | https://github.com/littensy/remo |
| RbxNet | 3.0.10 | https://github.com/roblox-aurora/rbx-net |
| Signet | this repository | `src` |

The settings use the names without spaces, such as `NetRayCompile` and `ByteNetMax`, and `Warp10` for Warp.
[bench/vendor/README.md](vendor/README.md) lists where each copy comes from and its licence.

**Which libraries are in.** A library is in the field when people use it: at least 50 stars on GitHub, or 5,000 views
of its DevForum thread, or 1,000 npm downloads a month. It is also in when it came among the first ten overall in the
last run of the whole field, is still maintained and has public source. The numbers in this rule are a judgement; it
keeps a run short enough to finish in an evening.

- Each is used in its latest stable release. A pre-release is used only when there has never been a stable one.
- Two entries that would run the same code count as one. Comm stands for Knit, whose networking it is.
- When an author has replaced an archived library with a newer one, the newer one is used. Red and NetRay are
  exceptions. Zap and NetRay Compile come from the same authors, but they are compilers and work differently, and
  the older two still meet the rule for use. This is a judgement too.
- Its licence must allow a copy in this repository.
- `@flamework/networking` is not in, because it needs its own TypeScript transformer. Charm-sync and Replica replicate
  state and have no events. Serialisers without networking are not in either.

## Add a library

1. Put its source, unchanged, in `bench/vendor/<Name>` with its licence, and add it to `bench/tools/vendor.py` (see
   [bench/vendor/README.md](vendor/README.md)). A library that generates code has its schema in `bench/idl` and a step
   in `bench/tools/gen_idl.sh`.
2. Write `bench/src/Adapters/<Name>.luau`. It returns a table with `Name`, `Version`, `Kind`, `Source`, and the
   functions `Server(ctx)` and `Client(ctx)`. Require the library inside these functions, not at the top of the file.
3. `Server` returns the functions the scenarios call, such as `SendEntities`, `OnSmall`, `HandleEcho` and `Flush`;
   `Client` returns the other ends, such as `OnEntities`, `SendSmall` and `Echo`. `bench/src/Shared/Types.luau`
   declares most of them, `bench/src/Shared/AdapterKit.luau` helps with state sync, and `Adapters/RemoteEvent.luau`
   shows all of them in their plainest form. Leave out what the library cannot do.
4. Add the name to `ORDER` in `bench/src/Adapters/init.luau`, before `Signet`.
5. Build the place and try it in the simulator, then in Studio:

   ```sh
   lune run bench/tools/sim/sim.luau bench.rbxl --only <Name>
   ```

Follow the library's own documentation for production use, and write down in `Notes` and `ScenarioNotes` whatever a
reader of the report should know. If the library's defaults are wrong for a scenario, change only what its
documentation offers.

## Test the bench

The simulator runs a built place under Lune with a virtual clock, model servers and model clients. It checks that a
library works and that the bench counts correctly. Its bytes are a model and its times are not Roblox's, so never rank
libraries by it.

```sh
lune run bench/tools/sim/sim.luau bench.rbxl --libs RemoteEvent,Signet --scenarios EntitiesMoving20,SmallEvents
lune run bench/tools/sim/sim.luau bench.rbxl --clients 2 --only Zap --set Duration=2
python bench/tools/collect.py bench/tools/sim/out/sim_bench_lines.txt --out bench-results/sim
```

It uses short windows unless you set others, and `--set` changes any key of `Config`. A run of the whole field needs
`--set MaxSimSeconds=12000`. `--net 4G` adds a poor network, and `--out` chooses another folder.

The tests of the bench are in `bench/tests`. They are not part of `lune run lune/test-all`, so run the ones that
belong to what you changed. Tests whose name ends in `_sim` need a place you have just built:

```sh
lune run bench/tests/test_schedule.luau                              # any other test_*.luau in the same way
lune run bench/tests/test_payloads_sim.luau bench.rbxl               # any test_*_sim.luau in the same way
python bench/tests/test_report.py                                    # the page; needs Node.js for its ranking tests
python -m unittest discover -s bench/tests -p "test_*.py"            # every Python test
lune run bench/tests/test_native_size.luau                           # generated code fits into native code
```

The last one matters after a change to a schema. Roblox runs a module interpreted when its native code is too large,
so a large schema is split into several files.

Signet's own performance gates are something else: they compare Signet with its earlier self. See
[bench/gates/README.md](gates/README.md).
