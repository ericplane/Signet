# Migrating from Blink

This page shows you how to move a Blink project to Signet: convert your `.blink` file, check the mapping, and
update your call sites. Blink compiles an IDL into modules; Signet's define modules are plain Luau, so there is no
build step after the move.

> [!NOTE]
> **The tuple form, first**
> Blink payloads such as `Data: (u8, vector)` are positional. Signet's equivalent, the curried tuple form, keeps
> positional arguments with names, but it has limits: at most **8 arguments** (7 for calls), **4 solver units** per
> tuple member (a define should stay under 150 units: structs + 4 x tuples), and on the server the listener shows
> `player, a1, a2`-style names only where your signature names them. Struct payloads (`Data: struct { ... }`) are
> the better default: 1 unit, names on every face, and validation messages that name the field.

## Convert

Run the converter on your Blink file:

```sh
signet convert --from blink net/Game.blink --scan src --out src/shared/Net
```

This writes `Game.luau` (a Signet define module) and `Game.migration.md` (a checklist).

Tuple payloads become curried tuple definitions named after the parameters of **your own**
`.On(function(player, ...))` handlers found under `--scan`. Where none is found, the arguments are called
`arg1..argN` and the report says so. `--struct` emits struct payloads instead.

## Mapping

The converter applies this mapping. Use it when you port by hand:

| Blink | Signet | Notes |
|---|---|---|
| `u8` .. `u32`, `i8` .. `i32` | `t.U8` .. `t.U32`, `t.I8` .. `t.I32` | |
| `u8(0..100)` | `t.Int(0, 100)` | width of the range |
| `f32(0..1)` | `t.Float(0, 1)` | quantize with a step: `t.Float(0, 1, 1 / 255)` is 1 byte |
| `f16`, `f64` | `t.F16`, `t.F64` | |
| `boolean` | `t.Bool` | 1 bit in the struct header |
| `string(..32)`, `string(1..32)` | `t.String(32)`, `t.String(32, { Min = 1 })` | |
| `buffer(..64)` | `t.Buffer(64)` | |
| `vector`, `vector(i16)` | `t.Vector3()`, `t.Vector3(t.I16)` | |
| `CFrame` | `t.CFrame()` | quantized rotation (13 or 19 B); `{ Rotation = "Exact" }` for 48 B exact |
| `AlignedCFrame` | `t.CFrame({ Rotation = "Aligned" })` | 13 B |
| `Color3`, `DateTime`, `BrickColor` | `t.Color3`, `t.DateTime`, `t.BrickColor` | |
| `Instance`, `Instance(BasePart)` | `t.AnyInstance`, `t.Instance.BasePart` | IsA-checked; client-to-server refs carry a binding tag |
| `unknown` | `t.Unknown()` | forbidden client-to-server unless `AllowUnknown = true` |
| `T?` | `t.Optional(T)` | |
| `T[..8]`, `T[2..8]`, `T[8]`, `T[]` | `t.Array(T, 8)`, `t.Array(T, 8, { Min = 2 })`, `t.Array(T, 8, { Min = 8 })`, `t.Array(T)` | no max means 256 |
| `enum { A, B }` | `t.Enum("A", "B")` | |
| `enum Name = "Tag" { A { ... } }` | `t.Variant({ A = { ... } })` | values are `{ Type = "A", Value = { ... } }` instead of Blink's flat `{ Tag = "A", ... }` |
| `struct { ... }` | `{ ... }` | sorted on the wire, no names |
| `map { [K]: V }` | `t.Map(K, V)` | Blink maps are unbounded; Signet defaults to 64 entries, so give a max |
| `set { A, B }` | `{ A = t.Bool, B = t.Bool }` | Blink's value is a table of named flags; send every flag (a report line) |
| `type X = ...` | `local X = ...` | a local in the define module |
| `scope X { ... }` | `X = { ... }` | a namespace |
| `event { From: Client }` | `Net.ToServer` | |
| `event { From: Server }` | `Net.ToClient` | |
| `Type: Unreliable` | `{ Delivery = "Unreliable" }` | consider `"Latest"` for state |
| `Call: Polling` | `Net.Iter(face)` | |
| `function { Data, Return }` | `Net.Call(request, response)` | a tuple `Return` becomes a struct `{ Value1, ... }` |

## Call sites

Most call sites keep their shape:

| Blink | Signet |
|---|---|
| `Blink.Hit.Fire(target, damage)` (client) | `net.Hit.Fire(target, damage)` (tuple) or `net.Hit.Fire({ target = target, damage = damage })` |
| `Blink.Hit.On(function(player, target, damage) end)` | `net.Hit.On(function(player, target, damage) end)` |
| `Blink.Score.Fire(player, 10)` (server) | `net.Score.Fire(player, 10)` |
| `Blink.Score.FireAll(10)` | `net.Score.FireAll(10)` |
| `Blink.Buy.Invoke(item, qty)` | `net.Buy.Invoke(item, qty)` (raises on transport failure) or `net.Buy.Try(...)` |
| `for _, player, a in Blink.Polled.Iter() do` | `for _, player, a in Net.Iter(net.Polled) do` |

## What you gain

- Every event is sealed and replay-protected.
- Inbound values are validated against the schema before your handler runs (including finite floats and string
  bounds).
- Every client-reachable event is rate-limited.
- Calls time out and report why.
- There is no build step.
