# Values

Coins, health, ammo, the round's phase, a leaderboard: these are not events. They *are* something, and every player
should see them as they are now, also one who joined a second ago. That is a `Net.Value`.

A `Net.Value` holds state the server writes and clients observe, such as the round's phase or a player's coins. A player
who joins gets it as it is now. Declare it with a schema, and with a `Default` when it should not start at zero:

```lua
return Net.Define("Match", {
	Round = Net.Value({ phase = t.Enum("lobby", "play", "end"), endsAt = t.F64 }), -- starts at its zero value
	Lives = Net.Value(t.Int(0, 9), { Default = 3 }), -- explicit default, validated at Net.Define
})
```

Write it on the server and observe it on the client:

```lua
net.Round.Set({ phase = "play", endsAt = workspace:GetServerTimeNow() + 180 }) -- everyone
net.Round.SetFor(player, { phase = "end", endsAt = 0 }) -- one player
client.Round.Observe(function(round, previous) Hud.SetPhase(round.phase) end) -- called now, then on change
```

Only the newest value counts: when you set one three times in a frame, clients get the last. Each change sends the whole
value again, unless it sets [`Delta = true`](#delta-values).

An observer gets the new value and the one it replaced (`nil` on the call made at once). It may yield: it then
goes on in a thread of its own, and the other observers get the value at once.

## Before the first value arrives

A client script can run before the server's values have reached it. `Get` then returns the `Default`, and an observer is
called with it at once and again when the real value comes. So a coins label may show 0 for a moment and then 250. If
that matters, wait first, with the define required above the wait:

```lua
Net.Client.WaitReady() -- what the server had set when this client connected is here
client.Lives.Observe(function(lives) Hud.SetLives(lives) end)
```

Until a value has come, the player sees its `Default`. That is so for what the server sets later, such as coins that are
still loading or a value set in `Net.Server.OnReady`, and for a define that the client requires only after it is ready.

On the server there is nothing to wait for. Call `SetFor` in `Players.PlayerAdded`, or as soon as your data has loaded:
the player gets it when they are ready.

## When it is sent

A `Set` of the value that is already there sends nothing and calls no observer, so a loop that sets a leaderboard
every second costs bytes only when it changed. The same goes for a `SetFor` equal to that player's own value and a
`SetForGroup` equal to that group's; the first one of each is always sent. A `Delta = true` value is as quiet, and so is
a `Patch` that changes nothing. (Any other value that holds a `t.Timestamp` is always sent.)

## One player, a group, everyone

A player sees their own override when they have one, else the override of a group they are in, else everyone's value.
For a player in several groups with an override, the one written last wins (a `SetForGroup`, or a `PatchForGroup` that
changed something). A change of source is always sent, also when the value stays the same: a first `SetFor`, a
`ClearFor`, joining or leaving a group that has an override. An observer of a table value (a struct, an array, a map)
then runs with a value equal to `previous`; an observer of a number, string, Bool or enum does not. Compare in the
observer where that matters.

## Saving when a player leaves

`GetFor(player)` keeps returning a player's own override for 30 seconds after they left. A `SetFor` in that time
changes it, and a player's first one is kept for 30 seconds from that call. Code in `Players.PlayerRemoving` can
therefore save it, whichever of Signet's and your connections the engine runs first. Their group memberships are gone
by then: `group:Has(player)` is false, so use `group:OnRemoved`.

## Delta values

`Delta = true` suits big, slowly changing state: a struct, an array of structs or a map of structs. After a
keyframe, each update sends only the changed top-level fields, as exact deltas against the version that player
holds. An S1-like 100-entity table about halves; a 4,000-item inventory with a few changes sends tens of bytes
instead of 32 KB. Nested fields are sent whole when they change. Instance references and `t.Unknown` are not
allowed in a delta value. Each piece of `t.Custom` data counts 64 and its bytes toward a frame's 262,144 (16 times
`Limits.MaxRelFrame`), as in any value or event; a `Set` or `Patch` that would pass it is refused.

The keyed form is a map. `Set` the whole map as usual, and each update sends the removed keys, the changed fields
of kept keys and the inserted entries. Keys are numbers, strings, enums or Bools. A `Set` compares the value with
the previous one and encodes only what changed, so changing a few entries in place and passing the same table
again is a cheap way to update a big map.

`Patch` is cheaper still when you know what changed. It takes the entries that changed or are new and,
optionally, a list of keys to remove, and reads nothing else. Its cost follows the change, not the map's size
(20 of 2,000 records: about a tenth of the `Set`, in the simulator):

```lua
net.Inventory.Patch({ [itemId] = { kind = 3, count = 12 } }, { soldId }) -- one entry set, one removed
```

`Patch` writes the entries into the map the server holds (the table last given to `Set`, or its own copy of the
default), so `Get` returns the patched map. A table that you gave to two values or overrides, as in
`Stock.SetFor(player, Stock.Get())`, is copied first: a patch of one never shows in the other. `Patch` sends nothing
when no named entry differs.

`Patch` applies to the value everyone sees. `PatchFor(player, changes, removed?)` and
`PatchForGroup(group, changes, removed?)` patch a player's or a group's override the same way; the first one
copies what that player (or everyone, for a group) sees now and patches the copy. An entry you changed in place
without naming it waits for a `Set` or a `Patch` that names it. A `PatchFor` or `PatchForGroup` that names nothing
makes no override.

One case differs. After a `Set` that changed most of a map, the server reads the next `Set`s (up to 32) whole instead
of comparing them with the last one. The first `Patch` after such a `Set` also reads the whole map: it carries what you
changed in place, and sends nothing when the whole map is what it was. The patches after it read what they
name, as always. Do not count on that first one to pick up other changes: name every entry you changed.

Late joiners get the exact current map as a keyframe. A player's or a group's first override goes as the difference
from what the player holds, so a `PatchFor` on a big shared map costs a few bytes; a player who changes to any other
source (a `ClearFor`, joining a group whose override is older) gets a keyframe. On the client, a delta
value is read-only (`table.freeze`): `table.clone` it to edit it. An element that did not change is the same table as
in the previous update.

For a map, the observer's third argument lists the keys the update inserted, changed or removed, so a big map needs no
search. It is nil when the whole map came: on the first call, and for a keyframe, which is also sent when a list of
changes would be no smaller. Compare `previous[id] ~= value[id]` or rebuild then:

```lua
client.Inventory.Observe(function(items, previous, changed)
	if changed == nil then
		Ui.Rebuild(items)
		return
	end
	for _, id in changed do
		Ui.SetItem(id, items[id]) -- nil: the entry was removed
	end
end)
```

Declare delta values like this:

```lua
Entities = Net.Value(t.Array(Entity, 128), { Delta = true }),
Inventory = Net.Value(t.Map(t.U32, t.Struct({ kind = t.U16, count = t.U16 }), 4096), { Delta = true }),
```

## What to read next

- [Common cases](recipes/common-cases.md): a leaderboard, a round's clock, ammo and an inventory made of values.
- [Delivery](delivery.md#latestkey-newest-per-entity): positions that change many times a second.
