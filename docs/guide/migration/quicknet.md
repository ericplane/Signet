# Migrating from QuickNet

This page shows you how to move a QuickNet project to Signet. QuickNet and Signet both describe each event's values once
and share them between the server and the client; Signet adds signed frames (no replays or forged packets), validation
of every value, calls with timeouts and disconnect-safe semantics. The [CLI](../cli.md#convert) converts a QuickNet
0.4.0-beta definition module in one command:

```sh
signet convert --from quicknet src/shared/Net.luau --scan src --out src/shared/Net
```

## How the converter works

The converter runs your module with a recording stand-in for QuickNet (as `--from bytenet` does: your own code, run
locally), so loops and helper functions in it work.

The keys of the table the module returns name the definitions, and nested tables become Signet namespaces. An event
it does not return under a string key keeps its register name (a report line).

QuickNet events go both ways, so the direction of each comes from your sources:

- `.OnServerEvent` or `:FireServer(` only: `Net.ToServer`.
- `.OnClientEvent` or `:FireClient(`, `:FireClients(`, `:FireAllClients(` or `:FireAllExcept(` only:
  `Net.ToClient`.
- Both or neither: `Net.Duplex`, a report line.

An event with `:Response(...)` becomes a `Net.Call`. `:Unreliable()`, `:SetResponseTimeout(s)` (at most 60 s) and
`:SetRateLimit(max, seconds)` carry over (Signet refills a limit steadily, QuickNet once per window).

QuickNet's `StringLong`, `Buffer`, `{ T }` and `{ [K] = V }` have no bound of their own, so each gets one
(`t.String(16384)`, `t.Buffer(1024)`, `t.Array(T, 256)`, `t.Map(K, V, 64)`), written out and named in
`<name>.migration.md`: raise the ones your game needs.

A type Signet's `t` has no codec for (`EnumItem` without its enum, `Region3`, `PhysicalProperties`, `Font`,
`custom(...)`) becomes `t.Unknown(1024)` without `AllowUnknown` and a report line naming it, so Net.Define refuses it
from the client until you write its codec ([your own class](../types.md#escape-hatches)).

The report also states each event's worst-case payload bytes in QuickNet and in Signet at the same bounds; for the
bench's definitions (`bench/src/Adapters/QuickNet.luau`):

| Event | QuickNet | Signet |
|---|---|---|
| `Entities` (256 entity states) | 6,402 B | 5,506 B |
| `Bools` (256 booleans) | 34 B | 34 B |
| `Hit` (an Instance, two vectors, a u8; client to server) | 25 B | 27 B |
| `Records` (256 keyed records) | 1,538 B | 1,314 B |

## Mapping

The table below is the mapping it applies, for porting by hand.

| QuickNet 0.4 | Signet | Notes |
|---|---|---|
| `QuickNet:register("Hit", D.Instance, D.NumberU8)` | `Net.ToServerArgs(function(target: Instance, damage: number) end)(t.AnyInstance, t.U8)` | pick a direction; `Net.Duplex` when both |
| `QuickNet:register("Buy", D.NumberU16):Response(D.Boolean)` | `Net.Call(t.U16, t.Bool)` | |
| `:Unreliable()` | `{ Delivery = "Unreliable" }` | or `"Latest"` for state |
| `:SetRateLimit(max, seconds)` | `{ RateLimit = { PerSecond = max / seconds, Burst = max } }` | or a preset (`"Action"`, ...) |
| `:SetResponseTimeout(s)` | `{ Timeout = s }` | at most 60 s |
| `NumberU8` / `NumberI16` / `NumberF32` / `NumberU4` | `t.U8` / `t.I16` / `t.F32` / `t.Int(0, 15)` | |
| `Boolean` | `t.Bool` | 1 bit |
| `String` (u8 length) / `StringLong` / `Buffer` | `t.String(255)` / `t.String(max)` / `t.Buffer(max)` | give a max |
| `Vector3F32` / `Vector3F16` / `Vector3I16` | `t.Vector3()` / `t.Vector3(t.F16)` / `t.Vector3(t.I16)` | |
| `Vector3FX16` / `Vector3FX8` | `t.Vector3(t.Float(-327.68, 327.67, 0.01))` / `t.Vector3(t.Float(-12.8, 12.7, 0.1))` | the same bytes, range-checked |
| `CFrameF32` (24) | `t.CFrame()` (13 or 19) | `{ Rotation = "Exact" }` for 48 B exact |
| `CFrameF32Aligned` (13) | `t.CFrame({ Rotation = "Aligned" })` (13) | refuses a rotation that is not axis-aligned |
| `CFrameF32FX16` (18) | `t.CFrame({ Rotation = "Quat" })` (18) | |
| `CFrameF16` (12) | `t.CFrame({ Rotation = "Quat", Bits = 12, Position = t.F16 })` (11) | |
| `CFrameFX16` / `CFrameI16FX16` (12) | `t.CFrame({ Rotation = "Quat", Position = t.Float(-327.68, 327.67, 0.01) })` / `Position = t.I16` (12) | |
| `CFrameFX8` (6) | `t.CFrame({ Rotation = "Quat", Bits = 8, Position = t.Float(-12.8, 12.7, 0.1) })` (7) | |
| `Instance` / `Player` | `t.Instance.Class` / `t.Player` | IsA-checked |
| `DateTime32` / `DateTime64` | `t.DateTime` | milliseconds, 6 B |
| `EnumItem` | `t.EnumItem.Material` | one codec per enum; no `addEnumItems` |
| `TweenInfo` / `Rect` / `Ray` | `t.TweenInfo` / `t.Rect` / `t.Ray` | |
| `optional(T)` | `t.Optional(T)` | |
| `union(A, B)` / `unionMany(A, B, C)` | `t.Either(A, B)` / `t.Either(A, t.Either(B, C))` | told apart by type, as in QuickNet |
| `literal("Solo", "Duo")` | `t.Literal("Solo", "Duo")` | |
| `{ T }` / `{ [K] = V }` | `t.Array(T, max)` / `t.Map(K, V, max)` | |
| `{ T, T }` / `{ a = T, b = U }` | `t.Array(T, 2, { Min = 2 })` / `{ a = T, b = U }` | |
| `Any` | `t.Unknown()` | client-to-server needs `AllowUnknown = true` |
| `event:FireServer(...)` | `net.X.Fire(...)` | |
| `event:FireClient(player, ...)` / `:FireClients(players, ...)` | `net.X.Fire(player, ...)` / `net.X.FireList(players, ...)` | |
| `event:FireAllClients(...)` / `:FireAllExcept(player, ...)` | `net.X.FireAll(...)` / `net.X.FireExcept(player, ...)` | |
| `event.OnServerEvent:Connect(fn)` / `event.OnClientEvent:Connect(fn)` | `net.X.On(fn)` | the player comes first on the server, as in QuickNet |
| `fn.OnServerInvoke = handler` / `fn:InvokeServer(...)` | `net.X.Handle(handler)` / `net.X.Invoke(...)` | `Try` returns a result instead of raising |

## What changes in behavior

- Values that do not match the schema are rejected (a fixed-point value out of its range, a fractional `I16`, a
  string longer than its max), where QuickNet wrapped or truncated them silently.
- Every client-reachable event has a rate limit (a per-player bucket instead of QuickNet's fixed window).
- Unreliable events that cannot fit one datagram are a definition error instead of a dropped message.
- A call that times out fails with `"Timeout"` rather than returning nothing.
