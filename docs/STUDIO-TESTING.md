# Testing Signet in Roblox Studio

`lune run lune/test-all` runs Signet's tests without Roblox. A few things only a real engine can answer. This page
describes the two places for that, and how to look at the benchmark place with Studio's profilers.

Run the commands from the root of the repository. `rokit install` installs Rojo, Lune and Wally in the right versions,
and `wally install` fetches Jest into `DevPackages/`.

## 1. The check place

```sh
lune run lune/studio-place                 # writes .cache/builds/SignetCheck.rbxl
```

Open the file in Studio and press **Play (F5)**. There is nothing to type.

The place works through three steps, and the client's window shows how far it is:

1. It asks the engine about everything that Signet takes for granted, such as size limits and the order of events. This
   takes about a minute, and [ENGINE.md](ENGINE.md) explains each line.
2. It lets a script hang, twice, to see that Signet goes on afterwards. Each time Studio stands still for ten seconds
   and then prints "Script timeout: exhausted allowed execution time", which belongs to the test.
3. It runs the whole test suite, one file after another, which takes about five minutes.

When it says DONE, click into the box and press Ctrl+C to copy the result. The Output window has the same text.

- With two players in a local server the test suite does not run. On a published server only the first step runs.
- To run some of the tests, set the attribute `Only` on `ServerScriptService.SignetCheck` to parts of their paths,
  separated by commas, for example `Codec/,Wire/`.
- If no test matches, the box says that the tests did not run.
- Tests that need the Lune host are skipped here.

After a change to the place's scripts in `scripts/studio`, check them under Lune first:

```sh
lune run lune/check-studio-place -- --probe      # the questions to the engine and a few tests, half a minute
lune run lune/check-studio-place -- --two        # the same with two players
lune run lune/check-studio-place -- Codec/       # tests by a part of their path; without it all, for several minutes
```

## 2. The test place

Use this place when you want to run a part of the suite again and again, or to test with real clients.

```sh
rojo build test.project.json -o SignetTest.rbxl
```

Tests are started from the **server's** command bar (View > Command Bar), because Jest has to read the source of
scripts.

### Without a client

1. Open the place and press **Run (F8)**.
2. Wait for `[Signet tests] Found N spec modules` in the Output. A warning that the tests have not started follows; it
   is a reminder of the next step.
3. Enter this in the command bar:

   ```lua
   require(game:GetService("ReplicatedStorage").SignetDev.Test.RunTests)()
   ```

4. Studio does not respond while the tests run. At the end, the Output shows `[Signet tests] PASS` with the counts, or
   an error with the failures above it. Some tests are marked for Lune only and are counted as skipped.

Studio stops code that runs longer than *Script Timeout Length* in its settings, ten seconds unless you changed it.
Raise it for the whole suite, or run a part.

To run a part, pass a filter: `RunTests({ testNamePattern = "Fanout" })` or `RunTests({ testPathPattern = "Codec" })`.

Always start the game first. In Edit mode the script refuses to run.

### With real clients

1. In the **Test** tab, choose **Local Server** and 2 players, and press **Start**.
2. Wait until each client's window prints `[Signet tests] client agent ready`.
3. Enter the same line in the command bar of the **server's** window. When clients are connected, their tests run
   after the server's.
4. The Output shows one line for the server and one for each client, then `[Signet tests] PASS`.

`RunTests({ ClientFilter = "...", ClientTimeout = 120 })` selects client tests by a part of their path and sets how
many seconds each client may take. `Clients = false` leaves them out.

With **Play (F5)** there is one client. Switch the command bar to the server before you enter the line.

## 3. The benchmark place

[bench/README.md](../bench/README.md) explains how to build and run it, and how to get a report. Two profilers show
what its numbers cannot.

### Packet Profiler

This plugin from the Creator Store lists what each remote sends.

1. Set `Only = "<Library>"` in `ReplicatedStorage.Bench.Config`, so that no other library creates remotes.
2. Press Play and open the plugin in the client's window. It shows what this client receives.
3. Rows are named `[<Library>] <Remote>`. The rows of `BenchControl` belong to the benchmark, which sends nothing
   while it measures. The quiet seconds between two scenarios show where one ends and the next begins.

Its sizes are estimates. The benchmark's own figures come from Roblox's network statistics.

### MicroProfiler

1. Set `Only = "<Library>"` and `ProfilerLabels = true` in the same table. The labels cost time, so do not use the
   numbers of such a run.
2. Press Ctrl+F6 during a run, then Ctrl+P to pause it.
3. Labels read `Bench/<Library>/<Scenario>/<Phase>`, with `/Send` around each send and `/Recv` around the handler. A
   library's work at the end of a frame lies in the engine's Heartbeat step.
4. On a published server, open the developer console with F9 and choose MicroProfiler, then Server, to record a few
   frames.

## Report a problem

Please include Studio's version (`print(version())` in the command bar), your operating system, how you ran it (Run,
Play, a local server with how many clients, or a published server), and the text from the Output or the box.
