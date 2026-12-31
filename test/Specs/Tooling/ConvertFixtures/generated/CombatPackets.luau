--!strict
-- Converted by `signet convert --from packet` from CombatPackets.luau.
-- Review CombatPackets.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("CombatPackets", {
	Shoot = Net.ToServerArgs(function(weapon: number, origin: Vector3, direction: Vector3, shot: number) end, { RateLimit = "Default" })(t.U8, t.Vector3(), t.Vector3(t.F24), t.U32),
	Hit = Net.ToServerArgs(function(target: Instance, shot: number, headshot: boolean) end, { RateLimit = "Default" })(t.AnyInstance, t.U32, t.Bool),
	Look = Net.ToServerArgs(function(pitch: number, yaw: number) end, { RateLimit = "Default" })(t.F16, t.F16),
	Reload = Net.ToServer(t.None, { RateLimit = "Default" }),
	Snapshot = Net.ToClient(t.Array({
		Flags = t.Array(t.Bool, 8),
		Health = t.U8,
		Id = t.U16,
		Position = t.Vector3(t.F24),
		Yaw = t.F16,
	})),
	Damaged = Net.ToClientArgs(function(health: number, attacker: number) end)(t.U16, t.U8),
	Effect = Net.ToClientArgs(function(effect: number, at: CFrame, color: Color3) end)(t.U8, t.CFrame({ Rotation = "Quat", Bits = 10, Position = t.F24 }), t.Color3),
	Killfeed = Net.ToClient({
		Headshot = t.Bool,
		Killer = t.String(255),
		Victim = t.String(255),
		Weapon = t.U8,
	}),
	Respawn = Net.Call(t.U8, {
		Value1 = t.Bool,
		Value2 = t.CFrame({ Rotation = "Quat" }),
	}, { RateLimit = "Rpc" }),
	ConfirmKick = Net.CallClient(t.String(255), t.Bool),
})
