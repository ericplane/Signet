# Delivery

You can leave this page for later: an event is `Reliable` unless you say otherwise, and that is right for most of a
game. Come here for things that move, for effects, and when you send a lot.

Not every event needs the same promise. A purchase must arrive exactly once and in order; a position only needs
the newest value. The `Delivery` option picks the lane and the semantics of each event. It is part of the define
hash, so both realms always agree on it.

## Choose a delivery mode

| | `"Reliable"` (default) | `"Unordered"` | `"Unreliable"` | `"Latest"` |
|---|---|---|---|---|
| Delivered | exactly once while connected | exactly once while connected | at most once | at most once, and only if **newer** than the last value applied |
| Order | in fire order across all reliable events (see [ordering](concepts.md#ordering-and-guarantees)) | none | none | never goes backwards within one lane and key |
| A lost packet | holds it, and every reliable event after it, until the resend | holds it only when its own datagram is lost too | loses it | loses it; the next value replaces it |
| Coalescing | none | none | none | the last `Fire` per frame per target wins |
| Before the handshake | queued | queued | dropped and counted | dropped and counted |
| Size | fragmented above one frame | must fit one datagram | must fit one datagram (checked at `Net.Define`) | must fit one datagram |
| Use for | game events, purchases, chat | hits, ability casts, inputs that must arrive and must not wait | one-shot effects, sounds | positions, aim, snapshots, any "current state" |

Set it in the event's options:

```lua
return Net.Define("Combat", {
	Aim = Net.ToServer(t.Vector3(t.Float(-1, 1, 1 / 1024)), { Delivery = "Latest" }), -- 6 B, newest wins
	Spark = Net.ToClient(t.Vector3(t.F16), { Delivery = "Unreliable" }),
})
```

`Latest` costs nothing extra on the wire: the receiver compares the sequence number every datagram already carries
for replay protection. Each `Fire` is still encoded at the call (so errors land on your line) into the event's
slot, and only the last one in a frame is sent.

## Unordered: exactly once, without the wait

Roblox delivers reliable events as one ordered stream. When a packet is lost, the event in it and every reliable
event behind it wait for the resend, often a few hundred milliseconds. An `Unordered` event does not join that
wait. Use it for hits, ability casts and inputs that must arrive and must not wait:

```lua
Hit = Net.ToServer({ target = t.Instance.BasePart, at = t.Vector3() }, { Delivery = "Unordered" }),
```

Signet sends it twice in the same flush, once on the reliable channel and once as a datagram, each with the same
4 B number. The receiver hands your listener whichever copy arrives first and drops the other. So it is still
delivered exactly once, but in no order: it can arrive before a `Reliable` event fired earlier, or before another
`Unordered` one.

It is late only when its datagram is lost as well. Then the reliable copy delivers it, as late as a `Reliable` event
would have been. The same goes for a burst: while the reliable channel waits for a resend, the first 128 records of
an event are taken from their datagrams, and the ones after them wait for the channel.

A `Guard` and an inbound `Net.Use` hook see each event once, on the copy that arrives first. What they refuse is
refused: the second copy is not offered to them again.

In a simulation of 60 events a second on a connection 50 ms away that loses 1 % of its packets and resends a lost
reliable one after 300 ms, 13 % of `Reliable` events took more than 150 ms and 0.2 % of `Unordered` ones did (at 3 %
loss: 39 % and 1.2 %). Those are the test network's figures (`Conditions.Resend`, [Testing](testing.md)), not a
live measurement.

### What it costs

- About twice the bytes for that event: the record plus 4 B on the reliable channel, and again in a datagram.
- The record must fit one datagram, as an `Unreliable` one must.
- `Priority = "High"` is refused, as on a `Reliable` event.
- `FireAll` and the other fan-out calls send each player its own copies; an `Unordered` event never takes the
  broadcast lane.

When there is no room for the datagram (a player over the bandwidth budget, a client past its datagram rate), only
the reliable copy travels, and nothing is counted as dropped. Before the handshake and before a listener connects,
it queues like a `Reliable` event.

## LatestKey: newest per entity

A `Latest` event keeps one newest value. When you send many entities on one event, you want one newest value per
entity instead. With a struct payload, `LatestKey` names a scalar field that splits the stream per key:

```lua
return Net.Define("Units", {
	Unit = Net.ToClient({ id = t.U16, position = t.Vector3(t.F24) }, { Delivery = "Latest", LatestKey = "id" }),
})
```

Each `id` keeps its own newest value (up to 1,024 keys per event, least recently used first out; with `Fire`, that many
for each player). A key that nobody has used for one to two minutes is forgotten and its memory comes back, so ids can
be ever new ones. A server goes through its keys a few at a time, about 2,000 a second at 60 frames a second: with tens of
thousands of keys the last ones go that much later (40,000 keys: 20 seconds). A key that `Refresh` (below) still sends
again stays until it is quiet. An id may be used again at any time: the newest value still wins.

Choose ids that keep their exact value through the codec, such as a `t.U32` in range. The sender groups by the id
it was given and the listener by the id it decoded: with `t.F32`, 16,777,216 and 16,777,217 both arrive as
16,777,216, and in one datagram the first update can hide the second.

A server that sends many keys every tick can hand them over as one list. `FireAllEach` is a `FireAll` for each
value, in order, in one call:

```lua
net.Unit.FireAllEach(states) -- { { id = 1, position = ... }, { id = 2, position = ... }, ... }
```

It works on any server-to-client event with a single payload that carries no `t.Ticket` (a ticket goes to its one
player, with `Fire`). It is also the cheap way: from 8 values on, a list of structs that hold only numbers, Bools,
enums and vectors is written in one go. In the simulator, a snapshot of 150 such entities costs the server about a
quarter of 150 `FireAll` calls, on a keyed Latest event (without `Refresh`) as on an `Unreliable` one.

Number your entities 1, 2, 3 and so on, and keep the list in that order. A keyed Latest list whose ids are whole numbers
(`t.U8` to `t.U32`, `t.Int`) that rise in small steps goes out without them: the client counts them, and a `t.U16` id
costs no bytes. Ids that are far apart, or in any other order, are sent with each value as before.

One array on an `Unreliable` event with `Chunk = true` (below) sends the same crowd for about the same work. It has no
keys: a lost datagram costs its share of the entities for that send, and what the budget has no room for is dropped,
where a key would send its newest value in a later frame.

## Refresh: resend idle keys

A lost datagram leaves the client on an old value until that key is sent again. On a server-sent Latest event,
`Refresh = seconds` (0.1 to 3600) bounds that:

- A key that has not gone out for that long is sent again with its last value, at most 3 times after its last
  `Fire`. A key you stop firing, such as a despawned entity's, then goes quiet.
- A refire that is byte for byte the value last sent within that time is not sent at all.

Firing every entity every frame then costs little for the ones that stand still:

```lua
Prop = Net.ToClient({ id = t.U16, cframe = t.CFrame() }, { Delivery = "Latest", LatestKey = "id", Refresh = 1 }),
```

The client is unchanged: `Refresh` only schedules the server's sends. A refresh is a send like any other, so the
listener runs again with the same value (up to four times for one `Fire`), and a player who became ready after the
`Fire` gets the refreshes that follow.

## Datagram size

Unreliable and Latest records must fit one datagram. `Net.Define` checks the worst case (8-byte frame tags and a
2-byte wire id, `Hot` or not) and throws with the fix. For example:

```text
Signet: Combat.Snapshot can encode to 1,345 B; a latest event must fit one datagram (945 B for this record on
the broadcast lane). Lower t.Array(..., 64) to <= 44, or use Delivery = "Reliable".
```

For an `Unreliable` (not Latest) event of the server whose payload is a top-level array, `Chunk = true` splits the
array across datagrams instead. The listener runs once per piece that arrives, and a piece that finds no datagram room
in its frame is dropped (`DgramShed`), like any Unreliable record. A client sends one datagram a frame, so
`Net.Define` refuses `Chunk` on an event that a client can send: make a long array of its own Reliable.

A client's datagram carries at most 64 Instances. Latest records past that go with the next frame, and Unreliable ones
are dropped (`DgramShed`).

## Priority

`Priority` decides what goes first when a frame is full:

| `Priority` | For | Rule |
|---|---|---|
| `"High"` | Unreliable / Latest only | packed first into each frame's datagrams; over budget its wait counts 4 times |
| `"Normal"` (default) | everything | |
| `"Low"` | anything | may be shed when it waits longer than 1 s under load; never reordered |
| `"Bulk"` | server-sent Reliable only | ordered only among bulk records; has its own 4 MB queue per player |

`High` on a Reliable event is a definition error: it would reorder the reliable FIFO.

## FireAll and the broadcast lane

`FireAll` with the default `Broadcast = "Auto"` sends small records (definition max 256 B or less) as unicast
copies, so they keep exact order with `Fire`. Larger records, and every Unreliable / Latest / Bulk record, are
sealed **once** for the current group-key epoch and sent with one `FireAllClients`.

- `Broadcast = "Always"` forces the broadcast lane.
- `Broadcast = "Never"` forces unicast copies.
- A define with `Audience = "Granted"` never takes the broadcast lane, whatever its options. The lane reaches every
  client, so `FireAll` sends one copy per granted player.

The copies cost the server time that grows with the player count. In the simulator (Lune on a busy PC, without native
code; not a live server), sending one small `FireAll` a frame to 100 players takes about 0.5 ms of each frame as copies
and 0.14 ms on the broadcast lane; twenty a frame take 3 ms against 0.2 ms.

> [!TIP]
> **Broadcast what need not stay in order**
> An event that need not stay in order with your `Fire` calls (a kill feed, a sound cue, a chat line) is worth
> `Broadcast = "Always"` on a big server. Studio says so too (`FIREALL_UNICAST_RATE`) when a `FireAll` sends copies
> more than 20 times a second.

For a 100-player snapshot at 20 Hz, `FireAll` seals once per send. A group holding everyone, or a `FireList`
of every player, would seal once per player; Studio warns (`FANOUT_USE_FIREALL`) when a group, list or filter
fire reaches every ready player for 30 frames in a row.

## The bandwidth budget

Each player has a server-to-client budget of 32 KB/s (burst 64 KB). The client's receive graph turns red near
50 KB/s and physics replication throttles above about 40 KB/s, so 32 KB/s leaves the engine room. Every lane
counts.

Frames to one player may also spend a reserve of a quarter of the budget (at least 4 KB/s), which keeps them moving
while broadcasts hold the budget in debt. So a player gets at most about 40 KB/s by default. Datagrams to a player
leave only within what the frame's reliable records leave of that, and broadcast datagrams within the median
player's budget.

When there is no room:

- A Latest key keeps its newest value and goes in a later frame. Over budget, keys take turns by how long they have
  waited (a High key's wait counts 4 times, a Low key's a quarter), so no key goes stale for long.
- A plain Unreliable record is dropped (`DgramShed`).
- When a player's queue grows past `BacklogSoft` (256 KB), `Net.Server.OnBacklog(player, bytes)` fires and calls
  answer `Busy`.
- Past `BacklogHard` (1 MB), the reliable queue is dropped and `Net.Server.OnResyncNeeded(player)` asks your game to
  resend state.

`Net.Server.SetBudget(player, bytesPerSecond)` changes one player's budget.

Reliable server-to-client frames hold up to 64 KB (`Server.OutboundBurst` when that is smaller), so a Heartbeat's
traffic to a player, and its broadcasts, usually leave in one engine call each, which the engine compresses as one
buffer. A broadcast record above 16 KB leaves only while most players' budgets are positive, so a backlog of big
`FireAll`s follows the budget; records larger than a frame are fragmented. A smaller broadcast never waits for the
budget: big records fired before it then leave as well, in fire order, one frame per flush. Client-to-server frames
hold 16 KB.

Client-to-server traffic is limited by the declared lane rates (60 reliable frames per second, 32 KB/s), the
global event bucket (600 events per second, each charged its `Cost`) and each definition's `RateLimit`. A
definition's own `RateLimit.PerSecond` is at most the configured `Server.Limits.EventsPerSecond`: when
`SignetConfig` raises it, a definition may declare up to the raised rate, and the server refuses one above it when it
starts (or when the definition registers later). `Burst` is not capped, so a definition that must absorb spikes
raises `Burst`.

## Events fired before the handshake

Reliable events fired before the handshake wait by default (`QueueBeforeReady = true`), except
`Priority = "Low"`. Set `QueueBeforeReady = false` for reliable events that are worthless late.

## When the client sends: `ClientFlush`

A client collects what it fires and sends it on a timer that earns `Limits.FlushHz` sends a second (60 by default).
An idle client keeps up to three of them, so what it fires after a quiet moment leaves on its next frame, and so do
events at uneven gaps until a run of quick sends uses up what it kept.

The server handles what arrives once per server frame. A steady stream sent on the timer waits for that step anywhere
from almost nothing to a whole server frame (16.7 ms at 60 Hz), depending on where the timer falls in the server's
frame. That depends on when the stream started, where the client's frames fall and how long they take to reach the
server. So by default (`Server.ClientFlush = "Phase"`) the client sends a steady stream once per server frame, on the
last frame of its own predicted to still reach it. It learns when its frames arrive by asking: a 2 B record in a frame
(3 B in Mode Off), which the server answers with a 7 B one, about once a second once the client knows its timing and
more often while it is still finding it. To find how late a frame may leave, it now and then sends a second frame for a
server frame, later than the first, with what was fired in between. If that one arrives too late nothing is lost, since
those events would have waited for the next send anyway, and the client tries that late again only now and then. A
regular send that misses its server frame moves the client's sends earlier.

This runs at `Limits.FlushHz` 60, in either security mode, on clients that average more than about 66 frames a second,
while the stream is steady and the server's answers are recent. Everything else sends as with `ClientFlush = "Timer"`,
where a steady stream goes out every 1/`FlushHz` s wherever in the server's frame that falls. In a timing model of a 240
FPS client 3.65 ms from the server, a stream of 1,200 events a second started at any moment read a median of 14.0 ms
under `"Phase"` and 18.6 ms under `"Timer"`, at 60 frames a second both; a flush on every frame reads 12.1 ms at 239
frames a second. On a client whose frames vary a lot the gain is smaller (one 8 ms frame in 24: 15.6 ms), and on a busy
server whose own frames run long it mostly goes ([limits and defaults](reference/limits-and-defaults.md)).

A client's frames vary in length, so the send for a server frame often leaves a frame of the client's earlier than it
had to, and what is fired in between waits for the next server frame. While its copy of `Limits.RelFps` is within one
frame of full, the client sends those events in one more frame, on its last frame predicted to still reach that server
frame, at most once per server frame. A steady stream keeps that much room only with `RelFps` above 60; at the default
60 there is room for one only when a stream starts after a quiet moment. In the same model, at `RelFps` 120 the stream
above reads 12.7 ms on both of those clients, at about 80 and 104 frames a second. Each added frame costs a few bytes of
its own (9 B in the benchmark) and the engine's bytes per call, and in Integrity mode a signature on the client and a
check on the server.

`Net.Stats().Phase` on a client shows what it decided: how many Heartbeats it chose to wait, flush, probe or leave to
the timer, and how many of its frames the server's answers show arriving a server frame late
([diagnostics](diagnostics.md#stats)).

To keep the fixed timer for every stream, set it in `SignetConfig`:

```lua
return { Server = { ClientFlush = "Timer" } } -- ServerScriptService.SignetConfig
```

A server that wants a fast client's events sooner can raise `Limits.FlushHz` up to 240, with `RelFps` and
`UnrelFps` at least as high and `UnrelBps` at least `FlushHz` x 64 / 0.9 (17,067 at 240, above the default 16,384).
The client then sends on its timer at that rate. Each flush is one more frame for the client to send and the server
to check, signed in Integrity mode:

```lua
return { Server = { Limits = { FlushHz = 120, RelFps = 120, UnrelFps = 120 } } } -- ServerScriptService.SignetConfig
```

Roblox has a limit of its own on how many events a client may send a second: one that all your `RemoteEvent`s share,
and one that all your `UnreliableRemoteEvent`s share. Above it, reliable events arrive late and unreliable ones are
dropped. Signet's frames count towards both, so leave room when you raise `FlushHz` in a game that also has remotes of
its own ([Roblox's guide](https://create.roblox.com/docs/scripting/events/remote#throttling-and-size-limits)).
