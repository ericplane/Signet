--!strict
-- The defines of docs/guide/recipes/common-cases.md
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Items = require(ReplicatedStorage.Shared.Items)
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Item = t.Wrap(t.U16, function(item: Items.Item): number
	return item.Id
end, function(id: number): Items.Item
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

return Net.Define("Dungeon", {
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
