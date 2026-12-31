--!strict
-- Define used by the guard examples.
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
