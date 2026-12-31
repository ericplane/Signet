--!strict
-- Renders sent and received payload types for the Luau and TypeScript generators.

local Model = require("./Model")

type Node = Model.Node

-- Returns a child that a well-formed schema always has.
local function need(node: Node?, field: string): Node
	if node == nil then
		error(`Signet: malformed schema node: missing {field}`, 0)
	end
	return node
end

export type Mode = "In" | "Out"

local TypeText = {}

local NUMBER_KINDS: { [string]: true } = {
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

-- Both Luau and TypeScript use the node kind as the name of these Roblox datatypes.
local DATATYPES: { [string]: string } = {
	Vector3 = "Vector3",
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
}

local function isIdentifier(name: string): boolean
	return string.match(name, "^[%a_][%w_]*$") ~= nil
end

local LUAU_KEYWORDS: { [string]: true } = {
	["and"] = true,
	["break"] = true,
	["do"] = true,
	["else"] = true,
	["elseif"] = true,
	["end"] = true,
	["false"] = true,
	["for"] = true,
	["function"] = true,
	["if"] = true,
	["in"] = true,
	["local"] = true,
	["nil"] = true,
	["not"] = true,
	["or"] = true,
	["repeat"] = true,
	["return"] = true,
	["then"] = true,
	["true"] = true,
	["until"] = true,
	["while"] = true,
}

local function quote(s: string): string
	return '"'
		.. (string.gsub(s, '[%c"\\]', function(c: string): string
			if c == '"' then
				return '\\"'
			elseif c == "\\" then
				return "\\\\"
			elseif c == "\n" then
				return "\\n"
			end
			return string.format("\\%03d", string.byte(c))
		end))
		.. '"'
end

--- Returns a field's key: the bare name when it is a valid identifier, otherwise
--- brackets such as `["odd key"]`.
function TypeText.LuauKey(name: string): string
	if isIdentifier(name) and not LUAU_KEYWORDS[name] then
		return name
	end
	return "[" .. quote(name) .. "]"
end

function TypeText.TsKey(name: string): string
	if isIdentifier(name) then
		return name
	end
	return quote(name)
end

TypeText.Quote = quote

local function needsParens(text: string): boolean
	-- A top-level union or function type needs parentheses before "?" or inside an
	-- array type.
	local depth = 0
	for i = 1, #text do
		local c = string.sub(text, i, i)
		if c == "(" or c == "{" or c == "[" or c == "<" then
			depth += 1
		elseif c == ")" or c == "}" or c == "]" or c == ">" then
			depth -= 1
		elseif depth == 0 and (c == "|" or c == "&" or (c == "-" and string.sub(text, i + 1, i + 1) == ">")) then
			return true
		end
	end
	return false
end

local function literalUnion(values: { any }, numbersAsLiterals: boolean): string
	local parts: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, value in values do
		local text: string
		local kind = type(value)
		if kind == "string" then
			text = quote(value)
		elseif kind == "boolean" then
			text = tostring(value)
		elseif kind == "number" and numbersAsLiterals then
			text = if value % 1 == 0 then string.format("%d", value) else string.format("%.17g", value)
		elseif kind == "number" then
			text = "number"
		else
			text = if numbersAsLiterals then "unknown" else "any"
		end
		if not seen[text] then
			seen[text] = true
			table.insert(parts, text)
		end
	end
	return table.concat(parts, " | ")
end

type LuauMode = Mode | "Class" | "Raw" | "Forward"

local function luau(node: Node, mode: LuauMode, indent: string): string
	local kind = node.Kind
	if NUMBER_KINDS[kind] then
		return "number"
	elseif kind == "Bool" then
		return "boolean"
	elseif kind == "None" then
		return "nil"
	elseif kind == "String" then
		return "string"
	elseif kind == "Buffer" then
		return "buffer"
	elseif kind == "Literal" or kind == "Enum" then
		return literalUnion(node.Values or {}, false)
	elseif kind == "EnumItem" then
		return "Enum." .. (node.EnumName or "Material")
	elseif DATATYPES[kind] then
		return DATATYPES[kind]
	elseif kind == "Player" then
		return "Player"
	elseif kind == "AnyInstance" then
		return "Instance"
	elseif kind == "Instance" or kind == "Ref" then
		return node.ClassName or "Instance"
	elseif kind == "Handle" then
		local class = node.ClassName or "Instance"
		if mode == "Class" then
			return class
		elseif mode == "Raw" then
			return "InstanceHandle"
		elseif mode == "Forward" or mode == "Out" then
			return `Handle<{class}>`
		end
		return `{class} | InstanceHandle | Handle<{class}>`
	elseif kind == "Optional" then
		local inner = luau(need(node.Inner, "Inner"), mode, indent)
		if string.sub(inner, -1) == "?" then
			return inner
		end
		return if needsParens(inner) then `({inner})?` else inner .. "?"
	elseif kind == "Array" then
		return "{ " .. luau(need(node.Item, "Item"), mode, indent) .. " }"
	elseif kind == "Map" then
		return "{ ["
			.. luau(need(node.Key, "Key"), mode, indent)
			.. "]: "
			.. luau(need(node.Value, "Value"), mode, indent)
			.. " }"
	elseif kind == "Set" then
		return "{ [" .. luau(need(node.Key, "Key"), mode, indent) .. "]: true }"
	elseif kind == "Struct" then
		local fields = node.Fields or {}
		local order = node.FieldOrder or {}
		if #order == 0 then
			return "{}"
		end
		local inner = indent .. "\t"
		local lines: { string } = {}
		for _, name in order do
			table.insert(lines, inner .. TypeText.LuauKey(name) .. ": " .. luau(fields[name], mode, inner) .. ",")
		end
		return "{\n" .. table.concat(lines, "\n") .. "\n" .. indent .. "}"
	elseif kind == "Variant" then
		local parts: { string } = {}
		local cases = node.Cases or {}
		for _, name in node.CaseOrder or {} do
			table.insert(parts, `\{ Type: {quote(name)}, Value: {luau(cases[name], mode, indent)} }`)
		end
		return table.concat(parts, " | ")
	elseif kind == "Either" then
		return luau(need(node.A, "A"), mode, indent) .. " | " .. luau(need(node.B, "B"), mode, indent)
	elseif kind == "Result" then
		return `\{ Ok: true, Value: {luau(need(node.Ok, "Ok"), mode, indent)} } | \{ Ok: false, Error: {luau(
			need(node.Err, "Err"),
			mode,
			indent
		)} }`
	elseif kind == "Unknown" then
		return if mode == "Out" then "unknown" else "any"
	elseif kind == "Wrap" and node.Refine ~= nil then
		return luau(need(node.Inner, "Inner"), mode, indent) -- inner type of t.Refine
	elseif kind == "Wrap" and node.Class ~= nil then
		return node.Class
	end
	-- The schema of a t.Custom or a game's t.Wrap leaves out the value type, and `any`
	-- keeps both sides usable.
	return "any"
end

--- Renders a Luau type for the requested mode, indented like the line it starts on.
--- Fields and indexers of a stored table are invariant, so an input type that takes an
--- Instance or a handle also lists the forms with only one of them, such as the class
--- alone. Read-only indexers would say the same, but the old solver cannot parse them.
function TypeText.Luau(node: Node, mode: Mode, indent: string?, listItem: string?): string
	local at = indent or ""
	local text = luau(node, mode, at)
	local base = if listItem then "{ " .. listItem .. " }" else text
	if
		mode == "Out"
		or (node.Kind == "Handle" and not listItem)
		or not string.find(text, " | InstanceHandle | Handle<", 1, true)
	then
		return base
	end
	local input: Node = if listItem then { Kind = "Array", Item = node } else node
	local class = luau(input, "Class", at)
	if class == base then
		return base
	end
	return table.concat({ base, class, luau(input, "Raw", at), luau(input, "Forward", at) }, " | ")
end

local function ts(node: Node, mode: Mode, indent: string): string
	local kind = node.Kind
	local ro = mode == "In"
	if NUMBER_KINDS[kind] then
		return "number"
	elseif kind == "Bool" then
		return "boolean"
	elseif kind == "None" then
		return "undefined"
	elseif kind == "String" then
		return "string"
	elseif kind == "Buffer" then
		return "buffer"
	elseif kind == "Literal" or kind == "Enum" then
		return literalUnion(node.Values or {}, true)
	elseif kind == "EnumItem" then
		return "Enum." .. (node.EnumName or "Material")
	elseif DATATYPES[kind] then
		return DATATYPES[kind]
	elseif kind == "Player" then
		return "Player"
	elseif kind == "AnyInstance" then
		return "Instance"
	elseif kind == "Instance" or kind == "Ref" then
		return node.ClassName or "Instance"
	elseif kind == "Handle" then
		local class = node.ClassName or "Instance"
		return if mode == "Out" then `Signet.Handle<{class}>` else `{class} | InstanceHandle | Signet.Handle<{class}>`
	elseif kind == "Ticket" then
		return "Signet.Ticket"
	elseif kind == "Optional" then
		return ts(need(node.Inner, "Inner"), mode, indent) .. " | undefined"
	elseif kind == "Array" then
		local item = ts(need(node.Item, "Item"), mode, indent)
		return if ro then `ReadonlyArray<{item}>` else `Array<{item}>`
	elseif kind == "Map" then
		local key, value = ts(need(node.Key, "Key"), mode, indent), ts(need(node.Value, "Value"), mode, indent)
		return if ro then `ReadonlyMap<{key}, {value}>` else `Map<{key}, {value}>`
	elseif kind == "Set" then
		local key = ts(need(node.Key, "Key"), mode, indent)
		return if ro then `ReadonlySet<{key}>` else `Set<{key}>`
	elseif kind == "Struct" then
		local fields = node.Fields or {}
		local order = node.FieldOrder or {}
		if #order == 0 then
			return "{}"
		end
		local inner = indent .. "\t"
		local lines: { string } = {}
		local prefix = if ro then "readonly " else ""
		for _, name in order do
			local field: Node = fields[name]
			local optional = field.Kind == "Optional"
			local text = if optional then ts(need(field.Inner, "Inner"), mode, inner) else ts(field, mode, inner)
			table.insert(lines, `{inner}{prefix}{TypeText.TsKey(name)}{if optional then "?" else ""}: {text};`)
		end
		return "{\n" .. table.concat(lines, "\n") .. "\n" .. indent .. "}"
	elseif kind == "Variant" then
		local parts: { string } = {}
		local cases = node.Cases or {}
		local prefix = if ro then "readonly " else ""
		for _, name in node.CaseOrder or {} do
			table.insert(parts, `\{ {prefix}Type: {quote(name)}; {prefix}Value: {ts(cases[name], mode, indent)} }`)
		end
		return table.concat(parts, " | ")
	elseif kind == "Either" then
		return ts(need(node.A, "A"), mode, indent) .. " | " .. ts(need(node.B, "B"), mode, indent)
	elseif kind == "Result" then
		local prefix = if ro then "readonly " else ""
		return `\{ {prefix}Ok: true; {prefix}Value: {ts(need(node.Ok, "Ok"), mode, indent)} } | \{ {prefix}Ok: false; {prefix}Error: {ts(
			need(node.Err, "Err"),
			mode,
			indent
		)} }`
	elseif kind == "Wrap" and node.Refine ~= nil then
		return ts(need(node.Inner, "Inner"), mode, indent) -- inner type of t.Refine
	elseif kind == "Wrap" and node.Class ~= nil then
		return node.Class
	end
	return "unknown"
end

function TypeText.Ts(node: Node, mode: Mode, indent: string?): string
	return ts(node, mode, indent or "")
end

return TypeText
