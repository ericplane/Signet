# Migrating from Zap

This page shows you how to move a Zap project to Signet. Zap's model (an IDL compiled into server and client
modules) maps onto Signet's define modules one to one, and the [CLI](../cli.md#convert) converts a Zap 0.6 file in
one command:

```sh
signet convert --from zap net/net.zap --scan src --out src/shared/Net
```

It writes two files:

- `<name>.luau`: a define module that loads as written, with explicit bounds and Signet's default rate limits.
- `<name>.migration.md`: a checklist with one line for every lossy, invented or unbounded mapping and for every rate
  limit to confirm, plus each definition's worst-case payload bytes per event in Zap and in Signet.

For example, for the bench's own files (`bench/idl/*.zap`, all of which convert):

| Definition | Zap | Signet |
|---|---|---|
| `Entities` (128 entity states) | 3,585 B | 3,522 B |
| `Bools` (1,024 booleans in eights, a plain `t.Array(t.Bool, 1024)` takes 130 B) | 1,025 B | 258 B |
| `Mixed` (strings, optionals, a nested struct) | 1,233 B | 1,236 B |
| `Records` (256 keyed records) | 1,538 B | 1,314 B |

## What the converter decides for you

Each of these is a report line:

- `string.utf8(..n)` counts characters and Zap checks `4n` bytes, so it becomes `t.String(4n)` (lower it to `n` for
  ASCII text).
- A plain `string`, `T[]`, `map`, `set` or `unknown` gets Signet's default bound written out.
- An `f32` range that ends beyond 2^53, where `t.Float`'s bounds end, becomes `t.F32`: it refuses NaN and infinities,
  not the range.
- A client-sent record larger than Net.Define accepts (16 KB, 64 KB with `RateLimit = "Upload"`, 256 KB decoded) has
  its bounds lowered until it loads (the bench's 1,024-item upload keeps 419 items: split it or send a `t.Buffer` to
  keep more).
- A file with more positional events than Luau's type checker handles as tuple forms (Signet's 150 solver units)
  gets struct payloads.

`namespace` blocks are not supported yet.

## Mapping

The table below is the mapping the converter applies, for porting by hand. The type system is close to Blink's, so
the [Blink guide](blink.md) applies too.

| Zap | Signet |
|---|---|
| `event X = { from: Client, type: Reliable, call: SingleAsync, data: T }` | `X = Net.ToServer(T)` |
| `from: Server` | `Net.ToClient(T)` |
| `type: Unreliable` | `{ Delivery = "Unreliable" }`; Zap's ordered-unreliable is `{ Delivery = "Latest" }` |
| `call: Polling` | `Net.Iter(face)` |
| `funct X = { call: Async, args: Q, rets: R }` | `X = Net.Call(Q, R)` |
| `u8(0..100)`, `f32(0..1)` | `t.Int(0, 100)`, `t.Float(0, 1)` |
| `string.utf8(..32)` | `t.String(128)`: Zap counts characters and checks 4 bytes each; `t.String(32)` for ASCII text |
| `string.binary(..32)`, `buffer(..64)` | `t.String(32)`, `t.Buffer(64)` |
| `string.binary(1..32)`, `buffer(16)` | `t.String(32, { Min = 1 })`, `t.Buffer(16, { Min = 16 })` (exactly 16) |
| `vector`, `CFrame`, `AlignedCFrame` | `t.Vector3()`, `t.CFrame()` (quantized rotation), `t.CFrame({ Rotation = "Aligned" })` |
| `vector(i16, i16, i16)`, `vector(u8(0..9), u8(0..9), u8(0..9))` | `t.Vector3(t.I16)`, `t.Vector3(t.Int(0, 9))`; Signet has one component codec, so mixed or two-component vectors (`vector(f32, u8)`) get one that holds every component, a report line |
| `Instance`, `Instance.Part` (or `Instance(Part)`), `Instance.Player` | `t.AnyInstance`, `t.Instance.Part`, `t.Player` |
| `T?`, `T[..8]`, `T[2..8]`, `T[8]` | `t.Optional(T)`, `t.Array(T, 8)`, `t.Array(T, 8, { Min = 2 })`, `t.Array(T, 8, { Min = 8 })` |
| `enum { A, B }` | `t.Enum("A", "B")` |
| tagged `enum "kind" { A { ... } }` | `t.Variant({ A = { ... } })` (values become `{ Type, Value }`) |
| `map { [K]: V }`, `set { K }` | `t.Map(K, V, max)`, `t.Set(K, max)` |
| `struct { ... }` | `{ ... }` |
| `unknown` | `t.Unknown()` (client-to-server needs `AllowUnknown = true`) |
| `opt server_output`, `opt client_output`, `opt casing` | nothing: there is no build step |

## Call sites

Call sites change from `Zap.X.Fire(...)` / `Zap.X.SetCallback(...)` to `net.X.Fire(...)` / `net.X.On(...)` and
`net.X.Handle(...)`.

Zap's "the datagram is too big" warnings become a definition error at require time: an
Unreliable or Latest event that cannot fit one datagram never ships.
