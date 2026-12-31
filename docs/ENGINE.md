# What Signet takes from the engine

The specs run on Lune, in a simulated Roblox (`lune/host`, `testkit/MockNet.luau`). This page lists what `src/`
believes about the real one, how sure that is, and whether the simulator does the same.

- **Known from**: *docs* is the engine reference or a guide on create.roblox.com, *staff* a DevForum post by Roblox
  staff, *live* something seen in a benchmark run on a published server, *Studio* an answer of the check place below
  (31 December 2026). A published server agreed that day with every line it was asked: P1 and P2 need a second player,
  and K1 to K4 run in Studio only.
- **Check** names the line that asks a running engine. `lune run lune/studio-place` builds the place that prints those
  lines ([STUDIO-TESTING.md](STUDIO-TESTING.md), section 1). A "-" means that nothing asks.
- **The simulator** says "kinder" where it lets something pass that the engine would not.

## Remotes

| Belief | Used by | Known from | If it were false | Check | The simulator |
|---|---|---|---|---|---|
| Reliable events keep their order, across remotes too | the lanes H, R, B; new keys | docs | frames are refused, the session starts again | R1 U1 | same |
| A buffer is copied at the fire | `Transport.Spares`: a large frame is sealed into the last one's buffer | Studio | corrupt frames | R2 U2 | same |
| An Instance the other side lacks is nil and **still counts** in `select("#", ...)` | `Codec/Refs`, the count of a frame's Instances | nil: docs; the count: Studio | an honest client gets a High strike | R3 R13 U3 U4 | **kinder**: it arrives, unless a spec removes it |
| 64 KB and 255 Instances fit one event | the frame sizes | live (sizes), Studio (Instances) | large frames are lost | R4 U5 | same |
| An unreliable event may take 1,000 B: 4 B, its buffer and 6 B for each Instance | `Const.WIRE.MaxDatagram`, `RefReserve` | docs (the limit), Studio (what counts) | datagrams are lost, or could be larger | R5 R6 U4 (random bytes: the engine compresses) | same |
| An `InstanceHandle` arrives as one, `Get` answers at once | `t.Handle` | down: docs; up: Studio | the field is nil | R7 U6 | same |
| A handler that waits does not hold up the next event | `Sched/Dispatch` | docs | events wait for each other | R8 | same |
| Reliable events wait for the first listener (256), unreliable ones do not | an early Hello or Welcome | docs (that they wait) | a lost Welcome costs a retry of the Hello | R9 R10 R11 | same in MockNet, no queue in the host's Loopback |
| About 500 events a second from a client. Excess reliable events are delayed, none is lost | the client's flush rate | docs; Studio delays none | later frames, or a gap that ends the session | R12 | MockNet throttles reliable traffic and drops excess unreliable traffic |
| A send to a player who is leaving does not raise, and nothing of theirs comes later | `Session/Lifecycle` | Studio | handled: the send is retried or given up, late frames meet a tombstone | P1 P2 (two players) | stricter: raises |

## Frames, threads and scripts

| Belief | Used by | Known from | If it were false | Check | The simulator |
|---|---|---|---|---|---|
| `task.defer` from Heartbeat runs in that frame, after the other handlers | the flush | docs | everything leaves a frame later | F1 | same |
| The newest listener of a signal runs first | nothing: a game's `PlayerAdded` may run before Signet's or after it | Studio | nothing changes | an "also" line | same for `PlayerAdded` and `PlayerRemoving`; frames call the oldest first |
| A deferred thread may defer again, at least 10 deep | Signet itself goes 2 deep | docs (10), staff (80) | a wake is lost until the next Heartbeat | F2 | same (10) |
| `task.wait` wakes a thread `coroutine.resume` started | handlers, calls | docs | handlers that wait never return | F3 | same |
| Remote events arrive between one Heartbeat and the next PreSimulation | `Sched/Phase` | docs | latency, up to a frame | F4 | same |
| A destroyed script's delays, deferred threads and connections are gone | `ActorOutbox`, `Flush.Alive`, `Host.Replaced` | docs, staff | the repairs are not needed | A1 A2 | **kinder**: they live on (`test/Helpers/ScriptOwners` plays it) |
| A coroutine belongs to the script that made it, whoever resumes it | the pooled threads of `Core/Signal` | staff | the same | A4, an "also" line | **kinder**: no owners |
| A script that runs for ten seconds without a pause is stopped, and with it what else is due in that frame | `Core/Kept`, `Gate.Cut`, `Client.Cut`, `Flush.Start` | Studio | nothing to repair | K1 K2 K3 K4 | **kinder**: nothing is stopped (`Integration/StoppedHandler.spec` plays it) |
| An edit session has `IsRunning() == false` | `Core/Env` | docs | Signet starts in edit mode | H6 (the other half) | same |

## Clocks, attributes, Players

| Belief | Used by | Known from | If it were false | Check | The simulator |
|---|---|---|---|---|---|
| A client's `GetServerTimeNow` agrees with the server's | `Net.Now`, call deadlines, the guards, the stamp of a frame | docs | wrong ages; calls end early or late | C1 | same; +-20 ms off changes no promise |
| It never goes back | the same | docs | a negative age, which is clamped | C2 | same |
| It may raise once a client has disconnected | `Flush` | staff | handled | - | never raises |
| `os.clock` is one clock for every VM of a process, and another on every machine | the owner stamp of an Actor | docs | an Actor's frames look old | T2 | same; machines 1,000 s apart change nothing |
| `GetNetworkPing` is in seconds, on both sides | `Net.Ping` | docs | a wrong number for the game | C3 | same |
| A string attribute of 64 characters reaches clients | the server's key | docs; 50 under Server Authority | no session | C4 | no limit |
| An attribute a client sets stays with it | the server's key | docs | a client could change it | C5 | one tree for both sides |
| `LocalPlayer` and the server's attributes are there when a client script starts | `Boot.client` | docs | handled: the client waits | C6 | same |

## Actors

| Belief | Used by | Known from | If it were false | Check | The simulator |
|---|---|---|---|---|---|
| `task.synchronize` raises outside an Actor only | `Env.InActor` | Studio | an Actor starts a second Signet | T1 | same |
| A BindableEvent copies buffers and tables between VMs | the Actor bridge | docs (tables) | corrupt sends | T3 | copies |
| In a parallel phase `require` is refused and `task.defer` is allowed | `ActorOutbox`, `Core/Lazy` | docs | nothing is lost | T4 T5 | same with `SetParallel` |
| An Actor's last Fire before its end arrives | `ActorOutbox` | Studio | its last sends are lost | T6 | same |

## Services

| Belief | Used by | Known from | If it were false | Check | The simulator |
|---|---|---|---|---|---|
| `EncodingService` has Blake3, and it is Blake3 | hashing, on the server and the clients | docs, live | Signet tests it first and else uses its own, slower | H1 | its own |
| `buffer.writevectorf32x3` writes three f32 | the vector codecs | live | wrong vectors | H2 | absent: the slower way |
| A buffer stores an f32 below 2^-126 as 0 | nothing: the crypto self-test only notes it (`Select.Flags`) | Studio | nothing changes | - | **kinder**: it keeps the value |
| `Workspace.AuthorityMode` and `IsResimulating` can be read | Server Authority | docs | read under `pcall` | H3 C7 | set by the spec |
| `SecurityCapabilities.fromCurrent` tells what a script may do | the message about a sandboxed remote | docs | read under `pcall` | H4 | always yes |
| `debug.info(f, "s")` is the script's full name, `getfenv(f).script` the script | who may define what; a replaced listener | live, Studio | worse error texts; a replaced listener is reported twice | H5 | same |
| A weak table may forget a living Instance | caches only | users | the cache fills again | - | never forgets |

The place prints more lines than these. S1 to S9 send real traffic: readiness, order, `Latest`, 150 KB, a missing
Instance, calls, strikes and warnings. T5 asks whether an Actor's send returns without raising; its listener starts
later, so it does not show that the event arrives. A line that starts with "also" tells what the engine did where Signet
works either way.
