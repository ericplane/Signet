# The Signet Guide

Signet is sealed, typed networking for Roblox. You describe what your game sends once, in a shared module. Signet makes
the Luau types, the bytes on the wire and the server's checks from it.

Everything a game sends is one of three things:

```lua
return Net.Define("Game", {
	Emote = Net.ToServer(t.Enum("wave", "dance")), -- it happens: an event
	Coins = Net.Value(t.U32, { Default = 100 }), -- it is: a value
	Buy = Net.Call(t.Enum("sword", "bow"), t.Bool), -- it is asked: a call
})
```

**Start with [Getting Started](getting-started.md).** It takes about fifteen minutes and ends with a small game that
runs. After it, the first part of [Concepts](concepts.md) is enough for most games. Look up the rest when you need it.

## For most games

| Page | What you learn |
|---|---|
| [Getting started](getting-started.md) | Install Signet, and use an event, a value and a call in three short scripts |
| [Concepts](concepts.md) | Which of the three to use; defines, faces, targeting, Guards and rate limits |
| [Common cases](recipes/common-cases.md) | A leaderboard, rounds and a lobby, a weapon, an inventory, moving enemies |
| [Values](values.md) | Coins, phases and inventories: for everyone or one player, sent whole or only what changed |
| [Calls](calls.md) | `Net.Call` / `Net.CallClient`, `Invoke` vs `Try`, timeouts, cancellation, idempotency, Promises |
| [Choosing types](types.md) | Structs, arrays, optionals, quantized numbers, Instances, UUIDs, escape hatches, values as bytes |

## When you need it

| Page | What you learn |
|---|---|
| [Security](security.md) | What Signet guarantees, what it cannot, and what your game must still do |
| [Guards](guards.md) | SignetGuards: ready-made, lag-aware cooldowns, rates, reach, speed, line of sight, hits, ownership and counters |
| [Delivery](delivery.md) | Reliable, Unreliable, Latest and Unordered; priorities; FireAll; the bandwidth budget |
| [Diagnostics](diagnostics.md) | Why an event was dropped, for one player too; traces, logs, stats, violations |
| [Testing](testing.md) | `SignetTest.Loopback`, network conditions, forged and injected traffic, mocks |
| [Configuration](configuration.md) | `SignetConfig`, live keys, violation policy |
| [CLI](cli.md) | `signet lock`, `check`, `types`, `convert`, `fuzz`, `docs` and a CI recipe |
| [Actors](actors.md) | Sending events from Parallel Luau: the Actor bridge, its rules and what it refuses |
| [roblox-ts](roblox-ts.md) | `@rbxts/signet`, typed tuple faces in TypeScript |
| [FAQ](faq.md) | Short answers to the questions people ask first |

## Bringing an existing game

Choose what your game uses today: [from plain RemoteEvents](migration/remote-events.md),
[from Blink](migration/blink.md), [from Packet](migration/packet.md), [from Zap](migration/zap.md),
[from ByteNet](migration/bytenet.md), [from QuickNet](migration/quicknet.md).

To carry Scribe's player data replication over the same sealed channel, follow the recipe
[Scribe over Signet](recipes/scribe-transport.md).

## Recipes

[Common cases](recipes/common-cases.md): a leaderboard, rounds and a lobby, a weapon, a shotgun, an inventory, moving
enemies, items both sides know, and your own bytes.

## Reference (generated)

The CLI writes these pages from Signet's own tables, never by hand, so they cannot drift:

- [Types and byte costs](reference/types-and-byte-costs.md): every `t.*` codec, its bytes and its checks
  (`signet docs bytecost`).
- [Limits and defaults](reference/limits-and-defaults.md): every knob, its default and why (`signet docs limits`).
- [My event never arrives](reference/my-event-never-arrives.md): every silent drop, where it happens and the fix
  (`signet docs flowchart`).

## Conventions

The pages use the same names and call style throughout:

- **PascalCase everywhere public**: `Net.Define`, `t.U16`, `{ RateLimit = "Action" }`, `result.Ok`. Log codes stay
  `UPPER_SNAKE`. Your own names (fields, events, enum members) are kept exactly as you write them.
- **Dot for definitions, colon for objects**: `net.Emote.Fire(x)`, but `connection:Disconnect()` and
  `lobby:Add(player)`.
- The docs alias the codec namespace: `local t = Net.T`.
