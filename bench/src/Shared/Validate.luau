--!strict
-- Checks client payloads for adapters whose transports deliver untyped arguments. The
-- checks match the constraints of the schema-based adapters.

local Validate = {}

-- Each VM counts failed checks independently.
Validate.Stopped = 0

local function isNumber(x: any, lo: number, hi: number): boolean
	return type(x) == "number" and x == x and x >= lo and x <= hi
end

local function isString(x: any, max: number): boolean
	return type(x) == "string" and #x <= max
end

local function optString(x: any, max: number): boolean
	return x == nil or isString(x, max)
end

local function isInteger(x: any, lo: number, hi: number): boolean
	return isNumber(x, lo, hi) and x % 1 == 0
end

local function stopped(): boolean
	Validate.Stopped += 1
	return false
end

function Validate.Small(code: any, value: any): boolean
	if isNumber(code, 0, 255) and math.floor(code) == code and type(value) == "number" and value == value then
		return true
	end
	return stopped()
end

function Validate.Mixed(m: any): boolean
	if type(m) ~= "table" then
		return stopped()
	end
	if not isString(m.name, 32) or not optString(m.title, 32) or not isInteger(m.level, 0, 65535) then
		return stopped()
	end
	if not optString(m.lastMessage, 128) then
		return stopped()
	end
	local g = m.guild
	if g ~= nil then
		if
			type(g) ~= "table"
			or not isString(g.name, 32)
			or not isInteger(g.rank, 0, 255)
			or not optString(g.motto, 64)
		then
			return stopped()
		end
	end
	local s = m.settings
	if type(s) ~= "table" or not isInteger(s.volume, 0, 255) or type(s.sensitivity) ~= "number" then
		return stopped()
	end
	if optString(s.language, 16) then
		return true
	end
	return stopped()
end

function Validate.Echo(n: any): boolean
	if isNumber(n, 0, 4294967295) then
		return true
	end
	return stopped()
end

local function isVector(v: any): boolean
	if typeof(v) ~= "Vector3" then
		return false
	end
	local x, y, z = v.X, v.Y, v.Z
	return x == x
		and y == y
		and z == z
		and math.abs(x) ~= math.huge
		and math.abs(y) ~= math.huge
		and math.abs(z) ~= math.huge
end

-- Match the list limits in Types.Inventory and the schema and IDL adapters.
Validate.INVENTORY_MAX = 4096
Validate.UPLOAD_MAX = 1024

--- Check S9 inventories against the item limit and the field ranges in Types.Inventory.
function Validate.Inventory(v: any, maxItems: number?): boolean
	if type(v) ~= "table" or not isInteger(v.rev, 0, 65535) or not isInteger(v.gold, 0, 4294967295) then
		return stopped()
	end
	local items = v.items
	if type(items) ~= "table" then
		return stopped()
	end
	local n = #items
	if n > (maxItems or Validate.INVENTORY_MAX) then
		return stopped()
	end
	for i = 1, n do
		local item = items[i]
		if
			type(item) ~= "table"
			or not isInteger(item.id, 0, 65535)
			or not isInteger(item.count, 0, 65535)
			or not isString(item.name, 16)
			or not isInteger(item.rarity, 0, 255)
			or type(item.equipped) ~= "boolean"
		then
			return stopped()
		end
	end
	return true
end

--- Limit S9 uploads to UPLOAD_MAX records.
function Validate.Upload(v: any): boolean
	return Validate.Inventory(v, Validate.UPLOAD_MAX)
end

--- Match the S10 schema. Accept any Instance class as the target and check both vectors
--- and the u8 weapon.
function Validate.Hit(target: any, pos: any, normal: any, weapon: any): boolean
	if typeof(target) == "Instance" and isVector(pos) and isVector(normal) and isInteger(weapon, 0, 255) then
		return true
	end
	return stopped()
end

function Validate.Many(a: any, b: any): boolean
	if isInteger(a, 0, 65535) and type(b) == "number" and b == b then
		return true
	end
	return stopped()
end

--- Red expects its validator to return the arguments or raise an error.
function Validate.AssertSmall(code: any, value: any): (number, number)
	assert(Validate.Small(code, value), "invalid Small")
	return code, value
end

function Validate.AssertMixed(m: any): any
	assert(Validate.Mixed(m), "invalid Mixed")
	return m
end

function Validate.AssertEcho(n: any): number
	assert(Validate.Echo(n), "invalid Echo")
	return n
end

function Validate.AssertUpload(v: any): any
	assert(Validate.Upload(v), "invalid Upload")
	return v
end

function Validate.AssertHit(target: any, pos: any, normal: any, weapon: any): (Instance, Vector3, Vector3, number)
	assert(Validate.Hit(target, pos, normal, weapon), "invalid Hit")
	return target, pos, normal, weapon
end

function Validate.AssertMany(a: any, b: any): (number, number)
	assert(Validate.Many(a, b), "invalid Many")
	return a, b
end

return Validate
