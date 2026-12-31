--!strict
-- Converted by `signet convert --from blink` from Shop.blink.
-- Review Shop.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local ItemId = t.U16
local Gold = t.U32
local Rarity = t.Enum("Common", "Uncommon", "Rare", "Epic", "Legendary")
local Slot = t.Enum("Head", "Chest", "Legs", "MainHand", "OffHand")
local ItemStack = {
	Count = t.Int(1, 999),
	Durability = t.Optional(t.Int(0, 100)),
	Id = ItemId,
}
local CatalogEntry = {
	Id = ItemId,
	Name = t.String(48, { Min = 1 }),
	OnSaleUntil = t.Optional(t.DateTime),
	Price = Gold,
	Rarity = Rarity,
	Tint = t.Optional(t.Color3),
}
local ItemDetails = {
	Description = t.String(512),
	Id = ItemId,
	Name = t.String(48, { Min = 1 }),
	OnSaleUntil = t.Optional(t.DateTime),
	Price = Gold,
	Rarity = Rarity,
	Tags = t.Array(t.String(16), 8),
	Tint = t.Optional(t.Color3),
}
local Inventory = t.Map(ItemId, ItemStack)
local Equipment = t.Map(Slot, ItemId)
local PurchaseResult = t.Variant({
	Bought = {
		Gold = Gold,
		Stack = ItemStack,
	},
	Cooldown = {
		Seconds = t.U8,
	},
	NotEnoughGold = {
		Missing = Gold,
	},
	SoldOut = t.None,
})
local Shop_Trade_Offer = {
	Gold = Gold,
	Items = t.Array(ItemStack, 12),
	To = t.Player,
}

return Net.Define("Shop", {
	InventorySync = Net.ToClient(Inventory),
	GoldChanged = Net.ToClient(Gold),
	EquipmentSync = Net.ToClient(Equipment),
	Equip = Net.ToServerArgs(function(slot: "Head" | "Chest" | "Legs" | "MainHand" | "OffHand", item: number?) end, { RateLimit = "Default" })(Slot, t.Optional(ItemId)),
	Drop = Net.ToServerArgs(function(item: number, count: number) end, { RateLimit = "Default" })(ItemId, t.Int(1, 999)),
	Shop = {
		Buy = Net.CallArgs(function(item: number, quantity: number) end, { RateLimit = "Rpc" })(PurchaseResult, ItemId, t.Int(1, 99)),
		Sell = Net.CallArgs(function(item: number, count: number) end, { RateLimit = "Rpc" })({
			Value1 = t.Bool,
			Value2 = Gold,
		}, ItemId, t.Int(1, 999)),
		Browse = Net.CallArgs(function(rarity: ("Common" | "Uncommon" | "Rare" | "Epic" | "Legendary")?, cursor: number) end, { RateLimit = "Rpc" })({
			Items = t.Array(CatalogEntry, 50),
			NextCursor = t.Optional(t.U16),
		}, t.Optional(Rarity), t.U16),
		Details = Net.Call(ItemId, t.Optional(ItemDetails), { RateLimit = "Rpc" }),
		Trade = {
			Propose = Net.Call(Shop_Trade_Offer, t.Bool, { RateLimit = "Rpc" }),
			Incoming = Net.ToClientArgs(function(from: Player, offer: {
				Gold: number,
				Items: { {
					Count: number,
					Durability: number?,
					Id: number,
				} },
				To: Player,
			}) end)(t.Player, t.Struct(Shop_Trade_Offer)),
			Respond = Net.ToServerArgs(function(from: Player, accepted: boolean) end, { RateLimit = "Default" })(t.Player, t.Bool),
		},
	},
})
