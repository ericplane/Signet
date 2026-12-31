# SignetGuards

Ready-made, lag-aware server Guards for [Signet](https://github.com/ericplane/Signet): `Cooldown`, `Rate`,
`Budget`, `Distance`, `MaxSpeed`, `LineOfSight`, `Range`, `Owner`, `Within`, `Unique`, `Increasing`, `Matches`,
`OneOf` and `Custom`, combined with `All`, `Any` and `Not`. `HitAt` checks a shot against where the target was when
the player fired (`Track`, `Untrack`, `PositionAt` and `Sample` keep and read that position history). An optional
add-on with **no dependencies**: it never requires Signet, its guards only match Signet's `Guard` signature, so it
fits any Signet 0.1.x.
**Server only**: requiring it on a client raises.

```toml
# wally.toml (with pesde: pesde add wally#ericplane/signet-guards --alias SignetGuards)
[dependencies]
SignetGuards = "ericplane/signet-guards@VERSION"
```

roblox-ts: `npm i @rbxts/signet-guards`.

```lua
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local arena = require(ReplicatedStorage.Shared.Net.Arena).Server

arena.Swing.Guard(Guards.All(
	Guards.Distance(function(_, swing) return swing.target end, 8), -- reach plus a ping allowance
	Guards.Cooldown(0.5)
))
```

A refused event is dropped (a call answers `Rejected`) and uses up nothing: a swing out of reach starts no cooldown.
Signet reports it with the reason, such as `Distance: 62.4 studs away, 53.6 allowed`, as an `Info` violation by
default (`Server.GuardStrike = "None"`), never a strike unless you opt into `"Low"`: honest laggy players fail
lag-sensitive rules.

A limit can be a function, so one event can have a different cooldown for each weapon. `Forget` clears what a guard
remembers about one player, such as the checkpoints of a lap, and `ForgetAll` clears it for everyone.

Guide: [Guards](https://github.com/ericplane/Signet/blob/main/docs/guide/guards.md). License: Apache-2.0.
