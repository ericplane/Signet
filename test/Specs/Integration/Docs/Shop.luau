--!strict
-- Runnable Shop define from the calls guide.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Item = t.Struct({ id = t.U16, name = t.String(32), rarity = t.Enum("common", "rare", "epic") })
export type Item = Net.Infer<typeof(Item)>

return Net.Define("Shop", {
	Buy = Net.Call(
		{ item = t.U16, qty = t.Int(1, 99) },
		t.Result({ coins = t.U32, item = Item }, t.Enum("not-enough-coins", "sold-out", "unknown-item")),
		{ Timeout = 8, InFlight = 1, Idempotent = true, RateLimit = "Economy" }
	),
	Catalog = Net.Call(t.None, t.Array(Item, 200)),
	Confirm = Net.CallClient(t.String(80), t.Bool, { Timeout = 15 }),
	Stock = Net.ToClient(t.Map(t.U16, t.U16, 200)),
})
