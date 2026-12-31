--!strict
-- ReplicatedStorage/Shared/Net/Combat.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Weapon = t.Enum("sword", "bow", "staff") -- 2 header bits; typed "sword" | "bow" | "staff"

return Net.Define("Combat", {
	Hit = Net.ToServer({
		target = t.Instance.BasePart, -- Engine ref + IsA check + 2 B binding tag.
		weapon = Weapon,
		charge = t.Float(0, 1, 1 / 255), -- quantized: 1 B
		crit = t.Bool, -- 1 bit in the struct header
	}, { RateLimit = "Action" }),
	Aim = Net.ToServer(t.Vector3(t.Float(-1, 1, 1 / 1024)), { Delivery = "Latest" }), -- 6 B, newest wins
	Ready = Net.ToServer(t.None),

	Damaged = Net.ToClient({ amount = t.U16, from = t.Optional(t.Player), at = t.Vector3(t.F16) }),
	Snapshot = Net.ToClient(t.Array({
		id = t.U16,
		cframe = t.CFrame({ Rotation = "Quat", Bits = 15 }), -- 12 B f32 position + 6 B rotation
		health = t.Int(0, 100),
	}, 40), { Delivery = "Latest", Priority = "High" }), -- 40 x 21 + 1 = 841 B: fits one datagram
	Effect = Net.ToClientArgs(function(name: string, at: Vector3) end)(t.String(24), t.Vector3(t.F16)),

	Round = Net.Value({ phase = t.Enum("lobby", "play", "end"), endsAt = t.F64 }), -- starts at its zero value

	Ping = Net.Duplex(t.F64, { Delivery = "Unreliable" }),

	Ability = {
		Cast = Net.ToServer({ slot = t.Int(1, 4), aim = t.Optional(t.Vector3()) }),
		Cooldowns = Net.ToClient(t.Map(t.Int(1, 4), t.F32, 4)),
	},
})
