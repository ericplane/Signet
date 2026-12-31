--!strict
-- Converted by `signet convert --from blink` from Combat.blink.
-- Review Combat.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local EntityId = t.U16
local Health = t.Int(0, 100)
local ShotId = t.U32
local WeaponKind = t.Enum("Rifle", "Shotgun", "Sniper", "Pistol", "Melee")
local HitZone = t.Enum("Head", "Torso", "Limb")
local StatusFlags = {
	Burning = t.Bool,
	Invisible = t.Bool,
	Shielded = t.Bool,
	Slowed = t.Bool,
	Stunned = t.Bool,
}
local HitReport = {
	Direction = t.Vector3(t.F16),
	Distance = t.Float(0, 2048),
	Origin = t.Vector3(),
	Shot = ShotId,
	Target = EntityId,
	Zone = HitZone,
}
local EntityState = {
	Armor = t.Optional(t.Int(0, 100)),
	Health = Health,
	Id = EntityId,
	Position = t.Vector3(),
	Status = StatusFlags,
	Yaw = t.F16,
}
local Ability = t.Variant({
	Dash = {
		Direction = t.Vector3(t.F16),
	},
	Grenade = {
		Fuse = t.Int(1, 5),
		Origin = t.Vector3(),
		Velocity = t.Vector3(t.F16),
	},
	Heal = {
		Amount = t.Int(1, 50),
	},
	Shield = t.None,
})

return Net.Define("Combat", {
	Fire = Net.ToServerArgs(function(weapon: "Rifle" | "Shotgun" | "Sniper" | "Pistol" | "Melee", shot: number, origin: Vector3, direction: Vector3) end, { RateLimit = "Default" })(WeaponKind, ShotId, t.Vector3(), t.Vector3(t.F16)),
	ReportHit = Net.ToServer(HitReport, { RateLimit = "Default" }),
	Look = Net.ToServerArgs(function(pitch: number, yaw: number) end, { Delivery = "Unreliable", RateLimit = "Default" })(t.F16, t.F16),
	Reload = Net.ToServer(t.None, { RateLimit = "Default" }),
	Snapshot = Net.ToClient(t.Array(EntityState, 64), { Delivery = "Unreliable", Chunk = true }),
	Damaged = Net.ToClientArgs(function(entity: number, health: number, zone: "Head" | "Torso" | "Limb") end)(EntityId, Health, HitZone),
	Killed = Net.ToClient({
		Headshot = t.Bool,
		Killer = t.Optional(EntityId),
		Victim = EntityId,
		Weapon = t.Optional(WeaponKind),
	}),
	Muzzle = Net.ToClientArgs(function(shooter: number, muzzle: CFrame) end, { Delivery = "Unreliable" })(EntityId, t.CFrame({ Rotation = "Quat", Bits = 10 })),
	Abilities = {
		Cast = Net.ToServer(Ability, { RateLimit = "Default" }),
		Cooldowns = Net.ToClient(t.Map(t.String(16), t.Float(0, 120))),
	},
	Respawn = Net.Call(t.Int(1, 8), {
		Value1 = t.Bool,
		Value2 = t.Optional(t.CFrame()),
	}, { RateLimit = "Rpc" }),
	GetLoadout = Net.Call(t.None, t.Array(WeaponKind, 4, { Min = 4 }), { RateLimit = "Rpc" }),
})
