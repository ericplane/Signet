# Security

Signet draws a hard line between what a player's client may say and what your server accepts. This guide shows you
where that line sits, what Signet checks for you before your code runs, and which decisions stay yours. Read it
before you ship anything a player can spend money on.

It all follows from one sentence: **the client is the attacker's computer. Signing stops generic tools and replays;
only server-side validation protects your game.**

## Signed, not encrypted

Signet **signs** every frame a client sends, and every frame the server sends too with the opt-in
[`ServerToClient = "Signed"`](#signed-server-to-client-frames-opt-in). A frame carries a sequence number and a MAC tag
(Poly1305, or the engine's Blake3 on the broadcast lanes and large frames) under keys that belong to one session, one
direction and one lane.

It does **not encrypt** the payload. Encryption would hide traffic from exactly one observer, the player's own
client, and that client holds the keys: anyone who runs code there can read every value anyway (a hook on the decoded
events, memory inspection, the keys themselves). A player's unicast traffic reaches only that player, and broadcasts
reach every player by design, so there is no other reader to hide it from.

What protects a game is different: **nobody can change, replay or inject a frame the server accepts without the
key**, and **the server validates every value it accepts**. Signing gives the first; schemas, limits, Guards and
server authority give the second.

Plaintext frames also keep the engine's own zstd compression, which ciphertext defeated, and leave the client
with one cheap MAC per signed frame instead of a cipher pass over every byte.

## What Signet does against each kind of attacker

Attackers come in tiers, from macros to reverse engineers. Here is what stops each one:

| Tier | Who | What Signet does |
|---|---|---|
| T0 | Macros, auto-clickers | Rate limits apply to everyone |
| T1 | A public executor with a remote spy (read, "repeat", "copy as script", generic argument rewriting) | **Reading: not hidden.** The spy shows the frame's bytes (Signet's packed binary layout, not readable values, but nothing stops a determined reader). **Replaying, copying, editing and forging the buffer: defeated** for everything the client sends, by the sequence number and the tag. Server-to-client frames carry no tag by default, so such a tool can repeat or fake them into the player's own handlers; the opt-in [`ServerToClient = "Signed"`](#signed-server-to-client-frames-opt-in) defeats that too. Instance arguments stay visible to the engine, and a generic hook can swap them, but client-to-server Instance fields carry a binding tag inside the signed payload, so a swap is detected and the event dropped, unless the two Instances share their ClassName, Name and parent's Name or their 16-bit tags collide ([below](#guarantees)). When a tool adds Signet-specific hooks, its users become T2 |
| T2 | A script that `require`s your own definitions and calls `Hit.Fire(evil)` | **Not stopped by crypto.** Stopped only by schema validation, limits, Guards and server authority. If it fires a [decoy member](#decoy-members), the player is quarantined at once |
| T3 | A reverse engineer: memory inspection, hooks, extracted keys, hand-built sealed frames | Can read anything their client sees and send anything well-formed. Signet guarantees the server stays up and every value passes validation. A key read out of Signet's client state is a decoy: frames sealed with it quarantine the player at once ([below](#keys-on-the-client)) |
| T4 | Alt accounts and bot farms | Per-player limits, scores and quarantine that survive re-keys within one session. Rejoining starts a fresh session with all of them reset: Signet keeps nothing across sessions, so ban or rate-limit accounts in your own game code |

What a valid MAC proves: *code holding this session's key produced this frame, in this order, exactly once.* It does
not prove that unmodified game code produced it.

The useful consequence runs the other way. An honest Signet client **never** produces a MAC failure, a replay, an
unknown id or an out-of-schema value, so each of those is a near-zero-false-positive exploit signal.

## Guarantees

This table states each property, how strongly Signet holds it, and the conditions. Read the **Not provided** rows as
carefully as the others:

| Property | Level | Condition |
|---|---|---|
| No byte sequence from any client can crash, freeze or exhaust the memory of the server through Signet | Design invariant, fuzzed in CI | Excludes game code that runs on attacker bytes: `t.Custom` readers and your listeners |
| Per-player memory is bounded | Design invariant: 1.5 MB across every queue a client can influence, plus a 4 MB server-filled bulk queue | per-structure caps also hold on their own; calls that wait for their handler to be registered are capped by count instead (`Server.Limits.RpcInFlightTotal`, 16 a player by default, 5 s each) |
| Per-player CPU, bandwidth and handler concurrency are bounded | Design invariant | gate buckets, RPC caps, at most 64 suspended listener threads per player |
| Captured traffic cannot be replayed | Guaranteed | `Integrity` mode (the default): client-to-server traffic; server-to-client traffic too with `ServerToClient = "Signed"` |
| Tools that bypass Signet cannot forge or edit the sealed buffer | Guaranteed: 2^-32 per try, about 2^-30 per session (every MAC failure is a high strike) | `Integrity`, under every policy: client-to-server frames; server-to-client frames too with `ServerToClient = "Signed"` |
| A client-to-server key copied out of Signet's client state cannot be used unnoticed | Detected: it is a decoy, and one frame sealed with it quarantines the player (`DecoyKey`) | `Integrity`, under every policy, while that key is current (an older decoy is an ordinary MAC failure); not a key found elsewhere in the client's memory |
| A client that fires a decoy member is caught | Detected: one record quarantines the player (`Decoy`) | under every policy, for members marked with `Net.Server.MarkDecoy` whose define a server script requires; not an attacker who knows which members are decoys and leaves them alone |
| A generic hook cannot swap Instance arguments unnoticed | Detected for client-to-server `t.Instance` fields; a player whose records drop on the tag in 3 distinct seconds within 30 s, swaps and Instances the game renamed in flight alike, is struck Low (`RefMismatch`) | not for `t.Ref(..., { Bind = false })`, and not between Instances that share ClassName, Name and the parent's Name: the tag folds those three to 16 bits, so every player's `Backpack.Sword` looks the same, and about one pair of different triples in 65,536 shares a tag. Which Instance a player may name is for `t.Ref(..., { Owner / Within })` or a Guard |
| Traffic from one session, player or server is useless in another | Guaranteed | per-session keys bound to the UserId |
| Injecting fake server events into client handlers is rejected | Guaranteed for generic tools, **opt-in** | server-to-client frames signed on every lane: `ServerToClient = "Signed"`. **Not provided** by default (`"Unsigned"`): only code already running on that client can inject such an event ([why](#signed-server-to-client-frames-opt-in)) |
| Handlers receive only schema-valid values | Guaranteed | always on |
| A client cannot invoke a define it was never shown | Guaranteed with `Audience = "Granted"` (and for defines in `ServerStorage` / `ServerScriptService`) | per-player manifests; `Net.Server.Grant` |
| A define's server-to-client traffic never reaches a player it is not granted to | Guaranteed with `Audience = "Granted"` | `FireAll` sends per-player copies to granted players, never the broadcast lanes |
| Traffic is hidden from remote spies | **Not provided** | frames are signed, not encrypted; the only reader is the player's own client, which holds the key either way |
| An exploiter cannot send valid messages | **Not provided** | use server authority and Guards |
| Engine-level floods (before Luau runs) | **Out of scope** | report them to Roblox |
| Message sizes and timing are hidden | **Not provided** | |

## What your game must still do

Signet checks shape, limits and integrity. These decisions stay yours:

1. **Every client-to-server member needs a Guard or server authority.** The schema checks shape; you check
   permission: range, cooldown, ownership, game state. Better still, let the server decide the outcome from its own
   state and treat the event as a request. The optional [SignetGuards](guards.md) add-on has ready-made, lag-aware
   guards for the common rules: cooldowns and rates, reach, speed, line of sight, hits, ownership, counters.
2. **Send server-issued ids for security-critical targets** (an item id the server gave out, not a client-chosen
   price or reward).
3. **`call.Cancelled` is attacker-controlled.** Never refund or compensate because a call was cancelled.
4. **Treat a missing or failed `DEFINE_ACK` as a failure** in anti-cheat flows: a client that never acknowledges a
   define never received it.
5. **`Net.Near` is not access control.** It filters by a position the client influences.
6. **Flag only confident detections as `"High"`** (`Net.Server.Flag(player, reason, "High")`).
7. **Start a new game on `Policy = "Report"` for its first live week**, read `OnViolation`, then switch to the
   default `"Quarantine"`.
8. Treat every answer to a `Net.CallClient` as untrusted input.

Studio checks rule 1 for you: see [the audit](#audit-the-attack-surface).

## Audit the attack surface

`Net.Debug.Audit()` lists what a client can reach that no server check covers. It runs on the server in Studio, and
returns `{}` on a client and in live games, which never load its code. It reads your definitions and what the game
attached at that moment, changes nothing, and sends nothing to clients.

Each finding is `{ Member, Kind, Field?, Rule, Fix }`: the definition (or config key), the kind below, the payload
field when one is to blame, the guide section and what to change. Run it from the command bar while you play (there,
start with `local Net = require(game.ReplicatedStorage.Packages.Signet)`):

```lua
-- Studio, while playing: the command bar (server) or a server script
for _, finding in Net.Debug.Audit() do
	print(finding.Member, finding.Kind, finding.Field, finding.Fix)
end
```

| `Kind` | When |
|---|---|
| `NoGuard` | a client-reachable member (`ToServer`, `Duplex`, `Call`) carries more than tickets and has no Guard and no `Validated`; an inbound `Net.Use` hook does not count, since one that only watches (like the [analytics example](concepts.md#observe-and-veto-hooks-netuse)) checks nothing |
| `OpenInstance` | a client-sent `t.Instance`, `t.AnyInstance`, `t.Handle`, or `t.Ref` without `Owner` or `Within`: the client can name any Instance of the class, another player's tool or character included |
| `EconomyNotIdempotent` | a `Net.Call` with `RateLimit = "Economy"` that is not `Idempotent` (see [calls](calls.md#idempotency-keys-purchases)) |
| `AllowUnknown`, `AllowCustom` | a member that decodes client data with these opt-ins |
| `DefaultMax` | a client-sent string, buffer, array, map, set or `t.Unknown` left at its default maximum (one finding per field) |
| `NoListener` | a client-reachable member nothing handles: clients can fire it, nothing reads it |
| `PolicyReport`, `ModeOff` | in a published place: `Server.Policy = "Report"`, or `Profile.Mode = "Off"` |

A Guard attached later counts on the next call; decoys ([below](#decoy-members)) are never findings.

When your own code checks what the client sends, say where on the definition, and its `NoGuard` finding goes away:
`Validated = "Handler"` for the handler, `"Middleware"` for an inbound `Net.Use` hook that checks this member.

```lua
Sell = Net.Call({ item = t.U16 }, t.Bool, { RateLimit = "Economy", Idempotent = true, Validated = "Handler" }),
```

`Validated` is an acknowledgement, not a check. It enforces nothing and is not part of the define hash, so a client
and a server that differ in it still agree.

In Studio the server also logs one `ATTACK_SURFACE` line (a warning when there are findings) a second after the first
player's handshake, when the game's scripts have attached what they attach at start:
`Signet: ATTACK_SURFACE: 3 findings (Shop.Sell NoGuard, Trade.Offer.item OpenInstance, ...)`.

Without Studio, `signet check` warns on what the definitions alone show (`SECURITY_OPEN_INSTANCE`,
`SECURITY_ECONOMY_NOT_IDEMPOTENT`, `SECURITY_ALLOW_UNKNOWN`, `SECURITY_ALLOW_CUSTOM`, `SECURITY_DEFAULT_MAX`), and
`signet check --json` prints its findings as one JSON document for CI.

## Modes

`Profile.Mode` turns signing on or off for the whole server:

| `Profile.Mode` | Frame | Forgery and replay | Cost |
|---|---|---|---|
| `"Integrity"` (default) | plaintext payload; a client's frames carry a sequence number and a 4-byte tag (5 B on the reliable lane, 6 B on the unreliable one), the server's only the unreliable lanes' 2 B sequence number and the broadcast lanes' epoch byte, unless `ServerToClient = "Signed"` (below) | rejected (server-to-client frames only with `"Signed"`) | one MAC tag per signed frame: two engine Blake3 calls, or a Poly1305 pass and one ChaCha8 block for every two frames (`Profile.Mac` below) |
| `"Off"` | plaintext payload (2 B sequence number on the unreliable lanes) | **accepted**; logs `OFF_MODE_PUBLISHED` in a published game, whether the server started in `"Off"` or `Net.Configure` switched it later | none |

Every lane uses the same mode, except that an `Integrity` session's server-to-client lanes go unsigned unless
`Profile.ServerToClient = "Signed"` ([below](#signed-server-to-client-frames-opt-in)). The server's profile is
authoritative: clients adopt it from the handshake, so it can never mismatch.

In `"Off"`, neither the server nor its clients load Signet's crypto modules (the server publishes its mode so clients
know before the handshake). The exception is a server whose game declares a `t.Ticket`: it still loads them for its
tickets. An Off game can even ship without them ([below](#shipping-mode-off-without-the-security-folder)).

Signet signs frames; it never encrypts them. Encryption would only hide traffic from the player's own client, which
holds the keys, and it would stop the engine's own compression from working.

### Choosing the tag

`Profile.Mac` picks the tag in `Integrity`:

| `Profile.Mac` | Tag | Why |
|---|---|---|
| `"Hybrid"` (default) | the engine's Blake3 (EncodingService) on the broadcast lanes (signed only with `ServerToClient = "Signed"`) and on frames with 512 B of payload or more; Poly1305 on every other frame and on the handshake reply | each side gets the cheaper tag |
| `"Poly1305"` | Poly1305 on every frame | the kill switch, should EncodingService Blake3 ever misbehave on some platform |
| `"Blake3"` | the engine's Blake3 on every signed data frame, small ones too; Poly1305 on the handshake reply alone | the cheapest tag for clients, at a small cost to the server (see below) |

Both tags have the same size (4 bytes, or 8 with `TagBytes = 8`) and bind the same things: the session, the
direction, the lane and the full sequence number. Which tag a frame carries follows from its lane and its length,
which both sides know, so nothing on the wire changes. The choice is server-wide and authenticated in the handshake.

A server whose Blake3 is missing or fails its startup self-test tags every signed frame with Poly1305 for its
lifetime and logs `BLAKE3_UNAVAILABLE`. A client whose Blake3 is missing or fails is refused by a server in
`"Hybrid"` or `"Blake3"` (`Net.Client.OnRejected("Crypto")`, and `Net.Server.OnHandshakeFailed(player, "Crypto",
"Blake3")` once on the server, never a violation): the choice is one for the whole server, so such a client could
not tag its own frames of 512 B or more (any frame under `"Blake3"`), nor check the broadcast frames, which
`ServerToClient = "Signed"` signs once for everyone. Should that ever show up for real players,
`Profile.Mac = "Poly1305"` serves them; client frames are never accepted unsigned instead.

#### What signing costs

Measured on a published place in October 2026 (median per tag). Live clients run Luau interpreted: there Signet's
Poly1305 tag over 1 KB costs 13.1 µs on an iPhone 17 Pro and 14.7 µs on a desktop PC, against 1.6 and 1.9 µs for the
Blake3 tag; over a 2.2 KB broadcast 26-29 µs against 2.1-2.6 µs. Live servers ran native code, where Poly1305 is the
cheaper one below about 570 B (0.6-0.7 µs against 1.4-1.6 µs at 16 B) and Blake3 above it (2.9-3.6 µs against 6.5-7.0
µs at 2.2 KB). The hybrid takes the cheaper side: with `ServerToClient = "Signed"` the server signs a broadcast once
and every client checks it, and per-player frames switch at 512 B.

In December 2026 Roblox switched native code off until a fault in it is fixed. While it is off, servers run Luau
interpreted too, and a Poly1305 tag costs them about what it costs a client.

`Mac = "Blake3"` gives up the server's side of that bargain for the client's: every signed data frame takes the Blake3
tag, the small ones a game sends most too. A 64 B tag took an interpreted desktop client (Studio Play Solo) 0.86 µs
against 3.21 µs with Poly1305. A live run in December 2026 agrees: 2-3 µs less a frame, though within its noise. What it
costs the server depends on whether native code is on:

- **Off:** the engine's two hash calls took a live server 16.5 µs when nothing else in the frame hashed. Estimated from
  that run, one player who sends a small event every frame costs it about 1.6 ms more a second. The more players send in
  the same frame, the less it should be; from about a dozen on, the server should save a little too.
- **On:** a 16 B tag took two live servers 1.55 and 1.37 µs against 0.67 and 0.62 µs. By those figures, a server taking
  2,000 small frames a second spends about 1.5-1.8 ms more a second, however many players send them.

With `ServerToClient = "Unsigned"` (the default) the server only checks the clients' frames; with `"Signed"` it also
pays the difference on each per-player frame it signs. Keep the default unless a profile shows that the tag matters on
your players' devices.

### Signed server-to-client frames (opt-in)

In `Integrity`, everything a client sends is signed. `Profile.ServerToClient` decides whether what the server sends
is signed too: `"Unsigned"` (the default) or `"Signed"`.

| | `"Unsigned"` (default) | `"Signed"` |
|---|---|---|
| Client-to-server frames | sequence number and tag, the [decoy key](#keys-on-the-client), every strike | **the same** |
| Server-to-client frames | R `[payload]`, B `[epoch][payload]`, U `[seq16][payload]`, V `[epoch][seq16][payload]`: no signing on the server, no check on the client | R `[seq8][payload][tag]`, B `[epoch][seq8][payload][tag]`, U `[seq16][payload][tag]`, V `[epoch][seq16][payload][tag]`: 5 B more per reliable frame and 4 B per datagram (9 and 8 with `TagBytes = 8`) |
| Handshake | signed Welcome; the setting is part of the signed handshake, so nobody but the server can switch it on or off | **the same** |
| Ids, group keys, rotation | salted per session and per epoch | **the same** |

What `"Signed"` adds is one guarantee, and it protects only the player's own client: **a generic tool (a remote
spy's "repeat", `firesignal`, an edited copy of a captured frame) cannot feed fake or repeated server events to that
player's own handlers.**

Roblox delivers a server-to-client remote call only from the server, so nothing else can send one. The only party
that can inject such a frame is code already running on that client, which can call your client code directly
anyway. By default such code can also make an honest Signet client answer a fake server request (a fake
`Net.CallClient`), which may strike that player's own session.

The server's guarantees do not depend on the setting. Everything it accepts arrives signed, validated and
rate-limited, and nothing a server-to-client frame changes on a client reaches the server except through
client-to-server frames, which are always signed.

What it costs: a tag on every server-to-client frame, made by the server and checked by every client that receives
the frame. With `Profile.Mac = "Hybrid"`, a broadcast frame takes two calls of the engine's Blake3 on the server and
on each client, and a smaller per-player frame a Poly1305 pass and one ChaCha8 block for every three frames
([per-tag figures above](#modes)), plus the bytes in the table.

Turn it on when generic tools must not be able to trigger your client handlers with fake or repeated server events
on a player's own client, and the cost above is acceptable. Either way, anything a client does with a server event
that matters must still be decided by the server ([below](#what-your-game-must-still-do)). It means nothing in Mode
`"Off"`, whose frames are unsigned both ways.

### Shipping Mode Off without the Security folder

A game that runs in `"Off"` can leave Signet's crypto out of its build. Every module Signet runs only for security
sits in one folder of the package, `Security`: the crypto primitives
(ChaCha, Poly1305, BLAKE2s, the Blake3 tag, X25519), the DRBG, the key schedule, the frame seal and its start-up
self-tests, the two halves of the key exchange (`ClientExchange`: the client's keygen, the sealed Welcome, the MAC
canary; `ServerExchange`: the server's static key, each Hello's exchange and the keys behind the sealed Welcome),
`Tickets` (`t.Ticket`), the group keys and their rotation, the keyed salt of wire ids, and the server's checks of a
frame that failed to open (the previous keys, the client's decoy key). A game in `Profile.Mode = "Off"` that declares
no `t.Ticket` never loads it, on the server or on any client, so it can leave it out: 16 modules, about 6,700 lines
of source, about 8 % of the model file (some 790 KB instead of 858 KB).

- **Rojo.** `SignetOff.project.json` is `default.project.json` without the folder:

  ```sh
  rojo build SignetOff.project.json -o build/SignetOff.rbxm
  ```

  Put `SignetOff.rbxm` where `Signet.rbxm` goes (`ReplicatedStorage.Packages.Signet`), or point your game's project
  at `SignetOff.project.json` instead of `default.project.json`.
- **Wally and pesde.** Delete the `src/Security` folder of the installed package (Wally:
  `Packages/_Index/ericplane_signet@<version>/signet/src/Security`), again after every install.
- **The release model and roblox-ts.** Delete the folder from the installed copy, again after every install or
  update: `ReplicatedStorage.Packages.Signet.Security` (the GitHub release ships only `Signet.rbxm`), or
  `node_modules/@rbxts/signet/src/Security`.
- **Configure Off** in `ServerScriptService.SignetConfig`: `Profile = { Mode = "Off" }`, plus `AllowOffLive = true` for
  a published place (`OFF_MODE_PUBLISHED` still warns there, and `Net.Debug.Audit` still reports `ModeOff`). The
  server applies it before its engine first starts, so a server script that sends before Signet has booted runs in
  Off too.

> [!IMPORTANT]
> **A copy without the folder never falls back to `"Off"`**
> Whatever needs the folder fails at start-up, before any Hello, with one error that names where the folder belongs.
> Each later call that needs the networking raises the same text:


```text
Signet: Profile.Mode "Integrity" needs the Security folder (ReplicatedStorage.Packages.Signet.Security), which this copy does not have (a Mode Off build). Restore it, or set Profile = { Mode = "Off" } in ServerScriptService.SignetConfig. Signet never falls back to Off.
```

That is the server's error when its mode is `"Integrity"` (the default, so a missing `SignetConfig` gets it too), and
`Net.Configure({ Profile = { Mode = "Integrity" } })` throws it at the call. A client whose server runs `"Integrity"`
gets the same text starting `Signet: the server's Profile.Mode "Integrity"`; one that had not read its server's mode
yet gets it once, at the server's first Welcome, and stops there: no more Hellos, `Net.Client.OnRejected("Crypto")`,
and `WaitReady` returns `false, "Crypto"`. A `t.Ticket` needs the folder in every
mode (a ticket's random bytes and its tag come from the DRBG and BLAKE2s): a game that declares one, or calls
`Net.Server.Issue`, `Void` or `TicketData`, gets `Signet: t.Ticket needs the Security folder (...)` instead. Studio's
edit mode (stories, plugins, `SignetTest.Emit`) signs nothing, so there a copy without the folder runs keyless and its
faces stay inert; only an explicit `Net.Configure` to `"Integrity"` still throws. An Actor's copy of Signet is inert
the same way and never loads the folder, on a full package too.

What `"Off"` keeps is everything that protects the server rather than the frames, in every mode: memory-safe decoding
(a malformed or hostile packet never errors the server or corrupts its state), validation of everything a client
sends against its schema (and your guards), the server's limits (rates, sizes, the handshake's caps, the receive
shield's CPU budget, the inbound backlog, handler CPU), violations and quarantine, the tripwire on the server-only
lanes and [decoy members](#decoy-members). What it drops is what needs a key: frame tags and their sequence numbers
(forgery and replay are accepted, as the table above says), the key exchange, the client's decoy keys, salted ids
and group keys (every Off session shares one set of zero keys, and its REKEY carries a zero key), and `t.Ticket`.
Off rotates no group key either: `RotateEvery` and `Net.Server.RotateGroupKey()` send nothing there.

## Violations and policy

Hostile input never throws and never logs per frame. It becomes a typed `Violation`, which you can watch from a
server script:

```lua
Net.Server.OnViolation(function(player, violation)
	if violation.Severity == "High" or violation.Severity == "Critical" then
		AntiCheat.Report(player, violation.Kind)
	end
end)
```

For a failed Guard (`Kind == "Guard"`), `violation.Reason` is the text the Guard returned with its `false`:
[SignetGuards](guards.md#which-guard-refused-and-why) say which rule failed and by how much, such as
`Distance: 62.4 studs away, 53.6 allowed`. It is `nil` when a Guard of your own returned only `false`. The player never
receives it.

The handler may yield (a DataStore call, `task.wait`). It then goes on later in a thread of its own. Signet does not
wait for it, so the rest of the frame that struck, and the frames after it, reach their listeners while it waits.
Anything that must happen before that (a `Net.Server.Flag`, a mark your listeners check) belongs before the first
yield. `Net.Stop` does not wait for it either: it can resume after the runtime stopped.

Each violation has a severity, worth points toward quarantine:

| Severity | Points | Examples | Can an honest client produce it? |
|---|---|---|---|
| `Info` | 0 | a failed Guard (by default), `Flag(..., "Info")` | yes, under lag |
| `Low` | 1 | over a rate for long (events, calls or datagrams above twice their rate for 5 s, or a flood of reliable frames: `EventRate`, `RpcRate`, `FrameRate`), a frame too large or a malformed handshake (`Oversize`, `Hello`), an Instance policy, Instance swaps detected in 3 distinct seconds within 30 s (`RefMismatch`), a real ticket of another player or scope (`Ticket`) | rarely (lag bursts, races, a ticket your game sent to the wrong player); `Oversize` and `Hello` never |
| `High` | 8 | MAC failure, replay, unknown id, out-of-range or non-finite value, bad string, a made-up ticket (`Ticket`) | **no** |
| `Critical` | 32 | a client firing on a server-only lane, a frame sealed with the decoy key (`DecoyKey`), a fire of a [decoy member](#decoy-members) (`Decoy`) | **never** |

A player is quarantined at 32 points: four highs, one critical, or a high plus lows. **Lows alone can never
quarantine**: they cap at 24 and decay by one every 10 s.

- No Signet client sends a frame above the size limits (`Oversize`) or a malformed handshake (`Hello`). A stray one
  is a low, but every fifth separate second that brings one counts as a high. A client that floods the server with
  them is quarantined after about 15 seconds, and one that sends a single one every minute after the twentieth.
- Race-class drops (an Instance that streamed out or was destroyed in flight, an enum item from a newer engine) are
  never strikes.
- Binding-tag mismatches, a swap or an Instance renamed or reparented in flight alike, are a Low `RefMismatch` once
  they fall in 3 distinct seconds within 30 s. A field whose Instances the game renames while players send them can
  turn the tag off with `t.Ref(..., { Bind = false })`.
- Reliable frames above their rate first wait in the player's backlog (600 frames). Those that a full backlog loses
  earn `FrameRate` once they are more than an unmodified client can have sent, counting 30 seconds of its frames that a
  bad line held back. At 20 times the rate that takes about 4 seconds, at three times a minute.
- Reports are folded to one per second per player and kind.

`Server.Policy` decides what quarantine does:

| `Server.Policy` | Behavior |
|---|---|
| `"Report"` | hooks and stats only; the cryptographic kinds (Mac, Replay, BadKey, Tripwire, DecoyKey) and Decoy still quarantine |
| `"Quarantine"` (default) | inbound traffic from the player is dropped for the rest of the session; server-to-client traffic keeps flowing and `Net.Client.OnQuarantined` fires so an honest client can say "connection problem, please rejoin" |
| `"Kick"` | opt-in: quarantine, then kick with `Server.KickMessage` |

Signet **never bans**, and never kicks unless you opt in (`Policy = "Kick"`, or `KickOnTimeout = true` for handshakes
that time out). `Net.Server.Unquarantine(player)` resets the score and re-keys the session. A quarantined player's
frames are dropped unread, but the engine still delivers them: only a kick ends a flood.

### Players who rejoin

A player who leaves and joins again starts fresh: no score, no quarantine and every rate limit full. If your game wants
to remember, store the UserId when a report says `Quarantined`, and flag the player when they return:

```lua
-- ServerScriptService/Offenders.server.luau
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)

local WEEK = 7 * 24 * 3600
local offenders = DataStoreService:GetDataStore("Offenders")

Net.Server.OnViolation(function(player, violation)
	if violation.Quarantined then
		pcall(function()
			offenders:SetAsync(tostring(player.UserId), os.time())
		end)
	end
end)

local function onJoin(player: Player)
	local ok, at = pcall(function()
		return offenders:GetAsync(tostring(player.UserId))
	end)
	if ok and type(at) == "number" and os.time() - at < WEEK then
		Net.Server.Flag(player, "quarantined in the last week", "Critical")
	end
end

Players.PlayerAdded:Connect(onJoin)
for _, player in Players:GetPlayers() do
	task.spawn(onJoin, player)
end
```

The `Critical` flag quarantines them again at once, and with that the week starts anew. (Under `Policy = "Report"` it
only reports.) For the same reason, a long cooldown ("one claim every ten minutes") belongs in your own data by UserId,
not in a `RateLimit`: a rejoin refills that.

## Keys on the client

The client holds its session keys, and an exploiter can read anything on their own client. Signet turns the lazy
version of that into a detection.

The client-to-server keys that Signet's client state shows are **decoys**, derived one way from the real keys. The
real keys stay inside Signet's frame code and sign the client's own frames as before. An honest client never signs
with a decoy. So when a frame sealed with one arrives (a script copied the key out of the client and sealed frames by
hand), the server reports a `Critical` `DecoyKey` violation and quarantines the player at once, under every policy.

It is a tripwire, not a wall. The real keys are still in the client's memory, and an exploiter who finds them, or who
makes Signet's own code seal for them, sends frames no server can tell from the honest client's (that is T3 above).
Server-to-client and broadcast keys (they sign only with `ServerToClient = "Signed"`) are not decoys: forging frames
to yourself gains nothing.

`Net._Internal`, the undocumented seam SignetTest and the CLI use, is `nil` on a live client (a published game,
outside Studio), so the one-line path from the package to its runtime is gone there. Studio (Team Test included)
and servers keep it. It hides nothing from code running on the client: requiring Signet's modules directly or
walking the client's memory still reaches the runtime, which is why the decoy key exists.

## Decoy members

A T2 exploit script `require`s your shared definitions and calls whatever looks valuable. You can turn that into a
detection. Next to the real members, define one that nothing in your game ever fires:

```lua
-- ReplicatedStorage/Shared/Net/Admin.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Admin", {
	Report = Net.ToServer({ userId = t.UserId, reason = t.String(200) }), -- real: the report button fires it
	GiveCash = Net.ToServer({ amount = t.U32 }), -- a decoy: no client code fires it
	SetRank = Net.Call({ userId = t.UserId, rank = t.U8 }, t.Bool), -- a decoy call
})
```

Then mark it as a decoy from a server script:

```lua
-- ServerScriptService/Decoys.server.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)

require(ReplicatedStorage.Shared.Net.Admin) -- registers the define on the server, which arms its decoys
Net.Server.MarkDecoy("Admin.GiveCash")
Net.Server.MarkDecoy("Admin.SetRank")

Net.Server.OnViolation(function(player, violation)
	if violation.Kind == "Decoy" then
		AntiCheat.Report(player, `fired the decoy {violation.Event}`) -- already quarantined
	end
end)
```

- **One fire is enough.** Any record of a decoy from a client is a `Critical` `Decoy` violation (its `Event` is the
  member's full name), and the player is quarantined at once under every policy, `"Report"` included (`"Kick"`
  kicks). Nothing runs: no Guard, `Net.Use` hook, listener or handler sees it, and a decoy call is never answered.
  It is checked before rate limits, so a tight `RateLimit` cannot hide it. `Net.Stats().Security.Decoys` counts it.
- **Clients cannot tell.** The mark lives on the server only: the handshake, the wire ids, the faces and the types
  of a decoy are exactly those of an ordinary member. Keep the marks in server-only code (a server `Script`, or a
  module under `ServerScriptService`); a mark in a module clients can read gives the decoy away.
- **What can be a decoy.** `MarkDecoy` takes the member's full name (`"Admin.GiveCash"`, or `"Admin.Shop.Buy"` for
  a nested member). The member must be one a client can send (`ToServer`, `Duplex` or `Call`; not `ToClient`,
  `Value` or `CallClient`) of a define every client sees (not `Audience = "Granted"`: an ungranted client never
  sees it, so it baits no one), with no listener, Guard or handler. Anything else raises on your line, and so do
  `On`, `Once`, `Wait`, `Guard`, `Iter` and `Handle` on a decoy's server face. The server can still fire a
  `Duplex` decoy to clients: only its client-to-server half is bait.
- **A server script must require the define.** A decoy is armed once its define is registered on the server, and
  the server registers a define when a server script requires its module (the script above does). `MarkDecoy` may
  run before or after that require: an earlier mark waits for the define and is checked when it registers (a
  member the define cannot use as a decoy raises then, after the define's other marks are applied). Until the
  define registers, its name in the path cannot be checked. A mistyped define name, or a define no server script
  requires, arms nothing, so a mark whose define is still not registered 10 s later logs `DEFINE_NOT_REGISTERED`
  (once, with a did-you-mean).
- **Never fire a decoy from client code**, not even from a debug button. There is no exemption for honest players:
  a client of yours that fires one is quarantined like an exploiter.
- **A tripwire, not a wall.** It catches scripts that fire what they find in your definitions. An attacker who
  first reads your client code sees that nothing fires `GiveCash` and leaves it alone; server-side validation
  (Guards and server authority) is still what protects the game.

## Tickets: a one-time permission

Some actions are only valid after the server said so: opening the chest it just showed, claiming the reward of a
finished round. A **ticket** is that permission as an 8-byte value. The server makes one for one player and one
**scope** (a name you choose), sends it to that player, and gets it back with the action:

```lua
-- ReplicatedStorage/Shared/Net/Loot.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Loot", {
	ChestFound = Net.ToClient({ chest = t.U16, ticket = t.Ticket("OpenChest") }),
	OpenChest = Net.ToServer({ ticket = t.Ticket("OpenChest") }, { RateLimit = "Action" }),
})
```

```lua
-- Server: the loot is decided and kept here; the client only ever holds the ticket
local function showChest(player: Player, chest: { Id: number }, loot: { string })
	local ticket = Net.Server.Issue(player, "OpenChest", { chest = chest.Id, loot = loot }, { Expires = 30 })
	Loot.Server.ChestFound.Fire(player, { chest = chest.Id, ticket = ticket })
end

Loot.Server.OpenChest.On(function(player, message)
	local bound: any = Net.Server.TicketData(message.ticket)
	if bound ~= nil then
		Inventory.Give(player, bound.loot)
	end
end)
```

Your listener runs only when the ticket is one the server issued to that player for that scope and still has a use
left. Anything else is dropped before middleware, Guards and listeners:

| What arrives | Counted as | Strike |
|---|---|---|
| a made-up ticket | `TicketInvalid` | `Ticket`, High |
| another player's ticket, or one of another scope | `TicketInvalid` | `Ticket`, Low: your own code can cause it. A `TICKET_FOREIGN` line says what is wrong |
| a ticket already used up (a double click is honest) | `TicketReused` | none, reported as Info |
| an expired or voided ticket, or one the server has forgotten | `TicketExpired` | none |

- **`Expires`** is 60 s by default and **`Uses`** 1. A joining or slow client needs time to answer: give a ticket at
  least as long as the player may take.
- **A refused action does not use the ticket up.** When a `Net.Use` hook or a Guard refuses the event, or a call is
  answered `Busy`, the player gets that use back: whoever stood two studs too far steps closer and opens the chest.
  A second try that arrives in the same frame is too early and counts as `TicketReused`.
- **`TicketData`** returns what you bound to the ticket: `nil` until it is redeemed the first time, and `nil` again
  once the player has left or the server has forgotten the ticket. A Guard can already ask it, for instance to check
  the distance to the chest the ticket stands for.
- **`Net.Server.Void(ticket)`** withdraws one, for a chest someone else emptied. It returns whether the ticket could
  still have been used.
- The server remembers up to 256 tickets for each player. When you issue another, it forgets those that expired more
  than 60 s ago; if 256 are left, the spent, voided and expired ones, and if all can still be used, the oldest.
- The scope is checked where you issue: a name no define declares raises on your line.
- A ticket is good only on the server that issued it: do not carry one through a teleport.
- Send a ticket with `Fire`, to its one player. The same ticket in a `FireAll` reaches players it was not made for,
  and theirs are refused, with a low strike each.

## The crypto, briefly

You do not need this section to use Signet. It is here for reviewers who want to know what runs under the hood.

- **Handshake:** one round trip. X25519 key agreement, a 102-byte transcript (protocol, profile, UserId, both
  public keys, both nonces) hashed with keyed BLAKE2s into a master secret, then one HChaCha20 subkey per
  direction and lane. The server rejects a non-canonical X25519 public key before any curve work (an honest
  client only ever sends canonical keys) and an all-zero shared secret. The server's reply (the limits and the
  player's manifest) is signed like a frame (always with Poly1305), so the client proves its keys and the adopted
  profile before it sends anything. A device too slow for X25519 (a projected key generation over 2 s), or whose
  self-test or handshake finds X25519, the MAC or the cipher broken, uses `KeyExchange = "ServerRandom"`: no key
  agreement, the server sends the shared secret in the clear inside the Welcome, so on that device the keys stop
  only tools that cannot read remote traffic.
- **Frames:** a tag (4 bytes, 8 optional) over the plaintext payload (client-to-server frames; server-to-client
  frames too with `ServerToClient = "Signed"`). Poly1305 is keyed per frame by a part of a ChaCha8 block of the lane
  key that no other frame uses. A 4-byte tag needs 20 bytes, so one block keys three frames: the nonce holds the lane
  and the full sequence number divided by three (rounded down), and the remainder names the frame's 20 bytes. An
  8-byte tag takes 32 bytes, so there a block keys two frames. The tag covers the RFC 8439 AEAD layout, without the
  encryption. The Blake3 tag takes two calls of the engine's Blake3: one over the whole frame (its tag
  field zero), then one over a per-lane key (HChaCha20 of the lane key), the full sequence number, the lane and
  that first digest; the tag is the start of the second digest. Replays are rejected before the MAC is even
  computed. Wire ids are salted per session, so captured ids mean nothing elsewhere.
- **Broadcasts:** one group key per epoch, rotated every 300 s and on demand (`Net.Server.RotateGroupKey()`; Mode
  `"Off"` has no key and rotates none).
- **Float-robust kernels:** every crypto kernel Signet ships computes with exact integers only (every
  intermediate below 2^53), so results are identical under any floating-point rounding mode, fused multiply-add,
  denormal flushing, interpreter or native code generation. Some devices (reported on Apple and Android clients)
  produce different floating-point results than desktops, and Luau crypto that depends on exact float behavior
  fails there. On top of that, every client and server runs a **startup self-test** (known-answer tests) before
  the handshake; an honest device that fails it is never struck: it reports the failure, falls back safely, and
  the server counts it in stats. The engine's Blake3 is native code, not Signet's; it passes its own known-answer
  test on each client and server before Signet uses it, on a frame-sized input and on a 31 KB one, so the
  multi-chunk path every frame above 1 KB takes is checked too.

## Disclosure

Found a vulnerability? Report it privately as described in [`SECURITY.md`](../../SECURITY.md) (GitHub's private
vulnerability reporting). Security fixes ship as same-day patch releases, marked **security** in
[`CHANGELOG.md`](../../CHANGELOG.md).
