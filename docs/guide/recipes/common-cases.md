# Common cases

Parts of games, ready to copy. Start from what your game has:

| You have | Use |
|---|---|
| A leaderboard | [a value that you set again](#a-leaderboard) |
| Rounds, a lobby, a vote | [values for the phase and the votes](#rounds-and-a-lobby) |
| A weapon with ammo | [an event with a Guard, and a value](#a-weapon) |
| A shotgun: many small events at one moment | [one `Fire` per hit](#a-shotgun) |
| An inventory: a big table that changes a little | [a `Delta` value and `Patch`](#an-inventory) |
| Enemies that spawn, move and die | [a `Delta` value and a `Latest` event, drawn smoothly](#enemies-that-move) |
| Item definitions both sides already have | [`t.Wrap`: send the id, receive the item](#items-both-sides-know) |
| A value you can pack better than Signet does | [`t.Custom`: your own bytes](#your-own-bytes) |
| A save, or a message between servers | [`Net.Encode`](../types.md#values-as-bytes-netencode-and-netdecode): the same schema as a buffer |

## A leaderboard

The ten richest players are something that *is*: a value for everyone. The server makes the list again now and then:

```lua
-- in the define
Top = Net.Value(t.Array({ name = t.String(20), coins = t.U32 }, 10)),
```

`coins` is your own table here, from player to number:

```lua
-- on the server
type Row = { name: string, coins: number }

local function updateTop()
	local rows: { Row } = {}
	for player, amount in coins do
		table.insert(rows, { name = player.Name, coins = amount })
	end
	table.sort(rows, function(a: Row, b: Row)
		return a.coins > b.coins
	end)
	net.Top.Set(table.move(rows, 1, 10, 1, {})) -- sends nothing when it is what it was
end
```

Call `updateTop` every few seconds. While nobody's coins change, that sends nothing. On the client, draw the list in
`net.Top.Observe(function(rows) ... end)`; a player who joins gets the current one.

## Rounds and a lobby

The phase and the votes *are* something, and a vote *happens*:

```lua
-- ReplicatedStorage/Shared/Net/Round.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Round", {
	State = Net.Value({ phase = t.Enum("lobby", "vote", "play"), endsAt = t.F64 }), -- is
	Votes = Net.Value({ castle = t.U8, forest = t.U8 }), -- is
	Vote = Net.ToServer(t.Enum("castle", "forest")), -- happens
	Won = Net.ToClient(t.String(20)), -- happens
})
```

One script on the server runs the rounds. Who plays is a [group](../concepts.md#groups), so a player who joins during
a round waits in the lobby:

```lua
local net = require(ReplicatedStorage.Shared.Net.Round).Server
local playing = Net.Group("Playing")
local votes: { [Player]: "castle" | "forest" } = {}

local function phase(name: "lobby" | "vote" | "play", seconds: number)
	net.State.Set({ phase = name, endsAt = Net.Now() + seconds })
	task.wait(seconds)
end
local function count()
	local castle, forest = 0, 0
	for _, map in votes do
		if map == "castle" then
			castle += 1
		else
			forest += 1
		end
	end
	net.Votes.Set({ castle = castle, forest = forest })
end

net.Vote.On(function(player, map)
	if net.State.Get().phase == "vote" then
		votes[player] = map -- one vote each: a second one replaces the first
		count()
	end
end)
Players.PlayerRemoving:Connect(function(player)
	votes[player] = nil
end)

while true do
	phase("lobby", 15)
	table.clear(votes)
	count()
	phase("vote", 10)
	for _, player in Players:GetPlayers() do
		playing:Add(player)
	end
	phase("play", 120)
	local winner = Rounds.Winner(playing:Players()) -- your rule
	if winner then
		net.Won.FireAll(winner.Name)
	end
	playing:Clear()
end
```

Do not send the seconds that are left. Send when the phase ends, once, and let each client count. `Net.Now()` is the
server's clock on both sides:

```lua
task.spawn(function()
	while task.wait(0.2) do
		local state = client.State.Get()
		label.Text = `{state.phase}: {math.max(0, math.ceil(state.endsAt - Net.Now()))}`
	end
end)
```

To reach only those who play, use `net.Sound.FireGroup(playing, ...)`.

## A weapon

```lua
-- ReplicatedStorage/Shared/Net/Bow.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Bow", {
	Ammo = Net.Value(t.U8, { Default = 6 }), -- is
	Shoot = Net.ToServer({ target = t.Optional(t.Player), at = t.Vector3() }, { RateLimit = "Action" }), -- happens
	Reload = Net.ToServer(t.None), -- happens, and carries nothing
	Shot = Net.ToClient({ by = t.Player, at = t.Vector3() }, { Delivery = "Unreliable" }), -- happens; may get lost
	Marker = Net.ToClient(t.U8), -- happens: the damage, for the shooter's hit marker
})
```

The client says that it shot, and at what. The server keeps the ammo, decides whether the shot counts, and tells the
others:

```lua
local net = require(ReplicatedStorage.Shared.Net.Bow).Server
local reloading: { [Player]: boolean } = {}

net.Shoot.Guard(function(player, _, ctx) -- before every shot: may this player shoot now?
	return net.Ammo.GetFor(player) > 0 and not reloading[player] and ctx.Now - ctx.LastAccepted >= 0.2
end)
net.Shoot.On(function(player, shot)
	net.Ammo.SetFor(player, net.Ammo.GetFor(player) - 1)
	net.Shot.FireExcept(player, { by = player, at = shot.at }) -- the shooter has drawn it already
	if shot.target and shot.target ~= player then -- check range and line of sight here
		Health.Take(shot.target, 34)
		net.Marker.Fire(player, 34)
	end
end)
net.Reload.On(function(player)
	if not reloading[player] then
		reloading[player] = true
		task.wait(1.5)
		reloading[player] = nil
		net.Ammo.SetFor(player, 6)
	end
end)
```

- The [Guard](../concepts.md#guards-semantic-validation) refuses a shot with an empty bow, during a reload or sooner
  than 0.2 seconds after the last one. A refused shot changes nothing.
- After a hiccup of the connection two honest shots can arrive together, and the time check refuses the second. To
  forgive that and keep the pace, drop the check and set `RateLimit = { PerSecond = 5, Burst = 2 }` on `Shoot`. A shot
  that comes only a little early passes [`Guards.Cooldown(0.2)`](../guards.md#cooldown), which adds the time to the next
  wait.
- The server has not checked that the shot could hit. [`Guards.HitAt`](../guards.md#hitat-lag-compensated-hits) checks
  it against where the target was on the shooter's screen.
- `Shot` only draws an arrow, so it may get lost: `Unreliable`. Nothing that matters may depend on it.
- On the client, draw your own shot at once and fire the event. Do not wait for the server to see it.

## A shotgun

Fire once per hit. Do not collect the hits first: the events you fire together leave together, in one remote call per
player (a very large burst takes several).

```lua
-- in the define
Damage = Net.ToClient({ target = t.U16, amount = t.U8, crit = t.Bool }),

-- on the server
for _, hit in hits do
	net.Damage.Fire(player, hit)
end
```

| Fired in one frame | Remote calls | Bytes |
|---|---|---|
| 1 | 1 | 5 |
| 10 | 1 | 44 |
| 50 | 1 | 204 |
| 200 | 1 | 804 |

Unreliable events are gathered the same way, in datagrams of up to 960 bytes.

From a client, prefer one event with an array (`t.Array(t.U16, 12)` for up to 12 targets). Each event counts against
the member's [rate limit](../concepts.md#rate-limits), and the server can then judge the shot as a whole.

## An inventory

Hold it in a `Net.Value` with `Delta = true`. Send all of it once, then only what changed:

```lua
-- in the define
Inventory = Net.Value(t.Map(t.U32, { kind = t.U16, count = t.U16 }, 2000), { Default = {}, Delta = true }),

-- on the server
net.Inventory.SetFor(player, loadedInventory)
net.Inventory.PatchFor(player, { [itemId] = { kind = 3, count = 12 } }, { soldId }) -- one entry changed, one removed
```

A player who joins late gets the current map. On the client the observer's third argument names
[the keys that changed](../values.md#delta-values), so the interface updates one slot instead of all of them. It is
`nil` when the whole map came, as it does the first time: draw everything then.

## Enemies that move

Two things travel: who is there, which every client must know exactly, and where they are, of which only the newest
counts. So the first is a `Delta` value, like the inventory above, and the second a `Latest` event:

```lua
-- in the define
Enemies = Net.Value(
	t.Map(t.U24, { kind = t.U8, health = t.U16, at = t.Vector3(t.F24) }, 500),
	{ Default = {}, Delta = true }
),
Moved = Net.ToClient(
	{ id = t.U24, position = t.Vector3(t.F24) },
	{ Delivery = "Latest", LatestKey = "id", Refresh = 1 }
),
```

The server patches the list when an enemy spawns, is hurt or dies, and sends the positions about 20 times a second:

```lua
-- it spawned, or was hurt: its whole entry
net.Enemies.Patch({ [enemy.id] = { kind = enemy.kind, health = enemy.health, at = enemy.position } })
-- it is gone
net.Enemies.Patch({}, { enemy.id })

while task.wait(1 / 20) do
	net.Moved.FireAllEach(positions) -- { { id = 1, position = ... }, { id = 2, position = ... }, ... }
end
```

`positions` holds every living enemy, also those that stand still. With `Refresh = 1` theirs goes out once a second at
most, and a player who joins learns it that way. Until then they see the enemy at its entry's `at`.

The client makes an anchored model for each entry of the list and lets it glide from one position to the next. The
script belongs in StarterPlayerScripts, where it runs once:

```lua
-- on the client
local ARRIVE = 0.1 -- seconds to a new position: twice the time between two sends, so one of them may get lost

type Entry = { kind: number, health: number, at: Vector3 }
type Enemy = { model: Model, from: Vector3, to: Vector3, since: number }
local enemies: { [number]: Enemy } = {}
local moving: { [number]: Enemy } = {}

local function show(id: number, entry: Entry?)
	local enemy = enemies[id]
	if entry == nil then -- it is gone
		if enemy ~= nil then
			enemy.model:Destroy()
			enemies[id], moving[id] = nil, nil
		end
		return
	end
	if enemy == nil then
		local model = EnemyModels[entry.kind]:Clone()
		model:PivotTo(CFrame.new(entry.at))
		model.Parent = workspace
		enemy = { model = model, from = entry.at, to = entry.at, since = 0 }
		enemies[id] = enemy
	end
	enemy.model:SetAttribute("Health", entry.health)
end

net.Enemies.Observe(function(list, _, changed)
	if changed ~= nil then
		for _, id in changed do
			show(id, list[id])
		end
		return
	end
	for id in enemies do -- the whole list came: the first time, or after a gap
		if list[id] == nil then
			show(id, nil)
		end
	end
	for id, entry in list do
		show(id, entry)
	end
end)

local function positionOf(enemy: Enemy, now: number): Vector3
	local way = math.min((now - enemy.since) / ARRIVE, 1)
	return enemy.from + (enemy.to - enemy.from) * way
end

net.Moved.On(function(state)
	local enemy = enemies[state.id]
	if enemy ~= nil and state.position ~= enemy.to then -- nil: it is gone, or its entry has not arrived yet
		local now = os.clock()
		enemy.from, enemy.to, enemy.since = positionOf(enemy, now), state.position, now
		moving[state.id] = enemy
	end
end)

RunService.PreRender:Connect(function()
	local now = os.clock()
	for id, enemy in moving do
		enemy.model:PivotTo(CFrame.new(positionOf(enemy, now)))
		if now - enemy.since >= ARRIVE then
			moving[id] = nil -- it is there
		end
	end
end)
```

- Positions come at uneven times, and some get lost. A model that is put where each one says jumps. Here it is on its
  way to the newest position for 0.1 s and usually has another before it gets there. So all enemies are drawn about 0.1
  s late. If players shoot at them, let [`Guards.HitAt`](../guards.md#hitat-lag-compensated-hits) check against where
  the target was on the shooter's screen: it follows a part or model of the enemy on the server.
- Nothing orders the two streams. A position may overtake its enemy's entry, or come after the enemy is gone: the client
  has no model for that id then, and ignores it.
- Count the ids up: `t.U24` lasts for 16 million spawns, `t.U16` at ten a second for less than two hours. An id handed
  on at once from a dead enemy to a new one reads as a change of the old one.
- For enemies that turn, send `cframe = t.CFrame()` instead of the position, and `Lerp` that.
- About 130 enemies that all move fill a player's default budget of 32 KB/s. Above that they take turns, so each is
  updated less often ([the bandwidth budget](../delivery.md#the-bandwidth-budget)).

An enemy that has moved twice before a packet leaves is sent once.
[Delivery](../delivery.md#latestkey-newest-per-entity) has the details, and says when one array is cheaper.

## Items both sides know

If the server and the client require the same table of items, only the id has to travel. `t.Wrap` turns the item into
its id and back:

```lua
local Item = t.Wrap(t.U16, function(item: Items.Item): number
	return item.Id
end, function(id: number): Items.Item
	return assert(Items.ById[id], "no such item") -- an error drops the event
end)
```

`net.Dropped.Fire(player, Items.Sword)` on a `Net.ToClient(Item)` is 3 bytes. The listener does not get a copy: it gets
the client's own `Items.Sword`, with every function and field it has there. The same works for a class (send its state,
build the object again), and inside structs, arrays and maps.

## Your own bytes

A plain schema is already packed: Bools take one bit, bounded numbers the bytes they need
([Choosing types](../types.md)). When you know better, write the bytes yourself:

```lua
local Rgb565 = t.Custom({
	Id = "Rgb565",
	MinSize = 2,
	MaxSize = 2,
	Write = function(b: buffer, offset: number, color: Color3): number
		local red, green, blue = math.round(color.R * 31), math.round(color.G * 63), math.round(color.B * 31)
		buffer.writeu16(b, offset, red * 2048 + green * 32 + blue)
		return 2
	end,
	Read = function(b: buffer, offset: number): (Color3, number)
		local bits = buffer.readu16(b, offset)
		return Color3.new(bits // 2048 / 31, bits // 32 % 64 / 63, bits % 32 / 31), 2
	end,
})
```

An event of one such color is 3 bytes. A client may send it only if the member sets `AllowCustom = true`, because `Read`
then runs on bytes a cheater can choose. `t.Wrap` needs no such permission: its inner type is checked first.
