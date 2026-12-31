--!strict
-- The codecs of `t` that convert a value and send it through other codecs: UUIDs,
-- rotations and the datatypes without a codec of their own.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Node = require(script.Parent.Node)

type SchemaNode = Shapes.SchemaNode

local Wraps = {}

local U32, F32, I16 = Node.Leaf("U32"), Node.Leaf("F32"), Node.Leaf("I16")
local VECTOR3, VECTOR2 = Node.Leaf("Vector3"), Node.Leaf("Vector2")

local function struct(fields: { [string]: SchemaNode }): SchemaNode
	return Node.Normalize(fields, "")
end

-- `class` is the typeof of the values and `takes` describes them in errors.
local function make(
	name: string,
	class: string,
	takes: string,
	inner: SchemaNode,
	toWire: (value: any) -> any,
	fromWire: (wire: any) -> any
): SchemaNode
	return Node.Make({
		Kind = "Wrap",
		Name = name,
		Class = class,
		Takes = takes,
		Inner = inner,
		ToWire = toWire,
		FromWire = fromWire,
	})
end

local function expected(takes: string, value: any): never
	error(`expected {takes}, got {typeof(value)}`, 0)
end

local UUID = "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$"
local A_UUID = 'UUID like "0F8FAD5B-D9CB-469F-A165-70867728950E"'

Wraps.Uuid = make("Uuid", "string", A_UUID, struct({ a = U32, b = U32, c = U32, d = U32 }), function(value: any): any
	local text = value
	if type(text) == "string" and #text == 38 and string.sub(text, 1, 1) == "{" and string.sub(text, 38, 38) == "}" then
		text = string.sub(text, 2, 37)
	end
	if type(text) ~= "string" or string.match(text, UUID) == nil then
		return expected(A_UUID, value)
	end
	local hex = string.gsub(text, "-", "")
	return {
		a = tonumber(string.sub(hex, 1, 8), 16),
		b = tonumber(string.sub(hex, 9, 16), 16),
		c = tonumber(string.sub(hex, 17, 24), 16),
		d = tonumber(string.sub(hex, 25, 32), 16),
	}
end, function(w: any): string
	return string.format("%08X-%04X-%04X-%04X-%04X%08X", w.a, w.b // 65536, w.b % 65536, w.c // 65536, w.c % 65536, w.d)
end)

local SQRT2 = math.sqrt(2)
local A_ROTATION = "CFrame with a finite rotation"

-- Returns the rotation matrix's unit quaternion in x, y, z, w order.
local function quaternion(cf: CFrame): (number, number, number, number)
	local _, _, _, r00, r01, r02, r10, r11, r12, r20, r21, r22 = cf:GetComponents()
	local trace = r00 + r11 + r22
	if trace > 0 then
		local s = math.sqrt(1 + trace) * 2
		return (r21 - r12) / s, (r02 - r20) / s, (r10 - r01) / s, 0.25 * s
	elseif r00 > r11 and r00 > r22 then
		local s = math.sqrt(1 + r00 - r11 - r22) * 2
		return 0.25 * s, (r01 + r10) / s, (r02 + r20) / s, (r21 - r12) / s
	elseif r11 > r22 then
		local s = math.sqrt(1 + r11 - r00 - r22) * 2
		return (r01 + r10) / s, 0.25 * s, (r12 + r21) / s, (r02 - r20) / s
	end
	local s = math.sqrt(1 + r22 - r00 - r11) * 2
	return (r02 + r20) / s, (r12 + r21) / s, 0.25 * s, (r10 - r01) / s
end

-- Two bits name the component that is largest by magnitude. Each of the other three
-- lies in [-1/sqrt(2), 1/sqrt(2)] and takes `bits` bits.
local function pack(cf: any, bits: number): number
	if typeof(cf) ~= "CFrame" then
		return expected(A_ROTATION, cf)
	end
	local x, y, z, w = quaternion(cf)
	local length = math.sqrt(x * x + y * y + z * z + w * w)
	if not (length > 0 and length < math.huge) then
		return expected(A_ROTATION, cf)
	end
	-- On a tie the first component stays `top`. The others keep their order as a, b and
	-- c.
	local largest, top, a, b, c = 1, x, y, z, w
	if math.abs(y) > math.abs(top) then
		largest, top, a, b, c = 2, y, x, z, w
	end
	if math.abs(z) > math.abs(top) then
		largest, top, a, b, c = 3, z, x, y, w
	end
	if math.abs(w) > math.abs(top) then
		largest, top, a, b, c = 4, w, x, y, z
	end
	-- Both q and -q stand for the same rotation, so the omitted component can always be
	-- positive.
	local scale = if top < 0 then -1 / length else 1 / length
	local levels = 2 ^ bits - 1
	local packed = largest - 1
	packed = packed * 2 ^ bits + math.clamp(math.round((a * scale * SQRT2 + 1) / 2 * levels), 0, levels)
	packed = packed * 2 ^ bits + math.clamp(math.round((b * scale * SQRT2 + 1) / 2 * levels), 0, levels)
	return packed * 2 ^ bits + math.clamp(math.round((c * scale * SQRT2 + 1) / 2 * levels), 0, levels)
end

local function unpack(packed: number, bits: number): CFrame
	local base = 2 ^ bits
	local levels = base - 1
	local c = ((packed % base) / levels * 2 - 1) / SQRT2
	packed //= base
	local b = ((packed % base) / levels * 2 - 1) / SQRT2
	packed //= base
	local a = ((packed % base) / levels * 2 - 1) / SQRT2
	packed //= base
	local largest = packed + 1
	if largest > 4 then
		error("not a rotation (component index out of range)", 0)
	end
	local sum = a * a + b * b + c * c
	-- `pack` keeps this sum below 0.8.
	if sum > 1 then
		error("not a rotation (outside the unit sphere)", 0)
	end
	local top = math.sqrt(math.max(0, 1 - sum))
	local length = math.sqrt(sum + top * top)
	if largest == 1 then
		return CFrame.new(0, 0, 0, top / length, a / length, b / length, c / length)
	elseif largest == 2 then
		return CFrame.new(0, 0, 0, a / length, top / length, b / length, c / length)
	elseif largest == 3 then
		return CFrame.new(0, 0, 0, a / length, b / length, top / length, c / length)
	end
	return CFrame.new(0, 0, 0, a / length, b / length, c / length, top / length)
end

local rotations: { [number]: SchemaNode } = {}

--- Returns the codec with this many bits per component, or nil when it is not 7, 10 or
--- 15. Two index bits and three such components fill three, four or six bytes.
function Wraps.Rotation(bits: number): SchemaNode?
	local codec = rotations[bits]
	if codec ~= nil then
		return codec
	elseif bits == 15 then
		codec = make(
			"Rotation(15)",
			"CFrame",
			A_ROTATION,
			struct({ hi = Node.Leaf("U16"), lo = U32 }),
			function(cf: any)
				local packed = pack(cf, 15)
				return { hi = packed // 4294967296, lo = packed % 4294967296 }
			end,
			function(w: any)
				return unpack(w.hi * 4294967296 + w.lo, 15)
			end
		)
	elseif bits == 7 or bits == 10 then
		local inner = if bits == 7 then Node.Leaf("U24") else U32
		codec = make(`Rotation({bits})`, "CFrame", A_ROTATION, inner, function(cf: any)
			return pack(cf, bits)
		end, function(packed: any)
			return unpack(packed, bits)
		end)
	else
		return nil
	end
	rotations[bits] = codec
	return codec
end

-- Sends a datatype as a struct of other codecs.
local function datatype(
	class: string,
	fields: { [string]: SchemaNode },
	toWire: (value: any) -> any,
	fromWire: (wire: any) -> any
): SchemaNode
	return make(class, class, class, struct(fields), function(value: any): any
		if typeof(value) ~= class then
			return expected(class, value)
		end
		return toWire(value)
	end, fromWire)
end

Wraps.Ray = datatype("Ray", { origin = VECTOR3, direction = VECTOR3 }, function(ray: Ray): any
	return { origin = ray.Origin, direction = ray.Direction }
end, function(w: any): Ray
	return Ray.new(w.origin, w.direction)
end)

Wraps.Rect = datatype("Rect", { min = VECTOR2, max = VECTOR2 }, function(rect: Rect): any
	return { min = rect.Min, max = rect.Max }
end, function(w: any): Rect
	return Rect.new(w.min, w.max)
end)

Wraps.Vector3int16 = datatype("Vector3int16", { x = I16, y = I16, z = I16 }, function(v: Vector3int16): any
	return { x = v.X, y = v.Y, z = v.Z }
end, function(w: any): Vector3int16
	return Vector3int16.new(w.x, w.y, w.z)
end)

Wraps.Vector2int16 = datatype("Vector2int16", { x = I16, y = I16 }, function(v: Vector2int16): any
	return { x = v.X, y = v.Y }
end, function(w: any): Vector2int16
	return Vector2int16.new(w.x, w.y)
end)

-- Enum leaves of their own leave the long list in Schema/Enums unloaded.
Wraps.TweenInfo = datatype("TweenInfo", {
	time = F32,
	style = Node.Leaf("EnumItem", { EnumName = "EasingStyle" }),
	direction = Node.Leaf("EnumItem", { EnumName = "EasingDirection" }),
	repeats = Node.Leaf("VarInt"),
	reverses = Node.Leaf("Bool"),
	delay = F32,
}, function(info: TweenInfo): any
	return {
		time = info.Time,
		style = info.EasingStyle,
		direction = info.EasingDirection,
		repeats = info.RepeatCount,
		reverses = info.Reverses,
		delay = info.DelayTime,
	}
end, function(w: any): TweenInfo
	return TweenInfo.new(w.time, w.style, w.direction, w.repeats, w.reverses, w.delay)
end)

return table.freeze(Wraps)
