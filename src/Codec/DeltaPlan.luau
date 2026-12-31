--!optimize 2
--!strict
-- Builds field plans for delta values at definition time without loading the native
-- encoder.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)
local Size = require(script.Parent.Parent.Schema.Size)
local Node = require(script.Parent.Parent.Schema.Node)

local BOOL, INDEX, XOR, WHOLE = 1, 2, 3, 4

local DeltaPlan = { Bool = BOOL, Index = INDEX, Xor = XOR, Whole = WHOLE }

-- Instance references have no bytes to compare. Generic data draws on a separate frame
-- budget, and each ticket belongs to a single send.
local REFUSED: { [string]: string } = {
	AnyInstance = "t.AnyInstance",
	Player = "t.Player",
	Instance = "t.Instance",
	Ref = "t.Ref",
	Handle = "t.Handle",
	Unknown = "t.Unknown",
	Ticket = "t.Ticket",
}

-- A table must recognise the same key after decoding. Numbers, strings, Bools and
-- EnumItems compare by value.
local KEY_KINDS: { [string]: boolean } = {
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
	Int = true,
	Float = true,
	Angle = true,
	Bool = true,
	String = true,
	Literal = true,
	Enum = true,
	EnumItem = true,
}

local INDEX_WIDTH: { [string]: number } =
	{ U8 = 1, U16 = 2, U24 = 3, U32 = 4, I8 = 1, I16 = 2, I24 = 3, I32 = 4, Angle = 2 }
local XOR_WIDTH: { [string]: number } = { F16 = 2, F24 = 3, F32 = 4, F64 = 8, RawF32 = 4, RawF64 = 8 }

-- Returns the class and width of one numeric component, or nil for a field sent whole.
local function numeric(node: any): (number?, number)
	local kind = node.Kind
	if kind == "Clamp" then
		return numeric(node.Inner)
	end
	local w = INDEX_WIDTH[kind]
	if w ~= nil then
		return INDEX, w
	end
	w = XOR_WIDTH[kind]
	if w ~= nil then
		return XOR, w
	elseif kind == "Int" then
		local width = Size.ScalarSize(node) :: number
		if width <= 4 then
			return INDEX, width
		end
	elseif kind == "Float" then
		if node.Step == nil then
			return XOR, 4
		end
		return INDEX, Ops.Width(Ops.FloatSteps(node.Min, node.Max, node.Step))
	end
	return nil, 0
end

local function lengthBits(w: number): number
	local bits = 1
	while Ops.Pow2[bits] <= w do
		bits += 1
	end
	return bits
end

local function newField(key: string?, node: any): any
	local class, width, comps = WHOLE, 0, 0
	local kind = node.Kind
	if kind == "Bool" then
		class, width, comps = BOOL, 1, 1
	elseif kind == "Color3" then
		class, width, comps = INDEX, 1, 3
	elseif kind == "Vector3" or kind == "Vector2" then
		local dims = if kind == "Vector3" then 3 else 2
		local comp = node.Component
		if comp == nil then
			class, width, comps = XOR, 4, dims
		else
			local c, w = numeric(comp)
			if c ~= nil then
				class, width, comps = c, w, dims
			end
		end
	else
		local c, w = numeric(node)
		if c ~= nil then
			class, width, comps = c, w, 1
		end
	end
	return {
		Key = key,
		Node = node,
		Class = class,
		Width = width,
		Comps = comps,
		Size = width * comps,
		LBits = if class == XOR then lengthBits(width) else 0,
		Mod = Ops.Pow2[8 * width] or 0,
		-- A zigzag index difference fits below 2^(8 * width). Each LEB128 group carries
		-- seven bits.
		Groups = (8 * width + 6) // 7,
		Off = 0,
		Slot = 0,
		Charge = 0, -- generic budget for direct custom data beyond its encoded bytes
		Exact = class == XOR or class == WHOLE, -- signed zeros may have different bytes
		Codec = nil :: any, -- server-to-client field codec from compileFields
		Plan = nil :: any, -- numeric plan for reads and writes directly in the image
		Zero = nil :: any, -- decoded zero on the client or NO_ZERO
	}
end

--- Builds the plan for a value with Delta enabled. Net.Define raises an error if the
--- schema cannot use deltas.
function DeltaPlan.Plan(node: Shapes.SchemaNode, path: string): any
	local root = node :: any
	local kind = root.Kind
	if kind ~= "Struct" and kind ~= "Array" and kind ~= "Map" then
		error(
			`Signet: {path}: Delta = true needs a struct, an array or a map value (got {Node.Describe(node)}); use a plain Net.Value`,
			0
		)
	end
	Node.Walk(node, function(n: Shapes.SchemaNode, at: string)
		local refused = REFUSED[n.Kind]
		if refused ~= nil then
			local lead = string.sub(at, 1, 1)
			local where = if at == "" or lead == "[" or lead == "." then `{path}{at}` else `{path}.{at}`
			error(
				`Signet: {where}: Delta = true values cannot carry {refused} (no bytes to diff); use a plain Net.Value`,
				0
			)
		end
	end)
	local keyed = kind == "Map"
	if keyed then
		local key = root.Key
		if not KEY_KINDS[if key.Kind == "Clamp" then key.Inner.Kind else key.Kind] then
			error(
				`Signet: {path}[key]: Delta = true map keys must be numbers, strings, enums or Bools (got {Node.Describe(
					key
				)})`,
				0
			)
		end
	end
	local array = kind == "Array" or keyed
	local element = if kind == "Array" then root.Item elseif keyed then root.Value else root
	local fields = {}
	if element.Kind == "Struct" then
		for _, key in element.FieldOrder do
			table.insert(fields, newField(key, element.Fields[key]))
		end
	else
		table.insert(fields, newField(nil, element))
	end
	local numW, nw, generic, nested = 0, 0, false, false
	local wholeFields = {}
	for _, f in fields do
		if f.Class == WHOLE then
			Node.Walk(f.Node, function(child)
				if child.Kind == "Timestamp" then
					f.ArrivalRelative = true -- zero bytes depend on arrival time
				elseif child.Kind == "Custom" then
					generic = true
					f.Direct = child == f.Node
					nested = nested or not f.Direct
					-- Tables inside a nested custom value are not counted. A change to
					-- one costs the charge of the whole image.
					f.Charge = if f.Direct then Ops.GenericTable else math.huge
				end
			end)
			nw += 1
			f.Slot = nw
			table.insert(wholeFields, f)
		else
			f.Off = numW
			numW += f.Size
		end
	end
	return {
		Path = path,
		Array = array, -- arrays and maps both store lists of elements
		Keyed = keyed, -- maps sort entries by encoded key bytes
		KeyNode = if keyed then root.Key else nil,
		KeyCodec = nil :: any, -- server-to-client key codec from compileFields
		Struct = element.Kind == "Struct",
		Max = if array then root.MaxLength else 1,
		Min = if array then root.MinLength or 0 else 0,
		Fields = fields,
		WholeFields = wholeFields,
		F = #fields,
		NumW = numW,
		NW = nw,
		Generic = generic, -- generic budget tracked in Image.Gen
		-- After a nested custom field changes, the charge is only an upper bound.
		Nested = nested,
		-- Numeric fields start from zero bytes when those bytes decode.
		ZeroNum = buffer.create(numW),
		ZeroWhole = nil :: { any }?, -- each whole field's encoded zero on the server or false
		Ready = false,
	}
end

-- Each field table spans several cache lines. Keep the entries needed for each patch
-- row together in lists.
local ROW_BOOL, ROW_U8, ROW_U16, ROW_INDEX, ROW_XOR, ROW_WHOLE = 1, 2, 3, 4, 5, 6
local ROW_BITS = 40 -- bits per row that fit exactly alongside pending bits

--- Codec/Delta builds these lists once every field has its codec.
function DeltaPlan.Rows(plan: any)
	local F = plan.F
	local names, exacts, offs, slots = table.create(F), table.create(F), table.create(F), table.create(F)
	local puts, kinds, bits, pay = table.create(F), table.create(F), F, 0
	local quick = plan.Array and not plan.Generic
	for i, f in plan.Fields do
		names[i], exacts[i], offs[i], slots[i] = f.Key or false, f.Exact, f.Off, f.Slot
		local class = f.Class
		local op = if f.Plan ~= nil then f.Plan.Op else nil
		puts[i] = if class == BOOL
			then ROW_BOOL
			elseif class == WHOLE then ROW_WHOLE
			elseif op == Ops.U8 then ROW_U8
			elseif op == Ops.U16 then ROW_U16
			else ROW_INDEX
		if class == INDEX then
			kinds[i] = if f.Size == 1 then ROW_U8 elseif f.Size == 2 and f.Comps == 1 then ROW_U16 else ROW_INDEX
			pay += f.Comps * f.Groups
		elseif class == XOR then
			kinds[i] = ROW_XOR
			bits += f.Comps * f.LBits
			pay += f.Size
			quick = quick and f.Width == 4
		else
			kinds[i] = puts[i]
		end
	end
	plan.Names, plan.Exacts, plan.Offs, plan.Slots, plan.Puts, plan.Kinds = names, exacts, offs, slots, puts, kinds
	plan.RowPay = pay -- maximum numeric payload bytes per row
	plan.Quick = quick and bits <= ROW_BITS -- eligible for DeltaRecord.Patch
end

return DeltaPlan
