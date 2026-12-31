# Frequently Asked Questions

These are the questions people ask most about Signet. If yours is not here, the [guide](index.md) covers each topic in
depth.

### Does Signet encrypt traffic?

No, it signs it. *The client is the attacker's computer. Signing stops generic tools and replays; only
server-side validation protects your game.*

Encryption would only hide traffic from the player's own client, which holds the keys and can read every value
anyway. Signing defeats copy-and-replay, edited buffers and
forged frames from tools that bypass Signet, and injected fake server events on the client.

Someone who `require`s your define module and calls `Hit.Fire(...)` sends perfectly valid, correctly signed traffic;
only schema validation, rate limits, Guards and server authority stop that. See [Security](security.md).

### Why no IDL or build step?

Definitions are plain Luau values. An edit takes effect on the next Play, and nothing generated is ever required to
run. Needing an IDL compile step is the top reason teams leave IDL-based libraries. The optional
[CLI](cli.md) exists for CI and for teams that want generated static types.

### Why the new type solver?

Signet infers every face's types from your schemas with type functions, which only the new solver runs. Strict
places stay on the old solver unless they opt in, and nonstrict scripts report nothing. If you cannot switch,
generate static aliases with `signet types --luau` (both solvers) or type the package as `any`
(`local Net: any = require(Packages.Signet)`).

### My handshake timed out. Did Signet kick the player?

No. **Handshake timeouts never kick by default.** After `HelloTimeout` (60 s) Signet calls
`Net.Server.OnHandshakeFailed(player, "HelloTimeout")` once and logs one line; the session is kept, and the client
keeps retrying about every 10 s. Slow phones and long loading screens are legitimate.

If you want a kick, set `Server.KickOnTimeout = true` in `SignetConfig`. Signet also never kicks on violations unless
you choose `Server.Policy = "Kick"`, and it never bans.

The line says what the server saw. A client that sent nothing is logged at `Info` (shown in Studio, and to `Net.OnLog`
sinks): its scripts start only after the whole place has replicated, so on a slow phone or connection the first Hello
can come well after 60 s. `Net.Stats().Security.HelloTimeouts` counts these players and `HelloLate` those of them that
became ready afterwards; the difference left before they finished loading. A client whose Hellos arrived and were
refused is a `Warn` that names the reason (`Crypto`, `Version`, ...): that player has no networking. `OnHandshakeFailed`
gets the same reason as its `detail` ([Diagnostics](diagnostics.md#handshake-failures-on-a-live-server)).

### Why can some phones fail other networking libraries' crypto but not Signet's?

Some devices (reports exist for Apple and Android clients) produce slightly different floating-point results than
desktops, and Luau crypto that relies on exact float behavior for large intermediate values then computes wrong
tags.

Signet's crypto kernels use **exact integer arithmetic only**: every intermediate value stays below 2^53, so the
result is the same under any rounding mode, fused multiply-add, denormal flushing, interpreter or native code.

Every client and server also runs a quick known-answer self-test before the handshake; a device that fails it is
never treated as a cheater: it reports the failure, falls back safely, and the server counts it. The Blake3 tag on
broadcasts and large frames comes from the engine itself (EncodingService), and it passes the same kind of test on
every device before Signet uses it.

### What happens if I fire before the player is ready?

Reliable events wait in a bounded startup queue and are delivered, in order, when the handshake completes.
Unreliable and Latest events fired before then are dropped and counted (a stale position is worthless). Requiring
defines in any order, on either realm, at any time is fine.

### Can a `t.Wrap` converter or a `t.Custom` writer fire another event?

Yes, to any player and on any lane, including the one being sent to. The nested send finishes first, so its
record arrives before the record being encoded; both arrive, and the nested one is kept when the outer value then
fails or a `Net.Use` hook vetoes it. A `Net.Use` outbound hook that fires behaves the same way.

Keep converters cheap and never yield in them (a send whose converter waits is abandoned and fails). A converter also
runs again when a failing value is explained; what it fires then is skipped, so nothing is sent twice. Sends nested more
than 16 deep are refused, so a converter that fires itself stops with an error instead of recursing. `Net.Flush()`
called from a converter flushes at the next Heartbeat.

### Why `net.Hit.Fire(x)` and not `net.Hit:Fire(x)`?

Definitions use dot calls; objects (connections, groups, tokens) use colon calls, like Roblox. The colon form on a
face is an argument-count error under `--!strict` and throws a message telling you to use `.` at runtime.

### Why is everything PascalCase?

Signet follows Roblox's and Scribe's style for everything it defines: functions, option keys, enum values and the
fields of tables it produces (`result.Ok`, `violation.Kind`). Your own names (schema fields, events, enum members)
are never changed. Log codes stay `UPPER_SNAKE`.

### How can my library ask whether Signet has a function?

With `rawget`. A name that `Net` does not have raises and says what to use instead, so `if Net.Something then` raises too:

```lua
if rawget(Net :: any, "Near") ~= nil then
	-- this version has Net.Near
end
```

`Net.Version` is the package's version, as text.

### Can I use Signet from Actors?

Yes, for sending events. An Actor runs in its own Luau VM with its own copy of Signet, and that copy stays inert:
it connects no remote, starts no handshake and logs no `NO_BOOT` or `SECOND_COPY`. Its `Fire`, `FireAll`,
`FireAllEach`, `FireList`, `FireExcept` and `FireGroup` cross the Actor bridge to the main VM, from the serial or
the parallel phase ([Actors](actors.md)).

Listening, calls and values stay on the main VM: `On`, `Guard`, `Invoke`, `Handle`, `Net.Value` and the functions of
`Net.Server` and `Net.Client` fail with a clear error inside an Actor. Outbound `Net.Use` hooks run in the VM that makes
the send, so a hook that must see an Actor's sends is registered in the Actor.

### Can I run Signet next to my old networking library?

Yes. The two use different remotes and do not see each other, so you can move one event at a time: define it in
Signet, change its call sites to the new face (`Fire`, `On`, `Invoke`), and delete the old remote. For a game on plain
`RemoteEvent`s, [Migrating from RemoteEvents](migration/remote-events.md) shows what each line becomes.

Signet has no wrapper that imitates another library's API; `signet convert` writes the defines from Blink, Zap, ByteNet,
QuickNet or Packet definitions and lists what to check (the migration pages for [Blink](migration/blink.md),
[Zap](migration/zap.md), [ByteNet](migration/bytenet.md), [QuickNet](migration/quicknet.md) and
[Packet](migration/packet.md)).

### Can I persist Signet bytes or send them between servers?

Not the frames: they change with the protocol version and are sealed per session. Values, yes:
[`Net.Encode` and `Net.Decode`](types.md#values-as-bytes-netencode-and-netdecode) write a schema's value as bytes
for a DataStore, MessagingService, a MemoryStore or an Actor message, and refuse bytes another schema wrote. Raising a
limit keeps them readable ([changing a saved schema](types.md#changing-a-saved-schema)).

### How big is Signet's overhead?

About 6 bytes of signature and sequence number per frame a client sends (one frame per player per Heartbeat, not
per event; a message past 64 KB takes several).

The server's frames carry no signature by default: nothing on its
reliable frames but an epoch byte on the broadcast ones, and a 2-byte sequence number on its datagrams; the opt-in
[`ServerToClient = "Signed"`](security.md#signed-server-to-client-frames-opt-in) adds 5 bytes to each reliable frame
and 4 to each datagram.

Then each event costs 1 byte of id (2 once a server's defines outgrow its shared pool of 127 ids,
whose last 32 go to `Hot` members), and nothing per struct field. Frames are plaintext, so the engine's zstd
still compresses them. The [types and byte costs](reference/types-and-byte-costs.md) page lists every codec.
