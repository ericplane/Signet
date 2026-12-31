# Testing Your Game

You can test your game's networking without starting a server or opening a second client. **SignetTest** runs the
**full** path (encode, seal, gate, decode, validate and dispatch) between one simulated server and any number of
simulated clients in one VM, with a deterministic clock, scheduler and random source. The same spec runs headless
under Lune and in Studio.

This page shows a first loopback test, how to test your own server code, then network conditions, fuzzing, races and
mocks for UI stories.

## Install SignetTest

SignetTest is a file of each [GitHub release](https://github.com/ericplane/Signet/releases): `SignetTest.rbxm`. Take the
one of the Signet version your game uses, and put it next to Signet in a place you only test in.

- **Studio:** insert the file into `ReplicatedStorage.Packages`, the folder that holds Signet.
- **Rojo:** save it in your repository, such as `tests/SignetTest.rbxm`, and add it to the project you test with, not to
  the one you publish:

  ```json
  "Packages": {
  	"$path": "Packages",
  	"SignetTest": { "$path": "tests/SignetTest.rbxm" }
  }
  ```

SignetTest uses the Signet beside it, so your specs run against the copy your game runs. When you update Signet, replace
the file too: SignetTest refuses to load beside another version and says which one it needs.

> [!TIP]
> **Types in VS Code**
> luau-lsp cannot read types out of a model file. If you write your specs outside Studio, copy the release's `testkit`
> folder from the repository and mount that folder instead of the file.

> [!CAUTION]
> **SignetTest must never replicate to clients**
> Keep it out of anything that ships. Its `Forge` encoder writes out-of-schema values on purpose, and would be a
> maintained exploit kit if it replicated to live clients. Through its normal seam it refuses to start on a live client
> (`Net._Internal` is `nil` there; Studio, including Team Test, and Lune have it), but that is not a protection: an
> exploiter can re-enable the seam in a copy of Signet, or hand `Forge` Signet's codec modules directly.

## Write a loopback test

This spec uses the `Combat` define from [Concepts](concepts.md) with the `Aim` event from
[Delivery](delivery.md#choose-a-delivery-mode) in it. It fires a hit from one simulated player, checks
that the server received it, then sends two attacks and checks that each one became a violation:

```lua
--!strict
-- Combat.spec.luau (Jest-Lua in Studio, or under Lune with a Roblox host)
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SignetTest = require(ReplicatedStorage.Packages.SignetTest)
local Combat = require(ReplicatedStorage.Shared.Net.Combat)

it("delivers a hit and rejects garbage", function()
	local sim = SignetTest.Loopback(Combat, { Players = 2, Seed = 7 })
	local alice = sim.Players[1]
	local got = {}
	sim.Server.Hit.On(function(player, hit) table.insert(got, { player, hit.crit }) end)
	local target = workspace:WaitForChild("Baseplate") :: BasePart
	sim.As(alice).Hit.Fire({ target = target, weapon = "sword", charge = 1, crit = true })
	sim.Step() -- one frame: client flush, server gate + dispatch
	expect(got[1][1]).toBe(alice)

	sim.Forge(alice, "Aim", Vector3.new(4, 0, 0)) -- encoded with send validation OFF
	sim.Step() -- sealed correctly, but out of schema
	expect(sim.Violations(alice)[1].Kind).toBe("Range") -- high severity; no listener ever sees it

	sim.Inject(alice, "R", buffer.create(32)) -- raw bytes straight into the gate
	sim.Step()
	expect(sim.Violations(alice)[2].Kind).toBe("Replay") -- rejected before any MAC work
	sim.Destroy()
end)
```

## Run the spec

`it` and `expect` above are Jest-Lua's. A sim needs neither: it is plain Luau, so any test runner will do, and so
will a Script that calls `assert`. Run your specs in Studio, on the server of the place you test in, while the game
runs.

The packages bring no way to run a spec outside Studio. Signet's own suite runs these specs under Lune on a mock of the
engine that lives in its repository (`lune/host`), and [`signet fuzz`](cli.md#fuzz) runs your handlers on that mock
from the command line, in CI for example.

## Test your own server code

A script that asks for `Game.Server` itself talks to the real network, not to a sim. So put what the server does into a
function that takes the face:

```lua
--!strict
-- ServerScriptService/ShopLogic.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Game = require(ReplicatedStorage.Shared.Net.Game)

local PRICES: { [string]: number } = { sword = 60, bow = 80 }

return function(net: typeof(Game.Server)) -- your script calls it with Game.Server, a test with sim.Server
	net.Buy.Handle(function(player, item)
		local left = net.Coins.GetFor(player) - PRICES[item]
		if left < 0 then
			return false
		end
		net.Coins.SetFor(player, left)
		return true
	end)
end
```

The script in your game is then one line: `require(ServerScriptService.ShopLogic)(Game.Server)`. If the module also
uses `Net` itself (`Net.Group`, `Net.Now`, `Net.Server.*`), pass `Net` as a second argument in the game and
`sim.ServerNet` in tests. The same goes for what the module takes from the engine. A wait becomes `sim.Wait`: a sim's
time passes only in `sim.Step` and `sim.Run`, so a `task.wait` in a handler or in a round's loop never ends in a test.
`Players:GetPlayers()` becomes `sim.Players`, and `Players.PlayerAdded` becomes `sim.OnPlayerAdded`. Start a loop
that runs for the whole game, such as the rounds, with `sim.Spawn`.

A test hands the module the face of a sim and plays the client:

```lua
-- ShopLogic.spec.luau
local Game = require(ReplicatedStorage.Shared.Net.Game)
local installShop = require(ServerScriptService.ShopLogic)

it("sells one sword, and no second one", function()
	local sim = SignetTest.Loopback(Game, { Players = 1 })
	installShop(sim.Server)
	local client = sim.As(sim.Players[1])
	local first = sim.Await(function() return client.Buy.Invoke("sword") end)
	local second = sim.Await(function() return client.Buy.Invoke("sword") end)
	expect(first).toBe(true)
	expect(second).toBe(false)
	sim.Step()
	expect(client.Coins.Get()).toBe(40)
	sim.Destroy()
end)
```

## The sim

`SignetTest.Loopback` returns a **sim**. These are its members:

| Member | What it does |
|---|---|
| `sim.Players` | the simulated players (fake `Player` tables Signet treats as players) |
| `sim.Server` | the bundle's server face, bound to the simulated server |
| `sim.As(player)` | that player's client face |
| `sim.ServerOf(bundle)`, `sim.AsOf(bundle, player)` | the same for any bundle of the sim: the first argument or one of `Defines` |
| `sim.ServerNet`, `sim.ClientNet(player)` | `Net` for that runtime (`Server.*`, `Client.*`, `Use`, `Stats`, `Group`, `Debug.Why`, `Debug.Trace`, ...); only `Stop` raises, since `sim.Destroy()` ends a sim |
| `sim.Step(frames?)` | runs whole frames (default 1), then up to 8 more while traffic is still on its way, so unless you gave the link more latency than that, what you fired has arrived when it returns; `sim.Run` keeps exact time |
| `sim.Run(seconds)` | runs frames for that much simulated time, to the nearest frame |
| `sim.Await(fn, maxFrames?)` | runs `fn` in a sim thread (so `Invoke` and `Wait` can yield) and steps until it returns |
| `sim.Spawn(fn, ...)` | starts a sim thread without waiting |
| `sim.Wait(seconds?)` | yields a sim thread (a handler, a listener) on the sim's clock: a stand-in for a DataStore round trip |
| `sim.OnPlayerAdded(fn)`, `sim.OnPlayerRemoving(fn)` | `Players.PlayerAdded` / `PlayerRemoving` of the sim, for your join and leave code (load and save); players already in the sim are not passed |
| `sim.AddPlayer({ UserId, LoadDelay, Blake3 })` / `sim.RemovePlayer(p)` | joins and leaves mid-test; `Blake3 = false` gives that client no Blake3 (a hybrid server refuses it with `"Crypto"`) |
| `sim.Stall(frames)` | the server stops processing for that long (hitches, backlogs); look inside a stall with `sim.Run`, since `sim.Step` runs on until the traffic has arrived |
| `sim.Forge(player, path, ...values)` | sends values with that client's validation and rate mirror **off**, sealed correctly: exactly what a T2 exploiter sends. For a `Net.Call` it sends the request and returns a handle: `handle.Settled()`, `handle.Result()` (a `CallResult` once the server answered or the call timed out) |
| `sim.ForgeCall(player, path, key, ...values)` | the same for a call, with the idempotency key you choose (replay tests); `sim.Forge` gives an `Idempotent` call a fresh key |
| `sim.Inject(player, lane, frame, ...refs)` | raw bytes into the server's gate (`"H" "R" "B" "U" "V"`) |
| `sim.Violations(player)` | the `Net.Violation` list for that player, oldest first, as `Net.Server.OnViolation` reports them: a refused Guard is in it with `Severity = "Info"` and its text as `Reason`, and more of one kind within a second are folded into one entry (`Count`) |
| `sim.Stats()` | the server's `Net.NetStats` |
| `sim.Destroy()` | releases everything |

## Sim options

`SignetTest.Loopback(bundle, options)` takes these options:
`{ Players, Seed, Conditions, Config, Defines, Manual, LoadDelay, Mode, Blake3 }`.

- `Conditions = { Latency, Jitter, Loss, Duplicate, Reorder, Resend }` turns a sim into a soak test. `Loss`,
  `Duplicate` and `Reorder` act on unreliable messages. With `Resend = seconds`, a lost reliable message arrives that
  much later and holds the reliable traffic behind it, as on a real connection.
- `Config` is a `Net.Config` for the simulated server, and `Mode` a shorthand for its `Profile.Mode`.
- `Seed` (1 by default) seeds the sim's random source. The same seed gives the same run, lost messages included. Only
  which of several players a server turns to first within one frame is open, as on a live server.
- `Manual = true` returns before the handshakes ran, so a test can watch them: step the sim yourself.
- `LoadDelay` is how many seconds after joining each client's scripts start; `sim.AddPlayer` can set its own.
- `Defines = { Shop, ... }` registers more bundles in the same sim, so one session carries them all. Reach them with
  `sim.ServerOf(Shop)` and `sim.AsOf(Shop, player)`, and forge into them with a path that starts with the define's
  name (`sim.Forge(alice, "Shop.Buy", ...)`).
- `Blake3 = false` takes Blake3 away from the simulated server, which then tags everything with Poly1305 and logs
  `BLAKE3_UNAVAILABLE`.

Sims sign like a live game: by default the client's frames with the hybrid MAC (and the server's too with
`Profile.ServerToClient = "Signed"`), hashing with the host's EncodingService Blake3 in Lune and in Studio. Sims
behave like Studio, too: an invalid outgoing value errors at the call, and so does a misspelled optional field.

A sim's server runs without its two budgets of real CPU time, the shield (`Config.Server.ShieldCpu`) and the
per-player handler budget (`Config.Server.HandlerCpu`), unless the config sets them. On a busy test machine they
would hold a sim's reliable frames and shed its unreliable events, and a test would fail now and then. A test of
either sets it, or gives an event its own `HandlerCpu`: from then on the sim's server measures how long your handlers
really take. `SignetTest.Fuzz` still fails a case slower than the handler budget a live server has (`MaxCpu`).

A sim also skips two things a live game does before the first handshake: its clients start at once, without the
staged module loading and the early Hello of a real client, and its server takes `Config` from the options instead of
requiring `ServerScriptService.SignetConfig`. A test of your `SignetConfig` module passes its table as `Config`.

Here is a sim with four players on a lossy network, and a fifth who joins late and calls the shop:

```lua
local Shop = require(ReplicatedStorage.Shared.Net.Shop)
local sim = SignetTest.Loopback(Shop, {
	Players = 4,
	Seed = 42,
	Conditions = { Latency = 0.08, Jitter = 0.02, Loss = 0.05, Duplicate = 0.01, Reorder = 0.02 },
	Config = { Server = { Policy = "Report" } },
})
sim.Server.Catalog.Handle(function(player)
	return { { id = 1, name = "Sword", rarity = "rare" } }
end)
local bob = sim.AddPlayer({ LoadDelay = 0.5 })
sim.Run(2)
local catalog = sim.Await(function()
	return sim.As(bob).Catalog.Invoke() -- yields in the sim thread until the reply crosses the simulated network
end, 120)
expect(catalog[1].name).toBe("Sword")
sim.Destroy()
```

## Fuzzing your handlers

Most exploits send values your schema accepts and your code mishandles: a zero divisor, a negative quantity, an
empty name, a full-length array, another player's tool. `SignetTest.Fuzz` sends such values to one client-to-server
member of a sim, through the full path, and stops at the first case that breaks your code. This spec fuzzes the
shop's `Buy` against its real handler:

```lua
-- Shop.spec.luau: every request the schema allows, against the real handler
it("Buy survives every valid request", function()
	local sim = SignetTest.Loopback(Shop, { Players = 2 })
	local coins: { [Player]: number } = {}
	local function reset()
		for _, player in sim.Players do
			coins[player] = 100
		end
	end
	sim.Server.Buy.Handle(function(player, request)
		local price = 10 * request.qty
		if coins[player] < price then
			return { Ok = false, Error = "not-enough-coins" }
		end
		coins[player] -= price
		return Net.Ok({ coins = coins[player], item = { id = request.item, name = "Sword", rarity = "common" } })
	end)
	SignetTest.Fuzz(sim, "Buy", {
		Cases = 300,
		Reset = reset, -- before every case, so each one starts from the same state
		Check = function(case) -- after every case: return false (or raise) to fail it
			return coins[case.Player] >= 0
		end,
	})
	sim.Destroy()
end)
```

- **What it sends.** Only values the schema accepts. The first cases put every field at its simplest value, then at
  its largest, then at its smallest. After that, each field takes an edge value 30 % of the time (`Edge`): 0, the
  bounds and the bounds ± 1, empty and full-length strings, arrays and maps, multibyte text, `-0`, `nil` optionals,
  the first and last enum members, `now - MaxRewind` timestamps, and another player's Instance. `Edge = 0` sends
  uniform random values only. Instance fields pick from the sim's players and the `Instances` you pass (in the
  game, for example under `workspace`; a player owns what sits in their `Character` or `Backpack`).
- **What fails a case.** A listener, guard or handler that raises, a call whose reply fails its schema
  (`HandlerError`), a `Check` that returns false (`Invariant`), a case whose longest frame takes more CPU than
  `MaxCpu` (`HandlerCpu`; by default the `HandlerCpu` burst, 50 ms), or a call that never answers (`Unanswered`). A
  case Signet refuses (a guard, a rate limit) is counted, not a failure. Cases are paced at the member's rate limit.
- **What you get.** The failing value is shrunk to the smallest one that fails the same way, and `Fuzz` raises with
  a spec to paste. Without the coin check above, it prints:

```text
SignetTest.Fuzz: Shop.Buy failed (HandlerError) on case 2 of 300, seed 1:
  the handler's reply failed the response schema (HandlerError)
The shrunk case as a spec, ready to paste:
-- SignetTest.Fuzz: Shop.Buy failed (HandlerError) on case 2 of 300, seed 1; shrunk in 15 replays.
-- the handler's reply failed the response schema (HandlerError)
it("Shop.Buy: fuzz case 2, seed 1", function()
	-- sim: the sim of the failing run; check, reset: the options it passed
	local player = sim.Players[1]
	SignetTest.Fuzz(sim, "Buy", {
		Cases = { { item = 0, qty = 11 } },
		From = player,
		Check = check,
		Reset = reset,
	})
end)
```

### Fuzz options

`SignetTest.Fuzz` takes `{ Cases, Seed, Edge, From, Instances, Custom, Check, Reset, MaxCpu, Shrinks, Raise, Race }`
(`Race` is the next section):

- `Cases` is a count (default 200) or a list of values to send exactly. The same `Seed` sends the same values.
- `Custom` gives sample values for `t.Custom` codecs by `Id`.
- `Shrinks` caps the replays spent shrinking (default 400).
- `Raise = false` returns the failure in the report (`Failure.Kind`, `Message`, `Value`, `Shrunk`, `Spec`) instead
  of raising.

Fuzz complements Guards and server authority; it does not replace them ([security](security.md)). To fuzz every
client-to-server member of your defines at once, from CI for example, use [`signet fuzz`](cli.md#fuzz).

## Racing your handlers

The most damaging exploits in trading and simulator games are duplications. A client sends the same request several
times at once, or leaves while a handler waits on a DataStore, and a grant happens twice or a charge never happens.
`Race` makes `Fuzz` send every case that way. This spec checks that `Buy` never mints swords, with copies at once
and a player who leaves mid-purchase:

```lua
-- Shop.spec.luau: Buy against duplication, with requests at once and a player who leaves mid-purchase
it("Buy never mints swords", function()
	local sim = SignetTest.Loopback(Shop, { Players = 1 })
	local saved: { [number]: { coins: number, swords: number } } = {} -- the DataStore, by UserId
	local sessions: { [Player]: { coins: number, swords: number } } = {}
	sim.OnPlayerAdded(function(player) -- Players.PlayerAdded: load
		sessions[player] = table.clone(saved[player.UserId] or { coins = 100, swords = 0 })
	end)
	sim.OnPlayerRemoving(function(player) -- Players.PlayerRemoving: save
		saved[player.UserId] = table.clone(sessions[player])
		sessions[player] = nil
	end)
	sim.Server.Buy.Handle(function(player, request)
		local session = sessions[player]
		local price = 10 * request.qty
		if session.coins < price then
			return { Ok = false, Error = "not-enough-coins" }
		end
		session.coins -= price -- charge and grant in ONE step, before any yield
		session.swords += request.qty
		sim.Wait(0.5) -- then the slow part: a DataStore round trip on the sim's clock
		return Net.Ok({ coins = session.coins, item = { id = request.item, name = "Sword", rarity = "common" } })
	end)
	SignetTest.Fuzz(sim, "Buy", {
		Race = { Copies = 4, Leave = "MidHandler" },
		Reset = function()
			table.clear(saved)
			for _, player in sim.Players do
				sessions[player] = { coins = 100, swords = 0 }
			end
		end,
		Check = function(case) -- no coins minted, none below zero
			local session = sessions[case.Player]
			return session.coins >= 0 and session.coins + 10 * session.swords == 100
		end,
	})
	sim.Destroy()
end)
```

- **Copies.** Each case goes out `Copies` times in one frame (default 2), every call with its own idempotency key.
  Fuzz never sends more than the server allows one client: a call's `InFlight`, the rate limit's burst and the
  events burst cap it, and `report.Copies` says what was left. `Buy` above has `InFlight = 1`, so Signet runs one
  `Buy` per player at a time and the copies are capped at 1: the leave is what races it. Copies the honest client's
  own rate mirror would drop go out directly, past it, as `sim.Forge` sends them; the rest use the client face.
- **With.** `With = { "Shop.Sell" }` sends each of those members once, in path order, through the client face,
  while a handler of the case is suspended: a sell, a trade or a withdrawal that lands between your handler's check
  and its write. A `With` call that raises or never answers fails the case like a copy.
- **Leave.** `Leave = "MidHandler"` removes the player while a handler is suspended (your `OnPlayerRemoving` code
  saves), waits for the handlers parked in `sim.Wait` (a handler suspended on anything else is not waited for),
  then a player with the same UserId joins (your `OnPlayerAdded` code loads) and sends the next cases. With copies
  or `With` members, only the odd-numbered cases leave: a leave can hide what the copies break.
- **Yield on the sim's clock.** Handlers wait with `sim.Wait(seconds)` (in your DataStore stub, for example), so a
  race replays frame for frame.
- **What fails.** The kinds of a plain run, without `HandlerCpu` (copies share frames), plus a handler that raised
  after its player left. A failing case is replayed alone: if it fails alone too, it is reported and shrunk as a plain
  failure. If it passes alone, the failure is `Kind = "Race"`, with `Cause` (how it failed) and `Race`, the
  interleaving: each copy (sent through the face or directly; it ran, was refused, or was suspended when the player
  left), the most handlers suspended at once, the `With` sends and where the leave fell. The race is shrunk to the
  fewest copies, without the leave or `With` members it does not need, and then to the smallest value, and the spec
  replays it on the sim's scheduler. Move the charge after the wait (the grant stays before it) and it prints:

```text
SignetTest.Fuzz: Shop.Buy failed (Race) on case 1 of 200, seed 1:
  Check returned false
  1 copy: 1 suspended when the player left; the player left at frame 1 with 1 handler suspended and rejoined
The shrunk case as a spec, ready to paste:
-- SignetTest.Fuzz: Shop.Buy failed (Race) on case 1 of 200, seed 1; shrunk in 2 replays.
-- Check returned false
-- 1 copy: 1 suspended when the player left; the player left at frame 1 with 1 handler suspended and rejoined
it("Shop.Buy: race case 1, seed 1", function()
	-- sim: the sim of the failing run; check, reset: the options it passed
	local player = sim.Players[1]
	SignetTest.Fuzz(sim, "Buy", {
		Cases = { { item = 0, qty = 1 } },
		From = player,
		Race = { Copies = 1, Leave = "MidHandler" },
		Check = check,
		Reset = reset,
	})
end)
```

### Race options

`Race = { Copies, With, Leave }`:

- `Copies` is 1 to 16 (1 needs `With` or `Leave`).
- `With` is a list of member paths, each sent once. A printed spec gives their values by path instead, one per case.
- `Leave` is `"MidHandler"`.

`Check` sees `case.Race` (how the case ran) and `case.Player`, the player who rejoined after a leave. Every other
option works as in a plain run.

## Edit mode: mocks for stories and UI

Outside Play (plugins, stories, Hoarcekat), faces are inert: `Fire` does nothing, and `Invoke` and `Try` raise at once
because no server would ever answer. To preview UI that calls the server, `SignetTest.Mock` answers calls and
`SignetTest.Emit` fires a listener locally:

```lua
--!strict
-- ShopButton.story.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SignetTest = require(ReplicatedStorage.Packages.SignetTest)
local shop = SignetTest.Mock(require(ReplicatedStorage.Shared.Net.Shop).Client, {
	Buy = function(request)
		return { Ok = true, Value = { coins = 50, item = { id = request.item, name = "Sword", rarity = "rare" } } }
	end,
})
SignetTest.Emit(shop.Stock, { [12] = 3 })
```

`Emit` takes what the listener receives: every argument of a tuple event, and on a server face the sending player
first (`SignetTest.Emit(sim.Server.Hit, player, hit)`).

## Tips

- **Define names are VM-wide.** Two spec files that both define `"Combat"` from different modules collide;
  require the same module, or give test-only defines unique names.
- Prefer `SignetTest.Loopback` over real remotes for anything that crosses the network: it is deterministic and
  identical in Lune and Studio.
- A sim's clock starts at 0, and so does a Guard's `ctx.LastAccepted`. Call `sim.Run(1)` before the first event when a
  Guard of your own compares the two, or it refuses that event as too soon. In a live game the clock is far from 0.
- [SignetGuards](guards.md) take the sim's clock from `ctx.Now`, so `sim.Run(0.5)` lets a `Guards.Cooldown(0.5)` pass. A
  tuple face passes no context, and its cooldown follows the real server clock instead: test the rule on a struct face.
  `HitAt` needs the positions of each step: call `Guards.Sample(sim.ServerNet.Now())` after `sim.Step()`.
- Guards that look at a player need something to look at: set `player.Character = model` and, for `Owner`,
  `player.Backpack = backpack`. Signet looks there too, for `t.Ref(..., { Owner = "Self" })` and for `Net.Near`. Put
  both in `workspace`, because an event drops an Instance that is outside the game. For `HitAt`, call
  `Guards.Track(model)` as well: the guards do not see simulated players join.
- A guard that refuses returns its reason as well, and Jest's `expect` takes one value only. When a spec calls a guard
  itself, put the call in parentheses: `expect((guard(player, shot))).toBe(false)`.
- Forge the attacks your Guards exist for (out-of-range values, too-fast fires, other players' Instances) and
  assert on `sim.Violations` and on what your listeners did **not** receive.
- Make every call inside `sim.Await` (or `sim.Spawn`), and every `Wait` and `WaitReady` too. In the test itself they
  would never return, because nothing steps the sim while the test waits. After two seconds without a frame of the sim
  they raise and say so. Until then they wait as usual, so another thread of the test may step the sim.
- A sim's players belong to that sim. Give one to your game's own `Net` or to `Game.Server`, and the error (for a send,
  the warning in the output) tells you to hand your code `sim.ServerNet` and `sim.Server`.
