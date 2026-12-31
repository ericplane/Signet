--!strict
-- The item table of docs/guide/recipes/common-cases.md: both realms require it.
export type Item = { Id: number, Name: string, Use: (self: Item) -> string }

local function use(self: Item): string
	return `used {self.Name}`
end

local Items = {
	Sword = { Id = 1, Name = "Sword", Use = use } :: Item,
	Potion = { Id = 2, Name = "Potion", Use = use } :: Item,
}

local byId: { [number]: Item } = {}
for _, item in { Items.Sword, Items.Potion } do
	byId[item.Id] = item
end

return { Sword = Items.Sword, Potion = Items.Potion, ById = byId }
