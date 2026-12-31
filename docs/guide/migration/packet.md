# Migrating from Packet

This page shows you how to move a Packet project to Signet: convert your packet module, check the mapping, and
update your call sites.

> [!NOTE]
> **The tuple form, first**
> Packet packets are positional (`Packet("Hit", Packet.Instance, Packet.NumberU16)` with `(player, a, b)`
> handlers). Signet's curried tuple form keeps that shape, but with limits: at most **8 arguments** (7 for calls),
> **4 solver units** per tuple member (keep a define under 150 units: structs + 4 x tuples), and server callbacks
> only show the names your signature gives. Struct payloads are the better default: 1 unit, names on every face,
> and validation messages that name the field.

## Convert

Run the converter on your packet module:

```sh
signet convert --from packet src/shared/Packets.luau --scan src --out src/shared/Net
```

Packet definitions are runtime Luau, so the converter **runs** your module with a recording shim in place of
Packet. Every `Packet(name, ...)` call is recorded with its types, and `:Response(...)` makes it a call.

Packet does not say which way a packet travels, so the converter reads your code under `--scan`:

| Found | Becomes |
|---|---|
| `X.OnServerEvent:Connect(...)` | `Net.ToServer` |
| `X.OnClientEvent:Connect(...)` | `Net.ToClient` |
| both, or neither | `Net.Duplex` (the report asks you to pick) |
| `:Response(...)` + `X.OnServerInvoke = ...` | `Net.Call` |
| `:Response(...)` + `X.OnClientInvoke = ...` | `Net.CallClient` |

Parameter names come from those handlers (`function(player, target, damage)`). The report
(`Packets.migration.md`) lists every lossy mapping and every rate limit to confirm.

> [!TIP]
> **Pick a delivery mode**
> Packet sends everything reliably: move per-frame state to `Delivery = "Latest"` and one-shot effects to
> `"Unreliable"`.

## Mapping

The converter applies this mapping. Use it when you port by hand:

| Packet | Signet | Bytes |
|---|---|---|
| `NumberU8` / `NumberS16` | `t.U8` / `t.I16` (or `t.Int(0, 100)` for a range) | 1 / 2 |
| `NumberF16` / `NumberF24` | `t.F16` / `t.F24` | 2 / 3 |
| `Vector3S16` / `Vector3F24` | `t.Vector3(t.I16)` / `t.Vector3(t.F24)` | 6 / 9 |
| `CFrameF24U8` (12) | `t.CFrame({ Rotation = "Quat", Bits = 10, Position = t.F24 })` | 13 |
| `CFrameF32U16` (18) | `t.CFrame({ Rotation = "Quat" })` | 18 |
| `Boolean8` / `Boolean1` | `t.Bool` (packed into the header) | 1 bit |
| `String` (255 hard cap) | `t.String(n)`, any n | varint + n |
| `StringLong`, `BufferLong` | `t.String(n)`, `t.Buffer(n)` | client-to-server above 16 KB needs `RateLimit = "Upload"` |
| `Characters` | `t.String(n, { Compact = true })` | 1 + 6 bits a character; any other text goes as it is |
| `{ T }` | `t.Array(T, max)` | varint + n x T |
| `{ [K] = V }` | `t.Map(K, V, max)` | |
| `{ name = T }` | `{ name = T }` | header + fields |
| `Instance` (unchecked) | `t.Instance.Class` (IsA-checked) | 0 + ref |
| `Any` | `t.Unknown()` | forbidden client-to-server unless `AllowUnknown = true` |
| `Static1` | `t.Enum(...)` / `t.Literal(...)` | header bits |
| `EnumItem` | `t.EnumItem.<Name>` | 1 B below 128 |

## Call sites

Packet's colon calls become dot calls, and the server names its target:

| Packet | Signet |
|---|---|
| `Hit:Fire(target, damage)` (client) | `net.Hit.Fire(target, damage)`, a **dot** call |
| `Hit.OnServerEvent:Connect(function(player, target, damage) end)` | `net.Hit.On(function(player, target, damage) end)` |
| `Score:FireClient(player, 10)` | `net.Score.Fire(player, 10)` (server `Fire` always takes a player) |
| `Score:Fire(10)` on the server (meaning "everyone") | `net.Score.FireAll(10)` |
| `Buy:Fire(item)` returning a value | `net.Buy.Invoke(item)` or `net.Buy.Try(item)` |
| `Buy.OnServerInvoke = function(player, item) end` | `net.Buy.Handle(function(player, item) end)` |

## What you gain

Init order stops mattering: requiring the define in any order on either realm works, and events fired before the
player is ready wait in a bounded queue.
