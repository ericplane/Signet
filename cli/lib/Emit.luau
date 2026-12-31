--!strict
-- Writes a Signet define module and a migration report from a converted schema.

local Fit = require("./Fit")
local Model = require("./Model")
local TypeText = require("./TypeText")

type Node = Model.Node

-- Returns a child that a well-formed schema always has.
local function need(node: Node?, field: string): Node
	if node == nil then
		error(`Signet: malformed schema node: missing {field}`, 0)
	end
	return node
end

local Emit = {}

export type Member = {
	Name: string,
	Namespace: { string }, -- enclosing namespace names, outermost first (Blink `scope`)
	Kind: Model.MemberKind,
	Delivery: "Reliable" | "Unreliable",
	Tuple: boolean, -- positional payload or request
	Args: { Node }?, -- tuple payload or tuple request
	ArgNames: { string }?, -- parameter names recovered from the handler
	Payload: Node?, -- event payload or call request, nil for t.None
	Response: Node?, -- call response
	RateLimit: string?, -- preset name or Luau table text for client sends
	Timeout: number?, -- seconds from Packet's ResponseTimeout
	Notes: { string }, -- lossy mappings and choices to review
}

export type Module = {
	Name: string, -- the define name
	Source: string, -- source file for the header
	From: string, -- source format
	Aliases: { { Name: string, Node: Node } }, -- declaration order
	Members: { Member },
	Notes: { string }, -- module-level report lines
}

export type Options = {
	Struct: boolean?, -- emit struct payloads instead of tuple forms
	-- By default the module requires ReplicatedStorage.Packages.Signet.
	SignetPath: string?,
}

local key = TypeText.LuauKey

local function datatype(name: string, order: { string }, fields: { [string]: Node }): Node
	return { Kind = "Wrap", Name = name, Class = name, Inner = { Kind = "Struct", Fields = fields, FieldOrder = order } }
end

-- What a source library's Ray, Rect and TweenInfo become. The inner structs give the
-- sizes of those in Schema/Wraps, where an enum item takes at most two bytes.
Emit.Datatypes = table.freeze({
	Ray = datatype(
		"Ray",
		{ "direction", "origin" },
		{ direction = { Kind = "Vector3" }, origin = { Kind = "Vector3" } }
	),
	Rect = datatype("Rect", { "max", "min" }, { max = { Kind = "Vector2" }, min = { Kind = "Vector2" } }),
	TweenInfo = datatype("TweenInfo", { "delay", "direction", "repeats", "reverses", "style", "time" }, {
		delay = { Kind = "F32" },
		direction = { Kind = "U16" },
		repeats = { Kind = "VarInt" },
		reverses = { Kind = "Bool" },
		style = { Kind = "U16" },
		time = { Kind = "F32" },
	}),
}) :: { [string]: Node }

local FLOAT_BOUND = 2 ^ 53 -- the widest t.Float bound Net.Define takes
local F32_MAX = 3.4028234663852886e38

--- Returns t.Float for a source range, or t.F32 when the range exceeds t.Float's
--- limits. t.F32 still refuses NaN and infinities.
function Emit.FloatRange(low: number, high: number, notes: { string }): Node
	if math.max(math.abs(low), math.abs(high)) <= FLOAT_BOUND then
		return { Kind = "Float", Min = low, Max = high }
	elseif low > -F32_MAX or high < F32_MAX then
		table.insert(
			notes,
			`f32({low}..{high}) range check dropped (t.Float's bounds end at 2^53): check it in a Guard.`
		)
	end
	return { Kind = "F32" }
end

local function number(n: number): string
	if n == math.huge then
		return "math.huge"
	elseif n == -math.huge then
		return "-math.huge"
	elseif n % 1 == 0 and math.abs(n) < 2 ^ 63 then
		return string.format("%d", n)
	end
	-- Prefer the shortest spelling that reads back unchanged, so -327.68 stays -327.68.
	for digits = 15, 16 do
		local text = string.format("%." .. digits .. "g", n)
		if tonumber(text) == n then
			return text
		end
	end
	return string.format("%.17g", n)
end

local SIMPLE: { [string]: string } = {
	U8 = "t.U8",
	U16 = "t.U16",
	U24 = "t.U24",
	U32 = "t.U32",
	I8 = "t.I8",
	I16 = "t.I16",
	I24 = "t.I24",
	I32 = "t.I32",
	VarUInt = "t.VarUInt",
	VarInt = "t.VarInt",
	F16 = "t.F16",
	F24 = "t.F24",
	F32 = "t.F32",
	F64 = "t.F64",
	RawF32 = "t.Raw.F32",
	RawF64 = "t.Raw.F64",
	Angle = "t.Angle",
	Timestamp = "t.Timestamp",
	Bool = "t.Bool",
	None = "t.None",
	Color3 = "t.Color3",
	Color3Hdr = "t.Color3Hdr",
	UDim = "t.UDim",
	UDim2 = "t.UDim2",
	BrickColor = "t.BrickColor",
	NumberRange = "t.NumberRange",
	DateTime = "t.DateTime",
	Player = "t.Player",
	AnyInstance = "t.AnyInstance",
}

-- Returns the maximum and length options with a leading comma. A default maximum with
-- no options needs no text.
local function lengthArgs(node: Node): string
	local options: { string } = {}
	if node.MinLength then
		table.insert(options, `Min = {node.MinLength}`)
	end
	if node.Compact then
		table.insert(options, "Compact = true")
	end
	if #options == 0 then
		return if node.MaxLength then `, {node.MaxLength}` else ""
	end
	return `, {if node.MaxLength then node.MaxLength else "nil"}, \{ {table.concat(options, ", ")} }`
end

--- Returns a Signet constructor for a converted node. `indent` is the indentation of
--- the line where the expression starts.
function Emit.Expr(node: Node, indent: string): string
	local kind = node.Kind
	local simple = SIMPLE[kind]
	if simple then
		return simple
	elseif kind == "Named" then
		return (node :: any).Name
	elseif kind == "Wrap" and node.Name then
		return `t.{node.Name}`
	elseif kind == "Int" then
		return `t.Int({number(node.Min or 0)}, {number(node.Max or 0)})`
	elseif kind == "Float" then
		if node.Step then
			return `t.Float({number(node.Min or 0)}, {number(node.Max or 0)}, {number(node.Step)})`
		end
		return `t.Float({number(node.Min or 0)}, {number(node.Max or 0)})`
	elseif kind == "String" then
		return `t.String({string.sub(lengthArgs(node), 3)})` -- omit the initial ", "
	elseif kind == "Buffer" then
		return `t.Buffer({string.sub(lengthArgs(node), 3)})`
	elseif kind == "Unknown" then
		return if node.MaxLength then `t.Unknown({node.MaxLength})` else "t.Unknown()"
	elseif kind == "Enum" or kind == "Literal" then
		local parts: { string } = {}
		for _, value in node.Values or {} do
			table.insert(parts, if type(value) == "string" then TypeText.Quote(value) else tostring(value))
		end
		return `t.{kind}({table.concat(parts, ", ")})`
	elseif kind == "EnumItem" then
		return `t.EnumItem.{node.EnumName}`
	elseif kind == "Vector3" or kind == "Vector2" then
		return if node.Component then `t.{kind}({Emit.Expr(node.Component, indent)})` else `t.{kind}()`
	elseif kind == "CFrame" then
		local parts: { string } = {}
		if node.Rotation then
			table.insert(parts, `Rotation = "{node.Rotation}"`)
		end
		if node.Bits then
			table.insert(parts, `Bits = {node.Bits}`)
		end
		if node.Position then
			table.insert(parts, `Position = {Emit.Expr(node.Position, indent)}`)
		end
		return if #parts == 0 then "t.CFrame()" else `t.CFrame(\{ {table.concat(parts, ", ")} })`
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		return `t.{kind}({node.MaxLength or 20})`
	elseif kind == "Instance" then
		return `t.Instance.{node.ClassName}`
	elseif kind == "Optional" then
		return `t.Optional({Emit.Expr(need(node.Inner, "Inner"), indent)})`
	elseif kind == "Array" then
		local item = Emit.Expr(need(node.Item, "Item"), indent)
		return `t.Array({item}{lengthArgs(node)})`
	elseif kind == "Map" then
		local k, v = Emit.Expr(need(node.Key, "Key"), indent), Emit.Expr(need(node.Value, "Value"), indent)
		return `t.Map({k}, {v}{lengthArgs(node)})`
	elseif kind == "Set" then
		local k = Emit.Expr(need(node.Key, "Key"), indent)
		return `t.Set({k}{lengthArgs(node)})`
	elseif kind == "Struct" then
		local inner = indent .. "\t"
		local lines: { string } = {}
		local fields = node.Fields or {}
		for _, name in node.FieldOrder or {} do
			table.insert(lines, `{inner}{key(name)} = {Emit.Expr(fields[name], inner)},`)
		end
		if #lines == 0 then
			return "{}"
		end
		return "{\n" .. table.concat(lines, "\n") .. "\n" .. indent .. "}"
	elseif kind == "Variant" then
		local inner = indent .. "\t"
		local lines: { string } = {}
		local cases = node.Cases or {}
		for _, name in node.CaseOrder or {} do
			table.insert(lines, `{inner}{key(name)} = {Emit.Expr(cases[name], inner)},`)
		end
		return "t.Variant({\n" .. table.concat(lines, "\n") .. "\n" .. indent .. "})"
	elseif kind == "Either" then
		return `t.Either({Emit.Expr(need(node.A, "A"), indent)}, {Emit.Expr(need(node.B, "B"), indent)})`
	elseif kind == "Result" then
		return `t.Result({Emit.Expr(need(node.Ok, "Ok"), indent)}, {Emit.Expr(need(node.Err, "Err"), indent)})`
	end
	error(`Signet: cannot emit schema kind {kind}`, 0)
end

-- Tuple arguments and empty structs -------------------------------------------

-- Tuple signatures need the type behind each Named reference.
local function resolve(node: Node, aliases: { [string]: Node }, depth: number?): Node
	if node.Kind ~= "Named" then
		local copy = table.clone(node) :: any
		for _, field in { "Inner", "Item", "Key", "Value", "Component", "Position", "A", "B", "Ok", "Err" } do
			if copy[field] then
				copy[field] = resolve(copy[field], aliases, (depth or 0) + 1)
			end
		end
		if copy.Fields then
			local fields = {}
			for name, child in copy.Fields do
				fields[name] = resolve(child, aliases, (depth or 0) + 1)
			end
			copy.Fields = fields
		end
		if copy.Cases then
			local cases = {}
			for name, child in copy.Cases do
				cases[name] = resolve(child, aliases, (depth or 0) + 1)
			end
			copy.Cases = cases
		end
		return copy
	end
	if (depth or 0) > 32 then
		error("Signet: alias cycle while converting", 0)
	end
	local target = aliases[(node :: any).Name]
	if target == nil then
		error(`Signet: unknown type {(node :: any).Name}`, 0)
	end
	return resolve(target, aliases, (depth or 0) + 1)
end

local function argNames(member: Member): ({ string }, boolean)
	local args = member.Args or {}
	local names = member.ArgNames
	if names and #names == #args then
		return names, true
	end
	local fallback: { string } = {}
	for i = 1, #args do
		table.insert(fallback, `arg{i}`)
	end
	return fallback, false
end

local function tupleStruct(member: Member, names: { string }): Node
	local fields: { [string]: Node } = {}
	local order: { string } = {}
	for i, arg in member.Args or {} do
		fields[names[i]] = arg
		table.insert(order, names[i])
	end
	table.sort(order)
	return { Kind = "Struct", Fields = fields, FieldOrder = order }
end

-- The places in a schema that need a size on the wire. An empty struct becomes a Bool
-- there and None anywhere else.
local SIZED: { [string]: boolean } = { Item = true, Key = true, Value = true, Inner = true }

local function isEmptyStruct(node: Node?): boolean
	return node ~= nil and node.Kind == "Struct" and #((node :: any).FieldOrder or {}) == 0
end

local function settleEmpty(node: Node, sized: boolean, aliases: { [string]: Node }, hits: { [string]: boolean }): Node
	if isEmptyStruct(node) then
		local kind = if sized then "Bool" else "None"
		hits[kind] = true
		return { Kind = kind } :: any
	elseif node.Kind == "Named" then
		if sized and isEmptyStruct(aliases[(node :: any).Name]) then
			hits.Bool = true
			return { Kind = "Bool" } :: any
		end
		return node
	end
	local copy: any = nil
	local function set(field: string, value: Node)
		if value ~= (copy or node :: any)[field] then
			copy = copy or table.clone(node :: any)
			copy[field] = value
		end
	end
	for _, field in { "Inner", "Item", "Key", "Value", "A", "B", "Ok", "Err" } do
		local child = (node :: any)[field]
		if type(child) == "table" and child.Kind ~= nil then
			set(field, settleEmpty(child, SIZED[field] == true, aliases, hits))
		end
	end
	for _, field in { "Fields", "Cases" } do
		local map = (node :: any)[field]
		if map ~= nil then
			local out, changed = {}, false
			for name, child in map do
				out[name] = settleEmpty(child, false, aliases, hits)
				changed = changed or out[name] ~= child
			end
			if changed then
				copy = copy or table.clone(node :: any)
				copy[field] = out
			end
		end
	end
	return copy or node
end

local function emptyNote(hits: { [string]: boolean }): string?
	if hits.None and hits.Bool then
		return "an empty struct became t.None (nothing is sent; it arrives as nil), and t.Bool inside a container (Signet needs a wire size there): send true."
	elseif hits.None then
		return "an empty struct became t.None (nothing is sent; it arrives as nil)."
	elseif hits.Bool then
		return "an empty struct inside a container became t.Bool (Signet needs a wire size there): send true."
	end
	return nil
end

-- Net.Define refuses names that are empty, contain '.' or start with '__'.
local function validName(name: string): string
	local fixed = string.gsub(name, "%.", "_")
	if string.sub(fixed, 1, 2) == "__" then
		fixed = string.gsub(fixed, "^_+", "")
	end
	return if fixed == "" then "Unnamed" else fixed
end

-- The limits of Const.Wire.MaxArgs and MaxCallArgs. Net.Define refuses longer tuple
-- signatures.
local MAX_ARGS = 8
local MAX_CALL_ARGS = 7

local function tupleMax(kind: string): number
	return if kind == "Call" then MAX_CALL_ARGS else MAX_ARGS
end

-- Duplex, CallClient and argument lists over the tuple limit need structs.
local function usesTuple(member: Member, options: Options): boolean
	return member.Tuple
		and not options.Struct
		and member.Kind ~= "Duplex"
		and member.Kind ~= "CallClient"
		and #(member.Args or {}) <= tupleMax(member.Kind)
end

-- Describes the record as it is emitted, because Fit must see a positional list that
-- becomes a struct as that struct.
local function fitInput(member: Member, options: Options): Fit.Input
	local useTuple = usesTuple(member, options)
	return {
		Kind = member.Kind,
		Delivery = member.Delivery,
		Tuple = useTuple,
		Args = if useTuple then member.Args else nil,
		Payload = if useTuple
			then nil
			elseif member.Tuple then tupleStruct(member, (argNames(member)))
			else member.Payload,
		Response = member.Response,
	}
end

local CONSTRUCTOR: { [string]: string } = {
	ToServer = "ToServer",
	ToClient = "ToClient",
	Duplex = "Duplex",
	Call = "Call",
	CallClient = "CallClient",
}

-- Member declarations ---------------------------------------------------------

local function clientReachable(kind: string): boolean
	return kind == "ToServer" or kind == "Duplex" or kind == "Call"
end

local function rateLimit(member: Member, plan: Fit.Plan): string
	local limit = if plan.Upload
		then "Upload"
		else member.RateLimit or (if member.Kind == "Call" then "Rpc" else "Default")
	return if string.sub(limit, 1, 1) == "{" then limit else `"{limit}"`
end

local function optionsText(member: Member, plan: Fit.Plan): string
	local parts: { string } = {}
	local isCall = member.Kind == "Call" or member.Kind == "CallClient"
	if plan.Delivery == "Unreliable" and not isCall then
		table.insert(parts, `Delivery = "Unreliable"`)
	end
	if plan.Chunk then
		table.insert(parts, "Chunk = true")
	end
	if clientReachable(member.Kind) then
		table.insert(parts, `RateLimit = {rateLimit(member, plan)}`)
	end
	if isCall and member.Timeout then
		table.insert(parts, `Timeout = {number(member.Timeout)}`)
	end
	if plan.AllowUnknown then
		table.insert(parts, "AllowUnknown = true")
	end
	if #parts == 0 then
		return ""
	end
	return `\{ {table.concat(parts, ", ")} }`
end

-- Writes one member declaration, possibly over several lines, and appends notes to the
-- report.
local function memberText(
	member: Member,
	aliases: { [string]: Node },
	aliasNotes: { [Member]: { string } },
	options: Options,
	indent: string,
	report: { string }
): string
	local kind = member.Kind
	local full = table.concat(member.Namespace, ".") .. (if #member.Namespace > 0 then "." else "") .. member.Name
	local inner = indent
	local useTuple = usesTuple(member, options)
	local names, found = argNames(member)
	if member.Tuple and not found and #(member.Args or {}) > 0 then
		table.insert(
			report,
			`- [ ] **{full}**: no handler parameter names found; the arguments are called {table.concat(names, ", ")}. Rename them.`
		)
	end
	if member.Tuple and (kind == "Duplex" or kind == "CallClient") and not options.Struct then
		table.insert(
			report,
			`- [ ] **{full}**: {kind} has no tuple form, so the positional arguments became struct fields ({table.concat(
				names,
				", "
			)}); update its call sites to pass a table.`
		)
	end
	if member.Tuple and not options.Struct and not useTuple and kind ~= "Duplex" and kind ~= "CallClient" then
		table.insert(
			report,
			`- [ ] **{full}**: {#(member.Args or {})} positional arguments are more than the tuple form takes ({tupleMax(
				kind
			)}), so they became struct fields ({table.concat(names, ", ")}); update its call sites to pass a table.`
		)
	end
	if member.Tuple and options.Struct then
		table.insert(
			report,
			`- [ ] **{full}**: emitted as a struct ({table.concat(names, ", ")}); update call sites, e.g. \`Fire(a, b)\` -> \`Fire(\{ {names[1] or "a"} = a, ... })\`.`
		)
	end
	local plan = Fit.Member(fitInput(member, options), aliases)
	if clientReachable(kind) then
		table.insert(
			report,
			`- [ ] **{full}**: client-reachable: confirm RateLimit {rateLimit(member, plan)} and add a Guard or server authority.`
		)
	end
	for _, note in member.Notes do
		table.insert(report, `- [ ] **{full}**: {note}`)
	end
	for _, list in { aliasNotes[member] or {}, plan.Notes } do
		for _, note in list do
			table.insert(report, `- [ ] **{full}**: {note}`)
		end
	end

	local args = plan.Args or {}
	local function signature(): string
		local params: { string } = {}
		for i, arg in args do
			table.insert(params, `{names[i]}: {TypeText.Luau(resolve(arg, aliases), "Out", inner)}`)
		end
		return `function({table.concat(params, ", ")}) end`
	end
	local function codecList(): { string }
		local list: { string } = {}
		for _, arg in args do
			local text = Emit.Expr(arg, inner)
			-- The curried form needs a codec for each argument. A struct table alone
			-- cannot supply its type.
			local target: Node? = arg
			while target and target.Kind == "Named" do
				target = aliases[(target :: any).Name]
			end
			table.insert(list, if target and target.Kind == "Struct" then `t.Struct({text})` else text)
		end
		return list
	end
	local opts = optionsText(member, plan)
	local optsArg = if opts == "" then "" else ", " .. opts

	if kind == "Call" or kind == "CallClient" then
		local response = Emit.Expr(plan.Response or { Kind = "None" }, inner)
		if useTuple then
			local codecs = codecList()
			table.insert(codecs, 1, response)
			return `{key(member.Name)} = Net.CallArgs({signature()}{optsArg})({table.concat(codecs, ", ")}),`
		end
		local request = Emit.Expr(plan.Payload or { Kind = "None" }, inner)
		return `{key(member.Name)} = Net.{CONSTRUCTOR[kind]}({request}, {response}{optsArg}),`
	end
	if useTuple then
		return `{key(member.Name)} = Net.{CONSTRUCTOR[kind]}Args({signature()}{optsArg})({table.concat(
			codecList(),
			", "
		)}),`
	end
	local payload = Emit.Expr(plan.Payload or { Kind = "None" }, inner)
	return `{key(member.Name)} = Net.{CONSTRUCTOR[kind]}({payload}{optsArg}),`
end

-- Namespaces and module output ------------------------------------------------

type Tree = { Order: { string }, Children: { [string]: Tree }, Members: { [string]: Member } }

local function newTree(): Tree
	return { Order = {}, Children = {}, Members = {} }
end

local function render(
	tree: Tree,
	aliases: { [string]: Node },
	aliasNotes: { [Member]: { string } },
	options: Options,
	indent: string,
	report: { string }
): { string }
	local lines: { string } = {}
	for _, name in tree.Order do
		local member = tree.Members[name]
		if member then
			table.insert(lines, indent .. memberText(member, aliases, aliasNotes, options, indent, report))
		else
			table.insert(lines, `{indent}{key(name)} = \{`)
			for _, line in render(tree.Children[name], aliases, aliasNotes, options, indent .. "\t", report) do
				table.insert(lines, line)
			end
			table.insert(lines, indent .. "},")
		end
	end
	return lines
end

export type Output = { Source: string, Report: string }

--- Returns the define module source and its Markdown migration report.
function Emit.Module(source: Module, options: Options?): Output
	local opts: Options = options or {}
	local module = table.clone(source)
	module.Notes = table.clone(source.Notes)
	module.Name = validName(source.Name)
	if module.Name ~= source.Name then
		table.insert(
			module.Notes,
			`the define name {TypeText.Quote(source.Name)} became {TypeText.Quote(module.Name)}: Net.Define names have no '.' and do not start with '__'.`
		)
	end
	local declared: { [string]: Node } = {}
	for _, alias in module.Aliases do
		declared[alias.Name] = alias.Node
	end
	local aliases: { [string]: Node } = {}
	for _, alias in module.Aliases do
		local hits = {}
		aliases[alias.Name] = settleEmpty(alias.Node, false, declared, hits)
		local note = emptyNote(hits)
		if note ~= nil then
			table.insert(module.Notes, `{alias.Name}: {note}`)
		end
	end
	-- Valid names are taken first, so that the replacement for a name starting with __
	-- cannot take one of them.
	local taken: { [string]: boolean } = {}
	for _, member in source.Members do
		taken[table.concat(member.Namespace, ".") .. "." .. member.Name] = true
	end
	module.Members = {}
	for _, original in source.Members do
		local member = table.clone(original)
		member.Notes = table.clone(original.Notes)
		local hits = {}
		if member.Payload ~= nil then
			member.Payload = settleEmpty(member.Payload, false, declared, hits)
		end
		if member.Response ~= nil then
			member.Response = settleEmpty(member.Response, false, declared, hits)
		end
		if member.Args ~= nil then
			local args = {}
			for i, arg in member.Args do
				args[i] = settleEmpty(arg, false, declared, hits)
			end
			member.Args = args
		end
		local note = emptyNote(hits)
		if note ~= nil then
			table.insert(member.Notes, note)
		end
		local namespace = {}
		for i, segment in member.Namespace do
			namespace[i] = validName(segment)
		end
		member.Namespace = namespace
		local name = validName(member.Name)
		if name ~= member.Name then
			local prefix = table.concat(namespace, ".") .. "."
			while taken[prefix .. name] do
				name ..= "_"
			end
			taken[prefix .. name] = true
		end
		if name ~= member.Name or table.concat(namespace, ".") ~= table.concat(original.Namespace, ".") then
			table.insert(
				member.Notes,
				`renamed from {TypeText.Quote(
					table.concat(original.Namespace, ".")
						.. (if #original.Namespace > 0 then "." else "")
						.. original.Name
				)}: Signet names do not start with '__'; update its call sites.`
			)
		end
		member.Name = name
		table.insert(module.Members, member)
	end
	local tree = newTree()
	for _, member in module.Members do
		local node = tree
		for _, segment in member.Namespace do
			local child = node.Children[segment]
			if child == nil then
				child = newTree()
				node.Children[segment] = child
				table.insert(node.Order, segment)
			end
			node = child
		end
		if node.Members[member.Name] or node.Children[member.Name] then
			error(`Signet: {module.Name} defines "{member.Name}" twice`, 0)
		end
		node.Members[member.Name] = member
		table.insert(node.Order, member.Name)
	end

	-- Shared aliases are fitted first, so that every member sees the bounds of the most
	-- restrictive use.
	local aliasNotes: { [Member]: { string } } = {}
	for _, member in module.Members do
		aliasNotes[member] = Fit.Member(fitInput(member, opts), aliases, true).AliasNotes
	end
	local report: { string } = {}
	local body = render(tree, aliases, aliasNotes, opts, "\t", report)
	local signet = opts.SignetPath or "ReplicatedStorage.Packages.Signet"
	local lines: { string } = {
		"--!strict",
		`-- Converted by \`signet convert --from {module.From}\` from {module.Source}.`,
		`-- Review {module.Name}.migration.md before shipping: every client-reachable definition needs a`,
		"-- confirmed RateLimit and a Guard or server authority.",
		'local ReplicatedStorage = game:GetService("ReplicatedStorage")',
		`local Net = require({signet})`,
		"local t = Net.T",
		"",
	}
	for _, alias in module.Aliases do
		table.insert(lines, `local {alias.Name} = {Emit.Expr(aliases[alias.Name], "")}`)
	end
	if #module.Aliases > 0 then
		table.insert(lines, "")
	end
	table.insert(lines, `return Net.Define({TypeText.Quote(module.Name)}, \{`)
	for _, line in body do
		table.insert(lines, line)
	end
	table.insert(lines, "})")
	table.insert(lines, "")

	local reportLines: { string } = {
		`# Migration report: {module.Name}`,
		"",
		`Converted by \`signet convert --from {module.From}\` from \`{module.Source}\`. Work through every box before`,
		"shipping. Signet and the old library can run side by side while you rewrite the call sites event by event.",
		"",
		"Rate-limit presets (per player, per definition): Default 60/s burst 120, Input 60/s burst 300,",
		"Action 10/s burst 20, Economy 2/s burst 4, Chat 2/s burst 5, Upload 1/s burst 4, Rpc 20/s burst 40.",
		"",
	}
	if #module.Notes > 0 then
		table.insert(reportLines, "## Module")
		table.insert(reportLines, "")
		for _, note in module.Notes do
			table.insert(reportLines, `- [ ] {note}`)
		end
		table.insert(reportLines, "")
	end
	table.insert(reportLines, "## Definitions")
	table.insert(reportLines, "")
	if #report == 0 then
		table.insert(reportLines, "Nothing to review.")
	end
	for _, line in report do
		table.insert(reportLines, line)
	end
	table.insert(reportLines, "")
	return { Source = table.concat(lines, "\n"), Report = table.concat(reportLines, "\n") }
end

return Emit
