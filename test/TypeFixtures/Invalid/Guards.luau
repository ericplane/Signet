--!strict
-- Line-precise sentinels for SignetGuards on Signet faces. `-- ERR` lines must error; every other line must be clean.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local t = Net.T
local arena = require(ReplicatedStorage.Shared.Net.Arena).Server
local defs = Net.Define("GuardSentinels", {
	Move = Net.ToServerArgs(function(position: Vector3, speed: number) end)(t.Vector3(), t.F32),
	Buy = Net.Call({ item = t.String(16), count = t.U8 }, t.Bool),
	Cast = Net.ToServer({ spell = t.String(16), at = t.Vector3(), shot = t.U32 }),
})
local server = defs.Server

-- top-level guards fit every face kind: struct, one- and two-argument tuples, calls
defs.Server.Move.Guard(Guards.Cooldown(1))
arena.Emote.Guard(Guards.Cooldown(2))
server.Buy.Guard(Guards.Cooldown(1))
defs.Server.Move.Guard(Guards.MaxSpeed(function(_, at: Vector3) return at end, 30))
defs.Server.Move.Guard(Guards.Range(function(_, _at: Vector3, speed: number) return speed end, 0, 30))
arena.Swing.Guard(Guards.All(Guards.Distance(function(_, swing) return swing.target end, 8), Guards.Cooldown(0.5)))

-- top-level getters infer their payload from their own body; Guards.For(face) types them from the face
arena.Swing.Guard(Guards.Distance(function(_, swing) return swing.nope end, 8)) -- ERR? known gap: use Guards.For
local swing = Guards.For(arena.Swing)
arena.Swing.Guard(swing.Distance(function(_, s) return s.nope end, 8)) -- ERR the face's payload has no `nope`
arena.Swing.Guard(swing.All(swing.Distance(function(_, s) return s.target end, 8), swing.Cooldown(0.5)))
arena.Swing.Guard(swing.Distance(function(_, _s) return "far" end, 8)) -- ERR not a Target
arena.Swing.Guard(swing.Not(swing.Custom("Ready", function(player, s, context) return context.Now > 0 and s.target ~= nil end)))

-- tuple faces: getters receive every argument, typed
local move = Guards.For(defs.Server.Move)
defs.Server.Move.Guard(move.All(
	move.MaxSpeed(function(_, at) return at end, 30),
	move.Range(function(_, _at, speed) return speed end, 0, 30)
))
defs.Server.Move.Guard(move.Range(function(_, at) return at end, 0, 30)) -- ERR a Vector3 is not a number
defs.Server.Move.Guard(move.Range(function(_, _at, speed) return speed.X end, 0, 30)) -- ERR a number has no X

-- calls and options: Key getters see the face's data too
local buy = Guards.For(server.Buy)
server.Buy.Guard(buy.All(
	buy.OneOf(function(_, request) return request.item end, { Sword = true, Bow = true }),
	buy.Budget(function(_, request) return request.count end, 10, { Burst = 20 }),
	buy.Rate(5, 1, { Key = function(_, request) return request.item end })
))
local _key = buy.Rate(5, 1, { Key = function(_, request) return request.price end }) -- ERR no `price`
local _keyType = buy.Cooldown(1, { Key = function(_, request) return { request.item } end }) -- ERR not a Key
local cast = Guards.For(server.Cast)
server.Cast.Guard(cast.All(
	cast.Unique(function(_, c) return c.shot end, 10),
	cast.Increasing(function(_, c) return c.shot end, { MaxStep = 4 }),
	cast.Matches(function(_, c) return c.at end, function(player) return (player.Character :: Model):GetPivot().Position end, 4),
	cast.LineOfSight(function(_, c) return c.at end, { Slack = 2 })
))
local _truth = cast.Matches(function(_, c) return c.at end, function() return "x" end) -- ERR? known gap: T widens to a union

-- a kit fits only its own face
arena.Swing.Guard(move.Cooldown(1)) -- ERR built for Move
defs.Server.Move.Guard(swing.Cooldown(1)) -- ERR built for Swing
local _notFace = Guards.For(arena) -- ERR a define's side is not a face

-- an annotated guard for a struct face names the context too
local annotated: Guards.Guard<{ target: Model }, Guards.GuardContext> = swing.Cooldown(1)
arena.Swing.Guard(annotated)

-- getters' return values and the option tables are checked
arena.Equip.Guard(Guards.Owner(function(_, equip) return equip.tool.Name end)) -- ERR not an Instance
arena.Place.Guard(Guards.Range(function(_, place) return place.block end, 0, 64)) -- ERR not a number
local _cooldown = Guards.Cooldown("1") -- ERR seconds is a number
local _teleported = Guards.Teleported() -- ERR needs a player
local _reset = Guards.Reset(somePlayer) -- ERR there is no Reset
local _place = Guards.Teleported(somePlayer, "spawn") -- ERR the position is a Vector3
local _from = Guards.MaxSpeed(function(_, at: Vector3) return at end, 30, { From = 5 }) -- ERR From is a function
local _anchor = Guards.MaxSpeed(function(_, at: Vector3) return at end, 30, { Anchor = 5 }) -- ERR? known gap: extra keys type-check, the constructor raises
local _list = Guards.OneOf(function(_, x: string) return x end, { "Sword" }) -- ERR a list is not a set
Guards.Configure({ PingSpeed = "fast" }) -- ERR a number or a getter
Guards.Configure({ PlayerPosition = function(player) return player.Character and player.Character:GetPivot().Position end })

-- limits: a number, or a function that sees the face's data
arena.Swing.Guard(swing.Distance(function(_, s) return s.target end, function(player) return player:GetAttribute("Reach") :: number? end))
defs.Server.Move.Guard(move.MaxSpeed(function(_, at) return at end, function(_, _at, speed) return speed end, { MaxPause = 2 }))
server.Cast.Guard(cast.Increasing(function(_, c) return c.shot end, { Start = -1, MaxStep = function(_, c) return #c.spell end }))
arena.Swing.Guard(Guards.Distance(function(_, s) return s.target end, function(player) return player:GetAttribute("Reach") :: number? end))
arena.Swing.Guard(Guards.Distance(function(_, s) return s.target end, function(_, s) return if s.target.Parent then 8 else 0 end)) -- ERR? known gap: use Guards.For
local _limitText = swing.Cooldown(function() return "1" end) -- ERR a limit function returns a number
local _limitData = buy.Cooldown(function(_, request) return request.price end) -- ERR no `price`
local _limitArg = move.Range(function(_, _at, speed) return speed end, 0, function(_, at) return at end) -- ERR a Vector3 is not a number
local _burst = buy.Budget(function(_, request) return request.count end, 10, { Burst = "20" }) -- ERR Burst is a number or a getter
local _start = cast.Increasing(function(_, c) return c.shot end, { Start = "x" }) -- ERR Start is a number or a getter
local _pause = Guards.MaxSpeed(function(_, at: Vector3) return at end, 30, { MaxPause = "1" }) -- ERR MaxPause is a number

-- a player is a target, and an owner is a Player or a UserId
arena.Swing.Guard(swing.Distance(function(player) return player end, 8))
arena.Swing.Guard(swing.Owner(function(_, s) return s.target end, { OwnerOf = function(_instance) return 1 end }))
local _ownerOf = swing.Owner(function(_, s) return s.target end, { OwnerOf = function(instance) return instance.Name end }) -- ERR not an owner

-- a guard of the game's own may refuse with a reason, which is a string
arena.Swing.Guard(function(player) return player.UserId > 0, "guests may not swing" end)
arena.Swing.Guard(swing.Custom("Ready", function(_, s) return s.target.Parent ~= nil, "gone" end))
arena.Swing.Guard(swing.Custom("Ready", function(_, s) return s.target.Parent ~= nil end))
arena.Swing.Guard(function(_player) return false, 5 end) -- ERR a reason is a string
defs.Server.Move.Guard(function(_player) return false, 5 end) -- ERR a reason is a string on a tuple face too
server.Buy.Guard(function(_player) return false, 5 end) -- ERR and on a call
local _reason = swing.Custom("Ready", function(_player) return false, 5 end) -- ERR and in a guard inside another
local _onlyText = swing.Custom("Ready", function(_player) return "stunned" end) -- ERR a reason alone is no answer

-- a wrapper passes on everything a guard answers
local speed = move.MaxSpeed(function(_, at) return at end, 30)
defs.Server.Move.Guard(function(player, at, studs) return speed(player, at, studs) end)
local _plain: (player: Player) -> boolean = Guards.Cooldown(1) -- ERR a guard returns a text too: annotate it Guards.Guard

Guards.Forget(speed, somePlayer)
Guards.ForgetAll(speed)
Guards.Forget(speed) -- ERR needs a player
Guards.Forget(somePlayer, speed) -- ERR the guard comes first
Guards.ForgetAll(somePlayer) -- ERR a player is not a guard

return nil
