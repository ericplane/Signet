--!optimize 1
--!strict
-- Failed-encode diagnostics inspect plain data without replaying user code.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)
local Signal = require(script.Parent.Parent.Core.Signal)
local RefsModule: typeof(require(script.Parent.Refs)) = nil :: any
local GenericModule: typeof(require(script.Parent.Generic)) = nil :: any
local Utf8Module: typeof(require(script.Parent.Utf8)) = nil :: any
local QuantModule: typeof(require(script.Parent.Quant)) = nil :: any

local function refs(): typeof(require(script.Parent.Refs))
	if RefsModule == nil then
		RefsModule = require(script.Parent.Refs) :: any
	end
	return RefsModule
end

local function generic(): typeof(require(script.Parent.Generic))
	if GenericModule == nil then
		GenericModule = require(script.Parent.Generic) :: any
	end
	return GenericModule
end

local function quant(): typeof(require(script.Parent.Quant))
	if QuantModule == nil then
		QuantModule = require(script.Parent.Quant) :: any
	end
	return QuantModule
end

type SchemaNode = Shapes.SchemaNode

local Validate = {}

--- Preload before an Actor enters a context where require can fail.
function Validate.Link()
	refs()
	generic()
	quant()
	Utf8Module = Utf8Module or require(script.Parent.Utf8) :: any
end

function Validate.Utf8Policy(s: string, allowControl: boolean, noRichText: boolean): boolean
	if Utf8Module == nil then
		Utf8Module = require(script.Parent.Utf8) :: any
	end
	return Utf8Module.Policy(s, allowControl, noRichText)
end

local function fmtNumber(n: number): string
	if n ~= n then
		return "nan"
	elseif n == math.huge then
		return "inf"
	elseif n == -math.huge then
		return "-inf"
	elseif n == math.floor(n) and math.abs(n) < 1e15 then
		return string.format("%d", n)
	end
	return string.format("%.14g", n)
end

local function lengthText(n: any): string
	local min = n.MinLength
	if min then
		return `, {fmtNumber(n.MaxLength)}, \{ Min = {fmtNumber(min)} \}`
	end
	return if n.LengthDefaulted then "" else `, {fmtNumber(n.MaxLength)}`
end

local function units(count: number, one: string, many: string): string
	return `{fmtNumber(count)} {if count == 1 then one else many}`
end

local function fmtStep(step: number): string
	local k = 1 / step
	local rk = math.floor(k + 0.5)
	if rk > 1 and rk <= 1e6 and math.abs(k - rk) <= 1e-9 * rk then
		return `1/{rk}`
	end
	return fmtNumber(step)
end

local function quote(s: string): string
	if #s > 40 then
		s = string.sub(s, 1, 37) .. "..."
	end
	return string.format("%q", s)
end

local function fmtValue(v: any): string
	local kind = typeof(v)
	if v == nil then
		return "nil"
	elseif kind == "number" then
		return fmtNumber(v)
	elseif kind == "string" then
		return quote(v)
	elseif kind == "boolean" then
		return tostring(v)
	elseif kind == "vector" or kind == "Vector3" then
		return `({fmtNumber(v.X)}, {fmtNumber(v.Y)}, {fmtNumber(v.Z)})`
	elseif kind == "Vector2" then
		return `({fmtNumber(v.X)}, {fmtNumber(v.Y)})`
	elseif kind == "Instance" then
		return `{v.ClassName} {quote(v.Name)}`
	elseif type(v) == "table" then
		if refs().FakePlayers[v] then
			local name = rawget(v, "Name")
			return if type(name) == "string" then `Player {quote(name)}` else "Player"
		end
		local n = 0
		for _ in next, v do
			n += 1
		end
		return if n == 0 then "an empty table" else `a table with {units(n, "entry", "entries")}`
	elseif kind == "buffer" then
		return `a buffer of {units(buffer.len(v), "byte", "bytes")}`
	end
	return kind
end
Validate.FormatValue = fmtValue

local function fmtConst(v: any): string
	if type(v) == "string" then
		return quote(v)
	end
	return fmtValue(v)
end

local function memberList(values: { any }): string
	local parts = {}
	for i, v in values do
		if i > 8 then
			table.insert(parts, `... ({#values} members)`)
			break
		end
		table.insert(parts, fmtConst(v))
	end
	return table.concat(parts, " | ")
end

local IDENT = "^[%a_][%w_]*$"
local ROTATION_EXPECTED =
	"CFrame whose matrix is a rotation (each row's squared length within 0.1 of 1, each pair's dot product within 0.1 of 0, no reflection)"

local function fieldPath(path: string, key: any): string
	if type(key) == "string" and string.match(key, IDENT) then
		return `{path}.{key}`
	end
	return `{path}[{fmtConst(key)}]`
end

local INT_RANGE: { [string]: { number } } = {
	U8 = { 0, 255 },
	U16 = { 0, 65535 },
	U24 = { 0, 16777215 },
	U32 = { 0, 4294967295 },
	I8 = { -128, 127 },
	I16 = { -32768, 32767 },
	I24 = { -8388608, 8388607 },
	I32 = { -2147483648, 2147483647 },
}

-- Schema descriptions ---------------------------------------------------------
local function describeNode(node: SchemaNode): string
	local kind = node.Kind
	local n = node :: any
	if INT_RANGE[kind] or kind == "VarUInt" or kind == "VarInt" or kind == "F16" or kind == "F24" then
		return `t.{kind}`
	elseif kind == "F32" or kind == "F64" or kind == "Angle" or kind == "Timestamp" or kind == "Bool" then
		return `t.{kind}`
	elseif kind == "None" or kind == "Color3" or kind == "Color3Hdr" or kind == "UDim" or kind == "UDim2" then
		return `t.{kind}`
	elseif kind == "BrickColor" or kind == "NumberRange" or kind == "DateTime" then
		return `t.{kind}`
	elseif kind == "RawF32" then
		return "t.Raw.F32"
	elseif kind == "RawF64" then
		return "t.Raw.F64"
	elseif kind == "Int" then
		return `t.Int({fmtNumber(n.Min)}, {fmtNumber(n.Max)})`
	elseif kind == "Float" then
		local parts = `{fmtNumber(n.Min)}, {fmtNumber(n.Max)}`
		if n.Step then
			parts ..= `, {fmtStep(n.Step)}`
		end
		if n.Clamp then
			parts ..= ", { Clamp = true }"
		end
		return `t.Float({parts})`
	elseif kind == "Clamp" then
		return `t.Clamp({describeNode(n.Inner)})`
	elseif kind == "String" or kind == "Buffer" or kind == "Unknown" then
		return `t.{kind}({string.sub(lengthText(n), 3)})` -- omit the leading comma and space
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		return `t.{kind}({fmtNumber(n.MaxLength)})`
	elseif kind == "Literal" or kind == "Enum" then
		local parts = {}
		for i, v in n.Values do
			if i > 4 then
				table.insert(parts, "...")
				break
			end
			table.insert(parts, fmtConst(v))
		end
		return `t.{kind}({table.concat(parts, ", ")})`
	elseif kind == "EnumItem" then
		return `t.EnumItem.{n.EnumName}`
	elseif kind == "Vector3" or kind == "Vector2" then
		return if n.Component then `t.{kind}({describeNode(n.Component)})` else `t.{kind}()`
	elseif kind == "CFrame" then
		if n.Rotation == "Auto" and n.Position == nil then
			return "t.CFrame()"
		end
		local parts = { `Rotation = "{n.Rotation}"` }
		if n.Rotation == "Quat" then
			table.insert(parts, `Bits = {n.Bits}`)
		end
		if n.Position then
			table.insert(parts, `Position = {describeNode(n.Position)}`)
		end
		return `t.CFrame(\{ {table.concat(parts, ", ")} \})`
	elseif kind == "Instance" then
		return `t.Instance.{n.ClassName}`
	elseif kind == "Player" then
		return "t.Player"
	elseif kind == "AnyInstance" then
		return "t.AnyInstance"
	elseif kind == "Ref" then
		return `t.Ref({if n.ClassName == "Instance" then "t.AnyInstance" else `t.Instance.{n.ClassName}`})`
	elseif kind == "Handle" then
		return `t.Handle({if n.ClassName == "Instance" then "t.AnyInstance" else `t.Instance.{n.ClassName}`})`
	elseif kind == "Optional" then
		return `t.Optional({describeNode(n.Inner)})`
	elseif kind == "Array" then
		return `t.Array({describeNode(n.Item)}{lengthText(n)})`
	elseif kind == "Map" then
		return `t.Map({describeNode(n.Key)}, {describeNode(n.Value)}{lengthText(n)})`
	elseif kind == "Set" then
		return `t.Set({describeNode(n.Key)}{lengthText(n)})`
	elseif kind == "Struct" then
		return "struct"
	elseif kind == "Variant" then
		return `t.Variant({table.concat(n.CaseOrder, ", ")})`
	elseif kind == "Either" then
		return `t.Either({describeNode(n.A)}, {describeNode(n.B)})`
	elseif kind == "Result" then
		return `t.Result({describeNode(n.Ok)}, {describeNode(n.Err)})`
	elseif kind == "Custom" then
		return `t.Custom({quote(n.Custom.Id)})`
	elseif kind == "Wrap" then
		return if n.Name then `t.{n.Name}` else `t.{if n.Refine then "Refine" else "Wrap"}({describeNode(n.Inner)})`
	elseif kind == "Ticket" then
		return `t.Ticket({quote(n.Scope)})`
	end
	return `t.{kind}`
end
Validate.Describe = describeNode

local function shortName(node: SchemaNode): string
	local kind = node.Kind
	local n = node :: any
	if kind == "Int" or kind == "Float" or kind == "String" or kind == "Buffer" or kind == "Enum" then
		return `t.{kind}`
	elseif kind == "Literal" or kind == "Array" or kind == "Map" or kind == "Set" or kind == "Variant" then
		return `t.{kind}`
	elseif kind == "Either" or kind == "Result" or kind == "Unknown" or kind == "NumberSequence" then
		return `t.{kind}`
	elseif kind == "ColorSequence" or kind == "Optional" or (kind == "Wrap" and not n.Name) then
		return if n.Refine then "t.Refine" else `t.{kind}`
	elseif kind == "CFrame" then
		return "t.CFrame"
	end
	return describeNode(n)
end

-- Either branches need disjoint typeof classes. A nil class permits any type.

local NUMBER_KINDS: { [string]: boolean } = {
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
	Clamp = true,
	Angle = true,
	Timestamp = true,
}
local SINGLE_CLASS: { [string]: string } = {
	Bool = "boolean",
	String = "string",
	Ticket = "string",
	Buffer = "buffer",
	EnumItem = "EnumItem",
	Vector2 = "Vector2",
	CFrame = "CFrame",
	Color3 = "Color3",
	Color3Hdr = "Color3",
	UDim = "UDim",
	UDim2 = "UDim2",
	BrickColor = "BrickColor",
	NumberRange = "NumberRange",
	NumberSequence = "NumberSequence",
	ColorSequence = "ColorSequence",
	DateTime = "DateTime",
	Instance = "Instance",
	Player = "Instance",
	AnyInstance = "Instance",
	Ref = "Instance",
	Array = "table",
	Map = "table",
	Set = "table",
	Struct = "table",
	Variant = "table",
	Result = "table",
}
local classCache: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

function Validate.TypeClasses(node: SchemaNode): { [string]: boolean }?
	local cached = classCache[node]
	if cached ~= nil then
		return if cached == false then nil else cached
	end
	local kind = node.Kind
	local n = node :: any
	local out: { [string]: boolean }? = {}
	if NUMBER_KINDS[kind] then
		out = { number = true }
	elseif SINGLE_CLASS[kind] then
		out = { [SINGLE_CLASS[kind]] = true }
	elseif kind == "Vector3" then
		out = { vector = true, Vector3 = true }
	elseif kind == "None" then
		out = { ["nil"] = true }
	elseif kind == "Handle" then
		out = { Instance = true, InstanceHandle = true }
	elseif kind == "Literal" or kind == "Enum" then
		local set = {}
		for _, v in n.Values do
			set[typeof(v)] = true
		end
		out = set
	elseif kind == "Optional" or kind == "Either" then
		local parts = if kind == "Optional" then { n.Inner } else { n.A, n.B }
		local set: { [string]: boolean } = if kind == "Optional" then { ["nil"] = true } else {}
		for _, part in parts do
			local inner = Validate.TypeClasses(part)
			if inner == nil then
				set = nil :: any
				break
			end
			for cls in inner do
				set[cls] = true
			end
		end
		out = set
	elseif kind == "Wrap" and n.Class then
		out = { [n.Class] = true }
	else
		out = nil -- any class for Unknown, Custom or a game's Wrap
	end
	classCache[node] = if out == nil then false else out
	return out
end

-- Field errors ----------------------------------------------------------------
-- Match the writer's checks and report the path, expectation and actual value when
-- available for the first failure.

type Failure = { Path: string, Expected: string, Got: any, HasGot: boolean, Prefix: string? }

local function fail(path: string, expected: string, got: any, prefix: string?): Failure
	return { Path = path, Expected = expected, Got = got, HasGot = true, Prefix = prefix }
end

-- The encoder counts entries on its first pass, so __iter must yield the same number on
-- its second.
local function walkFailure(path: string, unit: string, kind: string): Failure
	return { Path = path, Expected = `the same {unit} on every walk (t.{kind})`, Got = nil, HasGot = false }
end

local function isInt(v: any, lo: number, hi: number): boolean
	return type(v) == "number" and v == v // 1 and v >= lo and v <= hi
end

local function finite(v: any): boolean
	return type(v) == "number" and v - v == 0
end

local function scalarExpectation(node: SchemaNode, v: any): string?
	local kind = node.Kind
	local n = node :: any
	local name = shortName(node)
	local range = INT_RANGE[kind]
	if range then
		if not isInt(v, range[1], range[2]) then
			return `integer {fmtNumber(range[1])}..{fmtNumber(range[2])} ({name})`
		end
	elseif kind == "F32" or kind == "F64" or kind == "Angle" or kind == "Timestamp" then
		if type(v) ~= "number" then
			return `number ({name})`
		elseif v - v ~= 0 then
			return `finite number ({name})`
		elseif kind == "F32" and math.abs(v) > 3.4028234663852886e38 then
			return `finite number within the f32 range ({name})`
		end
	elseif kind == "RawF32" or kind == "RawF64" then
		if type(v) ~= "number" then
			return `number ({name})`
		end
	elseif kind == "F16" or kind == "F24" then
		local max = if kind == "F16" then 65504 else Ops.F24Max
		if not finite(v) or v > max or v < -max then
			return `finite number in {fmtNumber(-max)}..{fmtNumber(max)} ({name})`
		end
	elseif kind == "Int" then
		if not isInt(v, n.Min, n.Max) then
			return `integer {fmtNumber(n.Min)}..{fmtNumber(n.Max)} ({name})`
		end
	elseif kind == "Float" then
		if n.Clamp then
			if not finite(v) then
				return `finite number ({name})`
			end
		elseif not (type(v) == "number" and v >= Ops.F32Down(n.Min) and v <= Ops.F32Up(n.Max)) then
			local step = if n.Step then ` step {fmtStep(n.Step)}` else ""
			return `number in {fmtNumber(n.Min)}..{fmtNumber(n.Max)}{step} ({name})`
		end
	elseif kind == "Clamp" then
		if not finite(v) then
			return `finite number ({describeNode(node)})`
		end
	elseif kind == "VarUInt" then
		if not isInt(v, 0, 2 ^ 53) then
			return `integer 0..2^53 ({name})`
		end
	elseif kind == "VarInt" then
		if not isInt(v, -2 ^ 53, 2 ^ 53) then
			return `integer -2^53..2^53 ({name})`
		end
	end
	return nil
end

local function classOf(node: SchemaNode): string
	local n = node :: any
	return if node.Kind == "Player" then "Player" elseif node.Kind == "AnyInstance" then "Instance" else n.ClassName
end

local function vectorFailure(node: SchemaNode, v: any, path: string, dims: number): Failure?
	local n = node :: any
	local typeName = if dims == 3 then "Vector3" else "Vector2"
	local kind = typeof(v)
	local isVector = if dims == 3 then (kind == "vector" or kind == "Vector3") else kind == "Vector2"
	local comp = n.Component
	if not isVector then
		return fail(path, `{typeName} ({describeNode(node)})`, v)
	end
	local parts = if dims == 3 then { v.X, v.Y, v.Z } else { v.X, v.Y }
	for _, x in parts do
		if comp == nil then
			if x - x ~= 0 then
				return fail(path, `finite {typeName} ({describeNode(node)})`, v)
			end
		elseif comp.Kind ~= "RawF32" and comp.Kind ~= "RawF64" and x - x ~= 0 then
			return fail(path, `finite {typeName} ({describeNode(node)})`, v)
		else
			local expected = scalarExpectation(comp, x)
			if expected then
				local inner = string.gsub(expected, " %(.*%)$", "")
				local wording = if inner == "finite number"
					then `finite {typeName}`
					else `{typeName} with components of {inner}`
				return fail(path, `{wording} ({describeNode(node)})`, v)
			end
		end
	end
	return nil
end

local function cframeFailure(node: SchemaNode, v: any, path: string): Failure?
	local n = node :: any
	local name = describeNode(node)
	if typeof(v) ~= "CFrame" then
		return fail(path, `CFrame ({name})`, v)
	end
	local cf: any = v
	local comps = { cf:GetComponents() }
	for i = 4, 12 do
		if not finite(comps[i]) then
			return fail(path, `CFrame with a finite rotation ({name})`, v)
		end
	end
	if n.Rotation == "Aligned" and quant().AlignedTag(v) == nil then
		return fail(path, `axis-aligned CFrame ({name})`, v)
	elseif n.Rotation == "Exact" and not quant().IsRotation(table.unpack(comps, 4, 12)) then
		return fail(path, `{ROTATION_EXPECTED} ({name})`, v)
	end
	for i = 1, 3 do
		local x = comps[i]
		if n.Position then
			local expected = scalarExpectation(n.Position, x)
			if expected then
				return fail(path, `CFrame whose position components are {expected}`, v)
			end
		elseif not finite(x) then
			return fail(path, `CFrame with a finite position ({name})`, v)
		end
	end
	return nil
end

local function channelOk(x: any): boolean
	return finite(x) and x >= 0 and x <= 1
end

local function datatypeFailure(node: SchemaNode, v: any, path: string): Failure?
	local kind = node.Kind
	local n = node :: any
	local name = describeNode(node)
	local t = typeof(v)
	if kind == "Color3" then
		if t ~= "Color3" or not (channelOk(v.R) and channelOk(v.G) and channelOk(v.B)) then
			return fail(path, `Color3 with channels in 0..1 ({name})`, v)
		end
	elseif kind == "Color3Hdr" then
		if t ~= "Color3" then
			return fail(path, `Color3 ({name})`, v)
		end
		for _, x in { v.R, v.G, v.B } do
			if not finite(x) or math.abs(x) > 65504 then
				return fail(path, `Color3 with channels in -65504..65504 ({name})`, v)
			end
		end
	elseif kind == "UDim" or kind == "UDim2" then
		if t ~= kind then
			return fail(path, `{kind} ({name})`, v)
		end
		for _, u in (if kind == "UDim" then { v } else { v.X, v.Y }) :: { any } do
			if not finite(u.Scale) or not isInt(u.Offset, -2147483648, 2147483647) then
				return fail(path, `{kind} with a finite Scale and an int32 Offset ({name})`, v)
			end
		end
	elseif kind == "BrickColor" then
		if t ~= "BrickColor" then
			return fail(path, `BrickColor ({name})`, v)
		end
	elseif kind == "NumberRange" then
		if t ~= "NumberRange" or not finite(v.Min) or not finite(v.Max) then
			return fail(path, `NumberRange with finite bounds ({name})`, v)
		end
	elseif kind == "DateTime" then
		if t ~= "DateTime" or not isInt(v.UnixTimestampMillis, 0, 281474976710655) then
			return fail(path, `DateTime at or after 1970 ({name})`, v)
		end
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		if t ~= kind then
			return fail(path, `{kind} ({name})`, v)
		end
		local kps = v.Keypoints
		if #kps < 2 or #kps > n.MaxLength then
			return fail(path, `{kind} with 2..{n.MaxLength} keypoints ({name})`, `{#kps} keypoints`)
		end
		for _, kp in kps do
			local okKp = finite(kp.Time)
			if kind == "NumberSequence" then
				okKp = okKp and finite(kp.Value) and finite(kp.Envelope)
			else
				okKp = okKp and channelOk(kp.Value.R) and channelOk(kp.Value.G) and channelOk(kp.Value.B)
			end
			if not okKp then
				return fail(path, `{kind} with finite keypoints ({name})`, v)
			end
		end
	end
	return nil
end

-- Rounding --------------------------------------------------------------------
-- Defaults and diagnostics need the number the writer puts on the wire without running
-- game code again.
local function rounder(n: any): ((number) -> number)?
	if n.Kind == "Clamp" then
		n = n.Inner
	end
	local kind = n.Kind
	local index: (number) -> number
	if kind == "F16" then
		index = quant().F16Bits
	elseif kind == "F24" then
		index = quant().F24Bits
	elseif kind == "F32" or kind == "RawF32" then
		index = Ops.RoundF32
	elseif kind == "Angle" then
		index = quant().AngleIndex
	elseif kind == "Timestamp" then
		index = quant().TimestampEncode
	elseif kind == "Float" then
		local min, max, step = n.Min, n.Max, n.Step
		local steps = if step then Ops.FloatSteps(min, max, step) else 0
		index = function(v)
			v = math.clamp(v, min, max)
			if not step then
				return Ops.RoundF32(v)
			end
			-- Match the writer's short final interval without loading the native writer
			-- for a default.
			local q = math.floor((v - min) / step + 0.5)
			return if q == steps - 1 and v - (min + q * step) > max - v then steps else math.min(q, steps)
		end
	else
		return nil
	end
	return function(v: number): number
		local k = index(v)
		return if (kind == "F16" and k == 0x8000) or (kind == "F24" and k == 0x800000) then 0 else k + 0
	end
end

-- Select the wire rounding function by the key's Luau type.
local function roundedKeys(n: any, out: { [string]: (any) -> any }): { [string]: (any) -> any }
	while n.Kind == "Optional" or (n.Kind == "Wrap" and n.Refine) do
		n = n.Inner
	end
	if n.Kind == "Either" then
		roundedKeys(n.A, out)
		roundedKeys(n.B, out)
	elseif n.Kind == "Vector3" and n.Component then
		local index = rounder(n.Component)
		if index then
			out.vector = function(v)
				return `{index(v.X)},{index(v.Y)},{index(v.Z)}`
			end
		end
	else
		out.number = out.number or rounder(n) :: any
	end
	return out
end

local SIM_PLAYER_IS_NOT: { [string]: boolean } = { Bool = true, String = true, Enum = true, Struct = true }

-- Value checks ----------------------------------------------------------------
-- Diagnostics never replay a game's converters, custom codecs or metamethods. Refine
-- checks and Signet's own converters are pure and run without yielding.
local function check(
	node: SchemaNode,
	v: any,
	path: string,
	c2s: boolean,
	validate: boolean?,
	skipped: { number }?
): Failure?
	local kind = node.Kind
	local n = node :: any
	local valueKind = typeof(v)
	if
		not validate
		and (
			(kind == "Wrap" and n.Refine == nil and n.Name == nil)
			or kind == "Custom"
			-- Like a real player, a simulated player can be ruled out as a number,
			-- Bool, string or struct without reading any fields.
			or (
				(valueKind == "table" or valueKind == "userdata")
				and getmetatable(v) ~= nil
				and not (refs().FakePlayers[v] and (NUMBER_KINDS[kind] or SIM_PLAYER_IS_NOT[kind]))
			)
		)
	then
		if skipped then
			skipped[1] += 1
		end
		return nil
	end
	if kind == "Optional" then
		if v == nil then
			return nil
		end
		return check(n.Inner, v, path, c2s, validate, skipped)
	elseif kind == "Struct" then
		if type(v) ~= "table" or (not validate and refs().FakePlayers[v]) then
			return fail(path, "table (struct)", v)
		end
		for _, key in n.FieldOrder do
			local failure = check(n.Fields[key], v[key], fieldPath(path, key), c2s, validate, skipped)
			if failure then
				return failure
			end
		end
		return nil
	elseif kind == "Bool" then
		if type(v) ~= "boolean" then
			return fail(path, "boolean (t.Bool)", v)
		end
		return nil
	elseif kind == "None" then
		if v ~= nil then
			return fail(path, "nil (t.None)", v)
		end
		return nil
	elseif kind == "String" then
		if type(v) ~= "string" then
			return fail(path, "string (t.String)", v)
		elseif #v > n.MaxLength then
			return fail(path, `string of at most {fmtNumber(n.MaxLength)} bytes (t.String)`, `{#v} bytes`)
		elseif #v < (n.MinLength or 0) then
			return fail(
				path,
				`string of at least {units(n.MinLength, "byte", "bytes")} (t.String)`,
				units(#v, "byte", "bytes")
			)
		elseif c2s and not Validate.Utf8Policy(v, n.AllowControl == true, n.NoRichText == true) then
			local what = if n.NoRichText
				then "valid UTF-8 without control characters or '<'"
				else "valid UTF-8 without control characters"
			return fail(path, `{what} (t.String)`, v)
		end
		return nil
	elseif kind == "Ticket" then
		if type(v) ~= "string" or #v ~= 8 then
			return fail(path, `a ticket from Net.Server.Issue ({describeNode(node)})`, v)
		end
		return nil
	elseif kind == "Buffer" then
		if type(v) ~= "buffer" then
			return fail(path, "buffer (t.Buffer)", v)
		elseif buffer.len(v) > n.MaxLength then
			return fail(path, `buffer of at most {fmtNumber(n.MaxLength)} bytes (t.Buffer)`, v)
		elseif buffer.len(v) < (n.MinLength or 0) then
			local got = units(buffer.len(v), "byte", "bytes")
			return fail(path, `buffer of at least {units(n.MinLength, "byte", "bytes")} (t.Buffer)`, got)
		end
		return nil
	elseif kind == "Literal" or kind == "Enum" then
		for _, member in n.Values do
			if v == member then
				return nil
			end
		end
		return fail(path, `{memberList(n.Values)} (t.{kind})`, v)
	elseif kind == "EnumItem" then
		local ok, enum = pcall(function()
			return (Enum :: any)[n.EnumName]
		end)
		if typeof(v) ~= "EnumItem" or (ok and v.EnumType ~= enum) then
			return fail(path, `Enum.{n.EnumName} item ({describeNode(node)})`, v)
		end
		return nil
	elseif kind == "Vector3" then
		return vectorFailure(node, v, path, 3)
	elseif kind == "Vector2" then
		return vectorFailure(node, v, path, 2)
	elseif kind == "CFrame" then
		return cframeFailure(node, v, path)
	elseif kind == "Instance" or kind == "Player" or kind == "AnyInstance" or kind == "Ref" then
		local className = classOf(node)
		if not refs().CheckClass(v, className) then
			return fail(path, `{className} ({describeNode(node)})`, v)
		elseif c2s and not refs().CheckClass(v, className, true) then
			return fail(
				path,
				`an Instance inside a service ({describeNode(node)}): a client cannot send the service`,
				v
			)
		end
		return nil
	elseif kind == "Handle" then
		if refs().ToHandle(v, n.ClassName) == nil then
			return fail(path, `{n.ClassName} or InstanceHandle ({describeNode(node)})`, v)
		end
		return nil
	elseif kind == "Array" then
		if type(v) ~= "table" then
			return fail(path, "table (t.Array)", v)
		end
		local count = #v
		if count > n.MaxLength then
			return fail(path, `at most {fmtNumber(n.MaxLength)} items (t.Array)`, `{count} items`)
		elseif count < 0 or count % 1 ~= 0 then -- arbitrary result from __len
			return fail(path, "#value to be a whole number (t.Array)", count)
		elseif count < (n.MinLength or 0) then
			return fail(path, `at least {units(n.MinLength, "item", "items")} (t.Array)`, units(count, "item", "items"))
		end
		local item = n.Item
		for i = 1, count do
			local failure = check(item, v[i], `{path}[{i}]`, c2s, validate, skipped)
			if failure then
				return failure
			end
		end
		return nil
	elseif kind == "Map" or kind == "Set" then
		if type(v) ~= "table" then
			return fail(path, `table (t.{kind})`, v)
		end
		local count = 0
		local unit = if kind == "Map" then "entries" else "keys"
		for _ in v do
			count += 1
			if count > n.MaxLength then
				return fail(
					path,
					`at most {fmtNumber(n.MaxLength)} {unit} (t.{kind})`,
					`more than {fmtNumber(n.MaxLength)} {unit}`
				)
			end
		end
		if count < (n.MinLength or 0) then
			local one = if kind == "Map" then "entry" else "key"
			return fail(path, `at least {units(n.MinLength, one, unit)} (t.{kind})`, units(count, one, unit))
		end
		local lower = string.lower(kind)
		local rounded = roundedKeys(n.Key, {})
		local seen: { [any]: boolean } = {}
		local left = count
		for key, value in v do
			if left == 0 then -- extra entry on the second pass
				return walkFailure(path, unit, kind)
			end
			left -= 1
			local failure = check(n.Key, key, path, c2s, validate, skipped)
			if failure then
				failure.Prefix = `{lower} key: `
				return failure
			end
			local index = rounded[type(key)]
			if index then
				local slot = index(key)
				if slot ~= slot or seen[slot] then
					return fail(path, `distinct {lower} keys after rounding`, key)
				end
				seen[slot] = true
			end
			if kind == "Map" then
				failure = check(n.Value, value, `{path}[{fmtConst(key)}]`, c2s, validate, skipped)
				if failure then
					failure.Prefix = "map value: "
					return failure
				end
			elseif value ~= true then
				return fail(`{path}[{fmtConst(key)}]`, "true (t.Set)", value, "set value: ")
			end
		end
		if left ~= 0 then
			return walkFailure(path, unit, kind)
		end
		return nil
	elseif kind == "Variant" then
		if type(v) ~= "table" then
			return fail(path, "table { Type, Value } (t.Variant)", v)
		end
		local case = n.Cases[v.Type]
		if type(v.Type) ~= "string" or case == nil then
			return fail(`{path}.Type`, `{memberList(n.CaseOrder)} (t.Variant)`, v.Type)
		end
		return check(case, v.Value, `{path}.Value`, c2s, validate, skipped)
	elseif kind == "Either" then
		local cls = typeof(v)
		local classA, classB = Validate.TypeClasses(n.A), Validate.TypeClasses(n.B)
		if classA and classA[cls] then
			return check(n.A, v, path, c2s, validate, skipped)
		elseif classB and classB[cls] then
			return check(n.B, v, path, c2s, validate, skipped)
		end
		return fail(path, `{describeNode(n.A)} or {describeNode(n.B)} (t.Either)`, v)
	elseif kind == "Result" then
		if type(v) ~= "table" or (v.Ok ~= true and v.Ok ~= false) then
			return fail(path, "{ Ok = true, Value } or { Ok = false, Error } (t.Result)", v)
		end
		if v.Ok then
			return check(n.Ok, v.Value, `{path}.Value`, c2s, validate, skipped)
		end
		return check(n.Err, v.Error, `{path}.Error`, c2s, validate, skipped)
	elseif kind == "Unknown" then
		if generic().Size(v, n.MaxLength, not validate) == nil then
			return fail(
				path,
				`nil, a boolean, a finite number, a string, a buffer, a Vector3 or a table of them, at most 16 levels deep and {fmtNumber(
					n.MaxLength
				)} bytes (t.Unknown)`,
				v
			)
		end
		return nil
	elseif kind == "Custom" then
		local spec = n.Custom
		local scratch = buffer.create(spec.MaxSize)
		local wrote, written = pcall(spec.Write, scratch, 0, v)
		if not wrote then
			return fail(path, `a value t.Custom({quote(spec.Id)}) can write (Write raised: {Signal.Text(written)})`, v)
		elseif type(written) ~= "number" or written % 1 ~= 0 or written < spec.MinSize or written > spec.MaxSize then
			return fail(path, `a value t.Custom({quote(spec.Id)}) writes in {spec.MinSize}..{spec.MaxSize} bytes`, v)
		end
		if spec.Validate then
			local ok, valid = pcall(spec.Validate, v)
			if not ok or valid ~= true then
				return fail(path, `a value accepted by t.Custom({quote(spec.Id)}) Validate`, v)
			end
		end
		return nil
	elseif kind == "Wrap" and n.Refine then
		-- An opaque value skipped by diagnostics has not passed the inner checks.
		local state = if validate then nil else skipped or { 0 }
		local before = if state then state[1] else 0
		local failure = check(n.Inner, v, path, c2s, validate, state)
		if not failure and (not state or state[1] == before) and not Signal.Sealed1(n.ToWire, v) then
			failure = fail(path, `{n.Refine} (t.Refine)`, v)
		end
		return failure
	elseif kind == "Wrap" then
		local ok, wire = pcall(n.ToWire, v)
		if not ok then
			local takes = if n.Name
				then `{n.Takes} (t.{n.Name})`
				else `a value t.Wrap's ToWire accepts (it raised: {Signal.Text(wire)})`
			return fail(path, takes, v)
		end
		return check(n.Inner, wire, path, c2s, validate, skipped)
	elseif kind == "Color3" or kind == "Color3Hdr" or kind == "UDim" or kind == "UDim2" or kind == "BrickColor" then
		return datatypeFailure(node, v, path)
	elseif kind == "NumberRange" or kind == "DateTime" or kind == "NumberSequence" or kind == "ColorSequence" then
		return datatypeFailure(node, v, path)
	end
	local expected = scalarExpectation(node, v)
	if expected then
		return fail(path, expected, v)
	end
	return nil
end
local function render(failure: Failure, withValue: boolean): string
	local text = `{failure.Path}: {failure.Prefix or ""}expected {failure.Expected}`
	if withValue and failure.HasGot then
		local got = failure.Got
		local shown = if type(got) == "string" and string.match(got, "^[%a ]*[%d,]+ %a+$") then got else fmtValue(got)
		text ..= `, got {shown}`
	end
	return text
end

function Validate.Explain(node: SchemaNode, value: any, root: string, direction: Shapes.Direction?): string?
	local failure = check(node, value, root, direction == "C2S")
	return if failure then render(failure, true) else nil
end

function Validate.ExplainNoValue(node: SchemaNode, value: any, root: string, direction: Shapes.Direction?): string?
	local failure = check(node, value, root, direction == "C2S")
	return if failure then render(failure, false) else nil
end

--- Defaults travel from server to client, so the client-to-server string policy does
--- not apply.
function Validate.Default(node: SchemaNode, value: any, path: string): string?
	local failure = check(node, value, path, false, true)
	return if failure then render(failure, true) else nil
end

-- Optional field names --------------------------------------------------------
-- Ignore case. For names of at least four bytes, allow one insertion, deletion,
-- substitution or adjacent swap. The first letter must match and neither byte at the
-- first mismatch may be a digit.
local function slip(got: string, name: string): boolean
	local a, b = string.lower(got), string.lower(name)
	if a == b then
		return true
	elseif math.min(#a, #b) < 4 then
		return false
	end
	local i = 1
	while string.byte(a, i) == string.byte(b, i) do
		i += 1
	end
	if i == 1 or string.find(string.sub(a, i, i) .. string.sub(b, i, i), "%d") then
		return false
	end
	local restA, restB = string.sub(a, i + 1), string.sub(b, i + 1)
	return restA == restB
		or string.sub(a, i) == restB
		or restA == string.sub(b, i)
		or (
			string.sub(a, i, i + 1) == string.reverse(string.sub(b, i, i + 1))
			and string.sub(a, i + 2) == string.sub(b, i + 2)
		)
end

type NameCheck = (v: any) -> boolean
local LOOKS = 16 -- list or map entries checked
local REMEMBERS = 64 -- harmless extra names to remember

local nameChecks: { [SchemaNode]: NameCheck | false } = setmetatable({}, { __mode = "k" }) :: any

local function isPlain(v: any): boolean
	return type(v) == "table" and getmetatable(v) == nil
end

local function structNames(fields: { [string]: SchemaNode }): NameCheck | false
	local known: { [any]: boolean }, room = {}, REMEMBERS
	local optional: { string }, inner: { [string]: NameCheck } = {}, {}
	for key, field in fields do
		known[key] = true
		if field.Kind == "Optional" or field.Kind == "Unknown" then
			table.insert(optional, key)
		end
		inner[key] = (Validate.NameCheck(field) or nil) :: any
	end
	local nested = next(inner) ~= nil
	if optional[1] == nil and not nested then
		return false
	end
	local function misses(v: any): boolean
		for other in next, v do
			if known[other] == nil and type(other) == "string" then
				local harmless = true
				for _, key in optional do
					if slip(other, key) then
						if v[key] == nil then
							return true
						end
						harmless = false
					end
				end
				if harmless and room > 0 then
					room -= 1
					known[other] = true
				end
			end
		end
		return false
	end
	return function(v: any): boolean
		if type(v) ~= "table" or getmetatable(v) ~= nil then
			return false
		end
		for _, key in optional do
			if v[key] == nil then
				if misses(v) then
					return true
				end
				break
			end
		end
		if nested then
			for key, field in inner do
				if field(v[key]) then
					return true
				end
			end
		end
		return false
	end
end

local function listNames(item: NameCheck | false): NameCheck | false
	return item
		and function(v: any): boolean
			if isPlain(v) then
				local looks = LOOKS
				for _, entry in next, v do
					if item(entry) then
						return true
					end
					looks -= 1
					if looks == 0 then
						break
					end
				end
			end
			return false
		end
end

--- Studio checks every send for misspelled optional fields. Return false for schemas
--- without them and leave the detailed message to Misnamed.
function Validate.NameCheck(node: SchemaNode): NameCheck | false
	local made = nameChecks[node]
	if made ~= nil then
		return made
	end
	local kind, n = node.Kind, node :: any
	made = false
	if kind == "Struct" then
		made = structNames(n.Fields)
	elseif kind == "Optional" or (kind == "Wrap" and n.Refine ~= nil) then
		made = Validate.NameCheck(n.Inner)
	elseif kind == "Array" then
		made = listNames(Validate.NameCheck(n.Item))
	elseif kind == "Map" then
		made = listNames(Validate.NameCheck(n.Value))
	elseif kind == "Either" then
		local class = Validate.TypeClasses(n.A)
		made = Validate.NameCheck(if class and class.table then n.A else n.B)
	elseif kind == "Variant" then
		local cases: { [any]: NameCheck } = {}
		for name, case in n.Cases do
			cases[name] = (Validate.NameCheck(case) or nil) :: any
		end
		made = next(cases) ~= nil
			and function(v: any): boolean
				local case = if isPlain(v) then cases[v.Type] else nil
				return case ~= nil and case(v.Value)
			end
	elseif kind == "Result" then
		local ok, err = Validate.NameCheck(n.Ok), Validate.NameCheck(n.Err)
		made = (ok or err)
			and function(v: any): boolean
				if not isPlain(v) then
					return false
				elseif v.Ok then
					return ok and ok(v.Value)
				end
				return err and err(v.Error)
			end
	end
	nameChecks[node] = made
	return made :: NameCheck | false
end

--- Look for an unknown key that nearly matches a missing optional field. Other extra
--- fields are allowed and omitted on the wire. As with other diagnostics, inspect only
--- plain tables.
function Validate.Misnamed(node: SchemaNode, v: any, path: string): string?
	local kind, n = node.Kind, node :: any
	if v == nil or not Validate.NameCheck(node) then
		return nil
	elseif kind == "Optional" or kind == "Wrap" then
		return Validate.Misnamed(n.Inner, v, path)
	elseif type(v) ~= "table" or getmetatable(v) ~= nil then
		return nil
	elseif kind == "Struct" then
		for _, key in n.FieldOrder do
			local field, got = n.Fields[key], v[key]
			if got == nil and (field.Kind == "Optional" or field.Kind == "Unknown") then
				for other in next, v do
					if type(other) == "string" and n.Fields[other] == nil and slip(other, key) then
						return `{fieldPath(path, other)} is not in the schema and would not be sent (did you mean '{key}'?)`
					end
				end
			end
			local why = Validate.Misnamed(field, got, fieldPath(path, key))
			if why ~= nil then
				return why
			end
		end
	elseif kind == "Array" or kind == "Map" then
		local item = if kind == "Array" then n.Item else n.Value
		for key, value in next, v do
			local why = Validate.Misnamed(item, value, `{path}[{fmtConst(key)}]`)
			if why ~= nil then
				return why
			end
		end
	elseif kind == "Variant" then
		local case = n.Cases[v.Type]
		return if case ~= nil then Validate.Misnamed(case, v.Value, `{path}.Value`) else nil
	elseif kind == "Either" then
		local class = Validate.TypeClasses(n.A)
		return Validate.Misnamed(if class and class.table then n.A else n.B, v, path)
	elseif kind == "Result" then
		return if v.Ok
			then Validate.Misnamed(n.Ok, v.Value, `{path}.Value`)
			else Validate.Misnamed(n.Err, v.Error, `{path}.Error`)
	end
	return nil
end

return Validate
