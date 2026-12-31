--!strict
-- The old solver accepts a define module with the package typed as any.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net: any = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Weapon = t.Enum("sword", "bow", "staff")

return Net.Define("Combat", {
	Hit = Net.ToServer({
		target = t.Instance.BasePart,
		weapon = Weapon,
		charge = t.Float(0, 1, 1 / 255),
		crit = t.Bool,
	}, { RateLimit = "Action" }),
	Aim = Net.ToServer(t.Vector3(t.Float(-1, 1, 1 / 1024)), { Delivery = "Latest" }),
	Ready = Net.ToServer(t.None),
	Damaged = Net.ToClient({ amount = t.U16, from = t.Optional(t.Player), at = t.Vector3(t.F16) }),
	Effect = Net.ToClientArgs(function(name: string, at: Vector3) end)(t.String(24), t.Vector3(t.F16)),
	Round = Net.Value({ phase = t.Enum("lobby", "play", "end"), endsAt = t.F64 }),
	Ping = Net.Duplex(t.F64, { Delivery = "Unreliable" }),
	Ability = {
		Cast = Net.ToServer({ slot = t.Int(1, 4), aim = t.Optional(t.Vector3()) }),
	},
})
