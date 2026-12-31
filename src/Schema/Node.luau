--!strict
-- Frozen schema nodes use identity registration to reject forged nodes.

local Const = require(script.Parent.Parent.Core.Const)
local Raise = require(script.Parent.Parent.Core.Raise)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Validate = require(script.Parent.Parent.Codec.Validate)

type SchemaNode = Shapes.SchemaNode

local Node = {}

local registry: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local memo: { [any]: SchemaNode } = setmetatable({}, { __mode = "k" }) :: any
local functionNames: { [any]: string } = setmetatable({}, { __mode = "k" }) :: any

-- Net.Server.Issue accepts only t.Ticket scopes declared in this VM.
Node.TicketScopes = {} :: { [string]: boolean }

-- A constructor such as t.Vector3 takes options. Calling a codec such as t.U8 deserves
-- a clearer error than Luau's attempt to call a table.
local CALLED = table.freeze({
	__call = function(node: any)
		Raise.User(`{Const.Prefix}{Validate.Describe(node)} is a codec, not a function: write it without the ()`)
	end,
	-- Without __iter, iterating over a node would call it.
	__iter = function(node: any)
		return next, node
	end,
})

function Node.Leaf(kind: Shapes.NodeKind, fields: { [string]: any }?): SchemaNode
	local node: { [string]: any } = { Kind = kind }
	if fields then
		for key, value in fields do
			node[key] = value
		end
	end
	setmetatable(node, CALLED)
	table.freeze(node)
	registry[node] = true
	return (node :: any) :: SchemaNode
end

function Node.Make(node: { [string]: any }): SchemaNode
	setmetatable(node :: any, CALLED)
	table.freeze(node)
	registry[node] = true
	return (node :: any) :: SchemaNode
end

function Node.IsNode(value: any): boolean
	return type(value) == "table" and registry[value] == true
end

--- Register constructors to suggest missing parentheses in schema errors.
function Node.NameFunctions(names: { [any]: string })
	for fn, name in names do
		functionNames[fn] = name
	end
end

local IDENT = "^[%a_][%w_]*$"

function Node.FieldPath(path: string, key: string): string
	if string.match(key, IDENT) then
		return if path == "" then key else `{path}.{key}`
	end
	return `{path}[{string.format("%q", key)}]`
end

function Node.JoinPath(root: string, depth: number, kinds: { number }, texts: { any }): string
	local path = root
	for i = 1, depth do
		local kind, text = kinds[i], texts[i]
		if kind == 0 then
			path ..= text
		elseif kind == 1 then
			path = path .. "." .. text
		elseif kind == 2 then
			path = Node.FieldPath(path, text)
		else
			path = `{path}[{text}]`
		end
	end
	return path
end

local function describeValue(value: any): string
	local kind = typeof(value)
	if kind == "string" then
		local s = value :: string
		if #s > 32 then
			s = string.sub(s, 1, 29) .. "..."
		end
		return `string {string.format("%q", s)}`
	elseif kind == "number" or kind == "boolean" then
		return `{kind} {tostring(value)}`
	end
	return kind
end

local function reject(value: any, path: string): never
	local got: string
	local name = functionNames[value]
	if type(value) == "function" then
		got = if name then `function: did you mean {name}()?` else "function"
	elseif name ~= nil then
		got = name -- t.Instance or t.EnumItem itself
	else
		got = describeValue(value)
	end
	error(`{Const.Prefix}{path}: expected a codec (t.*) or a table of codecs, got {got}`, 0)
end

-- Only a nested plain table needs an ancestor set. An error drops the set with this
-- traversal.
local function normalize(value: any, path: string, parent: any, open: { [any]: boolean }?): SchemaNode
	if type(value) ~= "table" or functionNames[value] ~= nil then
		return reject(value, path)
	end
	if registry[value] then
		return value :: SchemaNode
	end
	local cached = memo[value]
	if cached then
		return cached
	end
	if parent ~= nil then
		open = open or { [parent] = true }
		if open[value] then
			error(`{Const.Prefix}{path}: this schema table contains itself`, 0)
		end
		open[value] = true
	end
	local arrayCount = rawlen(value)
	local node: SchemaNode
	if arrayCount > 0 then
		local keyCount = 0
		for _ in value do
			keyCount += 1
		end
		if arrayCount ~= 1 or keyCount ~= 1 then
			error(
				`{Const.Prefix}{path}: a table with array elements must be exactly \{ codec \} (an array of that codec); got {arrayCount} array elements and {keyCount - arrayCount} other keys`,
				0
			)
		end
		local item = normalize(value[1], `{path}[]`, value, open)
		node = Node.Leaf("Array", { Item = item, MaxLength = Const.DefaultMax.Array, LengthDefaulted = true })
	else
		local cloned = getmetatable(value) == nil
		local fields: { [string]: SchemaNode } = if cloned then table.clone(value) else {}
		local order: { string } = {}
		local count = 0
		for key, child in value do
			if type(key) ~= "string" then
				error(`{Const.Prefix}{path}: struct keys must be strings, got {describeValue(key)}`, 0)
			end
			if not registry[child] then
				fields[key] = normalize(child, Node.FieldPath(path, key), value, open)
			elseif not cloned then
				fields[key] = child
			end
			count += 1
			order[count] = key
		end
		table.sort(order)

		local struct =
			{ Kind = "Struct" :: Shapes.NodeKind, Fields = table.freeze(fields), FieldOrder = table.freeze(order) }
		setmetatable(struct :: any, CALLED)
		table.freeze(struct)
		registry[struct] = true
		node = (struct :: any) :: SchemaNode
	end
	if open then
		open[value] = nil
	end
	memo[value] = node
	return node
end

function Node.Normalize(value: any, path: string): SchemaNode
	return normalize(value, path, nil, nil)
end

function Node.Describe(node: SchemaNode): string
	return Validate.Describe(node)
end

local function walk(node: SchemaNode, path: string, visit: (node: SchemaNode, path: string) -> ())
	visit(node, path)
	local n = node :: any
	local kind = node.Kind
	if kind == "Struct" then
		for _, key in n.FieldOrder do
			walk(n.Fields[key], Node.FieldPath(path, key), visit)
		end
	elseif kind == "Array" then
		walk(n.Item, `{path}[]`, visit)
	elseif kind == "Map" then
		walk(n.Key, `{path}[key]`, visit)
		walk(n.Value, `{path}[value]`, visit)
	elseif kind == "Set" then
		walk(n.Key, `{path}[key]`, visit)
	elseif kind == "Optional" or kind == "Clamp" or kind == "Wrap" then
		walk(n.Inner, path, visit)
	elseif kind == "Either" then
		walk(n.A, `{path}.A`, visit)
		walk(n.B, `{path}.B`, visit)
	elseif kind == "Result" then
		walk(n.Ok, `{path}.Value`, visit)
		walk(n.Err, `{path}.Error`, visit)
	elseif kind == "Variant" then
		for _, name in n.CaseOrder do
			walk(n.Cases[name], Node.FieldPath(path, name), visit)
		end
	elseif kind == "Vector3" or kind == "Vector2" then
		if n.Component then
			walk(n.Component, path, visit)
		end
	elseif kind == "CFrame" then
		if n.Position then
			walk(n.Position, path, visit)
		end
	end
end

function Node.Walk(node: SchemaNode, visit: (node: SchemaNode, path: string) -> ()): ()
	walk(node, "", visit)
end

-- These codecs can run game code or depend on a frame's shared budget or tickets.
local FOREIGN = { Custom = true, Wrap = true, Unknown = true, Ticket = true }

--- Gate and Session/Client can read a value outside the frame parser only when the
--- codec contains none of these kinds.
function Node.Own(codec: any): boolean
	local own = true
	for _, node in codec.Args or { codec.Node } do
		walk(node, "", function(inner)
			own = own and not FOREIGN[inner.Kind]
		end)
	end
	return own
end

return Node
