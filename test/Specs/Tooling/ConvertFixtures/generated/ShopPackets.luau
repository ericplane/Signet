--!strict
-- Converted by `signet convert --from packet` from ShopPackets.luau.
-- Review ShopPackets.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("ShopPackets", {
	Inventory = Net.ToClient(t.Array({
		Count = t.U16,
		Id = t.U16,
	})),
	Gold = Net.ToClient(t.U32),
	Equip = Net.ToServerArgs(function(slot: number, item: number) end, { RateLimit = "Default" })(t.U8, t.U16),
	Buy = Net.CallArgs(function(item: number, quantity: number) end, { RateLimit = "Rpc", Timeout = 5 })({
		Value1 = t.Bool,
		Value2 = t.String(255),
	}, t.U16, t.U8),
	Sell = Net.CallArgs(function(item: number, count: number) end, { RateLimit = "Rpc" })(t.U32, t.U16, t.U16),
	Catalog = Net.Call(t.U8, t.Array({
		Icon = t.String(255),
		Id = t.U16,
		Name = t.String(255),
		Price = t.U32,
		Rarity = t.U8,
		Tint = t.Color3,
	}), { RateLimit = "Rpc" }),
	Gift = Net.ToServerArgs(function(recipient: Instance, stack: {
		Count: number,
		Id: number,
	}, note: string) end, { RateLimit = "Default" })(t.AnyInstance, t.Struct({
		Count = t.U16,
		Id = t.U16,
	}), t.String(16358)),
	Restock = Net.ToClientArgs(function(item: number, stock: {
		Boolean: boolean,
		Number: number,
	}) end)(t.U16, t.Struct({
		Boolean = t.Bool,
		Number = t.Int(0, 127),
	})),
	ConfirmPurchase = Net.CallClient({
		item = t.U16,
		price = t.U32,
	}, t.Bool),
})
