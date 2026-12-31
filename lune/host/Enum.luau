--!nonstrict
-- Interns EnumItems so repeated lookups return the same table key.
local roblox = require("@lune/roblox")

return function(H)
	local database = H.Reflection
	local enumNames = {}
	for _, name in database:GetEnumNames() do
		enumNames[name] = true
	end

	local Enums = {}
	local EnumMethods = {}
	local ItemMethods = {}
	local EnumMeta = {}
	local ItemMeta = {}
	local created = {}

	local function itemIndex(self, key)
		local method = ItemMethods[key]
		if method then
			return method
		end
		error(`{key} is not a valid member of "{tostring(self)}"`, 2)
	end

	function ItemMethods.IsA(self, enumName: string): boolean
		return rawget(rawget(self, "EnumType"), "_name") == enumName
	end

	ItemMeta.__index = itemIndex
	ItemMeta.__tostring = function(self)
		return `Enum.{rawget(rawget(self, "EnumType"), "_name")}.{rawget(self, "Name")}`
	end
	ItemMeta.__newindex = function(self, key)
		error(`{key} cannot be assigned to`, 2)
	end

	local function buildEnum(name: string)
		local source = database:GetEnum(name)
		local enum = setmetatable({ [H.DT] = "Enum", _name = name, _items = {}, _byValue = {} }, EnumMeta)
		local ordered = {}
		for itemName, value in source.Items do
			table.insert(ordered, { itemName, value })
		end
		table.sort(ordered, function(a, b)
			if a[2] == b[2] then
				return a[1] < b[1]
			end
			return a[2] < b[2]
		end)
		local list = {}
		for _, pair in ordered do
			local item = setmetatable({
				[H.DT] = "EnumItem",
				Name = pair[1],
				Value = pair[2],
				EnumType = enum,
			}, ItemMeta)
			enum._items[pair[1]] = item
			if enum._byValue[pair[2]] == nil then
				enum._byValue[pair[2]] = item
			end
			table.insert(list, item)
		end
		rawset(enum, "_list", list)
		return enum
	end

	function EnumMethods.GetEnumItems(self)
		return table.clone(rawget(self, "_list"))
	end
	function EnumMethods.FromValue(self, value: number)
		return rawget(self, "_byValue")[value]
	end
	function EnumMethods.FromName(self, name: string)
		return rawget(self, "_items")[name]
	end

	EnumMeta.__index = function(self, key)
		local item = rawget(self, "_items")[key]
		if item ~= nil then
			return item
		end
		local method = EnumMethods[key]
		if method then
			return method
		end
		error(`{key} is not a valid member of "Enum.{rawget(self, "_name")}"`, 2)
	end
	EnumMeta.__tostring = function(self)
		return rawget(self, "_name")
	end
	EnumMeta.__newindex = function(_self, key)
		error(`{key} cannot be assigned to`, 2)
	end

	local function getEnum(name: string)
		local enum = created[name]
		if enum == nil and enumNames[name] then
			enum = buildEnum(name)
			created[name] = enum
		end
		return enum
	end

	local RootMethods = {
		GetEnums = function(_self)
			local out = {}
			for name in enumNames do
				table.insert(out, getEnum(name))
			end
			table.sort(out, function(a, b)
				return rawget(a, "_name") < rawget(b, "_name")
			end)
			return out
		end,
	}

	setmetatable(Enums, {
		__index = function(_self, key)
			local enum = getEnum(key)
			if enum then
				return enum
			end
			local method = RootMethods[key]
			if method then
				return method
			end
			error(`{key} is not a valid member of "Enum"`, 2)
		end,
		__newindex = function(_self, key)
			error(`{key} cannot be assigned to`, 2)
		end,
		__tostring = function()
			return "Enum"
		end,
	})
	rawset(Enums, H.DT, "Enums")

	--- Converts EnumItem userdata from reflection defaults and deserialised models to
	--- the host's shared item.
	function H.FromLuneEnumItem(value)
		if type(value) == "userdata" and typeof(value) == "EnumItem" then
			local enumName, itemName = string.match(tostring(value), "Enum%.([%w_]+)%.([%w_]+)")
			local enum = enumName and getEnum(enumName)
			if enum then
				return rawget(enum, "_items")[itemName] or value
			end
		end
		return value
	end

	--- Converts a host item for use in Lune datatype constructors.
	function H.ToLuneEnumItem(value)
		if type(value) == "table" and rawget(value, H.DT) == "EnumItem" then
			return (roblox.Enum :: any)[rawget(rawget(value, "EnumType"), "_name")][rawget(value, "Name")]
		end
		return value
	end

	function H.IsEnumItem(value): boolean
		return type(value) == "table" and rawget(value, H.DT) == "EnumItem"
	end

	H.Enum = Enums
	return Enums
end
