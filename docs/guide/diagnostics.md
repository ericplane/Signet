# Diagnostics

Signet never drops an event silently without counting it, and it ships the tools to find out why. This page shows
you how to find a missing event, read Signet's logs and stats, and chart handshake failures on a live server.

## "My event never arrives"

Ask Signet why, in a script or, while you play, in Studio's command bar:

```lua
local Net = require(game.ReplicatedStorage.Packages.Signet)
Net.Debug.Why("Combat.Hit")
```

It prints the last 32 drops of that definition by reason, with a suggested fix for each:

```
Signet: Combat.Hit: the last 14 drops
  Rate x14 (players 1234567), last 0.4 s ago: the server refused it: fired faster than its RateLimit (10/s, burst 20); raise RateLimit or fire less often
```

Every drop path, where it happens and its fix is on the generated
[My event never arrives](reference/my-event-never-arrives.md) flowchart.

Ask on the side that dropped it. What a client drops itself (its own rate limit, a send before the handshake, a
define it is not granted) is recorded on that client only: the server's `Why` then prints `no drops recorded`, so
for a client-to-server event run it in the client's command bar as well.

### One player on a live server

"`Buy` does nothing" is usually one player's problem, and `Why` works in a published game too. Give it the player, and
the server tells you everything it dropped for them since they joined, and what keeps the event from them right now:

```lua
Net.Debug.Why("Shop.Buy", player)
```

```
Signet: Shop.Buy: dropped for Alex (1234567) since they joined
  Guard x6, last 2.1 s ago: Cooldown: 0.3 s left
```

For a Guard, the line ends with the newest reason: the text of a
[ready-made guard](guards.md#which-guard-refused-and-why), or what your own Guard returned after its `false`. Without
one it says only that a Guard returned false. Signet keeps the texts of an event's last 32 drops.

It prints the text and returns it, so an admin command can show it to you. Without a command, type this into the
developer console of the live server (<kbd>F9</kbd>, then **Server**; Roblox lets only people who can edit the game do
that):

```
require(game.ReplicatedStorage.Packages.Signet).Debug.Why("Shop.Buy", game.Players.Alex)
```

A client's own drops stay on that client. To read them from the server, ask for them:

```lua
-- ReplicatedStorage/Shared/Net/Support.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Support", {
	Why = Net.CallClient(t.String(64), t.String(4000)),
})
```

```lua
-- client
support.Why.Handle(function(path)
	return string.sub(Net.Debug.Why(path), 1, 4000)
end)
```

```lua
-- server
local answer = support.Why.Try(player, "Shop.Buy")
print(if answer.Ok then answer.Value else answer.Error)
```

### Watch the traffic

To see events as they happen, start a trace in Studio:

```lua
local trace = Net.Debug.Trace("Combat.*")
-- prints every decoded event whose full name matches, in both directions, with values
trace:Disconnect()
```

`Trace` does nothing outside Studio: live servers never print values.

## Logs

Connect a sink with `Net.OnLog` to send Signet's log records wherever you want, such as your analytics:

```lua
local sink = Net.OnLog(function(record)
	if record.Level ~= "Info" then
		Analytics.Log(record.Code, record.Message, record.Event)
	end
end)
```

A sink may yield. It then goes on later in a thread of its own while Signet carries on: the receive or flush that
logged finishes, and later records reach the other sinks, without waiting for it. What must happen at once belongs
before the first yield.

A sink that throws is reported with a warning. When reporting an error itself fails, Signet warns with both errors
and goes on.

Signet's own output (a `warn` for each `Warn` and `Error` record, a `print` for `Info` in Studio) runs beside your
sinks. A sink connected with `{ Replace = true }` turns it off while it is connected, so the sink decides what
reaches the console and the error report:

```lua
local QUIET = { HANDSHAKE_TIMEOUT = true } -- reported through OnHandshakeFailed instead (below)
Net.OnLog(function(record)
	if record.Level ~= "Info" and not QUIET[record.Code] then
		warn(record.Message)
	end
end, { Replace = true })
```

A `LogRecord` is `{ Code, Level, Message, Event?, Player?, Realm?, At }`. Codes are a closed set of `UPPER_SNAKE`
names (`Net.LogCode`), so you can switch on them. Logs are throttled: one per second per player per kind, 20 per
second overall. Hostile traffic never logs per frame.

The codes are:

| Code | Means |
|---|---|
| `NO_BOOT` | the Boot scripts never ran (the package was mounted as a bare `src` folder); Signet started itself |
| `SANDBOXED_REMOTE` | Signet sits inside a Creator Store insert container; move it to `ReplicatedStorage.Packages` |
| `SECOND_COPY` | two copies of Signet are running; require one. The second has no network: from then on its sends, calls, listeners and values raise |
| `ACTOR_BRIDGE_MISSING` | an Actor sent events and no main VM took them (Signet must run there too): after 30 s they were dropped, or more were sent meanwhile than the outbox holds; each of the two is logged once ([Actors](actors.md)) |
| `ACTOR_BRIDGE_REFUSED` | the main VM refused sends from an Actor; the message says why (a define never required on the main VM, a stale copy of one, an unknown group, a malformed batch, a record that could not be sent) |
| `ACTOR_BRIDGE_HOOKS` | the main VM has outbound `Net.Use` hooks and took sends from an Actor: those hooks are not shown them; register the hooks in the Actor too ([Actors](actors.md)) |
| `HANDSHAKE_TIMEOUT` | a player did not complete the handshake in `HelloTimeout` or `ConfirmTimeout`; nobody is kicked by default. `Info` when the client sent no Hello yet (still loading), `Warn` when its Hellos were refused (the line names the reason) or the Welcome was never confirmed ([on a live server](#handshake-failures-on-a-live-server)) |
| `SCHEMA_MISMATCH` | client and server disagree on a define (realm-divergent definitions; `signet check` catches it in CI), or a module was reloaded in Studio on one side only |
| `DEFINE_NOT_REQUIRED_BY_CLIENT` | the server sends a define the client never required; its records are held, then dropped |
| `DEFINE_NOT_REGISTERED` | a define is not registered on the server: a client fired a member of a define that no server script required, or that the server has not granted to that player, and holds its records for up to 30 s (Studio), or a `Net.Server.MarkDecoy` mark or a `Net.Server.Grant` names a define still not registered 10 s later, so that decoy is not armed or that grant gives nothing |
| `DEFINE_BUDGET` | a define exceeds 150 solver units; split it or generate static types |
| `DEFINE_DEFAULT_MAX` | a client-reachable field relies on a default maximum |
| `SEND_INVALID` | an outgoing value failed its schema (live: dropped; Studio raises instead), or a server `Fire`, `FireList` or `FireExcept` got something other than a Player where one belongs (Studio, once per event and verb) |
| `RATE_DROPPED_LOCAL` | the client's mirror dropped events fired faster than their RateLimit |
| `BACKLOG` | a player's outbound queue passed `BacklogSoft` (once per session), or passed `BacklogHard` and its reliable events were dropped |
| `FANOUT_USE_FIREALL` | a group / list / filter fire reached everyone for 30 frames; use `FireAll` |
| `LISTENER_ERROR`, `HANDLER_ERROR` | a listener, call handler or guard threw, or a `t.Custom` Read, a `t.Custom` Validate or a `t.Wrap` FromWire yielded reading a client's frame, or an event was dropped without a strike because a `t.Wrap` FromWire raised or returned nil for a key, a `t.Refine` refused a value its sender could not foresee, or two keys of a map became one on arrival ([Types](types.md#rules-a-schema-cannot-state)) (at most once a second per event; what a codec did, at most once a second per runtime, within the runtime's log budget, its line naming the event and the player, with no `Script:line`); a listener's, handler's or guard's error's first line is your own `Script:line`, and the engine's stack block under it is empty |
| `TYPES_STALE` | a generated `*.types` module no longer matches its define; run `signet types --luau` |
| `OFF_MODE_PUBLISHED` | `Mode = "Off"` in a published game: at start, or when `Net.Configure` switches a started server to it before the first player handshakes |
| `ATTACK_SURFACE` | Studio: the attack-surface audit's findings, a second after the first player joins ([Security](security.md#audit-the-attack-surface)) |
| `LISTENERS_PILE_UP` | Studio: one line of your code connects again while the listeners it made before are still there, such as a GUI script that starts over after a respawn. The next event then runs all of them. One listener per object is fine ([Concepts](concepts.md#faces)) |
| `VIOLATION` | a folded violation report (one line per player and kind per second, 20 per second overall) |
| `CRYPTO_UNAVAILABLE` | the server's crypto self-test failed: Studio raises, a live server refuses every handshake that needs it (Reject `"Crypto"`) for its lifetime and never sends unsigned |
| `BLAKE3_UNAVAILABLE` | `Profile.Mac` is `"Hybrid"` or `"Blake3"`, but the server's EncodingService Blake3 is missing or failed its self-test: every signed frame takes Poly1305 for the server's lifetime |

The full list is `Net.LogCode`.

One line comes from the engine and not from Signet. A player who is still loading may show it in red:

```
Remote event invocation queue exhausted for ReplicatedStorage.Packages.Signet.Remotes.B; did you forget to implement OnClientEvent?
```

The server broadcasts while that client has not started Signet yet, and the engine keeps only so many remote calls for
it. Nothing is lost: a client ignores broadcasts from before its handshake. When it is ready, it gets the reliable
events fired in the meantime ([Delivery](delivery.md#events-fired-before-the-handshake)) and the current `Net.Value`s.

## Stats

`Net.Stats()` returns counters for the whole runtime, and `Net.Server.StatsFor(player)` returns one player's:

```lua
local stats = Net.Stats()
print(stats.Definitions["Combat.Hit"].Dropped.Rate, stats.Frames.FlushP95, stats.Lanes.R.BytesOut)
local player = Net.Server.StatsFor(somePlayer)
print(player.Queues.Startup, player.Score, player.Strikes.Mac, player.BytesOutPerSecond)
```

- `Definitions["Define.Member"]`: `Sent`, `Received`, `BytesOut`, `BytesIn`, `Dropped` (one counter per drop
  class: `Rate`, `Invalid`, `Guard`, `Shed`, `Late`, `InstanceMissing`, `NotGranted`, ...), `DroppedByReason` (the
  same drops by their exact reason, as `Net.Debug.Why` names them), `Rpc` (`Ok`, `Err`, `Timeout`, ...). `Sent` and
  `BytesOut` count records accepted for sending: a send refused at once (rate, invalid value, a define the player is
  not granted) is only in `Dropped`, while a record dropped later on its way out (`HoldExpired`, `Shed`) stays in
  `Sent` and is also counted in `Dropped`. An answer to a `Net.Call` adds the size of its value to `BytesOut` and
  `BytesIn`, and nothing to `Sent` and `Received`. `Sent` counts calls, not copies: a `FireAll`, `FireList` or
  `FireFilter` adds one whatever the number of players it reached, also none (with `Chunk = true`, one for each
  chunk). A send that reaches players without the grant counts once in `Dropped.NotGranted`; `FireAll` leaves such
  players out and counts nothing.
- `Frames`: flush and decode time percentiles, GC per frame, each over its last 1,024 samples (kept as 32-bit
  floats, so a figure carries about 7 significant digits). The flush and GC figures sample one busy flush in 4 to 8,
  the decode figures one received frame in 16.
- `Security`: frames in, gate drops per lane, replays, MAC failures per lane, frames sealed with the decoy key
  (`DecoyKeys`, see [Security](security.md#keys-on-the-client)), records of decoy members (`Decoys`, see
  [Security](security.md#decoy-members); a decoy record is counted only here, never in its definition's `Received`
  or `Dropped`), decode failures per class, quarantines, handshake counters (`CryptoSelfTestFailed` also counts
  clients a `"Hybrid"` or `"Blake3"` server refused for lacking Blake3; `HelloTimeouts` counts players with no
  accepted Hello `HelloTimeout` seconds after joining, `HelloLate` those of them that became ready afterwards, and
  `ConfirmTimeouts` players who did not confirm the Welcome in `ConfirmTimeout`), sheds.
- `Lanes`: frames and bytes per remote.
- `Phase` (on a client; nil on the server): what its [`ClientFlush`](delivery.md#when-the-client-sends-clientflush)
  decided, counted from the server's go-ahead after the handshake and again after each re-key's (nothing counts in
  between). Each such Heartbeat counts once, by its decision: `Idle` (nothing to send), `Wait` (kept for a later
  Heartbeat), `Flush` (flushed for a server frame, timed to reach it), `Late` (flushed what had waited for a server
  frame the Heartbeat came too late to reach, after a long frame), `Probe` (one more frame for a server frame that had
  its flush, later, to find how late a frame may leave), `Second` (one more frame for a server frame that had its
  flush, with what was fired since), or left to the timer: `Sparse` (the stream is not steady), `Stale` (no usable
  estimate: no answer yet or none for 2.5 s, or a client under about 66 frames a second) or `Slow` (such a client for
  64 Heartbeats in a row, `Limits.FlushHz` other than 60, or a session not yet ready). A frame that a client sent
  between two Heartbeats, because it had been quiet, counts as `Sparse` in place of an `Idle`. A decision to send can
  end with no frame sent, or several. `Asks` counts the frames that asked the server when they arrived, `Answers` the answers
  that gave a timing sample, and `Misses` the frames those answers show reaching the server a server frame late.
  `AimMs` is the estimate's lead (how long before the server's receive step a flush aims to leave) and `LoMs` the lead
  at or under which a frame misses that step by the estimate; both are nil until the first sample since the last
  re-key.
- `Kernel`: the MAC suite of this runtime's signed frames: `"Blake3"` (`Profile.Mac = "Hybrid"` with EncodingService
  Blake3: broadcasts and large frames carry a Blake3 tag, the rest Poly1305), `"Blake3All"` (`Mac = "Blake3"` with
  EncodingService Blake3: every frame carries a Blake3 tag), `"Poly1305"` (every frame: `Mac =
  "Poly1305"`, or the server's Blake3 is unavailable, see `BLAKE3_UNAVAILABLE`) or `"None"` (`Mode = "Off"`). A server
  reads `"Poly1305"` until it starts (it probes Blake3 at start), a client `"None"` until its handshake completes. It
  names the suite: under `Profile.ServerToClient = "Unsigned"` (the default) only client-to-server frames carry a
  tag.
- `Net.Server.StatsFor(player)`: bandwidth, score and strikes, queue depths, memory, RPC in flight, and where the
  handshake stands: `Session` (`"Joining"`, `"Confirming"`, `"Ready"`, `"Quarantined"` or `"None"`), `Hellos` (sent
  by the client so far) and `LastRefusal` (why the last refused one was refused, as in the table below).
  `BytesInPerSecond` and `BytesOutPerSecond` cover the last window of at least one second, so several readers
  in the same frame see the same numbers. `Strikes` counts scored violations by kind: a Guard refusal under
  the default `GuardStrike = "None"` is an `Info` report, counted in the definition's `Dropped.Guard`, not here.

### MicroProfiler labels

MicroProfiler labels, in Studio only: `Signet:recv` around every receive, `Signet:flush` around every flush (each
Heartbeat's, save a server's with nothing to do, and a server's `Net.Flush` that its flush thread runs; a `Net.Flush`
called from code that flush runs, such as a log sink, flushes inline under whatever label is open then, which may be
none; one called while a send is encoding waits for the next Heartbeat, and a client's for its next flush; what a
listener sends back to its player leaves inside that message's `Signet:recv`), and with `Debug.ProfileDetail = true`
also `Signet:seal`, `Signet:decode`, `Signet:open` and one label per definition around each listener call
(`Signet:on:Combat.Hit`; a request handler, a `:Wait()`, an `Iter` and a Value's observers have none). A listener's
label covers it up to its return, its error or its first yield: whatever a yielding listener does after it resumes is
outside its label. A flush that errors closes its label too. In Studio the labels also cost a little memory, up to
about 4.5 KB per client runtime and 3.2 KB per server. A live game makes no label call; read its flush time from
`Frames.FlushP50` / `FlushP95` / `FlushP99` in `Net.Stats()`.

## Handshake failures on a live server

A player who joins but does not become ready shows up three ways: `Net.Server.OnHandshakeFailed(player, reason,
detail)`, a `HANDSHAKE_TIMEOUT` line, and the handshake counters of `Net.Stats().Security`.

Nobody is kicked unless `Server.KickOnTimeout` is set, and the client keeps retrying about every 10 s. For
`"HelloTimeout"` the `detail` (and `StatsFor(player).LastRefusal`) says why:

| `detail` | What happened | What to do |
|---|---|---|
| `"NoHello"` | The client sent nothing in `HelloTimeout`: client scripts start only once the place has replicated, so it is nearly always still loading (`Info`). `HelloLate` counts those who became ready later. | Nothing, unless `HelloTimeouts` minus `HelloLate` keeps growing: then check that your client scripts require Signet early. |
| `"Version"` | The client runs another Signet protocol: two different copies of Signet in the place, or a foreign client. | Require one copy of Signet. |
| `"Crypto, Blake3"` | The client has no working Blake3 and `Profile.Mac` is `"Hybrid"` or `"Blake3"`. | `Profile.Mac = "Poly1305"` serves such clients. |
| `"Crypto, SelfTest"` | The client's crypto self-test failed. | Please report it, with the device. |
| `"Crypto, Server"` | This server's crypto self-test failed (`CRYPTO_UNAVAILABLE`): it refuses every handshake that needs it. | Please report it. |
| `"Crypto, Confirm"` | The client's first sealed frame never opened, and its retries are spent. | Please report it. |
| `"Cooldown"` | The client sent new keys sooner than `NewKeyCooldown` allows. | Nothing: a later retry passes. |
| `"Shed"` | The server's handshake queue was full (a join storm). | Nothing: the client retries. |
| `"Closing"` | The server is shutting down. | Nothing. |
| `"Malformed"`, `"BadKey"`, `"Budget"` | A Hello that is not a valid one, a forged key, or more re-keys than allowed: each is also a violation. | Nothing: an exploit or a broken client. |
| `"Exchange"` | The key exchange failed inside Signet (`FLUSH_ERROR`); the client retries. | Please report it. |

`"ConfirmTimeout"` (counted in `ConfirmTimeouts`) means the server's Welcome went out and the client's confirmation
never came back: rare, a client that stopped or a connection that dropped. To chart them, send them to your
analytics:

```lua
local AnalyticsService = game:GetService("AnalyticsService")

Net.Server.OnHandshakeFailed(function(player, reason, detail)
	AnalyticsService:LogCustomEvent(player, "SignetHandshakeFailed", 1, {
		[Enum.AnalyticsCustomFieldKeys.CustomField01.Name] = reason,
		[Enum.AnalyticsCustomFieldKeys.CustomField02.Name] = detail or "",
	})
end)
```

## Violations

`Net.Server.OnViolation(function(player, violation) ... end)` reports hostile or suspicious input, folded to one
call per second per player and kind. See [Security](security.md#violations-and-policy) for kinds and severities.
The handler may yield; it then goes on in its own thread, and the rest of the frame that struck is handled without
waiting for it.
