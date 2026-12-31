--!strict
-- Every server example of docs/guide/guards.md, in its order.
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

-- The guide says in words what these tables hold.
local Players = game:GetService("Players")
local Net = require(ReplicatedStorage.Packages.Signet)
local realm = require(ReplicatedStorage.Shared.Net.Realm).Server
local turrets: { [Player]: BasePart } = {}
local plots: { [Player]: Model } = {}
local floors: { [Player]: BasePart } = {}
local vehicles: { [Player]: Model } = {}
local ships: { [Player]: Model } = {}
local progress: { [Player]: number } = {}
local PRICES: { [number]: number } = {}

arena.Swing.Guard(Guards.Cooldown(0.5))

Net.Server.OnViolation(function(player, violation)
	if violation.Kind == "Guard" then
		print(player.Name, violation.Event, violation.Reason)
		-- Alex  Arena.Swing  Distance: 62.4 studs away, 53.6 allowed
	end
end)

arena.Swing.Guard(function(player)
	if player:GetAttribute("Stunned") then
		return false, "stunned"
	end
	return true
end)

-- players on phones: a swing may come up to 0.2 s early
arena.Swing.Guard(Guards.Cooldown(0.5, { Slack = 0.2 }))

-- one cooldown for both: a swing also delays the next shot
local attack: Guards.Guard<...any> = Guards.Cooldown(0.8)
arena.Swing.Guard(attack)
arena.Shoot.Guard(attack)

-- five spells in any ten seconds, however they are spread
realm.Cast.Guard(Guards.Rate(5, 10))

-- the client reports coins in batches: 20 a second, and up to 60 at once after a quiet moment
realm.Collect.Guard(Guards.Budget(function(_, collect) return collect.coins end, 20, { Burst = 60 }))

-- a mounted turret: measure from the turret the player sits in
arena.Swing.Guard(Guards.Distance(function(_, swing) return swing.target end, 40, {
	From = function(player)
		local turret = turrets[player]
		return if turret then turret.Position else nil
	end,
}))

-- a car: at most 120 studs a second, and after a pause judged from where the server has it
arena.Drive.Guard(Guards.MaxSpeed(function(_, drive) return drive.at end, 120, {
	From = function(player)
		local vehicle = vehicles[player]
		return if vehicle then vehicle:GetPivot().Position else nil
	end,
}))

local function sendToStart(player: Player, start: CFrame)
	vehicles[player]:PivotTo(start)
	Guards.Teleported(player, start.Position) -- a claim sent from the old place is refused
end

-- only the map stops a shot; players who run through the line do not
local onlyMap = RaycastParams.new()
onlyMap.FilterType = Enum.RaycastFilterType.Include
onlyMap.FilterDescendantsInstances = { workspace:WaitForChild("Map") }

arena.Shoot.Guard(Guards.LineOfSight(function(_, shot) return shot.at end, {
	Raycast = function(origin, direction) return workspace:Raycast(origin, direction, onlyMap) end,
}))

-- a hitscan shot: within the weapon's range, and on the target where the shooter saw it
Guards.Track(workspace:WaitForChild("Dummy") :: Model) -- an NPC: player characters are tracked already
arena.Shoot.Guard(Guards.All(
	Guards.Distance(function(_, shot) return shot.at end, 300),
	Guards.HitAt(function(_, shot) return shot.part end, function(_, shot) return shot.at end, function(_, shot)
		return shot.when
	end)
))

-- the block the player places is at most 16 studs tall
arena.Place.Guard(Guards.Range(function(_, place) return place.block.Size.Y end, 0, 16))

-- today's offers; the server may change this table while the game runs
local onSale: { [number]: boolean } = { [12] = true, [40] = true }

local buy = Guards.For(realm.Buy)
realm.Buy.Guard(buy.OneOf(function(_, request) return request.item end, onSale))

realm.Buy.Guard(buy.OneOf(function(_, request) return request.item end, function(_, item)
	return PRICES[item] ~= nil
end))

-- the price the player saw is still the price
realm.Buy.Guard(buy.Matches(
	function(_, request) return request.price end,
	function(_, request) return PRICES[request.item] end
))

-- blocks on a plot, or a plot itself, that the server stamped with its owner's UserId
arena.Place.Guard(Guards.Owner(function(_, place) return place.block end, { Attribute = "OwnerUserId" }))

-- each player builds on their own plot only
arena.Place.Guard(Guards.Within(function(_, place) return place.block end, function(player)
	return plots[player]
end))

-- each chest once a player
realm.Open.Guard(Guards.Unique(function(_, open) return open.chest end, math.huge))

-- checkpoints in order, none left out, and on from where the player's saved run stopped
realm.Checkpoint.Guard(Guards.Increasing(function(_, pass) return pass.number end, {
	MaxStep = 1,
	Start = function(player) return progress[player] end,
}))

arena.Swing.Guard(Guards.Custom("NotStunned", function(player)
	local left = (player:GetAttribute("StunnedUntil") :: number? or 0) - workspace:GetServerTimeNow()
	if left > 0 then
		return false, `stunned for {math.ceil(left)} s`
	end
	return true
end))

-- inside the arena or on a block the player owns, and never while stunned
arena.Place.Guard(Guards.All(
	function(player) return player:GetAttribute("Stunned") ~= true end,
	Guards.Any(
		Guards.Within(function(_, place) return place.block end, workspace:WaitForChild("Arena")),
		Guards.Owner(function(_, place) return place.block end, { Attribute = "OwnerUserId" })
	)
))

-- no fighting within 30 studs of the spawn
local spawnPad = workspace:WaitForChild("Spawn") :: BasePart
arena.Swing.Guard(Guards.Not(Guards.Distance(function() return spawnPad end, 30, { Slack = 0, PingSpeed = 0 })))

-- the getter knows that `to` is a Vector3, and an editor completes it
local move = Guards.For(arena.Move)
arena.Move.Guard(move.MaxSpeed(function(_, to) return to end, 24))

-- players steer a ship, while their character sits somewhere else
local function shipPosition(player: Player): Vector3?
	local ship = ships[player]
	return if ship then ship:GetPivot().Position else nil
end

Guards.Configure({ PlayerPosition = shipPosition })
Net.Configure({ Server = { PlayerPosition = shipPosition } }) -- the same place for Net.Near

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

arena.Swing.Guard(Guards.Cooldown(function(player)
	return if player:GetAttribute("Haste") then 0.3 else 0.5
end))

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

local throwing = Guards.For(realm.Throw)
realm.Throw.Guard(throwing.Any(
	function(_, throw) return throw.target == nil end,
	throwing.Distance(function(_, throw) return throw.target end, 60)
))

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

realm.Use.Guard(Guards.Within(function(_, use) return use.tool end, function(player) return player.Character end))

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

realm.Build.Guard(Guards.Custom("InsidePlot", function(player, build)
	local floor = floors[player]
	if floor == nil then
		return false, "no plot"
	end
	local at = floor.CFrame:PointToObjectSpace(build.at) -- also right when the plot is rotated
	return math.abs(at.X) <= floor.Size.X / 2 and math.abs(at.Z) <= floor.Size.Z / 2 and math.abs(at.Y) <= 60
end))

-- two arguments: hand the guard the one it checks, and return its answer
local moveSpeed = Guards.MaxSpeed(function(_, to: Vector3) return to end, 24)
arena.Move.Guard(function(player, to, _sprinting)
	return moveSpeed(player, to)
end)

return { sendToStart = sendToStart, onNewRace = onNewRace }
