# Choosing Types

Every `t.*` value is a **codec**: the Luau type, the wire layout and the validation in one. This page helps you
choose between them. When you need the exact bytes of a codec, look it up on the generated
[types and byte costs](reference/types-and-byte-costs.md) page.

The examples alias the codec namespace, as the rest of the guide does:

```lua
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T
```

## Shapes

Start from the shape of the data you want to send:

| You want | Write | Value type |
|---|---|---|
| a record | `{ id = t.U16, name = t.String(32) }` or `t.Struct({ ... })` | `{ id: number, name: string }` |
| a list | `{ t.U16 }` (max 256) or `t.Array(t.U16, 40)` | `{ number }` |
| a dictionary | `t.Map(t.U16, t.U32, 200)` | `{ [number]: number }` |
| a set | `t.Set(t.String(16), 32)` | `{ [string]: true }` |
| maybe a value | `t.Optional(t.Vector3())` | `Vector3?` |
| one of named cases | `t.Variant({ Move = t.Vector3(), Chat = t.String(200) })` | `{ Type: "Move", Value: Vector3 } \| { Type: "Chat", Value: string }` |
| a string from a list | `t.Enum("sword", "bow", "staff")` | `"sword" \| "bow" \| "staff"` |
| success or a reason | `t.Result(t.U32, t.Enum("sold-out", "no-coins"))` | `{ Ok: true, Value: number } \| { Ok: false, Error: ... }` |
| nothing at all | `t.None` | `nil` (`Fire()`, `Invoke()`) |

A codec that takes settings is written with parentheses, also when you give it none: `t.String(20)`, `t.Vector3()`,
`t.CFrame()`. One that has nothing to set is written without: `t.U8`, `t.Bool`, `t.Player`, `t.None`. If you write
`t.U8()`, Signet says so.

Struct fields are written in sorted key order, with no names, counts or per-field tags on the wire. A struct costs
the sum of its fields plus a small header holding its booleans, optional-presence bits and small enum tags. Field
names are yours and are kept exactly as written.

You may pass a table with more fields than the schema has; the others are not sent. A misspelled field would therefore
go unnoticed when it is optional, so Studio raises for one: sending `{ Helth = 5 }` where the schema has an optional
`Health` says `data.Helth is not in the schema and would not be sent (did you mean 'Health'?)`. Live servers and clients
do not look for it. An extra field can look like a slip without being one: `Items` in the table you pass while the
schema's optional `Item` is left out. Pass a table with only the fields you send then.

To reuse a schema, give it a name. `Net.Infer` gives you its value type for your own annotations:

```lua
local Item = t.Struct({ id = t.U16, name = t.String(32), rarity = t.Enum("common", "rare", "epic") })
export type Item = Net.Infer<typeof(Item)> -- { id: number, name: string, rarity: "common" | "rare" | "epic" }
```

`Net.Input<typeof(Item)>` is the sender's form. It is read-only, so a sender can pass a frozen table.

Annotate a list of structs that you build before you send it: `local rows: { Item } = {}`. Without the annotation the
type solver takes the list's type from the send, where it is read-only, and reports the `table.insert` above it
(`the indexer is read-only in the latter type`).

## Bounds: always give a max

Strings, buffers, arrays, maps and sets have defaults when you give no max: string 256 B, buffer 1024 B, array 256,
map and set 64. Studio warns once per client-reachable field that relies on one.

The max is part of the security story. Every count is checked against it, and against the bytes actually
remaining, before anything is allocated. A client cannot make the server allocate more than the schema allows.

A max has a matching minimum, `{ Min = n }`:

- `t.String(20, { Min = 3 })` refuses names shorter than 3 bytes.
- `t.Array(t.U16, 8, { Min = 1 })` refuses an empty list.
- `t.Buffer(32, { Min = 32 })` is exactly 32 bytes.
- `t.Map` and `t.Set` take it too.

Both sides check it. A send below it fails with the reason, and a client's value below it is dropped as a `Range`
violation, as for any value outside its schema. A schema with a minimum has no zero value, so a `Net.Value` of one
needs a `Default`. A schema without one hashes as before, so adding `{ Min = 0 }` changes nothing.

Client-to-server payloads are capped at 64 KB, and anything above 16 KB needs `RateLimit = "Upload"` or
stricter.

## Short names in fewer bytes

`t.String(20, { Compact = true })` writes text made only of letters, digits, spaces and underscores in six bits a
character instead of eight. `"Iron_Sword"` then takes 9 bytes with its length instead of 11.

- Any other text still arrives. `"Señor Fish"` or `"3.5x speed"` goes out as its own bytes, as without the option.
- The max can be at most 256.
- It costs a little time on both sides, about a microsecond a name.
- Use it for player names, item ids and titles in small messages that go out often. A chat message usually has a comma
  or a full stop, so it gains nothing. A name from a list you know takes one byte or less as a `t.Enum`.
- Leave it off in long lists. Roblox compresses larger messages itself, and plain text compresses better: 12 player
  names take a sixth fewer bytes with the option, 40 about as many, and 400 a tenth more.

Both sides must agree on the option, as on every other part of a schema.

## Rules a schema cannot state

`t.Refine(inner, check, what?)` adds a rule of your own. `check` gets each value that passed `inner`'s checks and
returns `true` for a value it accepts. `what` says what it accepts, for the errors. This name accepts only letters
and digits:

```lua
local Name = t.Refine(t.String(20, { Min = 3 }), function(name: string): boolean
	return string.match(name, "^%w+$") ~= nil
end, "letters and digits only")
```

Both sides run it. A send it refuses fails with `expected letters and digits only (t.Refine)`, and a client's value
it refuses is dropped as a `Range` violation. The wire and the value type are `inner`'s, and no opt-in is needed for
client-to-server use.

`check` must be a pure function of the value, the same on every peer. A rule that needs the player, their data or the
game's state belongs in a Guard. `check` runs for every value sent and received, must not yield (a yield counts as a
refusal) and should be cheap.

A client that sends what its own copy accepts is never struck, because the sender checks the value as it will arrive,
not as you passed it:

- `0.1` sent as a `t.F32` arrives as `0.10000000149`. The rule `v <= 0.1` refuses it at the sender, and the error gives
  both numbers. Leave some room at a limit, or use `t.F64`, which keeps a number exactly.
- A table arrives without its metatable and without keys the schema does not name, so a rule cannot call the methods
  of your class.
- Some values the sender cannot foresee: the server clamps a client's `t.Timestamp`, a `t.Wrap` of yours makes the
  value on arrival, and an Instance can change on the way. If the server's `check` refuses one of those, the event is
  dropped as a failed Guard: no strike, and a `LISTENER_ERROR` line with the reason.

## Numbers: quantize what you can

Most numbers in a game need far less precision than a 64-bit float. Pick the smallest codec that holds what you
send:

| Need | Codec | Bytes |
|---|---|---|
| a small integer range | `t.Int(0, 100)` | 1 (width of `max - min`) |
| a counter, an id | `t.U16`, `t.U32` | 2, 4 |
| a player's `UserId` | `t.UserId` | 4 (5 above 134 million) |
| a fraction 0..1 at 1/255 | `t.Float(0, 1, 1 / 255)` | 1 |
| a coordinate to 5 cm in +-1000 | `t.Float(-1000, 1000, 0.05)` | 2 (40,000 steps) |
| a coordinate to 1 cm in +-1000 | `t.Float(-1000, 1000, 0.01)` | 3 (200,000 steps) |
| a direction | `t.Vector3(t.Float(-1, 1, 1 / 1024))` | 6 |
| a rough float | `t.F16` / `t.F24` | 2 / 3 |
| an exact float | `t.F32` / `t.F64` | 4 / 8 |
| an angle | `t.Angle` | 2 |
| a time | `t.Timestamp` (server time) or `t.DateTime` | 3 / 6 |

> [!WARNING]
> **Send a UserId as `t.UserId`, never `t.U32`**
> `Player.UserId` is a 64-bit integer, and Studio's test players have negative ones (-1, -2, ...). `t.U32` refuses
> an id above 4,294,967,295. `t.UserId` (the same codec as `t.VarInt`) carries any of them.

Floats are **finite only** in both directions: NaN and infinities are rejected, because they are the classic way to
poison server math. `t.Raw.F32` / `t.Raw.F64` allow them when you truly need to.

A quantized `t.Float(min, max, step)` rejects out-of-range values. `t.Float(min, max, step, { Clamp = true })`
(or `t.Clamp(t.F16)`) makes the **sender** saturate instead; receivers still reject.

## CFrames

A CFrame's cost depends mostly on how you send its rotation:

| Codec | Bytes | Rotation error |
|---|---|---|
| `t.CFrame()` | 13 axis-aligned, else 19 | small (smallest-three, 16 bits) |
| `t.CFrame({ Rotation = "Aligned" })` | 13 | exact; errors on a non-aligned rotation |
| `t.CFrame({ Rotation = "Quat" })` | 18 | at most 0.009 degrees |
| `t.CFrame({ Rotation = "Quat", Bits = 10, Position = t.F16 })` | 10 | at most 0.27 degrees |
| `t.CFrame({ Rotation = "Exact" })` | 48 | exact |
| `t.Rotation()` | 4 | at most 0.27 degrees; no position |
| `t.Rotation(7)`, `t.Rotation(15)` | 3, 6 | at most 2.2 or 0.009 degrees; no position |

`t.Rotation()` is for what only turns, such as a turret, and for what stands on a grid. It takes a CFrame, sends the
way it faces and gives the receiver a CFrame at the origin. Send the position as a field of its own, quantized as far
as you can.

## Instances

`t.Instance.BasePart`, `t.Player` and `t.AnyInstance` send a reference. The engine encodes it outside the buffer,
in 6 bytes. The receiver checks the class with `IsA` and that the Instance is still in the game.

Client-to-server Instance fields also carry a 2-byte **binding tag** inside the sealed buffer, so a generic hook that
swaps the Instance argument is detected. A player whose records drop on the tag in 3 distinct seconds within 30 s
(swaps and Instances the game renamed in flight alike) is struck Low, `RefMismatch`. `t.Ref(..., { Bind = false })`
turns the tag off.

The tag binds the ClassName, the Name and the parent's Name, folded to 16 bits. Same-named Instances under
same-named parents (every player's `Backpack.Sword`) are not told apart, and about one pair of different triples in
65,536 shares a tag. Which Instance a player may name is for `t.Ref(..., { Owner / Within })` or a Guard.

- A required Instance that has not replicated to the receiver, or was destroyed in flight, drops only that
  event, and never strikes the sender (respawns and pooled parts are honest races). Use `t.Optional(...)` to
  receive `nil` instead.
- `t.Ref(t.Instance.Tool, { Owner = "Self", Within = workspace, Bind = false })` adds ownership and location
  policies (`Owner = "Self"`: the Instance is in the sender's Character or Backpack).
- `t.Handle(t.Instance.Model)` sends an engine `InstanceHandle` that survives streaming: the receiver gets a
  `Net.Handle<Model>` with `:Get()` and `:Wait(timeout?)`, and the event is never dropped for a missing part.
  A Handle a client sends names any Instance of its class (the audit's `OpenInstance`): for client-to-server
  references use `t.Ref` with `Owner` or `Within`.
- Containers of Instances work like any other: `t.Array(t.Instance.Part, 20)`, `t.Set(t.Player, 16)`. Every
  reference counts toward the frame's cap (64 client-to-server, 255 server-to-client), so `Net.Define` refuses a
  `max` that could exceed it, and a record carrying references must fit one reliable frame of 16 KB.
- A client cannot send a service itself, such as `workspace` where a `t.Instance.Model` is asked for: its `Fire` fails
  with the reason. Send an Instance inside it.

Roblox enums are `t.EnumItem.Material`, `t.EnumItem.KeyCode`, ... (1 byte below value 128). A client running a
newer engine may honestly send an item the server does not know yet; that event is dropped without a strike.

Avoid `t.Timestamp` for client-to-server map keys or set members. A server clamps old timestamps to the same lower
bound and future timestamps to the same upper bound. Distinct keys can therefore collide on receipt even when their
bytes differ: the event is then dropped, with a `LISTENER_ERROR` line and no strike. Use a sequence number as the key
and put the time in the value.

## UUIDs and other Roblox types

| Codec | Value | Bytes |
|---|---|---|
| `t.Uuid` | a UUID as text, in either case, with or without braces | 16 |
| `t.Color3`, `t.Color3Hdr` | a colour with channels from 0 to 1, or with any channels | 3, 6 |
| `t.UDim`, `t.UDim2` | a scale and an offset, once or twice | 8, 16 |
| `t.Vector3int16`, `t.Vector2int16` | whole components | 6, 4 |
| `t.NumberRange` | the least and the greatest number | 8 |
| `t.Rect` | its two corners | 16 |
| `t.Ray` | origin and direction | 24 |
| `t.TweenInfo` | all six settings | 12, more for a repeat count outside -64 to 63 |

This define lets a player place a block of a building game: which kind, in which cell and which way it faces.

```lua
return Net.Define("Build", {
	Place = Net.ToServer({ id = t.Uuid, cell = t.Vector3int16, facing = t.Rotation() }),
})
```

A UUID arrives the way `HttpService:GenerateGUID(false)` writes one, in upper case and without braces. Compare it with
ids you keep in that form. As a `t.String` it would take 37 bytes.

The [types and byte costs](reference/types-and-byte-costs.md) page lists the rest. A type without a codec, such as
`Font`, goes through a `t.Wrap` of your own.

## Escape hatches

When no schema fits, three codecs let you step outside the usual checks. Prefer a real schema whenever you can.

- `t.Unknown(max?)`: any Luau value, tagged, bounded in size and depth. Forbidden client-to-server unless the
  definition sets `AllowUnknown = true`. Prefer a real schema.
- `t.Custom({ Id, MinSize, MaxSize, Write, Read, Validate? })`: your own bytes. Forbidden client-to-server unless
  `AllowCustom = true`, because `Read` is game code running on attacker bytes. `Write(b, offset, value)` writes at
  `offset` (MaxSize bytes are reserved there) and returns the number of bytes it wrote. The reserved bytes hold
  anything, so write a byte before you read it. `Read(b, offset, available)` returns the value and the number of bytes
  it read (at most `available`). Both counts must lie in `MinSize..MaxSize`. Bytes of the next field may be among the
  `available` ones, so a value of varying size has to carry its own length. On a client's sends Signet tries `Read` on
  what `Write` wrote, and `Validate` on what `Read` returned: a value the server would refuse fails at the client's
  own send.
- `t.Wrap(inner, toWire, fromWire)`: send your own class through an existing codec. `fromWire` runs only on
  values that already passed `inner`'s checks. One that raises on the server drops the event as a failed Guard: no
  strike, and a `LISTENER_ERROR` line with its message.

Here is a `t.Wrap` that sends a `Money` object as its cents:

```lua
local Money = t.Wrap(t.U32, function(m: Money): number return m.Cents end, function(c: number): Money
	return Money.new(c)
end)
```

> [!TIP]
> **Which refusals count against a cheat**
> A `fromWire` error strikes no one, because the server cannot tell a cheat's value from one your game refuses for
> another reason. Put a rule that no honest client can break into a `t.Refine` around `inner`: the client checks it
> before it sends, so whoever breaks it is struck `Range`.

### When your callbacks run

`toWire`, `Write` and `Validate` run inside the send, and so does `Read` on a client's. They may fire other events (for
example, send a lookup entry before the id that refers to it). Such a nested send finishes first, so its record
arrives before the one being encoded ([ordering](concepts.md#ordering-and-guarantees)).

They can also run more than once per send. When a value fails, Signet runs them again to explain the failure; sends
they make during that second run are skipped, so nothing is sent twice (except a Fire made while a failing
`Net.Value` Set is explained). Sends nested more than 16 deep are refused, so a converter that keeps firing itself
stops with an error.

Converters must not yield. A send whose converter waits is abandoned (and fails) once its stream is needed, at the
latest at the next frame; a client's send whose `Read` waits fails at once. `fromWire`, `Read` and `Validate` also run
while a received frame is read. There a yield drops what their throw drops (a `fromWire` or `Validate` error drops that
event; a `Read` error drops the frame) but strikes no one: a `LISTENER_ERROR` line names the event and the player
instead (at most once a second). In a call's reply either fails that call `BadResponse`, with no line.

> [!WARNING]
> **A `Read` that throws strikes the sender**
> On a server, a `Read` that throws counts against the player who sent the frame: a `High` `Malformed` violation (8
> points; 32 quarantine under the default policy), as for any frame that cannot be read. Its report's `Reason` and
> its `VIOLATION` log line carry the `Read`'s error (its first 200 bytes). Signet's own client runs `Read` on its bytes
> before it sends them, and its send fails where `Read` does. Ordinary players are safe as long as `Read` depends on
> nothing but the bytes: no game state, no random numbers.

A `Read` that yields is your code's fault, not the sender's: the frame is dropped without a violation, and a
`LISTENER_ERROR` line says so (at most once a second).

A `Delta = true` value also runs `toWire` once per wrapped field to learn its zero value's bytes: on the server when
the value is first imaged, and on each client at the first record it applies, inside that receive. Both are sealed
calls. A `toWire` that throws or yields there leaves that field without a zero value, so it is sent in every
keyframe. When only the client's call fails, the client calls `toWire` again at a keyframe that leaves that field at
its zero. If it returns, the keyframe is applied; if it fails again, the keyframe is refused (counted as a dropped
value) and the client asks for a fresh keyframe, where it tries once more.

## Values as bytes: `Net.Encode` and `Net.Decode`

A schema can also write values as bytes for what travels outside Signet's remotes: a DataStore entry, a
MessagingService message, a MemoryStore item or an Actor message. `Net.Encode(schema, value)` returns a buffer, and
`Net.Decode(schema, bytes)` returns `{ Ok = true, Value = value }` or `{ Ok = false, Error = why }`:

```lua
local Save = t.Struct({ coins = t.U32, items = t.Map(t.U16, t.U8, 512) })

local bytes = Net.Encode(Save, { coins = 40, items = { [7] = 2 } }) -- 13 bytes
local result = Net.Decode(Save, bytes)
if result.Ok then
	print(result.Value.coins) -- 40
else
	warn(result.Error) -- bytes another schema wrote, or damaged ones
end
```

The bytes are a 5-byte header (the format and a 32-bit digest of what decides the schema's bytes) and then the value
as the wire carries it.

- `Encode` raises on a value the schema refuses, with the message `Set` would give.
- `Decode` never raises on bytes, and allocates no more than the bytes and the schema's bounds allow. Bytes another
  schema wrote, a format it does not read, bytes cut short and values that do not fit come back with the reason. There
  is no checksum: a damaged byte inside a number is another number.
- `Decode` does not check text: a `t.String` comes back as its bytes, valid UTF-8 or not. Decode only bytes your own
  code wrote, or check the strings yourself.
- Instances, tickets and `t.Timestamp` have no bytes outside a remote call, so a schema holding one is refused.
- Roblox stores a buffer in JSON (a DataStore, MessagingService) as base64, which counts about a third more against
  a size limit.

### Changing a saved schema

You can raise a limit: after `t.Map(t.U16, t.U8, 512)` became `t.Map(t.U16, t.U8, 1024)`, `Decode` still reads what
the old schema wrote. These may change:

- the longest and the shortest length of a string, buffer, sequence, array, map, set or `t.Unknown`, the options of a
  `t.String`, and the `MaxSize` of a `t.Custom`;
- the upper end of a `t.Int`, while the range takes as many bytes as before: one for up to 256 numbers, two for up to
  65,536, three for up to 16,777,216. The same goes for the steps of a `t.Float` whose step divides its range;
- both ends of a `t.Float` without a step.

An old value then reads as if the new schema had written it. Only a decimal that sits exactly on the old or the new
limit of a `t.Float` may come back with other last digits, such as 0.30000000000000004 for 0.3. A saved value outside a
limit you lowered is refused, with the reason.

Every other change makes another schema, and bytes written before it are refused: a field added, removed or renamed,
another type, other `t.Enum` values or another order of them, another lower end or step. The one thing `Decode` cannot
see is your own code. When a converter of a `t.Wrap` or the functions of a `t.Custom` give the same bytes another
meaning, rename the field, or give the `t.Custom` another `Id`.

Keep the schema old bytes were written with to read them, and move them over:

```lua
local SaveV1 = t.Struct({ coins = t.U32 })

local function load(bytes: buffer)
	local result = Net.Decode(Save, bytes)
	if result.Ok then
		return result.Value
	end
	local old = Net.Decode(SaveV1, bytes)
	return if old.Ok then { coins = old.Value.coins, items = {} } else nil
end
```

The format is 1 today. A Signet release that changes how a value is encoded raises it, keeps reading the formats
before it, and says so in its notes.
