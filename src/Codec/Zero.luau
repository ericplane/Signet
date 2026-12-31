--!optimize 2
--!strict
-- The schema supplies a zero when a value has no explicit default.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Signal = require(script.Parent.Parent.Core.Signal)
local Ops = require(script.Parent.Ops)

type SchemaNode = Shapes.SchemaNode

local Zero = {}

local NUMBERS: { [string]: boolean } = {
	U8 = true,
	U16 = true,
	U24 = true,
	U32 = true,
	I8 = true,
	I16 = true,
	I24 = true,
	I32 = true,
	VarUInt = true,
	VarInt = true,
	F16 = true,
	F24 = true,
	F32 = true,
	F64 = true,
	RawF32 = true,
	RawF64 = true,
	Angle = true,
	Timestamp = true,
}

-- Allow for rounding when checking whether zero lies on the grid. For example, 0.7 /
-- 0.1 is just below 7.
local function gridHasZero(n: any): boolean
	local at = -n.Min / n.Step
	return math.abs(at - math.round(at)) < 1e-9
end

-- Returns (true, value) or (false, nodeWithoutZero).
local function zero(node: SchemaNode): (boolean, any)
	local kind = node.Kind
	local n = node :: any
	if NUMBERS[kind] then
		return true, 0
	elseif kind == "Int" or kind == "Float" then
		if n.Min <= 0 and n.Max >= 0 and (kind == "Int" or n.Step == nil or gridHasZero(n)) then
			return true, 0
		end
		return true, n.Min
	elseif kind == "Clamp" then
		return zero(n.Inner)
	elseif kind == "Bool" then
		return true, false
	elseif kind == "None" or kind == "Optional" or kind == "Unknown" then
		return true, nil
	elseif n.MinLength then
		return false, node -- empty value below the declared minimum
	elseif kind == "String" then
		return true, ""
	elseif kind == "Buffer" then
		return true, buffer.create(0)
	elseif kind == "Literal" or kind == "Enum" then
		return true, n.Values[1]
	elseif kind == "EnumItem" then
		local ok, items = pcall(function()
			return (Enum :: any)[n.EnumName]:GetEnumItems()
		end)
		if ok and items[1] ~= nil then
			-- Choose the lowest enum value for a stable zero across engine versions.
			local best = items[1]
			for _, item in items do
				if item.Value < best.Value then
					best = item
				end
			end
			return true, best
		end
		return false, node
	elseif kind == "Vector3" or kind == "Vector2" or kind == "CFrame" then
		-- Coordinates use f32. A float bound may round outwards because the reader
		-- restores the bound. An integer bound must stay exact.
		local comp = if kind == "CFrame" then n.Position else n.Component
		local at = 0
		if comp then
			local _, start = zero(comp)
			at = start
			if comp.Kind == "Int" then
				at = Ops.F32Up(at)
				if at > comp.Max then
					return false, node
				end
			end
		end
		if kind == "Vector3" then
			return true, Vector3.new(at, at, at)
		elseif kind == "Vector2" then
			return true, Vector2.new(at, at)
		end
		return true, if at == 0 then CFrame.identity else CFrame.new(at, at, at)
	elseif kind == "Color3" or kind == "Color3Hdr" then
		return true, Color3.new(0, 0, 0)
	elseif kind == "UDim" then
		return true, UDim.new(0, 0)
	elseif kind == "UDim2" then
		return true, UDim2.new(0, 0, 0, 0)
	elseif kind == "BrickColor" then
		return true, BrickColor.White()
	elseif kind == "NumberRange" then
		return true, NumberRange.new(0)
	elseif kind == "NumberSequence" then
		return true, NumberSequence.new(0)
	elseif kind == "ColorSequence" then
		return true, ColorSequence.new(Color3.new(0, 0, 0))
	elseif kind == "DateTime" then
		return true, DateTime.fromUnixTimestamp(0)
	elseif kind == "Array" or kind == "Map" or kind == "Set" then
		return true, {}
	elseif kind == "Struct" then
		local out = {}
		for _, key in n.FieldOrder do
			local ok, value = zero(n.Fields[key])
			if not ok then
				return false, value
			end
			out[key] = value
		end
		return true, out
	elseif kind == "Variant" then
		local name = n.CaseOrder[1]
		local ok, value = zero(n.Cases[name])
		if not ok then
			return false, value
		end
		return true, { Type = name, Value = value }
	elseif kind == "Result" then
		local ok, value = zero(n.Ok)
		if not ok then
			return false, value
		end
		return true, { Ok = true, Value = value }
	elseif kind == "Either" then
		return zero(n.A)
	elseif kind == "Wrap" then
		local ok, value = zero(n.Inner)
		if not ok then
			return false, value
		end
		local converted, result = Signal.Sealed1(n.FromWire, value)
		if not converted then
			return false, node
		end
		return true, result
	end

	return false, node
end

local function encode(codec: any, s: any, value: any): any
	local b, c, st = codec.Encode(s, s.Buf, 0, value)
	return if st == nil then buffer.readstring(b, 0, c) else false
end

--- A missing zero or a converter that throws or yields has no zero encoding. The same
--- rule applies on both peers.
function Zero.Encoded(codec: Shapes.CompiledCodec, s: Shapes.Stream, value: any): string | false
	local ok, bytes = Signal.Sealed3(encode, codec, s, value)
	return if ok then bytes else false
end

function Zero.Of(node: SchemaNode): (boolean, any)
	local ok, value = zero(node)
	if not ok then
		return false, nil
	end
	return true, value
end

function Zero.Missing(node: SchemaNode): SchemaNode?
	local ok, value = zero(node)
	if ok then
		return nil
	end
	return value
end

return Zero
