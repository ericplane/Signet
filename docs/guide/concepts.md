# Concepts

This page explains the ideas the rest of the guide builds on: events, values and calls, defines, faces, targeting,
Guards and the order in which things arrive. You do not need all of it at once.

The concepts come in three tiers:

- **Basics** is enough for most games. Read it after [Getting Started](getting-started.md).
- **Game** covers what a shipping game usually adds: namespaces, targeting, Guards, rate limits, values and groups.
- **Advanced** is everything else. The hover docs of its functions (`Net.ToServerArgs`, `Net.ToClientArgs`,
  `Net.CallArgs`, `Net.Use`, `Net.Iter`, `Net.Server.Grant`, `Net.Server.Revoke`) start with "Advanced" too.

## Basics

### Events, values and calls

Everything a game sends is one of three things: something that **happens** (an event), something that **is** (a value)
or something that is **asked** (a call). Choose by what a player who joins a minute later should get:

| In your game | Use | Why |
|---|---|---|
| a hit, a jump, a pressed button | `Net.ToServer` | it happens once, and the client needs no answer |
| a sound, a damage number, a line in the kill feed | `Net.ToClient` | it happens once; who joins later has missed it |
| coins, health, ammo, the round's phase, a leaderboard | `Net.Value` | it *is*: who joins later gets it as it is now |
| buying, trading, loading a page of the shop | `Net.Call` | the client waits to hear whether it worked |
| "Do you accept the duel?" | `Net.CallClient` | the server waits for a player's answer |
| positions of things that move | `Net.ToClient` with [`Delivery = "Latest"`](delivery.md) | it is, but it changes all the time and only the newest counts |

If you send an event again to every player who joins, you want a value. If you fire an event back to say how the first
one went, you want a call.

### One define per feature

A **define** is a ModuleScript that returns `Net.Define(name, definitions, options?)`. Both realms share it, so
put it in `ReplicatedStorage` and require it from your server and client scripts. Here is a define for a combat
feature:

```lua
--!strict
-- ReplicatedStorage/Shared/Net/Combat.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Weapon = t.Enum("sword", "bow", "staff") -- typed "sword" | "bow" | "staff"; 2 header bits on the wire

return Net.Define("Combat", {
	Hit = Net.ToServer({
		target = t.Instance.BasePart, -- engine ref + IsA check + binding tag
		weapon = Weapon,
		charge = t.Float(0, 1, 1 / 255), -- quantized: 1 byte
		crit = t.Bool, -- 1 bit in the struct header
	}, { RateLimit = "Action" }),
	Damaged = Net.ToClient({ amount = t.U16, from = t.Optional(t.Player), at = t.Vector3(t.F16) }),
	Ready = Net.ToServer(t.None), -- Fire()
})
```

Keep **one define per feature**: `Combat`, `Shop`, `Inventory`. Each define is type-checked as a unit, and very
large ones slow the type solver. Signet counts *solver units* (one per struct-form member, four per tuple member)
and warns in Studio above 150 (`DEFINE_BUDGET`).

You can require defines in any order, on either realm, at any time. If the client requires a define late, the
server's reliable traffic for it is held until it does, for up to 30 seconds.

### Constructors

Each member of a define is made by a constructor. The constructor decides the direction and which verbs each
side gets:

| Constructor | Direction | Server face | Client face |
|---|---|---|---|
| `Net.ToServer(schema, options?)` | client to server | `On Once Wait Guard` | `Fire` |
| `Net.ToClient(schema, options?)` | server to client | `Fire FireAll FireAllEach FireList FireExcept FireFilter FireGroup` | `On Once Wait` |
| `Net.Duplex(schema, options?)` | both | all of the above | `Fire On Once Wait` |
| `Net.Value(schema, options?)` | replicated state | `Set Patch SetFor PatchFor ClearFor SetForGroup PatchForGroup ClearForGroup Get GetFor` | `Get Observe` |
| `Net.Call(request, response, options?)` | client asks, server answers | `Handle Guard` | `Invoke Try` |
| `Net.CallClient(request, response, options?)` | server asks, client answers | `Invoke Try` | `Handle` |
| `Net.ToServerArgs(signature, options?)(codecs...)` | client to server, positional | as `ToServer` | as `ToServer` |
| `Net.ToClientArgs(signature, options?)(codecs...)` | server to client, positional | as `ToClient` | as `ToClient` |
| `Net.CallArgs(signature, options?)(response, codecs...)` | positional call | as `Call` | as `Call` |

Wherever a constructor takes a schema, you can pass a codec (`t.U16`), a plain table of codecs (a struct), or
`{ codec }` (an array with the default maximum). [Choosing types](types.md) covers every option.

### Faces

`require(Combat).Server` and `.Client` are the **faces**: what each realm is allowed to do with the define. Each
verb is a **dot call**:

```lua
local combat = require(ReplicatedStorage.Shared.Net.Combat).Server
combat.Hit.On(function(player, hit)
	combat.Damaged.Fire(player, { amount = if hit.crit then 40 else 20, at = hit.target.Position })
end)
```

- Your listeners receive values that already passed schema validation, rate limits and Guards.
- `Fire*` never yields and returns nothing. It encodes at the call, so a bad value errors on **your** line in
  Studio. Live builds drop it, count it and log `SEND_INVALID` (once a second by default).
- Records leave at the end of a Heartbeat, batched with everything else that player gets. When the server had nothing
  to do in the last Heartbeat, the first send does not wait for the next one: it leaves, with all that is fired beside
  it, as soon as the code that is running now is done. Only when the next Heartbeat is about to come (in the last
  fifth of a frame) does it wait for that one. What your listener or call handler sends back to the player whose
  message it handles does not wait either: it leaves when the message's listeners are done, once a frame for each
  player. A client's first send after a quiet frame leaves at once too. When a client then sends again before its next
  Heartbeat, that and all it sends in the next 10 s goes out with its Heartbeats, as one frame each.

> [!WARNING]
> **Connections outlive the script that made them**
> Signet connections belong to the library, not to the script that made them. A listener made from a
> `ResetOnSpawn` GUI script stays connected after the script is destroyed, and the script's new copy connects another
> one: after five respawns a sound plays six times. Connect in a script that stays (in StarterPlayerScripts, or in a
> ScreenGui with `ResetOnSpawn` off), or disconnect the listener on cleanup (`connection:Disconnect()`). Studio usually
> notices and warns ([`LISTENERS_PILE_UP`](diagnostics.md#logs)).

### Errors land where the mistake is

Signet reports a mistake at the line that made it. Hostile traffic, on the other hand, never becomes an error
in your scripts:

| Mistake | What happens |
|---|---|
| Bad schema or option | `Net.Define` throws with the path and the fix, at require time |
| Wrong realm (`.Server` on a client) | throws naming the right face |
| Outgoing value fails its schema | Studio: error at the caller with the field path; live: dropped, counted, logged |
| Hostile inbound traffic | never an error: counted, folded into `OnViolation`, logged at most once a second |
| Sending before the handshake | never an error: queued (reliable) or dropped and counted (unreliable) |

## Game

### Namespaces

Group related members by nesting plain tables. A nested table is a **namespace**, at most 8 levels deep. Full
paths appear in errors, stats and devtools; names never travel on the wire.

```lua
return Net.Define("Combat", {
	Ability = {
		Cast = Net.ToServer({ slot = t.Int(1, 4), aim = t.Optional(t.Vector3()) }),
		Cooldowns = Net.ToClient(t.Map(t.Int(1, 4), t.F32, 4)),
	},
})
```

### Targeting (server)

On the server, a server-to-client face chooses who receives each record:

| Verb | Signature | Notes |
|---|---|---|
| `Fire` | `(player, data)` | one player |
| `FireAll` | `(data)` | everyone ready; definitions up to 256 B max go as unicast copies (exact order with `Fire`), larger ones are sealed once for everyone; a `Granted` define's go as copies to its granted players only |
| `FireList` | `(players, data)` | encoded once, copied per player; duplicates delivered once |
| `FireExcept` | `(player or { players }, data)` | unicast copies, so the excluded player cannot read it |
| `FireFilter` | `(predicate, data)` | predicate called once per ready player |
| `FireGroup` | `(group, data)` | members of a `Net.Group` |

`Net.Near(origin, radius, exclude?)` is a ready-made predicate for spatial fan-out.
`X.FireFilter(Net.Near(pos, 120, shooter), data)` reaches everyone within 120 studs except the shooter.

> [!CAUTION]
> **`Net.Near` is a bandwidth tool, not access control**
> The default position is the character's root part, which the client moves.

### Guards: semantic validation

Schema validation already guarantees types, ranges, finite numbers, valid UTF-8, Instance classes and ref
binding. A **Guard** adds your game's own rule. This one refuses hits from too far away or too soon after the
last one:

```lua
combat.Hit.Guard(function(player, hit, ctx)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	return root ~= nil
		and (root.Position - hit.target.Position).Magnitude <= 30
		and ctx.Now - ctx.LastAccepted >= 0.08 -- 0.1 s weapon cadence minus 20 ms of jitter
end)
```

- Guards run after decode, validation and rate limits, and before listeners, `Net.Iter` and call handlers. They
  run in registration order, and the first `false` stops the chain.
- `false` drops the event (a call replies `Rejected`). It is **not a strike** by default, because honest laggy
  players fail lag-sensitive rules. It is counted (`Dropped.Guard`) and reported through `OnViolation` with
  severity `Info`. For a confident detection, call `Net.Server.Flag(player, reason, "High")` inside the Guard.
- A Guard may say why: `return false, "stunned"`. The text is the violation's `Reason`, and
  [`Net.Debug.Why`](diagnostics.md#one-player-on-a-live-server) shows it. It is never sent to the client.
- A Guard must return without yielding: a yield is its error, raised at the yield. As with a throw, the event is
  dropped and the error logged (`LISTENER_ERROR`) in the same frame, and a call replies `Rejected`.
- `ctx.LastAccepted` is the time of this player's last event of this definition that passed every Guard.
- Tuple definitions' Guards receive `(player, a1, ..., aN)` with no context argument; use a struct payload when
  you need `LastAccepted`.
- Ready-made, lag-aware guards for cooldowns, reach, speed, hits, ownership and more come in the optional
  [SignetGuards](guards.md) add-on: `combat.Hit.Guard(Guards.Cooldown(0.1))`. They give their reasons, and an event that
  any Guard refuses uses up nothing: it starts no cooldown, whatever the order.

### Rate limits

Every client-reachable member has a per-player token bucket. The server enforces it, and the client mirrors it,
so an honest client drops its own excess locally instead of being struck. Pick a preset or set a rate:

```lua
return Net.Define("Shop", {
	Buy = Net.Call({ item = t.U16 }, t.Bool, { RateLimit = "Economy" }), -- 2/s, burst 4
	Spin = Net.ToServer(t.U8, { RateLimit = { PerSecond = 5, Burst = 10 } }),
})
```

Presets: `Default` 60/s, `Input` 60/s (burst 300), `Action` 10/s, `Economy` 2/s, `Chat` 2/s, `Upload` 1/s,
`Rpc` 20/s (the default for calls). The [limits page](reference/limits-and-defaults.md) lists bursts and
reasons.

The server drops what is over the limit, and a call answers `RateLimited`. A client that stays above twice the
rate for 5 s anyway (an honest client's mirror never lets it) also earns a `Low` violation: `EventRate` for
events, `RpcRate` for calls.

### Replicated values

A `Net.Value` holds state that the server writes and clients observe: coins, health, the round's phase. The server sets
it for everyone, for one player or for a group:

```lua
net.Round.Set({ phase = "play", endsAt = Net.Now() + 180 }) -- everyone
net.Lives.SetFor(player, 2) -- one player
client.Round.Observe(function(round) Hud.SetPhase(round.phase) end) -- on the client: runs at once, then on every change
```

A player who joins gets it as it is now, and setting what is already there sends nothing. [Values](values.md) has the
rest: defaults, overrides, and big tables of which only the changes travel.

### Groups

A **group** is a named set of players you can send to at once, such as a lobby or a team:

```lua
local lobby = Net.Group("Lobby") -- server only; the same name returns the same group
lobby:Add(player)
net.Chat.FireGroup(lobby, "round starting")
```

A group encodes a record once and copies it to each member. For "everyone", prefer `FireAll`: it seals once and
makes one engine call, while a group holding everyone costs one seal per member (Studio warns:
`FANOUT_USE_FIREALL`).

`lobby:Count()` is its size and `lobby:Players()` a copy of its members. `lobby:OnAdded(fn)` and
`lobby:OnRemoved(fn)` call back as players join and leave it (leaving the game included), so a round can end when
its group empties:

```lua
lobby:OnRemoved(function(player)
	if lobby:Count() == 0 then
		Round.End()
	end
end)
```

To reach a group except one member (the sender of a chat line, say), filter:

```lua
net.Chat.FireFilter(function(player)
	return player ~= sender and red:Has(player)
end, line)
```

### Server time

- `Net.Now()` reads the server clock in seconds on each call, on both realms.
- `Net.Ping(player?)` is the measured round trip.
- `t.Timestamp` is a 3-byte server time that is rebuilt relative to arrival. A client's stamp is clamped to the
  last second, so a cheater cannot claim to have fired long ago.

## Advanced

### Tuple form

The struct form is the default. For hot multi-field events, or when you port RemoteEvent code, the **tuple form**
keeps positional arguments with names:

```lua
return Net.Define("Movement", {
	Move = Net.ToServerArgs(function(position: Vector3, speed: number, sprinting: boolean) end, { Delivery = "Latest" })(
		t.Vector3(), t.F32, t.Bool
	),
	Sell = Net.CallArgs(function(item: string, qty: number) end, { Timeout = 5 })(t.Bool, t.String(32), t.U8),
})
```

The first call takes the **signature** (an annotated function literal whose body never runs) and the options. The
second takes one codec per parameter; for calls, the response codec comes first. Signature help and callback
autofill show the names: `net.Move.On(function(player, position, speed, sprinting) ... end)`.

A tuple takes at most 8 arguments (7 for calls), and each tuple member costs 4 solver units instead of 1.

### Observe-and-veto hooks: `Net.Use`

A **middleware** sees every event in one direction or both, and every call request this side receives, for
analytics or logging, and can veto it:

```lua
Net.Use({
	Name = "analytics",
	Inbound = function(ctx, data) Analytics.Count(ctx.Event, ctx.Bytes) end, -- return false to veto
	Outbound = function(ctx, data) end, -- after encode, before commit; a veto discards the record
})
```

`Net.Use` returns a connection. `Disconnect` removes the middleware, and a `Net.Use` of the same `Name` replaces
it. Hooks observe and veto; they never rewrite a value, so handlers keep receiving only schema-valid data. They do
not see `Net.Value` updates, the calls this side makes or the answers to calls; [`Net.Stats`](diagnostics.md#stats)
counts the bytes of all of these per definition.

A hook must not yield. In an `Inbound` hook a yield is its error, raised at the yield and logged
(`LISTENER_ERROR`); as with a throw, the event goes on (only `false` vetoes). An `Outbound` hook that yields is
stopped and logged, and the send goes on.

Hooks cost nothing when none is registered, and each direction costs only when it has a hook. An `Inbound`-only
middleware leaves every send on its fast path, and an `Outbound`-only one leaves received events on theirs.

### Polling for ECS: `Net.Iter`

If your game runs an ECS loop, poll events instead of connecting listeners:

```lua
for _, player, hit in Net.Iter(combat.Hit, { Max = 1024 }) do -- typed: number, Player, { target: BasePart, ... }
	world:set(entityOf[player], PendingHit, hit)
end
```

The first call subscribes the event to a poll queue; later calls drain it. The queue is fair per player: an
over-quota player loses its own newest entry, never someone else's. Entries queued before a player left are still
drained, so they can reference a player who has gone (`player.Parent == nil`).

An event has one queue, and it fills from the first call on, also while nothing drains it: a round that starts later
reads what was fired before it. Keep one loop per event running all the time; for a listener that comes and goes use
`On` and `Disconnect`.

### Ordering and guarantees

This is what Signet promises about the order and number of deliveries, and the documented exceptions.

- A player's **reliable events** arrive **exactly once and in fire order**, across all reliable events of all
  definitions both sides have registered, in each direction. `FireAll` of a definition whose max is 256 B or less (with
  the default `Broadcast = "Auto"`) travels as unicast copies, so it is part of that order.
- Documented exceptions:
  1. Values and broadcast-lane records (`FireAll` of a definition over 256 B, or `Broadcast = "Always"`) are not in
     order with unicast records: they can overtake one still queued for that player, and one fired right after a
     broadcast can arrive before it. Order within each class is kept. Use `Broadcast = "Never"` when that matters.
  2. `Priority = "Bulk"` records are ordered only among bulk records, those of a `FireAll` (broadcast lane) and those
     sent to chosen players each among themselves. For a player who joins or re-handshakes, what a `FireAll` sent before
     they were ready comes at the pace of their bulk queue, so a later `FireAll` can arrive before the last of it. (Any `FireAll`
     that still waits for bandwidth when a player joins can reach that player too.)
  3. Records for a define the client has not required yet are held and delivered when it does, in order among
     themselves; so are a client's for a define the server has not required or not granted to it. After 30 seconds
     they are dropped and counted.
  4. `Priority = "Low"` records may be shed under load; they are never reordered.
  5. What a client has sent is lost only if the server's inbound backlog overflows (a stall of about 20 seconds); the
     server then re-handshakes and reports `InboundLost`. (Whatever makes the two sides re-handshake, what a client
     fired in that very moment and had not sent is lost too, counted `Rehandshake`; so is what still waits at the
     server because of a low `RelBps`, counted `RehandshakeDropped`.) A record that came in part is given up when no
     more of it comes for two minutes or `MemoryCeiling` has no room for it. What it receives, your rate limits, Guards
     or a `Revoke` can still refuse.
- A call's response arrives after the unicast events fired before it to the same player ("update the
  inventory, then reply" works). Only `Busy`, for a call the server did not run, goes ahead of a backlog.
- A send made while another send is still encoding (from a `t.Wrap` converter, a `t.Custom` writer or a
  `Net.Use` outbound hook) finishes first, so its record arrives **before** the outer one. Fire order is the
  order in which sends finish; for sends that do not nest that is simply call order. Both records always arrive,
  and the nested one still arrives when the outer send then fails or is vetoed.
- Unreliable events can be lost or reordered. A Latest key rejects older datagrams on the same lane. Keep
  each key on one lane. FireAll uses the broadcast lane on public defines, while Fire, FireList and FireGroup
  use unicast. If you mix lanes for a key, include a revision and discard older revisions in the listener.
- `Unordered` events arrive exactly once and in no order, relative to each other and to everything else: each has a
  copy on both channels and the first to arrive is delivered ([Delivery](delivery.md)).
- Nothing is ordered relative to property replication (an engine rule).
- Listeners start in wire order; a yielding listener lets later events start, exactly like RemoteEvent handlers.
- Signal handlers (`Net.Server.OnViolation`, `OnReady` and the others), `Net.OnLog` sinks and a Value's observers
  start on a runner thread of Signet's, not the thread that received, flushed or set: `coroutine.running()` is that
  runner and `coroutine.isyieldable()` is true. Guards, inbound hooks, and `t.Wrap` / `t.Custom` callbacks while a
  frame is read are sealed calls: `coroutine.isyieldable()` is false there and a yield is their error. A callback
  that yields goes on later on its own: `Net.Stop` neither waits for it nor ends it, and the limit of 64 suspended
  listener threads per player does not count it, so work that must not run after `Stop` checks for that itself.

### Startup and hold queues

Before a player's handshake completes, a client's reliable events wait in a startup queue, and the server's records for
that player wait in their own queue. Both drain, in order, the moment the session is ready.

Unreliable and Latest events fired before then are dropped and counted (`PreHandshake`): a stale position is
worthless. So are reliable ones with [`QueueBeforeReady = false`](delivery.md#events-fired-before-the-handshake).

In `Players.PlayerAdded` you can already set a player's values and fire reliable events to them. What must not be sent
before the player can receive it, such as an `Unreliable` event, belongs in
`Net.Server.OnReady(function(player, info) ... end)`; its `info.StartupDropped` is final when it fires.

A reliable event also waits when the other side does not have its define yet: the server's until the client requires
the define, a client's until a server script requires it and it is [granted](#who-sees-which-define) to that player.
What has waited 30 seconds for that is dropped and counted (`HoldExpired`), so a click on a panel the player had no
access to does not run minutes later.

A client keeps 128 events or 16 KB in all, for the handshake and for a define together. One more is dropped and counted
(`StartupOverflow`).

Signet spreads its own preparation at start-up across frames. Register listeners, Guards and handlers while it runs;
`Net.Client.WaitReady` counts it in its timeout. A send or a call before it is done can finish the rest at once. An
event you will send often can say `Hot = true`: what its codec needs is then prepared ahead of its first use, on a
server before it starts and on a client right after it is ready (or at that first use).

### Who sees which define

A define in `ReplicatedStorage`, or anywhere else that replicates, is visible to everyone. A define that lives in
`ServerStorage` or `ServerScriptService`, or that sets `{ Audience = "Granted" }`, is invisible to every client
until you grant it:

```lua
Net.Server.Grant(player, "Admin")
Net.Server.Revoke(player, "Admin")
```

A client that was never granted a define cannot invoke it; its ids do not even exist in that client's session. A
reliable event that the client fires on it stays on the client: it is sent if you grant the define within 30 seconds,
and dropped if not.
Right after a grant, the first records of that define wait, in both directions, until the client has confirmed it.
They keep their order among themselves, but records of other defines fired after them can arrive first
([exception 3](#ordering-and-guarantees)).

`Revoke` takes the define back at once. The client is told, and from then on its faces for that define fail
locally instead of sending: `Fire` drops and counts `NotGranted` (and errors in Studio), `Invoke` and `Try` fail
with `"Rejected"`, and calls in flight settle the same way. An admin panel left open after a revoke never earns its
player a violation. Records already on their way when you revoke are dropped quietly, as are those that have arrived
and still wait for a listener, for `Net.Iter`, for a `Handle` or behind the event you revoke in; they count against the
player's event budget like any other. What waits in the server's queues for that player is withdrawn: events are dropped
(counted `NotGranted`) and a server call never runs, so send a goodbye on another define. `Grant` again and the define
works again, without a new handshake. (Only a datagram sent before the revoke that arrives after the new grant is taken
for a new one: an `Unreliable` or `Latest` event, or an `Unordered` one whose reliable copy had not left yet.)

Nothing of a define reaches a player it is not granted to. `FireAll` on a granted define means "every granted
player": it sends one copy per granted player and never uses the broadcast lane, whose frames go to every client
(and frames are signed, not encrypted).

`Lazy = true` stops the server from holding broadcast records for players who have not required the define.

## What to read next

- [Values](values.md): state that everyone, or one player, sees as it is now.
- [Choosing types](types.md): every schema option and what it costs on the wire.
- [Delivery](delivery.md): Reliable, Unreliable, Latest and Unordered, priorities and the bandwidth budget.
- [Security](security.md): what Signet guarantees, and what your game must still do.
