<img src="assets/icon.svg" width="96" alt="">

# Signet

**Sealed, typed networking for Roblox.** Scribe writes it. Limner paints it. Signet seals it. Steward runs it.

**Documentation: [signet.ericplane.dev](https://signet.ericplane.dev)**

Signet is a runtime Luau networking library: one require, no IDL, no build step. One shared module per feature
declares its events, values and calls with `t.*` schemas, and each schema is at once:

- the **Luau type** (inferred on the new solver, with named parameters in hover and autofill; generated static
  aliases for places that stay on the old solver);
- the **wire layout** (byte-aligned fields plus a packed bit header: 2,151 B for a 100-entity snapshot);
- the **inbound validation** (ranges, finite floats, UTF-8, `IsA`, every length checked before allocation);
- the **send-side check** (an invalid value errors on your line in Studio, with the field path).

Everything reliable a player sends or receives in a frame, events and typed, time-limited calls in both directions,
travels as **one sealed batch** (a very large burst takes several); unreliable and latest-wins events go beside it in
datagrams of their own. What a player sends is signed with a MAC tag (Poly1305, or the engine's Blake3 on large frames)
and a sequence number (5 or 6 bytes of overhead per frame) after a one-round-trip X25519 handshake, so it cannot be
replayed, edited or forged; with one setting (`ServerToClient = "Signed"`) what the server sends is signed too, so
generic tools on a player's client cannot fake server events to it. Frames are signed, not encrypted: the player's own
client holds the keys either way, and plaintext keeps the engine's zstd compression.

Everything a game sends is one of three things. A hit or an emote **happens**: that is an event. Coins or the round's
phase **are** something: that is a value, and a player who joins later gets it as it is now. A purchase is **asked**:
that is a call, and it has an answer.

```lua
--!strict
-- ReplicatedStorage/Shared/Net/Game.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Game", {
	Emote = Net.ToServer(t.Enum("wave", "dance")), -- event: a client sends it
	Emoted = Net.ToClient({ player = t.Player, emote = t.Enum("wave", "dance") }), -- event: the server sends it
	Coins = Net.Value(t.U32, { Default = 100 }), -- value: the server sets it, clients see it
	Buy = Net.Call(t.Enum("sword", "bow"), t.Bool), -- call: a client asks, the server answers
})
```

```lua
--!strict
-- ServerScriptService/Game.server.luau
local net = require(game:GetService("ReplicatedStorage").Shared.Net.Game).Server

local PRICES: { [string]: number } = { sword = 60, bow = 80 }

net.Emote.On(function(player, emote) -- emote is "wave" or "dance": anything else never gets here
	net.Emoted.FireAll({ player = player, emote = emote })
end)

net.Buy.Handle(function(player, item)
	local left = net.Coins.GetFor(player) - PRICES[item]
	if left < 0 then
		return false -- a client only asks: the server knows the price and what the player has
	end
	net.Coins.SetFor(player, left)
	return true
end)
```

```lua
--!strict
-- StarterPlayerScripts/Game.client.luau
local net = require(game:GetService("ReplicatedStorage").Shared.Net.Game).Client

net.Coins.Observe(function(coins) -- runs at once, and again after every change
	print("coins", coins)
end)
net.Emoted.On(function(data)
	print(data.player.Name, "does", data.emote)
end)

net.Emote.Fire("wave") -- you can fire at once: it waits until the connection is ready
local reply = net.Buy.Try("sword") -- waits for the answer
if reply.Ok then
	print("bought a sword:", reply.Value)
else
	warn("no answer:", reply.Error)
end
```

## What you get

| | |
|---|---|
| **Realm-projected faces** | the server cannot see `Fire` on a client-to-server event; server `Fire` always takes a player |
| **Validation before your code runs** | handlers only ever receive schema-valid values; out-of-schema input is a typed violation, never a crash |
| **Honest security** | sealed, replay-proof, forgery-proof frames against generic tools; [decoy members](docs/guide/security.md#decoy-members) and a decoy key that quarantine exploit scripts at once; bounded memory, CPU and bandwidth per player; [what it cannot do](docs/guide/security.md) said up front |
| **Delivery modes** | `Reliable` (exactly once, in order), `Unordered` (exactly once, without the wait behind a lost packet), `Unreliable`, `Latest` (newest wins, per key) |
| **Calls** | `Invoke` / `Try`, timeouts that follow ping, cancellation, in-flight caps, idempotency keys, server-to-client calls that can never hang the server |
| **Fan-out** | `FireAll` sealed once, `FireList`, `FireExcept`, `FireFilter`, groups, `Net.Near` |
| **State** | `Net.Value`: replicated values with per-player and per-group overrides, patched by key |
| **Values as bytes** | `Net.Encode` / `Net.Decode`: a schema's values for a DataStore, MessagingService or an Actor, under a header that refuses another schema's bytes |
| **No init-order races** | require defines in any order, on either realm; early events wait in bounded queues |
| **Diagnostics** | `Net.Debug.Why("Shop.Buy", player)` says why events were dropped, for one player and on live servers too; stats, logs, MicroProfiler labels |
| **Ready-made guards** | the optional `SignetGuards` add-on: lag-aware cooldowns, rates and budgets, reach, speed, line of sight, hits, ownership and counters for `face.Guard`; each refusal says which guard it was and by how much ([Guards](docs/guide/guards.md)) |
| **Roblox's own types** | CFrames, rotations in 3 to 6 bytes, colours, `UDim2`, `TweenInfo`, enums, Instances, UUIDs in 16 bytes; your own classes through `t.Wrap` ([Types](docs/guide/types.md)) |
| **Testing** | `SignetTest.Loopback`: the full path, deterministic, in Lune and Studio; forge and inject attacks |
| **Tooling** | the `signet` CLI (lockfile, CI check, generated types, fuzzing, Blink, Packet, Zap, ByteNet and QuickNet converters), `@rbxts/signet` |

Signet never kicks or bans on its own: violations quarantine inbound traffic by default, and handshake timeouts
never kick unless you opt in.

## Install

| Channel | |
|---|---|
| Wally | `Signet = "ericplane/signet@0.1.0"`; the optional guards: `SignetGuards = "ericplane/signet-guards@0.1.0"` |
| pesde | `pesde add wally#ericplane/signet --alias Signet` ([setup](docs/guide/getting-started.md#other-ways-to-install)) |
| npm (roblox-ts) | `npm i @rbxts/signet` (and `@rbxts/signet-guards`) |
| [GitHub release](https://github.com/ericplane/Signet/releases) | `Signet.rbxm`, `SignetGuards.rbxm`, and `SignetTest.rbxm` for a place you only test in ([Testing](docs/guide/testing.md)) |
| CLI | `rokit add ericplane/signet@0.1.0`, at the version of your package (see [CLI](docs/guide/cli.md)) |

Turn on the new type solver (`Workspace.UseNewLuauTypeSolver = Enabled`) and use `--!strict`. Then read
[Getting started](docs/guide/getting-started.md).

## Documentation

The guide lives in [`docs/guide`](docs/guide/index.md): getting started, concepts, values, choosing types, delivery,
calls, security, ready-made guards, configuration, testing, diagnostics, the CLI, roblox-ts, migration from plain
RemoteEvents, Blink, Packet, Zap, ByteNet and QuickNet, recipes and a FAQ. The
[types and byte costs](docs/guide/reference/types-and-byte-costs.md),
[limits and defaults](docs/guide/reference/limits-and-defaults.md) and
[my event never arrives](docs/guide/reference/my-event-never-arrives.md) pages are generated from the library's own
tables by `signet docs all`.

## Repository

| Path | What it is |
|---|---|
| `src/` | the runtime package (`ReplicatedStorage.Packages.Signet`) |
| `testkit/` | SignetTest, the kit for tests |
| `guards/` | SignetGuards, the optional add-on of ready-made server guards (no dependencies) |
| `cli/` | the `signet` CLI (Lune): `cli/signet.luau`, logic in `cli/lib` |
| `types/` | `@rbxts/signet`: `index.d.ts` and `package.json`, the same for the guards in `types/guards`, and their check in `types/test` |
| `docs/guide/` | the guide; `docs-site/` and `docgen/` make the website from it |
| `test/` | Jest-Lua specs (Lune and Studio), type fixtures |
| `lune/` | the test runner, the simulated engine and the checks |
| `bench/` | the benchmark against 20 other networking libraries and plain RemoteEvents ([results](https://signet.ericplane.dev/benchmark/)) |

## Development

`rokit.toml` pins the tools (Lune, luau-lsp, Rojo, Wally, StyLua, selene, gloss). [CONTRIBUTING.md](CONTRIBUTING.md)
explains the checks, the generated files and what a change should come with.

```sh
rokit install
wally install                          # test dependencies (DevPackages/)
lune run lune/run-tests                # every spec; SIGNET_SPECS=Codec,Tooling filters by path
lune run lune/test-all                 # everything CI checks; --only=types,lint runs some of it
lune run cli/signet version            # the CLI from source; run check, lock and the rest from a game's root
```

## Status

Signet is before 1.0.0. The public API is everything [the guide](docs/guide/index.md) documents; names that start with
`_` (such as `Net._Internal`, which is `nil` on a live client) are not public. Signet follows
[Semantic Versioning](https://semver.org): until 1.0.0 a minor version may change the API or the wire protocol and a
patch version does not, and from 1.0.0 a breaking change needs a new major version. Changes are listed in
[`CHANGELOG.md`](CHANGELOG.md); report vulnerabilities as described in [`SECURITY.md`](SECURITY.md).

## License

Apache-2.0. See [LICENSE](LICENSE); [NOTICE](NOTICE) lists the code Signet adapts from other projects, with
their licenses.
