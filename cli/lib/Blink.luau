--!strict
-- Parses Blink definitions for `signet convert --from blink`.

local Emit = require("./Emit")
local Model = require("./Model")
local Scan = require("./Scan")

type Node = Model.Node

local Blink = {}

type TokenKind = "Name" | "Number" | "String" | "Punct" | "End"
type Token = { Kind: TokenKind, Text: string, Line: number }

local function newToken(kind: TokenKind, text: string, line: number): Token
	return { Kind = kind, Text = text, Line = line }
end

local PUNCT = { "..", ".", "{", "}", "(", ")", "[", "]", ":", ",", "?", "=", "<", ">", ";" }

local function lex(source: string, file: string): { Token }
	local tokens: { Token } = {}
	local i, n, line = 1, #source, 1
	while i <= n do
		local c = string.sub(source, i, i)
		local nextChar = string.sub(source, i + 1, i + 1)
		if c == "\n" then
			line += 1
			i += 1
		elseif string.match(c, "^%s$") then
			i += 1
		elseif string.sub(source, i, i + 1) == "--" then
			local eqs = string.match(source, "^%[(=*)%[", i + 2)
			if eqs then
				local closer = "]" .. eqs .. "]"
				local _, finish = string.find(source, closer, i + 4 + #eqs, true)
				local stop = finish or n
				for _ in string.gmatch(string.sub(source, i, stop), "\n") do
					line += 1
				end
				i = stop + 1
			else
				local newline = string.find(source, "\n", i, true)
				i = newline or n + 1
			end
		elseif c == '"' then
			local j = string.find(source, '"', i + 1, true)
			if not j then
				error(`Signet: {file}:{line}: unterminated string`, 0)
			end
			table.insert(tokens, newToken("String", string.sub(source, i + 1, j - 1), line))
			i = j + 1
		elseif string.match(c, "^[%a_]$") then
			local word = string.match(source, "^[%a_][%w_]*", i) :: string
			table.insert(tokens, newToken("Name", word, line))
			i += #word
		elseif
			string.match(c, "^%d$")
			or (c == "-" and string.match(nextChar, "^[%d%.]$"))
			or (c == "." and string.match(nextChar, "^%d$") and string.sub(source, i - 1, i - 1) ~= ".")
		then
			-- Blink accepts a leading decimal point. Two dots end the number, so
			-- (.5..1) is a range.
			local num = string.match(source, "^%-?%d*", i) :: string
			local j = i + #num
			local fraction = string.match(source, "^%.%d+", j)
			if fraction then
				num ..= fraction
				j += #fraction
			end
			local exponent = string.match(source, "^[eE][%+%-]?%d+", j)
			if exponent then
				num ..= exponent
				j += #exponent
			end
			if tonumber(num) == nil then
				error(`Signet: {file}:{line}: malformed number '{num}'`, 0)
			end
			table.insert(tokens, newToken("Number", num, line))
			i = j
		else
			local matched = false
			for _, p in PUNCT do
				if string.sub(source, i, i + #p - 1) == p then
					table.insert(tokens, newToken("Punct", p, line))
					i += #p
					matched = true
					break
				end
			end
			if not matched then
				error(`Signet: {file}:{line}: unexpected character '{c}'`, 0)
			end
		end
	end
	table.insert(tokens, newToken("End", "<end of file>", line))
	return tokens
end

-- A generic body keeps parameters as nodes such as { Kind = "Param", Name = "T" } until
-- a use binds them.
type Template = { Params: { string }, Node: Node }

-- Each scoped Blink name refers to an emitted local or a generic template.
type Declared = { Local: string?, Template: Template? }

type Parser = {
	Tokens: { Token },
	Pos: number,
	File: string,
	Aliases: { { Name: string, Node: Node } },
	AliasNodes: { [string]: Node }, -- nodes by emitted local name for struct merges
	Declared: { [string]: Declared },
	Params: { [string]: boolean }?, -- current generic parameters
	Members: { Emit.Member },
	Notes: { string },
	Scope: { string },
	Sources: { string },
	Single: { string }, -- events sharing one note about SingleSync and SingleAsync
}

local function peek(p: Parser, offset: number?): Token
	return p.Tokens[p.Pos + (offset or 0)] or p.Tokens[#p.Tokens]
end

local function fail(p: Parser, message: string): never
	error(`Signet: {p.File}:{peek(p).Line}: {message}`, 0)
end

local function take(p: Parser): Token
	local token = peek(p)
	p.Pos += 1
	return token
end

local function accept(p: Parser, text: string): boolean
	local token = peek(p)
	if (token.Kind == "Punct" or token.Kind == "Name") and token.Text == text then
		p.Pos += 1
		return true
	end
	return false
end

local function expect(p: Parser, text: string): Token
	local token = peek(p)
	if (token.Kind == "Punct" or token.Kind == "Name") and token.Text == text then
		p.Pos += 1
		return token
	end
	return fail(p, `expected '{text}', got '{token.Text}'`)
end

local function name(p: Parser): string
	local token = take(p)
	if token.Kind ~= "Name" then
		fail(p, `expected a name, got '{token.Text}'`)
	end
	return token.Text
end

local function numberToken(p: Parser): number
	local token = take(p)
	if token.Kind ~= "Number" then
		fail(p, `expected a number, got '{token.Text}'`)
	end
	return tonumber(token.Text) :: number
end

-- Reads a range after the type name. Either end can be missing, and a single number
-- sets both ends.
local function range(p: Parser): (number?, number?)
	local low: number? = nil
	local high: number? = nil
	if peek(p).Kind == "Number" then
		low = numberToken(p)
	end
	if accept(p, "..") then
		if peek(p).Kind == "Number" then
			high = numberToken(p)
		end
	else
		high = low -- exact length or value
	end
	return low, high
end

local INTS: { [string]: { Kind: string, Min: number, Max: number } } = {
	u8 = { Kind = "U8", Min = 0, Max = 255 },
	u16 = { Kind = "U16", Min = 0, Max = 65535 },
	u32 = { Kind = "U32", Min = 0, Max = 4294967295 },
	i8 = { Kind = "I8", Min = -128, Max = 127 },
	i16 = { Kind = "I16", Min = -32768, Max = 32767 },
	i32 = { Kind = "I32", Min = -2147483648, Max = 2147483647 },
}

local FLOATS: { [string]: string } = { f16 = "F16", f32 = "F32", f64 = "F64" }

local parseType: (p: Parser, notes: { string }) -> Node
local parseStructBody: (p: Parser, notes: { string }) -> Node
local primitive: (p: Parser, word: string, notes: { string }) -> Node

local function sortedStruct(fields: { [string]: Node }): Node
	local order: { string } = {}
	for key in fields do
		table.insert(order, key)
	end
	table.sort(order)
	return { Kind = "Struct", Fields = fields, FieldOrder = order }
end

-- Numeric bounds --------------------------------------------------------------

-- Reads a number with optional bounds, whether alone, in a vector or in a CFrame.
local function numeric(p: Parser, word: string, ranged: boolean, low: number?, high: number?, notes: { string }): Node
	local int = INTS[word]
	if int then
		if ranged then
			return { Kind = "Int", Min = low or int.Min, Max = high or int.Max }
		end
		return { Kind = int.Kind }
	end
	local float = FLOATS[word]
	if float == nil then
		return fail(p, `'{word}' is not a number type`)
	end
	if ranged then
		if float == "F32" and low and high then
			return Emit.FloatRange(low, high, notes)
		end
		table.insert(notes, `{word} range check dropped (Signet ranges are f32: t.Float(min, max[, step])); review.`)
	end
	return { Kind = float }
end

-- Blink limits the magnitude of a vector. Giving each component that upper limit admits
-- every valid source vector.
local function magnitude(p: Parser, word: string, low: number?, high: number?, notes: { string }): Node
	local node: Node = numeric(p, word, false, nil, nil, notes)
	local int = INTS[word]
	if high ~= nil and high >= 0 then
		if int then
			local bound = math.floor(high)
			local min, max = math.max(int.Min, 0 - bound), math.min(int.Max, bound)
			if min ~= int.Min or max ~= int.Max then
				node = { Kind = "Int", Min = min, Max = max } :: Node
			end
		elseif word == "f32" then
			node = Emit.FloatRange(0 - high, high, {})
		end
	end
	local spelled = `{if low then low else ""}..{if high then high else ""}`
	local each = if node.Kind == "Int" or node.Kind == "Float"
		then `Signet checks each component in [{node.Min}, {node.Max}]`
		else "Signet has no magnitude check"
	table.insert(notes, `vector({spelled}) bounds the magnitude in Blink; {each}: check the magnitude in a Guard.`)
	return node
end

local function optionalRange(p: Parser): (boolean, number?, number?)
	if peek(p).Text == "(" and (peek(p, 1).Kind == "Number" or peek(p, 1).Text == "..") then
		take(p)
		local low, high = range(p)
		expect(p, ")")
		return true, low, high
	end
	return false, nil, nil
end

function parseStructBody(p: Parser, notes: { string }): Node
	expect(p, "{")
	local fields: { [string]: Node } = {}
	while not accept(p, "}") do
		if accept(p, "..") then
			-- The ..Base syntax includes the fields of a declared struct.
			local merged = primitive(p, name(p), notes)
			if merged.Kind == "Named" then
				merged = p.AliasNodes[(merged :: any).Name] or merged
			end
			if merged.Kind ~= "Struct" then
				fail(p, "only a struct can be merged with '..'")
			end
			for field, node in merged.Fields or {} do
				if fields[field] then
					fail(p, `field '{field}' declared twice`)
				end
				fields[field] = node
			end
		else
			local field = name(p)
			expect(p, ":")
			if fields[field] then
				fail(p, `field '{field}' declared twice`)
			end
			fields[field] = parseType(p, notes)
		end
		if not accept(p, ",") then
			expect(p, "}")
			break
		end
	end
	return sortedStruct(fields)
end

local function parseEnumList(p: Parser): { string }
	expect(p, "{")
	local values: { string } = {}
	while not accept(p, "}") do
		table.insert(values, name(p))
		if not accept(p, ",") then
			expect(p, "}")
			break
		end
	end
	return values
end

-- Blink represents set { A, B } as named flags { A: boolean, B: boolean }.
local function parseSet(p: Parser, notes: { string }): Node
	local fields: { [string]: Node } = {}
	for _, flag in parseEnumList(p) do
		fields[flag] = { Kind = "Bool" }
	end
	table.insert(
		notes,
		"set became a struct of t.Bool (Blink's value type): send every flag, true or false (Blink read a missing flag as false)."
	)
	return sortedStruct(fields)
end

-- An enum can list names or use a tag field and a struct for each case.
local function parseEnum(p: Parser, notes: { string }): Node
	if peek(p).Kind == "String" then
		local tag = take(p).Text
		expect(p, "{")
		local cases: { [string]: Node } = {}
		local order: { string } = {}
		while not accept(p, "}") do
			local case = name(p)
			local body: Node = if peek(p).Text == "{" then parseStructBody(p, notes) else { Kind = "None" }
			cases[case] = if body.Kind == "Struct" and #(body.FieldOrder or {}) == 0 then { Kind = "None" } else body
			table.insert(order, case)
			if not accept(p, ",") then
				expect(p, "}")
				break
			end
		end
		table.sort(order)
		table.insert(
			notes,
			`tagged enum (tag field "{tag}") became t.Variant: values are \{ Type = "Case", Value = \{ ... } } instead of Blink's flat \{ {tag} = "Case", ... }; update readers and writers.`
		)
		return { Kind = "Variant", Cases = cases, CaseOrder = order }
	end
	local values = parseEnumList(p)
	return { Kind = "Enum", Values = values }
end

local function parseMap(p: Parser, notes: { string }): Node
	expect(p, "{")
	expect(p, "[")
	local key = parseType(p, notes)
	expect(p, "]")
	expect(p, ":")
	local value = parseType(p, notes)
	expect(p, "}")
	table.insert(notes, "map has no size bound in Blink; Signet defaults to 64 entries (t.Map(K, V, max) to raise it).")
	return { Kind = "Map", Key = key, Value = value }
end

-- Scoped names and templates --------------------------------------------------

local function resolveName(p: Parser, raw: string): Declared?
	-- The innermost scope comes first, then each one around it, up to the global names.
	for depth = #p.Scope, 0, -1 do
		local prefix = table.concat(p.Scope, ".", 1, depth)
		local full = if prefix == "" then raw else prefix .. "." .. raw
		local declared = p.Declared[full]
		if declared then
			return declared
		end
	end
	return nil
end

-- Copies the template body recursively and binds its parameters.
local function instantiate(node: Node, bindings: { [string]: Node }): Node
	if node.Kind == "Param" then
		return bindings[(node :: any).Name]
	end
	local copy = table.clone(node) :: any
	for _, field in { "Inner", "Item", "Key", "Value", "Component", "Position", "A", "B", "Ok", "Err" } do
		if copy[field] then
			copy[field] = instantiate(copy[field], bindings)
		end
	end
	for _, field in { "Fields", "Cases" } do
		if copy[field] then
			local children = {}
			for key, child in copy[field] do
				children[key] = instantiate(child, bindings)
			end
			copy[field] = children
		end
	end
	return copy
end

-- Resolves a template parameter or a declared type, including scoped names such as A.B
-- and generic uses such as A<T, U>.
local function reference(p: Parser, word: string, notes: { string }): Node
	local full: string = word
	while peek(p).Text == "." do
		take(p)
		full ..= "." .. name(p)
	end
	if p.Params and p.Params[full] then
		return ({ Kind = "Param", Name = full } :: any) :: Node
	end
	local declared = resolveName(p, full)
	if declared == nil then
		return fail(p, `unknown type '{full}'`)
	end
	local template = declared.Template
	if accept(p, "<") then
		local args: { Node } = {}
		repeat
			table.insert(args, parseType(p, notes))
		until not accept(p, ",")
		expect(p, ">")
		if template == nil then
			return fail(p, `'{full}' is not generic`)
		elseif #args ~= #template.Params then
			return fail(p, `'{full}' takes {#template.Params} type argument(s), got {#args}`)
		end
		local bindings: { [string]: Node } = {}
		for i, param in template.Params do
			bindings[param] = args[i]
		end
		return instantiate(template.Node, bindings)
	elseif template then
		return fail(p, `'{full}' is generic: give its type arguments ({full}<...>)`)
	end
	return ({ Kind = "Named", Name = declared.Local } :: any) :: Node
end

function primitive(p: Parser, word: string, notes: { string }): Node
	if INTS[word] or FLOATS[word] then
		local ranged, low, high = optionalRange(p)
		return numeric(p, word, ranged, low, high, notes)
	end
	if word == "boolean" then
		return { Kind = "Bool" }
	elseif word == "string" or word == "buffer" then
		local maxLength: number? = nil
		local minLength: number? = nil
		if accept(p, "(") then
			local low, high = range(p)
			expect(p, ")")
			maxLength = high
			if low and low > 0 then
				minLength = low -- exact lengths also need Min
			end
		end
		if maxLength == nil then
			table.insert(
				notes,
				`{word} has no max; Signet uses {if word == "string" then "256 B" else "1024 B"} (client-reachable fields warn in Studio).`
			)
		elseif maxLength > 65536 then
			table.insert(
				notes,
				`{word}(..{maxLength}) exceeds the 64 KB client-to-server cap; Net.Define rejects it client-reachable.`
			)
		end
		return { Kind = if word == "string" then "String" else "Buffer", MaxLength = maxLength, MinLength = minLength }
	elseif word == "vector" then
		-- A vector can have a component type, a range or both. vector<T> and the older
		-- spelling vector(T), from before 0.18, are both read.
		local component = "f32"
		if accept(p, "<") then
			component = name(p)
			expect(p, ">")
		elseif peek(p).Text == "(" and peek(p, 1).Kind == "Name" then
			take(p)
			component = name(p)
			expect(p, ")")
		end
		local ranged, low, high = optionalRange(p)
		local node = if ranged
			then magnitude(p, component, low, high, notes)
			else numeric(p, component, false, nil, nil, notes)
		return { Kind = "Vector3", Component = if node.Kind == "F32" then nil else node }
	elseif word == "CFrame" then
		local rotation, position = "f32", "f32"
		if accept(p, "<") then
			rotation = name(p)
			position = if accept(p, ",") then name(p) else rotation
			expect(p, ">")
		end
		local node: Node = { Kind = "CFrame" }
		local positionNode = numeric(p, position, false, nil, nil, notes)
		numeric(p, rotation, false, nil, nil, notes)
		if positionNode.Kind ~= "F32" and rotation ~= "f64" then
			node.Position = positionNode
		end
		if rotation == "f16" then
			node.Rotation = "Quat"
			node.Bits = 10
			table.insert(notes, "CFrame: f16 orientation angles became a 10-bit quaternion (at most 0.27 degrees off).")
		elseif rotation == "f64" then
			node.Rotation = "Exact"
			if position == "f64" then
				table.insert(
					notes,
					'CFrame: f64 became t.CFrame({ Rotation = "Exact" }) (48 B, f32 like every Roblox CFrame), so no value changes.'
				)
			elseif position ~= "f32" then
				table.insert(
					notes,
					`CFrame: Rotation "Exact" keeps a full f32 position, so the {position} position became f32.`
				)
			end
		elseif rotation == "f32" then
			table.insert(
				notes,
				'CFrame: Signet\'s default t.CFrame() quantizes rotation (13-19 B); use t.CFrame({ Rotation = "Exact" }) for exact values.'
			)
		else
			table.insert(
				notes,
				`CFrame: Blink writes {rotation} orientation angles as truncated radians; Signet's default rotation keeps them (13-19 B).`
			)
		end
		return node
	elseif word == "AlignedCFrame" then
		return { Kind = "CFrame", Rotation = "Aligned" }
	elseif word == "Color3" then
		return { Kind = "Color3" }
	elseif word == "DateTime" or word == "DateTimeMillis" then
		return { Kind = "DateTime" }
	elseif word == "BrickColor" then
		return { Kind = "BrickColor" }
	elseif word == "Instance" then
		if accept(p, "(") then
			local class = name(p)
			expect(p, ")")
			return if class == "Player" then { Kind = "Player" } else { Kind = "Instance", ClassName = class }
		end
		return { Kind = "AnyInstance" }
	elseif word == "unknown" then
		table.insert(
			notes,
			"unknown became t.Unknown(): it carries nil, booleans, numbers, strings, buffers, Vector3 and tables of them, not Instances or other datatypes (Blink's unknown did)."
		)
		return { Kind = "Unknown" }
	elseif word == "enum" then
		return parseEnum(p, notes)
	elseif word == "struct" then
		return parseStructBody(p, notes)
	elseif word == "map" then
		return parseMap(p, notes)
	elseif word == "set" then
		return parseSet(p, notes)
	end
	return reference(p, word, notes)
end

function parseType(p: Parser, notes: { string }): Node
	local node: Node = primitive(p, name(p), notes)
	while true do
		if accept(p, "?") then
			node = { Kind = "Optional", Inner = node } :: Node
		elseif peek(p).Text == "[" then
			take(p)
			local maxLength: number? = nil
			local minLength: number? = nil
			if not accept(p, "]") then
				local low, high = range(p)
				expect(p, "]")
				maxLength = high
				if low and low > 0 then
					minLength = low -- Min keeps a fixed length exact
				end
			end
			if maxLength == nil then
				table.insert(notes, "array has no max; Signet defaults to 256 elements (t.Array(T, max) to change it).")
			end
			node = { Kind = "Array", Item = node, MaxLength = maxLength, MinLength = minLength } :: Node
		else
			break
		end
	end
	return node
end

-- Payloads and declarations ---------------------------------------------------

-- Data and Return can each be a type or a parenthesised tuple.
local function parsePayload(p: Parser, notes: { string }): (Node?, { Node }?)
	if accept(p, "(") then
		local args: { Node } = {}
		while not accept(p, ")") do
			table.insert(args, parseType(p, notes))
			if not accept(p, ",") then
				expect(p, ")")
				break
			end
		end
		if #args == 1 then
			return args[1], nil
		end
		return nil, args
	end
	return parseType(p, notes), nil
end

local LOCAL_RESERVED: { [string]: true } = { t = true, Net = true, ReplicatedStorage = true, game = true }

local function declare(p: Parser, blinkName: string, node: Node, params: { string }?)
	local full = if #p.Scope > 0 then table.concat(p.Scope, ".") .. "." .. blinkName else blinkName
	if p.Declared[full] then
		fail(p, `'{full}' is declared twice`)
	end
	if params then
		p.Declared[full] = { Template = { Params = params, Node = node } }
		return
	end
	local localName = string.gsub(full, "%.", "_")
	if LOCAL_RESERVED[localName] then
		localName ..= "Type"
	end
	p.Declared[full] = { Local = localName }
	p.AliasNodes[localName] = node
	table.insert(p.Aliases, { Name = localName, Node = node })
end

-- Parameters such as `<T, U>` after a declaration name are in scope while the body
-- parses.
local function generic(p: Parser, body: () -> Node): (Node, { string }?)
	if not accept(p, "<") then
		return body(), nil
	end
	local params: { string } = {}
	local set: { [string]: boolean } = {}
	repeat
		local param = name(p)
		table.insert(params, param)
		set[param] = true
	until not accept(p, ",")
	expect(p, ">")
	local outer = p.Params
	p.Params = set
	local node = body()
	p.Params = outer
	return node, params
end

local function handlerNames(p: Parser, member: string, arity: number): { string }?
	if arity == 0 then
		return nil
	end
	-- Pascal casing generates .On and both Camel and Snake generate .on.
	local names = Scan.CallbackParams(p.Sources, "%." .. Scan.Escape(member) .. "%.[Oo]n%s*%(%s*")
	if names == nil then
		return nil
	end
	if #names == arity + 1 then
		table.remove(names, 1) -- the server's player parameter
	end
	return if #names == arity then names else nil
end

local function fieldsBlock(p: Parser): { [string]: { Value: string?, Data: Node?, Args: { Node }? } }
	expect(p, "{")
	local fields: { [string]: { Value: string?, Data: Node?, Args: { Node }? } } = {}
	local notes: { string } = {}
	while not accept(p, "}") do
		local key = name(p)
		expect(p, ":")
		if key == "Data" or key == "Return" then
			local single, args = parsePayload(p, notes)
			fields[key] = { Data = single, Args = args }
		else
			local token = take(p)
			fields[key] = { Value = token.Text }
		end
		if not accept(p, ",") then
			expect(p, "}")
			break
		end
	end
	fields.__Notes = { Value = table.concat(notes, "\n") }
	return fields
end

local function splitNotes(text: string?): { string }
	local out: { string } = {}
	for line in string.gmatch(text or "", "[^\n]+") do
		table.insert(out, line)
	end
	return out
end

local function parseEvent(p: Parser)
	local eventName = name(p)
	local fields = fieldsBlock(p)
	local notes = splitNotes(fields.__Notes.Value)
	local from = fields.From and fields.From.Value or "Client"
	local kind: Model.MemberKind = if from == "Server" then "ToClient" else "ToServer"
	local delivery: "Reliable" | "Unreliable" = if fields.Type and fields.Type.Value == "Unreliable"
		then "Unreliable"
		else "Reliable"
	local call = fields.Call and fields.Call.Value
	if call == "Polling" then
		table.insert(notes, "Call: Polling: drain it with Net.Iter(face) in your system loop.")
	elseif call == "SingleSync" or call == "SingleAsync" then
		table.insert(p.Single, table.concat(p.Scope, ".") .. (if #p.Scope > 0 then "." else "") .. eventName)
	end
	local data = fields.Data
	local args = data and data.Args
	local member: Emit.Member = {
		Name = eventName,
		Namespace = table.clone(p.Scope),
		Kind = kind,
		Delivery = delivery,
		Tuple = args ~= nil,
		Args = args,
		ArgNames = if args then handlerNames(p, eventName, #args) else nil,
		Payload = data and data.Data,
		RateLimit = nil,
		Notes = notes,
	}
	table.insert(p.Members, member)
end

local function parseFunction(p: Parser)
	local fnName = name(p)
	local fields = fieldsBlock(p)
	local notes = splitNotes(fields.__Notes.Value)
	local yield = fields.Yield and fields.Yield.Value
	if yield == "Future" or yield == "Promise" then
		table.insert(
			notes,
			`Yield: {yield}: Signet's Invoke yields and returns the value; rewrite the call sites' {yield} handling (e.g. \`:Await()\`).`
		)
	end
	local data = fields.Data
	local args = data and data.Args
	local ret = fields.Return
	local response: Node = { Kind = "None" }
	if ret and ret.Data then
		response = ret.Data
	elseif ret and ret.Args then
		local values: { [string]: Node } = {}
		for i, node in ret.Args do
			values[`Value{i}`] = node
		end
		response = sortedStruct(values)
		table.insert(
			notes,
			`Return was a tuple; Signet responses are one value, so it became a struct \{ Value1, ... }.`
		)
	end
	local member: Emit.Member = {
		Name = fnName,
		Namespace = table.clone(p.Scope),
		Kind = "Call",
		Delivery = "Reliable",
		Tuple = args ~= nil,
		Args = args,
		ArgNames = if args then handlerNames(p, fnName, #args) else nil,
		Payload = data and data.Data,
		Response = response,
		RateLimit = nil,
		Notes = notes,
	}
	table.insert(p.Members, member)
end

local parseDeclarations: (p: Parser, closing: string?) -> ()

function parseDeclarations(p: Parser, closing: string?)
	while true do
		local token = peek(p)
		if token.Kind == "End" then
			if closing then
				fail(p, `expected '{closing}' before the end of the file`)
			end
			return
		end
		if closing and accept(p, closing) then
			return
		end
		local word = name(p)
		if word == "export" then
			word = name(p)
		end
		local notes: { string } = {}
		local declared: string? = nil
		if word == "option" then
			local key = name(p)
			expect(p, "=")
			take(p)
			if key == "Casing" or key == "ClientOutput" or key == "ServerOutput" or key == "TypesOutput" then
				continue
			end
			table.insert(p.Notes, `option {key} has no Signet equivalent and was ignored.`)
		elseif word == "type" then
			local typeName = name(p)
			declared = typeName
			expect(p, "=")
			declare(p, typeName, parseType(p, notes))
		elseif word == "struct" then
			local typeName = name(p)
			declared = typeName
			local node, params = generic(p, function(): Node
				return parseStructBody(p, notes)
			end)
			declare(p, typeName, node, params)
		elseif word == "enum" or word == "map" or word == "set" then
			local typeName = name(p)
			declared = typeName
			local node, params = generic(p, function(): Node
				expect(p, "=")
				if word == "enum" then
					return parseEnum(p, notes)
				elseif word == "map" then
					return parseMap(p, notes)
				end
				return parseSet(p, notes)
			end)
			declare(p, typeName, node, params)
		elseif word == "event" then
			parseEvent(p)
		elseif word == "function" then
			parseFunction(p)
		elseif word == "scope" then
			local scopeName = name(p)
			expect(p, "{")
			table.insert(p.Scope, scopeName)
			parseDeclarations(p, "}")
			table.remove(p.Scope)
		elseif word == "import" then
			fail(p, "import is not supported: convert the imported file and merge the result by hand")
		else
			fail(p, `unexpected '{word}'`)
		end
		for _, note in notes do
			table.insert(p.Notes, if declared then `**{declared}**: {note}` else note)
		end
	end
end

export type Options = {
	File: string?, -- shown in errors and the header ("Game.blink")
	Name: string?, -- the define name (default: the file's stem)
	Sources: { string }?, -- game source texts scanned for handler parameter names
}

--- Parses a Blink file into the module representation Emit uses.
function Blink.Parse(source: string, options: Options?): Emit.Module
	local file = if options and options.File then options.File else "input.blink"
	local defineName = if options and options.Name
		then options.Name
		else (string.match(file, "([^/\\]+)%.%w+$") or file)
	local p: Parser = {
		Tokens = lex(source, file),
		Pos = 1,
		File = file,
		Aliases = {},
		AliasNodes = {},
		Declared = {},
		Params = nil,
		Members = {},
		Notes = {},
		Scope = {},
		Sources = if options and options.Sources then options.Sources else {},
		Single = {},
	}
	parseDeclarations(p, nil)
	local single = p.Single
	if #single > 0 then
		local shown = table.concat(single, ", ", 1, math.min(#single, 8))
		if #single > 8 then
			shown ..= ", " .. tostring(#single - 8) .. " more"
		end
		table.insert(
			p.Notes,
			`SingleSync / SingleAsync events ({shown}) kept one listener, so a second On replaced the first; Signet's On adds a listener: disconnect the old one where your code calls On again.`
		)
	end
	return {
		Name = defineName,
		Source = file,
		From = "blink",
		Aliases = p.Aliases,
		Members = p.Members,
		Notes = p.Notes,
	}
end

return Blink
