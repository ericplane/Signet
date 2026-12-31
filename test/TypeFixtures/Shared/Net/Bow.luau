--!strict
-- ReplicatedStorage/Shared/Net/Bow.luau (docs/guide/recipes/common-cases.md)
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
