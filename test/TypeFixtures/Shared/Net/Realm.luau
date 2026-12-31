--!strict
-- Second define of the guard examples.
-- ReplicatedStorage/Shared/Net/Realm.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Realm", {
	Cast = Net.ToServer({ spell = t.String(16), target = t.Instance.Model }, { RateLimit = "Action" }),
	Throw = Net.ToServer({ target = t.Optional(t.Player), at = t.Vector3() }, { RateLimit = "Action" }),
	Slam = Net.ToServer({ targets = t.Array(t.Instance.Model, 8) }, { RateLimit = "Action" }),
	Use = Net.ToServer({ tool = t.Instance.Tool }, { RateLimit = "Action" }),
	Collect = Net.ToServer({ coins = t.U8 }),
	Checkpoint = Net.ToServer({ number = t.U8 }),
	Build = Net.ToServer({ item = t.U16, at = t.Vector3() }),
	Open = Net.Call({ chest = t.U16 }, t.Bool),
	Buy = Net.Call({ item = t.U16, price = t.U32 }, t.Bool, { RateLimit = "Economy", Idempotent = true }),
})
