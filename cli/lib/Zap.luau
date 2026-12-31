--!strict
-- Parses Zap definitions for `signet convert --from zap`.

local Emit = require("./Emit")
local Fit = require("./Fit")
local Model = require("./Model")
local Scan = require("./Scan")

type Node = Model.Node
type Aliases = { [string]: Node }

local Zap = {}

type TokenKind = "Name" | "Number" | "String" | "Punct" | "End"
type Token = { Kind: TokenKind, Text: string, Line: number }

local PUNCT = { "..", ".", "{", "}", "(", ")", "[", "]", ":", ",", "?", "=", "<", ">", ";" }

local function lex(source: string, file: string): { Token }
	local tokens: { Token } = {}
	local i, n, line = 1, #source, 1
	local function push(kind: TokenKind, text: string)
		table.insert(tokens, { Kind = kind, Text = text, Line = line })
	end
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
				local _, finish = string.find(source, "]" .. eqs .. "]", i + 4 + #eqs, true)
				local stop = finish or n
				for _ in string.gmatch(string.sub(source, i, stop), "\n") do
					line += 1
				end
				i = stop + 1
			else
				i = string.find(source, "\n", i, true) or n + 1
			end
		elseif c == '"' then
			local j = string.find(source, '"', i + 1, true)
			if not j then
				error(`Signet: {file}:{line}: unterminated string`, 0)
			end
			push("String", string.sub(source, i + 1, j - 1))
			i = j + 1
		elseif string.match(c, "^[%a_]$") then
			local word = string.match(source, "^[%a_][%w_]*", i) :: string
			push("Name", word)
			i += #word
		elseif
			string.match(c, "^%d$")
			or (c == "-" and string.match(nextChar, "^[%d%.]$"))
			or (c == "." and string.match(nextChar, "^%d$") and string.sub(source, i - 1, i - 1) ~= ".")
		then
			-- Two dots end a number, so "0..100" is a range.
			local num = string.match(source, "^%-?%d*", i) :: string
			local j = i + #num
			local fraction = string.match(source, "^%.%d+", j)
			if fraction then
				num ..= fraction
				j += #fraction
			end
			if tonumber(num) == nil then
				error(`Signet: {file}:{line}: malformed number '{num}'`, 0)
			end
			push("Number", num)
			i = j
		else
			local matched = false
			for _, p in PUNCT do
				if string.sub(source, i, i + #p - 1) == p then
					push("Punct", p)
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
	push("End", "<end of file>")
	return tokens
end

type Parser = {
	Tokens: { Token },
	Pos: number,
	File: string,
	Aliases: { { Name: string, Node: Node } },
	Declared: { [string]: string }, -- Zap type name -> emitted local name
	Members: { Emit.Member },
	Notes: { string },
	Sources: { string },
	Single: { string },
	Outputs: { string },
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

local function expect(p: Parser, text: string)
	if not accept(p, text) then
		fail(p, `expected '{text}', got '{peek(p).Text}'`)
	end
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

-- Reads bounds inside parentheses or brackets. Either end can be missing and a single
-- value sets both ends.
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

-- Reads a parenthesised range after a type name if present.
local function optionalRange(p: Parser): (boolean, number?, number?)
	if peek(p).Text == "(" and (peek(p, 1).Kind == "Number" or peek(p, 1).Text == "..") then
		take(p)
		local low, high = range(p)
		expect(p, ")")
		return true, low, high
	end
	return false, nil, nil
end

-- The widths are in bytes, as in Zap 0.6. A ranged Int or Float node keeps its original
-- width in `ZapWidth`.
local INTS: { [string]: { Kind: string, Min: number, Max: number, Width: number } } = {
	u8 = { Kind = "U8", Min = 0, Max = 255, Width = 1 },
	u16 = { Kind = "U16", Min = 0, Max = 65535, Width = 2 },
	u32 = { Kind = "U32", Min = 0, Max = 4294967295, Width = 4 },
	i8 = { Kind = "I8", Min = -128, Max = 127, Width = 1 },
	i16 = { Kind = "I16", Min = -32768, Max = 32767, Width = 2 },
	i32 = { Kind = "I32", Min = -2147483648, Max = 2147483647, Width = 4 },
}

local FLOATS: { [string]: { Kind: string, Width: number } } = {
	f32 = { Kind = "F32", Width = 4 },
	f64 = { Kind = "F64", Width = 8 },
}

-- Where Zap has no bound, the conversion starts with Signet's Const.DefaultMax. The
-- choice is marked, so that Fit can lower it to meet a budget.
local DEFAULT_MAX: { [string]: number } =
	{ String = 256, Buffer = 1024, Unknown = 1024, Array = 256, Map = 64, Set = 64 }

local function chosen(kind: string, extra: { [string]: any }?): Node
	local node: any = { Kind = kind, MaxLength = DEFAULT_MAX[kind], Chosen = true }
	for key, value in extra or {} do
		node[key] = value
	end
	return node
end

local function sortedStruct(fields: { [string]: Node }): Node
	local order: { string } = {}
	for key in fields do
		table.insert(order, key)
	end
	table.sort(order)
	return { Kind = "Struct", Fields = fields, FieldOrder = order }
end

local parseType: (p: Parser, notes: { string }) -> Node

-- Structs and containers ------------------------------------------------------

local function parseStructBody(p: Parser, notes: { string }): Node
	expect(p, "{")
	local fields: { [string]: Node } = {}
	while not accept(p, "}") do
		local field = name(p)
		expect(p, ":")
		if fields[field] then
			fail(p, `field '{field}' declared twice`)
		end
		fields[field] = parseType(p, notes)
		if not accept(p, ",") then
			expect(p, "}")
			break
		end
	end
	if next(fields) == nil then
		return { Kind = "Struct", Fields = {}, FieldOrder = {} }
	end
	return sortedStruct(fields)
end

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
			`tagged enum (tag field "{tag}") became t.Variant: values are \{ Type = "Case", Value = \{ ... } } instead of Zap's flat \{ {tag} = "Case", ... }; update readers and writers.`
		)
		return { Kind = "Variant", Cases = cases, CaseOrder = order }
	end
	expect(p, "{")
	local values: { string } = {}
	while not accept(p, "}") do
		table.insert(values, name(p))
		if not accept(p, ",") then
			expect(p, "}")
			break
		end
	end
	return { Kind = "Enum", Values = values }
end

-- A range such as "(..n)" after a map or set limits its entry count.
local function containerBound(p: Parser, what: string, notes: { string }): (number?, boolean)
	local ranged, _, high = optionalRange(p)
	if ranged and high then
		return high, false
	end
	table.insert(
		notes,
		`{what} has no size bound in Zap; Signet's default {DEFAULT_MAX.Map} entries is written out: raise it if you send more.`
	)
	return DEFAULT_MAX.Map, true
end

local function parseMap(p: Parser, notes: { string }): Node
	expect(p, "{")
	expect(p, "[")
	local key = parseType(p, notes)
	expect(p, "]")
	expect(p, ":")
	local value = parseType(p, notes)
	expect(p, "}")
	local max, invented = containerBound(p, "map", notes)
	return ({ Kind = "Map", Key = key, Value = value, MaxLength = max, Chosen = invented } :: any) :: Node
end

local function parseSet(p: Parser, notes: { string }): Node
	expect(p, "{")
	local key = parseType(p, notes)
	expect(p, "}")
	local max, invented = containerBound(p, "set", notes)
	return ({ Kind = "Set", Key = key, MaxLength = max, Chosen = invented } :: any) :: Node
end

-- Returns the maximum and then the minimum of a length range. An exact length needs
-- both.
local function lengthOf(p: Parser): (number?, number?)
	local ranged, low, high = optionalRange(p)
	if not ranged then
		return nil, nil
	end
	return high, if low and low > 0 then low else nil
end

local function stringType(p: Parser, notes: { string }): Node
	local variant = "string"
	if peek(p).Text == "." and peek(p, 1).Kind == "Name" then
		take(p)
		variant = "string." .. name(p)
		if variant ~= "string.utf8" and variant ~= "string.binary" then
			fail(p, `unknown string type '{variant}'`)
		end
	end
	local max, min = lengthOf(p)
	if max == nil then
		table.insert(
			notes,
			`{variant} has no max in Zap (a u16 length, up to 65,535 B); Signet's default {DEFAULT_MAX.String} B is written out (t.String({DEFAULT_MAX.String})): raise it if your values are longer.`
		)
		return chosen("String", { ZapSpan = 65535, MinLength = min })
	elseif variant == "string.utf8" then
		-- Zap's decoders allow up to four bytes per character.
		local bytes = 4 * max
		table.insert(
			notes,
			`string.utf8(..{max}) counts characters and Zap checks at most {bytes} bytes, so it became t.String({bytes}) (Signet counts bytes and checks UTF-8 on what clients send); lower it to {max} for ASCII text.`
		)
		-- Each character takes at least one byte, so the same minimum in bytes accepts
		-- every valid Zap string.
		return ({ Kind = "String", MaxLength = bytes, MinLength = min, Chosen = true, ZapSpan = bytes } :: any) :: Node
	end
	return { Kind = "String", MaxLength = max, MinLength = min }
end

-- Primitive types -------------------------------------------------------------

local function primitive(p: Parser, word: string, notes: { string }): Node
	local int, float = INTS[word], FLOATS[word]
	if int or float then
		local ranged, low, high = optionalRange(p)
		if int then
			if ranged then
				return (
					{ Kind = "Int", Min = low or int.Min, Max = high or int.Max, ZapWidth = int.Width } :: any
				) :: Node
			end
			return { Kind = int.Kind }
		end
		if ranged then
			if word == "f32" and low and high then
				return Emit.FloatRange(low, high, notes)
			end
			table.insert(
				notes,
				`{word} range check dropped (Signet ranges are f32: t.Float(min, max[, step])); check it in a Guard.`
			)
		end
		return { Kind = (float :: any).Kind }
	elseif word == "boolean" then
		return { Kind = "Bool" }
	elseif word == "string" then
		return stringType(p, notes)
	elseif word == "buffer" then
		local max, min = lengthOf(p)
		if max == nil then
			table.insert(
				notes,
				`buffer has no max in Zap (a u16 length); Signet's default {DEFAULT_MAX.Buffer} B is written out (t.Buffer({DEFAULT_MAX.Buffer})): raise it if your buffers are longer.`
			)
			return chosen("Buffer", { ZapSpan = 65535, MinLength = min })
		end
		return { Kind = "Buffer", MaxLength = max, MinLength = min }
	elseif word == "vector" or word == "Vector3" then
		if not accept(p, "(") then
			return { Kind = "Vector3" }
		end
		-- Zap 0.6.29 requires two or three numeric components, each with an optional
		-- range. A two-component vector sends x and y and reads z as zero. A single
		-- vector(T) is invalid.
		local parts: { Node } = {}
		local names: { string } = {}
		local zapWidth, low, high, float, wide = 0, math.huge, -math.huge, false, false
		repeat
			local component = name(p)
			local int, number = INTS[component], INTS[component] or FLOATS[component]
			if number == nil then
				fail(p, `'{component}' is not a number type`)
			end
			zapWidth += (number :: any).Width
			local part = primitive(p, component, notes)
			table.insert(parts, part)
			table.insert(names, component)
			if int then
				low, high = math.min(low, part.Min or int.Min), math.max(high, part.Max or int.Max)
				wide = wide or int.Width == 4
			else
				float, wide = true, wide or component == "f64"
			end
		until not accept(p, ",")
		expect(p, ")")
		if #parts < 2 or #parts > 3 then
			fail(p, `vector takes 2 or 3 number types (Zap 0.6: vector(x, y[, z])), got {#parts}`)
		end
		local first = parts[1]
		local same = #parts == 3
		for _, part in parts do
			same = same and part.Kind == first.Kind and part.Min == first.Min and part.Max == first.Max
		end
		local component: Node = first
		if not same then
			-- Signet's t.Vector3 uses one codec for all three components, so it must
			-- cover every range.
			component = if float
				then { Kind = if wide then "F64" else "F32" }
				else { Kind = "Int", Min = low, Max = high }
			for _, int in INTS do
				if not float and int.Min == low and int.Max == high then
					component = { Kind = int.Kind }
				end
			end
			local codec = if component.Kind == "Int" then `t.Int({low}, {high})` else `t.{component.Kind}`
			local z = if #parts == 2 then " (Zap sends x and y and reads z as 0; Signet sends z too)" else ""
			table.insert(
				notes,
				`vector({table.concat(names, ", ")}): Signet's t.Vector3 has one component codec for x, y and z, so it became t.Vector3({codec}){z}; each component's own type and range is not checked: check them in a Guard.`
			)
		end
		local node: any = {
			Kind = "Vector3",
			Component = if component.Kind == "F32" then nil else component,
			ZapWidth = zapWidth,
		}
		return node
	elseif word == "CFrame" then
		table.insert(
			notes,
			'CFrame: Signet\'s default t.CFrame() quantizes rotation (13-19 B, Zap 24 B); use t.CFrame({ Rotation = "Exact" }) for exact values.'
		)
		return { Kind = "CFrame" }
	elseif word == "AlignedCFrame" then
		return { Kind = "CFrame", Rotation = "Aligned" }
	elseif word == "Color3" then
		return { Kind = "Color3" }
	elseif word == "DateTime" or word == "DateTimeMillis" then
		return { Kind = "DateTime" }
	elseif word == "BrickColor" then
		return { Kind = "BrickColor" }
	elseif word == "Instance" then
		-- Zap 0.6 writes Instance.Class. The spelling Instance(Class) is read as well.
		local class: string? = nil
		if peek(p).Text == "." and peek(p, 1).Kind == "Name" then
			take(p)
			class = name(p)
		elseif accept(p, "(") then
			class = name(p)
			expect(p, ")")
		end
		if class then
			return if class == "Player" then { Kind = "Player" } else { Kind = "Instance", ClassName = class }
		end
		table.insert(notes, "Instance became t.AnyInstance: name the class (t.Instance.BasePart) so Signet checks IsA.")
		return { Kind = "AnyInstance" }
	elseif word == "unknown" then
		table.insert(
			notes,
			`unknown became t.Unknown({DEFAULT_MAX.Unknown}): it carries nil, booleans, numbers, strings, buffers, Vector3 and tables of them, not Instances or other datatypes (Zap's unknown did), at most {DEFAULT_MAX.Unknown} B in the payload (Zap sent it through the remote's instance list, which its byte count leaves out); prefer a typed schema.`
		)
		return chosen("Unknown")
	elseif word == "enum" then
		return parseEnum(p, notes)
	elseif word == "struct" then
		return parseStructBody(p, notes)
	elseif word == "map" then
		return parseMap(p, notes)
	elseif word == "set" then
		return parseSet(p, notes)
	end
	local localName = p.Declared[word]
	if localName == nil then
		return fail(p, `unknown type '{word}'`)
	end
	return ({ Kind = "Named", Name = localName } :: any) :: Node
end

function parseType(p: Parser, notes: { string }): Node
	local node: Node = primitive(p, name(p), notes)
	while true do
		if accept(p, "?") then
			if node.Kind == "Optional" then
				fail(p, "a type can be optional once")
			end
			node = { Kind = "Optional", Inner = node } :: Node
		elseif accept(p, "[") then
			local maxLength: number? = nil
			local invented = false
			local low: number? = nil
			if not accept(p, "]") then
				local high: number?
				low, high = range(p)
				expect(p, "]")
				maxLength = high
			end
			if maxLength == nil then
				invented = true
				maxLength = DEFAULT_MAX.Array
				table.insert(
					notes,
					`array has no max in Zap (a u16 count); Signet's default {DEFAULT_MAX.Array} elements is written out: raise it if you send more.`
				)
			end
			node = (
				{
					Kind = "Array",
					Item = node,
					MaxLength = maxLength,
					-- A fixed length [n] needs a minimum too.
					MinLength = if low and low > 0 then low else nil,
					Chosen = invented,
					ZapSpan = if invented then 65535 else (maxLength :: number) - (low or 0),
				} :: any
			) :: Node
		else
			break
		end
	end
	return node
end

-- Events and calls ------------------------------------------------------------

-- The data, args and rets fields take a type or a tuple such as "(a: A, b: B)". Names
-- are optional.
local function parsePayload(p: Parser, notes: { string }): (Node?, { Node }?, { string }?)
	if peek(p).Text ~= "(" then
		return parseType(p, notes), nil, nil
	end
	take(p)
	local args: { Node } = {}
	local names: { string } = {}
	local named = true
	while not accept(p, ")") do
		if peek(p).Kind == "Name" and peek(p, 1).Text == ":" then
			table.insert(names, name(p))
			take(p)
		else
			named = false
		end
		table.insert(args, parseType(p, notes))
		if not accept(p, ",") then
			expect(p, ")")
			break
		end
	end
	if #args == 0 then
		return { Kind = "None" }, nil, nil
	elseif #args == 1 then
		return args[1], nil, nil
	end
	return nil, args, if named and #names == #args then names else nil
end

local LOCAL_RESERVED: { [string]: true } = { t = true, Net = true, ReplicatedStorage = true, game = true }

local function declare(p: Parser, zapName: string, node: Node)
	if p.Declared[zapName] then
		fail(p, `'{zapName}' is declared twice`)
	end
	local localName = if LOCAL_RESERVED[zapName] then zapName .. "Type" else zapName
	p.Declared[zapName] = localName
	table.insert(p.Aliases, { Name = localName, Node = node })
end

-- Recovers the names of unnamed tuple parameters from the game's callbacks, in any
-- casing Zap generates.
local function handlerNames(p: Parser, member: string, arity: number): { string }?
	for _, method in { "SetCallback", "setCallback", "set_callback", "On", "on" } do
		local names = Scan.CallbackParams(p.Sources, "%." .. Scan.Escape(member) .. "%." .. method .. "%s*%(%s*")
		if names then
			if #names == arity + 1 then
				table.remove(names, 1) -- the server's player parameter
			end
			if #names == arity then
				return names
			end
		end
	end
	return nil
end

type Field = { Value: string?, Data: Node?, Args: { Node }?, Names: { string }? }

local function fieldsBlock(p: Parser): ({ [string]: Field }, { string })
	expect(p, "=")
	expect(p, "{")
	local fields: { [string]: Field } = {}
	local notes: { string } = {}
	while not accept(p, "}") do
		local key = name(p)
		expect(p, ":")
		if key == "data" or key == "args" or key == "rets" then
			local single, args, names = parsePayload(p, notes)
			fields[key] = { Data = single, Args = args, Names = names }
		else
			fields[key] = { Value = take(p).Text }
		end
		if not accept(p, ",") then
			expect(p, "}")
			break
		end
	end
	return fields, notes
end

local function callNote(p: Parser, eventName: string, call: string?, notes: { string })
	if call == "Polling" then
		table.insert(notes, "call: Polling: drain it with Net.Iter(face) in your system loop.")
	elseif call == "SingleSync" or call == "SingleAsync" then
		table.insert(p.Single, eventName)
	end
end

local function parseEvent(p: Parser)
	local eventName = name(p)
	local fields, notes = fieldsBlock(p)
	local from = fields.from and fields.from.Value
	if from ~= "Server" and from ~= "Client" then
		fail(p, `event {eventName} needs from: Server or Client`)
	end
	local lane = fields.type and fields.type.Value
	local delivery: "Reliable" | "Unreliable" = if lane == "Unreliable" or lane == "OrderedUnreliable"
		then "Unreliable"
		else "Reliable"
	if lane == "OrderedUnreliable" then
		table.insert(
			notes,
			'type: OrderedUnreliable dropped late arrivals; Signet\'s Unreliable does not order them: use Delivery = "Latest" for state that a newer value replaces.'
		)
	end
	callNote(p, eventName, fields.call and fields.call.Value, notes)
	local data = fields.data
	local args = data and data.Args
	table.insert(
		p.Members,
		{
			Name = eventName,
			Namespace = {},
			Kind = if from == "Server" then "ToClient" else "ToServer",
			Delivery = delivery,
			Tuple = args ~= nil,
			Args = args,
			ArgNames = if args then (data :: Field).Names or handlerNames(p, eventName, #args) else nil,
			Payload = if data then data.Data else { Kind = "None" },
			RateLimit = nil,
			Notes = notes,
		} :: Emit.Member
	)
end

local function parseFunct(p: Parser)
	local fnName = name(p)
	local fields, notes = fieldsBlock(p)
	local call = fields.call and fields.call.Value
	if call == "Sync" then
		table.insert(notes, "call: Sync ran the server callback without yielding; Signet's call handlers may yield.")
	end
	local data = fields.args
	local args = data and data.Args
	local rets = fields.rets
	local response: Node = { Kind = "None" }
	if rets and rets.Data then
		response = rets.Data
	elseif rets and rets.Args then
		local values: { [string]: Node } = {}
		for i, node in rets.Args do
			values[`Value{i}`] = node
		end
		response = sortedStruct(values)
		table.insert(notes, "rets was a tuple; Signet responses are one value, so it became a struct { Value1, ... }.")
	end
	table.insert(
		p.Members,
		{
			Name = fnName,
			Namespace = {},
			Kind = "Call",
			Delivery = "Reliable",
			Tuple = args ~= nil,
			Args = args,
			ArgNames = if args then (data :: Field).Names or handlerNames(p, fnName, #args) else nil,
			Payload = if data then data.Data else { Kind = "None" },
			Response = response,
			RateLimit = nil,
			Notes = notes,
		} :: Emit.Member
	)
end

-- Each note explains the Zap option and the corresponding Signet behaviour.
local OPT_NOTES: { [string]: string } = {
	casing = "Signet's API is PascalCase (Fire, On, Invoke) whatever Zap's casing was; update call sites.",
	yield_type = "Signet's Invoke yields and returns the value (Try returns a result); rewrite future / promise handling at the call sites.",
	remote_scope = "Signet uses its own two remotes for every define; nothing to configure.",
	remote_folder = "Signet uses its own two remotes for every define; nothing to configure.",
	write_checks = "Signet checks every value it sends and receives against the schema; nothing to configure.",
	manual_event_loop = "Signet flushes on its own schedule (Server.Limits.FlushHz sets the client's rate); remove the manual SendEvents loop.",
	typescript = "roblox-ts: `signet types --ts` writes the .d.ts files.",
	call_default = "Signet's On adds a listener (Net.Iter polls); set the listener style per call site.",
	disable_fire_all = "Signet keeps FireAll; nothing to configure.",
	tooling = "Signet's tooling is `signet check` / `signet lock`; nothing to configure.",
	tooling_output = "Signet's tooling is `signet check` / `signet lock`; nothing to configure.",
	sync_validation = "Signet checks every value it receives against the schema; nothing to configure.",
}

local OUTPUTS: { [string]: true } = { server_output = true, client_output = true, types_output = true }

local function parseOpt(p: Parser)
	local key = name(p)
	expect(p, "=")
	local value = take(p)
	if OUTPUTS[key] then
		table.insert(p.Outputs, key)
		return
	end
	local shown = if value.Kind == "String" then `"{value.Text}"` else value.Text
	local note = OPT_NOTES[key] or "it has no Signet equivalent and was ignored."
	table.insert(p.Notes, `opt {key} = {shown}: {note}`)
end

local function parseDeclarations(p: Parser)
	while peek(p).Kind ~= "End" do
		if accept(p, ";") then
			continue
		end
		local word = name(p)
		if word == "opt" then
			parseOpt(p)
		elseif word == "type" then
			local typeName = name(p)
			expect(p, "=")
			local notes: { string } = {}
			declare(p, typeName, parseType(p, notes))
			for _, note in notes do
				table.insert(p.Notes, `**{typeName}**: {note}`)
			end
		elseif word == "event" then
			parseEvent(p)
		elseif word == "funct" then
			parseFunct(p)
		elseif word == "namespace" then
			fail(p, "namespace is not supported yet: convert each namespace's declarations as their own file")
		else
			fail(p, `unexpected '{word}'`)
		end
	end
end

-- Wire sizes ------------------------------------------------------------------

local function resolve(node: Node, aliases: Aliases): Node
	local depth = 0
	while node.Kind == "Named" do
		depth += 1
		local target = aliases[(node :: any).Name]
		if target == nil or depth > 32 then
			error(`Signet: unknown type {(node :: any).Name}`, 0)
		end
		node = target
	end
	return node
end

local function varint(n: number): number
	local groups = 1
	while n >= 128 and groups < 8 do
		n //= 128
		groups += 1
	end
	return groups
end

local function headerBytes(bits: number): number
	return (bits + 7) // 8
end

-- Zap packs flags into a u8, u16 or u32 and uses whole u32 words beyond 32 flags.
local function flagBytes(flags: number): number
	return if flags == 0 then 0 elseif flags <= 8 then 1 elseif flags <= 16 then 2 else 4 * math.ceil(flags / 32)
end

local function tagBits(count: number): number
	if count <= 1 or count > 16 then
		return 0
	end
	local bits = 0
	while 2 ^ bits < count do
		bits += 1
	end
	return bits
end

-- The byte widths of FIXED and DATATYPE in Schema/Analysis, MAX_HEADER_BITS and
-- Const.Wire.BindTagBytes.
local FIXED: { [string]: number } = {
	U8 = 1,
	I8 = 1,
	U16 = 2,
	I16 = 2,
	F16 = 2,
	Angle = 2,
	U24 = 3,
	I24 = 3,
	F24 = 3,
	Timestamp = 3,
	U32 = 4,
	I32 = 4,
	F32 = 4,
	RawF32 = 4,
	F64 = 8,
	RawF64 = 8,
}
local DATATYPE: { [string]: number } =
	{ Color3 = 3, Color3Hdr = 6, UDim = 8, NumberRange = 8, UDim2 = 16, BrickColor = 2, DateTime = 6 }
local REFS: { [string]: boolean } = { Instance = true, Player = true, AnyInstance = true }
local MAX_HEADER_BITS = 52
local BIND_TAG = 2

local function width(range: number): number
	return if range < 256
		then 1
		elseif range < 65536 then 2
		elseif range < 16777216 then 3
		elseif range < 4294967296 then 4
		else 7
end

local function scalar(node: Node): number?
	local fixed = FIXED[node.Kind]
	if fixed then
		return fixed
	elseif node.Kind == "Int" then
		return width((node.Max or 0) - (node.Min or 0))
	elseif node.Kind == "Float" then
		return if node.Step then width(math.ceil(((node.Max or 0) - (node.Min or 0)) / node.Step)) else 4
	end
	return nil
end

-- Header bits count apart from the body's bytes, because the enclosing scope packs
-- them. `Inline` counts the bits of a struct that can move into that scope's header.
type Info = { Bits: number, Max: number, Inline: number }

local info: (node: Node, c2s: boolean, aliases: Aliases) -> Info

local function hoistable(node: Node, aliases: Aliases): number
	node = resolve(node, aliases)
	if node.Kind == "Optional" then
		node = resolve(node.Inner :: Node, aliases)
		if node.Kind ~= "Struct" then
			return 0
		end
	end
	return if node.Kind == "Struct" then info(node, false, aliases).Inline else 0
end

-- Returns the total bytes, header included, and the number of header bits for ordered
-- struct fields or tuple arguments.
local function scope(nodes: { Node }, c2s: boolean, aliases: Aliases): (number, number)
	local bits, max = 0, 0
	local own: { number } = {}
	local nested = false
	for i, node in nodes do
		local f = info(node, c2s, aliases)
		bits += f.Bits
		max += f.Max
		own[i] = hoistable(node, aliases)
		nested = nested or own[i] > 0
	end
	if nested and bits > 0 then
		local room = math.min(MAX_HEADER_BITS, 8 * headerBytes(bits))
		local total = bits
		for i in nodes do
			if own[i] > 0 and total + own[i] <= room then
				total += own[i]
				max -= 1 -- merged into the scope header
			end
		end
		bits = total
	end
	return max + headerBytes(bits), bits
end

local function embeddedMax(f: Info): number
	return f.Max + headerBytes(f.Bits)
end

function info(node: Node, c2s: boolean, aliases: Aliases): Info
	node = resolve(node, aliases)
	local kind = node.Kind
	local size = scalar(node)
	if size then
		return { Bits = 0, Max = size, Inline = 0 }
	elseif kind == "Bool" then
		return { Bits = 1, Max = 0, Inline = 0 }
	elseif kind == "None" then
		return { Bits = 0, Max = 0, Inline = 0 }
	elseif DATATYPE[kind] then
		return { Bits = 0, Max = DATATYPE[kind], Inline = 0 }
	elseif kind == "String" or kind == "Buffer" then
		local max = Fit.MaxLength(node)
		return { Bits = 0, Max = varint(max) + max, Inline = 0 }
	elseif kind == "Unknown" then
		return { Bits = 0, Max = Fit.MaxLength(node), Inline = 0 }
	elseif kind == "Vector3" or kind == "Vector2" then
		local comp = if node.Component then scalar(node.Component) or 4 else 4
		return { Bits = 0, Max = (if kind == "Vector3" then 3 else 2) * comp, Inline = 0 }
	elseif REFS[kind] then
		return { Bits = 0, Max = if c2s then BIND_TAG else 0, Inline = 0 }
	elseif kind == "CFrame" then
		local pos = 3 * (if node.Position then scalar(node.Position) or 4 else 4)
		local rotation = node.Rotation or "Auto"
		local max = if rotation == "Exact"
			then 48
			elseif rotation == "Aligned" then 1 + pos
			elseif rotation == "Quat" then (2 + 3 * (node.Bits or 15) + 7) // 8 + pos
			else 7 + pos
		return { Bits = 0, Max = max, Inline = 0 }
	elseif kind == "VarUInt" or kind == "VarInt" then
		return { Bits = 0, Max = 8, Inline = 0 }
	elseif kind == "Optional" then
		local inner = info(node.Inner :: Node, c2s, aliases)
		return { Bits = 1 + inner.Bits, Max = inner.Max, Inline = 0 }
	elseif kind == "Wrap" then
		return { Bits = 0, Max = embeddedMax(info(node.Inner :: Node, c2s, aliases)), Inline = 0 }
	elseif kind == "Enum" or kind == "Literal" then
		local count = #(node.Values or {})
		return { Bits = tagBits(count), Max = if count <= 16 then 0 elseif count <= 256 then 1 else 2, Inline = 0 }
	elseif kind == "Array" then
		local max = Fit.MaxLength(node)
		local prefix = varint(max)
		local item = resolve(node.Item :: Node, aliases)
		if item.Kind == "Bool" then
			return { Bits = 0, Max = prefix + (max + 7) // 8, Inline = 0 }
		end
		if item.Kind == "Struct" then
			local row = info(item, false, aliases).Inline
			if row > 0 then
				-- Signet packs all the elements' header bits before their bodies.
				local e = info(item, c2s, aliases)
				return { Bits = 0, Max = prefix + (max * row + 7) // 8 + max * (e.Max - headerBytes(row)), Inline = 0 }
			end
		end
		local optional = item.Kind == "Optional"
		local e = info(if optional then item.Inner :: Node else item, c2s, aliases)
		local bitmap = if optional then (max + 7) // 8 else 0
		return { Bits = 0, Max = prefix + bitmap + max * embeddedMax(e), Inline = 0 }
	elseif kind == "Map" or kind == "Set" then
		local max = Fit.MaxLength(node)
		local entry = embeddedMax(info(node.Key :: Node, c2s, aliases))
		if kind == "Map" then
			entry += embeddedMax(info(node.Value :: Node, c2s, aliases))
		end
		return { Bits = 0, Max = varint(max) + max * entry, Inline = 0 }
	elseif kind == "Struct" then
		local nodes: { Node } = {}
		for _, field in node.FieldOrder or {} do
			table.insert(nodes, (node.Fields :: any)[field])
		end
		local max, bits = scope(nodes, c2s, aliases)
		local body = if c2s then (scope(nodes, false, aliases)) - headerBytes(bits) else max - headerBytes(bits)
		return { Bits = 0, Max = max, Inline = if bits > 0 and body >= 1 then bits else 0 }
	elseif kind == "Variant" then
		local max, count = 0, 0
		for _, case in node.CaseOrder or {} do
			max = math.max(max, embeddedMax(info((node.Cases :: any)[case], c2s, aliases)))
			count += 1
		end
		return { Bits = tagBits(count), Max = (if count > 16 then 1 else 0) + max, Inline = 0 }
	elseif kind == "Either" or kind == "Result" then
		local a = info((node.A or node.Ok) :: Node, c2s, aliases)
		local b = info((node.B or node.Err) :: Node, c2s, aliases)
		return { Bits = 1 + a.Bits + b.Bits, Max = math.max(a.Max, b.Max), Inline = 0 }
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		return { Bits = 0, Max = 1 + (if kind == "NumberSequence" then 12 else 7) * (node.MaxLength or 20), Inline = 0 }
	end
	error(`Signet: no byte cost for schema kind {kind}`, 0)
end

--- Returns the worst-case record size in bytes for a single payload or tuple, as in
--- Schema/Size.Of or OfArgs.
function Zap.SignetBytes(single: Node?, args: { Node }?, c2s: boolean, aliases: Aliases): number
	if args then
		return (scope(args, c2s, aliases))
	end
	return embeddedMax(info(single or { Kind = "None" }, c2s, aliases))
end

-- Nested struct fields share a header bitfield. Array and map elements each write their
-- own.
local zapValue: (node: Node, aliases: Aliases) -> (number, number)

function zapValue(node: Node, aliases: Aliases): (number, number)
	node = resolve(node, aliases)
	local kind = node.Kind
	local zapWidth = (node :: any).ZapWidth
	if zapWidth then
		return zapWidth, 0
	end
	local fixed = FIXED[kind]
	if fixed then
		return fixed, 0
	elseif kind == "Float" then
		return 4, 0
	elseif kind == "Bool" or kind == "Unknown" then
		return 0, 1
	elseif kind == "None" or REFS[kind] then
		return 0, 0
	elseif kind == "String" or kind == "Buffer" then
		-- The prefix must hold Zap's own bound even if Signet uses a different one. For
		-- string.utf8, allow four bytes per character.
		local max = Fit.MaxLength(node)
		local span = (node :: any).ZapSpan or max
		return (if span <= 255 then 1 else 2) + max, 0
	elseif kind == "Vector3" then
		return 3 * (if node.Component then scalar(node.Component) or 4 else 4), 0
	elseif kind == "CFrame" then
		return if node.Rotation == "Aligned" then 13 else 24, 0
	elseif kind == "Color3" then
		return 3, 0
	elseif kind == "DateTime" then
		return 8, 0
	elseif kind == "BrickColor" then
		return 2, 0
	elseif kind == "Optional" then
		local bytes, flags = zapValue(node.Inner :: Node, aliases)
		return bytes, flags + 1
	elseif kind == "Enum" then
		local count = #(node.Values or {})
		if count <= 16 then
			return 0, count
		end
		return if count <= 256 then 1 else 2, 0
	elseif kind == "Variant" then
		local max: number, maxFlags: number, count: number = 0, 0, 0
		for _, case in node.CaseOrder or {} do
			local bytes: number, flags: number = zapValue((node.Cases :: any)[case], aliases)
			max = math.max(max, bytes)
			maxFlags = math.max(maxFlags, flags)
			count += 1
		end
		if count <= 16 then
			return max, count + maxFlags
		end
		return 1 + max, maxFlags
	elseif kind == "Struct" then
		local bytes, flags = 0, 0
		for _, field in node.FieldOrder or {} do
			local b, f = zapValue((node.Fields :: any)[field], aliases)
			bytes += b
			flags += f
		end
		return bytes, flags
	elseif kind == "Array" or kind == "Map" or kind == "Set" then
		local max = Fit.MaxLength(node)
		local function element(child: Node): number
			local bytes, flags = zapValue(child, aliases)
			return bytes + flagBytes(flags)
		end
		if kind == "Array" then
			-- Fixed lengths need no prefix. A range needs room for max - min.
			local span = (node :: any).ZapSpan or max
			local prefix = if span == 0 then 0 elseif span <= 255 then 1 else 2
			return prefix + max * element(node.Item :: Node), 0
		end
		local key = resolve(node.Key :: Node, aliases)
		local prefix = if key.Kind == "U8" or key.Kind == "I8" then 1 else 2
		local each = element(key) + (if kind == "Map" then element(node.Value :: Node) else 0)
		return prefix + max * each, 1
	end
	error(`Signet: no Zap byte cost for schema kind {kind}`, 0)
end

local function zapBytes(single: Node?, args: { Node }?, aliases: Aliases): number
	local bytes, flags = 0, 0
	for _, node in args or { single or { Kind = "None" } :: Node } do
		local b, f = zapValue(node, aliases)
		bytes += b
		flags += f
	end
	return bytes + flagBytes(flags)
end

-- Describes the record as Emit's fitInput does without --struct, so that Fit sees it as
-- emitted.
local function fitInput(member: Emit.Member): Fit.Input
	local args = member.Args or {}
	local useTuple = member.Tuple
		and member.Kind ~= "Duplex"
		and member.Kind ~= "CallClient"
		and #args <= (if member.Kind == "Call" then 7 else 8)
	local payload = member.Payload
	if member.Tuple and not useTuple then
		local names = member.ArgNames
		local fields: { [string]: Node } = {}
		for i, arg in args do
			fields[if names and #names == #args then names[i] else `arg{i}`] = arg
		end
		payload = sortedStruct(fields)
	end
	return {
		Kind = member.Kind,
		Delivery = member.Delivery,
		Tuple = useTuple,
		Args = if useTuple then args else nil,
		Payload = if useTuple then nil else payload,
		Response = member.Response,
	}
end

-- Definition budgets ----------------------------------------------------------

--- Runs Emit's two Fit passes on a copy, adjusting shared aliases before individual
--- members.
function Zap.Fitted(module: Emit.Module): ({ [Emit.Member]: Fit.Plan }, Aliases)
	local aliases: Aliases = {}
	for _, alias in module.Aliases do
		aliases[alias.Name] = alias.Node
	end
	for _, member in module.Members do
		Fit.Member(fitInput(member), aliases, true)
	end
	local plans: { [Emit.Member]: Fit.Plan } = {}
	for _, member in module.Members do
		plans[member] = Fit.Member(fitInput(member), aliases)
	end
	return plans, aliases
end

-- Each curried tuple counts as four units against the definition's solver budget.
local BUDGET_UNITS = 150

--- Turns tuples into structs with named fields when the tuple faces exceed the solver
--- budget. The wire layout stays the same.
function Zap.FitSolverBudget(module: Emit.Module)
	local units, tuples = 0, 0
	for _, member in module.Members do
		local input = fitInput(member)
		units += if input.Tuple then 4 else 1
		tuples += if input.Tuple then 1 else 0
	end
	if #module.Members > BUDGET_UNITS then
		table.insert(
			module.Notes,
			`{#module.Members} definitions are more than Signet's type-solver budget of {BUDGET_UNITS} units for one define (Luau's type checker gives up past it; Net.Define warns DEFINE_BUDGET in Studio): split this module by feature.`
		)
	end
	if units <= BUDGET_UNITS or tuples == 0 then
		return
	end
	for _, member in module.Members do
		if member.Tuple then
			local args = member.Args or {}
			local names = member.ArgNames
			local fields: { [string]: Node } = {}
			for i, arg in args do
				fields[if names and #names == #args then names[i] else `arg{i}`] = arg
			end
			if not (names and #names == #args) then
				table.insert(member.Notes, "no parameter names found; the struct fields are arg1..argN: rename them.")
			end
			member.Tuple = false
			member.Args = nil
			member.ArgNames = nil
			member.Payload = sortedStruct(fields)
		end
	end
	table.insert(
		module.Notes,
		`{tuples} positional definitions would take {units} type-solver units as curried tuple forms (Signet's budget is {BUDGET_UNITS}: Luau's type checker gives up past it), so their arguments became struct fields (the same bytes): call sites pass a table, e.g. Fire(a, b) -> Fire(\{ a = a, b = b }), and handlers read it. Splitting the file by feature keeps the tuple forms.`
	)
end

-- Whether Fit's report says that Net.Define would still refuse the record.
local function refused(plan: Fit.Plan): boolean
	for _, note in plan.Notes do
		if
			not string.find(note, "could not read", 1, true)
			and (
				string.find(note, "Net.Define refuses", 1, true)
				or string.find(note, "over Net.Define's budget", 1, true)
			)
		then
			return true
		end
	end
	return false
end

local BOUNDED: { [string]: boolean } =
	{ Array = true, Map = true, Set = true, String = true, Buffer = true, Unknown = true }

--- Makes an oversized source bound adjustable, so that the converted definition can
--- load.
function Zap.YieldBounds(module: Emit.Module)
	local aliases: Aliases = {}
	for _, alias in module.Aliases do
		aliases[alias.Name] = alias.Node
	end
	local plans = Zap.Fitted(module)
	for _, member in module.Members do
		if refused(plans[member]) then
			local visited: { [Node]: boolean } = {}
			local function mark(node: Node?)
				if node == nil or visited[node] then
					return
				end
				visited[node] = true
				if node.Kind == "Named" then
					mark(aliases[(node :: any).Name])
					return
				end
				if BOUNDED[node.Kind] and node.MaxLength ~= nil then
					node.Chosen = true
				end
				for _, field in { "Inner", "Item", "Key", "Value", "A", "B", "Ok", "Err" } do
					mark((node :: any)[field])
				end
				for _, children in { node.Fields, node.Cases } do
					for _, child in children or {} do
						mark(child)
					end
				end
			end
			mark(member.Payload)
			mark(member.Response)
			for _, arg in member.Args or {} do
				mark(arg)
			end
			table.insert(
				member.Notes,
				'the source\'s own bounds make this record larger than Net.Define accepts (16 KB from a client, or 64 KB with RateLimit = "Upload"; 256 KB decoded; 64 / 255 Instance refs), so they are lowered below; to keep them, split it or send a t.Buffer you decode yourself.'
			)
		end
	end
end

local function commas(n: number): string
	local text = tostring(math.floor(n))
	while true do
		local replaced, count = string.gsub(text, "^(%d+)(%d%d%d)", "%1,%2")
		text = replaced
		if count == 0 then
			return text
		end
	end
end

-- Migration report ------------------------------------------------------------

local function compare(source: number, signet: number): string
	local diff = signet - source
	if diff == 0 then
		return `{commas(source)} B -> {commas(signet)} B (same)`
	end
	return `{commas(source)} B -> {commas(signet)} B ({if diff > 0 then "+" else "-"}{commas(math.abs(diff))} B)`
end

--- Appends each member's worst-case payload size in bytes at the converted bounds.
function Zap.AddByteCosts(
	module: Emit.Module,
	label: string,
	sourceBytes: (single: Node?, args: { Node }?, aliases: Aliases) -> number
)
	local plans, aliases = Zap.Fitted(module)
	for _, member in module.Members do
		local plan = plans[member]
		local kind = member.Kind
		local args = plan.Args
		local single = if args then nil else plan.Payload
		local request = compare(
			sourceBytes(single, args, aliases),
			if kind == "Duplex"
				then math.max(
					Zap.SignetBytes(single, args, true, aliases),
					Zap.SignetBytes(single, args, false, aliases)
				)
				else Zap.SignetBytes(single, args, kind == "ToServer" or kind == "Call", aliases)
		)
		local line: string
		if kind == "Call" or kind == "CallClient" then
			local response = compare(
				sourceBytes(plan.Response, nil, aliases),
				Zap.SignetBytes(plan.Response, nil, kind == "CallClient", aliases)
			)
			line = `bytes per call ({label} -> Signet, worst case): request {request}, response {response}.`
		else
			line = `bytes per event ({label} -> Signet, worst case): {request}.`
		end
		table.insert(member.Notes, line)
	end
end

--- Returns the list without repeated lines, in order, because several fields can share
--- a note.
function Zap.Unique(list: { string }): { string }
	local seen: { [string]: boolean } = {}
	local out: { string } = {}
	for _, line in list do
		if not seen[line] then
			seen[line] = true
			table.insert(out, line)
		end
	end
	return out
end

export type Options = {
	File: string?, -- shown in errors and the header ("net.zap")
	Name: string?, -- the define name (default: the file's stem)
	Sources: { string }?, -- game sources for unnamed tuple parameters
}

--- Parses a Zap file for Emit and includes a byte cost per definition.
function Zap.Parse(source: string, options: Options?): Emit.Module
	local file = if options and options.File then options.File else "input.zap"
	local defineName = if options and options.Name
		then options.Name
		else (string.match(file, "([^/\\]+)%.%w+$") or file)
	local p: Parser = {
		Tokens = lex(source, file),
		Pos = 1,
		File = file,
		Aliases = {},
		Declared = {},
		Members = {},
		Notes = {},
		Sources = if options and options.Sources then options.Sources else {},
		Single = {},
		Outputs = {},
	}
	parseDeclarations(p)
	if #p.Outputs > 0 then
		table.insert(
			p.Notes,
			`opt {table.concat(p.Outputs, ", ")}: Signet generates no network code; this define module is the only output (\`signet types\` writes the static types).`
		)
	end
	local single = p.Single
	if #single > 0 then
		local shown = table.concat(single, ", ", 1, math.min(#single, 8))
		if #single > 8 then
			shown ..= `, {#single - 8} more`
		end
		table.insert(
			p.Notes,
			`SingleSync / SingleAsync events ({shown}) kept one callback (SetCallback replaced the previous one); Signet's On adds a listener: disconnect the old one where your code sets a new callback.`
		)
	end
	if #p.Members == 0 then
		table.insert(p.Notes, "the file declares no events or functs; nothing was converted.")
	end
	for _, member in p.Members do
		member.Notes = Zap.Unique(member.Notes)
	end
	local module: Emit.Module = {
		Name = defineName,
		Source = file,
		From = "zap",
		Aliases = p.Aliases,
		Members = p.Members,
		Notes = Zap.Unique(p.Notes),
	}
	Zap.FitSolverBudget(module)
	Zap.YieldBounds(module)
	Zap.AddByteCosts(module, "Zap", zapBytes)
	return module
end

return Zap
