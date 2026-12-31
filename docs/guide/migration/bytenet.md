# Migrating from ByteNet

This page shows you how to move a ByteNet project to Signet. ByteNet and Signet share the "no build step, inferred
types" idea; Signet adds signed frames (no replays or forged packets), validation, rate limits, calls and
disconnect-safe semantics. The [CLI](../cli.md#convert) converts a ByteNet 0.4.6 definition module in one command:

```sh
signet convert --from bytenet src/shared/Packets.luau --scan src --out src/shared/Net
```

## How the converter works

The converter runs your module with a recording stand-in for ByteNet (as `--from packet` does: your own code, run
locally), so loops and helper functions in it work.

ByteNet packets go both ways, so the direction of each comes from your sources:

- `.send(` only: `Net.ToServer`.
- `.sendTo(`, `.sendToAll(`, `.sendToList(` or `.sendToAllExcept(` only: `Net.ToClient`.
- Both or neither: `Net.Duplex`, a report line.

A namespace the module returns becomes the define's top level; namespaces returned in a table keep their keys as
Signet namespaces.

ByteNet's strings, buffers, arrays and maps have no bound (u16 lengths), so each gets Signet's default
(`t.String(256)`, `t.Buffer(1024)`, `t.Array(T, 256)`, `t.Map(K, V, 64)`), written out and named in
`<name>.migration.md`: raise the ones your game needs. Client-sent records are lowered further where Net.Define's
budgets require it (each step a report line).

The converter runs only the module you give it. A type it requires from another module (for example
`require(script.Parent.Types).Position`) becomes `t.Unknown(1024)` without `AllowUnknown` and a report line naming
it, so Net.Define refuses that packet from the client until you write its `t.*` codec.

The report also states each packet's worst-case payload bytes per event in ByteNet and in Signet at the same bounds;
for the bench's definitions (`bench/src/Adapters/ByteNet.luau`):

| Packet | ByteNet | Signet |
|---|---|---|
| `Entities` (256 entity states) | 7,938 B | 7,042 B |
| `Bools` (256 booleans) | 258 B | 34 B |
| `Hit` (an Instance, two vectors, a u8; client to server) | 26 B | 27 B |
| `Records` (256 keyed records) | 1,538 B | 1,314 B |

## Mapping

The table below is the mapping it applies, for porting by hand.

| ByteNet 0.4 | Signet | Notes |
|---|---|---|
| `ByteNet.defineNamespace("Combat", function() return { ... } end)` | `Net.Define("Combat", { ... })` | |
| `ByteNet.definePacket({ value = ByteNet.struct({ ... }) })` | `Net.ToServer({ ... })` / `Net.ToClient({ ... })` | pick a direction; `Net.Duplex` when both |
| `reliabilityType = "unreliable"` | `{ Delivery = "Unreliable" }` | or `"Latest"` for state |
| `uint8` / `int16` / `float32` | `t.U8` / `t.I16` / `t.F32` | |
| `bool` | `t.Bool` | 1 bit |
| `string` | `t.String(max)` | give a max |
| `vec3` (12) | `t.Vector3()` (12), or `t.Vector3(t.F16)` (6) | |
| `cframe` (24) | `t.CFrame()` (13 or 19) | `{ Rotation = "Exact" }` for 48 B exact |
| `inst` (unchecked) | `t.Instance.Class` | IsA-checked |
| `optional(T)` | `t.Optional(T)` | |
| `array(T)` | `t.Array(T, max)` | |
| `map(K, V)` | `t.Map(K, V, max)` | |
| `unknown` | `t.Unknown()` | client-to-server needs `AllowUnknown = true` |
| `packet.send(data)` (client) | `net.X.Fire(data)` | |
| `packet.sendTo(data, player)` | `net.X.Fire(player, data)` | the player comes first |
| `packet.sendToAll(data)` | `net.X.FireAll(data)` | |
| `packet.sendToAllExcept(data, player)` | `net.X.FireExcept(player, data)` | |
| `packet.listen(function(data, player) end)` | `net.X.On(function(player, data) end)` | the player comes first on the server |

## What changes in behavior

- Values that do not match the schema are rejected (a client can no longer send a NaN or a 100,000-element array).
- Every client-reachable event has a rate limit.
- Unreliable events that cannot fit one datagram are a definition error instead of silent loss.
- Calls (`Net.Call`) replace hand-rolled request/response pairs.
