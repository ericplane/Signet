--!strict
-- The defines of docs/guide/recipes/common-cases.md, with a small item table of their own.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

type Item = { Id: number, Name: string }
local Items = { Sword = { Id = 1, Name = "Sword" } :: Item, ById = {} :: { [number]: Item } }
Items.ById[1] = Items.Sword

local Item = t.Wrap(t.U16, function(item: Item): number
	return item.Id
end, function(id: number): Item
	return assert(Items.ById[id], "no such item") -- an error drops the event
end)

local Rgb565 = t.Custom({
	Id = "Rgb565",
	MinSize = 2,
	MaxSize = 2,
	Write = function(b: buffer, offset: number, color: Color3): number
		local red, green, blue = math.round(color.R * 31), math.round(color.G * 63), math.round(color.B * 31)
		buffer.writeu16(b, offset, red * 2048 + green * 32 + blue)
		return 2
	end,
	Read = function(b: buffer, offset: number): (Color3, number)
		local bits = buffer.readu16(b, offset)
		return Color3.new(bits // 2048 / 31, bits // 32 % 64 / 63, bits % 32 / 31), 2
	end,
})

local Dungeon = Net.Define("IntegrationDocsDungeon", {
	Damage = Net.ToClient({ target = t.U16, amount = t.U8, crit = t.Bool }),
	Inventory = Net.Value(t.Map(t.U32, { kind = t.U16, count = t.U16 }, 2000), { Default = {}, Delta = true }),
	Enemies = Net.Value(
		t.Map(t.U24, { kind = t.U8, health = t.U16, at = t.Vector3(t.F24) }, 500),
		{ Default = {}, Delta = true }
	),
	Moved = Net.ToClient(
		{ id = t.U24, position = t.Vector3(t.F24) },
		{ Delivery = "Latest", LatestKey = "id", Refresh = 1 }
	),
	Dropped = Net.ToClient(Item),
	Painted = Net.ToClient(Rgb565),
})

return { Define = Dungeon, Items = Items }
