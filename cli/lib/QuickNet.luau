--!strict
-- Records QuickNet definition calls for `signet convert --from quicknet`.

local ByteNet = require("./ByteNet")
local Emit = require("./Emit")
local Model = require("./Model")
local Packet = require("./Packet")
local Scan = require("./Scan")
local Zap = require("./Zap")

type Node = Model.Node

local QuickNet = {}

local TYPE = table.freeze({}) -- private key for the QuickNet type name

export type Event = {
	Name: string, -- name passed to register
	Types: { [number]: any, n: number }, -- original arguments to register
	Response: { [number]: any, n: number }?, -- :Response(...) types
	Unreliable: boolean,
	RateLimit: { Max: any, Time: any }?, -- :SetRateLimit(max, seconds)
	Timeout: any, -- :SetResponseTimeout(seconds)
	Object: any, -- the event object handed back to the module
	Order: number,
}

export type Recorder = { Events: { Event } }

-- The names of QuickNet.Data in QuickNet 0.4.0-beta's DataTypes.luau, without its
-- helper functions.
local DATA_TYPES = {
	"NumberU4",
	"NumberU8",
	"NumberU16",
	"NumberU32",
	"NumberI8",
	"NumberI16",
	"NumberI32",
	"NumberF16",
	"NumberF32",
	"NumberF64",
	"CFrameFX8",
	"CFrameI16FX16",
	"CFrameFX16",
	"CFrameF16",
	"CFrameF32Aligned",
	"CFrameF32FX16",
	"CFrameF32",
	"Vector3FX8",
	"Vector3I16",
	"Vector3FX16",
	"Vector3F16",
	"Vector3F32",
	"Vector2FX8",
	"Vector2I16",
	"Vector2FX16",
	"Vector2F16",
	"Vector2F32",
	"String",
	"StringLong",
	"Color3",
	"BrickColor",
	"Boolean",
	"Nil",
	"Buffer",
	"EnumItem",
	"Instance",
	"Player",
	"DateTime32",
	"DateTime64",
	"TweenInfo",
	"ColorSequence",
	"NumberSequence",
	"NumberRange",
	"UDim",
	"UDim2",
	"Region3",
	"PhysicalProperties",
	"Rect",
	"Font",
	"Ray",
	"Any",
}

local function noop(): any
	return nil
end

-- Connect, ConnectAsync, Once and Wait do nothing on either event signal.
local SIGNAL = setmetatable({}, {
	__index = function(): any
		return function(): any
			return table.freeze({ Disconnect = noop })
		end
	end,
})

-- The object from register records chained calls and keeps assigned fields such as
-- OnServerInvoke. Sending and invoking do nothing.
local function eventObject(event: Event): any
	return setmetatable({}, {
		__index = function(_, key: any): any
			if key == "Unreliable" then
				return function(self: any): any
					event.Unreliable = true
					return self
				end
			elseif key == "Response" then
				return function(self: any, ...: any): any
					event.Response = table.pack(...)
					return self
				end
			elseif key == "SetRateLimit" then
				return function(self: any, max: any, seconds: any): any
					event.RateLimit = { Max = max, Time = seconds }
					return self
				end
			elseif key == "SetResponseTimeout" then
				return function(self: any, seconds: any): any
					event.Timeout = seconds
					return self
				end
			elseif key == "OnServerEvent" or key == "OnClientEvent" then
				return SIGNAL
			end
			return noop
		end,
	})
end

--- Mirrors QuickNet 0.4.0-beta so definition modules can run with tagged tables for
--- types and recorded events.
function QuickNet.Shim(): (any, Recorder)
	local recorder: Recorder = { Events = {} }
	local tokens: { [string]: any } = {}
	local function token(name: string): any
		local found = tokens[name]
		if found == nil then
			found = table.freeze({ [TYPE] = name })
			tokens[name] = found
		end
		return found
	end
	local data: { [string]: any } = {
		optional = function(inner: any): any
			return table.freeze({ [TYPE] = "optional", Inner = inner })
		end,
		union = function(...: any): any
			return table.freeze({ [TYPE] = "union", Options = table.pack(...) })
		end,
		literal = function(...: any): any
			return table.freeze({ [TYPE] = "literal", Values = table.pack(...) })
		end,
		custom = function(): any
			return table.freeze({ [TYPE] = "custom" })
		end,
	}
	data.unionMany = data.union
	for _, name in DATA_TYPES do
		data[name] = token(name)
	end
	-- An unknown name stays a token, so that Build can report it. QuickNet itself
	-- returns nil.
	setmetatable(data, {
		__index = function(_, key: any): any
			return if type(key) == "string" then token(key) else nil
		end,
	})
	local shim: { [string]: any } = { Data = data, addEnumItems = noop }
	shim.register = function(self: any, name: any, ...: any): any
		if self ~= shim then
			error("Signet: QuickNet:register(name, ...) is a method: call it with a colon", 2)
		elseif type(name) ~= "string" then
			error(`Signet: QuickNet:register(name, ...) expects a name, got {typeof(name)}`, 2)
		end
		local event: Event = {
			Name = name,
			Types = table.pack(...),
			Response = nil,
			Unreliable = false,
			RateLimit = nil,
			Timeout = nil,
			Object = nil,
			Order = #recorder.Events + 1,
		}
		event.Object = eventObject(event)
		table.insert(recorder.Events, event)
		return event.Object
	end
	setmetatable(shim, {
		__index = function(): any
			return noop
		end,
	})
	return shim, recorder
end

--- Uses ByteNet's environment with `require` returning the shim for any path naming
--- QuickNet.
function QuickNet.Environment(shim: any, globals: { [string]: any }): { [string]: any }
	return ByteNet.Environment(shim, globals, "quicknet")
end

local BOUND: { [string]: number } = { String = 256, Buffer = 1024, Unknown = 1024, Array = 256, Map = 64 }
local LONG_STRING = 16384

local SIMPLE: { [string]: string } = {
	NumberU8 = "U8",
	NumberU16 = "U16",
	NumberU32 = "U32",
	NumberI8 = "I8",
	NumberI16 = "I16",
	NumberI32 = "I32",
	NumberF16 = "F16",
	NumberF32 = "F32",
	NumberF64 = "F64",
	Boolean = "Bool",
	Nil = "None",
	Color3 = "Color3",
	BrickColor = "BrickColor",
	Player = "Player",
	DateTime32 = "DateTime",
	DateTime64 = "DateTime",
	NumberRange = "NumberRange",
	UDim = "UDim",
	UDim2 = "UDim2",
}

-- These fixed sizes are in bytes. A Font has a family name with a u8 length, a u16
-- weight and a u8 style.
local SIZE: { [string]: number } = {
	NumberU4 = 1,
	NumberU8 = 1,
	NumberU16 = 2,
	NumberU32 = 4,
	NumberI8 = 1,
	NumberI16 = 2,
	NumberI32 = 4,
	NumberF16 = 2,
	NumberF32 = 4,
	NumberF64 = 8,
	CFrameFX8 = 6,
	CFrameI16FX16 = 12,
	CFrameFX16 = 12,
	CFrameF16 = 12,
	CFrameF32Aligned = 13,
	CFrameF32FX16 = 18,
	CFrameF32 = 24,
	Vector3FX8 = 3,
	Vector3I16 = 6,
	Vector3FX16 = 6,
	Vector3F16 = 6,
	Vector3F32 = 12,
	Vector2FX8 = 2,
	Vector2I16 = 4,
	Vector2FX16 = 4,
	Vector2F16 = 4,
	Vector2F32 = 8,
	Color3 = 3,
	BrickColor = 2,
	Boolean = 1,
	Nil = 0,
	EnumItem = 2,
	Instance = 0, -- in the remote's Instance list
	Player = 8,
	DateTime32 = 4,
	DateTime64 = 8,
	TweenInfo = 6,
	NumberRange = 8,
	UDim = 4,
	UDim2 = 8,
	Region3 = 24,
	PhysicalProperties = 9,
	Rect = 16,
	Ray = 24,
	Font = 4 + 255,
	Literal = 1,
	custom = 0,
}

-- What to use for types without a Signet codec.
local NO_CODEC: { [string]: string } = {
	EnumItem = "Signet's EnumItem codecs are per enum: write t.EnumItem.<Enum> (t.EnumItem.Material)",
	Region3 = "send its CFrame and Size",
	PhysicalProperties = "send the numbers you need (Density, Friction, Elasticity, ...)",
	Font = "send its Family, Weight and Style",
}

-- Converting types ------------------------------------------------------------

-- The byte report needs the source type even after Fit copies the node, so the node
-- keeps its QuickNet name.
local function tagged(node: any, name: string): Node
	node.QuickNet = name
	return node :: any
end

local function invented(kind: string, extra: { [string]: any }?): Node
	local node: any = { Kind = kind, MaxLength = BOUND[kind], Chosen = true }
	for key, value in extra or {} do
		node[key] = value
	end
	return node
end

-- An unreadable source type stays Unknown. Client sends need an explicit codec before
-- Signet will accept them.
local function unresolved(name: string?): Node
	local node: any = invented("Unknown")
	node.Unresolved = true
	node.QuickNet = name
	return node
end

local UNRESOLVED_TAIL =
	`it became t.Unknown({BOUND.Unknown}) without AllowUnknown, so Net.Define refuses it client-sent until it is replaced`

local function typeName(value: any): string?
	if type(value) == "table" then
		local name = rawget(value, TYPE)
		if type(name) == "string" then
			return name
		end
	end
	return nil
end

-- QuickNet uses i16 for hundredths and i8 for tenths.
local function fixedPoint(suffix: string): Node?
	if suffix == "FX16" then
		return { Kind = "Float", Min = -327.68, Max = 327.67, Step = 0.01 } :: any
	elseif suffix == "FX8" then
		return { Kind = "Float", Min = -12.8, Max = 12.7, Step = 0.1 } :: any
	end
	return nil
end

local function vector(name: string, kind: string, suffix: string, notes: { string }): Node
	local component: Node? = fixedPoint(suffix)
	if component then
		local range = `t.Float({(component :: any).Min}, {(component :: any).Max}, {(component :: any).Step})`
		table.insert(
			notes,
			`{name}: components became {range} (QuickNet's {if suffix == "FX16" then "i16 hundredths" else "i8 tenths"}); Signet raises on a value outside that range where QuickNet wrapped it (\{ Clamp = true } saturates instead).`
		)
	elseif suffix == "I16" then
		component = { Kind = "I16" } :: any
		table.insert(
			notes,
			`{name}: Signet's t.I16 refuses a fractional or out-of-range component where QuickNet truncated and wrapped it: floor the values, or use t.Float(-32768, 32767, 1) to round them.`
		)
	elseif suffix == "F16" then
		component = { Kind = "F16" } :: any
	end
	return tagged({ Kind = kind, Component = component }, name)
end

local function cframe(name: string, notes: { string }): Node
	if name == "CFrameF32" then
		table.insert(
			notes,
			'CFrameF32: QuickNet sends an f32 position and f32 XYZ angles (24 B); Signet\'s default t.CFrame() quantizes rotation (13-19 B): use t.CFrame({ Rotation = "Exact" }) for exact values.'
		)
		return tagged({ Kind = "CFrame" }, name)
	elseif name == "CFrameF32Aligned" then
		table.insert(
			notes,
			'CFrameF32Aligned snapped every rotation to the nearest axis-aligned one; Signet\'s t.CFrame({ Rotation = "Aligned" }) refuses a rotation that is not axis-aligned (t.CFrame() sends any: 13 B aligned, 19 B otherwise).'
		)
		return tagged({ Kind = "CFrame", Rotation = "Aligned" }, name)
	elseif name == "CFrameF32FX16" then
		return tagged({ Kind = "CFrame", Rotation = "Quat" }, name)
	elseif name == "CFrameF16" then
		table.insert(
			notes,
			"CFrameF16 (f16 position and XYZ angles): the rotation became a 12-bit quaternion (within 0.07 degrees)."
		)
		return tagged({ Kind = "CFrame", Rotation = "Quat", Bits = 12, Position = { Kind = "F16" } }, name)
	elseif name == "CFrameFX16" then
		table.insert(
			notes,
			"CFrameFX16: the position became t.Float(-327.68, 327.67, 0.01) (QuickNet's i16 hundredths); Signet raises on a position outside that range where QuickNet wrapped it."
		)
		return tagged({ Kind = "CFrame", Rotation = "Quat", Position = fixedPoint("FX16") }, name)
	elseif name == "CFrameI16FX16" then
		table.insert(
			notes,
			"CFrameI16FX16: the position became t.I16; Signet refuses a fractional or out-of-range position where QuickNet truncated and wrapped it (t.Float(-32768, 32767, 1) rounds instead)."
		)
		return tagged({ Kind = "CFrame", Rotation = "Quat", Position = { Kind = "I16" } }, name)
	elseif name == "CFrameFX8" then
		table.insert(
			notes,
			"CFrameFX8: the rotation became an 8-bit quaternion, Signet's smallest (4 B, within 1.1 degrees; QuickNet's i8 angles took 3 B in 1.4-degree steps), and the position t.Float(-12.8, 12.7, 0.1); Signet raises on a position outside that range where QuickNet wrapped it."
		)
		return tagged({ Kind = "CFrame", Rotation = "Quat", Bits = 8, Position = fixedPoint("FX8") }, name)
	end
	return unresolved(name)
end

local convert: (value: any, notes: { string }) -> Node

-- Reads a table as processSchema in QuickNet's Parser.luau does: { T } is an array,
-- { [K] = V } a map and { T1, T2 } a fixed array. Several named keys make a DictStatic
-- struct.
local function tableSchema(value: { [any]: any }, notes: { string }): Node
	local count, sequential = 0, true
	for key in value do
		count += 1
		if key ~= count then
			sequential = false
		end
	end
	if count == 0 then
		table.insert(notes, `an empty table is not a QuickNet type; {UNRESOLVED_TAIL}.`)
		return unresolved()
	end
	local key, item = next(value)
	if count == 1 and key == 1 then
		if typeName(item) == "Any" then
			table.insert(
				notes,
				`\{ Any } became t.Unknown({BOUND.Unknown}): a list of any values (QuickNet's own type byte per value), at most {BOUND.Unknown} B; prefer a typed schema.`
			)
			return tagged(invented("Unknown"), "ArrayDynamic")
		end
		table.insert(
			notes,
			`\{ T }: QuickNet counts with a u16 (up to 65,535 elements); t.Array(T, {BOUND.Array}) (Signet's default) is written out: raise it if you send more.`
		)
		return invented("Array", { Item = convert(item, notes) })
	elseif sequential then
		local same = true
		for i = 2, count do
			same = same and value[i] == value[1]
		end
		if same then
			return tagged(
				{ Kind = "Array", Item = convert(value[1], notes), MaxLength = count, MinLength = count },
				"ArrayStatic"
			)
		end
		local fields: { [string]: Node } = {}
		local order: { string } = {}
		for i = 1, count do
			fields[`Value{i}`] = convert(value[i], notes)
			table.insert(order, `Value{i}`)
		end
		table.sort(order)
		table.insert(
			notes,
			`\{ T1, T2, ... } (a fixed list of different types) became a struct \{ Value1, ... }: call sites pass and read named fields.`
		)
		return { Kind = "Struct", Fields = fields, FieldOrder = order } :: any
	elseif count == 1 and type(key) ~= "string" then
		if typeName(key) == "Any" and typeName(item) == "Any" then
			table.insert(
				notes,
				`\{ [Any] = Any } became t.Unknown({BOUND.Unknown}): a table of any keys and values, at most {BOUND.Unknown} B; prefer a typed schema.`
			)
			return tagged(invented("Unknown"), "ArrayDynamic")
		end
		table.insert(
			notes,
			`\{ [K] = V }: QuickNet counts with a u16 (up to 65,535 entries); t.Map(K, V, {BOUND.Map}) (Signet's default) is written out: raise it if you send more.`
		)
		return invented("Map", { Key = convert(key, notes), Value = convert(item, notes) })
	end
	local fields: { [string]: Node } = {}
	local order: { string } = {}
	for name in value do
		if type(name) ~= "string" then
			table.insert(
				notes,
				`a table that mixes positional and named fields has no Signet struct (its keys are strings); {UNRESOLVED_TAIL}.`
			)
			return unresolved()
		end
		table.insert(order, name)
	end
	-- Sorted keys make the conversion report identical on every host.
	table.sort(order)
	for _, name in order do
		fields[name] = convert(value[name], notes)
	end
	if count == 1 then
		table.insert(
			notes,
			`\{ {order[1]} = T } (one named field) is not a QuickNet schema (QuickNet reads it as a map keyed by "{order[1]}" and refuses it); it became a struct.`
		)
	end
	return { Kind = "Struct", Fields = fields, FieldOrder = order } :: any
end

--- Converts one QuickNet type for Emit and appends report lines to `notes`.
function QuickNet.Type(value: any, notes: { string }): Node
	local name = typeName(value)
	if name == nil then
		if type(value) == "table" and rawget(value, "__Path") == nil and getmetatable(value) == nil then
			return tableSchema(value, notes)
		end
		local path = if type(value) == "table" then rawget(value, "__Path") else nil
		local what = if type(path) == "string"
			then `{path} comes from a module the converter does not follow`
			else `a {typeof(value)} value is not a QuickNet type`
		table.insert(notes, `{what}; {UNRESOLVED_TAIL}: write its t.* codec.`)
		return unresolved()
	end
	local simple = SIMPLE[name]
	if simple then
		return tagged({ Kind = simple }, name)
	elseif name == "NumberU4" then
		return tagged({ Kind = "Int", Min = 0, Max = 15 }, name)
	elseif SIZE[name] and string.sub(name, 1, 6) == "CFrame" then
		return cframe(name, notes)
	elseif SIZE[name] and string.sub(name, 1, 6) == "Vector" then
		return vector(name, string.sub(name, 1, 7), string.sub(name, 8), notes)
	elseif name == "String" then
		return tagged({ Kind = "String", MaxLength = 255 }, name)
	elseif name == "StringLong" then
		table.insert(
			notes,
			`StringLong (a u32 length) became t.String({LONG_STRING}): client-sent records above 16 KB need RateLimit = "Upload"; raise it deliberately.`
		)
		return tagged({ Kind = "String", MaxLength = LONG_STRING, Chosen = true }, name)
	elseif name == "Buffer" then
		table.insert(
			notes,
			`Buffer: QuickNet allows up to 65,535 B (a u16 length); t.Buffer({BOUND.Buffer}) (Signet's default) is written out: raise it if your buffers are longer.`
		)
		return tagged(invented("Buffer"), name)
	elseif name == "ColorSequence" or name == "NumberSequence" then
		return tagged({ Kind = name, MaxLength = 20 }, name)
	elseif Emit.Datatypes[name] then
		return tagged(table.clone(Emit.Datatypes[name]), name)
	elseif name == "Instance" then
		table.insert(notes, "Instance became t.AnyInstance: name the class (t.Instance.BasePart) so Signet checks IsA.")
		return tagged({ Kind = "AnyInstance" }, name)
	elseif name == "Any" then
		table.insert(
			notes,
			`Any became t.Unknown({BOUND.Unknown}): it carries nil, booleans, numbers, strings, buffers, Vector3 and tables of them, not Instances or other datatypes (QuickNet's Any did), at most {BOUND.Unknown} B; prefer a typed schema.`
		)
		return tagged(invented("Unknown"), name)
	elseif NO_CODEC[name] then
		table.insert(notes, `{name} has no codec in Signet's t ({NO_CODEC[name]}); {UNRESOLVED_TAIL}.`)
		return unresolved(name)
	elseif name == "custom" then
		table.insert(
			notes,
			`custom(encode, decode) has no equivalent: write a t.Wrap over a t.* codec; {UNRESOLVED_TAIL}.`
		)
		return unresolved(name)
	elseif name == "optional" then
		local inner = QuickNet.Type((value :: any).Inner, notes)
		if inner.Kind == "Optional" or inner.Kind == "None" then
			table.insert(
				notes,
				"optional(optional(T)) / optional(Nil) is redundant in Signet; it became the inner type."
			)
			return inner
		end
		return { Kind = "Optional", Inner = inner } :: any
	elseif name == "literal" then
		local values: { any } = {}
		local packed = (value :: any).Values
		for i = 1, packed.n do
			local v = packed[i]
			local kind = type(v)
			if kind ~= "string" and kind ~= "number" and kind ~= "boolean" then
				table.insert(
					notes,
					`literal({typeof(v)}) has no Signet literal (t.Literal takes strings, numbers and booleans); {UNRESOLVED_TAIL}.`
				)
				return unresolved("Literal")
			end
			if not table.find(values, v) then
				table.insert(values, v)
			end
		end
		if #values == 0 then
			table.insert(notes, `literal() names no values; {UNRESOLVED_TAIL}.`)
			return unresolved("Literal")
		end
		return { Kind = "Literal", Values = values } :: any
	elseif name == "union" then
		local options: { Node } = {}
		local optional = false
		local packed = (value :: any).Options
		for i = 1, packed.n do
			local option = QuickNet.Type(packed[i], notes)
			if option.Kind == "None" then
				optional = true
			else
				table.insert(options, option)
			end
		end
		if #options == 0 then
			return tagged({ Kind = "None" }, "Nil")
		end
		-- QuickNet prefixes a union value with a tag byte. Signet uses one selector bit
		-- per t.Either pair.
		local node = options[#options]
		for i = #options - 1, 1, -1 do
			node = tagged({ Kind = "Either", A = options[i], B = node }, if i == 1 then "Union" else "UnionRest")
		end
		if optional then
			table.insert(notes, "union(Nil, T) became t.Optional(T).")
			return tagged({ Kind = "Optional", Inner = node }, "Union")
		end
		return node
	end
	table.insert(
		notes,
		`QuickNet.Data.{name} is not a QuickNet 0.4.0 type (QuickNet reads it as nil); {UNRESOLVED_TAIL}: write its t.* codec.`
	)
	return unresolved()
end

convert = QuickNet.Type

-- Byte costs and rate limits --------------------------------------------------

-- Byte costs use the converted bounds and QuickNet's packed array representations.
local function bytes(node: Node): number
	local source: string? = (node :: any).QuickNet
	local kind = node.Kind
	local max = node.MaxLength or 0
	if source == "String" then
		return 1 + max
	elseif source == "StringLong" then
		return 4 + max
	elseif source == "Buffer" then
		return 2 + max
	elseif source == "Any" then
		return 1 + max
	elseif source == "ArrayDynamic" then
		return 2 + max
	elseif source == "Union" then
		local best = 0
		local option: Node = if kind == "Optional" then node.Inner :: Node else node
		while
			option.Kind == "Either" and ((option :: any).QuickNet == "Union" or (option :: any).QuickNet == "UnionRest")
		do
			best = math.max(best, bytes(option.A :: Node))
			option = option.B :: Node
		end
		return 1 + math.max(best, bytes(option))
	elseif source and SIZE[source] then
		return SIZE[source]
	elseif kind == "Optional" then
		return 1 + bytes(node.Inner :: Node)
	elseif kind == "Literal" then
		return 1
	elseif kind == "None" or (kind == "Unknown" and node.Unresolved) then
		return 0
	elseif kind == "ColorSequence" then
		return 1 + 4 * max
	elseif kind == "NumberSequence" then
		return 1 + 3 * max
	elseif kind == "Array" then
		local prefix = if source == "ArrayStatic" then 0 else 2
		local item = node.Item :: Node
		local itemSource = (item :: any).QuickNet
		if itemSource == "NumberU4" then
			return prefix + (max + 1) // 2
		elseif itemSource == "Boolean" then
			return prefix + max // 8 + max % 8
		elseif itemSource == "String" then
			return prefix + max * bytes(item) + 4
		end
		return prefix + max * bytes(item)
	elseif kind == "Map" then
		local key, value = node.Key :: Node, node.Value :: Node
		local totals = (if (key :: any).QuickNet == "String" then 4 else 0)
			+ (if (value :: any).QuickNet == "String" then 4 else 0)
		return 2 + max * (bytes(key) + bytes(value)) + totals
	elseif kind == "Struct" then
		local total = 0
		for _, field in node.FieldOrder or {} do
			total += bytes((node.Fields :: any)[field])
		end
		return total
	end
	error(`Signet: no QuickNet byte cost for schema kind {kind}`, 0)
end

local function recordBytes(single: Node?, args: { Node }?, _aliases: { [string]: Node }): number
	local total = 0
	for _, node in args or { single or { Kind = "None" } :: Node } do
		total += bytes(node)
	end
	return total
end

local function has(sources: { string }, keys: { string }, suffix: string): boolean
	for _, key in keys do
		local pattern = "%f[%w_]" .. Scan.Escape(key) .. suffix
		for _, source in sources do
			if string.find(Scan.StripComments(source), pattern) then
				return true
			end
		end
	end
	return false
end

-- Returns the handler's parameter names without the server handler's leading player.
local function names(sources: { string }, keys: { string }, suffix: string, arity: number): { string }?
	for _, key in keys do
		local found = Scan.CallbackParams(sources, "%f[%w_]" .. Scan.Escape(key) .. suffix)
		if found then
			if #found == arity + 1 then
				table.remove(found, 1)
			end
			if #found == arity then
				return found
			end
		end
	end
	return nil
end

local function validName(name: string): string
	local fixed = string.gsub(name, "[^%w_]", "_")
	return if fixed == "" then "Unnamed" else fixed
end

local function number(n: number): string
	return if n == math.floor(n) and math.abs(n) < 1e15 then string.format("%d", n) else string.format("%.4g", n)
end

-- A single member cannot exceed the player's entire Limits.EventsPerSecond allowance.
local MOST = 600

-- SetRateLimit(max, seconds) allows each player at most `max` sends per window of
-- `seconds`.
local function rateLimit(limit: { Max: any, Time: any }): (string?, string)
	local max, seconds = limit.Max, limit.Time
	if type(max) ~= "number" or type(seconds) ~= "number" or max ~= max or seconds ~= seconds then
		return nil,
			`SetRateLimit({tostring(max)}, {tostring(seconds)}) does not name a limit; Signet's default preset applies.`
	end
	local said = `SetRateLimit({number(max)}, {number(seconds)})`
	if max <= 0 then
		return "Upload",
			`{said} dropped every send from clients; it became RateLimit "Upload" (1/s, burst 4), Signet's lowest preset: make it a ToClient if clients never send it.`
	elseif seconds <= 0 or max == math.huge then
		return "Default", `{said} did not limit clients; it became RateLimit "Default" (60/s, burst 120).`
	end
	local rate = max / seconds
	local text = `\{ PerSecond = {math.min(rate, MOST)}, Burst = {math.max(1, math.ceil(max))} }`
	return text,
		if rate > MOST
			then `{said} allowed {number(rate)}/s; it became RateLimit = {text}, the most Signet lets one player send in all (raise Server.Limits.EventsPerSecond for more).`
			else `{said} became RateLimit = {text}: the same limit, refilled steadily instead of once per window.`
end

export type Options = {
	Name: string, -- define name (the module's stem)
	Source: string, -- shown in the header
	Sources: { string }?, -- game sources scanned for directions and handler names
}

-- Registered events -----------------------------------------------------------

--- Builds an Emit module from the recordings and the source module's return value.
function QuickNet.Build(recorder: Recorder, returned: any, options: Options): Emit.Module
	local sources = options.Sources or {}
	local moduleNotes: { string } = {}
	local byObject: { [any]: Event } = {}
	for _, event in recorder.Events do
		byObject[event.Object] = event
	end
	-- String keys are visited in sorted order, so that a repeated event keeps its first
	-- name and namespace path.
	local placed: { [Event]: { Name: string, Path: { string } } } = {}
	local visited: { [any]: boolean } = {}
	local function walk(value: any, path: { string })
		if type(value) ~= "table" or visited[value] or #path > 8 then
			return
		end
		visited[value] = true
		local keys: { string } = {}
		for key in value do
			if type(key) == "string" then
				table.insert(keys, key)
			end
		end
		table.sort(keys)
		for _, key in keys do
			local child = value[key]
			local event = byObject[child]
			if event then
				if placed[event] == nil then
					placed[event] = { Name = validName(key), Path = path }
				end
			elseif typeName(child) == nil then
				local nested = table.clone(path)
				table.insert(nested, validName(key))
				walk(child, nested)
			end
		end
	end
	if byObject[returned] == nil then
		walk(returned, {})
	end
	local loose: { string } = {}
	local taken: { [string]: boolean } = {}
	for _, event in recorder.Events do
		local spot = placed[event]
		if spot then
			taken[table.concat(spot.Path, ".") .. "." .. spot.Name] = true
		end
	end
	local members: { Emit.Member } = {}
	local scanned, reachable = false, false
	for _, event in recorder.Events do
		local notes: { string } = {}
		local spot = placed[event]
		if spot == nil then
			local name = validName(event.Name)
			while taken["." .. name] do
				name ..= "_"
			end
			taken["." .. name] = true
			spot = { Name = name, Path = {} }
			table.insert(loose, event.Name)
		end
		local key = (spot :: any).Name :: string
		local keys = if key == event.Name then { key } else { key, event.Name }
		local args: { Node } = {}
		for i = 1, event.Types.n do
			table.insert(args, QuickNet.Type(event.Types[i], notes))
		end
		local kind: Model.MemberKind
		local argNames: { string }? = nil
		local response: Node? = nil
		local timeout: number? = nil
		if event.Response then
			local values = event.Response :: { [number]: any, n: number }
			if values.n == 0 then
				response = { Kind = "None" } :: any
			elseif values.n == 1 then
				response = QuickNet.Type(values[1], notes)
			else
				local fields: { [string]: Node } = {}
				local order: { string } = {}
				for i = 1, values.n do
					fields[`Value{i}`] = QuickNet.Type(values[i], notes)
					table.insert(order, `Value{i}`)
				end
				table.sort(order)
				response = { Kind = "Struct", Fields = fields, FieldOrder = order } :: any
				table.insert(notes, "the response had several values; it became a struct { Value1, ... }.")
			end
			kind = "Call"
			argNames = names(sources, keys, "%.OnServerInvoke%a*%s*=%s*", #args)
			local seconds = event.Timeout
			if seconds ~= nil then
				if type(seconds) ~= "number" or seconds ~= seconds or seconds <= 0 then
					table.insert(
						notes,
						`SetResponseTimeout({tostring(seconds)}) is not a positive number of seconds, so Signet's default Timeout (10 s, QuickNet's default too) applies.`
					)
				elseif seconds > Packet.TimeoutMax then
					timeout = Packet.TimeoutMax
					table.insert(
						notes,
						`SetResponseTimeout({number(seconds)}) waited {number(seconds)} s for the response; Signet's Timeout is at most {Packet.TimeoutMax} s, so it became {Packet.TimeoutMax}.`
					)
				else
					timeout = seconds
				end
			end
		else
			local toServer = has(sources, keys, "%.OnServerEvent") or has(sources, keys, ":FireServer%s*%(")
			local toClient = has(sources, keys, "%.OnClientEvent")
				or has(sources, keys, ":FireClients?%s*%(")
				or has(sources, keys, ":FireAll%a*%s*%(")
			if toServer and not toClient then
				kind = "ToServer"
				argNames = names(sources, keys, "%.OnServerEvent:%a+%s*%(%s*", #args)
				scanned = true
			elseif toClient and not toServer then
				kind = "ToClient"
				argNames = names(sources, keys, "%.OnClientEvent:%a+%s*%(%s*", #args)
				scanned = true
			else
				kind = "Duplex"
				argNames = names(sources, keys, "%.OnServerEvent:%a+%s*%(%s*", #args)
					or names(sources, keys, "%.OnClientEvent:%a+%s*%(%s*", #args)
				table.insert(
					notes,
					if toServer
						then "sent from both realms, so it became a Duplex; split it into ToServer + ToClient if each direction carries different data."
						else "no OnServerEvent / OnClientEvent / Fire...( use was found in the scanned sources; it became a Duplex. Pick ToServer or ToClient."
				)
			end
		end
		local preset: string? = nil
		if event.RateLimit then
			if kind == "ToClient" then
				table.insert(
					notes,
					"SetRateLimit limits what clients send, and clients never send this event: it was dropped."
				)
			else
				local line
				preset, line = rateLimit(event.RateLimit :: any)
				table.insert(notes, line)
			end
		end
		reachable = reachable or kind ~= "ToClient"
		local tuple = #args > 1
		table.insert(
			members,
			{
				Name = key,
				Namespace = table.clone((spot :: any).Path),
				Kind = kind,
				Delivery = if event.Unreliable and kind ~= "Call" then "Unreliable" else "Reliable",
				Tuple = tuple,
				Args = if tuple then args else nil,
				ArgNames = if tuple then argNames else nil,
				Payload = if #args == 1 then args[1] else nil,
				Response = response,
				RateLimit = preset,
				Timeout = timeout,
				Notes = Zap.Unique(notes),
			} :: Emit.Member
		)
	end
	if #loose > 0 then
		local listed = table.concat(loose, ", ", 1, math.min(#loose, 5))
		if #loose > 5 then
			listed ..= `, and {#loose - 5} more`
		end
		table.insert(
			moduleNotes,
			`the module does not return {#loose} registered event(s) under a string key ({listed}), so they keep their register names at the top level: call sites that reach them another way (a list, a function) need updating.`
		)
	end
	if #members == 0 then
		table.insert(moduleNotes, "the module registered no events; nothing was converted.")
	end
	if scanned then
		table.insert(
			moduleNotes,
			"QuickNet events go both ways; each definition's direction comes from the scanned game sources (OnServerEvent / FireServer -> ToServer; OnClientEvent / FireClient / FireClients / FireAllClients / FireAllExcept -> ToClient)."
		)
	end
	if reachable then
		table.insert(
			moduleNotes,
			'QuickNet limits each event and function to 60 sends per second per player unless SetRateLimit says otherwise: Signet\'s "Default" preset is 60/s (burst 120) for events, and calls take "Rpc" (20/s, burst 40): raise a call that clients invoke faster.'
		)
	end
	table.insert(
		moduleNotes,
		"call sites: FireServer(...) -> Fire(...); FireClient(player, ...) -> Fire(player, ...); FireClients(players, ...) -> FireList(players, ...); FireAllClients(...) -> FireAll(...); FireAllExcept(player, ...) -> FireExcept(player, ...); OnServerEvent:Connect(fn) / OnClientEvent:Connect(fn) -> On(fn); InvokeServer(...) -> Invoke(...) (Try returns a result instead of raising); OnServerInvoke = fn -> Handle(fn)."
	)
	local module: Emit.Module = {
		Name = options.Name,
		Source = options.Source,
		From = "quicknet",
		Aliases = {},
		Members = members,
		Notes = moduleNotes,
	}
	Zap.FitSolverBudget(module)
	Zap.YieldBounds(module)
	Zap.AddByteCosts(module, "QuickNet", recordBytes)
	return module
end

--- Runs the output of cli/lib/Prepass with the QuickNet shim and converts the recorded
--- events.
function QuickNet.Convert(
	source: string,
	compile: (string, { [string]: any }) -> () -> any,
	globals: { [string]: any },
	options: Options
): Emit.Module
	local shim, recorder = QuickNet.Shim()
	local chunk = compile(source, QuickNet.Environment(shim, globals))
	local ok, returned = pcall(chunk)
	if not ok then
		error(`Signet: running {options.Source} with the QuickNet recording shim failed: {returned}`, 0)
	end
	return QuickNet.Build(recorder, returned, options)
end

return QuickNet
