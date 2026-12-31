--!strict
-- Converted by `signet convert --from zap` from test/Specs/Tooling/ConvertFixtures/Zap/Kitchen.zap.txt.
-- Review ZapKitchen.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Weapon = t.Enum("Rifle", "Shotgun", "Sniper")
local Action = t.Variant({
	Emote = {
		id = t.U8,
	},
	Idle = t.None,
	Move = {
		to = t.Vector3(),
	},
})
local Loadout = {
	badges = t.Set(t.U8, 64),
	primary = Weapon,
	secondary = t.Optional(Weapon),
	skins = t.Map(t.String(64), t.U16, 64),
	slots = t.Array(t.Int(0, 9), 4, { Min = 4 }),
}

return Net.Define("ZapKitchen", {
	Act = Net.ToServer(Action, { RateLimit = "Default" }),
	Aim = Net.ToServerArgs(function(pitch: number, yaw: number) end, { Delivery = "Unreliable", RateLimit = "Default" })(t.Float(-90, 90), t.F32),
	Look = Net.ToServerArgs(function(pitch: number, yaw: number, stance: number) end, { Delivery = "Unreliable", RateLimit = "Default" })(t.F32, t.F32, t.U8),
	Spawned = Net.ToClient({
		at = t.CFrame(),
		grid = t.CFrame({ Rotation = "Aligned" }),
		mass = t.F64,
		part = t.Optional(t.Instance.BasePart),
		since = t.DateTime,
		tint = t.Color3,
		who = t.Player,
	}),
	Chat = Net.ToServer({
		blob = t.Buffer(64),
		extra = t.Unknown(1024),
		history = t.Array(t.String(32), 256),
		tag = t.String(8),
		text = t.String(256),
	}, { RateLimit = "Default", AllowUnknown = true }),
	Equip = Net.Call(Loadout, {
		Value1 = t.Bool,
		Value2 = t.Optional(t.String(80)),
	}, { RateLimit = "Rpc" }),
})
