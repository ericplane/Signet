# Getting Started

Signet carries your game's traffic between the server and its players. You describe what travels once, in a shared
module. Both sides then get typed functions to send and receive it.

This page takes three short scripts and about fifteen minutes. At the end a client plays an emote that everyone sees,
buys a sword, and watches its coins change. You only need to know how to create scripts in Roblox Studio.

## First: which of the three is it?

Everything a game sends is one of three things. Ask which one before you write anything:

| What you have | Use | Send and receive | A player who joins later |
|---|---|---|---|
| Something **happens**: an emote, a hit, a sound | an event: `Net.ToServer`, `Net.ToClient` | `Fire`, `On` | missed it |
| Something **is**, and changes: coins, health, the round's phase | a value: `Net.Value` | `Set`, `Observe` | gets it as it is now |
| Someone **asks**: buy this, may I join | a call: `Net.Call` | `Try`, `Handle` | asks when they need it |

A score is a value, not an event: with an event you would have to send it again to everyone who joins. A purchase is a
call, not an event: the client wants to know whether it worked.

<span id="install"></span>

## 1. Install Signet

- **Studio only:** download `Signet.rbxm` from the [GitHub release](https://github.com/ericplane/Signet/releases). Make
  a folder named `Packages` in `ReplicatedStorage` and insert the file there.
- **Rojo and Wally:** add this to `wally.toml`, run `wally install`, and mount the `Packages` folder under
  `ReplicatedStorage`:

  ```toml
  [dependencies]
  Signet = "ericplane/signet@0.1.0"
  ```

pesde, roblox-ts and a copied folder work too: see [other ways to install](#other-ways-to-install).

Then turn on Luau's **new type solver**, which works out Signet's types. Select **Workspace** and set
`UseNewLuauTypeSolver` to `Enabled` in the Properties window. With Rojo, write it in the project file:

```json
"Workspace": { "$properties": { "UseNewLuauTypeSolver": "Enabled" } }
```

Keep the `--!strict` line at the top of each script below: without it the editor reports nothing.

Signet runs without the new solver, but then the editor does not know its types and cannot point out a misspelled field. If your
place has to stay on the old solver, see [without the new solver](#without-the-new-type-solver).

## 2. Declare what travels

Both sides share this file. Make a ModuleScript at **ReplicatedStorage.Shared.Net.Game** (`Shared` and `Net` are
folders):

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

This is a **define**: a name and a list of members. Each `t.*` says what a member carries. Signet makes the Luau type,
the bytes that are sent and the server's check from it.

- `t.U32` is a whole number that is not negative, `t.Bool` is true or false, `t.Enum` is one of the strings you list,
  and `t.Player` is a player. A plain table of these is a table with those fields.
- Some take settings and need parentheses, such as `t.String(20)` for up to 20 bytes of text. The others are written
  without. [Choosing types](types.md) has them all.

## 3. Answer on the server

Make a Script at **ServerScriptService.Game**:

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

`.Server` is the define as the server may use it. The server listens to `Emote`, sends `Emoted`, sets `Coins` and
handles `Buy`.

Signet has already checked the *shape* of what arrives: `item` is `"sword"` or `"bow"`. Whether the player *may* do it
is yours to check. Here the server looks up the price and the coins itself. Never let a client send either of them.

## 4. Use it on the client

Make a LocalScript at **StarterPlayer.StarterPlayerScripts.Game**:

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

`Try` waits for the answer and returns a table. `reply.Ok` says whether an answer came at all, and `reply.Value` is what
the handler returned.

## 5. Play

Press **Play** and open the **Output** window. You see this, with your own name:

```text
coins 100
coins 40
Builderman does wave
bought a sword: true
```

The last three lines can come in another order: a value travels beside the events and may arrive first. A second later
Studio also prints an `ATTACK_SURFACE` warning because `Emote` and `Buy` have no
[Guard](concepts.md#guards-semantic-validation) yet (see below).

You made no remotes, ran no build step and did not have to care which script started first. What a client fires before
it is connected waits, and is sent when it is.

## Four things to know from the start

- **Members take a dot, objects take a colon.** `net.Emote.Fire("wave")`, but `connection:Disconnect()`. With a colon,
  Signet stops with `data is the event object itself; call it with '.' not ':'`.
- **A wrong value is an error on your line.** `net.Emote.Fire("jump")` stops in Studio with
  `Game.Emote.Fire: data: expected "wave" | "dance" (t.Enum), got "jump"`. On a live server the event is dropped
  and logged instead.
- **Clients have a rate limit.** By default a client can fire an event 60 times a second and make a call 20 times a
  second. Events over the limit are dropped and Studio says so; calls over it fail with `"RateLimited"`.
  [Rate limits](concepts.md#rate-limits) shows how to change it.
- **When something does not arrive, ask.** Type this into the command bar while you play, and Signet prints what was
  dropped and why: `require(game.ReplicatedStorage.Packages.Signet).Debug.Why("Game.Emote")`
  ([Diagnostics](diagnostics.md#my-event-never-arrives)).

> [!IMPORTANT]
> **Check what a client may do**
> A cheater can send any value your types allow, as often as the rate limit allows. For everything a client sends, let
> the server decide from what it knows, as `Buy` does, or refuse it in a
> [Guard](concepts.md#guards-semantic-validation): too far away, too soon, not theirs.

## What to read next

- [Concepts](concepts.md): the first part is enough for most games.
- [Common cases](recipes/common-cases.md): coins and a leaderboard, rounds and a lobby, a weapon, an inventory, enemies.
- [Coming from RemoteEvents](migration/remote-events.md): what each line of your old code becomes.

Look up the rest when you need it. The [guide's overview](index.md) lists every page.

## Other ways to install

| You use | Do this |
|---|---|
| pesde | `pesde add wally#ericplane/signet --alias Signet` (below) |
| roblox-ts | `npm i @rbxts/signet` (see [roblox-ts](roblox-ts.md)) |
| A submodule or a copied folder | mount its **project file**, not its `src` folder (below) |

pesde installs Signet from Wally's registry, which your `pesde.toml` has to name. A package from there has its types
only with a `sourcemap_generator` script, which [pesde's guide](https://docs.pesde.dev/guides/dependencies/) explains.

```toml
[wally_indices]
default = "https://github.com/UpliftGames/wally-index"
```

A submodule or a copied folder is mounted like this:

```json
"Packages": { "$className": "Folder", "Signet": { "$path": "vendor/Signet/default.project.json" } }
```

The project file keeps the run context of Signet's two Boot scripts. A bare `src` mount still works: Signet notices that
Boot never ran, starts itself two Heartbeats later and logs `NO_BOOT` once.

SignetTest, the kit for tests, is a file of the same GitHub release: `SignetTest.rbxm`. Put it into a place you test in,
never into one you publish ([Testing](testing.md)).

> [!WARNING]
> **Move a Creator Store model before you use it**
> Move Signet out of the insert container into `ReplicatedStorage.Packages`. Inserted models are sandboxed, and a
> sandboxed remote cannot carry traffic (`SANDBOXED_REMOTE`).

### Without the new type solver

Strict scripts stay on the old solver unless the place opts in, and nonstrict scripts report nothing at all: a
misspelled field would be silent. If your team cannot switch, generate static types with `signet types --luau`, which
work on both solvers ([CLI](cli.md)), or type the package as `any`:
`local Net: any = require(ReplicatedStorage.Packages.Signet)`.

> [!NOTE]
> **luau-lsp and two buffer functions**
> If luau-lsp checks your `Packages` folder, a version whose Roblox definitions lack `buffer.readvectorf32x3` and
> `buffer.writevectorf32x3` (1.70.1 among them) reports those two names in Signet's codec modules. The code runs the
> same either way, because Signet checks for them when it loads.
