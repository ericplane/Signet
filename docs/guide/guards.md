# Guards

Signing stops generic tools. It does not stop an exploiter who `require`s your definitions and calls
`Swing.Fire(...)` with values your schema accepts. The schema checks the *shape* of what arrives; only the server can
decide whether it is *allowed*: is the target in reach, is the weapon off cooldown, does the player own that tool.

That is the job of a [Guard](concepts.md#guards-semantic-validation). Every client-to-server member needs one or
server authority ([Security](security.md#what-your-game-must-still-do)). This page shows you the ready-made guards,
so you do not have to write the common rules yourself. One of them, a cooldown of half a second for each player:

```lua
arena.Swing.Guard(Guards.Cooldown(0.5))
```

**SignetGuards** is an optional add-on package of lag-aware guards for the rules every game writes: reach,
cooldowns, rates, ownership, lag-compensated hits and more ([the list](#the-guards)). You combine them with `All`,
`Any` and `Not`. It has no dependencies: it never requires Signet, and its guards only match Signet's `Guard`
signature, so it fits any Signet 0.1.x.

> [!IMPORTANT]
> **Server only**
> Requiring SignetGuards on a client raises.

## Install SignetGuards

With Wally, add it to your dependencies:

```toml
[dependencies]
SignetGuards = "ericplane/signet-guards@0.1.0"
```

With pesde: `pesde add wally#ericplane/signet-guards --alias SignetGuards`, once your `pesde.toml` names
[Wally's registry](getting-started.md#other-ways-to-install). Every GitHub release also carries `SignetGuards.rbxm`; put
it anywhere your server scripts can require it.

## A quick look

This example guards an arena game's events. The define is shared, as always:

```lua
-- ReplicatedStorage/Shared/Net/Arena.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Arena", {
	Swing = Net.ToServer({ target = t.Instance.Model }, { RateLimit = "Action" }),
	Dash = Net.ToServer({ to = t.Vector3() }, { RateLimit = "Action" }),
	Equip = Net.ToServer({ tool = t.Instance.Tool }),
	Place = Net.ToServer({ block = t.Instance.BasePart, height = t.F32 }),
	Emote = Net.ToServerArgs(function(id: number) end)(t.U8),
	Move = Net.ToServerArgs(function(to: Vector3, sprinting: boolean) end)(t.Vector3(), t.Bool),
	Drive = Net.ToServer({ at = t.Vector3() }, { RateLimit = "Input" }),
	Shoot = Net.ToServer({ part = t.Instance.BasePart, at = t.Vector3(), when = t.Timestamp }, { RateLimit = "Action" }),
})
```

Attach the guards in a server script:

```lua
-- ServerScriptService/ArenaGuards.server.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local arena = require(ReplicatedStorage.Shared.Net.Arena).Server

-- a melee swing: the target is within reach (plus a lag allowance) and the swing is off cooldown
arena.Swing.Guard(Guards.All(
	Guards.Distance(function(_, swing) return swing.target end, 8),
	Guards.Cooldown(0.5)
))

-- a dash: it lands at most 30 studs away, once every 1.5 seconds
arena.Dash.Guard(Guards.All(
	Guards.Distance(function(_, dash) return dash.to end, 30),
	Guards.Cooldown(1.5)
))

-- only a tool the player holds or carries (Character or Backpack)
arena.Equip.Guard(Guards.Owner(function(_, equip) return equip.tool end))

-- blocks go inside the arena, at a sane height
arena.Place.Guard(Guards.All(
	Guards.Within(function(_, place) return place.block end, workspace:WaitForChild("Arena")),
	Guards.Range(function(_, place) return place.height end, 0, 64)
))

-- a tuple face takes the same guards
arena.Emote.Guard(Guards.Cooldown(2))
```

A refused event is dropped before any listener, `Net.Iter` or handler sees it, and a call answers `Rejected`. Signet
counts it in the definition's `Dropped.Guard` and reports it through `OnViolation` as an `Info` violation, with the
name of the guard and [why it refused](#which-guard-refused-and-why). By default a refusal is **never a strike**
([why](#lag-ping-and-griefing)).

**A refused event uses up nothing.** A swing that is out of reach does not start the cooldown, whichever guard comes
first, and also when the two sit in separate `.Guard(...)` calls of the same event. A
[ticket](security.md#tickets-a-one-time-permission) stays good too.

## The guards

Each guard checks one rule. The last column says what it keeps per player between events:

| Guard | Passes when | Remembers per player |
|---|---|---|
| [`Guards.Cooldown(seconds, { Slack, Key, MaxKeys })`](#cooldown) | `seconds` passed since this player's last accepted event, or since the last one with this `Key`; up to `Slack` (0.1 s) early is let through | when the next event is due |
| [`Guards.Rate(count, seconds, { Key, MaxKeys })`](#rate) | fewer than `count` events passed it in the last `seconds` (an exact sliding window), per player or per `Key` | the last `count` pass times |
| [`Guards.Budget(getCost, perSecond, { Burst, Key, MaxKeys })`](#budget) | the event's cost fits a bucket that refills `perSecond` (at most `Burst` saved up) | the bucket |
| [`Guards.Distance(getTarget, maxStuds, { Slack, PingSpeed, From })`](#distance) | the player is within `maxStuds + Slack + PingSpeed x ping` of the target (`Slack` 2 studs by default) | nothing |
| [`Guards.MaxSpeed(getPosition, studsPerSecond, { Slack, From, MaxPause })`](#maxspeed) | a stream of claimed positions moves no faster than `studsPerSecond`, plus a bounded lag allowance | the last accepted claim and the allowance left |
| [`Guards.LineOfSight(getTarget, { From, Slack, Raycast })`](#lineofsight) | nothing blocks a ray from the player's head to the target (a hit within `Slack`, 1 stud, counts) | nothing |
| [`Guards.HitAt(getTarget, getPoint, getStamp, { Radius, Slack, Interp, Band })`](#hitat-lag-compensated-hits) | the claimed hit point is within `Radius + Slack` of where the target was when the player fired | an average of the ping |
| [`Guards.Range(getValue, min, max)`](#range) | the value is a finite number in `[min, max]` | nothing |
| [`Guards.OneOf(getValue, allowed)`](#oneof) | the value is in a server-side set (`{ [value]: true }`), or your predicate accepts it | nothing |
| [`Guards.Matches(getClaim, getTruth, tolerance?)`](#matches) | the client's claim equals the server's truth (numbers and Vector3s within `tolerance`) | nothing |
| [`Guards.Owner(getInstance, { Attribute })`, or `{ OwnerOf }`](#owner) | the instance is in the player's Character or Backpack; with `Attribute` or `OwnerOf`, that alone says whose it is | nothing |
| [`Guards.Within(getInstance, container)`](#within) | the instance is a descendant of `container`: an Instance, or `(player) -> Instance?` | nothing |
| [`Guards.Unique(getKey, seconds, { MaxKeys })`](#unique) | the key (a chest id, a reward id) did not pass in the last `seconds` (`math.huge`: the session) | the keys it passed |
| [`Guards.Increasing(getValue, { Key, MaxKeys, MaxStep, Start })`](#increasing) | a counter is above the last one passed, by at most `MaxStep` | the last value passed |
| [`Guards.Custom(name, check)`](#custom) | your check returns true | nothing |
| [`Guards.All(...)`, `Guards.Any(...)`](#all-and-any) | every guard passes / at least one does, in order, stopping at the first answer | nothing |
| [`Guards.Not(guard)`](#not) | `guard` refuses a readable event (input it could not read stays refused) | nothing |

These are not guards. They set the guards up, or tell them what your game did:

| Function | What it does |
|---|---|
| [`Guards.For(face)`](#for) | the constructors typed for one face: every getter receives what that face's `Guard` passes |
| [`Guards.Configure({ PlayerPosition, PingSpeed })`](#configure) | every guard's defaults: where a player is, `Distance`'s `PingSpeed` |
| [`Guards.Forget(guard, player)`, `Guards.ForgetAll(guard)`](#forgetting) | a guard forgets one player, or everyone: a new lap, a new round |
| [`Guards.Teleported(player, position?)`](#maxspeed) | call it after you move a player on the server: every `MaxSpeed` and their position history start over. Pass an NPC or a vehicle to restart its history |
| [`Guards.Track(instance)`, `Guards.Untrack(instance)`, `Guards.PositionAt(target, time)`, `Guards.Sample(time?)`](#hitat-lag-compensated-hits) | the position history `HitAt` reads: record an NPC or a vehicle, forget it, ask where a target was, record on your own clock |

A **getter** receives `(player, data)` and returns what the guard checks. A **limit** (`seconds`, `maxStuds`,
`studsPerSecond`, `count`, `perSecond`, `Burst`, `min`, `max`, `tolerance`, `MaxStep`, `Start`, `Radius`) is a number,
or a function that gets the same arguments as a getter and returns one
([limits per weapon](#limits-per-weapon-or-per-player)).

Every guard is safe on attacker data. What it cannot read refuses the event instead of throwing: a getter that raises
or returns `nil`, a non-finite number, a missing character, a limit that is not a number of at least 0. A getter that
raises also warns once per guard, so a bug in yours is visible. Constructors check their arguments and raise on your
line. Per-player memory is dropped when the player leaves.

Guards that keep a record per key (`Unique`, and `Cooldown`, `Rate`, `Budget` or `Increasing` with a `Key`) remember
at most `MaxKeys` keys per player, 128 unless you set it. A full table first drops the keys whose time is over; when
none is, a new key is refused and the guard warns once. `Guards.Unique(getKey, math.huge)` never drops a key, so it
refuses a player's 129th distinct key of the session.

> [!WARNING]
> **Check a key the client may invent**
> Every new key starts afresh. Under `Guards.Cooldown(6, { Key = spell })` alone, a client that makes up spell names
> is never on cooldown. Put a [`OneOf`](#oneof) next to it: what `OneOf` refuses leaves no key behind.

## Which guard refused, and why

Every refusal says which guard it was and by how much. While you develop, print them:

```lua
Net.Server.OnViolation(function(player, violation)
	if violation.Kind == "Guard" then
		print(player.Name, violation.Event, violation.Reason)
		-- Alex  Arena.Swing  Distance: 62.4 studs away, 53.6 allowed
	end
end)
```

The 53.6 studs are a `maxStuds` of 50, 2 of `Slack` and 1.6 for the player's ping. Other refusals read
`Cooldown: 2.1 s left`, `Owner: "Sword" is not theirs`, `HitAt: the stamp is 0.9 s old, 0.35 allowed`, or
`Distance: the target is nil` when the guard could not read its input. Signet folds the reports to one a second per
player and kind; the reason is then the newest one.

On a live server, ask why one player's swings do not arrive. `Net.Debug.Why("Arena.Swing", player)` shows the newest
reason ([Diagnostics](diagnostics.md#one-player-on-a-live-server)):

```
Signet: Arena.Swing: dropped for Alex (1234567) since they joined
  Guard x6, last 2.1 s ago: Distance: 62.4 studs away, 53.6 allowed
```

A guard of your own gives its reason as a second result, and it is shown in the same places:

```lua
arena.Swing.Guard(function(player)
	if player:GetAttribute("Stunned") then
		return false, "stunned"
	end
	return true
end)
```

The reason stays on the server. When the player should see it ("not enough mana"), use a [call](calls.md) and let the
handler return a typed error. Signet cuts a reason at 200 bytes.

## One guard at a time

The sections below use the arena from above and a second define:

```lua
-- ReplicatedStorage/Shared/Net/Realm.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Realm", {
	Cast = Net.ToServer({ spell = t.String(16), target = t.Instance.Model }, { RateLimit = "Action" }),
	Throw = Net.ToServer({ target = t.Optional(t.Player), at = t.Vector3() }, { RateLimit = "Action" }),
	Slam = Net.ToServer({ targets = t.Array(t.Instance.Model, 8) }, { RateLimit = "Action" }),
	Use = Net.ToServer({ tool = t.Instance.Tool }, { RateLimit = "Action" }),
	Collect = Net.ToServer({ coins = t.U8 }),
	Checkpoint = Net.ToServer({ number = t.U8 }),
	Build = Net.ToServer({ item = t.U16, at = t.Vector3() }),
	Open = Net.Call({ chest = t.U16 }, t.Bool),
	Buy = Net.Call({ item = t.U16, price = t.U32 }, t.Bool, { RateLimit = "Economy", Idempotent = true }),
})
```

### Cooldown

```lua
-- players on phones: a swing may come up to 0.2 s early
arena.Swing.Guard(Guards.Cooldown(0.5, { Slack = 0.2 }))
```

`Slack` is there because an honest player's events do not arrive evenly spaced: frames and the network move them a
little. An event that is up to `Slack` early passes, and the time it was early is added to the next wait. Under
`Cooldown(0.5)` with the default of 0.1 s, a swing 0.42 s after the first one passes, and the third is then due 1 s
after the first. So nobody swings faster than once in 0.5 s for long. At most half of `seconds` counts as `Slack`.

A guard you keep in a variable has one clock for every event it is attached to:

```lua
-- one cooldown for both: a swing also delays the next shot
local attack: Guards.Guard<...any> = Guards.Cooldown(0.8)
arena.Swing.Guard(attack)
arena.Shoot.Guard(attack)
```

With a `Key`, each ability has a clock of its own ([limits per weapon](#limits-per-weapon-or-per-player)).

A rate limit is a different tool: `RateLimit = "Action"` bounds how many events a player can send at all, is
enforced before any Guard and is mirrored on the client so an honest player never trips it. `Cooldown` is a game
rule a laggy honest player can fail.

`Slack` forgives one event that is early, not two that arrive together. A `Reliable` event arrives in order, so one
lost packet holds back every shot behind it and then hands them over in the same frame: the second of them is
refused. For a fast weapon whose shots need no order, `Delivery = "Unordered"` or a cooldown shorter than the
weapon's own interval keeps the rule from punishing a bad connection.

### Rate

```lua
-- five spells in any ten seconds, however they are spread
realm.Cast.Guard(Guards.Rate(5, 10))
```

`Cooldown` spaces events evenly. `Rate` lets the five come at once, and then the player waits until the first of them
is ten seconds old. The window slides, so there is no moment at which everyone may start again. Only events that were
accepted count: a player who keeps pressing does not wait longer.

### Budget

```lua
-- the client reports coins in batches: 20 a second, and up to 60 at once after a quiet moment
realm.Collect.Guard(Guards.Budget(function(_, collect) return collect.coins end, 20, { Burst = 60 }))
```

`Rate` counts events, `Budget` counts what is in them. The bucket starts full. `Burst` is `perSecond` when you leave it
out, but at least 1.

- An event that costs more than `Burst` never passes, however long the player waits
  (`Budget: cost 80, but Burst is 60`). Make `Burst` at least as large as the largest honest batch.
- A budget bounds what a cheater gains, it does not stop the cheating: here it is still 20 coins a second. Where the
  server can know which coins the player touched, let it count them itself.

### Distance

`getTarget` returns a position, a part, a model or a player:

| Target | Measured to |
|---|---|
| `Vector3` | that point |
| `BasePart` | the nearest point of its box, so a player at the end of a long counter is close to it |
| a `Player`, or a character | the `HumanoidRootPart` |
| any other `Model` | its pivot: for a large model, add half its size to `maxStuds` |

`Workspace` and `Terrain` are not targets. The player's own position is the character's `HumanoidRootPart` (or its
`PrimaryPart`), unless you pass `From` or set [`Configure`](#configure)'s `PlayerPosition`. No character, no position
or no target refuses.

`PingSpeed` is how fast the two can move during the ping. It is the faster `WalkSpeed` of the player and the target, but
at least 16 studs/s. Raise it when either of them drives, or set it to 0 for no ping allowance at all.

`Slack` covers what the ping does not contain: the engine shows other characters a little late, so allow for about
0.1 s. At 16 studs/s that is most of the 2 studs, and a hit at the very edge of the reach can still be refused while
both run. Raise `Slack` where that matters or where targets run faster, or use [`HitAt`](#hitat-lag-compensated-hits),
which knows where the target was.

```lua
-- a mounted turret: measure from the turret the player sits in
arena.Swing.Guard(Guards.Distance(function(_, swing) return swing.target end, 40, {
	From = function(player)
		local turret = turrets[player]
		return if turret then turret.Position else nil
	end,
}))
```

### MaxSpeed

For a **stream** of positions that the client claims, such as those of a vehicle it drives:

```lua
-- a car: at most 120 studs a second, and after a pause judged from where the server has it
arena.Drive.Guard(Guards.MaxSpeed(function(_, drive) return drive.at end, 120, {
	From = function(player)
		local vehicle = vehicles[player]
		return if vehicle then vehicle:GetPivot().Position else nil
	end,
}))
```

Each claim is judged from the last accepted one: it may have moved `studsPerSecond x elapsed`, plus a lag allowance
of at most `studsPerSecond x ping + Slack` ([why](#lag-ping-and-griefing)). The allowance is carried from claim
to claim: a claim spends what it uses beyond `studsPerSecond x elapsed`, and only elapsed time refills it. Sending
claims faster, in bursts or with lag added on purpose never buys more than that one allowance. When the limit itself
falls, say after a boost, what is left counts for at most one second at the new speed. A refused claim is not
recorded, so a cheat cannot creep forward one refusal at a time.

After a pause of more than `MaxPause` (1 s, which is also the least), a join, a respawn or `Guards.Teleported`, the last
claim says little about where the player may be. The next one is then judged from the position the **server** knows:
`From`, else `Configure`'s `PlayerPosition`, else the character's root. It may be at most `studsPerSecond x 1 s + Slack`
from there. When the server knows none, the last accepted claim counts, with at most `MaxPause` seconds of movement;
when there is no such claim either, the event is refused.

Tell the guard when you move a player yourself:

```lua
local function sendToStart(player: Player, start: CFrame)
	vehicles[player]:PivotTo(start)
	Guards.Teleported(player, start.Position) -- a claim sent from the old place is refused
end
```

The next claim is judged from that position and may be one second of movement away from it, or more if `MaxPause` is
longer and more time has passed since the call. Without a position, `Guards.Teleported(player)` forgets the last claim,
and the next one is judged from where the server has the player.

What to look out for:

- **A dash or a blink is not a stream.** Each comes after a pause, so `MaxSpeed` would let it cover a whole second of
  movement whenever the player likes. Use `Distance` and `Cooldown`, as in [the quick look](#a-quick-look).
- **Tell a refused client where it is.** It goes on from a place the server did not accept, and its next claims are
  refused too. Send the driver the vehicle's real position from time to time, and let the client go back to it when the
  two are far apart.
- **A server that applies the claims itself** gives `From` its own record of the position, as the car above does with
  its pivot. If its record is old by the time the next claim arrives, raise `MaxPause`.
- **It judges what an event claims, not the character.** The client owns its character's physics, and a speed hack that
  moves the character sends no event.

### LineOfSight

```lua
-- only the map stops a shot; players who run through the line do not
local onlyMap = RaycastParams.new()
onlyMap.FilterType = Enum.RaycastFilterType.Include
onlyMap.FilterDescendantsInstances = { workspace:WaitForChild("Map") }

arena.Shoot.Guard(Guards.LineOfSight(function(_, shot) return shot.at end, {
	Raycast = function(origin, direction) return workspace:Raycast(origin, direction, onlyMap) end,
}))
```

The ray starts at the player's `Head`, or at `From` or `PlayerPosition` when one is set, and goes to the target: to the
nearest point of a part, to the root of a character. What it hits within `Slack` (1 stud) of the target does not block.

- **From a vehicle or a turret**, let `From` return the Instance itself, not its position: the ray then leaves it out.
  A position alone, also that of `PlayerPosition`, lets the player's own ship block the view.
- **To a player who steers something**, let the target be what they steer. With `PlayerPosition` set, a `Player` stands
  at their ship, but only their character counts as their body, so the ship would hide them.
- **Without `Raycast`** the ray ignores the player's own character, water and everything that does not collide. A wall
  that is invisible but collides still blocks, and so do other players. When the target is an Instance, its whole body
  counts as reached: the character it belongs to, or the model you [`Track`](#hitat-lag-compensated-hits).
- **It tests the present.** For shots, aim at the claimed point, as above, and let `HitAt` in the same event prove that
  the target was there. A bare point has no body, so with the default ray a target that has since run towards the
  shooter can block its own hit; the `Raycast` above avoids that.
- `Raycast` is called with `(origin, direction, player, targetBody?)`. With a function of your own, nothing is left out
  for you: exclude the shooter's character unless your filter already does.

### HitAt: lag-compensated hits

A shooter aims at where *their screen* shows the target, which is where it was about a round trip plus the engine's
interpolation ago. A check against where the target is *now* must allow all that movement in every direction, and a
hitbox expander can claim hits anywhere in that circle. `HitAt` rewinds instead: SignetGuards records where every
player character, and every instance you `Track`, is on each Heartbeat, and a shot passes when the claimed point is
within `Radius + Slack` (3 + 1 studs) of where the target really was at a moment the shooter could have seen.

```lua
-- a hitscan shot: within the weapon's range, and on the target where the shooter saw it
Guards.Track(workspace:WaitForChild("Dummy") :: Model) -- an NPC: player characters are tracked already
arena.Shoot.Guard(Guards.All(
	Guards.Distance(function(_, shot) return shot.at end, 300),
	Guards.HitAt(function(_, shot) return shot.part end, function(_, shot) return shot.at end, function(_, shot)
		return shot.when
	end)
))
```

```lua
-- StarterPlayerScripts/Shoot.client.luau: a click casts a ray from the camera and sends whom it hit
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Net = require(ReplicatedStorage.Packages.Signet)
local arena = require(ReplicatedStorage.Shared.Net.Arena).Client

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end
	local ray = workspace.CurrentCamera:ViewportPointToRay(input.Position.X, input.Position.Y)
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 300)
	local body = if hit then hit.Instance:FindFirstAncestorOfClass("Model") else nil
	if hit and body and body:FindFirstChildOfClass("Humanoid") then
		arena.Shoot.Fire({ part = hit.Instance, at = hit.Position, when = Net.Now() })
	end
end)
```

A shot into a wall claims no hit, and `HitAt` refuses it: a wall is not tracked. If the server should hear of misses
too, for the ammunition or a tracer, make `part` optional and let such a shot past `HitAt` with `Any`, as for
[an optional target](#an-optional-target).

**The target** is the part the ray hit: a part inside a tracked model counts as the model. A `Player` works too, and
stands for their character. `Radius` is measured from the `HumanoidRootPart`, or from the pivot of a model without one:
3 studs reach a character's feet; give a vehicle or a large NPC its own. A target with no history (not a character,
never tracked), or with none from the second before the shot, refuses.

**A limb is not proven.** `HitAt` shows that the shot reached the character, not which part of it. The client chose
`shot.part`, so do not pay out a headshot because it says `Head`.

**The window.** The client stamps the shot with `Net.Now()` in a `t.Timestamp` (3 bytes). The rewind covers
`stamp - (ping + Interp)` to `stamp + 0.05` (at most `now`), and never reaches further back than
`now - (ping + Interp + Band)`, whatever the stamp says. A stamp more than `ping + Band` old when it arrives, or more
than 0.05 s ahead of the server clock, refuses. `ping` is the player's round trip: the larger of `GetNetworkPing()`
and its 2-second average, plus twice its deviation, at most 1 s, so a dip in the reported ping does not refuse shots
already on their way. `Interp` (0.2 s) covers the engine's interpolation of other characters, which Roblox does not
document, plus a client frame. `Band` (0.1 s) covers jitter and the frames at both ends. Together the two may be at most
1 s. Within that window a cheater can still pick the moment, but never an older one.

**After you move a target** on the server, call `Guards.Teleported(player)` or `Guards.Teleported(npc)`: its history
restarts, so no rewound path runs through the jump. Given a player's character, or a part of it, `Teleported` resets the
player, MaxSpeeds included.

**The history.** `Guards.PositionAt(target, time)` answers where a tracked target was, for checks of your own, and
`nil` when nothing was recorded within 1 s of `time`. Nothing is recorded until the first `Track`, `HitAt`,
`PositionAt` or `Sample`; after that, each tracked target costs 3.2 KB (at least 2 s of positions) and one position read
per Heartbeat. A target that leaves `Workspace`, such as an NPC you put away for later, starts a new history when it is
back. Give a tracked NPC a `HumanoidRootPart` or a `PrimaryPart`: physics moves the parts of a model without
either, but not its pivot, and `Track` warns about it. `Guards.Sample()` records one more sample, for instance right
after your own code moved the targets. A server that steps its own simulation, or a `SignetTest.Loopback` spec,
records with `Guards.Sample(time)` instead (`Guards.Sample(sim.ServerNet.Now())` after each `sim.Step()`), which stops
the Heartbeat recording.

What it buys was measured in Lune: the real guards, with honest shots from a delay model that assumes 50-150 ms of
interpolation. `HitAt` refused none of them at 50-300 ms round trip. A current-position check (`Distance` from the hit
point, allowing the target's speed x ping) refuses 24-43 % of shots at a 32 studs/s target with its default `Slack`.
Widened until it refuses at most 0.5 %, it accepts an area 1.3-2.4 times `HitAt`'s around a strafing character (16
studs/s), 2.5-4.9 times at 32 studs/s and 7-16 times around a 100 studs/s vehicle. That check accepts a fake hit
anywhere within 6-53 studs of the target's current position, including where the target never was; `HitAt` accepts one
only within 4 studs of where the target was during the window. Because it rewinds, that can be 8-64 studs from where
the target is now. Like every guard's, its refusals are `Info`. Check what the target is yourself: alive, not the
shooter, on the other team ([a recipe](#alive-stunned-on-the-other-team)).

A target the shooter's own client simulates (their character, a vehicle they drive, a part whose physics they own) is
drawn ahead of the server's record, by the upload and the engine's physics replication, while the window ends at
`now`. In Play Solo, shots at the shooter's own walking character (13 studs/s) were refused 2-3 times in 60, which a
lead of about 0.2 s explains. For such a target, add its speed x that lead to `Slack`, or use `Distance`.

### Range

A fixed range on one field belongs in the schema: `t.Int(1, 4)` or `t.Float(0, 64)` refuse out-of-range values
while decoding, as a `High` violation an honest client never produces. `Range` is for what the schema cannot
bound, such as a property of the Instance a field refers to:

```lua
-- the block the player places is at most 16 studs tall
arena.Place.Guard(Guards.Range(function(_, place) return place.block.Size.Y end, 0, 16))
```

### OneOf

```lua
-- today's offers; the server may change this table while the game runs
local onSale: { [number]: boolean } = { [12] = true, [40] = true }

local buy = Guards.For(realm.Buy)
realm.Buy.Guard(buy.OneOf(function(_, request) return request.item end, onSale))
```

The table is a **set**, `{ [value] = true }`, not a list; a list raises when the guard is made. When the values already
live in a catalogue, ask that in one line:

```lua
realm.Buy.Guard(buy.OneOf(function(_, request) return request.item end, function(_, item)
	return PRICES[item] ~= nil
end))
```

The function must return a boolean: `return PRICES[item]` is a price, not an answer, and refuses. A list that never
changes belongs in the schema, as `t.Enum("Slash", "Fireball")`.

### Matches

```lua
-- the price the player saw is still the price
realm.Buy.Guard(buy.Matches(
	function(_, request) return request.price end,
	function(_, request) return PRICES[request.item] end
))
```

A shop that changed its prices while the window was open refuses here, instead of charging a price the player never
saw. After the guard, use the server's value and not the client's: the handler takes `PRICES[request.item]`.

Give fractions a `tolerance`. A number sent as `t.F32` or `t.Float(...)` arrives rounded, so it rarely equals the
server's exactly. For a Vector3, `tolerance` is a distance.

### Owner

```lua
-- blocks on a plot, or a plot itself, that the server stamped with its owner's UserId
arena.Place.Guard(Guards.Owner(function(_, place) return place.block end, { Attribute = "OwnerUserId" }))
```

There are three ways to say what "theirs" means. Each decides alone:

- **Without options:** the instance is in the player's Character or Backpack, such as a tool.
- **`Attribute`:** the instance, or the nearest thing around it that carries the attribute, holds the owner's UserId.
  Stamp the plot once, and every button inside it is the owner's. Holding a tool then proves nothing: a borrowed one
  that carries the lender's UserId is the lender's.
- **`OwnerOf`:** a function `(instance) -> Player | UserId | nil` that looks it up in your own records.

For "in their hands, or stamped with their UserId", combine two guards with `Any`.

Signet's decode-time policy `t.Ref(t.Instance.Tool, { Owner = "Self" })` does the first for an Instance field without a
guard. Neither counts PlayerGui, where a shop may show tools the player has not bought.

### Within

`container` is a fixed Instance or a function called per event, so it can depend on the player. The container
itself does not count, only its descendants:

```lua
-- each player builds on their own plot only
arena.Place.Guard(Guards.Within(function(_, place) return place.block end, function(player)
	return plots[player]
end))
```

### Unique

```lua
-- each chest once a player
realm.Open.Guard(Guards.Unique(function(_, open) return open.chest end, math.huge))
```

With a number of seconds, the same key passes again after that time.

- **It forgets when the player leaves.** Whoever rejoins, or joins another server, can open the chest again. A daily
  reward therefore needs your saved data; `Unique` in front of it only stops the double click.
- **It is used up when the guards pass, before your handler runs.** When the handler then says "inventory full", the
  chest stays opened. Keep such a chest in a table of your own, and mark it where you give the loot.
- For ids that keep coming, such as one per shot, use a counter with [`Increasing`](#increasing), or give `Unique` a
  window as long as a replay matters and a `MaxKeys` above what an honest player sends in that window.

### Increasing

```lua
-- checkpoints in order, none left out, and on from where the player's saved run stopped
realm.Checkpoint.Guard(Guards.Increasing(function(_, pass) return pass.number end, {
	MaxStep = 1,
	Start = function(player) return progress[player] end,
}))
```

`Start` is what the counter stood at before the first event. With a `MaxStep` it is 0 unless you set it, so the first
checkpoint must be number 1; for a counter that begins at 0, set `Start = -1`. Without `MaxStep` and `Start`, any first
value passes. Saved progress goes in as a function, as here: while `progress[player]` is still `nil`, because the data
is loading, the event is refused.

- **A client script that restarts begins to count again**, and meets the old value: `Increasing: 1 is not above 57`.
  A script in `StarterGui` or `StarterCharacterScripts` restarts at every respawn. Keep the counter in a script that
  does not (`StarterPlayerScripts`), or call [`Guards.Forget`](#forgetting) when the player respawns.
- **With `MaxStep = 1`, an event that was lost or refused must be sent again.** Until then every later one is too far
  ahead.
- **Events must arrive in order.** Under `Delivery = "Unordered"` a later one can overtake, and the earlier is refused.

### Custom

```lua
arena.Swing.Guard(Guards.Custom("NotStunned", function(player)
	local left = (player:GetAttribute("StunnedUntil") :: number? or 0) - workspace:GetServerTimeNow()
	if left > 0 then
		return false, `stunned for {math.ceil(left)} s`
	end
	return true
end))
```

A plain function works everywhere a guard does. `Custom` gives it a name, so the reason reads
`NotStunned: stunned for 2 s`, or just `NotStunned` when the check returns no text. It also makes it as safe as the
others: a check that raises, or answers something other than a boolean, refuses and warns once with the name. A plain
function that raises also drops the event, and Signet logs the error.

The check must not yield, like every Guard. Load what it needs beforehand, not from a DataStore inside the check.

### All and Any

```lua
-- inside the arena or on a block the player owns, and never while stunned
arena.Place.Guard(Guards.All(
	function(player) return player:GetAttribute("Stunned") ~= true end,
	Guards.Any(
		Guards.Within(function(_, place) return place.block end, workspace:WaitForChild("Arena")),
		Guards.Owner(function(_, place) return place.block end, { Attribute = "OwnerUserId" })
	)
))
```

`All` stops at the first refusal and `Any` at the first pass. Your own guard functions mix in freely.

**The order does not change the answer.** A refused event uses up nothing: when a later guard refuses, a `Cooldown`,
`Rate`, `Budget`, `Unique`, `Increasing` or `MaxSpeed` that had already passed takes it back. That also holds across
several `.Guard(...)` calls of one event. Put the cheap guards first only to save time: a cooldown costs less than a
raycast.

There is one exception. When a function of your own calls such a guard and does not return its answer, the guard cannot
learn what happened later, and the event counts. So return the answer, and keep these guards out of loops
([a list of hits](#a-list-of-hits)). Hand the guard everything your function was given, as in
`return cooldown(player, data, context)`: the time of the event is in the context.

### Not

```lua
-- no fighting within 30 studs of the spawn
local spawnPad = workspace:WaitForChild("Spawn") :: BasePart
arena.Swing.Guard(Guards.Not(Guards.Distance(function() return spawnPad end, 30, { Slack = 0, PingSpeed = 0 })))
```

`Not` turns an allowance around: the `Slack` and ping that make `Distance` generous would here make the safe zone
larger. Set both to 0. What the guard inside could not read stays refused, so a player without a character does not get
past `Not` either.

### For

```lua
-- the getter knows that `to` is a Vector3, and an editor completes it
local move = Guards.For(arena.Move)
arena.Move.Guard(move.MaxSpeed(function(_, to) return to end, 24))
```

`Guards.For(face)` returns the same constructors, typed for that face. At run time it changes nothing. You need it
where Luau cannot work out the payload's type in place:

- when several functions of one guard read the payload (`Matches`, `OneOf`, a limit or a `Key`);
- when a function calculates with a field, as in `pass.number * 2`. Without `For` the editor says
  `Operator '*' could not be applied to operands of types unknown and number`;
- for a guard you keep in a variable before you attach it.

Take it from the face the guard goes to: one made for `Move` does not type-check on `Swing`.

### Configure

```lua
-- players steer a ship, while their character sits somewhere else
local function shipPosition(player: Player): Vector3?
	local ship = ships[player]
	return if ship then ship:GetPivot().Position else nil
end

Guards.Configure({ PlayerPosition = shipPosition })
Net.Configure({ Server = { PlayerPosition = shipPosition } }) -- the same place for Net.Near
```

`PlayerPosition` says where a player is for every `Distance`, `MaxSpeed` and `LineOfSight` without a `From` of its own.
`PingSpeed` is the default of every `Distance`. Call it once when the server starts. It replaces all settings: what you
leave out goes back to its default. When your function returns `nil`, `Distance` and `LineOfSight` refuse; they do not
fall back to the character.

## Limits per weapon or per player

One event often serves many weapons. Every limit may be a function, called for each event with the same arguments as a
getter:

```lua
local SPELLS: { [string]: { Cooldown: number, Reach: number } } = {
	Slash = { Cooldown = 0.4, Reach = 8 },
	Fireball = { Cooldown = 6, Reach = 60 },
}

local cast = Guards.For(realm.Cast) -- several getters read the payload
realm.Cast.Guard(cast.All(
	cast.OneOf(function(_, event) return event.spell end, function(_, spell) return SPELLS[spell] ~= nil end),
	cast.Distance(function(_, event) return event.target end, function(_, event) return SPELLS[event.spell].Reach end),
	cast.Cooldown(function(_, event) return SPELLS[event.spell].Cooldown end, {
		Key = function(_, event) return event.spell end, -- each spell has a clock of its own
	})
))
```

`OneOf` comes first because the other two look the spell up. If it came last, an unknown spell would be refused all the
same, but by a getter that raised, with a warning in the output.

A limit can depend on the player just as well:

```lua
arena.Swing.Guard(Guards.Cooldown(function(player)
	return if player:GetAttribute("Haste") then 0.3 else 0.5
end))
```

Read limits from what the server knows: a table, or an attribute that a server script sets. Never take one from the
payload. A function may return 0, or `math.huge` for no limit; as the `seconds` of a guard, `math.huge` is a wait that
never ends. When it returns `nil`, or raises, the event is refused; so is a negative number, except for `Range` and
`Start`.

`Rate` remembers as many events as its largest `count` so far. When both `count` and `seconds` grow from one event to
the next, it may therefore miss some that are older than the shorter window.

## Forgetting

A guard remembers a player until they leave. A new lap or a new round starts earlier than that:

```lua
local race = Guards.For(realm.Checkpoint)
local inOrder = race.Increasing(function(_, pass) return pass.number end, { MaxStep = 1 })
realm.Checkpoint.Guard(inOrder)

realm.Checkpoint.On(function(player, pass)
	if pass.number == 12 then
		Guards.Forget(inOrder, player) -- the lap is done: checkpoint 1 counts again
	end
end)

local function onNewRace()
	Guards.ForgetAll(inOrder) -- everyone starts over
end
```

Keep the guard in a variable to have something to forget. It may also be an `All`, `Any`, `Not` or `Custom`: every guard
of this package inside it forgets. A function of your own has nothing to forget and raises.

`Forget` drops everything the guard knows about the player: every key of a `Unique`, every clock of a `Cooldown` with a
`Key`. Only `HitAt`'s average of the ping stays, since it says something about the connection. After a teleport you want
`Guards.Teleported` instead: it also restarts the history that `HitAt` reads.

## Recipes

### An optional target

A throw may hit nobody. `Distance` refuses a missing target, so say that it may be missing:

```lua
local throwing = Guards.For(realm.Throw)
realm.Throw.Guard(throwing.Any(
	function(_, throw) return throw.target == nil end,
	throwing.Distance(function(_, throw) return throw.target end, 60)
))
```

### A list of hits

Make the guard once, and call it for each entry:

```lua
local inReach = Guards.Distance(function(_, target: Model) return target end, 12)
realm.Slam.Guard(function(player, slam)
	for _, target in slam.targets do
		local passed, why = inReach(player, target)
		if not passed then
			return false, why
		end
	end
	return true
end)
realm.Slam.Guard(Guards.Cooldown(3))
```

Only guards that remember nothing belong in the loop; a `Cooldown` there would refuse the second target. Give it a
`.Guard(...)` of its own, as above. A client can also name one target eight times, so hurt each target once.

### The tool in hand

`Owner` also accepts a tool in the Backpack. A tool that is held is inside the Character:

```lua
realm.Use.Guard(Guards.Within(function(_, use) return use.tool end, function(player) return player.Character end))
```

### Alive, stunned, on the other team

These mean something else in every game, so the package has no guards for them. Each is a short function:

```lua
local function canAct(player: Player): (boolean, ...string?)
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid == nil or humanoid.Health <= 0 then
		return false, "dead"
	elseif player:GetAttribute("Stunned") then
		return false, "stunned"
	end
	return true
end

local function isEnemy(player: Player, swing: { target: Model }): (boolean, ...string?)
	local victim = Players:GetPlayerFromCharacter(swing.target)
	if victim ~= nil and victim.Team == player.Team then
		return false, "same team"
	end
	return true
end

arena.Swing.Guard(Guards.All(canAct, isEnemy, Guards.Cooldown(0.5)))
```

Without teams, compare `victim == player` instead: two players with no team have the same one, `nil`.

### A placement point inside a plot

`Within` asks where an Instance is parented. A point has no parent, so measure it in the space of the plot's floor:

```lua
realm.Build.Guard(Guards.Custom("InsidePlot", function(player, build)
	local floor = floors[player]
	if floor == nil then
		return false, "no plot"
	end
	local at = floor.CFrame:PointToObjectSpace(build.at) -- also right when the plot is rotated
	return math.abs(at.X) <= floor.Size.X / 2 and math.abs(at.Z) <= floor.Size.Z / 2 and math.abs(at.Y) <= 60
end))
```

## Lag, ping and griefing

`Player:GetNetworkPing()` is the isolated network **round trip** in seconds: the time for data to reach the
server and come back, without frame or processing time. A round trip is the right allowance for a reach check.
When the server judges a hit, the hitting player's character has moved for the event's one-way trip, and the
client aimed at where it *saw* the target, at least one more one-way trip old (plus the engine's interpolation). Two
one-way trips make a round trip, and `PingSpeed` says how far a character covers in it. A ping above one second
counts as one second, so lagging on purpose buys at most one second of `PingSpeed` on a reach check. `MaxSpeed`
carries an allowance of up to `studsPerSecond x ping + Slack` from claim to claim because network jitter bunches
and spreads claims: two claims sent 0.2 s apart can arrive 0.1 s apart, and the time the second one seems to lose,
the first one gained. A claim spends the allowance and only elapsed time refills it, so it absorbs jitter without
adding up: however many claims a client sends and however much it lags, they move at most `studsPerSecond` plus
that one allowance. `Slack` covers the rest (hitbox sizes, frame timing).

Even so, an honest player on a bad connection will sometimes fail a lag-sensitive rule, and that is why a refused
Guard is an `Info` violation (0 points) by default rather than a strike. Signet's design simulations settled it:
with a low strike for every refusal and no cap, one guard refusing an honest laggy player about once a second
quarantined them in about half a minute. Distance rules can also be turned against innocent players. Exploiters
move their own character (the client owns its physics), so it can be somewhere else on the server than where the
other players see it. Honest hits on it then fail a distance guard, and if refusals were strikes, the exploiter would
get honest players quarantined.

So keep the default `GuardStrike = "None"`. Opt into `"Low"` only when every member's guards are rules an honest
player never fails (lows are capped and never quarantine on their own, but they still raise the score). When a
check is certain rather than lag-sensitive, say a dash claimed ten times faster than any client can move, flag it
yourself with `Net.Server.Flag(player, reason, "High")` in your own guard. The default character position is only
as trustworthy as the character, which the client moves: when the answer matters, give `Distance` a
server-authoritative `From`.

## Tuple faces

Tuple faces call guards with `(player, a1, ..., aN)` and no context. A guard and its getters receive all of them, and
[`Guards.For(face)`](#for) types them. Or create the guard once and hand it the argument it checks:

```lua
-- two arguments: hand the guard the one it checks, and return its answer
local moveSpeed = Guards.MaxSpeed(function(_, to: Vector3) return to end, 24)
arena.Move.Guard(function(player, to, _sprinting)
	return moveSpeed(player, to)
end)
```

Without a context, the guards that need the time take it from `Workspace:GetServerTimeNow()`, which is what
`context.Now` is in a live game. That clock does not follow a `SignetTest.Loopback` sim's `sim.Run`, so in a spec a
tuple-face `Cooldown` never sees the time pass: test the rule on a struct face, whose `context.Now` is the sim's clock.

## Types

`SignetGuards` exports `Guard<A...>` (`(player, A...) -> (boolean, ...string?)`, which fits struct and tuple faces),
`Get<R, A...>`, `Limit<A...>`, `GuardContext`, `Target`, `Key`, `Container`, `From`, `Raycast`, `Settings`, `Kit<A...>`
and one option table for each guard that takes options (`CooldownOptions`, `DistanceOptions`, `MaxSpeedOptions`,
`OwnerOptions`, `RateOptions`, `BudgetOptions`, `UniqueOptions`, `IncreasingOptions`, `LineOfSightOptions`,
`HitAtOptions`).

- **Getters.** A getter's return value is checked (a `Distance` getter must return a target, an `Owner` getter an
  Instance), but its payload parameter is inferred from what the getter does with it. Use [`Guards.For(face)`](#for), or
  annotate the parameter, when you want field names checked too.
- **A guard function with a name of its own** that gives reasons is annotated `(boolean, ...string?)`, as in
  [the recipe above](#alive-stunned-on-the-other-team). One written in place needs no annotation.
- **A guard kept in a variable** has the type `Guards.Guard<...>`. A variable typed `(...) -> boolean` does not take
  one, since a guard also returns its reason.
- **roblox-ts.** The guards of the package are typed `=> boolean`, so they work in an `if`. A guard of your own may
  return a boolean, or `$tuple(false, "stunned")` to give its reason. Write `$tuple` directly after `return`:
  roblox-ts compiles it nowhere else.
